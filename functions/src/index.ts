// functions/src/index.ts
import * as admin from "firebase-admin";
import { onCall, HttpsError, CallableRequest, onRequest } from "firebase-functions/v2/https";
import { logger } from "firebase-functions/v2";
import * as crypto from "crypto";

/* ------------------------------------------------------------------ */
/* Legacy config support (optional)                                    */
/* ------------------------------------------------------------------ */
let legacyConfig: any = {};
try {
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  legacyConfig = require("firebase-functions").config?.() ?? {};
} catch {
  legacyConfig = {};
}

admin.initializeApp();
const db = admin.firestore();

/* ------------------------------------------------------------------ */
/* Tiers & ranking                                                     */
/* ------------------------------------------------------------------ */
type Tier = "free" | "plus" | "pro";
const TIER_RANK: Record<Tier, number> = { free: 0, pro: 1, plus: 2 }; // Plus > Pro > Free

/* ------------------------------------------------------------------ */
/* Config                                                              */
/* ------------------------------------------------------------------ */
function getRevenueCatConfig() {
  const authToken =
    process.env.REVENUECAT_WEBHOOK_AUTH || legacyConfig?.revenuecat?.webhook_auth;

  const signingSecret =
    process.env.REVENUECAT_SIGNING_SECRET || legacyConfig?.revenuecat?.signing_secret;

  const secretApiKey =
    process.env.REVENUECAT_SECRET_API_KEY || legacyConfig?.revenuecat?.secret_api_key;

  const ENTITLEMENT_PLUS =
    process.env.ENTITLEMENT_PLUS || legacyConfig?.revenuecat?.entitlement_plus || "Plus subscription";
  const ENTITLEMENT_PRO =
    process.env.ENTITLEMENT_PRO || legacyConfig?.revenuecat?.entitlement_pro || "Pro subscription";

  if (!authToken) {
    logger.warn("[RevenueCat] REVENUECAT_WEBHOOK_AUTH not set. Webhook will reject.");
  }
  return { authToken, signingSecret, secretApiKey, ENTITLEMENT_PLUS, ENTITLEMENT_PRO };
}

function getOpenAIConfig() {
  const key = process.env.OPENAI_API_KEY || legacyConfig?.openai?.key;
  const model = process.env.OPENAI_MODEL || legacyConfig?.openai?.model || "o4-mini";
  const systemPrompt =
    process.env.OPENAI_SYSTEM_PROMPT || legacyConfig?.openai?.systemprompt || "You are a helpful assistant.";
  if (!key) throw new HttpsError("failed-precondition", "Missing OpenAI API key.");
  return { key, model, systemPrompt };
}

/* ------------------------------------------------------------------ */
/* Helpers                                                             */
/* ------------------------------------------------------------------ */
function monthKeyUTC(d = new Date()): string {
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, "0");
  return `${y}-${m}`;
}

function constantTimeEqual(a: string, b: string): boolean {
  const A = Buffer.from(a);
  const B = Buffer.from(b);
  if (A.length !== B.length) return false;
  return crypto.timingSafeEqual(A, B);
}

function verifyOptionalHmac(
  rawBody: Buffer | undefined,
  headerSig: string | undefined,
  secret: string | undefined
): boolean {
  if (!rawBody || !headerSig || !secret) return true;
  try {
    const computed = crypto.createHmac("sha256", secret).update(rawBody).digest("hex");
    return constantTimeEqual(computed, headerSig.trim());
  } catch (e) {
    logger.error("[RevenueCat] HMAC verification error", e);
    return false;
  }
}

function mapEntitlementNameToTier(name: string, cfg: ReturnType<typeof getRevenueCatConfig>): Tier | null {
  const n = name.trim().toLowerCase();
  if (n === cfg.ENTITLEMENT_PLUS.toLowerCase()) return "plus";
  if (n === cfg.ENTITLEMENT_PRO.toLowerCase()) return "pro";
  return null;
}

/* ------------------------------------------------------------------ */
/* Plans lookup (limits)                                               */
/* ------------------------------------------------------------------ */
async function fetchPlanLimits(planId: Tier): Promise<{ messages: number; files: number; combined: number }> {
  const snap = await db.collection("plans").doc(planId).get();
  if (!snap.exists) return { messages: 0, files: 0, combined: 0 };
  const m = Number(snap.get("messagesPerMonth") ?? 0) || 0;
  const f = Number(snap.get("filesPerMonth") ?? 0) || 0;
  return { messages: m, files: f, combined: Math.max(0, m + f) };
}

/* ------------------------------------------------------------------ */
/* Minimal user bootstrap                                              */
/* ------------------------------------------------------------------ */
async function ensureUser(uid: string): Promise<void> {
  const ref = db.collection("users").doc(uid);
  const snap = await ref.get();
  if (!snap.exists) {
    await ref.set(
      {
        plan: "free",
        planDetails: { tier: "free", isActive: false, source: "system" },
        usage: {
          periodKey: `free:${monthKeyUTC()}`,
          messages: 0,
          uploads: 0,
          total: 0,
          periodStart: admin.firestore.FieldValue.serverTimestamp(),
          periodEnd: null,
          cycleStart: null,
          cycleEnd: null,
          limitSnapshot: null,
          tierAtStart: "free",
          lastResetReason: "bootstrap",
        },
      },
      { merge: true }
    );
  }
}

/* ------------------------------------------------------------------ */
/* Usage & plan writers (single source of truth)                       */
/* ------------------------------------------------------------------ */
async function writePlanDetails(
  uid: string,
  tier: Tier,
  expiresAtMs: number | null,
  billingIssue: boolean,
  meta: {
    entitlements?: string[];
    store?: string | null;
    rcEventId?: string | null;
    source: "WEBHOOK" | "REST_SYNC";
  }
) {
  const uRef = db.collection("users").doc(uid);
  const metaRef = uRef.collection("meta").doc("meta");

  const planDetails = {
    tier,
    isActive: tier !== "free",
    entitlementIds: meta.entitlements ?? [],
    store: (meta.store ?? "unknown").toString().toLowerCase(),
    expiresAt: expiresAtMs ? admin.firestore.Timestamp.fromMillis(expiresAtMs) : null,
    willCancelAt: null as admin.firestore.Timestamp | null,
    billingIssue: !!billingIssue,
    source: "revenuecat",
    rc: {
      lastEventId: meta.rcEventId ?? "",
      lastEventAt: admin.firestore.FieldValue.serverTimestamp(),
    },
  };

  await uRef.set({ plan: tier, planDetails }, { merge: true });
  await metaRef.set({ planId: tier }, { merge: true });

  try {
    const user = await admin.auth().getUser(uid);
    const existing = user.customClaims || {};
    if (existing["plan"] !== tier) {
      await admin.auth().setCustomUserClaims(uid, { ...existing, plan: tier });
    }
  } catch (e) {
    logger.error("[AuthClaims] Failed to set custom claims", { uid, error: e });
  }
}

/**
 * Resets usage ONLY when the computed periodKey changes.
 * - Free -> periodKey = `free:YYYY-MM`
 * - Paid -> periodKey = `paid:<tier>:<expiresAtMs>`
 */
async function ensurePeriod(uid: string, tier: Tier, expiresAtMs: number | null, reason: string) {
  const uRef = db.collection("users").doc(uid);
  const now = new Date();

  const desiredKey =
    tier === "free"
      ? `free:${monthKeyUTC(now)}`
      : `paid:${tier}:${expiresAtMs ?? "none"}`;

  const snap = await uRef.get();
  const usage = (snap.get("usage") as any) || {};
  const currentKey: string | undefined = usage?.periodKey;

  if (currentKey === desiredKey) {
    // No-op: same cycle, keep counters.
    return;
  }

  if (tier === "free") {
    await uRef.set(
      {
        usage: {
          periodKey: desiredKey,
          messages: 0,
          uploads: 0,
          total: 0,
          periodStart: admin.firestore.FieldValue.serverTimestamp(),
          periodEnd: null,
          cycleStart: null,
          cycleEnd: null,
          limitSnapshot: null,
          tierAtStart: "free",
          lastResetReason: reason,
        },
      },
      { merge: true }
    );
  } else {
    const limits = await fetchPlanLimits(tier);
    await uRef.set(
      {
        usage: {
          periodKey: desiredKey,
          messages: 0,
          uploads: 0,
          total: 0,
          cycleStart: admin.firestore.FieldValue.serverTimestamp(),
          cycleEnd: expiresAtMs ? admin.firestore.Timestamp.fromMillis(expiresAtMs) : null,
          periodStart: null,
          periodEnd: null,
          limitSnapshot: { ...limits },
          tierAtStart: tier,
          lastResetReason: reason,
        },
      },
      { merge: true }
    );
  }
}

/* ------------------------------------------------------------------ */
/* RevenueCat REST                                                    */
/* ------------------------------------------------------------------ */
type RCEntitlementInfo = {
  expires_date?: string | null;
  product_identifier?: string | null;
  store?: string | null;
  unsubscribe_detected_at?: string | null;
  billing_issues_detected_at?: string | null;
};
type RCSubscriberResponse = {
  subscriber?: {
    entitlements?: Record<string, RCEntitlementInfo>;
    original_app_user_id?: string;
    aliases?: string[];
  };
};

async function fetchRevenueCatSubscriber(appUserId: string, secretApiKey: string): Promise<RCSubscriberResponse> {
  const url = `https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(appUserId)}`;
  const resp = await fetch(url, {
    headers: {
      Authorization: `Bearer ${secretApiKey}`,
      "Content-Type": "application/json",
    },
  });
  if (!resp.ok) {
    const err = await resp.text().catch(() => "");
    throw new HttpsError("internal", `RevenueCat REST error: ${resp.status} ${resp.statusText} ${err}`.trim());
  }
  return (await resp.json()) as RCSubscriberResponse;
}

function pickHighestActiveTier(
  entMap: Record<string, RCEntitlementInfo> | undefined,
  cfg: ReturnType<typeof getRevenueCatConfig>
): { tier: Tier; expiresAtMs: number | null; billingIssue: boolean; entitlements: string[]; store: string | null } {
  if (!entMap || Object.keys(entMap).length === 0) {
    return { tier: "free", expiresAtMs: null, billingIssue: false, entitlements: [], store: null };
  }

  const now = Date.now();
  let best: { tier: Tier; expiresAtMs: number | null; store: string | null; billingIssue: boolean } | null = null;

  for (const [name, info] of Object.entries(entMap)) {
    const tier = mapEntitlementNameToTier(name, cfg);
    if (!tier) continue;

    const expMs = info?.expires_date ? Date.parse(info.expires_date) : NaN;
    const active = !Number.isFinite(expMs) || expMs > now;
    if (!active) continue;

    const candidate = {
      tier,
      expiresAtMs: Number.isFinite(expMs) ? expMs : null,
      store: info?.store ?? null,
      billingIssue: !!info?.billing_issues_detected_at,
    };

    if (!best || TIER_RANK[candidate.tier] > TIER_RANK[best.tier]) {
      best = candidate;
    }
  }

  if (!best) {
    return { tier: "free", expiresAtMs: null, billingIssue: false, entitlements: [], store: null };
  }

  const activeEnts = Object.entries(entMap)
    .filter(([_, info]) => {
      const exp = info?.expires_date ? Date.parse(info.expires_date) : NaN;
      return !Number.isFinite(exp) || exp > now;
    })
    .map(([k]) => k);

  return { tier: best.tier, expiresAtMs: best.expiresAtMs, billingIssue: best.billingIssue, entitlements: activeEnts, store: best.store ?? null };
}

/* ------------------------------------------------------------------ */
/* Unified sync from RevenueCat                                       */
/* ------------------------------------------------------------------ */
async function syncFromRevenueCat(uid: string, source: "WEBHOOK" | "REST_SYNC", rcEventId?: string | null) {
  const cfg = getRevenueCatConfig();
  if (!cfg.secretApiKey) {
    throw new HttpsError("failed-precondition", "Missing REVENUECAT_SECRET_API_KEY");
  }

  const rc = await fetchRevenueCatSubscriber(uid, cfg.secretApiKey);
  const ent = rc.subscriber?.entitlements ?? {};
  const picked = pickHighestActiveTier(ent, cfg);

  await writePlanDetails(uid, picked.tier, picked.expiresAtMs, picked.billingIssue, {
    entitlements: picked.entitlements,
    store: picked.store,
    rcEventId: rcEventId ?? null,
    source,
  });

  const reason = source === "WEBHOOK" ? "rc_webhook_sync" : "rc_rest_sync";
  await ensurePeriod(uid, picked.tier, picked.expiresAtMs, reason);

  return picked;
}

/* ------------------------------------------------------------------ */
/* Webhook (trigger → pull & sync)                                    */
/* ------------------------------------------------------------------ */
export const revenuecatWebhook = onRequest(
  { region: "us-central1", timeoutSeconds: 15, memory: "256MiB" },
  async (req, res) => {
    const cfg = getRevenueCatConfig();

    if (req.method !== "POST") {
      res.status(405).send("Method Not Allowed");
      return;
    }

    // Authorization: Bearer <token>
    const auth = req.headers.authorization || "";
    const okAuth =
      auth.toLowerCase().startsWith("bearer ") &&
      cfg.authToken &&
      auth.slice(7).trim() === cfg.authToken.trim();
    if (!okAuth) {
      logger.warn("[RevenueCat] Missing/invalid Authorization header.");
      res.status(401).send("Unauthorized");
      return;
    }

    // Optional HMAC
    const sigHeader =
      (req.headers["x-revenuecat-signature"] as string | undefined) ||
      (req.headers["x-revcat-signature"] as string | undefined);
    const okHmac = verifyOptionalHmac(req.rawBody as Buffer | undefined, sigHeader, cfg.signingSecret);
    if (!okHmac) {
      logger.warn("[RevenueCat] HMAC signature verification failed.");
      res.status(401).send("Unauthorized");
      return;
    }

    const body = (req.body || {}) as {
      event?: { id?: string; app_user_id?: string; aliases?: string[] };
    };
    const eventId = (body?.event?.id || "").toString();
    if (!eventId) {
      logger.warn("[RevenueCat] Missing event.id");
      res.status(400).send("Bad Request");
      return;
    }

    const appUserId = (body?.event?.app_user_id || "").toString();
    const aliases = (body?.event?.aliases as string[] | undefined) ?? [];
    const isAnon = appUserId?.startsWith("$RCAnonymousID");
    const uid = !isAnon && appUserId ? appUserId : aliases.find((a) => !a.startsWith("$RCAnonymousID:")) || null;

    if (!uid) {
      logger.warn("[RevenueCat] Could not resolve UID from webhook", { app_user_id: appUserId, aliases });
      res.status(200).send({ ok: true, skipped: "no-uid" });
      return;
    }

    try {
      await ensureUser(uid);
      const picked = await syncFromRevenueCat(uid, "WEBHOOK", eventId);
      res.status(200).send({ ok: true, tier: picked.tier });
      return;
    } catch (e) {
      logger.error("[RevenueCat] Webhook sync failed", { uid, error: e });
      // Respond 200 to prevent RC retry storms; body indicates failure.
      res.status(200).send({ ok: false });
      return;
    }
  }
);

/* ------------------------------------------------------------------ */
/* Callable: immediate REST sync after client purchase                 */
/* ------------------------------------------------------------------ */
export const refreshPlanFromRevenueCat = onCall<{}>(
  { region: "us-central1", timeoutSeconds: 15, memory: "256MiB" },
  async (request: CallableRequest<{}>) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");
    await ensureUser(uid);
    const picked = await syncFromRevenueCat(uid, "REST_SYNC", `rest-${Date.now()}`);
    return { ok: true, tier: picked.tier, expiresAtMs: picked.expiresAtMs, billingIssue: picked.billingIssue };
  }
);

/* ------------------------------------------------------------------ */
/* Limits lookup (per-channel + legacy sum)                            */
/* ------------------------------------------------------------------ */

// NEW: per-channel effective limits used by sendMessage
async function getEffectiveLimits(
  uid: string,
  tx?: FirebaseFirestore.Transaction
): Promise<{ messages: number; files: number }> {
  const uRef = db.collection("users").doc(uid);
  const snap = tx ? await tx.get(uRef) : await uRef.get();
  const data = snap.data() || {};
  const usage = (data["usage"] as any) || {};
  const plan: Tier = ((data["plan"] as string) || "free").trim().toLowerCase() as Tier;

  // Paid: prefer snapshot set at period reset
  const ls = usage?.limitSnapshot as { messages?: number; files?: number } | undefined;
  const hasPaidSnapshot =
    plan !== "free" &&
    ls &&
    Number.isFinite(Number(ls.messages)) &&
    Number.isFinite(Number(ls.files));

  if (hasPaidSnapshot) {
    return {
      messages: Number(ls!.messages) || 0,
      files: Number(ls!.files) || 0,
    };
  }

  // Else read /plans/<plan> (plus/pro) or /plans/free
  const planId: Tier = (plan === "plus" || plan === "pro") ? plan : "free";
  const p = await (tx ? tx.get(db.collection("plans").doc(planId)) : db.collection("plans").doc(planId).get());
  if (p.exists) {
    const m = Number(p.get("messagesPerMonth") ?? 0) || 0;
    const f = Number(p.get("filesPerMonth") ?? 0) || 0;
    return { messages: m, files: f };
  }

  // Safe fallback
  return { messages: 20, files: 3 };
}

// Legacy: sum of both (kept for compatibility with any other callers)
async function getEffectiveLimit(uid: string, tx?: FirebaseFirestore.Transaction): Promise<number> {
  const { messages, files } = await getEffectiveLimits(uid, tx);
  const sum = (Number(messages) || 0) + (Number(files) || 0);
  return sum > 0 ? sum : 20; // final fallback
}

/* ------------------------------------------------------------------ */
/* Chat helpers                                                        */
/* ------------------------------------------------------------------ */

// Compute next Chat-N for a user (scans titles and picks max+1)
async function computeNextChatTitle(uid: string): Promise<string> {
  const chatsSnap = await db.collection("users").doc(uid).collection("chats").get();
  let maxN = 0;
  chatsSnap.forEach((d) => {
    const tit = (d.get("title") as string | undefined)?.toString() ?? "";
    const m = tit.match(/^chat[\s-]?(\d+)$/i);
    if (m) {
      const n = parseInt(m[1], 10);
      if (Number.isFinite(n) && n > maxN) maxN = n;
    }
  });
  return `Chat-${maxN + 1}`;
}

/* ------------------------------------------------------------------ */
/* Chat related callables                                             */
/* ------------------------------------------------------------------ */
type CreateChatData = { title?: string };
type CreateChatResult = { ok: true; chatId: string };

export const createChat = onCall<CreateChatData>(
  { region: "us-central1" },
  async (request: CallableRequest<CreateChatData>): Promise<CreateChatResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    await ensureUser(uid);

    const raw = (request.data?.title ?? "New chat").toString().trim();
    const needsAuto =
      raw.length === 0 || /^new chat$/i.test(raw) || /^chat$/i.test(raw);

    const title = needsAuto ? await computeNextChatTitle(uid) : raw.substring(0, 120);

    const chatRef = db.collection("users").doc(uid).collection("chats").doc();
    await chatRef.set({
      id: chatRef.id,
      title,
      lastMessage: "",
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    return { ok: true, chatId: chatRef.id };
  }
);

type SendMessageData = { chatId?: string; text?: string; filesCount?: number };
type SendMessageResult = {
  ok: true;
  messageId: string;
  newTotal: number;
  monthlyLimit: number;
};

export const sendMessage = onCall<SendMessageData>(
  { region: "us-central1" },
  async (request: CallableRequest<SendMessageData>): Promise<SendMessageResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const chatId = request.data?.chatId;
    const textRaw = request.data?.text;
    const text = (textRaw ?? "").toString().trim();
    const filesCount = Number.isFinite(request.data?.filesCount)
      ? Math.max(0, Math.floor(request.data!.filesCount!))
      : 0;

    if (!chatId || text.length === 0) {
      throw new HttpsError("invalid-argument", "chatId and non-empty text are required");
    }

    const uRef = db.collection("users").doc(uid);
    const chatRef = uRef.collection("chats").doc(chatId);
    const msgsRef = chatRef.collection("messages");

    await ensureUser(uid);

    return db.runTransaction(async (tx) => {
      const userDoc = await tx.get(uRef);
      const userData = userDoc.data() || {};
      const plan: Tier = ((userData["plan"] as string) || "free").trim().toLowerCase() as Tier;

      // Block on billing issue for paid plans
      const billingIssue = !!(userData["planDetails"]?.billingIssue);
      if (plan !== "free" && billingIssue) {
        throw new HttpsError("failed-precondition", "Billing issue detected. Please update your payment method.");
      }

      // NEW: get per-channel limits (messages/files)
      const { messages: msgLimit, files: fileLimit } = await getEffectiveLimits(uid, tx);

      const usage = (userData["usage"] as any) || {};
      const messagesUsed = Number(usage.messages || 0);
      const uploadsUsed  = Number(usage.uploads  || 0);

      // Enforce message cap (only the message itself counts here)
      if (msgLimit > 0 && messagesUsed + 1 > msgLimit) {
        throw new HttpsError("resource-exhausted", "Message quota exceeded for your current period.");
      }

      // Enforce upload cap (only filesCount counts here)
      if (fileLimit > 0 && uploadsUsed + filesCount > fileLimit) {
        throw new HttpsError("resource-exhausted", "Upload quota exceeded for your current period.");
      }

      // Write message
      const newMsgRef = msgsRef.doc();
      tx.set(newMsgRef, {
        id: newMsgRef.id,
        text,
        isUser: true,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // Update chat meta
      tx.set(
        chatRef,
        { lastMessage: text, updatedAt: admin.firestore.FieldValue.serverTimestamp() },
        { merge: true }
      );

      // Update usage counters (keep total for analytics/UI progress)
      const newMessages = messagesUsed + 1;
      const newUploads  = uploadsUsed  + filesCount;
      tx.set(
        uRef,
        {
          usage: {
            messages: newMessages,
            uploads: newUploads,
            total: newMessages + newUploads,
          },
        },
        { merge: true }
      );

      // Preserve response shape for client compatibility
      const monthlyLimit = (msgLimit > 0 ? msgLimit : 0) + (fileLimit > 0 ? fileLimit : 0);
      return { ok: true, messageId: newMsgRef.id, newTotal: newMessages + newUploads, monthlyLimit };
    });
  }
);

type AssistantMessageData = { chatId?: string; text?: string };
type AssistantMessageResult = { ok: true; messageId: string };

export const addAssistantMessage = onCall<AssistantMessageData>(
  { region: "us-central1" },
  async (request: CallableRequest<AssistantMessageData>): Promise<AssistantMessageResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const chatId = request.data?.chatId;
    const textRaw = request.data?.text;
    const text = (textRaw ?? "").toString().trim();
    if (!chatId || text.length === 0) {
      throw new HttpsError("invalid-argument", "chatId and non-empty text are required");
    }

    const chatRef = db.collection("users").doc(uid).collection("chats").doc(chatId);
    const msgsRef = chatRef.collection("messages");
    const newMsgRef = msgsRef.doc();

    await newMsgRef.set({
      id: newMsgRef.id,
      text,
      isUser: false,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    await chatRef.set(
      { lastMessage: text, updatedAt: admin.firestore.FieldValue.serverTimestamp() },
      { merge: true }
    );

    return { ok: true, messageId: newMsgRef.id };
  }
);

/* ------------------------------------------------------------------ */
/* NEW: Rename chat                                                    */
/* ------------------------------------------------------------------ */
type RenameChatData = { chatId?: string; title?: string };
type RenameChatResult = { ok: true };

export const renameChat = onCall<RenameChatData>(
  { region: "us-central1" },
  async (request: CallableRequest<RenameChatData>): Promise<RenameChatResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");
    const chatId = (request.data?.chatId || "").toString().trim();
    const t = (request.data?.title || "").toString().trim();
    if (!chatId || !t) throw new HttpsError("invalid-argument", "chatId and non-empty title are required");

    const title = t.substring(0, 120);
    const chatRef = db.collection("users").doc(uid).collection("chats").doc(chatId);
    const chatSnap = await chatRef.get();
    if (!chatSnap.exists) throw new HttpsError("not-found", "Chat not found");

    await chatRef.set(
      { title, updatedAt: admin.firestore.FieldValue.serverTimestamp() },
      { merge: true }
    );

    return { ok: true };
  }
);

/* ------------------------------------------------------------------ */
/* NEW: Delete chat (recursive)                                       */
/* ------------------------------------------------------------------ */
type DeleteChatData = { chatId?: string };
type DeleteChatResult = { ok: true };

export const deleteChat = onCall<DeleteChatData>(
  { region: "us-central1", timeoutSeconds: 300, memory: "512MiB" },
  async (request: CallableRequest<DeleteChatData>): Promise<DeleteChatResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");
    const chatId = (request.data?.chatId || "").toString().trim();
    if (!chatId) throw new HttpsError("invalid-argument", "chatId is required");

    const chatRef = db.collection("users").doc(uid).collection("chats").doc(chatId);
    const snap = await chatRef.get();
    if (!snap.exists) throw new HttpsError("not-found", "Chat not found");

    try {
      // Use Admin SDK recursive delete if available
      const afs: any = admin.firestore();
      if (typeof afs.recursiveDelete === "function") {
        await afs.recursiveDelete(chatRef, { retries: 3 });
      } else {
        throw new Error("recursiveDelete not available");
      }
    } catch (e) {
      logger.error("[deleteChat] recursiveDelete failed or unavailable; using manual delete", e);

      // Manual fallback: delete messages in batches, then the chat doc.
      const msgsCol = chatRef.collection("messages");
      while (true) {
        const batchSnap = await msgsCol.limit(300).get();
        if (batchSnap.empty) break;
        const batch = db.batch();
        batchSnap.docs.forEach((d) => batch.delete(d.ref));
        await batch.commit();
      }
      await chatRef.delete();
    }

    return { ok: true };
  }
);

/* ------------------------------------------------------------------ */
/* OpenAI callable — now supports PDF/image upload via files[]        */
/* ------------------------------------------------------------------ */
type Role = "system" | "user" | "assistant";
type UploadedClientFile = { filename: string; base64: string };

type CallOpenAIData = {
  messages?: Array<{ role: Role; content: string }>;
  userPrompt?: string;
  // NEW: optional file uploads coming from the client (base64-encoded)
  files?: UploadedClientFile[];
  // NEW: helps us associate uploaded file_ids with a chat for debugging
  chatId?: string;
};
type CallOpenAIResult = { ok: true; text: string; model: string };

export const callOpenAI = onCall<CallOpenAIData>(
  { region: "us-central1", timeoutSeconds: 240, memory: "512MiB" },
  async (request: CallableRequest<CallOpenAIData>): Promise<CallOpenAIResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const { key, model, systemPrompt } = getOpenAIConfig();

    // Enforce o4-mini only (fail fast if misconfigured)
    if ((model || "").toLowerCase() !== "o4-mini") {
      throw new HttpsError(
        "failed-precondition",
        `This deployment is fixed to o4-mini. Current OPENAI_MODEL="${model}". Set OPENAI_MODEL=o4-mini and redeploy.`
      );
    }

    // ---- normalize incoming messages ----
    const incoming: Array<{ role: Role; content: string }> = [];
    if (Array.isArray(request.data?.messages) && request.data!.messages!.length > 0) {
      for (const m of request.data!.messages!) {
        if (m && typeof m.role === "string" && typeof m.content === "string") {
          const role = (m.role as string).toLowerCase() as Role;
          if (role === "system" || role === "user" || role === "assistant") {
            incoming.push({ role, content: m.content });
          }
        }
      }
    }
    const userPrompt = (request.data as any)?.userPrompt;
    if (typeof userPrompt === "string" && userPrompt.trim().length > 0) {
      incoming.push({ role: "user", content: userPrompt.trim() });
    }
    if (incoming.length === 0) {
      throw new HttpsError("invalid-argument", "Provide messages[] or userPrompt.");
    }

    // ---- OPTIONAL: files (PDFs/images) from the client ----
    const clientFiles = Array.isArray(request.data?.files) ? request.data!.files! : [];
    const chatId = (request.data?.chatId || "").toString().trim() || null;

    // Helper: upload a single file to OpenAI /v1/files and return file_id
    async function uploadToOpenAI(file: UploadedClientFile): Promise<string> {
      // Node 18+ has FormData/Blob globally
      const form = new FormData();
      // IMPORTANT: purpose "assistants" is accepted for Responses file usage
      form.append("purpose", "assistants");
      const bytes = Buffer.from(file.base64, "base64");
      const blob = new Blob([bytes]);
      form.append("file", blob, file.filename);

      const r = await fetch("https://api.openai.com/v1/files", {
        method: "POST",
        headers: { Authorization: `Bearer ${key}` },
        body: form as any,
      });
      if (!r.ok) {
        const t = await r.text().catch(() => "");
        throw new HttpsError("internal", `OpenAI files upload failed (${r.status}): ${t.slice(0, 500)}`);
      }
      const j = await r.json();
      const fid = (j?.id || "").toString();
      if (!fid) throw new HttpsError("internal", "OpenAI files upload returned no file id.");
      return fid;
    }

    // Upload all client files in parallel (if any)
    let uploadedFileIds: string[] = [];
    if (clientFiles.length > 0) {
      try {
        uploadedFileIds = await Promise.all(clientFiles.map(uploadToOpenAI));
      } catch (e: any) {
        // Surface upload errors clearly to the app
        if (e instanceof HttpsError) throw e;
        throw new HttpsError("internal", `File upload error: ${e?.message || String(e)}`);
      }

      // Optional: persist a tiny record under the chat for debugging/audit
      if (chatId) {
        const ref = db.collection("users").doc(uid).collection("chats").doc(chatId).collection("meta").doc("files");
        await ref.set(
          {
            lastUploadedAt: admin.firestore.FieldValue.serverTimestamp(),
            lastFileIds: uploadedFileIds,
          },
          { merge: true }
        );
      }
    }

    // ---- Build Responses API input exactly like your Playground setup ----
    // - systemPrompt → developer message
    // - each incoming message → {role, content:[{type:"input_text", text:...}]}
    // - each uploaded file → add an {type:"input_file", file_id} **to the last user turn**
    const input: any[] = [
      {
        role: "developer",
        content: [{ type: "input_text", text: systemPrompt }],
      },
      ...incoming.map((m) => ({
        role: m.role === "system" ? "user" : m.role,
        content: [{ type: "input_text", text: m.content }],
      })),
    ];

    // Attach files to the final user turn if we have any
    if (uploadedFileIds.length > 0) {
      // find last user message (or just push onto the last message)
      for (let i = input.length - 1; i >= 0; i--) {
        if (input[i]?.role === "user") {
          const arr = Array.isArray(input[i].content) ? input[i].content : (input[i].content = []);
          for (const fid of uploadedFileIds) {
            arr.push({ type: "input_file", file_id: fid });
          }
          break;
        }
      }
    }

    // Helper to extract final text from Responses API
    const extractResponsesText = (data: any): string => {
      if (typeof data?.output_text === "string" && data.output_text.trim()) {
        return data.output_text.trim();
      }
      const firstMsg =
        Array.isArray(data?.output) ? data.output.find((x: any) => x?.type === "message") : null;
      const parts = Array.isArray(firstMsg?.content) ? firstMsg.content : [];
      const texts = parts
        .map((c: any) => c?.text || c?.output_text || c?.input_text)
        .filter((t: any) => typeof t === "string" && t.trim().length > 0);
      return texts.join("\n").trim();
    };

    try {
      const payload = {
        model, // "o4-mini"
        input,
        reasoning: { effort: "high", summary: "auto" },
        text: { format: { type: "text" } },
        tools: [] as any[],
        store: true,
        include: ["reasoning.encrypted_content", "web_search_call.action.sources"],
      };

      const resp = await fetch("https://api.openai.com/v1/responses", {
        method: "POST",
        headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });

      const errBody = await (resp.ok ? Promise.resolve("") : resp.text().catch(() => ""));
      if (!resp.ok) {
        if (resp.status === 404 || /model.*not.*found/i.test(errBody)) {
          throw new HttpsError("failed-precondition", `Model "${model}" is not available to this API key.`);
        }
        throw new HttpsError("internal", `OpenAI ${resp.status} ${resp.statusText}: ${errBody.slice(0, 800)}`);
      }

      const data = await resp.json();
      const text = extractResponsesText(data);
      if (!text) {
        throw new HttpsError("internal", "No content returned from OpenAI (responses).");
      }

      return { ok: true, text, model };
    } catch (e: any) {
      if (e instanceof HttpsError) throw e;
      throw new HttpsError("internal", `OpenAI call failed: ${e?.message || String(e)}`);
    }
  }
);
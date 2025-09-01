// functions/src/index.ts
import * as admin from "firebase-admin";
import { onCall, HttpsError, CallableRequest, onRequest } from "firebase-functions/v2/https";
import { logger } from "firebase-functions/v2";
import * as crypto from "crypto";

// For legacy Firebase functions:config() support (optional)
let legacyConfig: any = {};
try {
  // eslint-disable-next-line @typescript-eslint/no-var-requires
  legacyConfig = require("firebase-functions").config?.() ?? {};
} catch {
  legacyConfig = {};
}

admin.initializeApp();
const db = admin.firestore();

/** -------------------- RevenueCat config & helpers -------------------- */
type Tier = "free" | "plus" | "pro";
const TIER_RANK: Record<Tier, number> = { free: 0, pro: 1, plus: 2 }; // plus > pro > free

/** Read RC config from env or legacy functions:config(). */
function getRevenueCatConfig() {
  const authToken =
    process.env.REVENUECAT_WEBHOOK_AUTH || legacyConfig?.revenuecat?.webhook_auth;

  const signingSecret =
    process.env.REVENUECAT_SIGNING_SECRET || legacyConfig?.revenuecat?.signing_secret;

  // Secret API key for REST (server only)
  const secretApiKey =
    process.env.REVENUECAT_SECRET_API_KEY || legacyConfig?.revenuecat?.secret_api_key;

  // Entitlement IDs → tiers (override if you rename in RC)
  const ENTITLEMENT_PLUS =
    process.env.ENTITLEMENT_PLUS || legacyConfig?.revenuecat?.entitlement_plus || "Plus subscription";
  const ENTITLEMENT_PRO =
    process.env.ENTITLEMENT_PRO || legacyConfig?.revenuecat?.entitlement_pro || "Pro subscription";

  if (!authToken) {
    logger.warn("[RevenueCat] REVENUECAT_WEBHOOK_AUTH not set. Webhook will reject.");
  }
  return { authToken, signingSecret, secretApiKey, ENTITLEMENT_PLUS, ENTITLEMENT_PRO };
}

function mapEntitlementsToTier(
  ids: string[] | null | undefined,
  cfg: ReturnType<typeof getRevenueCatConfig>
): Tier {
  const set = new Set((ids ?? []).map((s) => s?.trim().toLowerCase()).filter(Boolean));
  if (set.has(cfg.ENTITLEMENT_PLUS.toLowerCase())) return "plus";
  if (set.has(cfg.ENTITLEMENT_PRO.toLowerCase())) return "pro";
  return "free";
}

function pickFirebaseUidFromRC(appUserId: string, aliases?: string[]): string | null {
  // Best practice: RevenueCat App User ID === Firebase UID.
  const isAnon = appUserId?.startsWith("$RCAnonymousID");
  if (!isAnon && appUserId) return appUserId;
  const candidate = (aliases ?? []).find((a) => !a.startsWith("$RCAnonymousID:"));
  return candidate ?? null;
}

function constantTimeEqual(a: string, b: string): boolean {
  const A = Buffer.from(a);
  const B = Buffer.from(b);
  if (A.length !== B.length) return false;
  return crypto.timingSafeEqual(A, B);
}

/** Verify optional HMAC signature when provided by RC (Authorization header is primary). */
function verifyOptionalHmac(rawBody: Buffer | undefined, headerSig: string | undefined, secret: string | undefined): boolean {
  if (!rawBody || !headerSig || !secret) return true;
  try {
    const computed = crypto.createHmac("sha256", secret).update(rawBody).digest("hex");
    return constantTimeEqual(computed, headerSig.trim());
  } catch (e) {
    logger.error("[RevenueCat] HMAC verification error", e);
    return false;
  }
}

/** -------------------- Existing OpenAI config & helpers -------------------- */
/** Resolve OpenAI runtime config (supports both env and legacy functions:config). */
function getOpenAIConfig() {
  const key =
    process.env.OPENAI_API_KEY ||
    legacyConfig?.openai?.key;

  const model =
    process.env.OPENAI_MODEL ||
    legacyConfig?.openai?.model ||
    "gpt-4o-mini";

  const systemPrompt =
    process.env.OPENAI_SYSTEM_PROMPT ||
    legacyConfig?.openai?.systemprompt ||
    "You are a helpful assistant.";

  if (!key) {
    throw new HttpsError("failed-precondition", "Missing OpenAI API key.");
  }
  return { key, model, systemPrompt };
}

/** -------------------- Period helpers -------------------- */
/** Return current monthly period key in UTC, e.g. "2025-08". */
function periodKeyNow(): string {
  const now = new Date();
  const y = now.getUTCFullYear();
  const m = String(now.getUTCMonth() + 1).padStart(2, "0");
  return `${y}-${m}`;
}

/** Build a cycle period key: "planId:YYYY-MM-DDTHH:mm:ssZ" based on cycleStart. */
function cycleKey(planId: string, start: Date): string {
  return `${planId}:${start.toISOString()}`;
}

/** Load limits from /plans/{planId} (messagesPerMonth + filesPerMonth). */
async function fetchPlanLimits(planId: string): Promise<{ messages: number; files: number; combined: number }> {
  const planSnap = await db.collection("plans").doc(planId).get();
  if (!planSnap.exists) {
    return { messages: 0, files: 0, combined: 0 };
  }
  const msgsRaw = planSnap.get("messagesPerMonth");
  const filesRaw = planSnap.get("filesPerMonth");
  const messages = Number.isFinite(Number(msgsRaw)) ? Number(msgsRaw) : 0;
  const files = Number.isFinite(Number(filesRaw)) ? Number(filesRaw) : 0;
  return { messages, files, combined: Math.max(0, messages + files) };
}

/** -------------------- User usage scaffolding -------------------- */
/** Ensure user doc exists. For FREE only: ensure monthly usage bucket. Paid cycles are controlled by RC events. */
async function ensureUserAndUsage(uid: string): Promise<void> {
  const uRef = db.collection("users").doc(uid);
  const snap = await uRef.get();

  if (!snap.exists) {
    await uRef.set(
      { plan: "free", planLimits: { monthlyTotal: 20 } },
      { merge: true }
    );
  }

  const fresh = (await uRef.get()).data();
  const plan = (fresh?.plan as string | undefined)?.trim().toLowerCase() as Tier | undefined;

  // Only scaffold monthly buckets for free users
  if (plan === "free" || !plan) {
    const nowKey = periodKeyNow();
    const usage = fresh?.usage as
      | { periodKey?: string; messages?: number; uploads?: number; total?: number }
      | undefined;
    if (!usage || usage.periodKey !== nowKey) {
      await uRef.set(
        {
          usage: {
            periodKey: nowKey,
            messages: 0,
            uploads: 0,
            total: 0,
            periodStart: admin.firestore.FieldValue.serverTimestamp(),
            periodEnd: null,
            cycleStart: null,
            cycleEnd: null,
            limitSnapshot: null,
            tierAtStart: "free",
            lastResetReason: "monthly_free",
          },
        },
        { merge: true }
      );
    }
  }
}

/** Fetch enforced per-period limit.
 * For paid tiers: prefer usage.limitSnapshot.combined, else /plans/{planId}, else fallback legacy (20).
 * For free tier: keep legacy or /plans('free') if present.
 */
async function getMonthlyLimit(
  uid: string,
  tx?: FirebaseFirestore.Transaction
): Promise<number> {
  const uRef = db.collection("users").doc(uid);
  const metaRef = uRef.collection("meta").doc("meta");

  const userSnap = tx ? await tx.get(uRef) : await uRef.get();
  const userData = userSnap.data() || {};

  // If we have a cycle snapshot (paid), use it
  const usage = (userData["usage"] as any) || {};
  const limitSnap = usage?.limitSnapshot as { combined?: number } | undefined;
  if (limitSnap && Number.isFinite(Number(limitSnap.combined))) {
    return Number(limitSnap.combined);
  }

  // Else, figure planId and read /plans
  let rawPlanId: string | undefined;
  if (tx) {
    const metaSnap = await tx.get(metaRef);
    rawPlanId = metaSnap.exists ? (metaSnap.get("planId") as string | undefined) : undefined;
  } else {
    const metaSnap = await metaRef.get();
    rawPlanId = metaSnap.exists ? (metaSnap.get("planId") as string | undefined) : undefined;
  }
  const planId = (rawPlanId ?? "free").trim().toLowerCase();

  const planRef = db.collection("plans").doc(planId);
  const planSnap = tx ? await tx.get(planRef) : await planRef.get();

  if (planSnap.exists) {
    const msgsRaw = planSnap.get("messagesPerMonth");
    const filesRaw = planSnap.get("filesPerMonth");
    const msgs = Number.isFinite(Number(msgsRaw)) ? Number(msgsRaw) : 0;
    const files = Number.isFinite(Number(filesRaw)) ? Number(filesRaw) : 0;
    const combined = msgs + files;
    if (combined > 0) return combined;
  }

  // fallback to legacy field or 20
  const legacy = (userSnap.get("planLimits") as { monthlyTotal?: number }) ?? {};
  const monthlyTotal = Number(legacy.monthlyTotal ?? 20);
  return Number.isFinite(monthlyTotal) ? monthlyTotal : 20;
}

/** Reset helpers */
async function startPaidCycle(uid: string, planId: Tier, expiresAtMs: number | null, reason: string) {
  const uRef = db.collection("users").doc(uid);
  const limits = await fetchPlanLimits(planId);
  const start = new Date();
  const cycleEnd =
    expiresAtMs && Number.isFinite(expiresAtMs) ? admin.firestore.Timestamp.fromMillis(expiresAtMs) : null;

  await uRef.set(
    {
      usage: {
        periodKey: cycleKey(planId, start),
        messages: 0,
        uploads: 0,
        total: 0,
        cycleStart: admin.firestore.Timestamp.fromDate(start),
        cycleEnd,
        limitSnapshot: { ...limits },
        tierAtStart: planId,
        lastResetReason: reason,
      },
    },
    { merge: true }
  );
}

async function resetToFreeMonthly(uid: string, reason: string) {
  const uRef = db.collection("users").doc(uid);
  const nowKey = periodKeyNow();
  await uRef.set(
    {
      usage: {
        periodKey: nowKey,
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
}

/** -------------------- RevenueCat → Firebase writers -------------------- */
async function applyPlanForUser(uid: string, tier: Tier, payload: {
  entitlement_ids?: string[] | null;
  store?: string | null;
  expiration_at_ms?: number | null;
  type?: string | null;
  billing_issue?: boolean;
  app_user_id?: string;
  rc_event_id?: string;
}) {
  const uRef = db.collection("users").doc(uid);
  const metaRef = uRef.collection("meta").doc("meta");

  const expiresAt = payload.expiration_at_ms ? new Date(payload.expiration_at_ms) : null;

  const planObj = {
    tier,
    isActive: tier !== "free",
    entitlementIds: (payload.entitlement_ids ?? []) as string[],
    store: (payload.store ?? "unknown").toString().toLowerCase(),
    expiresAt: expiresAt ? admin.firestore.Timestamp.fromDate(expiresAt) : null,
    willCancelAt: null as admin.firestore.Timestamp | null,
    billingIssue: !!payload.billing_issue,
    source: "revenuecat",
    rc: {
      appUserId: payload.app_user_id ?? uid,
      lastEventId: payload.rc_event_id ?? "",
      lastEventAt: admin.firestore.FieldValue.serverTimestamp(),
    },
  };

  await uRef.set({ plan: tier, planDetails: planObj }, { merge: true });
  await metaRef.set({ planId: tier }, { merge: true });

  try {
    const user = await admin.auth().getUser(uid);
    const existing = user.customClaims || {};
    if (existing["plan"] !== tier) {
      await admin.auth().setCustomUserClaims(uid, { ...existing, plan: tier });
    }
  } catch (e) {
    logger.error("[RevenueCat] Failed to set custom claims", { uid, error: e });
  }
}

/** Idempotency guard based on RevenueCat event.id */
async function alreadyProcessed(eventId: string): Promise<boolean> {
  const doc = await db.collection("webhookEvents").doc(eventId).get();
  return doc.exists;
}
async function markProcessed(eventId: string, summary: Record<string, any>) {
  await db.collection("webhookEvents").doc(eventId).set(
    {
      processedAt: admin.firestore.FieldValue.serverTimestamp(),
      ...summary,
    },
    { merge: true }
  );
}

/** Decide and apply cycle reset behavior based on RC event semantics. */
async function handleCycleTransition(uid: string, prevTier: Tier, nextTier: Tier, expiresAtMs: number | null, typeUpper: string, billingIssue: boolean) {
  // Billing issue (Option B): restrict immediately, DO NOT reset usage.
  if (billingIssue) {
    // Nothing to do here besides the planDetails.billingIssue flag (set in applyPlanForUser).
    return;
  }

  // Expiration or free state → reset to free monthly
  if (typeUpper === "EXPIRATION" || TIER_RANK[nextTier] === TIER_RANK["free"]) {
    await resetToFreeMonthly(uid, "expiration");
    return;
  }

  // Initial purchase / renewal → start new paid cycle now.
  if (typeUpper === "INITIAL_PURCHASE" || typeUpper === "RENEWAL") {
    await startPaidCycle(uid, nextTier, expiresAtMs, typeUpper.toLowerCase());
    return;
  }

  // Product change → figure upgrade vs downgrade by rank.
  if (typeUpper === "PRODUCT_CHANGE") {
    const prevRank = TIER_RANK[prevTier];
    const nextRank = TIER_RANK[nextTier];
    if (nextRank > prevRank) {
      // UPGRADE: grant immediately and reset usage now.
      await startPaidCycle(uid, nextTier, expiresAtMs, "upgrade");
    } else if (nextRank < prevRank) {
      // DOWNGRADE: schedule at boundary (keep entitlements until RC flips).
      const uRef = db.collection("users").doc(uid);
      await uRef.set(
        { planDetails: { willCancelAt: null }, meta: {} },
        { merge: true }
      );
      const metaRef = uRef.collection("meta").doc("meta");
      await metaRef.set({ willDowngradeTo: nextTier }, { merge: true });
      // No reset now.
    }
    return;
  }

  // REST_SYNC or other: if tier changed and it's an upgrade, reset; if renewed (expiresAt advanced), also reset.
  if (typeUpper === "REST_SYNC") {
    const prevRank = TIER_RANK[prevTier];
    const nextRank = TIER_RANK[nextTier];
    if (nextRank > prevRank) {
      await startPaidCycle(uid, nextTier, expiresAtMs, "upgrade");
    } else if (nextRank === prevRank && nextTier !== "free") {
      // If expiry moved forward (renewal), a startPaidCycle is fine.
      await startPaidCycle(uid, nextTier, expiresAtMs, "renewal_sync");
    }
  }
}

/** -------------------- RevenueCat Webhook (HTTP) -------------------- */
export const revenuecatWebhook = onRequest(
  { region: "us-central1", timeoutSeconds: 15, memory: "256MiB" },
  async (req, res) => {
    const cfg = getRevenueCatConfig();

    if (req.method !== "POST") {
      res.status(405).send("Method Not Allowed");
      return;
    }

    // Primary: Authorization: Bearer <token>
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

    // Optional secondary: HMAC if provided
    const sigHeader =
      (req.headers["x-revenuecat-signature"] as string | undefined) ||
      (req.headers["x-revcat-signature"] as string | undefined);
    const okHmac = verifyOptionalHmac(req.rawBody as Buffer | undefined, sigHeader, cfg.signingSecret);
    if (!okHmac) {
      logger.warn("[RevenueCat] HMAC signature verification failed.");
      res.status(401).send("Unauthorized");
      return;
    }

    const body = req.body as {
      event?: {
        id?: string;
        type?: string;
        app_user_id?: string;
        aliases?: string[];
        entitlement_id?: string | null;
        entitlement_ids?: string[] | null;
        expiration_at_ms?: number | null;
        store?: string | null;
        environment?: string | null;
        billing_issues_detected_at?: number | null;
        cancellation_reason?: string | null;
      };
      api_version?: string;
    };

    const ev = body?.event || {};
    const eventId = (ev.id || "").toString();
    if (!eventId) {
      logger.warn("[RevenueCat] Missing event.id");
      res.status(400).send("Bad Request");
      return;
    }

    if (await alreadyProcessed(eventId)) {
      res.status(200).send({ ok: true, duplicate: true });
      return;
    }

    const rawAppUserId = (ev.app_user_id || "").toString();
    const uid = pickFirebaseUidFromRC(rawAppUserId, ev.aliases);
    if (!uid) {
      await markProcessed(eventId, { status: "skipped_no_uid", app_user_id: rawAppUserId });
      logger.warn("[RevenueCat] Could not resolve Firebase UID from app_user_id/aliases", {
        app_user_id: rawAppUserId,
        aliases: ev.aliases,
      });
      res.status(200).send({ ok: true, skipped: "no-uid" });
      return;
    }

    const cfgTier = mapEntitlementsToTier(
      ev.entitlement_ids ?? (ev.entitlement_id ? [ev.entitlement_id] : []),
      cfg
    );

    const typeUpper = (ev.type || "").toUpperCase();
    const billingIssue = !!ev.billing_issues_detected_at || typeUpper === "BILLING_ISSUE";
    const expired = typeUpper === "EXPIRATION";

    // Read previous tier for upgrade/downgrade logic
    const prevSnap = await db.collection("users").doc(uid).get();
    const prevTier = ((prevSnap.get("plan") as string) || "free").trim().toLowerCase() as Tier;

    const finalTier: Tier = expired ? "free" : cfgTier;

    // Write plan details (claims, meta)
    await applyPlanForUser(uid, finalTier, {
      entitlement_ids: ev.entitlement_ids ?? (ev.entitlement_id ? [ev.entitlement_id] : []),
      store: ev.store ?? null,
      expiration_at_ms: ev.expiration_at_ms ?? null,
      type: typeUpper,
      billing_issue: billingIssue,
      app_user_id: rawAppUserId,
      rc_event_id: eventId,
    });

    // Apply cycle transitions & resets as needed
    await handleCycleTransition(
      uid,
      prevTier,
      finalTier,
      ev.expiration_at_ms ?? null,
      typeUpper,
      billingIssue
    );

    await markProcessed(eventId, {
      status: "applied",
      uid,
      type: typeUpper,
      finalTier,
      env: ev.environment ?? null,
    });

    res.status(200).send({ ok: true });
  }
);

/** -------------------- RevenueCat REST pull (for instant post-purchase sync) -------------------- */

type RCEntitlementInfo = {
  expires_date?: string | null;
  product_identifier?: string | null;
  store?: string | null;
  unsubscribe_detected_at?: string | null;
  billing_issues_detected_at?: string | null;
};

async function fetchRevenueCatSubscriber(appUserId: string, secretApiKey: string) {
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
  return (await resp.json()) as {
    subscriber?: {
      entitlements?: Record<string, RCEntitlementInfo>;
      original_app_user_id?: string;
      aliases?: string[];
    };
  };
}

function activeEntitlementIds(entMap: Record<string, RCEntitlementInfo> | undefined | null): string[] {
  if (!entMap) return [];
  const now = Date.now();
  const active: string[] = [];
  for (const [name, info] of Object.entries(entMap)) {
    const exp = info?.expires_date ? Date.parse(info.expires_date) : NaN;
    // active if no expiry or expiry in future
    if (!Number.isFinite(exp) || exp > now) {
      active.push(name);
    }
  }
  return active;
}

/** Callable: refresh plan immediately after a successful purchase */
export const refreshPlanFromRevenueCat = onCall<{}>(
  { region: "us-central1", timeoutSeconds: 15, memory: "256MiB" },
  async (request: CallableRequest<{}>) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const cfg = getRevenueCatConfig();
    if (!cfg.secretApiKey) {
      throw new HttpsError("failed-precondition", "Missing REVENUECAT_SECRET_API_KEY");
    }

    // App User ID == Firebase UID (we logIn(uid) on the client)
    const data = await fetchRevenueCatSubscriber(uid, cfg.secretApiKey);

    const entIds = activeEntitlementIds(data.subscriber?.entitlements);
    const nextTier = mapEntitlementsToTier(entIds, cfg);

    // Choose first active entitlement to enrich payload (optional)
    const firstEnt = entIds[0];
    const entInfo = firstEnt ? data.subscriber?.entitlements?.[firstEnt] : undefined;
    const expMs = entInfo?.expires_date ? Date.parse(entInfo.expires_date) : null;
    const billingIssue = !!entInfo?.billing_issues_detected_at;

    // Read previous tier to decide upgrade/downgrade
    const prevSnap = await db.collection("users").doc(uid).get();
    const prevTier = ((prevSnap.get("plan") as string) || "free").trim().toLowerCase() as Tier;

    await applyPlanForUser(uid, nextTier, {
      entitlement_ids: entIds,
      store: entInfo?.store ?? null,
      expiration_at_ms: expMs && Number.isFinite(expMs) ? expMs : null,
      type: "REST_SYNC",
      billing_issue: billingIssue,
      app_user_id: uid,
      rc_event_id: `rest-${Date.now()}`,
    });

    await handleCycleTransition(uid, prevTier, nextTier, expMs ?? null, "REST_SYNC", billingIssue);

    return { ok: true, tier: nextTier, entitlements: entIds };
  }
);

/* ---------------------- CREATE CHAT (callable) ---------------------- */
type CreateChatData = { title?: string };
type CreateChatResult = { ok: true; chatId: string };

export const createChat = onCall<CreateChatData>(
  { region: "us-central1" },
  async (request: CallableRequest<CreateChatData>): Promise<CreateChatResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    // Ensure user scaffold exists (safe if already present)
    await ensureUserAndUsage(uid);

    const t = (request.data?.title ?? "New chat").toString().trim();
    const title = t.length === 0 ? "New chat" : t.substring(0, 120);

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

/* ---------------------- SEND USER MESSAGE (callable) ---------------------- */
type SendMessageData = { chatId?: string; text?: string; filesCount?: number };
type SendMessageResult = {
  ok: true;
  messageId: string;
  newTotal: number;
  monthlyLimit: number;
};

export const sendMessage = onCall<SendMessageData>(
  { region: "us-central1" },
  async (
    request: CallableRequest<SendMessageData>
  ): Promise<SendMessageResult> => {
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

    await ensureUserAndUsage(uid);

    return db.runTransaction(async (tx) => {
      const userDoc = await tx.get(uRef);
      const userData = userDoc.data() || {};
      const plan = ((userData["plan"] as string) || "free").trim().toLowerCase() as Tier;

      // Block usage on billing issue (Option B) when not free.
      const billingIssue = !!(userData["planDetails"]?.billingIssue);
      if (plan !== "free" && billingIssue) {
        throw new HttpsError("failed-precondition", "Billing issue detected. Please update your payment method.");
      }

      // plan limit (cycle-aware)
      const monthlyLimit = await getMonthlyLimit(uid, tx);

      const usage =
        (userDoc.get("usage") as
          | { periodKey?: string; messages?: number; uploads?: number; total?: number; cycleEnd?: admin.firestore.Timestamp | null }
          | undefined) ?? undefined;

      // If paid cycle present and expired, you can optionally block or zero; we rely on RC webhook to flip plan.
      let messages = 0;
      let uploads = 0;
      let total = 0;
      let periodKey = usage?.periodKey || (plan === "free" ? periodKeyNow() : "cycle");

      if (usage) {
        messages = Number(usage.messages || 0);
        uploads = Number(usage.uploads || 0);
        total = Number(usage.total || 0);
        if (typeof usage.periodKey === "string") periodKey = usage.periodKey;
      }

      const increment = 1 + filesCount; // message + N uploads in this action
      const newTotal = total + increment;

      if (newTotal > monthlyLimit) {
        throw new HttpsError("resource-exhausted", "Quota exceeded for your current period.");
      }

      // write user message
      const newMsgRef = msgsRef.doc();
      tx.set(newMsgRef, {
        id: newMsgRef.id,
        text,
        isUser: true,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // update chat meta
      tx.set(
        chatRef,
        {
          lastMessage: text,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      // update usage
      tx.set(
        uRef,
        {
          usage: {
            periodKey,
            messages: messages + 1,
            uploads: uploads + filesCount,
            total: newTotal,
          },
        },
        { merge: true }
      );

      return { ok: true, messageId: newMsgRef.id, newTotal, monthlyLimit };
    });
  }
);

/* ---------------------- ADD ASSISTANT MESSAGE (callable) ---------------------- */
type AssistantMessageData = { chatId?: string; text?: string };
type AssistantMessageResult = { ok: true; messageId: string };

export const addAssistantMessage = onCall<AssistantMessageData>(
  { region: "us-central1" },
  async (
    request: CallableRequest<AssistantMessageData>
  ): Promise<AssistantMessageResult> => {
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
      {
        lastMessage: text,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );

    return { ok: true, messageId: newMsgRef.id };
  }
);

/* ---------------------- CALL OPENAI (callable) ---------------------- */
/**
 * Accepts either:
 *  - messages: Array<{ role: 'system'|'user'|'assistant', content: string }>
 *  - userPrompt: string  (wrapped as a single user message)
 * Always prepends the server-side system prompt and uses server-side model.
 */
type Role = "system" | "user" | "assistant";
type CallOpenAIData =
  | { messages?: Array<{ role: Role; content: string }>; userPrompt?: string }
  | { userPrompt?: string; messages?: Array<{ role: Role; content: string }> };
type CallOpenAIResult = { ok: true; text: string; model: string };

export const callOpenAI = onCall<CallOpenAIData>(
  { region: "us-central1", timeoutSeconds: 60, memory: "256MiB" },
  async (request: CallableRequest<CallOpenAIData>): Promise<CallOpenAIResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const { key, model, systemPrompt } = getOpenAIConfig();

    // Build message list
    const incoming: Array<{ role: Role; content: string }> = [];

    // Prefer structured messages if provided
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

    // Also support a single userPrompt string
    const userPrompt = (request.data as any)?.userPrompt;
    if (typeof userPrompt === "string" && userPrompt.trim().length > 0) {
      incoming.push({ role: "user", content: userPrompt.trim() });
    }

    if (incoming.length === 0) {
      throw new HttpsError("invalid-argument", "Provide messages[] or userPrompt.");
    }

    const messages = [{ role: "system" as Role, content: systemPrompt }, ...incoming];

    try {
      const resp = await fetch("https://api.openai.com/v1/chat/completions", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${key}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          model,
          messages,
          max_tokens: 500,
          temperature: 0.7,
        }),
      });

      if (!resp.ok) {
        const errText = await resp.text().catch(() => "");
        throw new HttpsError(
          "internal",
          `OpenAI error: ${resp.status} ${resp.statusText} ${errText}`.trim()
        );
      }

      const data = (await resp.json()) as {
        choices?: Array<{ message?: { content?: string } }>;
      };

      const text = data?.choices?.[0]?.message?.content ?? "";
      if (!text) throw new HttpsError("internal", "No content returned from OpenAI.");

      return { ok: true, text, model };
    } catch (e: any) {
      if (e instanceof HttpsError) throw e;
      throw new HttpsError("internal", `OpenAI call failed: ${e?.message || e}`);
    }
  }
);
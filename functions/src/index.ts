// functions/src/index.ts
import * as admin from "firebase-admin";
import { onCall, HttpsError, CallableRequest, onRequest } from "firebase-functions/v2/https";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { logger } from "firebase-functions/v2";
import * as crypto from "crypto";
import OpenAI, {
  APIConnectionError,
  APIConnectionTimeoutError,
  APIError as OpenAIAPIError,
  APIUserAbortError,
  RateLimitError,
} from "openai";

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
type Role = "system" | "user" | "assistant";
type ChatAiStatus = "idle" | "queued" | "running" | "failed";
type RunStatus = "running" | "completed" | "failed";
type UploadedClientFile = { filename: string; base64: string };
type StoredChatFile = {
  fileNo: number;
  fileId: string;
  bytesLength: number;
  storagePath: string;
  filename: string;
  contentType: string;
};
const OPENAI_STREAM_TIMEOUT_MS = 500_000;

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
  const model = process.env.OPENAI_MODEL || legacyConfig?.openai?.model || "gpt-5.4";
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

function sanitizeFilename(name: string): string {
  return name.replace(/[^\w.\- ]+/g, "_").slice(0, 200);
}
function contentTypeFromFilename(name: string): string {
  const ext = name.toLowerCase().split(".").pop() || "";
  const map: Record<string, string> = {
    pdf: "application/pdf",
    png: "image/png",
    jpg: "image/jpeg",
    jpeg: "image/jpeg",
    gif: "image/gif",
    webp: "image/webp",
    bmp: "image/bmp",
    tif: "image/tiff",
    tiff: "image/tiff",
    txt: "text/plain",
    csv: "text/csv",
    md: "text/markdown",
  };
  return map[ext] || "application/octet-stream";
}

function isBusyAiStatus(value: unknown): boolean {
  const status = (value || "").toString().trim().toLowerCase();
  return status === "queued" || status === "running";
}

function normalizeIncomingMessages(
  messages: Array<{ role: Role; content: string }> | undefined,
  userPrompt: unknown
): Array<{ role: Role; content: string }> {
  const incoming: Array<{ role: Role; content: string }> = [];

  if (Array.isArray(messages) && messages.length > 0) {
    for (const m of messages) {
      if (m && typeof m.role === "string" && typeof m.content === "string") {
        const role = (m.role as string).toLowerCase() as Role;
        if (role === "user" || role === "assistant") {
          incoming.push({ role, content: m.content });
        }
      }
    }
  }

  if (typeof userPrompt === "string" && userPrompt.trim().length > 0) {
    incoming.push({ role: "user", content: userPrompt.trim() });
  }

  return incoming;
}

async function persistAndUploadFile(
  uid: string,
  chatId: string,
  f: UploadedClientFile,
  fileNo: number,
  key: string
): Promise<StoredChatFile> {
  const safeName = sanitizeFilename(f.filename || `file-${fileNo}`);
  const contentType = contentTypeFromFilename(safeName);
  const bytes = Buffer.from(f.base64, "base64");

  const storagePath = `uploads/${uid}/chats/${chatId}/${fileNo}/${safeName}`;
  const bucket = admin.storage().bucket();
  await bucket.file(storagePath).save(bytes, {
    resumable: false,
    contentType,
    metadata: {
      metadata: { uid, chatId, fileNo: String(fileNo), filename: safeName },
      cacheControl: "private, max-age=0, no-transform",
    },
  });

  const form = new FormData();
  form.append("purpose", "assistants");
  const blob = new Blob([bytes]);
  form.append("file", blob, safeName);

  const r = await fetch("https://api.openai.com/v1/files", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}` },
    body: form as any,
  });
  if (!r.ok) {
    const t = await r.text().catch(() => "");
    throw new HttpsError("internal", `OpenAI files upload failed (${r.status}): ${t.slice(0, 1000)}`);
  }

  const j = await r.json();
  const fid = (j?.id || "").toString();
  if (!fid) throw new HttpsError("internal", "OpenAI files upload returned no file id.");

  return { fileNo, fileId: fid, bytesLength: bytes.length, storagePath, filename: safeName, contentType };
}

async function cleanupUploadedFiles(uploaded: StoredChatFile[]): Promise<void> {
  if (uploaded.length === 0) return;
  const bucket = admin.storage().bucket();
  await Promise.all(
    uploaded.map(async (file) => {
      try {
        await bucket.file(file.storagePath).delete({ ignoreNotFound: true });
      } catch (e) {
        logger.warn("[cleanupUploadedFiles] Failed to delete storage object", {
          storagePath: file.storagePath,
          error: (e as any)?.message || String(e),
        });
      }
    })
  );
}

async function uploadFilesForChat(
  uid: string,
  chatId: string,
  files: UploadedClientFile[],
  reservedStart: number,
  key: string
): Promise<StoredChatFile[]> {
  if (files.length === 0) return [];

  const uploaded: StoredChatFile[] = [];
  try {
    for (let i = 0; i < files.length; i++) {
      uploaded.push(await persistAndUploadFile(uid, chatId, files[i], reservedStart + i, key));
    }
    return uploaded;
  } catch (e) {
    await cleanupUploadedFiles(uploaded);
    if (e instanceof HttpsError) throw e;
    throw new HttpsError("internal", `File persistence/upload failed: ${(e as any)?.message || String(e)}`);
  }
}

async function indexUploadedFiles(
  uid: string,
  chatId: string,
  uploaded: StoredChatFile[]
): Promise<void> {
  if (uploaded.length === 0) return;

  const batch = db.batch();
  for (const file of uploaded) {
    const fRef = db
      .collection("users").doc(uid)
      .collection("chats").doc(chatId)
      .collection("files").doc(String(file.fileNo));

    batch.set(
      fRef,
      {
        fileNo: file.fileNo,
        filename: file.filename,
        contentType: file.contentType,
        size: file.bytesLength,
        storagePath: file.storagePath,
        openaiFileId: file.fileId,
        uploadedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );
  }

  const metaRef = db
    .collection("users").doc(uid)
    .collection("chats").doc(chatId)
    .collection("meta").doc("files");

  batch.set(
    metaRef,
    {
      lastUploadedAt: admin.firestore.FieldValue.serverTimestamp(),
      lastFileIds: uploaded.map((file) => file.fileId),
    },
    { merge: true }
  );

  await batch.commit();
}

async function loadChatTurns(
  uid: string,
  chatId: string | null,
  incoming: Array<{ role: Role; content: string }>
): Promise<Array<{ role: Role; content: string }>> {
  if (!chatId) return incoming;

  const msgsSnap = await db
    .collection("users").doc(uid)
    .collection("chats").doc(chatId)
    .collection("messages")
    .orderBy("createdAt", "asc")
    .limitToLast(30)
    .get();

  return msgsSnap.docs.map((d: FirebaseFirestore.QueryDocumentSnapshot) => {
    const m = d.data() as any;
    return {
      role: (m.isUser ? "user" : "assistant") as Role,
      content: (m.text || "").toString(),
    };
  });
}

async function loadPersistentFileIds(uid: string, chatId: string | null): Promise<string[]> {
  if (!chatId) return [];

  const filesSnap = await db
    .collection("users").doc(uid)
    .collection("chats").doc(chatId)
    .collection("files")
    .get();

  return filesSnap.docs
    .map((d: FirebaseFirestore.QueryDocumentSnapshot) => {
      const fid = d.get("openaiFileId") as string | undefined;
      return fid ? String(fid) : "";
    })
    .filter((s: string) => !!s);
}

function extractResponsesText(data: any): string {
  if (typeof data?.output_text === "string" && data.output_text.trim()) {
    return data.output_text.trim();
  }
  const firstMsg = Array.isArray(data?.output) ? data.output.find((x: any) => x?.type === "message") : null;
  const parts = Array.isArray(firstMsg?.content) ? firstMsg.content : [];
  const texts = parts
    .map((c: any) => c?.text || c?.output_text || c?.input_text)
    .filter((t: any) => typeof t === "string" && t.trim().length > 0);
  return texts.join("\n").trim();
}

function mapOpenAIErrorStatusToHttpsCode(status: number | undefined, message: string): HttpsErrorCodeLite {
  if (status === 401 || status === 403) return "permission-denied";
  if (status === 404 || /model.*not.*found/i.test(message)) return "failed-precondition";
  if (status === 429) return "resource-exhausted";
  if (typeof status === "number" && status >= 500) return "unavailable";
  if (typeof status === "number" && status >= 400) return "invalid-argument";
  return "unknown";
}

function truncateLogValue(value: unknown, max = 1500): string {
  if (typeof value !== "string") return "";
  return value.length > max ? value.slice(0, max) : value;
}

function toOpenAITransportHttpsError(
  error: unknown,
  context: {
    timedOut: boolean;
    durationMs: number;
    partialTextLength: number;
  }
): HttpsError {
  if (error instanceof HttpsError) return error;

  if (context.timedOut || error instanceof APIConnectionTimeoutError) {
    return new HttpsError(
      "deadline-exceeded",
      `OpenAI streaming request timed out after ${context.durationMs}ms.`
    );
  }

  if (error instanceof RateLimitError) {
    return new HttpsError("resource-exhausted", error.message || "OpenAI rate limit exceeded.");
  }

  if (error instanceof APIUserAbortError) {
    return new HttpsError("cancelled", error.message || "OpenAI streaming request was aborted.");
  }

  if (error instanceof APIConnectionError) {
    const causeMessage = truncateLogValue((error as any)?.cause?.message);
    const message = truncateLogValue(error.message || causeMessage || "OpenAI connection failed.");
    return new HttpsError("unavailable", message || "OpenAI connection failed.");
  }

  if (error instanceof OpenAIAPIError) {
    const status = error.status;
    const message = truncateLogValue(error.message || JSON.stringify(error.error || {}));
    return new HttpsError(mapOpenAIErrorStatusToHttpsCode(status, message), message || "OpenAI request failed.");
  }

  return new HttpsError(
    "internal",
    truncateLogValue((error as any)?.message || String(error) || "OpenAI request failed.")
  );
}

async function requestOpenAIResponse(args: {
  uid: string;
  chatId?: string | null;
  incoming?: Array<{ role: Role; content: string }>;
  clientFiles?: UploadedClientFile[];
  reservedFileStart?: number | null;
  logTag: string;
}): Promise<{ ok: true; text: string; model: string }> {
  const { key, model, systemPrompt } = getOpenAIConfig();
  const chatId = (args.chatId || "").toString().trim() || null;
  const incoming = args.incoming ?? [];
  const clientFiles = args.clientFiles ?? [];

  if ((model || "").toLowerCase() !== "gpt-5.4") {
    throw new HttpsError(
      "failed-precondition",
      `This deployment is fixed to gpt-5.4. Current OPENAI_MODEL="${model}". Set OPENAI_MODEL=gpt-5.4 and redeploy.`
    );
  }

  if (clientFiles.length > 0 && !chatId) {
    throw new HttpsError("invalid-argument", "chatId is required when uploading files.");
  }

  let uploadedNow: StoredChatFile[] = [];
  if (clientFiles.length > 0) {
    if (!Number.isFinite(args.reservedFileStart) || Number(args.reservedFileStart) <= 0) {
      throw new HttpsError("internal", "Missing reserved file numbers for uploaded files.");
    }
    uploadedNow = await uploadFilesForChat(args.uid, chatId!, clientFiles, Number(args.reservedFileStart), key);
    await indexUploadedFiles(args.uid, chatId!, uploadedNow);
  }

  const turns = await loadChatTurns(args.uid, chatId, incoming);
  const allFileIds = Array.from(
    new Set<string>([
      ...(await loadPersistentFileIds(args.uid, chatId)),
      ...uploadedNow.map((u) => u.fileId),
    ])
  );

  const toContentPart = (role: Role, text: string) => {
    return { type: role === "assistant" ? "output_text" : "input_text", text };
  };

  const base: any[] = [
    { role: "developer", content: [{ type: "input_text", text: systemPrompt }] },
    ...turns.map((m) => ({
      role: m.role,
      content: [toContentPart(m.role, m.content)],
    })),
  ];

  if (allFileIds.length > 0) {
    for (let i = base.length - 1; i >= 0; i--) {
      if (base[i]?.role === "user") {
        const arr = Array.isArray(base[i].content) ? base[i].content : (base[i].content = []);
        for (const fid of allFileIds) {
          arr.push({ type: "input_file", file_id: fid });
        }
        break;
      }
    }
  }

  const startedAt = Date.now();
  let timedOut = false;
  let responseId = "";
  let partialTextLength = 0;
  let timeoutHandle: ReturnType<typeof setTimeout> | null = null;

  try {
    const client = new OpenAI({
      apiKey: key,
      timeout: OPENAI_STREAM_TIMEOUT_MS,
      maxRetries: 0,
    });
    const payload: any = {
      model,
      input: base,
      reasoning: { effort: "high", summary: "auto" },
      tools: [],
      store: true,
    };
    const textParts: string[] = [];
    const abortController = new AbortController();
    timeoutHandle = setTimeout(() => {
      timedOut = true;
      abortController.abort();
    }, OPENAI_STREAM_TIMEOUT_MS);

    const stream = client.responses.stream(payload, { signal: abortController.signal });
    stream.on("event", (event: any) => {
      const maybeResponseId = event?.response?.id;
      if (!responseId && typeof maybeResponseId === "string" && maybeResponseId.trim()) {
        responseId = maybeResponseId.trim();
      }
    });
    stream.on("response.output_text.delta", (event: any) => {
      const delta = typeof event?.delta === "string" ? event.delta : "";
      if (delta) {
        textParts.push(delta);
        partialTextLength += delta.length;
      }
    });

    const finalResponse = await stream.finalResponse();

    if (!responseId && typeof finalResponse?.id === "string") {
      responseId = finalResponse.id;
    }

    const streamedText = textParts.join("").trim();
    const text = streamedText || extractResponsesText(finalResponse);
    if (!text) throw new HttpsError("internal", "No content returned from OpenAI (responses).");

    logger.info(`[${args.logTag}] OpenAI stream completed`, {
      uid: args.uid,
      chatId,
      responseId: responseId || null,
      durationMs: Date.now() - startedAt,
      streamedTextLength: streamedText.length,
      finalTextLength: text.length,
    });

    return { ok: true, text, model };
  } catch (e: any) {
    const durationMs = Date.now() - startedAt;
    const normalizedError = toOpenAITransportHttpsError(e, {
      timedOut,
      durationMs,
      partialTextLength,
    });
    logger.error(`[${args.logTag}] Failed`, {
      uid: args.uid,
      chatId,
      responseId: responseId || null,
      timedOut,
      durationMs,
      partialTextLength,
      errorName: e?.name || null,
      error: e?.message || String(e),
      errorCode: e?.code || null,
      errorStatus: e?.status || null,
      errorType: e?.type || null,
      causeName: e?.cause?.name || null,
      causeMessage: truncateLogValue(e?.cause?.message),
      normalizedCode: normalizedError.code,
    });
    throw normalizedError;
  } finally {
    if (timeoutHandle) clearTimeout(timeoutHandle);
  }
}

function toUserSafeAiError(error: unknown): string {
  if (error instanceof HttpsError) {
    switch (error.code) {
      case "resource-exhausted":
        return "The assistant is rate limited right now. Please try again.";
      case "deadline-exceeded":
        return "The model took too long to finish on the server. Please try again.";
      case "unavailable":
        return "The assistant connection was interrupted. Please try again.";
      case "failed-precondition":
        if ((error.message || "").toLowerCase().includes("billing issue")) {
          return "Billing issue detected. Please check your account.";
        }
        return "The assistant could not complete this request. Please try again.";
      case "invalid-argument":
        return "The request could not be processed. Please review the input and try again.";
      default:
        return "The assistant failed to complete this request. Please try again.";
    }
  }

  return "The assistant failed to complete this request. Please try again.";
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
/* Identity & counters                                                 */
/* ------------------------------------------------------------------ */
// Allocate immutable userNo/handle exactly once; never reuse numbers.
async function ensureUserIdentity(uid: string): Promise<{ userNo: number; userHandle: string }> {
  const uRef = db.collection("users").doc(uid);
  const out = await db.runTransaction(async (tx) => {
    const uSnap = await tx.get(uRef);
    const hasNo = uSnap.exists && typeof uSnap.get("userNo") === "number";
    if (hasNo) {
      const userNo = uSnap.get("userNo") as number;
      const userHandle = (uSnap.get("userHandle") as string) || `user-${userNo}`;
      return { userNo, userHandle };
    }
    const countersRef = db.collection("meta").doc("counters");
    const cSnap = await tx.get(countersRef);
    const nextUserNo = Number(cSnap.get("nextUserNo") || 1);
    tx.set(countersRef, { nextUserNo: nextUserNo + 1 }, { merge: true });
    const userNo = nextUserNo;
    const userHandle = `user-${userNo}`;
    tx.set(
      uRef,
      {
        userNo,
        userHandle,
        userNoAssignedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );
    return { userNo, userHandle };
  });

  // Opportunistically attach email (outside tx to avoid retries)
  try {
    const rec = await admin.auth().getUser(uid);
    if (rec?.email) {
      await db.collection("users").doc(uid).set(
        {
          email: rec.email,
          emailLower: rec.email.toLowerCase(),
        },
        { merge: true }
      );
    }
  } catch {
    /* ignore */
  }
  return out;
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
  await ensureUserIdentity(uid);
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

  const planId: Tier = (plan === "plus" || plan === "pro") ? plan : "free";
  const p = await (tx ? tx.get(db.collection("plans").doc(planId)) : db.collection("plans").doc(planId).get());
  if (p.exists) {
    const m = Number(p.get("messagesPerMonth") ?? 0) || 0;
    const f = Number(p.get("filesPerMonth") ?? 0) || 0;
    return { messages: m, files: f };
  }

  return { messages: 20, files: 3 };
}

async function getEffectiveLimit(uid: string, tx?: FirebaseFirestore.Transaction): Promise<number> {
  const { messages, files } = await getEffectiveLimits(uid, tx);
  const sum = (Number(messages) || 0) + (Number(files) || 0);
  return sum > 0 ? sum : 20;
}

/* ------------------------------------------------------------------ */
/* Chat helpers                                                        */
/* ------------------------------------------------------------------ */
// (Old scan-based title kept as fallback reference)
async function computeNextChatTitle(uid: string): Promise<string> {
  const chatsSnap = await db.collection("users").doc(uid).collection("chats").get();
  let maxN = 0;
  chatsSnap.forEach((d: FirebaseFirestore.QueryDocumentSnapshot) => {
    const tit = (d.get("title") as string | undefined)?.toString() ?? "";
    const m = tit.match(/^(?:chat|plan)[\s-]?(\d+)$/i);
    if (m) {
      const n = parseInt(m[1], 10);
      if (Number.isFinite(n) && n > maxN) maxN = n;
    }
  });
  return `Plan-${maxN + 1}`;
}

/* ------------------------------------------------------------------ */
/* Chat related callables                                             */
/* ------------------------------------------------------------------ */
type CreateChatData = { title?: string };
type CreateChatResult = { ok: true; chatId: string; chatNo?: number; title?: string };

export const createChat = onCall<CreateChatData>(
  { region: "us-central1" },
  async (request: CallableRequest<CreateChatData>): Promise<CreateChatResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");
    await ensureUser(uid);

    const raw = (request.data?.title ?? "New plan").toString().trim();
    const needsAuto =
      raw.length === 0 || /^(?:new\s+chat|chat|new\s+plan|plan)$/i.test(raw);

    const uRef = db.collection("users").doc(uid);
    const chatRef = uRef.collection("chats").doc();

    // Allocate chatNo atomically and create the chat
    const result = await db.runTransaction(async (tx) => {
      const countersRef = uRef.collection("meta").doc("counters");
      const cSnap = await tx.get(countersRef);
      const nextChatNo = Number(cSnap.get("nextChatNo") || 1);
      tx.set(countersRef, { nextChatNo: nextChatNo + 1 }, { merge: true });

      const chatNo = nextChatNo;
      const title = needsAuto ? `Plan-${chatNo}` : raw.substring(0, 120);

      tx.set(chatRef, {
        id: chatRef.id,
        chatNo,
        title,
        lastMessage: "",
        aiStatus: "idle" as ChatAiStatus,
        activeTurn: null,
        activeUserMessageId: null,
        lastAiError: null,
        aiStartedAt: null,
        aiFinishedAt: null,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // Handy index to find chat id by number
      const indexRef = uRef.collection("meta").doc("index");
      tx.set(indexRef, { chatByNo: { [String(chatNo)]: chatRef.id } }, { merge: true });

      return { chatNo, title };
    });

    return { ok: true, chatId: chatRef.id, chatNo: result.chatNo, title: result.title };
  }
);

type SendMessageData = {
  chatId?: string;
  text?: string;
  filesCount?: number;
  files?: UploadedClientFile[];
};
type SendMessageResult = {
  ok: true;
  messageId: string;
  newTotal: number;
  monthlyLimit: number;
  turn?: number; // NEW
};

export const sendMessage = onCall<SendMessageData>(
  { region: "us-central1", timeoutSeconds: 300, memory: "512MiB" },
  async (request: CallableRequest<SendMessageData>): Promise<SendMessageResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const chatId = request.data?.chatId;
    const textRaw = request.data?.text;
    const text = (textRaw ?? "").toString().trim();
    const requestedFilesCount = Number.isFinite(request.data?.filesCount)
      ? Math.max(0, Math.floor(request.data!.filesCount!))
      : 0;
    const clientFiles = Array.isArray(request.data?.files)
      ? request.data!.files!.filter((f) => !!f && typeof f.filename === "string" && typeof f.base64 === "string")
      : [];
    const filesCount = clientFiles.length > 0 ? clientFiles.length : requestedFilesCount;

    if (!chatId || text.length === 0) {
      throw new HttpsError("invalid-argument", "chatId and non-empty text are required");
    }
    if (requestedFilesCount > 0 && clientFiles.length !== requestedFilesCount) {
      throw new HttpsError("invalid-argument", "Attached files did not upload correctly. Please try again.");
    }
    if (clientFiles.length > 1) {
      throw new HttpsError("invalid-argument", "Only one file per plan is allowed.");
    }

    const uRef = db.collection("users").doc(uid);
    const chatRef = uRef.collection("chats").doc(chatId);
    const msgsRef = chatRef.collection("messages");
    const newMsgRef = msgsRef.doc();
    const { key } = getOpenAIConfig();

    await ensureUser(uid);
    if (clientFiles.length > 0) {
      const existingFiles = await chatRef.collection("files").limit(1).get();
      if (!existingFiles.empty) {
        throw new HttpsError("already-exists", "This plan already has a file attached.");
      }
    }

    const prepared = await db.runTransaction(async (tx) => {
      const userDoc = await tx.get(uRef);
      const userData = userDoc.data() || {};
      const chatSnap = await tx.get(chatRef);
      if (!chatSnap.exists) {
        throw new HttpsError("not-found", "Chat not found");
      }
      if (isBusyAiStatus(chatSnap.get("aiStatus"))) {
        throw new HttpsError("aborted", "This plan is already generating a response. Please wait for it to finish.");
      }

      const plan: Tier = ((userData["plan"] as string) || "free").trim().toLowerCase() as Tier;
      const billingIssue = !!(userData["planDetails"]?.billingIssue);
      if (plan !== "free" && billingIssue) {
        throw new HttpsError("failed-precondition", "Billing issue detected. Please update your payment method.");
      }

      const countersRef = chatRef.collection("meta").doc("counters");
      const cSnap = await tx.get(countersRef);
      const nextTurn = Number(cSnap.get("nextTurn") || 1);
      const nextFileNo = Number(cSnap.get("nextFileNo") || 1);
      const countersUpdate: Record<string, number> = { nextTurn: nextTurn + 1 };
      if (filesCount > 0) countersUpdate.nextFileNo = nextFileNo + filesCount;
      tx.set(countersRef, countersUpdate, { merge: true });

      tx.set(
        chatRef,
        {
          aiStatus: "queued" as ChatAiStatus,
          activeTurn: nextTurn,
          activeUserMessageId: newMsgRef.id,
          lastAiError: null,
          aiStartedAt: null,
          aiFinishedAt: null,
          pendingTurn: nextTurn,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return {
        turn: nextTurn,
        reservedFileStart: filesCount > 0 ? nextFileNo : null,
      };
    });

    let uploadedNow: StoredChatFile[] = [];
    try {
      if (clientFiles.length > 0) {
        uploadedNow = await uploadFilesForChat(
          uid,
          chatId,
          clientFiles,
          Number(prepared.reservedFileStart),
          key
        );
      }

      return await db.runTransaction(async (tx) => {
        const userDoc = await tx.get(uRef);
        const userData = userDoc.data() || {};
        const chatSnap = await tx.get(chatRef);
        if (!chatSnap.exists) {
          throw new HttpsError("not-found", "Chat not found");
        }
        if (chatSnap.get("activeUserMessageId") !== newMsgRef.id) {
          throw new HttpsError("aborted", "This plan is no longer ready to send.");
        }

        const plan: Tier = ((userData["plan"] as string) || "free").trim().toLowerCase() as Tier;
        const billingIssue = !!(userData["planDetails"]?.billingIssue);
        if (plan !== "free" && billingIssue) {
          throw new HttpsError("failed-precondition", "Billing issue detected. Please update your payment method.");
        }

        const { messages: msgLimit, files: fileLimit } = await getEffectiveLimits(uid, tx);
        const usage = (userData["usage"] as any) || {};
        const messagesUsed = Number(usage.messages || 0);
        const uploadsUsed = Number(usage.uploads || 0);

        if (msgLimit > 0 && messagesUsed + 1 > msgLimit) {
          throw new HttpsError("resource-exhausted", "Message quota exceeded for your current period.");
        }
        if (fileLimit > 0 && uploadsUsed + filesCount > fileLimit) {
          throw new HttpsError("resource-exhausted", "Upload quota exceeded for your current period.");
        }

        tx.set(newMsgRef, {
          id: newMsgRef.id,
          text,
          isUser: true,
          turn: prepared.turn,
          filesCount,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });

        tx.set(
          chatRef,
          {
            lastMessage: text,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            pendingTurn: prepared.turn,
          },
          { merge: true }
        );

        for (const file of uploadedNow) {
          const fRef = chatRef.collection("files").doc(String(file.fileNo));
          tx.set(
            fRef,
            {
              fileNo: file.fileNo,
              filename: file.filename,
              contentType: file.contentType,
              size: file.bytesLength,
              storagePath: file.storagePath,
              openaiFileId: file.fileId,
              uploadedAt: admin.firestore.FieldValue.serverTimestamp(),
            },
            { merge: true }
          );
        }

        if (uploadedNow.length > 0) {
          const metaRef = chatRef.collection("meta").doc("files");
          tx.set(
            metaRef,
            {
              lastUploadedAt: admin.firestore.FieldValue.serverTimestamp(),
              lastFileIds: uploadedNow.map((file) => file.fileId),
            },
            { merge: true }
          );
        }

        const newMessages = messagesUsed + 1;
        const newUploads = uploadsUsed + filesCount;
        tx.set(
          uRef,
          { usage: { messages: newMessages, uploads: newUploads, total: newMessages + newUploads } },
          { merge: true }
        );

        const monthlyLimit = (msgLimit > 0 ? msgLimit : 0) + (fileLimit > 0 ? fileLimit : 0);
        return { ok: true, messageId: newMsgRef.id, newTotal: newMessages + newUploads, monthlyLimit, turn: prepared.turn };
      });
    } catch (e) {
      await cleanupUploadedFiles(uploadedNow);
      const userSafeError = toUserSafeAiError(e);
      await chatRef.set(
        {
          aiStatus: "failed" as ChatAiStatus,
          activeTurn: null,
          activeUserMessageId: null,
          lastAiError: userSafeError,
          aiStartedAt: null,
          aiFinishedAt: admin.firestore.FieldValue.serverTimestamp(),
          pendingTurn: admin.firestore.FieldValue.delete(),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
      throw e;
    }
  }
);

type AssistantMessageData = { chatId?: string; text?: string };
type AssistantMessageResult = { ok: true; messageId: string; turn: number };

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

    const { messageId, turn } = await db.runTransaction(async (tx) => {
      const chatSnap = await tx.get(chatRef);
      let turnNo = Number(chatSnap.get("pendingTurn") || 0);

      if (!Number.isFinite(turnNo) || turnNo <= 0) {
        const countersRef = chatRef.collection("meta").doc("counters");
        const cSnap = await tx.get(countersRef);
        const nextTurn = Number(cSnap.get("nextTurn") || 1);
        tx.set(countersRef, { nextTurn: nextTurn + 1 }, { merge: true });
        turnNo = nextTurn;
      } else {
        tx.set(chatRef, { pendingTurn: admin.firestore.FieldValue.delete() }, { merge: true });
      }

      const newMsgRef = msgsRef.doc();
      tx.set(newMsgRef, {
        id: newMsgRef.id,
        text,
        isUser: false,
        turn: turnNo,
        feedback: "No Feedback", // ← default for every assistant message
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      tx.set(
        chatRef,
        {
          lastMessage: text,
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          aiStatus: "idle" as ChatAiStatus,
          activeTurn: null,
          activeUserMessageId: null,
          lastAiError: null,
          aiFinishedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return { messageId: newMsgRef.id, turn: turnNo };
    });

    return { ok: true, messageId, turn };
  }
);

/* ------------------------------------------------------------------ */
/* NEW: Set / Clear feedback on an assistant message                   */
/* ------------------------------------------------------------------ */
type SetMessageFeedbackData = { chatId?: string; messageId?: string; feedback?: string | null };
type SetMessageFeedbackResult = { ok: true; normalized: "positive" | "negative" | "No Feedback" };

export const setMessageFeedback = onCall<SetMessageFeedbackData>(
  { region: "us-central1" },
  async (request: CallableRequest<SetMessageFeedbackData>): Promise<SetMessageFeedbackResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const chatId = (request.data?.chatId || "").toString().trim();
    const messageId = (request.data?.messageId || "").toString().trim();

    // normalize incoming strings; accept old values too
    const raw = (request.data?.feedback ?? "").toString().trim().toLowerCase();
    let normalized: "positive" | "negative" | "No Feedback";
    if (!raw || raw === "none" || raw === "neutral" || raw === "clear" || raw === "no feedback") {
      normalized = "No Feedback";
    } else if (raw === "up" || raw === "positive" || raw === "thumbsup") {
      normalized = "positive";
    } else if (raw === "down" || raw === "negative" || raw === "thumbsdown") {
      normalized = "negative";
    } else {
      throw new HttpsError("invalid-argument", "feedback must be 'positive', 'negative', or 'No Feedback'");
    }

    if (!chatId || !messageId) {
      throw new HttpsError("invalid-argument", "chatId and messageId are required");
    }

    const msgRef = db.collection("users").doc(uid).collection("chats").doc(chatId).collection("messages").doc(messageId);
    const snap = await msgRef.get();
    if (!snap.exists) throw new HttpsError("not-found", "Message not found");
    if (snap.get("isUser") === true) {
      throw new HttpsError("failed-precondition", "Only assistant messages can be rated");
    }

    await msgRef.set(
      {
        feedback: normalized,
        feedbackAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );

    return { ok: true, normalized };
  }
);

/* ------------------------------------------------------------------ */
/* Rename / Delete chat                                                */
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
      // Delete all Firestore subcollections & docs if supported
      const afs: any = admin.firestore();
      if (typeof afs.recursiveDelete === "function") {
        await afs.recursiveDelete(chatRef, { retries: 3 });
      } else {
        throw new Error("recursiveDelete not available");
      }
    } catch (e) {
      logger.error("[deleteChat] recursiveDelete failed or unavailable; using manual delete", e);

      // Manual fallback: delete messages in batches
      const msgsCol = chatRef.collection("messages");
      while (true) {
        const batchSnap = await msgsCol.limit(300).get();
        if (batchSnap.empty) break;
        const batch = db.batch();
        batchSnap.docs.forEach((d: FirebaseFirestore.QueryDocumentSnapshot) => batch.delete(d.ref));
        await batch.commit();
      }

      // Delete files docs in batches
      const filesCol = chatRef.collection("files");
      while (true) {
        const batchSnap = await filesCol.limit(300).get();
        if (batchSnap.empty) break;
        const batch = db.batch();
        batchSnap.docs.forEach((d: FirebaseFirestore.QueryDocumentSnapshot) => batch.delete(d.ref));
        await batch.commit();
      }

      await chatRef.delete();
    }

    // Always try to remove Storage files for this chat
    try {
      const bucket = admin.storage().bucket();
      await bucket.deleteFiles({ prefix: `uploads/${uid}/chats/${chatId}/` });
    } catch (e) {
      logger.warn("[deleteChat] Failed to delete Storage files", { uid, chatId, error: (e as any)?.message });
    }

    return { ok: true };
  }
);

/* ------------------------------------------------------------------ */
/* NEW: Account deletion (Guideline 5.1.1(v))                          */
/* ------------------------------------------------------------------ */
type DeleteAccountResult = { ok: true };

export const deleteAccount = onCall<{}>(
  { region: "us-central1", timeoutSeconds: 540, memory: "1GiB" },
  async (request: CallableRequest<{}>): Promise<DeleteAccountResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    // 1) Delete Storage files (best effort)
    try {
      const bucket = admin.storage().bucket();
      await bucket.deleteFiles({ prefix: `uploads/${uid}/` });
    } catch (e) {
      logger.warn("[deleteAccount] Failed to delete Storage files", { uid, error: (e as any)?.message });
    }

    // 2) Delete Firestore /users/{uid} recursively or manually
    try {
      const uRef = db.collection("users").doc(uid);
      const afs: any = admin.firestore();
      if (typeof afs.recursiveDelete === "function") {
        await afs.recursiveDelete(uRef, { retries: 3 });
      } else {
        // Manual fallback
        // Chats
        const chatsCol = uRef.collection("chats");
        const chats = await chatsCol.get();
        for (const d of chats.docs) {
          const chatId = d.id;
          // messages
          const msgsCol = d.ref.collection("messages");
          while (true) {
            const batchSnap = await msgsCol.limit(300).get();
            if (batchSnap.empty) break;
            const batch = db.batch();
            batchSnap.docs.forEach((m: FirebaseFirestore.QueryDocumentSnapshot) => batch.delete(m.ref));
            await batch.commit();
          }
          // files
          const filesCol = d.ref.collection("files");
          while (true) {
            const batchSnap = await filesCol.limit(300).get();
            if (batchSnap.empty) break;
            const batch = db.batch();
            batchSnap.docs.forEach((f: FirebaseFirestore.QueryDocumentSnapshot) => batch.delete(f.ref));
            await batch.commit();
          }
          await d.ref.delete().catch(() => {});
          // storage per-chat (best effort)
          try {
            const bucket = admin.storage().bucket();
            await bucket.deleteFiles({ prefix: `uploads/${uid}/chats/${chatId}/` });
          } catch (_) {}
        }

        // Any other shallow subcollections under users/{uid}
        const listCols =
          (uRef as any).listCollections ? await (uRef as any).listCollections() : [];
        for (const col of listCols) {
          while (true) {
            const snap = await col.limit(300).get();
            if (snap.empty) break;
            const batch = db.batch();
            const docs = snap.docs as Array<FirebaseFirestore.QueryDocumentSnapshot>;
            for (const docSnap of docs) {
              batch.delete(docSnap.ref);
            }
            await batch.commit();
          }
        }

        await uRef.delete().catch(() => {});
      }
    } catch (e) {
      logger.error("[deleteAccount] Firestore deletion failed", { uid, error: (e as any)?.message });
      // Proceed; we still try to remove the auth user.
    }

    // 3) Delete Firebase Auth user (final)
    try {
      await admin.auth().deleteUser(uid);
    } catch (e) {
      logger.error("[deleteAccount] Auth deletion failed", { uid, error: (e as any)?.message });
      throw new HttpsError("internal", "Failed to delete account.");
    }

    return { ok: true };
  }
);

/* ------------------------------------------------------------------ */
/* OpenAI callable — saves to Storage + indexes in Firestore           */
/* ------------------------------------------------------------------ */
type CallOpenAIData = {
  messages?: Array<{ role: Role; content: string }>;
  userPrompt?: string;
  files?: UploadedClientFile[];
  chatId?: string;
};
type CallOpenAIResult = { ok: true; text: string; model: string };

// Minimal replica of callable error codes used by HttpsError
type HttpsErrorCodeLite =
  | "ok"
  | "cancelled"
  | "unknown"
  | "invalid-argument"
  | "deadline-exceeded"
  | "not-found"
  | "already-exists"
  | "permission-denied"
  | "resource-exhausted"
  | "failed-precondition"
  | "aborted"
  | "out-of-range"
  | "unimplemented"
  | "internal"
  | "unavailable"
  | "data-loss"
  | "unauthenticated";

type ChatRunResult = {
  claimed: boolean;
  runRef: FirebaseFirestore.DocumentReference;
  turn: number;
};

async function claimChatRun(
  uid: string,
  chatId: string,
  messageId: string,
  turn: number
): Promise<ChatRunResult> {
  const chatRef = db.collection("users").doc(uid).collection("chats").doc(chatId);
  const runRef = chatRef.collection("runs").doc(messageId);

  return db.runTransaction(async (tx) => {
    const runSnap = await tx.get(runRef);
    if (runSnap.exists) {
      const status = (runSnap.get("status") || "").toString().trim().toLowerCase();
      if (status === "running" || status === "completed" || status === "failed") {
        return { claimed: false, runRef, turn };
      }
    }

    tx.set(
      runRef,
      {
        status: "running" as RunStatus,
        turn,
        startedAt: admin.firestore.FieldValue.serverTimestamp(),
        completedAt: null,
        error: null,
      },
      { merge: true }
    );

    tx.set(
      chatRef,
      {
        aiStatus: "running" as ChatAiStatus,
        activeTurn: turn,
        activeUserMessageId: messageId,
        lastAiError: null,
        aiStartedAt: admin.firestore.FieldValue.serverTimestamp(),
        aiFinishedAt: null,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );

    return { claimed: true, runRef, turn };
  });
}

export const processChatMessage = onDocumentCreated(
  {
    region: "us-central1",
    timeoutSeconds: 540,
    memory: "1GiB",
    document: "users/{uid}/chats/{chatId}/messages/{messageId}",
  },
  async (event) => {
    const snap = event.data;
    if (!snap) return;

    const uid = event.params.uid;
    const chatId = event.params.chatId;
    const messageId = event.params.messageId;
    const data = snap.data() as any;

    if (!data?.isUser) return;

    const turn = Number(data?.turn || 0);
    if (!Number.isFinite(turn) || turn <= 0) {
      logger.warn("[processChatMessage] Missing or invalid turn", { uid, chatId, messageId });
      return;
    }

    const claim = await claimChatRun(uid, chatId, messageId, turn);
    if (!claim.claimed) return;

    const chatRef = db.collection("users").doc(uid).collection("chats").doc(chatId);

    try {
      const result = await requestOpenAIResponse({
        uid,
        chatId,
        incoming: [],
        logTag: "processChatMessage",
      });

      await db.runTransaction(async (tx) => {
        const newMsgRef = chatRef.collection("messages").doc();
        tx.set(newMsgRef, {
          id: newMsgRef.id,
          text: result.text,
          isUser: false,
          turn,
          feedback: "No Feedback",
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
        });

        tx.set(
          chatRef,
          {
            lastMessage: result.text,
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
            aiStatus: "idle" as ChatAiStatus,
            activeTurn: null,
            activeUserMessageId: null,
            lastAiError: null,
            aiFinishedAt: admin.firestore.FieldValue.serverTimestamp(),
            pendingTurn: admin.firestore.FieldValue.delete(),
          },
          { merge: true }
        );

        tx.set(
          claim.runRef,
          {
            status: "completed" as RunStatus,
            completedAt: admin.firestore.FieldValue.serverTimestamp(),
            error: null,
            assistantMessageId: newMsgRef.id,
          },
          { merge: true }
        );
      });
    } catch (error) {
      logger.error("[processChatMessage] Failed", {
        uid,
        chatId,
        messageId,
        error: (error as any)?.message || String(error),
      });

      const userSafeError = toUserSafeAiError(error);
      await db.runTransaction(async (tx) => {
        tx.set(
          chatRef,
          {
            aiStatus: "failed" as ChatAiStatus,
            activeTurn: null,
            activeUserMessageId: null,
            lastAiError: userSafeError,
            aiFinishedAt: admin.firestore.FieldValue.serverTimestamp(),
            pendingTurn: admin.firestore.FieldValue.delete(),
            updatedAt: admin.firestore.FieldValue.serverTimestamp(),
          },
          { merge: true }
        );

        tx.set(
          claim.runRef,
          {
            status: "failed" as RunStatus,
            completedAt: admin.firestore.FieldValue.serverTimestamp(),
            error: userSafeError,
          },
          { merge: true }
        );
      });
    }
  }
);

export const callOpenAI = onCall<CallOpenAIData>(
  { region: "us-central1", timeoutSeconds: 540, memory: "1GiB" },
  async (request: CallableRequest<CallOpenAIData>): Promise<CallOpenAIResult> => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign-in required");

    const incoming = normalizeIncomingMessages(request.data?.messages, request.data?.userPrompt);
    if (incoming.length === 0 && !request.data?.chatId) {
      throw new HttpsError("invalid-argument", "Provide messages[] or userPrompt.");
    }

    const clientFiles = Array.isArray(request.data?.files)
      ? request.data!.files!.filter((f) => !!f && typeof f.filename === "string" && typeof f.base64 === "string")
      : [];
    const chatId = (request.data?.chatId || "").toString().trim() || null;

    let reservedStart: number | null = null;
    if (chatId && clientFiles.length > 0) {
      reservedStart = await db.runTransaction(async (tx) => {
        const chatRef = db.collection("users").doc(uid).collection("chats").doc(chatId);
        const countersRef = chatRef.collection("meta").doc("counters");
        const cSnap = await tx.get(countersRef);
        const nextFileNo = Number(cSnap.get("nextFileNo") || 1);
        tx.set(countersRef, { nextFileNo: nextFileNo + clientFiles.length }, { merge: true });
        return nextFileNo;
      });
    }

    return requestOpenAIResponse({
      uid,
      chatId,
      incoming,
      clientFiles,
      reservedFileStart: reservedStart,
      logTag: "callOpenAI",
    });
  }
);

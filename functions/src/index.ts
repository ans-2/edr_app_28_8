// functions/src/index.ts
import * as admin from "firebase-admin";
import { onCall, HttpsError, CallableRequest } from "firebase-functions/v2/https";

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

/** Return current monthly period key in UTC, e.g. "2025-08". */
function periodKeyNow(): string {
  const now = new Date();
  const y = now.getUTCFullYear();
  const m = String(now.getUTCMonth() + 1).padStart(2, "0");
  return `${y}-${m}`;
}

/** Ensure user doc exists with a default plan & monthly usage bucket. */
async function ensureUserAndUsage(uid: string): Promise<void> {
  const uRef = db.collection("users").doc(uid);
  const snap = await uRef.get();

  if (!snap.exists) {
    await uRef.set(
      { plan: "free", planLimits: { monthlyTotal: 20 } },
      { merge: true }
    );
  }

  const nowKey = periodKeyNow();
  const fresh = (await uRef.get()).data();
  const usage = fresh?.usage as
    | { periodKey: string; messages: number; uploads: number; total: number }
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
        },
      },
      { merge: true }
    );
  }
}

/** Fetch combined monthly limit from /plans/{planId}, or fall back to planLimits.monthlyTotal (or 20). */
async function getMonthlyLimit(
  uid: string,
  tx?: FirebaseFirestore.Transaction
): Promise<number> {
  const uRef = db.collection("users").doc(uid);
  const metaRef = uRef.collection("meta").doc("meta");

  const userSnap = tx ? await tx.get(uRef) : await uRef.get();

  // planId from /users/{uid}/meta/meta
  let rawPlanId: string | undefined;
  if (tx) {
    const metaSnap = await tx.get(metaRef);
    rawPlanId = metaSnap.exists
      ? (metaSnap.get("planId") as string | undefined)
      : undefined;
  } else {
    const metaSnap = await metaRef.get();
    rawPlanId = metaSnap.exists
      ? (metaSnap.get("planId") as string | undefined)
      : undefined;
  }
  const planId = (rawPlanId ?? "free").trim().toLowerCase();

  // /plans/{planId}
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

      // plan limit
      const monthlyLimit = await getMonthlyLimit(uid, tx);

      const usage =
        (userDoc.get("usage") as
          | { periodKey: string; messages?: number; uploads?: number; total?: number }
          | undefined) ?? undefined;

      const nowKey = periodKeyNow();

      let messages = 0;
      let uploads = 0;
      let total = 0;
      let periodKey = nowKey;

      if (usage && usage.periodKey === nowKey) {
        messages = Number(usage.messages || 0);
        uploads = Number(usage.uploads || 0);
        total = Number(usage.total || 0);
        periodKey = usage.periodKey;
      }

      const increment = 1 + filesCount; // message + N uploads in this action
      const newTotal = total + increment;

      if (newTotal > monthlyLimit) {
        throw new HttpsError("resource-exhausted", "Monthly quota exceeded");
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
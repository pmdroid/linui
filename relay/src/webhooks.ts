import { createHmac, timingSafeEqual } from "node:crypto";

/** Linear webhooks older than this are treated as replays. */
export const WEBHOOK_MAX_AGE_MS = 60_000;

export type WebhookCheck =
  | { ok: true; organizationId: string; type: string }
  | { ok: false; reason: string };

/**
 * Verifies a Linear webhook: `Linear-Signature` is the hex HMAC-SHA256 of the
 * raw body with the webhook's signing secret, and `webhookTimestamp` (epoch ms
 * in the body) must be recent. The payload itself is never stored; the relay
 * only reads `organizationId` to decide whose inboxes to poll early.
 */
export function verifyLinearWebhook(
  rawBody: string,
  signature: string | null,
  secret: string,
  now: number,
): WebhookCheck {
  if (!signature || !/^[0-9a-f]{64}$/i.test(signature)) {
    return { ok: false, reason: "missing signature" };
  }
  const expected = createHmac("sha256", secret).update(rawBody, "utf8").digest();
  const given = Buffer.from(signature, "hex");
  if (given.length !== expected.length || !timingSafeEqual(given, expected)) {
    return { ok: false, reason: "bad signature" };
  }
  let payload: { organizationId?: unknown; webhookTimestamp?: unknown; type?: unknown };
  try {
    payload = JSON.parse(rawBody) as typeof payload;
  } catch {
    return { ok: false, reason: "body is not JSON" };
  }
  const timestamp = Number(payload.webhookTimestamp);
  if (!Number.isFinite(timestamp) || Math.abs(now - timestamp) > WEBHOOK_MAX_AGE_MS) {
    return { ok: false, reason: "stale timestamp" };
  }
  if (typeof payload.organizationId !== "string" || !payload.organizationId) {
    return { ok: false, reason: "missing organizationId" };
  }
  return {
    ok: true,
    organizationId: payload.organizationId,
    type: typeof payload.type === "string" ? payload.type : "unknown",
  };
}

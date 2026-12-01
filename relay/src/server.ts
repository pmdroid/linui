import type { PushContent } from "./config.ts";
import { hashSecret, newId, newSecret } from "./crypto.ts";
import {
  LinearAuthError,
  LinearRateLimitError,
  type AuthorizationCodeGrant,
  type LinearClient,
} from "./linear.ts";
import { MIN_TRIGGERED_GAP_MS, type Poller } from "./poller.ts";
import type { ApnsEnvironment, Credentials, Session, Store } from "./store.ts";
import { verifyLinearWebhook } from "./webhooks.ts";

export interface ServerDeps {
  store: Store;
  linear: LinearClient;
  poller: Poller;
  pollIntervalMs: number;
  pushContent: PushContent;
  webhookSecret: string | null;
  allowedOrganizationIds: string[];
  now?: () => number;
  log?: (line: string) => void;
}

const MAX_JSON_BYTES = 16 * 1024;
const MAX_WEBHOOK_BYTES = 1024 * 1024;
const DEVICE_TOKEN = /^[0-9a-fA-F]{64,200}$/;

class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

/**
 * HTTP API for the LinUI app. Every route except session creation, health, and
 * the webhook needs `Authorization: Bearer <secret>`, where the secret is the
 * one returned when the session was created.
 */
export function createHandler(deps: ServerDeps): (request: Request) => Promise<Response> {
  const now = deps.now ?? Date.now;
  const log = deps.log ?? console.log;

  async function authenticate(request: Request): Promise<Session> {
    const header = request.headers.get("authorization") ?? "";
    const match = /^Bearer ([A-Za-z0-9_-]{20,100})$/.exec(header);
    const session = match?.[1] ? deps.store.sessionBySecretHash(hashSecret(match[1])) : null;
    if (!session) throw new HttpError(401, "unauthorized", "Unknown or missing session secret.");
    return session;
  }

  async function createSession(request: Request): Promise<Response> {
    const body = await readJSON(request);
    const grant = parseGrant(body.authorization);
    const device = body.device === undefined ? null : parseDevice(body.device);

    let credentials: Credentials;
    try {
      credentials = await deps.linear.exchangeCode(grant);
    } catch (error) {
      if (error instanceof LinearAuthError) {
        throw new HttpError(400, "invalid_grant", "Linear rejected the authorization code.");
      }
      throw error;
    }

    const viewer = await deps.linear.viewer(credentials.accessToken).catch(async (error) => {
      await revokeAll(credentials);
      throw error;
    });
    if (
      deps.allowedOrganizationIds.length &&
      !deps.allowedOrganizationIds.includes(viewer.organizationId)
    ) {
      await revokeAll(credentials);
      throw new HttpError(403, "workspace_not_allowed", "This relay does not serve your workspace.");
    }

    const id = newId();
    const secret = newSecret();
    const createdAt = now();
    deps.store.createSession({
      id,
      secretHash: hashSecret(secret),
      linearUserId: viewer.userId,
      organizationId: viewer.organizationId,
      credentials,
      now: createdAt,
    });
    if (device) deps.store.upsertDevice(id, device.token, device.environment, createdAt);
    log(`[api] session ${id} created`);
    return json(201, {
      sessionId: id,
      secret,
      pollIntervalSeconds: deps.pollIntervalMs / 1000,
      pushContent: deps.pushContent,
    });
  }

  /**
   * Sign-out: stop polling, wait for a poll in flight (it may rotate the
   * refresh token), delete every row for the session, then revoke the grant.
   * Deletion does not depend on Linear answering.
   */
  async function deleteSession(session: Session): Promise<Response> {
    deps.store.markReauth(session.id, now());
    await deps.poller.idle(session.id);
    const credentials = deps.store.credentials(session.id);
    deps.store.deleteSession(session.id);
    const revoked = await revokeAll(credentials);
    log(`[api] session ${session.id} deleted (Linear revoke ${revoked ? "confirmed" : "not confirmed"})`);
    return json(200, { deleted: true, revoked });
  }

  async function revokeAll(credentials: Credentials): Promise<boolean> {
    const results = await Promise.all([
      credentials.refreshToken
        ? deps.linear.revoke(credentials.refreshToken, "refresh_token")
        : Promise.resolve(false),
      deps.linear.revoke(credentials.accessToken, "access_token"),
    ]);
    return results.some(Boolean);
  }

  async function webhook(request: Request): Promise<Response> {
    if (!deps.webhookSecret) throw new HttpError(404, "not_found", "Webhooks are not enabled.");
    const raw = await readText(request, MAX_WEBHOOK_BYTES);
    const check = verifyLinearWebhook(
      raw,
      request.headers.get("linear-signature"),
      deps.webhookSecret,
      now(),
    );
    if (!check.ok) throw new HttpError(401, "bad_webhook", check.reason);
    const woken = deps.store.wakeOrganization(check.organizationId, now(), MIN_TRIGGERED_GAP_MS);
    if (woken) void deps.poller.tick();
    return json(200, { ok: true });
  }

  async function route(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const { pathname } = url;
    const method = request.method;

    if (pathname === "/healthz" && method === "GET") return json(200, { ok: true });
    if (pathname === "/v1/sessions" && method === "POST") return createSession(request);
    if (pathname === "/v1/webhooks/linear" && method === "POST") return webhook(request);

    if (pathname === "/v1/session") {
      const session = await authenticate(request);
      if (method === "GET") {
        return json(200, {
          sessionId: session.id,
          status: session.status,
          deviceCount: deps.store.deviceCount(session.id),
          pollIntervalSeconds: deps.pollIntervalMs / 1000,
        });
      }
      if (method === "DELETE") return deleteSession(session);
      throw new HttpError(405, "method_not_allowed", `${method} is not supported here.`);
    }

    const device = /^\/v1\/session\/devices\/([^/]+)$/.exec(pathname);
    if (device?.[1]) {
      const session = await authenticate(request);
      const token = decodeURIComponent(device[1]);
      if (!DEVICE_TOKEN.test(token)) {
        throw new HttpError(400, "invalid_device_token", "Device token must be hex.");
      }
      if (method === "PUT") {
        const body = await readJSON(request);
        const environment = parseEnvironment(body.environment);
        deps.store.upsertDevice(session.id, token.toLowerCase(), environment, now());
        return new Response(null, { status: 204 });
      }
      if (method === "DELETE") {
        const removed = deps.store.deleteDevice(session.id, token.toLowerCase());
        if (!removed) throw new HttpError(404, "not_found", "Device is not registered.");
        return new Response(null, { status: 204 });
      }
      throw new HttpError(405, "method_not_allowed", `${method} is not supported here.`);
    }

    throw new HttpError(404, "not_found", "No such route.");
  }

  return async (request) => {
    try {
      return await route(request);
    } catch (error) {
      if (error instanceof HttpError) {
        return json(error.status, { error: error.code, message: error.message });
      }
      if (error instanceof LinearRateLimitError) {
        return json(503, { error: "linear_rate_limited", message: "Try again later." });
      }
      log(`[api] ${request.method} ${new URL(request.url).pathname} failed: ${String(error)}`);
      return json(502, { error: "upstream_unavailable", message: "Linear could not be reached." });
    }
  };
}

function parseGrant(value: unknown): AuthorizationCodeGrant {
  const grant = (value ?? {}) as Record<string, unknown>;
  const text = (key: string, max: number): string => {
    const field = grant[key];
    if (typeof field !== "string" || !field || field.length > max) {
      throw new HttpError(400, "invalid_request", `authorization.${key} is required.`);
    }
    return field;
  };
  return {
    code: text("code", 512),
    codeVerifier: text("codeVerifier", 128),
    redirectUri: text("redirectUri", 2048),
  };
}

function parseDevice(value: unknown): { token: string; environment: ApnsEnvironment } {
  const device = (value ?? {}) as Record<string, unknown>;
  if (typeof device.token !== "string" || !DEVICE_TOKEN.test(device.token)) {
    throw new HttpError(400, "invalid_device_token", "device.token must be a hex APNs token.");
  }
  return { token: device.token.toLowerCase(), environment: parseEnvironment(device.environment) };
}

function parseEnvironment(value: unknown): ApnsEnvironment {
  if (value === "production" || value === "sandbox") return value;
  throw new HttpError(400, "invalid_environment", 'environment must be "production" or "sandbox".');
}

async function readText(request: Request, limit: number): Promise<string> {
  const declared = Number(request.headers.get("content-length") ?? "0");
  if (declared > limit) throw new HttpError(413, "too_large", "Request body is too large.");
  const text = await request.text();
  if (Buffer.byteLength(text, "utf8") > limit) {
    throw new HttpError(413, "too_large", "Request body is too large.");
  }
  return text;
}

async function readJSON(request: Request): Promise<Record<string, unknown>> {
  const text = await readText(request, MAX_JSON_BYTES);
  try {
    const value: unknown = JSON.parse(text);
    if (value && typeof value === "object" && !Array.isArray(value)) {
      return value as Record<string, unknown>;
    }
  } catch {
    // fall through
  }
  throw new HttpError(400, "invalid_json", "Body must be a JSON object.");
}

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

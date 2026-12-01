import type { AlertPayload, PushSender, SendResult } from "../src/apns.ts";
import { Vault } from "../src/crypto.ts";
import { LinearClient } from "../src/linear.ts";
import { Poller } from "../src/poller.ts";
import { createHandler } from "../src/server.ts";
import { Store, type ApnsEnvironment } from "../src/store.ts";

export const API = "https://linear.test";
export const CLIENT_ID = "relay-client";
export const VERIFIER = "v".repeat(43);
export const DEVICE = "ab".repeat(32);

export class Clock {
  constructor(public value = Date.parse("2026-12-01T09:00:00.000Z")) {}
  now = (): number => this.value;
  advance(ms: number): void {
    this.value += ms;
  }
}

interface FakeNotification {
  id: string;
  userId: string;
  type: string;
  createdAt: number;
  readAt: number | null;
  issue?: { identifier: string; title: string };
  comment?: { body: string };
  actor?: string;
}

interface Grant {
  userId: string;
  revoked: boolean;
}

/**
 * Minimal Linear: authorization codes, rotating refresh tokens, revocation,
 * `viewer`, and `inboxNotifications(unreadOnly: true)`. Mirrors the parts of
 * finear's behaviour the relay depends on.
 */
export class FakeLinear {
  readonly codes = new Map<string, string>();
  readonly grants = new Map<string, Grant>();
  readonly access = new Map<string, { grantId: string; expiresAt: number }>();
  readonly refresh = new Map<string, { grantId: string; spent: boolean }>();
  readonly notifications: FakeNotification[] = [];
  readonly revocations: string[] = [];
  readonly requests: string[] = [];
  organizationId = "org-northwind";
  accessLifetimeMs = 24 * 60 * 60 * 1000;
  inboxStatus: number | null = null;
  #counter = 0;

  constructor(private readonly clock: Clock) {}

  issueCode(userId: string): string {
    const code = `code-${++this.#counter}`;
    this.codes.set(code, userId);
    return code;
  }

  notify(userId: string, input: Partial<FakeNotification> = {}): FakeNotification {
    const notification: FakeNotification = {
      id: `n-${++this.#counter}`,
      userId,
      type: "issueNewComment",
      createdAt: this.clock.now(),
      readAt: null,
      issue: { identifier: "ARC-482", title: "Sync conflicts drop offline edits" },
      comment: { body: "Can you sanity-check the merge?" },
      actor: "Maya Chen",
      ...input,
    };
    this.notifications.push(notification);
    return notification;
  }

  liveGrants(): number {
    return [...this.grants.values()].filter((grant) => !grant.revoked).length;
  }

  fetch = async (url: string, init?: RequestInit): Promise<Response> => {
    const path = new URL(url).pathname;
    this.requests.push(path);
    if (path === "/oauth/token") return this.#token(new URLSearchParams(String(init?.body)));
    if (path === "/oauth/revoke") {
      const form = new URLSearchParams(String(init?.body));
      const token = form.get("token") ?? "";
      this.revocations.push(form.get("token_type_hint") ?? "");
      const grantId = this.access.get(token)?.grantId ?? this.refresh.get(token)?.grantId;
      const grant = grantId ? this.grants.get(grantId) : undefined;
      if (!grant) return Response.json({ error: "invalid_client" }, { status: 401 });
      grant.revoked = true;
      return Response.json({});
    }
    if (path === "/graphql") return this.#graphql(init);
    return new Response("not found", { status: 404 });
  };

  #token(form: URLSearchParams): Response {
    if (form.get("client_id") !== CLIENT_ID) {
      return Response.json({ error: "invalid_client" }, { status: 401 });
    }
    let grantId: string;
    if (form.get("grant_type") === "authorization_code") {
      const userId = this.codes.get(form.get("code") ?? "");
      if (!userId || (form.get("code_verifier") ?? "").length < 43) {
        return Response.json({ error: "invalid_grant" }, { status: 400 });
      }
      this.codes.delete(form.get("code")!);
      grantId = `grant-${++this.#counter}`;
      this.grants.set(grantId, { userId, revoked: false });
    } else {
      const entry = this.refresh.get(form.get("refresh_token") ?? "");
      if (!entry || entry.spent || this.grants.get(entry.grantId)?.revoked) {
        return Response.json({ error: "invalid_grant" }, { status: 400 });
      }
      entry.spent = true;
      grantId = entry.grantId;
    }
    const accessToken = `lin_oauth_access_${++this.#counter}`;
    const refreshToken = `lin_refresh_${++this.#counter}`;
    this.access.set(accessToken, {
      grantId,
      expiresAt: this.clock.now() + this.accessLifetimeMs,
    });
    this.refresh.set(refreshToken, { grantId, spent: false });
    return Response.json({
      access_token: accessToken,
      token_type: "Bearer",
      expires_in: this.accessLifetimeMs / 1000,
      scope: "read",
      refresh_token: refreshToken,
    });
  }

  #graphql(init?: RequestInit): Response {
    const header = new Headers(init?.headers).get("authorization") ?? "";
    const token = this.access.get(header.replace(/^Bearer /, ""));
    const grant = token ? this.grants.get(token.grantId) : undefined;
    if (!token || !grant || grant.revoked || token.expiresAt <= this.clock.now()) {
      return Response.json(
        { errors: [{ message: "Authentication required", extensions: { code: "AUTHENTICATION_ERROR" } }] },
        { status: 401 },
      );
    }
    const { query } = JSON.parse(String(init?.body)) as { query: string };
    if (query.includes("viewer")) {
      return Response.json({
        data: { viewer: { id: grant.userId, organization: { id: this.organizationId } } },
      });
    }
    if (this.inboxStatus) return new Response("unavailable", { status: this.inboxStatus });
    const nodes = this.notifications
      .filter((n) => n.userId === grant.userId && n.readAt === null)
      .sort((a, b) => b.createdAt - a.createdAt)
      .map((n) => ({
        id: n.id,
        type: n.type,
        createdAt: new Date(n.createdAt).toISOString(),
        readAt: n.readAt === null ? null : new Date(n.readAt).toISOString(),
        actor: n.actor ? { displayName: n.actor } : null,
        issue: n.issue ?? null,
        comment: n.comment ?? null,
      }));
    return Response.json({ data: { inboxNotifications: { nodes } } });
  }
}

export interface SentPush {
  token: string;
  environment: ApnsEnvironment;
  payload: AlertPayload;
  at: number;
}

export class FakeSender implements PushSender {
  readonly sent: SentPush[] = [];
  readonly dead = new Set<string>();

  constructor(private readonly clock: Clock) {}

  async send(token: string, environment: ApnsEnvironment, payload: AlertPayload): Promise<SendResult> {
    if (this.dead.has(token)) return { kind: "unregistered" };
    this.sent.push({ token, environment, payload, at: this.clock.now() });
    return { kind: "sent" };
  }

  close(): void {}
}

export const MASTER_KEY = Buffer.alloc(32, 7);

export function harness(
  options: {
    path?: string;
    webhookSecret?: string | null;
    allowedOrganizationIds?: string[];
    pollIntervalMs?: number;
    pushContent?: "minimal" | "full";
  } = {},
) {
  const clock = new Clock();
  const linear = new FakeLinear(clock);
  const sender = new FakeSender(clock);
  const store = new Store(options.path ?? ":memory:", new Vault(MASTER_KEY));
  const client = new LinearClient({
    apiURL: API,
    clientId: CLIENT_ID,
    clientSecret: null,
    fetch: (url, init) => linear.fetch(url, init),
    now: clock.now,
  });
  const logs: string[] = [];
  const pollIntervalMs = options.pollIntervalMs ?? 30_000;
  const pushContent = options.pushContent ?? "full";
  const poller = new Poller(store, client, sender, {
    pollIntervalMs,
    pushContent,
    now: clock.now,
    log: (line) => logs.push(line),
  });
  const handler = createHandler({
    store,
    linear: client,
    poller,
    pollIntervalMs,
    pushContent,
    webhookSecret: options.webhookSecret ?? null,
    allowedOrganizationIds: options.allowedOrganizationIds ?? [],
    now: clock.now,
    log: (line) => logs.push(line),
  });

  const call = (method: string, path: string, body?: unknown, secret?: string) =>
    handler(
      new Request(`http://relay.test${path}`, {
        method,
        headers: {
          ...(body === undefined ? {} : { "content-type": "application/json" }),
          ...(secret ? { authorization: `Bearer ${secret}` } : {}),
        },
        body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body),
      }),
    );

  async function signIn(userId = "u-pascal", device: string | null = DEVICE) {
    const response = await call("POST", "/v1/sessions", {
      authorization: {
        code: linear.issueCode(userId),
        codeVerifier: VERIFIER,
        redirectUri: "linui://oauth/relay",
      },
      ...(device ? { device: { token: device, environment: "sandbox" } } : {}),
    });
    if (response.status !== 201) throw new Error(`sign-in failed: ${await response.text()}`);
    return (await response.json()) as { sessionId: string; secret: string };
  }

  return { clock, linear, sender, store, poller, handler, call, signIn, logs };
}

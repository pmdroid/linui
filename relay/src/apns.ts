import { createPrivateKey, sign, type KeyObject } from "node:crypto";
import http2 from "node:http2";
import type { ApnsCredentials } from "./config.ts";
import type { ApnsEnvironment } from "./store.ts";

export interface ApnsRequest {
  origin: string;
  path: string;
  headers: Record<string, string>;
  body: string;
}

export interface ApnsResponse {
  status: number;
  body: string;
}

/** Sends one HTTP/2 request to APNs. Swappable for tests. */
export interface ApnsTransport {
  send(request: ApnsRequest): Promise<ApnsResponse>;
  close(): void;
}

export interface AlertPayload {
  aps: {
    alert: { title: string; body: string };
    sound?: string;
    "thread-id"?: string;
    "mutable-content"?: 1;
  };
  linui: { notificationIds: string[] };
}

export type SendResult =
  | { kind: "sent" }
  /** The token is dead (app removed, token rotated). Forget the device. */
  | { kind: "unregistered" }
  | { kind: "failed"; status: number; reason: string };

export interface PushSender {
  send(token: string, environment: ApnsEnvironment, payload: AlertPayload): Promise<SendResult>;
  close(): void;
}

const ORIGINS: Record<ApnsEnvironment, string> = {
  production: "https://api.push.apple.com",
  sandbox: "https://api.sandbox.push.apple.com",
};

/** APNs rejects provider tokens older than an hour and throttles refreshes under 20 minutes. */
const JWT_LIFETIME_MS = 50 * 60 * 1000;

export class ApnsSender implements PushSender {
  readonly #key: KeyObject;
  #jwt: { value: string; issuedAt: number } | null = null;

  constructor(
    private readonly credentials: ApnsCredentials,
    private readonly transport: ApnsTransport = new Http2Transport(),
    private readonly now: () => number = Date.now,
  ) {
    this.#key = createPrivateKey(credentials.privateKey);
  }

  async send(
    token: string,
    environment: ApnsEnvironment,
    payload: AlertPayload,
  ): Promise<SendResult> {
    let response = await this.#post(token, environment, payload);
    if (response.status === 403 && reason(response) === "ExpiredProviderToken") {
      this.#jwt = null;
      response = await this.#post(token, environment, payload);
    }
    if (response.status === 200) return { kind: "sent" };
    const why = reason(response);
    if (response.status === 410 || why === "BadDeviceToken" || why === "Unregistered") {
      return { kind: "unregistered" };
    }
    return { kind: "failed", status: response.status, reason: why };
  }

  close(): void {
    this.transport.close();
  }

  /** ES256 provider token: header `{alg, kid}`, claims `{iss: teamId, iat}`. */
  providerToken(): string {
    const now = this.now();
    if (this.#jwt && now - this.#jwt.issuedAt < JWT_LIFETIME_MS) return this.#jwt.value;
    const header = base64url(JSON.stringify({ alg: "ES256", kid: this.credentials.keyId }));
    const claims = base64url(
      JSON.stringify({ iss: this.credentials.teamId, iat: Math.floor(now / 1000) }),
    );
    const input = `${header}.${claims}`;
    const signature = sign("sha256", Buffer.from(input), {
      key: this.#key,
      dsaEncoding: "ieee-p1363",
    });
    this.#jwt = { value: `${input}.${signature.toString("base64url")}`, issuedAt: now };
    return this.#jwt.value;
  }

  async #post(
    token: string,
    environment: ApnsEnvironment,
    payload: AlertPayload,
  ): Promise<ApnsResponse> {
    try {
      return await this.transport.send({
        origin: ORIGINS[environment],
        path: `/3/device/${token}`,
        headers: {
          authorization: `bearer ${this.providerToken()}`,
          "apns-topic": this.credentials.topic,
          "apns-push-type": "alert",
          "apns-priority": "10",
          "content-type": "application/json",
        },
        body: JSON.stringify(payload),
      });
    } catch (error) {
      return { status: 0, body: JSON.stringify({ reason: `Transport: ${String(error)}` }) };
    }
  }
}

/** Logs pushes instead of sending them (`APNS_MODE=log`). Never logs the device token. */
export class LoggingSender implements PushSender {
  constructor(private readonly log: (line: string) => void = console.log) {}

  async send(_token: string, environment: ApnsEnvironment, payload: AlertPayload) {
    this.log(`[apns:log] ${environment} ${JSON.stringify(payload.aps.alert)}`);
    return { kind: "sent" } as const;
  }

  close(): void {}
}

/** One multiplexed HTTP/2 connection per APNs host, reopened after errors or GOAWAY. */
export class Http2Transport implements ApnsTransport {
  readonly #sessions = new Map<string, http2.ClientHttp2Session>();

  send(request: ApnsRequest): Promise<ApnsResponse> {
    const session = this.#session(request.origin);
    return new Promise((resolve, reject) => {
      const stream = session.request({
        ":method": "POST",
        ":path": request.path,
        ...request.headers,
      });
      stream.setTimeout(10_000, () => stream.close(http2.constants.NGHTTP2_CANCEL));
      let status = 0;
      let body = "";
      stream.setEncoding("utf8");
      stream.on("response", (headers) => {
        status = Number(headers[":status"] ?? 0);
      });
      stream.on("data", (chunk: string) => {
        body += chunk;
      });
      stream.on("end", () => resolve({ status, body }));
      stream.on("close", () => {
        if (status === 0) reject(new Error("APNs stream closed without a response."));
      });
      stream.on("error", reject);
      stream.end(request.body);
    });
  }

  close(): void {
    for (const session of this.#sessions.values()) session.close();
    this.#sessions.clear();
  }

  #session(origin: string): http2.ClientHttp2Session {
    const existing = this.#sessions.get(origin);
    if (existing && !existing.closed && !existing.destroyed) return existing;
    const session = http2.connect(origin);
    const forget = () => {
      if (this.#sessions.get(origin) === session) this.#sessions.delete(origin);
    };
    session.on("error", forget);
    session.on("goaway", forget);
    session.on("close", forget);
    this.#sessions.set(origin, session);
    return session;
  }
}

function reason(response: ApnsResponse): string {
  try {
    const value = JSON.parse(response.body) as { reason?: unknown };
    return typeof value.reason === "string" ? value.reason : `HTTP ${response.status}`;
  } catch {
    return `HTTP ${response.status}`;
  }
}

function base64url(text: string): string {
  return Buffer.from(text, "utf8").toString("base64url");
}

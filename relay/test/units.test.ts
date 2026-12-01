import { describe, expect, test } from "bun:test";
import { generateKeyPairSync, verify } from "node:crypto";
import { ApnsSender, type ApnsRequest, type ApnsResponse, type ApnsTransport } from "../src/apns.ts";
import { ConfigError, loadConfig } from "../src/config.ts";
import { DecryptionError, Vault, hashSecret, newSecret } from "../src/crypto.ts";
import {
  INBOX_QUERY,
  LinearClient,
  LinearRateLimitError,
  LinearUnavailableError,
  type InboxNotification,
} from "../src/linear.ts";
import { buildPayload, describeType, detectNew } from "../src/notifications.ts";
import { MASTER_KEY } from "./fakes.ts";

describe("Vault", () => {
  const vault = new Vault(MASTER_KEY);

  test("round-trips and never emits the plaintext", () => {
    const blob = vault.seal("lin_refresh_secret", "session:1");
    expect(blob.toString("latin1")).not.toContain("lin_refresh_secret");
    expect(vault.open(blob, "session:1")).toBe("lin_refresh_secret");
  });

  test("uses a fresh nonce per seal", () => {
    expect(vault.seal("x", "a").equals(vault.seal("x", "a"))).toBe(false);
  });

  test("refuses blobs moved to another row, tampered with, or sealed under another key", () => {
    const blob = vault.seal("token", "session:1");
    expect(() => vault.open(blob, "session:2")).toThrow(DecryptionError);
    const tampered = Buffer.from(blob);
    tampered[20] = tampered[20]! ^ 1;
    expect(() => vault.open(tampered, "session:1")).toThrow(DecryptionError);
    expect(() => new Vault(Buffer.alloc(32, 9)).open(blob, "session:1")).toThrow(DecryptionError);
    expect(() => vault.open(Buffer.of(2, 1, 2), "session:1")).toThrow(DecryptionError);
  });

  test("index is keyed and deterministic", () => {
    expect(vault.index("abc")).toBe(vault.index("abc"));
    expect(vault.index("abc")).not.toBe(new Vault(Buffer.alloc(32, 9)).index("abc"));
    expect(vault.index("abc")).not.toBe(hashSecret("abc"));
  });

  test("session secrets are 256-bit base64url", () => {
    expect(newSecret()).toMatch(/^[A-Za-z0-9_-]{43}$/);
  });
});

function node(id: string, createdAt: number, readAt: number | null = null): InboxNotification {
  return {
    id,
    type: "issueNewComment",
    createdAt,
    readAt,
    actorName: null,
    issueIdentifier: null,
    issueTitle: null,
    projectName: null,
    commentBody: null,
  };
}

describe("detectNew", () => {
  test("pushes unread notifications newer than the watermark, newest first", () => {
    const result = detectNew([node("a", 100), node("b", 300), node("c", 200, 250)], { at: 150, ids: [] });
    expect(result.fresh.map((n) => n.id)).toEqual(["b"]);
    expect(result.watermark).toEqual({ at: 300, ids: ["b"] });
  });

  test("breaks timestamp ties with the ids already handled", () => {
    const first = detectNew([node("a", 100)], { at: 50, ids: [] });
    const second = detectNew([node("a", 100), node("b", 100)], first.watermark);
    expect(second.fresh.map((n) => n.id)).toEqual(["b"]);
    expect(second.watermark.ids.sort()).toEqual(["a", "b"]);
  });

  test("an empty page keeps the watermark", () => {
    expect(detectNew([], { at: 5, ids: ["x"] }).watermark).toEqual({ at: 5, ids: ["x"] });
  });
});

describe("buildPayload", () => {
  const comment: InboxNotification = {
    ...node("n1", 1),
    actorName: "Maya Chen",
    issueIdentifier: "ARC-482",
    issueTitle: "Sync conflicts",
    commentBody: "Line one\n\nline   two",
  };

  test("full mode names the issue, actor, and comment", () => {
    expect(buildPayload([comment], "full")).toEqual({
      aps: {
        alert: { title: "ARC-482 Sync conflicts", body: "Maya Chen: Line one line two" },
        sound: "default",
        "thread-id": "ARC-482",
      },
      linui: { notificationIds: ["n1"] },
    });
  });

  test("full mode falls back to the notification type", () => {
    const payload = buildPayload([{ ...node("n", 1), type: "issueStatusChanged", projectName: "Atlas" }], "full");
    expect(payload?.aps.alert).toEqual({ title: "Atlas", body: "Status changed" });
  });

  test("long text is truncated", () => {
    const payload = buildPayload([{ ...comment, commentBody: "x".repeat(500) }], "full");
    expect(payload!.aps.alert.body.length).toBeLessThanOrEqual(180);
  });

  test("minimal mode carries only a count and ids", () => {
    const payload = buildPayload([comment, node("n2", 2)], "minimal");
    expect(payload).toEqual({
      aps: { alert: { title: "Linear", body: "2 new notifications" }, sound: "default", "mutable-content": 1 },
      linui: { notificationIds: ["n1", "n2"] },
    });
  });

  test("nothing new, nothing sent", () => {
    expect(buildPayload([], "full")).toBeNull();
  });

  test("describeType", () => {
    expect(describeType("issueAssignedToYou")).toBe("Assigned to you");
    expect(describeType("projectUpdateCreated")).toBe("Update created");
    expect(describeType("issue")).toBe("New notification");
  });
});

describe("LinearClient errors", () => {
  const client = (response: Response) =>
    new LinearClient({ apiURL: "https://linear.test", clientId: "c", clientSecret: null, fetch: async () => response });

  test("RATELIMITED is a rate limit even when Linear answers HTTP 400", async () => {
    const body = { errors: [{ message: "slow down", extensions: { code: "RATELIMITED" } }] };
    const error = await client(Response.json(body, { status: 400, headers: { "retry-after": "60" } }))
      .inbox("t")
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(LinearRateLimitError);
    expect((error as LinearRateLimitError).retryAfterMs).toBe(60_000);
  });

  test("429 and 5xx map to rate limit and unavailable", async () => {
    expect(await client(new Response("", { status: 429 })).inbox("t").catch((e: unknown) => e)).toBeInstanceOf(
      LinearRateLimitError,
    );
    expect(await client(new Response("<html>", { status: 502 })).inbox("t").catch((e: unknown) => e)).toBeInstanceOf(
      LinearUnavailableError,
    );
  });
});

describe("INBOX_QUERY", () => {
  test("asks only for unread stacks and the fields the payload uses", () => {
    expect(INBOX_QUERY).toContain("inboxNotifications(first: $first, unreadOnly: true)");
    for (const field of ["... on IssueNotification", "identifier", "displayName", "comment { body }"]) {
      expect(INBOX_QUERY).toContain(field);
    }
  });
});

class RecordingTransport implements ApnsTransport {
  readonly requests: ApnsRequest[] = [];
  constructor(private readonly responses: ApnsResponse[]) {}
  async send(request: ApnsRequest): Promise<ApnsResponse> {
    this.requests.push(request);
    return this.responses.shift() ?? { status: 200, body: "" };
  }
  close(): void {}
}

describe("ApnsSender", () => {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const credentials = {
    teamId: "TEAM123456",
    keyId: "KEY1234567",
    privateKey: privateKey.export({ type: "pkcs8", format: "pem" }).toString(),
    topic: "app.linui.ios",
  };
  const payload = {
    aps: { alert: { title: "t", body: "b" } },
    linui: { notificationIds: ["n"] },
  };

  test("signs an ES256 provider token APNs can verify", () => {
    const sender = new ApnsSender(credentials, new RecordingTransport([]), () => 1_800_000_000_000);
    const [header, claims, signature] = sender.providerToken().split(".");
    expect(JSON.parse(Buffer.from(header!, "base64url").toString())).toEqual({ alg: "ES256", kid: "KEY1234567" });
    expect(JSON.parse(Buffer.from(claims!, "base64url").toString())).toEqual({ iss: "TEAM123456", iat: 1_800_000_000 });
    const ok = verify(
      "sha256",
      Buffer.from(`${header}.${claims}`),
      { key: publicKey, dsaEncoding: "ieee-p1363" },
      Buffer.from(signature!, "base64url"),
    );
    expect(ok).toBe(true);
  });

  test("reuses the provider token for 50 minutes", () => {
    let now = 1_800_000_000_000;
    const sender = new ApnsSender(credentials, new RecordingTransport([]), () => now);
    const first = sender.providerToken();
    now += 49 * 60_000;
    expect(sender.providerToken()).toBe(first);
    now += 2 * 60_000;
    expect(sender.providerToken()).not.toBe(first);
  });

  test("posts to the right host with alert headers", async () => {
    const transport = new RecordingTransport([{ status: 200, body: "" }]);
    const sender = new ApnsSender(credentials, transport);
    expect(await sender.send("ab".repeat(32), "sandbox", payload)).toEqual({ kind: "sent" });
    const request = transport.requests[0]!;
    expect(request.origin).toBe("https://api.sandbox.push.apple.com");
    expect(request.path).toBe(`/3/device/${"ab".repeat(32)}`);
    expect(request.headers).toMatchObject({
      "apns-topic": "app.linui.ios",
      "apns-push-type": "alert",
      "apns-priority": "10",
    });
    expect(request.headers.authorization).toStartWith("bearer ");
    expect(JSON.parse(request.body)).toEqual(payload);
  });

  test("maps dead tokens to unregistered", async () => {
    const gone = new ApnsSender(credentials, new RecordingTransport([{ status: 410, body: '{"reason":"Unregistered"}' }]));
    expect(await gone.send("aa", "production", payload)).toEqual({ kind: "unregistered" });
    const bad = new ApnsSender(credentials, new RecordingTransport([{ status: 400, body: '{"reason":"BadDeviceToken"}' }]));
    expect(await bad.send("aa", "production", payload)).toEqual({ kind: "unregistered" });
  });

  test("retries once with a new token after ExpiredProviderToken", async () => {
    let now = 1_800_000_000_000;
    const transport = new RecordingTransport([{ status: 403, body: '{"reason":"ExpiredProviderToken"}' }]);
    const sender = new ApnsSender(credentials, transport, () => now++);
    expect(await sender.send("aa", "production", payload)).toEqual({ kind: "sent" });
    expect(transport.requests).toHaveLength(2);
    expect(transport.requests[0]!.headers.authorization).not.toBe(transport.requests[1]!.headers.authorization);
  });

  test("reports other failures without dropping the device", async () => {
    const sender = new ApnsSender(credentials, new RecordingTransport([{ status: 429, body: '{"reason":"TooManyRequests"}' }]));
    expect(await sender.send("aa", "production", payload)).toEqual({
      kind: "failed",
      status: 429,
      reason: "TooManyRequests",
    });
  });
});

describe("loadConfig", () => {
  const base = {
    RELAY_ENCRYPTION_KEY: MASTER_KEY.toString("base64"),
    LINEAR_CLIENT_ID: "client",
    APNS_MODE: "log",
  };

  test("defaults keep the one-minute promise and send minimal content", () => {
    const config = loadConfig(base);
    expect(config.pollIntervalMs).toBe(30_000);
    expect(config.pushContent).toBe("minimal");
    expect(config.host).toBe("127.0.0.1");
    expect(config.apns).toBeNull();
    expect(config.linear.webhookSecret).toBeNull();
  });

  test("rejects weak keys, slow polling, and half-configured APNs", () => {
    expect(() => loadConfig({ ...base, RELAY_ENCRYPTION_KEY: "c2hvcnQ=" })).toThrow(ConfigError);
    expect(() => loadConfig({ ...base, RELAY_POLL_INTERVAL_SECONDS: "90" })).toThrow(ConfigError);
    expect(() => loadConfig({ ...base, RELAY_POLL_INTERVAL_SECONDS: "2" })).toThrow(ConfigError);
    expect(() => loadConfig({ ...base, RELAY_PUSH_CONTENT: "all" })).toThrow(ConfigError);
    expect(() => loadConfig({ ...base, APNS_MODE: undefined, APNS_TEAM_ID: "T" })).toThrow(/APNS_KEY_ID/);
    expect(() => loadConfig({ ...base, LINEAR_CLIENT_ID: "" })).toThrow(ConfigError);
  });

  test("parses the organization allowlist", () => {
    const config = loadConfig({ ...base, RELAY_ALLOWED_ORGANIZATION_IDS: " a , b ,," });
    expect(config.linear.allowedOrganizationIds).toEqual(["a", "b"]);
  });
});

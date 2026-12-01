import { describe, expect, test } from "bun:test";
import { createHmac } from "node:crypto";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { SCHEDULER_TICK_MS } from "../src/config.ts";
import { DEVICE, harness } from "./fakes.ts";

/** Runs the scheduler the way `Poller.start()` does, on the fake clock. */
async function runFor(h: ReturnType<typeof harness>, ms: number): Promise<void> {
  for (let elapsed = 0; elapsed < ms; elapsed += SCHEDULER_TICK_MS) {
    h.clock.advance(SCHEDULER_TICK_MS);
    await h.poller.tick();
  }
}

describe("push delivery", () => {
  test("a new notification is pushed within one poll interval", async () => {
    const h = harness();
    await h.signIn();
    await runFor(h, 5_000);
    const notification = h.linear.notify("u-pascal");
    await runFor(h, 30_000);

    expect(h.sender.sent).toHaveLength(1);
    const push = h.sender.sent[0]!;
    expect(push.token).toBe(DEVICE);
    expect(push.environment).toBe("sandbox");
    expect(push.payload.aps.alert.title).toBe("ARC-482 Sync conflicts drop offline edits");
    expect(push.payload.aps.alert.body).toBe("Maya Chen: Can you sanity-check the merge?");
    expect(push.payload.linui.notificationIds).toEqual([notification.id]);
    expect(push.at - notification.createdAt).toBeLessThanOrEqual(60_000);
  });

  test("worst-case latency stays under a minute wherever the notification lands in the cycle", async () => {
    const h = harness();
    await h.signIn();
    const latencies: number[] = [];
    for (let offset = 0; offset < 30_000; offset += 1_000) {
      h.clock.advance(1_000);
      const notification = h.linear.notify("u-pascal");
      const before = h.sender.sent.length;
      for (let waited = 0; h.sender.sent.length === before && waited <= 120_000; ) {
        h.clock.advance(SCHEDULER_TICK_MS);
        waited += SCHEDULER_TICK_MS;
        await h.poller.tick();
      }
      const push = h.sender.sent.at(-1)!;
      expect(push.payload.linui.notificationIds).toEqual([notification.id]);
      latencies.push(push.at - notification.createdAt);
    }
    expect(Math.max(...latencies)).toBeLessThanOrEqual(30_000 + SCHEDULER_TICK_MS);
  });

  test("each notification is pushed once, and read ones never", async () => {
    const h = harness();
    await h.signIn();
    h.linear.notify("u-pascal", { readAt: h.clock.now() });
    h.linear.notify("u-someone-else");
    await runFor(h, 120_000);
    expect(h.sender.sent).toHaveLength(0);

    h.linear.notify("u-pascal");
    await runFor(h, 120_000);
    expect(h.sender.sent).toHaveLength(1);
  });

  test("notifications from before sign-in are not pushed", async () => {
    const h = harness();
    h.linear.notify("u-pascal");
    h.clock.advance(1);
    await h.signIn();
    await runFor(h, 60_000);
    expect(h.sender.sent).toHaveLength(0);
  });

  test("several new notifications in one poll become one push", async () => {
    const h = harness();
    await h.signIn();
    h.clock.advance(1_000);
    h.linear.notify("u-pascal");
    h.linear.notify("u-pascal", { issue: { identifier: "ARC-9", title: "Crash" } });
    await runFor(h, 40_000);
    expect(h.sender.sent).toHaveLength(1);
    expect(h.sender.sent[0]!.payload.aps.alert.title).toBe("2 new notifications");
    expect(h.sender.sent[0]!.payload.linui.notificationIds).toHaveLength(2);
  });

  test("minimal content mode sends no Linear text through APNs", async () => {
    const h = harness({ pushContent: "minimal" });
    await h.signIn();
    h.clock.advance(1_000);
    h.linear.notify("u-pascal");
    await runFor(h, 40_000);
    const text = JSON.stringify(h.sender.sent[0]!.payload);
    expect(h.sender.sent[0]!.payload.aps.alert).toEqual({ title: "Linear", body: "New notification" });
    expect(text).not.toContain("ARC-482");
    expect(text).not.toContain("Maya");
  });

  test("sessions without devices are not polled, and a first device skips the backlog", async () => {
    const h = harness();
    const { secret } = await h.signIn("u-pascal", null);
    h.clock.advance(1_000);
    h.linear.notify("u-pascal");
    await runFor(h, 60_000);
    expect(h.linear.requests.filter((path) => path === "/graphql")).toHaveLength(1); // viewer only

    const put = await h.call("PUT", `/v1/session/devices/${DEVICE}`, { environment: "production" }, secret);
    expect(put.status).toBe(204);
    await runFor(h, 60_000);
    expect(h.sender.sent).toHaveLength(0);

    h.linear.notify("u-pascal");
    await runFor(h, 40_000);
    expect(h.sender.sent).toHaveLength(1);
    expect(h.sender.sent[0]!.environment).toBe("production");
  });

  test("APNs-unregistered devices are forgotten", async () => {
    const h = harness();
    const { secret } = await h.signIn();
    h.sender.dead.add(DEVICE);
    h.clock.advance(1_000);
    h.linear.notify("u-pascal");
    await runFor(h, 40_000);
    const status = await (await h.call("GET", "/v1/session", undefined, secret)).json();
    expect(status).toMatchObject({ status: "active", deviceCount: 0 });
  });

  test("Linear outages back off and recover without losing the notification", async () => {
    const h = harness();
    await h.signIn();
    h.clock.advance(1_000);
    h.linear.notify("u-pascal");
    h.linear.inboxStatus = 503;
    await runFor(h, 120_000);
    expect(h.sender.sent).toHaveLength(0);
    expect(h.logs.some((line) => line.includes("retry in"))).toBe(true);

    h.linear.inboxStatus = null;
    await runFor(h, 15 * 60_000);
    expect(h.sender.sent).toHaveLength(1);
  });
});

describe("tokens", () => {
  test("expiring access tokens are refreshed and the rotated pair is stored", async () => {
    const h = harness();
    h.linear.accessLifetimeMs = 10 * 60_000;
    const { sessionId } = await h.signIn();
    const first = h.store.credentials(sessionId);

    await runFor(h, 6 * 60_000);
    const second = h.store.credentials(sessionId);
    expect(second.refreshToken).not.toBe(first.refreshToken);
    expect(h.linear.refresh.get(first.refreshToken!)?.spent).toBe(true);

    h.linear.notify("u-pascal");
    await runFor(h, 40_000);
    expect(h.sender.sent).toHaveLength(1);
  });

  test("a revoked grant pauses the session and tells the device once", async () => {
    const h = harness();
    const { secret } = await h.signIn();
    for (const grant of h.linear.grants.values()) grant.revoked = true;
    await runFor(h, 120_000);

    expect(h.sender.sent).toHaveLength(1);
    expect(h.sender.sent[0]!.payload.aps.alert.body).toContain("sign in again");
    const status = await (await h.call("GET", "/v1/session", undefined, secret)).json();
    expect(status).toMatchObject({ status: "reauth" });
  });

  test("credentials and device tokens never reach disk in plaintext", async () => {
    const dir = mkdtempSync(join(tmpdir(), "linui-relay-"));
    try {
      const h = harness({ path: join(dir, "relay.sqlite") });
      const { sessionId, secret } = await h.signIn();
      const credentials = h.store.credentials(sessionId);
      h.store.close();

      const bytes = readdirSync(dir)
        .map((name) => readFileSync(join(dir, name)).toString("latin1"))
        .join("");
      expect(bytes.length).toBeGreaterThan(0);
      for (const needle of [credentials.accessToken, credentials.refreshToken!, DEVICE, secret]) {
        expect(bytes).not.toContain(needle);
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("sign-out", () => {
  test("revokes the relay's grant and deletes every server-side row", async () => {
    const h = harness();
    const { sessionId, secret } = await h.signIn();
    expect(h.linear.liveGrants()).toBe(1);

    const response = await h.call("DELETE", "/v1/session", undefined, secret);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ deleted: true, revoked: true });
    expect(h.linear.liveGrants()).toBe(0);
    expect(h.store.session(sessionId)).toBeNull();
    expect(h.store.deviceCount(sessionId)).toBe(0);
    expect((await h.call("GET", "/v1/session", undefined, secret)).status).toBe(401);

    h.linear.notify("u-pascal");
    await runFor(h, 60_000);
    expect(h.sender.sent).toHaveLength(0);
  });

  test("still deletes local data when Linear cannot be reached", async () => {
    const h = harness();
    const { sessionId, secret } = await h.signIn();
    h.linear.fetch = async () => {
      throw new Error("offline");
    };
    const response = await h.call("DELETE", "/v1/session", undefined, secret);
    expect(await response.json()).toEqual({ deleted: true, revoked: false });
    expect(h.store.session(sessionId)).toBeNull();
  });

  test("removing one device keeps the session", async () => {
    const h = harness();
    const { secret } = await h.signIn();
    expect((await h.call("DELETE", `/v1/session/devices/${DEVICE}`, undefined, secret)).status).toBe(204);
    expect((await h.call("DELETE", `/v1/session/devices/${DEVICE}`, undefined, secret)).status).toBe(404);
    const status = await (await h.call("GET", "/v1/session", undefined, secret)).json();
    expect(status).toMatchObject({ status: "active", deviceCount: 0 });
  });

  test("a device token moves to the newest session", async () => {
    const h = harness();
    const old = await h.signIn();
    await h.signIn("u-pascal");
    const status = await (await h.call("GET", "/v1/session", undefined, old.secret)).json();
    expect(status).toMatchObject({ deviceCount: 0 });
  });
});

describe("stale sessions", () => {
  test("sessions with no device for 30 days are revoked and deleted", async () => {
    const h = harness();
    const idle = await h.signIn("u-idle", null);
    const active = await h.signIn("u-active");
    h.clock.advance(29 * 24 * 60 * 60_000);
    expect(await h.poller.sweep()).toBe(0);

    h.clock.advance(2 * 24 * 60 * 60_000);
    await h.poller.tick(); // keeps the active session fresh
    expect(await h.poller.sweep()).toBe(1);
    expect(h.store.session(idle.sessionId)).toBeNull();
    expect(h.store.session(active.sessionId)).not.toBeNull();
    expect(h.linear.liveGrants()).toBe(1);
  });

  test("sessions stuck in re-authorization are cleaned up too", async () => {
    const h = harness();
    const { sessionId } = await h.signIn();
    for (const grant of h.linear.grants.values()) grant.revoked = true;
    await runFor(h, 40_000);
    expect(h.store.session(sessionId)?.status).toBe("reauth");
    h.clock.advance(31 * 24 * 60 * 60_000);
    expect(await h.poller.sweep()).toBe(1);
    expect(h.store.session(sessionId)).toBeNull();
  });

  test("retiring a session twice is harmless", async () => {
    const h = harness();
    const { sessionId } = await h.signIn();
    const [first, second] = await Promise.all([h.poller.retire(sessionId), h.poller.retire(sessionId)]);
    expect([first, second].sort()).toEqual([false, true]);
  });
});

describe("registration", () => {
  test("rejects a bad authorization code without creating a session", async () => {
    const h = harness();
    const response = await h.call("POST", "/v1/sessions", {
      authorization: { code: "nope", codeVerifier: "v".repeat(43), redirectUri: "linui://x" },
    });
    expect(response.status).toBe(400);
    expect(await response.json()).toMatchObject({ error: "invalid_grant" });
  });

  test("rejects malformed bodies and device tokens", async () => {
    const h = harness();
    expect((await h.call("POST", "/v1/sessions", "not json")).status).toBe(400);
    expect((await h.call("POST", "/v1/sessions", { authorization: {} })).status).toBe(400);
    const { secret } = await h.signIn();
    const bad = await h.call("PUT", "/v1/session/devices/not-hex", { environment: "sandbox" }, secret);
    expect(bad.status).toBe(400);
    const env = await h.call("PUT", `/v1/session/devices/${DEVICE}`, { environment: "dev" }, secret);
    expect(env.status).toBe(400);
  });

  test("requires the session secret", async () => {
    const h = harness();
    await h.signIn();
    expect((await h.call("GET", "/v1/session")).status).toBe(401);
    expect((await h.call("GET", "/v1/session", undefined, "x".repeat(43))).status).toBe(401);
    expect((await h.call("DELETE", `/v1/session/devices/${DEVICE}`)).status).toBe(401);
  });

  test("workspaces outside the allowlist are refused and their grant revoked", async () => {
    const h = harness({ allowedOrganizationIds: ["org-other"] });
    const response = await h.call("POST", "/v1/sessions", {
      authorization: { code: h.linear.issueCode("u-pascal"), codeVerifier: "v".repeat(43), redirectUri: "linui://x" },
    });
    expect(response.status).toBe(403);
    expect(h.linear.liveGrants()).toBe(0);
  });
});

describe("webhooks", () => {
  const secret = "whsec_test";
  const sign = (body: string) => createHmac("sha256", secret).update(body).digest("hex");

  test("a signed Linear webhook pulls the next poll forward", async () => {
    const h = harness({ webhookSecret: secret });
    await h.signIn();
    await runFor(h, 12_000); // first poll done; next one is ~30 s out
    h.linear.notify("u-pascal");

    const body = JSON.stringify({
      action: "create",
      type: "Comment",
      organizationId: "org-northwind",
      webhookTimestamp: h.clock.now(),
      data: { id: "c1" },
    });
    const response = await h.handler(
      new Request("http://relay.test/v1/webhooks/linear", {
        method: "POST",
        headers: { "linear-signature": sign(body), "content-type": "application/json" },
        body,
      }),
    );
    expect(response.status).toBe(200);
    await h.poller.tick();
    expect(h.sender.sent).toHaveLength(1);
  });

  test("unsigned, mis-signed, and stale webhooks are rejected", async () => {
    const h = harness({ webhookSecret: secret });
    const post = (body: string, signature?: string) =>
      h.handler(
        new Request("http://relay.test/v1/webhooks/linear", {
          method: "POST",
          headers: signature ? { "linear-signature": signature } : {},
          body,
        }),
      );
    const fresh = JSON.stringify({ organizationId: "o", webhookTimestamp: h.clock.now() });
    const stale = JSON.stringify({ organizationId: "o", webhookTimestamp: h.clock.now() - 120_000 });
    expect((await post(fresh)).status).toBe(401);
    expect((await post(fresh, sign(`${fresh} `))).status).toBe(401);
    expect((await post(stale, sign(stale))).status).toBe(401);
    expect((await post(fresh, sign(fresh))).status).toBe(200);
  });

  test("the webhook route is off unless a secret is configured", async () => {
    const h = harness();
    const response = await h.call("POST", "/v1/webhooks/linear", { organizationId: "o" });
    expect(response.status).toBe(404);
  });
});

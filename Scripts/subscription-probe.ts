// Probes Linear's undocumented GraphQL subscription endpoint (PAS-3034).
//
//   LINEAR_TOKEN=lin_oauth_... bun Scripts/subscription-probe.ts [minutes]
//
// Runs with Bun, because the header variant needs Bun's WebSocket `headers`
// option. LINEAR_TOKEN may be an OAuth access token or a personal API key.
// The token is never printed.
//
// The script tries each way of passing the token until one gets a
// `connection_ack`, then subscribes to notificationCreated / Updated /
// Archived and logs every event (type, notification id, typename) for the
// given number of minutes (default 10). Trigger events from another account
// or the Linear app: mention yourself, mark an inbox item read, archive one.
// It also logs server pings and the close code if Linear drops the socket.
// Paste the output into docs/realtime-subscriptions.md.

const url = process.env.LINEAR_WS_URL ?? "wss://api.linear.app/graphql";
const token = process.env.LINEAR_TOKEN ?? "";
const minutes = Number(process.argv[2] ?? "10");
const protocol = "graphql-transport-ws";

const subscriptions: Record<string, string> = {
  created: "subscription { notificationCreated { id __typename type readAt archivedAt updatedAt } }",
  updated: "subscription { notificationUpdated { id __typename type readAt archivedAt updatedAt } }",
  archived: "subscription { notificationArchived { id __typename type archivedAt } }",
};

type Variant = {
  name: string;
  headers?: Record<string, string>;
  payload: Record<string, string>;
};

const bearer = token.startsWith("lin_api_") ? token : `Bearer ${token}`;
const variants: Variant[] = [
  { name: "init payload { Authorization }", payload: { Authorization: bearer } },
  { name: "init payload { authorization }", payload: { authorization: bearer } },
  { name: "init payload { Authorization } without Bearer", payload: { Authorization: token } },
  { name: "upgrade header Authorization", headers: { Authorization: bearer }, payload: {} },
];

const started = Date.now();
const stamp = () => `+${((Date.now() - started) / 1000).toFixed(1)}s`;
const log = (message: string) => console.log(`${new Date().toISOString()} ${stamp()} ${message}`);

type Outcome = { acked: boolean; code?: number; reason?: string };

function attempt(variant: Variant, listenMs: number): Promise<Outcome> {
  return new Promise((resolve) => {
    let acked = false;
    // `headers` is a Bun extension to the WebSocket constructor.
    const options = { protocols: [protocol], headers: variant.headers ?? {} };
    const socket = new WebSocket(url, options as unknown as string[]);
    const stop = setTimeout(() => socket.close(1000, "probe finished"), listenMs);
    let pingTimer: ReturnType<typeof setInterval> | undefined;
    let pingSentAt = 0;

    socket.onopen = () => {
      log(`[${variant.name}] open, subprotocol=${socket.protocol || "(none)"}`);
      socket.send(JSON.stringify({ type: "connection_init", payload: variant.payload }));
    };

    socket.onmessage = (event) => {
      const message = JSON.parse(String(event.data));
      switch (message.type) {
        case "connection_ack":
          acked = true;
          log(`[${variant.name}] connection_ack payload=${JSON.stringify(message.payload ?? null)}`);
          for (const [id, query] of Object.entries(subscriptions)) {
            socket.send(JSON.stringify({ id, type: "subscribe", payload: { query } }));
          }
          pingTimer = setInterval(() => {
            pingSentAt = Date.now();
            socket.send(JSON.stringify({ type: "ping" }));
          }, 30_000);
          log(`subscribed; listening for ${minutes} min. Trigger inbox changes now.`);
          break;
        case "ping":
          log("server ping");
          socket.send(JSON.stringify({ type: "pong" }));
          break;
        case "pong":
          log(`pong after ${Date.now() - pingSentAt} ms`);
          break;
        case "next": {
          const data = message.payload?.data ?? {};
          const errors = message.payload?.errors;
          const node = Object.values(data)[0] as Record<string, unknown> | undefined;
          if (errors) {
            log(`next ${message.id} errors=${JSON.stringify(errors)}`);
          } else {
            log(`next ${message.id} ${JSON.stringify(node ?? data)}`);
          }
          break;
        }
        case "error":
          log(`error ${message.id} ${JSON.stringify(message.payload)}`);
          break;
        case "complete":
          log(`complete ${message.id}`);
          break;
        default:
          log(`unexpected message ${String(event.data).slice(0, 300)}`);
      }
    };

    socket.onerror = () => log(`[${variant.name}] socket error`);

    socket.onclose = (event) => {
      clearTimeout(stop);
      if (pingTimer) {
        clearInterval(pingTimer);
      }
      log(`[${variant.name}] close code=${event.code} reason=${JSON.stringify(event.reason)}`);
      resolve({ acked, code: event.code, reason: event.reason });
    };
  });
}

if (!token) {
  console.error("Set LINEAR_TOKEN to an OAuth access token or a personal API key.");
  process.exit(2);
}

log(`probing ${url} with ${protocol}`);
for (const variant of variants) {
  const outcome = await attempt(variant, minutes * 60_000);
  if (outcome.acked) {
    log(`result: authenticated with "${variant.name}"`);
    process.exit(0);
  }
}
log("result: no variant was acknowledged");
process.exit(1);

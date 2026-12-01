import { ApnsSender, LoggingSender, type PushSender } from "./apns.ts";
import { ConfigError, loadConfig } from "./config.ts";
import { Vault } from "./crypto.ts";
import { LinearClient } from "./linear.ts";
import { Poller } from "./poller.ts";
import { createHandler } from "./server.ts";
import { Store } from "./store.ts";

let config;
try {
  config = loadConfig();
} catch (error) {
  if (error instanceof ConfigError) {
    console.error(`linui-push-relay: ${error.message}`);
    process.exit(2);
  }
  throw error;
}

const store = new Store(config.databasePath, new Vault(config.encryptionKey));
const linear = new LinearClient({
  apiURL: config.linear.apiURL,
  clientId: config.linear.clientId,
  clientSecret: config.linear.clientSecret,
});
const sender: PushSender = config.apns ? new ApnsSender(config.apns) : new LoggingSender();
const poller = new Poller(store, linear, sender, {
  pollIntervalMs: config.pollIntervalMs,
  pushContent: config.pushContent,
});

const server = Bun.serve({
  hostname: config.host,
  port: config.port,
  fetch: createHandler({
    store,
    linear,
    poller,
    pollIntervalMs: config.pollIntervalMs,
    pushContent: config.pushContent,
    webhookSecret: config.linear.webhookSecret,
    allowedOrganizationIds: config.linear.allowedOrganizationIds,
  }),
});
poller.start();
console.log(
  `linui-push-relay listening on http://${server.hostname}:${server.port} ` +
    `(poll every ${config.pollIntervalMs / 1000}s, APNs ${config.apns ? "live" : "log-only"}, ` +
    `webhooks ${config.linear.webhookSecret ? "on" : "off"})`,
);

async function shutdown(): Promise<void> {
  await server.stop();
  await poller.stop();
  sender.close();
  store.close();
  process.exit(0);
}
process.on("SIGINT", () => void shutdown());
process.on("SIGTERM", () => void shutdown());

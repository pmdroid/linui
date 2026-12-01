import { readFileSync } from "node:fs";

export type PushContent = "minimal" | "full";

export interface ApnsCredentials {
  teamId: string;
  keyId: string;
  /** PKCS#8 PEM of the `.p8` key from the Apple developer portal. */
  privateKey: string;
  /** The iOS app's bundle identifier. */
  topic: string;
}

export interface RelayConfig {
  host: string;
  port: number;
  databasePath: string;
  /** 32-byte master key. Subkeys for sealing and device lookup are derived from it. */
  encryptionKey: Buffer;
  linear: {
    apiURL: string;
    clientId: string;
    clientSecret: string | null;
    webhookSecret: string | null;
    /** Empty means any workspace may register. */
    allowedOrganizationIds: string[];
  };
  /** `null` logs pushes instead of sending them. Only for local development. */
  apns: ApnsCredentials | null;
  pollIntervalMs: number;
  pushContent: PushContent;
}

/**
 * Poll interval bounds. The upper bound keeps the "push within about a minute"
 * promise: worst case is one interval plus one scheduler tick plus APNs delivery.
 */
export const MIN_POLL_INTERVAL_SECONDS = 10;
export const MAX_POLL_INTERVAL_SECONDS = 50;
export const SCHEDULER_TICK_MS = 2_000;

export class ConfigError extends Error {}

type Env = Record<string, string | undefined>;

export function loadConfig(env: Env = process.env): RelayConfig {
  const required = (name: string): string => {
    const value = env[name]?.trim();
    if (!value) throw new ConfigError(`${name} is required.`);
    return value;
  };
  const optional = (name: string): string | null => env[name]?.trim() || null;

  const encryptionKey = Buffer.from(required("RELAY_ENCRYPTION_KEY"), "base64");
  if (encryptionKey.length !== 32) {
    throw new ConfigError("RELAY_ENCRYPTION_KEY must be 32 random bytes, base64-encoded.");
  }

  const port = Number(env.RELAY_PORT ?? "8790");
  if (!Number.isInteger(port) || port <= 0 || port > 65_535) {
    throw new ConfigError("RELAY_PORT must be a TCP port number.");
  }

  const interval = Number(env.RELAY_POLL_INTERVAL_SECONDS ?? "30");
  if (
    !Number.isFinite(interval) ||
    interval < MIN_POLL_INTERVAL_SECONDS ||
    interval > MAX_POLL_INTERVAL_SECONDS
  ) {
    throw new ConfigError(
      `RELAY_POLL_INTERVAL_SECONDS must be between ${MIN_POLL_INTERVAL_SECONDS} and ${MAX_POLL_INTERVAL_SECONDS}.`,
    );
  }

  const pushContent = env.RELAY_PUSH_CONTENT ?? "minimal";
  if (pushContent !== "minimal" && pushContent !== "full") {
    throw new ConfigError('RELAY_PUSH_CONTENT must be "minimal" or "full".');
  }

  return {
    host: env.RELAY_HOST ?? "127.0.0.1",
    port,
    databasePath: env.RELAY_DATABASE_PATH ?? "data/relay.sqlite",
    encryptionKey,
    linear: {
      apiURL: (env.LINEAR_API_URL ?? "https://api.linear.app").replace(/\/+$/, ""),
      clientId: required("LINEAR_CLIENT_ID"),
      clientSecret: optional("LINEAR_CLIENT_SECRET"),
      webhookSecret: optional("LINEAR_WEBHOOK_SECRET"),
      allowedOrganizationIds: (env.RELAY_ALLOWED_ORGANIZATION_IDS ?? "")
        .split(",")
        .map((value) => value.trim())
        .filter(Boolean),
    },
    apns: loadApns(env),
    pollIntervalMs: interval * 1000,
    pushContent,
  };
}

function loadApns(env: Env): ApnsCredentials | null {
  if (env.APNS_MODE === "log") return null;
  const keyPath = env.APNS_PRIVATE_KEY_PATH?.trim();
  const privateKey = env.APNS_PRIVATE_KEY?.trim() || (keyPath ? readFileSync(keyPath, "utf8") : "");
  const values = {
    teamId: env.APNS_TEAM_ID?.trim() ?? "",
    keyId: env.APNS_KEY_ID?.trim() ?? "",
    privateKey,
    topic: env.APNS_TOPIC?.trim() ?? "",
  };
  const missing = Object.entries(values)
    .filter(([, value]) => !value)
    .map(([name]) => name);
  if (missing.length) {
    throw new ConfigError(
      `APNs is not configured (missing ${missing.join(", ")}). Set APNS_TEAM_ID, APNS_KEY_ID, ` +
        "APNS_TOPIC and APNS_PRIVATE_KEY or APNS_PRIVATE_KEY_PATH, or APNS_MODE=log for local development.",
    );
  }
  return values;
}

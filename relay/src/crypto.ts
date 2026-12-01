import {
  createCipheriv,
  createDecipheriv,
  createHash,
  createHmac,
  hkdfSync,
  randomBytes,
  timingSafeEqual,
} from "node:crypto";

const FORMAT_V1 = 1;
const NONCE_BYTES = 12;
const TAG_BYTES = 16;

export class DecryptionError extends Error {}

/**
 * Seals secrets at rest with AES-256-GCM.
 *
 * Blob layout: `[version:1][nonce:12][ciphertext][tag:16]`. The caller passes
 * associated data naming the row the blob belongs to (for example
 * `session:<id>`), so a blob copied into another row fails to open.
 */
export class Vault {
  readonly #sealKey: Buffer;
  readonly #indexKey: Buffer;

  constructor(masterKey: Buffer) {
    if (masterKey.length !== 32) throw new Error("Master key must be 32 bytes.");
    this.#sealKey = derive(masterKey, "linui-relay/seal/v1");
    this.#indexKey = derive(masterKey, "linui-relay/index/v1");
  }

  seal(plaintext: string, associatedData: string): Buffer {
    const nonce = randomBytes(NONCE_BYTES);
    const cipher = createCipheriv("aes-256-gcm", this.#sealKey, nonce);
    cipher.setAAD(Buffer.from(associatedData, "utf8"));
    const body = Buffer.concat([cipher.update(plaintext, "utf8"), cipher.final()]);
    return Buffer.concat([Buffer.of(FORMAT_V1), nonce, body, cipher.getAuthTag()]);
  }

  open(blob: Uint8Array, associatedData: string): string {
    const data = Buffer.from(blob);
    if (data.length < 1 + NONCE_BYTES + TAG_BYTES || data[0] !== FORMAT_V1) {
      throw new DecryptionError("Unknown sealed blob format.");
    }
    const nonce = data.subarray(1, 1 + NONCE_BYTES);
    const tag = data.subarray(data.length - TAG_BYTES);
    const body = data.subarray(1 + NONCE_BYTES, data.length - TAG_BYTES);
    try {
      const decipher = createDecipheriv("aes-256-gcm", this.#sealKey, nonce);
      decipher.setAAD(Buffer.from(associatedData, "utf8"));
      decipher.setAuthTag(tag);
      return Buffer.concat([decipher.update(body), decipher.final()]).toString("utf8");
    } catch {
      throw new DecryptionError("Sealed blob failed authentication.");
    }
  }

  /**
   * Keyed, deterministic lookup id for a value we must find again but do not
   * want stored in the clear (APNs device tokens).
   */
  index(value: string): string {
    return createHmac("sha256", this.#indexKey).update(value, "utf8").digest("hex");
  }
}

function derive(masterKey: Buffer, info: string): Buffer {
  return Buffer.from(hkdfSync("sha256", masterKey, Buffer.alloc(0), info, 32));
}

/** 256-bit random bearer secret, base64url without padding. */
export function newSecret(): string {
  return randomBytes(32).toString("base64url");
}

export function newId(): string {
  return crypto.randomUUID();
}

/** Session secrets are stored only as SHA-256; they are high-entropy, so no KDF is needed. */
export function hashSecret(secret: string): string {
  return createHash("sha256").update(secret, "utf8").digest("hex");
}

export function constantTimeEqual(a: string, b: string): boolean {
  const left = Buffer.from(a, "utf8");
  const right = Buffer.from(b, "utf8");
  return left.length === right.length && timingSafeEqual(left, right);
}

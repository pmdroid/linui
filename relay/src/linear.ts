import type { Credentials } from "./store.ts";

export type Fetch = (input: string, init?: RequestInit) => Promise<Response>;

/** The grant is gone (revoked, expired refresh token, or code already used). Re-authorization is needed. */
export class LinearAuthError extends Error {}

/** Linear asked us to slow down. */
export class LinearRateLimitError extends Error {
  constructor(readonly retryAfterMs: number | null) {
    super("Linear rate limit reached.");
  }
}

/** Anything else: network failure, 5xx, malformed response. Retry later. */
export class LinearUnavailableError extends Error {}

export interface Viewer {
  userId: string;
  organizationId: string;
}

/** The subset of an inbox notification the relay needs to decide and describe a push. */
export interface InboxNotification {
  id: string;
  type: string;
  createdAt: number;
  readAt: number | null;
  actorName: string | null;
  issueIdentifier: string | null;
  issueTitle: string | null;
  projectName: string | null;
  commentBody: string | null;
}

/**
 * `inboxNotifications` returns one node per inbox stack (the newest member),
 * newest first. `unreadOnly` drops stacks the user has already read on another
 * device, so they never trigger a push.
 */
export const INBOX_QUERY = `query RelayInbox($first: Int) {
  inboxNotifications(first: $first, unreadOnly: true) {
    nodes {
      id
      type
      createdAt
      readAt
      actor { displayName }
      ... on IssueNotification {
        issue { identifier title }
        comment { body }
      }
      ... on ProjectNotification {
        project { name }
      }
    }
  }
}`;

const VIEWER_QUERY = `query RelayViewer { viewer { id organization { id } } }`;

const REQUEST_TIMEOUT_MS = 15_000;

export interface AuthorizationCodeGrant {
  code: string;
  codeVerifier: string;
  redirectUri: string;
}

export class LinearClient {
  constructor(
    private readonly options: {
      apiURL: string;
      clientId: string;
      clientSecret: string | null;
      fetch?: Fetch;
      now?: () => number;
    },
  ) {}

  /**
   * Exchanges an authorization code the app obtained for the relay. The relay
   * gets its own grant, separate from the app's: Linear rotates refresh tokens,
   * so two holders of one refresh token would log each other out.
   */
  exchangeCode(grant: AuthorizationCodeGrant): Promise<Credentials> {
    return this.#token({
      grant_type: "authorization_code",
      code: grant.code,
      code_verifier: grant.codeVerifier,
      redirect_uri: grant.redirectUri,
    });
  }

  refresh(refreshToken: string): Promise<Credentials> {
    return this.#token({ grant_type: "refresh_token", refresh_token: refreshToken });
  }

  /** Best-effort RFC 7009 revocation. Returns false when Linear did not confirm it. */
  async revoke(token: string, hint: "access_token" | "refresh_token"): Promise<boolean> {
    try {
      const response = await this.#fetch(`${this.options.apiURL}/oauth/revoke`, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ token, token_type_hint: hint }),
      });
      return response.ok;
    } catch {
      return false;
    }
  }

  /** Revokes both halves of a stored grant. True when Linear confirmed at least one. */
  async revokeGrant(credentials: Credentials): Promise<boolean> {
    const results = await Promise.all([
      credentials.refreshToken
        ? this.revoke(credentials.refreshToken, "refresh_token")
        : Promise.resolve(false),
      this.revoke(credentials.accessToken, "access_token"),
    ]);
    return results.some(Boolean);
  }

  async viewer(accessToken: string): Promise<Viewer> {
    const data = (await this.#graphql(accessToken, VIEWER_QUERY, {})) as {
      viewer?: { id?: unknown; organization?: { id?: unknown } };
    };
    const userId = data.viewer?.id;
    const organizationId = data.viewer?.organization?.id;
    if (typeof userId !== "string" || typeof organizationId !== "string") {
      throw new LinearUnavailableError("viewer response was missing ids.");
    }
    return { userId, organizationId };
  }

  async inbox(accessToken: string, first = 50): Promise<InboxNotification[]> {
    const data = (await this.#graphql(accessToken, INBOX_QUERY, { first })) as {
      inboxNotifications?: { nodes?: unknown[] };
    };
    const nodes = data.inboxNotifications?.nodes;
    if (!Array.isArray(nodes)) {
      throw new LinearUnavailableError("inboxNotifications response had no nodes.");
    }
    return nodes.flatMap((node) => {
      const parsed = parseNode(node);
      return parsed ? [parsed] : [];
    });
  }

  async #token(form: Record<string, string>): Promise<Credentials> {
    const body = new URLSearchParams({ ...form, client_id: this.options.clientId });
    if (this.options.clientSecret) body.set("client_secret", this.options.clientSecret);
    const response = await this.#fetch(`${this.options.apiURL}/oauth/token`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body,
    });
    if (response.status === 400 || response.status === 401) {
      const error = await readJSON(response);
      throw new LinearAuthError(
        `Linear rejected the token request (${String(error?.error ?? response.status)}).`,
      );
    }
    rejectUnavailable(response);
    const json = await readJSON(response);
    const accessToken = json?.access_token;
    if (typeof accessToken !== "string" || !accessToken) {
      throw new LinearUnavailableError("Token response had no access_token.");
    }
    const expiresIn = typeof json?.expires_in === "number" ? json.expires_in : null;
    const now = this.options.now?.() ?? Date.now();
    return {
      accessToken,
      refreshToken: typeof json?.refresh_token === "string" ? json.refresh_token : null,
      expiresAt: expiresIn === null ? null : now + expiresIn * 1000,
      scope: typeof json?.scope === "string" ? json.scope : "",
    };
  }

  async #graphql(
    accessToken: string,
    query: string,
    variables: Record<string, unknown>,
  ): Promise<unknown> {
    const response = await this.#fetch(`${this.options.apiURL}/graphql`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: `Bearer ${accessToken}` },
      body: JSON.stringify({ query, variables }),
    });
    if (response.status === 401) throw new LinearAuthError("Linear rejected the access token.");
    if (response.status === 429) throw new LinearRateLimitError(retryAfter(response));
    // Linear reports some GraphQL errors, RATELIMITED included, with HTTP 400,
    // so read the error codes before judging the status.
    const json = (await readJSON(response)) as {
      data?: unknown;
      errors?: { message?: string; extensions?: { code?: string } }[];
    } | null;
    const errors = json?.errors ?? [];
    const codes = errors.map((error) => error.extensions?.code?.toUpperCase());
    if (codes.includes("RATELIMITED")) throw new LinearRateLimitError(retryAfter(response));
    if (codes.includes("AUTHENTICATION_ERROR")) {
      throw new LinearAuthError("Linear rejected the access token.");
    }
    rejectUnavailable(response);
    if (!json?.data) {
      throw new LinearUnavailableError(errors[0]?.message ?? "GraphQL response had no data.");
    }
    return json.data;
  }

  async #fetch(url: string, init: RequestInit): Promise<Response> {
    const doFetch = this.options.fetch ?? fetch;
    try {
      return await doFetch(url, { ...init, signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS) });
    } catch (error) {
      throw new LinearUnavailableError(`Request to Linear failed: ${String(error)}`);
    }
  }
}

function rejectUnavailable(response: Response): void {
  if (response.status === 429) throw new LinearRateLimitError(retryAfter(response));
  if (!response.ok) throw new LinearUnavailableError(`Linear answered HTTP ${response.status}.`);
}

function retryAfter(response: Response): number | null {
  const seconds = Number(response.headers.get("retry-after"));
  if (Number.isFinite(seconds) && seconds > 0) return seconds * 1000;
  const reset = Number(response.headers.get("x-ratelimit-requests-reset"));
  if (Number.isFinite(reset) && reset > 0) return Math.max(0, reset - Date.now());
  return null;
}

async function readJSON(response: Response): Promise<Record<string, unknown> | null> {
  try {
    const value: unknown = await response.json();
    return value && typeof value === "object" ? (value as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

function parseNode(raw: unknown): InboxNotification | null {
  if (!raw || typeof raw !== "object") return null;
  const node = raw as Record<string, any>;
  const createdAt = Date.parse(String(node.createdAt));
  if (typeof node.id !== "string" || !Number.isFinite(createdAt)) return null;
  const readAt = node.readAt ? Date.parse(String(node.readAt)) : NaN;
  const text = (value: unknown): string | null =>
    typeof value === "string" && value.length > 0 ? value : null;
  return {
    id: node.id,
    type: text(node.type) ?? "notification",
    createdAt,
    readAt: Number.isFinite(readAt) ? readAt : null,
    actorName: text(node.actor?.displayName),
    issueIdentifier: text(node.issue?.identifier),
    issueTitle: text(node.issue?.title),
    projectName: text(node.project?.name),
    commentBody: text(node.comment?.body),
  };
}

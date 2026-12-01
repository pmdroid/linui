import type { AlertPayload } from "./apns.ts";
import type { PushContent } from "./config.ts";
import type { InboxNotification } from "./linear.ts";
import type { Watermark } from "./store.ts";

/**
 * Splits an inbox page into notifications that need a push and the watermark
 * to store afterwards. A notification is new when it is unread and newer than
 * the watermark; equal timestamps are told apart by the ids already handled.
 */
export function detectNew(
  nodes: InboxNotification[],
  watermark: Watermark,
): { fresh: InboxNotification[]; watermark: Watermark } {
  const seen = new Set(watermark.ids);
  const fresh = nodes
    .filter(
      (node) =>
        node.readAt === null &&
        (node.createdAt > watermark.at || (node.createdAt === watermark.at && !seen.has(node.id))),
    )
    .sort((a, b) => b.createdAt - a.createdAt);

  const newest = nodes.reduce((max, node) => Math.max(max, node.createdAt), watermark.at);
  const ids = new Set(newest === watermark.at ? watermark.ids : []);
  for (const node of nodes) if (node.createdAt === newest) ids.add(node.id);
  return { fresh, watermark: { at: newest, ids: [...ids] } };
}

const MAX_BODY = 180;

/**
 * One push per poll: a single notification gets its own alert, several are
 * coalesced. `minimal` sends no Linear content through Apple, only a count;
 * `full` includes issue identifier, title, actor, and comment text.
 */
export function buildPayload(fresh: InboxNotification[], content: PushContent): AlertPayload | null {
  const first = fresh[0];
  if (!first) return null;
  const notificationIds = fresh.map((node) => node.id);

  if (content === "minimal") {
    return {
      aps: {
        alert: {
          title: "Linear",
          body: fresh.length === 1 ? "New notification" : `${fresh.length} new notifications`,
        },
        sound: "default",
        "mutable-content": 1,
      },
      linui: { notificationIds },
    };
  }

  if (fresh.length > 1) {
    const subjects = unique(fresh.map(subject)).slice(0, 3).join(", ");
    return {
      aps: {
        alert: { title: `${fresh.length} new notifications`, body: truncate(subjects) },
        sound: "default",
      },
      linui: { notificationIds },
    };
  }

  const detail = first.commentBody ? oneLine(first.commentBody) : describeType(first.type);
  const body = first.actorName ? `${first.actorName}: ${detail}` : detail;
  return {
    aps: {
      alert: { title: truncate(subject(first)), body: truncate(body) },
      sound: "default",
      ...(first.issueIdentifier ? { "thread-id": first.issueIdentifier } : {}),
    },
    linui: { notificationIds },
  };
}

function subject(node: InboxNotification): string {
  if (node.issueIdentifier && node.issueTitle) return `${node.issueIdentifier} ${node.issueTitle}`;
  return node.issueIdentifier ?? node.issueTitle ?? node.projectName ?? "Linear";
}

/** Turns `issueNewComment` into `New comment`. */
export function describeType(type: string): string {
  const words = type
    .replace(/^(issue|project|document|initiative)/, "")
    .replace(/([a-z])([A-Z])/g, "$1 $2")
    .trim()
    .toLowerCase();
  if (!words) return "New notification";
  return words.charAt(0).toUpperCase() + words.slice(1);
}

function oneLine(text: string): string {
  return text.replace(/\s+/g, " ").trim();
}

function truncate(text: string): string {
  return text.length <= MAX_BODY ? text : `${text.slice(0, MAX_BODY - 1)}…`;
}

function unique(values: string[]): string[] {
  return [...new Set(values)];
}

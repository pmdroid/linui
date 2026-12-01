#!/usr/bin/env bash
# PAS-3071: does Linear's private sync API (client-api.linear.app/sync/batch)
# accept LinUI's OAuth bearer token, and does PullRequestDetails carry the
# guided review? See docs/guided-review-spike.md.
#
# Read-only. It sends one GraphQL query to api.linear.app and up to three
# POST /sync/batch reads. It never sends cookies, never runs a mutation and
# never syncs anything back. sync/batch is undocumented and can change or
# disappear without notice; nothing in the app calls it.
#
# The raw responses stay in a temporary directory that is deleted on exit.
# The script prints only HTTP statuses, error codes, model names and field
# names, so its output can be pasted into the findings doc. Don't commit raw
# responses, HAR files or browser sessions.
#
# Usage:
#   LINEAR_ACCESS_TOKEN=... Scripts/guided-review-spike.sh
#
# Environment:
#   LINEAR_ACCESS_TOKEN  LinUI's OAuth access token (the one it sends to api.linear.app/graphql).
#   PULL_REQUEST_ID      Optional Linear PullRequest uuid. Defaults to the pullRequestId of
#                        the newest PullRequestNotification in the viewer's inbox.
#   LINEAR_GRAPHQL_URL   Defaults to https://api.linear.app/graphql.
#   SYNC_BATCH_URL       Defaults to https://client-api.linear.app/sync/batch.
set -euo pipefail

for tool in curl jq uuidgen; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "${tool} is required." >&2
    exit 1
  fi
done

TOKEN="${LINEAR_ACCESS_TOKEN:?Set LINEAR_ACCESS_TOKEN to the OAuth access token LinUI uses.}"
GRAPHQL_URL="${LINEAR_GRAPHQL_URL:-https://api.linear.app/graphql}"
BATCH_URL="${SYNC_BATCH_URL:-https://client-api.linear.app/sync/batch}"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
chmod 700 "${WORK}"

# 1. Public GraphQL: the IDs the sync headers want, and a PullRequest uuid.
viewer_query='{ viewer { id organization { id } }
  notifications(first: 100) { nodes { __typename ... on PullRequestNotification { pullRequestId } } } }'
graphql_status="$(curl -sS -o "${WORK}/viewer.json" -w '%{http_code}' -X POST "${GRAPHQL_URL}" \
  -H 'content-type: application/json' -H "Authorization: Bearer ${TOKEN}" \
  --data "$(jq -n --arg query "${viewer_query}" '{query: $query}')")"
echo "## Public GraphQL"
echo "viewer query: HTTP ${graphql_status}"
USER_ID="$(jq -r '.data.viewer.id // empty' "${WORK}/viewer.json" 2>/dev/null || true)"
ORG_ID="$(jq -r '.data.viewer.organization.id // empty' "${WORK}/viewer.json" 2>/dev/null || true)"
PR_ID="${PULL_REQUEST_ID:-$(jq -r '[.data.notifications.nodes[]? | .pullRequestId // empty][0] // empty' \
  "${WORK}/viewer.json" 2>/dev/null || true)}"
presence() {
  if [[ -n "$1" ]]; then echo found; else echo missing; fi
}
echo "viewer.id: $(presence "${USER_ID}")"
echo "viewer.organization.id: $(presence "${ORG_ID}")"
echo "PullRequest uuid: $(presence "${PR_ID}")"
PR_ID="${PR_ID:-00000000-0000-4000-8000-000000000000}"

# 2. sync/batch, the body the web app sends. clientDatabaseId is a client-made
# id (the web app generates one per local database); firstSyncId is the last
# sync id the client has seen, and LinUI has none.
body="$(jq -n --arg db "$(uuidgen | tr 'A-Z' 'a-z')" --arg pr "${PR_ID}" '{
  clientDatabaseId: $db,
  firstSyncId: 0,
  requests: [
    {indexedKey: "revertedPullRequestId", keyValue: $pr, modelName: "PullRequest"},
    {indexedKey: "pullRequestId", keyValue: $pr, modelName: "PullRequestDetails"}
  ]
}')"

summarize() {
  local file="$1"
  # The body may be one JSON document or newline-delimited JSON.
  jq -R -r 'fromjson? // empty
    | [.. | objects | select(has("__class") or has("modelName")) | (.__class // .modelName)]
    | unique | .[]' "${file}" | sort -u | sed 's/^/  model: /'
  jq -R -r 'fromjson? // empty | [.. | objects | select(has("storyData"))][]
    | .storyData as $s
    | "  storyData: " + (if $s == null then "null" else ($s | keys | join(", ")) end),
      (if ($s | type) == "object" and ($s.sections | type) == "array" then
        "  sections: \($s.sections | length); first section keys: \($s.sections[0] // {} | keys | join(", "))"
      else empty end),
      (if ($s | type) == "object" and ($s.guideV2 | type) == "object" then
        "  guideV2 keys: \($s.guideV2 | keys | join(", "))"
      else empty end)' "${file}"
}

batch() {
  local name="$1"
  shift
  local status
  status="$(curl -sS -o "${WORK}/${name}.out" -D "${WORK}/${name}.headers" -w '%{http_code}' \
    -X POST "${BATCH_URL}" -H 'content-type: application/json' "$@" --data "${body}")"
  echo "### ${name}: HTTP ${status}"
  if [[ "${status}" != 2* ]]; then
    jq -r '"  error: \(.extensions.code // .code // "?") \(.error // .errors[0].message // "")"' \
      "${WORK}/${name}.out" 2>/dev/null || head -c 200 "${WORK}/${name}.out"
    echo
  else
    echo "  content-type: $(grep -i '^content-type:' "${WORK}/${name}.headers" | cut -d' ' -f2- | tr -d '\r')"
    summarize "${WORK}/${name}.out"
  fi
}

echo
echo "## sync/batch"
batch "bearer-only" -H "Authorization: Bearer ${TOKEN}"
batch "bearer-and-client-headers" -H "Authorization: Bearer ${TOKEN}" \
  -H "linear-client-id: linui-spike-$(uuidgen | cut -c1-8)" -H "linear-client-version: linui-spike" \
  ${USER_ID:+-H "user: ${USER_ID}"} ${ORG_ID:+-H "organization: ${ORG_ID}"}
batch "bare-token" -H "Authorization: ${TOKEN}" \
  ${USER_ID:+-H "user: ${USER_ID}"} ${ORG_ID:+-H "organization: ${ORG_ID}"}

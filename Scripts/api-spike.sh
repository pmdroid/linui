#!/usr/bin/env bash
# Runs LinUI's GraphQL operations against the live Linear API and records
# what comes back. Inbox and IssueDetail come from GraphQL/Operations (the
# codegen set). The inbox mutations in Scripts/api-spike/{InboxNotificationUpdate,
# NotificationArchive,NotificationUnarchive}.graphql are the ones LinearAPI's
# InboxMutation sends. Raw responses stay in the output directory (git-ignored).
# summary.md holds only counts, field names and URL shapes, so it can be
# copied into docs/api-findings.md.
#
# Usage:
#   Scripts/api-spike.sh login [scopes]   OAuth + PKCE sign-in, default scopes "read,write"
#   Scripts/api-spike.sh read             Inbox, IssueDetail, notification types, GitHub attachments
#   Scripts/api-spike.sh mutate           Read/snooze/archive one notification, then put it back
#   Scripts/api-spike.sh refresh          One refresh-token grant
#
# Environment:
#   LINEAR_CLIENT_ID        OAuth client ID (login, refresh). Falls back to Config/oauth.json.
#   LINEAR_CLIENT_SECRET    Optional. Sent only when set.
#   LINEAR_REDIRECT_URI     Defaults to Config/oauth.json or http://localhost:8787/oauth/callback.
#   LINEAR_ACCESS_TOKEN     read,write token (read, mutate).
#   LINEAR_READ_ONLY_TOKEN  Optional read-only token. mutate tries every mutation with it first.
#   LINEAR_REFRESH_TOKEN    refresh token (refresh).
#   NOTIFICATION_ID         Optional. The notification mutate works on.
#   ISSUE_ID                Optional. Extra issue for IssueDetail.
#   SPIKE_OUT               Output directory. Defaults to build/api-spike.
#   LINEAR_GRAPHQL_URL, LINEAR_AUTHORIZE_URL, LINEAR_TOKEN_URL
#                           Override the endpoints, for example to point at a mock server.
#   SPIKE_REUSE_OLD_REFRESH Set to 1 to try the old refresh token again right after the
#                           refresh, then refresh once more with the newest token.
set -euo pipefail

cd "$(dirname "$0")/.."

for tool in curl jq openssl; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "${tool} is required." >&2
    exit 1
  fi
done

GRAPHQL_URL="${LINEAR_GRAPHQL_URL:-https://api.linear.app/graphql}"
AUTHORIZE_URL="${LINEAR_AUTHORIZE_URL:-https://linear.app/oauth/authorize}"
TOKEN_URL="${LINEAR_TOKEN_URL:-https://api.linear.app/oauth/token}"
SPIKE="Scripts/api-spike"
OUT="${SPIKE_OUT:-build/api-spike}"
mkdir -p "${OUT}"
chmod 700 "${OUT}"
SUMMARY="${OUT}/summary.md"
SECRETS="$(mktemp -d)"
trap 'rm -rf "${SECRETS}"' EXIT
# One document per operation, so a server that lacks one field fails only the
# check that uses it. Apollo adds __typename to every selection when it sends a
# query; the inbox node needs it here too, because it picks the bucket.
# IssueDetail uses the UserSummary fragment from Inbox.graphql.
INBOX_DOC="${SECRETS}/Inbox.graphql"
ISSUE_DOC="${SECRETS}/IssueDetail.graphql"
awk '{ print } /^fragment InboxNotification on Notification \{$/ { print "  __typename" }' \
  GraphQL/Operations/Inbox.graphql >"${INBOX_DOC}"
{
  cat GraphQL/Operations/IssueDetail.graphql
  awk '/^fragment UserSummary /,/^}/' GraphQL/Operations/Inbox.graphql
} >"${ISSUE_DOC}"

config_value() {
  local key="$1"
  if [[ -f Config/oauth.json ]]; then
    jq -r --arg key "${key}" '.[$key] // empty' Config/oauth.json
  fi
}

client_id() {
  local id="${LINEAR_CLIENT_ID:-$(config_value linearClientID)}"
  if [[ -z "${id}" || "${id}" == YOUR_* ]]; then
    echo "Set LINEAR_CLIENT_ID or a real linearClientID in Config/oauth.json." >&2
    exit 1
  fi
  printf '%s' "${id}"
}

redirect_uri() {
  local uri="${LINEAR_REDIRECT_URI:-$(config_value linearRedirectURI)}"
  printf '%s' "${uri:-http://localhost:8787/oauth/callback}"
}

require_env() {
  if [[ -z "${!1:-}" ]]; then
    echo "Set $1." >&2
    exit 1
  fi
}

# Writes the bearer header to a private file so the token never shows up in
# the process list.
auth_header_file() {
  local token="$1" file
  file="$(mktemp "${SECRETS}/auth.XXXXXX")"
  printf 'Authorization: Bearer %s\n' "${token}" >"${file}"
  printf '%s' "${file}"
}

# gql TOKEN FILE OPERATION VARIABLES_JSON NAME
# Writes NAME.json (body), NAME.headers and NAME.status to the output directory.
gql() {
  local token="$1" file="$2" operation="$3" variables="$4" name="$5" header
  header="$(auth_header_file "${token}")"
  jq -n --rawfile query "${file}" --arg operation "${operation}" --argjson variables "${variables}" \
    '{query: $query, operationName: $operation, variables: $variables}' >"${SECRETS}/request.json"
  curl -sS -o "${OUT}/${name}.json" -D "${OUT}/${name}.headers" -w '%{http_code}' \
    -H @"${header}" -H 'Content-Type: application/json' \
    --data-binary @"${SECRETS}/request.json" "${GRAPHQL_URL}" >"${OUT}/${name}.status"
}

status_of() {
  cat "${OUT}/$1.status"
}

errors_of() {
  jq -c '[.errors[]? | {message: (.message | gsub("`"; "'"'"'")), code: (.extensions.code // .extensions.type // null)}]' "${OUT}/$1.json" 2>/dev/null ||
    echo '"response was not JSON"'
}

rate_limit_headers() {
  grep -iE '^(x-ratelimit|x-complexity|retry-after)' "$1" | tr -d '\r' | sort || true
}

# Replaces owner and repository with placeholders so private repo names stay
# out of the summary.
url_shape_filter='
  if test("^https://github\\.com/[^/]+/[^/]+/pull/[0-9]+$") then "https://github.com/{owner}/{repo}/pull/{number}"
  else sub("^(?<scheme>https?://[^/]+)/.*$"; "\(.scheme)/… (other)") end'

# page_all TOKEN FILE OPERATION FIELD NAME MAX_PAGES PAGE_SIZE
page_all() {
  local token="$1" file="$2" operation="$3" field="$4" name="$5" max_pages="$6" first="$7"
  local after="null" page=1
  : >"${OUT}/${name}.nodes.jsonl"
  while ((page <= max_pages)); do
    gql "${token}" "${file}" "${operation}" "{\"first\": ${first}, \"after\": ${after}}" "${name}.page${page}"
    if [[ "$(status_of "${name}.page${page}")" != "200" ]] || ! jq -e ".data.${field}" "${OUT}/${name}.page${page}.json" >/dev/null; then
      echo "${operation} page ${page} failed: HTTP $(status_of "${name}.page${page}") $(errors_of "${name}.page${page}")" >&2
      return 1
    fi
    jq -c ".data.${field}.nodes[]" "${OUT}/${name}.page${page}.json" >>"${OUT}/${name}.nodes.jsonl"
    if [[ "$(jq -r ".data.${field}.pageInfo.hasNextPage" "${OUT}/${name}.page${page}.json")" != "true" ]]; then
      break
    fi
    after="$(jq ".data.${field}.pageInfo.endCursor" "${OUT}/${name}.page${page}.json")"
    page=$((page + 1))
  done
  jq -s . "${OUT}/${name}.nodes.jsonl" >"${OUT}/${name}.nodes.json"
}

count_by() {
  jq -r "group_by($2) | map({key: (.[0] | $2 | tostring), count: length}) | sort_by(-.count) | .[] | \"| \`\(.key)\` | \(.count) |\"" "$1"
}

cmd_login() {
  local scopes="${1:-read,write}" id redirect verifier challenge state url pasted code returned_state file
  id="$(client_id)"
  redirect="$(redirect_uri)"
  verifier="$(openssl rand -base64 48 | tr -d '\n=' | tr '+/' '-_' | cut -c1-64)"
  challenge="$(printf '%s' "${verifier}" | openssl dgst -sha256 -binary | openssl base64 -A | tr -d '=' | tr '+/' '-_')"
  state="$(openssl rand -hex 16)"
  url="${AUTHORIZE_URL}?client_id=$(jq -rn --arg v "${id}" '$v|@uri')&redirect_uri=$(jq -rn --arg v "${redirect}" '$v|@uri')"
  url+="&response_type=code&scope=$(jq -rn --arg v "${scopes}" '$v|@uri')&state=${state}"
  url+="&code_challenge=${challenge}&code_challenge_method=S256&actor=user"
  echo "Open this URL and approve:"
  echo
  echo "  ${url}"
  echo
  echo "Nothing listens on the redirect URI. Copy the full URL from the browser's address bar after the redirect."
  read -r -p "Redirect URL: " pasted
  code="$(jq -rn --arg u "${pasted}" '$u | capture("[?&]code=(?<c>[^&#]+)").c // empty')"
  returned_state="$(jq -rn --arg u "${pasted}" '$u | capture("[?&]state=(?<s>[^&#]+)").s // empty')"
  if [[ -z "${code}" || "${returned_state}" != "${state}" ]]; then
    echo "The pasted URL has no code or the state does not match." >&2
    exit 1
  fi
  file="${OUT}/tokens-${scopes//,/-}.json"
  local form=(--data-urlencode grant_type=authorization_code --data-urlencode "code=${code}"
    --data-urlencode "redirect_uri=${redirect}" --data-urlencode "client_id=${id}"
    --data-urlencode "code_verifier=${verifier}")
  if [[ -n "${LINEAR_CLIENT_SECRET:-}" ]]; then
    printf 'client_secret=%s' "$(jq -rn --arg v "${LINEAR_CLIENT_SECRET}" '$v|@uri')" >"${SECRETS}/secret.form"
    form+=(--data @"${SECRETS}/secret.form")
  fi
  (
    umask 077
    curl -sS -o "${file}" -D "${OUT}/login-${scopes//,/-}.headers" -w '%{http_code}\n' "${form[@]}" "${TOKEN_URL}" >"${OUT}/login-${scopes//,/-}.status"
  )
  echo "HTTP $(cat "${OUT}/login-${scopes//,/-}.status")"
  jq '{token_type, scope, expires_in, has_refresh_token: (.refresh_token != null), error, error_description}' "${file}"
  echo "Tokens saved to ${file}. Keep it out of git."
}

cmd_read() {
  require_env LINEAR_ACCESS_TOKEN
  local token="${LINEAR_ACCESS_TOKEN}"
  {
    echo "# Live read results"
    echo
    echo "Run at $(date -u +%Y-%m-%dT%H:%M:%SZ)."
    echo
  } >"${SUMMARY}"

  gql "${token}" "${SPIKE}/Viewer.graphql" SpikeViewer '{}' viewer
  {
    echo "## Viewer"
    echo
    echo "HTTP $(status_of viewer). Rate-limit headers on a plain query:"
    echo
    echo '```'
    rate_limit_headers "${OUT}/viewer.headers"
    echo '```'
    echo
  } >>"${SUMMARY}"

  echo "Inbox…"
  {
    echo "## Inbox query"
    echo
  } >>"${SUMMARY}"
  if page_all "${token}" "${INBOX_DOC}" Inbox inboxNotifications inbox 20 50; then
    local inbox="${OUT}/inbox.nodes.json"
    {
      echo "Succeeded. $(jq length "${inbox}") inbox rows."
      echo
      echo "| __typename | count |"
      echo "| --- | --- |"
      count_by "${inbox}" .__typename
      echo
      echo "| type | count |"
      echo "| --- | --- |"
      count_by "${inbox}" .type
      echo
      echo "| category | count |"
      echo "| --- | --- |"
      count_by "${inbox}" .category
      echo
      echo "type and category pairs:"
      echo
      echo '```'
      jq -r 'map("\(.__typename)  \(.type)  \(.category)") | unique | .[]' "${inbox}"
      echo '```'
      echo
      echo "Rows with a botActor and no actor: $(jq '[.[] | select(.actor == null and .botActor != null)] | length' "${inbox}")."
      echo
    } >>"${SUMMARY}"
  else
    {
      echo "Failed: HTTP $(status_of inbox.page1) $(errors_of inbox.page1)"
      echo
    } >>"${SUMMARY}"
  fi

  echo "All notifications…"
  {
    echo "## All notifications, archived included"
    echo
  } >>"${SUMMARY}"
  if page_all "${token}" "${SPIKE}/Notifications.graphql" SpikeNotifications notifications notifications 4 250; then
    local all="${OUT}/notifications.nodes.json"
    {
      echo "$(jq length "${all}") rows (first 1,000 at most)."
      echo
      echo "| type | count |"
      echo "| --- | --- |"
      count_by "${all}" .type
      echo
      echo "| category | count |"
      echo "| --- | --- |"
      count_by "${all}" .category
      echo
      echo "type and category pairs:"
      echo
      echo '```'
      jq -r 'map("\(.__typename)  \(.type)  \(.category)") | unique | .[]' "${all}"
      echo '```'
      echo
      echo "Bot actor type/subType pairs: $(jq -c '[.[] | .botActor | select(. != null) | "\(.type)/\(.subType)"] | unique' "${all}")."
      echo
    } >>"${SUMMARY}"
  else
    echo "Failed: HTTP $(status_of notifications.page1) $(errors_of notifications.page1)" >>"${SUMMARY}"
    echo >>"${SUMMARY}"
  fi

  echo "IssueDetail…"
  {
    echo "## IssueDetail query"
    echo
  } >>"${SUMMARY}"
  local issues=()
  if [[ -n "${ISSUE_ID:-}" ]]; then
    issues+=("${ISSUE_ID}")
  fi
  if [[ -f "${OUT}/inbox.nodes.json" ]]; then
    while IFS= read -r id; do
      issues+=("${id}")
    done < <(jq -r '[.[] | .issue.id // empty] | unique | .[:3][]' "${OUT}/inbox.nodes.json")
  fi
  local index=0
  for id in "${issues[@]}"; do
    index=$((index + 1))
    gql "${token}" "${ISSUE_DOC}" IssueDetail "$(jq -n --arg id "${id}" '{id: $id}')" "issue${index}"
    {
      echo "- issue ${index}: HTTP $(status_of "issue${index}"), errors $(errors_of "issue${index}"),"
      echo "  $(jq -r '.data.issue | if . == null then "no issue" else "\(.comments.nodes | length) comments (more: \(.comments.pageInfo.hasNextPage)), \(.labels.nodes | length) labels" end' "${OUT}/issue${index}.json")"
      echo "  X-Complexity: $(grep -i '^x-complexity:' "${OUT}/issue${index}.headers" | tr -d '\r' | cut -d ' ' -f 2 || true)"
    } >>"${SUMMARY}"
  done
  if ((index == 0)); then
    echo "No issue to load. Set ISSUE_ID." >>"${SUMMARY}"
  fi
  echo >>"${SUMMARY}"

  echo "Attachments…"
  {
    echo "## Attachments"
    echo
  } >>"${SUMMARY}"
  if page_all "${token}" "${SPIKE}/Attachments.graphql" SpikeAttachments attachments attachments 4 250; then
    local attachments="${OUT}/attachments.nodes.json"
    {
      echo "$(jq length "${attachments}") attachments (first 1,000 at most)."
      echo
      echo "| sourceType | count |"
      echo "| --- | --- |"
      count_by "${attachments}" .sourceType
      echo
      echo "Attachments whose URL is a GitHub pull request, by sourceType:"
      echo
      echo '```'
      jq -r '[.[] | select(.url | test("^https://github\\.com/[^/]+/[^/]+/pull/[0-9]+"))] | group_by(.sourceType) | .[] | "\(.[0].sourceType)  \(length)"' "${attachments}"
      echo '```'
      echo
    } >>"${SUMMARY}"
  else
    echo "Failed: HTTP $(status_of attachments.page1) $(errors_of attachments.page1)" >>"${SUMMARY}"
    echo >>"${SUMMARY}"
  fi

  gql "${token}" "${SPIKE}/Attachments.graphql" SpikeGitHubAttachments '{}' github
  {
    echo "## GitHub attachments (sourceType == \"github\")"
    echo
    echo "HTTP $(status_of github), errors $(errors_of github)."
    echo
  } >>"${SUMMARY}"
  if jq -e '.data.attachments' "${OUT}/github.json" >/dev/null; then
    {
      echo "$(jq '.data.attachments.nodes | length' "${OUT}/github.json") attachments."
      echo
      echo "URL shapes:"
      echo
      echo '```'
      jq -r ".data.attachments.nodes | map(.url | ${url_shape_filter}) | group_by(.) | .[] | \"\(.[0])  \(length)\"" "${OUT}/github.json"
      echo '```'
      echo
      echo "metadata key paths, with value types and how many attachments have them:"
      echo
      echo '```'
      jq -r '.data.attachments.nodes | map(.metadata | [paths(scalars) as $p | {path: ($p | map(if type == "number" then "[]" else . end) | join(".")), type: (getpath($p) | type)}] | unique) | flatten | group_by(.path) | .[] | "\(.[0].path)  \(map(.type) | unique | join("|"))  \(length)"' "${OUT}/github.json"
      echo '```'
      echo
      echo "Does metadata.url equal the attachment url? $(jq -c '.data.attachments.nodes | map(if .metadata.url == null then "no metadata.url" elif .metadata.url == .url then "equal" else "different" end) | group_by(.) | map({(.[0]): length}) | add' "${OUT}/github.json")"
      echo
    } >>"${SUMMARY}"
  fi

  if [[ -f "${OUT}/notifications.nodes.json" && -f "${OUT}/attachments.nodes.json" ]]; then
    {
      echo "## pullRequestId"
      echo
      echo "PullRequestNotification rows: $(jq '[.[] | select(.pullRequestId)] | length' "${OUT}/notifications.nodes.json")."
      echo "pullRequestId values that match an attachment id: $(jq -n --slurpfile n "${OUT}/notifications.nodes.json" --slurpfile a "${OUT}/attachments.nodes.json" '($a[0] | map(.id)) as $ids | [$n[0][] | .pullRequestId // empty | select(. as $p | $ids | index($p))] | length')."
      echo "pullRequestId values found anywhere in attachment metadata: $(jq -n --slurpfile n "${OUT}/notifications.nodes.json" --slurpfile a "${OUT}/attachments.nodes.json" '($a[0] | map(.metadata | tostring) | join(" ")) as $blob | [$n[0][] | .pullRequestId // empty | select(. as $p | $blob | contains($p))] | length')."
      echo
    } >>"${SUMMARY}"
  fi

  echo "Wrote ${SUMMARY}"
}

# mutation_step TOKEN LABEL OPERATION VARIABLES_JSON FIELD
mutation_step() {
  local token="$1" label="$2" operation="$3" variables="$4" field="$5" name
  name="mutate-${label}"
  gql "${token}" "${SPIKE}/${operation}.graphql" "${operation}" "${variables}" "${name}"
  local success
  success="$(jq -r ".data.${field}.success // \"null\"" "${OUT}/${name}.json" 2>/dev/null || echo null)"
  echo "| ${label} | \`${operation}\` | $(status_of "${name}") | ${success} | \`$(errors_of "${name}")\` |" >>"${SUMMARY}"
  [[ "${success}" == "true" ]]
}

cmd_mutate() {
  require_env LINEAR_ACCESS_TOKEN
  local token="${LINEAR_ACCESS_TOKEN}" id="${NOTIFICATION_ID:-}"
  if [[ -z "${id}" ]]; then
    gql "${token}" "${INBOX_DOC}" Inbox '{"first": 1}' mutate-pick
    id="$(jq -r '.data.inboxNotifications.nodes[0].id // empty' "${OUT}/mutate-pick.json")"
  fi
  if [[ -z "${id}" ]]; then
    echo "No inbox notification to work on. Set NOTIFICATION_ID." >&2
    exit 1
  fi
  gql "${token}" "${INBOX_DOC}" Inbox '{"first": 50}' mutate-before
  local was_read
  was_read="$(jq -r --arg id "${id}" '[.data.inboxNotifications.nodes[] | select(.id == $id)][0].readAt != null' "${OUT}/mutate-before.json")"
  local flip="true" restore="false"
  if [[ "${was_read}" == "true" ]]; then
    flip="false"
    restore="true"
  fi
  local snooze_until
  snooze_until="$(date -u -d '+1 hour' +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -v+1H +%Y-%m-%dT%H:%M:%S.000Z)"
  local id_var
  id_var="$(jq -n --arg id "${id}" '{id: $id}')"
  local flip_var restore_var snooze_var unsnooze_var
  flip_var="$(jq -n --arg id "${id}" --argjson read "${flip}" '{id: $id, input: {read: $read}}')"
  restore_var="$(jq -n --arg id "${id}" --argjson read "${restore}" '{id: $id, input: {read: $read}}')"
  snooze_var="$(jq -n --arg id "${id}" --arg until "${snooze_until}" '{id: $id, input: {snoozedUntilAt: $until}}')"
  unsnooze_var="$(jq -n --arg id "${id}" '{id: $id, input: {snoozedUntilAt: null}}')"

  {
    echo "# Live mutation results"
    echo
    echo "Run at $(date -u +%Y-%m-%dT%H:%M:%SZ) on one inbox notification (was read: ${was_read})."
    echo
  } >"${SUMMARY%.md}-mutate.md"
  local saved_summary="${SUMMARY}"
  SUMMARY="${SUMMARY%.md}-mutate.md"

  if [[ -n "${LINEAR_READ_ONLY_TOKEN:-}" ]]; then
    {
      echo "## With a read-only token"
      echo
      echo "| step | operation | HTTP | success | errors |"
      echo "| --- | --- | --- | --- | --- |"
    } >>"${SUMMARY}"
    # Each step that unexpectedly succeeds is put back with the read,write token.
    if mutation_step "${LINEAR_READ_ONLY_TOKEN}" ro-read InboxNotificationUpdate "${flip_var}" inboxNotificationUpdate; then
      mutation_step "${token}" ro-read-undo InboxNotificationUpdate "${restore_var}" inboxNotificationUpdate || true
    fi
    if mutation_step "${LINEAR_READ_ONLY_TOKEN}" ro-snooze InboxNotificationUpdate "${snooze_var}" inboxNotificationUpdate; then
      mutation_step "${token}" ro-snooze-undo InboxNotificationUpdate "${unsnooze_var}" inboxNotificationUpdate || true
    fi
    if mutation_step "${LINEAR_READ_ONLY_TOKEN}" ro-archive NotificationArchive "${id_var}" notificationArchive; then
      mutation_step "${token}" ro-archive-undo NotificationUnarchive "${id_var}" notificationUnarchive || true
    fi
    echo >>"${SUMMARY}"
  fi

  {
    echo "## With the read,write token"
    echo
    echo "| step | operation | HTTP | success | errors |"
    echo "| --- | --- | --- | --- | --- |"
  } >>"${SUMMARY}"
  mutation_step "${token}" read InboxNotificationUpdate "${flip_var}" inboxNotificationUpdate || true
  mutation_step "${token}" read-undo InboxNotificationUpdate "${restore_var}" inboxNotificationUpdate || true
  mutation_step "${token}" snooze InboxNotificationUpdate "${snooze_var}" inboxNotificationUpdate || true
  mutation_step "${token}" unsnooze InboxNotificationUpdate "${unsnooze_var}" inboxNotificationUpdate || true
  mutation_step "${token}" archive NotificationArchive "${id_var}" notificationArchive || true
  mutation_step "${token}" unarchive NotificationUnarchive "${id_var}" notificationUnarchive || true
  {
    echo
    echo "Group size reported by updatedNotifications on the read step: $(jq -r '.data.inboxNotificationUpdate.updatedNotifications | if . == null then "no payload" else length end' "${OUT}/mutate-read.json" 2>/dev/null || echo unknown)."
    echo "snoozedUntilAt echoed after snooze: $(jq -r '.data.inboxNotificationUpdate.notification.snoozedUntilAt // "null"' "${OUT}/mutate-snooze.json" 2>/dev/null || echo unknown) (sent ${snooze_until})."
    echo "archivedAt after archive: $(jq -r '.data.notificationArchive.entity.archivedAt // "null"' "${OUT}/mutate-archive.json" 2>/dev/null || echo unknown)."
    echo
    echo "Rate-limit headers on the last mutation:"
    echo
    echo '```'
    rate_limit_headers "${OUT}/mutate-unarchive.headers"
    echo '```'
  } >>"${SUMMARY}"

  gql "${token}" "${INBOX_DOC}" Inbox '{"first": 50}' mutate-after
  echo >>"${SUMMARY}"
  echo "Notification back in the inbox with its read state: $(jq -r --arg id "${id}" --argjson was "${was_read}" '[.data.inboxNotifications.nodes[] | select(.id == $id)][0] | if . == null then "no" else ((.readAt != null) == $was | tostring) end' "${OUT}/mutate-after.json")." >>"${SUMMARY}"
  echo "Wrote ${SUMMARY}"
  SUMMARY="${saved_summary}"
}

cmd_refresh() {
  require_env LINEAR_REFRESH_TOKEN
  local id file
  id="$(client_id)"
  file="${OUT}/tokens-refreshed.json"
  local form=(--data-urlencode grant_type=refresh_token --data-urlencode "client_id=${id}")
  printf 'refresh_token=%s' "$(jq -rn --arg v "${LINEAR_REFRESH_TOKEN}" '$v|@uri')" >"${SECRETS}/refresh.form"
  form+=(--data @"${SECRETS}/refresh.form")
  if [[ -n "${LINEAR_CLIENT_SECRET:-}" ]]; then
    printf 'client_secret=%s' "$(jq -rn --arg v "${LINEAR_CLIENT_SECRET}" '$v|@uri')" >"${SECRETS}/secret.form"
    form+=(--data @"${SECRETS}/secret.form")
  fi
  (
    umask 077
    curl -sS -o "${file}" -D "${OUT}/refresh.headers" -w '%{http_code}' "${form[@]}" "${TOKEN_URL}" >"${OUT}/refresh.status"
  )
  local report="${SUMMARY%.md}-refresh.md"
  {
    echo "# Live refresh results"
    echo
    echo "Run at $(date -u +%Y-%m-%dT%H:%M:%SZ). HTTP $(cat "${OUT}/refresh.status")."
    echo
    echo '```json'
    jq '$ENV.LINEAR_REFRESH_TOKEN as $old | {
      keys: keys,
      token_type, scope, expires_in,
      has_refresh_token: (.refresh_token != null),
      refresh_token_rotated: (if .refresh_token == null then null else .refresh_token != $old end),
      error, error_description
    }' "${file}"
    echo '```'
    echo
    echo "Token endpoint rate-limit headers:"
    echo
    echo '```'
    rate_limit_headers "${OUT}/refresh.headers"
    echo '```'
    echo
  } >"${report}"

  if [[ -n "${LINEAR_ACCESS_TOKEN:-}" ]]; then
    gql "${LINEAR_ACCESS_TOKEN}" "${SPIKE}/Viewer.graphql" SpikeViewer '{}' refresh-old-access
    echo "Old access token after refresh: HTTP $(status_of refresh-old-access), errors $(errors_of refresh-old-access)." >>"${report}"
  fi
  local new_access
  new_access="$(jq -r '.access_token // empty' "${file}")"
  if [[ -n "${new_access}" ]]; then
    gql "${new_access}" "${SPIKE}/Viewer.graphql" SpikeViewer '{}' refresh-new-access
    echo "New access token: HTTP $(status_of refresh-new-access), errors $(errors_of refresh-new-access)." >>"${report}"
  fi
  if [[ "${SPIKE_REUSE_OLD_REFRESH:-0}" == "1" ]]; then
    # Linear documents a 30-minute window in which the old refresh token returns
    # the same replacement credentials instead of failing.
    curl -sS -o "${SECRETS}/refresh-reuse.json" -w '%{http_code}' "${form[@]}" "${TOKEN_URL}" >"${OUT}/refresh-reuse.status"
    echo "Old refresh token used again: HTTP $(cat "${OUT}/refresh-reuse.status"), $(jq -c --slurpfile first "${file}" '{
      error, error_description,
      has_access_token: (.access_token != null),
      same_access_token: (if .access_token == null then null else .access_token == $first[0].access_token end),
      same_refresh_token: (if .refresh_token == null then null else .refresh_token == $first[0].refresh_token end)
    }' "${SECRETS}/refresh-reuse.json")." >>"${report}"
    local newest
    newest="$(jq -r '.refresh_token // empty' "${file}")"
    if [[ -n "${newest}" ]]; then
      printf 'refresh_token=%s' "$(jq -rn --arg v "${newest}" '$v|@uri')" >"${SECRETS}/refresh.form"
      curl -sS -o "${SECRETS}/refresh-after-reuse.json" -w '%{http_code}' "${form[@]}" "${TOKEN_URL}" >"${OUT}/refresh-after-reuse.status"
      echo "New refresh token after the reuse attempt: HTTP $(cat "${OUT}/refresh-after-reuse.status")." >>"${report}"
      if jq -e '.access_token' "${SECRETS}/refresh-after-reuse.json" >/dev/null 2>&1; then
        (umask 077 && cp "${SECRETS}/refresh-after-reuse.json" "${file}")
      fi
    fi
  fi
  echo "Wrote ${report}. The current tokens are in ${file}; keep it out of git."
}

case "${1:-}" in
  login) cmd_login "${2:-}" ;;
  read) cmd_read ;;
  mutate) cmd_mutate ;;
  refresh) cmd_refresh ;;
  *)
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 2
    ;;
esac

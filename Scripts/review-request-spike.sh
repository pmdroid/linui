#!/usr/bin/env bash
# PAS-3046: can a review request that reached me through a GitHub team
# (usually CODEOWNERS) be told apart from one addressed to me directly?
# Findings and the recommended matcher are in docs/review-requests.md.
#
# Usage:
#   Scripts/review-request-spike.sh schema
#       Live Linear introspection (no token needed): PullRequestNotification
#       fields, and whether any team-related review type is public.
#   Scripts/review-request-spike.sh github [LOGIN]
#       GitHub's two searches and the per-PR endpoints for one team-only and
#       one direct request. LOGIN defaults to @me (needs a user token).
#   Scripts/review-request-spike.sh linear
#       Every review-like notification in the signed-in user's Linear history,
#       with every public PullRequestNotification field.
#
# Environment:
#   GITHUB_TOKEN          github: any token that can read the PRs. With an app
#                         installation token, pass LOGIN (it has no @me).
#   SPIKE_REPO            github: optional owner/repo to scope the searches.
#   LINEAR_ACCESS_TOKEN   linear: an OAuth token (Scripts/api-spike.sh login).
#   LINEAR_GRAPHQL_URL    Defaults to https://api.linear.app/graphql.
#   SPIKE_OUT             Output directory. Defaults to build/review-request-spike.
#
# Raw responses stay in the output directory (git-ignored). Files ending in
# .redacted.json replace logins, team slugs, names and IDs with placeholders
# and are meant to be pasted into docs/review-requests.md.
set -euo pipefail

cd "$(dirname "$0")/.."

for tool in curl jq; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "${tool} is required." >&2
    exit 1
  fi
done

GRAPHQL_URL="${LINEAR_GRAPHQL_URL:-https://api.linear.app/graphql}"
GITHUB_API="https://api.github.com"
OUT="${SPIKE_OUT:-build/review-request-spike}"
mkdir -p "${OUT}"
chmod 700 "${OUT}"
SECRETS="$(mktemp -d)"
trap 'rm -rf "${SECRETS}"' EXIT

require_env() {
  if [[ -z "${!1:-}" ]]; then
    echo "Set $1." >&2
    exit 1
  fi
}

# Writes a header to a private file so the token never shows up in the
# process list.
header_file() {
  local file
  file="$(mktemp "${SECRETS}/header.XXXXXX")"
  printf '%s\n' "$1" >"${file}"
  printf '%s' "${file}"
}

# linear_post OUTPUT [TOKEN] < body
linear_post() {
  local args=(-sS -H 'Content-Type: application/json' --data-binary @-)
  if [[ -n "${2:-}" ]]; then
    args+=(-H @"$(header_file "Authorization: Bearer $2")")
  fi
  curl "${args[@]}" "${GRAPHQL_URL}" >"$1"
}

cmd_schema() {
  local fields='name type { name kind ofType { name } }'
  jq -n --arg f "${fields}" '{query: "{
    pullRequestNotification: __type(name: \"PullRequestNotification\") { fields { \($f) } }
    otherNotificationType: __type(name: \"OtherNotificationType\") { name }
    githubTeam: __type(name: \"GithubTeam\") { fields { name } }
    pullRequest: __type(name: \"PullRequest\") { name }
    notificationCategory: __type(name: \"NotificationCategory\") { enumValues { name } }
    notificationCategoryPreferences: __type(name: \"NotificationCategoryPreferences\") { fields { name } }
  }"}' | linear_post "${OUT}/schema.json"
  jq '.data | {
    pullRequestNotificationFields: [.pullRequestNotification.fields[] | "\(.name): \(.type.name // .type.ofType.name)"],
    otherNotificationTypeIsPublic: (.otherNotificationType != null),
    pullRequestTypeIsPublic: (.pullRequest != null),
    githubTeamFields: [.githubTeam.fields[]?.name],
    notificationCategories: [.notificationCategory.enumValues[].name],
    perCategoryPreferences: [.notificationCategoryPreferences.fields[].name]
  }' "${OUT}/schema.json" | tee "${OUT}/schema.summary.json"
}

# gh_get PATH OUTPUT
gh_get() {
  curl -sS -f -H @"${GH_AUTH}" -H 'Accept: application/vnd.github+json' \
    -H 'X-GitHub-Api-Version: 2022-11-28' -H 'User-Agent: LinUI-spike' \
    "${GITHUB_API}/$1" >"$2"
}

# gh_search QUALIFIER OUTPUT
gh_search() {
  local query="is:pr is:open archived:false $1"
  if [[ -n "${SPIKE_REPO:-}" ]]; then
    query+=" repo:${SPIKE_REPO}"
  fi
  gh_get "search/issues?per_page=100&sort=updated&order=desc&q=$(jq -rn --arg q "${query}" '$q|@uri')" "$2"
}

# The matcher docs/review-requests.md recommends, on the dedicated
# requested_reviewers endpoint. Input: {users, teams} plus $viewer.
# shellcheck disable=SC2016 # jq program, not shell expansion.
classify_filter='
  if any(.users[]; .login | ascii_downcase == ($viewer | ascii_downcase)) then "direct"
  elif (.teams | length) > 0 then "teamOnly"
  else "unknown" end'

# Placeholders for one sample: the viewer stays recognisable, everyone else
# becomes <user-N> and every team <team-N>, in order of appearance.
# shellcheck disable=SC2016
redact_filter='
  def names: [.. | objects | (.login? // empty), (.slug? // empty)] | unique;
  (names) as $all
  | ($all | to_entries | map({key: .value, value: .key}) | from_entries) as $index
  | walk(
      if type == "object" and has("login") then
        .login |= (if ascii_downcase == ($viewer | ascii_downcase) then "<viewer>" else "<user-\($index[.] + 1)>" end)
      elif type == "object" and has("slug") then .slug = "<team-\($index[.slug] + 1)>"
      else . end)
  | .repository = "<owner>/<repo>" | .number = 0'

github_sample() {
  local label="$1" url="$2" path number repo
  path="$(jq -rn --arg u "${url}" '$u | capture("github\\.com/(?<p>[^/]+/[^/]+)/pull/(?<n>[0-9]+)") | "\(.p) \(.n)"')"
  repo="${path% *}"
  number="${path#* }"
  gh_get "repos/${repo}/pulls/${number}" "${OUT}/${label}.pull.json"
  gh_get "repos/${repo}/pulls/${number}/requested_reviewers" "${OUT}/${label}.requested.json"
  gh_get "repos/${repo}/issues/${number}/timeline?per_page=100" "${OUT}/${label}.timeline.json"
  jq -n --arg r "${repo%/*}" --arg n "${repo#*/}" --argjson num "${number}" '{
    query: "query($r: String!, $n: String!, $num: Int!) { repository(owner: $r, name: $n) { pullRequest(number: $num) { reviewRequests(first: 50) { totalCount nodes { asCodeOwner requestedReviewer { __typename ... on User { login } ... on Team { slug } ... on Bot { login } } } } } } }",
    variables: {r: $r, n: $n, num: $num}}' |
    curl -sS -f -H @"${GH_AUTH}" -H 'User-Agent: LinUI-spike' --data-binary @- "${GITHUB_API}/graphql" >"${OUT}/${label}.graphql.json"

  jq -n --arg viewer "${VIEWER}" --arg repo "${repo}" --argjson number "${number}" \
    --slurpfile pull "${OUT}/${label}.pull.json" \
    --slurpfile requested "${OUT}/${label}.requested.json" \
    --slurpfile timeline "${OUT}/${label}.timeline.json" \
    --slurpfile graphql "${OUT}/${label}.graphql.json" "
    {
      repository: \$repo,
      number: \$number,
      search: \"${label}\",
      pull: {
        requested_reviewers: [\$pull[0].requested_reviewers[] | {login, type}],
        requested_teams: [\$pull[0].requested_teams[] | {slug, privacy}]
      },
      requested_reviewers_endpoint: {
        users: [\$requested[0].users[] | {login, type}],
        teams: [\$requested[0].teams[] | {slug, privacy}]
      },
      graphql_reviewRequests: \$graphql[0].data.repository.pullRequest.reviewRequests,
      timeline: [\$timeline[0][] | select(.event == \"review_requested\" or .event == \"review_request_removed\")
        | {event, requested_reviewer: (.requested_reviewer | if . then {login} else null end),
           requested_team: (.requested_team | if . then {slug, privacy} else null end)}],
      matcher: (\$requested[0] | ${classify_filter})
    } | ${redact_filter}" >"${OUT}/${label}.redacted.json"
  echo "${label}: matcher says $(jq -r .matcher "${OUT}/${label}.redacted.json")"
}

cmd_github() {
  require_env GITHUB_TOKEN
  GH_AUTH="$(header_file "Authorization: Bearer ${GITHUB_TOKEN}")"
  local who="${1:-@me}"
  if [[ "${who}" == "@me" ]]; then
    gh_get user "${SECRETS}/user.json"
    VIEWER="$(jq -r .login "${SECRETS}/user.json")"
  else
    VIEWER="${who}"
  fi
  gh_search "review-requested:${who}" "${OUT}/search-review-requested.json"
  gh_search "user-review-requested:${who}" "${OUT}/search-user-review-requested.json"
  local summary="${OUT}/github.summary.json"
  jq -n --slurpfile all "${OUT}/search-review-requested.json" \
    --slurpfile direct "${OUT}/search-user-review-requested.json" '
    ($direct[0].items | map(.html_url)) as $d
    | {
        review_requested_total: $all[0].total_count,
        user_review_requested_total: $direct[0].total_count,
        team_only_on_first_page: [$all[0].items[] | select(.html_url as $u | $d | index($u) | not)] | length,
        first_team_only: ([$all[0].items[] | select(.html_url as $u | $d | index($u) | not)][0].html_url),
        first_direct: ($d[0])
      }' >"${summary}"
  jq '{review_requested_total, user_review_requested_total, team_only_on_first_page}' "${summary}"
  local url
  url="$(jq -r '.first_team_only // empty' "${summary}")"
  if [[ -n "${url}" ]]; then github_sample team-only "${url}"; else echo "No team-only request found."; fi
  url="$(jq -r '.first_direct // empty' "${summary}")"
  if [[ -n "${url}" ]]; then github_sample direct "${url}"; else echo "No direct request found."; fi
  echo "Wrote ${OUT}/team-only.redacted.json and ${OUT}/direct.redacted.json"
}

cmd_linear() {
  require_env LINEAR_ACCESS_TOKEN
  local after="null" page=1
  : >"${OUT}/linear.nodes.jsonl"
  while ((page <= 5)); do
    jq -n --rawfile query Scripts/api-spike/ReviewRequestNotifications.graphql --argjson after "${after}" \
      '{query: $query, operationName: "SpikeReviewRequestNotifications", variables: {first: 100, after: $after}}' |
      linear_post "${OUT}/linear.page${page}.json" "${LINEAR_ACCESS_TOKEN}"
    if ! jq -e '.data.notifications' "${OUT}/linear.page${page}.json" >/dev/null; then
      echo "Query failed: $(jq -c '.errors' "${OUT}/linear.page${page}.json")" >&2
      exit 1
    fi
    jq -c '.data.notifications.nodes[]' "${OUT}/linear.page${page}.json" >>"${OUT}/linear.nodes.jsonl"
    [[ "$(jq -r '.data.notifications.pageInfo.hasNextPage' "${OUT}/linear.page${page}.json")" == "true" ]] || break
    after="$(jq '.data.notifications.pageInfo.endCursor' "${OUT}/linear.page${page}.json")"
    page=$((page + 1))
  done
  # Raw rows keep createdAt and the actor's name so a person can match each
  # row to the GitHub request it came from. The redacted file keeps only shapes.
  jq -s 'sort_by(.createdAt) | reverse' "${OUT}/linear.nodes.jsonl" >"${OUT}/linear.nodes.json"
  jq '{
    rows: length,
    by_typename_type_category: (group_by([.__typename, .type, .category]) | map({key: (.[0] | "\(.__typename) \(.type) \(.category)"), value: length}) | from_entries),
    pull_request_id_shapes: ([.[] | .pullRequestId // empty | if test("^[0-9a-f]{8}-[0-9a-f]{4}-") then "uuid" elif test("^[0-9]+$") then "digits" else "other" end] | group_by(.) | map({key: .[0], value: length}) | from_entries)
  }' "${OUT}/linear.nodes.json" | tee "${OUT}/linear.summary.json"
  jq '[group_by(.type)[] | .[0]] | map(walk(
        if type == "object" then
          with_entries(
            if (.key | test("(^id$|Id$)")) and (.value | type == "string") then .value = "<\(.key)>"
            elif (.key == "displayName" or .key == "name") and (.value | type == "string") then .value = "<name>"
            elif .key == "identifier" then .value = "<KEY-0>"
            else . end)
        else . end))' "${OUT}/linear.nodes.json" >"${OUT}/linear.samples.redacted.json"
  echo "Wrote ${OUT}/linear.samples.redacted.json (one row per type string)."
}

case "${1:-}" in
  schema) cmd_schema ;;
  github) cmd_github "${2:-}" ;;
  linear) cmd_linear ;;
  *)
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 2
    ;;
esac

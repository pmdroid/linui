#!/usr/bin/env bash
# Signs in with LinUI's GitHub App through the device flow, then checks that
# the user token can read what the review pane needs for one pull request:
# the PR, its files, review comments and reviews.
#
#   GITHUB_CLIENT_ID=Iv23... Scripts/github-access-check.sh https://github.com/OWNER/REPO/pull/123
#
# Set GITHUB_TOKEN to check an existing token instead of signing in. The
# token is kept in memory and never printed. Needs curl and jq (macOS 15
# ships jq; otherwise `brew install jq`).
set -euo pipefail

usage() {
  echo "usage: GITHUB_CLIENT_ID=<client id> $0 <pull request URL>" >&2
  echo "       GITHUB_TOKEN=<token> $0 <pull request URL>" >&2
  exit 2
}

[[ $# -eq 1 ]] || usage
command -v jq >/dev/null || { echo "jq is required." >&2; exit 2; }

if [[ ! $1 =~ ^https://(www\.)?github\.com/([^/]+)/([^/]+)/pull/([0-9]+) ]]; then
  echo "Not a GitHub pull request URL: $1" >&2
  exit 2
fi
owner=${BASH_REMATCH[2]}
repo=${BASH_REMATCH[3]}
number=${BASH_REMATCH[4]}

token=${GITHUB_TOKEN:-}
if [[ -z $token ]]; then
  client_id=${GITHUB_CLIENT_ID:-}
  [[ -n $client_id ]] || usage
  code_json=$(curl -sS -X POST -H 'Accept: application/json' \
    --data-urlencode "client_id=${client_id}" https://github.com/login/device/code)
  if [[ $(jq -r '.error // empty' <<<"$code_json") != "" ]]; then
    echo "Device code request failed: $(jq -r '.error' <<<"$code_json")" >&2
    exit 1
  fi
  device_code=$(jq -r '.device_code' <<<"$code_json")
  interval=$(jq -r '.interval // 5' <<<"$code_json")
  echo "Open $(jq -r '.verification_uri' <<<"$code_json") and enter $(jq -r '.user_code' <<<"$code_json")"
  while true; do
    sleep "$interval"
    token_json=$(curl -sS -X POST -H 'Accept: application/json' \
      --data-urlencode "client_id=${client_id}" \
      --data-urlencode "device_code=${device_code}" \
      --data-urlencode "grant_type=urn:ietf:params:oauth:grant-type:device_code" \
      https://github.com/login/oauth/access_token)
    case $(jq -r '.error // empty' <<<"$token_json") in
      "") break ;;
      authorization_pending) ;;
      slow_down) interval=$((interval + 5)) ;;
      *) echo "Sign-in failed: $(jq -r '.error' <<<"$token_json")" >&2; exit 1 ;;
    esac
  done
  token=$(jq -r '.access_token' <<<"$token_json")
  echo "Signed in. Token prefix: ${token%%_*}_, expires_in: $(jq -r '.expires_in // "never"' <<<"$token_json")"
fi

failures=0
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# check <label> <path>: GET the path and report the status, the item count
# for lists, and the headers GitHub sends when access is missing.
check() {
  local label=$1 path=$2 status
  status=$(curl -sS -o "$scratch/body" -D "$scratch/headers" -w '%{http_code}' \
    -H "Authorization: Bearer ${token}" \
    -H 'Accept: application/vnd.github+json' \
    -H 'X-GitHub-Api-Version: 2022-11-28' \
    "https://api.github.com${path}")
  if [[ $status == 200 ]]; then
    printf 'ok    %-16s %s %s\n' "$label" "$path" \
      "$(jq -r 'if type == "array" then "(\(length) items)" else "" end' "$scratch/body")"
  else
    failures=$((failures + 1))
    printf 'FAIL  %-16s %s -> HTTP %s: %s\n' "$label" "$path" "$status" \
      "$(jq -r '.message // empty' "$scratch/body" 2>/dev/null)"
    # Which permission the endpoint wants, and whether SAML SSO blocked it.
    grep -i -E '^(x-accepted-github-permissions|x-github-sso):' "$scratch/headers" || true
  fi
}

check "user" "/user"
check "installations" "/user/installations"
check "pull request" "/repos/${owner}/${repo}/pulls/${number}"
check "files" "/repos/${owner}/${repo}/pulls/${number}/files?per_page=100"
check "review comments" "/repos/${owner}/${repo}/pulls/${number}/comments?per_page=100"
check "reviews" "/repos/${owner}/${repo}/pulls/${number}/reviews?per_page=100"

if [[ $failures -gt 0 ]]; then
  echo "${failures} check(s) failed. See docs/github-auth.md#troubleshooting." >&2
  exit 1
fi
echo "The token can read the pull request, its files, review comments and reviews."

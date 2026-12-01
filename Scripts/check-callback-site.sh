#!/usr/bin/env bash
# Checks a deployed copy of Site/ against the files in this repository.
# Usage: Scripts/check-callback-site.sh [https://host]
# Without an argument, the host comes from LinearRedirect.callbackHost.
set -euo pipefail

cd "$(dirname "$0")/.."

host_from_source() {
  sed -n 's/.*static let callbackHost = "\([^"]*\)".*/\1/p' Sources/LinearAPI/OAuthRedirect.swift
}

base="${1:-https://$(host_from_source)}"
base="${base%/}"
host="${base#https://}"
failures=0

fail() {
  echo "FAIL: $*" >&2
  failures=$((failures + 1))
}

# Prints "<status> <content-type>" without following redirects. Apple does
# not follow redirects for the association file.
head_of() {
  curl -sS -o /dev/null -w '%{http_code} %{content_type}' "$1" || true
}

aasa_url="${base}/.well-known/apple-app-site-association"
read -r status type <<<"$(head_of "${aasa_url}")"
[[ "${status}" == "200" ]] || fail "${aasa_url} returned ${status}, expected 200"
[[ "${type%%;*}" == "application/json" ]] || fail "${aasa_url} served as '${type}', expected application/json"
if ! diff -q <(curl -sS "${aasa_url}") Site/.well-known/apple-app-site-association >/dev/null; then
  fail "${aasa_url} differs from Site/.well-known/apple-app-site-association"
fi

callback_url="${base}/linear/callback"
read -r status _ <<<"$(head_of "${callback_url}")"
[[ "${status}" == "200" ]] || fail "${callback_url} returned ${status}, expected 200"
if ! curl -sS "${callback_url}" | grep -q 'src="/linear/callback.js"'; then
  fail "${callback_url} does not load /linear/callback.js"
fi
if ! diff -q <(curl -sS "${base}/linear/callback.js") Site/linear/callback.js >/dev/null; then
  fail "${base}/linear/callback.js differs from Site/linear/callback.js"
fi

# Apple's CDN caches the association file and can lag a deploy by a day.
cdn_url="https://app-site-association.cdn-apple.com/a/v1/${host}"
if [[ "${base}" == https://* ]] && ! diff -q <(curl -sS "${cdn_url}") Site/.well-known/apple-app-site-association >/dev/null; then
  echo "NOTE: Apple's CDN copy at ${cdn_url} does not match yet." >&2
fi

if ((failures > 0)); then
  echo "${failures} check(s) failed for ${base}" >&2
  exit 1
fi
echo "Callback site at ${base} matches Site/."

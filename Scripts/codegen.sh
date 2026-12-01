#!/usr/bin/env bash
# Regenerates the typed Linear GraphQL client in Sources/LinearGraphQL/Generated.
#
# Inputs are pinned so the output is the same on every run:
#   - Linear's schema.graphql at a fixed commit of github.com/linear/linear, checked by SHA-256
#   - apollo-ios-cli at the same version as the apollo-ios runtime pinned in Package.swift
#   - the operations in GraphQL/Operations and apollo-codegen-config.json
#
# macOS uses Apollo's release binary. Linux builds the same CLI version in Docker with a
# JavaScriptCore shim (see Scripts/codegen-linux). CI regenerates on macOS and fails on drift.
#
# To move to a newer schema, set LINEAR_SCHEMA_COMMIT and LINEAR_SCHEMA_SHA256 below, run
# `mise run codegen`, and commit the regenerated files.
set -euo pipefail

cd "$(dirname "$0")/.."

APOLLO_IOS_VERSION="2.5.0"
APOLLO_CLI_SHA256="c0161b298112b6a00f992149d0d8e5d2aa6825b03ef72923dd1eb19972988e77"
LINEAR_SCHEMA_COMMIT="31f4dd9db7020b6c6a472b7cdf58be900115a02d"
LINEAR_SCHEMA_SHA256="ee3d23e0c68f31f5297f752e86003592e6c7c7c440559a979a785516298fbc2a"

cache=".build/codegen"
schema_dir="${cache}/schema"
schema="${schema_dir}/schema.graphqls"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d ' ' -f 1
  else
    shasum -a 256 "$1" | cut -d ' ' -f 1
  fi
}

# Downloads a URL to a path and fails unless the file has the expected SHA-256.
fetch_verified() {
  local url="$1" destination="$2" expected="$3"
  if [[ -f "${destination}" && "$(sha256 "${destination}")" == "${expected}" ]]; then
    return
  fi
  mkdir -p "$(dirname "${destination}")"
  curl --fail --silent --show-error --location --retry 3 --output "${destination}.download" "${url}"
  local actual
  actual="$(sha256 "${destination}.download")"
  if [[ "${actual}" != "${expected}" ]]; then
    rm -f "${destination}.download"
    echo "Checksum mismatch for ${url}: expected ${expected}, got ${actual}." >&2
    exit 1
  fi
  mv "${destination}.download" "${destination}"
}

# Package.swift pins the runtime with `exact:`. Package.resolved is not checked here because
# SwiftPM on Linux drops the macOS-only apollo-ios pin when it re-resolves.
package_apollo="$(
  sed -n 's|.*apollographql/apollo-ios.git", exact: "\([^"]*\)").*|\1|p' Package.swift || true
)"
if [[ "${package_apollo}" != "${APOLLO_IOS_VERSION}" ]]; then
  echo "Package.swift pins apollo-ios ${package_apollo:-<missing>}, codegen uses ${APOLLO_IOS_VERSION}." >&2
  echo "Generated code must match the runtime. Update both together." >&2
  exit 1
fi

fetch_verified \
  "https://raw.githubusercontent.com/linear/linear/${LINEAR_SCHEMA_COMMIT}/packages/sdk/src/schema.graphql" \
  "${schema_dir}/${LINEAR_SCHEMA_COMMIT}.graphql" \
  "${LINEAR_SCHEMA_SHA256}"
cp "${schema_dir}/${LINEAR_SCHEMA_COMMIT}.graphql" "${schema}"

if [[ "$(uname -s)" == "Darwin" ]]; then
  cli_dir="${cache}/apollo-ios-cli-${APOLLO_IOS_VERSION}"
  fetch_verified \
    "https://github.com/apollographql/apollo-ios/releases/download/${APOLLO_IOS_VERSION}/apollo-ios-cli.tar.gz" \
    "${cli_dir}/apollo-ios-cli.tar.gz" \
    "${APOLLO_CLI_SHA256}"
  tar -xzf "${cli_dir}/apollo-ios-cli.tar.gz" -C "${cli_dir}"
  "${cli_dir}/apollo-ios-cli" generate --path apollo-codegen-config.json
else
  APOLLO_IOS_VERSION="${APOLLO_IOS_VERSION}" \
    bash Scripts/codegen-linux/run-cli.sh generate --path apollo-codegen-config.json
fi

echo "Generated Sources/LinearGraphQL/Generated from Linear schema ${LINEAR_SCHEMA_COMMIT}."

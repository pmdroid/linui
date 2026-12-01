#!/usr/bin/env bash
# Runs apollo-ios-cli on Linux, inside Docker. Usage: run-cli.sh <apollo-ios-cli arguments>
#
# Apollo publishes the CLI for macOS only. Its GraphQL frontend runs graphql-js through Apple's
# Objective-C JavaScriptCore API, and it links two other Apple-only modules. This script builds the
# tagged apollo-ios-codegen source in a Swift container with stand-ins for those pieces (see
# patch-codegen.sh and Shims/). The generator code is Apollo's own, so the output matches the macOS
# binary; CI regenerates on macOS and fails if it does not.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "${here}/../.." && pwd)"

version="${APOLLO_IOS_VERSION:?Set APOLLO_IOS_VERSION, or run mise run codegen}"
# Source commit of each apollo-ios-codegen tag this script knows how to patch.
case "${version}" in
  2.5.0) codegen_commit="d24ae56c00c80f7123eef47ebd6fe82e8e598cc3" ;;
  *)
    echo "No pinned apollo-ios-codegen commit for ${version}. Add it to ${BASH_SOURCE[0]}." >&2
    exit 1
    ;;
esac

if ! command -v docker >/dev/null 2>&1; then
  echo "Linux codegen needs Docker. On a Mac, mise run codegen uses Apollo's release binary." >&2
  exit 1
fi

image="linui-apollo-codegen:${version}"
work_rel=".build/codegen/linux/apollo-ios-codegen-${version}"
work="${root}/${work_rel}"
cli_rel="${work_rel}/.build/release/apollo-ios-cli"
stamp="${work}/.linui-patch-stamp"

# Rootless Docker maps container root to the calling user. Rootful Docker needs --user so files
# written into the checkout stay owned by the caller.
docker_user=()
if ! docker info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless; then
  docker_user=(--user "$(id -u):$(id -g)" --env HOME=/tmp)
fi

docker build --quiet --tag "${image}" "${here}" >/dev/null

patch_hash="$(
  cd "${here}"
  find Dockerfile patch-codegen.sh patch_package.py Shims -type f -print0 | sort -z | xargs -0 cat |
    { sha256sum 2>/dev/null || shasum -a 256; } | cut -d ' ' -f 1
)"

if [[ ! -x "${root}/${cli_rel}" || "$(cat "${stamp}" 2>/dev/null)" != "${codegen_commit}-${patch_hash}" ]]; then
  echo "Building apollo-ios-cli ${version} for Linux. The first build takes a few minutes." >&2
  rm -rf "${work}"
  mkdir -p "$(dirname "${work}")"
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "${version}" \
    https://github.com/apollographql/apollo-ios-codegen.git "${work}"
  actual_commit="$(git -C "${work}" rev-parse HEAD)"
  if [[ "${actual_commit}" != "${codegen_commit}" ]]; then
    echo "apollo-ios-codegen ${version} is ${actual_commit}, expected ${codegen_commit}." >&2
    exit 1
  fi
  bash "${here}/patch-codegen.sh" "${work}"
  docker run --rm "${docker_user[@]}" --volume "${root}:/src" --workdir "/src/${work_rel}" "${image}" \
    swift build --configuration release --product apollo-ios-cli
  echo "${codegen_commit}-${patch_hash}" > "${stamp}"
fi

docker run --rm "${docker_user[@]}" --volume "${root}:/src" --workdir /src "${image}" "/src/${cli_rel}" "$@"

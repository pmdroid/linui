#!/usr/bin/env bash
# Builds every Swift package product and packages both macOS apps.
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v swift >/dev/null 2>&1; then
  echo "Swift 6 is required. On Linux, run \`mise install\`. On macOS, install Xcode and select it with xcode-select." >&2
  exit 1
fi

swift --version | head -n 1

if [[ "$(uname -s)" != "Darwin" ]]; then
  # Re-resolving on Linux would drop the macOS-only apollo-ios pin from Package.resolved.
  swift build --force-resolved-versions
  echo "Built library modules. The app bundles and LinearGraphQL are built on macOS."
  exit 0
fi

swift build

bin_dir="$(swift build --show-bin-path)"
# The commit debug exports report (Help › Export Debug Bundle…).
build_sha="$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
if [[ "${build_sha}" != unknown ]] && ! git diff --quiet HEAD -- 2>/dev/null; then
  build_sha="${build_sha}-dirty"
fi
bundle_app() {
  local executable="$1" name="$2" plist="$3"
  local app="build/${name}.app"
  rm -rf "${app}"
  mkdir -p "${app}/Contents/MacOS" "${app}/Contents/Resources"
  cp App/LinUI.icns "${app}/Contents/Resources/LinUI.icns"
  cp "${bin_dir}/${executable}" "${app}/Contents/MacOS/${executable}"
  cp "${plist}" "${app}/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :LinUIBuildSHA string ${build_sha}" "${app}/Contents/Info.plist"
  printf 'APPL????' > "${app}/Contents/PkgInfo"
  if [[ -f Config/oauth.json ]]; then
    cp Config/oauth.json "${app}/Contents/Resources/oauth.json"
  fi
  chmod +x "${app}/Contents/MacOS/${executable}"
  bash Scripts/codesign-app.sh "${app}"
  echo "Built ${app}"
}

bundle_app LinUI LinUI App/Info.plist
bundle_app LinUIAgents "LinUI Agents" App/LinUIAgents-Info.plist

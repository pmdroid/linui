#!/usr/bin/env bash
# Builds every Swift package product. On macOS, also wraps the LinUI
# executable in a double-clickable app bundle.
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
  echo "Built library modules. The LinUI app bundle and LinearGraphQL are built on macOS."
  exit 0
fi

swift build

bin_dir="$(swift build --show-bin-path)"
app="build/LinUI.app"
rm -rf "${app}"
mkdir -p "${app}/Contents/MacOS" "${app}/Contents/Resources"
cp App/LinUI.icns "${app}/Contents/Resources/LinUI.icns"
cp "${bin_dir}/LinUI" "${app}/Contents/MacOS/LinUI"
cp App/Info.plist "${app}/Contents/Info.plist"
# The commit debug exports report (Help › Export Debug Bundle…).
build_sha="$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
if [[ "${build_sha}" != unknown ]] && ! git diff --quiet HEAD -- 2>/dev/null; then
  build_sha="${build_sha}-dirty"
fi
/usr/libexec/PlistBuddy -c "Add :LinUIBuildSHA string ${build_sha}" "${app}/Contents/Info.plist"
printf 'APPL????' > "${app}/Contents/PkgInfo"
# Local OAuth client IDs (untracked). The app falls back to placeholders.
if [[ -f Config/oauth.json ]]; then
  cp Config/oauth.json "${app}/Contents/Resources/oauth.json"
fi
chmod +x "${app}/Contents/MacOS/LinUI"
# Sign the bundle, not just the bare executable the linker signed, so
# Notification Center can identify the app and the keychain can trust it.
# Scripts/codesign-app.sh picks the Apple Development identity and profile.
if command -v codesign >/dev/null 2>&1; then
  bash Scripts/codesign-app.sh "${app}"
fi
echo "Built ${app}"

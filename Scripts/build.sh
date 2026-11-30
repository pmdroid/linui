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
swift build

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Built library modules. The LinUI app bundle is produced on macOS."
  exit 0
fi

bin_dir="$(swift build --show-bin-path)"
app="build/LinUI.app"
rm -rf "${app}"
mkdir -p "${app}/Contents/MacOS" "${app}/Contents/Resources"
cp "${bin_dir}/LinUI" "${app}/Contents/MacOS/LinUI"
cp App/Info.plist "${app}/Contents/Info.plist"
printf 'APPL????' > "${app}/Contents/PkgInfo"
chmod +x "${app}/Contents/MacOS/LinUI"
echo "Built ${app}"

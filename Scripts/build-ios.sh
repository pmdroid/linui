#!/usr/bin/env bash
# Generates iOS/LinUI.xcodeproj from iOS/project.yml and builds the iPhone and
# iPad app for the simulator, unsigned. Needs a Mac with Xcode and XcodeGen
# (`mise install` provides XcodeGen on macOS).
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "The iOS app builds only on macOS with Xcode." >&2
  exit 1
fi

xcodegen generate --spec iOS/project.yml
xcodebuild \
  -project iOS/LinUI.xcodeproj \
  -scheme LinUI-iOS \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/ios \
  CODE_SIGNING_ALLOWED=NO \
  build
echo "Built build/ios/Build/Products/Debug-iphonesimulator/LinUI.app"

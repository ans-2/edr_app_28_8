#!/bin/bash
set -euo pipefail

# Make Flutter available (same path used above)
export PATH="$HOME/flutter/bin:$PATH"

# Go to repo root (ios/ci_scripts -> ios -> repo root)
REPO_ROOT="$(cd "$(dirname "$0")/../.."; pwd)"
cd "$REPO_ROOT"

# 1) Resolve Dart/Flutter deps and generate iOS configs
flutter pub get

# 2) Generate iOS build intermediates (creates ios/Flutter/Generated.xcconfig)
# No codesign here—Xcode Cloud handles signing during xcodebuild.
flutter build ios --release --no-codesign

# 3) Install CocoaPods so xcfilelists exist
cd ios
pod repo update
pod install
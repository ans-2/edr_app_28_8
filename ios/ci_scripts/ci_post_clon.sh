#!/bin/bash
set -euo pipefail

# 1) Install Flutter (stable) into the CI runner
echo "Installing Flutter..."
FLUTTER_DIR="$HOME/flutter"
git clone --depth 1 https://github.com/flutter/flutter.git -b stable "$FLUTTER_DIR"
export PATH="$FLUTTER_DIR/bin:$PATH"

# 2) Precache iOS artifacts (faster, ensures toolchains present)
flutter --version
flutter precache --ios

# 3) (Optional) Select stable channel & doctor
flutter channel stable
flutter doctor -v
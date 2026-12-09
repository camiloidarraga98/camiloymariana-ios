#!/usr/bin/env bash
set -euo pipefail
cm_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$cm_root"
python3 Tools/check_beta.py
python3 Tools/check_apple_toolchain.py
mkdir -p build/beta
xcodebuild -project CamiloMariana.xcodeproj -scheme "CamiloMariana TestFlight" -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/beta/DerivedData CODE_SIGNING_ALLOWED=NO build 2>&1 | tee build/beta/ios-release.log
# This check produces an unsigned device build, never a distribution or upload.

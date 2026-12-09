#!/usr/bin/env bash
set -euo pipefail
cm_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$cm_root"
if ! command -v xcodebuild >/dev/null || ! command -v xcrun >/dev/null; then
  echo "Pendiente: ejecutar en un Mac con Xcode y un simulador iOS 17 o posterior." >&2
  exit 2
fi
mkdir -p build/ci
# A new simulator makes each manual run independent of another project or device.
cm_simulator_id="$(python3 Tools/create_ci_simulator.py)"
trap 'xcrun simctl shutdown "$cm_simulator_id" >/dev/null 2>&1 || true; xcrun simctl delete "$cm_simulator_id" >/dev/null 2>&1 || true' EXIT
xcrun simctl boot "$cm_simulator_id"
xcrun simctl bootstatus "$cm_simulator_id" -b
# UI tests type real text with the software keyboard on the ephemeral CI runner.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool NO
xcodebuild -project CamiloMariana.xcodeproj -scheme "CamiloMariana Demo" -configuration Debug \
  -destination "platform=iOS Simulator,id=$cm_simulator_id" -parallel-testing-enabled NO \
  -derivedDataPath build/ci/simulator -resultBundlePath build/ci/ios-ui.xcresult \
  CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" test 2>&1 | tee build/ci/ios-ui.log

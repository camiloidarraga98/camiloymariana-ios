#!/bin/sh
set -eu
cm_root="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$cm_root"
python3 Tools/check_beta.py
# Keep the source version stable while using Xcode Cloud's unique build number.
if [ "${CI_XCODEBUILD_ACTION:-}" = "archive" ]; then
  : "${CI_BUILD_NUMBER:?Xcode Cloud must provide a unique build number}"
  xcrun agvtool new-version -all "$CI_BUILD_NUMBER"
fi

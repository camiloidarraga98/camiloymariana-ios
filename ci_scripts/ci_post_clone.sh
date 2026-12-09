#!/bin/sh
set -eu
cm_root="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$cm_root"
python3 Tools/check_beta.py
python3 Tools/check_apple_toolchain.py
swift test --jobs 2

#!/usr/bin/env python3
import platform
import re
import shutil
import subprocess
import sys
if platform.system() != "Darwin" or not shutil.which("xcodebuild"):
    raise SystemExit("Pendiente: una vía macOS con Xcode 26+ y SDK iOS 26+ para la beta.")
version = subprocess.check_output(["xcodebuild", "-version"], text=True)
sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], text=True).strip()
assert int(re.search(r"Xcode (\d+)", version).group(1)) >= 26, "La subida actual requiere Xcode 26+"
assert int(sdk.split(".")[0]) >= 26, "La subida actual requiere SDK iOS 26+"
print(version.strip() + "\niOS SDK " + sdk)

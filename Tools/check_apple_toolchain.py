#!/usr/bin/env python3
import json
from pathlib import Path
import platform
import shutil
import subprocess
from apple_ci import version

config = json.loads((Path(__file__).resolve().parents[1] / "Distribution/beta-config.json").read_text())
min_xcode = config["minimumUploadXcode"]
min_sdk = config["minimumUploadSDK"]
if platform.system() != "Darwin" or not shutil.which("xcodebuild"):
    raise SystemExit(f"Se requiere macOS con Xcode {min_xcode}+ y SDK iOS {min_sdk}+ para la beta.")
xcode = subprocess.check_output(["xcodebuild", "-version"], text=True)
sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], text=True).strip()
if version(xcode.splitlines()[0]) < version(min_xcode) or "beta" in xcode.lower():
    raise SystemExit(f"La firma requiere Xcode {min_xcode}+ estable.")
if version(sdk) < version(min_sdk):
    raise SystemExit(f"La firma requiere SDK iOS {min_sdk}+.")
print(xcode.strip() + "\niOS SDK " + sdk)

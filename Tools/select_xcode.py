#!/usr/bin/env python3
import argparse
import glob
import os
from pathlib import Path
import platform
import subprocess
from apple_ci import choose_xcode, version

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--github-env", required=True)
    args = parser.parse_args()
    if platform.system() != "Darwin":
        raise SystemExit("La selección de Xcode requiere macOS; no se ejecuta en Linux.")
    candidates = []
    for app in glob.glob("/Applications/Xcode*.app"):
        developer = str(Path(app) / "Contents/Developer")
        env = {**os.environ, "DEVELOPER_DIR": developer}
        result = subprocess.run(["xcodebuild", "-version"], env=env, capture_output=True, text=True)
        sdk = subprocess.run(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], env=env, capture_output=True, text=True)
        if result.returncode == 0 and sdk.returncode == 0:
            line = next((x for x in result.stdout.splitlines() if x.startswith("Xcode ")), "")
            candidates.append({"path": developer, "version": version(line), "sdk": version(sdk.stdout), "beta": "beta" in app.lower() or "beta" in line.lower()})
    selected = choose_xcode(candidates)
    with open(args.github_env, "a", encoding="utf-8") as output:
        output.write("DEVELOPER_DIR=" + selected["path"] + "\n")
    print("Xcode estable seleccionado: " + selected["path"])

if __name__ == "__main__":
    main()

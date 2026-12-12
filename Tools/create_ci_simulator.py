#!/usr/bin/env python3
import json
import os
import sys
import subprocess
from apple_ci import choose_simulator, version
sdk = version(subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True))
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "--json"], text=True))["devices"]
runtime, device_type = choose_simulator(devices, sdk, os.environ.get("CM_SIMULATOR_MODEL"))
print(f"Simulador real de CI: {device_type} ({runtime})", file=sys.stderr)
print(subprocess.check_output(["xcrun", "simctl", "create", "CM Private CI", device_type, runtime], text=True).strip())

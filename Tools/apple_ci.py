#!/usr/bin/env python3
"""Small, testable selectors shared by local and hosted Apple checks."""
import re

def version(text):
    return tuple(int(x) for x in re.findall(r"\d+", text))

def choose_xcode(candidates):
    compatible = [c for c in candidates if c["version"] >= (26,) and c["sdk"] >= (26,) and not c["beta"]]
    if not compatible:
        raise ValueError("No hay Xcode estable 26+ con SDK iOS 26+ instalado.")
    return max(compatible, key=lambda c: (c["version"], c["sdk"], c["path"]))

def choose_simulator(devices, sdk, required_model=None):
    for runtime in sorted(devices, key=version, reverse=True):
        runtime_version = version(runtime)
        if ".iOS-" not in runtime or runtime_version < (17,) or runtime_version[:2] > sdk[:2]:
            continue
        available = sorted(devices[runtime], key=lambda device: device["name"] != "iPhone Duo")
        for device in available:
            if required_model and device["name"] != required_model:
                continue
            if device.get("isAvailable", False) and device["name"].startswith("iPhone") and device.get("deviceTypeIdentifier"):
                return runtime, device["deviceTypeIdentifier"]
    raise ValueError("No hay simulador iPhone instalado compatible con el SDK seleccionado.")

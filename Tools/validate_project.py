#!/usr/bin/env python3
"""Structural checks only; Xcode remains responsible for an actual iOS build."""
import json
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / ".tooling/python"))
try:
    from openstep_parser import OpenStepDecoder
except ImportError:
    raise SystemExit("Install checker only: python3 -m pip install --target .tooling/python openstep-parser==2.0.3")
with (root / "CamiloMariana.xcodeproj/project.pbxproj").open() as stream:
    project = OpenStepDecoder.ParseFromFile(stream)
objects = project["objects"]
assert project["rootObject"] in objects

def validate_refs(value):
    if isinstance(value, dict):
        for item in value.values(): validate_refs(item)
    elif isinstance(value, list):
        for item in value: validate_refs(item)
    elif isinstance(value, str) and re.fullmatch("[A-F0-9]{24}", value):
        assert value in objects, "Dangling object: " + value
validate_refs(objects)
app = next(x for x in objects.values() if x.get("isa") == "PBXNativeTarget" and x["name"] == "CamiloMariana")
phase = next(objects[k] for k in app["buildPhases"] if objects[k]["isa"] == "PBXSourcesBuildPhase")
sources = {objects[objects[k]["fileRef"]]["path"] for k in phase["files"]}
assert sources == {p.name for p in (root / "App").glob("*.swift")}
for name in sources: assert (root / "App" / name).is_file()
for scheme in (root / "CamiloMariana.xcodeproj/xcshareddata/xcschemes").glob("*.xcscheme"):
    xml = ET.parse(scheme)
    for item in xml.iter("BuildableReference"):
        assert item.attrib["BlueprintIdentifier"] in objects
info = plistlib.loads((root / "App/Info.plist").read_bytes())
assert "NSAppTransportSecurity" not in info
debug_info = plistlib.loads((root / "App/Info-Debug.plist").read_bytes())
assert set(debug_info["NSAppTransportSecurity"]["NSExceptionDomains"]) == {"localhost"}
assert info["CFBundlePackageType"] == "APPL"
print(json.dumps({"project": "CamiloMariana.xcodeproj", "parsed_objects": len(objects), "app_sources": len(sources), "schemes": [p.stem for p in sorted((root / "CamiloMariana.xcodeproj/xcshareddata/xcschemes").glob("*.xcscheme"))], "source_membership": "PASS", "references": "PASS", "plist": "PASS", "ios_build": "PENDING: requires Xcode and Apple SDK"}, indent=2))

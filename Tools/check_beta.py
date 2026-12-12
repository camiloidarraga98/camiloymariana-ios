#!/usr/bin/env python3
"""Validate source packaging for the internal beta. Does not sign or upload anything."""
import json
import plistlib
import struct
import xml.etree.ElementTree as ET
from pathlib import Path

root = Path(__file__).resolve().parents[1]
config = json.loads((root / "Distribution/beta-config.json").read_text())
release = plistlib.loads((root / "App/Info.plist").read_bytes())
debug = plistlib.loads((root / "App/Info-Debug.plist").read_bytes())
assert "NSAppTransportSecurity" not in release, "Release must keep default HTTPS policy"
assert set(debug["NSAppTransportSecurity"]["NSExceptionDomains"]) == {"localhost"}
assert release["ITSAppUsesNonExemptEncryption"] is False
for info in (debug, release):
    assert {key for key in info if "UsageDescription" in key} == {"NSCameraUsageDescription"}, "Only barcode camera access is expected"
    assert "códigos de barras" in info["NSCameraUsageDescription"]
assert debug["NSCameraUsageDescription"] == release["NSCameraUsageDescription"]
assert config["bundleIdentifier"] == "co.camiloymariana.mercado.private"
assert config["teamID"] == "AYHVYN8BJF"
assert config["appStoreConnectAppID"] == "6844799990"
project = (root / "CamiloMariana.xcodeproj/project.pbxproj").read_text()
app_configs = [line for line in project.splitlines() if 'PRODUCT_BUNDLE_IDENTIFIER = ' + config["bundleIdentifier"] + ';' in line]
assert len(app_configs) == 2
for setting, key in [("CURRENT_PROJECT_VERSION", "buildNumber"), ("MARKETING_VERSION", "marketingVersion")]:
    assert all(f"{setting} = {config[key]};" in line for line in app_configs), f"Check {setting} in Debug and Release"
for info in (release, debug):
    assert info["CFBundleVersion"] == "$(CURRENT_PROJECT_VERSION)"
    assert info["CFBundleShortVersionString"] == "$(MARKETING_VERSION)"
for value in ["ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon", "DEVELOPMENT_TEAM = " + config["teamID"], "PRODUCT_BUNDLE_IDENTIFIER = " + config["bundleIdentifier"], "PrivacyInfo.xcprivacy", "Assets.xcassets"]:
    assert value in project, "Missing project setting or resource: " + value
scheme = ET.parse(root / "CamiloMariana.xcodeproj/xcshareddata/xcschemes/CamiloMariana TestFlight.xcscheme").getroot()
assert scheme.find("ArchiveAction").attrib["buildConfiguration"] == "Release"
assert scheme.find("LaunchAction").attrib["buildConfiguration"] == "Release"
assert scheme.find("LaunchAction/CommandLineArguments") is None
assert any(e.attrib.get("buildForArchiving") == "YES" for e in scheme.findall("BuildAction/BuildActionEntries/BuildActionEntry"))
icon = root / "App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
raw = icon.read_bytes()
assert raw[:8] == b"\x89PNG\r\n\x1a\n"
width, height, depth, color, _, _, _ = struct.unpack(">IIBBBBB", raw[16:29])
assert (width, height, depth, color) == (1024, 1024, 8, 2), "Icon must be opaque 1024 px RGB PNG"
index = 8
while index < len(raw):
    length = struct.unpack(">I", raw[index:index + 4])[0]
    kind = raw[index + 4:index + 8]
    assert kind != b"tRNS", "Icon cannot contain transparency"
    index += length + 12
manifest = plistlib.loads((root / "App/PrivacyInfo.xcprivacy").read_bytes())
assert manifest["NSPrivacyTracking"] is False
assert not manifest["NSPrivacyTrackingDomains"]
assert manifest["NSPrivacyAccessedAPITypes"] == [{"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryFileTimestamp", "NSPrivacyAccessedAPITypeReasons": ["C617.1"]}]
export = plistlib.loads((root / "Distribution/ExportOptions-TestFlight.plist").read_bytes())
assert export["teamID"] == config["teamID"]
assert export["method"] == "app-store-connect"
assert export["destination"] == "export"
assert export["testFlightInternalTestingOnly"] is True
assert export["manageAppVersionAndBuildNumber"] is False
assert "provisioningProfiles" not in export, "Do not import another app's provisioning profiles"
print(json.dumps({"source_packaging": "PASS", "bundle_id": config["bundleIdentifier"], "team_id": config["teamID"], "version": config["marketingVersion"], "build": config["buildNumber"], "icon": "1024x1024 RGB PNG, no alpha", "release_transport": "HTTPS, no localhost exception", "protected_permissions": ["NSCameraUsageDescription"], "privacy_manifest": "included", "archive_scheme": "CamiloMariana TestFlight / Release", "distribution": "internal TestFlight only", "native_ios_build": "PENDING", "signed_archive": "PENDING", "upload": "PENDING", "processing": "PENDING", "app_store_connect_app_id": config["appStoreConnectAppID"], "remote_repository": config["repository"]}, ensure_ascii=False, indent=2))

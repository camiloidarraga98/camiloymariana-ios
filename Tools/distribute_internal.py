#!/usr/bin/env python3
"""Manual internal beta on an authorized GitHub-hosted Mac. Never submit to App Store."""
import base64
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import secrets
import shlex
import shutil
import subprocess
import tempfile
from verify_private_checks import BRANCH, OWNER, REPOSITORY, REPOSITORY_ID

TEAM = "AYHVYN8BJF"
BUNDLE = "co.camiloymariana.mercado.private"

def validate_profile(profile, now=None):
    now = now or datetime.datetime.now(datetime.timezone.utc)
    expiry = profile.get("ExpirationDate")
    if expiry is None:
        raise ValueError("El perfil no tiene fecha de vencimiento.")
    if expiry.tzinfo is None:
        expiry = expiry.replace(tzinfo=datetime.timezone.utc)
    entitlements = profile.get("Entitlements", {})
    if profile.get("TeamIdentifier") != [TEAM] or entitlements.get("application-identifier") != TEAM + "." + BUNDLE:
        raise ValueError("El perfil debe ser exclusivo del bundle y equipo de Camilo y Mariana.")
    if expiry <= now or entitlements.get("get-task-allow") is not False or not entitlements.get("beta-reports-active"):
        raise ValueError("Se requiere un perfil App Store vigente, sin permiso de depuración.")
    if profile.get("ProvisionedDevices") or profile.get("ProvisionsAllDevices"):
        raise ValueError("No se admite un perfil de desarrollo, ad hoc o enterprise.")
    if not re.fullmatch(r"[A-Fa-f0-9-]{36}", profile.get("UUID", "")) or not profile.get("DeveloperCertificates"):
        raise ValueError("Perfil incompleto.")
    return profile["UUID"]

def decoded_secret(credentials, name):
    try:
        result = base64.b64decode(credentials[name], validate=True)
        if not result:
            raise ValueError()
        return result
    except Exception:
        raise ValueError("Falta o es inválido el secreto " + name) from None

def public_release_context(env):
    ref = "refs/heads/" + BRANCH
    expected = {
        "CM_REPOSITORY_PRIVATE": "false",
        "GITHUB_REPOSITORY": REPOSITORY,
        "GITHUB_REPOSITORY_ID": str(REPOSITORY_ID),
        "GITHUB_REF": ref,
        "GITHUB_WORKFLOW_REF": f"{REPOSITORY}/.github/workflows/testflight-internal-manual.yml@{ref}",
        "GITHUB_EVENT_NAME": "workflow_dispatch",
        "GITHUB_ACTOR": OWNER,
        "GITHUB_TRIGGERING_ACTOR": OWNER,
        "GITHUB_RUN_ATTEMPT": "1",
        "RUNNER_ENVIRONMENT": "github-hosted",
        "CM_BUILD_NUMBER": "3",
    }
    return all(env.get(k) == v for k, v in expected.items()) and env.get("CM_CHECKS_RUN_ID", "").isdigit()

def main():
    if (platform.system() != "Darwin" or os.environ.get("GITHUB_ACTIONS") != "true"
            or (os.environ.get("CM_REPOSITORY_PRIVATE") != "true" and not public_release_context(os.environ))):
        raise SystemExit("Se requiere un flujo autorizado de distribución en macOS para esta app.")
    root = Path(__file__).resolve().parents[1]
    os.chdir(root)
    build_number = os.environ.get("CM_BUILD_NUMBER", "")
    if not re.fullmatch(r"[1-9][0-9]{0,8}", build_number):
        raise SystemExit("Número de build inválido.")
    config = json.loads((root / "Distribution/beta-config.json").read_text())
    if build_number != config["buildNumber"]:
        raise SystemExit("La compilación solicitada no coincide con la versión verificada.")
    upload = os.environ.get("CM_UPLOAD_TO_TESTFLIGHT") == "true"
    # Never propagate signing material to Xcode build phases or project helpers.
    fields = ["CM_CERTIFICATE_P12_BASE64", "CM_CERTIFICATE_PASSWORD", "CM_PROFILE_BASE64",
              "CM_ASC_KEY_ID", "CM_ASC_ISSUER_ID", "CM_ASC_PRIVATE_KEY"]
    credentials = {field: os.environ.pop(field, "") for field in fields}
    if not all(credentials[field] for field in (fields if upload else fields[:3])):
        raise SystemExit("Faltan credenciales para la entrega interna.")
    output = root / "build/distribution"
    output.mkdir(parents=True, exist_ok=True)
    receipt = {"bundle": BUNDLE, "team": TEAM, "build": build_number, "archive": "not_started", "export": "not_started", "upload": "not_requested", "processing": "not_started"}
    receipt.update({"version": config["marketingVersion"], "appID": config["appStoreConnectAppID"],
                    "commit": os.environ["GITHUB_SHA"], "run": os.environ["GITHUB_RUN_ID"],
                    "checks": os.environ.get("CM_CHECKS_RUN_ID")})
    def save():
        (output / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    def run(args, label, log=None):
        print("Etapa:", label, flush=True)
        if log:
            with open(output / log, "w") as stream:
                result = subprocess.run(args, stdout=stream, stderr=subprocess.STDOUT)
        else:
            result = subprocess.run(args, capture_output=True)
        if result.returncode:
            print("Etapa no completada:", label, flush=True)
            raise RuntimeError(label + " no terminó correctamente. Consulta el diagnóstico privado.")
        return result.stdout if not log else b""
    save()
    run(["python3", "Tools/check_beta.py"], "Comprobación de fuentes")
    run(["python3", "Tools/check_apple_toolchain.py"], "Comprobación de Xcode")
    original_keychains = shlex.split(run(["security", "list-keychains", "-d", "user"], "Lectura de keychains").decode())
    private = Path(tempfile.mkdtemp(prefix="cm-signing-", dir=os.environ["RUNNER_TEMP"]))
    private.chmod(0o700)
    keychain = private / "cm-signing.keychain-db"
    installed_profile = None
    project_file = root / "CamiloMariana.xcodeproj/project.pbxproj"
    project_original = None
    keychain_created = False
    search_changed = False
    try:
        certificate = private / "distribution.p12"
        certificate.write_bytes(decoded_secret(credentials, "CM_CERTIFICATE_P12_BASE64")); certificate.chmod(0o600)
        profile_file = private / "distribution.mobileprovision"
        profile_file.write_bytes(decoded_secret(credentials, "CM_PROFILE_BASE64")); profile_file.chmod(0o600)
        profile = plistlib.loads(run(["security", "cms", "-D", "-i", str(profile_file)], "Lectura del perfil"))
        profile_id = validate_profile(profile)
        keychain_password = secrets.token_urlsafe(32)
        run(["security", "create-keychain", "-p", keychain_password, str(keychain)], "Creación del keychain temporal")
        keychain_created = True
        run(["security", "set-keychain-settings", "-lut", "21600", str(keychain)], "Configuración temporal")
        run(["security", "unlock-keychain", "-p", keychain_password, str(keychain)], "Desbloqueo temporal")
        run(["security", "import", str(certificate), "-k", str(keychain), "-P", credentials["CM_CERTIFICATE_PASSWORD"], "-T", "/usr/bin/codesign", "-T", "/usr/bin/security"], "Importación de la identidad autorizada")
        run(["security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", keychain_password, str(keychain)], "Acceso de codesign al keychain temporal")
        identities = run(["security", "find-identity", "-v", "-p", "codesigning", str(keychain)], "Verificación de la identidad").decode()
        fingerprint = next((hashlib.sha1(c).hexdigest().upper() for c in profile["DeveloperCertificates"] if hashlib.sha1(c).hexdigest().upper() in identities), None)
        if not fingerprint:
            raise ValueError("El certificado importado no está incluido en el perfil autorizado.")
        run(["security", "list-keychains", "-d", "user", "-s", str(keychain), *original_keychains], "Selección temporal del keychain")
        search_changed = True
        profile_dir = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
        profile_dir.mkdir(parents=True, exist_ok=True)
        candidate = profile_dir / (profile_id + ".mobileprovision")
        if candidate.exists():
            raise ValueError("Ya existe un perfil con ese UUID; no se sobrescribe.")
        shutil.copyfile(profile_file, candidate)
        installed_profile = candidate; candidate.chmod(0o600)
        archive = output / "CamiloMariana.xcarchive"
        project_original = project_file.read_text()
        lines = project_original.splitlines(keepends=True)
        target_matches = [
            i for i, line in enumerate(lines)
            if 'name = Release;' in line and 'PRODUCT_BUNDLE_IDENTIFIER = ' + BUNDLE + ';' in line
        ]
        if len(target_matches) != 1:
            raise ValueError("No se encontró una sola configuración Release de la app.")
        index = target_matches[0]
        line = lines[index]
        assert 'CODE_SIGN_STYLE = Automatic;' in line
        lines[index] = line.replace('CODE_SIGN_STYLE = Automatic;',
          f'CODE_SIGN_STYLE = Manual; CODE_SIGN_IDENTITY = "{fingerprint}"; PROVISIONING_PROFILE_SPECIFIER = "{profile_id}";')
        project_file.write_text(''.join(lines))
        run(["xcodebuild", "-project", "CamiloMariana.xcodeproj", "-scheme", "CamiloMariana TestFlight", "-configuration", "Release", "-destination", "generic/platform=iOS", "-archivePath", str(archive), "-derivedDataPath", "build/distribution/DerivedData", "archive", "CURRENT_PROJECT_VERSION=" + build_number, "OTHER_CODE_SIGN_FLAGS=--keychain " + str(keychain)], "Archive firmado", "archive.log")
        app = archive / "Products/Applications/CamiloMariana.app"
        info = plistlib.loads((app / "Info.plist").read_bytes())
        if (info["CFBundleIdentifier"] != BUNDLE or info["CFBundleVersion"] != build_number
                or info["CFBundleShortVersionString"] != config["marketingVersion"]):
            raise ValueError("La identidad o versión del archivo no coincide con la beta solicitada.")
        run(["codesign", "--verify", "--deep", "--strict", str(app)], "Verificación de firma")
        receipt["archive"] = "signed_and_verified"; save()
        options = plistlib.loads((root / "Distribution/ExportOptions-TestFlight.plist").read_bytes())
        options.update({"signingStyle": "manual", "signingCertificate": fingerprint, "provisioningProfiles": {BUNDLE: profile_id}})
        options_file = private / "ExportOptions.plist"
        options_file.write_bytes(plistlib.dumps(options))
        exported = output / "export"
        run(["xcodebuild", "-exportArchive", "-archivePath", str(archive), "-exportPath", str(exported), "-exportOptionsPlist", str(options_file)], "Exportación interna", "export.log")
        ipas = list(exported.glob("*.ipa"))
        if len(ipas) != 1:
            raise ValueError("La exportación no produjo exactamente una IPA.")
        receipt["export"] = "internal_testflight_only"; save()
        if upload:
            key_id = credentials["CM_ASC_KEY_ID"]
            issuer = credentials["CM_ASC_ISSUER_ID"]
            if not re.fullmatch(r"[A-Za-z0-9]{10}", key_id) or not re.fullmatch(r"[A-Fa-f0-9-]{36}", issuer):
                raise ValueError("Faltan los identificadores de la clave App Store Connect autorizada.")
            key_dir = private / "api"; key_dir.mkdir(mode=0o700)
            key = key_dir / ("AuthKey_" + key_id + ".p8")
            key.write_text(credentials["CM_ASC_PRIVATE_KEY"]); key.chmod(0o600)
            os.environ["API_PRIVATE_KEYS_DIR"] = str(key_dir)
            receipt["upload"] = "outcome_unknown_until_receipt_check_Apple_before_retry"; save()
            run(["xcrun", "altool", "--upload-app", "-f", str(ipas[0]), "-t", "ios", "--apiKey", key_id, "--apiIssuer", issuer, "--output-format", "json"], "Subida a TestFlight", "upload.log")
            receipt["upload"] = "accepted_by_uploader"; receipt["processing"] = "pending_Apple"; save()
        print("Entrega registrada para TestFlight interno.")
    finally:
        if project_original is not None:
            project_file.write_text(project_original)
        if installed_profile:
            installed_profile.unlink(missing_ok=True)
        if search_changed:
            subprocess.run(["security", "list-keychains", "-d", "user", "-s", *original_keychains], capture_output=True)
        if keychain_created:
            subprocess.run(["security", "delete-keychain", str(keychain)], capture_output=True)
        shutil.rmtree(private, ignore_errors=True)

if __name__ == "__main__":
    try:
        main()
    except (Exception, KeyboardInterrupt):
        # Do not print exceptions that could include secret arguments or decoded files.
        raise SystemExit("Distribución detenida. Si el resultado es incierto, comprueba Apple antes de repetir.") from None

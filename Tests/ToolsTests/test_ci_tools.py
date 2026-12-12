import datetime
from pathlib import Path
import sys
import unittest
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Tools"))
from apple_ci import choose_simulator, choose_xcode
from distribute_internal import validate_profile, public_release_context, TEAM, BUNDLE
from verify_private_checks import validate

class AppleSelectionTests(unittest.TestCase):
    def testSelectsStableXcodeWithCompatibleSDK(self):
        candidates = [
            {"path": "old", "version": (16, 4), "sdk": (18, 5), "beta": False},
            {"path": "stable", "version": (26, 2), "sdk": (26, 2), "beta": False},
            {"path": "beta", "version": (27, 0), "sdk": (27, 0), "beta": True},
        ]
        self.assertEqual(choose_xcode(candidates)["path"], "stable")
        with self.assertRaises(ValueError): choose_xcode(candidates[:1])

    def testRejectsXcodeWithMissingUploadSDK(self):
        with self.assertRaises(ValueError):
            choose_xcode([{"path": "wrong", "version": (26, 0), "sdk": (18, 5), "beta": False}])

    def testSelectsAnInstalledIPhoneRuntimeNotNewerThanSDK(self):
        device = {"name": "iPhone", "isAvailable": True, "deviceTypeIdentifier": "iPhone-type"}
        devices = {
            "com.apple.CoreSimulator.SimRuntime.iOS-26-3": [device],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-2": [device],
            "com.apple.CoreSimulator.SimRuntime.iOS-18-5": [device],
        }
        runtime, kind = choose_simulator(devices, (26, 2))
        self.assertTrue(runtime.endswith("26-2"))
        self.assertEqual(kind, "iPhone-type")

    def testUnavailableOrNonIPhoneSimulatorDoesNotPass(self):
        with self.assertRaises(ValueError):
            choose_simulator({"com.apple.CoreSimulator.SimRuntime.iOS-26-2": [{"name": "iPad", "isAvailable": True, "deviceTypeIdentifier": "iPad"}]}, (26, 2))

class InternalSigningTests(unittest.TestCase):
    def profile(self):
        return {"UUID": "12345678-1234-1234-1234-123456789abc", "TeamIdentifier": [TEAM], "ExpirationDate": datetime.datetime(2099, 1, 1), "DeveloperCertificates": [b"local-test-certificate"], "Entitlements": {"application-identifier": TEAM + "." + BUNDLE, "get-task-allow": False, "beta-reports-active": True}}

    def testAcceptsOnlyTheExactAppStoreProfile(self):
        self.assertEqual(validate_profile(self.profile()), self.profile()["UUID"])

    def testRejectsAnotherBundleTeamOrWildcard(self):
        for field, value in [("application-identifier", TEAM + ".co.other.app"), ("application-identifier", TEAM + ".*")]:
            profile = self.profile(); profile["Entitlements"][field] = value
            with self.assertRaises(ValueError): validate_profile(profile)
        profile = self.profile(); profile["TeamIdentifier"] = ["OTHERTEAM"]
        with self.assertRaises(ValueError): validate_profile(profile)

    def testRejectsExpiredDevelopmentAdHocAndEnterpriseProfiles(self):
        profiles = []
        p = self.profile(); p["ExpirationDate"] = datetime.datetime(2000, 1, 1); profiles.append(p)
        p = self.profile(); p["Entitlements"]["get-task-allow"] = True; profiles.append(p)
        p = self.profile(); p["ProvisionedDevices"] = ["local-device"]; profiles.append(p)
        p = self.profile(); p["ProvisionsAllDevices"] = True; profiles.append(p)
        for profile in profiles:
            with self.assertRaises(ValueError): validate_profile(profile)

class PriorChecksTests(unittest.TestCase):
    def receipt(self):
        return {"head_sha": "commit", "status": "completed", "conclusion": "success", "path": ".github/workflows/ios-private-checks.yml", "repository": {"full_name": "camiloidarraga98/camiloymariana-ios", "private": True}}
    def testRequiresARealSuccessfulJobForSamePrivateCommit(self):
        validate(self.receipt(), [{"name": "iOS sin firma", "conclusion": "success"}], "camiloidarraga98/camiloymariana-ios", "commit")
        for jobs, sha in [([], "commit"), ([{"name": "iOS sin firma", "conclusion": "skipped"}], "commit"), ([{"name": "iOS sin firma", "conclusion": "success"}], "other")]:
            with self.assertRaises(ValueError): validate(self.receipt(), jobs, "camiloidarraga98/camiloymariana-ios", sha)
    def testRejectsAnotherWorkflowOrUnverifiedPublicRepository(self):
        for key, value in [("path", ".github/workflows/other.yml"), ("repository", {"full_name": "camiloidarraga98/camiloymariana-ios", "private": False})]:
            receipt = self.receipt(); receipt[key] = value
            with self.assertRaises(ValueError): validate(receipt, [{"name": "iOS sin firma", "conclusion": "success"}], "camiloidarraga98/camiloymariana-ios", "commit")

    def testPublicRunNeedsOwnerStandardMacAndAllTestsOnReleaseCommit(self):
        repo = "camiloidarraga98/camiloymariana-ios"
        actor = {"login": "camiloidarraga98"}
        source = {"full_name": repo, "id": 1489185605, "private": False}
        run = dict(self.receipt(), repository=source, head_repository=source, event="workflow_dispatch",
                   head_branch="release/duo-beta-3", actor=actor, triggering_actor=actor)
        steps = [{"name": name, "conclusion": "success"} for name in (
            "Probar núcleo con mocks", "Compilar Release iOS sin firma", "Ejecutar interfaz Demo en simulador aislado")]
        job = {"name": "iOS sin firma", "labels": ["xcode-27"], "conclusion": "success", "steps": steps}
        validate(run, [job], repo, "commit")
        for change in [{"head_sha": "new"}, {"head_branch": "main"}, {"actor": {"login": "other"}},
                       {"triggering_actor": {"login": "other"}}, {"event": "pull_request"},
                       {"head_repository": {"id": 1}}, {"repository": dict(source, id=1)}]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                validate({**run, **change}, [job], repo, "commit")
        for change in [{"labels": ["self-hosted"]}, {"steps": steps[:2]}, {"conclusion": "skipped"},
                       {"steps": [*steps[:2], dict(steps[2], conclusion="failure")]}]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                validate(run, [{**job, **change}], repo, "commit")

    def testPublicSigningRequiresDedicatedManualWorkflow(self):
        env = {
            "CM_REPOSITORY_PRIVATE": "false", "GITHUB_REPOSITORY_ID": "1489185605",
            "GITHUB_REPOSITORY": "camiloidarraga98/camiloymariana-ios",
            "GITHUB_REF": "refs/heads/release/duo-beta-3", "GITHUB_ACTOR": "camiloidarraga98",
            "GITHUB_TRIGGERING_ACTOR": "camiloidarraga98", "GITHUB_EVENT_NAME": "workflow_dispatch",
            "GITHUB_WORKFLOW_REF": "camiloidarraga98/camiloymariana-ios/.github/workflows/testflight-internal-manual.yml@refs/heads/release/duo-beta-3",
            "GITHUB_RUN_ATTEMPT": "1", "RUNNER_ENVIRONMENT": "github-hosted",
            "CM_CHECKS_RUN_ID": "123", "CM_BUILD_NUMBER": "3",
        }
        self.assertTrue(public_release_context(env))
        for key in env:
            with self.subTest(key=key):
                self.assertFalse(public_release_context({**env, key: ""}))
        self.assertFalse(public_release_context(dict(env, GITHUB_RUN_ATTEMPT="2")))
        self.assertFalse(public_release_context(dict(env, CM_BUILD_NUMBER="2")))

if __name__ == "__main__": unittest.main()

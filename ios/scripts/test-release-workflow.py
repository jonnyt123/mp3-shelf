#!/usr/bin/env python3
"""Exercise the real release runner with a fake toolchain in temporary folders.

These tests verify shell control flow/reporting, never Swift or iOS behavior.
No builds, signing, installation, network access or Actions are performed.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


RUNNER = Path(__file__).with_name("verify-local-release.sh")


class ReleaseWorkflowTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="mp3-workflow-test-")
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.root = self.base / "parent" / "candidate with spaces"
        self.script = self.root / "ios/scripts/verify-local-release.sh"
        self.script.parent.mkdir(parents=True)
        shutil.copy2(RUNNER, self.script)
        shutil.copy2(RUNNER.with_name("test-recording-matcher-core.sh"), self.script.with_name("test-recording-matcher-core.sh"))
        # This suite tests shell orchestration, not CryptoKit/Swift itself.
        self.script.with_name("test-native-preflight-policies.py").write_text(
            "import os, sys\nsys.exit(12 if os.environ.get('FAIL_DOWNLOADER_POLICY') else 0)\n")
        fixture_dir = self.root / "ios/Tests"
        fixture_dir.mkdir(parents=True)
        (fixture_dir / "test-openverse-discovery.py").write_text(
            "import os, sys\nsys.exit(14 if os.environ.get('FAIL_OPENVERSE') else 0)\n")
        (fixture_dir / "test-manual-download-cancellation.py").write_text("import sys\nsys.exit(0)\n")
        self.bin = self.base / "tools"
        self.bin.mkdir()
        for command in ["mkdir", "dirname", "date", "tee", "cp", "git"]:
            (self.bin / command).symlink_to(shutil.which(command))
        (self.bin / "python3").symlink_to(sys.executable)
        self.env = dict(os.environ, PATH=str(self.bin), MOCK_PLATFORM="Linux")
        self.env.pop("DEVELOPER_DIR", None)
        self.tool("uname", '#!/bin/sh\nprintf "%s\\n" "$MOCK_PLATFORM"\n')

    def tool(self, name, body):
        path = self.bin / name
        path.write_text(body)
        path.chmod(0o755)

    def compiler(self):
        self.tool("cc", f"#!{sys.executable}\n" + '''
import os, pathlib, sys
if os.environ.get("FAIL_MATCHING_CORE"):
    print("Injected matching core compile failure")
    sys.exit(9)
args = sys.argv[1:]
output = pathlib.Path(args[args.index("-o") + 1])
output.write_text("fake object" if "-c" in args else "#!/bin/sh\\nexit 0\\n")
output.chmod(0o755)
''')
        self.tool("swiftc", f"#!{sys.executable}\n" + '''
import os, pathlib, sys
args = sys.argv[1:]
output = pathlib.Path(args[args.index("-o") + 1])
if os.environ.get("FAIL_COMPILE") == output.name:
    print("Injected compiler failure", file=sys.stderr)
    sys.exit(9)
status = 7 if os.environ.get("FAIL_SUITE") == output.name else 0
output.write_text("#!/bin/sh\\nexit " + str(status) + "\\n")
output.chmod(0o755)
''')

    def xcode(self):
        self.env["MOCK_PLATFORM"] = "Darwin"
        self.tool("xcodebuild", f"#!{sys.executable}\n" + '''
import os, sys
args = sys.argv[1:]
if "-version" in args:
    if os.environ.get("FAIL_XCODE_SELECTION"):
        print("Injected unavailable Xcode", file=sys.stderr)
        sys.exit(2)
    print("Mock Xcode - workflow test only")
elif os.environ.get("FAIL_BUILD") and "Release" in args and "iphonesimulator" in args:
    sys.exit(11)
''')
        self.tool("xcrun", '#!/bin/sh\nprintf \'{"devices":{}}\\n\'\n')

    def run_runner(self, *args):
        return subprocess.run(["/bin/bash", str(self.script), *args], cwd=self.root,
                              env=self.env, text=True, capture_output=True, timeout=15)

    def report(self):
        return (self.root / "ios/build/local-release/QA_RECORD.md").read_text()

    def test_missing_compiler_records_failure(self):
        result = self.run_runner("--tests-only")
        self.assertEqual(result.returncode, 2)
        self.assertIn("Failure reason: Swift compiler not found", self.report())
        self.assertIn("Completed checks: none", self.report())
        self.assertIn("Overall execution: FAIL", self.report())

    def test_conflicting_modes_rejected_in_both_orders(self):
        for args in [("--tests-only", "--builds-only"), ("--builds-only", "--tests-only")]:
            with self.subTest(args=args):
                result = self.run_runner(*args)
                self.assertEqual(result.returncode, 2)
                self.assertIn("Choose either", result.stderr)

    def test_compile_failure_identifies_step_and_stops(self):
        self.compiler()
        self.env["FAIL_COMPILE"] = "playback-order"
        self.assertEqual(self.run_runner("--tests-only").returncode, 9)
        self.assertIn("Failure reason: Compile playback-order failed", self.report())
        self.assertIn("Completed checks: none", self.report())

    def test_suite_failure_identifies_step(self):
        self.compiler()
        self.env["FAIL_SUITE"] = "playback-order"
        self.assertEqual(self.run_runner("--tests-only").returncode, 7)
        self.assertIn("Failure reason: Step playback-order failed", self.report())
        self.assertIn("Completed checks: none", self.report())

    def test_test_mode_runs_all_native_suites_and_matching_core(self):
        self.compiler()
        self.assertEqual(self.run_runner("--tests-only").returncode, 0)
        expected = "playback-order playback-interruptions downloaded-audio-signature downloaded-audio-format playlist-parser lyrics-parser authorized-audio-sources catalog-retry-policy catalog-origin-safety downloader-policy-runtime openverse-pagination-runtime manual-download-contract discovery-resume portable-backup recording-matching-core recording-matcher"
        self.assertIn("Completed checks: " + expected, self.report())
        self.assertIn("Failure reason: none", self.report())
        self.assertIn("physical iPhone acceptance: NOT TESTED", self.report())

    def test_downloader_policy_failure_stops_release_verification(self):
        self.compiler()
        self.env["FAIL_DOWNLOADER_POLICY"] = "1"
        self.assertEqual(self.run_runner("--tests-only").returncode, 12)
        self.assertIn("Step downloader-policy-runtime failed", self.report())
        self.assertNotIn("discovery-resume", self.report().split("Completed checks: ")[1].splitlines()[0])

    def test_openverse_failure_stops_release_verification(self):
        self.compiler()
        self.env["FAIL_OPENVERSE"] = "1"
        self.assertEqual(self.run_runner("--tests-only").returncode, 14)
        self.assertIn("Step openverse-pagination-runtime failed", self.report())
        self.assertNotIn("manual-download-contract", self.report().split("Completed checks: ")[1].splitlines()[0])

    def test_native_audio_integration_failure_stops_smoke_before_install(self):
        self.compiler()
        self.xcode()
        self.tool("xcodebuild", f"#!{sys.executable}\n" + '''
import pathlib, sys
args = sys.argv[1:]
if "-derivedDataPath" in args and "Debug" in args:
    derived = pathlib.Path(args[args.index("-derivedDataPath") + 1])
    (derived / "Build/Products/Debug-iphonesimulator/MP3Shelf.app").mkdir(parents=True)
''')
        self.tool("xcrun", f"#!{sys.executable}\n" + '''
import json, sys
args = sys.argv[1:]
if args[:2] == ["simctl", "list"]:
    print(json.dumps({"devices": {"fixture": [{"name": "iPhone Fixture", "isAvailable": True, "udid": "fixture-device"}]}}))
elif args[:1] == ["swift"]:
    assert args[1].endswith("/ios/Tests/PCMConversionTests.swift")
    assert args[2].endswith("/Debug-iphonesimulator")
    assert args[3] == "fixture-device"
    sys.exit(13)
elif args[:2] == ["simctl", "install"]:
    sys.exit(99)
''')
        self.assertEqual(self.run_runner("--smoke").returncode, 13)
        report = self.report()
        self.assertIn("Step native-audio-integration failed", report)
        self.assertNotIn("simulator-install", report.split("Completed checks: ")[1].splitlines()[0])

    def test_explicit_unusable_xcode_selection_is_not_silently_overridden(self):
        self.xcode()
        self.env["DEVELOPER_DIR"] = "/invalid/explicit/Xcode"
        self.env["FAIL_XCODE_SELECTION"] = "1"
        self.assertEqual(self.run_runner("--builds-only").returncode, 2)
        self.assertIn("Full Xcode is not selected or cannot run", self.report())
        self.assertIn("Completed checks: none", self.report())

    def test_matching_core_failure_stops_native_matcher(self):
        self.compiler()
        self.env["FAIL_MATCHING_CORE"] = "1"
        self.assertEqual(self.run_runner("--tests-only").returncode, 9)
        self.assertIn("Step recording-matching-core failed", self.report())
        self.assertFalse(list((self.root / "ios/build/local-release").rglob("recording-matcher-compile.log")))

    def test_build_only_does_not_require_separate_swift_command(self):
        self.xcode()
        self.assertEqual(self.run_runner("--builds-only").returncode, 0)
        self.assertIn("Completed checks: simulator-debug simulator-release iphoneos-arm64-release", self.report())

    def test_failed_build_preserves_prior_steps_only(self):
        self.xcode()
        self.env["FAIL_BUILD"] = "1"
        self.assertEqual(self.run_runner("--builds-only").returncode, 11)
        self.assertIn("Failure reason: Step simulator-release failed", self.report())
        self.assertIn("Completed checks: simulator-debug\n", self.report())

    def test_extracted_archive_does_not_inherit_parent_repository_revision(self):
        subprocess.run([shutil.which("git"), "init", str(self.root.parent)],
                       check=True, capture_output=True)
        commit = "a" * 40
        (self.root / "SOURCE.json").write_text(json.dumps({"commit": commit}))
        self.assertEqual(self.run_runner("--tests-only").returncode, 2)
        self.assertIn("Checked commit: " + commit, self.report())
        self.assertIn("Source provenance: archive metadata (not independently authenticated)", self.report())
        self.assertIn("Uncommitted changes: unknown", self.report())

    def test_invalid_archive_metadata_is_not_reported_as_commit(self):
        (self.root / "SOURCE.json").write_text('["not a manifest"]')
        self.assertEqual(self.run_runner("--tests-only").returncode, 2)
        self.assertIn("Checked commit: unknown", self.report())

    def test_uncommitted_repository_still_produces_a_report(self):
        subprocess.run([shutil.which("git"), "init", str(self.root)],
                       check=True, capture_output=True)
        self.assertEqual(self.run_runner("--tests-only").returncode, 2)
        self.assertIn("Checked commit: unknown", self.report())
        self.assertIn("Source provenance: repository without a commit", self.report())

    def test_clean_checkout_reports_stable_source(self):
        self.xcode()
        git = shutil.which("git")
        subprocess.run([git, "init", str(self.root)], check=True, capture_output=True)
        (self.root / ".gitignore").write_text("ios/build/\n")
        subprocess.run([git, "-C", str(self.root), "add", "."], check=True, capture_output=True)
        subprocess.run([git, "-C", str(self.root), "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                        "commit", "-m", "Fixture"], check=True, capture_output=True)
        self.assertEqual(self.run_runner("--builds-only").returncode, 0)
        self.assertIn("Source stability: clean commit unchanged", self.report())

    def test_checkout_changed_during_build_is_not_release_evidence(self):
        self.xcode()
        git = shutil.which("git")
        subprocess.run([git, "init", str(self.root)], check=True, capture_output=True)
        (self.root / ".gitignore").write_text("ios/build/\n")
        subprocess.run([git, "-C", str(self.root), "add", "."], check=True, capture_output=True)
        subprocess.run([git, "-C", str(self.root), "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                        "commit", "-m", "Fixture"], check=True, capture_output=True)
        self.tool("xcodebuild", '#!/bin/sh\nif [ "$1" = "-version" ]; then exit 0; fi\nprintf changed > source-changed.txt\n')
        self.assertEqual(self.run_runner("--builds-only").returncode, 4)
        self.assertIn("Source stability: changed during verification", self.report())
        self.assertIn("Overall execution: FAIL", self.report())

    def test_each_run_has_separate_logs(self):
        self.compiler()
        self.env["FAIL_COMPILE"] = "playback-order"
        self.assertEqual(self.run_runner("--tests-only").returncode, 9)
        del self.env["FAIL_COMPILE"]
        self.assertEqual(self.run_runner("--tests-only").returncode, 0)
        runs = list((self.root / "ios/build/local-release/runs").iterdir())
        self.assertEqual(len(runs), 2)
        reports = [(run / "QA_RECORD.md").read_text() for run in runs]
        self.assertEqual(sum("Overall execution: FAIL" in report for report in reports), 1)
        self.assertEqual(sum("Overall execution: PASS" in report for report in reports), 1)

    def test_missing_simulator_records_reason(self):
        self.compiler()
        self.xcode()
        result = self.run_runner("--smoke")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No available iPhone Simulator could be selected", self.report())


if __name__ == "__main__":
    unittest.main(verbosity=2)

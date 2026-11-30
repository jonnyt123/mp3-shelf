"""Worker-only release gate tests use disposable Git checkouts, never the real tree."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(shutil.which("git") and shutil.which("bash"), "requires Git and Bash")
class ReleaseVerificationTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.worker = self.root / "media-worker"
        self.worker.mkdir()
        self.script = self.worker / "Verify-Worker-and-iOS.command"
        shutil.copyfile(Path(__file__).with_name(self.script.name), self.script)
        self.test = self.worker / "test_fixture.py"
        self.test.write_text("import unittest\nclass Fixture(unittest.TestCase):\n    def test_ok(self): self.assertTrue(True)\n")
        (self.root / ".gitignore").write_text("ios/build/\n__pycache__/\n")
        self.git("init", "-q")
        self.git("config", "user.name", "Release Fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "commit.gpgsign", "false")
        self.commit()

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.root, check=True, capture_output=True, text=True)

    def commit(self):
        self.git("add", ".")
        self.git("commit", "-qm", "Fixture")

    def verify(self, *args):
        env = dict(os.environ, SHELF_WORKER_PYTHON=sys.executable)
        return subprocess.run(["bash", str(self.script), *args], cwd=self.root,
                              env=env, capture_output=True, text=True, timeout=30)

    def test_worker_only_pass_never_claims_native_pass(self):
        result = self.verify("--worker-only")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Worker regression suite: PASS", result.stdout)
        self.assertIn("Native verification: NOT_RUN_WORKER_ONLY", result.stdout)
        self.assertIn("Exact checkout stability: UNCHANGED", result.stdout)
        self.assertIn(self.git("rev-parse", "HEAD").stdout.strip(), result.stdout)

    def test_worker_failure_propagates(self):
        self.test.write_text(self.test.read_text().replace("True(True)", "True(False)"))
        self.commit()
        result = self.verify("--worker-only")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Worker regression suite: FAIL", result.stdout)
        self.assertNotIn("Native verification: PASS", result.stdout)

    def test_empty_suite_is_not_release_evidence(self):
        self.test.write_text("# no regression cases\n")
        self.commit()
        result = self.verify("--worker-only")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No worker regression tests discovered", result.stdout)
        self.assertIn("Worker regression suite: FAIL", result.stdout)

    def test_entirely_skipped_suite_is_not_release_evidence(self):
        self.test.write_text("import unittest\n@unittest.skip('fixture')\nclass Fixture(unittest.TestCase):\n    def test_skip(self): pass\n")
        self.commit()
        result = self.verify("--worker-only")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("all tests were skipped", result.stdout)
        self.assertIn("Worker regression suite: FAIL", result.stdout)

    def test_dirty_checkout_refused(self):
        self.test.write_text("# local edit\n")
        result = self.verify("--worker-only")
        self.assertEqual(result.returncode, 2)
        self.assertIn("Commit or stash", result.stderr)

    def test_change_during_test_invalidates_evidence(self):
        self.test.write_text("import unittest\nfrom pathlib import Path\nclass Fixture(unittest.TestCase):\n    def test_change(self): Path('untracked.txt').write_text('change')\n")
        self.commit()
        result = self.verify("--worker-only")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Exact checkout stability: CHANGED", result.stdout)

    def test_conflicting_arguments_refused(self):
        result = self.verify("--worker-only", "--smoke")
        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()

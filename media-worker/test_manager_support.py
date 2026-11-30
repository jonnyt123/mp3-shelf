import os
import plistlib
import tempfile
import unittest
from pathlib import Path

from manager_support import LABEL, load_token, service_plist


class ManagerSupportTests(unittest.TestCase):
    def test_token_created_once_and_private(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "token"
            first = load_token(path)
            self.assertGreaterEqual(len(first), 32)
            self.assertEqual(load_token(path), first)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            path.chmod(0o644)
            with self.assertRaises(ValueError):
                load_token(path)

    def test_symlink_token_refused(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "target"
            target.write_text("a" * 40)
            alias = root / "token"
            alias.symlink_to(target)
            with self.assertRaises(OSError):
                load_token(alias)
            self.assertEqual(target.read_text(), "a" * 40)

    def test_launch_agent_is_opt_in_and_secret_free(self):
        home = Path("/tmp/Worker data")
        args = (Path("/tmp/Python env/bin/python"), Path("/tmp/Worker.app/manager_support.py"), home)
        off = service_plist(*args, False)
        on = service_plist(*args, True)
        self.assertEqual(off["Label"], LABEL)
        self.assertFalse(off["RunAtLoad"])
        self.assertTrue(on["RunAtLoad"])
        self.assertFalse(off["KeepAlive"])
        self.assertEqual(on["KeepAlive"], {"SuccessfulExit": False})
        self.assertEqual(on["ThrottleInterval"], 30)
        self.assertEqual(on["ProgramArguments"], [str(args[0]), str(args[1]), "--run-worker"])
        self.assertNotIn("SHELF_WORKER_TOKEN", plistlib.dumps(on).decode())
        self.assertEqual(plistlib.loads(plistlib.dumps(on)), on)


if __name__ == "__main__":
    unittest.main()

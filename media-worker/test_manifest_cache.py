import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from manifest_cache import ManifestCache


class ManifestCacheTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.path = self.root / "asset.json"
        self.path.write_bytes(b"old")
        self.cache = ManifestCache(2)

    def test_unchanged_file_avoids_repeated_open(self):
        self.assertEqual(self.cache.read(self.path, 8), b"old")
        with patch.object(Path, "open", side_effect=AssertionError("unexpected open")):
            self.assertEqual(self.cache.read(self.path, 8), b"old")

    def test_atomic_replacement_invalidates_even_same_size_and_mtime(self):
        old = self.path.stat()
        self.cache.read(self.path, 8)
        replacement = self.root / "replacement"
        replacement.write_bytes(b"new")
        os.utime(replacement, ns=(old.st_atime_ns, old.st_mtime_ns))
        replacement.replace(self.path)
        self.assertEqual(self.cache.read(self.path, 8), b"new")

    def test_manual_invalidation_forces_fresh_read(self):
        self.cache.read(self.path, 8)
        self.cache.invalidate(self.path)
        with patch.object(Path, "open", side_effect=PermissionError("unavailable")):
            with self.assertRaises(PermissionError):
                self.cache.read(self.path, 8)

    def test_symlink_and_missing_file_never_use_cached_bytes(self):
        self.cache.read(self.path, 8)
        self.path.unlink()
        with self.assertRaises(OSError):
            self.cache.read(self.path, 8)
        target = self.root / "target"
        target.write_bytes(b"old")
        self.path.symlink_to(target)
        with self.assertRaises(OSError):
            self.cache.read(self.path, 8)

    def test_capacity_and_read_limit(self):
        self.cache.read(self.path, 8)
        for name in ("b", "c"):
            other = self.root / name
            other.write_bytes(b"value")
            self.cache.read(other, 8)
        self.assertEqual(len(self.cache.entries), 2)
        self.assertNotIn(self.path, self.cache.entries)
        with self.assertRaises(ValueError):
            self.cache.read(self.root / "c", 2)


if __name__ == "__main__":
    unittest.main()

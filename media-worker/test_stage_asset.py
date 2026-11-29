import json
import subprocess
import tempfile
import unittest
from pathlib import Path

from service import digest
from stage_asset import stage


class StageTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.audio = self.root / "source.m4a"
        self.assets = self.root / "assets"
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i",
                        "sine=frequency=440:duration=3", "-c:a", "aac", str(self.audio)], check=True)

    def test_real_audio(self):
        asset = stage(self.audio, self.assets, "Song", "Artist", "Album", 3)
        metadata = json.loads((self.assets / (asset + ".json")).read_text())
        self.assertEqual(metadata["sha256"], digest(self.audio))
        self.assertEqual((self.assets / (asset + ".audio")).read_bytes(), self.audio.read_bytes())
        self.assertEqual(len(list(self.assets.iterdir())), 2)

    def test_mismatch_and_oversized_manifest_publish_nothing(self):
        for title, duration in [("Song", 12), ("\U0001f600" * 1024, 3)]:
            with self.assertRaises(ValueError):
                stage(self.audio, self.assets, title, "Artist", "Album", duration)
            self.assertEqual(list(self.assets.iterdir()), [])

    def test_symlink_and_invalid_metadata(self):
        alias = self.root / "alias.m4a"
        alias.symlink_to(self.audio)
        with self.assertRaises(ValueError):
            stage(alias, self.assets, "Song", "Artist", "Album", 3)
        with self.assertRaises(ValueError):
            stage(self.audio, self.assets, "", "Artist", "Album", 3)


if __name__ == "__main__":
    unittest.main()

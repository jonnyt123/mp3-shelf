import json
import fcntl
import sqlite3
import uuid
import subprocess
import tempfile
import unittest
from pathlib import Path

from service import digest
from stage_asset import stage, batch_stage, edit_metadata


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
        self.assertEqual(len(list(self.assets.glob('*.json'))), 1)
        self.assertEqual(len(list(self.assets.glob('*.audio'))), 1)

    def test_duplicate_and_offline_edit(self):
        first = stage(self.audio, self.assets, "Song", "Artist", "Album", 3)
        self.assertEqual(stage(self.audio, self.assets, "Song", "Artist", "Album", 3), first)
        with self.assertRaises(ValueError):
            stage(self.audio, self.assets, "Different", "Artist", "Album", 3)
        edit_metadata(self.assets, self.root / "data", first, "Corrected", "Artist", "Album", 3)
        self.assertEqual(json.loads((self.assets / (first + ".json")).read_text())["title"], "Corrected")
        self.assertEqual(stage(self.audio, self.assets, "Corrected", "Artist", "Album", 3), first)

    def test_legacy_duplicate_inventory_rejected(self):
        first = stage(self.audio, self.assets, "Song", "Artist", "Album", 3)
        second = str(uuid.uuid4())
        (self.assets / (second + ".audio")).write_bytes(self.audio.read_bytes())
        (self.assets / (second + ".json")).write_bytes((self.assets / (first + ".json")).read_bytes())
        with self.assertRaises(ValueError):
            stage(self.audio, self.assets, "Song", "Artist", "Album", 3)

    def test_edit_refuses_active_worker_and_existing_jobs(self):
        first = stage(self.audio, self.assets, "Song", "Artist", "Album", 3)
        data = self.root / "data"
        data.mkdir()
        with (data / "worker.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            with self.assertRaises(BlockingIOError):
                edit_metadata(self.assets, data, first, "Corrected", "Artist", "Album", 3)
        conn = sqlite3.connect(data / "jobs.sqlite3")
        try:
            conn.execute("CREATE TABLE jobs(asset TEXT)")
            conn.execute("INSERT INTO jobs VALUES (?)", (first,))
            conn.commit()
        finally:
            conn.close()
        with self.assertRaises(ValueError):
            edit_metadata(self.assets, data, first, "Corrected", "Artist", "Album", 3)
        self.assertEqual(json.loads((self.assets / (first + ".json")).read_text())["title"], "Song")

    def test_batch_reuses_duplicate_and_reports_rejection(self):
        csv_path = self.root / "batch.csv"
        csv_path.write_text("path,title,artist,album,duration\nsource.m4a,Song,Artist,Album,3\nsource.m4a,Song,Artist,Album,3\nmissing.m4a,Missing,Artist,Album,3\n")
        results = batch_stage(csv_path, self.assets)
        self.assertEqual(results[0][1], results[1][1])
        self.assertIsNone(results[2][1])
        self.assertIsNotNone(results[2][2])

    def test_mismatch_and_oversized_manifest_publish_nothing(self):
        for title, duration in [("Song", 12), ("\U0001f600" * 1024, 3)]:
            with self.assertRaises(ValueError):
                stage(self.audio, self.assets, title, "Artist", "Album", duration)
            self.assertEqual(list(self.assets.glob('*.json')), [])
            self.assertEqual(list(self.assets.glob('*.audio')), [])

    def test_symlink_and_invalid_metadata(self):
        alias = self.root / "alias.m4a"
        alias.symlink_to(self.audio)
        with self.assertRaises(ValueError):
            stage(alias, self.assets, "Song", "Artist", "Album", 3)
        with self.assertRaises(ValueError):
            stage(self.audio, self.assets, "", "Artist", "Album", 3)


if __name__ == "__main__":
    unittest.main()

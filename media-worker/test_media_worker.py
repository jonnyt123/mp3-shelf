import subprocess
import tempfile
import unittest
from pathlib import Path

from mutagen.id3 import ID3
from mutagen.mp4 import MP4
from mutagen.oggopus import OggOpus
from media_worker import Recording, duration_agrees, process, probe


class MediaWorkerTests(unittest.TestCase):
    def test_duration_bounds(self):
        self.assertTrue(duration_agrees(214, 212))
        self.assertTrue(duration_agrees(210, 212))
        self.assertFalse(duration_agrees(214.01, 212))
        self.assertFalse(duration_agrees(15.51, 15))
        self.assertFalse(duration_agrees(float("nan"), 212))

    def test_real_audio_pipeline(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            recording = Recording("Fixture title", "Fixture artist", "Fixture album", 3.0)
            for extension, encoder, expected_codec, reader, title_key in [
                ("m4a", "aac", "aac", MP4, "\xa9nam"),
                ("opus", "libopus", "opus", OggOpus, "title"),
                ("mp3", "libmp3lame", "mp3", ID3, "TIT2"),
            ]:
                with self.subTest(extension=extension):
                    source = root / ("input." + extension)
                    subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=3",
                                    "-c:a", encoder, str(source)], check=True)
                    destination = root / ("original." + extension)
                    self.assertEqual(process(source, destination, recording), destination.resolve())
                    self.assertEqual(probe(destination)[0], expected_codec)
                    tags = reader(destination)
                    title = tags[title_key]
                    self.assertEqual(str(title) if extension == "mp3" else title[0], recording.title)
                    before = destination.read_bytes()
                    with self.assertRaises(ValueError):
                        process(source, destination, recording)
                    self.assertEqual(destination.read_bytes(), before)
                    with self.assertRaises(ValueError):
                        process(source, root / ("wrong." + extension), Recording("x", "y", "", 10))
                    self.assertFalse((root / ("wrong." + extension)).exists())
                    mp3 = root / (extension + "-converted.mp3")
                    process(source, mp3, recording, output="mp3")
                    self.assertEqual(probe(mp3)[0], "mp3")
                    self.assertEqual(str(ID3(mp3)["TPE1"]), recording.artist)
            self.assertFalse(list(root.glob(".media-*")))


if __name__ == "__main__":
    unittest.main()

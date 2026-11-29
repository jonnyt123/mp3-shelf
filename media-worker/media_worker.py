"""Local, authorized audio processing. No network retrieval or token handling."""
from __future__ import annotations

import json
import math
import os
import subprocess
import tempfile
from dataclasses import dataclass
from pathlib import Path

from mutagen.id3 import ID3, ID3NoHeaderError, TALB, TIT2, TPE1
from mutagen.mp4 import MP4
from mutagen.oggopus import OggOpus

MAX_BYTES = 100 * 1024 * 1024
MAX_DURATION = 3600.0
FORMATS = "mp3,mov,ogg,wav,flac,aac"


@dataclass(frozen=True)
class Recording:
    title: str
    artist: str
    album: str
    duration: float


def duration_agrees(actual: float, expected: float) -> bool:
    return (math.isfinite(actual) and math.isfinite(expected)
            and 0 < actual <= MAX_DURATION and 0 < expected <= MAX_DURATION
            and abs(actual - expected) <= min(2.0, max(0.5, expected * 0.03)))


def run(args: list[str], timeout: int) -> bytes:
    return subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, timeout=timeout, check=True).stdout


def probe(path: Path) -> tuple[str, float]:
    result = json.loads(run(["ffprobe", "-v", "error", "-protocol_whitelist", "file,pipe",
                             "-format_whitelist", FORMATS, "-show_streams", "-show_format",
                             "-of", "json", str(path)], 30))
    streams = result["streams"]
    audio = [s for s in streams if s["codec_type"] == "audio"]
    if len(audio) != 1 or any(s["codec_type"] != "audio" and
                             not (s["codec_type"] == "video" and s.get("disposition", {}).get("attached_pic") == 1)
                             for s in streams):
        raise ValueError("expected exactly one audio recording")
    duration = float(audio[0].get("duration") or result["format"]["duration"])
    return audio[0]["codec_name"], duration


def tag(path: Path, recording: Recording) -> None:
    if path.suffix == ".mp3":
        try:
            tags = ID3(path)
        except ID3NoHeaderError:
            tags = ID3()
        for key, frame, value in [("TIT2", TIT2, recording.title), ("TPE1", TPE1, recording.artist),
                                  ("TALB", TALB, recording.album)]:
            tags.delall(key)
            tags.add(frame(encoding=3, text=[value]))
        tags.save(path, v2_version=3)
    elif path.suffix == ".m4a":
        media = MP4(path)
        media["\xa9nam"], media["\xa9ART"], media["\xa9alb"] = ([recording.title], [recording.artist], [recording.album])
        media.save()
    elif path.suffix == ".opus":
        media = OggOpus(path)
        media["title"], media["artist"], media["album"] = ([recording.title], [recording.artist], [recording.album])
        media.save()


def process(source: Path, destination: Path, recording: Recording, output: str = "original") -> Path:
    """Process a trusted staged file; caller must establish rights and recording identity first.

    Destination must be a new file in a trusted worker-owned directory. No URL inputs.
    """
    if output not in {"original", "mp3"}:
        raise ValueError("unsupported output")
    if not all(isinstance(v, str) and len(v) <= 1024 and "\x00" not in v
               for v in (recording.title, recording.artist, recording.album)) or not recording.title.strip() or not recording.artist.strip():
        raise ValueError("invalid metadata")
    if source.is_symlink() or not source.is_file() or not 0 < source.stat().st_size <= MAX_BYTES:
        raise ValueError("invalid staged audio")
    source = source.resolve(strict=True)
    codec, duration = probe(source)
    if not duration_agrees(duration, recording.duration):
        raise ValueError("recording duration mismatch")
    extensions = {"aac": ".m4a", "opus": ".opus", "mp3": ".mp3"}
    if output == "original" and codec not in extensions:
        raise ValueError("original codec is not supported; choose MP3")
    suffix = extensions[codec] if output == "original" else ".mp3"
    if destination.suffix != suffix or destination.exists() or destination.is_symlink():
        raise ValueError("destination must be a new file with the expected extension")
    destination = destination.parent.resolve(strict=True) / destination.name
    with tempfile.TemporaryDirectory(prefix=".media-", dir=destination.parent) as directory:
        staged = Path(directory) / ("audio" + suffix)
        encoding = ["-c:a", "copy"] if output == "original" or codec == "mp3" else ["-c:a", "libmp3lame", "-q:a", "0"]
        run(["ffmpeg", "-nostdin", "-v", "error", "-xerror", "-protocol_whitelist", "file,pipe",
             "-format_whitelist", FORMATS, "-i", str(source), "-map", "0:a:0", "-map_metadata", "-1",
             *encoding, "-fs", str(MAX_BYTES), str(staged)], 180)
        tag(staged, recording)
        actual_codec, actual_duration = probe(staged)
        if actual_codec != ("mp3" if suffix == ".mp3" else codec) or not duration_agrees(actual_duration, recording.duration):
            raise ValueError("processed audio failed validation")
        if not 0 < staged.stat().st_size <= MAX_BYTES:
            raise ValueError("processed audio exceeds size limit")
        # Decode the complete output, not just its container metadata.
        run(["ffmpeg", "-nostdin", "-v", "error", "-xerror", "-protocol_whitelist", "file,pipe",
             "-format_whitelist", FORMATS, "-i", str(staged), "-map", "0:a:0", "-f", "null", "-"], 180)
        with staged.open("rb") as handle:
            os.fsync(handle.fileno())
        os.link(staged, destination)  # atomic, no replacement even during a race
    return destination

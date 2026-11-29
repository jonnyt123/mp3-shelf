"""Operator-only immutable asset staging for the private worker."""
import argparse
import json
import os
import tempfile
import uuid
from pathlib import Path

from media_worker import MAX_BYTES, duration_agrees, probe
from service import MAX_JSON, digest


def stage(source: Path, assets: Path, title: str, artist: str, album: str,
          duration: float) -> str:
    if (source.is_symlink() or not source.is_file() or
            not 0 < source.stat().st_size <= MAX_BYTES):
        raise ValueError("invalid source file")
    if (not title.strip() or not artist.strip() or
            any(len(value) > 1024 or "\x00" in value for value in (title, artist, album))):
        raise ValueError("invalid metadata")
    if not duration_agrees(duration, duration):
        raise ValueError("invalid expected duration")
    assets.mkdir(mode=0o700, parents=True, exist_ok=True)
    asset_id = str(uuid.uuid4())
    audio = assets / (asset_id + ".audio")
    manifest = assets / (asset_id + ".json")
    with tempfile.TemporaryDirectory(prefix=".stage-", dir=assets) as temporary:
        staged = Path(temporary) / "source.audio"
        with source.open("rb") as incoming, staged.open("wb") as outgoing:
            remaining = MAX_BYTES
            while chunk := incoming.read(65536):
                remaining -= len(chunk)
                if remaining < 0:
                    raise ValueError("source exceeds size limit")
                outgoing.write(chunk)
            outgoing.flush()
            os.fsync(outgoing.fileno())
        _, measured = probe(staged)
        if not duration_agrees(measured, duration):
            raise ValueError("recording duration mismatch")
        metadata = {"title": title, "artist": artist, "album": album,
                    "duration": duration, "sha256": digest(staged)}
        staged_manifest = Path(temporary) / "manifest.json"
        serialized = json.dumps(metadata, ensure_ascii=True).encode("utf-8")
        if len(serialized) > MAX_JSON:
            raise ValueError("manifest exceeds service limit")
        with staged_manifest.open("wb") as handle:
            handle.write(serialized)
            handle.flush()
            os.fsync(handle.fileno())
        # Only publish manifest after complete audio is in its final location.
        os.link(staged, audio)
        try:
            os.link(staged_manifest, manifest)
        except BaseException:
            audio.unlink(missing_ok=True)
            raise
    return asset_id


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--assets", type=Path, default=Path("assets"))
    parser.add_argument("--title", required=True)
    parser.add_argument("--artist", required=True)
    parser.add_argument("--album", default="")
    parser.add_argument("--duration", type=float, required=True)
    parser.add_argument("--confirm-authorized", action="store_true", required=True,
                        help="Confirm that the recording identity and processing rights were verified.")
    args = parser.parse_args()
    print(stage(args.source, args.assets, args.title, args.artist, args.album, args.duration))


if __name__ == "__main__":
    main()

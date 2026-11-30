"""Operator-only immutable asset staging for the private worker."""
import argparse
import csv
import fcntl
import sqlite3
from contextlib import contextmanager
import json
import os
import tempfile
import uuid
from pathlib import Path

from media_worker import MAX_BYTES, duration_agrees, probe
from service import MAX_JSON, MAX_ASSETS, digest, matching_recording, identifier


@contextmanager
def inventory_lock(assets):
    assets.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (assets / ".inventory.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def existing_asset(assets, metadata, excluding=None):
    count = 0
    duplicate = None
    for manifest in assets.glob("*.json"):
        count += 1
        if count > MAX_ASSETS:
            raise ValueError("approved inventory exceeds limit")
        asset = identifier(manifest.stem)
        if asset == excluding:
            continue
        if manifest.is_symlink() or manifest.stat().st_size > MAX_JSON:
            raise ValueError("invalid inventory manifest")
        approved = json.loads(manifest.read_text("utf-8"))
        if approved["sha256"] == metadata["sha256"]:
            source = assets / (asset + ".audio")
            if (source.is_symlink() or not source.is_file() or
                    digest(source) != approved["sha256"]):
                raise ValueError("existing approved audio is damaged")
            if approved == metadata and duplicate is None:
                duplicate = asset
                continue
            raise ValueError("duplicate or conflicting approved audio; resolve inventory first")
        if matching_recording(metadata, approved) or matching_recording(approved, metadata):
            raise ValueError("another approved asset matches this recording; resolve ambiguity first")
    if duplicate is None and count >= MAX_ASSETS and excluding is None:
        raise ValueError("approved inventory is full")
    return duplicate


def stage(source: Path, assets: Path, title: str, artist: str, album: str,
          duration: float) -> str:
    with inventory_lock(assets):
        return _stage(source, assets, title, artist, album, duration)


def _stage(source: Path, assets: Path, title: str, artist: str, album: str,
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
        existing = existing_asset(assets, metadata)
        if existing:
            return existing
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


def batch_stage(csv_path: Path, assets: Path):
    """Explicit operator-reviewed CSV. Validate the complete list before staging."""
    if csv_path.is_symlink() or not csv_path.is_file() or csv_path.stat().st_size > 256 * 1024:
        raise ValueError("invalid batch CSV")
    with csv_path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != ["path", "title", "artist", "album", "duration"]:
            raise ValueError("CSV columns must be path,title,artist,album,duration")
        rows = []
        for row in reader:
            if len(rows) >= 100 or None in row or any(value is None for value in row.values()):
                raise ValueError("invalid or oversized batch (100 recordings maximum)")
            relative = Path(row["path"])
            if relative.is_absolute() or ".." in relative.parts or not row["path"].strip():
                raise ValueError("use relative audio paths beside the CSV")
            source = csv_path.parent / relative
            if not source.resolve().is_relative_to(csv_path.parent.resolve()):
                raise ValueError("audio path escapes CSV directory")
            rows.append((source, row["title"], row["artist"], row["album"], float(row["duration"])))
    results = []
    for index, row in enumerate(rows, 1):
        try:
            results.append((index, stage(row[0], assets, *row[1:]), None))
        except Exception:
            results.append((index, None, "Rejected: check metadata, source or duplicate conflict"))
    return results


def edit_metadata(assets: Path, data: Path, asset_id: str, title: str,
                  artist: str, album: str, duration: float):
    """Offline edit only: never rewrite identity underneath queued/cached jobs."""
    asset_id = identifier(asset_id)
    data.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (data / "worker.lock").open("a") as worker_lock:
        fcntl.flock(worker_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with inventory_lock(assets):
            database = data / "jobs.sqlite3"
            if database.exists():
                conn = sqlite3.connect(database.as_uri() + "?mode=ro", uri=True)
                try:
                    if conn.execute("SELECT 1 FROM jobs WHERE asset=? LIMIT 1", (asset_id,)).fetchone():
                        raise ValueError("delete the asset's finished jobs before editing")
                finally:
                    conn.close()
            manifest = assets / (asset_id + ".json")
            source = assets / (asset_id + ".audio")
            if manifest.is_symlink() or source.is_symlink() or manifest.stat().st_size > MAX_JSON:
                raise ValueError("invalid approved asset")
            previous = json.loads(manifest.read_text("utf-8"))
            if not 0 < source.stat().st_size <= MAX_BYTES or digest(source) != previous["sha256"]:
                raise ValueError("approved audio changed")
            if (not title.strip() or not artist.strip() or
                    any(len(v) > 1024 or "\x00" in v for v in (title, artist, album))):
                raise ValueError("invalid metadata")
            _, measured = probe(source)
            if not duration_agrees(measured, duration):
                raise ValueError("recording duration mismatch")
            metadata = {"title": title, "artist": artist, "album": album,
                        "duration": duration, "sha256": previous["sha256"]}
            if existing_asset(assets, metadata, excluding=asset_id):
                raise ValueError("duplicate approved asset")
            encoded = json.dumps(metadata, ensure_ascii=True).encode("utf-8")
            if len(encoded) > MAX_JSON:
                raise ValueError("manifest exceeds service limit")
            with tempfile.TemporaryDirectory(prefix=".edit-", dir=assets) as directory:
                staged = Path(directory) / "manifest.json"
                with staged.open("wb") as stream:
                    stream.write(encoded)
                    stream.flush()
                    os.fsync(stream.fileno())
                os.replace(staged, manifest)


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

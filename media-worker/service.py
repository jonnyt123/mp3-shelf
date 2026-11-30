"""Single-tenant private media worker. Bind to loopback; terminate TLS separately."""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import re
import shutil
import signal
import sqlite3
import threading
import time
import uuid
import unicodedata
from contextlib import contextmanager
from functools import lru_cache
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

from media_worker import MAX_BYTES, Recording, duration_agrees, probe, process
from download_auth import permits
from manifest_cache import ManifestCache
from worker_policy import MAX_ACTIVE, MAX_STORED, expired_ids, has_capacity, migrate, may_claim, next_queued

MAX_JOBS = MAX_STORED
OUTPUT_QUOTA = 2 * 1024 * 1024 * 1024
RESERVATION = 2 * MAX_BYTES
MAX_JSON = 8192
MAX_ASSETS = 4096
FORMATS = {"aac": ".m4a", "opus": ".opus", "mp3": ".mp3"}
REPAIRABLE_CACHE = "Cached audio is missing, invalid or lacks a verified digest; retry the job."


class RequestError(Exception):
    def __init__(self, status: int, message: str):
        self.status, self.message = status, message


def identifier(value):
    if not isinstance(value, str):
        raise RequestError(400, "invalid ID")
    try:
        if str(uuid.UUID(value)) == value:
            return value
    except ValueError:
        pass
    raise RequestError(400, "invalid ID")


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def _normalize_recording_key(value):
    # Preserve punctuation/version qualifiers rather than fuzzy-match editions.
    return " ".join(unicodedata.normalize("NFKC", value).casefold().split())


@lru_cache(maxsize=4096)
def _cached_recording_key(value):
    return _normalize_recording_key(value)


def recording_key(value):
    # Cache only bounded strings; inventory validation and ambiguity checks
    # still run for every request, including newly staged or edited assets.
    if isinstance(value, str) and len(value) <= 1024:
        return _cached_recording_key(value)
    return _normalize_recording_key(value)


def matching_recording(request, approved):
    return (recording_key(request["title"]) == recording_key(approved["title"])
            and recording_key(request["artist"]) == recording_key(approved["artist"])
            and (not request["album"].strip()
                 or recording_key(request["album"]) == recording_key(approved["album"]))
            and duration_agrees(approved["duration"], request["duration"]))


class Jobs:
    def __init__(self, root: Path, assets: Path, workers: int = 1):
        if workers not in (1, 2):
            raise ValueError("worker concurrency must be 1 or 2")
        self.workers = workers
        self.root = root.resolve()
        self.assets = assets.resolve()
        self.manifest_cache = ManifestCache(MAX_ASSETS)
        self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.outputs = self.root / "outputs"
        self.outputs.mkdir(mode=0o700, exist_ok=True)
        with self.db() as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS jobs (
                id TEXT PRIMARY KEY, cache_key TEXT UNIQUE NOT NULL,
                asset TEXT NOT NULL, metadata TEXT NOT NULL, hash TEXT NOT NULL,
                output TEXT NOT NULL, state TEXT NOT NULL, suffix TEXT,
                error TEXT, created REAL NOT NULL)""")
            migrate(conn, time.time())

    @contextmanager
    def db(self):
        conn = sqlite3.connect(self.root / "jobs.sqlite3", timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            with conn:
                yield conn
        finally:
            conn.close()

    def asset(self, asset_id):
        asset_id = identifier(asset_id)
        manifest = self.assets / (asset_id + ".json")
        source = self.assets / (asset_id + ".audio")
        try:
            if (manifest.is_symlink() or source.is_symlink() or not manifest.is_file()
                    or not source.is_file() or manifest.stat().st_size > MAX_JSON
                    or not 0 < source.stat().st_size <= MAX_BYTES):
                raise RequestError(404, "approved asset not found")
            # The manifest can change after stat; bound the actual read too.
            raw = self.manifest_cache.read(manifest, MAX_JSON)
            metadata = json.loads(raw.decode("utf-8"))
            if set(metadata) != {"title", "artist", "album", "duration", "sha256"}:
                raise ValueError()
            for field in ("title", "artist", "album"):
                value = metadata[field]
                if not isinstance(value, str) or len(value) > 1024 or "\x00" in value:
                    raise ValueError()
            if not metadata["title"].strip() or not metadata["artist"].strip():
                raise ValueError()
            duration = metadata["duration"]
            if type(duration) not in (int, float) or not duration_agrees(duration, duration):
                raise ValueError()
            if not isinstance(metadata["sha256"], str) or not re.fullmatch("[0-9a-f]{64}", metadata["sha256"]):
                raise ValueError()
        except OSError:
            raise RequestError(503, "approved asset temporarily inaccessible") from None
        except (ValueError, TypeError, KeyError, UnicodeError, OverflowError):
            raise RequestError(422, "invalid approved asset manifest") from None
        return source, metadata

    def match_and_submit(self, request, output):
        if not isinstance(request, dict) or set(request) != {"title", "artist", "album", "duration"}:
            raise RequestError(400, "invalid recording request")
        for field in ("title", "artist", "album"):
            value = request[field]
            if not isinstance(value, str) or len(value) > 1024 or "\x00" in value:
                raise RequestError(400, "invalid recording request")
        try:
            valid_duration = type(request["duration"]) in (int, float) and duration_agrees(
                request["duration"], request["duration"])
        except OverflowError:
            valid_duration = False
        if not request["title"].strip() or not request["artist"].strip() or not valid_duration:
            raise RequestError(400, "invalid recording request")
        if output not in ("original", "mp3"):
            raise RequestError(400, "unsupported output")
        matches = []
        count = 0
        for manifest in self.assets.glob("*.json"):
            count += 1
            if count > MAX_ASSETS:
                raise RequestError(503, "approved inventory exceeds safe search limit")
            try:
                asset_id = identifier(manifest.stem)
                _, approved = self.asset(asset_id)
            except RequestError:
                # An incomplete inventory cannot prove unique identity.
                raise RequestError(503, "approved inventory needs operator review") from None
            if matching_recording(request, approved):
                matches.append((asset_id, approved))
                if len(matches) > 1:
                    raise RequestError(409, "multiple approved recordings match")
        if not matches:
            raise RequestError(404, "no approved recording matches")
        asset_id, matched_metadata = matches[0]
        # The selected recording must be read fresh before job admission.
        self.manifest_cache.invalidate(self.assets / (asset_id + ".json"))
        return self.submit(asset_id, output, expected_metadata=matched_metadata)

    def submit(self, asset_id, output, *, expected_metadata=None):
        if output not in ("original", "mp3"):
            raise RequestError(400, "unsupported output")
        _, metadata = self.asset(asset_id)
        # Do not admit a different recording if the operator changed the
        # approved manifest between inventory matching and job submission.
        if expected_metadata is not None and metadata != expected_metadata:
            raise RequestError(409, "approved recording changed; repeat matching")
        serialized = json.dumps(metadata, sort_keys=True, ensure_ascii=True)
        key = hashlib.sha256((asset_id + ":" + output + ":" + serialized).encode()).hexdigest()
        self.evict_expired()
        with self.db() as conn:
            conn.execute("BEGIN IMMEDIATE")
            now = time.time()
            existing = conn.execute("SELECT * FROM jobs WHERE cache_key=?", (key,)).fetchone()
            repair = existing and existing["state"] == "failed" and existing["error"] == REPAIRABLE_CACHE
            if existing and not repair:
                conn.execute("UPDATE jobs SET last_access=? WHERE id=?", (now, existing["id"]))
                return self.public(existing)
            if repair:
                # New identity prevents stale daemon tickets from accepting
                # a newly generated artifact under their old expected hash.
                conn.execute("DELETE FROM jobs WHERE id=?", (existing["id"],))
            if not has_capacity(conn, maximum=MAX_JOBS, active=MAX_ACTIVE):
                raise RequestError(429, "job capacity reached; wait or delete finished jobs")
            job_id = str(uuid.uuid4())
            conn.execute("""INSERT INTO jobs
                (id,cache_key,asset,metadata,hash,output,state,suffix,error,created,last_access)
                VALUES (?,?,?,?,?,?,?,NULL,NULL,?,?)""",
                (job_id, key, asset_id, serialized, metadata["sha256"], output, "queued", now, now))
        if repair:
            for suffix in FORMATS.values():
                (self.outputs / (existing["id"] + suffix)).unlink(missing_ok=True)
        return self.status(job_id)

    @staticmethod
    def public(row):
        metadata = json.loads(row["metadata"])
        metadata.pop("sha256")
        return {"id": row["id"], "state": row["state"], "recording": metadata,
                "output": row["output"], "extension": row["suffix"], "error": row["error"],
                "artifact_sha256": row["artifact_sha256"] if row["state"] == "ready" else None}

    def row(self, job_id):
        with self.db() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM jobs WHERE id=?", (identifier(job_id),)).fetchone()
            if row:
                conn.execute("UPDATE jobs SET last_access=? WHERE id=?", (time.time(), row["id"]))
        if not row:
            raise RequestError(404, "job not found")
        return row

    def status(self, job_id):
        return self.public(self.row(job_id))

    def valid_artifact(self, row):
        if row["suffix"] not in FORMATS.values():
            return False
        path = self.outputs / (row["id"] + row["suffix"])
        try:
            return bool(re.fullmatch("[0-9a-f]{64}", row["artifact_sha256"] or "")
                        and not path.is_symlink() and path.is_file()
                        and 0 < path.stat().st_size <= MAX_BYTES
                        and digest(path) == row["artifact_sha256"])
        except OSError:
            return False

    def artifact(self, job_id):
        row = self.row(job_id)
        if row["state"] != "ready":
            raise RequestError(409, "audio not ready")
        if not self.valid_artifact(row):
            with self.db() as conn:
                conn.execute("UPDATE jobs SET state='failed', error=?, last_access=? WHERE id=? AND state='ready'",
                             (REPAIRABLE_CACHE, time.time(), job_id))
            raise RequestError(409, "cached audio needs regeneration")
        return self.outputs / (row["id"] + row["suffix"])

    def delete(self, job_id):
        with self.db() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM jobs WHERE id=?", (identifier(job_id),)).fetchone()
            if not row:
                raise RequestError(404, "job not found")
            if row["state"] in ("queued", "running"):
                raise RequestError(409, "job still active")
            for suffix in FORMATS.values():
                (self.outputs / (job_id + suffix)).unlink(missing_ok=True)
            conn.execute("DELETE FROM jobs WHERE id=?", (job_id,))

    def change_job(self, job_id, action):
        with self.db() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute("SELECT * FROM jobs WHERE id=?", (identifier(job_id),)).fetchone()
            if not row:
                raise RequestError(404, "job not found")
            if action == "cancel" and row["state"] == "queued":
                conn.execute("UPDATE jobs SET state='failed', error=?, last_access=? WHERE id=?",
                             ("Cancelled by operator", time.time(), job_id))
            elif action == "retry" and row["state"] == "failed":
                if conn.execute("SELECT count(*) FROM jobs WHERE state IN ('queued','running')").fetchone()[0] >= MAX_ACTIVE:
                    raise RequestError(429, "active job capacity reached")
                # Same manifest and asset hash will be checked again by worker.
                for suffix in FORMATS.values():
                    (self.outputs / (job_id + suffix)).unlink(missing_ok=True)
                replacement_id = str(uuid.uuid4()) if row["error"] == REPAIRABLE_CACHE else job_id
                conn.execute("UPDATE jobs SET id=?, state='queued', error=NULL, suffix=NULL, artifact_sha256=NULL, last_access=? WHERE id=?",
                             (replacement_id, time.time(), job_id))
                job_id = replacement_id
            else:
                raise RequestError(409, "job state does not permit this operation")
        return self.status(job_id)

    def evict_expired(self):
        with self.db() as conn:
            conn.execute("BEGIN IMMEDIATE")
            ids = expired_ids(conn, time.time())
            conn.executemany("DELETE FROM jobs WHERE id=?", ((job_id,) for job_id in ids))
        # Delete files only after the durable DB transaction. Recovery sweeps
        # any orphan output left by a crash between these two operations.
        for job_id in ids:
            for suffix in FORMATS.values():
                (self.outputs / (job_id + suffix)).unlink(missing_ok=True)

    def recover(self):
        # Called under exclusive process lock before any worker starts.
        # TemporaryDirectory cannot clean up after a forced process kill.
        for abandoned in self.outputs.glob(".media-*"):
            if abandoned.is_symlink():
                abandoned.unlink()
            elif abandoned.is_dir():
                shutil.rmtree(abandoned)
        with self.db() as conn:
            conn.execute("BEGIN IMMEDIATE")
            for row in conn.execute("SELECT id FROM jobs WHERE state='running'"):
                for suffix in FORMATS.values():
                    (self.outputs / (row["id"] + suffix)).unlink(missing_ok=True)
            conn.execute("UPDATE jobs SET state='queued', suffix=NULL WHERE state='running'")
            for row in conn.execute("SELECT id, suffix, artifact_sha256 FROM jobs WHERE state='ready'").fetchall():
                # An unreadable artifact is a per-job failure, not a reason
                # to prevent the entire private worker from starting.
                if not self.valid_artifact(row):
                    conn.execute("UPDATE jobs SET state='failed', error=? WHERE id=?",
                                 (REPAIRABLE_CACHE, row["id"]))

        with self.db() as conn:
            known = {row[0] for row in conn.execute("SELECT id FROM jobs")}
        for path in self.outputs.iterdir():
            if path.suffix not in FORMATS.values():
                continue
            try:
                job_id = identifier(path.stem)
            except RequestError:
                continue
            if job_id not in known and (path.is_file() or path.is_symlink()):
                path.unlink(missing_ok=True)
        self.evict_expired()

    def work_once(self):
        # Serialize reservations with claiming, so two threads cannot both
        # admit work based on the same available quota.
        with self.db() as conn:
            conn.execute("BEGIN IMMEDIATE")
            row = next_queued(conn)
            if not row:
                return False
            stored_bytes = 0
            for path in self.outputs.iterdir():
                if path.suffix in FORMATS.values():
                    try:
                        stored_bytes += path.lstat().st_size
                    except FileNotFoundError:
                        pass
            if not may_claim(conn, workers=self.workers, stored_bytes=stored_bytes,
                             free_bytes=shutil.disk_usage(self.root).free,
                             quota=OUTPUT_QUOTA, reservation=RESERVATION):
                return False
            conn.execute("UPDATE jobs SET state='running' WHERE id=?", (row["id"],))
        try:
            source, metadata = self.asset(row["asset"])
            if json.loads(row["metadata"]) != metadata or digest(source) != row["hash"]:
                raise ValueError("approved asset changed")
            codec, _ = probe(source)
            suffix = ".mp3" if row["output"] == "mp3" else FORMATS.get(codec)
            if not suffix:
                raise ValueError("unsupported original format")
            path = self.outputs / (row["id"] + suffix)
            recording = Recording(**{k: v for k, v in metadata.items() if k != "sha256"})
            process(source, path, recording, row["output"])
            if digest(source) != row["hash"]:
                path.unlink(missing_ok=True)
                raise ValueError("approved asset changed")
            artifact_hash = digest(path)
            with self.db() as conn:
                conn.execute("UPDATE jobs SET state='ready', suffix=?, artifact_sha256=?, last_access=? WHERE id=?",
                             (suffix, artifact_hash, time.time(), row["id"]))
        except Exception:
            # No input paths, tokens, or subprocess output in client errors.
            for suffix in FORMATS.values():
                (self.outputs / (row["id"] + suffix)).unlink(missing_ok=True)
            with self.db() as conn:
                conn.execute("UPDATE jobs SET state='failed', error=?, last_access=? WHERE id=?",
                             ("Audio validation or processing failed; check the approved asset.", time.time(), row["id"]))
        return True


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def setup(self):
        super().setup()
        self.connection.settimeout(15)

    def log_message(self, *_):
        pass

    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def route(self):
        header = self.headers.get("Authorization", "")
        if not (hmac.compare_digest(header.encode(), ("Bearer " + self.server.token).encode())
                or permits(header, self.server.token, self.command, self.path)):
            raise RequestError(401, "authentication required")
        if self.path == "/v1/health" and self.command == "GET":
            thread = getattr(self.server, "worker_thread", None)
            threads = getattr(self.server, "worker_threads", [])
            if (thread is not None and not thread.is_alive()) or any(not t.is_alive() for t in threads):
                raise RequestError(503, "processing worker stopped")
            with self.server.jobs.db() as conn:
                conn.execute("SELECT 1").fetchone()
            if shutil.disk_usage(self.server.jobs.root).free < 2 * MAX_BYTES:
                raise RequestError(503, "insufficient worker storage")
            self.reply(200, {"status": "ready", "api": 1})
            return
        if self.path in ("/v1/jobs", "/v1/match") and self.command == "POST":
            if self.headers.get("Transfer-Encoding") or self.headers.get_content_type() != "application/json":
                raise RequestError(400, "expected bounded JSON request")
            try:
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size <= MAX_JSON:
                    raise ValueError()
                body = json.loads(self.rfile.read(size))
                fields = {"asset_id", "output"} if self.path == "/v1/jobs" else {"recording", "output"}
                if not isinstance(body, dict) or set(body) != fields:
                    raise ValueError()
            except (ValueError, UnicodeError):
                raise RequestError(400, "invalid job request") from None
            result = (self.server.jobs.submit(body["asset_id"], body["output"]) if self.path == "/v1/jobs"
                      else self.server.jobs.match_and_submit(body["recording"], body["output"]))
            self.reply(202, result)
            return
        control = re.fullmatch(r"/v1/jobs/([0-9a-f-]{36})/(cancel|retry)", self.path)
        if control and self.command == "POST":
            self.reply(200, self.server.jobs.change_job(*control.groups()))
            return
        match = re.fullmatch(r"/v1/jobs/([0-9a-f-]{36})(/audio)?", self.path)
        if not match:
            raise RequestError(404, "not found")
        job_id, audio = match.groups()
        if self.command == "GET" and not audio:
            self.reply(200, self.server.jobs.status(job_id))
        elif self.command == "DELETE" and not audio:
            self.server.jobs.delete(job_id)
            self.reply(200, {"deleted": True})
        elif self.command == "GET" and audio:
            path = self.server.jobs.artifact(job_id)
            with path.open("rb") as stream:
                self.send_response(200)
                self.send_header("Content-Type", {".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".opus": "audio/ogg"}[path.suffix])
                self.send_header("Content-Length", str(os.fstat(stream.fileno()).st_size))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                while chunk := stream.read(65536):
                    self.wfile.write(chunk)
        else:
            raise RequestError(405, "method not allowed")

    def dispatch(self):
        try:
            self.route()
        except RequestError as error:
            self.reply(error.status, {"error": error.message})
        except (BrokenPipeError, ConnectionError, TimeoutError):
            pass

    do_GET = do_POST = do_DELETE = dispatch


def serve():
    import fcntl
    token = os.environ["SHELF_WORKER_TOKEN"]
    if len(token) < 32 or not token.isascii() or any(c.isspace() for c in token):
        raise RuntimeError("configure a strong worker token")
    jobs = Jobs(Path(os.environ.get("SHELF_WORKER_DATA", "./data")),
                Path(os.environ.get("SHELF_WORKER_ASSETS", "./assets")),
                workers=int(os.environ.get("SHELF_WORKER_CONCURRENCY", "2")))
    with (jobs.root / "worker.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        jobs.recover()
        stop = threading.Event()

        def worker(maintainer):
            next_cleanup = 0.0
            while not stop.is_set():
                if maintainer and time.monotonic() >= next_cleanup:
                    jobs.evict_expired()
                    next_cleanup = time.monotonic() + 60
                if not jobs.work_once():
                    stop.wait(1)

        # Bind successfully before starting any processing threads.
        server = HTTPServer((os.environ.get("SHELF_WORKER_BIND", "127.0.0.1"),
                             int(os.environ.get("SHELF_WORKER_PORT", "8765"))), Handler)
        server.timeout = 0.5
        threads = [threading.Thread(target=worker, args=(i == 0,)) for i in range(jobs.workers)]
        server.token, server.jobs, server.worker_threads = token, jobs, threads
        def request_stop(*_):
            stop.set()
        signal.signal(signal.SIGTERM, request_stop)
        signal.signal(signal.SIGINT, request_stop)
        for thread in threads:
            thread.start()
        try:
            while not stop.is_set():
                if any(not thread.is_alive() for thread in threads):
                    # A dead processing thread must not leave a permanently
                    # unhealthy HTTP process registered as a running worker.
                    raise RuntimeError("Private processing worker stopped unexpectedly")
                server.handle_request()
        finally:
            stop.set()
            server.server_close()
            for thread in threads:
                thread.join()


if __name__ == "__main__":
    serve()

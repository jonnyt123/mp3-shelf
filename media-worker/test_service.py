import json
import subprocess
import tempfile
import threading
import unittest
import uuid
from http.server import HTTPServer
from pathlib import Path
from types import SimpleNamespace
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from unittest.mock import patch

from media_worker import probe
from mutagen.mp4 import MP4
from service import OUTPUT_QUOTA, Handler, Jobs, digest


class ServiceTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name).resolve()
        # Run admission and quota cases against predictable available capacity.
        disk_usage = patch("service.shutil.disk_usage",
                           return_value=SimpleNamespace(free=OUTPUT_QUOTA))
        disk_usage.start()
        self.addCleanup(disk_usage.stop)
        self.assets = self.root / "assets"
        self.assets.mkdir()
        self.jobs = Jobs(self.root / "data", self.assets)
        self.asset_id = str(uuid.uuid4())
        self.source = self.assets / (self.asset_id + ".audio")
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i",
                        "sine=frequency=440:duration=3", "-c:a", "aac", "-f", "ipod",
                        str(self.source)], check=True)
        self.metadata = {"title": "Fixture", "artist": "Test Artist", "album": "Test Album",
                         "duration": 3.0, "sha256": digest(self.source)}
        (self.assets / (self.asset_id + ".json")).write_text(json.dumps(self.metadata))
        self.server = HTTPServer(("127.0.0.1", 0), Handler)
        self.server.jobs, self.server.token = self.jobs, "a" * 40
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.close_server)
        self.base = "http://127.0.0.1:" + str(self.server.server_port)

    def close_server(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def call(self, path, method="GET", body=None, authenticated=True):
        headers = {"Authorization": "Bearer " + self.server.token} if authenticated else {}
        data = None
        if body is not None:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        request = Request(self.base + path, data=data, headers=headers, method=method)
        try:
            with urlopen(request, timeout=5) as response:
                return response.status, response.read(), response.headers
        except HTTPError as error:
            with error:
                return error.code, error.read(), error.headers

    def submit(self, output="original"):
        status, body, _ = self.call("/v1/jobs", "POST", {"asset_id": self.asset_id, "output": output})
        self.assertEqual(status, 202)
        return json.loads(body)

    def test_authenticated_lifecycle_cache_and_download(self):
        self.assertEqual(self.call("/v1/jobs", "POST", {}, False)[0], 401)
        self.assertEqual(self.call("/v1/jobs", "POST", {"url": "https://example.invalid/audio"})[0], 400)
        job = self.submit()
        path = "/v1/jobs/" + job["id"]
        self.assertEqual(self.submit()["id"], job["id"])
        self.assertEqual(self.call(path + "/audio")[0], 409)
        self.assertEqual(self.call(path, "DELETE")[0], 409)
        self.assertTrue(self.jobs.work_once())
        self.assertFalse(self.jobs.work_once())
        status, body, _ = self.call(path)
        self.assertEqual(status, 200)
        ready = json.loads(body)
        self.assertEqual(ready["state"], "ready")
        self.assertEqual(ready["extension"], ".m4a")
        self.assertNotIn("sha256", ready["recording"])
        self.assertEqual(ready["artifact_sha256"], digest(self.jobs.artifact(job["id"])))
        self.assertEqual(self.call(path + "/audio", authenticated=False)[0], 401)
        status, audio, headers = self.call(path + "/audio")
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "audio/mp4")
        self.assertEqual(int(headers["Content-Length"]), len(audio))
        downloaded = self.root / "downloaded.m4a"
        downloaded.write_bytes(audio)
        self.assertEqual(probe(downloaded)[0], "aac")
        self.assertEqual(MP4(downloaded)["\xa9nam"], ["Fixture"])
        restarted = Jobs(self.root / "data", self.assets)
        restarted.recover()
        self.assertEqual(restarted.submit(self.asset_id, "original")["id"], job["id"])
        self.assertEqual(restarted.artifact(job["id"]).read_bytes(), audio)
        self.assertEqual(self.call(path, "DELETE")[0], 200)
        self.assertEqual(self.call(path)[0], 404)
        self.assertFalse(list(self.jobs.outputs.iterdir()))

    def test_recover_interrupted_and_reject_modified_source(self):
        job = self.submit("mp3")
        with self.jobs.db() as conn:
            conn.execute("UPDATE jobs SET state='running' WHERE id=?", (job["id"],))
        partial = self.jobs.outputs / (job["id"] + ".mp3")
        partial.write_bytes(b"interrupted")
        abandoned = self.jobs.outputs / ".media-abandoned"
        abandoned.mkdir()
        (abandoned / "audio.mp3").write_bytes(b"partial")
        restarted = Jobs(self.root / "data", self.assets)
        restarted.recover()
        self.assertFalse(abandoned.exists())
        self.assertFalse(partial.exists())
        self.assertEqual(restarted.status(job["id"])["state"], "queued")
        self.assertTrue(restarted.work_once())
        self.assertEqual(probe(restarted.artifact(job["id"]))[0], "mp3")
        other = self.submit()
        with self.source.open("ab") as source:
            source.write(b"modified")
        self.assertTrue(restarted.work_once())
        self.assertEqual(restarted.status(other["id"])["state"], "failed")
        self.assertEqual(self.call("/v1/jobs/" + other["id"] + "/audio")[0], 409)

    def test_missing_cache_is_not_reported_ready_after_restart(self):
        job = self.submit()
        self.assertTrue(self.jobs.work_once())
        self.jobs.artifact(job["id"]).unlink()
        restarted = Jobs(self.root / "data", self.assets)
        restarted.recover()
        self.assertEqual(restarted.status(job["id"])["state"], "failed")
        self.assertEqual(self.call("/v1/jobs/" + job["id"] + "/audio")[0], 409)

    def test_artifact_digest_recovery(self):
        job = self.submit()
        self.assertTrue(self.jobs.work_once())
        path = self.jobs.artifact(job["id"])
        with path.open("ab") as stream:
            stream.write(b"corrupt cache")
        restarted = Jobs(self.root / "data", self.assets)
        restarted.recover()
        self.assertEqual(restarted.status(job["id"])["state"], "failed")
        self.assertIsNone(restarted.status(job["id"])["artifact_sha256"])
        replacement = restarted.change_job(job["id"], "retry")
        self.assertNotEqual(replacement["id"], job["id"])
        self.assertTrue(restarted.work_once())
        self.assertEqual(restarted.status(replacement["id"])["artifact_sha256"], digest(restarted.artifact(replacement["id"])))
        with restarted.db() as conn:
            conn.execute("UPDATE jobs SET artifact_sha256=NULL WHERE id=?", (replacement["id"],))
        restarted.recover()
        self.assertEqual(restarted.status(replacement["id"])["state"], "failed")

    def test_damaged_cache_resubmission_creates_new_identity(self):
        job = self.submit()
        self.assertTrue(self.jobs.work_once())
        path = self.jobs.artifact(job["id"])
        with path.open("ab") as stream:
            stream.write(b"corrupt")
        self.assertEqual(self.call("/v1/jobs/" + job["id"] + "/audio")[0], 409)
        self.assertEqual(self.jobs.status(job["id"])["state"], "failed")
        replacement = self.submit()
        self.assertNotEqual(replacement["id"], job["id"])
        self.assertEqual(self.call("/v1/jobs/" + job["id"])[0], 404)
        self.assertFalse(path.exists())
        self.assertTrue(self.jobs.work_once())
        self.assertEqual(self.jobs.status(replacement["id"])["artifact_sha256"],
                         digest(self.jobs.artifact(replacement["id"])))

    def test_private_readiness(self):
        self.assertEqual(self.call("/v1/health", authenticated=False)[0], 401)
        status, body, _ = self.call("/v1/health")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body), {"status": "ready", "api": 1})
        self.server.worker_thread = threading.Thread()
        self.assertEqual(self.call("/v1/health")[0], 503)

    def test_approved_recording_discovery(self):
        recording = {k: v for k, v in self.metadata.items() if k != "sha256"}
        body = {"recording": recording, "output": "mp3"}
        self.assertEqual(self.call("/v1/match", "POST", body, False)[0], 401)
        status, result, _ = self.call("/v1/match", "POST", body)
        self.assertEqual(status, 202)
        self.assertEqual(json.loads(result)["id"], self.submit("mp3")["id"])
        for field, value in [("artist", "Wrong artist"), ("title", "Fixture remix"),
                             ("album", "Wrong edition"), ("duration", 5.1)]:
            changed = {"recording": dict(recording, **{field: value}), "output": "mp3"}
            self.assertEqual(self.call("/v1/match", "POST", changed)[0], 404)
        duplicate = str(uuid.uuid4())
        (self.assets / (duplicate + ".audio")).write_bytes(self.source.read_bytes())
        (self.assets / (duplicate + ".json")).write_text(json.dumps(self.metadata))
        self.assertEqual(self.call("/v1/match", "POST", body)[0], 409)
        (self.assets / (duplicate + ".json")).unlink()
        (self.assets / (str(uuid.uuid4()) + ".json")).write_text("{}")
        self.assertEqual(self.call("/v1/match", "POST", body)[0], 503)

    def test_recording_normalization_cache_preserves_identity(self):
        from service import recording_key, _cached_recording_key, matching_recording
        _cached_recording_key.cache_clear()
        self.addCleanup(_cached_recording_key.cache_clear)
        self.assertEqual(recording_key(" Ｆixture  "), "fixture")
        self.assertEqual(recording_key(" Ｆixture  "), "fixture")
        self.assertEqual(_cached_recording_key.cache_info().hits, 1)
        self.assertNotEqual(recording_key("Fixture (Live)"), recording_key("Fixture"))
        before = _cached_recording_key.cache_info()
        recording_key("a" * 1025)
        self.assertEqual(_cached_recording_key.cache_info(), before)
        for index in range(4200):
            recording_key(str(index))
        self.assertLessEqual(_cached_recording_key.cache_info().currsize, 4096)
        self.assertTrue(matching_recording(self.metadata, self.metadata))
        self.assertFalse(matching_recording(dict(self.metadata, title="Fixture (Live)"), self.metadata))

    def test_inventory_read_failure_returns_retryable_response(self):
        manifest = self.assets / (self.asset_id + ".json")
        original_open = Path.open

        def unavailable(path, *args, **kwargs):
            if path == manifest:
                raise PermissionError("fixture")
            return original_open(path, *args, **kwargs)

        recording = {k: v for k, v in self.metadata.items() if k != "sha256"}
        with patch.object(Path, "open", unavailable):
            self.assertEqual(self.call("/v1/match", "POST",
                                      {"recording": recording, "output": "mp3"})[0], 503)
            self.assertEqual(self.call("/v1/jobs", "POST",
                                      {"asset_id": self.asset_id, "output": "mp3"})[0], 503)
        with self.jobs.db() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM jobs").fetchone()[0], 0)
        self.assertEqual(self.call("/v1/match", "POST",
                                  {"recording": recording, "output": "mp3"})[0], 202)

    def test_manifest_growth_after_stat_is_rejected(self):
        from io import BytesIO
        from service import MAX_JSON
        manifest = self.assets / (self.asset_id + ".json")
        original_open = Path.open
        reads = []

        class GrowingManifest(BytesIO):
            def read(self, size=-1):
                reads.append(size)
                return super().read(size)

        def grown(path, *args, **kwargs):
            if path == manifest:
                return GrowingManifest(b"x" * (MAX_JSON + 100))
            return original_open(path, *args, **kwargs)

        with patch.object(Path, "open", grown):
            self.assertEqual(self.call("/v1/jobs", "POST",
                                      {"asset_id": self.asset_id, "output": "mp3"})[0], 422)
        self.assertEqual(reads, [MAX_JSON + 1])
        with self.jobs.db() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM jobs").fetchone()[0], 0)

    def test_match_rejects_manifest_changed_before_admission(self):
        recording = {k: v for k, v in self.metadata.items() if k != "sha256"}
        original_asset = self.jobs.asset
        calls = 0

        def changing_asset(asset_id):
            nonlocal calls
            calls += 1
            if calls == 2:
                manifest = self.assets / (self.asset_id + ".json")
                manifest.write_text(json.dumps(dict(self.metadata, title="Different recording")))
            return original_asset(asset_id)

        with patch.object(self.jobs, "asset", side_effect=changing_asset):
            self.assertEqual(self.call("/v1/match", "POST",
                                      {"recording": recording, "output": "mp3"})[0], 409)
        with self.jobs.db() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM jobs").fetchone()[0], 0)
        (self.assets / (self.asset_id + ".json")).write_text(json.dumps(self.metadata))
        self.assertEqual(self.call("/v1/match", "POST",
                                  {"recording": recording, "output": "mp3"})[0], 202)

    def test_recovery_isolates_unreadable_artifact(self):
        first, second = self.submit(), self.submit("mp3")
        self.assertTrue(self.jobs.work_once())
        self.assertTrue(self.jobs.work_once())
        first_path = self.jobs.artifact(first["id"])
        second_path = self.jobs.artifact(second["id"])
        expected = second_path.read_bytes()

        def flaky_digest(path):
            if path == first_path:
                raise PermissionError("fixture")
            return digest(path)

        restarted = Jobs(self.root / "data", self.assets)
        with patch("service.digest", side_effect=flaky_digest):
            restarted.recover()
        self.assertEqual(restarted.status(first["id"])["state"], "failed")
        self.assertEqual(restarted.status(second["id"])["state"], "ready")
        self.assertEqual(restarted.artifact(second["id"]).read_bytes(), expected)
        self.assertTrue(first_path.exists())

    def test_idle_cache_expiration_and_active_job_protection(self):
        from worker_policy import CACHE_IDLE_SECONDS
        import time
        ready = self.submit()
        self.assertTrue(self.jobs.work_once())
        path = self.jobs.artifact(ready["id"])
        queued = self.submit("mp3")
        old = time.time() - CACHE_IDLE_SECONDS - 60
        with self.jobs.db() as conn:
            conn.execute("UPDATE jobs SET last_access=?", (old,))
        self.jobs.evict_expired()
        self.assertFalse(path.exists())
        self.assertEqual(self.call("/v1/jobs/" + ready["id"])[0], 404)
        self.assertEqual(self.jobs.status(queued["id"])["state"], "queued")
        self.assertNotEqual(self.submit()["id"], ready["id"])

    def test_parallel_jobs_and_quota(self):
        from concurrent.futures import ThreadPoolExecutor
        jobs = Jobs(self.root / "data", self.assets, workers=2)
        first, second = self.submit(), self.submit("mp3")
        with patch("service.OUTPUT_QUOTA", 1):
            self.assertFalse(jobs.work_once())
        self.assertEqual(jobs.status(first["id"])["state"], "queued")
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(lambda _: jobs.work_once(), range(2)))
        self.assertEqual(results, [True, True])
        self.assertEqual(jobs.status(first["id"])["state"], "ready")
        self.assertEqual(jobs.status(second["id"])["state"], "ready")
        self.assertEqual(probe(jobs.artifact(first["id"]))[0], "aac")
        self.assertEqual(probe(jobs.artifact(second["id"]))[0], "mp3")

    def test_scoped_download_credential(self):
        import time
        from download_auth import issue, LIFETIME
        job = self.submit()
        self.assertTrue(self.jobs.work_once())
        path = "/v1/jobs/" + job["id"]
        header = issue(self.server.token, job["id"], int(time.time()) + LIFETIME)
        request = Request(self.base + path + "/audio", headers={"Authorization": header})
        with urlopen(request, timeout=5) as response:
            self.assertEqual(response.read(), self.jobs.artifact(job["id"]).read_bytes())
        for forbidden in (path, "/v1/health", "/v1/jobs/" + str(uuid.uuid4()) + "/audio"):
            with self.assertRaises(HTTPError) as failure:
                urlopen(Request(self.base + forbidden, headers={"Authorization": header}), timeout=5)
            self.assertEqual(failure.exception.code, 401)
        with self.assertRaises(HTTPError) as failure:
            urlopen(Request(self.base + path, headers={"Authorization": header}, method="DELETE"), timeout=5)
        self.assertEqual(failure.exception.code, 401)

    def test_operator_job_controls(self):
        job = self.submit()
        path = "/v1/jobs/" + job["id"]
        self.assertEqual(self.call(path + "/cancel", "POST", authenticated=False)[0], 401)
        self.assertEqual(self.call(path + "/retry", "POST")[0], 409)
        self.assertEqual(self.call(path + "/cancel", "POST")[0], 200)
        self.assertEqual(self.jobs.status(job["id"])["state"], "failed")
        self.assertFalse(self.jobs.work_once())
        self.assertEqual(self.call(path + "/retry", "POST")[0], 200)
        self.assertTrue(self.jobs.work_once())
        self.assertEqual(self.jobs.status(job["id"])["state"], "ready")
        self.assertEqual(self.call(path + "/cancel", "POST")[0], 409)
        self.assertEqual(self.call(path + "/retry", "POST")[0], 409)

    def test_capacity_and_invalid_requests(self):
        self.assertEqual(self.call("/v1/jobs", "POST", {"asset_id": "../secret", "output": "mp3"})[0], 400)
        self.assertEqual(self.call("/v1/jobs", "POST", {"asset_id": str(uuid.uuid4()), "output": "mp3"})[0], 404)
        self.assertEqual(self.call("/v1/jobs", "POST", {"asset_id": self.asset_id, "output": "wav"})[0], 400)
        with patch("service.MAX_JOBS", 1):
            job = self.submit()
            self.assertEqual(self.submit()["id"], job["id"])
            self.assertEqual(self.call("/v1/jobs", "POST", {"asset_id": self.asset_id, "output": "mp3"})[0], 429)


if __name__ == "__main__":
    unittest.main()

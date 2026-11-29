# Media-processing core

This is a local Python processing library, not a deployed download API.
It accepts trusted, already-staged audio files that the caller has permission
to process. The caller must establish recording identity and authorization
before invoking it. It does not fetch remote URLs or implement provider tokens.

Requires Python 3.11+, FFmpeg and FFprobe on PATH (with AAC, Opus and libmp3lame
support for the regression fixtures), and the dependency in requirements.txt.

    python -m pip install -r requirements.txt
    python -m unittest -v

Run these commands from media-worker/. The tests generate their own sine-wave
recordings. No external media or network requests are needed.

The process() function accepts a staged Path, an unused destination Path,
Recording metadata and an output mode ("original" or "mp3"). Original AAC,
Opus and MP3 are remuxed without re-encoding; MP3 output uses V0 when conversion
is necessary. The destination directory and staging directory must be owned
by the trusted worker, not writable by clients. It enforces a 100 MiB limit,
one-hour duration cap, recording duration tolerance of at most two seconds,
full output decoding, metadata tagging and no-replace atomic publication.

A future service must add authentication, authorization, bounded concurrency,
persistent jobs, ownership-scoped caching, request limits and a sandbox for
untrusted audio. This core alone is not suitable for public exposure.
Native playback of Opus and the app's format-selection and queue integration
remain unverified. Existing native resolver is unchanged.

FFmpeg distribution licensing depends on build configuration; Mutagen is
GPL-2.0-or-later. Review distribution obligations before packaging a service.

## Private job service

The single-tenant service uses SQLite for durable job state and a single
processing thread. Its 32-job capacity includes completed and failed jobs;
delete finished jobs to reclaim capacity. Exact repeat submissions reuse a
job for the same approved manifest and format. An interrupted running job is
requeued when the process restarts. One worker process per data volume only.

Operator staging: create a canonical lowercase UUID, copy a recording that
you are authorized to process to assets/<uuid>.audio, and write a JSON
manifest to assets/<uuid>.json. The operator must independently verify the
recording and its permission before creating the manifest. Required fields:
title, artist, album (strings), duration (seconds, numeric), sha256
(lowercase hex SHA-256 of the exact audio bytes). Publish the manifest last;
do not modify an approved asset in place. The service accepts no URL, raw
upload, remote source, or caller-provided metadata. Treat approved assets as
immutable and readable by the worker UID 10001.

Run locally from this directory with FFmpeg/FFprobe installed:

    export SHELF_WORKER_TOKEN="$(python -c 'import secrets; print(secrets.token_urlsafe(32))')"
    python service.py

Or run the private container after creating the assets directory and setting
SHELF_WORKER_TOKEN in the shell:

    docker compose up --build -d
    docker compose run --rm --no-deps worker python -m unittest -v

The container is non-root with a read-only root filesystem, a read-only asset
mount and persistent worker-data volume. Host port 8765 is bound to loopback.
Docker configuration is provided but not container-tested. A trusted HTTPS
reverse proxy with access controls, rate limits, request/connection limits
and a valid certificate is necessary for remote iPhone access. Do not expose
the raw HTTP listener publicly. The Python standard library HTTP server is a
private single-tenant prototype, not an internet-facing production server.
Do not share the bearer token between unrelated users or log it.

Authenticated API (Authorization: Bearer <token> on every request):
- POST /v1/jobs with JSON {"asset_id":"<uuid>","output":"original"} or "mp3".
- GET /v1/jobs/<job-uuid> for state, verified metadata and output extension.
- GET /v1/jobs/<job-uuid>/audio when state is ready.
- DELETE /v1/jobs/<job-uuid> for finished/failed jobs; active jobs return 409.
- 429 indicates capacity reached; delete finished jobs before retrying.

In the native candidate, Add Music > Private media worker accepts the HTTPS
origin, token, asset UUID and format. Copy the returned job UUID to reconnect;
refresh its status, then save a ready MP3 or M4A. Credentials are not put in
URLs or persisted. Original Opus can be created by the worker but native
import is not enabled; submit an MP3 job instead. This is a manual foreground
import flow, not a replacement for automatic Spotify playlist discovery or
the existing background transfer daemon. Native compilation/device testing
and reverse-proxy verification remain required.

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
processing pool (two threads by default, or one with SHELF_WORKER_CONCURRENCY=1). Up to 32 jobs may be queued or running, independently of
a hard 512-job total storage bound. Terminal jobs expire after seven days
without access; polling, downloads and identical submissions refresh access.
Active and recently accessed jobs are not evicted. If the hard cap is reached,
wait for expiration or explicitly delete finished jobs. Expired jobs may be
resubmitted and receive a new ID. Exact repeat submissions reuse an existing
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
origin, token, asset UUID and format. Save configuration explicitly to
device-only Keychain. The last manual job ID is restored for the saved
server. Visible polling is bounded; reopen or refresh to reconnect.
Original Opus remains unsupported by native import. Automatic playlist
matching is opt-in and uses the approved inventory before existing
providers. Ready automatic worker artifacts use the existing durable
background transfer queue; the manifest contains only an opaque credential
generation ID, not the bearer token. Retry requests require the saved
configuration and reject redirects. Manual job imports remain foreground-only.
MP3 and original AAC are admitted by codec, identity and duration. Native
compilation/device testing and reverse-proxy verification remain required.

The authenticated POST /v1/match endpoint accepts
{"recording":{"title":"...","artist":"...","album":"...","duration":212},"output":"mp3"}.
It searches at most 4096 immutable approved manifests, requires a unique
title/artist/duration match and checks album when supplied. Ambiguity returns
409; incomplete inventory returns 503. A repeated matching submission
reuses the existing job. GET /v1/health requires the same bearer token and
reports API readiness, including worker thread and minimum free storage.

## Private hosting on your own computer

For a personal installation, run Docker Compose or the Python service on an
always-on Mac or Linux computer, and connect the iPhone using Tailscale Serve.
This avoids public port forwarding and does not require a paid cloud server.
Both devices must be signed into an appropriately restricted private tailnet.

1. Install Python 3.11+, FFmpeg/FFprobe and the pinned Python dependency, or Docker.
2. From media-worker/, prepare the approved assets directory. For example,
   run the local staging helper with a recording you have permission to process:

       python stage_asset.py /path/to/owned-audio.m4a --title "Song" --artist "Artist" --album "Album" --duration 212 --confirm-authorized

   The helper validates duration and publishes an immutable audio/manifest pair.
   For Docker, make the approved files readable by UID 10001.
3. Set SHELF_WORKER_TOKEN to a strong random token, keep it in a password manager,
   and start the local service or Docker Compose. Keep port 8765 bound to loopback.
4. Install Tailscale on the host and iPhone, then use the private Serve proxy:

       tailscale serve --bg 8765

   Confirm HTTPS and private tailnet access. Do NOT use Tailscale Funnel.
5. The Serve output gives the actual HTTPS origin; use that origin and the
   saved bearer token in MP3 Shelf. Enable automatic matching only if desired.

Readiness checks: unauthenticated /v1/health must return 401; with the bearer
token it must return 200 and {"status":"ready","api":1}. Submit an approved
fixture, wait for ready, retrieve the artifact, then restart the worker and
confirm the same job and audio remain available. Confirm the endpoint is not
reachable outside the tailnet. Keep the host awake when remote work is needed.

Official references: https://tailscale.com/docs/reference/tailscale-cli/serve
and https://tailscale.com/docs/solutions/host-private-server-docker.
Render's free web service is unsuitable for this SQLite-based architecture:
https://render.com/docs/free documents ephemeral local files and idle spin-down.
A paid or self-hosted persistent instance is needed for durable jobs.

This hosting configuration is not a deployed service. No tailnet credentials,
host machine or live endpoint were provisioned.

## Double-click macOS launcher

Open `Install-and-Launch.command` in Finder from a trusted checkout of this
repository. It uses an existing Homebrew installation for missing Python/FFmpeg
dependencies only after you approve the dialog, creates a private virtual
environment and saves a randomly generated token with owner-only permissions.
Choose Start or Copy token and start. The latter explicitly copies the bearer
token to the Mac clipboard; clear the clipboard after configuring the phone.
The worker stays in the Terminal window; closing it stops the service.
Data and approved assets remain in ~/Library/Application Support/MP3 Shelf Worker.
The launcher does not install Homebrew, configure Tailscale, change system
security settings, or expose a public endpoint. macOS may require approval
to open a downloaded script. Only run trusted repository code.

## Combined Mac release verification

After using the launcher to prepare the Python environment, stop the service
if desired and double-click `Verify-Worker-and-iOS.command` from a clean Git
checkout. It runs all Python worker fixtures, the existing native regressions
and unsigned iOS builds. Optionally pass --smoke from Terminal. Reports and
separate logs are written below ios/build/local-release/worker-*/.
The runner checks the exact Git HEAD and rejects dirty or changing checkouts.
A local PASS is not evidence of signed physical-device acceptance, a hosted
HTTPS service, or production release. Those checks remain separate.

## Graphical Mac manager

After preparing the Python environment with Install-and-Launch.command, stop
that worker and double-click Open-Worker-Manager.command. Python Tk must be
installed for the same Python version. The manager starts and stops only its
own child process, copies the token on explicit confirmation, stages local
approved audio and reads the durable job list. It does not configure a remote
HTTPS endpoint or install system dependencies automatically. Actual macOS GUI
execution remains a separate verification gate.

Parallel claims reserve 200 MiB per running job within an atomic SQLite
transaction against a 2 GiB output admission budget and free disk space.
This is a conservative reservation policy, not an OS-enforced filesystem
quota; approved source assets and SQLite storage are separate. When full,
jobs remain queued until expiration or explicit deletion frees space.
SIGTERM and SIGINT stop accepting work and allow active conversions to finish.
The private HTTP listener remains serial; parallelism is in audio processing.

The native background downloader independently checks final worker responses
for exact URL, HTTP 200, explicit complete length and AAC/MP3 MIME before
staging. Background URLSession redirect delegate behavior must still be
verified on an iPhone; configure the private HTTPS endpoint to serve these
routes directly without redirects. A permanent bearer is supplied to the
OS transfer daemon, not written in the app's ticket manifest. This response
check is not proof that credentials cannot be forwarded by an OS redirect.

## Reproducible local processing benchmark

From media-worker/ with the prepared Python environment, run:

    python benchmark_worker.py --count 8 --duration 30

The benchmark generates synthetic AAC, converts eight separate MP3 outputs,
checks and tags each through the real processor, then repeats with two
threads. It reports wall time and files per second. No network or real music
is involved. This measures processor throughput, not HTTP queue throughput,
end-to-end playlist discovery, or native background playback.

Automatic native background transfers use a job-scoped HMAC authorization
header (ShelfDownload), valid for 24 hours and accepted only for GET on the
exact job audio route. The permanent bearer remains required for job creation,
status, deletion and other management. A bounded 401 retry regenerates the
capability from saved Keychain configuration. Existing legacy transfers may
still carry the previous bearer until they finish or are cancelled; cancel
and resubmit those transfers when upgrading. A server upgrade is required
before using the new native client. Clock synchronization is required.

## Standalone local Mac application

After preparing Python/Tk with the existing launcher, double-click
Build-Worker-App.command. It copies the manager and worker code into a local
MP3 Shelf Worker.app in ~/Applications, without bundling Python or FFmpeg.
Existing app bundles are not overwritten. The app uses a user-level launchd
agent: Start leaves the worker running after the manager closes; Start at
login is explicit and optional. Stop removes the agent and disables login
startup. The agent contains no token; the worker loads its owner-only token
file at launch. A stopped or failed launchd service can be unregistered with
Stop before restarting. Do not move the app bundle while its agent is active.
The manager lists approved files, submits selected recordings, shows jobs,
copies job UUIDs, cancels queued jobs, retries failed jobs and deletes terminal
jobs. Running jobs finish before graceful service shutdown; individual running
job cancellation is intentionally not provided. This local app is not signed,
notarized, self-contained or yet verified on macOS.

The Mac release runner now checks a stable scoped-download HMAC vector by
compiling the actual native CryptoKit method body. Python tests cover the
same protocol and launch-agent configuration without starting a Mac service.
The manager performs worker status and inventory polling outside its UI
thread. macOS-specific launchd execution, app opening and device transfers
must still be tested locally.

### Artifact integrity upgrade

Ready jobs publish a SHA-256 digest of the exact validated output bytes.
Native manual and background imports require this digest and compare the
complete staged file before publication. No digest of the permanent token
is stored in the ticket. Older ready cache entries without a verified digest
are marked failed during service recovery; retry them in the manager to
regenerate validated output. Existing offline library files are untouched.
Cancel and rediscover legacy native worker tickets lacking a digest after
upgrading the service. Cached files with mismatching digests are rejected
on restart. This detects corruption/substitution relative to the authenticated
job status; it is not a substitute for trusting the private server.

The Mac manager now supports title/artist filtering, a state filter on jobs,
and explicit original-quality or MP3 output selection. These filters change
only the view, never the approved inventory or processing queue.

### Bulk approved library management

Import a reviewed UTF-8 CSV with columns path,title,artist,album,duration
in that order (maximum 100 rows). Paths must be relative to the CSV folder.
Confirm every recording's identity and authorization before importing.
Identical audio and metadata reuse the existing asset; conflicting metadata
or ambiguous recordings are rejected. Failed rows are reported separately.
For metadata corrections, stop the worker, remove its existing jobs for the
selected asset, enter the corrected fields and choose Edit selected metadata.
The audio bytes are unchanged; the manifest is replaced atomically under
exclusive worker and inventory locks. Never edit an approved asset in place
while the service is running. Existing offline iPhone recordings are unaffected.

### Recovery of expired or corrupted downloads

Audio retrieval checks the retained artifact digest again before serving.
A missing or damaged cache is marked repairable, and a matching resubmission
creates a new job UUID instead of reusing a stale native download identity.
Operator-cancelled jobs and general processing failures are not automatically
restarted. Native 404/409 responses re-enter bounded recording discovery;
401 responses regenerate scoped credentials via bounded retries. A local
hash mismatch retries the transfer before falling back. Old staged bytes
are removed only after a durable queue transition.

### Exact native release evidence

The native runner uses a distinct DerivedData directory inside each run's
log directory and checks the clean Git revision again after successful
verification. If source changes, the run fails instead of publishing a
clean-commit PASS. A dirty or extracted archive run is diagnostic only.
The combined worker/native report records source stability independently.
Old run directories contain build products; reclaim disk space by removing
only completed run directories after preserving required evidence.

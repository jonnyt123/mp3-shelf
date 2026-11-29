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

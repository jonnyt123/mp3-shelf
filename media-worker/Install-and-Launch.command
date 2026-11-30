#!/bin/bash
set -euo pipefail
umask 077
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'This launcher requires macOS.' >&2
  exit 1
fi
ROOT="$(cd -- "$(dirname -- "$0")" && pwd -P)"
DATA="$HOME/Library/Application Support/MP3 Shelf Worker"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
mkdir -p "$DATA" "$DATA/assets" "$DATA/data"
chmod 700 "$DATA" "$DATA/assets" "$DATA/data"
if ! command -v python3 >/dev/null || ! python3 -c 'import sys; sys.exit(sys.version_info < (3,11))' || ! command -v ffmpeg >/dev/null || ! command -v ffprobe >/dev/null; then
  if ! command -v brew >/dev/null; then
    /usr/bin/osascript -e 'display alert "Install prerequisites" message "Install Homebrew from brew.sh, then reopen this launcher. No administrator changes have been made."' || true
    exit 1
  fi
  /usr/bin/osascript -e 'display dialog "Install Python 3.13 and FFmpeg using your existing Homebrew installation?" buttons {"Cancel", "Install"} default button "Install" cancel button "Cancel"' >/dev/null || exit 1
  brew install python@3.13 ffmpeg
fi
PYTHON="$(command -v python3.13 || command -v python3)"
"$PYTHON" -c 'import sys; sys.exit(sys.version_info < (3,11))'
if [[ ! -x "$DATA/venv/bin/python" ]]; then
  "$PYTHON" -m venv "$DATA/venv"
fi
PY="$DATA/venv/bin/python"
if ! "$PY" -c 'import mutagen; assert mutagen.version_string == "1.47.0"'; then
  "$PY" -m pip install --require-virtualenv -r "$ROOT/requirements.txt"
fi
export SHELF_WORKER_DATA="$DATA/data" SHELF_WORKER_ASSETS="$DATA/assets"
export SHELF_WORKER_BIND=127.0.0.1 SHELF_WORKER_PORT=8765
export SHELF_LAUNCH_ROOT="$ROOT" SHELF_LAUNCH_DATA="$DATA"
"$PY" - <<'PY'
import os, secrets, stat, subprocess, sys
from pathlib import Path
root = Path(os.environ['SHELF_LAUNCH_ROOT'])
path = Path(os.environ['SHELF_LAUNCH_DATA']) / 'token'
try:
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
except FileExistsError:
    pass
else:
    with os.fdopen(fd, 'w') as handle:
        handle.write(secrets.token_urlsafe(48))
        handle.flush()
        os.fsync(handle.fileno())
fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
with os.fdopen(fd, 'r') as handle:
    info = os.fstat(handle.fileno())
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise SystemExit('Unsafe token file permissions; refusing to launch.')
    token = handle.read(1024).strip()
if len(token) < 32 or not token.isascii() or any(c.isspace() for c in token):
    raise SystemExit('Invalid token file; refusing to launch.')
choice = subprocess.run(['/usr/bin/osascript', '-e', 'button returned of (display dialog "Start the private MP3 Shelf worker? Keep this Terminal window open. Copy the access token only when you need to configure your iPhone." buttons {"Cancel", "Start", "Copy token and start"} default button "Start" cancel button "Cancel")'], capture_output=True, text=True)
if choice.returncode:
    raise SystemExit(0)
if choice.stdout.strip() == 'Copy token and start':
    subprocess.run(['/usr/bin/pbcopy'], input=token, text=True, check=True)
os.environ['SHELF_WORKER_TOKEN'] = token
print('Starting private worker at http://127.0.0.1:8765. Close this window to stop. Configure private HTTPS separately; never expose this HTTP port publicly.', flush=True)
os.chdir(root)
os.execv(sys.executable, [sys.executable, str(root / 'service.py')])
PY

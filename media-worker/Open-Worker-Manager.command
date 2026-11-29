#!/bin/bash
set -euo pipefail
umask 077
[[ "$(uname -s)" == Darwin ]] || { echo "Requires macOS"; exit 2; }
ROOT="$(cd -- "$(dirname -- "$0")" && pwd -P)"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
PY="$HOME/Library/Application Support/MP3 Shelf Worker/venv/bin/python"
if [[ ! -x "$PY" ]]; then
  /usr/bin/osascript -e 'display alert "Prepare worker first" message "Open Install-and-Launch.command once to install the dependencies, then close the worker and open this manager."'
  exit 1
fi
if ! "$PY" -c 'import tkinter' >/dev/null 2>&1; then
  /usr/bin/osascript -e 'display alert "Python Tk required" message "Install the matching Python Tk package (for Homebrew Python 3.13: python-tk@3.13), then reopen."'
  exit 1
fi
exec "$PY" "$ROOT/worker_manager.py"

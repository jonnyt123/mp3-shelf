#!/bin/bash
# Local release evidence only; never signs or deploys.
set -euo pipefail
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Full verification requires macOS with Xcode.' >&2
  exit 2
fi
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --smoke ) ]]; then
  echo "Use no arguments or --smoke; partial native checks are not release evidence." >&2
  exit 2
fi
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
cd "$ROOT"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if [[ "$(git rev-parse --show-toplevel 2>/dev/null || true)" != "$ROOT" ]]; then
  echo 'Use a trusted Git checkout; an archive cannot independently prove its commit.' >&2
  exit 2
fi
SHA="$(git rev-parse --verify HEAD)"
if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
  echo 'Commit or stash local changes before exact-SHA verification.' >&2
  exit 2
fi
PY="$HOME/Library/Application Support/MP3 Shelf Worker/venv/bin/python"
if [[ ! -x "$PY" ]]; then
  echo 'Run Install-and-Launch.command to prepare the private Python environment first.' >&2
  exit 2
fi
OUT="$ROOT/ios/build/local-release/worker-$(date -u +%Y%m%dT%H%M%SZ)-$$"
mkdir -p "$OUT"
WORKER=NOT_RUN
NATIVE=NOT_RUN
SOURCE=NOT_VERIFIED
finish() {
  local status=$?
  {
    echo '# MP3 Shelf combined local release evidence'
    echo "- Commit: $SHA"
    echo "- Worker regression suite: $WORKER"
    echo "- Native verification: $NATIVE"
    echo "- Exact checkout stability: $SOURCE"
    echo "- Overall exit: $status"
    echo '- Physical iPhone signed acceptance: NOT TESTED'
    echo '- Private HTTPS deployment: NOT TESTED'
    echo '- GitHub Actions and production promotion: NOT USED'
    echo "- Logs: $OUT"
  } > "$OUT/QA_RECORD.md"
  cat "$OUT/QA_RECORD.md"
}
trap finish EXIT
if (cd media-worker && "$PY" -m unittest discover -v) 2>&1 | tee "$OUT/worker.log"; then
  WORKER=PASS
else
  WORKER=FAIL
  exit 1
fi
if bash ios/scripts/verify-local-release.sh "$@" 2>&1 | tee "$OUT/native.log"; then
  NATIVE=PASS
else
  NATIVE=FAIL
  exit 1
fi
if [[ "$(git rev-parse --verify HEAD)" != "$SHA" || -n "$(git status --porcelain --untracked-files=normal)" ]]; then
  SOURCE=CHANGED
  echo 'Repository changed during verification; results are not exact-SHA evidence.' >&2
  exit 1
fi
SOURCE=UNCHANGED

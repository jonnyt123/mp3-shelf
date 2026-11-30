#!/bin/bash
# Local release evidence only; never signs or deploys.
set -euo pipefail
MODE="${1:-full}"
if [[ $# -gt 1 || ( $# -eq 1 && "$MODE" != --smoke && "$MODE" != --worker-only ) ]]; then
  echo 'Use no arguments, --smoke, or --worker-only.' >&2
  exit 2
fi
if [[ "$MODE" != --worker-only && "$(uname -s)" != Darwin ]]; then
  echo 'Full verification requires macOS with Xcode; --worker-only is available separately.' >&2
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
if [[ -n "${SHELF_WORKER_PYTHON:-}" ]]; then
  PY="$(command -v -- "$SHELF_WORKER_PYTHON" || true)"
elif [[ "$(uname -s)" == Darwin ]]; then
  PY="$HOME/Library/Application Support/MP3 Shelf Worker/venv/bin/python"
else
  PY="$(command -v python3 || true)"
fi
if [[ ! -x "$PY" ]]; then
  echo 'Prepare the worker Python environment or set SHELF_WORKER_PYTHON to its executable.' >&2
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
    echo "- Verification scope: $MODE"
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
# unittest exits successfully with zero tests; that is not release evidence.
if (cd media-worker && "$PY" -c '
import sys
import unittest
suite = unittest.defaultTestLoader.discover(".")
count = suite.countTestCases()
if not count:
    sys.exit("No worker regression tests discovered")
result = unittest.TextTestRunner(verbosity=2).run(suite)
if not result.wasSuccessful() or result.testsRun <= len(result.skipped):
    sys.exit("Worker regressions failed or all tests were skipped")
') 2>&1 | tee "$OUT/worker.log"; then
  WORKER=PASS
else
  WORKER=FAIL
  exit 1
fi
if [[ "$MODE" == --worker-only ]]; then
  NATIVE=NOT_RUN_WORKER_ONLY
else
  if bash ios/scripts/verify-local-release.sh "$@" 2>&1 | tee "$OUT/native.log"; then
    NATIVE=PASS
  else
    NATIVE=FAIL
    exit 1
  fi
fi
if [[ "$(git rev-parse --verify HEAD)" != "$SHA" || -n "$(git status --porcelain --untracked-files=normal)" ]]; then
  SOURCE=CHANGED
  echo 'Repository changed during verification; results are not exact-SHA evidence.' >&2
  exit 1
fi
SOURCE=UNCHANGED

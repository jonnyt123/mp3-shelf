#!/bin/bash
# Builds a local .app wrapper, not a signed distribution package.
set -euo pipefail
umask 077
[[ "$(uname -s)" == Darwin ]] || { echo "Requires macOS"; exit 2; }
ROOT="$(cd -- "$(dirname -- "$0")" && pwd -P)"
DEST="$HOME/Applications/MP3 Shelf Worker.app"
mkdir -p "$HOME/Applications"
if [[ -e "$DEST" || -L "$DEST" ]]; then
  /usr/bin/osascript -e 'display alert "App already exists" message "Stop the managed worker, then move the existing MP3 Shelf Worker.app out of Applications before rebuilding. Your audio and database remain separate."'
  exit 1
fi
TEMP="$(mktemp -d "$HOME/Applications/.mp3-worker.XXXXXXXX")"
trap 'rm -rf -- "$TEMP"' EXIT
APP="$TEMP/MP3 Shelf Worker.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for file in media_worker.py worker_policy.py service.py download_auth.py stage_asset.py manager_support.py worker_manager.py; do
  cp "$ROOT/$file" "$APP/Contents/Resources/"
done
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MP3 Shelf Worker</string>
<key>CFBundleIdentifier</key><string>com.jonnyt.mp3shelf.worker-manager</string>
<key>CFBundleExecutable</key><string>MP3ShelfWorker</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
cat > "$APP/Contents/MacOS/MP3ShelfWorker" <<'LAUNCH'
#!/bin/bash
set -euo pipefail
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
PY="$HOME/Library/Application Support/MP3 Shelf Worker/venv/bin/python"
ROOT="$(cd -- "$(dirname -- "$0")/../Resources" && pwd -P)"
if [[ ! -x "$PY" ]] || ! "$PY" -c 'import tkinter, mutagen' >/dev/null 2>&1; then
  /usr/bin/osascript -e 'display alert "Python environment required" message "Prepare the worker with Install-and-Launch.command and install the matching Python Tk package first."'
  exit 1
fi
exec "$PY" "$ROOT/worker_manager.py"
LAUNCH
chmod 755 "$APP/Contents/MacOS/MP3ShelfWorker"
/usr/bin/plutil -lint "$APP/Contents/Info.plist"
mv -n "$APP" "$DEST"
[[ ! -e "$APP" && -d "$DEST" ]] || { echo "Destination already exists"; exit 1; }
/usr/bin/open "$DEST"

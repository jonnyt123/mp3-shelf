"""Local Mac service management. No credentials in launchd property lists."""
from __future__ import annotations
import http.client
import json
import os
import plistlib
import secrets
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

LABEL = "com.jonnyt.mp3shelf.private-worker"
ROOT = Path(__file__).resolve().parent
HOME = Path.home() / "Library/Application Support/MP3 Shelf Worker"
AGENT = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")


def load_token(path):
    try:
        fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    except FileExistsError:
        pass
    else:
        with os.fdopen(fd, "w") as handle:
            handle.write(secrets.token_urlsafe(48))
            handle.flush()
            os.fsync(handle.fileno())
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "r") as handle:
        info = os.fstat(handle.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise ValueError("Unsafe token file")
        token = handle.read(1024).strip()
    if len(token) < 32 or not token.isascii() or any(c.isspace() for c in token):
        raise ValueError("Invalid token")
    return token


def service_plist(python, script, home, login):
    return {"Label": LABEL, "ProgramArguments": [str(python), str(script), "--run-worker"],
            "RunAtLoad": bool(login),
            # KeepAlive implies RunAtLoad; never enable it for manual-only sessions.
            "KeepAlive": {"SuccessfulExit": False} if login else False,
            "ThrottleInterval": 30, "ExitTimeOut": 480,
            "StandardOutPath": str(home / "worker.log"),
            "StandardErrorPath": str(home / "worker.log"),
            "EnvironmentVariables": {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"},
            "ProcessType": "Background"}


def ctl(*args, timeout=15):
    return subprocess.run(["/bin/launchctl", *args], capture_output=True,
                          text=True, timeout=timeout)


def domain():
    return "gui/" + str(os.getuid())


def registered():
    return ctl("print", domain() + "/" + LABEL).returncode == 0


def start_service(login=False):
    if registered():
        raise RuntimeError("Stop the existing managed service before starting it again.")
    AGENT.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if AGENT.exists() or AGENT.is_symlink():
        if AGENT.is_symlink() or plistlib.loads(AGENT.read_bytes()).get("Label") != LABEL:
            raise RuntimeError("Unexpected launch agent file; refusing to replace it.")
    config = service_plist(sys.executable, Path(__file__).resolve(), HOME, login)
    # Atomic replacement of the managed file. No token is written to it.
    with tempfile.NamedTemporaryFile(dir=AGENT.parent, delete=False) as file:
        temporary = Path(file.name)
        plistlib.dump(config, file)
        file.flush()
        os.fsync(file.fileno())
    try:
        os.replace(temporary, AGENT)
    finally:
        temporary.unlink(missing_ok=True)
    if ctl("bootstrap", domain(), str(AGENT)).returncode != 0:
        raise RuntimeError("Could not register worker with launchd.")
    if not login and ctl("kickstart", domain() + "/" + LABEL).returncode != 0:
        raise RuntimeError("Could not start the registered worker.")


def stop_service():
    # Only stop the application-owned launchd label, never arbitrary processes.
    if registered() and ctl("bootout", domain() + "/" + LABEL, timeout=490).returncode != 0:
        raise RuntimeError("Could not stop managed worker.")
    if AGENT.exists():
        if AGENT.is_symlink() or plistlib.loads(AGENT.read_bytes()).get("Label") != LABEL:
            raise RuntimeError("Unexpected launch agent file; refusing to remove it.")
        AGENT.unlink()


def api(token, path, method="GET", payload=None):
    # Fixed loopback destination, no proxy or automatic redirects.
    connection = http.client.HTTPConnection("127.0.0.1", 8765, timeout=2)
    try:
        body = None if payload is None else json.dumps(payload).encode()
        headers = {"Authorization": "Bearer " + token}
        if body is not None:
            headers["Content-Type"] = "application/json"
        connection.request(method, path, body=body, headers=headers)
        response = connection.getresponse()
        data = response.read(8193)
        if len(data) > 8192 or not 200 <= response.status < 300:
            raise RuntimeError("Worker rejected request (HTTP " + str(response.status) + ").")
        return json.loads(data)
    finally:
        connection.close()


def run_worker():
    os.umask(0o077)
    token = load_token(HOME / "token")
    os.environ.update(SHELF_WORKER_TOKEN=token, SHELF_WORKER_BIND="127.0.0.1",
                      SHELF_WORKER_PORT="8765", SHELF_WORKER_DATA=str(HOME / "data"),
                      SHELF_WORKER_ASSETS=str(HOME / "assets"))
    os.execv(sys.executable, [sys.executable, str(ROOT / "service.py")])


if __name__ == "__main__":
    if sys.platform != "darwin" or sys.argv[1:] != ["--run-worker"]:
        raise SystemExit("Use the Mac manager to start this service.")
    run_worker()

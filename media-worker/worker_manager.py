"""Private operator GUI. No remote ingestion or public networking."""
import json
import os
import secrets
import sqlite3
import stat
import subprocess
import sys
import threading
import tkinter as tk
from pathlib import Path
from tkinter import filedialog, messagebox, ttk
from urllib.request import Request, build_opener, ProxyHandler

from stage_asset import stage

ROOT = Path(__file__).resolve().parent
HOME = Path.home() / "Library/Application Support/MP3 Shelf Worker"


def load_token(path):
    try:
        fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    except FileExistsError:
        pass
    else:
        with os.fdopen(fd, "w") as handle:
            handle.write(secrets.token_urlsafe(48))
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "r") as handle:
        info = os.fstat(handle.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise ValueError("Unsafe token file")
        token = handle.read(1024).strip()
    if len(token) < 32 or not token.isascii() or any(c.isspace() for c in token):
        raise ValueError("Invalid token")
    return token


def snapshot(database):
    if not database.is_file():
        return []
    with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True, timeout=0.2) as conn:
        return [(row[0], json.loads(row[1]), row[2], row[3]) for row in conn.execute(
            "SELECT id,metadata,state,output FROM jobs ORDER BY created DESC LIMIT 512")]


class Manager:
    def __init__(self, window):
        self.window = window
        self.child = None
        self.staging = False
        self.closing = False
        for folder in (HOME, HOME / "assets", HOME / "data"):
            folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.token = load_token(HOME / "token")
        self.status = tk.StringVar(value="Checking worker…")
        self.notice = tk.StringVar(value="Local HTTP only. Configure private HTTPS separately.")
        window.title("MP3 Shelf • Private Worker")
        window.geometry("820x580")
        window.minsize(640, 440)
        frame = ttk.Frame(window, padding=18)
        frame.pack(fill="both", expand=True)
        ttk.Label(frame, text="MP3 Shelf Worker", font=("TkDefaultFont", 22, "bold")).pack(anchor="w")
        ttk.Label(frame, textvariable=self.status).pack(anchor="w", pady=8)
        controls = ttk.Frame(frame)
        controls.pack(fill="x")
        self.start_button = ttk.Button(controls, text="Start", command=self.start)
        self.start_button.pack(side="left")
        self.stop_button = ttk.Button(controls, text="Stop", command=self.stop)
        self.stop_button.pack(side="left", padx=6)
        ttk.Button(controls, text="Copy access token", command=self.copy_token).pack(side="left")
        ttk.Button(controls, text="Open approved audio folder", command=lambda: subprocess.Popen(
            ["/usr/bin/open", str(HOME / "assets")])).pack(side="left", padx=6)
        ttk.Label(frame, text="Approved audio", font=("TkDefaultFont", 14, "bold")).pack(anchor="w", pady=(20, 4))
        fields = ttk.Frame(frame)
        fields.pack(fill="x")
        self.fields = {key: tk.StringVar() for key in ("title", "artist", "album", "duration")}
        for index, (key, value) in enumerate(self.fields.items()):
            ttk.Label(fields, text=key.capitalize() + (" (seconds)" if key == "duration" else "")).grid(row=0, column=index, sticky="w")
            ttk.Entry(fields, textvariable=value).grid(row=1, column=index, sticky="ew", padx=(0, 5))
            fields.columnconfigure(index, weight=1)
        self.add_button = ttk.Button(frame, text="Choose and approve local audio…", command=self.add_asset)
        self.add_button.pack(anchor="w", pady=8)
        ttk.Label(frame, text="Processing jobs", font=("TkDefaultFont", 14, "bold")).pack(anchor="w")
        self.jobs = ttk.Treeview(frame, columns=("title", "artist", "state", "format"), show="headings")
        for key, width in (("title", 200), ("artist", 160), ("state", 90), ("format", 80)):
            self.jobs.heading(key, text=key.capitalize())
            self.jobs.column(key, width=width)
        self.jobs.pack(fill="both", expand=True, pady=8)
        ttk.Label(frame, textvariable=self.notice, wraplength=740).pack(anchor="w")
        self.window.protocol("WM_DELETE_WINDOW", self.close)
        self.refresh()

    def start(self):
        if self.child is not None and self.child.poll() is None:
            return
        env = dict(os.environ, SHELF_WORKER_TOKEN=self.token, SHELF_WORKER_BIND="127.0.0.1",
                   SHELF_WORKER_PORT="8765", SHELF_WORKER_DATA=str(HOME / "data"),
                   SHELF_WORKER_ASSETS=str(HOME / "assets"))
        with (HOME / "worker.log").open("ab") as log:
            self.child = subprocess.Popen([sys.executable, str(ROOT / "service.py")],
                                          env=env, stdout=log, stderr=log, start_new_session=True)
        self.notice.set("Starting private worker. Keep this manager open.")

    def stop(self):
        if self.child is not None and self.child.poll() is None:
            self.child.terminate()
            self.notice.set("Stopping; active processing may take time to finish.")

    def copy_token(self):
        if messagebox.askyesno("Copy secret?", "The clipboard will contain the private bearer token. Clear it after setup."):
            self.window.clipboard_clear()
            self.window.clipboard_append(self.token)
            self.notice.set("Token copied. Never share it publicly.")

    def add_asset(self):
        if self.staging:
            return
        try:
            title, artist, album, duration = (self.fields[k].get() for k in ("title", "artist", "album", "duration"))
            duration = float(duration)
            if not title.strip() or not artist.strip():
                raise ValueError()
        except ValueError:
            messagebox.showerror("Metadata required", "Enter the exact title, artist and expected duration.")
            return
        source = filedialog.askopenfilename(title="Choose authorized audio")
        if not source or not messagebox.askyesno("Approve recording", "Confirm that you verified this recording's identity and have permission to process it."):
            return
        self.staging = True
        self.add_button.configure(state="disabled")
        self.notice.set("Validating and staging approved audio…")
        def work():
            try:
                asset = stage(Path(source), HOME / "assets", title, artist, album, duration)
                result = "Approved asset: " + asset
            except Exception:
                result = "Asset rejected. Check the source, metadata and duration."
            self.result = result
        self.stage_thread = threading.Thread(target=work, daemon=False)
        self.stage_thread.start()

    def refresh(self):
        alive = self.child is not None and self.child.poll() is None
        if self.staging and not self.stage_thread.is_alive():
            self.staging = False
            self.add_button.configure(state="normal")
            self.notice.set(self.result)
        if self.closing:
            if not alive and not self.staging:
                self.window.destroy()
                return
        else:
            self.start_button.configure(state="disabled" if alive else "normal")
            self.stop_button.configure(state="normal" if alive else "disabled")
            self.status.set("Worker process running • 127.0.0.1:8765" if alive else "Worker stopped (or managed elsewhere)")
            try:
                rows = snapshot(HOME / "data/jobs.sqlite3")
                self.jobs.delete(*self.jobs.get_children())
                for id, metadata, state, output in rows:
                    self.jobs.insert("", "end", iid=id, values=(metadata["title"], metadata["artist"], state, output))
            except (OSError, sqlite3.Error, ValueError, KeyError):
                pass
        self.window.after(1500, self.refresh)

    def close(self):
        if self.closing:
            return
        self.closing = True
        self.stop()
        self.notice.set("Waiting for active work to finish before closing.")
        self.start_button.configure(state="disabled")
        self.add_button.configure(state="disabled")


if __name__ == "__main__":
    if sys.platform != "darwin":
        raise SystemExit("The graphical worker manager requires macOS.")
    window = tk.Tk()
    Manager(window)
    window.mainloop()

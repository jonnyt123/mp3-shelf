"""Private operator GUI. No remote ingestion or public networking."""
import json
import os
import sqlite3
import subprocess
import sys
import threading
import tkinter as tk
from pathlib import Path
from tkinter import filedialog, messagebox, ttk
from contextlib import closing

from stage_asset import stage, batch_stage, edit_metadata
from manager_support import HOME, load_token, registered, start_service, stop_service, api


def snapshot(database):
    if not database.is_file():
        return []
    with closing(sqlite3.connect(database.as_uri() + "?mode=ro", uri=True, timeout=0.2)) as conn:
        return [(row[0], json.loads(row[1]), row[2], row[3]) for row in conn.execute(
            "SELECT id,metadata,state,output FROM jobs ORDER BY created DESC LIMIT 512")]


class Manager:
    def __init__(self, window):
        self.window = window
        self.managed = False
        self.ready = False
        self.operation = None
        self.monitor = None
        self.staging = False
        self.closing = False
        self.asset_rows = []
        self.job_rows = []
        for folder in (HOME, HOME / "assets", HOME / "data"):
            folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.token = load_token(HOME / "token")
        self.status = tk.StringVar(value="Checking worker…")
        self.notice = tk.StringVar(value="Local HTTP only. Configure private HTTPS separately.")
        window.title("MP3 Shelf • Private Worker")
        window.geometry("980x760")
        window.minsize(760, 580)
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
        self.login = tk.BooleanVar(value=False)
        ttk.Checkbutton(controls, text="Start at login", variable=self.login).pack(side="left", padx=6)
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
        ttk.Button(frame, text="Import reviewed CSV batch…", command=self.add_batch).pack(anchor="w")
        ttk.Button(frame, text="Edit selected metadata (worker stopped)", command=self.edit_selected).pack(anchor="w")
        filters = ttk.Frame(frame)
        filters.pack(fill="x")
        self.asset_filter = tk.StringVar()
        ttk.Label(filters, text="Find approved recordings").pack(side="left")
        ttk.Entry(filters, textvariable=self.asset_filter).pack(side="left", fill="x", expand=True, padx=8)
        self.asset_filter.trace_add("write", lambda *_: self.render_inventory())
        self.assets = ttk.Treeview(frame, columns=("title", "artist", "duration"), show="headings", height=5, selectmode="browse")
        for key, width in (("title", 260), ("artist", 180), ("duration", 100)):
            self.assets.heading(key, text=key.capitalize())
            self.assets.column(key, width=width)
        self.assets.pack(fill="x", pady=5)
        processing = ttk.Frame(frame)
        processing.pack(fill="x")
        self.format = tk.StringVar(value="mp3")
        ttk.Label(processing, text="Output").pack(side="left")
        ttk.Combobox(processing, textvariable=self.format, values=("mp3", "original"),
                     state="readonly", width=12).pack(side="left", padx=6)
        ttk.Button(processing, text="Process selected recording", command=self.submit_asset).pack(side="left")
        ttk.Label(frame, text="Processing jobs", font=("TkDefaultFont", 14, "bold")).pack(anchor="w", pady=(12, 0))
        self.job_filter = tk.StringVar(value="all")
        ttk.Combobox(frame, textvariable=self.job_filter, values=("all", "queued", "running", "ready", "failed"),
                     state="readonly", width=12).pack(anchor="w")
        self.job_filter.trace_add("write", lambda *_: self.render_jobs())
        self.jobs = ttk.Treeview(frame, columns=("title", "artist", "state", "format"), show="headings", selectmode="browse")
        for key, width in (("title", 200), ("artist", 160), ("state", 90), ("format", 80)):
            self.jobs.heading(key, text=key.capitalize())
            self.jobs.column(key, width=width)
        self.jobs.pack(fill="both", expand=True, pady=8)
        actions = ttk.Frame(frame)
        actions.pack(fill="x")
        for label, action in (("Cancel queued", "cancel"), ("Retry failed", "retry"), ("Delete finished", "delete")):
            ttk.Button(actions, text=label, command=lambda a=action: self.job_action(a)).pack(side="left", padx=(0, 5))
        ttk.Button(actions, text="Copy job ID", command=self.copy_job).pack(side="left")
        ttk.Label(frame, textvariable=self.notice, wraplength=860).pack(anchor="w")
        self.window.protocol("WM_DELETE_WINDOW", self.close)
        self.refresh()

    def task(self, work, success):
        if self.operation is not None:
            return
        self.operation = threading.Thread(target=self.run_task, args=(work, success), daemon=False)
        self.start_button.configure(state="disabled")
        self.stop_button.configure(state="disabled")
        self.operation.start()

    def run_task(self, work, success):
        try:
            work()
            self.operation_result = getattr(self, "batch_notice", success)
            if hasattr(self, "batch_notice"):
                del self.batch_notice
        except Exception as error:
            self.operation_result = str(error)[:300]

    def start(self):
        if self.managed or self.ready:
            return
        login = self.login.get()
        if login and not messagebox.askyesno("Start at login?", "Allow this private worker to start automatically at Mac login?"):
            return
        self.task(lambda: start_service(login), "Managed worker started. Closing this window leaves it running.")

    def stop(self):
        if self.managed:
            self.task(stop_service, "Managed worker stopped and login startup disabled.")

    def submit_asset(self):
        chosen = self.assets.selection()
        if chosen:
            asset = chosen[0]
            output = self.format.get()
            self.task(lambda: api(self.token, "/v1/jobs", "POST",
                                  {"asset_id": asset, "output": output}), "Processing job submitted.")

    def job_action(self, action):
        chosen = self.jobs.selection()
        if not chosen:
            return
        job = chosen[0]
        if action == "delete" and not messagebox.askyesno("Delete cached job?", "Delete this finished server job and cached audio? Offline iPhone copies are unaffected."):
            return
        path = "/v1/jobs/" + job
        self.task(lambda: api(self.token, path if action == "delete" else path + "/" + action,
                              "DELETE" if action == "delete" else "POST"), "Job updated.")

    def copy_job(self):
        selected = self.jobs.selection()
        if selected:
            self.window.clipboard_clear()
            self.window.clipboard_append(selected[0])
            self.notice.set("Job ID copied.")

    def copy_token(self):
        if messagebox.askyesno("Copy secret?", "The clipboard will contain the private bearer token. Clear it after setup."):
            self.window.clipboard_clear()
            self.window.clipboard_append(self.token)
            self.notice.set("Token copied. Never share it publicly.")

    def add_batch(self):
        if self.staging or self.operation is not None:
            return
        source = filedialog.askopenfilename(title="Choose reviewed audio CSV", filetypes=[("CSV", "*.csv")])
        if not source or not messagebox.askyesno("Approve batch", "Confirm every listed recording is correctly identified and authorized for processing. Maximum 100 rows."):
            return
        def work():
            results = batch_stage(Path(source), HOME / "assets")
            accepted = sum(asset is not None for _, asset, _ in results)
            failures = [str(row) for row, asset, _ in results if asset is None]
            self.batch_notice = f"Accepted or reused {accepted}/{len(results)} recordings."
            if failures:
                self.batch_notice += " Rejected data rows: " + ", ".join(failures)
        self.task(work, "Batch completed.")

    def edit_selected(self):
        chosen = self.assets.selection()
        if not chosen or self.staging or self.operation is not None:
            return
        try:
            title, artist, album, duration = (self.fields[k].get() for k in ("title", "artist", "album", "duration"))
            duration = float(duration)
        except ValueError:
            messagebox.showerror("Metadata required", "Fill the exact metadata fields above.")
            return
        if not messagebox.askyesno("Correct approved metadata?", "The worker must be stopped and all jobs for this asset removed. Confirm the new metadata identifies the same authorized recording."):
            return
        asset = chosen[0]
        self.task(lambda: edit_metadata(HOME / "assets", HOME / "data", asset,
                                        title, artist, album, duration), "Approved metadata updated.")

    def add_asset(self):
        if self.staging or self.operation is not None:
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
        if self.operation is not None and not self.operation.is_alive():
            self.operation = None
            self.notice.set(self.operation_result)
        if self.staging and not self.stage_thread.is_alive():
            self.staging = False
            self.add_button.configure(state="normal")
            self.notice.set(self.result)
        if self.closing:
            if self.operation is None and not self.staging:
                self.window.destroy()
                return
        else:
            # Poll in a background thread; Tk widgets are only changed here.
            if self.monitor is None:
                self.monitor = threading.Thread(target=self.collect_snapshot, daemon=True)
                self.monitor.start()
            elif not self.monitor.is_alive():
                self.monitor = None
                self.managed, self.ready, rows, assets = self.monitor_result
                self.start_button.configure(state="disabled" if self.managed or self.ready or self.operation else "normal")
                self.stop_button.configure(state="normal" if self.managed and not self.operation else "disabled")
                self.status.set("Private worker ready • 127.0.0.1:8765" if self.ready else
                                "Managed worker starting or unavailable" if self.managed else "Worker stopped")
                if rows is not None:
                    self.job_rows = rows
                    self.render_jobs()
                if assets is not None:
                    self.asset_rows = sorted(assets, key=lambda row: (str(row[1][0]).casefold(), str(row[1][1]).casefold(), row[0]))
                    self.render_inventory()
        self.window.after(2500, self.refresh)

    def render_inventory(self):
        query = self.asset_filter.get().strip().casefold()
        self.replace_rows(self.assets, [row for row in self.asset_rows
                          if query in " ".join(str(v) for v in row[1][:2]).casefold()])

    def render_jobs(self):
        state = self.job_filter.get()
        self.replace_rows(self.jobs, [row for row in self.job_rows if state == "all" or row[1][2] == state])

    @staticmethod
    def replace_rows(widget, rows):
        selected = widget.selection()
        # Avoid resetting scroll/selection when the snapshot hasn't changed.
        current = [(id, tuple(str(v) for v in widget.item(id, "values"))) for id in widget.get_children()]
        expected = [(id, tuple(str(v) for v in values)) for id, values in rows]
        if current == expected:
            return
        widget.delete(*widget.get_children())
        for id, values in rows:
            widget.insert("", "end", iid=id, values=values)
        widget.selection_set([id for id in selected if widget.exists(id)])

    def collect_snapshot(self):
        managed, ready, rows, assets = False, False, None, None
        try:
            managed = registered()
        except (OSError, subprocess.TimeoutExpired):
            pass
        try:
            ready = api(self.token, "/v1/health").get("status") == "ready"
        except Exception:
            pass
        try:
            rows = [(id, (metadata["title"], metadata["artist"], state, output))
                    for id, metadata, state, output in snapshot(HOME / "data/jobs.sqlite3")]
        except (OSError, sqlite3.Error, ValueError, KeyError, TypeError):
            pass
        try:
            import uuid
            assets = []
            for i, path in enumerate((HOME / "assets").glob("*.json")):
                if i >= 4096:
                    break
                try:
                    if path.is_symlink() or not path.is_file() or path.stat().st_size > 8192:
                        continue
                    if str(uuid.UUID(path.stem)) != path.stem:
                        continue
                    metadata = json.loads(path.read_text("utf-8"))
                    assets.append((path.stem, (metadata["title"], metadata["artist"], metadata["duration"])))
                except (OSError, ValueError, KeyError, TypeError):
                    continue
        except OSError:
            assets = None
        self.monitor_result = (managed, ready, rows, assets)

    def close(self):
        if self.closing:
            return
        self.closing = True
        self.notice.set("Closing manager; managed worker remains available.")
        self.start_button.configure(state="disabled")
        self.add_button.configure(state="disabled")


if __name__ == "__main__":
    if sys.platform != "darwin":
        raise SystemExit("The graphical worker manager requires macOS.")
    window = tk.Tk()
    Manager(window)
    window.mainloop()

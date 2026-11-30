"""Bounded cache of unchanged approved manifest bytes, never audio or credentials."""
from collections import OrderedDict
from pathlib import Path
import stat
from threading import Lock


class ManifestCache:
    def __init__(self, capacity=4096):
        if capacity < 1:
            raise ValueError("cache capacity must be positive")
        self.capacity = capacity
        self.entries = OrderedDict()
        self.lock = Lock()

    @staticmethod
    def signature(path):
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode):
            raise OSError("manifest is not a regular file")
        return (info.st_dev, info.st_ino, info.st_mode, info.st_size,
                info.st_mtime_ns, info.st_ctime_ns)

    def invalidate(self, path):
        with self.lock:
            self.entries.pop(path, None)

    def read(self, path: Path, limit: int) -> bytes:
        before = self.signature(path)
        if before[3] > limit:
            raise ValueError("manifest exceeds limit")
        with self.lock:
            cached = self.entries.get(path)
            if cached is not None and cached[0] == before and len(cached[1]) <= limit:
                self.entries.move_to_end(path)
                return cached[1]
        with path.open("rb") as stream:
            raw = stream.read(limit + 1)
        if len(raw) > limit:
            raise ValueError("manifest exceeds limit")
        if self.signature(path) != before:
            raise OSError("manifest changed while reading")
        with self.lock:
            self.entries[path] = (before, raw)
            self.entries.move_to_end(path)
            while len(self.entries) > self.capacity:
                self.entries.popitem(last=False)
        return raw

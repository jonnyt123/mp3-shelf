"""Bounded cache and admission policies, shared by the private job service."""
import sqlite3

MAX_ACTIVE = 32
MAX_STORED = 512
CACHE_IDLE_SECONDS = 7 * 24 * 60 * 60


def migrate(conn: sqlite3.Connection, now: float) -> None:
    columns = {row[1] for row in conn.execute("PRAGMA table_info(jobs)")}
    if "last_access" not in columns:
        conn.execute("ALTER TABLE jobs ADD COLUMN last_access REAL")
    if "artifact_sha256" not in columns:
        conn.execute("ALTER TABLE jobs ADD COLUMN artifact_sha256 TEXT")
    conn.execute("UPDATE jobs SET last_access=? WHERE last_access IS NULL", (now,))
    conn.execute("CREATE INDEX IF NOT EXISTS jobs_state_access ON jobs(state,last_access)")
    conn.execute("CREATE INDEX IF NOT EXISTS jobs_state_created ON jobs(state,created,id)")


def has_capacity(conn: sqlite3.Connection, maximum: int = MAX_STORED,
                 active: int = MAX_ACTIVE) -> bool:
    total, running = conn.execute("SELECT count(*), count(CASE WHEN state IN ('queued','running') THEN 1 END) FROM jobs").fetchone()
    return total < maximum and running < active


def expired_ids(conn: sqlite3.Connection, now: float,
                retention: float = CACHE_IDLE_SECONDS) -> list[str]:
    """Never evict active jobs or recently accessed terminal jobs."""
    return [row[0] for row in conn.execute(
        "SELECT id FROM jobs WHERE state IN ('ready','failed') AND last_access <= ? ORDER BY last_access,id",
        (now - retention,))]


def may_claim(conn: sqlite3.Connection, *, workers: int, stored_bytes: int,
              free_bytes: int, quota: int, reservation: int) -> bool:
    """Call within BEGIN IMMEDIATE; count all in-progress reservations."""
    running = conn.execute("SELECT count(*) FROM jobs WHERE state='running'").fetchone()[0]
    required = (running + 1) * reservation
    return running < workers and stored_bytes + required <= quota and free_bytes >= required


def next_queued(conn: sqlite3.Connection):
    """Select deterministically before doing filesystem quota work; caller holds the write transaction."""
    return conn.execute("SELECT * FROM jobs WHERE state='queued' ORDER BY created,id LIMIT 1").fetchone()

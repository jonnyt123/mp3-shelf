import sqlite3
import unittest

from worker_policy import CACHE_IDLE_SECONDS, expired_ids, has_capacity, migrate, may_claim, next_queued


class CachePolicyTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:')
        self.addCleanup(self.db.close)
        self.db.execute('CREATE TABLE jobs(id TEXT PRIMARY KEY,state TEXT,created REAL)')
        self.db.execute("INSERT INTO jobs VALUES ('legacy','ready',0)")
        self.now = 2 * CACHE_IDLE_SECONDS
        migrate(self.db, self.now)

    def insert(self, id, state, access):
        self.db.execute('INSERT INTO jobs(id,state,created,last_access) VALUES (?,?,?,?)', (id, state, 0, access))

    def test_migration_protects_existing_jobs(self):
        self.assertEqual(expired_ids(self.db, self.now), [])
        self.assertIsNone(self.db.execute("SELECT artifact_sha256 FROM jobs WHERE id='legacy'").fetchone()[0])
        self.db.execute("UPDATE jobs SET artifact_sha256=? WHERE id='legacy'", ("a" * 64,))
        migrate(self.db, self.now + 10)
        self.assertEqual(self.db.execute("SELECT artifact_sha256 FROM jobs WHERE id='legacy'").fetchone()[0], "a" * 64)
        self.assertEqual(self.db.execute("SELECT last_access FROM jobs WHERE id='legacy'").fetchone()[0], self.now)

    def test_only_idle_terminal_jobs_expire(self):
        self.insert('queued', 'queued', 0)
        self.insert('running', 'running', 0)
        self.insert('old', 'ready', self.now - CACHE_IDLE_SECONDS)
        self.insert('failed', 'failed', 0)
        self.insert('recent', 'ready', self.now - CACHE_IDLE_SECONDS + 1)
        self.assertEqual(expired_ids(self.db, self.now), ['failed', 'old'])
        self.db.execute("UPDATE jobs SET last_access=? WHERE id='old'", (self.now,))
        self.assertEqual(expired_ids(self.db, self.now), ['failed'])

    def test_next_queued_is_fifo_and_deterministic(self):
        self.assertIsNone(next_queued(self.db))
        self.insert("z", "queued", self.now)
        self.insert("a", "queued", self.now)
        self.insert("older", "queued", self.now)
        self.db.execute("UPDATE jobs SET created=-1 WHERE id='older'")
        self.assertEqual(next_queued(self.db)[0], "older")
        self.db.execute("UPDATE jobs SET state='running' WHERE id='older'")
        self.assertEqual(next_queued(self.db)[0], "a")
        self.db.execute("UPDATE jobs SET state='ready' WHERE id='a'")
        self.assertEqual(next_queued(self.db)[0], "z")
        self.db.execute("UPDATE jobs SET state='failed' WHERE id='z'")
        self.assertIsNone(next_queued(self.db))

    def test_parallel_storage_reservations(self):
        def allowed(stored=100, free=900):
            return may_claim(self.db, workers=2, stored_bytes=stored, free_bytes=free,
                             quota=1000, reservation=200)
        self.assertTrue(allowed())
        self.insert("running1", "running", self.now)
        self.assertTrue(allowed(stored=600, free=400))
        self.assertFalse(allowed(stored=601, free=400))
        self.assertFalse(allowed(stored=600, free=399))
        self.insert("running2", "running", self.now)
        self.assertFalse(allowed())

    def test_active_limit_separate_from_cache_capacity(self):
        for i in range(40):
            self.insert(str(i), 'ready', self.now)
        self.assertTrue(has_capacity(self.db, maximum=512, active=2))
        self.insert('q1', 'queued', self.now)
        self.assertTrue(has_capacity(self.db, maximum=512, active=2))
        self.insert('q2', 'running', self.now)
        self.assertFalse(has_capacity(self.db, maximum=512, active=2))
        self.assertFalse(has_capacity(self.db, maximum=43, active=32))


if __name__ == '__main__':
    unittest.main()

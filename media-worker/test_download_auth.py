import unittest
from download_auth import issue, permits, LIFETIME

TOKEN = "a" * 40
JOB = "12345678-1234-1234-1234-123456789abc"
PATH = "/v1/jobs/" + JOB + "/audio"
NOW = 1700000000


class DownloadAuthTests(unittest.TestCase):
    def test_scope_and_expiration(self):
        header = issue(TOKEN, JOB, NOW + LIFETIME)
        self.assertTrue(permits(header, TOKEN, "GET", PATH, NOW))
        self.assertFalse(permits(header, TOKEN, "DELETE", PATH, NOW))
        self.assertFalse(permits(header, TOKEN, "GET", PATH[:-6], NOW))
        self.assertFalse(permits(header, TOKEN, "GET", PATH + "?x=1", NOW))
        self.assertFalse(permits(header, TOKEN, "GET", PATH.replace("12345678", "22345678"), NOW))
        self.assertFalse(permits(header, "b" * 40, "GET", PATH, NOW))
        self.assertFalse(permits(header, TOKEN, "GET", PATH, NOW + LIFETIME))
        self.assertFalse(permits(issue(TOKEN, JOB, NOW + LIFETIME + 61), TOKEN, "GET", PATH, NOW))
        self.assertFalse(permits("Bearer " + TOKEN, TOKEN, "GET", PATH, NOW))
        self.assertFalse(permits(header + "x", TOKEN, "GET", PATH, NOW))
        self.assertNotIn(TOKEN, header)

    def test_fixed_cross_language_vector(self):
        self.assertEqual(issue(TOKEN, JOB, NOW + LIFETIME),
                         "ShelfDownload 1700086400." + EXPECTED)


# Stable protocol vector, independently checked with OpenSSL.
EXPECTED = "30f59e2df1b85d0c0bcaa6e2e9475ea4c733a2613b8da54b1dc8aac5e3ff83f4"

if __name__ == "__main__":
    unittest.main()

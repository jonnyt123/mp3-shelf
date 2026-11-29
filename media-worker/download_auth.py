"""Job-scoped download credentials. The shared admin token is never in a capability."""
import hashlib
import hmac
import re
import time
import uuid

LIFETIME = 24 * 60 * 60
CLOCK_SKEW = 60
PATH = re.compile(r"/v1/jobs/([0-9a-f-]{36})/audio")


def message(job_id: str, expires: int) -> bytes:
    return f"mp3-shelf-download-v1\nGET\n/v1/jobs/{job_id}/audio\n{expires}".encode("ascii")


def issue(token: str, job_id: str, expires: int) -> str:
    signature = hmac.new(token.encode("utf-8"), message(job_id, expires), hashlib.sha256).hexdigest()
    return f"ShelfDownload {expires}.{signature}"


def permits(header: str, token: str, method: str, path: str, now: int | None = None) -> bool:
    if method != "GET":
        return False
    route = PATH.fullmatch(path)
    credential = re.fullmatch(r"ShelfDownload ([0-9]{1,12})\.([0-9a-f]{64})", header)
    if not route or not credential:
        return False
    job = route[1]
    try:
        if str(uuid.UUID(job)) != job:
            return False
    except ValueError:
        return False
    expires = int(credential[1])
    now = int(time.time()) if now is None else now
    if not now < expires <= now + LIFETIME + CLOCK_SKEW:
        return False
    return hmac.compare_digest(header, issue(token, job, expires))

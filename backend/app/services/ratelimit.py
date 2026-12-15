"""A small per-IP limit for the public routes. One instance, so memory is enough."""

import time
from collections import defaultdict, deque

from fastapi import Request

from ..errors import AppError

_hits: dict[tuple[str, str], deque[float]] = defaultdict(deque)
WINDOW = 60.0


def limit(request: Request, bucket: str, per_minute: int) -> None:
    ip = request.client.host if request.client else "unknown"
    now = time.monotonic()
    hits = _hits[(bucket, ip)]
    while hits and now - hits[0] > WINDOW:
        hits.popleft()
    if len(hits) >= per_minute:
        raise AppError(429, "rate_limited", "Too many requests. Please wait a minute and try again.")
    hits.append(now)
    if len(_hits) > 10000:
        _hits.clear()


def reset() -> None:
    _hits.clear()

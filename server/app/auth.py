"""The admin PIN: uploads and changes need it, viewing doesn't."""
import hmac
import threading
import time
from collections import defaultdict, deque

from fastapi import HTTPException, Request

HEADER = "X-Admin-Pin"
MAX_FAILURES = 10  # wrong PINs from one address ...
WINDOW = 300  # ... within this many seconds locks that address out for the same time


class PinGuard:
    def __init__(self, pin: str):
        self.pin = pin
        self._failures: dict[str, deque[float]] = defaultdict(deque)
        self._lock = threading.Lock()

    @property
    def required(self) -> bool:
        return bool(self.pin)

    def _recent(self, client: str, now: float) -> deque[float]:
        q = self._failures[client]
        while q and now - q[0] > WINDOW:
            q.popleft()
        return q

    def is_admin(self, request: Request) -> bool:
        """Whether the request carries the right PIN (always true when no PIN is set).

        Raises 429 while the address is locked out, so guessing stays slow.
        """
        if not self.pin:
            return True
        given = request.headers.get(HEADER)
        if given is None:
            return False
        client = request.client.host if request.client else "?"
        now = time.monotonic()
        with self._lock:
            if len(self._recent(client, now)) >= MAX_FAILURES:
                raise HTTPException(429, "Too many wrong PINs. Try again in a few minutes.")
            if hmac.compare_digest(given.encode(), self.pin.encode()):
                return True
            self._failures[client].append(now)
            return False

    def require(self, request: Request) -> None:
        if not self.is_admin(request):
            raise HTTPException(401, "This needs the admin PIN")

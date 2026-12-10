"""The admin PIN: uploads and changes need it, viewing doesn't."""
import hashlib
import hmac
import threading
import time
from collections import defaultdict

from fastapi import HTTPException, Request

HEADER = "X-Admin-Pin"
MAX_FAILURES = 10  # different wrong PINs from one address ...
WINDOW = 300  # ... within this many seconds locks that address out for the same time


class PinGuard:
    def __init__(self, pin: str):
        self.pin = pin
        # Per address: each different wrong PIN (hashed) and when it was last tried.
        # The same wrong PIN sent again and again (a phone with an old PIN
        # saved, loading pages or uploading booth photos) counts once, so it
        # gets "wrong PIN" answers instead of locking the address out. Guessing
        # means trying different PINs, and that still gets locked out.
        self._failures: dict[str, dict[bytes, float]] = defaultdict(dict)
        self._lock = threading.Lock()

    @property
    def required(self) -> bool:
        return bool(self.pin)

    def _recent(self, client: str, now: float) -> dict[bytes, float]:
        tried = self._failures[client]
        for key in [k for k, t in tried.items() if now - t > WINDOW]:
            del tried[key]
        return tried

    def is_admin(self, request: Request) -> bool:
        """Whether the request carries the right PIN (always true when no PIN is set).

        Raises 429 while the address is locked out, so guessing stays slow.
        """
        if not self.pin:
            return True
        given = request.headers.get(HEADER)
        if given is None:
            return False
        return self.check(request, given)

    def check(self, request: Request, given: str) -> bool:
        """Whether given is the PIN, with the same lockout as the header check.

        Also used for PINs typed into a web page (the guest gallery and the
        live screen have their own PinGuard each).
        """
        if not self.pin:
            return True
        client = request.client.host if request.client else "?"
        now = time.monotonic()
        with self._lock:
            if len(self._recent(client, now)) >= MAX_FAILURES:
                raise HTTPException(429, "Too many wrong PINs. Try again in a few minutes.")
            if hmac.compare_digest(given.encode(), self.pin.encode()):
                return True
            self._failures[client][hashlib.sha256(given.encode()).digest()] = now
            return False

    def require(self, request: Request) -> None:
        if not self.is_admin(request):
            raise HTTPException(401, "This needs the admin PIN")

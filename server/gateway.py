"""Serve the verified read operations using one operator-configured session."""

import math
from collections.abc import Callable
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from pathlib import Path
from threading import Lock
from time import monotonic, sleep

import httpx
from fastapi import HTTPException

from client import XhsClient

REQUEST_INTERVAL = 1.0
RETRY_DELAY = 2.0
TRANSIENT_STATUSES = {502, 503, 504}


def retry_after_seconds(header: str, default: int) -> int:
    try:
        if header.isascii() and header.isdecimal():
            return min(2**53, max(1, int(header)))
        when = parsedate_to_datetime(header)
        return max(1, math.ceil((when - datetime.now(UTC)).total_seconds()))
    except (TypeError, ValueError, OverflowError):
        return default


class XhsGateway:
    def __init__(self, cookie_file: Path | None) -> None:
        self.cookie_file = cookie_file
        self.client: XhsClient | None = None
        self.lock = Lock()
        self.next_request_at = 0.0
        self.cooldown_until = 0.0
        self.session_expired = False
        self.access_denied = False

    def close(self) -> None:
        with self.lock:
            if self.client is not None:
                self.client.close()
                self.client = None

    def _session(self) -> XhsClient:
        if self.cookie_file is None:
            cookies = XhsClient.load_cookies()
        else:
            try:
                header = self.cookie_file.read_text(encoding="ascii").strip()
            except (OSError, UnicodeError):
                raise HTTPException(503, "cookie_unavailable") from None
            if "\n" in header:
                raise HTTPException(503, "cookie_unavailable")
            cookies = XhsClient.parse_cookie(header)

        if (
            not cookies.get("a1")
            or not cookies.get("web_session")
            or any(not value.isascii() or not value.isprintable() for value in cookies.values())
            or any(not key.isascii() or not key.isprintable() for key in cookies)
        ):
            raise HTTPException(503, "cookie_unavailable")

        if self.client is None or self.client.cookies != cookies:
            replacement = XhsClient(cookies)
            if self.client is not None:
                self.client.close()
            self.client = replacement
            self.session_expired = False
        if self.session_expired:
            raise HTTPException(503, "upstream_session_expired")
        return self.client

    def call(self, operation: Callable[[XhsClient], httpx.Response]) -> dict:
        if not self.lock.acquire(blocking=False):
            raise HTTPException(503, "upstream_busy", headers={"Retry-After": "1"})
        try:
            if self.access_denied:
                raise HTTPException(503, "upstream_access_denied")
            remaining = math.ceil(self.cooldown_until - monotonic())
            if remaining > 0:
                raise HTTPException(503, "upstream_cooldown", headers={"Retry-After": str(remaining)})
            return self._request(self._session(), operation)
        finally:
            self.lock.release()

    def _request(self, client: XhsClient, operation: Callable[[XhsClient], httpx.Response]) -> dict:
        for attempt in range(2):
            sleep(max(0.0, self.next_request_at - monotonic()))
            self.next_request_at = monotonic() + REQUEST_INTERVAL
            try:
                response = operation(client)
            except httpx.TransportError as error:
                if attempt:
                    status = 504 if isinstance(error, httpx.TimeoutException) else 502
                    raise HTTPException(status, "upstream_unavailable") from None
            else:
                if response.status_code not in TRANSIENT_STATUSES or "Retry-After" in response.headers:
                    return self._read_response(response)
                if attempt:
                    raise HTTPException(502, "upstream_unavailable")
            self.next_request_at = max(self.next_request_at, monotonic() + RETRY_DELAY)
        raise AssertionError("request loop must return or raise")

    def _read_response(self, response: httpx.Response) -> dict:
        status = response.status_code
        if status == 401:
            self.session_expired = True
            raise HTTPException(503, "upstream_session_expired")
        if status in {403, 406}:
            self.access_denied = True
            raise HTTPException(503, "upstream_access_denied")
        if status == 429 or (status in TRANSIENT_STATUSES and "Retry-After" in response.headers):
            seconds = retry_after_seconds(response.headers.get("Retry-After", ""), default=60)
            self.cooldown_until = monotonic() + seconds
            raise HTTPException(
                503, "upstream_cooldown", headers={"Retry-After": str(seconds)}
            )
        if not response.is_success:
            raise HTTPException(502, "upstream_error")

        try:
            envelope = response.json()
        except ValueError:
            raise HTTPException(502, "upstream_invalid_response") from None
        if not isinstance(envelope, dict):
            raise HTTPException(502, "upstream_invalid_response")
        code = envelope.get("code")
        if code == -101:
            self.session_expired = True
            raise HTTPException(503, "upstream_session_expired")
        if code == 300:
            self.access_denied = True
            raise HTTPException(503, "upstream_access_denied")
        if type(code) is not int or code != 0 or envelope.get("success") is False:
            raise HTTPException(502, "upstream_error")
        data = envelope.get("data")
        if not isinstance(data, dict):
            raise HTTPException(502, "upstream_invalid_response")
        return {"data": data}

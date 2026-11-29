"""Relay images and MP4 files through the private API."""

from tempfile import SpooledTemporaryFile
from threading import BoundedSemaphore
from time import monotonic

import httpx
from fastapi import HTTPException
from fastapi.responses import StreamingResponse
from starlette.background import BackgroundTask

from gateway import retry_after_seconds

MIB = 1024 * 1024
IMAGE_TYPES = {"image/jpeg", "image/png", "image/webp", "image/gif", "image/avif", "image/heic"}
CDN_DOMAINS = ("xhscdn.com", "xhsimg.com")
DOWNLOAD_SLOTS = BoundedSemaphore(4)


def cdn_url(raw: str) -> httpx.URL:
    try:
        url = httpx.URL(raw)
    except (httpx.InvalidURL, ValueError):
        raise HTTPException(422, "invalid_media_url") from None
    if (
        url.scheme != "https"
        or url.port not in (None, 443)
        or url.userinfo
        or url.fragment
        or not any(url.host.endswith("." + domain) for domain in CDN_DOMAINS)
    ):
        raise HTTPException(422, "invalid_media_url")
    return url


def relay(raw: str) -> StreamingResponse:
    url = cdn_url(raw)
    if not DOWNLOAD_SLOTS.acquire(blocking=False):
        raise HTTPException(503, "media_busy", headers={"Retry-After": "1"})

    file = SpooledTemporaryFile(max_size=MIB)
    try:
        try:
            mime, size = download(url, file)
        finally:
            DOWNLOAD_SLOTS.release()
        file.seek(0)
        return StreamingResponse(
            iter(lambda: file.read(64 * 1024), b""),
            media_type=mime,
            headers={"Content-Length": str(size), "X-Content-Type-Options": "nosniff"},
            background=BackgroundTask(file.close),
        )
    except BaseException:
        file.close()
        raise


def download(url: httpx.URL, file) -> tuple[str, int]:
    deadline = monotonic() + 30
    try:
        with httpx.stream(
            "GET", url, follow_redirects=False, timeout=8, headers={"Accept-Encoding": "identity"}
        ) as response:
            if response.status_code == 429 or (
                response.status_code == 503 and "Retry-After" in response.headers
            ):
                delay = retry_after_seconds(response.headers.get("Retry-After", ""), default=60)
                raise HTTPException(503, "media_unavailable", headers={"Retry-After": str(delay)})
            if response.status_code != 200:
                raise HTTPException(502, "media_unavailable")
            mime = response.headers.get("Content-Type", "").partition(";")[0].strip().lower()
            if mime in IMAGE_TYPES:
                limit = 12 * MIB
            elif mime == "video/mp4":
                limit = 48 * MIB
            else:
                raise HTTPException(415, "unsupported_media")

            length = response.headers.get("Content-Length", "")
            if length.isascii() and length.isdecimal() and (len(length) > 10 or int(length) > limit):
                raise HTTPException(413, "media_too_large")
            if response.headers.get("Content-Encoding", "identity").lower() != "identity":
                raise HTTPException(502, "media_unavailable")
            size = 0
            for chunk in response.iter_raw(chunk_size=64 * 1024):
                if monotonic() > deadline:
                    raise HTTPException(504, "media_unavailable")
                size += len(chunk)
                if size > limit:
                    raise HTTPException(413, "media_too_large")
                file.write(chunk)
            if size == 0:
                raise HTTPException(502, "media_unavailable")
            return mime, size
    except httpx.TimeoutException:
        raise HTTPException(504, "media_unavailable") from None
    except httpx.TransportError:
        raise HTTPException(502, "media_unavailable") from None

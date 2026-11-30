"""Adapt TikHub's public Rednote data to the private proxy's response format."""

import json
import logging
import re

import httpx
from fastapi import HTTPException

from gateway import retry_after_seconds
from media import cdn_url

APP_V2 = "https://api.tikhub.io/api/v1/xiaohongshu/app_v2"
logger = logging.getLogger("uvicorn.error")


def _shape(value) -> str:
    if isinstance(value, dict):
        fields = [key for key in value if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,31}", key)]
        return ",".join(sorted(fields)[:24]) or "empty object"
    return type(value).__name__


def request_data(endpoint: str, api_key: str, params: dict) -> dict | list:
    if not 1 <= len(api_key) <= 512 or any(not 33 <= ord(char) <= 126 for char in api_key):
        raise HTTPException(422, "tikhub_invalid_key")
    try:
        response = httpx.get(
            f"{APP_V2}/{endpoint}",
            headers={"Authorization": f"Bearer {api_key}"},
            params=params,
            timeout=40,
            follow_redirects=False,
        )
    except httpx.TimeoutException as error:
        logger.warning("TikHub %s transport: %s", endpoint, type(error).__name__)
        raise HTTPException(504, "tikhub_timeout") from None
    except httpx.TransportError as error:
        logger.warning("TikHub %s transport: %s", endpoint, type(error).__name__)
        raise HTTPException(502, "tikhub_network_error") from None

    if response.status_code != 200:
        logger.warning("TikHub %s returned HTTP %d", endpoint, response.status_code)

    if response.status_code in {401, 403}:
        raise HTTPException(403, "tikhub_key_rejected")
    if response.status_code == 402:
        raise HTTPException(402, "tikhub_insufficient_balance")
    if response.status_code == 429:
        delay = retry_after_seconds(response.headers.get("Retry-After", ""), default=60)
        raise HTTPException(503, "tikhub_rate_limited", headers={"Retry-After": str(delay)})
    if response.status_code == 404:
        raise HTTPException(404, "tikhub_content_unavailable")
    if response.status_code != 200:
        raise HTTPException(502, f"tikhub_http_{response.status_code}")

    try:
        envelope = response.json()
    except ValueError:
        logger.warning("TikHub %s returned a non-JSON response", endpoint)
        raise HTTPException(502, "tikhub_invalid_json") from None
    if not isinstance(envelope, dict) or envelope.get("code") != 200:
        logger.warning("TikHub %s unexpected response envelope: %s", endpoint, _shape(envelope))
        raise HTTPException(502, "tikhub_invalid_response")
    data = envelope.get("data")
    if isinstance(data, dict):
        if data.get("success") is False or data.get("code") not in (None, 0, 200):
            raise HTTPException(404, "tikhub_content_unavailable")
        if "data" in data:
            data = data["data"]
    if not isinstance(data, (dict, list)):
        logger.warning("TikHub %s unexpected data: %s", endpoint, _shape(data))
        raise HTTPException(502, "tikhub_invalid_response")
    return data


def _comment_cursor(raw: str) -> tuple[str, int, str]:
    if not raw:
        return "", 0, "UNFOLDED"
    try:
        values = json.loads(raw)
    except ValueError:
        raise HTTPException(422, "invalid_parameters") from None
    if (
        not isinstance(values, list) or len(values) != 3
        or not isinstance(values[0], str) or not 1 <= len(values[0]) <= 1024
        or type(values[1]) is not int or not 0 <= values[1] <= 2**31 - 1
        or values[2] not in ("UNFOLDED", "FOLDED")
    ):
        raise HTTPException(422, "invalid_parameters")
    return tuple(values)


def _comment(item: dict, *, include_replies: bool = True) -> dict | None:
    if not isinstance(item, dict):
        return None
    identifier = item.get("id") or item.get("comment_id")
    content = item.get("content")
    if not isinstance(identifier, str) or not identifier or not isinstance(content, str):
        return None

    result = {"id": identifier, "content": content}
    author = item.get("user_info") or item.get("user")
    if isinstance(author, dict):
        result["user_info"] = {
            name: value for name in ("nickname", "nick_name", "avatar", "image")
            if isinstance(value := author.get(name), str)
        }
    for key in ("ip_location", "like_count", "sub_comment_count"):
        if type(value := item.get(key)) in (str, int):
            result[key] = str(value)
    if type(created := item.get("create_time")) is int:
        result["create_time"] = created
    if isinstance(tags := item.get("show_tags"), list):
        result["show_tags"] = [tag for tag in tags if isinstance(tag, str)]
    if include_replies and isinstance(replies := item.get("sub_comments"), list):
        result["sub_comments"] = [
            reply for entry in replies if (reply := _comment(entry, include_replies=False)) is not None
        ]
    return result


def comments(api_key: str, note_id: str, cursor: str) -> dict:
    position = _comment_cursor(cursor)
    upstream_cursor, index, area = position
    data = request_data("get_note_comments", api_key, {
        "note_id": note_id, "cursor": upstream_cursor, "index": index,
        "pageArea": area, "sort_strategy": "latest_v2",
    })
    if not isinstance(data, dict):
        logger.warning("TikHub comments page is %s", _shape(data))
        raise HTTPException(502, "tikhub_invalid_comments")
    entries = data.get("comments")
    if entries is None:
        entries = data.get("comment_list")
    if not isinstance(entries, list):
        logger.warning("TikHub comments page missing list. Fields: %s", _shape(data))
        raise HTTPException(502, "tikhub_invalid_comments")
    normalized = [item for entry in entries if (item := _comment(entry)) is not None]
    if entries and not normalized:
        logger.warning("TikHub comments could not be decoded. Item fields: %s", _shape(entries[0]))
        raise HTTPException(502, "tikhub_invalid_comments")

    next_position = (
        data.get("cursor"), data.get("index"), data.get("pageArea", data.get("page_area", area)),
    )
    next_cursor = ""
    pagination_issue = None
    if data.get("has_more") not in (False, 0) and next_position[0] and next_position != position:
        encoded = json.dumps(next_position, separators=(",", ":"), ensure_ascii=False)
        try:
            _comment_cursor(encoded)
        except HTTPException:
            logger.warning("TikHub comments cursor fields have types %s",
                           ",".join(type(part).__name__ for part in next_position))
            pagination_issue = "tikhub_invalid_comment_cursor"
        else:
            next_cursor = encoded
    return {"data": {
        "comments": normalized, "cursor": next_cursor, "has_more": bool(next_cursor),
        "pagination_issue": pagination_issue,
    }}


def video(api_key: str, note_id: str) -> dict:
    data = request_data("get_video_note_detail", api_key, {"note_id": note_id})
    if isinstance(data, dict):
        notes = data.get("items") or data.get("notes") or [data]
    else:
        notes = data
    sources = []
    for entry in notes if isinstance(notes, list) else []:
        if not isinstance(entry, dict):
            continue
        card = entry.get("note_card", entry)
        if not isinstance(card, dict):
            continue
        identifier = card.get("note_id") or card.get("id") or entry.get("id")
        if identifier != note_id:
            continue
        video_info = card.get("video_info_v2") or card.get("video")
        media = video_info.get("media") if isinstance(video_info, dict) else None
        streams = media.get("stream") if isinstance(media, dict) else None
        if isinstance(streams, dict):
            for codec in ("h264", "h265"):
                variants = streams.get(codec)
                for source in variants if isinstance(variants, list) else []:
                    if not isinstance(source, dict):
                        continue
                    sources.append(source.get("master_url"))
                    if isinstance(backups := source.get("backup_urls"), list):
                        sources.extend(backups)
        sources.extend((card.get("video_url"), card.get("play_url")))
    for raw in sources:
        if not isinstance(raw, str):
            continue
        if raw.startswith("http://"):
            raw = "https://" + raw[len("http://"):]
        try:
            return {"data": {"url": str(cdn_url(raw))}}
        except HTTPException:
            continue
    raise HTTPException(404, "tikhub_video_unavailable")

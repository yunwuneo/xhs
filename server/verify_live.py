"""Exercise the private proxy against the configured real account without logging account data."""

import os
from pathlib import Path
from secrets import token_hex
from tempfile import TemporaryDirectory

from fastapi.testclient import TestClient

from app import app
from client import XhsClient


class CheckFailed(Exception):
    pass


def run(client: TestClient) -> bool:
    failed = False

    def check(label, path, *, params=None, validate=lambda data: True, media=None, session=None):
        nonlocal failed
        response = client.post(path, json={"cookies": session}) if session else client.get(path, params=params)
        if response.status_code != 200:
            detail = response.json().get("detail", "")
            if detail in {"upstream_access_denied", "upstream_cooldown"}:
                raise CheckFailed(f"{label}: HTTP {response.status_code} {detail}; stopped upstream testing")
            print(f"FAIL {label}: HTTP {response.status_code} {detail}")
            failed = True
            return {}
        if media:
            valid = response.headers.get('content-type', '').startswith(media) and bool(response.content)
            data = {}
        else:
            data = response.json()['data']
            valid = validate(data)
        print(f"{'PASS' if valid else 'FAIL'} {label}")
        failed |= not valid
        return data

    def entries(data):
        return [item for item in data.get('items', []) if item.get('note_card')]

    def note_link(item):
        return f"/v1/notes/{item['id']}", {'xsec_token': item['xsec_token']}

    def card(item):
        return item.get('note_card') or {}

    def image_url(image):
        urls = [image.get('url_default'), image.get('url'), image.get('url_pre')]
        urls.extend(variant.get('url') for variant in image.get('info_list') or [])
        return next((url.replace('http://', 'https://', 1) for url in urls if url), None)

    def signed_in(data):
        return data.get("guest") is False and bool(data.get("user_id"))

    session = XhsClient.load_cookies()
    if not session.get("a1") or not session.get("web_session"):
        raise CheckFailed("configure a signed-in account in server/.env")
    account = check("app session import", "/v1/session", session=session, validate=signed_in)
    if not signed_in(account):
        return False
    account = check("signed-in account", "/v1/me", validate=signed_in)
    if not signed_in(account):
        return False
    feed = check('recommendations', '/v1/feed', validate=entries)
    if feed.get('cursor_score'):
        check('recommendations next page', '/v1/feed', params={
            'cursor_score': feed['cursor_score'], 'note_index': feed.get('note_index', len(feed.get('items', []))),
        }, validate=entries)
    else:
        print('SKIP recommendations next page: no cursor')
        failed = True
    search = check('search', '/v1/search', params={'q': '咖啡'}, validate=entries)
    candidates = [item for item in entries(feed) + entries(search) if item.get('id') and item.get('xsec_token')]
    note = next((item for item in candidates if card(item).get('type') != 'video'), None)
    if not note:
        raise CheckFailed('no accessible photo note')
    path, params = note_link(note)
    detail = check('photo note detail', path, params=params, validate=entries)
    comment_path, comment_params = f"{path}/comments", params
    images = [image for item in entries(detail) for image in card(item).get('image_list') or []]
    urls = [url for image in images + [card(note).get('cover') or {}] if (url := image_url(image))]
    if urls:
        check('image relay', '/v1/media', params={'url': urls[0]}, media='image/')
    else:
        print('SKIP image relay: no source')
        failed = True

    video = next((item for item in candidates if card(item).get('type') == 'video'), None)
    video_detail = {}
    if video:
        path, params = note_link(video)
        video_detail = check('video note detail', path, params=params, validate=entries)
    for item in entries(video_detail):
        formats = (((card(item).get('video') or {}).get('media') or {}).get('stream') or {})
        sources = (formats.get('h264') or []) + (formats.get('h265') or [])
        urls = [
            url
            for source in sources
            for url in [source.get("master_url"), *(source.get("backup_urls") or [])]
            if url
        ]
        if urls:
            check('MP4 relay', '/v1/media', params={'url': urls[0].replace('http://', 'https://', 1)}, media='video/mp4')
            break
    else:
        print('SKIP MP4 relay: no direct source')
    comments = check("comments", comment_path, params=comment_params,
                     validate=lambda data: isinstance(data.get("comments"), list))
    if comments.get("has_more") and comments.get("cursor"):
        check("comments next page", comment_path, params={**comment_params, "cursor": comments["cursor"]},
              validate=lambda data: isinstance(data.get("comments"), list))
    return not failed


if __name__ == '__main__':
    token = token_hex(32)
    os.environ.pop('XHS_PROXY_TOKEN_FILE', None)
    os.environ['XHS_PROXY_TOKEN'] = token
    with TemporaryDirectory() as tmp:
        os.environ['XHS_COOKIE_FILE'] = str(Path(tmp) / 'session')
        os.environ['XHS_APP_LOGIN_ENABLED'] = '1'
        with TestClient(app, headers={'Authorization': f'Bearer {token}'}) as client:
            try:
                raise SystemExit(0 if run(client) else 1)
            except CheckFailed as error:
                print(f'FAIL {error}')
                raise SystemExit(1) from None

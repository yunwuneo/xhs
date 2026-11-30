import json
import os
import unittest
from collections import deque
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import httpx
from xhshow import Xhshow

from app import app
from client import XhsClient


class ProxyTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.cookie_file = self.root / "cookie"
        self.token_file = self.root / "token"
        self.token_file.write_text("offline-test-token".ljust(32, "-"))
        self.auth = {"Authorization": f"Bearer {self.token_file.read_text()}"}
        self.a1 = Xhshow().generate_a1()
        self.set_cookie("initial")
        self.enterContext(patch.dict(os.environ, {
            "XHS_COOKIE_FILE": str(self.cookie_file),
            "XHS_PROXY_TOKEN_FILE": str(self.token_file),
            "XHS_APP_LOGIN_ENABLED": "1",
            "XHS_COMMENTS_ENABLED": "1",
        }))

        self.responses = deque()
        self.requests = []
        self.now = 0.0
        self.enterContext(patch("gateway.monotonic", side_effect=lambda: self.now))
        self.enterContext(patch("gateway.sleep", side_effect=self.advance))

        original_init = XhsClient.__init__

        def init_with_mock_transport(client, cookies):
            original_init(client, cookies)
            original = client.http
            client.http = httpx.Client(
                base_url=original.base_url,
                headers=original.headers,
                transport=httpx.MockTransport(self.upstream),
            )
            original.close()

        self.enterContext(patch.object(XhsClient, "__init__", init_with_mock_transport))
        await self.enterAsyncContext(app.router.lifespan_context(app))
        self.http = await self.enterAsyncContext(httpx.AsyncClient(
            base_url="http://proxy.test", transport=httpx.ASGITransport(app=app)
        ))

    def advance(self, seconds: float) -> None:
        self.now += seconds

    def set_cookie(self, session: str) -> None:
        replacement = self.root / "cookie.next"
        replacement.write_text(f"a1={self.a1}; web_session={session}\n")
        replacement.replace(self.cookie_file)

    def upstream(self, request: httpx.Request) -> httpx.Response:
        self.requests.append((self.now, request))
        response = self.responses.popleft()
        if isinstance(response, Exception):
            raise response
        return response

    def success(self, data: dict) -> None:
        self.responses.append(httpx.Response(200, json={"code": 0, "data": data}))

    async def get(self, path: str, **kwargs) -> httpx.Response:
        return await self.http.get(path, headers=self.auth, **kwargs)

    async def test_health_authentication_and_sensitive_validation_errors(self) -> None:
        self.assertEqual((await self.http.get("/healthz")).json(), {"status": "ok"})
        for path in ("/v1/me", "/v1/feed", "/v1/notes/a", "/v1/search"):
            response = await self.http.get(path)
            self.assertEqual(response.status_code, 401)
            self.assertEqual(response.headers["WWW-Authenticate"], "Bearer")
            self.assertEqual(response.headers["Cache-Control"], "no-store")
        response = await self.http.get("/v1/me", headers={"Authorization": "Bearer wrong"})
        self.assertEqual(response.status_code, 401)
        response = await self.get("/v1/notes/a", params={"xsec_token": "secret" * 400})
        self.assertEqual(response.status_code, 422)
        self.assertEqual(response.json(), {"detail": "invalid_parameters"})
        self.assertEqual(self.requests, [])

    async def test_read_routes_pass_pagination_and_sign_the_configured_session(self) -> None:
        for _ in range(5):
            self.success({"items": []})
        responses = [
            await self.get("/v1/me"),
            await self.get(
                "/v1/feed",
                params={"cursor_score": "123", "note_index": 5, "category": "homefeed.travel_v3"},
            ),
            await self.get("/v1/notes/abc", params={"xsec_token": "from-feed"}),
            await self.get(
                "/v1/notes/abc/comments",
                params={"xsec_token": "from-feed", "cursor": "c1"},
            ),
            await self.get(
                "/v1/search",
                params={"q": " 咖啡 ", "page": 2, "sort": "time_descending", "note_type": 2},
            ),
        ]
        for response in responses:
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.json(), {"data": {"items": []}})
        self.assertEqual([time for time, _ in self.requests], [0.0, 1.0, 2.0, 3.0, 4.0])
        me, feed, note, comments, search = (request for _, request in self.requests)
        self.assertEqual([request.url.path for request in (me, feed, note, comments, search)], [
            "/api/sns/web/v2/user/me",
            "/api/sns/web/v1/homefeed",
            "/api/sns/web/v1/feed",
            "/api/sns/web/v2/comment/page",
            "/api/sns/web/v1/search/notes",
        ])
        for request in (me, feed, note, comments, search):
            self.assertIn("web_session=initial", request.headers["Cookie"])
            self.assertIn("x-s", request.headers)
        self.assertEqual(json.loads(feed.content)["cursor_score"], "123")
        self.assertEqual(json.loads(feed.content)["note_index"], 5)
        self.assertEqual(json.loads(feed.content)["category"], "homefeed.travel_v3")
        self.assertEqual(json.loads(note.content)["xsec_token"], "from-feed")
        self.assertEqual(comments.url.params["note_id"], "abc")
        self.assertEqual(comments.url.params["cursor"], "c1")
        self.assertEqual(comments.url.params["xsec_token"], "from-feed")
        self.assertIn("image_formats=jpg,webp,avif", comments.url.query.decode("ascii"))
        self.assertEqual(json.loads(search.content)["keyword"], "咖啡")
        self.assertEqual(json.loads(search.content)["page"], 2)
        self.assertEqual(json.loads(search.content)["sort"], "time_descending")
        self.assertEqual(json.loads(search.content)["note_type"], 2)

    async def test_native_comments_query_matches_xhshow_signature_encoding(self) -> None:
        self.success({"comments": [], "cursor": "", "has_more": False})
        token = "AB+1/2=="
        response = await self.get(
            "/v1/notes/abc/comments",
            params={"xsec_token": token, "cursor": "cur=1"},
        )
        self.assertEqual(response.status_code, 200)
        request = self.requests[-1][1]
        expected_params = {
            "note_id": "abc",
            "cursor": "cur=1",
            "top_comment_id": "",
            "image_formats": "jpg,webp,avif",
            "xsec_token": token,
        }
        expected_signed_uri = Xhshow()._build_content_string(
            "GET", "/api/sns/web/v2/comment/page", expected_params
        )
        self.assertEqual(request.url.raw_path.decode("ascii"), expected_signed_uri)
        self.assertIn("image_formats=jpg,webp,avif", request.url.query.decode("ascii"))
        self.assertIn("xsec_token=AB%2B1%2F2%3D%3D", request.url.query.decode("ascii"))

    async def test_cookie_replacement_recovers_an_expired_session(self) -> None:
        self.responses.append(httpx.Response(200, json={"code": -101}))
        self.assertEqual((await self.get("/v1/feed")).json()["detail"], "upstream_session_expired")
        self.assertEqual((await self.get("/v1/me")).status_code, 503)
        self.cookie_file.unlink()
        self.assertEqual((await self.get("/v1/me")).json()["detail"], "cookie_unavailable")
        self.assertEqual(len(self.requests), 1)

        self.set_cookie("replacement")
        self.success({"nickname": "test"})
        self.assertEqual((await self.get("/v1/me")).json(), {"data": {"nickname": "test"}})
        self.assertIn("web_session=replacement", self.requests[-1][1].headers["Cookie"])

    async def test_app_session_requires_auth_and_persists_only_verified_accounts(self) -> None:
        body = {"cookies": {"a1": self.a1, "web_session": "app-session"}}
        self.assertEqual((await self.http.post("/v1/session", json=body)).status_code, 401)
        self.assertEqual((await self.get("/v1/session")).status_code, 204)
        with patch.object(app.state.gateway, "app_login_enabled", False):
            self.assertEqual((await self.get("/v1/session")).json(), {"detail": "app_login_disabled"})
            self.assertEqual((await self.http.post("/v1/session", headers=self.auth, json=body)).status_code, 403)
        self.assertEqual(self.requests, [])

        self.success({"guest": True, "user_id": "guest-id"})
        result = await self.http.post("/v1/session", headers=self.auth, json=body)
        self.assertEqual(result.status_code, 422)
        self.assertEqual(result.json(), {"detail": "invalid_session"})
        self.assertIn("web_session=initial", self.cookie_file.read_text())

        self.responses.append(httpx.Response(200, json={"code": -101}))
        result = await self.http.post("/v1/session", headers=self.auth, json=body)
        self.assertEqual(result.json(), {"detail": "invalid_session"})
        self.success({"nickname": "original"})
        self.assertEqual((await self.get("/v1/me")).status_code, 200)
        self.assertIn("web_session=initial", self.requests[-1][1].headers["Cookie"])

        self.responses.append(httpx.Response(200, json={"code": -101}))
        self.assertEqual((await self.get("/v1/me")).json(), {"detail": "upstream_session_expired"})
        self.success({"guest": False, "user_id": "account-id", "nickname": "verified"})
        result = await self.http.post("/v1/session", headers=self.auth, json=body)
        self.assertEqual(result.status_code, 200)
        self.assertIn("web_session=app-session", self.cookie_file.read_text())
        self.assertEqual(self.cookie_file.stat().st_mode & 0o777, 0o600)
        self.success({"items": []})
        self.assertEqual((await self.get("/v1/feed")).status_code, 200)
        self.assertIn("web_session=app-session", self.requests[-1][1].headers["Cookie"])

    async def test_access_denial_stops_requests_even_after_cookie_update(self) -> None:
        self.responses.append(httpx.Response(406))
        self.assertEqual((await self.get("/v1/feed")).json()["detail"], "upstream_access_denied")
        self.set_cookie("replacement")
        self.assertEqual((await self.get("/v1/me")).json()["detail"], "upstream_access_denied")
        response = await self.http.post("/v1/session", headers=self.auth, json={
            "cookies": {"a1": self.a1, "web_session": "app-session"}
        })
        self.assertEqual(response.json()["detail"], "upstream_access_denied")
        self.assertEqual(len(self.requests), 1)

    async def test_disabled_comments_do_not_contact_upstream_or_block_details(self) -> None:
        params = {"xsec_token": "test"}
        with patch.object(app.state, "comments_enabled", False):
            response = await self.get("/v1/notes/note-id/comments", params=params)
            self.assertEqual(response.status_code, 503)
            self.assertEqual(response.json(), {"detail": "comments_unavailable"})
            self.assertEqual(self.requests, [])

            self.success({"items": []})
            self.assertEqual((await self.get("/v1/notes/note-id", params=params)).status_code, 200)
            self.assertEqual(len(self.requests), 1)

    async def test_tikhub_comments_use_separate_key_and_preserve_pagination(self) -> None:
        path = "/v1/notes/abc/comments"
        headers = {**self.auth, "X-TikHub-API-Key": "test-tikhub-key"}
        response = await self.http.get(path, headers={"X-TikHub-API-Key": "test-tikhub-key"})
        self.assertEqual(response.status_code, 401)

        first = httpx.Response(200, json={"code": 200, "data": {"code": 0, "data": {
            "comments": [{"id": "comment-1", "content": "test", "user_info": {"nickname": "reader"}}],
            "cursor": "cursor+1", "index": 11, "pageArea": "FOLDED", "has_more": True,
        }}})
        second = httpx.Response(200, json={"code": 200, "data": {
            "comments": [{"comment_id": "comment-2", "content": "next"}], "has_more": False,
        }})
        with (patch.object(app.state, "comments_enabled", False),
              patch.object(app.state.gateway, "access_denied", True),
              patch("tikhub.httpx.get", side_effect=[first, second]) as fetch):
            result = (await self.http.get(path, headers=headers)).json()["data"]
            self.assertEqual(result["comments"][0]["user_info"]["nickname"], "reader")
            self.assertTrue(result["has_more"])
            response = await self.http.get(path, headers=headers, params={"cursor": result["cursor"]})
            self.assertEqual(response.json()["data"]["comments"][0]["id"], "comment-2")
            self.assertFalse(response.json()["data"]["has_more"])
            invalid = await self.http.get(path, headers=headers, params={"cursor": "invalid"})
            self.assertEqual(invalid.status_code, 422)
            self.assertEqual(fetch.call_count, 2)
        self.assertEqual(self.requests, [])
        first_request, next_request = fetch.call_args_list
        self.assertEqual(first_request.args[0], "https://api.tikhub.io/api/v1/xiaohongshu/app_v2/get_note_comments")
        self.assertEqual(first_request.kwargs["headers"], {"Authorization": "Bearer test-tikhub-key"})
        self.assertFalse(first_request.kwargs["follow_redirects"])
        self.assertEqual(next_request.kwargs["params"], {
            "note_id": "abc", "cursor": "cursor+1", "index": 11,
            "pageArea": "FOLDED", "sort_strategy": "latest_v2",
        })

    async def test_tikhub_exposes_http_status_and_keeps_comments_without_index(self) -> None:
        headers = {**self.auth, "X-TikHub-API-Key": "test-tikhub-key"}
        path = "/v1/notes/abc/comments"
        partial = httpx.Response(200, json={"code": 200, "data": {"data": {
            "comments": [{"id": "comment-1", "content": "available"}],
            "cursor": "next", "has_more": True,
        }}})
        with patch("tikhub.httpx.get", side_effect=[httpx.Response(400), partial]):
            failed = await self.http.get(path, headers=headers)
            self.assertEqual(failed.json(), {"detail": "tikhub_http_400"})
            response = await self.http.get(path, headers=headers)
            self.assertEqual(response.status_code, 200)
            data = response.json()["data"]
            self.assertEqual(data["comments"][0]["content"], "available")
            self.assertFalse(data["has_more"])
            self.assertEqual(data["pagination_issue"], "tikhub_invalid_comment_cursor")

    async def test_tikhub_video_returns_only_a_source_for_the_requested_note(self) -> None:
        response = httpx.Response(200, json={"code": 200, "data": {"data": [
            {"id": "other", "video_url": "https://cdn.xhscdn.com/other.mp4"},
            {"id": "abc", "video_info_v2": {"media": {"stream": {"h264": [{
                "master_url": "https://untrusted.test/rejected.mp4",
                "backup_urls": ["http://video.xhscdn.com/expected.mp4"],
            }]}}}},
        ]}})
        with patch("tikhub.httpx.get", side_effect=[response, httpx.Response(402)]) as fetch:
            headers = {**self.auth, "X-TikHub-API-Key": "test-tikhub-key"}
            result = await self.http.get("/v1/notes/abc/video", headers=headers)
            self.assertEqual(result.json(), {"data": {"url": "https://video.xhscdn.com/expected.mp4"}})
            result = await self.http.get("/v1/notes/abc/video", headers=headers)
            self.assertEqual(result.status_code, 402)
            self.assertEqual(result.json(), {"detail": "tikhub_insufficient_balance"})
            self.assertEqual(fetch.call_count, 2)
        self.assertEqual(self.requests, [])

    async def test_rate_limit_is_shared_across_routes(self) -> None:
        self.responses.append(httpx.Response(429, headers={"Retry-After": "12"}))
        response = await self.get("/v1/feed")
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.headers["Retry-After"], "12")
        self.advance(5.5)
        response = await self.get("/v1/me")
        self.assertEqual(response.headers["Retry-After"], "7")
        self.assertEqual(len(self.requests), 1)

        self.advance(7)
        self.success({"items": []})
        self.assertEqual((await self.get("/v1/feed")).status_code, 200)

    async def test_retry_is_bounded_and_does_not_expose_upstream_errors(self) -> None:
        self.responses.extend([
            httpx.ReadTimeout("private upstream request"),
            httpx.Response(502, text="private upstream response"),
        ])
        response = await self.get("/v1/feed")
        self.assertEqual(response.status_code, 502)
        self.assertEqual(response.json(), {"detail": "upstream_unavailable"})
        self.assertEqual([time for time, _ in self.requests], [0.0, 2.0])

    async def test_busy_session_does_not_start_another_request(self) -> None:
        with app.state.gateway.lock:
            response = await self.get("/v1/me")
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json(), {"detail": "upstream_busy"})
        self.assertEqual(response.headers["Retry-After"], "1")
        self.assertEqual(self.requests, [])

    async def test_media_rejects_untrusted_origins_before_fetching(self) -> None:
        with patch("media.httpx.stream") as stream:
            response = await self.http.get(
                "/v1/media", params={"url": "https://photo.xhscdn.com/example.jpg"}
            )
            self.assertEqual(response.status_code, 401)
            for url in (
                "http://photo.xhscdn.com/example.jpg",
                "https://photo.xhscdn.com.example.org/example.jpg",
                "https://127.0.0.1/example.jpg",
                "https://user@photo.xhscdn.com/example.jpg",
                "https://photo.xhscdn.com:8443/example.jpg",
            ):
                with self.subTest(url=url):
                    response = await self.get("/v1/media", params={"url": url})
                    self.assertEqual(response.status_code, 422)
            stream.assert_not_called()

    async def test_media_forwards_only_supported_bounded_files_without_credentials(self) -> None:
        params = {"url": "https://photo.xhscdn.com/example.jpg?key=one+two"}
        blob = b"demo-media"
        fixtures = deque([
            httpx.Response(200, headers={"Content-Type": "image/jpeg"}, stream=httpx.ByteStream(blob)),
            httpx.Response(200, headers={"Content-Type": "image/jpeg", "Content-Length": str(13 * 1024 * 1024)}),
            httpx.Response(200, headers={"Content-Type": "text/html"}),
            httpx.Response(302, headers={"Location": "https://127.0.0.1/"}),
        ])

        def cdn(request):
            self.assertEqual(str(request.url), params["url"])
            self.assertNotIn("Cookie", request.headers)
            self.assertNotIn("Authorization", request.headers)
            return fixtures.popleft()

        @contextmanager
        def mock_stream(method, url, **options):
            with httpx.Client(transport=httpx.MockTransport(cdn)) as client:
                with client.stream(method, url, **options) as response:
                    yield response

        with patch("media.httpx.stream", side_effect=mock_stream):
            response = await self.get("/v1/media", params=params)
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.content, blob)
            self.assertEqual(response.headers["Content-Type"], "image/jpeg")
            self.assertEqual(response.headers["Cache-Control"], "no-store")
            for expected in (413, 415, 502):
                self.assertEqual((await self.get("/v1/media", params=params)).status_code, expected)
        self.assertEqual(self.requests, [])

"""小红书 Web API 签名请求客户端。

签名由 xhshow 库生成，本模块只负责 Cookie 管理和请求收发。
iOS 客户端将来只跟自建服务端通信，本文件即服务端代理的雏形。
"""

import os
from urllib.parse import quote

import httpx
from dotenv import load_dotenv
from xhshow import Xhshow

BASE_URL = "https://edith.xiaohongshu.com"

DEFAULT_UA = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/131.0.0.0 Safari/537.36"
)

class XhsClient:
    def __init__(self, cookies: dict[str, str] | None = None) -> None:
        self.signer = Xhshow()
        self.cookies = dict(cookies) if cookies is not None else self.load_cookies()
        if not self.cookies.get("a1"):
            # 未配置时生成一个 a1 以保证签名流程可运行；
            # 正式使用务必通过 .env 固定小号的 a1，不要每次随机生成
            self.cookies["a1"] = self.signer.generate_a1()
        self.http = httpx.Client(
            base_url=BASE_URL,
            timeout=15.0,
            headers={
                "User-Agent": DEFAULT_UA,
                "Origin": "https://www.xiaohongshu.com",
                "Referer": "https://www.xiaohongshu.com/",
            },
        )

    @staticmethod
    def parse_cookie(header: str) -> dict[str, str]:
        cookies: dict[str, str] = {}
        for part in header.split(";"):
            key, separator, value = part.partition("=")
            if separator and key.strip():
                cookies[key.strip()] = value.strip()
        return cookies

    @classmethod
    def load_cookies(cls) -> dict[str, str]:
        load_dotenv()
        full = cls.parse_cookie(os.environ.get("XHS_COOKIE", ""))
        if full:
            return full
        cookies = {}
        a1 = os.environ.get("XHS_A1", "").strip()
        web_session = os.environ.get("XHS_WEB_SESSION", "").strip()
        if a1:
            cookies["a1"] = a1
        if web_session:
            cookies["web_session"] = web_session
        return cookies

    @property
    def logged_in(self) -> bool:
        return bool(self.cookies.get("a1") and self.cookies.get("web_session"))

    def close(self) -> None:
        self.http.close()

    def _send(self, method: str, uri: str, headers: dict[str, str], **kwargs) -> httpx.Response:
        request = self.http.build_request(method, uri, headers=headers, **kwargs)
        origin = self.http.base_url
        if request.url.scheme != origin.scheme or request.url.netloc != origin.netloc:
            raise ValueError("XhsClient only sends requests to its configured API origin")
        # 让签名与发送使用同一份 Cookie，避免合并此前响应设置的 Cookie。
        request.headers.pop("cookie", None)
        httpx.Cookies(self.cookies).set_cookie_header(request)
        return self.http.send(request)

    @staticmethod
    def _encode_query(params: dict) -> str:
        # 与 xhshow._build_content_string 保持一致：保留逗号不转义，其余特殊字符按百分比编码，
        # 避免 httpx 将 image_formats=jpg,webp,avif 编码为 %2C 导致 x-s 验签失败（HTTP 406）。
        parts: list[str] = []
        for key, value in params.items():
            if isinstance(value, (list, tuple)):
                value_str = ",".join(str(item) for item in value)
            elif value is not None:
                value_str = str(value)
            else:
                value_str = ""
            parts.append(f"{key}={quote(value_str, safe=',')}")
        return "&".join(parts)

    def get(self, uri: str, params: dict | None = None) -> httpx.Response:
        headers = self.signer.sign_headers_get(
            uri=uri, cookies=self.cookies, params=params or {}
        )
        target = f"{uri}?{self._encode_query(params)}" if params else uri
        return self._send("GET", target, headers)

    def post(
        self,
        uri: str,
        payload: dict | None = None,
        x_rap: bool = False,
        user_id: str = "",
    ) -> httpx.Response:
        headers = self.signer.sign_headers_post(
            uri=uri,
            cookies=self.cookies,
            payload=payload or {},
            x_rap=x_rap,
            user_id=user_id,
        )
        return self._send("POST", uri, headers, json=payload or {})

    def me(self) -> httpx.Response:
        return self.get("/api/sns/web/v2/user/me")

    def homefeed(
        self,
        cursor_score: str = "",
        note_index: int = 0,
        category: str = "homefeed_recommend",
    ) -> httpx.Response:
        return self.post(
            "/api/sns/web/v1/homefeed",
            payload={
                "category": category,
                "cursor_score": cursor_score,
                "num": 20,
                "refresh_type": 1,
                "note_index": note_index,
                "unread_begin_note_id": "",
                "unread_end_note_id": "",
                "unread_note_count": 0,
                "image_formats": ["jpg", "webp", "avif"],
            },
            x_rap=True,
        )

    def note(self, note_id: str, xsec_token: str) -> httpx.Response:
        return self.post(
            "/api/sns/web/v1/feed",
            payload={
                "source_note_id": note_id,
                "image_formats": ["jpg", "webp", "avif"],
                "extra": {"need_body_topic": 1},
                "xsec_source": "pc_feed",
                "xsec_token": xsec_token,
            },
            x_rap=True,
        )

    def comments(
        self,
        note_id: str,
        xsec_token: str,
        cursor: str = "",
    ) -> httpx.Response:
        return self.get(
            "/api/sns/web/v2/comment/page",
            params={
                "note_id": note_id,
                "cursor": cursor,
                "top_comment_id": "",
                "image_formats": "jpg,webp,avif",
                "xsec_token": xsec_token,
            },
        )

    def search(
        self,
        keyword: str,
        page: int = 1,
        sort: str = "general",
        note_type: int = 0,
    ) -> httpx.Response:
        return self.post(
            "/api/sns/web/v1/search/notes",
            payload={
                "keyword": keyword,
                "page": page,
                "page_size": 20,
                "search_id": self.signer.get_search_id(),
                "sort": sort,
                "note_type": note_type,
            },
            x_rap=True,
        )

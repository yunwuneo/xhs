"""小红书 Web API 签名请求客户端。

签名由 xhshow 库生成，本模块只负责 Cookie 管理和请求收发。
iOS 客户端将来只跟自建服务端通信，本文件即服务端代理的雏形。
"""

import os

import httpx
from dotenv import load_dotenv
from xhshow import Xhshow

BASE_URL = "https://edith.xiaohongshu.com"

DEFAULT_UA = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/131.0.0.0 Safari/537.36"
)

load_dotenv()


class XhsClient:
    def __init__(self) -> None:
        self.signer = Xhshow()
        self.cookies = self._load_cookies()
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
    def _load_cookies() -> dict[str, str]:
        full = os.environ.get("XHS_COOKIE", "").strip()
        if full:
            cookies: dict[str, str] = {}
            for part in full.split(";"):
                part = part.strip()
                if not part or "=" not in part:
                    continue
                key, _, value = part.partition("=")
                key = key.strip()
                if key:
                    cookies[key] = value.strip()
            if cookies:
                return cookies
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

    def _send(self, method: str, uri: str, headers: dict[str, str], **kwargs) -> httpx.Response:
        request = self.http.build_request(method, uri, headers=headers, **kwargs)
        origin = self.http.base_url
        if request.url.scheme != origin.scheme or request.url.netloc != origin.netloc:
            raise ValueError("XhsClient only sends requests to its configured API origin")
        # 让签名与发送使用同一份 Cookie，避免合并此前响应设置的 Cookie。
        request.headers.pop("cookie", None)
        httpx.Cookies(self.cookies).set_cookie_header(request)
        return self.http.send(request)

    def get(self, uri: str, params: dict | None = None) -> httpx.Response:
        headers = self.signer.sign_headers_get(
            uri=uri, cookies=self.cookies, params=params or {}
        )
        return self._send("GET", uri, headers, params=params)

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

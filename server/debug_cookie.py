"""对比同一份 Cookie 在无签名和有签名请求中的响应。

做两组对比请求：
  A. 纯 Cookie 请求 —— 不带任何签名头，只带原始 Cookie + UA/Referer
  B. 签名请求 —— 走 xhshow 完整签名（与 verify.py 相同路径）

只打印 Cookie 的键名，不打印任何 Cookie 值。
"""

import os

import httpx
from dotenv import load_dotenv

from client import BASE_URL, DEFAULT_UA

load_dotenv()

URI = "/api/sns/web/v2/user/me"


def cookie_summary(cookies: dict[str, str]) -> str:
    keys = sorted(cookies.keys())
    a1_len = len(cookies.get("a1", ""))
    ws_len = len(cookies.get("web_session", ""))
    return f"键={keys}，a1 长度={a1_len}，web_session 长度={ws_len}"


def plain_request(cookies: dict[str, str]) -> httpx.Response:
    with httpx.Client(
        base_url=BASE_URL,
        timeout=15.0,
        headers={
            "User-Agent": DEFAULT_UA,
            "Origin": "https://www.xiaohongshu.com",
            "Referer": "https://www.xiaohongshu.com/",
        },
        cookies=cookies,
    ) as http:
        return http.get(URI)


def main() -> None:
    from client import XhsClient

    client = XhsClient()
    print(f"Cookie 概况：{cookie_summary(client.cookies)}")
    print("-" * 60)

    # A. 纯 Cookie 请求（不签名）
    resp = plain_request(client.cookies)
    try:
        data = resp.json()
    except ValueError:
        print(f"[A 纯Cookie] HTTP {resp.status_code}，非 JSON：{resp.text[:300]}")
        return
    code = data.get("code")
    guest = (data.get("data") or {})
    print(
        f"[A 纯Cookie] HTTP {resp.status_code} code={code} msg={data.get('msg')!r} "
        f"data键={sorted(guest.keys()) if isinstance(guest, dict) else type(guest).__name__}"
    )

    # B. 签名请求（与 verify.py 相同路径）
    resp_b = client.get(URI)
    try:
        data_b = resp_b.json()
    except ValueError:
        print(f"[B 签名] HTTP {resp_b.status_code}，非 JSON：{resp_b.text[:300]}")
        return
    print(f"[B 签名] HTTP {resp_b.status_code} code={data_b.get('code')} msg={data_b.get('msg')!r}")

    print("-" * 60)
    a_ok = data.get("code") == 0
    b_ok = data_b.get("code") == 0
    if b_ok:
        print("签名请求返回 code=0。请用 verify.py 验证其余接口。")
    elif a_ok:
        print("只有纯 Cookie 请求返回 code=0。还需确认其返回的是账号数据还是访客数据。")
    else:
        print("两组请求均未返回 code=0，原因待验证。")


if __name__ == "__main__":
    main()

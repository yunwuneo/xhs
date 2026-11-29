"""定位登录所必需的最小 Cookie 字段集。

前提：verify.py 用整段 XHS_COOKIE 已经能拿到 code=0。
方法：leave-one-out —— 每轮尝试删掉一个字段，
若删掉后 user/me 仍返回 code=0，说明该字段非必需，永久剔除。

只打印 Cookie 键名，不打印任何值。请求间隔 1 秒避免触发频控。
"""

import time

from client import XhsClient

URI = "/api/sns/web/v2/user/me"
PAUSE = 1.0


def check(client: XhsClient, cookies: dict[str, str]) -> int | None:
    saved = client.cookies
    client.cookies = dict(cookies)
    try:
        resp = client.get(URI)
        return resp.json().get("code")
    finally:
        client.cookies = saved


def main() -> None:
    client = XhsClient()
    cookies = dict(client.cookies)
    print(f"起始字段：{sorted(cookies.keys())}")
    print("-" * 60)

    # a1 参与签名计算，不能删
    candidates = sorted(k for k in cookies if k != "a1")
    minimal = dict(cookies)
    for key in candidates:
        if key not in minimal:
            continue
        trial = {k: v for k, v in minimal.items() if k != key}
        code = check(client, trial)
        time.sleep(PAUSE)
        if code == 0:
            minimal = trial
            print(f"删 {key} -> code=0，剔除")
        else:
            print(f"删 {key} -> code={code}，保留")

    print("-" * 60)
    print(f"最小必需字段：{sorted(minimal.keys())}")
    print("把这段结论记到 README，之后 .env 只保留这些字段即可。")


if __name__ == "__main__":
    main()

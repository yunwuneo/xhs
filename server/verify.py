"""M0 验收脚本：依次调用四个关键接口并解释结果。

结果信号（来自社区实测）：
  code=0    成功
  code=-101 服务端未识别登录态，签名状态待验证
  code=300 或 HTTP 406  签名错误，签名方案已失效或被风控
"""

from client import XhsClient


def check(name: str, resp) -> dict | None:
    status = resp.status_code
    try:
        data = resp.json()
    except ValueError:
        print(f"[{name}] HTTP {status}，响应不是 JSON：{resp.text[:200]}")
        return None
    code = data.get("code")
    if status == 406 or code == 300:
        verdict = "签名错误（406/300），签名方案失效"
    elif code == -101:
        verdict = "服务端未识别登录态，签名状态待验证"
    elif code == 0:
        verdict = "成功"
    else:
        verdict = f"未知状态，msg={data.get('msg')!r}"
    print(f"[{name}] HTTP {status} code={code} msg={data.get('msg')!r} -> {verdict}")
    return data


def main() -> None:
    client = XhsClient()
    try:
        verify(client)
    finally:
        client.close()


def verify(client: XhsClient) -> None:
    print(f"Cookie 配置：{'检测到 a1 和 web_session' if client.logged_in else '缺少 a1 或 web_session'}")
    print("-" * 60)

    # 1. 当前用户信息：最轻量，验证签名与登录态
    me = check("user/me", client.me())

    # 2. 信息流首页（去软广功能依赖）
    homefeed = check("homefeed", client.homefeed())

    # 3. 笔记详情：取信息流第一条做验证（下载功能依赖）
    note_id = None
    token = ""
    if homefeed and homefeed.get("code") == 0:
        items = (homefeed.get("data") or {}).get("items") or []
        for item in items:
            card = item.get("note_card") or {}
            if card.get("type") in ("normal", "video"):
                note_id = item.get("id") or item.get("note_id") or ""
                token = item.get("xsec_token") or ""
                break
    if note_id:
        check("feed", client.note(note_id, token))
    else:
        print("[feed] 跳过：未从信息流取到笔记（需登录态）")

    # 4. 搜索（搜索功能依赖）
    check("search/notes", client.search("咖啡"))

    print("-" * 60)
    if not client.logged_in:
        print("提示：在 server/.env 填入小号的 XHS_A1 和 XHS_WEB_SESSION 后重跑。")
    if me and me.get("code") == 0:
        nickname = ((me.get("data") or {}).get("nickname")) or "(未取到昵称)"
        print(f"当前登录账号：{nickname}")


if __name__ == "__main__":
    main()

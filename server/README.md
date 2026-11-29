# M0 验证：小红书 Web API 签名

服务端代理的雏形。目标是在投入 iOS 客户端开发之前，先用最低成本确认
「签名方案可用 + 小号登录态可调通关键接口」。

## 原理

- 签名由 [xhshow](https://pypi.org/project/xhshow/) 库生成（`x-s` / `x-s-common` / `x-t` 等请求头）。
- 所有请求发往 `edith.xiaohongshu.com`，与网页版小红书同源。
- iOS 客户端将来只跟自建服务端通信，永不直连小红书。

## 安装

```bash
cd server
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

## 配置 Cookie

1. 用**小号**在 Chrome 登录 <https://www.xiaohongshu.com>。
2. F12 打开开发者工具 → Network，刷新页面，找任意发往
   `edith.xiaohongshu.com` 的请求。
3. 若 `server/.env` 尚不存在，在 `server` 目录执行 `cp .env.example .env`。
4. 从请求头复制 `Cookie` 的完整值，单行填入 `XHS_COOKIE`。也可以留空 `XHS_COOKIE`，分别填入 `XHS_A1` 和 `XHS_WEB_SESSION`。脚本优先读取可解析的 `XHS_COOKIE`。

注意：

- `a1` 是设备指纹，**必须固定**，不要每次换新，否则容易触发风控。
- `.env` 已被根目录 `.gitignore` 排除，不会进仓库。
- 全程只用小号，不要用大号。

## 运行

```bash
.venv/bin/python verify.py
```

脚本依次调用四个接口：

| 接口 | 方法 | 对应功能 |
| --- | --- | --- |
| `/api/sns/web/v2/user/me` | GET | 登录态验证 |
| `/api/sns/web/v1/homefeed` | POST | 信息流（去软广依赖） |
| `/api/sns/web/v1/feed` | POST | 笔记详情（下载依赖，自动取信息流第一条） |
| `/api/sns/web/v1/search/notes` | POST | 搜索 |

## 结果判读

| 现象 | 含义 |
| --- | --- |
| `code=0` | 成功 |
| `code=-101` | 服务端未识别登录态，签名状态待验证 |
| HTTP 406 或 `code=300` | 签名错误，签名方案已失效或被风控 |

## M0 验收记录

- 2026-11-29，`verify.py` 的四项接口均返回 HTTP 200 和 `code=0`，`user/me` 返回当前账号。
- 已定位此前的 `-101`。客户端将 Cookie 传给签名库，但发送请求时漏带了 `Cookie` 请求头。修复后 GET 和 POST 都会附上用于签名的同一份 Cookie。
- 账号接口路径为 `/api/sns/web/v2/user/me`。排查时误用 `/api/sns/v1/user/me` 得到的 404 来自另一条路径。
- 待按路线图验证评论接口和连续 3 天的稳定性。稳定性验收要求每天能够成功拉取数据，且未见 401、406、业务码 300 或其他风控响应。

验收通过后进入 M1（FastAPI 代理服务 + SwiftUI 骨架）。

## 故障排查

| 问题 | 处理 |
| --- | --- |
| `Missing 'a1' in cookies` | 未配置 Cookie 时脚本会自动生成临时 a1；正式使用请在 .env 固定 |
| 全部 406 | 签名方案失效，升级 `pip install -U xhshow`；仍不行则启用备选方案（vendor ShellMonster/xhs_Decrypt 的纯 Python 签名） |
| -101 但 Cookie 已填 | 检查实际请求是否带上 Cookie，再确认网页端登录状态 |
| 请求超时 | 检查本机代理（如 Surge）对 `edith.xiaohongshu.com` 的走向 |

# Qing 代理服务

## M1 本地启动

```bash
cd server
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

在 `server/.env` 中配置 `XHS_PROXY_TOKEN`（可用 `openssl rand -hex 32` 生成）和小号 Cookie。已有 M0 的 `.env` 可以继续使用。也可以设置 `XHS_COOKIE_FILE` 指向保存完整 Cookie 的单行文本文件，或用 `XHS_PROXY_TOKEN_FILE` 从文件读取 Bearer token。设置文件路径时优先使用文件。Bearer token 在服务启动时读取。

```bash
.venv/bin/python -m uvicorn app:app --host 127.0.0.1 --port 8000 --workers 1 --no-access-log
curl -fsS http://127.0.0.1:8000/healthz
```

## App 内网页登录

在 `server/.env` 中设置 `XHS_APP_LOGIN_ENABLED=1`，并设置 `XHS_COOKIE_FILE` 指向代理进程可写的私有目录中的单行 Cookie 文件，例如绝对路径 `/path/to/private/session/cookie`。目录应仅供代理运行用户访问，Cookie 文件可以在首次登录时创建。若需要保留已有会话，启用前先把现有 Cookie 写入该文件。

App 提交的会话通过账号接口验证后才替换该文件。收到新会话后，连接同一代理的设备会使用该账号。Docker 的默认配置使用只读凭据目录，启用 App 登录时应另外挂载一个仅供代理运行用户写入的会话目录，并将 `XHS_COOKIE_FILE` 指向该目录。Bearer token 文件可以继续放在原有只读挂载中。

在 `server` 下运行 `.venv/bin/python verify_live.py` 可用 `.env` 中的 Cookie 验证私有代理。脚本使用临时 token 和临时会话文件，通过真实上游请求检查数据，不输出账号或凭据。

## M1 私有 API

所有 `/v1/` 请求都携带 `Authorization: Bearer <token>`。媒体接口返回文件。会话可用性检查返回空响应。其余接口的成功响应为 `{"data": {...}}`，其中 `data` 保留上游业务字段。错误响应为 `{"detail": "<错误标识>"}`。

| 方法和路径 | 参数 | 数据 |
| --- | --- | --- |
| `GET /healthz` | 无需鉴权 | 本地进程健康状态，不访问上游 |
| `GET /v1/me` | 无 | 当前登录账号 |
| `GET /v1/session` | 无 | App 网页登录是否启用（启用时返回 204） |
| `POST /v1/session` | JSON `{"cookies": {...}}` | 验证网页登录会话，成功后替换代理使用的账号 |
| `GET /v1/feed` | 可选 `cursor_score`、`note_index`、`category`（默认 `homefeed_recommend`） | 分频道推荐信息流 |
| `GET /v1/notes/{note_id}` | 从推荐条目取得 `id` 和查询参数 `xsec_token` | 笔记详情 |
| `GET /v1/notes/{note_id}/comments` | 可选 `cursor`。使用 TikHub 时传 `X-TikHub-API-Key` 请求头，其余请求需传 `xsec_token` | 笔记评论分页 |
| `GET /v1/notes/{note_id}/video` | `X-TikHub-API-Key` 请求头 | 查询公开视频的可用播放地址 |
| `GET /v1/search` | 必填 `q`，可选 `page`、`sort`（`general`/`time_descending`/`popularity_descending`）、`note_type`（`0`/`1`/`2`） | 一页搜索结果 |
| `GET /v1/media` | 必填 `url`，来自推荐或笔记详情中的 CDN 地址 | 通过代理返回图片或 MP4 文件，不带上游 Cookie |

- `401 unauthorized` 表示代理 token 缺失或无效，`422 invalid_parameters` 表示请求参数不符合接口要求。
- `503 upstream_busy` 表示已有上游请求在执行，`503 upstream_cooldown` 表示上游要求退避。客户端可根据 `Retry-After` 等待后重试。
- `503 cookie_unavailable` 表示 Cookie 缺失或配置有误。若收到 `503 upstream_session_expired`，请重新登录小号并更新 Cookie。文件模式会在下次读取请求时应用更新，可先写好同目录下的临时文件，再原子替换。使用环境变量配置 Cookie 时，更新后重启服务。
- `503 upstream_access_denied` 会暂停上游请求，检查上游拒绝原因后可重启服务。上游请求至少间隔 1 秒，传输故障和未要求退避的 HTTP 502、503、504 最多自动重试一次。
- 若直连上游拒绝评论请求，可在 `.env` 设置 `XHS_COMMENTS_ENABLED=0` 并重启。携带 TikHub 密钥的评论请求走独立数据源。
- 媒体仅允许 HTTPS 的 `xhscdn.com` 或 `xhsimg.com` 子域，图片最大 12 MiB、MP4 最大 48 MiB。反向代理请求日志也应省略媒体的 `url` 参数。

## TikHub 数据接入

客户端在「我的 → TikHub」保存密钥后，评论和缺少直链的视频可按需通过 TikHub App V2 读取。代理以 HTTPS 使用该请求提供的密钥调用 TikHub。代理只向 TikHub 发送公开笔记 ID、分页参数及 TikHub 密钥。TikHub 接口失败独立返回错误，不影响当前账号会话。

配置反向代理时应省略 `X-TikHub-API-Key` 请求头的日志。媒体仍通过 `/v1/media` 校验 CDN 和文件类型。App 会将评论分页游标原样传回私有代理。

## M1 Docker 部署

首次部署时，在 `server` 目录准备私有凭证文件。

```bash
umask 077
mkdir -p secrets
openssl rand -hex 32 > secrets/token
```

将小号的完整 Cookie 单行保存到 `secrets/cookie`，文件权限设为 `0600`。以创建这两个文件的用户 UID 和 GID 运行容器。默认挂载整个只读凭证目录，便于原子替换 Cookie。

```bash
XHS_UID="$(id -u)" XHS_GID="$(id -g)" docker compose up -d --build
docker compose ps
```

Compose 默认把端口映射到宿主机的 `127.0.0.1:8000`，可用 `XHS_PROXY_PORT` 改端口。对 iOS 提供服务时，在同一宿主机的 HTTPS 反向代理上接入该端口，关闭请求日志或去掉查询参数中的 `xsec_token`。保留单 worker，以共享会话、节流和退避状态。

在 `server` 下运行 `.venv/bin/python -m unittest -v test_proxy`。测试用模拟上游和临时凭证，不需要登录。

## M0 验证

服务端代理的雏形。目标是在投入 iOS 客户端开发之前，先用最低成本确认
「签名方案可用 + 小号登录态可调通关键接口」。

## 原理

- 签名由 [xhshow](https://pypi.org/project/xhshow/) 库生成（`x-s` / `x-s-common` / `x-t` 等请求头）。
- 所有请求发往 `edith.xiaohongshu.com`，与网页版小红书同源。
- iOS 客户端从自建服务端读取笔记数据。App 内的网页登录由小红书官网完成。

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

M1 服务端代理可通过模拟上游验证。SwiftUI 骨架属于 M2。

## 故障排查

| 问题 | 处理 |
| --- | --- |
| `Missing 'a1' in cookies` | 未配置 Cookie 时脚本会自动生成临时 a1；正式使用请在 .env 固定 |
| 全部 406 | 签名方案失效，升级 `pip install -U xhshow`；仍不行则启用备选方案（vendor ShellMonster/xhs_Decrypt 的纯 Python 签名） |
| -101 但 Cookie 已填 | 检查实际请求是否带上 Cookie，再确认网页端登录状态 |
| 请求超时 | 检查本机代理（如 Surge）对 `edith.xiaohongshu.com` 的走向 |

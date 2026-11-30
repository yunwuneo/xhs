# Qing

Qing 是一个面向个人自用的小红书第三方 iOS 客户端与私有代理服务，采用 **SwiftUI 原生客户端 + 私有服务端代理** 架构：服务端负责请求签名、会话管理与媒体中转，客户端专注原生浏览体验，不包含上游签名逻辑。

> 本项目仅限个人学习与自用，不面向 App Store 分发或商业用途。

## 核心特性

### iOS 客户端（`ios/`）

- **原生 iOS 26 体验**：基于 SwiftUI 与 iOS 26 Liquid Glass 设计，提供发现、收藏、我的及独立搜索标签栏，支持浅色 / 深色 / 跟随系统外观与标准 / 紧凑排版密度。
- **信息流与图文浏览**：支持多频道双列瀑布流（iPad 自适应三列）、自动分页加载、一键回顶、卡片缩放转场（Zoom Transition）、图文详情、双击点赞、全屏缩放灯箱与图片分享，以及可用直链视频的系统播放器播放。
- **评论与搜索**：支持笔记评论分页、评论内搜索高亮直达站内搜索、关键词搜索与排序/类型筛选、历史搜索记录。
- **本机收藏与内容过滤**：支持本地收藏夹、浏览历史、关键词与作者屏蔽规则（支持撤销），以及二级内存/磁盘图片缓存。
- **灵活接入方式**：内置离线示例模式；接入私有代理后支持复用服务端已有会话或在 App 内完成网页登录，并支持按需配置与启停 TikHub 数据源（用于评论和缺少直链的视频）。

### 私有代理服务（`server/`）

- **私有只读 REST API**：基于 Python FastAPI 构建，提供账号信息、分频道推荐、笔记详情、评论分页、搜索、会话更新与媒体中转接口，全部 `/v1/` 接口采用 Bearer token 鉴权。
- **签名与会话管理**：在服务端集中处理上游请求签名与 Cookie 管理，支持环境变量与文件热更新（原子替换）以及 App 内网页登录会话校验。
- **风控保护与媒体中转**：内置请求间隔控制、限流退避、有限重试与拒绝访问保护；`/v1/media` 仅允许指定 CDN 域名并限制文件大小，代理图片与视频流时不向上游携带账号 Cookie。
- **易于部署**：支持本地 Python 虚拟环境运行与 Docker Compose 一键部署，配合宿主机的 HTTPS 反向代理对外提供服务。

## 系统架构

```text
┌────────────────────┐     HTTPS + Bearer Token     ┌─────────────────────────┐     签名 + Cookie     ┌───────────────┐
│  Qing iOS App      │ ◄──────────────────────────► │  Qing 私有代理服务       │ ◄───────────────────► │  小红书 Web API │
│  SwiftUI / iOS 26  │     推荐 / 详情 / 评论 / 媒体  │  FastAPI / 签名 / 节流   │                       └───────────────┘
└────────────────────┘                              │  会话管理 / 媒体中转      │     可选（评论/视频）    ┌───────────────┐
         │                                          └─────────────────────────┘ ◄───────────────────► │  TikHub API   │
         └────────────── App 内网页登录（小红书官网）                                                      └───────────────┘
```

## 目录结构

```text
.
├── ios/                 # Qing iOS 客户端（SwiftUI + XcodeGen）
│   ├── App/             # 客户端源码与资源
│   ├── Tests/           # 单元测试
│   ├── UITests/         # UI 自动化测试
│   ├── project.yml      # XcodeGen 工程定义
│   ├── Qing.xcodeproj/  # Xcode 工程文件
│   └── README.md        # iOS 构建与配置说明
└── server/              # Qing 私有代理服务（Python / FastAPI）
    ├── app.py           # FastAPI 路由与鉴权入口
    ├── client.py        # 上游签名与请求封装
    ├── gateway.py       # 会话管理、节流与退避控制
    ├── media.py         # 媒体白名单校验与流式代理
    ├── tikhub.py        # 可选 TikHub 评论与视频源接入
    ├── Dockerfile       # 容器镜像构建文件
    ├── compose.yaml     # Docker Compose 部署配置
    └── README.md        # 服务端部署与接口文档
```

## 快速开始

### 1. 启动私有代理服务

详细部署方式、环境变量与接口说明见 [server/README.md](server/README.md)。

```bash
cd server
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
cp .env.example .env
# 在 server/.env 中配置 XHS_PROXY_TOKEN 与会话 Cookie 后启动：
.venv/bin/python -m uvicorn app:app --host 127.0.0.1 --port 8000 --workers 1 --no-access-log
```

或使用 Docker Compose 部署：

```bash
cd server
XHS_UID="$(id -u)" XHS_GID="$(id -g)" docker compose up -d --build
```

### 2. 运行 iOS 客户端

详细构建、局域网调试与实体机签名说明见 [ios/README.md](ios/README.md)。

- 使用 Xcode 打开 [ios/Qing.xcodeproj](ios/Qing.xcodeproj)，选择 `Qing` scheme 在 iOS 26 模拟器或实体设备运行。
- 修改 [ios/project.yml](ios/project.yml) 后，可在仓库根目录执行 `xcodegen generate --spec ios/project.yml` 重新生成工程文件。
- 首次启动默认展示内置离线示例；可在 App 的「我的 → 配置」中填写私有代理地址与 Bearer token 接入真实数据。

## 安全与使用说明

- **凭据隔离**：代理 Bearer token 与可选的 TikHub API Key 仅保存在设备系统钥匙串中；Release 构建强制要求通过 HTTPS 访问私有代理。
- **日志安全**：在反代层建议关闭访问日志或过滤媒体 `url`、`xsec_token` 查询参数与 `X-TikHub-API-Key` 请求头。
- **账号建议**：建议仅使用小号，并严格限于个人自用。

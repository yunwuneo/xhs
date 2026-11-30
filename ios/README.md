# 随阅 iOS 客户端

用 Xcode 打开 [Suiyue.xcodeproj](Suiyue.xcodeproj)，选择 `Suiyue` scheme 和 iPhone 模拟器后运行。最低支持 iOS 26，采用原生 Liquid Glass 底部标签栏（发现 / 收藏 / 我的 / 独立搜索标签）。首次启动显示内置离线示例，可直接体验分频道双列瀑布流、卡片缩放转场（Zoom Transition）、图文详情与评论区、双击点赞、全屏缩放灯箱、本地收藏与浏览记录、搜索排序筛选，以及关键词与作者屏蔽规则。

## 接入私有代理

1. 按 [服务端文档](../server/README.md) 启动包含 `/v1/media` 的代理，通过 HTTPS 提供服务。
2. 在「我的 → 配置」中输入 HTTPS 基础地址（例如 `https://notes.example.com`）和服务端 Bearer token。代理已配置好会话时，选择「连接代理已有账号」。也可选择「登录小红书账号」，在小红书网页完成验证后点「验证登录并接入」。后者要求服务端启用 App 网页登录。
3. 在推荐流下拉刷新。可随时在设置里切回离线示例，再使用之前保存的连接信息。

使用局域网内的代理时，iPhone 会请求本地网络访问权限。[Apple 本地网络隐私说明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

### 局域网 HTTP 测试

用 Xcode 的 Debug 配置运行 App。在运行代理的 Mac 上，从 `server` 目录启动：

```bash
.venv/bin/python -m uvicorn app:app --host 0.0.0.0 --port 8000 --workers 1 --no-access-log
```

iPhone 和 Mac 连接同一局域网。在 App 的「我的 → 配置」中，填写 Mac 的局域网地址（例如 `http://192.168.1.20:8000`）和 `XHS_PROXY_TOKEN`，可选择「连接代理已有账号」。服务端启用 App 网页登录后，也可选择「登录小红书账号」。HTTP 会明文传输代理 token 和提交给代理的登录会话，请在受信任的测试网络中使用。Release 构建需要 HTTPS。

Bearer token 存在本机钥匙串。推荐、详情、图片和视频请求都发往配置的代理。视频支持详情中提供的直接 MP4 源，按需下载后通过系统播放器播放。没有可用视频源时仍可查看图文。

「我的」会显示通过代理验证的账号。出现会话过期提示时，可回到连接设置重新登录。

### TikHub

连接私有代理后，打开「我的 → TikHub」，填入并保存 TikHub API Key，并可通过「启用 TikHub」开关随时开启或停用。密钥按代理地址保存在本机钥匙串，关闭开关时保留密钥，评论改走私有代理原生接口且不再向 TikHub 发起请求；也可在同一页移除密钥。开启后，点开评论时走 TikHub，播放没有可用直链的视频时按需向 TikHub 请求地址。账户登录、推荐流和搜索由现有代理提供。使用局域网 HTTP 调试时，密钥会通过本地网络明文传给代理。

TikHub 按次计费。评论翻页和视频地址查询分别产生请求。[TikHub 小红书计费](https://tikhub.io/zh/xiaohongshu-api)

如需安装到实体 iPhone，在 `Suiyue` target 的 Signing & Capabilities 中选择自己的开发团队，必要时更改 Bundle Identifier。

## 构建和测试

使用 Xcode 的 Product → Test 运行模拟接口测试和离线浏览测试。Xcode 工程由 [project.yml](project.yml) 生成，修改工程配置后可从仓库根目录运行 `xcodegen generate --spec ios/project.yml` 更新。

## 示例照片

- 山间湖泊，Jeffrey Eisen。[Unsplash](https://unsplash.com/photos/mountains-near-body-of-water-HOepVYp4tQU)
- 咖啡，Paulo Evangelista。[Unsplash](https://unsplash.com/photos/white-ceramic-cup-with-cappuccino-lnmnJwdZNQs)
- 京都街巷，Julien。[Unsplash](https://unsplash.com/photos/a-dark-alley-way-with-a-light-on-at-night-ytIKWAi9j9U)
- 窗边座椅，Sven Brandsma。[Unsplash](https://unsplash.com/photos/grey-corduroy-armchair-in-living-room-6Iw8oGUl1FE)

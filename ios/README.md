# 随阅 iOS 客户端

用 Xcode 打开 [Suiyue.xcodeproj](Suiyue.xcodeproj)，选择 `Suiyue` scheme 和 iPhone 模拟器后运行。最低支持 iOS 26，采用原生 Liquid Glass 底部标签栏（发现 / 收藏 / 我的 / 独立搜索标签）。首次启动显示内置离线示例，可直接体验分频道双列瀑布流、卡片缩放转场（Zoom Transition）、图文详情与评论区、双击点赞、全屏缩放灯箱、本地收藏与浏览记录、搜索排序筛选，以及关键词与作者屏蔽规则。

## 接入私有代理

1. 按 [服务端文档](../server/README.md) 启动包含 `/v1/media` 的代理，通过 HTTPS 提供服务。
2. 在「连接设置」中输入 HTTPS 基础地址（例如 `https://notes.example.com`）和服务端 Bearer token，然后选择「保存并连接」。
3. 在推荐流下拉刷新。可随时在设置里切回离线示例，再使用之前保存的连接信息。

使用局域网内的代理时，iPhone 会请求本地网络访问权限。[Apple 本地网络隐私说明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

Bearer token 存在本机钥匙串。推荐、详情、图片和视频请求都发往配置的代理。视频支持详情中提供的直接 MP4 源，按需下载后通过系统播放器播放。没有可用视频源时仍可查看图文。

如需安装到实体 iPhone，在 `Suiyue` target 的 Signing & Capabilities 中选择自己的开发团队，必要时更改 Bundle Identifier。

## 构建和测试

使用 Xcode 的 Product → Test 运行模拟接口测试和离线浏览测试。Xcode 工程由 [project.yml](project.yml) 生成，修改工程配置后可从仓库根目录运行 `xcodegen generate --spec ios/project.yml` 更新。

## 示例照片

- 山间湖泊，Jeffrey Eisen。[Unsplash](https://unsplash.com/photos/mountains-near-body-of-water-HOepVYp4tQU)
- 咖啡，Paulo Evangelista。[Unsplash](https://unsplash.com/photos/white-ceramic-cup-with-cappuccino-lnmnJwdZNQs)
- 京都街巷，Julien。[Unsplash](https://unsplash.com/photos/a-dark-alley-way-with-a-light-on-at-night-ytIKWAi9j9U)
- 窗边座椅，Sven Brandsma。[Unsplash](https://unsplash.com/photos/grey-corduroy-armchair-in-living-room-6Iw8oGUl1FE)

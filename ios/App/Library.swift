import Foundation
import Observation
import Security

enum Library: Sendable {
    case demo
    case proxy(ProxyClient)

    var isDemo: Bool { proxy == nil }
    var proxy: ProxyClient? {
        if case .proxy(let client) = self { return client }
        return nil
    }

    func feed(after cursor: FeedCursor?, channel: FeedChannel = .recommend) async throws -> FeedPage {
        switch self {
        case .demo: DemoLibrary.feed(after: cursor, channel: channel)
        case .proxy(let client): try await client.feed(after: cursor, channel: channel)
        }
    }

    func detail(for note: Note) async throws -> NoteDetail {
        switch self {
        case .demo: DemoLibrary.detail(for: note)
        case .proxy(let client): try await client.detail(for: note)
        }
    }

    func comments(for note: Note, cursor: String? = nil) async throws -> CommentsPage {
        switch self {
        case .demo: DemoLibrary.comments(for: note, cursor: cursor)
        case .proxy(let client): try await client.comments(for: note, cursor: cursor)
        }
    }

    func search(
        query: String,
        page: Int = 1,
        sort: SearchSort = .general,
        noteType: SearchNoteType = .all
    ) async throws -> SearchPage {
        switch self {
        case .demo: DemoLibrary.search(query: query, page: page, sort: sort, noteType: noteType)
        case .proxy(let client): try await client.search(query: query, page: page, sort: sort, noteType: noteType)
        }
    }

    func me() async throws -> UserProfile? {
        switch self {
        case .demo: nil
        case .proxy(let client): try await client.me()
        }
    }
}

@MainActor @Observable
final class Connection {
    private(set) var library: Library = .demo
    private(set) var revision = UUID()
    private(set) var address: String
    private(set) var credentialError: String?
    private(set) var profile: UserProfile?
    private(set) var profileError: String?
    private(set) var hasSavedTikHubKey = false
    private(set) var tikHubEnabled: Bool
    private let defaults: UserDefaults
    private let readSecret: @MainActor (String) throws -> String
    private let writeSecret: @MainActor (String, String) throws -> Void
    private let removeSecret: @MainActor (String) throws -> Void

    var isTikHubActive: Bool {
        hasSavedTikHubKey && tikHubEnabled
    }

    init(
        defaults: UserDefaults = .standard,
        readSecret: @escaping @MainActor (String) throws -> String = Keychain.read,
        writeSecret: @escaping @MainActor (String, String) throws -> Void = Keychain.write,
        removeSecret: @escaping @MainActor (String) throws -> Void = Keychain.remove,
        ignoreLaunchArguments: Bool = false
    ) {
        self.defaults = defaults
        self.readSecret = readSecret
        self.writeSecret = writeSecret
        self.removeSecret = removeSecret
        address = defaults.string(forKey: Keys.proxyAddress) ?? ""
        tikHubEnabled = defaults.bool(forKey: Keys.tikHubEnabled)
        #if DEBUG
        if !ignoreLaunchArguments && ProcessInfo.processInfo.arguments.contains("--demo") { return }
        #endif
        guard defaults.bool(forKey: Keys.proxyEnabled) else { return }
        do {
            let configuration = try ProxyConfiguration(address: address, token: try readSecret("bearer"))
            library = .proxy(withSavedTikHubKey(ProxyClient(configuration: configuration)))
        } catch {
            credentialError = error.localizedDescription
        }
    }

    var hostDisplay: String {
        library.proxy?.configuration.hostDisplay ?? "离线示例"
    }

    func save(client: ProxyClient, profile: UserProfile) throws {
        let configuration = client.configuration
        try writeSecret(configuration.token, "bearer")
        self.address = configuration.baseURL.absoluteString
        defaults.set(self.address, forKey: Keys.proxyAddress)
        defaults.set(true, forKey: Keys.proxyEnabled)
        library = .proxy(withSavedTikHubKey(client))
        self.profile = profile
        profileError = nil
        credentialError = nil
        revision = UUID()
    }

    func demo() {
        defaults.set(false, forKey: Keys.proxyEnabled)
        library = .demo
        hasSavedTikHubKey = false
        profile = nil
        profileError = nil
        credentialError = nil
        revision = UUID()
    }

    func refreshProfile() async {
        guard case .proxy(let client) = library else { return }
        let loadedRevision = revision
        do {
            let account = try await client.me()
            guard loadedRevision == revision, !Task.isCancelled else { return }
            profile = account
            profileError = nil
        } catch {
            guard loadedRevision == revision, !Task.isCancelled else { return }
            if case ProxyError.service(_, "upstream_busy", _) = error { return }
            profile = nil
            profileError = error.localizedDescription
        }
    }

    func verifyAccount(using client: ProxyClient) async throws -> (latencyMs: Int, profile: UserProfile) {
        let start = ContinuousClock.now
        let user = try await client.me()
        let elapsed = start.duration(to: .now)
        let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        return (max(1, ms), user)
    }

    func savedToken() throws -> String { try readSecret("bearer") }

    func saveTikHubKey(_ rawKey: String) throws {
        guard let client = library.proxy else { throw ProxyError.proxyRequired }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            guard key.utf8.count <= 512, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                throw ProxyError.invalidTikHubKey
            }
        }
        let account = tikHubAccount(for: client)
        let hadSavedKey = hasSavedTikHubKey
        if key.isEmpty {
            try removeSecret(account)
            hasSavedTikHubKey = false
            tikHubEnabled = false
            defaults.set(false, forKey: Keys.tikHubEnabled)
        } else {
            try writeSecret(key, account)
            hasSavedTikHubKey = true
            if !hadSavedKey {
                tikHubEnabled = true
                defaults.set(true, forKey: Keys.tikHubEnabled)
            }
        }
        library = .proxy(client.usingTikHubKey(isTikHubActive ? key : nil))
        revision = UUID()
    }

    func setTikHubEnabled(_ enabled: Bool) throws {
        guard let client = library.proxy else { throw ProxyError.proxyRequired }
        let key: String
        if enabled {
            key = try readSecret(tikHubAccount(for: client))
        } else {
            key = ""
        }
        if enabled && key.isEmpty {
            hasSavedTikHubKey = false
            tikHubEnabled = false
            defaults.set(false, forKey: Keys.tikHubEnabled)
            library = .proxy(client.usingTikHubKey(nil))
        } else {
            tikHubEnabled = enabled
            defaults.set(enabled, forKey: Keys.tikHubEnabled)
            library = .proxy(client.usingTikHubKey(enabled ? key : nil))
        }
        revision = UUID()
    }

    private func withSavedTikHubKey(_ client: ProxyClient) -> ProxyClient {
        let key = (try? readSecret(tikHubAccount(for: client))) ?? ""
        hasSavedTikHubKey = !key.isEmpty
        if hasSavedTikHubKey && defaults.object(forKey: Keys.tikHubEnabled) == nil {
            tikHubEnabled = true
        }
        return client.usingTikHubKey(isTikHubActive ? key : nil)
    }

    private func tikHubAccount(for client: ProxyClient) -> String {
        "tikhub:\(client.configuration.baseURL.absoluteString)"
    }

    private enum Keys {
        static let proxyAddress = "proxy.address"
        static let proxyEnabled = "proxy.enabled"
        static let tikHubEnabled = "tikhub.enabled"
    }
}

@MainActor private enum Keychain {
    private static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "personal.xhs.suiyue.proxy",
            kSecAttrAccount as String: account
        ]
    }

    static func read(account: String = "bearer") throws -> String {
        var request = query(account: account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else { throw ProxyError.keychain }
        return token
    }

    static func write(_ token: String, account: String = "bearer") throws {
        let query = query(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ProxyError.keychain }
    }

    static func remove(account: String) throws {
        let status = SecItemDelete(query(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ProxyError.keychain }
    }
}

enum DemoLibrary {
    private struct Entry {
        let id: String
        let title: String
        let author: String
        let likes: Int
        let collects: String
        let cover: Photo
        let body: String
        let gallery: [Photo]
        let channel: FeedChannel
        let tags: [String]
        let ipLocation: String
        let hoursAgo: Int
        let isVideo: Bool
        let videoDuration: Int?
        let comments: [Comment]

        var note: Note {
            Note(
                id: id,
                token: nil,
                title: title,
                author: author,
                likes: "\(likes)",
                cover: cover,
                isVideo: isVideo,
                photoCount: gallery.count,
                videoDuration: videoDuration,
                category: channel.title,
                tags: tags,
                ipLocation: ipLocation
            )
        }
    }

    private static let bakery = Photo(.asset("bakery"), ratio: 0.75)
    private static let desk = Photo(.asset("desk"), ratio: 0.75)
    private static let coast = Photo(.asset("coast"), ratio: 0.75)
    private static let alpine = Photo(.asset("alpine"), ratio: 0.79)
    private static let coffee = Photo(.asset("coffee"), ratio: 1.18)
    private static let kyoto = Photo(.asset("kyoto"), ratio: 0.73)
    private static let plants = Photo(.asset("plants"), ratio: 0.87)

    static let suggestedSearches: [String] = ["咖啡探店", "极简书桌", "镰仓海边", "京都夜游", "山野徒步", "家居软装"]

    private static func demoTime(hoursAgo: Int) -> Int64 {
        Int64(Date().addingTimeInterval(Double(-hoursAgo * 3600)).timeIntervalSince1970 * 1000)
    }

    private static let entries: [Entry] = [
        Entry(
            id: "bakery",
            title: "转角面包房｜早晨九点的阳光、可颂与冰手冲",
            author: "白日食记",
            likes: 1482,
            collects: "624",
            cover: bakery,
            body: "推开门刚好赶上第一炉原味可颂出炉，酥皮一碰就掉渣。搭配一杯浅烘耶加雪菲冰手冲，窗外树影落在洞石桌面，整个上午都慢了下来。\n\n小贴士：工作日 9:30 前来基本不用排队，靠窗双人位光线最好。",
            gallery: [bakery, coffee],
            channel: .food,
            tags: ["咖啡探店", "面包控", "周末早午餐"],
            ipLocation: "上海",
            hoursAgo: 3,
            isVideo: false,
            videoDuration: nil,
            comments: [
                Comment(
                    id: "c1", author: "小周不想起早", authorAvatar: nil,
                    content: "请问这家靠窗位可以带电脑坐一上午吗？最近正好想找安静一点的店。",
                    createTime: demoTime(hoursAgo: 2), ipLocation: "上海", likeCount: "18", isAuthor: false,
                    subComments: [
                        Comment(
                            id: "c1-1", author: "白日食记", authorAvatar: nil,
                            content: "工作日完全可以，墙边有插座，周末十点以后人会多一些。",
                            createTime: demoTime(hoursAgo: 1), ipLocation: "上海", likeCount: "12", isAuthor: true,
                            subComments: [], subCommentCount: 0
                        )
                    ],
                    subCommentCount: 1
                ),
                Comment(
                    id: "c2", author: "拿铁去冰", authorAvatar: nil,
                    content: "上周刚去过，他们家的开心果可颂也超好吃，建议配美式！",
                    createTime: demoTime(hoursAgo: 1), ipLocation: "江苏", likeCount: "9", isAuthor: false,
                    subComments: [], subCommentCount: 0
                )
            ]
        ),
        Entry(
            id: "desk",
            title: "把书桌搬到窗边后，每天下班都想多待一小时",
            author: "林间工作室",
            likes: 2890,
            collects: "1520",
            cover: desk,
            body: "去掉了多余的线材和 RGB 灯光，只留下一张温润的橡木桌面、铝制笔电和一盏暖黄蘑菇台灯。\n\n傍晚五点半把百叶窗调到半开，金色余晖打在墙面上，写代码和读长文都变得特别专注。",
            gallery: [desk, plants],
            channel: .home,
            tags: ["极简书桌", "居家办公", "桌面改造"],
            ipLocation: "杭州",
            hoursAgo: 7,
            isVideo: false,
            videoDuration: nil,
            comments: [
                Comment(
                    id: "c3", author: "阿木桌面控", authorAvatar: nil,
                    content: "橡木桌面的木纹太温柔了，请问桌面深度是 70cm 还是 80cm？",
                    createTime: demoTime(hoursAgo: 5), ipLocation: "浙江", likeCount: "31", isAuthor: false,
                    subComments: [
                        Comment(
                            id: "c3-1", author: "林间工作室", authorAvatar: nil,
                            content: "是 160×75cm，放笔记本加外接键盘刚刚好留出放水杯和手腕的空间。",
                            createTime: demoTime(hoursAgo: 4), ipLocation: "杭州", likeCount: "24", isAuthor: true,
                            subComments: [], subCommentCount: 0
                        )
                    ],
                    subCommentCount: 1
                )
            ]
        ),
        Entry(
            id: "coast",
            title: "镰仓海边漫步｜沿着下坡路走向会发光的大海",
            author: "胶片出走",
            likes: 3615,
            collects: "1940",
            cover: coast,
            body: "避开灌篮高手路口的人群，往七里滨方向再多走十分钟，就能遇见一条几乎没有游人的下坡路。\n\n下午四点的海风很轻，用 Portra 400 拍下海面碎金一样的反光，连时间都像是按下了暂停键。",
            gallery: [coast, alpine, kyoto],
            channel: .travel,
            tags: ["镰仓海边", "胶片摄影", "海边日落"],
            ipLocation: "日本",
            hoursAgo: 18,
            isVideo: false,
            videoDuration: nil,
            comments: [
                Comment(
                    id: "c4", author: "海风吹过七里滨", authorAvatar: nil,
                    content: "这个机位比电车路口舒服太多了，光线和色调像电影截图一样。",
                    createTime: demoTime(hoursAgo: 12), ipLocation: "广东", likeCount: "42", isAuthor: false,
                    subComments: [], subCommentCount: 0
                )
            ]
        ),
        Entry(
            id: "coffee",
            title: "在转角喝一杯慢咖啡，等窗外的雨停下来",
            author: "山屿咖啡",
            likes: 486,
            collects: "215",
            cover: coffee,
            body: "窗边只有三张桌子。点了一杯姜黄燕麦拿铁，奶泡细腻得像天鹅绒，配着微苦的茶香刚好中和雨天的潮湿。\n\n如果周末有空，带一本薄一点的书过来坐坐。",
            gallery: [coffee, bakery, plants],
            channel: .food,
            tags: ["咖啡探店", "城市漫游", "慢生活"],
            ipLocation: "成都",
            hoursAgo: 26,
            isVideo: false,
            videoDuration: nil,
            comments: [
                Comment(
                    id: "c5", author: "雨天读诗", authorAvatar: nil,
                    content: "拉花好精致，蓝白杯子配色看着就很舒服。",
                    createTime: demoTime(hoursAgo: 19), ipLocation: "四川", likeCount: "7", isAuthor: false,
                    subComments: [], subCommentCount: 0
                )
            ]
        ),
        Entry(
            id: "alpine",
            title: "沿着松石色湖畔慢走，直到云把山尖轻轻盖住",
            author: "岛屿来信",
            likes: 1280,
            collects: "742",
            cover: alpine,
            body: "阴天的湖水有一种克制的松石绿。沿岸慢走，一路都是潮湿的松针气味和短暂露出的雪线。\n\n我们在划船码头坐了半小时，看两只红色独木舟滑过镜面，等水面把风收回去。",
            gallery: [alpine, coast],
            channel: .travel,
            tags: ["山野徒步", "自然风光", "周末逃离"],
            ipLocation: "云南",
            hoursAgo: 42,
            isVideo: false,
            videoDuration: nil,
            comments: [
                Comment(
                    id: "c6", author: "徒步记录本", authorAvatar: nil,
                    content: "湖水颜色太治愈了，请问全程徒步大概需要多久？",
                    createTime: demoTime(hoursAgo: 30), ipLocation: "北京", likeCount: "15", isAuthor: false,
                    subComments: [], subCommentCount: 0
                )
            ]
        ),
        Entry(
            id: "plants",
            title: "把窗边留给光和龟背竹，45㎡ 小客厅的呼吸感",
            author: "未满的房间",
            likes: 764,
            collects: "510",
            cover: plants,
            body: "把单人灯芯绒扶手椅移到百叶窗旁，给龟背竹腾出一块晒太阳的角落。下午三点阳光斜斜洒进来，叶影落在原木地板上，是最省钱的软装。",
            gallery: [plants, desk],
            channel: .home,
            tags: ["家居软装", "绿植养成", "客厅灵感"],
            ipLocation: "深圳",
            hoursAgo: 55,
            isVideo: false,
            videoDuration: nil,
            comments: [
                Comment(
                    id: "c7", author: "阳台植物学家", authorAvatar: nil,
                    content: "龟背竹养得好精神，百叶窗滤过的散射光它最喜欢了。",
                    createTime: demoTime(hoursAgo: 40), ipLocation: "广东", likeCount: "11", isAuthor: false,
                    subComments: [], subCommentCount: 0
                )
            ]
        ),
        Entry(
            id: "kyoto",
            title: "京都入夜后｜避开商业街，去安静的小巷散步",
            author: "巷陌散步",
            likes: 2130,
            collects: "980",
            cover: kyoto,
            body: "晚饭后从车站沿高濑川往回走，避开热闹的四条河原町，在只有路灯和自动贩卖机微光的小巷里绕了一个大弯。\n\n没有目的地的夜游，往往最容易记住一座城市的温度。",
            gallery: [kyoto, coast],
            channel: .travel,
            tags: ["京都夜游", "城市夜景", "独自旅行"],
            ipLocation: "京都",
            hoursAgo: 76,
            isVideo: false,
            videoDuration: nil,
            comments: [
                Comment(
                    id: "c8", author: "夜行动物", authorAvatar: nil,
                    content: "高濑川晚上真的很安静，十点以后走一圈特别解压。",
                    createTime: demoTime(hoursAgo: 62), ipLocation: "上海", likeCount: "19", isAuthor: false,
                    subComments: [], subCommentCount: 0
                )
            ]
        ),
        Entry(
            id: "weekend",
            title: "周末手记｜水边与窗边，两种给生活降噪的方式",
            author: "岛屿来信",
            likes: 542,
            collects: "238",
            cover: alpine,
            body: "把周六留给远处的水面和山风，把周日留给手边一杯热咖啡与干净的桌面。不需要宏大的旅行计划，只要让注意力回到眼前的光影，就足够治愈一整周。",
            gallery: [alpine, coffee, desk, kyoto],
            channel: .career,
            tags: ["慢生活", "极简书桌", "周末逃离"],
            ipLocation: "上海",
            hoursAgo: 98,
            isVideo: false,
            videoDuration: nil,
            comments: []
        ),
    ]

    static func feed(after cursor: FeedCursor?, channel: FeedChannel = .recommend) -> FeedPage {
        let filtered = channel == .recommend
            ? entries
            : entries.filter { $0.channel == channel }

        if channel != .recommend {
            return FeedPage(notes: filtered.map(\.note), next: nil)
        }
        if cursor != nil {
            return FeedPage(notes: Array(entries.suffix(from: 6)).map(\.note), next: nil)
        }
        return FeedPage(
            notes: Array(entries.prefix(6)).map(\.note),
            next: FeedCursor(score: "demo-page-2", index: 6)
        )
    }

    static func detail(for note: Note) -> NoteDetail {
        let entry = entries.first { $0.id == note.id }
        return NoteDetail(
            title: note.title,
            body: entry?.body,
            author: note.author,
            photos: entry?.gallery ?? (note.cover.map { [$0] } ?? []),
            video: nil,
            videoDuration: entry?.videoDuration,
            tags: entry?.tags ?? note.tags,
            ipLocation: entry?.ipLocation ?? note.ipLocation,
            publishTime: entry.map { demoTime(hoursAgo: $0.hoursAgo) },
            likes: entry.map { "\($0.likes)" } ?? note.likes,
            collects: entry?.collects,
            comments: entry.map { "\($0.comments.count)" }
        )
    }

    static func comments(for note: Note, cursor: String?) -> CommentsPage {
        guard cursor == nil, let entry = entries.first(where: { $0.id == note.id }) else {
            return CommentsPage(comments: [], cursor: nil, hasMore: false)
        }
        return CommentsPage(comments: entry.comments, cursor: nil, hasMore: false)
    }

    static func search(
        query: String,
        page: Int,
        sort: SearchSort = .general,
        noteType: SearchNoteType = .all
    ) -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, page == 1 else {
            return SearchPage(notes: [], hasMore: false)
        }
        let tokens = trimmed.lowercased().split(separator: " ").map(String.init)
        var matched = entries.filter { entry in
            let matchesType = switch noteType {
            case .all: true
            case .image: !entry.isVideo
            case .video: entry.isVideo
            }
            guard matchesType else { return false }
            let haystack = ([entry.title, entry.author, entry.body, entry.channel.title, entry.ipLocation] + entry.tags)
                .joined(separator: " ")
                .lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
        switch sort {
        case .general:
            break
        case .latest:
            matched.sort { $0.hoursAgo < $1.hoursAgo }
        case .popular:
            matched.sort { $0.likes > $1.likes }
        }
        return SearchPage(notes: matched.map(\.note), hasMore: false)
    }
}

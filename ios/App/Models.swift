import Foundation

enum FeedChannel: String, CaseIterable, Identifiable, Hashable, Sendable {
    case recommend = "homefeed_recommend"
    case food = "homefeed.food_v3"
    case home = "homefeed.household_product_v3"
    case travel = "homefeed.travel_v3"
    case fashion = "homefeed.fashion_v3"
    case movie = "homefeed.movie_and_tv_v3"
    case career = "homefeed.career_v3"
    case fitness = "homefeed.fitness_v3"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommend: "推荐"
        case .food: "美食"
        case .home: "家居"
        case .travel: "旅行"
        case .fashion: "穿搭"
        case .movie: "影视"
        case .career: "职场"
        case .fitness: "健身"
        }
    }
}

enum SearchSort: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case latest = "time_descending"
    case popular = "popularity_descending"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "综合"
        case .latest: "最新"
        case .popular: "最热"
        }
    }
}

enum SearchNoteType: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case all = 0
    case image = 2
    case video = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .image: "图文"
        case .video: "视频"
        }
    }
}

enum Media: Hashable, Codable, Sendable {
    case asset(String)
    case remote(URL)
}

struct Photo: Hashable, Codable, Sendable {
    let media: Media
    let ratio: Double

    init(_ media: Media, ratio: Double = 0.8) {
        self.media = media
        self.ratio = ratio.isFinite ? min(1.85, max(0.55, ratio)) : 0.8
    }

    var cardRatio: Double {
        min(1.32, max(0.66, ratio))
    }
}

struct Note: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let token: String?
    let title: String
    let author: String?
    let authorAvatar: URL?
    let likes: String?
    let cover: Photo?
    let isVideo: Bool
    let photoCount: Int
    let videoDuration: Int?
    let category: String?
    let tags: [String]
    let ipLocation: String?

    init(
        id: String,
        token: String? = nil,
        title: String,
        author: String? = nil,
        authorAvatar: URL? = nil,
        likes: String? = nil,
        cover: Photo? = nil,
        isVideo: Bool = false,
        photoCount: Int = 1,
        videoDuration: Int? = nil,
        category: String? = nil,
        tags: [String] = [],
        ipLocation: String? = nil
    ) {
        self.id = id
        self.token = token
        self.title = title
        self.author = author
        self.authorAvatar = authorAvatar
        self.likes = likes
        self.cover = cover
        self.isVideo = isVideo
        self.photoCount = photoCount
        self.videoDuration = videoDuration
        self.category = category
        self.tags = tags
        self.ipLocation = ipLocation
    }
}

struct NoteDetail: Sendable {
    let title: String
    let body: String?
    let author: String?
    let authorAvatar: URL?
    let photos: [Photo]
    let video: URL?
    let videoDuration: Int?
    let tags: [String]
    let ipLocation: String?
    let publishTime: Int64?
    let likes: String?
    let collects: String?
    let comments: String?

    init(
        title: String,
        body: String?,
        author: String?,
        authorAvatar: URL? = nil,
        photos: [Photo],
        video: URL?,
        videoDuration: Int? = nil,
        tags: [String] = [],
        ipLocation: String? = nil,
        publishTime: Int64? = nil,
        likes: String? = nil,
        collects: String? = nil,
        comments: String? = nil
    ) {
        self.title = title
        self.body = body
        self.author = author
        self.authorAvatar = authorAvatar
        self.photos = photos
        self.video = video
        self.videoDuration = videoDuration
        self.tags = tags
        self.ipLocation = ipLocation
        self.publishTime = publishTime
        self.likes = likes
        self.collects = collects
        self.comments = comments
    }
}

struct Comment: Identifiable, Hashable, Sendable {
    let id: String
    let author: String
    let authorAvatar: URL?
    let content: String
    let createTime: Int64?
    let ipLocation: String?
    let likeCount: String?
    let isAuthor: Bool
    let subComments: [Comment]
    let subCommentCount: Int
}

struct CommentsPage: Sendable {
    let comments: [Comment]
    let cursor: String?
    let hasMore: Bool
    var paginationIssue: String? = nil
}

struct UserProfile: Sendable, Equatable {
    let nickname: String
    let redId: String?
    let avatar: URL?
    let desc: String?
}

struct FeedCursor: Hashable, Sendable {
    let score: String
    let index: Int
}

struct FeedPage: Sendable {
    let notes: [Note]
    let next: FeedCursor?
}

struct SearchPage: Sendable {
    let notes: [Note]
    let hasMore: Bool
}

struct Envelope<Payload: Decodable>: Decodable {
    let data: Payload
}

struct UserProfilePayload: Decodable {
    let nickname: String?
    let nickName: String?
    let redId: String?
    let userId: String?
    let images: String?
    let imageb: String?
    let avatar: String?
    let desc: String?
    let guest: Bool?

    func signedInProfile() throws -> UserProfile {
        guard guest != true, userId.nonempty != nil || redId.nonempty != nil else {
            throw ProxyError.signInRequired
        }
        let name = nickname.nonempty ?? nickName.nonempty ?? "小红书账号"
        let avatarURL = [avatar, imageb, images].compactMap { $0 }.lazy.compactMap(httpsMediaURL).first
        return UserProfile(nickname: name, redId: redId.nonempty, avatar: avatarURL, desc: desc.nonempty)
    }
}

struct FeedPayload: Decodable {
    let items: [WireEntry]
    let cursorScore: WireText?
    let noteIndex: WireText?
    let hasMore: Bool?

    func page(after cursor: FeedCursor?) -> FeedPage {
        let next: FeedCursor?
        if hasMore != false, !items.isEmpty, let score = cursorScore?.value, !score.isEmpty {
            let reportedIndex = noteIndex.flatMap { Int($0.value) }
            let (fallback, overflow) = (cursor?.index ?? 0).addingReportingOverflow(items.count)
            if let reportedIndex, reportedIndex >= 0 {
                next = FeedCursor(score: score, index: reportedIndex)
            } else {
                next = overflow ? nil : FeedCursor(score: score, index: fallback)
            }
        } else {
            next = nil
        }
        return FeedPage(notes: items.compactMap(\.note), next: next)
    }
}

struct SearchPayload: Decodable {
    let items: [WireEntry]?
    let hasMore: Bool?

    var page: SearchPage {
        let notes = (items ?? []).compactMap(\.note)
        return SearchPage(notes: notes, hasMore: (hasMore ?? false) && !notes.isEmpty)
    }
}

struct CommentsPayload: Decodable {
    let comments: [WireComment]?
    let cursor: WireText?
    let hasMore: Bool?
    let paginationIssue: String?

    var page: CommentsPage {
        let parsed = (comments ?? []).compactMap(\.comment)
        let nextCursor = cursor?.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let more = (hasMore ?? false) && !(nextCursor?.isEmpty ?? true)
        return CommentsPage(comments: parsed, cursor: more ? nextCursor : nil, hasMore: more,
                            paginationIssue: paginationIssue)
    }
}

struct WireComment: Decodable {
    let id: String?
    let content: String?
    let createTime: Int64?
    let ipLocation: String?
    let likeCount: WireText?
    let showTags: [String]?
    let userInfo: WireCard.User?
    let subComments: [WireComment]?
    let subCommentCount: WireText?

    var comment: Comment? {
        guard let id = id.nonempty, let text = content.nonempty else { return nil }
        let replies = (subComments ?? []).compactMap(\.comment)
        let totalReplies = subCommentCount.flatMap { Int($0.value) } ?? replies.count
        let authorBadge = showTags?.contains("is_author") ?? false
        return Comment(
            id: id,
            author: userInfo?.name ?? "小红书用户",
            authorAvatar: userInfo?.avatarURL,
            content: text,
            createTime: createTime,
            ipLocation: ipLocation.nonempty,
            likeCount: likeCount?.value,
            isAuthor: authorBadge,
            subComments: replies,
            subCommentCount: totalReplies
        )
    }
}

struct DetailPayload: Decodable {
    let items: [WireEntry]

    func detail(for note: Note) throws -> NoteDetail {
        let entry = items.first { $0.identifier == note.id }
            ?? items.first { $0.identifier == nil && $0.noteCard != nil }
        guard let card = entry?.noteCard else { throw ProxyError.noteUnavailable }
        let tags = (card.tagList ?? []).compactMap(\.name.nonempty)
        return NoteDetail(
            title: card.title.nonempty ?? card.displayTitle.nonempty ?? note.title,
            body: card.desc.nonempty,
            author: card.user?.name ?? note.author,
            authorAvatar: card.user?.avatarURL ?? note.authorAvatar,
            photos: card.imageList?.compactMap(\.photo) ?? [],
            video: card.video?.media?.stream?.mp4.lazy.compactMap(\.url).first,
            videoDuration: card.video?.capa?.duration ?? note.videoDuration,
            tags: tags,
            ipLocation: card.ipLocation.nonempty ?? note.ipLocation,
            publishTime: card.time ?? card.lastUpdateTime,
            likes: card.interactInfo?.likedCount?.value ?? note.likes,
            collects: card.interactInfo?.collectedCount?.value,
            comments: card.interactInfo?.commentCount?.value
        )
    }
}

struct WireEntry: Decodable {
    let id: String?
    let noteId: String?
    let xsecToken: String?
    let noteCard: WireCard?

    var identifier: String? { id.nonempty ?? noteId.nonempty ?? noteCard?.noteId.nonempty }

    var note: Note? {
        guard let id = identifier, let card = noteCard else { return nil }
        let cover = card.cover?.photo ?? card.imageList?.lazy.compactMap(\.photo).first
        let title = card.displayTitle.nonempty ?? card.title.nonempty
        guard title != nil || cover != nil || card.type == "video" else { return nil }
        let count = max(1, card.imageList?.count ?? 1)
        return Note(
            id: id,
            token: xsecToken.nonempty,
            title: title ?? "未命名笔记",
            author: card.user?.name,
            authorAvatar: card.user?.avatarURL,
            likes: card.interactInfo?.likedCount?.value,
            cover: cover,
            isVideo: card.type == "video",
            photoCount: count,
            videoDuration: card.video?.capa?.duration,
            category: nil,
            tags: (card.tagList ?? []).compactMap(\.name.nonempty),
            ipLocation: card.ipLocation.nonempty
        )
    }
}

struct WireCard: Decodable {
    let noteId: String?
    let type: String?
    let displayTitle: String?
    let title: String?
    let desc: String?
    let user: User?
    let cover: WireImage?
    let imageList: [WireImage]?
    let interactInfo: Interaction?
    let video: Video?
    let tagList: [Tag]?
    let ipLocation: String?
    let time: Int64?
    let lastUpdateTime: Int64?

    struct User: Decodable {
        let nickname: String?
        let nickName: String?
        let avatar: String?
        let image: String?

        var name: String? { nickname.nonempty ?? nickName.nonempty }
        var avatarURL: URL? {
            [avatar, image].compactMap { $0 }.lazy.compactMap(httpsMediaURL).first
        }
    }

    struct Interaction: Decodable {
        let likedCount: WireText?
        let collectedCount: WireText?
        let commentCount: WireText?
    }

    struct Tag: Decodable {
        let name: String?
    }

    struct Video: Decodable {
        let media: Streams?
        let capa: Capability?

        struct Capability: Decodable {
            let duration: Int?
        }

        struct Streams: Decodable {
            let stream: Formats?
            struct Formats: Decodable {
                let h264: [Source]?
                let h265: [Source]?
                var mp4: [Source] { (h264 ?? []) + (h265 ?? []) }
            }
        }

        struct Source: Decodable {
            let masterUrl: String?
            let backupUrls: [String]?
            var url: URL? {
                ([masterUrl].compactMap { $0 } + (backupUrls ?? []))
                    .lazy.compactMap(httpsMediaURL).first
            }
        }
    }
}

struct WireImage: Decodable {
    let url: String?
    let urlDefault: String?
    let urlPre: String?
    let width: Double?
    let height: Double?
    let infoList: [Variant]?

    struct Variant: Decodable {
        let imageScene: String?
        let url: String?
    }

    var photo: Photo? {
        let variants = infoList ?? []
        let candidates = [urlDefault, variants.first { $0.imageScene == "WB_DFT" }?.url, url, urlPre]
            + variants.map(\.url)
        guard let url = candidates.compactMap({ $0 }).lazy.compactMap(httpsMediaURL).first else {
            return nil
        }
        let ratio = if let width, let height, width > 0, height > 0 { width / height } else { 0.8 }
        return Photo(.remote(url), ratio: ratio)
    }
}

struct WireText: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let scalar = try decoder.singleValueContainer()
        if let string = try? scalar.decode(String.self) { value = string }
        else if let number = try? scalar.decode(Int64.self) { value = String(number) }
        else { value = try scalar.decode(Decimal.self).description }
    }
}

private func httpsMediaURL(_ value: String) -> URL? {
    guard var parts = URLComponents(string: value),
          parts.host != nil, let scheme = parts.scheme?.lowercased(),
          scheme == "http" || scheme == "https" else { return nil }
    parts.scheme = "https"
    return parts.url
}

private extension Optional where Wrapped == String {
    var nonempty: String? {
        guard let text = self?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }
}

import Foundation

struct ProxyConfiguration: Equatable, Sendable {
    let baseURL: URL
    let token: String

    var hostDisplay: String {
        baseURL.host() ?? baseURL.absoluteString
    }

    init(address: String, token: String) throws {
        var normal = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let scheme = normal?.scheme?.lowercased(),
              let host = normal?.host, !host.isEmpty, normal?.user == nil, normal?.password == nil,
              normal?.query == nil, normal?.fragment == nil else {
            throw ProxyError.invalidAddress
        }
        #if DEBUG
        let localHTTP = scheme == "http" && Self.isLocalTestHost(host.lowercased())
        #else
        let localHTTP = false
        #endif
        guard scheme == "https" || localHTTP else { throw ProxyError.invalidAddress }
        normal?.scheme = scheme
        guard let baseURL = normal?.url else { throw ProxyError.invalidAddress }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.utf8.count >= 32, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ProxyError.invalidToken
        }
        self.baseURL = baseURL
        self.token = token
    }

    #if DEBUG
    private static func isLocalTestHost(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4,
              zip(parts, octets).allSatisfy({ pair in pair.0 == String(pair.1) }) else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (172, 16...31), (192, 168): return true
        default: return false
        }
    }
    #endif
}

struct ProxyClient: Sendable {
    let configuration: ProxyConfiguration
    let imageCacheID = UUID()
    private let session: URLSession
    private(set) var tikHubKey: String?

    init(configuration: ProxyConfiguration, session: URLSession = ProxyClient.privateSession) {
        self.configuration = configuration
        self.session = session
    }

    var hasTikHubKey: Bool { tikHubKey != nil }

    func usingTikHubKey(_ key: String?) -> Self {
        var client = self
        client.tikHubKey = key
        return client
    }

    func healthCheck() async throws {
        let request = makeRequest(["healthz"], parameters: [:], authenticated: false)
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
    }

    func me() async throws -> UserProfile {
        let payload: UserProfilePayload = try await get(["v1", "me"], parameters: [:])
        return try payload.signedInProfile()
    }

    func checkWebLogin() async throws {
        let (data, response) = try await session.data(for: makeRequest(["v1", "session"], parameters: [:]))
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            throw ProxyError.service(404, "app_login_disabled", nil)
        }
        try check(response, data: data)
    }

    func submitWebSession(cookies: [String: String]) async throws -> UserProfile {
        var request = makeRequest(["v1", "session"], parameters: [:])
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["cookies": cookies])
        let payload: UserProfilePayload = try await decode(request)
        return try payload.signedInProfile()
    }

    func feed(after cursor: FeedCursor?, channel: FeedChannel = .recommend) async throws -> FeedPage {
        var parameters: [String: String] = [:]
        if let cursor {
            parameters["cursor_score"] = cursor.score
            parameters["note_index"] = String(cursor.index)
        }
        if channel != .recommend {
            parameters["category"] = channel.rawValue
        }
        let payload: FeedPayload = try await get(["v1", "feed"], parameters: parameters)
        return payload.page(after: cursor)
    }

    func search(
        query: String,
        page: Int = 1,
        sort: SearchSort = .general,
        noteType: SearchNoteType = .all
    ) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchPage(notes: [], hasMore: false) }
        var parameters: [String: String] = [
            "q": trimmed,
            "page": String(max(1, page)),
        ]
        if sort != .general { parameters["sort"] = sort.rawValue }
        if noteType != .all { parameters["note_type"] = String(noteType.rawValue) }
        let payload: SearchPayload = try await get(["v1", "search"], parameters: parameters)
        return payload.page
    }

    func detail(for note: Note) async throws -> NoteDetail {
        guard let token = note.token,
              note.id.range(of: #"\A[A-Za-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil
        else { throw ProxyError.noteUnavailable }
        let payload: DetailPayload = try await get(
            ["v1", "notes", note.id], parameters: ["xsec_token": token]
        )
        return try payload.detail(for: note)
    }

    func comments(for note: Note, cursor: String? = nil) async throws -> CommentsPage {
        guard note.id.range(of: #"\A[A-Za-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil,
              note.token != nil || hasTikHubKey
        else { return CommentsPage(comments: [], cursor: nil, hasMore: false) }
        var parameters: [String: String] = [:]
        if !hasTikHubKey { parameters["xsec_token"] = note.token }
        if let cursor, !cursor.isEmpty {
            parameters["cursor"] = cursor
        }
        let payload: CommentsPayload = try await decode(
            makeRequest(["v1", "notes", note.id, "comments"], parameters: parameters, tikHubKey: tikHubKey)
        )
        return payload.page
    }

    func tikHubVideoURL(noteID: String) async throws -> URL {
        guard let tikHubKey,
              noteID.range(of: #"\A[A-Za-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil
        else { throw ProxyError.noteUnavailable }
        let request = makeRequest(["v1", "notes", noteID, "video"], parameters: [:], tikHubKey: tikHubKey)
        let payload: VideoSource = try await decode(request)
        guard payload.url.scheme == "https", payload.url.host() != nil else {
            throw ProxyError.invalidResponse
        }
        return payload.url
    }

    private struct VideoSource: Decodable { let url: URL }

    func image(at url: URL) async throws -> Data {
        let request = makeRequest(["v1", "media"], parameters: ["url": url.absoluteString])
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        guard response.mimeType?.hasPrefix("image/") == true else { throw ProxyError.invalidResponse }
        return data
    }

    func downloadVideo(at url: URL) async throws -> URL {
        let request = makeRequest(["v1", "media"], parameters: ["url": url.absoluteString])
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try check(response)
        guard response.mimeType == "video/mp4" else { throw ProxyError.invalidResponse }
        try Task.checkCancellation()
        let local = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString).appendingPathExtension("mp4")
        try FileManager.default.moveItem(at: temporary, to: local)
        return local
    }

    func makeRequest(
        _ path: [String],
        parameters: [String: String],
        authenticated: Bool = true,
        tikHubKey: String? = nil
    ) -> URLRequest {
        let url = path.reduce(configuration.baseURL) { $0.appending(path: $1) }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if !parameters.isEmpty {
            parts.queryItems = parameters.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
            // The proxy decodes query parameters as form data, where a literal plus means a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!)
        if authenticated {
            request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
            if let tikHubKey { request.setValue(tikHubKey, forHTTPHeaderField: "X-TikHub-API-Key") }
        }
        return request
    }

    private func get<T: Decodable>(_ path: [String], parameters: [String: String]) async throws -> T {
        try await decode(makeRequest(path, parameters: parameters))
    }

    private func decode<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(Envelope<T>.self, from: data).data
        } catch {
            throw ProxyError.invalidResponse
        }
    }

    private func check(_ response: URLResponse, data: Data? = nil) throws {
        guard let http = response as? HTTPURLResponse else { throw ProxyError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let detail = data.flatMap { try? JSONDecoder().decode(ErrorBody.self, from: $0).detail }
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            throw ProxyError.service(http.statusCode, detail, retry)
        }
    }

    private struct ErrorBody: Decodable { let detail: String }

    private static let privateSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

enum ProxyError: LocalizedError {
    case invalidAddress, invalidToken, keychain, invalidResponse, noteUnavailable, signInRequired
    case invalidTikHubKey, proxyRequired
    case service(Int, String?, Int?)

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            #if DEBUG
            "请输入 HTTPS 服务地址或局域网 HTTP 测试地址。"
            #else
            "请输入有效的 HTTPS 服务地址。"
            #endif
        case .invalidToken: "请输入代理服务生成的 Bearer token。"
        case .keychain: "无法访问钥匙串，请解锁设备后重试。"
        case .invalidResponse: "代理返回了无法读取的数据。"
        case .noteUnavailable: "这篇笔记暂时无法打开。"
        case .signInRequired: "请先在小红书网页完成登录。"
        case .invalidTikHubKey: "请输入有效的 TikHub API Key。"
        case .proxyRequired: "请先连接私有代理。"
        case .service(_, "tikhub_invalid_key", _),
             .service(_, "tikhub_key_rejected", _): "TikHub 拒绝了此 API Key，请检查密钥及接口权限。"
        case .service(_, "tikhub_insufficient_balance", _): "TikHub 余额不足。"
        case .service(_, "tikhub_content_unavailable", _): "TikHub 暂时无法读取这篇公开笔记。"
        case .service(_, "tikhub_video_unavailable", _): "TikHub 未返回可通过代理播放的视频地址。"
        case .service(_, "tikhub_unavailable", _): "TikHub 暂时不可用，请稍后重试。"
        case .service(_, "tikhub_timeout", _): "代理等待 TikHub 响应超时。"
        case .service(_, "tikhub_network_error", _): "代理连接 TikHub 失败。"
        case .service(_, "tikhub_invalid_json", _): "TikHub 返回的响应无法读取为 JSON。"
        case .service(_, "tikhub_invalid_response", _): "TikHub 响应缺少有效的数据。"
        case .service(_, "tikhub_invalid_comments", _): "TikHub 返回的评论列表格式无法识别。"
        case .service(_, "tikhub_invalid_comment_cursor", _): "TikHub 返回的分页信息不完整，暂时无法加载更多评论。"
        case .service(_, "tikhub_http_400", _): "TikHub 拒绝了评论或视频请求（HTTP 400）。"
        case .service(_, let detail?, _) where detail.hasPrefix("tikhub_http_"):
            "TikHub 请求失败（HTTP \(Int(detail.dropFirst("tikhub_http_".count)) ?? 502)）。"
        case .service(401, _, _): "代理 token 无效，请在连接设置中更新。"
        case .service(_, "cookie_unavailable", _): "代理没有可用的小红书会话，请在连接设置中登录。"
        case .service(_, "upstream_session_expired", _): "小红书登录已失效，请在连接设置中重新登录。"
        case .service(_, "invalid_session", _): "小红书未确认登录，请在网页完成登录后重试。"
        case .service(_, "app_login_disabled", _): "此代理未启用 App 网页登录。"
        case .service(_, "session_storage_unavailable", _): "代理无法保存登录会话，请检查服务端配置。"
        case .service(_, "upstream_access_denied", _): "小红书拒绝了代理请求，代理已暂停访问。"
        case .service(_, "comments_unavailable", _): "此代理暂未开放评论读取。"
        case .service(_, _, let delay?) where delay > 0: "服务暂时繁忙，请等待 \(delay) 秒后重试。"
        case .service: "代理服务暂时不可用。"
        }
    }
}

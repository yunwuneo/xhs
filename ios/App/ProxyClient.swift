import Foundation

struct ProxyConfiguration: Equatable, Sendable {
    let baseURL: URL
    let token: String

    var hostDisplay: String {
        baseURL.host() ?? baseURL.absoluteString
    }

    init(address: String, token: String) throws {
        var normal = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines))
        guard normal?.scheme?.lowercased() == "https",
              normal?.host?.isEmpty == false, normal?.user == nil, normal?.password == nil,
              normal?.query == nil, normal?.fragment == nil else {
            throw ProxyError.invalidAddress
        }
        normal?.scheme = "https"
        guard let baseURL = normal?.url else { throw ProxyError.invalidAddress }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.utf8.count >= 32, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ProxyError.invalidToken
        }
        self.baseURL = baseURL
        self.token = token
    }
}

struct ProxyClient: Sendable {
    let configuration: ProxyConfiguration
    let imageCacheID = UUID()
    private let session: URLSession

    init(configuration: ProxyConfiguration, session: URLSession = ProxyClient.privateSession) {
        self.configuration = configuration
        self.session = session
    }

    func healthCheck() async throws {
        let request = makeRequest(["healthz"], parameters: [:], authenticated: false)
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
    }

    func me() async throws -> UserProfile {
        let payload: UserProfilePayload = try await get(["v1", "me"], parameters: [:])
        return payload.profile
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
        guard let token = note.token,
              note.id.range(of: #"\A[A-Za-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil
        else { return CommentsPage(comments: [], cursor: nil, hasMore: false) }
        var parameters = ["xsec_token": token]
        if let cursor, !cursor.isEmpty {
            parameters["cursor"] = cursor
        }
        let payload: CommentsPayload = try await get(
            ["v1", "notes", note.id, "comments"], parameters: parameters
        )
        return payload.page
    }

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
        authenticated: Bool = true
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
        }
        return request
    }

    private func get<T: Decodable>(_ path: [String], parameters: [String: String]) async throws -> T {
        let (data, response) = try await session.data(for: makeRequest(path, parameters: parameters))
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
    case invalidAddress, invalidToken, keychain, invalidResponse, noteUnavailable
    case service(Int, String?, Int?)

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "请输入有效的 HTTPS 服务地址。"
        case .invalidToken: "请输入代理服务生成的 Bearer token。"
        case .keychain: "无法访问钥匙串，请解锁设备后重试。"
        case .invalidResponse: "代理返回了无法读取的数据。"
        case .noteUnavailable: "这篇笔记暂时无法打开。"
        case .service(401, _, _): "代理 token 无效，请在连接设置中更新。"
        case .service(_, "cookie_unavailable", _),
             .service(_, "upstream_session_expired", _): "服务端的小红书会话需要更新。"
        case .service(_, "upstream_access_denied", _): "服务端已暂停上游请求。"
        case .service(_, _, let delay?) where delay > 0: "服务暂时繁忙，请等待 \(delay) 秒后重试。"
        case .service: "代理服务暂时不可用。"
        }
    }
}

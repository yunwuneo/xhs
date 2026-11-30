import Foundation
import Testing
@testable import Qing

struct ProxyClientTests {
    private let token = String(repeating: "t", count: 32)

    @Test func recommendationDecodesMediaAndKeepsCursor() async throws {
        let client = try mockClient()
        let page = try await client.feed(after: nil)
        let note = try #require(page.notes.first)
        #expect(page.notes.count == 1)
        #expect(note.id == "abc")
        #expect(note.title == "推荐标题")
        #expect(note.author == "作者")
        #expect(note.authorAvatar == URL(string: "https://sns-avatar.xhscdn.com/avatar.jpg"))
        #expect(note.likes == "12")
        #expect(note.cover?.media == .remote(URL(string: "https://pic.xhscdn.com/cover.jpg")!))
        #expect(note.cover?.ratio == 0.8)
        let cursor = try #require(page.next)
        #expect(cursor == FeedCursor(score: "1700000000000000123", index: 2))
        let end = try await client.feed(after: cursor)
        #expect(end.notes.isEmpty)
        #expect(end.next == nil)
    }

    @Test func noteAndImageUseAuthenticatedProxyRoutes() async throws {
        let client = try mockClient()
        let page = try await client.feed(after: nil)
        let detail = try await client.detail(for: try #require(page.notes.first))
        #expect(detail.title == "笔记详情")
        #expect(detail.body == "示例正文")
        #expect(detail.photos.count == 1)
        #expect(detail.tags == ["咖啡探店"])
        #expect(detail.ipLocation == "上海")
        #expect(detail.collects == "34")
        #expect(detail.comments == "5")
        #expect(detail.video?.absoluteString == "https://video.xhscdn.com/demo.mp4")
        let cover = try #require(URL(string: "https://pic.xhscdn.com/image.jpg?k=x+y"))
        #expect(try await client.image(at: cover) == Data([0xFF, 0xD8, 0xFF, 0xD9]))
    }

    @Test func searchCommentsHealthAndProfileUseProxyRoutes() async throws {
        let client = try mockClient()
        try await client.healthCheck()
        let profile = try await client.me()
        #expect(profile.nickname == "Qing 用户")
        #expect(profile.redId == "10086")

        let search = try await client.search(query: "咖啡", page: 1, sort: .latest, noteType: .image)
        #expect(search.notes.count == 1)
        #expect(search.notes.first?.id == "search1")
        #expect(search.hasMore == true)

        let feed = try await client.feed(after: nil)
        let note = try #require(feed.notes.first)
        let comments = try await client.comments(for: note)
        #expect(comments.comments.count == 1)
        #expect(comments.comments.first?.author == "热心读者")
        #expect(comments.comments.first?.isAuthor == true)
        #expect(comments.comments.first?.subComments.count == 1)
        #expect(comments.cursor == "next-c")
        #expect(comments.hasMore == true)
    }

    @Test func validatesPrivateConnection() throws {
        #expect(throws: ProxyError.self) {
            try ProxyConfiguration(address: "http://proxy.example", token: token)
        }
        #expect(throws: ProxyError.self) {
            try ProxyConfiguration(address: "https://user@proxy.example", token: token)
        }
        #expect(throws: ProxyError.self) {
            try ProxyConfiguration(address: "https://proxy.example", token: "short")
        }
    }

    #if DEBUG
    @Test func allowsLocalHTTPForTestingAndWebLogin() async throws {
        for address in ["http://192.168.1.20:8000", "http://10.0.0.1", "http://172.31.0.1",
                        "http://127.0.0.1:8000", "http://localhost", "http://mac.local"] {
            let config = try ProxyConfiguration(address: address, token: token)
            #expect(config.baseURL.absoluteString == address)
        }
        let config = try ProxyConfiguration(address: "http://127.0.0.1:8000/private/", token: token)
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [MockProxy.self]
        let client = ProxyClient(configuration: config, session: URLSession(configuration: session))
        try await client.checkWebLogin()
        let profile = try await client.submitWebSession(cookies: ["a1": "test", "web_session": "valid"])
        #expect(profile.nickname == "已验证用户")
        for address in ["http://172.15.0.1", "http://172.32.0.1", "http://192.169.1.20",
                        "http://192.168.1.20.example.com", "http://localhost.example.com"] {
            #expect(throws: ProxyError.self) {
                try ProxyConfiguration(address: address, token: token)
            }
        }
    }
    #endif

    @Test func verifiesWebLoginWithProxyAndRejectsGuestProfiles() async throws {
        let client = try mockClient()
        try await client.checkWebLogin()
        let profile = try await client.submitWebSession(cookies: ["a1": "test", "web_session": "valid"])
        #expect(profile.nickname == "已验证用户")
        do {
            _ = try await client.submitWebSession(cookies: ["a1": "test", "web_session": "guest"])
            Issue.record("Guest session was accepted")
        } catch ProxyError.signInRequired {
            // A guest profile is not a signed-in account.
        }
    }

    @Test func tikhubKeyTravelsOnlyOnPublicCommentAndVideoRequests() async throws {
        let client = try mockClient().usingTikHubKey("test-tikhub-key")
        let feed = try await client.feed(after: nil)
        let note = try #require(feed.notes.first)
        let page = try await client.comments(for: note)
        #expect(page.comments.first?.content == "TikHub comment")
        let cursor = try #require(page.cursor)
        let next = try await client.comments(for: note, cursor: cursor)
        #expect(next.comments.first?.content == "Next page")
        #expect(next.hasMore == false)
        #expect(try await client.tikHubVideoURL(noteID: note.id).absoluteString
                == "https://video.xhscdn.com/tikhub.mp4")
    }

    @MainActor
    @Test func tikHubToggleControlsActivationWhilePreservingSavedKey() throws {
        let suiteName = "personal.xhs.qing.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var secrets: [String: String] = [:]
        func makeConnection() -> Connection {
            Connection(
                defaults: defaults,
                readSecret: { secrets[$0] ?? "" },
                writeSecret: { value, account in secrets[account] = value },
                removeSecret: { secrets.removeValue(forKey: $0) },
                ignoreLaunchArguments: true
            )
        }

        let connection = makeConnection()
        let client = try mockClient()
        let profile = UserProfile(nickname: "测试用户", redId: "10086", avatar: nil, desc: nil)
        try connection.save(client: client, profile: profile)

        #expect(connection.hasSavedTikHubKey == false)
        #expect(connection.tikHubEnabled == false)
        #expect(connection.isTikHubActive == false)
        #expect(connection.library.proxy?.hasTikHubKey == false)

        // Saving a key for the first time enables TikHub automatically.
        try connection.saveTikHubKey("test-tikhub-key")
        #expect(connection.hasSavedTikHubKey == true)
        #expect(connection.tikHubEnabled == true)
        #expect(connection.isTikHubActive == true)
        #expect(connection.library.proxy?.hasTikHubKey == true)

        // Turning the switch off stops sending the key while keeping it saved.
        let revisionBeforeDisable = connection.revision
        try connection.setTikHubEnabled(false)
        #expect(connection.hasSavedTikHubKey == true)
        #expect(connection.tikHubEnabled == false)
        #expect(connection.isTikHubActive == false)
        #expect(connection.library.proxy?.hasTikHubKey == false)
        #expect(connection.revision != revisionBeforeDisable)

        // Persisted disabled state survives app relaunch.
        let relaunched = makeConnection()
        #expect(relaunched.hasSavedTikHubKey == true)
        #expect(relaunched.tikHubEnabled == false)
        #expect(relaunched.isTikHubActive == false)
        #expect(relaunched.library.proxy?.hasTikHubKey == false)

        // Updating the key while disabled keeps TikHub turned off.
        try relaunched.saveTikHubKey("rotated-tikhub-key")
        #expect(relaunched.hasSavedTikHubKey == true)
        #expect(relaunched.tikHubEnabled == false)
        #expect(relaunched.library.proxy?.hasTikHubKey == false)

        // Turning the switch back on activates the updated key.
        try relaunched.setTikHubEnabled(true)
        #expect(relaunched.isTikHubActive == true)
        #expect(relaunched.library.proxy?.tikHubKey == "rotated-tikhub-key")

        // Removing the key disables TikHub and clears saved state.
        try relaunched.saveTikHubKey("")
        #expect(relaunched.hasSavedTikHubKey == false)
        #expect(relaunched.tikHubEnabled == false)
        #expect(relaunched.isTikHubActive == false)
        #expect(relaunched.library.proxy?.hasTikHubKey == false)
    }

    @Test func commentSearchHighlightsRenderWithoutMarkerAndKeepTheirExactQuery() {
        let comment = CommentSearchHighlight.render("试试 #大语言模型备案[搜索高亮]# 和 #C++ & Swift[搜索高亮]#。#普通话题#")
        #expect(String(comment.characters) == "试试 大语言模型备案 和 C++ & Swift。#普通话题#")
        let queries = comment.runs.compactMap { $0.link }.compactMap(CommentSearchHighlight.keyword(in:))
        #expect(queries == ["大语言模型备案", "C++ & Swift"])
    }

    @Test func formatsCountsAndDurations() {
        #expect(Formatters.compactCount("128") == "128")
        #expect(Formatters.compactCount("128", delta: 1) == "129")
        #expect(Formatters.compactCount("12400") == "1.2万")
        #expect(Formatters.compactCount("150000") == "15万")
        #expect(Formatters.duration(85) == "01:25")
        #expect(Formatters.duration(nil) == nil)
    }

    private func mockClient() throws -> ProxyClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockProxy.self]
        return ProxyClient(
            configuration: try ProxyConfiguration(address: "https://proxy.example/private/", token: token),
            session: URLSession(configuration: config)
        )
    }
}

private final class MockProxy: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, ["proxy.example", "127.0.0.1"].contains(url.host ?? "") else {
            return respond(404, Data())
        }
        if url.path == "/private/healthz" {
            return respondJSON(#"{"status":"ok"}"#)
        }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer " + String(repeating: "t", count: 32)
        else { return respond(401, Data()) }

        if let key = request.value(forHTTPHeaderField: "X-TikHub-API-Key") {
            guard key == "test-tikhub-key" else { return respond(403, Data()) }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            switch url.path {
            case "/private/v1/notes/abc/comments" where items.isEmpty:
                return respondJSON(#"{"data":{"comments":[{"id":"tk1","content":"TikHub comment"}],"cursor":"a+b","has_more":true}}"#)
            case "/private/v1/notes/abc/comments" where items == [URLQueryItem(name: "cursor", value: "a+b")]:
                return respondJSON(#"{"data":{"comments":[{"id":"tk2","content":"Next page"}],"has_more":false}}"#)
            case "/private/v1/notes/abc/video" where items.isEmpty:
                return respondJSON(#"{"data":{"url":"https://video.xhscdn.com/tikhub.mp4"}}"#)
            default:
                return respond(400, Data())
            }
        }

        if url.path == "/private/v1/session" {
            guard request.httpMethod == "POST" else { return respond(204, Data()) }
            let body = request.httpBody ?? request.httpBodyStream.flatMap { stream -> Data? in
                stream.open()
                defer { stream.close() }
                var data = Data()
                var bytes = [UInt8](repeating: 0, count: 256)
                var read = stream.read(&bytes, maxLength: bytes.count)
                while read > 0 {
                    data.append(contentsOf: bytes.prefix(read))
                    read = stream.read(&bytes, maxLength: bytes.count)
                }
                return read == 0 ? data : nil
            }
            guard let body,
                  let payload = try? JSONDecoder().decode([String: [String: String]].self, from: body),
                  payload["cookies"]?["a1"] == "test",
                  let session = payload["cookies"]?["web_session"]
            else { return respond(422, Data()) }
            if session == "valid" {
                return respondJSON(#"{"data":{"guest":false,"user_id":"account","nickname":"已验证用户"}}"#)
            }
            if session == "guest" {
                return respondJSON(#"{"data":{"guest":true,"user_id":"guest"}}"#)
            }
            return respond(422, Data())
        }

        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
        switch (url.path, query) {
        case ("/private/v1/me", nil):
            respondJSON(#"{"data":{"nickname":"Qing 用户","red_id":"10086"}}"#)
        case ("/private/v1/feed", nil):
            respondJSON("""
                {"data":{"items":[{"id":"abc","xsec_token":"+a=","note_card":{
                "type":"video","display_title":"推荐标题",
                "user":{"nick_name":"作者","avatar":"http://sns-avatar.xhscdn.com/avatar.jpg"},
                "interact_info":{"liked_count":12},"cover":{"width":400,"height":500,
                "info_list":[{"image_scene":"WB_DFT","url":"http://pic.xhscdn.com/cover.jpg"}]}
                }},{"id":"other","model_type":"banner"}],"cursor_score":1700000000000000123}}
                """)
        case ("/private/v1/feed", "cursor_score=1700000000000000123&note_index=2"):
            respondJSON(#"{"data":{"items":[],"cursor_score":23,"has_more":false}}"#)
        case ("/private/v1/search", "note_type=2&page=1&q=%E5%92%96%E5%95%A1&sort=time_descending"):
            respondJSON("""
                {"data":{"has_more":true,"items":[{"id":"search1","xsec_token":"tok","note_card":{
                "type":"normal","display_title":"手冲咖啡指南","user":{"nick_name":"咖啡师"},
                "interact_info":{"liked_count":"99"},
                "cover":{"width":600,"height":800,"url_default":"https://pic.xhscdn.com/coffee.jpg"}
                }}]}}
                """)
        case ("/private/v1/notes/abc/comments", "xsec_token=%2Ba%3D"):
            respondJSON("""
                {"data":{"has_more":true,"cursor":"next-c","comments":[{"id":"cm1","content":"很有帮助",
                "create_time":1700000000000,"ip_location":"北京","like_count":"8","show_tags":["is_author"],
                "user_info":{"nickname":"热心读者"},
                "sub_comment_count":"1",
                "sub_comments":[{"id":"cm1-1","content":"谢谢支持","user_info":{"nickname":"作者"}}]
                }]}}
                """)
        case ("/private/v1/notes/abc", "xsec_token=%2Ba%3D"):
            respondJSON("""
                {"data":{"items":[{"id":"abc","note_card":{"title":"笔记详情","desc":"示例正文",
                "ip_location":"上海","tag_list":[{"name":"咖啡探店"}],
                "interact_info":{"liked_count":12,"collected_count":34,"comment_count":5},
                "image_list":[{"url_default":"https://pic.xhscdn.com/image.jpg"}],
                "video":{"media":{"stream":{"h264":[{"master_url":"https://video.xhscdn.com/demo.mp4"}]}}}
                }}]}}
                """)
        case ("/private/v1/media", "url=https://pic.xhscdn.com/image.jpg?k%3Dx%2By"):
            respond(200, Data([0xFF, 0xD8, 0xFF, 0xD9]), type: "image/jpeg")
        default:
            respond(404, Data())
        }
    }

    private func respondJSON(_ json: String) { respond(200, Data(json.utf8)) }

    private func respond(_ status: Int, _ data: Data, type: String = "application/json") {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

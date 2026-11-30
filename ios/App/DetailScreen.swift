import AVKit
import SwiftUI

struct DetailScreen: View {
    let note: Note
    let library: Library
    var onTagTap: ((String) -> Void)?

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var detail: NoteDetail?
    @State private var error: String?
    @State private var loading = true
    @State private var retry = 0
    @State private var currentPhotoIndex = 0
    @State private var lightboxIndex: Int?
    @State private var showHeartBurst = false

    @State private var comments: [Comment] = []
    @State private var commentsCursor: String?
    @State private var hasMoreComments = false
    @State private var loadingComments = false
    @State private var commentsLoaded = false
    @State private var commentsError: (any Error)?

    private var photos: [Photo] {
        if let list = detail?.photos, !list.isEmpty { return list }
        return note.cover.map { [$0] } ?? []
    }

    private var resolvedTitle: String { detail?.title ?? note.title }
    private var resolvedAuthor: String? { detail?.author ?? note.author }
    private var resolvedAvatar: URL? { detail?.authorAvatar ?? note.authorAvatar }
    private var resolvedTags: [String] {
        let detailTags = detail?.tags ?? []
        return detailTags.isEmpty ? note.tags : detailTags
    }
    private var resolvedLocation: String? { detail?.ipLocation ?? note.ipLocation }

    private var liked: Bool { appState.isLiked(note.id) }
    private var bookmarked: Bool { appState.isBookmarked(note.id) }
    private var canLoadComments: Bool { detail != nil || library.proxy?.hasTikHubKey == true }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    mediaStage
                    editorialContent
                    commentsSection
                        .id("comments-anchor")
                }
                .padding(.bottom, 108)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.canvas.ignoresSafeArea())
            .navigationTitle(resolvedAuthor ?? "笔记详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: shareSummary) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Menu {
                        Button(bookmarked ? "移出收藏" : "加入收藏", systemImage: bookmarked ? "bookmark.slash" : "bookmark") {
                            appState.toggleBookmark(for: note)
                        }
                        Button("复制全文", systemImage: "doc.on.doc") {
                            appState.copyText(shareSummary, confirmation: "已复制笔记文案")
                        }
                        if !photos.isEmpty {
                            Button("全屏查看图片", systemImage: "arrow.up.left.and.arrow.down.right") {
                                lightboxIndex = currentPhotoIndex
                            }
                        }
                        if let author = resolvedAuthor {
                            Divider()
                            Button("屏蔽作者「\(author)」", systemImage: "eye.slash", role: .destructive) {
                                appState.blockAuthor(author)
                                dismiss()
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                floatingActionDock(scrollToComments: {
                    if canLoadComments && !commentsLoaded {
                        Task { await loadCommentsInitial() }
                    }
                    withAnimation(.spring(duration: 0.35)) {
                        scrollProxy.scrollTo("comments-anchor", anchor: .top)
                    }
                })
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { lightboxIndex != nil },
            set: { if !$0 { lightboxIndex = nil } }
        )) {
            PhotoLightboxView(
                photos: photos,
                proxy: library.proxy,
                currentIndex: lightboxIndex ?? 0
            )
        }
        .onAppear {
            appState.recordVisit(note)
        }
        .task(id: retry) {
            await load()
        }
    }

    @ViewBuilder
    private var mediaStage: some View {
        if let client = library.proxy, detail?.video != nil || (note.isVideo && client.hasTikHubKey) {
            InlineVideoStage(
                url: detail?.video,
                noteID: note.id,
                cover: photos.first,
                duration: detail?.videoDuration ?? note.videoDuration,
                proxy: client
            )
        } else if !photos.isEmpty {
            VStack(spacing: 10) {
                let stageRatio = max(0.75, min(1.45, photos[0].ratio))
                ZStack {
                    if photos.count == 1 {
                        PhotoView(media: photos[0].media, proxy: library.proxy, contentMode: .fill, maxPixelSize: 1800)
                            .aspectRatio(stageRatio, contentMode: .fit)
                            .contentShape(.rect)
                            .onTapGesture(count: 2) { triggerDoubleTapLike() }
                            .onTapGesture(count: 1) { lightboxIndex = 0 }
                            .accessibilityLabel("笔记图片，轻点查看大图，双击喜欢")
                    } else {
                        TabView(selection: $currentPhotoIndex) {
                            ForEach(photos.indices, id: \.self) { index in
                                PhotoView(media: photos[index].media, proxy: library.proxy, contentMode: .fit, maxPixelSize: 1800)
                                    .background(Palette.card)
                                    .contentShape(.rect)
                                    .onTapGesture(count: 2) { triggerDoubleTapLike() }
                                    .onTapGesture(count: 1) { lightboxIndex = index }
                                    .tag(index)
                                    .accessibilityLabel("第 \(index + 1) 张图片，共 \(photos.count) 张")
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .aspectRatio(stageRatio, contentMode: .fit)
                        .accessibilityIdentifier("photo-gallery")
                    }

                    if showHeartBurst {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 76, weight: .bold))
                            .foregroundStyle(Palette.accent)
                            .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if photos.count > 1 {
                        Text("\(currentPhotoIndex + 1) / \(photos.count)")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.48), in: .capsule)
                            .overlay {
                                Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                            }
                            .padding(12)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        lightboxIndex = currentPhotoIndex
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.black.opacity(0.45), in: .circle)
                            .overlay {
                                Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                            }
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .accessibilityLabel("全屏查看大图")
                }
                .background(Palette.card)

                if photos.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(photos.indices, id: \.self) { index in
                            Capsule()
                                .fill(index == currentPhotoIndex ? Palette.accent : Color.secondary.opacity(0.28))
                                .frame(width: index == currentPhotoIndex ? 16 : 6, height: 6)
                                .animation(.spring(duration: 0.25), value: currentPhotoIndex)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private var editorialContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let author = resolvedAuthor {
                HStack(spacing: 10) {
                    AvatarView(name: author, avatarURL: resolvedAvatar, proxy: library.proxy, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(author)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let subline = authorSubline {
                            Text(subline)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let category = note.category {
                        Text(category)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Palette.accentSoft, in: .capsule)
                    }
                }
            }

            Text(resolvedTitle)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .accessibilityAddTraits(.isHeader)

            if let bodyText = detail?.body {
                Text(bodyText)
                    .font(.body)
                    .foregroundStyle(.primary.opacity(0.9))
                    .lineSpacing(6.5)
                    .textSelection(.enabled)
            } else if loading {
                VStack(alignment: .leading, spacing: 10) {
                    Capsule().fill(Palette.placeholder).frame(height: 13).shimmer()
                    Capsule().fill(Palette.placeholder).frame(height: 13).shimmer()
                    Capsule().fill(Palette.placeholder).frame(width: 210, height: 13).shimmer()
                }
                .padding(.top, 4)
            }

            if !resolvedTags.isEmpty {
                FlowTagsView(tags: resolvedTags, onTap: search)
            }

            if note.isVideo && detail != nil && detail?.video == nil {
                HStack(spacing: 8) {
                    Image(systemName: "video.slash")
                    Text("这篇笔记的视频直链暂不可用，可继续浏览图文内容。")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.elevatedSurface, in: .rect(cornerRadius: 12, style: .continuous))
            }

            if let error, !loading {
                HStack(spacing: 12) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重试") { retry += 1 }
                        .font(.footnote.weight(.medium))
                        .buttonStyle(.glass)
                }
                .padding(12)
                .background(Palette.elevatedSurface, in: .rect(cornerRadius: 12, style: .continuous))
            }

            if let footerMeta = footerMetadata {
                Text(footerMeta)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
                .padding(.horizontal, 18)
                .padding(.top, 22)

            HStack {
                let countText = Formatters.compactCount(detail?.comments)
                    ?? (commentsLoaded && commentsError == nil ? "\(comments.count)" : nil)
                Text(countText.map { "共 \($0) 条评论" } ?? "评论")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if loadingComments && comments.isEmpty {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 18)

            if !comments.isEmpty {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(comments) { comment in
                        CommentRowView(comment: comment, proxy: library.proxy, onSearch: search)
                    }
                }
                .padding(.horizontal, 18)

                if hasMoreComments && commentsError.map(canRetryComments) != false {
                    Button {
                        Task { await loadMoreComments() }
                    } label: {
                        HStack(spacing: 6) {
                            if loadingComments { ProgressView().controlSize(.small) }
                            Text(loadingComments ? "加载中..." : "展开更多评论")
                                .font(.footnote.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .padding(.horizontal, 18)
                    .disabled(loadingComments)
                }
            } else if commentsLoaded && commentsError == nil && !loadingComments {
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right")
                    Text("暂时还没有评论")
                }
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
            } else if canLoadComments && !commentsLoaded && !loadingComments {
                Button("加载评论") { Task { await loadCommentsInitial() } }
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 18)
            }

            if let commentsError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(commentsError.localizedDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if comments.isEmpty && canRetryComments(commentsError) {
                        Button("重试评论") { Task { await loadCommentsInitial() } }
                            .font(.footnote.weight(.medium))
                            .disabled(loadingComments)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func floatingActionDock(scrollToComments: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button {
                appState.toggleLike(for: note)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: liked ? "heart.fill" : "heart")
                        .foregroundStyle(liked ? Palette.accent : .primary)
                        .symbolEffect(.bounce, value: liked)
                    Text(Formatters.compactCount(detail?.likes ?? note.likes, delta: liked ? 1 : 0) ?? "喜欢")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)

            Button {
                appState.toggleBookmark(for: note)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(bookmarked ? Palette.accent : .primary)
                        .symbolEffect(.bounce, value: bookmarked)
                    Text(bookmarked ? "已收藏" : (Formatters.compactCount(detail?.collects) ?? "收藏"))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)

            Button(action: scrollToComments) {
                HStack(spacing: 5) {
                    Image(systemName: "bubble.right")
                    Text(Formatters.compactCount(detail?.comments) ?? "\(comments.count)")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel("跳转到评论")

            Spacer()

            Button {
                appState.copyText(shareSummary, confirmation: "已复制笔记文案")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.subheadline.weight(.medium))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("复制文案")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func triggerDoubleTapLike() {
        appState.setLiked(note)
        withAnimation(.spring(duration: 0.28, bounce: 0.35)) {
            showHeartBurst = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.easeOut(duration: 0.22)) {
                showHeartBurst = false
            }
        }
    }

    private var authorSubline: String? {
        let parts = [Formatters.publishDate(detail?.publishTime), resolvedLocation].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var footerMetadata: String? {
        var parts: [String] = []
        if let date = Formatters.publishDate(detail?.publishTime) { parts.append("编辑于 \(date)") }
        if let loc = resolvedLocation { parts.append("IP 属地 \(loc)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var shareSummary: String {
        [resolvedTitle, detail?.body].compactMap { $0 }.joined(separator: "\n\n")
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result = try await library.detail(for: note)
            try Task.checkCancellation()
            withAnimation(.easeOut(duration: 0.2)) {
                detail = result
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
        if !Task.isCancelled, canLoadComments, !commentsLoaded,
           library.isDemo || appState.automaticallyLoadsComments {
            await loadCommentsInitial()
        }
    }

    private func canRetryComments(_ error: any Error) -> Bool {
        switch error {
        case ProxyError.service(_, "comments_unavailable", _),
             ProxyError.service(_, "upstream_access_denied", _),
             ProxyError.service(_, "tikhub_invalid_comment_cursor", _): false
        default: true
        }
    }

    private func search(_ keyword: String) {
        if let onTagTap {
            onTagTap(keyword)
        } else {
            appState.jumpToSearch(tag: keyword)
        }
    }

    private func loadCommentsInitial() async {
        guard !loadingComments else { return }
        loadingComments = true
        commentsError = nil
        defer {
            loadingComments = false
            commentsLoaded = true
        }
        do {
            let page = try await library.comments(for: note, cursor: nil)
            try Task.checkCancellation()
            comments = page.comments
            commentsCursor = page.cursor
            hasMoreComments = page.hasMore
            commentsError = page.paginationIssue.map { ProxyError.service(502, $0, nil) }
        } catch {
            if !Task.isCancelled { commentsError = error }
        }
    }

    private func loadMoreComments() async {
        guard hasMoreComments, !loadingComments, let cursor = commentsCursor else { return }
        loadingComments = true
        commentsError = nil
        defer { loadingComments = false }
        do {
            let page = try await library.comments(for: note, cursor: cursor)
            try Task.checkCancellation()
            var existing = Set(comments.map(\.id))
            comments.append(contentsOf: page.comments.filter { existing.insert($0.id).inserted })
            commentsCursor = page.cursor
            hasMoreComments = page.hasMore
            commentsError = page.paginationIssue.map { ProxyError.service(502, $0, nil) }
        } catch {
            if !Task.isCancelled { commentsError = error }
        }
    }
}

private struct CommentRowView: View {
    let comment: Comment
    let proxy: ProxyClient?
    let onSearch: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarView(name: comment.author, avatarURL: comment.authorAvatar, proxy: proxy, size: 30)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(comment.author)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if comment.isAuthor {
                        Text("作者")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Palette.accentSoft, in: .capsule)
                    }
                    Spacer()
                    if let likes = Formatters.compactCount(comment.likeCount), likes != "0" {
                        HStack(spacing: 3) {
                            Image(systemName: "heart")
                                .font(.system(size: 10))
                            Text(likes)
                                .font(.caption2)
                                .monospacedDigit()
                        }
                        .foregroundStyle(.tertiary)
                    }
                }

                CommentSearchText(content: comment.content, onSearch: onSearch)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineSpacing(3)
                    .textSelection(.enabled)

                let meta = [Formatters.publishDate(comment.createTime), comment.ipLocation]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                if !comment.subComments.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(comment.subComments) { reply in
                            HStack(alignment: .top, spacing: 8) {
                                AvatarView(name: reply.author, avatarURL: reply.authorAvatar, proxy: proxy, size: 22)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 5) {
                                        Text(reply.author)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        if reply.isAuthor {
                                            Text("作者")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(Palette.accent)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Palette.accentSoft, in: .capsule)
                                        }
                                    }
                                    CommentSearchText(content: reply.content, onSearch: onSearch)
                                        .font(.footnote)
                                        .foregroundStyle(.primary.opacity(0.9))
                                        .lineSpacing(2)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.elevatedSurface, in: .rect(cornerRadius: 10, style: .continuous))
                    .padding(.top, 2)
                }
            }
        }
    }
}

private struct CommentSearchText: View {
    let content: String
    let onSearch: (String) -> Void

    var body: some View {
        Text(CommentSearchHighlight.render(content))
            .tint(Palette.accent)
            .environment(\.openURL, OpenURLAction { url in
                guard let keyword = CommentSearchHighlight.keyword(in: url) else { return .discarded }
                onSearch(keyword)
                return .handled
            })
    }
}

enum CommentSearchHighlight {
    static func render(_ content: String) -> AttributedString {
        var result = AttributedString()
        var start = content.startIndex
        for match in content.matches(of: /#([^#\r\n]+)\[搜索高亮\]#/) {
            let keyword = match.output.1.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            var link = URLComponents()
            link.scheme = "suiyue"
            link.host = "search"
            link.queryItems = [URLQueryItem(name: "q", value: keyword)]
            guard let url = link.url else { continue }

            result += AttributedString(content[start..<match.range.lowerBound])
            var highlight = AttributedString(keyword)
            highlight.link = url
            result += highlight
            start = match.range.upperBound
        }
        result += AttributedString(content[start...])
        return result
    }

    static func keyword(in url: URL) -> String? {
        guard url.scheme == "suiyue", url.host() == "search" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "q" })?.value
    }
}

private struct FlowTagsView: View {
    let tags: [String]
    let onTap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    Button {
                        onTap(tag)
                    } label: {
                        Text("#\(tag)")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Palette.accentSoft, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct InlineVideoStage: View {
    let url: URL?
    let noteID: String
    let cover: Photo?
    let duration: Int?
    let proxy: ProxyClient

    @State private var requested = false
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var error: String?

    var body: some View {
        let ratio = max(0.75, min(1.6, cover?.ratio ?? 1.33))
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                if let cover {
                    PhotoView(media: cover.media, proxy: proxy, contentMode: .fill, maxPixelSize: 1400)
                        .overlay(Color.black.opacity(0.28))
                } else {
                    Color.black
                }

                if requested {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                        Text("正在加载视频")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
                } else {
                    VStack(spacing: 10) {
                        Button {
                            requested = true
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.title2)
                                .foregroundStyle(.white)
                                .frame(width: 60, height: 60)
                                .glassEffect(.regular.interactive(), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("播放视频")

                        if let duration = Formatters.duration(duration) {
                            Text(duration)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.5), in: .capsule)
                        }

                        if let error {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.55), in: .capsule)
                        }
                    }
                }
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .background(Color.black)
        .task(id: requested) {
            if requested && player == nil { await play() }
        }
        .onDisappear {
            player?.pause()
            player = nil
            requested = false
            if let file { try? FileManager.default.removeItem(at: file) }
            file = nil
        }
    }

    private func play() async {
        error = nil
        var temporary: URL?
        defer {
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
        }
        do {
            let source: URL
            if let url { source = url }
            else { source = try await proxy.tikHubVideoURL(noteID: noteID) }
            let downloaded = try await proxy.downloadVideo(at: source)
            temporary = downloaded
            let asset = AVURLAsset(url: downloaded)
            guard try await asset.load(.isPlayable) else { throw ProxyError.invalidResponse }
            try Task.checkCancellation()
            let video = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            file = downloaded
            temporary = nil
            player = video
            video.play()
        } catch {
            if !Task.isCancelled {
                self.error = (error as? ProxyError)?.localizedDescription ?? "视频暂时无法播放，请稍后重试"
                requested = false
            }
        }
    }
}

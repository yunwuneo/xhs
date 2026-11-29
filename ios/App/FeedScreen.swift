import Observation
import SwiftUI

@MainActor @Observable
final class FeedStore {
    let channel: FeedChannel
    private(set) var notes: [Note] = []
    private(set) var next: FeedCursor?
    private(set) var loading = false
    private(set) var error: String?
    private var visited: Set<FeedCursor> = []
    private var hasLoaded = false

    init(channel: FeedChannel = .recommend) {
        self.channel = channel
    }

    func loadInitial(using library: Library) async {
        if !hasLoaded { await load(using: library, replacing: true) }
    }

    func refresh(using library: Library) async {
        await load(using: library, replacing: true)
    }

    func loadMore(using library: Library) async {
        guard next != nil, !loading else { return }
        await load(using: library, replacing: false)
    }

    private func load(using library: Library, replacing: Bool) async {
        guard !loading else { return }
        let cursor = replacing ? nil : next
        loading = true
        error = nil
        defer { loading = false }
        do {
            let page = try await library.feed(after: cursor, channel: channel)
            try Task.checkCancellation()
            if replacing {
                notes = []
                visited = []
            }
            if let cursor { visited.insert(cursor) }
            var ids = Set(notes.map(\.id))
            notes.append(contentsOf: page.notes.filter { ids.insert($0.id).inserted })
            next = page.next.flatMap { visited.contains($0) ? nil : $0 }
            hasLoaded = true
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

@MainActor @Observable
final class FeedShelf {
    private var stores: [FeedChannel: FeedStore] = [:]

    func store(for channel: FeedChannel) -> FeedStore {
        if let existing = stores[channel] { return existing }
        let created = FeedStore(channel: channel)
        stores[channel] = created
        return created
    }
}

struct FeedScreen: View {
    let connection: Connection
    let library: Library

    @Environment(AppState.self) private var appState
    @State private var shelf = FeedShelf()
    @State private var selectedChannel: FeedChannel = .recommend
    @State private var selectedNote: Note?
    @State private var showConnectionSheet = false
    @State private var showScrollTop = false
    @Namespace private var zoomNamespace
    @Namespace private var filterNamespace

    private var channels: [FeedChannel] {
        library.isDemo
            ? [.recommend, .food, .home, .travel, .career]
            : FeedChannel.allCases
    }

    private var activeStore: FeedStore {
        shelf.store(for: selectedChannel)
    }

    private var visibleNotes: [Note] {
        activeStore.notes.filter { !appState.isBlocked($0) }
    }

    private var hiddenCount: Int {
        max(0, activeStore.notes.count - visibleNotes.count)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Color.clear
                            .frame(height: 1)
                            .id("feed-top")

                        channelStrip

                        if hiddenCount > 0 {
                            HStack(spacing: 6) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Text("已按屏蔽规则隐藏 \(hiddenCount) 篇笔记")
                                Spacer()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                        }

                        if activeStore.notes.isEmpty && activeStore.loading {
                            MasonrySkeletonGrid()
                                .padding(.horizontal, Metrics.feedOuterPadding)
                        } else if activeStore.notes.isEmpty && activeStore.next == nil {
                            emptyState
                        } else if visibleNotes.isEmpty {
                            allBlockedState
                        } else {
                            MasonryGrid(
                                notes: visibleNotes,
                                proxy: library.proxy,
                                density: appState.density,
                                namespace: zoomNamespace,
                                onNearEnd: {
                                    guard activeStore.next != nil, !activeStore.loading else { return }
                                    Task { await activeStore.loadMore(using: library) }
                                }
                            ) { note in
                                selectedNote = note
                            }
                            .padding(.horizontal, Metrics.feedOuterPadding)

                            paginationFooter
                        }
                    }
                    .padding(.top, 2)
                    .padding(.bottom, 28)
                }
                .onScrollGeometryChange(for: Bool.self) { geo in
                    geo.contentOffset.y > 520
                } action: { _, shouldShow in
                    withAnimation(.spring(duration: 0.25)) {
                        showScrollTop = shouldShow
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if showScrollTop {
                        Button {
                            withAnimation(.spring(duration: 0.35)) {
                                scrollProxy.scrollTo("feed-top", anchor: .top)
                            }
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .glassEffect(.regular.interactive(), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 18)
                        .padding(.bottom, 18)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("回到顶部")
                    }
                }
                .onChange(of: appState.feedScrollToTopTrigger) { _, _ in
                    withAnimation(.spring(duration: 0.35)) {
                        scrollProxy.scrollTo("feed-top", anchor: .top)
                    }
                }
            }
            .background(Palette.canvas.ignoresSafeArea())
            .refreshable {
                await activeStore.refresh(using: library)
            }
            .task(id: selectedChannel) {
                await activeStore.loadInitial(using: library)
            }
            .navigationTitle("发现")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showConnectionSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(library.isDemo ? Color.orange : Palette.online)
                                .frame(width: 7, height: 7)
                            Text(library.isDemo ? "示例模式" : "已连接")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .fixedSize()
                        }
                        .padding(.horizontal, 2)
                    }
                    .accessibilityLabel("连接设置")
                    .accessibilityIdentifier("connection-settings-button")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section("卡片密度") {
                            ForEach(FeedDensity.allCases) { option in
                                Button {
                                    withAnimation(.snappy(duration: 0.25)) {
                                        appState.density = option
                                    }
                                } label: {
                                    if appState.density == option {
                                        Label(option.label, systemImage: "checkmark")
                                    } else {
                                        Text(option.label)
                                    }
                                }
                            }
                        }
                        Section {
                            Button("刷新当前频道", systemImage: "arrow.clockwise") {
                                Task { await activeStore.refresh(using: library) }
                            }
                            Button("代理设置", systemImage: "slider.horizontal.3") {
                                showConnectionSheet = true
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(.primary)
                    }
                }
            }
            .navigationDestination(item: $selectedNote) { note in
                DetailScreen(note: note, library: library)
                    .navigationTransition(.zoom(sourceID: note.id, in: zoomNamespace))
            }
            .sheet(isPresented: $showConnectionSheet) {
                ConnectionSheet(connection: connection)
            }
        }
    }

    private var channelStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(channels) { channel in
                        let isSelected = selectedChannel == channel
                        Button {
                            withAnimation(.snappy(duration: 0.28, extraBounce: 0.08)) {
                                selectedChannel = channel
                            }
                        } label: {
                            Text(channel.title)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background {
                                    if isSelected {
                                        Capsule().fill(Palette.accent)
                                    }
                                }
                                .glassEffect(
                                    isSelected ? .clear : .regular.interactive(),
                                    in: .capsule
                                )
                                .glassEffectID(channel.id, in: filterNamespace)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("channel-\(channel.id)")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                activeStore.error == nil ? "暂无推荐内容" : "暂时无法加载",
                systemImage: activeStore.error == nil ? "sparkles" : "wifi.slash"
            )
        } description: {
            Text(activeStore.error ?? "下拉刷新试试，或在设置中检查私有代理连接。")
        } actions: {
            HStack(spacing: 12) {
                Button("重新加载") {
                    Task { await activeStore.refresh(using: library) }
                }
                .buttonStyle(.glassProminent)

                if !library.isDemo {
                    Button("连接设置") {
                        showConnectionSheet = true
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .padding(.top, 56)
    }

    private var allBlockedState: some View {
        ContentUnavailableView {
            Label("当前频道内容均已屏蔽", systemImage: "eye.slash")
        } description: {
            Text("可以在「我的 → 屏蔽规则」中调整已屏蔽作者或关键词。")
        } actions: {
            Button("前往管理规则") {
                appState.selectedTab = .profile
            }
            .buttonStyle(.glass)
        }
        .padding(.top, 48)
    }

    @ViewBuilder
    private var paginationFooter: some View {
        VStack(spacing: 10) {
            if let error = activeStore.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试加载", systemImage: "arrow.clockwise") {
                    Task { await activeStore.loadMore(using: library) }
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("load-more")
            } else if activeStore.loading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在发现更多内容")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if activeStore.next != nil {
                Button {
                    Task { await activeStore.loadMore(using: library) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle")
                        Text("加载更多")
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityIdentifier("load-more")
            } else if !visibleNotes.isEmpty {
                HStack(spacing: 10) {
                    Rectangle().fill(Palette.cardBorder).frame(height: 0.5)
                    Text("已经到底啦")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                    Rectangle().fill(Palette.cardBorder).frame(height: 0.5)
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

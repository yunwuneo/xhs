import SwiftUI

private enum ShelfSection: String, CaseIterable, Identifiable {
    case bookmarks = "本地收藏"
    case history = "最近浏览"

    var id: String { rawValue }
}

struct BookmarksScreen: View {
    let library: Library

    @Environment(AppState.self) private var appState
    @State private var section: ShelfSection = .bookmarks
    @State private var selectedNote: Note?
    @Namespace private var zoomNamespace

    private var activeNotes: [Note] {
        switch section {
        case .bookmarks: appState.bookmarkedNotes
        case .history: appState.recentNotes
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Picker("浏览分类", selection: $section) {
                        ForEach(ShelfSection.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)

                    if activeNotes.isEmpty {
                        emptyView
                            .padding(.top, 56)
                    } else {
                        HStack {
                            Text(section == .bookmarks ? "共 \(activeNotes.count) 篇本地收藏" : "最近看过 \(activeNotes.count) 篇笔记")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)

                        MasonryGrid(
                            notes: activeNotes,
                            proxy: library.proxy,
                            density: appState.density,
                            namespace: zoomNamespace
                        ) { note in
                            selectedNote = note
                        }
                        .padding(.horizontal, Metrics.feedOuterPadding)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Palette.canvas.ignoresSafeArea())
            .navigationTitle("收藏")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if section == .history && !appState.recentNotes.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空记录") {
                            withAnimation(.snappy) { appState.clearHistory() }
                        }
                        .font(.subheadline)
                    }
                }
            }
            .navigationDestination(item: $selectedNote) { note in
                DetailScreen(note: note, library: library)
                    .navigationTransition(.zoom(sourceID: note.id, in: zoomNamespace))
            }
        }
    }

    @ViewBuilder
    private var emptyView: some View {
        if section == .bookmarks {
            ContentUnavailableView {
                Label("还没有收藏笔记", systemImage: "bookmark")
            } description: {
                Text("在「发现」中长按卡片，或在笔记详情页轻点收藏，内容会保存在本机方便随时翻阅。")
            } actions: {
                Button("去发现看看") {
                    appState.selectedTab = .feed
                }
                .buttonStyle(.glassProminent)
            }
        } else {
            ContentUnavailableView {
                Label("暂无浏览记录", systemImage: "clock")
            } description: {
                Text("打开过的笔记会自动记录在这里，随时可以找回。")
            }
        }
    }
}

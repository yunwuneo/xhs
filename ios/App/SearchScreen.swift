import Observation
import SwiftUI

@MainActor @Observable
final class SearchStore {
    private(set) var notes: [Note] = []
    private(set) var query = ""
    private(set) var page = 1
    private(set) var hasMore = false
    private(set) var loading = false
    private(set) var error: String?
    private(set) var hasSearched = false

    func search(
        _ text: String,
        sort: SearchSort,
        noteType: SearchNoteType,
        using library: Library
    ) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clear()
            return
        }
        query = trimmed
        page = 1
        loading = true
        error = nil
        hasSearched = true
        defer { loading = false }
        do {
            let result = try await library.search(
                query: trimmed, page: 1, sort: sort, noteType: noteType
            )
            try Task.checkCancellation()
            notes = result.notes
            hasMore = result.hasMore
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func loadMore(
        sort: SearchSort,
        noteType: SearchNoteType,
        using library: Library
    ) async {
        guard hasMore, !loading, !query.isEmpty else { return }
        let nextPage = page + 1
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result = try await library.search(
                query: query, page: nextPage, sort: sort, noteType: noteType
            )
            try Task.checkCancellation()
            var ids = Set(notes.map(\.id))
            notes.append(contentsOf: result.notes.filter { ids.insert($0.id).inserted })
            page = nextPage
            hasMore = result.hasMore
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func clear() {
        notes = []
        query = ""
        page = 1
        hasMore = false
        error = nil
        hasSearched = false
    }
}

struct SearchScreen: View {
    let library: Library

    @Environment(AppState.self) private var appState
    @State private var store = SearchStore()
    @State private var searchText = ""
    @State private var sort: SearchSort = .general
    @State private var noteType: SearchNoteType = .all
    @State private var selectedNote: Note?
    @Namespace private var zoomNamespace

    private var visibleNotes: [Note] {
        store.notes.filter { !appState.isBlocked($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if store.hasSearched {
                        filterBar
                    }

                    if !store.hasSearched && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        discoveryPrompts
                    } else if store.loading && store.notes.isEmpty {
                        MasonrySkeletonGrid()
                            .padding(.horizontal, Metrics.feedOuterPadding)
                    } else if let error = store.error, store.notes.isEmpty {
                        ContentUnavailableView {
                            Label("搜索失败", systemImage: "exclamationmark.magnifyingglass")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("重试") { runSearch(searchText) }
                                .buttonStyle(.glassProminent)
                        }
                        .padding(.top, 48)
                    } else if store.hasSearched && visibleNotes.isEmpty {
                        ContentUnavailableView.search(text: store.query)
                            .padding(.top, 48)
                    } else if !visibleNotes.isEmpty {
                        HStack {
                            Text("找到 \(visibleNotes.count) 篇相关笔记")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)

                        MasonryGrid(
                            notes: visibleNotes,
                            proxy: library.proxy,
                            density: appState.density,
                            namespace: zoomNamespace,
                            onNearEnd: {
                                guard store.hasMore, !store.loading else { return }
                                Task { await store.loadMore(sort: sort, noteType: noteType, using: library) }
                            }
                        ) { note in
                            selectedNote = note
                        }
                        .padding(.horizontal, Metrics.feedOuterPadding)

                        if store.loading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .background(Palette.canvas.ignoresSafeArea())
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "搜索笔记、作者或话题")
            .onSubmit(of: .search) {
                runSearch(searchText)
            }
            .onChange(of: searchText) { _, newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.clear()
                }
            }
            .onChange(of: sort) { _, _ in
                if store.hasSearched { runSearch(store.query) }
            }
            .onChange(of: noteType) { _, _ in
                if store.hasSearched { runSearch(store.query) }
            }
            .onChange(of: appState.pendingSearchQuery, initial: true) { _, pending in
                guard let pending, !pending.isEmpty else { return }
                searchText = pending
                appState.pendingSearchQuery = nil
                runSearch(pending)
            }
            .navigationDestination(item: $selectedNote) { note in
                DetailScreen(note: note, library: library) { tag in
                    selectedNote = nil
                    searchText = tag
                    runSearch(tag)
                }
                .navigationTransition(.zoom(sourceID: note.id, in: zoomNamespace))
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchSort.allCases) { option in
                    let selected = sort == option
                    Button {
                        withAnimation(.snappy(duration: 0.22)) { sort = option }
                    } label: {
                        Text(option.title)
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? .white : .primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(selected ? Palette.accent : Palette.card, in: .capsule)
                            .overlay {
                                Capsule().strokeBorder(selected ? .clear : Palette.cardBorder, lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 16).padding(.horizontal, 2)

                ForEach(SearchNoteType.allCases) { option in
                    let selected = noteType == option
                    Button {
                        withAnimation(.snappy(duration: 0.22)) { noteType = option }
                    } label: {
                        Text(option.title)
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Palette.accent : .secondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(selected ? Palette.accentSoft : Palette.card, in: .capsule)
                            .overlay {
                                Capsule().strokeBorder(selected ? Palette.accent.opacity(0.3) : Palette.cardBorder, lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private var discoveryPrompts: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !appState.recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("最近搜索")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Button("清空") {
                            withAnimation(.snappy) { appState.clearRecentSearches() }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    }

                    WrappingChipGroup(items: appState.recentSearches) { term in
                        HStack(spacing: 4) {
                            Button {
                                searchText = term
                                runSearch(term)
                            } label: {
                                Text(term)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            .buttonStyle(.plain)

                            Button {
                                withAnimation(.snappy) { appState.removeSearch(term) }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Palette.card, in: .capsule)
                        .overlay {
                            Capsule().strokeBorder(Palette.cardBorder, lineWidth: 0.75)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Label("灵感热词", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                WrappingChipGroup(items: DemoLibrary.suggestedSearches) { term in
                    Button {
                        searchText = term
                        runSearch(term)
                    } label: {
                        HStack(spacing: 5) {
                            Text("#")
                                .foregroundStyle(Palette.accent)
                            Text(term)
                                .foregroundStyle(.primary)
                        }
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(Palette.card, in: .capsule)
                        .overlay {
                            Capsule().strokeBorder(Palette.cardBorder, lineWidth: 0.75)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func runSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        appState.recordSearch(trimmed)
        Task { await store.search(trimmed, sort: sort, noteType: noteType, using: library) }
    }
}

private struct WrappingChipGroup<Content: View>: View {
    let items: [String]
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        FlowChipLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                content(item)
            }
        }
    }
}

private struct FlowChipLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

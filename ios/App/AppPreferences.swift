import Foundation
import Observation
import SwiftUI
import UIKit

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum FeedDensity: String, CaseIterable, Identifiable {
    case standard, compact

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: "标准双列"
        case .compact: "紧凑信息"
        }
    }
}

struct ToastMessage: Identifiable {
    let id = UUID()
    let icon: String
    let text: String
    let actionTitle: String?
    let action: (() -> Void)?

    init(icon: String, text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.icon = icon
        self.text = text
        self.actionTitle = actionTitle
        self.action = action
    }
}

enum AppTab: Hashable {
    case feed
    case bookmarks
    case profile
    case search
}

@MainActor @Observable
final class AppState {
    var selectedTab: AppTab = .feed
    var pendingSearchQuery: String?
    var feedScrollToTopTrigger = 0

    var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    var density: FeedDensity {
        didSet { defaults.set(density.rawValue, forKey: Keys.density) }
    }

    var automaticallyLoadsComments: Bool {
        didSet { defaults.set(automaticallyLoadsComments, forKey: Keys.automaticallyLoadsComments) }
    }

    private(set) var likedIDs: Set<String>
    private(set) var bookmarkedNotes: [Note]
    private(set) var recentNotes: [Note]
    private(set) var blockedAuthors: Set<String>
    private(set) var blockedKeywords: [String]
    private(set) var recentSearches: [String]
    private(set) var toast: ToastMessage?

    private let defaults = UserDefaults.standard
    private var toastTask: Task<Void, Never>?

    init() {
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        density = FeedDensity(rawValue: defaults.string(forKey: Keys.density) ?? "") ?? .standard
        automaticallyLoadsComments = defaults.bool(forKey: Keys.automaticallyLoadsComments)
        likedIDs = Set(defaults.stringArray(forKey: Keys.likes) ?? [])
        blockedAuthors = Set(defaults.stringArray(forKey: Keys.blockedAuthors) ?? [])
        blockedKeywords = defaults.stringArray(forKey: Keys.blockedKeywords) ?? []
        recentSearches = defaults.stringArray(forKey: Keys.recentSearches) ?? []
        if let data = defaults.data(forKey: Keys.bookmarks),
           let decoded = try? JSONDecoder().decode([Note].self, from: data) {
            bookmarkedNotes = decoded
        } else {
            bookmarkedNotes = []
        }
        if let data = defaults.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([Note].self, from: data) {
            recentNotes = decoded
        } else {
            recentNotes = []
        }
    }

    func selectTab(_ tab: AppTab) {
        if tab == selectedTab, tab == .feed {
            feedScrollToTopTrigger += 1
        } else {
            selectedTab = tab
        }
    }

    func isLiked(_ noteID: String) -> Bool {
        likedIDs.contains(noteID)
    }

    func toggleLike(for note: Note) {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        if likedIDs.contains(note.id) {
            likedIDs.remove(note.id)
        } else {
            likedIDs.insert(note.id)
        }
        defaults.set(Array(likedIDs), forKey: Keys.likes)
    }

    func setLiked(_ note: Note) {
        guard !likedIDs.contains(note.id) else { return }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        likedIDs.insert(note.id)
        defaults.set(Array(likedIDs), forKey: Keys.likes)
    }

    func isBookmarked(_ noteID: String) -> Bool {
        bookmarkedNotes.contains { $0.id == noteID }
    }

    func toggleBookmark(for note: Note) {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        if let index = bookmarkedNotes.firstIndex(where: { $0.id == note.id }) {
            let removed = bookmarkedNotes.remove(at: index)
            persistBookmarks()
            showToast(icon: "bookmark.slash", text: "已移出收藏", actionTitle: "撤销") { [weak self] in
                guard let self else { return }
                self.bookmarkedNotes.insert(removed, at: min(index, self.bookmarkedNotes.count))
                self.persistBookmarks()
            }
        } else {
            bookmarkedNotes.insert(note, at: 0)
            persistBookmarks()
            showToast(icon: "bookmark.fill", text: "已加入本地收藏")
        }
    }

    func recordVisit(_ note: Note) {
        recentNotes.removeAll { $0.id == note.id }
        recentNotes.insert(note, at: 0)
        if recentNotes.count > 60 {
            recentNotes = Array(recentNotes.prefix(60))
        }
        persistHistory()
    }

    func clearHistory() {
        recentNotes = []
        persistHistory()
        showToast(icon: "clock.arrow.circlepath", text: "浏览记录已清空")
    }

    func isBlocked(_ note: Note) -> Bool {
        if let author = note.author, blockedAuthors.contains(author) {
            return true
        }
        guard !blockedKeywords.isEmpty else { return false }
        let haystack = ([note.title, note.author ?? ""] + note.tags).joined(separator: " ").lowercased()
        return blockedKeywords.contains { keyword in
            !keyword.isEmpty && haystack.contains(keyword.lowercased())
        }
    }

    func blockAuthor(_ author: String) {
        let trimmed = author.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        blockedAuthors.insert(trimmed)
        defaults.set(Array(blockedAuthors), forKey: Keys.blockedAuthors)
        showToast(icon: "eye.slash", text: "已屏蔽「\(trimmed)」", actionTitle: "撤销") { [weak self] in
            self?.unblockAuthor(trimmed)
        }
    }

    func unblockAuthor(_ author: String) {
        blockedAuthors.remove(author)
        defaults.set(Array(blockedAuthors), forKey: Keys.blockedAuthors)
    }

    func addBlockedKeyword(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !blockedKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return
        }
        blockedKeywords.insert(trimmed, at: 0)
        defaults.set(blockedKeywords, forKey: Keys.blockedKeywords)
        showToast(icon: "line.3.horizontal.decrease.circle", text: "已屏蔽关键词「\(trimmed)」")
    }

    func removeBlockedKeyword(_ keyword: String) {
        blockedKeywords.removeAll { $0 == keyword }
        defaults.set(blockedKeywords, forKey: Keys.blockedKeywords)
    }

    func recordSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentSearches.removeAll { $0 == trimmed }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > 10 {
            recentSearches = Array(recentSearches.prefix(10))
        }
        defaults.set(recentSearches, forKey: Keys.recentSearches)
    }

    func removeSearch(_ query: String) {
        recentSearches.removeAll { $0 == query }
        defaults.set(recentSearches, forKey: Keys.recentSearches)
    }

    func clearRecentSearches() {
        recentSearches = []
        defaults.set(recentSearches, forKey: Keys.recentSearches)
    }

    func jumpToSearch(tag: String) {
        pendingSearchQuery = tag
        selectedTab = .search
    }

    func copyText(_ text: String, confirmation: String = "已复制内容") {
        UIPasteboard.general.string = text
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        showToast(icon: "checkmark.circle.fill", text: confirmation)
    }

    func showToast(
        icon: String,
        text: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.32, bounce: 0.25)) {
            toast = ToastMessage(icon: icon, text: text, actionTitle: actionTitle, action: { [weak self] in
                action?()
                self?.dismissToast()
            })
        }
        let duration: Double = actionTitle == nil ? 1.8 : 3.2
        toastTask = Task {
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            dismissToast()
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.22)) {
            toast = nil
        }
    }

    private func persistBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarkedNotes) {
            defaults.set(data, forKey: Keys.bookmarks)
        }
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(recentNotes) {
            defaults.set(data, forKey: Keys.history)
        }
    }

    private enum Keys {
        static let appearance = "suiyue.appearance"
        static let density = "suiyue.density"
        static let automaticallyLoadsComments = "suiyue.automaticallyLoadsComments"
        static let likes = "suiyue.likes"
        static let bookmarks = "suiyue.bookmarks"
        static let history = "suiyue.history"
        static let blockedAuthors = "suiyue.blockedAuthors"
        static let blockedKeywords = "suiyue.blockedKeywords"
        static let recentSearches = "suiyue.recentSearches"
    }
}

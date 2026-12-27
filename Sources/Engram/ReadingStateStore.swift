import Foundation

enum ReadingStatus: String, Codable, Sendable {
    case unread
    case reading
    case finished
}

struct ArticleProgress: Codable, Sendable, Equatable {
    var scrollPosition: Double = 0
    var status: ReadingStatus = .unread
    var lastReadAt: Date = Date()
}

struct EngramAppState: Codable, Sendable {
    var progress: [String: ArticleProgress] = [:]
    var recentTomeIDs: [String] = []
    var fontSize: Double = 16
    var resurfaceState: ResurfaceState?
    var feeds: [Feed]?
    var feedArticles: [FeedArticle]?
}

/// Persists mutable reading state separately from immutable article bundles.
@MainActor
final class ReadingStateStore {
    private let fileURL: URL
    private(set) var state: EngramAppState
    private var pendingSave: DispatchWorkItem?

    nonisolated static let defaultFileURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Engram/state.json")

    init(fileURL: URL = defaultFileURL) {
        self.fileURL = fileURL
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(EngramAppState.self, from: data) {
            self.state = decoded
        } else {
            self.state = EngramAppState()
        }
    }

    func progress(for articleID: String) -> ArticleProgress {
        state.progress[articleID] ?? ArticleProgress()
    }

    func setScrollPosition(_ position: Double, for articleID: String) {
        let clamped = min(1, max(0, position))
        var entry = state.progress[articleID] ?? ArticleProgress()
        entry.scrollPosition = clamped
        entry.lastReadAt = Date()
        if clamped >= 0.95 {
            entry.status = .finished
        } else if clamped > 0.02 && entry.status == .unread {
            entry.status = .reading
        }
        state.progress[articleID] = entry
        scheduleSave()
    }

    func setStatus(_ status: ReadingStatus, for articleID: String) {
        var entry = state.progress[articleID] ?? ArticleProgress()
        entry.status = status
        entry.lastReadAt = Date()
        if status == .unread {
            entry.scrollPosition = 0
        }
        state.progress[articleID] = entry
        scheduleSave()
    }

    func markTomeUsed(_ tomeID: String) {
        state.recentTomeIDs.removeAll { $0 == tomeID }
        state.recentTomeIDs.insert(tomeID, at: 0)
        if state.recentTomeIDs.count > 20 {
            state.recentTomeIDs.removeLast(state.recentTomeIDs.count - 20)
        }
        scheduleSave()
    }

    func setFontSize(_ size: Double) {
        state.fontSize = min(28, max(12, size))
        scheduleSave()
    }

    func updateResurfaceState(_ updated: ResurfaceState) {
        guard state.resurfaceState != updated else { return }
        state.resurfaceState = updated
        scheduleSave()
    }

    func updateFeeds(_ feeds: [Feed], articles: [FeedArticle]) {
        state.feeds = feeds
        state.feedArticles = articles
        scheduleSave()
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

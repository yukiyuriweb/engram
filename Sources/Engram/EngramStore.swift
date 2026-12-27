import AppKit
import Foundation

enum SidebarSelection: Hashable {
    case allArticles
    case tome(String)
}

/// App state for Engram: manages immutable article bundles, Tome files, and separate reading state.
@MainActor
final class EngramStore: ObservableObject {
    @Published private(set) var articles: [SavedArticleBundle] = []
    @Published private(set) var tomes: [Tome] = []
    @Published var sidebarSelection: SidebarSelection? = .allArticles
    @Published var selectedArticleID: String?
    @Published private(set) var isWorking = false
    @Published var statusMessage: String?
    @Published var showRawMarkdown = false
    @Published var fontSize: Double

    let rootURL: URL
    let readingState: ReadingStateStore
    private let extractor = ArticleExtractor()

    init(
        rootURL: URL = ArticleBundleStore.defaultRoot,
        readingState: ReadingStateStore? = nil
    ) {
        let resolvedState = readingState ?? ReadingStateStore()
        self.rootURL = rootURL
        self.readingState = resolvedState
        self.fontSize = resolvedState.state.fontSize
        reload()
    }

    var selectedTome: Tome? {
        guard case .tome(let id) = sidebarSelection else { return nil }
        return tomes.first { $0.id == id }
    }

    var readLaterTome: Tome? {
        tomes.first { $0.isReadLater }
    }

    /// Articles visible in the middle column for the current sidebar selection.
    var visibleArticles: [SavedArticleBundle] {
        guard let tome = selectedTome else {
            return articles
        }
        return tome.entries.compactMap { entry in
            if let id = entry.articleID, let found = articles.first(where: { $0.id == id }) {
                return found
            }
            let resolved = tome.fileURL.deletingLastPathComponent()
                .appendingPathComponent(entry.relativePath)
                .standardizedFileURL
            return articles.first { $0.fileURL.standardizedFileURL == resolved }
        }
    }

    var selectedArticle: SavedArticleBundle? {
        guard let selectedArticleID else { return nil }
        return articles.first { $0.id == selectedArticleID }
    }

    var orderedTomesForPicker: [Tome] {
        let recents = readingState.state.recentTomeIDs
        return tomes.sorted { a, b in
            let ia = recents.firstIndex(of: a.id) ?? Int.max
            let ib = recents.firstIndex(of: b.id) ?? Int.max
            if ia != ib { return ia < ib }
            if a.isReadLater != b.isReadLater { return a.isReadLater }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    func progress(for articleID: String) -> ArticleProgress {
        readingState.progress(for: articleID)
    }

    func updateScrollPosition(_ pos: Double, for articleID: String) {
        readingState.setScrollPosition(pos, for: articleID)
        objectWillChange.send()
    }

    func setReadingStatus(_ status: ReadingStatus, for articleID: String) {
        readingState.setStatus(status, for: articleID)
        objectWillChange.send()
    }

    func adjustFontSize(by delta: Double) {
        fontSize = min(28, max(12, fontSize + delta))
        readingState.setFontSize(fontSize)
    }

    func resetFontSize() {
        fontSize = 16
        readingState.setFontSize(16)
    }

    func reload() {
        let root = rootURL
        Task {
            let (loadedArticles, loadedTomes) = await Task.detached(priority: .userInitiated) {
                (ArticleBundleStore.loadAll(root: root), TomeStore.loadAll(root: root))
            }.value
            self.articles = loadedArticles
            self.tomes = loadedTomes
            if self.selectedArticleID == nil {
                self.selectedArticleID = self.visibleArticles.first?.id
            }
        }
    }

    func selectAdjacentArticle(delta: Int) {
        let list = visibleArticles
        guard !list.isEmpty else { return }
        guard let currentID = selectedArticleID,
              let index = list.firstIndex(where: { $0.id == currentID }) else {
            selectedArticleID = list.first?.id
            return
        }
        let next = max(0, min(list.count - 1, index + delta))
        selectedArticleID = list[next].id
    }

    // MARK: Articles

    func saveURL(_ rawURL: String, addToTome: Tome? = nil) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isWorking = true
        statusMessage = String(localized: "Saving article…")

        Task {
            defer { isWorking = false }
            do {
                let result = try await extractor.fetchAndConvert(url: trimmed)
                let bundle = try await Task.detached(priority: .utility) {
                    try ArticleBundleStore.save(
                        metadata: result.metadata,
                        body: result.body,
                        assets: result.assets,
                        root: self.rootURL
                    )
                }.value
                upsert(bundle)
                if let targetTome = addToTome {
                    add(article: bundle, to: targetTome)
                }
                selectedArticleID = bundle.id
                statusMessage = bundle.metadata.conversion == .ok
                    ? String(localized: "Saved cleanly.")
                    : String(localized: "Saved with missing structures.")
            } catch {
                let (failedMeta, emptyBody) = ArticleExtractor.makeFailedRecord(url: trimmed, error: error)
                if let bundle = try? await Task.detached(priority: .utility, operation: {
                    try ArticleBundleStore.save(metadata: failedMeta, body: emptyBody, root: self.rootURL)
                }).value {
                    upsert(bundle)
                    if let targetTome = addToTome {
                        add(article: bundle, to: targetTome)
                    }
                    selectedArticleID = bundle.id
                }
                statusMessage = String(localized: "Saved URL only (conversion failed).")
            }
        }
    }

    func refetch(_ existing: SavedArticleBundle) {
        isWorking = true
        statusMessage = String(localized: "Re-fetching article…")

        Task {
            defer { isWorking = false }
            do {
                let result = try await extractor.fetchAndConvert(
                    url: existing.metadata.url,
                    existingID: existing.id,
                    savedAt: existing.metadata.saved
                )
                let updated = try await Task.detached(priority: .utility) {
                    try ArticleBundleStore.replaceIfNotWorse(
                        existing: existing,
                        newMetadata: result.metadata,
                        newBody: result.body,
                        newAssets: result.assets
                    )
                }.value
                if let updated {
                    upsert(updated)
                    selectedArticleID = updated.id
                    statusMessage = String(localized: "Updated article.")
                } else {
                    statusMessage = String(localized: "Kept existing file (new result was worse).")
                }
            } catch {
                statusMessage = String(localized: "Re-fetch failed; existing file was kept.")
            }
        }
    }

    func moveArticleToTrash(_ article: SavedArticleBundle) {
        do {
            try FileManager.default.trashItem(at: article.folderURL, resultingItemURL: nil)
            articles.removeAll { $0.id == article.id }
            if selectedArticleID == article.id {
                selectedArticleID = visibleArticles.first?.id
            }
            for tome in tomes {
                if tome.entries.contains(where: { $0.articleID == article.id }),
                   let updated = try? TomeStore.remove(articleID: article.id, from: tome) {
                    replaceTome(updated)
                }
            }
            statusMessage = String(localized: "Moved article to Trash.")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    // MARK: Tomes

    func createTome(title: String) -> Tome? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        guard let tome = try? TomeStore.create(title: clean, root: rootURL) else { return nil }
        tomes.append(tome)
        sortTomes()
        readingState.markTomeUsed(tome.id)
        return tome
    }

    func renameTome(_ tome: Tome, to newTitle: String) {
        guard let updated = try? TomeStore.rename(tome: tome, newTitle: newTitle) else { return }
        replaceTome(updated)
    }

    func deleteTome(_ tome: Tome) {
        guard !tome.isReadLater else { return }
        do {
            try TomeStore.deleteTomeFile(tome)
            tomes.removeAll { $0.id == tome.id }
            if case .tome(let id) = sidebarSelection, id == tome.id {
                sidebarSelection = .allArticles
            }
            statusMessage = String(localized: "Removed Tome (article files were kept).")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func add(article: SavedArticleBundle, to tome: Tome) {
        guard let updated = try? TomeStore.append(article: article, to: tome) else { return }
        replaceTome(updated)
        readingState.markTomeUsed(tome.id)

        // When moving an article into a specific Tome, remove it from Read Later automatically.
        if !tome.isReadLater,
           let readLater = readLaterTome,
           readLater.entries.contains(where: { $0.articleID == article.id }),
           let updatedRL = try? TomeStore.remove(articleID: article.id, from: readLater) {
            replaceTome(updatedRL)
        }
        statusMessage = String(localized: "Added to “\(updated.title)”.")
    }

    func remove(articleID: String, from tome: Tome) {
        guard let updated = try? TomeStore.remove(articleID: articleID, from: tome) else { return }
        replaceTome(updated)
    }

    func reorderTome(_ tome: Tome, fromOffsets: IndexSet, toOffset: Int) {
        var entries = tome.entries
        entries.move(fromOffsets: fromOffsets, toOffset: toOffset)
        guard let updated = try? TomeStore.reorder(entries: entries, in: tome) else { return }
        replaceTome(updated)
    }

    func saveNow() {
        readingState.saveNow()
    }

    private func replaceTome(_ updated: Tome) {
        if let idx = tomes.firstIndex(where: { $0.id == updated.id }) {
            tomes[idx] = updated
        } else {
            tomes.append(updated)
        }
        sortTomes()
    }

    private func sortTomes() {
        tomes.sort { a, b in
            if a.isReadLater != b.isReadLater { return a.isReadLater }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    private func upsert(_ bundle: SavedArticleBundle) {
        if let idx = articles.firstIndex(where: { $0.id == bundle.id }) {
            articles[idx] = bundle
        } else {
            articles.insert(bundle, at: 0)
        }
        articles.sort { $0.metadata.saved > $1.metadata.saved }
    }
}

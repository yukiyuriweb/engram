import AppKit
import Foundation
import UniformTypeIdentifiers
import WebKit

enum SidebarSelection: Hashable {
    case allArticles
    case tome(String)
    case allFeeds
    case feed(String)
    case folder(String)

    var isFeedScope: Bool {
        switch self {
        case .allFeeds, .feed: return true
        case .allArticles, .tome, .folder: return false
        }
    }

    var isFolderScope: Bool {
        if case .folder = self { return true }
        return false
    }
}

struct BatchImportProgress: Sendable {
    var targetTitle: String
    var total: Int
    var completed: Int = 0
    var added: Int = 0
    var duplicates: Int = 0
    var invalid: Int = 0
    var failed: Int = 0
    var currentURL: String = ""
    var isRunning: Bool = true
    var isPaused: Bool = false
    var isPausable: Bool = true
}

enum FeedSort: String, CaseIterable {
    case title, added, latest
}

/// App state for Engram: manages immutable article bundles, Tome files, and separate reading state.
@MainActor
final class EngramStore: ObservableObject {
    @Published private(set) var articles: [SavedArticleBundle] = []
    @Published private(set) var tomes: [Tome] = []
    @Published private(set) var feeds: [Feed] = []
    @Published private(set) var feedArticles: [FeedArticle] = []
    @Published private(set) var feedErrors: [String: String] = [:]
    @Published private(set) var isRefreshingFeeds = false
    @Published var feedUnreadOnly: Bool = UserDefaults.standard.object(forKey: "feedUnreadOnly") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(feedUnreadOnly, forKey: "feedUnreadOnly")
            keptReadFeedKeys.removeAll()
        }
    }
    /// Articles marked read during the current view stay visible (dimmed) until Refresh or switching feeds, matching Fount.
    @Published private var keptReadFeedKeys: Set<String> = []
    /// Articles explicitly marked unread during the current view stay unread when navigating away.
    private var manuallyUnreadFeedKeys: Set<String> = []
    static let defaultListTextSize: Double = 15
    static let listTextSizeRange: ClosedRange<Double> = 11...24
    /// List row title font size, matching Fount's ArticleRowMetrics.
    @Published var listTextSize: Double = {
        let saved = UserDefaults.standard.double(forKey: "listTextSize")
        return listTextSizeRange.contains(saved) ? saved : defaultListTextSize
    }() {
        didSet {
            UserDefaults.standard.set(listTextSize, forKey: "listTextSize")
        }
    }
    /// Feed web view zoom factor, matching Fount's `pageZoom`.
    @Published var feedPageZoom: Double = {
        let saved = UserDefaults.standard.double(forKey: "pageZoom")
        return saved > 0 ? min(3.0, max(0.5, saved)) : 1.0
    }() {
        didSet {
            UserDefaults.standard.set(feedPageZoom, forKey: "pageZoom")
        }
    }
    /// Feed articles are kept newest-first internally; default to displaying oldest-first to match Fount.
    @Published var articlesOldestFirst: Bool = UserDefaults.standard.object(forKey: "articlesOldestFirst") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(articlesOldestFirst, forKey: "articlesOldestFirst")
        }
    }
    @Published var feedSort: FeedSort = FeedSort(rawValue: UserDefaults.standard.string(forKey: "feedSort") ?? "") ?? .title {
        didSet {
            UserDefaults.standard.set(feedSort.rawValue, forKey: "feedSort")
        }
    }
    @Published var feedSortDescending: Bool = UserDefaults.standard.bool(forKey: "feedSortDescending") {
        didSet {
            UserDefaults.standard.set(feedSortDescending, forKey: "feedSortDescending")
        }
    }
    @Published var blockAds: Bool = ContentBlocker.shared.isEnabled {
        didSet {
            ContentBlocker.shared.isEnabled = blockAds
            onBlockAdsChanged?()
        }
    }
    @Published var articleOnlyEnabled: Bool = ArticleOnly.isEnabled
    @Published var syncServerEnabled: Bool = UserDefaults.standard.bool(forKey: "syncServerEnabled") {
        didSet {
            UserDefaults.standard.set(syncServerEnabled, forKey: "syncServerEnabled")
            updateSyncServerState()
        }
    }
    @Published private(set) var syncServerToken: String = {
        if let existing = UserDefaults.standard.string(forKey: "syncServerToken"), !existing.isEmpty {
            return existing
        }
        let generated = LocalSyncServer.generateToken()
        UserDefaults.standard.set(generated, forKey: "syncServerToken")
        return generated
    }()
    @Published private(set) var syncServerError: String?

    var onShowSyncPairingSheet: (() -> Void)?
    var onShowFolderImporter: (() -> Void)?
    private var syncServer: LocalSyncServer?
    /// User-added read-only local Markdown folders (stored as absolute paths in UserDefaults).
    @Published var localFolders: [String] = UserDefaults.standard.stringArray(forKey: "localFolders") ?? [] {
        didSet {
            UserDefaults.standard.set(localFolders, forKey: "localFolders")
        }
    }
    @Published private(set) var folderFiles: [LocalMarkdownFile] = []
    @Published private(set) var isScanningFolder = false
    @Published var selectedFolderFileID: String? {
        didSet {
            if let id = selectedFolderFileID,
               let file = folderFiles.first(where: { $0.id == id })
            {
                selectedFolderBundle = LocalFolderScanner.loadArticleBundle(from: file)
            } else {
                selectedFolderBundle = nil
            }
        }
    }
    @Published private(set) var selectedFolderBundle: SavedArticleBundle?
    @Published var sidebarSelection: SidebarSelection? = .allArticles {
        didSet {
            if sidebarSelection != oldValue {
                keptReadFeedKeys.removeAll()
                manuallyUnreadFeedKeys.removeAll()
                if case .folder(let path) = sidebarSelection {
                    folderFiles = []
                    selectedFolderFileID = nil
                    refreshLocalFolder(path: path)
                } else {
                    isScanningFolder = false
                    folderFiles = []
                    selectedFolderFileID = nil
                }
            }
        }
    }
    @Published var selectedArticleID: String?
    @Published var selectedFeedArticleKey: String?
    @Published private(set) var isWorking = false
    /// IDs of original articles with a translation in progress.
    @Published private(set) var translatingIDs: Set<String> = []
    @Published var statusMessage: String?
    @Published var showRawMarkdown = false
    @Published var fontSize: Double
    @Published var searchQuery = ""
    @Published private(set) var importProgress: BatchImportProgress?

    let rootURL: URL
    let readingState: ReadingStateStore
    weak var undoManager: UndoManager?

    // View-wired actions for menus and single-key shortcuts.
    var onShowSaveURLSheet: (() -> Void)?
    var onShowAddFeedSheet: (() -> Void)?
    var onShowOPMLImporter: (() -> Void)?
    var onShowBatchImportSheet: (() -> Void)?
    var onShowCalendarImportSheet: (() -> Void)?
    var onShowNewTomeSheet: (() -> Void)?
    var onShowAddToTome: (() -> Void)?
    var onSaveCurrentFeedArticleToReadLater: (() -> Void)?
    var onToggleArticleOnly: (() -> Void)?
    var onBlockAdsChanged: (() -> Void)?
    var isEditingTextInWebView: (() -> Bool)?

    private let extractor = ArticleExtractor()
    private var tomesWatcher: DirectoryWatcher?
    private var suppressWatcherUntil: Date = .distantPast
    private var importTask: Task<Void, Never>?
    private var importQueue: [String] = []
    private var importTargetTome: Tome?

    init(
        rootURL: URL = ArticleBundleStore.defaultRoot,
        readingState: ReadingStateStore? = nil
    ) {
        let resolvedState = readingState ?? ReadingStateStore()
        self.rootURL = rootURL
        self.readingState = resolvedState
        self.fontSize = resolvedState.state.fontSize
        self.feeds = resolvedState.state.feeds ?? []
        self.feedArticles = (resolvedState.state.feedArticles ?? []).sorted(by: FeedArticle.isNewerOrder)
        reload()
        tomesWatcher = DirectoryWatcher(url: TomeStore.tomesDirectory(root: rootURL)) { [weak self] in
            guard let self, Date() > self.suppressWatcherUntil else { return }
            self.reloadTomesOnly()
        }
        if syncServerEnabled {
            updateSyncServerState()
        }
    }

    func regenerateSyncToken() {
        let token = LocalSyncServer.generateToken()
        syncServerToken = token
        UserDefaults.standard.set(token, forKey: "syncServerToken")
        syncServer?.updateToken(token)
    }

    func markFeedArticlesRead(keys: [String], keepInList: Bool = false) -> Int {
        let keySet = Set(keys)
        guard !keySet.isEmpty else { return 0 }
        let now = Date()
        var updated = 0
        for i in feedArticles.indices where !feedArticles[i].read && keySet.contains(feedArticles[i].key) {
            feedArticles[i].readAt = now
            if keepInList {
                keptReadFeedKeys.insert(feedArticles[i].key)
            }
            updated += 1
        }
        if updated > 0 {
            readingState.updateFeeds(feeds, articles: feedArticles)
        }
        return updated
    }

    private func updateSyncServerState() {
        if syncServerEnabled {
            if syncServer == nil {
                let provider = makeSyncDataProvider()
                let server = LocalSyncServer(
                    port: LocalSyncServer.defaultPort,
                    token: syncServerToken,
                    provider: provider
                ) { [weak self] error in
                    Task { @MainActor in
                        self?.syncServerError = error.localizedDescription
                        self?.syncServer = nil
                    }
                }
                do {
                    try server.start()
                    syncServer = server
                    syncServerError = nil
                } catch {
                    syncServerError = error.localizedDescription
                }
            }
        } else {
            syncServer?.stop()
            syncServer = nil
            syncServerError = nil
        }
    }

    private func makeSyncDataProvider() -> LocalSyncServer.DataProvider {
        let root = rootURL
        return LocalSyncServer.DataProvider(
            fetchFeeds: { [weak self] in
                await MainActor.run {
                    guard let self else { return LocalSyncServer.FeedsPayload(feeds: [], articles: []) }
                    return LocalSyncServer.FeedsPayload(feeds: self.feeds, articles: self.feedArticles)
                }
            },
            markReads: { [weak self] keys in
                await MainActor.run {
                    self?.markFeedArticlesRead(keys: keys) ?? 0
                }
            },
            fetchTomes: { [weak self] in
                await MainActor.run {
                    guard let self else { return [] }
                    return self.tomes.map { tome in
                        LocalSyncServer.TomeSummary(
                            id: tome.id,
                            title: tome.title,
                            isReadLater: tome.isReadLater,
                            entryCount: tome.entries.count,
                            articleIDs: self.articles(in: tome).map(\.id)
                        )
                    }
                }
            },
            fetchArticles: { [weak self] in
                let bundles = await MainActor.run { self?.articles ?? [] }
                return await Task.detached(priority: .utility) {
                    bundles.map { bundle in
                        LocalSyncServer.ArticleSummary(
                            id: bundle.id,
                            title: bundle.metadata.title,
                            url: bundle.metadata.url,
                            author: bundle.metadata.author,
                            site: bundle.metadata.site,
                            published: bundle.metadata.published,
                            saved: bundle.metadata.saved,
                            conversion: bundle.metadata.conversion.rawValue,
                            revision: StandaloneArticleHTML.revision(metadata: bundle.metadata, body: bundle.body)
                        )
                    }
                }.value
            },
            fetchMarkdown: { [weak self] articleID in
                let cachedFolder = await MainActor.run {
                    self?.articles.first(where: { $0.id == articleID })?.folderURL
                }
                return await Task.detached(priority: .utility) {
                    guard let folder = cachedFolder ?? ArticleBundleStore.findBundle(id: articleID, root: root) else { return nil }
                    return try? String(contentsOf: folder.appendingPathComponent("index.md"), encoding: .utf8)
                }.value
            },
            fetchHTML: { [weak self] articleID in
                guard let bundle = await MainActor.run(body: { self?.articles.first(where: { $0.id == articleID }) })
                else { return nil }
                return await Task.detached(priority: .utility) {
                    StandaloneArticleHTML.render(article: bundle, resourcesURL: Bundle.main.resourceURL)
                }.value
            },
            fetchAsset: { [weak self] articleID, fileName in
                let cachedFolder = await MainActor.run {
                    self?.articles.first(where: { $0.id == articleID })?.folderURL
                }
                return await Task.detached(priority: .utility) {
                    guard let folder = cachedFolder ?? ArticleBundleStore.findBundle(id: articleID, root: root) else { return nil }
                    let assetsDir = folder.appendingPathComponent("assets", isDirectory: true).standardizedFileURL
                    let fileURL = assetsDir.appendingPathComponent(fileName).standardizedFileURL
                    guard fileURL.path.hasPrefix(assetsDir.path + "/"),
                          let data = try? Data(contentsOf: fileURL)
                    else { return nil }
                    let ext = fileURL.pathExtension.lowercased()
                    return (data, LocalSyncServer.mimeType(for: ext))
                }.value
            }
        )
    }

    private func markLocalTomeWrite() {
        suppressWatcherUntil = Date().addingTimeInterval(0.8)
    }

    private func reloadTomesOnly() {
        let root = rootURL
        Task {
            let loadedTomes = await Task.detached(priority: .utility) {
                TomeStore.loadAll(root: root)
            }.value
            self.tomes = loadedTomes
        }
    }

    var selectedTome: Tome? {
        guard case .tome(let id) = sidebarSelection else { return nil }
        return tomes.first { $0.id == id }
    }

    var readLaterTome: Tome? {
        tomes.first { $0.isReadLater }
    }

    /// Saved articles listed in a Tome, in the Tome's order.
    func articles(in tome: Tome) -> [SavedArticleBundle] {
        tome.entries.compactMap { entry in
            if let id = entry.articleID, let found = articles.first(where: { $0.id == id }) {
                return found
            }
            let resolved = tome.fileURL.deletingLastPathComponent()
                .appendingPathComponent(entry.relativePath)
                .standardizedFileURL
            return articles.first { $0.fileURL.standardizedFileURL == resolved }
        }
    }

    /// Articles visible in the middle column for the current sidebar selection and search query.
    var visibleArticles: [SavedArticleBundle] {
        let base: [SavedArticleBundle]
        if let tome = selectedTome {
            base = articles(in: tome)
        } else {
            base = articles
        }
        return Self.filter(articles: base, query: searchQuery)
    }

    static func filter(articles: [SavedArticleBundle], query: String) -> [SavedArticleBundle] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return articles }
        return articles.filter { bundle in
            if bundle.metadata.title.localizedCaseInsensitiveContains(trimmed) { return true }
            if bundle.metadata.author.contains(where: { $0.localizedCaseInsensitiveContains(trimmed) }) { return true }
            if bundle.metadata.url.localizedCaseInsensitiveContains(trimmed) { return true }
            if bundle.body.localizedCaseInsensitiveContains(trimmed) { return true }
            return false
        }
    }

    var resurfacedArticles: [SavedArticleBundle] {
        guard let ids = readingState.state.resurfaceState?.ids, !ids.isEmpty else { return [] }
        return ids.compactMap { id in
            guard let bundle = articles.first(where: { $0.id == id }),
                  readingState.progress(for: id).status != .finished
            else { return nil }
            return bundle
        }
    }

    func refreshResurface(now: Date = Date()) {
        var rng = SystemRandomNumberGenerator()
        let updated = ResurfacePicker.select(
            from: articles,
            progress: readingState.state.progress,
            current: readingState.state.resurfaceState,
            now: now,
            using: &rng
        )
        readingState.updateResurfaceState(updated)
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

    func adjustListTextSize(by delta: Double) {
        listTextSize = min(Self.listTextSizeRange.upperBound, max(Self.listTextSizeRange.lowerBound, listTextSize + delta))
    }

    func resetListTextSize() {
        listTextSize = Self.defaultListTextSize
    }

    func zoomInFeed() {
        feedPageZoom = min(3.0, feedPageZoom * 1.1)
    }

    func zoomOutFeed() {
        feedPageZoom = max(0.5, feedPageZoom / 1.1)
    }

    func resetFeedZoom() {
        feedPageZoom = 1.0
    }

    func reload() {
        let root = rootURL
        Task {
            let (loadedArticles, loadedTomes) = await Task.detached(priority: .userInitiated) {
                (ArticleBundleStore.loadAll(root: root), TomeStore.loadAll(root: root))
            }.value
            self.articles = loadedArticles
            self.tomes = loadedTomes
            self.refreshResurface()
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
        guard !trimmed.isEmpty, !isWorking else { return }
        let root = rootURL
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
                        root: root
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
                // Do not overwrite an already-saved valid bundle when a re-save fails.
                let existingBundle = articles.first { $0.id == failedMeta.id }
                if let existingBundle {
                    if let targetTome = addToTome {
                        add(article: existingBundle, to: targetTome)
                    }
                    selectedArticleID = existingBundle.id
                    statusMessage = String(localized: "Re-fetch failed; existing file was kept.")
                } else if let bundle = try? await Task.detached(priority: .utility, operation: {
                    try ArticleBundleStore.save(metadata: failedMeta, body: emptyBody, root: root)
                }).value {
                    upsert(bundle)
                    if let targetTome = addToTome {
                        add(article: bundle, to: targetTome)
                    }
                    selectedArticleID = bundle.id
                    statusMessage = String(localized: "Saved URL only (conversion failed).")
                } else {
                    statusMessage = String(localized: "Saved URL only (conversion failed).")
                }
            }
        }
    }

    func refetch(_ existing: SavedArticleBundle) {
        // A translation shares the original's URL, so re-fetching would overwrite it with the original text.
        guard existing.metadata.translationOf == nil, !isWorking else { return }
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

    // MARK: Translation

    func translation(of article: SavedArticleBundle) -> SavedArticleBundle? {
        articles.first { $0.metadata.translationOf == article.id }
    }

    /// Adds an article and its Japanese translation to a Tome, translating first when none exists yet.
    func addWithTranslation(article: SavedArticleBundle, to tome: Tome) {
        add(article: article, to: tome)
        addTranslation(of: article, to: tome)
    }

    /// Lists the translation of an article that is already in the Tome, translating first when none exists yet.
    private func addTranslation(of article: SavedArticleBundle, to tome: Tome) {
        if let existing = translation(of: article), let current = tomes.first(where: { $0.id == tome.id }) {
            add(article: existing, to: current, after: article.id)
        } else {
            translate(article)
        }
    }

    /// Translates an article into its own bundle and lists it right after the original in every Tome
    /// that contains the original when the translation finishes. The original is never modified.
    func translate(_ article: SavedArticleBundle) {
        guard ArticleTranslator.canTranslate(article), !translatingIDs.contains(article.id) else { return }
        let root = rootURL
        translatingIDs.insert(article.id)
        statusMessage = String(localized: "Translating “\(article.metadata.title)”…")

        Task {
            defer { translatingIDs.remove(article.id) }
            do {
                let result = try await ArticleTranslator.translate(article)
                // The original may have been moved to the Trash in the meantime.
                guard articles.contains(where: { $0.id == article.id }) else {
                    statusMessage = String(localized: "Discarded the translation because the original was removed.")
                    return
                }
                let bundle = try await Task.detached(priority: .utility) {
                    try ArticleBundleStore.saveTranslation(metadata: result.metadata, body: result.body, of: article, root: root)
                }.value
                upsert(bundle)
                for tome in tomes where tome.entries.contains(where: { $0.articleID == article.id }) {
                    // Mirror the original's Tomes exactly, and keep this out of the undo stack
                    // because it is not a direct user action.
                    add(article: bundle, to: tome, after: article.id, keepInReadLater: true, registerUndo: false)
                }
                statusMessage = bundle.metadata.conversion == .ok
                    ? String(localized: "Translated “\(article.metadata.title)”.")
                    : String(localized: "Translated with missing structures.")
            } catch {
                statusMessage = error.localizedDescription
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

    func add(
        article: SavedArticleBundle,
        to tome: Tome,
        after precedingID: String? = nil,
        keepInReadLater: Bool = false,
        registerUndo: Bool = true
    ) {
        markLocalTomeWrite()
        guard let updated = try? TomeStore.append(article: article, to: tome, after: precedingID) else { return }
        let didAdd = updated.entries.count > tome.entries.count
        replaceTome(updated)
        readingState.markTomeUsed(tome.id)

        // When moving an article into a specific Tome, remove it from Read Later automatically.
        var removedFromReadLater: Tome?
        if !keepInReadLater,
           !tome.isReadLater,
           let readLater = readLaterTome,
           readLater.entries.contains(where: { $0.articleID == article.id }),
           let updatedRL = try? TomeStore.remove(articleID: article.id, from: readLater) {
            replaceTome(updatedRL)
            removedFromReadLater = updatedRL
        }

        if registerUndo, (didAdd || removedFromReadLater != nil), let undoManager {
            let hadReadLater = removedFromReadLater != nil
            let tomeID = updated.id
            undoManager.registerUndo(withTarget: self) { target in
                if didAdd, let currentTome = target.tomes.first(where: { $0.id == tomeID }) {
                    target.remove(articleID: article.id, from: currentTome, registerUndo: false)
                }
                if hadReadLater, let rl = target.readLaterTome {
                    target.add(article: article, to: rl, registerUndo: false)
                }
                target.undoManager?.registerUndo(withTarget: target) { redoTarget in
                    if let currentTome = redoTarget.tomes.first(where: { $0.id == tomeID }) {
                        redoTarget.add(article: article, to: currentTome, after: precedingID, registerUndo: true)
                    }
                }
                target.undoManager?.setActionName(String(localized: "Add to Tome"))
            }
            undoManager.setActionName(String(localized: "Add to Tome"))
        }
        statusMessage = String(localized: "Added to “\(updated.title)”.")
    }

    func remove(articleID: String, from tome: Tome, registerUndo: Bool = true) {
        markLocalTomeWrite()
        guard let updated = try? TomeStore.remove(articleID: articleID, from: tome) else { return }
        let didRemove = updated.entries.count < tome.entries.count
        replaceTome(updated)
        if registerUndo, didRemove, let undoManager, let bundle = articles.first(where: { $0.id == articleID }) {
            let tomeID = updated.id
            undoManager.registerUndo(withTarget: self) { target in
                if let currentTome = target.tomes.first(where: { $0.id == tomeID }) {
                    target.add(article: bundle, to: currentTome, registerUndo: true)
                }
            }
            undoManager.setActionName(String(localized: "Remove from Tome"))
        }
    }

    func reorderTome(_ tome: Tome, fromOffsets: IndexSet, toOffset: Int) {
        var entries = tome.entries
        entries.move(fromOffsets: fromOffsets, toOffset: toOffset)
        guard let updated = try? TomeStore.reorder(entries: entries, in: tome) else { return }
        replaceTome(updated)
    }

    private var refetchTargets: [SavedArticleBundle] {
        articles.filter { $0.metadata.conversion != .ok && $0.metadata.translationOf == nil }
    }

    var partialOrFailedCount: Int {
        refetchTargets.count
    }

    func refetchPartialOrFailed() {
        let targets = refetchTargets
        guard !targets.isEmpty else {
            statusMessage = String(localized: "No partial or failed articles to re-fetch.")
            return
        }
        importTask?.cancel()
        importTargetTome = nil
        importQueue = []
        importProgress = BatchImportProgress(
            targetTitle: String(localized: "Re-fetch partial/failed"),
            total: targets.count,
            isRunning: true,
            isPaused: false,
            isPausable: false
        )
        importTask = Task { [weak self] in
            guard let self else { return }
            for (index, existing) in targets.enumerated() {
                if Task.isCancelled { return }
                self.importProgress?.currentURL = existing.metadata.url
                do {
                    let result = try await self.extractor.fetchAndConvert(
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
                        self.upsert(updated)
                        if updated.metadata.conversion == .ok {
                            self.importProgress?.added += 1
                        } else {
                            self.importProgress?.duplicates += 1
                        }
                    } else {
                        self.importProgress?.duplicates += 1
                    }
                } catch {
                    self.importProgress?.failed += 1
                }
                self.importProgress?.completed = index + 1
                if index + 1 < targets.count {
                    try? await Task.sleep(for: .milliseconds(1200))
                }
            }
            if let p = self.importProgress {
                self.statusMessage = String(localized: "Re-fetch finished: \(p.added) now ok, \(p.duplicates) still partial/kept, \(p.failed) failed.")
            }
            self.importProgress = nil
            self.importTask = nil
        }
    }

    // MARK: RSS Feeds

    static let keepPerFeed = 200

    var totalFeedUnread: Int {
        feedArticles.filter { !$0.read }.count
    }

    func unreadCount(forFeed feedURL: String) -> Int {
        feedArticles.filter { $0.feed == feedURL && !$0.read }.count
    }

    func feedTitle(for url: String) -> String? {
        feeds.first { $0.url == url }?.title
    }

    var sortedFeeds: [Feed] {
        var list = feeds
        switch feedSort {
        case .title:
            list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .added:
            break
        case .latest:
            var latest: [String: Date] = [:]
            for a in feedArticles {
                if let prev = latest[a.feed] {
                    if a.date > prev { latest[a.feed] = a.date }
                } else {
                    latest[a.feed] = a.date
                }
            }
            list.sort {
                let da = latest[$0.url, default: .distantPast]
                let db = latest[$1.url, default: .distantPast]
                if da != db { return da < db }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
        if feedSortDescending {
            list.reverse()
        }
        return list
    }

    var visibleFeedArticles: [FeedArticle] {
        let scopeURL: String?
        if case .feed(let url) = sidebarSelection { scopeURL = url }
        else { scopeURL = nil }

        var list = feedArticles.filter { article in
            (scopeURL == nil || article.feed == scopeURL)
                && (!feedUnreadOnly || !article.read || keptReadFeedKeys.contains(article.key) || article.key == selectedFeedArticleKey)
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(q)
                    || ($0.excerpt ?? "").localizedCaseInsensitiveContains(q)
            }
        }
        if articlesOldestFirst {
            list.reverse()
        }
        return list
    }

    var visibleFolderFiles: [LocalMarkdownFile] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return folderFiles }
        return folderFiles.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.relativePath.localizedCaseInsensitiveContains(q)
        }
    }

    var selectedFolderFile: LocalMarkdownFile? {
        guard let selectedFolderFileID else { return nil }
        return folderFiles.first { $0.id == selectedFolderFileID }
    }

    func addLocalFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        if !localFolders.contains(path) {
            localFolders.append(path)
        }
        if sidebarSelection == .folder(path) {
            refreshLocalFolder(path: path)
        } else {
            sidebarSelection = .folder(path)
        }
    }

    func removeLocalFolder(_ path: String) {
        localFolders.removeAll { $0 == path }
        if case .folder(let current) = sidebarSelection, current == path {
            sidebarSelection = .allArticles
        }
    }

    func refreshLocalFolder(path: String? = nil) {
        let targetPath: String?
        if let path {
            targetPath = path
        } else if case .folder(let current) = sidebarSelection {
            targetPath = current
        } else {
            targetPath = nil
        }
        guard let targetPath else { return }
        let url = URL(fileURLWithPath: targetPath, isDirectory: true)
        isScanningFolder = true
        Task.detached(priority: .userInitiated) {
            let scanned = LocalFolderScanner.scan(folderURL: url)
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard case .folder(let current) = self.sidebarSelection, current == targetPath else { return }
                self.isScanningFolder = false
                self.folderFiles = scanned
                if let selected = self.selectedFolderFileID,
                   let updated = scanned.first(where: { $0.id == selected })
                {
                    self.selectedFolderBundle = LocalFolderScanner.loadArticleBundle(from: updated)
                } else {
                    self.selectedFolderFileID = nil
                }
            }
        }
    }

    var selectedFeedArticle: FeedArticle? {
        guard let selectedFeedArticleKey else { return nil }
        return feedArticles.first { $0.key == selectedFeedArticleKey }
    }

    func subscribeFeed(_ rawInput: String) {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty,
              let url = URL(string: input.contains("://") ? input : "https://" + input),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            statusMessage = String(localized: "Invalid feed URL.")
            return
        }
        isWorking = true
        statusMessage = String(localized: "Adding feed…")
        Task {
            defer { isWorking = false }
            do {
                let (feedURL, parsed) = try await Fetcher.discover(url)
                let urlString = feedURL.absoluteString
                if !feeds.contains(where: { $0.url == urlString }) {
                    feeds.append(Feed(url: urlString, title: parsed.title.isEmpty ? urlString : parsed.title, siteURL: parsed.siteURL))
                    mergeFeed(parsed, into: urlString)
                    readingState.updateFeeds(feeds, articles: feedArticles)
                }
                sidebarSelection = .feed(urlString)
                statusMessage = String(localized: "Subscribed to “\(parsed.title.isEmpty ? urlString : parsed.title)”.")
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    func importOPML(data: Data) {
        let discovered = OPMLParser.parse(data)
        guard !discovered.isEmpty else {
            statusMessage = String(localized: "No feeds found in OPML.")
            return
        }
        var added = 0
        for entry in discovered where !feeds.contains(where: { $0.url == entry.url }) {
            feeds.append(Feed(url: entry.url, title: entry.title))
            added += 1
        }
        readingState.updateFeeds(feeds, articles: feedArticles)
        statusMessage = String(localized: "Imported \(added) feeds.")
        if added > 0 { refreshFeeds() }
    }

    func opmlData() -> Data {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        var xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <opml version="2.0">
            <head><title>Engram</title></head>
            <body>

            """
        for feed in feeds {
            let title = escape(feed.title)
            let site = feed.siteURL.map { " htmlUrl=\"\(escape($0))\"" } ?? ""
            xml += "<outline type=\"rss\" text=\"\(title)\" title=\"\(title)\" xmlUrl=\"\(escape(feed.url))\"\(site)/>\n"
        }
        xml += "</body>\n</opml>\n"
        return Data(xml.utf8)
    }

    func exportOPML() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "opml") ?? .xml]
        panel.nameFieldStringValue = "Engram.opml"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try opmlData().write(to: url, options: .atomic)
            statusMessage = String(localized: "Exported \(feeds.count) feeds.")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func unsubscribeFeed(_ feedURL: String) {
        feeds.removeAll { $0.url == feedURL }
        for article in feedArticles where article.feed == feedURL {
            keptReadFeedKeys.remove(article.key)
        }
        feedArticles.removeAll { $0.feed == feedURL }
        feedErrors[feedURL] = nil
        if case .feed(let current) = sidebarSelection, current == feedURL {
            sidebarSelection = .allFeeds
        }
        readingState.updateFeeds(feeds, articles: feedArticles)
        statusMessage = String(localized: "Unsubscribed (saved articles were kept).")
    }

    func setFeedArticleRead(_ key: String, _ read: Bool) {
        guard let i = feedArticles.firstIndex(where: { $0.key == key }), feedArticles[i].read != read else { return }
        feedArticles[i].readAt = read ? Date() : nil
        if read {
            keptReadFeedKeys.insert(key)
            manuallyUnreadFeedKeys.remove(key)
        } else {
            keptReadFeedKeys.remove(key)
            manuallyUnreadFeedKeys.insert(key)
        }
        readingState.updateFeeds(feeds, articles: feedArticles)
    }

    func markFeedArticleReadOnLeave(_ key: String) {
        guard !manuallyUnreadFeedKeys.contains(key) else { return }
        setFeedArticleRead(key, true)
    }

    func markAllFeedArticlesRead(feedURL: String?) {
        let now = Date()
        if let feedURL {
            for i in feedArticles.indices where feedArticles[i].feed == feedURL {
                if feedArticles[i].readAt == nil {
                    feedArticles[i].readAt = now
                }
                keptReadFeedKeys.remove(feedArticles[i].key)
            }
        } else {
            for i in feedArticles.indices where feedArticles[i].readAt == nil {
                feedArticles[i].readAt = now
            }
            keptReadFeedKeys.removeAll()
        }
        readingState.updateFeeds(feeds, articles: feedArticles)
    }

    /// Pass `clearKeptRead: false` for background refreshes so both `keptReadFeedKeys` and `manuallyUnreadFeedKeys` are preserved.
    func refreshFeeds(clearKeptRead: Bool = true) {
        guard !isRefreshingFeeds, !feeds.isEmpty else { return }
        if clearKeptRead {
            keptReadFeedKeys.removeAll()
            manuallyUnreadFeedKeys.removeAll()
        }
        isRefreshingFeeds = true
        statusMessage = String(localized: "Updating feeds…")
        let urls = feeds.map(\.url)
        let fetchedAt = Date()
        Task {
            await withTaskGroup(of: (String, Result<ParsedFeed, Error>).self) { group in
                for url in urls {
                    group.addTask {
                        do {
                            guard let u = URL(string: url) else { throw FeedError.notFound }
                            return (url, .success(try await Fetcher.fetch(u)))
                        } catch {
                            return (url, .failure(error))
                        }
                    }
                }
                for await (url, result) in group {
                    guard let i = feeds.firstIndex(where: { $0.url == url }) else { continue }
                    switch result {
                    case .success(let parsed):
                        if !parsed.title.isEmpty { feeds[i].title = parsed.title }
                        feeds[i].siteURL = parsed.siteURL ?? feeds[i].siteURL
                        feeds[i].failures = nil
                        feedErrors[url] = nil
                        mergeFeed(parsed, into: url, addedAt: fetchedAt)
                    case .failure(let error):
                        if Fetcher.isPermanent(error) { feeds[i].failures = (feeds[i].failures ?? 0) + 1 }
                        feedErrors[url] = error.localizedDescription
                    }
                }
            }
            readingState.updateFeeds(feeds, articles: feedArticles)
            isRefreshingFeeds = false
            statusMessage = String(localized: "Feeds updated.")
        }
    }

    func mergeFeed(_ parsed: ParsedFeed, into url: String, addedAt: Date = Date()) {
        var index: [String: Int] = [:]
        for (i, a) in feedArticles.enumerated() where a.feed == url { index[a.id] = i }
        for item in parsed.items {
            let date = item.date ?? item.updated
            if let i = index[item.id] {
                feedArticles[i].title = item.title
                feedArticles[i].link = item.link
                feedArticles[i].image = item.image
                feedArticles[i].excerpt = item.excerpt
                if let date { feedArticles[i].date = date }
            } else {
                index[item.id] = feedArticles.count
                feedArticles.append(
                    FeedArticle(
                        id: item.id,
                        feed: url,
                        title: item.title,
                        link: item.link,
                        date: date ?? addedAt,
                        addedAt: addedAt,
                        readAt: nil,
                        image: item.image,
                        excerpt: item.excerpt
                    )
                )
            }
        }
        feedArticles.sort(by: FeedArticle.isNewerOrder)
        let current = Set(parsed.items.map(\.id))
        var kept = 0
        feedArticles.removeAll { a in
            guard a.feed == url, !current.contains(a.id) else { return false }
            kept += 1
            return kept > Self.keepPerFeed
        }
    }

    /// Saves an RSS feed article as a durable Markdown bundle (reusing the loaded web view when available),
    /// adds it to `targetTome`, marks it read, and advances to the next feed article.
    func saveFeedArticle(
        _ article: FeedArticle,
        to targetTome: Tome?,
        liveWebView: WKWebView? = nil,
        withTranslation: Bool = false
    ) {
        guard !isWorking else { return }
        let root = rootURL
        setFeedArticleRead(article.key, true)
        isWorking = true
        statusMessage = String(localized: "Saving article…")

        Task {
            defer { isWorking = false }
            do {
                let result = try await extractor.fetchAndConvert(url: article.link, liveWebView: liveWebView)
                // Advance only after extraction has had a chance to read from `liveWebView`.
                if selectedFeedArticleKey == article.key {
                    selectAdjacentFeedArticle(delta: 1)
                }
                let bundle = try await Task.detached(priority: .utility) {
                    try ArticleBundleStore.save(
                        metadata: result.metadata,
                        body: result.body,
                        assets: result.assets,
                        root: root
                    )
                }.value
                upsert(bundle)
                if let targetTome {
                    add(article: bundle, to: targetTome)
                }
                statusMessage = bundle.metadata.conversion == .ok
                    ? String(localized: "Saved cleanly.")
                    : String(localized: "Saved with missing structures.")
                if withTranslation, let targetTome {
                    addTranslation(of: bundle, to: targetTome)
                }
            } catch {
                if selectedFeedArticleKey == article.key {
                    selectAdjacentFeedArticle(delta: 1)
                }
                let (failedMeta, emptyBody) = ArticleExtractor.makeFailedRecord(url: article.link, error: error)
                let existingBundle = articles.first { $0.id == failedMeta.id }
                if let existingBundle {
                    if let targetTome {
                        add(article: existingBundle, to: targetTome)
                    }
                    statusMessage = String(localized: "Re-fetch failed; existing file was kept.")
                } else if let bundle = try? await Task.detached(priority: .utility, operation: {
                    try ArticleBundleStore.save(metadata: failedMeta, body: emptyBody, root: root)
                }).value {
                    upsert(bundle)
                    if let targetTome {
                        add(article: bundle, to: targetTome)
                    }
                    statusMessage = String(localized: "Saved URL only (conversion failed).")
                } else {
                    statusMessage = String(localized: "Saved URL only (conversion failed).")
                }
            }
        }
    }

    func selectAdjacentFeedArticle(delta: Int) {
        let list = visibleFeedArticles
        guard !list.isEmpty else { return }
        guard let currentKey = selectedFeedArticleKey,
              let index = list.firstIndex(where: { $0.key == currentKey }) else {
            selectedFeedArticleKey = list.first?.key
            return
        }
        let next = max(0, min(list.count - 1, index + delta))
        selectedFeedArticleKey = list[next].key
    }

    func saveNow() {
        readingState.saveNow()
    }

    // MARK: Batch Import (paced, resumable)

    func startBatchImport(urls rawURLs: [String], targetTome: Tome?, invalidCount: Int = 0) {
        cancelImport()

        var existingInTome = Set<String>()
        if let targetTome {
            existingInTome = Set(targetTome.entries.compactMap(\.articleID))
        }
        var seenNorm = Set<String>()
        var queue: [String] = []
        var duplicates = 0
        var invalid = invalidCount

        for raw in rawURLs {
            guard let norm = URLNormalizer.normalize(raw) else {
                invalid += 1
                continue
            }
            if !seenNorm.insert(norm).inserted {
                duplicates += 1
                continue
            }
            let id = URLNormalizer.deterministicID(for: norm)
            if targetTome != nil && existingInTome.contains(id) {
                duplicates += 1
                continue
            }
            if targetTome == nil && articles.contains(where: { $0.id == id }) {
                duplicates += 1
                continue
            }
            queue.append(raw)
        }

        importTargetTome = targetTome
        importQueue = queue
        importProgress = BatchImportProgress(
            targetTitle: targetTome?.title ?? String(localized: "All Articles"),
            total: queue.count,
            duplicates: duplicates,
            invalid: invalid,
            isRunning: !queue.isEmpty,
            isPaused: false
        )

        if queue.isEmpty {
            if let p = importProgress {
                statusMessage = String(localized: "Import finished: added \(p.added), duplicates \(p.duplicates), invalid \(p.invalid), failed \(p.failed).")
            }
            importProgress = nil
            return
        }

        runImportQueue()
    }

    func startCalendarImport(calendar: ParsedCalendar, selectedEntries: [CalendarEntry]) {
        // Prefer matching by saved `source_calendars` / `source_calendar` URL, then fall back to exact title.
        let target: Tome?
        if let existing = tomes.first(where: { !$0.isReadLater && $0.sourceCalendarURLs.contains(calendar.sourceURL) })
            ?? tomes.first(where: { !$0.isReadLater && $0.title == calendar.title }) {
            if let updated = try? TomeStore.addSourceCalendar(calendar.sourceURL, to: existing) {
                replaceTome(updated)
                target = updated
            } else {
                target = existing
            }
        } else if let created = try? TomeStore.create(title: calendar.title, sourceCalendarURLs: [calendar.sourceURL], root: rootURL) {
            tomes.append(created)
            sortTomes()
            readingState.markTomeUsed(created.id)
            target = created
        } else {
            target = nil
        }
        if let target {
            sidebarSelection = .tome(target.id)
        }
        let urls = selectedEntries.map(\.url)
        startBatchImport(urls: urls, targetTome: target, invalidCount: 0)
    }

    @discardableResult
    func addSourceCalendarURL(_ rawURL: String, to tome: Tome) -> Bool {
        guard !tome.isReadLater,
              let normalized = URLNormalizer.normalize(rawURL)
        else { return false }
        guard let updated = try? TomeStore.addSourceCalendar(normalized, to: tome) else { return false }
        replaceTome(updated)
        return true
    }

    func removeSourceCalendarURL(_ urlString: String, from tome: Tome) {
        guard !tome.isReadLater else { return }
        if let updated = try? TomeStore.removeSourceCalendar(urlString, from: tome) {
            replaceTome(updated)
        }
    }

    func refreshCalendar(for tome: Tome) {
        let supportedURLs = tome.sourceCalendarURLs.filter { AdventCalendarParser.isSupported(urlString: $0) }
        guard !supportedURLs.isEmpty else { return }
        isWorking = true
        statusMessage = String(localized: "Checking calendar for new articles…")
        Task {
            defer { isWorking = false }
            let existingIDs = Set(tome.entries.compactMap(\.articleID))
            var seenNewIDs = Set<String>()
            var newURLs: [String] = []
            var failedCount = 0
            var lastError: String?

            for calURL in supportedURLs {
                do {
                    let cal = try await AdventCalendarParser.fetch(url: calURL)
                    for entry in cal.entries {
                        guard let norm = URLNormalizer.normalize(entry.url) else { continue }
                        let id = URLNormalizer.deterministicID(for: norm)
                        if !existingIDs.contains(id) && seenNewIDs.insert(id).inserted {
                            newURLs.append(entry.url)
                        }
                    }
                } catch {
                    failedCount += 1
                    lastError = error.localizedDescription
                }
            }

            if newURLs.isEmpty {
                statusMessage = lastError ?? String(localized: "No new articles found in “\(tome.title)”.")
                return
            }
            startBatchImport(urls: newURLs, targetTome: tome, invalidCount: 0)
            if failedCount > 0, let lastError {
                statusMessage = String(localized: "Imported new articles, but \(failedCount) calendar(s) failed to refresh: \(lastError)")
            }
        }
    }

    func pauseImport() {
        importTask?.cancel()
        importTask = nil
        importProgress?.isPaused = true
        importProgress?.isRunning = false
    }

    func resumeImport() {
        guard importProgress?.isPaused == true, !importQueue.isEmpty else { return }
        importProgress?.isPaused = false
        importProgress?.isRunning = true
        runImportQueue()
    }

    func cancelImport() {
        importTask?.cancel()
        importTask = nil
        importQueue = []
        importTargetTome = nil
        importProgress = nil
    }

    private func runImportQueue() {
        importTask?.cancel()
        importTask = Task { [weak self] in
            guard let self else { return }
            while !self.importQueue.isEmpty {
                if Task.isCancelled { return }
                let nextURL = self.importQueue.removeFirst()
                self.importProgress?.currentURL = nextURL

                guard let norm = URLNormalizer.normalize(nextURL) else {
                    self.importProgress?.invalid += 1
                    self.importProgress?.completed += 1
                    continue
                }
                let id = URLNormalizer.deterministicID(for: norm)

                // If the article bundle already exists on disk, link it into the target Tome without re-fetching.
                if let existingBundle = self.articles.first(where: { $0.id == id }) {
                    if let target = self.importTargetTome {
                        self.add(article: existingBundle, to: target)
                    }
                    self.importProgress?.duplicates += 1
                    self.importProgress?.completed += 1
                    continue
                }

                do {
                    let result = try await self.extractor.fetchAndConvert(url: nextURL)
                    let bundle = try await Task.detached(priority: .utility) {
                        try ArticleBundleStore.save(
                            metadata: result.metadata,
                            body: result.body,
                            assets: result.assets,
                            root: self.rootURL
                        )
                    }.value
                    self.upsert(bundle)
                    if let target = self.importTargetTome {
                        self.add(article: bundle, to: target)
                    }
                    self.importProgress?.added += 1
                } catch {
                    let (failedMeta, emptyBody) = ArticleExtractor.makeFailedRecord(url: nextURL, error: error)
                    if let bundle = try? await Task.detached(priority: .utility, operation: {
                        try ArticleBundleStore.save(metadata: failedMeta, body: emptyBody, root: self.rootURL)
                    }).value {
                        self.upsert(bundle)
                        if let target = self.importTargetTome {
                            self.add(article: bundle, to: target)
                        }
                    }
                    self.importProgress?.failed += 1
                }
                self.importProgress?.completed += 1

                if !self.importQueue.isEmpty {
                    try? await Task.sleep(for: .milliseconds(1500))
                }
            }

            if let p = self.importProgress {
                self.statusMessage = String(localized: "Import finished: added \(p.added), duplicates \(p.duplicates), invalid \(p.invalid), failed \(p.failed).")
            }
            self.importProgress = nil
            self.importTargetTome = nil
            self.importTask = nil
        }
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

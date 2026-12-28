import Foundation

/// App state for Phase 1: manages saved article bundles under `~/brain/engram/`.
@MainActor
final class EngramStore: ObservableObject {
    @Published private(set) var articles: [SavedArticleBundle] = []
    @Published var selectedID: String?
    @Published private(set) var isWorking = false
    @Published var statusMessage: String?

    let rootURL: URL
    private let extractor = ArticleExtractor()

    init(rootURL: URL = ArticleBundleStore.defaultRoot) {
        self.rootURL = rootURL
        reload()
    }

    var selectedArticle: SavedArticleBundle? {
        guard let selectedID else { return nil }
        return articles.first { $0.id == selectedID }
    }

    func reload() {
        let root = rootURL
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                ArticleBundleStore.loadAll(root: root)
            }.value
            self.articles = loaded
            if self.selectedID == nil {
                self.selectedID = loaded.first?.id
            }
        }
    }

    func saveURL(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isWorking = true
        statusMessage = String(localized: "Saving article…")

        Task {
            defer {
                isWorking = false
            }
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
                selectedID = bundle.id
                statusMessage = bundle.metadata.conversion == .ok
                    ? String(localized: "Saved cleanly.")
                    : String(localized: "Saved with missing structures.")
            } catch {
                let (failedMeta, emptyBody) = ArticleExtractor.makeFailedRecord(url: trimmed, error: error)
                if let bundle = try? await Task.detached(priority: .utility, operation: {
                    try ArticleBundleStore.save(metadata: failedMeta, body: emptyBody, root: self.rootURL)
                }).value {
                    upsert(bundle)
                    selectedID = bundle.id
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
                    selectedID = updated.id
                    statusMessage = String(localized: "Updated article.")
                } else {
                    statusMessage = String(localized: "Kept existing file (new result was worse).")
                }
            } catch {
                statusMessage = String(localized: "Re-fetch failed; existing file was kept.")
            }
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

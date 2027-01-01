import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ContentView: View {
    @ObservedObject var store: EngramStore
    @StateObject private var feedWebHolder = LiveFeedWebViewHolder()
    @State private var showingAddURLSheet = false
    @State private var urlInput = ""
    @State private var showingAddFeedSheet = false
    @State private var feedURLInput = ""
    @State private var showingOPMLImporter = false
    @State private var showingFolderImporter = false
    @AppStorage("sidebarFeedsExpanded") private var feedsExpanded = false
    @State private var showingBatchImportSheet = false
    @State private var showingCalendarImportSheet = false
    @State private var showingSyncPairingSheet = false
    @State private var showingNewTomeSheet = false
    @State private var newTomeName = ""
    @State private var renamingTome: Tome?
    @State private var renameInput = ""
    @State private var managingURLsTome: Tome?
    @State private var pickingTomeForArticle: SavedArticleBundle?
    @State private var pickingTomeForFeedArticle: FeedArticle?
    @State private var deletingArticle: SavedArticleBundle?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } content: {
            articleList
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 440)
        } detail: {
            detailView
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    urlInput = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !urlInput.hasPrefix("http") { urlInput = "" }
                    showingAddURLSheet = true
                } label: {
                    Label(String(localized: "Save URL"), systemImage: "plus")
                }
                .help(String(localized: "Save Article from URL (⌘N)"))
                .disabled(store.isWorking)
            }
            ToolbarItem(placement: .automatic) {
                Menu {
                    Button(String(localized: "Add Feed…")) {
                        feedURLInput = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if !feedURLInput.hasPrefix("http") { feedURLInput = "" }
                        showingAddFeedSheet = true
                    }
                    Button(String(localized: "Import OPML…")) {
                        showingOPMLImporter = true
                    }
                    Divider()
                    Button(String(localized: "Add Multiple URLs…")) {
                        showingBatchImportSheet = true
                    }
                    Button(String(localized: "Import Advent Calendar…")) {
                        showingCalendarImportSheet = true
                    }
                    Divider()
                    Button(String(localized: "Re-fetch Partial/Failed (\(store.partialOrFailedCount))")) {
                        store.refetchPartialOrFailed()
                    }
                    .disabled(store.partialOrFailedCount == 0 || store.importProgress != nil)
                } label: {
                    Label(String(localized: "Import"), systemImage: "square.and.arrow.down")
                }
                .help(String(localized: "Import feeds, URLs, or Advent Calendars"))
            }
            ToolbarItem(placement: .automatic) {
                if let tome = store.selectedTome, !tome.isReadLater, !tome.sourceCalendarURLs.isEmpty {
                    Button {
                        managingURLsTome = tome
                    } label: {
                        Label(String(localized: "Calendar URLs"), systemImage: "link")
                    }
                    .help(String(localized: "View, open, or add calendar URLs for this Tome"))
                }
            }
            ToolbarItem(placement: .automatic) {
                if let tome = store.selectedTome,
                   !tome.isReadLater,
                   tome.sourceCalendarURLs.contains(where: { AdventCalendarParser.isSupported(urlString: $0) }) {
                    Button {
                        store.refreshCalendar(for: tome)
                    } label: {
                        Label(String(localized: "Update Calendar"), systemImage: "calendar.badge.clock")
                    }
                    .help(String(localized: "Check the Advent Calendar for new articles"))
                    .disabled(store.isWorking || store.importProgress != nil)
                }
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    if store.sidebarSelection?.isFeedScope == true {
                        store.refreshFeeds()
                    } else if store.sidebarSelection?.isFolderScope == true {
                        store.refreshLocalFolder()
                    } else {
                        store.reload()
                    }
                } label: {
                    Label(String(localized: "Reload"), systemImage: "arrow.clockwise")
                }
                .help(
                    store.sidebarSelection?.isFeedScope == true
                        ? String(localized: "Refresh Feeds")
                        : (store.sidebarSelection?.isFolderScope == true
                            ? String(localized: "Refresh Folder")
                            : String(localized: "Reload Saved Articles"))
                )
                .disabled(
                    (store.sidebarSelection?.isFeedScope == true && store.isRefreshingFeeds)
                        || (store.sidebarSelection?.isFolderScope == true && store.isScanningFolder)
                )
            }
        }
        .sheet(isPresented: $showingAddURLSheet) {
            AddURLSheet(urlInput: $urlInput) { url in
                store.saveURL(url, addToTome: store.selectedTome)
            }
        }
        .sheet(isPresented: $showingBatchImportSheet) {
            BatchURLImportSheet(store: store)
        }
        .sheet(isPresented: $showingCalendarImportSheet) {
            AdventCalendarImportSheet(store: store)
        }
        .sheet(isPresented: $showingSyncPairingSheet) {
            SyncPairingSheet(store: store)
        }
        .sheet(isPresented: $showingNewTomeSheet) {
            TextPromptSheet(
                title: String(localized: "New Tome"),
                placeholder: String(localized: "e.g. Botter Advent Calendar 2026"),
                text: $newTomeName,
                actionTitle: String(localized: "Create")
            ) { name in
                if let created = store.createTome(title: name) {
                    store.sidebarSelection = .tome(created.id)
                }
            }
        }
        .sheet(item: $renamingTome) { tome in
            TextPromptSheet(
                title: String(localized: "Rename Tome"),
                placeholder: tome.title,
                text: $renameInput,
                actionTitle: String(localized: "Rename")
            ) { newTitle in
                store.renameTome(tome, to: newTitle)
            }
        }
        .sheet(item: $managingURLsTome) { tome in
            TomeCalendarURLsSheet(store: store, tomeID: tome.id)
        }
        .sheet(item: $pickingTomeForArticle) { article in
            TomePickerSheet(store: store, article: article)
        }
        .sheet(item: $pickingTomeForFeedArticle) { feedArticle in
            FeedTomePickerSheet(store: store, feedArticle: feedArticle, liveWebView: feedWebHolder.webView)
        }
        .sheet(isPresented: $showingAddFeedSheet) {
            TextPromptSheet(
                title: String(localized: "Add Feed"),
                placeholder: "https://zenn.dev/topics/swift",
                text: $feedURLInput,
                actionTitle: String(localized: "Add")
            ) { url in
                store.subscribeFeed(url)
            }
        }
        .fileImporter(
            isPresented: $showingOPMLImporter,
            allowedContentTypes: [UTType(filenameExtension: "opml") ?? .xml, .xml]
        ) { result in
            switch result {
            case .success(let url):
                guard url.startAccessingSecurityScopedResource() else {
                    store.statusMessage = String(localized: "Couldn’t access the selected OPML file.")
                    return
                }
                defer { url.stopAccessingSecurityScopedResource() }
                do {
                    let data = try Data(contentsOf: url)
                    store.importOPML(data: data)
                } catch {
                    store.statusMessage = error.localizedDescription
                }
            case .failure(let error):
                store.statusMessage = error.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $showingFolderImporter,
            allowedContentTypes: [.folder]
        ) { result in
            switch result {
            case .success(let url):
                store.addLocalFolder(url)
            case .failure(let error):
                store.statusMessage = error.localizedDescription
            }
        }
        .confirmationDialog(
            String(localized: "Move article to Trash?"),
            isPresented: Binding(
                get: { deletingArticle != nil },
                set: { if !$0 { deletingArticle = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Move to Trash"), role: .destructive) {
                if let target = deletingArticle {
                    store.moveArticleToTrash(target)
                }
                deletingArticle = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                deletingArticle = nil
            }
        } message: {
            Text(String(localized: "The article folder and its saved images will be moved to the Trash."))
        }
        .safeAreaInset(edge: .bottom) {
            if let prog = store.importProgress {
                HStack(spacing: 10) {
                    if prog.isRunning {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(String(localized: "Importing \(prog.completed) / \(prog.total) into “\(prog.targetTitle)”"))
                        .font(.callout)
                    Text("+\(prog.added) · dup \(prog.duplicates) · inv \(prog.invalid) · fail \(prog.failed)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if prog.isPausable {
                        if prog.isPaused {
                            Button(String(localized: "Resume")) { store.resumeImport() }
                        } else {
                            Button(String(localized: "Pause")) { store.pauseImport() }
                        }
                    }
                    Button(String(localized: "Cancel")) { store.cancelImport() }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.bar)
            } else if let message = store.statusMessage {
                HStack(spacing: 8) {
                    if store.isWorking || !store.translatingIDs.isEmpty {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.bar)
            }
        }
        .onAppear {
            wireCommandActions()
        }
    }

    private func wireCommandActions() {
        store.onShowSaveURLSheet = {
            urlInput = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !urlInput.hasPrefix("http") { urlInput = "" }
            showingAddURLSheet = true
        }
        store.onShowAddFeedSheet = {
            feedURLInput = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !feedURLInput.hasPrefix("http") { feedURLInput = "" }
            showingAddFeedSheet = true
        }
        store.onShowOPMLImporter = {
            showingOPMLImporter = true
        }
        store.onShowFolderImporter = {
            showingFolderImporter = true
        }
        store.onShowBatchImportSheet = {
            showingBatchImportSheet = true
        }
        store.onShowCalendarImportSheet = {
            showingCalendarImportSheet = true
        }
        store.onShowSyncPairingSheet = {
            showingSyncPairingSheet = true
        }
        store.onShowNewTomeSheet = {
            newTomeName = ""
            showingNewTomeSheet = true
        }
        store.onShowAddToTome = {
            if store.sidebarSelection?.isFeedScope == true {
                if let feedArticle = store.selectedFeedArticle {
                    pickingTomeForFeedArticle = feedArticle
                }
            } else if let article = store.selectedArticle {
                pickingTomeForArticle = article
            }
        }
        store.onSaveCurrentFeedArticleToReadLater = {
            if let feedArticle = store.selectedFeedArticle {
                store.saveFeedArticle(feedArticle, to: store.readLaterTome, liveWebView: feedWebHolder.webView)
            }
        }
        store.onToggleArticleOnly = {
            FeedWebView.toggleArticleOnly(on: feedWebHolder.webView)
            store.articleOnlyEnabled = ArticleOnly.isEnabled
        }
        store.onBlockAdsChanged = {
            guard let webView = feedWebHolder.webView else { return }
            Task { @MainActor in
                await ContentBlocker.shared.apply(to: webView.configuration.userContentController)
                if webView.url != nil {
                    webView.reload()
                }
            }
        }
        store.isEditingTextInWebView = {
            feedWebHolder.isEditingText
        }
    }

    private var sidebar: some View {
        List(selection: $store.sidebarSelection) {
            Section {
                Label {
                    HStack {
                        Text(String(localized: "All Articles"))
                        Spacer()
                        Text("\(store.articles.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "tray.full")
                }
                .tag(SidebarSelection.allArticles)
            }

            Section(String(localized: "Tomes")) {
                ForEach(store.tomes) { tome in
                    Label {
                        HStack {
                            Text(tome.isReadLater ? String(localized: "Read Later") : tome.title)
                                .lineLimit(1)
                            Spacer()
                            if !tome.entries.isEmpty {
                                Text("\(tome.entries.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: tome.isReadLater ? "bookmark" : "book.closed")
                    }
                    .tag(SidebarSelection.tome(tome.id))
                    .contextMenu {
                        if !tome.isReadLater {
                            Button(String(localized: "Calendar URLs…")) {
                                managingURLsTome = tome
                            }
                            if tome.sourceCalendarURLs.contains(where: { AdventCalendarParser.isSupported(urlString: $0) }) {
                                Button(String(localized: "Update Calendar")) {
                                    store.refreshCalendar(for: tome)
                                }
                            }
                            Button(String(localized: "Rename…")) {
                                renameInput = tome.title
                                renamingTome = tome
                            }
                            Divider()
                            Button(String(localized: "Remove Tome"), role: .destructive) {
                                store.deleteTome(tome)
                            }
                        }
                        Button(String(localized: "Reveal in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([tome.fileURL])
                        }
                    }
                }

                Button {
                    newTomeName = ""
                    showingNewTomeSheet = true
                } label: {
                    Label(String(localized: "New Tome…"), systemImage: "plus.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Section(String(localized: "Feeds")) {
                Label {
                    HStack {
                        Text(String(localized: "All Feeds"))
                        Spacer()
                        if store.totalFeedUnread > 0 {
                            Text("\(store.totalFeedUnread)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "dot.radiowaves.up.forward")
                }
                .tag(SidebarSelection.allFeeds)
                .contextMenu {
                    Button(String(localized: "Refresh Feeds")) {
                        store.refreshFeeds()
                    }
                    Button(String(localized: "Mark All as Read")) {
                        store.markAllFeedArticlesRead(feedURL: nil)
                    }
                }

                if !store.sortedFeeds.isEmpty {
                    DisclosureGroup(isExpanded: $feedsExpanded) {
                        ForEach(store.sortedFeeds) { feed in
                            let unread = store.unreadCount(forFeed: feed.url)
                            Label {
                                HStack {
                                    Text(feed.title)
                                        .lineLimit(1)
                                    Spacer()
                                    if unread > 0 {
                                        Text("\(unread)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: feed.looksDead ? "xmark.octagon" : (store.feedErrors[feed.url] != nil ? "exclamationmark.triangle" : "dot.radiowaves.up.forward"))
                                    .foregroundStyle(feed.looksDead ? Color.red : (store.feedErrors[feed.url] != nil ? Color.orange : Color.secondary))
                            }
                            .tag(SidebarSelection.feed(feed.url))
                            .contextMenu {
                                Button(String(localized: "Mark All as Read")) {
                                    store.markAllFeedArticlesRead(feedURL: feed.url)
                                }
                                Button(String(localized: "Copy Feed URL")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(feed.url, forType: .string)
                                }
                                Divider()
                                Button(String(localized: "Unsubscribe"), role: .destructive) {
                                    store.unsubscribeFeed(feed.url)
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Text(String(localized: "Subscriptions"))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(store.sortedFeeds.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                Button {
                    feedURLInput = ""
                    showingAddFeedSheet = true
                } label: {
                    Label(String(localized: "Add Feed…"), systemImage: "plus.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Section(String(localized: "Folders")) {
                ForEach(store.localFolders, id: \.self) { path in
                    let folderURL = URL(fileURLWithPath: path, isDirectory: true)
                    Label {
                        Text(folderURL.lastPathComponent)
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: "folder")
                            .foregroundStyle(Color.secondary)
                    }
                    .help(path)
                    .tag(SidebarSelection.folder(path))
                    .contextMenu {
                        Button(String(localized: "Refresh Folder")) {
                            store.sidebarSelection = .folder(path)
                            store.refreshLocalFolder(path: path)
                        }
                        Button(String(localized: "Reveal in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([folderURL])
                        }
                        Divider()
                        Button(String(localized: "Remove from Sidebar"), role: .destructive) {
                            store.removeLocalFolder(path)
                        }
                    }
                }

                Button {
                    showingFolderImporter = true
                } label: {
                    Label(String(localized: "Open Folder…"), systemImage: "folder.badge.plus")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("Engram")
    }

    @ViewBuilder
    private var articleList: some View {
        if store.sidebarSelection?.isFeedScope == true {
            feedArticleList
        } else if store.sidebarSelection?.isFolderScope == true {
            folderFileList
        } else {
            savedArticleList
        }
    }

    private var folderFileList: some View {
        let title: String = {
            if case .folder(let path) = store.sidebarSelection {
                return URL(fileURLWithPath: path).lastPathComponent
            }
            return String(localized: "Folder")
        }()
        return List(selection: $store.selectedFolderFileID) {
            ForEach(store.visibleFolderFiles) { file in
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.title)
                        .font(.system(size: store.listTextSize, weight: .medium))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Text(file.relativePath)
                            .font(.system(size: (store.listTextSize * 0.78).rounded()))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(file.modified.formatted(date: .abbreviated, time: .omitted))
                            .font(.system(size: (store.listTextSize * 0.78).rounded()))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 2)
                .tag(file.id)
                .contextMenu {
                    Button(String(localized: "Reveal in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    }
                    Button(String(localized: "Copy Path")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(file.url.path, forType: .string)
                    }
                }
            }
        }
        .searchable(text: $store.searchQuery, prompt: String(localized: "Search Markdown files"))
        .overlay {
            if store.isScanningFolder {
                ProgressView(String(localized: "Scanning folder…"))
            } else if store.visibleFolderFiles.isEmpty {
                ContentUnavailableView(
                    String(localized: "No Markdown Files"),
                    systemImage: "doc.text.magnifyingglass",
                    description: Text(String(localized: "No .md or .markdown files were found in this folder."))
                )
            }
        }
        .navigationTitle(title)
    }

    private var feedArticleList: some View {
        List(selection: $store.selectedFeedArticleKey) {
            ForEach(store.visibleFeedArticles) { item in
                FeedArticleRow(article: item, feedTitle: store.feedTitle(for: item.feed), titleSize: store.listTextSize)
                    .tag(item.key)
                    .contextMenu {
                        Button(String(localized: "Save to Read Later")) {
                            store.saveFeedArticle(item, to: store.readLaterTome, liveWebView: feedWebHolder.webView)
                        }
                        Button(String(localized: "Add to Tome…")) {
                            pickingTomeForFeedArticle = item
                        }
                        Divider()
                        Button(item.read ? String(localized: "Mark as Unread") : String(localized: "Mark as Read")) {
                            store.setFeedArticleRead(item.key, !item.read)
                        }
                        Button(String(localized: "Open in Browser")) {
                            if let url = URL(string: item.link) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
            }
        }
        .onChange(of: store.selectedFeedArticleKey) { oldKey, newKey in
            // Mark read only when leaving an article for another one, so a crash or accidental close
            // while reading keeps the current article unread.
            if let oldKey, oldKey != newKey, newKey != nil {
                store.markFeedArticleReadOnLeave(oldKey)
            }
        }
        .background(
            ScrollPastReadObserver(
                articles: store.visibleFeedArticles,
                scopeKey: "\(String(describing: store.sidebarSelection))|\(store.feedUnreadOnly)|\(store.articlesOldestFirst)|\(store.searchQuery)|\(store.isRefreshingFeeds)"
            ) { keys in
                _ = store.markFeedArticlesRead(keys: keys, keepInList: true)
            }
        )
        .searchable(text: $store.searchQuery, prompt: String(localized: "Search feeds"))
        .overlay {
            if store.visibleFeedArticles.isEmpty {
                ContentUnavailableView(
                    String(localized: "No Feed Articles"),
                    systemImage: "dot.radiowaves.up.forward",
                    description: Text(store.feeds.isEmpty
                        ? String(localized: "Add a feed or import an OPML file from the Import menu.")
                        : String(localized: "Refresh feeds or turn off Unread Only."))
                )
            }
        }
        .navigationTitle(feedScopeTitle)
    }

    private var feedScopeTitle: String {
        if case .feed(let url) = store.sidebarSelection {
            return store.feedTitle(for: url) ?? url
        }
        return String(localized: "All Feeds")
    }

    private var savedArticleList: some View {
        let isSearching = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showsResurface = store.selectedTome?.isReadLater == true && !isSearching && !store.resurfacedArticles.isEmpty
        let resurfaceIDs = showsResurface ? Set(store.resurfacedArticles.map(\.id)) : []
        let mainListArticles = showsResurface
            ? store.visibleArticles.filter { !resurfaceIDs.contains($0.id) }
            : store.visibleArticles

        return List(selection: $store.selectedArticleID) {
            if let tome = store.selectedTome {
                if showsResurface {
                    Section(String(localized: "From Your Archive")) {
                        ForEach(store.resurfacedArticles) { article in
                            ArticleRow(
                                article: article,
                                progress: store.progress(for: article.id),
                                titleSize: store.listTextSize,
                                showSavedDateLabel: true
                            )
                            .tag(article.id)
                            .contextMenu { articleContextMenu(article, in: tome) }
                        }
                    }
                    Section(String(localized: "Read Later")) {
                        ForEach(mainListArticles) { article in
                            ArticleRow(article: article, progress: store.progress(for: article.id), titleSize: store.listTextSize)
                                .tag(article.id)
                                .contextMenu { articleContextMenu(article, in: tome) }
                        }
                        .onMove { source, destination in
                            store.reorderTome(tome, fromOffsets: source, toOffset: destination)
                        }
                    }
                } else {
                    ForEach(store.visibleArticles) { article in
                        ArticleRow(article: article, progress: store.progress(for: article.id), titleSize: store.listTextSize)
                            .tag(article.id)
                            .contextMenu { articleContextMenu(article, in: tome) }
                    }
                    .onMove { source, destination in
                        store.reorderTome(tome, fromOffsets: source, toOffset: destination)
                    }
                }
            } else {
                ForEach(store.visibleArticles) { article in
                    ArticleRow(article: article, progress: store.progress(for: article.id), titleSize: store.listTextSize)
                        .tag(article.id)
                        .contextMenu { articleContextMenu(article, in: nil) }
                }
            }
        }
        .searchable(text: $store.searchQuery, prompt: String(localized: "Search title, author, or body"))
        .overlay {
            if store.visibleArticles.isEmpty && !showsResurface {
                ContentUnavailableView(
                    isSearching
                        ? String(localized: "No Matching Articles")
                        : store.selectedTome == nil
                            ? String(localized: "No Saved Articles")
                            : String(localized: "This Tome Is Empty"),
                    systemImage: isSearching
                        ? "magnifyingglass"
                        : store.selectedTome == nil ? "tray" : "book",
                    description: Text(isSearching
                        ? String(localized: "Try a different search term.")
                        : store.selectedTome == nil
                            ? String(localized: "Articles are saved under ~/brain/engram/articles/.")
                            : String(localized: "Add saved articles to read them in order."))
                )
            }
        }
        .navigationTitle(store.selectedTome.map { $0.isReadLater ? String(localized: "Read Later") : $0.title } ?? String(localized: "All Articles"))
    }

    @ViewBuilder
    private func articleContextMenu(_ article: SavedArticleBundle, in tome: Tome?) -> some View {
        if let readLater = store.readLaterTome,
           !readLater.entries.contains(where: { $0.articleID == article.id }) {
            Button(String(localized: "Save to Read Later")) {
                store.add(article: article, to: readLater)
            }
        }
        Button(String(localized: "Add to Tome…")) {
            pickingTomeForArticle = article
        }
        if let tome {
            Button(String(localized: "Remove from Tome")) {
                store.remove(articleID: article.id, from: tome)
            }
        }
        Divider()
        let prog = store.progress(for: article.id)
        Button(prog.status == .finished ? String(localized: "Mark as Unread") : String(localized: "Mark as Finished")) {
            store.setReadingStatus(prog.status == .finished ? .unread : .finished, for: article.id)
        }
        if article.metadata.translationOf == nil {
            Button(store.translation(of: article) == nil
                   ? String(localized: "Translate into Japanese")
                   : String(localized: "Translate Again")) {
                store.translate(article)
            }
            .disabled(!ArticleTranslator.canTranslate(article) || store.translatingIDs.contains(article.id))
            Button(String(localized: "Re-fetch")) {
                store.refetch(article)
            }
            .disabled(store.isWorking)
        }
        Button(String(localized: "Open Original Page")) {
            if let url = URL(string: article.metadata.url) {
                NSWorkspace.shared.open(url)
            }
        }
        Button(String(localized: "Reveal in Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([article.fileURL])
        }
        Divider()
        Button(String(localized: "Move Article to Trash…"), role: .destructive) {
            deletingArticle = article
        }
    }

    @ViewBuilder
    private var detailView: some View {
        if store.sidebarSelection?.isFeedScope == true {
            if let feedArticle = store.selectedFeedArticle {
                FeedWebView(urlString: feedArticle.link, pageZoom: store.feedPageZoom, holder: feedWebHolder)
                    .toolbar {
                        ToolbarItemGroup(placement: .automatic) {
                            Button {
                                store.selectAdjacentFeedArticle(delta: -1)
                            } label: {
                                Label(String(localized: "Previous"), systemImage: "chevron.up")
                            }
                            .help(String(localized: "Previous Article (K)"))

                            Button {
                                store.selectAdjacentFeedArticle(delta: 1)
                            } label: {
                                Label(String(localized: "Next"), systemImage: "chevron.down")
                            }
                            .help(String(localized: "Next Article (J)"))

                            Button {
                                store.saveFeedArticle(feedArticle, to: store.readLaterTome, liveWebView: feedWebHolder.webView)
                            } label: {
                                Label(String(localized: "Save to Read Later"), systemImage: "bookmark")
                            }
                            .help(String(localized: "Save to Read Later (L)"))

                            Button {
                                pickingTomeForFeedArticle = feedArticle
                            } label: {
                                Label(String(localized: "Add to Tome"), systemImage: "book.closed")
                            }
                            .help(String(localized: "Add to Tome (T)"))

                            Button {
                                store.setFeedArticleRead(feedArticle.key, !feedArticle.read)
                            } label: {
                                Label(
                                    feedArticle.read ? String(localized: "Mark as Unread") : String(localized: "Mark as Read"),
                                    systemImage: feedArticle.read ? "circle" : "checkmark.circle"
                                )
                            }
                            .help(feedArticle.read ? String(localized: "Mark as Unread (M)") : String(localized: "Mark as Read (M)"))

                            Button {
                                FeedWebView.toggleArticleOnly(on: feedWebHolder.webView)
                                store.articleOnlyEnabled = ArticleOnly.isEnabled
                            } label: {
                                Label(
                                    String(localized: "Article Only"),
                                    systemImage: store.articleOnlyEnabled ? "doc.plaintext.fill" : "doc.plaintext"
                                )
                            }
                            .help(store.articleOnlyEnabled ? String(localized: "Show Full Page (⇧⌘R)") : String(localized: "Article Only (⇧⌘R)"))

                            Button {
                                if let url = URL(string: feedArticle.link) {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                Label(String(localized: "Open in Browser"), systemImage: "safari")
                            }
                            .help(String(localized: "Open in Browser (O)"))
                        }
                    }
            } else {
                ContentUnavailableView(
                    String(localized: "No Article Selected"),
                    systemImage: "safari",
                    description: Text(String(localized: "Select a feed article to view its original web page."))
                )
            }
        } else if store.sidebarSelection?.isFolderScope == true {
            if let file = store.selectedFolderFile, let bundle = store.selectedFolderBundle {
                VStack(spacing: 0) {
                    if store.showRawMarkdown {
                        ScrollView {
                            Text(bundle.body)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(24)
                        }
                    } else {
                        ArticleWebView(
                            article: bundle,
                            fontSize: store.fontSize,
                            initialScroll: 0,
                            localFolderRoot: file.folderRoot
                        ) { _ in }
                    }
                }
                .toolbar {
                    ToolbarItemGroup(placement: .automatic) {
                        Button {
                            store.showRawMarkdown.toggle()
                        } label: {
                            Label(
                                store.showRawMarkdown ? String(localized: "Rendered") : String(localized: "Raw Markdown"),
                                systemImage: store.showRawMarkdown ? "doc.richtext" : "chevron.left.forwardslash.chevron.right"
                            )
                        }
                        .help(store.showRawMarkdown ? String(localized: "Show Rendered View") : String(localized: "Show Raw Markdown"))

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([file.url])
                        } label: {
                            Label(String(localized: "Reveal in Finder"), systemImage: "folder")
                        }
                        .help(String(localized: "Reveal in Finder"))
                    }
                }
            } else {
                ContentUnavailableView(
                    String(localized: "No Markdown File Selected"),
                    systemImage: "doc.text",
                    description: Text(String(localized: "Select a Markdown file from the list to preview it."))
                )
            }
        } else if let article = store.selectedArticle {
            ArticleReaderView(
                store: store,
                article: article,
                onAddToTome: { pickingTomeForArticle = article }
            )
        } else {
            ContentUnavailableView(
                String(localized: "No Article Selected"),
                systemImage: "doc.text",
                description: Text(String(localized: "Select an article to read, or press ⌘N to save a URL."))
            )
        }
    }
}

private struct ArticleRow: View {
    let article: SavedArticleBundle
    let progress: ArticleProgress
    var titleSize: Double = EngramStore.defaultListTextSize
    var showSavedDateLabel = false

    private var metaSize: Double { (titleSize * 0.8).rounded() }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                statusDot
                Text(article.metadata.title.isEmpty ? article.metadata.url : article.metadata.title)
                    .font(.system(size: titleSize, weight: progress.status == .finished ? .regular : .semibold))
                    .foregroundStyle(progress.status == .finished ? .secondary : .primary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                Text(showSavedDateLabel
                     ? article.metadata.saved.formatted(date: .abbreviated, time: .omitted)
                     : shortDate(article.metadata.saved))
                    .font(.system(size: metaSize))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let site = article.metadata.site {
                    Text(site)
                        .font(.system(size: metaSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if article.metadata.translationOf != nil {
                    Label(String(localized: "Translation"), systemImage: "translate")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                ConversionBadge(status: article.metadata.conversion)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusDot: some View {
        switch progress.status {
        case .unread:
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
        case .reading:
            Image(systemName: "circle.lefthalf.filled")
                .font(.caption2)
                .foregroundStyle(Color.accentColor)
        case .finished:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func shortDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        return date.formatted(.dateTime.month().day())
    }
}

private struct ConversionBadge: View {
    let status: ConversionStatus

    var body: some View {
        switch status {
        case .ok:
            EmptyView()
        case .partial:
            Label(String(localized: "Partial"), systemImage: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .failed:
            Label(String(localized: "Failed"), systemImage: "xmark.octagon.fill")
                .font(.caption2)
                .foregroundStyle(.red)
        }
    }
}

private struct ArticleReaderView: View {
    @ObservedObject var store: EngramStore
    let article: SavedArticleBundle
    let onAddToTome: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !article.metadata.missing.isEmpty {
                missingBanner
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }

            if store.showRawMarkdown {
                ScrollView {
                    Text(article.body.isEmpty ? String(localized: "(No extracted body)") : article.body)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
            } else {
                ArticleWebView(
                    article: article,
                    fontSize: store.fontSize,
                    initialScroll: store.progress(for: article.id).scrollPosition
                ) { pos in
                    store.updateScrollPosition(pos, for: article.id)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    store.selectAdjacentArticle(delta: -1)
                } label: {
                    Label(String(localized: "Previous"), systemImage: "chevron.up")
                }
                .help(String(localized: "Previous Article (←)"))

                Button {
                    store.selectAdjacentArticle(delta: 1)
                } label: {
                    Label(String(localized: "Next"), systemImage: "chevron.down")
                }
                .help(String(localized: "Next Article (→)"))

                Button(action: onAddToTome) {
                    Label(String(localized: "Add to Tome"), systemImage: "book.closed")
                }
                .help(String(localized: "Add to Tome (T)"))

                Button {
                    if let readLater = store.readLaterTome {
                        store.add(article: article, to: readLater)
                        store.selectAdjacentArticle(delta: 1)
                    }
                } label: {
                    Label(String(localized: "Save to Read Later"), systemImage: "bookmark")
                }
                .help(String(localized: "Save to Read Later (L)"))

                let isFinished = store.progress(for: article.id).status == .finished
                Button {
                    store.setReadingStatus(isFinished ? .unread : .finished, for: article.id)
                } label: {
                    Label(
                        isFinished ? String(localized: "Mark as Unread") : String(localized: "Mark as Finished"),
                        systemImage: isFinished ? "checkmark.circle.fill" : "checkmark.circle"
                    )
                }
                .help(isFinished ? String(localized: "Mark as Unread (M)") : String(localized: "Mark as Finished (M)"))

                Button {
                    store.adjustFontSize(by: -1)
                } label: {
                    Label(String(localized: "Smaller Text"), systemImage: "textformat.size.smaller")
                }
                .help(String(localized: "Smaller Text (⌘-)"))

                Button {
                    store.adjustFontSize(by: 1)
                } label: {
                    Label(String(localized: "Bigger Text"), systemImage: "textformat.size.larger")
                }
                .help(String(localized: "Bigger Text (⌘+)"))

                Button {
                    store.showRawMarkdown.toggle()
                } label: {
                    Label(
                        store.showRawMarkdown ? String(localized: "Reader View") : String(localized: "Markdown Source"),
                        systemImage: store.showRawMarkdown ? "doc.richtext" : "chevron.left.forwardslash.chevron.right"
                    )
                }
                .help(store.showRawMarkdown ? String(localized: "Switch to Reader View") : String(localized: "Show Markdown Source"))

                Button {
                    store.translate(article)
                } label: {
                    Label(String(localized: "Translate"), systemImage: "translate")
                }
                .help(String(localized: "Translate into Japanese and list it next to the original in its Tomes"))
                .disabled(!ArticleTranslator.canTranslate(article) || store.translatingIDs.contains(article.id))

                Button {
                    store.refetch(article)
                } label: {
                    Label(String(localized: "Re-fetch"), systemImage: "arrow.triangle.2.circlepath")
                }
                .help(String(localized: "Re-fetch Article from Original URL"))
                .disabled(store.isWorking || article.metadata.translationOf != nil)

                Button {
                    if let url = URL(string: article.metadata.url) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label(String(localized: "Open Original Page"), systemImage: "safari")
                }
                .help(String(localized: "Open Original Page in Browser"))
            }
        }
    }

    private var missingBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: article.metadata.conversion == .failed ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(article.metadata.conversion == .failed ? .red : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(article.metadata.conversion == .failed
                     ? String(localized: "Conversion failed")
                     : String(localized: "Missing structures detected"))
                    .font(.callout.weight(.semibold))
                Text(article.metadata.missing.joined(separator: ", "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(article.metadata.conversion == .failed ? Color.red.opacity(0.10) : Color.orange.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct TomePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    let article: SavedArticleBundle

    @State private var query = ""
    @State private var newName = ""
    @State private var withTranslation = false

    private var filtered: [Tome] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.orderedTomesForPicker }
        return store.orderedTomesForPicker.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    private func add(to tome: Tome) {
        if withTranslation {
            store.addWithTranslation(article: article, to: tome)
        } else {
            store.add(article: article, to: tome)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Add to Tome"))
                .font(.headline)
            TextField(String(localized: "Filter Tomes…"), text: $query)
                .textFieldStyle(.roundedBorder)

            List(filtered) { tome in
                Button {
                    add(to: tome)
                    dismiss()
                } label: {
                    HStack {
                        Image(systemName: tome.isReadLater ? "bookmark" : "book.closed")
                        Text(tome.isReadLater ? String(localized: "Read Later") : tome.title)
                        Spacer()
                        Text("\(tome.entries.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(width: 360, height: 220)

            if ArticleTranslator.canTranslate(article) {
                Toggle(String(localized: "Also add a Japanese translation"), isOn: $withTranslation)
            }

            Divider()

            HStack {
                TextField(String(localized: "New Tome name…"), text: $newName)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Create & Add")) {
                    if let created = store.createTome(title: newName) {
                        add(to: created)
                        dismiss()
                    }
                }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
            }
        }
        .padding(20)
        .onAppear {
            withTranslation = store.translation(of: article) != nil
        }
    }
}

private struct TextPromptSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let placeholder: String
    @Binding var text: String
    let actionTitle: String
    let onSubmit: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 360)
                .onSubmit(submit)
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
                Button(actionTitle, action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
        dismiss()
    }
}

private struct AddURLSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var urlInput: String
    let onSave: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "Save Article from URL"))
                .font(.headline)
            TextField("https://zenn.dev/…", text: $urlInput)
                .textFieldStyle(.roundedBorder)
                .frame(width: 420)
                .onSubmit(submit)
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
                Button(String(localized: "Save"), action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(URLNormalizer.normalize(urlInput) == nil)
            }
        }
        .padding(20)
    }

    private func submit() {
        guard URLNormalizer.normalize(urlInput) != nil else { return }
        onSave(urlInput)
        dismiss()
    }
}

private struct BatchURLImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    @State private var text = ""
    @State private var selectedTomeID: String = TomeStore.readLaterID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Add Multiple URLs"))
                .font(.headline)
            Text(String(localized: "Paste one or more lines containing http or https URLs. Articles are fetched one at a time."))
                .font(.callout)
                .foregroundStyle(.secondary)

            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .frame(width: 480, height: 200)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            Picker(String(localized: "Save to"), selection: $selectedTomeID) {
                ForEach(store.tomes) { tome in
                    Text(tome.isReadLater ? String(localized: "Read Later") : tome.title).tag(tome.id)
                }
            }
            .frame(width: 300)

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) { dismiss() }
                Button(String(localized: "Import")) {
                    let extracted = URLNormalizer.extractURLs(from: text)
                    let target = store.tomes.first { $0.id == selectedTomeID }
                    store.startBatchImport(urls: extracted.urls, targetTome: target, invalidCount: extracted.invalidCount)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .onAppear {
            if let active = store.selectedTome {
                selectedTomeID = active.id
            } else if let rl = store.readLaterTome {
                selectedTomeID = rl.id
            }
        }
    }
}

private struct TomeCalendarURLsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    let tomeID: String
    @State private var newURL = ""
    @State private var errorMessage: String?

    private var tome: Tome? {
        store.tomes.first { $0.id == tomeID }
    }

    private var hasSupportedCalendar: Bool {
        tome?.sourceCalendarURLs.contains(where: { AdventCalendarParser.isSupported(urlString: $0) }) == true
    }

    var body: some View {
        NavigationStack {
            Group {
                if let tome {
                    Form {
                        Section {
                            HStack(spacing: 10) {
                                Image(systemName: "book.closed.fill")
                                    .font(.title3)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 28, height: 28)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tome.title)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Text(
                                        tome.sourceCalendarURLs.isEmpty
                                            ? String(localized: "No calendar URLs registered for this Tome yet.")
                                            : (tome.sourceCalendarURLs.count == 1
                                                ? String(localized: "1 URL")
                                                : String(localized: "\(tome.sourceCalendarURLs.count) URLs"))
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        Section(String(localized: "Registered URLs")) {
                            if tome.sourceCalendarURLs.isEmpty {
                                Label(
                                    String(localized: "No calendar URLs registered for this Tome yet."),
                                    systemImage: "link.badge.plus"
                                )
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                            } else {
                                ForEach(tome.sourceCalendarURLs, id: \.self) { urlString in
                                    calendarURLRow(urlString, in: tome)
                                }
                            }
                        }

                        Section {
                            HStack(spacing: 8) {
                                TextField(
                                    String(localized: "Add URL"),
                                    text: $newURL,
                                    prompt: Text("https://qiita.com/advent-calendar/2026/…")
                                )
                                .labelsHidden()
                                .onSubmit { addURL(to: tome) }

                                Button(String(localized: "Add")) {
                                    addURL(to: tome)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        } header: {
                            Text(String(localized: "Add URL"))
                        } footer: {
                            if let errorMessage {
                                Text(errorMessage)
                                    .foregroundStyle(.red)
                            } else {
                                Text(String(localized: "Supports Adventar and Qiita Advent Calendar URLs."))
                            }
                        }
                    }
                    .formStyle(.grouped)
                }
            }
            .navigationTitle(String(localized: "Calendar URLs"))
            .toolbar {
                if let tome, hasSupportedCalendar {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            store.refreshCalendar(for: tome)
                            dismiss()
                        } label: {
                            Label(String(localized: "Update Calendar"), systemImage: "calendar.badge.clock")
                        }
                        .disabled(store.isWorking || store.importProgress != nil)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 500, idealWidth: 540, minHeight: 340, maxHeight: 540)
    }

    @ViewBuilder
    private func calendarURLRow(_ urlString: String, in tome: Tome) -> some View {
        let parsedURL = URL(string: urlString)
        let host = parsedURL?.host?.lowercased().replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
        let isSupported = AdventCalendarParser.isSupported(urlString: urlString)

        HStack(spacing: 12) {
            Image(systemName: isSupported ? "calendar" : "globe")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSupported ? Color.accentColor : Color.secondary)
                .frame(width: 28, height: 28)
                .background(
                    (isSupported ? Color.accentColor : Color.secondary).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(host ?? urlString)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if isSupported {
                        Text(String(localized: "Auto-update"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }
                Text(urlString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(urlString)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    if let parsedURL {
                        NSWorkspace.shared.open(parsedURL)
                    }
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(String(localized: "Open in Browser"))
                .disabled(parsedURL == nil)

                Button(role: .destructive) {
                    store.removeSourceCalendarURL(urlString, from: tome)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(.secondary)
                .help(String(localized: "Remove URL"))
            }
        }
        .padding(.vertical, 3)
    }

    private func addURL(to tome: Tome) {
        let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let normalized = URLNormalizer.normalize(trimmed) else {
            errorMessage = String(localized: "Invalid URL.")
            return
        }
        if tome.sourceCalendarURLs.contains(normalized) {
            errorMessage = String(localized: "This URL is already registered.")
            return
        }
        if store.addSourceCalendarURL(normalized, to: tome) {
            newURL = ""
            errorMessage = nil
        } else {
            errorMessage = String(localized: "Invalid URL.")
        }
    }
}

private struct AdventCalendarImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    @State private var calendarURL = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var parsed: ParsedCalendar?
    @State private var entries: [CalendarEntry] = []
    @State private var existingIDs = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Import Advent Calendar"))
                .font(.headline)
            Text(String(localized: "Supports Adventar and Qiita Advent Calendar URLs."))
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                TextField("https://qiita.com/advent-calendar/2026/…", text: $calendarURL)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(loadCalendar)
                Button(String(localized: "Load"), action: loadCalendar)
                    .disabled(isLoading || URLNormalizer.normalize(calendarURL) == nil)
            }

            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            if let parsed {
                Text("\(parsed.title) — \(entries.filter(\.isIncluded).count) selected (\(parsed.skippedCount) skipped)")
                    .font(.subheadline.weight(.semibold))
                List($entries) { $entry in
                    let alreadyAdded = isAlreadyAdded(entry)
                    Toggle(isOn: $entry.isIncluded) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("S\(entry.series) D\(entry.day)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(entry.title)
                                .foregroundStyle(alreadyAdded ? .secondary : .primary)
                                .lineLimit(1)
                            if alreadyAdded {
                                Spacer()
                                Text(String(localized: "Added"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(width: 520, height: 240)
            }

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) { dismiss() }
                if let parsed {
                    Button(String(localized: "Start Import")) {
                        store.startCalendarImport(calendar: parsed, selectedEntries: entries.filter(\.isIncluded))
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(entries.filter(\.isIncluded).isEmpty)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 520)
    }

    private func isAlreadyAdded(_ entry: CalendarEntry) -> Bool {
        guard let norm = URLNormalizer.normalize(entry.url) else { return false }
        return existingIDs.contains(URLNormalizer.deterministicID(for: norm))
    }

    private func loadCalendar() {
        isLoading = true
        errorMessage = nil
        parsed = nil
        entries = []
        existingIDs = []
        let raw = calendarURL.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isLoading = false }
            do {
                let cal = try await AdventCalendarParser.fetch(url: raw)
                let matchedTome = store.tomes.first(where: { !$0.isReadLater && $0.sourceCalendarURLs.contains(cal.sourceURL) })
                    ?? store.tomes.first(where: { !$0.isReadLater && $0.title == cal.title })
                let addedSet = Set(matchedTome?.entries.compactMap(\.articleID) ?? [])
                existingIDs = addedSet
                parsed = cal
                entries = cal.entries.map { entry in
                    var copy = entry
                    if let norm = URLNormalizer.normalize(entry.url),
                       addedSet.contains(URLNormalizer.deterministicID(for: norm)) {
                        copy.isIncluded = false
                    }
                    return copy
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct FeedArticleRow: View {
    let article: FeedArticle
    let feedTitle: String?
    var titleSize: Double = EngramStore.defaultListTextSize

    private var metaSize: Double { (titleSize * 0.8).rounded() }
    private var excerptSize: Double { (titleSize * 0.87).rounded() }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(article.read ? Color.clear : Color.accentColor)
                    .frame(width: 7, height: 7)
                Text(article.title.isEmpty ? article.link : article.title)
                    .font(.system(size: titleSize, weight: article.read ? .regular : .semibold))
                    .foregroundStyle(article.read ? .secondary : .primary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                Text(shortDate(article.date))
                    .font(.system(size: metaSize))
                    .foregroundStyle(.secondary)
            }
            if let feedTitle {
                Text(feedTitle)
                    .font(.system(size: metaSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let excerpt = article.excerpt, !excerpt.isEmpty {
                Text(excerpt)
                    .font(.system(size: excerptSize))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private func shortDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        return date.formatted(.dateTime.month().day())
    }
}

private struct FeedTomePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: EngramStore
    let feedArticle: FeedArticle
    let liveWebView: WKWebView?

    @State private var query = ""
    @State private var newName = ""
    @State private var withTranslation = false

    private var filtered: [Tome] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.orderedTomesForPicker }
        return store.orderedTomesForPicker.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Save Feed Article to Tome"))
                .font(.headline)
            TextField(String(localized: "Filter Tomes…"), text: $query)
                .textFieldStyle(.roundedBorder)

            List(filtered) { tome in
                Button {
                    store.saveFeedArticle(feedArticle, to: tome, liveWebView: liveWebView, withTranslation: withTranslation)
                    dismiss()
                } label: {
                    HStack {
                        Image(systemName: tome.isReadLater ? "bookmark" : "book.closed")
                        Text(tome.isReadLater ? String(localized: "Read Later") : tome.title)
                        Spacer()
                        Text("\(tome.entries.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(width: 360, height: 220)

            Toggle(String(localized: "Also add a Japanese translation"), isOn: $withTranslation)

            Divider()

            HStack {
                TextField(String(localized: "New Tome name…"), text: $newName)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Create & Save")) {
                    if let created = store.createTome(title: newName) {
                        store.saveFeedArticle(feedArticle, to: created, liveWebView: liveWebView, withTranslation: withTranslation)
                        dismiss()
                    }
                }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) {
                    dismiss()
                }
            }
        }
        .padding(20)
    }
}

/// Observes live scrolling on the enclosing SwiftUI `List`'s `NSTableView` and marks
/// unread articles scrolled completely above the top edge as read after scrolling settles,
/// matching Fount's behavior.
private struct ScrollPastReadObserver: NSViewRepresentable {
    let articles: [FeedArticle]
    let scopeKey: String
    let onScrolledPast: ([String]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(articles: articles, scopeKey: scopeKey, onScrolledPast: onScrolledPast)
    }

    func makeNSView(context: Context) -> ObserverAnchorView {
        let view = ObserverAnchorView()
        let coordinator = context.coordinator
        view.onAttach = { [weak coordinator] anchor in
            coordinator?.attachIfNeeded(from: anchor)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverAnchorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.articles = articles
        coordinator.onScrolledPast = onScrolledPast
        if coordinator.scopeKey != scopeKey {
            coordinator.scopeKey = scopeKey
            coordinator.resetScrollTracking()
        }
        coordinator.attachIfNeeded(from: nsView)
    }

    static func dismantleNSView(_ nsView: ObserverAnchorView, coordinator: Coordinator) {
        nsView.onAttach = nil
        coordinator.detach()
    }

    final class ObserverAnchorView: NSView {
        var onAttach: ((NSView) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window != nil else { return }
                    self.onAttach?(self)
                }
            }
        }
    }

    @MainActor
    final class Coordinator {
        var articles: [FeedArticle]
        var scopeKey: String
        var onScrolledPast: ([String]) -> Void

        private weak var tableView: NSTableView?
        private weak var scrollView: NSScrollView?
        private var observers: [NSObjectProtocol] = []
        private var liveScrollStartRow: Int?
        private var scrolledPast: Set<String> = []
        private var scrollSettleTimer: Timer?

        init(articles: [FeedArticle], scopeKey: String, onScrolledPast: @escaping ([String]) -> Void) {
            self.articles = articles
            self.scopeKey = scopeKey
            self.onScrolledPast = onScrolledPast
        }

        func attachIfNeeded(from anchor: NSView) {
            guard scrollView == nil || tableView == nil, anchor.window != nil else { return }
            guard let (table, scroll) = Self.findMatchingTable(near: anchor) else { return }
            detach()
            tableView = table
            scrollView = scroll
            let start = NotificationCenter.default.addObserver(
                forName: NSScrollView.willStartLiveScrollNotification,
                object: scroll,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let table = self.tableView, let scroll = self.scrollView else { return }
                    self.liveScrollStartRow = self.firstVisibleRow(in: table, scrollView: scroll)
                }
            }
            let didScroll = NotificationCenter.default.addObserver(
                forName: NSScrollView.didLiveScrollNotification,
                object: scroll,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleDidLiveScroll()
                }
            }
            let end = NotificationCenter.default.addObserver(
                forName: NSScrollView.didEndLiveScrollNotification,
                object: scroll,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.liveScrollStartRow = nil
                }
            }
            observers = [start, didScroll, end]
        }

        func resetScrollTracking() {
            liveScrollStartRow = nil
            scrolledPast.removeAll()
            scrollSettleTimer?.invalidate()
            scrollSettleTimer = nil
        }

        func detach() {
            resetScrollTracking()
            for token in observers {
                NotificationCenter.default.removeObserver(token)
            }
            observers.removeAll()
            tableView = nil
            scrollView = nil
        }

        private func firstVisibleRow(in table: NSTableView, scrollView: NSScrollView) -> Int {
            let clip = scrollView.contentView
            let top = clip.bounds.minY + clip.contentInsets.top
            guard top > 0 else { return 0 }
            let visibleHeight = max(1, clip.bounds.height - clip.contentInsets.top - clip.contentInsets.bottom)
            let visibleRect = NSRect(x: table.bounds.minX, y: top, width: table.bounds.width, height: visibleHeight)
            let range = table.rows(in: visibleRect)
            if range.length > 0 {
                return min(range.location, articles.count)
            }
            let lastIndex = table.numberOfRows - 1
            if lastIndex >= 0 && top > table.rect(ofRow: lastIndex).maxY {
                return articles.count
            }
            return 0
        }

        private func handleDidLiveScroll() {
            guard let table = tableView,
                  let scroll = scrollView,
                  let start = liveScrollStartRow,
                  table.numberOfRows == articles.count,
                  start < articles.count
            else { return }
            let first = min(firstVisibleRow(in: table, scrollView: scroll), articles.count)
            guard first > start else { return }
            scrolledPast.formUnion(articles[start..<first].lazy.filter { !$0.read }.map(\.key))
            guard !scrolledPast.isEmpty else { return }
            scrollSettleTimer?.invalidate()
            scrollSettleTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let keys = Array(self.scrolledPast)
                    self.scrolledPast.removeAll()
                    self.scrollSettleTimer = nil
                    if !keys.isEmpty {
                        self.onScrolledPast(keys)
                    }
                }
            }
        }

        private static func findMatchingTable(near anchor: NSView) -> (NSTableView, NSScrollView)? {
            let anchorRect = anchor.convert(anchor.bounds, to: nil)
            guard anchorRect.width > 0, anchorRect.height > 0 else { return nil }
            var ancestor: NSView? = anchor.superview
            var depth = 0
            while let container = ancestor, depth < 8 {
                if let match = findTable(in: container, matching: anchorRect) {
                    return match
                }
                ancestor = container.superview
                depth += 1
            }
            return nil
        }

        private static func findTable(in root: NSView, matching anchorRect: NSRect) -> (NSTableView, NSScrollView)? {
            let anchorCenter = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
            var queue: [NSView] = [root]
            var index = 0
            while index < queue.count {
                let view = queue[index]
                index += 1
                if let scroll = view as? NSScrollView, let table = scroll.documentView as? NSTableView {
                    let raw = scroll.convert(scroll.bounds, to: nil)
                    let insets = scroll.contentView.contentInsets
                    let visibleWidth = max(0, raw.width - insets.left - insets.right)
                    let visibleRect = NSRect(x: raw.minX + insets.left, y: raw.minY, width: visibleWidth, height: raw.height)
                    if visibleRect.contains(anchorCenter)
                        && abs(visibleRect.width - anchorRect.width) < 40
                    {
                        return (table, scroll)
                    }
                }
                queue.append(contentsOf: view.subviews)
            }
            return nil
        }
    }
}

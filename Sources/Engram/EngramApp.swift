import AppKit
import SwiftUI

final class EngramAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: EngramStore?
    private var menuBar: MenuBarController?
    private var mainWindow: NSWindow?
    private var openWindowAction: (() -> Void)?
    private var closeObserver: NSObjectProtocol?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            ContentBlocker.shared.prepare()
            setUpMenuBarIfReady()
            installKeyMonitor()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            openMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
            store?.saveNow()
        }
    }

    @MainActor
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                return self.handleSingleKeyShortcut(event) ? nil : event
            }
        }
    }

    @MainActor
    private func handleSingleKeyShortcut(_ event: NSEvent) -> Bool {
        guard let store,
              let window = event.window,
              window === mainWindow || window.canBecomeMain,
              window.attachedSheet == nil,
              !(window.firstResponder is NSTextView)
        else { return false }

        if let client = window.firstResponder as? NSTextInputClient, client.hasMarkedText() {
            return false
        }
        if store.isEditingTextInWebView?() == true {
            return false
        }

        let relevantModifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard relevantModifiers.isEmpty else { return false }

        let isFeed = store.sidebarSelection?.isFeedScope == true
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Arrow keys for saved article navigation
        if !isFeed {
            if event.keyCode == 123 { // Left arrow
                guard store.selectedArticle != nil else { return false }
                store.selectAdjacentArticle(delta: -1)
                return true
            }
            if event.keyCode == 124 { // Right arrow
                guard store.selectedArticle != nil else { return false }
                store.selectAdjacentArticle(delta: 1)
                return true
            }
        }

        switch key {
        case "j":
            guard isFeed, !store.visibleFeedArticles.isEmpty else { return false }
            store.selectAdjacentFeedArticle(delta: 1)
            return true
        case "k":
            guard isFeed, !store.visibleFeedArticles.isEmpty else { return false }
            store.selectAdjacentFeedArticle(delta: -1)
            return true
        case "l":
            if isFeed {
                guard store.selectedFeedArticle != nil else { return false }
                store.onSaveCurrentFeedArticleToReadLater?()
                return true
            } else {
                guard let article = store.selectedArticle, let readLater = store.readLaterTome else { return false }
                store.add(article: article, to: readLater)
                store.selectAdjacentArticle(delta: 1)
                return true
            }
        case "t":
            if isFeed {
                guard store.selectedFeedArticle != nil else { return false }
            } else {
                guard store.selectedArticle != nil else { return false }
            }
            store.onShowAddToTome?()
            return true
        case "m":
            if isFeed {
                guard let item = store.selectedFeedArticle else { return false }
                store.setFeedArticleRead(item.key, !item.read)
                return true
            } else {
                guard let article = store.selectedArticle else { return false }
                let status = store.progress(for: article.id).status
                store.setReadingStatus(status == .finished ? .unread : .finished, for: article.id)
                return true
            }
        case "o":
            if isFeed {
                guard let item = store.selectedFeedArticle, let url = URL(string: item.link) else { return false }
                NSWorkspace.shared.open(url)
                return true
            } else {
                guard let article = store.selectedArticle, let url = URL(string: article.metadata.url) else { return false }
                NSWorkspace.shared.open(url)
                return true
            }
        default:
            return false
        }
    }

    @MainActor
    func attach(window: NSWindow?, store: EngramStore, openWindow: (() -> Void)? = nil) {
        self.store = store
        if let openWindow {
            openWindowAction = openWindow
        }
        if let window, mainWindow !== window {
            mainWindow = window
            store.undoManager = window.undoManager
            window.isReleasedWhenClosed = false
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
            }
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    _ = NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        setUpMenuBarIfReady()
    }

    @MainActor
    private func setUpMenuBarIfReady() {
        guard menuBar == nil, let store else { return }
        menuBar = MenuBarController(store: store) { [weak self] in
            self?.openMainWindow()
        }
    }

    @MainActor
    func openMainWindow() {
        NSApp.setActivationPolicy(.regular)
        menuBar?.refreshBadge()
        if let window = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindowAction?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct WindowAccessor: NSViewRepresentable {
    @Environment(\.openWindow) private var openWindow
    let onWindow: (NSWindow, @escaping () -> Void) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let open = { openWindow(id: "main") }
        DispatchQueue.main.async {
            if let window = view.window {
                onWindow(window, open)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let open = { openWindow(id: "main") }
        if let window = nsView.window {
            onWindow(window, open)
        }
    }
}

@main
struct EngramApp: App {
    @NSApplicationDelegateAdaptor(EngramAppDelegate.self) private var appDelegate
    @StateObject private var store = EngramStore()

    var body: some Scene {
        Window("Engram", id: "main") {
            ContentView(store: store)
                .frame(minWidth: 960, minHeight: 620)
                .background(WindowAccessor { window, open in
                    appDelegate.attach(window: window, store: store, openWindow: open)
                })
                .onAppear {
                    appDelegate.attach(window: nil, store: store)
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            EngramCommands(store: store)
        }
    }
}

private struct EngramCommands: Commands {
    @ObservedObject var store: EngramStore

    private var isFeedScope: Bool {
        store.sidebarSelection?.isFeedScope == true
    }

    private var hasSelection: Bool {
        isFeedScope ? store.selectedFeedArticle != nil : store.selectedArticle != nil
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(String(localized: "Save URL…")) {
                store.onShowSaveURLSheet?()
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(store.isWorking)

            Button(String(localized: "New Tome…")) {
                store.onShowNewTomeSheet?()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button(String(localized: "Open Folder…")) {
                store.onShowFolderImporter?()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Divider()

            Button(String(localized: "Add Feed…")) {
                store.onShowAddFeedSheet?()
            }

            Button(String(localized: "Import OPML…")) {
                store.onShowOPMLImporter?()
            }

            Button(String(localized: "Export OPML…")) {
                store.exportOPML()
            }
            .disabled(store.feeds.isEmpty)

            Divider()

            Button(String(localized: "Direct Sync (Tailscale)…")) {
                store.onShowSyncPairingSheet?()
            }

            Button(String(localized: "Add Multiple URLs…")) {
                store.onShowBatchImportSheet?()
            }

            Button(String(localized: "Import Advent Calendar…")) {
                store.onShowCalendarImportSheet?()
            }

            Divider()

            Button(isFeedScope ? String(localized: "Refresh Feeds") : String(localized: "Reload")) {
                if isFeedScope {
                    store.refreshFeeds()
                } else {
                    store.reload()
                }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(store.isRefreshingFeeds)
        }

        CommandMenu(String(localized: "Article")) {
            if isFeedScope {
                Button(String(localized: "Previous Article")) {
                    store.selectAdjacentFeedArticle(delta: -1)
                }
                .keyboardShortcut("k", modifiers: [])
                .disabled(store.visibleFeedArticles.isEmpty)

                Button(String(localized: "Next Article")) {
                    store.selectAdjacentFeedArticle(delta: 1)
                }
                .keyboardShortcut("j", modifiers: [])
                .disabled(store.visibleFeedArticles.isEmpty)
            } else {
                Button(String(localized: "Previous Article")) {
                    store.selectAdjacentArticle(delta: -1)
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(store.selectedArticle == nil)

                Button(String(localized: "Next Article")) {
                    store.selectAdjacentArticle(delta: 1)
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(store.selectedArticle == nil)
            }

            Divider()

            Button(String(localized: "Save to Read Later")) {
                if isFeedScope {
                    store.onSaveCurrentFeedArticleToReadLater?()
                } else if let article = store.selectedArticle, let readLater = store.readLaterTome {
                    store.add(article: article, to: readLater)
                    store.selectAdjacentArticle(delta: 1)
                }
            }
            .keyboardShortcut("l", modifiers: [])
            .disabled(!hasSelection)

            Button(String(localized: "Add to Tome…")) {
                store.onShowAddToTome?()
            }
            .keyboardShortcut("t", modifiers: [])
            .disabled(!hasSelection)

            if isFeedScope {
                let isRead = store.selectedFeedArticle?.read ?? false
                Button(isRead ? String(localized: "Mark as Unread") : String(localized: "Mark as Read")) {
                    if let item = store.selectedFeedArticle {
                        store.setFeedArticleRead(item.key, !item.read)
                    }
                }
                .keyboardShortcut("m", modifiers: [])
                .disabled(!hasSelection)
            } else {
                let isFinished = store.selectedArticle.map { store.progress(for: $0.id).status == .finished } ?? false
                Button(isFinished ? String(localized: "Mark as Unread") : String(localized: "Mark as Finished")) {
                    if let article = store.selectedArticle {
                        store.setReadingStatus(isFinished ? .unread : .finished, for: article.id)
                    }
                }
                .keyboardShortcut("m", modifiers: [])
                .disabled(!hasSelection)
            }

            Button(String(localized: "Mark All as Read")) {
                if case .feed(let url) = store.sidebarSelection {
                    store.markAllFeedArticlesRead(feedURL: url)
                } else {
                    store.markAllFeedArticlesRead(feedURL: nil)
                }
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled({
                switch store.sidebarSelection {
                case .feed(let url):
                    return store.unreadCount(forFeed: url) == 0
                case .allFeeds:
                    return store.totalFeedUnread == 0
                default:
                    return true
                }
            }())

            Divider()

            Button(String(localized: "Copy Link")) {
                let urlString = isFeedScope ? store.selectedFeedArticle?.link : store.selectedArticle?.metadata.url
                if let urlString, !urlString.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(urlString, forType: .string)
                }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(!hasSelection)

            Button(String(localized: "Re-fetch")) {
                if let article = store.selectedArticle {
                    store.refetch(article)
                }
            }
            .disabled(isFeedScope || store.selectedArticle == nil || store.isWorking || store.selectedArticle?.metadata.translationOf != nil)

            Button(String(localized: "Translate into Japanese")) {
                if let article = store.selectedArticle {
                    store.translate(article)
                }
            }
            .disabled(isFeedScope || store.selectedArticle.map {
                !ArticleTranslator.canTranslate($0) || store.translatingIDs.contains($0.id)
            } ?? true)

            Button(isFeedScope ? String(localized: "Open in Browser") : String(localized: "Open Original Page")) {
                if isFeedScope {
                    if let item = store.selectedFeedArticle, let url = URL(string: item.link) {
                        NSWorkspace.shared.open(url)
                    }
                } else {
                    if let article = store.selectedArticle, let url = URL(string: article.metadata.url) {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .keyboardShortcut("o", modifiers: [])
            .disabled(!hasSelection)
        }

        CommandGroup(after: .toolbar) {
            Divider()

            Toggle(String(localized: "Unread Only"), isOn: $store.feedUnreadOnly)
                .keyboardShortcut("u", modifiers: [.command, .shift])

            Menu(String(localized: "Sort Feeds By")) {
                Picker(String(localized: "Sort Feeds By"), selection: $store.feedSort) {
                    Text(String(localized: "Title")).tag(FeedSort.title)
                    Text(String(localized: "Date Added")).tag(FeedSort.added)
                    Text(String(localized: "Latest Article")).tag(FeedSort.latest)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Picker(String(localized: "Order"), selection: $store.feedSortDescending) {
                    Text(String(localized: "Ascending")).tag(false)
                    Text(String(localized: "Descending")).tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            Menu(String(localized: "Sort Articles")) {
                Picker(String(localized: "Sort Articles"), selection: $store.articlesOldestFirst) {
                    Text(String(localized: "Newest First")).tag(false)
                    Text(String(localized: "Oldest First")).tag(true)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            Divider()

            Button(String(localized: "Zoom In")) {
                if isFeedScope {
                    store.zoomInFeed()
                } else {
                    store.adjustFontSize(by: 1)
                }
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(!hasSelection)

            Button(String(localized: "Zoom Out")) {
                if isFeedScope {
                    store.zoomOutFeed()
                } else {
                    store.adjustFontSize(by: -1)
                }
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(!hasSelection)

            Button(String(localized: "Actual Size")) {
                if isFeedScope {
                    store.resetFeedZoom()
                } else {
                    store.resetFontSize()
                }
            }
            .keyboardShortcut("0", modifiers: .command)
            .disabled(!hasSelection)

            Divider()

            Button(String(localized: "Bigger List Text")) {
                store.adjustListTextSize(by: 1)
            }
            .keyboardShortcut("+", modifiers: [.command, .option])
            .disabled(store.listTextSize >= EngramStore.listTextSizeRange.upperBound)

            Button(String(localized: "Smaller List Text")) {
                store.adjustListTextSize(by: -1)
            }
            .keyboardShortcut("-", modifiers: [.command, .option])
            .disabled(store.listTextSize <= EngramStore.listTextSizeRange.lowerBound)

            Button(String(localized: "Default List Text Size")) {
                store.resetListTextSize()
            }
            .keyboardShortcut("0", modifiers: [.command, .option])
            .disabled(store.listTextSize == EngramStore.defaultListTextSize)

            Divider()

            Toggle(
                String(localized: "Article Only"),
                isOn: Binding(
                    get: { store.articleOnlyEnabled },
                    set: { newValue in
                        if newValue != store.articleOnlyEnabled {
                            store.onToggleArticleOnly?()
                        }
                    }
                )
            )
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!isFeedScope || store.selectedFeedArticle == nil)

            Toggle(String(localized: "Block Ads"), isOn: $store.blockAds)

            Toggle(String(localized: "Markdown Source"), isOn: $store.showRawMarkdown)
                .disabled(isFeedScope || store.selectedArticle == nil)
        }
    }
}

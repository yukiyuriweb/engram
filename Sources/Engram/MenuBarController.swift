import AppKit
import Combine
import ServiceManagement

/// Keeps Engram running in the menu bar when its window is closed, mirroring Fount's status item:
/// - Left-click reopens the main window.
/// - Right-click (or Control-click) shows Refresh, Show Unread Count, Open at Login, and Quit.
/// - Icon tints yellow above 100 unread, red above 200 unread, and dims when 0.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private static let showUnreadKey = "showUnreadInMenuBar"

    private let store: EngramStore
    private let openMainWindow: () -> Void
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var iconTone: StatusIconTone?
    private var unreadCount = 0
    private var refreshTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []

    private let unreadCountItem = NSMenuItem(
        title: String(localized: "Show Unread Count in Menu Bar"),
        action: #selector(toggleUnreadCount),
        keyEquivalent: ""
    )
    private let loginItem = NSMenuItem(
        title: String(localized: "Open at Login"),
        action: #selector(toggleOpenAtLogin),
        keyEquivalent: ""
    )

    private var showsUnreadInMenuBar: Bool {
        get { UserDefaults.standard.bool(forKey: Self.showUnreadKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.showUnreadKey) }
    }

    private enum StatusIconTone {
        case empty, normal, warning, critical

        var color: NSColor? {
            switch self {
            case .empty, .normal: return nil
            case .warning: return .systemYellow
            case .critical: return .systemRed
            }
        }
    }

    init(store: EngramStore, openMainWindow: @escaping () -> Void) {
        self.store = store
        self.openMainWindow = openMainWindow
        super.init()
        setUpStatusItem()
        observeUnread()
        startAutoRefresh()
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.makeIcon(for: .normal)
        item.button?.imagePosition = .imageLeading

        let menu = NSMenu()
        menu.delegate = self

        let openItem = menu.addItem(withTitle: String(localized: "Open Engram"), action: #selector(openAction), keyEquivalent: "")
        openItem.target = self
        let refreshItem = menu.addItem(withTitle: String(localized: "Refresh Feeds"), action: #selector(refreshAction), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(.separator())
        unreadCountItem.target = self
        menu.addItem(unreadCountItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit Engram"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")

        statusMenu = menu
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    private func observeUnread() {
        store.$feedArticles
            .receive(on: DispatchQueue.main)
            .sink { [weak self] articles in
                let unread = articles.filter { !$0.read }.count
                self?.showUnread(unread)
            }
            .store(in: &cancellables)
    }

    private func startAutoRefresh() {
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.refreshFeeds(clearKeptRead: false) }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.refreshFeeds(clearKeptRead: false) }
        }
    }

    deinit {
        refreshTimer?.invalidate()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    func refreshBadge() {
        showUnread(unreadCount)
        NSApp.dockTile.display()
    }

    private func showUnread(_ count: Int) {
        unreadCount = count
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
        guard let button = statusItem?.button else { return }

        let tone: StatusIconTone = count > 200 ? .critical : count > 100 ? .warning : count > 0 ? .normal : .empty
        let text = count > 0 && showsUnreadInMenuBar ? " \(count)" : ""
        if let color = tone.color, !text.isEmpty {
            let font = button.font ?? NSFont.menuBarFont(ofSize: 0)
            button.attributedTitle = NSAttributedString(
                string: text,
                attributes: [.foregroundColor: color, .font: font]
            )
        } else {
            button.title = text
        }
        button.toolTip = count > 0 ? String(localized: "\(count) unread") : "Engram"
        if tone != iconTone {
            iconTone = tone
            button.image = Self.makeIcon(for: tone)
            button.appearsDisabled = tone == .empty
        }
    }

    private static func makeIcon(for tone: StatusIconTone) -> NSImage? {
        guard let base = NSImage(systemSymbolName: "book.closed", accessibilityDescription: "Engram") else {
            return nil
        }
        guard let color = tone.color else {
            base.isTemplate = true
            return base
        }
        let config = NSImage.SymbolConfiguration(paletteColors: [color])
        let colored = base.withSymbolConfiguration(config) ?? base
        colored.isTemplate = false
        return colored
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        unreadCountItem.state = showsUnreadInMenuBar ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem?.menu = statusMenu
            sender.performClick(nil)
            statusItem?.menu = nil
        } else {
            openMainWindow()
        }
    }

    @objc private func openAction() {
        openMainWindow()
    }

    @objc private func refreshAction() {
        store.refreshFeeds()
    }

    @objc private func toggleUnreadCount() {
        showsUnreadInMenuBar.toggle()
        showUnread(unreadCount)
    }

    @objc private func toggleOpenAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

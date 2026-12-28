import AppKit
import SwiftUI

final class EngramAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: EngramStore?
    private var menuBar: MenuBarController?
    private weak var mainWindow: NSWindow?
    private var closeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            ContentBlocker.shared.prepare()
            setUpMenuBarIfReady()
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
            store?.saveNow()
        }
    }

    @MainActor
    func attach(window: NSWindow?, store: EngramStore) {
        self.store = store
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
        if let window = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onWindow(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            onWindow(window)
        }
    }
}

@main
struct EngramApp: App {
    @NSApplicationDelegateAdaptor(EngramAppDelegate.self) private var appDelegate
    @StateObject private var store = EngramStore()

    var body: some Scene {
        WindowGroup("Engram") {
            ContentView(store: store)
                .frame(minWidth: 960, minHeight: 620)
                .background(WindowAccessor { window in
                    appDelegate.attach(window: window, store: store)
                })
                .onAppear {
                    appDelegate.attach(window: nil, store: store)
                }
        }
        .defaultSize(width: 1280, height: 820)
    }
}

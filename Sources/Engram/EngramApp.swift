import AppKit
import SwiftUI

final class EngramAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: EngramStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            ContentBlocker.shared.prepare()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            store?.saveNow()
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
                .onAppear {
                    appDelegate.store = store
                }
        }
        .defaultSize(width: 1280, height: 820)
    }
}

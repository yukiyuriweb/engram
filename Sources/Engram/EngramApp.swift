import SwiftUI

@main
struct EngramApp: App {
    @StateObject private var store = EngramStore()

    var body: some Scene {
        WindowGroup("Engram") {
            ContentView(store: store)
                .frame(minWidth: 920, minHeight: 600)
        }
        .defaultSize(width: 1180, height: 760)
    }
}

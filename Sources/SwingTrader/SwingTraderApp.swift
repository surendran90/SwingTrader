import SwiftUI
import AppKit

@main
struct SwingTraderApp: App {
    @State private var store = AppStore()

    init() {
        // Running from `swift run` has no bundle; make it a regular foreground app.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("SwingTrader") {
            ContentView()
                .environment(store)
                .frame(minWidth: 1100, minHeight: 620)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh Prices") { Task { await store.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            AccountSettingsView()
                .environment(store)
                .frame(width: 420)
                .padding()
        }
    }
}

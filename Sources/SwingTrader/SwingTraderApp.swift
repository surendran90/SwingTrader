import SwiftUI
import AppKit

/// Single-window app: closing the window quits, so clicking the Dock icon always opens a fresh window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct SwingTraderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppStore()

    init() {
        // Running from `swift run` has no bundle; make it a regular foreground app.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("SwingTrader", id: "main") {
            ContentView()
                .environment(store)
                .frame(minWidth: 1100, minHeight: 620)
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
        }
        // Always open the main window at launch; never restore a "no window" state.
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh Prices") { Task { await store.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            AccountSettingsView()
                .environment(store)
                .frame(width: 520, height: 640)
        }
    }
}

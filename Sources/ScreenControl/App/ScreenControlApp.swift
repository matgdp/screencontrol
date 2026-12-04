import SwiftUI
import AppKit

@main
struct ScreenControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore.shared
    var body: some Scene {
        WindowGroup("ScreenControl", id: "main") {
            ContentView(store: store)
                .onOpenURL { store.handleURL($0) }
        }
        .defaultSize(width: 1040, height: 720)
        .commands {
            CommandGroup(after: .undoRedo) {
                Button("Undo Window Arrangement") { store.undoWindows() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(store.previousWindows == nil || store.isRunning)
            }
        }
        MenuBarExtra("ScreenControl", systemImage: "display.2") { MenuBarContent(store: store) }
        Settings { SettingsView(store: store) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { AppStore.shared.revertDisplays() }
        return .terminateNow
    }
}

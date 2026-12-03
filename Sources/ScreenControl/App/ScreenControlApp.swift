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
        MenuBarExtra("ScreenControl", systemImage: "display.2") { MenuContent(store: store) }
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

private struct MenuContent: View {
    @ObservedObject var store: AppStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Open ScreenControl") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
        Divider()
        if store.configuration.actions.isEmpty { Text("No saved actions") }
        ForEach(store.configuration.actions) { action in
            Button(String(action.name.prefix(30))) { store.run(action.id) }.disabled(store.isRunning || store.trialSeconds > 0)
        }
        if store.trialSeconds > 0 {
            Divider()
            Button("Keep Display Arrangement") { store.keepDisplays() }
            Button("Revert Displays (\(store.trialSeconds)s)") { store.revertDisplays() }
        }
        Divider()
        SettingsLink()
        Button("Quit ScreenControl") { NSApp.terminate(nil) }
    }
}

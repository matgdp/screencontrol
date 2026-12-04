import AppKit
import SwiftUI

struct MenuBarContent: View {
    @ObservedObject var store: AppStore
    @Environment(\.openWindow) private var openWindow
    private var busy: Bool { store.isRunning || store.trialSeconds > 0 }

    var body: some View {
        Button("Open ScreenControl") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
        Divider()
        Menu("Apply Display Setup") {
            if store.configuration.displayLayouts.isEmpty { Text("No saved display setups") }
            ForEach(store.configuration.displayLayouts) { layout in
                Button(String(layout.name.prefix(30))) { store.applyDisplaySetup(layout.id) }
            }
        }.disabled(busy)
        Menu("Open Workspace") {
            if store.configuration.workspaces.isEmpty { Text("No saved workspaces") }
            ForEach(store.configuration.workspaces) { workspace in
                Button(String(workspace.name.prefix(30))) { store.launchWorkspace(workspace.id) }
            }
        }.disabled(busy)
        Menu("Arrange Existing Windows") {
            if store.configuration.workspaces.isEmpty { Text("No saved workspaces") }
            ForEach(store.configuration.workspaces) { workspace in
                Button(String(workspace.name.prefix(30))) { store.launchWorkspace(workspace.id, openMissing: false) }
            }
        }.disabled(busy)
        Menu("Saved Actions") {
            if store.configuration.actions.isEmpty { Text("No saved actions") }
            ForEach(store.configuration.actions) { action in
                Button(String(action.name.prefix(30))) { store.run(action.id) }
            }
        }.disabled(busy)
        if store.trialSeconds > 0 {
            Divider()
            Button("Keep Display Arrangement") { store.keepDisplays() }
            Button("Revert Displays (\(store.trialSeconds)s)") { store.revertDisplays() }
        }
        Divider()
        Button("Undo Window Arrangement") { store.undoWindows() }
            .disabled(store.previousWindows == nil || busy)
        SettingsLink()
        Button("Quit ScreenControl") { NSApp.terminate(nil) }
    }
}

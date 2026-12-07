import AppKit
import SwiftUI

struct MenuBarContent: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var awake = KeepAwakeService.shared
    @AppStorage("keepAwake.display") private var keepDisplayAwake = true
    @AppStorage("keepAwake.duration") private var keepAwakeDuration = 0
    private var busy: Bool { store.isRunning || store.trialSeconds > 0 }

    var body: some View {
        Button("Open ScreenControl") { AppDelegate.current?.showMainWindow() }
        Divider()
        Menu(awake.isActive ? "Keep Awake — On" : "Keep Awake — Off") {
            Text(awake.status)
            if let error = awake.lastError { Text(error) }
            Toggle("Prevent Display Sleep / Saver", isOn: $keepDisplayAwake)
            Picker("Duration", selection: $keepAwakeDuration) {
                ForEach(KeepAwakeOptions.durations, id: \.self) { minutes in
                    Text(minutes == 0 ? "Until stopped" : "\(minutes) minutes").tag(minutes)
                }
            }
            Button(awake.isActive ? "Apply Options / Restart Timer" : "Start Keep Awake") {
                store.setKeepAwake(.enable, options: KeepAwakeOptions(keepDisplayAwake: keepDisplayAwake, durationMinutes: keepAwakeDuration))
            }
            if awake.isActive { Button("Stop Keep Awake") { store.setKeepAwake(.disable) } }
        }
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
        Menu("Sidecar") {
            let actions = store.configuration.actions.filter { $0.kind.isSidecar }
            if actions.isEmpty { Text("Create a Sidecar action first") }
            ForEach(actions) { action in
                Button(String(action.name.prefix(30))) { store.run(action.id) }
            }
            Divider()
            Button("Copy Last Diagnostics") { SidecarService.copyDiagnostics() }
        }.disabled(busy)
        Menu("Saved Actions") {
            if store.configuration.actions.isEmpty { Text("No saved actions") }
            ForEach(store.configuration.actions) { action in
                Button(String(action.name.prefix(30))) { store.run(action.id) }.disabled(busy && !action.kind.isKeepAwake)
            }
        }
        if store.trialSeconds > 0 {
            Divider()
            Button("Keep Display Arrangement") { store.keepDisplays() }
            Button("Revert Displays (\(store.trialSeconds)s)") { store.revertDisplays() }
        }
        Divider()
        Text(String((store.error ?? store.status).prefix(80)))
        Button("Undo Window Arrangement") { store.undoWindows() }
            .disabled(store.previousWindows == nil || busy)
        SettingsLink()
        Toggle("Show in Dock", isOn: $store.showInDock)
        Button("Quit ScreenControl") { NSApp.terminate(nil) }
    }
}

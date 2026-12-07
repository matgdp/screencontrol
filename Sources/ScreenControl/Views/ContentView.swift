import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case displays = "Displays", workspaces = "Workspaces", actions = "Actions"
    var id: String { rawValue }
    var icon: String { switch self { case .displays: return "display.2"; case .workspaces: return "macwindow.on.rectangle"; case .actions: return "command" } }
}

struct ContentView: View {
    @ObservedObject var store: AppStore
    @State private var selection: AppSection? = .displays
    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $selection) { section in Label(section.rawValue, systemImage: section.icon).tag(section) }
                .listStyle(.sidebar)
                .navigationTitle("ScreenControl")
                .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            VStack(spacing: 0) {
                if store.trialSeconds > 0 {
                    HStack {
                        Label("Keep this arrangement? \(store.trialSeconds)s", systemImage: "timer")
                        Spacer()
                        Button("Revert") { store.revertDisplays() }
                        Button("Keep") { store.keepDisplays() }.buttonStyle(.borderedProminent)
                    }.padding().background(.orange.opacity(0.13))
                }
                Group {
                    switch selection ?? .displays {
                    case .displays: DisplaysView(store: store)
                    case .workspaces: WorkspacesView(store: store)
                    case .actions: ActionsView(store: store)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                HStack {
                    if store.isRunning { ProgressView().controlSize(.small) }
                    Text(store.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Text("\(store.connected.count) display(s)").font(.caption).foregroundStyle(.secondary)
                }.padding(10)
            }
        }
        .frame(minWidth: 850, minHeight: 600)
        .alert("ScreenControl", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}

struct SettingsView: View {
    @ObservedObject var store: AppStore
    var body: some View {
        Form {
            Section("Appearance") {
                Toggle("Show in Dock", isOn: $store.showInDock)
                Text("When off, ScreenControl stays in the menu bar. Use its menu-bar icon to open the editor or quit. Closing the editor keeps shortcuts running.").foregroundStyle(.secondary)
            }
            Section("Keep Awake") { KeepAwakeSettingsControls(store: store) }
            Section("Window control") {
                AccessibilityAccessView(store: store)
                Text("ScreenControl uses Accessibility to read window titles and move, resize, minimize, or close the windows you select. Layouts stay on this Mac.").foregroundStyle(.secondary)
            }
            Section("Stream Deck & Apple Shortcuts") {
                Text("Create actions in ScreenControl, then select them in the companion Stream Deck plugin. For Apple Shortcuts, copy an action link and use the Open URLs action.")
                Text("Display changes require Keep within 15 seconds. Use a Sidecar action to connect or disconnect your iPad before an optional display setup. ScreenControl does not change display resolution, orientation, mirroring, or Spaces.").foregroundStyle(.secondary)
            }
            Section("Sidecar troubleshooting") {
                Button("Copy Last Sidecar Diagnostics") { SidecarService.copyDiagnostics() }
                Text("The last attempt records its step and any error locally. No screenshots or recordings are captured.").foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).frame(width: 650, height: 560)
    }
}

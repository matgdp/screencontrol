import SwiftUI
import AppKit

struct ActionsView: View {
    @ObservedObject var store: AppStore
    @State private var creating = false
    @State private var editing: SavedAction?
    @State private var deleting: SavedAction?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Actions & shortcuts").font(.largeTitle.bold())
                        Text("One action, one job. Assign each to its own key or Stream Deck button.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("New Action", systemImage: "plus") { creating = true }.buttonStyle(.borderedProminent)
                }
                if store.configuration.actions.isEmpty {
                    ContentUnavailableView("Make it a button press", systemImage: "command", description: Text("Create a display, workspace, Sidecar, or Keep Awake action."))
                }
                ForEach(store.configuration.actions) { action in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label(action.name, systemImage: action.kind.icon).font(.headline)
                                Spacer()
                                if let hotKey = action.hotKey { Text(hotKey.label).font(.system(.callout, design: .monospaced)).padding(5).background(.quaternary, in: RoundedRectangle(cornerRadius: 5)) }
                                Button("Run") { store.run(action.id) }.disabled(!action.kind.isKeepAwake && (store.isRunning || store.trialSeconds > 0))
                                Button("Edit") { editing = action }
                                Button(role: .destructive) { deleting = action } label: { Image(systemName: "trash") }.help("Delete action")
                            }
                            Text("\(action.kind.label) · \(action.kind == .disableKeepAwake ? "Stop current session" : action.keepAwake?.description ?? action.sidecar?.deviceName ?? action.repeatBehavior.label)").font(.callout).foregroundStyle(.secondary)
                            HStack {
                                Button("Copy Action Link", systemImage: "link") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(action.url.absoluteString, forType: .string)
                                    store.status = "Copied action link"
                                }
                                Text("Use with Apple Shortcuts → Open URLs").font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(10)
                    }
                }
                GroupBox("Stream Deck") {
                    Text("Install the companion ScreenControl plugin, drag a Display Setup, Workspace, Sidecar, or Keep Awake action onto a key, and choose one of your saved actions. Each button uses the behavior you configured here.")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
            }.padding(24)
        }
        .sheet(isPresented: $creating) { ActionEditor(store: store, original: nil) }
        .sheet(item: $editing) { action in ActionEditor(store: store, original: action) }
        .confirmationDialog("Delete \(deleting?.name ?? "action")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Action", role: .destructive) { if let deleting { store.removeAction(deleting.id) }; deleting = nil }
        }
    }
}

private struct ActionEditor: View {
    @ObservedObject var store: AppStore
    let original: SavedAction?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: ActionKind = .displays
    @State private var targetID: UUID?
    @State private var behavior: RepeatBehavior = .reapply
    @State private var fallback = true
    @State private var binding: KeyBinding?
    @State private var acknowledgeQuit = false
    @State private var deviceName = ""
    @State private var sidecarLayoutID: UUID?
    @State private var devices: [String] = []
    @State private var discovering = false
    @State private var discoveryError: String?
    @State private var discoveryTask: Task<Void, Never>?
    @State private var keepAwakeOptions = KeepAwakeOptions()
    init(store: AppStore, original: SavedAction?) {
        self.store = store; self.original = original
        _name = State(initialValue: original?.name ?? "")
        _kind = State(initialValue: original?.kind ?? .displays)
        _targetID = State(initialValue: original?.targetID)
        _behavior = State(initialValue: original?.repeatBehavior ?? .reapply)
        _fallback = State(initialValue: original?.fallbackToMain ?? true)
        _binding = State(initialValue: original?.hotKey)
        _acknowledgeQuit = State(initialValue: original?.repeatBehavior == .toggleQuit)
        _deviceName = State(initialValue: original?.sidecar?.deviceName ?? "")
        _sidecarLayoutID = State(initialValue: original?.sidecar?.layoutID)
        _keepAwakeOptions = State(initialValue: original?.keepAwake ?? .init())
    }
    private var targets: [(UUID, String)] {
        kind == .displays ? store.configuration.displayLayouts.map { ($0.id, $0.name) } : store.configuration.workspaces.map { ($0.id, $0.name) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(original == nil ? "New action" : "Edit action").font(.title2.bold())
            Form {
                TextField("Name", text: $name)
                Picker("Action", selection: $kind) { ForEach(ActionKind.allCases) { Text($0.label).tag($0) } }
                if kind.isKeepAwake {
                    if kind != .disableKeepAwake { KeepAwakeOptionsEditor(options: $keepAwakeOptions) }
                    Text(kind == .toggleKeepAwake ? "Each press switches Keep Awake on or off." : kind == .disableKeepAwake ? "Stops ScreenControl's current Keep Awake session." : "Each press starts or restarts the session and its timer.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if kind.isSidecar {
                    TextField("iPad name", text: $deviceName)
                    HStack {
                        Button(discovering ? "Finding iPads…" : "Find iPads") {
                            guard !store.isRunning, store.trialSeconds == 0 else {
                                discoveryError = "Finish the current action or display trial first."; return
                            }
                            discovering = true; discoveryError = nil
                            store.isRunning = true
                            discoveryTask = Task { @MainActor in
                                defer { discovering = false; store.isRunning = false }
                                do {
                                    devices = try await SidecarService.discover()
                                    if devices.count == 1 { deviceName = devices[0] }
                                    if devices.isEmpty { discoveryError = "No iPad was found. Wake it and try again, or enter its exact name from Displays." }
                                } catch { discoveryError = error.localizedDescription }
                            }
                        }.disabled(discovering || store.isRunning || store.trialSeconds > 0)
                        if !devices.isEmpty {
                            Menu("Choose iPad") { ForEach(devices, id: \.self) { device in Button(device) { deviceName = device } } }
                        }
                    }
                    if let discoveryError { Text(discoveryError).font(.caption).foregroundStyle(.orange) }
                    Picker("Then apply display setup", selection: $sidecarLayoutID) {
                        Text("None").tag(Optional<UUID>.none)
                        ForEach(store.configuration.displayLayouts) { layout in Text(layout.name).tag(Optional(layout.id)) }
                    }
                    Text("Uses the named controls in System Settings → Displays. That window opens briefly. Keep the iPad awake. A linked display setup starts a 15-second Keep/Revert trial after Sidecar is confirmed. Revert restores positions only; it does not reconnect or disconnect Sidecar.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker(kind == .displays ? "Display setup" : "Workspace", selection: $targetID) {
                        Text("Choose…").tag(Optional<UUID>.none)
                        ForEach(targets, id: \.0) { item in Text(item.1).tag(Optional(item.0)) }
                    }
                }
                if kind.isWorkspace {
                    Picker("Repeat press", selection: $behavior) { ForEach(RepeatBehavior.allCases) { Text($0.label).tag($0) } }
                    Toggle("Move windows to primary display if their screen is missing", isOn: $fallback)
                    if behavior == .toggleClose {
                        Text("Closes only matched workspace windows. Unsaved-document prompts remain. Opening again launches apps; individual tabs and documents may need reopening.").font(.caption).foregroundStyle(.secondary)
                    }
                    if behavior == .toggleQuit {
                        Toggle("I understand this can close unrelated windows in these apps", isOn: $acknowledgeQuit)
                        Text("Uses normal Quit and respects save prompts. ScreenControl never force-quits.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Keyboard shortcut") {
                    HStack {
                        ShortcutRecorder(binding: $binding).frame(width: 180, height: 30)
                        Button("Clear") { binding = nil }.disabled(binding == nil)
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Action") {
                    let id = original?.id ?? UUID()
                    guard kind.isSidecar || kind.isKeepAwake || targetID != nil else { return }
                    let action = SavedAction(id: id, name: name, kind: kind, targetID: targetID ?? id,
                                             repeatBehavior: kind.isWorkspace ? behavior : .reapply, fallbackToMain: fallback, hotKey: binding,
                                             sidecar: kind.isSidecar ? SidecarOptions(deviceName: deviceName.trimmingCharacters(in: .whitespacesAndNewlines), displayID: original?.sidecar?.deviceName == deviceName ? original?.sidecar?.displayID : nil, layoutID: sidecarLayoutID) : nil,
                                             keepAwake: kind.isKeepAwake ? keepAwakeOptions : nil)
                    if store.saveAction(action) { dismiss() }
                }.buttonStyle(.borderedProminent)
                    .disabled(discovering || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (kind.isKeepAwake ? !keepAwakeOptions.isValid : kind.isSidecar ? deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : targetID == nil) || (behavior == .toggleQuit && kind.isWorkspace && !acknowledgeQuit))
            }
        }.padding(24).frame(width: 650, height: kind.isSidecar ? 620 : 500)
        .onAppear { store.suspendHotKeys() }
        .onDisappear { discoveryTask?.cancel(); store.restoreHotKeys() }
        .onChange(of: kind) { _, _ in discoveryTask?.cancel(); targetID = nil; behavior = .reapply; acknowledgeQuit = false }
    }
}

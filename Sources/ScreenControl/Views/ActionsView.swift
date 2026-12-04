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
                    ContentUnavailableView("Make it a button press", systemImage: "command", description: Text("Save a display setup or workspace first, then create an action for it."))
                }
                ForEach(store.configuration.actions) { action in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label(action.name, systemImage: action.kind.icon).font(.headline)
                                Spacer()
                                if let hotKey = action.hotKey { Text(hotKey.label).font(.system(.callout, design: .monospaced)).padding(5).background(.quaternary, in: RoundedRectangle(cornerRadius: 5)) }
                                Button("Run") { store.run(action.id) }.disabled(store.isRunning || store.trialSeconds > 0)
                                Button("Edit") { editing = action }
                                Button(role: .destructive) { deleting = action } label: { Image(systemName: "trash") }.help("Delete action")
                            }
                            Text("\(action.kind.label) · \(action.repeatBehavior.label)").font(.callout).foregroundStyle(.secondary)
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
                    Text("Install the companion ScreenControl plugin, drag a Display Setup or Workspace action onto a key, and choose one of your saved actions. Each button uses the behavior you configured here.")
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
    init(store: AppStore, original: SavedAction?) {
        self.store = store; self.original = original
        _name = State(initialValue: original?.name ?? "")
        _kind = State(initialValue: original?.kind ?? .displays)
        _targetID = State(initialValue: original?.targetID)
        _behavior = State(initialValue: original?.repeatBehavior ?? .reapply)
        _fallback = State(initialValue: original?.fallbackToMain ?? true)
        _binding = State(initialValue: original?.hotKey)
        _acknowledgeQuit = State(initialValue: original?.repeatBehavior == .toggleQuit)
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
                Picker(kind == .displays ? "Display setup" : "Workspace", selection: $targetID) {
                    Text("Choose…").tag(Optional<UUID>.none)
                    ForEach(targets, id: \.0) { item in Text(item.1).tag(Optional(item.0)) }
                }
                if kind != .displays {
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
                    guard let targetID else { return }
                    let action = SavedAction(id: original?.id ?? UUID(), name: name, kind: kind, targetID: targetID,
                                             repeatBehavior: kind == .displays ? .reapply : behavior, fallbackToMain: fallback, hotKey: binding)
                    if store.saveAction(action) { dismiss() }
                }.buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || targetID == nil || (behavior == .toggleQuit && kind != .displays && !acknowledgeQuit))
            }
        }.padding(24).frame(width: 650, height: 500)
        .onAppear { store.suspendHotKeys() }
        .onDisappear { store.restoreHotKeys() }
        .onChange(of: kind) { _, _ in targetID = nil; behavior = .reapply; acknowledgeQuit = false }
    }
}

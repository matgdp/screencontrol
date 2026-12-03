import SwiftUI

struct WorkspacesView: View {
    @ObservedObject var store: AppStore
    @State private var capturing = false
    @State private var editing: Workspace?
    @State private var deleting: Workspace?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Workspaces").font(.largeTitle.bold())
                        Text("Arrange your windows once, then save the ones you want to restore.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Capture Windows", systemImage: "plus") { capturing = true }.buttonStyle(.borderedProminent)
                }
                if !store.accessibilityGranted {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Accessibility access needed", systemImage: "hand.raised.fill").font(.headline)
                            Text("Allow ScreenControl to read and arrange windows, then capture your workspace.")
                            HStack {
                                Button("Allow Access…") { WindowService.requestAccess() }
                                Button("Check Again") { store.refresh() }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }
                }
                if store.configuration.workspaces.isEmpty {
                    ContentUnavailableView("Your windows, in place", systemImage: "macwindow.on.rectangle", description: Text("Capture a workspace for work, design, or any other task. You choose which windows belong to it."))
                }
                ForEach(store.configuration.workspaces) { workspace in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(workspace.name).font(.title3.bold())
                                Spacer()
                                Button("Edit") { editing = workspace }
                                Button("Arrange") { store.runTemporaryWorkspace(workspace) }.disabled(store.isRunning || store.trialSeconds > 0)
                                Button(role: .destructive) { deleting = workspace } label: { Image(systemName: "trash") }.help("Delete workspace")
                            }
                            ForEach(workspace.windows) { window in
                                HStack {
                                    Image(systemName: "macwindow").foregroundStyle(.secondary)
                                    Text(window.appName).fontWeight(.medium)
                                    Text(window.title.isEmpty ? "Untitled window" : window.title).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                }.font(.callout)
                            }
                        }.padding(10)
                    }
                }
                Text("This version restores ordinary windows on the current desktop. Full-screen windows and Spaces are excluded. Opening a workspace launches its apps; recreating individual browser tabs or documents is not included yet.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(24)
        }
        .sheet(isPresented: $capturing) { WorkspaceEditor(store: store, original: nil) }
        .sheet(item: $editing) { workspace in WorkspaceEditor(store: store, original: workspace) }
        .confirmationDialog("Delete \(deleting?.name ?? "workspace") and its actions?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Workspace", role: .destructive) { if let deleting { store.removeWorkspace(deleting.id) }; deleting = nil }
        }
    }
}

private struct WorkspaceEditor: View {
    @ObservedObject var store: AppStore
    let original: Workspace?
    @Environment(\.dismiss) private var dismiss
    @State private var name = "My workspace"
    @State private var windows: [WindowPlacement] = []
    @State private var selected = Set<UUID>()
    @State private var message: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(original == nil ? "Capture workspace" : "Edit workspace").font(.title2.bold())
                Spacer()
                Button("Recapture Open Windows") { capture() }
            }
            TextField("Workspace name", text: $name).textFieldStyle(.roundedBorder)
            Text("Select the windows to include. Recapture replaces this list with their current positions.").foregroundStyle(.secondary)
            List(windows) { window in
                Toggle(isOn: Binding(get: { selected.contains(window.id) }, set: { if $0 { selected.insert(window.id) } else { selected.remove(window.id) } })) {
                    VStack(alignment: .leading) {
                        Text(window.appName).font(.headline)
                        Text(window.title.isEmpty ? "Untitled window" : window.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }.frame(minHeight: 240)
            if let message { Text(message).foregroundStyle(.red) }
            HStack {
                Text("\(selected.count) window(s) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Workspace") {
                    if store.saveWorkspace(name: name, windows: windows.filter { selected.contains($0.id) }, replacing: original?.id) { dismiss() }
                }.buttonStyle(.borderedProminent).disabled(selected.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 650, height: 510)
        .onAppear {
            if let original { name = original.name; windows = original.windows; selected = Set(windows.map(\.id)) }
            else { capture() }
        }
    }
    private func capture() {
        do { windows = try WindowService.capture(); selected = Set(windows.map(\.id)); message = windows.isEmpty ? "No ordinary app windows found. Open some windows and capture again." : nil }
        catch { message = error.localizedDescription }
    }
}

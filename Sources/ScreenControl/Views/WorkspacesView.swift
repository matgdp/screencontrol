import SwiftUI

struct WorkspacesView: View {
    @ObservedObject var store: AppStore
    @State private var capturing = false
    @State private var chromeOnly = false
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
                    Menu {
                        Button("All App Windows + Chrome Tabs") { chromeOnly = false; capturing = true }
                        Button("Chrome Windows & Tabs Only") { chromeOnly = true; capturing = true }
                    } label: { Label("Capture Workspace", systemImage: "plus") }.menuStyle(.borderlessButton).fixedSize()
                }
                if !store.accessibilityGranted {
                    GroupBox {
                        AccessibilityAccessView(store: store).frame(maxWidth: .infinity, alignment: .leading).padding(10)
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
                                VStack(alignment: .leading, spacing: 5) {
                                  HStack {
                                    Image(systemName: "macwindow").foregroundStyle(.secondary)
                                    Text(window.appName).fontWeight(.medium)
                                    Text(window.title.isEmpty ? "Untitled window" : window.title).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                  }.font(.callout)
                                  if let chrome = window.chrome {
                                    DisclosureGroup("\(chrome.selectedTabs.count) saved tabs · \(chrome.profileName ?? "Profile not selected")") {
                                        ForEach(chrome.selectedTabs) { tab in
                                            Text(tab.title.isEmpty ? tab.url : tab.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }.padding(.leading, 22)
                                  } else if window.bundleID == ChromeService.bundleID {
                                    Text("Recapture this workspace to include all Chrome tabs and its profile.").font(.caption).foregroundStyle(.secondary)
                                  }
                                }
                            }
                        }.padding(10)
                    }
                }
                Text("Chrome capture saves all tabs in each normal browser window, in order, including the active tab. Open Workspace restores missing tabs; Arrange only positions existing windows. Incognito windows and other apps' document reopening are excluded.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(24)
        }
        .onAppear { store.refreshAccessibility() }
        .sheet(isPresented: $capturing) { WorkspaceEditor(store: store, original: nil, chromeOnly: chromeOnly) }
        .sheet(item: $editing) { workspace in WorkspaceEditor(store: store, original: workspace, chromeOnly: false) }
        .confirmationDialog("Delete \(deleting?.name ?? "workspace") and its actions?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Workspace", role: .destructive) { if let deleting { store.removeWorkspace(deleting.id) }; deleting = nil }
        }
    }
}

private struct WorkspaceEditor: View {
    @ObservedObject var store: AppStore
    let original: Workspace?
    let chromeOnly: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name = "My workspace"
    @State private var windows: [WindowPlacement] = []
    @State private var selected = Set<UUID>()
    @State private var message: String?
    @State private var includeChromeTabs = true
    @State private var profiles: [ChromeProfile] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(original == nil ? "Capture workspace" : "Edit workspace").font(.title2.bold())
                Spacer()
                Button("Recapture") { capture() }
            }
            TextField("Workspace name", text: $name).textFieldStyle(.roundedBorder)
            Text("Select the windows to include. Recapture replaces this list with their current positions.").foregroundStyle(.secondary)
            if !chromeOnly {
                Toggle("Capture all Chrome tabs (requires Automation access)", isOn: $includeChromeTabs)
                    .onChange(of: includeChromeTabs) { _, _ in capture() }
            }
            List {
              ForEach($windows) { $window in
                VStack(alignment: .leading, spacing: 8) {
                  Toggle(isOn: Binding(get: { selected.contains(window.id) }, set: { if $0 { selected.insert(window.id) } else { selected.remove(window.id) } })) {
                    VStack(alignment: .leading) {
                        Text(window.appName).font(.headline)
                        Text(window.title.isEmpty ? "Untitled window" : window.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                  }
                  if selected.contains(window.id), window.chrome != nil { ChromeWindowEditor(window: $window, profiles: profiles) }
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
                }.buttonStyle(.borderedProminent).disabled(selected.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || windows.contains { selected.contains($0.id) && $0.chrome?.selectedTabs.isEmpty == true })
            }
        }.padding(24).frame(width: 780, height: 650)
        .onAppear {
            profiles = ChromeService.profiles()
            if let original { name = original.name; windows = original.windows; selected = Set(windows.map(\.id)) }
            else { capture() }
        }
    }
    private func capture() {
        do {
            windows = chromeOnly ? try ChromeService.capture() : try WindowService.capture(includeChromeTabs: includeChromeTabs)
            profiles = ChromeService.profiles()
            selected = Set(windows.map(\.id))
            message = windows.isEmpty ? "No windows found. Open Chrome or other app windows and capture again." : nil
        }
        catch { message = error.localizedDescription }
    }
}

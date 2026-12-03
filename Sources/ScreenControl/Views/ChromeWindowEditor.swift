import SwiftUI

struct ChromeWindowEditor: View {
    @Binding var window: WindowPlacement
    let profiles: [ChromeProfile]
    @State private var expanded = true
    var body: some View {
        if let chrome = window.chrome {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Reopen with profile", selection: Binding(get: { window.chrome?.profileDirectory }, set: { directory in
                    window.chrome?.profileDirectory = directory
                    window.chrome?.profileName = profiles.first(where: { $0.id == directory })?.name
                })) {
                    Text("Choose profile…").tag(Optional<String>.none)
                    ForEach(profiles) { profile in Text("\(profile.name) (\(profile.id))").tag(Optional(profile.id)) }
                }.pickerStyle(.menu)
                if chrome.profileDirectory == nil {
                    Text("Choose the matching profile to reopen this window after it closes. Its current tabs can still be captured and arranged.")
                        .font(.caption).foregroundStyle(.orange)
                }
                DisclosureGroup("\(chrome.selectedTabs.count) of \(chrome.tabs.count) tabs selected", isExpanded: $expanded) {
                    ForEach(chrome.tabs) { tab in
                        Toggle(isOn: Binding(get: { window.chrome?.tabs.first(where: { $0.id == tab.id })?.included ?? false }, set: { included in
                            if let index = window.chrome?.tabs.firstIndex(where: { $0.id == tab.id }) { window.chrome?.tabs[index].included = included }
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(tab.title.isEmpty ? "Untitled tab" : tab.title).lineLimit(1)
                                    if chrome.tabs.indices.contains(chrome.activeTabIndex), tab.id == chrome.tabs[chrome.activeTabIndex].id { Text("Active").font(.caption2).foregroundStyle(.secondary) }
                                }
                                Text(tab.url).font(.caption).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
                                if !tab.canRestore { Text("This temporary or unsupported URL cannot be reopened.").font(.caption).foregroundStyle(.orange) }
                            }
                        }.toggleStyle(.checkbox)
                    }
                }
            }.padding(.leading, 20)
        }
    }
}

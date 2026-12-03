import SwiftUI
import AppKit

struct AccessibilityAccessView: View {
    @ObservedObject var store: AppStore
    @State private var recovery = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(store.accessibilityGranted ? "Accessibility access granted" : "Accessibility access needed",
                  systemImage: store.accessibilityGranted ? "checkmark.circle" : "hand.raised.fill").font(.headline)
            Text("macOS must authorize this running copy of ScreenControl to read and arrange other apps' windows.")
            HStack {
                Button("Open Accessibility Settings…") { AccessibilityService.requestAccess() }
                Button("Check Again") { store.refreshAccessibility() }
                Button("Already Enabled?") { recovery = true }
            }
            if AccessibilityService.isTranslocated {
                Text("This copy is running from App Translocation. Move it to Applications, then quit and reopen it before granting access.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .sheet(isPresented: $recovery) { AccessibilityRecoveryView(store: store) }
    }
}

private struct AccessibilityRecoveryView: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Reconnect Accessibility access", systemImage: "hand.raised").font(.title2.bold())
            Text("A checked switch can refer to an older build or another copy. macOS still reports that this process is \(store.accessibilityGranted ? "authorized" : "not authorized").")
            GroupBox("Currently running app") {
                Text(AccessibilityService.appPath).font(.callout).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("1. Keep the copy you want to use in Applications. Quit any other copies.")
                Text("2. In Accessibility settings, select the old ScreenControl entry and remove it with the minus button.")
                Text("3. Add the exact app shown above using the plus button, then enable its switch.")
                Text("4. Return here. The status checks automatically; if macOS asks for a restart, quit and reopen this same copy.")
            }
            Text("This build is ad-hoc signed. Installing a different build can require authorizing it again. Removing an Accessibility entry does not delete your saved layouts.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Show This App in Finder") { AccessibilityService.revealRunningApp() }
                Button("Open Settings") { AccessibilityService.openSettings() }
                Button(copied ? "Copied" : "Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AccessibilityService.diagnostics, forType: .string)
                    copied = true
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Label(store.accessibilityGranted ? "Access confirmed by macOS" : "Waiting for macOS authorization",
                  systemImage: store.accessibilityGranted ? "checkmark.circle.fill" : "clock")
                .foregroundStyle(store.accessibilityGranted ? .green : .secondary)
        }.padding(24).frame(width: 700)
    }
}

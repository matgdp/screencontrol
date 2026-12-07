import SwiftUI
import AppKit
import OSLog
import Carbon

@main
struct ScreenControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore.shared
    @StateObject private var awake = KeepAwakeService.shared
    var body: some Scene {
        MenuBarExtra("ScreenControl", systemImage: awake.isActive ? "cup.and.saucer.fill" : "display.2") { MenuBarContent(store: store) }
        .commands {
            CommandGroup(after: .undoRedo) {
                Button("Undo Window Arrangement") { store.undoWindows() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(store.previousWindows == nil || store.isRunning)
            }
        }
        Settings { SettingsView(store: store) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var current: AppDelegate?
    // Keep the main window independent of URL delivery. A WindowGroup with an
    // onOpenURL handler creates a window even for background Stream Deck links.
    private var mainWindow: NSWindowController?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ScreenControl", category: "Commands")

    override init() { super.init(); Self.current = self }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleActionURL(_:withReplyEvent:)),
                                                   forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(AppStore.shared.showInDock ? .regular : .accessory)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }
    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool { showMainWindow(); return true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow(); return false
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { handleCommand(url) }
    }
    @objc private func handleActionURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: text) else { return }
        handleCommand(url)
    }

    private func handleCommand(_ url: URL) {
        AppStore.shared.handleURL(url)
        logger.info("Handled command links; editor visible: \(self.mainWindow?.window?.isVisible == true)")
    }

    func showMainWindow() {
        logger.info("Opening editor from an explicit app-open request")
        if mainWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ContentView(store: .shared)))
            window.title = "ScreenControl"
            window.setContentSize(NSSize(width: 1040, height: 720))
            window.minSize = NSSize(width: 850, height: 600)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("ScreenControlMainWindow")
            mainWindow = NSWindowController(window: window)
        }
        mainWindow?.window?.deminiaturize(nil)
        mainWindow?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppStore.shared.revertDisplays()
        try? KeepAwakeService.shared.stop()
        return .terminateNow
    }
}

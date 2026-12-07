import AppKit
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()
    @Published var showInDock = UserDefaults.standard.bool(forKey: "showInDock") {
        didSet {
            UserDefaults.standard.set(showInDock, forKey: "showInDock")
            NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        }
    }
    @Published var configuration = Configuration()
    @Published var connected: [DisplayInfo] = []
    @Published var status = "Ready"
    @Published var error: String?
    @Published var isRunning = false
    @Published var trialSeconds = 0
    @Published var accessibilityGranted = false
    private(set) var previousWindows: Workspace?
    private var rollbackDisplays: [DisplayInfo]?
    private var trialTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var accessibilityTimer: Timer?
    private let hotKeys = HotKeyService()
    private var appliedActions = Set<UUID>()
    private var configurationReadable = true
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(AppIdentity.supportDirectoryName, isDirectory: true)
    }
    static var configurationURL: URL { directory.appendingPathComponent("configuration.json") }

    init() {
        do {
            if FileManager.default.fileExists(atPath: Self.configurationURL.path) {
                configuration = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: Self.configurationURL))
                guard (1...4).contains(configuration.version) else { throw ScreenControlError.message("This configuration was saved by a newer version of ScreenControl.") }
            }
        } catch { configurationReadable = false; self.error = "Could not read saved setups: \(error.localizedDescription). The original file has been left in place. Recover or move configuration.json before restarting ScreenControl." }
        refresh()
        hotKeys.onRun = { [weak self] id in self?.run(id) }
        _ = hotKeys.register(configuration.actions)
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // Authorization can change while System Settings is frontmost or a sheet is open.
        // Poll only the trust boolean, never the display list or other apps' window contents.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshAccessibility() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        accessibilityTimer = timer
    }

    func refresh() { connected = DisplayService.connected(); refreshAccessibility() }

    func refreshAccessibility() {
        let trusted = AccessibilityService.isTrusted
        if accessibilityGranted != trusted { accessibilityGranted = trusted }
    }

    func suspendHotKeys() { _ = hotKeys.register([]) }
    func restoreHotKeys() { _ = hotKeys.register(configuration.actions) }

    @discardableResult func save() -> Bool {
        guard configurationReadable else { error = "Saving is disabled to protect the unreadable configuration.json. Recover or move that file, then restart ScreenControl."; return false }
        do {
            if configuration.workspaces.contains(where: { $0.windows.contains(where: { $0.chrome != nil }) }) { configuration.version = 2 }
            if configuration.actions.contains(where: { $0.kind.isSidecar }) { configuration.version = 3 }
            if configuration.actions.contains(where: { $0.kind.isKeepAwake }) { configuration.version = 4 }
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(configuration).write(to: Self.configurationURL, options: .atomic)
            let conflicts = hotKeys.register(configuration.actions)
            if !conflicts.isEmpty { error = conflicts.joined(separator: "\n") }
            return true
        } catch { self.error = "Could not save: \(error.localizedDescription)"; return false }
    }

    func saveDisplayLayout(name: String, displays: [DisplayInfo], replacing id: UUID? = nil) {
        do {
            try ArrangementGeometry.validate(displays)
            let layout = DisplayLayout(id: id ?? UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines), displays: displays)
            guard !layout.name.isEmpty else { return }
            if let index = configuration.displayLayouts.firstIndex(where: { $0.id == layout.id }) { configuration.displayLayouts[index] = layout }
            else { configuration.displayLayouts.append(layout) }
            if save() { status = "Saved \(layout.name)" }
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult func saveWorkspace(name: String, windows: [WindowPlacement], replacing id: UUID? = nil) -> Bool {
        let workspace = Workspace(id: id ?? UUID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines), windows: windows)
        guard !workspace.name.isEmpty, !windows.isEmpty else { return false }
        if let index = configuration.workspaces.firstIndex(where: { $0.id == workspace.id }) { configuration.workspaces[index] = workspace }
        else { configuration.workspaces.append(workspace) }
        if save() { status = "Saved \(workspace.name)"; return true }
        return false
    }

    func saveAction(_ action: SavedAction) -> Bool {
        guard !action.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { error = "Give the action a name."; return false }
        guard action.kind.isWorkspace || action.repeatBehavior == .reapply else { error = "Display and Sidecar actions support Reapply layout."; return false }
        if action.kind.isSidecar {
            guard let sidecar = action.sidecar, !sidecar.deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { error = "Choose an iPad for the Sidecar action."; return false }
        }
        if action.kind.isKeepAwake, let options = action.keepAwake, !options.isValid { error = "Choose a supported Keep Awake duration."; return false }
        if let key = action.hotKey, configuration.actions.contains(where: { $0.id != action.id && $0.hotKey?.keyCode == key.keyCode && $0.hotKey?.modifiers == key.modifiers }) {
            error = "That keyboard shortcut belongs to another action."; return false
        }
        appliedActions.remove(action.id)
        if let index = configuration.actions.firstIndex(where: { $0.id == action.id }) { configuration.actions[index] = action }
        else { configuration.actions.append(action) }
        return save()
    }

    func removeDisplay(_ id: UUID) { configuration.displayLayouts.removeAll { $0.id == id }; configuration.actions.removeAll { ($0.kind == .displays && $0.targetID == id) || $0.sidecar?.layoutID == id }; save() }
    func removeWorkspace(_ id: UUID) { configuration.workspaces.removeAll { $0.id == id }; configuration.actions.removeAll { $0.kind.isWorkspace && $0.targetID == id }; save() }
    func removeAction(_ id: UUID) { configuration.actions.removeAll { $0.id == id }; save() }

    func previewDisplays(_ displays: [DisplayInfo]) throws {
        guard trialSeconds == 0 else { throw ScreenControlError.message("Keep or revert the current display trial first.") }
        let backup = DisplayService.connected()
        try DisplayService.apply(displays)
        rollbackDisplays = backup; trialSeconds = 15
        status = "Display trial — keep or revert within 15 seconds"
        trialTask = Task { @MainActor [weak self] in
            for remaining in stride(from: 14, through: 0, by: -1) {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                self.trialSeconds = remaining
            }
            self?.revertDisplays()
        }
    }

    func keepDisplays() {
        trialTask?.cancel(); trialTask = nil; rollbackDisplays = nil; trialSeconds = 0
        status = "Display arrangement kept for this login session"; refresh()
    }

    func revertDisplays() {
        trialTask?.cancel(); trialTask = nil; trialSeconds = 0
        guard let backup = rollbackDisplays else { return }
        rollbackDisplays = nil
        do { try DisplayService.apply(backup); status = "Previous display arrangement restored" }
        catch { self.error = "Could not restore displays: \(error.localizedDescription). Open System Settings → Displays to arrange them." }
        refresh()
    }

    func undoWindows() {
        guard !isRunning, let backup = previousWindows else { return }
        do { status = try WindowService.arrange(backup, fallback: true).message; previousWindows = nil }
        catch { self.error = error.localizedDescription }
    }

    func runTemporaryWorkspace(_ workspace: Workspace) {
        guard !isRunning, trialSeconds == 0 else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            previousWindows = try WindowService.snapshot(of: workspace)
            status = try WindowService.arrange(workspace, fallback: true).message
        } catch { self.error = error.localizedDescription }
    }

    func run(_ id: UUID, requestID: String? = nil) {
        guard let action = configuration.actions.first(where: { $0.id == id }) else {
            error = "This action no longer exists."
            receipt(id, requestID, success: false, message: error!); return
        }
        perform(action, requestID: requestID)
    }

    func applyDisplaySetup(_ id: UUID, requestID: String? = nil) {
        perform(SavedAction(id: id, name: "Apply display setup", kind: .displays, targetID: id), requestID: requestID)
    }

    func launchWorkspace(_ id: UUID, openMissing: Bool = true, requestID: String? = nil) {
        perform(SavedAction(id: id, name: "Apply workspace", kind: openMissing ? .open : .arrange, targetID: id), requestID: requestID)
    }

    func setKeepAwake(_ command: KeepAwakeCommand, options: KeepAwakeOptions = .init()) {
        do {
            try KeepAwakeService.shared.apply(command, options: options)
            status = "Keep Awake: " + KeepAwakeService.shared.status
        } catch { self.error = error.localizedDescription }
    }

    private func perform(_ action: SavedAction, requestID: String?) {
        let id = action.id
        // Power controls remain available while a layout or Sidecar trial runs.
        if let command = action.kind.keepAwakeCommand {
            do {
                try KeepAwakeService.shared.apply(command, options: action.keepAwake ?? .init())
                status = "Keep Awake: " + KeepAwakeService.shared.status
                receipt(id, requestID, success: true, message: status)
            } catch {
                self.error = error.localizedDescription
                receipt(id, requestID, success: false, message: error.localizedDescription)
            }
            return
        }
        guard !isRunning, trialSeconds == 0 else {
            status = "Finish the current action or display trial first."
            receipt(id, requestID, success: false, message: status); return
        }
        isRunning = true
        Task { @MainActor in
            defer { isRunning = false }
            do {
                var succeeded = true
                if action.kind.isSidecar {
                    guard var options = action.sidecar else { throw ScreenControlError.message("Edit this action and choose an iPad first.") }
                    let layout = options.layoutID.flatMap { id in configuration.displayLayouts.first { $0.id == id } }
                    guard options.layoutID == nil || layout != nil else { throw ScreenControlError.message("The display setup is missing. Edit this Sidecar action before running it.") }
                    let result = try await SidecarService.run(options, connecting: action.kind == .connectSidecar) { status = $0 }
                    refresh()
                    status = result.message
                    if let displayID = result.displayID, let index = configuration.actions.firstIndex(where: { $0.id == id }) {
                        options.displayID = displayID
                        configuration.actions[index].sidecar = options
                        _ = save()
                    }
                    if let layout {
                        try previewDisplays(layout.displays)
                        status = result.message + ". Display trial — choose Keep within 15 seconds."
                    }
                } else if action.kind == .displays {
                    guard let layout = configuration.displayLayouts.first(where: { $0.id == action.targetID }) else { throw ScreenControlError.message("The display setup is missing.") }
                    try previewDisplays(layout.displays)
                } else {
                    guard let workspace = configuration.workspaces.first(where: { $0.id == action.targetID }) else { throw ScreenControlError.message("The workspace is missing.") }
                    let hasChrome = workspace.windows.contains { $0.chrome != nil }
                    let live = try WindowService.windows(includeChromeMetadata: hasChrome)
                    if hasChrome { ChromeService.bindExisting(workspace.windows) }
                    let pairs = WindowService.matches(workspace.windows, in: live, allowSingleWindowFallback: false)
                    let tabRestoreAction = action.kind == .open || action.repeatBehavior == .toggleClose || action.repeatBehavior == .toggleQuit
                    let allPresent = !workspace.windows.isEmpty && pairs.count == workspace.windows.count && (!tabRestoreAction || ChromeService.hasAllSavedTabs(workspace.windows))
                    previousWindows = try WindowService.snapshot(of: workspace)
                    let decision = ActionDecision.resolve(behavior: action.repeatBehavior, previouslyApplied: appliedActions.contains(id),
                                                          allPresent: allPresent, allMinimized: pairs.allSatisfy { $0.1.minimized })
                    if decision == .minimize {
                        try WindowService.minimize(pairs); status = "Minimized \(pairs.count) workspace window(s)"
                    } else if decision == .close {
                        try WindowService.close(pairs); status = "Requested closure of workspace windows. Check for save prompts."
                        appliedActions.remove(id)
                    } else if decision == .quit {
                        WindowService.quit(workspace); status = "Requested normal quit of workspace apps. Check for save prompts."
                        appliedActions.remove(id)
                    } else {
                        var chromeWarnings: [String] = []
                        if tabRestoreAction {
                            chromeWarnings = await ChromeService.restore(workspace)
                            await WindowService.openApps(workspace)
                        }
                        let result = try WindowService.arrange(workspace, fallback: action.fallbackToMain)
                        status = result.message + (chromeWarnings.isEmpty ? "" : " " + chromeWarnings.joined(separator: "; "))
                        succeeded = result.succeeded && chromeWarnings.isEmpty
                        if succeeded && action.repeatBehavior != .reapply { appliedActions.insert(id) }
                        else { appliedActions.remove(id) }
                    }
                }
                receipt(id, requestID, success: succeeded, message: status)
            } catch { self.error = error.localizedDescription; status = "Action could not finish"; receipt(id, requestID, success: false, message: error.localizedDescription) }
        }
    }

    func handleURL(_ url: URL) {
        guard url.scheme == AppIdentity.actionScheme, let route = url.host,
              ["run", "display", "workspace", "arrange"].contains(route),
              let id = UUID(uuidString: String(url.path.dropFirst())) else {
            error = "Invalid ScreenControl action link."; return
        }
        let request = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "request" })?.value.flatMap { UUID(uuidString: $0)?.uuidString }
        switch route {
        case "display": applyDisplaySetup(id, requestID: request)
        case "workspace": launchWorkspace(id, requestID: request)
        case "arrange": launchWorkspace(id, openMissing: false, requestID: request)
        default: run(id, requestID: request)
        }
    }

    private func receipt(_ id: UUID, _ request: String?, success: Bool, message: String) {
        guard let request else { return }
        let result: [String: Any] = ["request": request, "action": id.uuidString, "success": success, "message": message]
        if let data = try? JSONSerialization.data(withJSONObject: result) {
            let directory = Self.directory.appendingPathComponent("receipts", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Prune old receipts to avoid unlimited growth.
            if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) {
                for file in files where ((try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSinceNow ?? 0) < -86400 { try? FileManager.default.removeItem(at: file) }
            }
            try? data.write(to: directory.appendingPathComponent("\(request).json"), options: .atomic)
        }
    }
}

import AppKit
import ApplicationServices

struct LiveWindow {
    let element: AXUIElement
    let bundleID: String
    let appName: String
    let title: String
    let document: String?
    let frame: Frame
    let minimized: Bool
    var chromeHandle: ChromeWindowHandle? = nil
}

struct WindowArrangementResult {
    let moved: Int
    let warnings: [String]
    var succeeded: Bool { moved > 0 && warnings.isEmpty }
    var message: String { "Arranged \(moved) window(s)." + (warnings.isEmpty ? "" : " " + warnings.joined(separator: "; ")) }
}

@MainActor
enum WindowService {
    static var trusted: Bool { AccessibilityService.isTrusted }

    static func requestAccess() {
        AccessibilityService.requestAccess()
    }

    static func windows(includeChromeMetadata: Bool = false) throws -> [LiveWindow] {
        guard trusted else { throw ScreenControlError.message("Allow ScreenControl in System Settings → Privacy & Security → Accessibility, then try again.") }
        let result = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }.flatMap { app -> [LiveWindow] in
            guard let bundleID = app.bundleIdentifier else { return [] }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.3)
            guard let elements = attribute(root, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
            return elements.compactMap { element in
                AXUIElementSetMessagingTimeout(element, 0.3)
                guard attribute(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                      !(attribute(element, "AXFullScreen") as? Bool ?? false),
                      let frame = frame(element), frame.width > 30, frame.height > 30 else { return nil }
                return LiveWindow(element: element, bundleID: bundleID, appName: app.localizedName ?? bundleID,
                                  title: attribute(element, kAXTitleAttribute) as? String ?? "",
                                  document: attribute(element, kAXDocumentAttribute) as? String,
                                  frame: frame, minimized: attribute(element, kAXMinimizedAttribute) as? Bool ?? false)
            }
        }
        return includeChromeMetadata ? try ChromeService.attachMetadata(to: result) : result
    }

    static func capture(only elements: [AXUIElement]? = nil, includeChromeTabs: Bool = false) throws -> [WindowPlacement] {
        let displays = DisplayService.connected()
        let live = try windows()
        var placements: [WindowPlacement] = live.compactMap { window in
            if let elements, !elements.contains(where: { CFEqual($0, window.element) }) { return nil }
            guard let display = displays.max(by: { area($0.frame.rect.intersection(window.frame.rect)) < area($1.frame.rect.intersection(window.frame.rect)) }) else { return nil }
            return WindowPlacement(bundleID: window.bundleID, appName: window.appName, title: window.title,
                                   document: window.document, displayID: display.id, relativeFrame: window.frame.normalized(in: display.visibleFrame))
        }
        if includeChromeTabs && ChromeService.isRunning {
            let chrome = try ChromeService.capture(nativeWindows: live)
            placements.removeAll { $0.bundleID == ChromeService.bundleID }
            placements.append(contentsOf: chrome)
        }
        return placements
    }

    /// One-to-one matching; an ambiguous title never selects an arbitrary window.
    static func matches(_ saved: [WindowPlacement], in live: [LiveWindow], allowSingleWindowFallback: Bool) -> [(WindowPlacement, LiveWindow)] {
        var used = Set<Int>()
        var result: [(WindowPlacement, LiveWindow)] = []
        for target in saved {
            let candidates = live.indices.filter { !used.contains($0) && live[$0].bundleID == target.bundleID }
            if target.chrome != nil {
                let exact = candidates.filter { live[$0].chromeHandle == ChromeService.expectedHandle(for: target) }
                if exact.count == 1 { used.insert(exact[0]); result.append((target, live[exact[0]])) }
                continue
            }
            let exact = candidates.filter { index in
                if let document = target.document, !document.isEmpty { return live[index].document == document }
                return !target.title.isEmpty && live[index].title == target.title
            }
            let chosen: Int?
            if exact.count == 1 { chosen = exact[0] }
            else if allowSingleWindowFallback && candidates.count == 1 && saved.filter({ $0.bundleID == target.bundleID }).count == 1 { chosen = candidates[0] }
            else { chosen = nil }
            if let index = chosen { used.insert(index); result.append((target, live[index])) }
        }
        return result
    }

    static func arrange(_ workspace: Workspace, fallback: Bool) throws -> WindowArrangementResult {
        let hasChrome = workspace.windows.contains { $0.chrome != nil }
        let live = try windows(includeChromeMetadata: hasChrome)
        if hasChrome { ChromeService.bindExisting(workspace.windows) }
        let pairs = matches(workspace.windows, in: live, allowSingleWindowFallback: true)
        let displays = DisplayService.connected()
        var moved = 0
        var warnings: [String] = []
        for (target, window) in pairs {
            guard let display = displays.first(where: { $0.id == target.displayID }) ?? (fallback ? displays.first(where: \.isMain) : nil) else {
                warnings.append("\(target.appName): display missing"); continue
            }
            do {
                try set(window.element, kAXMinimizedAttribute, kCFBooleanFalse)
                let desired = target.relativeFrame.placed(in: display.visibleFrame)
                // Apps may constrain their size. Position again after resizing.
                try setPoint(window.element, desired.rect.origin)
                try setSize(window.element, desired.rect.size)
                try setPoint(window.element, desired.rect.origin)
                moved += 1
            } catch { warnings.append("\(target.appName): could not resize or move") }
        }
        let missing = workspace.windows.count - pairs.count
        if missing > 0 { warnings.append("\(missing) window(s) unavailable or ambiguous") }
        return WindowArrangementResult(moved: moved, warnings: warnings)
    }

    static func snapshot(of workspace: Workspace) throws -> Workspace {
        let hasChrome = workspace.windows.contains { $0.chrome != nil }
        let live = try windows(includeChromeMetadata: hasChrome)
        if hasChrome { ChromeService.bindExisting(workspace.windows) }
        let pairs = matches(workspace.windows, in: live, allowSingleWindowFallback: true)
        return Workspace(name: "Before \(workspace.name)", windows: try capture(only: pairs.map { $0.1.element }))
    }

    static func openApps(_ workspace: Workspace) async {
        let existing = (try? windows()) ?? []
        for bundle in Set(workspace.windows.map(\.bundleID)).sorted() {
            if bundle == ChromeService.bundleID && workspace.windows.contains(where: { $0.chrome != nil }) { continue }
            // Reapplying must not send Reopen to an app that already has windows.
            // Missing individual documents/tabs are reported by matching instead.
            if existing.contains(where: { $0.bundleID == bundle }) { continue }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { continue }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
        // Bound the wait, and stop once all saved windows can be resolved.
        for _ in 0..<15 {
            if let live = try? windows(), matches(workspace.windows, in: live, allowSingleWindowFallback: true).count == workspace.windows.count { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    static func minimize(_ pairs: [(WindowPlacement, LiveWindow)]) throws {
        for (_, window) in pairs { try set(window.element, kAXMinimizedAttribute, kCFBooleanTrue) }
    }

    static func close(_ pairs: [(WindowPlacement, LiveWindow)]) throws {
        for (_, window) in pairs {
            guard let button = attribute(window.element, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID() else {
                throw ScreenControlError.message("A workspace window has no accessible close button.")
            }
            let result = AXUIElementPerformAction(unsafeBitCast(button, to: AXUIElement.self), kAXPressAction as CFString)
            guard result == .success else { throw ScreenControlError.message("An app declined to close a window. Check for unsaved-document prompts.") }
        }
    }

    static func quit(_ workspace: Workspace) {
        for app in NSWorkspace.shared.runningApplications where workspace.windows.contains(where: { $0.bundleID == app.bundleIdentifier }) {
            app.terminate() // Normal termination only; never force-quit or dismiss save prompts.
        }
    }

    private static func area(_ rect: CGRect) -> Double { rect.isNull ? 0 : rect.width * rect.height }
    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    private static func frame(_ element: AXUIElement) -> Frame? {
        guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero; var dimensions = CGSize.zero
        guard AXValueGetValue(unsafe…880 tokens truncated…  }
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
        guard action.kind != .displays || action.repeatBehavior == .reapply else { error = "Display actions support Reapply layout."; return false }
        if let key = action.hotKey, configuration.actions.contains(where: { $0.id != action.id && $0.hotKey?.keyCode == key.keyCode && $0.hotKey?.modifiers == key.modifiers }) {
            error = "That keyboard shortcut belongs to another action."; return false
        }
        appliedActions.remove(action.id)
        if let index = configuration.actions.firstIndex(where: { $0.id == action.id }) { configuration.actions[index] = action }
        else { configuration.actions.append(action) }
        return save()
    }

    func removeDisplay(_ id: UUID) { configuration.displayLayouts.removeAll { $0.id == id }; configuration.actions.removeAll { $0.kind == .displays && $0.targetID == id }; save() }
    func removeWorkspace(_ id: UUID) { configuration.workspaces.removeAll { $0.id == id }; configuration.actions.removeAll { $0.kind != .displays && $0.targetID == id }; save() }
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
        guard let action = configuration.actions.first(where: { $0.id == id }) else { error = "This action no longer exists."; return }
        guard !isRunning, trialSeconds == 0 else {
            status = "Finish the current action or display trial first."
            receipt(id, requestID, success: false, message: status); return
        }
        isRunning = true
        Task { @MainActor in
            defer { isRunning = false }
            do {
                var succeeded = true
                if action.kind == .displays {
                    guard let layout = configuration.displayLayouts.first(where: { $0.id == action.targetID }) else { throw ScreenControlError.message("The display setup is missing.") }
                    try previewDisplays(layout.displays)
                    NSApp.activate(ignoringOtherApps: true)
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
                        if succeeded { appliedActions.insert(id) } else { appliedActions.remove(id) }
                    }
                }
                receipt(id, requestID, success: succeeded, message: status)
            } catch { self.error = error.localizedDescription; status = "Action could not finish"; receipt(id, requestID, success: false, message: error.localizedDescription) }
        }
    }

    func handleURL(_ url: URL) {
        guard url.scheme == AppIdentity.actionScheme, url.host == "run", let id = UUID(uuidString: String(url.path.dropFirst())) else {
            error = "Invalid ScreenControl action link."; return
        }
        let request = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "request" })?.value
        run(id, requestID: request.flatMap { UUID(uuidString: $0)?.uuidString })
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

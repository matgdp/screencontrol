import AppKit
import ApplicationServices

/// Operates the named Displays controls. Never records screens, keys, or mouse paths.
@MainActor
enum SidecarService {
    struct Result { var displayID: String?; var message: String }
    private static var phase = "Idle"
    private static var events: [String] = []
    private static var operation = ""
    private static var diagnosticURL: URL { AppStore.directory.appendingPathComponent("sidecar-last-attempt.json") }
    static var lastDiagnostics: String {
        (try? String(contentsOf: diagnosticURL, encoding: .utf8)) ?? "No Sidecar attempt has been recorded by this version yet."
    }
    static func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastDiagnostics, forType: .string)
    }

    static func discover() async throws -> [String] {
        try await diagnosed("Find iPads") { try await discoverDevices() }
    }

    private static func discoverDevices() async throws -> [String] {
        let root = try await settings()
        let connected = nodes(root).filter { role($0) == kAXButtonRole as String }
            .flatMap(labels).filter { $0.lowercased().hasPrefix("airplay video ") }
            .map { String($0.dropFirst("Airplay Video ".count)) }
        try press(try await addButton(root))
        defer { dismissMenu(root) }
        let menu = try await wait("The available-display menu did not open.") {
            nodes(root).first { role($0) == kAXMenuRole as String }
        }
        let available = nodes(menu).filter { role($0) == kAXMenuItemRole as String }.flatMap(labels)
        return Array(Set((connected + available).filter { $0.localizedCaseInsensitiveContains("ipad") })).sorted()
    }

    static func run(_ options: SidecarOptions, connecting: Bool, progress: (String) -> Void) async throws -> Result {
        try await diagnosed(connecting ? "Connect Sidecar" : "Disconnect Sidecar") {
            try await perform(options, connecting: connecting, progress: progress)
        }
    }

    private static func perform(_ options: SidecarOptions, connecting: Bool, progress: (String) -> Void) async throws -> Result {
        let name = options.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw failure("Choose the iPad for this action first.") }
        progress("Checking Sidecar for \(name)…")
        let root = try await settings()
        checkpoint("Read connected displays")
        let before = Set(DisplayService.connected().map(\.id))
        // Wait for the Displays pane to settle before deciding it is disconnected.
        try await Task.sleep(for: .milliseconds(600))
        let existing = try deviceButton(root, name: name)
        if connecting && existing != nil {
            progress("\(name) is already connected")
            return Result(displayID: options.displayID, message: "\(name) is already connected")
        }
        if !connecting && existing == nil {
            return Result(displayID: options.displayID, message: "\(name) is already disconnected")
        }

        if connecting {
            progress("Connecting \(name)…")
            checkpoint("Open Add Display menu")
            try press(try await addButton(root))
            defer { dismissMenu(root) }
            let item = try await wait("\(name) is not available. Wake the iPad and check Sidecar connectivity, then try again.", seconds: 6) {
                let matches = nodes(root).filter {
                    role($0) == kAXMenuItemRole as String && labels($0).contains { SidecarVerification.matchesDevice($0, name: name) }
                }
                guard matches.count <= 1 else { throw failure("More than one device is named \(name). Rename one before connecting.") }
                return matches.first
            }
            checkpoint("Select iPad")
            try press(item)
        } else if let existing {
            progress("Disconnecting \(name)…")
            checkpoint("Select connected iPad")
            do { try select(existing) }
            catch is CancellationError { throw CancellationError() }
            catch { note("Semantic iPad selection did not complete") }
            checkpoint("Confirm iPad selection")
            // Some Tahoe display tiles acknowledge AXPress without selecting.
            // Confirm the result before searching another display's controls.
            for _ in 0..<3 {
                if try selectedDeviceIsConfirmed(root, name: name) { break }
                try await Task.sleep(for: .milliseconds(250))
            }
            if try !selectedDeviceIsConfirmed(root, name: name) {
                checkpoint("Select iPad using verified control bounds")
                try clickDevice(root, name: name)
            }
            _ = try await wait("macOS did not confirm that the intended iPad was selected. No disconnection was requested.") {
                try selectedDeviceIsConfirmed(root, name: name) ? true : nil
            }
            checkpoint("Find iPad Disconnect control")
            let disconnect = try await wait("macOS did not expose a confirmed Disconnect control for this iPad.", seconds: 10) {
                try disconnectButton(root, name: name)
            }
            checkpoint("Press Disconnect")
            try press(disconnect)
        }

        // A click is not a successful connection. Require the device UI AND the
        // corresponding display topology change to stay stable across 3 polls.
        var stableID: String?, stableCount = 0
        checkpoint("Confirm display transition")
        let verifiedID: String = try await wait("Sidecar did not reach a confirmed \(connecting ? "connected" : "disconnected") state. No saved layout was applied. Check Displays and try again.", seconds: 20) {
            let after = Set(DisplayService.connected().map(\.id))
            let present: Bool
            do { present = try deviceButton(root, name: name) != nil }
            catch { stableCount = 0; stableID = nil; return nil }
            let changed = SidecarVerification.changedDisplay(before: before, after: after, connecting: connecting)
            guard present == connecting, let changed else { stableCount = 0; stableID = nil; return nil }
            if stableID == changed { stableCount += 1 } else { stableID = changed; stableCount = 1 }
            return stableCount >= 3 ? changed : nil
        }
        return Result(displayID: verifiedID, message: "\(connecting ? "Connected" : "Disconnected") \(name)")
    }

    private static func settings() async throws -> AXUIElement {
        try Task.checkCancellation()
        checkpoint("Check Accessibility access")
        guard AccessibilityService.isTrusted else { throw failure("Allow ScreenControl in Privacy & Security → Accessibility to use Sidecar actions.") }
        checkpoint("Open System Settings")
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension"), NSWorkspace.shared.open(url) else {
            throw failure("Could not open System Settings → Displays.")
        }
        let root: AXUIElement = try await wait("System Settings did not expose its main window.", seconds: 10) {
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.systempreferences" }) else { return nil }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.4)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
                  let all = windows as? [AXUIElement] else { return nil }
            return all.first { string($0, kAXIdentifierAttribute as String) == "main" }
                ?? all.first { role($0) == kAXWindowRole as String }
        }
        if displaySelector(root) == nil {
            checkpoint("Select Displays in sidebar")
            let row = try await wait("Could not find Displays in the System Settings sidebar. Clear any Settings search and try again.", seconds: 8) {
                let rows = nodes(root).filter {
                    role($0) == kAXRowRole as String && nodes($0).contains { labels($0).contains { SidecarVerification.normalized($0) == "displays" } }
                }
                return rows.count == 1 ? rows.first : nil
            }
            try select(row)
        }
        checkpoint("Find Add Display control")
        _ = try await addButton(root)
        return root
    }

    private static func displaySelector(_ root: AXUIElement) -> AXUIElement? {
        let matches = nodes(root).filter {
            role($0) == kAXScrollAreaRole as String && labels($0).contains { SidecarVerification.normalized($0) == "displays" }
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func addButton(_ root: AXUIElement) async throws -> AXUIElement {
        try await wait("The Displays controls are unavailable. Open System Settings → Displays and try again.") {
            let all = nodes(root)
            guard displaySelector(root) != nil else { return nil }
            // Some macOS builds publish only the description until the pane settles.
            let matches = all.filter {
                SidecarVerification.isAddDisplayControl(role: role($0), identifier: string($0, kAXIdentifierAttribute as String), labels: labels($0))
            }
            return matches.count == 1 ? matches.first : nil
        }
    }

    private static func deviceButton(_ root: AXUIElement, name: String) throws -> AXUIElement? {
        guard let selector = displaySelector(root) else { throw failure("The Displays pane is not ready. No Sidecar state was assumed.") }
        let state = snapshot(selector)
        guard state.complete else {
            note("Display selector incomplete: \(state.elements.count) nodes")
            throw failure("Could not read the display selector. No Sidecar state was assumed.")
        }
        let matches = state.elements.filter {
            role($0) == kAXButtonRole as String && nodes($0).contains { labels($0).contains { SidecarVerification.matchesDevice($0, name: name) } }
        }
        guard matches.count <= 1 else { throw failure("The iPad name is ambiguous. No device was selected.") }
        return matches.first
    }

    private static func disconnectButton(_ root: AXUIElement, name: String) throws -> AXUIElement? {
        let all = nodes(root)
        let panes = all.filter {
            [kAXScrollAreaRole as String, kAXGroupRole as String].contains(role($0)) &&
                labels($0).contains { SidecarVerification.matchesSettingsPane($0, name: name) }
        }
        func controls(_ elements: [AXUIElement]) -> [AXUIElement] {
            var result: [AXUIElement] = []
            for element in elements where role(element) == kAXButtonRole as String && SidecarVerification.isDisconnectControl(role: role(element), labels: nodes(element).flatMap(labels)) {
                if !result.contains(where: { CFEqual($0, element) }) { result.append(element) }
            }
            return result
        }
        let scoped = controls(panes.flatMap(nodes))
        guard scoped.count <= 1 else { throw failure("More than one Disconnect control matched this iPad. No disconnection was requested.") }
        if let control = scoped.first { return control }

        // Tahoe can expose an unlabelled details container. Only accept its
        // unique Disconnect button when AXSelected confirms the target iPad.
        let selected = try deviceButton(root, name: name).map(isSelected) ?? false
        let candidates = controls(all)
        note("Disconnect lookup: named panes=\(panes.count), target selected=\(selected), buttons=\(candidates.count)")
        guard selected else { return nil }
        guard candidates.count <= 1 else { throw failure("Disconnect is ambiguous. No disconnection was requested.") }
        return candidates.first
    }

    private static func isSelected(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedAttribute as CFString, &value) == .success else { return false }
        return (value as? NSNumber)?.boolValue == true
    }

    private static func selectedDeviceIsConfirmed(_ root: AXUIElement, name: String) throws -> Bool {
        guard let device = try deviceButton(root, name: name) else { return false }
        if isSelected(device) { return true }
        return nodes(root).contains {
            [kAXScrollAreaRole as String, kAXGroupRole as String].contains(role($0)) &&
                labels($0).contains { SidecarVerification.matchesSettingsPane($0, name: name) }
        }
    }

    private static func clickDevice(_ root: AXUIElement, name: String) throws {
        try Task.checkCancellation()
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences",
              let device = try deviceButton(root, name: name) else {
            throw failure("Displays lost focus. No selection click was sent.")
        }
        func axValue(_ key: CFString) -> AXValue? {
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(device, key, &raw) == .success,
                  let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
            return unsafeBitCast(raw, to: AXValue.self)
        }
        var origin = CGPoint.zero, size = CGSize.zero
        guard let position = axValue(kAXPositionAttribute as CFString), let dimensions = axValue(kAXSizeAttribute as CFString),
              AXValueGetType(position) == .cgPoint, AXValueGetType(dimensions) == .cgSize,
              AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(dimensions, .cgSize, &size),
              let point = SidecarVerification.selectionPoint(in: Frame(x: origin.x, y: origin.y, width: size.width, height: size.height)) else {
            throw failure("macOS did not provide usable iPad control bounds. No selection click was sent.")
        }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              var current = hit else { throw failure("Could not verify the iPad control at its current position. No click was sent.") }
        var verified = false
        for _ in 0..<12 {
            if CFEqual(current, device) { verified = true; break }
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &raw) == .success,
                  let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { break }
            current = unsafeBitCast(raw, to: AXUIElement.self)
        }
        guard verified, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences" else {
            throw failure("The iPad control is covered or moved. No selection click was sent.")
        }
        guard CGPreflightPostEventAccess() else { throw failure("macOS has not authorized ScreenControl to send the iPad selection click. Refresh its Accessibility entry and try again.") }
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            throw failure("macOS could not create the iPad selection click.")
        }
        down.flags = []; up.flags = []
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        note("Sent iPad selection click after identity and hit-test verification")
    }

    private static func wait<T>(_ message: String, seconds: Double = 6, _ value: () throws -> T?) async throws -> T {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            try Task.checkCancellation()
            if let result = try value() { return result }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw failure(message)
    }

    private static func string(_ element: AXUIElement, _ key: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value as? String
    }
    private static func role(_ element: AXUIElement) -> String { string(element, kAXRoleAttribute as String) ?? "" }
    private static func labels(_ element: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute].compactMap { string(element, $0 as String) }
    }
    private static func nodes(_ root: AXUIElement) -> [AXUIElement] {
        snapshot(root).elements
    }
    private static func snapshot(_ root: AXUIElement) -> (elements: [AXUIElement], complete: Bool) {
        var queue: [(AXUIElement, Int)] = [(root, 0)], result: [AXUIElement] = []
        var index = 0, readable = true
        let deadline = Date().addingTimeInterval(1.5)
        while index < queue.count && result.count < 600 && Date() < deadline {
            let (node, depth) = queue[index]; index += 1
            result.append(node)
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &value)
            if error == .success, let children = value as? [AXUIElement], !children.isEmpty {
                if depth < 18 { queue.append(contentsOf: children.map { ($0, depth + 1) }) }
                else { readable = false }
            } else if error != .success && error != .attributeUnsupported && error != .noValue {
                readable = false
            }
        }
        return (result, readable && index == queue.count)
    }
    private static func press(_ element: AXUIElement) throws {
        try Task.checkCancellation()
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        let actions = names as? [String] ?? []
        if actions.contains("AXScrollToVisible") { AXUIElementPerformAction(element, "AXScrollToVisible" as CFString) }
        let action = actions.contains(kAXPressAction as String) ? kAXPressAction : (actions.contains(kAXShowMenuAction as String) ? kAXShowMenuAction : kAXPressAction)
        guard AXUIElementPerformAction(element, action as CFString) == .success else {
            note("Control activation failed: role=\(role(element)), actions=\(actions.joined(separator: ","))")
            throw failure("macOS could not activate this Sidecar control through Accessibility. Open Displays and try again.")
        }
    }

    private static func select(_ row: AXUIElement) throws {
        try Task.checkCancellation()
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(row, kAXSelectedAttribute as CFString, &settable) == .success,
           settable.boolValue,
           AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success {
            note("Selected Displays using AXSelected")
            return
        }
        var parent: CFTypeRef?
        if AXUIElementCopyAttributeValue(row, kAXParentAttribute as CFString, &parent) == .success,
           let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() {
            let list = unsafeBitCast(parent, to: AXUIElement.self)
            if AXUIElementIsAttributeSettable(list, kAXSelectedChildrenAttribute as CFString, &settable) == .success,
               settable.boolValue,
               AXUIElementSetAttributeValue(list, kAXSelectedChildrenAttribute as CFString, [row] as CFArray) == .success {
                note("Selected Displays using AXSelectedChildren")
                return
            }
        }
        try press(row)
    }

    private static func diagnosed<T>(_ name: String, _ body: () async throws -> T) async throws -> T {
        operation = name; events = []; checkpoint("Start")
        saveDiagnostics(error: nil)
        do {
            let result = try await body()
            checkpoint("Completed"); saveDiagnostics(error: nil)
            return result
        } catch {
            let message = "\(phase): \(error.localizedDescription)"
            saveDiagnostics(error: message)
            throw failure(message)
        }
    }
    private static func checkpoint(_ name: String) { phase = name; note(name) }
    private static func note(_ message: String) {
        if events.last != message { events.append(message) }
        if events.count > 40 { events.removeFirst(events.count - 40) }
    }
    private static func saveDiagnostics(error: String?) {
        var report: [String: Any] = ["operation": operation, "phase": phase, "events": events,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "accessibilityGranted": AccessibilityService.isTrusted,
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString]
        if let error { report["error"] = error }
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? FileManager.default.createDirectory(at: AppStore.directory, withIntermediateDirectories: true)
            try? data.write(to: diagnosticURL, options: .atomic)
        }
    }
    private static func dismissMenu(_ root: AXUIElement) {
        for menu in nodes(root) where role(menu) == kAXMenuRole as String {
            _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        }
    }
    private static func failure(_ message: String) -> ScreenControlError { .message(message) }
}

import AppKit
import ApplicationServices

/// Operates the named Displays controls. Never records screens, keys, or mouse paths.
@MainActor
enum SidecarService {
    struct Result { var displayID: String?; var message: String }

    static func discover() async throws -> [String] {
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
        let name = options.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw failure("Choose the iPad for this action first.") }
        progress("Checking Sidecar for \(name)…")
        let root = try await settings()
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
            try press(try await addButton(root))
            defer { dismissMenu(root) }
            let item = try await wait("\(name) is not available. Wake the iPad and check Sidecar connectivity, then try again.", seconds: 6) {
                let matches = nodes(root).filter {
                    role($0) == kAXMenuItemRole as String && labels($0).contains { SidecarVerification.matchesDevice($0, name: name) }
                }
                guard matches.count <= 1 else { throw failure("More than one device is named \(name). Rename one before connecting.") }
                return matches.first
            }
            try press(item)
        } else if let existing {
            progress("Disconnecting \(name)…")
            try press(existing)
            let disconnect = try await wait("macOS did not expose the iPad's Disconnect button.") {
                // Only search the settings pane for this exact selected device.
                let panes = nodes(root).filter {
                    role($0) == kAXScrollAreaRole as String && labels($0).contains {
                        SidecarVerification.normalized($0) == "display settings for " + SidecarVerification.normalized(name)
                    }
                }
                return panes.flatMap(nodes).first {
                    role($0) == kAXButtonRole as String && labels($0).contains { SidecarVerification.normalized($0) == "disconnect" }
                }
            }
            try press(disconnect)
        }

        // A click is not a successful connection. Require the device UI AND the
        // corresponding display topology change to stay stable across 3 polls.
        var stableID: String?, stableCount = 0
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
        guard AccessibilityService.isTrusted else { throw failure("Allow ScreenControl in Privacy & Security → Accessibility to use Sidecar actions.") }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension"), NSWorkspace.shared.open(url) else {
            throw failure("Could not open System Settings → Displays.")
        }
        let root: AXUIElement = try await wait("System Settings did not open.") {
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.systempreferences" }) else { return nil }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.2)
            return element
        }
        _ = try await addButton(root)
        return root
    }

    private static func addButton(_ root: AXUIElement) async throws -> AXUIElement {
        try await wait("The Displays controls are unavailable. Open System Settings → Displays and try again.") {
            let state = snapshot(root)
            guard state.complete else { return nil }
            let all = state.elements
            guard all.contains(where: { role($0) == kAXScrollAreaRole as String && labels($0).contains("Displays") }) else { return nil }
            // Some macOS builds publish only the description until the pane settles.
            let matches = all.filter {
                role($0) == kAXMenuButtonRole as String &&
                (string($0, kAXIdentifierAttribute as String) == "plus" || labels($0).contains { $0 == "Add" || $0.hasPrefix("Display settings for ") })
            }
            return matches.count == 1 ? matches.first : nil
        }
    }

    private static func deviceButton(_ root: AXUIElement, name: String) throws -> AXUIElement? {
        let state = snapshot(root)
        guard state.complete, state.elements.contains(where: { role($0) == kAXScrollAreaRole as String && labels($0).contains("Displays") }) else {
            throw failure("Could not read the complete Displays controls. No Sidecar state was assumed.")
        }
        let matches = state.elements.filter {
            role($0) == kAXButtonRole as String && labels($0).contains { SidecarVerification.matchesDevice($0, name: name) }
        }
        guard matches.count <= 1 else { throw failure("The iPad name is ambiguous. No device was selected.") }
        return matches.first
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
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { string(element, $0 as String) }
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
            throw failure("macOS could not activate a Sidecar control. No coordinate clicks were attempted. Open Displays and try again.")
        }
    }
    private static func dismissMenu(_ root: AXUIElement) {
        for menu in nodes(root) where role(menu) == kAXMenuRole as String {
            _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        }
    }
    private static func failure(_ message: String) -> ScreenControlError { .message(message) }
}

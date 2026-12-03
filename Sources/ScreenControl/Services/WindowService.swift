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
        guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &dimensions) else { return nil }
        return Frame(CGRect(origin: point, size: dimensions))
    }
    private static func set(_ element: AXUIElement, _ key: String, _ value: CFTypeRef) throws {
        guard AXUIElementSetAttributeValue(element, key as CFString, value) == .success else {
            throw ScreenControlError.message("The application does not allow this window change.")
        }
    }
    private static func setPoint(_ element: AXUIElement, _ point: CGPoint) throws {
        var value = point
        if let ax = AXValueCreate(.cgPoint, &value) { try set(element, kAXPositionAttribute, ax) }
    }
    private static func setSize(_ element: AXUIElement, _ size: CGSize) throws {
        var value = size
        if let ax = AXValueCreate(.cgSize, &value) { try set(element, kAXSizeAttribute, ax) }
    }
}

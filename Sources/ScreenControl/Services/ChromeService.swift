import AppKit
import Carbon

struct ChromeLiveWindow {
    var handle: ChromeWindowHandle
    var title: String
    var frame: Frame
    var tabs: [ChromeTab]
    var activeTabIndex: Int
    var profile: ChromeProfile?
}

@MainActor
enum ChromeService {
    static let bundleID = "com.google.Chrome"
    private(set) static var latest: [ChromeLiveWindow] = []
    private static var bindings: [UUID: ChromeWindowHandle] = [:]
    static var isRunning: Bool { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated } }
    private static var userDataDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
    }
    static func profiles() -> [ChromeProfile] {
        guard let data = try? Data(contentsOf: userDataDirectory.appendingPathComponent("Local State")) else { return [] }
        return (try? ChromeProfileCatalog.decode(data)) ?? []
    }

    static func readWindows(nativeWindows: [LiveWindow] = []) throws -> [ChromeLiveWindow] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { !$0.isTerminated }) else { latest = []; return [] }
        let session = "\(app.processIdentifier):\(app.launchDate?.timeIntervalSince1970 ?? 0)"
        let result = try execute(captureScript)
        let catalog = profiles()
        var windows: [ChromeLiveWindow] = []
        for index in 1..<(result.numberOfItems + 1) {
            guard let item = result.atIndex(index), item.numberOfItems == 5,
                  let identifier = item.atIndex(1)?.stringValue, let windowID = Int(identifier), windowID > 0, windowID <= Int32.max,
                  let bounds = item.atIndex(3), bounds.numberOfItems == 4,
                  let tabList = item.atIndex(5) else {
                throw ScreenControlError.message("Chrome returned an incomplete tab list. Try capturing again.")
            }
            let frame = Frame(x: Double(bounds.atIndex(1)!.int32Value), y: Double(bounds.atIndex(2)!.int32Value),
                              width: Double(bounds.atIndex(3)!.int32Value - bounds.atIndex(1)!.int32Value),
                              height: Double(bounds.atIndex(4)!.int32Value - bounds.atIndex(2)!.int32Value))
            var tabs: [ChromeTab] = []
            for tabIndex in 1..<(tabList.numberOfItems + 1) {
                guard let tab = tabList.atIndex(tabIndex), tab.numberOfItems == 2,
                      let url = tab.atIndex(2)?.stringValue else { throw ScreenControlError.message("A Chrome tab could not be read. Capture again once Chrome finishes loading.") }
                tabs.append(ChromeTab(title: tab.atIndex(1)?.stringValue ?? "", url: url))
            }
            let title = item.atIndex(2)?.stringValue ?? "Chrome"
            let native = nativeWindows.filter { $0.bundleID == bundleID && framesMatch($0.frame, frame) }
            let profile = ChromeProfileCatalog.inferredProfile(title: native.count == 1 ? native[0].title : title, profiles: catalog)
            windows.append(ChromeLiveWindow(handle: ChromeWindowHandle(session: session, windowID: windowID), title: title,
                                           frame: frame, tabs: tabs, activeTabIndex: max(0, Int(item.atIndex(4)?.int32Value ?? 1) - 1), profile: profile))
        }
        latest = windows
        return windows
    }

    static func capture(nativeWindows: [LiveWindow] = []) throws -> [WindowPlacement] {
        let displays = DisplayService.connected()
        return try readWindows(nativeWindows: nativeWindows).compactMap { window in
            guard let display = displays.max(by: { area($0.frame.rect.intersection(window.frame.rect)) < area($1.frame.rect.intersection(window.frame.rect)) }) else { return nil }
            return WindowPlacement(bundleID: bundleID, appName: "Google Chrome", title: window.title, displayID: display.id,
                                   relativeFrame: window.frame.normalized(in: display.visibleFrame),
                                   chrome: ChromeWindowState(source: window.handle, tabs: window.tabs, activeTabIndex: window.activeTabIndex,
                                                             profileDirectory: window.profile?.id, profileName: window.profile?.name))
        }
    }

    static func attachMetadata(to native: [LiveWindow]) throws -> [LiveWindow] {
        let chrome = try readWindows(nativeWindows: native)
        return native.map { window in
            guard window.bundleID == bundleID else { return window }
            let candidates = chrome.filter { framesMatch($0.frame, window.frame) }
            var copy = window
            if candidates.count == 1 { copy.chromeHandle = candidates[0].handle }
            else {
                let titled = candidates.filter { $0.title == window.title }
                if titled.count == 1 { copy.chromeHandle = titled[0].handle }
            }
            return copy
        }
    }

    static func expectedHandle(for window: WindowPlacement) -> ChromeWindowHandle? { bindings[window.id] ?? window.chrome?.source }

    static func bindExisting(_ targets: [WindowPlacement]) {
        var claimed = Set<ChromeWindowHandle>()
        for target in targets {
            guard let state = target.chrome else { continue }
            if let handle = expectedHandle(for: target), latest.contains(where: { $0.handle == handle }), !claimed.contains(handle) {
                bindings[target.id] = handle; claimed.insert(handle); continue
            }
            let urls = state.selectedTabs.map(\.url)
            guard !urls.isEmpty, let profile = state.profileDirectory else { continue }
            let candidates = latest.filter {
                !claimed.contains($0.handle) && $0.profile?.id == profile && ChromeTabPlan.missing(saved: urls, existing: $0.tabs.map(\.url)).isEmpty
            }
            if candidates.count == 1 { bindings[target.id] = candidates[0].handle; claimed.insert(candidates[0].handle) }
        }
    }

    static func hasAllSavedTabs(_ targets: [WindowPlacement]) -> Bool {
        targets.allSatisfy { target in
            guard let state = target.chrome else { return true }
            guard let window = latest.first(where: { $0.handle == expectedHandle(for: target) }) else { return false }
            return ChromeTabPlan.missing(saved: state.selectedTabs.map(\.url), existing: window.tabs.map(\.url)).isEmpty
        }
    }

    /// Only Open Workspace calls this. Ordinary Arrange actions never open tabs.
    static func restore(_ workspace: Workspace) async -> [String] {
        let targets = workspace.windows.filter { $0.chrome != nil }
        guard !targets.isEmpty else { return [] }
        var warnings: [String] = []
        do { _ = try readWindows(); bindExisting(targets) }
        catch { return [error.localizedDescription] }
        for target in targets {
            guard let state = target.chrome else { continue }
            let selected = state.selectedTabs
            let urls = selected.filter(\.canRestore).map(\.url)
            if urls.count != selected.count { warnings.append("Chrome: \(selected.count - urls.count) temporary or unsupported URL(s) cannot be reopened") }
            guard !urls.isEmpty else { warnings.append("Chrome: no restorable tabs selected"); continue }
            do {
                var current = latest.first { $0.handle == expectedHandle(for: target) }
                var createdWindow = false
                if current == nil {
                    guard let directory = state.profileDirectory, profiles().contains(where: { $0.id == directory }) else {
                        throw ScreenControlError.message("Choose a Chrome profile in Edit Workspace before reopening this window.")
                    }
                    // Never guess between duplicate windows or an unidentified profile.
                    let similar = latest.filter { ChromeTabPlan.missing(saved: urls, existing: $0.tabs.map(\.url)).isEmpty && ($0.profile?.id == directory || $0.profile == nil) }
                    guard similar.isEmpty else { throw ScreenControlError.message("Chrome has an ambiguous matching window. Recapture it to identify the correct profile and window.") }
                    let previous = Set(latest.map(\.handle))
                    try launch(profile: directory, urls: urls)
                    for _ in 0..<30 {
                        try await Task.sleep(for: .milliseconds(200))
                        _ = try readWindows()
                        let created = latest.filter { !previous.contains($0.handle) }
                        if created.count == 1 && created[0].tabs.count >= urls.count {
                            current = created[0]; bindings[target.id] = created[0].handle; createdWindow = true; break
                        }
                        if created.count > 1 { throw ScreenControlError.message("Chrome opened multiple windows. Recapture to choose the intended one.") }
                    }
                    guard current != nil else { throw ScreenControlError.message("Chrome did not open the requested profile window in time.") }
                }
                guard let current else { continue }
                let missing = ChromeTabPlan.missing(saved: urls, existing: current.tabs.map(\.url))
                // The launch command already supplied every URL. Redirects/loading must not
                // cause those same URLs to be appended a second time to a newly created window.
                if !createdWindow && !missing.isEmpty { try appendTabs(windowID: current.handle.windowID, urls: missing) }
                _ = try readWindows()
                guard let updated = latest.first(where: { $0.handle == current.handle }) else { continue }
                let selectedURLs = state.selectedTabs.map(\.url)
                let indices = ChromeTabPlan.matchedIndices(saved: selectedURLs, existing: updated.tabs.map(\.url))
                if indices.indices.contains(state.selectedActiveIndex), let active = indices[state.selectedActiveIndex] {
                    try selectTab(windowID: current.handle.windowID, index: active + 1)
                }
            } catch { warnings.append(error.localizedDescription) }
        }
        return warnings
    }

    private static func launch(profile: String, urls: [String]) throws {
        guard ChromeProfileCatalog.validDirectory(profile), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let executable = Bundle(url: app)?.executableURL else { throw ScreenControlError.message("Google Chrome is not installed or its profile is invalid.") }
        let process = Process(); process.executableURL = executable
        process.arguments = ["--profile-directory=\(profile)", "--new-window"] + urls
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private static func appendTabs(windowID: Int, urls: [String]) throws {
        let list = NSAppleEventDescriptor.list()
        for (index, url) in urls.enumerated() { list.insert(NSAppleEventDescriptor(string: url), at: index + 1) }
        _ = try call("appendtabs", arguments: [NSAppleEventDescriptor(int32: Int32(windowID)), list])
    }
    private static func selectTab(windowID: Int, index: Int) throws {
        _ = try call("selecttab", arguments: [NSAppleEventDescriptor(int32: Int32(windowID)), NSAppleEventDescriptor(int32: Int32(index))])
    }
    private static func call(_ handler: String, arguments: [NSAppleEventDescriptor]) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: handler), forKeyword: AEKeyword(keyASSubroutineName))
        let parameters = NSAppleEventDescriptor.list()
        for (index, descriptor) in arguments.enumerated() { parameters.insert(descriptor, at: index + 1) }
        event.setParam(parameters, forKeyword: AEKeyword(keyDirectObject))
        return try execute(restoreScript, event: event)
    }
    private static func execute(_ source: String, event: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else { throw ScreenControlError.message("Chrome automation could not be prepared.") }
        var error: NSDictionary?
        let result = event.map { script.executeAppleEvent($0, error: &error) } ?? script.executeAndReturnError(&error)
        if let error {
            let number = error[NSAppleScript.errorNumber] as? Int ?? 0
            if number == -1743 || number == -1744 {
                throw ScreenControlError.message("Allow ScreenControl to control Google Chrome in System Settings → Privacy & Security → Automation, then recapture. Chrome tab access is separate from Accessibility.")
            }
            throw ScreenControlError.message("Chrome tab access failed (\(number)). Check that Chrome is responsive and retry.")
        }
        return result
    }
    static func framesMatch(_ a: Frame, _ b: Frame) -> Bool {
        abs(a.x - b.x) < 8 && abs(a.y - b.y) < 8 && abs(a.width - b.width) < 8 && abs(a.height - b.height) < 8
    }
    private static func area(_ rect: CGRect) -> Double { rect.isNull ? 0 : rect.width * rect.height }

    private static let captureScript = """
    with timeout of 10 seconds
        tell application id "com.google.Chrome"
            set capturedWindows to {}
            repeat with browserWindow in windows
                if mode of browserWindow is "normal" then
                    set capturedTabs to {}
                    repeat with browserTab in tabs of browserWindow
                        set end of capturedTabs to {(title of browserTab as text), (URL of browserTab as text)}
                    end repeat
                    set end of capturedWindows to {(id of browserWindow as text), (name of browserWindow as text), (bounds of browserWindow), (active tab index of browserWindow), capturedTabs}
                end if
            end repeat
            return capturedWindows
        end tell
    end timeout
    """
    private static let restoreScript = """
    on appendtabs(windowIdentifier, urlsToOpen)
        with timeout of 10 seconds
            tell application id "com.google.Chrome"
                set targetWindow to window id windowIdentifier
                repeat with tabURL in urlsToOpen
                    make new tab at end of tabs of targetWindow with properties {URL:(contents of tabURL)}
                end repeat
            end tell
        end timeout
    end appendtabs
    on selecttab(windowIdentifier, tabIndex)
        tell application id "com.google.Chrome"
            set active tab index of window id windowIdentifier to tabIndex
        end tell
    end selecttab
    """
}

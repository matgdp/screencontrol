import Foundation

struct Frame: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    init(_ rect: CGRect) { x = rect.minX; y = rect.minY; width = rect.width; height = rect.height }
    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    func normalized(in display: Frame) -> Frame {
        Frame(x: (x - display.x) / max(display.width, 1), y: (y - display.y) / max(display.height, 1),
              width: width / max(display.width, 1), height: height / max(display.height, 1))
    }
    func placed(in display: Frame) -> Frame {
        let w = min(max(width * display.width, 100), display.width)
        let h = min(max(height * display.height, 80), display.height)
        return Frame(x: min(max(display.x + x * display.width, display.x), display.x + display.width - w),
                     y: min(max(display.y + y * display.height, display.y), display.y + display.height - h), width: w, height: h)
    }
}

struct DisplayInfo: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var frame: Frame
    var visibleFrame: Frame
    var isMain: Bool
    var isBuiltIn: Bool
}

struct DisplayLayout: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var displays: [DisplayInfo]
}

struct WindowPlacement: Codable, Identifiable, Equatable {
    var id = UUID()
    var bundleID: String
    var appName: String
    var title: String
    var document: String?
    var displayID: String
    var relativeFrame: Frame
    var chrome: ChromeWindowState? = nil
}

struct Workspace: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var windows: [WindowPlacement]
}

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case displays, arrange, open, connectSidecar, disconnectSidecar, enableKeepAwake, disableKeepAwake, toggleKeepAwake
    var keepAwakeCommand: KeepAwakeCommand? {
        switch self {
        case .enableKeepAwake: return .enable
        case .disableKeepAwake: return .disable
        case .toggleKeepAwake: return .toggle
        default: return nil
        }
    }
    var isKeepAwake: Bool { keepAwakeCommand != nil }
    var isSidecar: Bool { self == .connectSidecar || self == .disconnectSidecar }
    var isWorkspace: Bool { self == .arrange || self == .open }
    var id: String { rawValue }
    var label: String {
        switch self {
        case .displays: return "Apply display setup"
        case .arrange: return "Arrange existing windows"
        case .open: return "Open and arrange workspace"
        case .connectSidecar: return "Connect Sidecar"
        case .disconnectSidecar: return "Disconnect Sidecar"
        case .enableKeepAwake: return "Turn Keep Awake on"
        case .disableKeepAwake: return "Turn Keep Awake off"
        case .toggleKeepAwake: return "Toggle Keep Awake"
        }
    }
    var icon: String { isKeepAwake ? "cup.and.saucer.fill" : (isSidecar ? "ipad.and.arrow.forward" : (self == .displays ? "display.2" : (self == .open ? "apps.iphone" : "macwindow.on.rectangle"))) }
}

enum RepeatBehavior: String, Codable, CaseIterable, Identifiable {
    case reapply, toggleHide, toggleClose, toggleQuit
    var id: String { rawValue }
    var label: String {
        switch self {
        case .reapply: return "Reapply layout"
        case .toggleHide: return "Show / minimize workspace windows"
        case .toggleClose: return "Open / close workspace windows"
        case .toggleQuit: return "Open / quit workspace apps"
        }
    }
}

struct KeyBinding: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String
}

struct SavedAction: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var kind: ActionKind
    var targetID: UUID
    var repeatBehavior: RepeatBehavior = .reapply
    var fallbackToMain = true
    var hotKey: KeyBinding?
    var sidecar: SidecarOptions? = nil
    var keepAwake: KeepAwakeOptions? = nil
    var url: URL { URL(string: "\(AppIdentity.actionScheme)://run/\(id.uuidString)")! }
}

struct SidecarOptions: Codable, Equatable {
    var deviceName: String
    var displayID: String? = nil
    var layoutID: UUID? = nil
}

enum SidecarVerification {
    static func selectionPoint(in frame: Frame) -> CGPoint? {
        guard [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite),
              frame.width >= 8, frame.height >= 8 else { return nil }
        let point = CGPoint(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
        return point.x.isFinite && point.y.isFinite ? point : nil
    }
    static func matchesSettingsPane(_ label: String, name: String) -> Bool {
        let value = normalized(label), prefix = "display settings for "
        guard value.hasPrefix(prefix) else { return false }
        return matchesDevice(String(value.dropFirst(prefix.count)), name: name)
    }
    static func isDisconnectControl(role: String, labels: [String]) -> Bool {
        role == "AXButton" && labels.contains { normalized($0) == "disconnect" }
    }
    static func isAddDisplayControl(role: String, identifier: String?, labels: [String]) -> Bool {
        guard ["AXMenuButton", "AXPopUpButton", "AXButton"].contains(role) else { return false }
        let names = labels.map(normalized)
        if identifier == "plus" || names.contains("add") { return true }
        // Arrange also has a "Display settings for …" description, but is a
        // plain button. Only the menu control uses this description fallback.
        return ["AXMenuButton", "AXPopUpButton"].contains(role) && names.contains { $0.hasPrefix("display settings for ") }
    }
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }
    static func matchesDevice(_ label: String, name: String) -> Bool {
        let value = normalized(label), device = normalized(name)
        return !device.isEmpty && (value == device || value == "airplay video " + device)
    }
    static func changedDisplay(before: Set<String>, after: Set<String>, connecting: Bool) -> String? {
        let added = after.subtracting(before), removed = before.subtracting(after)
        if connecting { return removed.isEmpty && added.count == 1 ? added.first : nil }
        return added.isEmpty && removed.count == 1 ? removed.first : nil
    }
}

struct Configuration: Codable {
    var version = 1
    var displayLayouts: [DisplayLayout] = []
    var workspaces: [Workspace] = []
    var actions: [SavedAction] = []
}

enum ScreenControlError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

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
    case displays, arrange, open
    var id: String { rawValue }
    var label: String {
        switch self { case .displays: return "Apply display setup"; case .arrange: return "Arrange existing windows"; case .open: return "Open and arrange workspace" }
    }
    var icon: String { self == .displays ? "display.2" : (self == .open ? "apps.iphone" : "macwindow.on.rectangle") }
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
    var url: URL { URL(string: "\(AppIdentity.actionScheme)://run/\(id.uuidString)")! }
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

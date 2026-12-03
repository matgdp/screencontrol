import Foundation
import ApplicationServices

@main
struct SmokeTests {
    @MainActor static func main() throws {
        var passed = 0
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            guard condition() else { fatalError("FAIL: \(name)") }
            passed += 1; print("PASS: \(name)")
        }
        func display(_ id: String, _ x: Double, _ y: Double, main: Bool = false) -> DisplayInfo {
            let f = Frame(x: x, y: y, width: 1000, height: 700)
            return DisplayInfo(id: id, name: id, frame: f, visibleFrame: f, isMain: main, isBuiltIn: false)
        }
        let primary = display("main", 0, 0, main: true)
        try ArrangementGeometry.validate([primary, display("left", -1000, 0), display("above", 0, -700)])
        passed += 1; print("PASS: displays above and left of primary")
        for (name, other) in [("gap", display("gap", 1100, 0)), ("overlap", display("overlap", 500, 0)), ("NaN", display("nan", .nan, 0))] {
            do { try ArrangementGeometry.validate([primary, other]); fatalError("FAIL: accepted \(name)") }
            catch { passed += 1; print("PASS: reject \(name)") }
        }
        let fixed = Frame(x: 0, y: 0, width: 1920, height: 1080)
        let snapped = ArrangementGeometry.snapped(Frame(x: 1900, y: 100, width: 1280, height: 800), to: [fixed])
        check(snapped.x == 1920 && snapped.y == 100, "drag snaps to shared edge")
        let laptop = Frame(x: 0, y: 25, width: 900, height: 600)
        let normalized = Frame(x: -1800, y: 50, width: 1700, height: 1000).normalized(in: Frame(x: -1920, y: 25, width: 1920, height: 1055))
        check(laptop.rect.contains(normalized.placed(in: laptop).rect), "missing-display fallback fits smaller screen")
        check(ActionDecision.resolve(behavior: .toggleClose, previouslyApplied: false, allPresent: true, allMinimized: false) == .apply, "first toggle press arranges")
        check(ActionDecision.resolve(behavior: .toggleClose, previouslyApplied: true, allPresent: true, allMinimized: false) == .close, "second toggle press closes")
        check(ActionDecision.resolve(behavior: .toggleClose, previouslyApplied: true, allPresent: false, allMinimized: false) == .apply, "manual closure causes restore")
        check(ActionDecision.resolve(behavior: .reapply, previouslyApplied: true, allPresent: true, allMinimized: false) == .apply, "reapply never closes")
        check(ActionDecision.resolve(behavior: .toggleHide, previouslyApplied: true, allPresent: true, allMinimized: true) == .apply, "minimized windows restore")
        let element = AXUIElementCreateApplication(0)
        func live(_ title: String, app: String = "test.app") -> LiveWindow {
            LiveWindow(element: element, bundleID: app, appName: app, title: title, document: nil, frame: fixed, minimized: false)
        }
        let target = WindowPlacement(bundleID: "test.app", appName: "Test", title: "Document", displayID: "main", relativeFrame: normalized)
        check(WindowService.matches([target], in: [live("Document"), live("Document")], allowSingleWindowFallback: false).isEmpty, "ambiguous titles never close an arbitrary window")
        check(WindowService.matches([target], in: [live("Changed title")], allowSingleWindowFallback: true).count == 1, "single-window arrange tolerates title changes")
        check(WindowService.matches([target], in: [live("Changed title")], allowSingleWindowFallback: false).isEmpty, "destructive matching requires saved identity")
        check(WindowService.matches([target], in: [live("Document", app: "other.app")], allowSingleWindowFallback: true).isEmpty, "matching never crosses apps")
        let action = SavedAction(name: "Home", kind: .displays, targetID: UUID())
        let config = Configuration(actions: [action])
        let decoded = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config))
        check(decoded.actions == config.actions, "configuration roundtrip preserves action identity")
        print("\(passed) Swift smoke checks passed")
    }
}

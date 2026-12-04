import XCTest
@testable import ScreenControl

final class LayoutTests: XCTestCase {
    private func display(_ id: String, _ x: Double, _ y: Double, _ w: Double = 1000, _ h: Double = 700, main: Bool = false) -> DisplayInfo {
        let frame = Frame(x: x, y: y, width: w, height: h)
        return DisplayInfo(id: id, name: id, frame: frame, visibleFrame: frame, isMain: main, isBuiltIn: false)
    }

    func testMonitorAboveAndLeftOfMainAreValid() throws {
        try ArrangementGeometry.validate([display("main", 0, 0, main: true), display("above", 0, -700), display("left", -1000, 0)])
    }
    func testDisconnectedOrOverlappingDisplaysAreRejected() {
        XCTAssertThrowsError(try ArrangementGeometry.validate([display("main", 0, 0, main: true), display("gap", 1100, 0)]))
        XCTAssertThrowsError(try ArrangementGeometry.validate([display("main", 0, 0, main: true), display("overlap", 500, 0)]))
        XCTAssertThrowsError(try ArrangementGeometry.validate([display("main", .nan, 0, main: true)]))
    }
    func testDragSnapsToAnEdgeWithoutOverlap() {
        let fixed = Frame(x: 0, y: 0, width: 1920, height: 1080)
        let moved = Frame(x: 1900, y: 100, width: 1280, height: 800)
        let result = ArrangementGeometry.snapped(moved, to: [fixed])
        XCTAssertEqual(result.x, 1920)
        XCTAssertEqual(result.y, 100)
    }
    func testFallbackFitsWindowsInsideSmallerScreenWithDifferentOrigin() {
        let original = Frame(x: -1920, y: 25, width: 1920, height: 1055)
        let window = Frame(x: -1800, y: 50, width: 1700, height: 1000)
        let laptop = Frame(x: 0, y: 25, width: 900, height: 600)
        let restored = window.normalized(in: original).placed(in: laptop).rect
        XCTAssertTrue(laptop.rect.contains(restored))
    }
    func testFirstPressAppliesAndManualClosureDoesNotCauseAnotherClose() {
        XCTAssertEqual(ActionDecision.resolve(behavior: .toggleClose, previouslyApplied: false, allPresent: true, allMinimized: false), .apply)
        XCTAssertEqual(ActionDecision.resolve(behavior: .toggleClose, previouslyApplied: true, allPresent: true, allMinimized: false), .close)
        XCTAssertEqual(ActionDecision.resolve(behavior: .toggleClose, previouslyApplied: true, allPresent: false, allMinimized: false), .apply)
        XCTAssertEqual(ActionDecision.resolve(behavior: .toggleQuit, previouslyApplied: true, allPresent: false, allMinimized: false), .apply)
    }
    func testRepeatReapplyNeverClosesAndMinimizedWindowsRestore() {
        XCTAssertEqual(ActionDecision.resolve(behavior: .reapply, previouslyApplied: true, allPresent: true, allMinimized: false), .apply)
        XCTAssertEqual(ActionDecision.resolve(behavior: .toggleHide, previouslyApplied: true, allPresent: true, allMinimized: false), .minimize)
        XCTAssertEqual(ActionDecision.resolve(behavior: .toggleHide, previouslyApplied: true, allPresent: true, allMinimized: true), .apply)
    }
    func testConfigurationRoundTripPreservesIndependentShortcuts() throws {
        let first = SavedAction(name: "Home", kind: .displays, targetID: UUID())
        let second = SavedAction(name: "Work", kind: .open, targetID: UUID(), repeatBehavior: .toggleClose,
                                 hotKey: KeyBinding(keyCode: 13, modifiers: 768, label: "⌃⌘W"))
        let config = Configuration(actions: [first, second])
        let decoded = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.actions, config.actions)
        XCTAssertNotEqual(first.url, second.url)
    }
}

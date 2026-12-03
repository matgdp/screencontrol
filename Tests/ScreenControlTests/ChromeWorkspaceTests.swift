import XCTest
import ApplicationServices
@testable import ScreenControl

final class ChromeWorkspaceTests: XCTestCase {
    func testTabPlanPreservesIntentionalDuplicatesAndExtraExistingTabs() {
        let saved = ["https://example.com/a", "https://example.com/a", "https://example.com/b"]
        let existing = ["https://example.com/a", "https://example.com/extra"]
        XCTAssertEqual(ChromeTabPlan.missing(saved: saved, existing: existing), ["https://example.com/a", "https://example.com/b"])
        XCTAssertEqual(ChromeTabPlan.missing(saved: saved, existing: existing + ["https://example.com/a", "https://example.com/b"]), [])
        XCTAssertEqual(ChromeTabPlan.matchedIndices(saved: saved, existing: existing + ["https://example.com/a", "https://example.com/b"]), [0, 2, 3])
    }
    func testURLRulesDoNotExecuteCapturedJavascriptOrTemporaryLinks() {
        for url in ["javascript:alert(1)", "data:text/html,test", "blob:https://example.com/123", "--new-window", "https://example.com/\n--profile-directory=Other", ""] {
            XCTAssertFalse(ChromeTabPlan.isRestorable(url), url)
        }
        for url in ["https://example.com/a?x=1#tab", "chrome://newtab/", "about:blank", "file:///tmp/report.pdf"] {
            XCTAssertTrue(ChromeTabPlan.isRestorable(url), url)
        }
        XCTAssertEqual(ChromeTabPlan.missing(saved: ["https://example.com"], existing: ["https://example.com/"]), [])
    }
    func testAllTabsAndActiveSelectionSurviveSerialization() throws {
        var state = ChromeWindowState(source: ChromeWindowHandle(session: "session-1", windowID: 25),
            tabs: [ChromeTab(title: "One", url: "https://example.com/1"), ChromeTab(title: "Two", url: "https://example.com/2"), ChromeTab(title: "Three", url: "https://example.com/3")],
            activeTabIndex: 2, profileDirectory: "Profile 2", profileName: "Work")
        state.tabs[0].included = false
        let decoded = try JSONDecoder().decode(ChromeWindowState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.tabs.count, 3)
        XCTAssertEqual(decoded.selectedTabs.map(\.title), ["Two", "Three"])
        XCTAssertEqual(decoded.selectedActiveIndex, 1)
    }
    func testOlderWindowLayoutsDecodeWithoutBrowserState() throws {
        let data = Data("""
        {"id":"2916B686-2943-41D9-BFC4-29C3B1F331EF","bundleID":"com.google.Chrome","appName":"Chrome","title":"One active tab","displayID":"display","relativeFrame":{"x":0,"y":0,"width":1,"height":1}}
        """.utf8)
        let decoded = try JSONDecoder().decode(WindowPlacement.self, from: data)
        XCTAssertNil(decoded.chrome)
    }
    func testProfilesExcludePathsAndDoNotGuessBetweenSameNames() throws {
        let data = Data("""
        {"profile":{"info_cache":{"Default":{"name":"Personal"},"Profile 1":{"name":"Work"},"../outside":{"name":"Bad"}}}}
        """.utf8)
        let profiles = try ChromeProfileCatalog.decode(data)
        XCTAssertEqual(profiles.count, 2)
        XCTAssertEqual(ChromeProfileCatalog.inferredProfile(title: "Page - Google Chrome - Work", profiles: profiles)?.id, "Profile 1")
        XCTAssertNil(ChromeProfileCatalog.inferredProfile(title: "Work website - Google Chrome", profiles: profiles))
        XCTAssertNil(ChromeProfileCatalog.inferredProfile(title: "Annual Report - Work", profiles: profiles))
        XCTAssertNil(ChromeProfileCatalog.inferredProfile(title: "Page - Work", profiles: [ChromeProfile(id: "Default", name: "Work"), ChromeProfile(id: "Profile 1", name: "Work")]))
    }
    @MainActor func testChromeWindowMatchingUsesIdentityWhenActiveTabChanges() async {
        let frame = Frame(x: 0, y: 0, width: 900, height: 600)
        let state = ChromeWindowState(source: ChromeWindowHandle(session: "run-1", windowID: 10), tabs: [ChromeTab(title: "First", url: "https://example.com")], activeTabIndex: 0)
        let target = WindowPlacement(bundleID: "com.google.Chrome", appName: "Chrome", title: "Old active tab", displayID: "main", relativeFrame: frame, chrome: state)
        let element = AXUIElementCreateApplication(0)
        let right = LiveWindow(element: element, bundleID: "com.google.Chrome", appName: "Chrome", title: "Different active tab", document: nil, frame: frame, minimized: false, chromeHandle: state.source)
        let wrong = LiveWindow(element: element, bundleID: "com.google.Chrome", appName: "Chrome", title: "Old active tab", document: nil, frame: frame, minimized: false, chromeHandle: ChromeWindowHandle(session: "run-2", windowID: 10))
        XCTAssertEqual(WindowService.matches([target], in: [right, wrong], allowSingleWindowFallback: true).count, 1)
        XCTAssertTrue(WindowService.matches([target], in: [wrong], allowSingleWindowFallback: true).isEmpty)
    }
}

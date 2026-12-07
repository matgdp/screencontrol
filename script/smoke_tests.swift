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
        let savedTabs = ["https://example.com/a", "https://example.com/a", "https://example.com/b"]
        let existingTabs = ["https://example.com/a", "https://example.com/extra"]
        let missingTabs = ChromeTabPlan.missing(saved: savedTabs, existing: existingTabs)
        check(missingTabs == ["https://example.com/a", "https://example.com/b"], "intentional duplicate tabs retain their saved count")
        check(ChromeTabPlan.missing(saved: savedTabs, existing: existingTabs + missingTabs).isEmpty, "repeat restoration does not create duplicates")
        check(ChromeTabPlan.matchedIndices(saved: savedTabs, existing: existingTabs + missingTabs) == [0, 2, 3], "active-tab lookup distinguishes duplicate URLs")
        check(!ChromeTabPlan.isRestorable("javascript:alert(1)") && !ChromeTabPlan.isRestorable("data:text/html,test") && !ChromeTabPlan.isRestorable("blob:https://example.com/abc"), "captured script and temporary URLs are never executed")
        check(ChromeTabPlan.isRestorable("chrome://newtab/") && ChromeTabPlan.isRestorable("https://example.com/a?b=c#d"), "normal and new-tab URLs restore")
        let tabState = ChromeWindowState(source: ChromeWindowHandle(session: "test", windowID: 1), tabs: [ChromeTab(title: "One", url: "https://example.com/1"), ChromeTab(title: "Two", url: "https://example.com/2")], activeTabIndex: 1, profileDirectory: "Profile 1", profileName: "Work")
        let decodedState = try JSONDecoder().decode(ChromeWindowState.self, from: JSONEncoder().encode(tabState))
        check(decodedState == tabState && decodedState.tabs.count == 2, "all tabs and profile survive save and reload")
        let oldJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(target)) as! [String: Any]
        let oldPlacement = try JSONDecoder().decode(WindowPlacement.self, from: JSONSerialization.data(withJSONObject: oldJSON.filter { $0.key != "chrome" }))
        check(oldPlacement.chrome == nil, "existing workspace data remains compatible")
        check(!ChromeProfileCatalog.validDirectory("../outside") && !ChromeProfileCatalog.validDirectory("Profile/1"), "profile selectors reject paths outside Chrome data")
        let catalog = [ChromeProfile(id: "Default", name: "Personal"), ChromeProfile(id: "Profile 1", name: "Work")]
        check(ChromeProfileCatalog.inferredProfile(title: "Page - Google Chrome - Work", profiles: catalog)?.id == "Profile 1", "profile inference uses the explicit title suffix")
        check(ChromeProfileCatalog.inferredProfile(title: "Work website - Google Chrome", profiles: catalog) == nil, "website titles cannot guess a Chrome profile")
        check(SidecarVerification.matchesDevice("Airplay Video Work iPad", name: "work ipad"), "Sidecar device labels tolerate whitespace and case")
        check(!SidecarVerification.matchesDevice("Work iPad Pro", name: "Work iPad"), "Sidecar never selects a partial device name")
        let beforeSidecar: Set<String> = ["main", "desk"]
        check(SidecarVerification.changedDisplay(before: beforeSidecar, after: ["main", "desk", "ipad"], connecting: true) == "ipad", "Sidecar connect requires one new display")
        check(SidecarVerification.changedDisplay(before: ["main", "desk", "ipad"], after: beforeSidecar, connecting: false) == "ipad", "Sidecar disconnect requires the display to disappear")
        check(SidecarVerification.changedDisplay(before: beforeSidecar, after: ["main", "ipad"], connecting: true) == nil, "Sidecar rejects a concurrent monitor replacement")
        check(SidecarVerification.changedDisplay(before: beforeSidecar, after: beforeSidecar, connecting: true) == nil, "A Sidecar click alone is not confirmation")
        let sidecarAction = SavedAction(name: "Connect", kind: .connectSidecar, targetID: UUID(), sidecar: SidecarOptions(deviceName: "Work iPad", layoutID: UUID()))
        let sidecarConfig = Configuration(version: 3, actions: [sidecarAction])
        let decodedSidecar = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(sidecarConfig))
        check(decodedSidecar.actions == [sidecarAction], "Sidecar actions preserve the iPad and linked layout")
        check(!ActionKind.disconnectSidecar.isWorkspace && action.sidecar == nil, "Sidecar actions remain separate from legacy workspaces")
        check(SidecarVerification.isAddDisplayControl(role: "AXMenuButton", identifier: nil, labels: ["Display settings for HP 27es"]), "Sidecar recognizes an unlabeled Add menu")
        check(SidecarVerification.isAddDisplayControl(role: "AXPopUpButton", identifier: "plus", labels: []), "Sidecar recognizes alternate Add control roles")
        check(!SidecarVerification.isAddDisplayControl(role: "AXButton", identifier: nil, labels: ["Display settings for HP 27es"]), "Sidecar never mistakes Arrange for Add")
        check(SidecarVerification.matchesSettingsPane("Display settings for Airplay Video Work iPad", name: "Work iPad"), "Sidecar accepts the iPad details-pane alias")
        check(!SidecarVerification.matchesSettingsPane("Display settings for HP 27es", name: "Work iPad"), "Sidecar rejects another display's details pane")
        check(SidecarVerification.isDisconnectControl(role: "AXButton", labels: ["Disconnect"]), "Sidecar recognizes a named Disconnect button")
        check(!SidecarVerification.isDisconnectControl(role: "AXStaticText", labels: ["Disconnect"]), "Sidecar rejects non-button Disconnect labels")
        check(SidecarVerification.selectionPoint(in: Frame(x: -800, y: -100, width: 120, height: 80)) == CGPoint(x: -740, y: -60), "Sidecar selection bounds support displays left of the main screen")
        check(SidecarVerification.selectionPoint(in: Frame(x: .nan, y: 0, width: 120, height: 80)) == nil, "Sidecar rejects invalid selection bounds")
        var powerIDs: [UInt32: Bool] = [:], nextPowerID: UInt32 = 1
        let powerClient = KeepAwakePowerClient(acquire: { display in
            let id = nextPowerID; nextPowerID += 1; powerIDs[id] = display; return id
        }, release: { powerIDs.removeValue(forKey: $0) })
        let awake = KeepAwakeService(power: powerClient)
        check(!awake.isActive && powerIDs.isEmpty, "Keep Awake starts off without acquiring power assertions")
        try awake.start(KeepAwakeOptions(keepDisplayAwake: false, durationMinutes: 15))
        let oldSessionID = awake.session!.id
        check(powerIDs.count == 1 && powerIDs.values.first == false, "Keep Awake supports system-only mode")
        try awake.start(KeepAwakeOptions(keepDisplayAwake: true, durationMinutes: 30))
        check(powerIDs.count == 1 && powerIDs.values.first == true, "Changing Keep Awake modes releases the previous assertion")
        awake.expire(oldSessionID)
        check(awake.isActive, "An old Keep Awake timer cannot stop a newer session")
        awake.expire(awake.session!.id)
        check(!awake.isActive && powerIDs.isEmpty, "Keep Awake expiration releases the current assertion")
        try awake.apply(.toggle); check(awake.isActive, "Keep Awake Toggle starts an inactive session")
        try awake.apply(.toggle); check(!awake.isActive && powerIDs.isEmpty, "Keep Awake Toggle stops an active session")
        try awake.stop(); check(powerIDs.isEmpty, "Repeated Keep Awake Off is harmless")
        check(!KeepAwakeOptions(durationMinutes: -1).isValid && KeepAwakeOptions(durationMinutes: 0).isValid, "Keep Awake validates finite and indefinite durations")
        let awakeAction = SavedAction(name: "Stay awake", kind: .enableKeepAwake, targetID: UUID(), keepAwake: KeepAwakeOptions(durationMinutes: 60))
        let awakeRoundTrip = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(Configuration(version: 4, actions: [awakeAction])))
        check(awakeRoundTrip.actions == [awakeAction] && action.keepAwake == nil, "Keep Awake configuration preserves existing action compatibility")
        print("\(passed) Swift smoke checks passed")
    }
}

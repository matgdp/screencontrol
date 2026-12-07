import XCTest
@testable import ScreenControl

final class SidecarTests: XCTestCase {
    func testDisconnectLookupUsesExactDeviceAndAcceptsPaneAliases() {
        XCTAssertTrue(SidecarVerification.matchesSettingsPane("Display settings for Work iPad", name: "Work iPad"))
        XCTAssertTrue(SidecarVerification.matchesSettingsPane("Display settings for Airplay Video Work iPad", name: "work ipad"))
        XCTAssertFalse(SidecarVerification.matchesSettingsPane("Display settings for HP 27es", name: "Work iPad"))
        XCTAssertFalse(SidecarVerification.matchesSettingsPane("Display settings for Work iPad Pro", name: "Work iPad"))
        XCTAssertTrue(SidecarVerification.isDisconnectControl(role: "AXButton", labels: ["Disconnect"]))
        XCTAssertFalse(SidecarVerification.isDisconnectControl(role: "AXButton", labels: ["Disconnect other iPad"]))
        XCTAssertFalse(SidecarVerification.isDisconnectControl(role: "AXStaticText", labels: ["Disconnect"]))
    }
    func testSelectionPointSupportsLeftHandMonitorsAndRejectsBadBounds() {
        XCTAssertEqual(SidecarVerification.selectionPoint(in: Frame(x: -800, y: -100, width: 120, height: 80)), CGPoint(x: -740, y: -60))
        XCTAssertNil(SidecarVerification.selectionPoint(in: Frame(x: 0, y: 0, width: 0, height: 80)))
        XCTAssertNil(SidecarVerification.selectionPoint(in: Frame(x: .nan, y: 0, width: 120, height: 80)))
        XCTAssertNil(SidecarVerification.selectionPoint(in: Frame(x: 0, y: 0, width: 120, height: .infinity)))
    }
    func testAddDisplayControlHandlesRoleVariationsWithoutSelectingArrange() {
        XCTAssertTrue(SidecarVerification.isAddDisplayControl(role: "AXMenuButton", identifier: nil, labels: ["Display settings for HP 27es"]))
        XCTAssertTrue(SidecarVerification.isAddDisplayControl(role: "AXPopUpButton", identifier: "plus", labels: []))
        XCTAssertTrue(SidecarVerification.isAddDisplayControl(role: "AXButton", identifier: nil, labels: ["Add"]))
        XCTAssertFalse(SidecarVerification.isAddDisplayControl(role: "AXButton", identifier: nil, labels: ["Display settings for HP 27es"]))
        XCTAssertFalse(SidecarVerification.isAddDisplayControl(role: "AXPopUpButton", identifier: "resolutionSection", labels: ["Use as"]))
        XCTAssertFalse(SidecarVerification.isAddDisplayControl(role: "AXStaticText", identifier: nil, labels: ["Add"]))
    }
    func testDeviceMatchingRequiresTheWholeName() {
        XCTAssertTrue(SidecarVerification.matchesDevice("Airplay Video Work iPad", name: "work ipad"))
        XCTAssertTrue(SidecarVerification.matchesDevice("Work iPad", name: "Work iPad"))
        XCTAssertFalse(SidecarVerification.matchesDevice("Work iPad Pro", name: "Work iPad"))
        XCTAssertFalse(SidecarVerification.matchesDevice("Disconnect Work iPad", name: "Work iPad"))
        XCTAssertFalse(SidecarVerification.matchesDevice("", name: ""))
    }

    func testVerificationRejectsConcurrentOrMissingDisplayChanges() {
        let original: Set<String> = ["built-in", "desk"]
        XCTAssertEqual(SidecarVerification.changedDisplay(before: original, after: original.union(["ipad"]), connecting: true), "ipad")
        XCTAssertEqual(SidecarVerification.changedDisplay(before: original.union(["ipad"]), after: original, connecting: false), "ipad")
        XCTAssertNil(SidecarVerification.changedDisplay(before: original, after: original, connecting: true))
        XCTAssertNil(SidecarVerification.changedDisplay(before: original, after: ["built-in", "ipad"], connecting: true))
        XCTAssertNil(SidecarVerification.changedDisplay(before: original, after: original.union(["ipad", "another"]), connecting: true))
        XCTAssertNil(SidecarVerification.changedDisplay(before: original, after: [], connecting: false))
    }

    func testSidecarActionsRoundTripAndOlderActionsStillDecode() throws {
        let layout = UUID()
        let action = SavedAction(name: "Connect tablet", kind: .connectSidecar, targetID: UUID(),
                                 sidecar: SidecarOptions(deviceName: "Work iPad", displayID: "ipad-id", layoutID: layout))
        let config = Configuration(version: 3, actions: [action])
        let decoded = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.actions, [action])
        XCTAssertEqual(decoded.actions.first?.sidecar?.layoutID, layout)
        let old = SavedAction(name: "Existing", kind: .open, targetID: UUID(), repeatBehavior: .toggleHide)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "sidecar")
        let decodedOld = try JSONDecoder().decode(SavedAction.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decodedOld, old)
        XCTAssertNil(decodedOld.sidecar)
        XCTAssertTrue(ActionKind.open.isWorkspace)
        XCTAssertFalse(ActionKind.disconnectSidecar.isWorkspace)
    }
}

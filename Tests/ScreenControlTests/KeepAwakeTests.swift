import XCTest
import IOKit.pwr_mgt
@testable import ScreenControl

@MainActor
private final class FakeKeepAwakePower {
    var next: UInt32 = 1
    var active: [UInt32: Bool] = [:]
    var failAcquire = false
    var failRelease: UInt32?
    var failAllReleases = false
    var client: KeepAwakePowerClient {
        KeepAwakePowerClient(acquire: { display in
            if self.failAcquire { throw ScreenControlError.message("Acquire failed") }
            let id = self.next; self.next += 1; self.active[id] = display; return id
        }, release: { id in
            if self.failAllReleases || self.failRelease == id { throw ScreenControlError.message("Release failed") }
            self.active.removeValue(forKey: id)
        })
    }
}

final class KeepAwakeTests: XCTestCase {
    @MainActor func testModeReplacementAndRepeatedStopReleaseOwnedAssertions() async throws {
        let power = FakeKeepAwakePower()
        let awake = KeepAwakeService(power: power.client)
        XCTAssertFalse(awake.isActive)
        XCTAssertTrue(power.active.isEmpty)
        try awake.start(KeepAwakeOptions(keepDisplayAwake: false))
        XCTAssertEqual(power.active.values.first, false)
        try awake.start(KeepAwakeOptions(keepDisplayAwake: true))
        XCTAssertEqual(power.active.count, 1)
        XCTAssertEqual(power.active.values.first, true)
        try awake.stop(); try awake.stop()
        XCTAssertFalse(awake.isActive)
        XCTAssertTrue(power.active.isEmpty)
    }

    @MainActor func testExplicitOnOffAndToggleBehaviors() async throws {
        let backend = FakeKeepAwakePower(), service = KeepAwakeService(power: backend.client)
        try service.apply(.disable)
        XCTAssertTrue(backend.active.isEmpty)
        try service.apply(.enable, options: KeepAwakeOptions(durationMinutes: 30))
        let first = service.session!.id
        try service.apply(.enable, options: KeepAwakeOptions(durationMinutes: 60))
        XCTAssertNotEqual(service.session?.id, first)
        XCTAssertEqual(backend.active.count, 1)
        XCTAssertEqual(service.session?.options.durationMinutes, 60)
        try service.apply(.toggle)
        XCTAssertFalse(service.isActive)
        try service.apply(.toggle)
        XCTAssertTrue(service.isActive)
        try service.stop()
    }

    @MainActor func testFailedAcquisitionAndReleasePreserveTheCurrentSession() async throws {
        let backend = FakeKeepAwakePower(), awake = KeepAwakeService(power: backend.client)
        try awake.start(.init())
        let original = awake.session
        backend.failAcquire = true
        XCTAssertThrowsError(try awake.start(KeepAwakeOptions(keepDisplayAwake: false)))
        XCTAssertEqual(awake.session, original)
        backend.failAcquire = false; backend.failRelease = 1
        XCTAssertThrowsError(try awake.start(KeepAwakeOptions(keepDisplayAwake: false)))
        XCTAssertEqual(awake.session, original)
        XCTAssertEqual(backend.active.count, 1)
        XCTAssertThrowsError(try awake.stop())
        XCTAssertTrue(awake.isActive)
        backend.failRelease = nil; try awake.stop()
        XCTAssertTrue(backend.active.isEmpty)
    }

    @MainActor func testExpiredOldTimerCannotStopANewerSession() async throws {
        let backend = FakeKeepAwakePower(), awake = KeepAwakeService(power: backend.client)
        XCTAssertThrowsError(try awake.start(KeepAwakeOptions(durationMinutes: -1)))
        XCTAssertTrue(backend.active.isEmpty)
        try awake.start(KeepAwakeOptions(durationMinutes: 15))
        let oldID = awake.session!.id
        XCTAssertNotNil(awake.session?.endsAt)
        try awake.start(.init())
        awake.expire(oldID)
        XCTAssertTrue(awake.isActive)
        XCTAssertNil(awake.session?.endsAt)
        awake.expire(awake.session!.id)
        XCTAssertFalse(awake.isActive)
        XCTAssertTrue(backend.active.isEmpty)
    }

    @MainActor func testFailedRollbackRetainsBothAssertionsForLaterCleanup() async throws {
        let backend = FakeKeepAwakePower(), awake = KeepAwakeService(power: backend.client)
        try awake.start(.init())
        backend.failAllReleases = true
        XCTAssertThrowsError(try awake.start(KeepAwakeOptions(keepDisplayAwake: false)))
        XCTAssertEqual(backend.active.count, 2)
        XCTAssertNotNil(awake.lastError)
        backend.failAllReleases = false
        try awake.stop()
        XCTAssertTrue(backend.active.isEmpty)
        XCTAssertFalse(awake.isActive)
    }

    func testOptionsAndSchemaFourRoundTripWithoutChangingLegacyActions() throws {
        let action = SavedAction(name: "Awake", kind: .enableKeepAwake, targetID: UUID(),
                                 keepAwake: KeepAwakeOptions(keepDisplayAwake: false, durationMinutes: 120))
        let config = Configuration(version: 4, actions: [action])
        let decoded = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.actions, [action])
        let legacy = SavedAction(name: "Workspace", kind: .open, targetID: UUID())
        XCTAssertNil(try JSONDecoder().decode(SavedAction.self, from: JSONEncoder().encode(legacy)).keepAwake)
        XCTAssertFalse(ActionKind.enableKeepAwake.isWorkspace)
        XCTAssertEqual(ActionKind.toggleKeepAwake.keepAwakeCommand, .toggle)
    }

    @MainActor func testNativePowerAssertionsOnCI() async throws {
        guard ProcessInfo.processInfo.environment["CI"] == "true" else { throw XCTSkip("Native power assertion check runs on the macOS CI host.") }
        for display in [false, true] {
            let id = try KeepAwakePowerClient.native.acquire(display)
            let properties = IOPMAssertionCopyProperties(id)?.takeRetainedValue() as? [String: Any]
            XCTAssertNotNil(properties)
            XCTAssertEqual(properties?[kIOPMAssertionLevelKey as String] as? Int, Int(kIOPMAssertionLevelOn))
            XCTAssertEqual(properties?[kIOPMAssertionTypeKey as String] as? String,
                           (display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as String)
            try KeepAwakePowerClient.native.release(id)
            XCTAssertNil(IOPMAssertionCopyProperties(id)?.takeRetainedValue())
        }
    }

}

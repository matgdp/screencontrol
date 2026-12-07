import Foundation
import Combine
import IOKit.pwr_mgt

@MainActor
struct KeepAwakePowerClient {
    var acquire: (Bool) throws -> IOPMAssertionID
    var release: (IOPMAssertionID) throws -> Void
    static let native = Self(acquire: { display in
        var id = IOPMAssertionID(0)
        let type = display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                               "ScreenControl Keep Awake" as CFString, &id)
        guard result == kIOReturnSuccess else { throw ScreenControlError.message("macOS could not start Keep Awake (\(result)).") }
        return id
    }, release: { id in
        let result = IOPMAssertionRelease(id)
        guard result == kIOReturnSuccess else { throw ScreenControlError.message("macOS could not release Keep Awake (\(result)).") }
    })
}

@MainActor
final class KeepAwakeService: ObservableObject {
    static let shared = KeepAwakeService()
    struct Session: Equatable {
        var id: UUID
        var options: KeepAwakeOptions
        var endsAt: Date?
    }
    @Published private(set) var session: Session?
    @Published private(set) var lastError: String?
    private let power: KeepAwakePowerClient
    private var assertions = Set<IOPMAssertionID>()
    private var expiration: Task<Void, Never>?
    var isActive: Bool { session != nil }
    var status: String {
        guard let session else { return "Off" }
        let scope = session.options.keepDisplayAwake ? "Mac + display" : "Mac only"
        return scope + (session.endsAt.map { " · Until " + $0.formatted(date: .omitted, time: .shortened) } ?? " · Until stopped")
    }

    init(power: KeepAwakePowerClient) { self.power = power }
    convenience init() { self.init(power: .native) }

    func apply(_ command: KeepAwakeCommand, options: KeepAwakeOptions = .init()) throws {
        if command.shouldEnable(isActive: isActive) { try start(options) } else { try stop() }
    }

    func start(_ options: KeepAwakeOptions) throws {
        guard options.isValid else { throw ScreenControlError.message("Choose a supported Keep Awake duration.") }
        // Acquire first so a failed mode change leaves the current session intact.
        let oldAssertions = assertions
        let next = try power.acquire(options.keepDisplayAwake)
        assertions.insert(next)
        do {
            for old in oldAssertions { try power.release(old); assertions.remove(old) }
        } catch {
            do { try power.release(next); assertions.remove(next) }
            catch { lastError = "Keep Awake cleanup failed. Use Stop again or quit ScreenControl to release its assertions." }
            throw error
        }
        expiration?.cancel(); expiration = nil
        lastError = nil
        let nextSession = Session(id: UUID(), options: options,
                                  endsAt: options.durationMinutes == 0 ? nil : Date().addingTimeInterval(Double(options.durationMinutes * 60)))
        session = nextSession
        if options.durationMinutes > 0 {
            expiration = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(options.durationMinutes * 60)) } catch { return }
                self?.expire(nextSession.id)
            }
        }
    }

    func stop() throws {
        var failure: Error?
        for id in assertions {
            do { try power.release(id); assertions.remove(id) }
            catch { failure = error }
        }
        if let failure {
            lastError = "Keep Awake cleanup failed. Use Stop again or quit ScreenControl to release its assertions."
            throw failure
        }
        expiration?.cancel(); expiration = nil
        session = nil; lastError = nil
    }

    func expire(_ id: UUID) {
        guard session?.id == id else { return }
        do { try stop() } catch { lastError = error.localizedDescription }
    }
}

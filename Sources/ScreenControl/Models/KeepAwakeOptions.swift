import Foundation

struct KeepAwakeOptions: Codable, Equatable {
    var keepDisplayAwake = true
    /// Zero means until explicitly stopped or the app exits.
    var durationMinutes = 0
    static let durations = [0, 15, 30, 60, 120, 240, 480]
    var isValid: Bool { Self.durations.contains(durationMinutes) }
    var description: String {
        let scope = keepDisplayAwake ? "Mac and display awake" : "Mac awake; display can sleep"
        return scope + (durationMinutes == 0 ? " · Until stopped" : " · \(durationMinutes) min")
    }
}

enum KeepAwakeCommand: String, Codable, CaseIterable {
    case enable, disable, toggle
    func shouldEnable(isActive: Bool) -> Bool {
        switch self { case .enable: return true; case .disable: return false; case .toggle: return !isActive }
    }
}

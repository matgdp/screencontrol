import Foundation

enum ActionDecision: Equatable {
    case apply, minimize, close, quit
    static func resolve(behavior: RepeatBehavior, previouslyApplied: Bool, allPresent: Bool, allMinimized: Bool) -> ActionDecision {
        guard previouslyApplied, allPresent else { return .apply }
        switch behavior {
        case .reapply: return .apply
        case .toggleHide: return allMinimized ? .apply : .minimize
        case .toggleClose: return .close
        case .toggleQuit: return .quit
        }
    }
}

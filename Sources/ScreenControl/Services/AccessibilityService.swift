import AppKit
import ApplicationServices
import Security

@MainActor
enum AccessibilityService {
    /// Always ask macOS for the current process's status. Never infer access from a saved setting.
    static var isTrusted: Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openSettings()
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func revealRunningApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    static var appPath: String { Bundle.main.bundleURL.path }
    static var isTranslocated: Bool { appPath.contains("/AppTranslocation/") }
    static var diagnostics: String {
        let bundle = Bundle.main
        let identifier = bundle.bundleIdentifier ?? "unknown"
        let copies = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == identifier }
            .map { "\($0.processIdentifier): \($0.bundleURL?.path ?? "unknown")" }.sorted()
        return [
            "ScreenControl Accessibility diagnostics",
            "Version: \(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown") (\(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"))",
            "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Process: \(ProcessInfo.processInfo.processIdentifier)",
            "Accessibility trusted: \(isTrusted)",
            "Bundle identifier: \(identifier)",
            "Running app: \(appPath)",
            "Executable: \(bundle.executableURL?.path ?? "unknown")",
            "App Translocation: \(isTranslocated)",
            "Code requirement: \(codeRequirement)",
            "Running copies:\n" + (copies.isEmpty ? "unavailable" : copies.joined(separator: "\n"))
        ].joined(separator: "\n")
    }

    private static var codeRequirement: String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { return "unavailable" }
        return text as String
    }
}

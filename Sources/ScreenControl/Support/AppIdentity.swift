import Foundation

enum AppIdentity {
    static var isDevelopment: Bool { Bundle.main.bundleIdentifier == "com.matwebapps.ScreenControl.development" }
    static var supportDirectoryName: String { isDevelopment ? "ScreenControl Dev" : "ScreenControl" }
    static var actionScheme: String { isDevelopment ? "screencontrol-dev" : "screencontrol" }
}

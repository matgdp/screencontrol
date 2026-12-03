import AppKit
import CoreGraphics

@MainActor
enum DisplayService {
    static func connected() -> [DisplayInfo] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
            let visible = screen.visibleFrame
            let converted = CGRect(x: visible.minX, y: mainHeight - visible.maxY, width: visible.width, height: visible.height)
            let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            return DisplayInfo(id: CFUUIDCreateString(nil, uuid) as String, name: name.isEmpty ? "External Display" : name,
                               frame: Frame(CGDisplayBounds(id)), visibleFrame: Frame(converted),
                               isMain: id == CGMainDisplayID(), isBuiltIn: CGDisplayIsBuiltin(id) != 0)
        }
    }

    static func apply(_ saved: [DisplayInfo]) throws {
        let current = connected()
        guard Set(saved.map(\.id)) == Set(current.map(\.id)) else {
            throw ScreenControlError.message("Connect all displays in this setup. The connected displays must match exactly.")
        }
        for item in saved {
            guard let live = current.first(where: { $0.id == item.id }),
                  abs(live.frame.width - item.frame.width) < 1, abs(live.frame.height - item.frame.height) < 1 else {
                throw ScreenControlError.message("A display's resolution or orientation changed. Capture this setup again before applying it.")
            }
        }
        try ArrangementGeometry.validate(saved)
        guard let primary = saved.first(where: \.isMain) else { return }
        var config: CGDisplayConfigRef?
        try check(CGBeginDisplayConfiguration(&config))
        do {
            for display in saved {
                guard let uuid = CFUUIDCreateFromString(nil, display.id as CFString) else { throw ScreenControlError.message("Invalid display identifier.") }
                let id = CGDisplayGetDisplayIDFromUUID(uuid)
                guard id != kCGNullDirectDisplay else { throw ScreenControlError.message("A display disconnected. Try again once it is connected.") }
                try check(CGConfigureDisplayOrigin(config, id, Int32((display.frame.x - primary.frame.x).rounded()), Int32((display.frame.y - primary.frame.y).rounded())))
            }
            try check(CGCompleteDisplayConfiguration(config, .forSession))
        } catch {
            CGCancelDisplayConfiguration(config)
            throw error
        }
    }

    private static func check(_ result: CGError) throws {
        if result != .success { throw ScreenControlError.message("macOS could not apply the display arrangement (\(result.rawValue)).") }
    }
}

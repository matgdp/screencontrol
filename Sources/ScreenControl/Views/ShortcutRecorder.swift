import SwiftUI
import AppKit
import Carbon

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var binding: KeyBinding?
    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel("Record keyboard shortcut")
        view.onChange = { binding = $0 }; return view
    }
    func updateNSView(_ nsView: RecorderView, context: Context) {
        nsView.label = binding?.label ?? "Click to record"
        nsView.setAccessibilityValue(nsView.label)
        nsView.onChange = { binding = $0 }
        nsView.needsDisplay = true
    }
}

final class RecorderView: NSView {
    var label = "Click to record"
    var recording = false
    var onChange: ((KeyBinding) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self); recording = true; needsDisplay = true; return true
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event); return true
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); recording = true; needsDisplay = true }
    override func resignFirstResponder() -> Bool { recording = false; needsDisplay = true; return true }
    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        if event.keyCode == 53 { recording = false; needsDisplay = true; return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) || flags.contains(.control), let characters = event.charactersIgnoringModifiers, !characters.isEmpty else {
            NSSound.beep(); return
        }
        var modifiers: UInt32 = 0
        var display = ""
        if flags.contains(.control) { modifiers |= UInt32(controlKey); display += "⌃" }
        if flags.contains(.option) { modifiers |= UInt32(optionKey); display += "⌥" }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey); display += "⇧" }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey); display += "⌘" }
        display += characters.uppercased()
        onChange?(KeyBinding(keyCode: UInt32(event.keyCode), modifiers: modifiers, label: display))
        recording = false; needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
        path.fill()
        (recording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke(); path.stroke()
        let text = recording ? "Press shortcut…" : label
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]
        let size = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attrs)
    }
}

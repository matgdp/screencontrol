import AppKit
import Carbon

@MainActor
final class HotKeyService {
    private var references: [EventHotKeyRef] = []
    private var actions: [UInt32: UUID] = [:]
    private var handler: EventHandlerRef?
    var onRun: ((UUID) -> Void)?

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let pointer, let event else { return noErr }
            var identifier = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            let service = Unmanaged<HotKeyService>.fromOpaque(pointer).takeUnretainedValue()
            MainActor.assumeIsolated { if let action = service.actions[identifier.id] { service.onRun?(action) } }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ saved: [SavedAction]) -> [String] {
        references.forEach { UnregisterEventHotKey($0) }
        references = []; actions = [:]
        var errors: [String] = []
        for (index, action) in saved.enumerated() {
            guard let binding = action.hotKey else { continue }
            let id = UInt32(index + 1)
            var reference: EventHotKeyRef?
            let result = RegisterEventHotKey(binding.keyCode, binding.modifiers,
                EventHotKeyID(signature: 0x5343544C, id: id), GetApplicationEventTarget(), 0, &reference)
            if result == noErr, let reference { references.append(reference); actions[id] = action.id }
            else { errors.append("\(action.name): shortcut is already in use") }
        }
        return errors
    }
}

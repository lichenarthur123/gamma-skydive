import Carbon.HIToolbox
import Foundation

enum ShellKeys {
    static let space = UInt32(kVK_Space)
    static let period = UInt32(kVK_ANSI_Period)
    static let option = UInt32(optionKey)
}

/// System-wide hotkeys registered through Carbon.
final class HotKeyCenter {
    private var handlerRef: EventHandlerRef?
    private var hotKeys: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return noErr }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if status == noErr, let action = center.hotKeys[hkID.id] {
                action()
            }
            return noErr
        }, 1, &spec, userData, &handlerRef)
    }

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) -> Bool {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x47534B44), id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            FileHandle.standardError.write(Data("hotkey register failed: \(status)\n".utf8))
            return false
        }
        hotKeys[id] = action
        refs.append(ref)
        return true
    }

    deinit {
        for ref in refs { UnregisterEventHotKey(ref) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}

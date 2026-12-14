import Carbon
import Foundation
import TodayDumpCore

@MainActor
final class GlobalHotKeyManager {
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    private let onTrigger: @MainActor () -> Void

    private static let signature: OSType = 0x54444D50 // 'TDMP'
    private static let hotKeyIDValue: UInt32 = 1

    init(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
        installHandler()
    }

    deinit {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    func register(preset: HotKeyPreset) {
        unregister()

        let (keyCode, modifiers) = carbonSpec(for: preset)
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDValue)

        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
        }
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let userData, let eventRef else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr,
                      hotKeyID.signature == GlobalHotKeyManager.signature,
                      hotKeyID.id == GlobalHotKeyManager.hotKeyIDValue else {
                    return noErr
                }

                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.onTrigger()
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
    }

    private func carbonSpec(for preset: HotKeyPreset) -> (UInt32, UInt32) {
        switch preset {
        case .optionSpace:
            return (UInt32(kVK_Space), UInt32(optionKey))
        case .commandShiftD:
            return (UInt32(kVK_ANSI_D), UInt32(cmdKey | shiftKey))
        case .optionD:
            return (UInt32(kVK_ANSI_D), UInt32(optionKey))
        case .controlSpace:
            return (UInt32(kVK_Space), UInt32(controlKey))
        }
    }
}

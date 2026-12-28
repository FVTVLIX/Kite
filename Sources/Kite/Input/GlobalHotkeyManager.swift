import Foundation
import Carbon.HIToolbox

/// Registers system-wide macOS hotkeys via Carbon:
/// - Option + Space: Summon / dismiss Kite companion
/// - Option + Escape: Emergency kill-switch to immediately stop active Computer Use
public final class GlobalHotkeyManager {
    private var summonHotKeyRef: EventHotKeyRef?
    private var abortHotKeyRef: EventHotKeyRef?
    private var regionHotKeyRef: EventHotKeyRef?
    private var dictateHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    public var onSummonToggle: (() -> Void)?
    public var onEmergencyAbort: (() -> Void)?
    public var onRegionSelect: (() -> Void)?
    public var onDictateToggle: (() -> Void)?

    private static var sharedInstance: GlobalHotkeyManager?

    public init() {}

    public func register() {
        Self.sharedInstance = self

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, _ -> OSStatus in
                guard let eventRef else { return noErr }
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
                guard status == noErr else { return status }

                DispatchQueue.main.async {
                    switch hotKeyID.id {
                    case 1:
                        GlobalHotkeyManager.sharedInstance?.onSummonToggle?()
                    case 2:
                        GlobalHotkeyManager.sharedInstance?.onEmergencyAbort?()
                    case 3:
                        GlobalHotkeyManager.sharedInstance?.onRegionSelect?()
                    case 4:
                        GlobalHotkeyManager.sharedInstance?.onDictateToggle?()
                    default:
                        break
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        // ID 1: Option + Space (Summon / Dismiss)
        let summonID = EventHotKeyID(signature: OSType(0x47534B59), id: 1) // 'GSKY'
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            summonID,
            GetApplicationEventTarget(),
            0,
            &summonHotKeyRef
        )

        // ID 2: Option + Escape (Emergency Kill Switch)
        let abortID = EventHotKeyID(signature: OSType(0x47534B59), id: 2)
        RegisterEventHotKey(
            UInt32(kVK_Escape),
            UInt32(optionKey),
            abortID,
            GetApplicationEventTarget(),
            0,
            &abortHotKeyRef
        )

        // ID 3: Option + S (Magic Pointer Region Select / Circle-to-Ask)
        let regionID = EventHotKeyID(signature: OSType(0x47534B59), id: 3)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            UInt32(optionKey),
            regionID,
            GetApplicationEventTarget(),
            0,
            &regionHotKeyRef
        )

        // ID 4: Option + D (Dictate directly into prompt bar)
        let dictateID = EventHotKeyID(signature: OSType(0x47534B59), id: 4)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_D),
            UInt32(optionKey),
            dictateID,
            GetApplicationEventTarget(),
            0,
            &dictateHotKeyRef
        )
    }

    public func unregister() {
        if let summonHotKeyRef { UnregisterEventHotKey(summonHotKeyRef) }
        if let abortHotKeyRef { UnregisterEventHotKey(abortHotKeyRef) }
        if let regionHotKeyRef { UnregisterEventHotKey(regionHotKeyRef) }
        if let dictateHotKeyRef { UnregisterEventHotKey(dictateHotKeyRef) }
        if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
        summonHotKeyRef = nil
        abortHotKeyRef = nil
        regionHotKeyRef = nil
        dictateHotKeyRef = nil
        eventHandlerRef = nil
    }

    deinit {
        unregister()
    }
}

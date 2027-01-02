import Foundation
import Carbon.HIToolbox

/// Registers customizable system-wide macOS hotkeys via Carbon:
/// - Default Option + Space: Summon / dismiss Kite companion
/// - Default Option + Escape: Emergency kill-switch to immediately stop active Computer Use
public final class GlobalHotkeyManager {
    private var summonHotKeyRef: EventHotKeyRef?
    private var abortHotKeyRef: EventHotKeyRef?
    private var regionHotKeyRef: EventHotKeyRef?
    private var dictateHotKeyRef: EventHotKeyRef?
    private var workflowHotKeyRefs: [Int: EventHotKeyRef] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private var currentBindings = AppHotkeySettings()

    public var onSummonToggle: (() -> Void)?
    public var onEmergencyAbort: (() -> Void)?
    public var onRegionSelect: (() -> Void)?
    public var onDictateToggle: (() -> Void)?
    public var onWorkflowHotkey: ((Int) -> Void)?

    private static var sharedInstance: GlobalHotkeyManager?

    public init() {}

    public func register(bindings: AppHotkeySettings = AppHotkeySettings()) {
        Self.sharedInstance = self

        if eventHandlerRef == nil {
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
                        case 101...109:
                            let digit = Int(hotKeyID.id - 100)
                            GlobalHotkeyManager.sharedInstance?.onWorkflowHotkey?(digit)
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
        }

        updateBindings(bindings)
    }

    /// Dynamically re-registers the four core global hotkeys whenever the user updates them in Settings.
    public func updateBindings(_ bindings: AppHotkeySettings) {
        currentBindings = bindings

        if let summonHotKeyRef { UnregisterEventHotKey(summonHotKeyRef) }
        if let abortHotKeyRef { UnregisterEventHotKey(abortHotKeyRef) }
        if let regionHotKeyRef { UnregisterEventHotKey(regionHotKeyRef) }
        if let dictateHotKeyRef { UnregisterEventHotKey(dictateHotKeyRef) }
        summonHotKeyRef = nil
        abortHotKeyRef = nil
        regionHotKeyRef = nil
        dictateHotKeyRef = nil

        if bindings.summon.isValid {
            let summonID = EventHotKeyID(signature: OSType(0x47534B59), id: 1) // 'GSKY'
            RegisterEventHotKey(
                bindings.summon.keyCode,
                bindings.summon.modifiers,
                summonID,
                GetApplicationEventTarget(),
                0,
                &summonHotKeyRef
            )
        }

        if bindings.emergencyAbort.isValid {
            let abortID = EventHotKeyID(signature: OSType(0x47534B59), id: 2)
            RegisterEventHotKey(
                bindings.emergencyAbort.keyCode,
                bindings.emergencyAbort.modifiers,
                abortID,
                GetApplicationEventTarget(),
                0,
                &abortHotKeyRef
            )
        }

        if bindings.regionSelect.isValid {
            let regionID = EventHotKeyID(signature: OSType(0x47534B59), id: 3)
            RegisterEventHotKey(
                bindings.regionSelect.keyCode,
                bindings.regionSelect.modifiers,
                regionID,
                GetApplicationEventTarget(),
                0,
                &regionHotKeyRef
            )
        }

        if bindings.dictate.isValid {
            let dictateID = EventHotKeyID(signature: OSType(0x47534B59), id: 4)
            RegisterEventHotKey(
                bindings.dictate.keyCode,
                bindings.dictate.modifiers,
                dictateID,
                GetApplicationEventTarget(),
                0,
                &dictateHotKeyRef
            )
        }
    }

    /// Dynamically binds Option+1 through Option+9 for custom saved workflows.
    public func registerWorkflowHotkeys(_ digits: [Int]) {
        for (_, ref) in workflowHotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        workflowHotKeyRefs.removeAll()

        let keyCodes: [Int: Int] = [
            1: kVK_ANSI_1, 2: kVK_ANSI_2, 3: kVK_ANSI_3,
            4: kVK_ANSI_4, 5: kVK_ANSI_5, 6: kVK_ANSI_6,
            7: kVK_ANSI_7, 8: kVK_ANSI_8, 9: kVK_ANSI_9
        ]

        for digit in Set(digits) {
            guard let vk = keyCodes[digit] else { continue }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: OSType(0x47534B59), id: UInt32(100 + digit))
            if RegisterEventHotKey(
                UInt32(vk),
                UInt32(optionKey),
                hkID,
                GetApplicationEventTarget(),
                0,
                &ref
            ) == noErr, let ref {
                workflowHotKeyRefs[digit] = ref
            }
        }
    }

    public func unregister() {
        if let summonHotKeyRef { UnregisterEventHotKey(summonHotKeyRef) }
        if let abortHotKeyRef { UnregisterEventHotKey(abortHotKeyRef) }
        if let regionHotKeyRef { UnregisterEventHotKey(regionHotKeyRef) }
        if let dictateHotKeyRef { UnregisterEventHotKey(dictateHotKeyRef) }
        for (_, ref) in workflowHotKeyRefs { UnregisterEventHotKey(ref) }
        if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
        summonHotKeyRef = nil
        abortHotKeyRef = nil
        regionHotKeyRef = nil
        dictateHotKeyRef = nil
        workflowHotKeyRefs.removeAll()
        eventHandlerRef = nil
    }

    deinit {
        unregister()
    }
}

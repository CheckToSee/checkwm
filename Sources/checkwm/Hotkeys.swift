import Carbon.HIToolbox
import Foundation
import WMCore

/// Registers system-wide hotkeys and runs an action when one is pressed.
/// Keep one instance alive for the whole life of the app.
final class Hotkeys {
    private static let signature: OSType = 0x6368_776D  // "chwm"
    private var actions: [UInt32: () -> Void] = [:]
    private var references: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1

    init() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        // A C callback can't capture variables, so we hand Carbon a raw pointer to
        // this object and turn it back into a `Hotkeys` inside the callback.
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
                return hotkeys.handle(event)
            },
            1, &eventType, context, nil
        )
        if status != noErr {
            NSLog("checkwm: could not install the hotkey handler (error %d)", status)
        }
    }

    /// Returns a description of what went wrong, or nil if the hotkey is ready.
    func register(_ combo: KeyCombo, action: @escaping () -> Void) -> String? {
        let name = (combo.modifiers.map(\.rawValue).sorted() + [combo.key]).joined(separator: "+")
        guard let key = Self.keyCodes[combo.key] else { return "Unknown key in \(name)" }
        let modifiers = combo.modifiers.map { Self.modifierFlags[$0]! }.reduce(0, |)
        let id = nextID
        nextID += 1
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(key), UInt32(modifiers),
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &reference
        )
        guard status == noErr, let reference else { return "Can't use \(name) (error \(status))" }
        references.append(reference)
        actions[id] = action
        return nil
    }

    func unregisterAll() {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
        actions = [:]
    }

    private static let modifierFlags: [Modifier: Int] = [
        .ctrl: controlKey, .alt: optionKey, .shift: shiftKey, .cmd: cmdKey,
    ]

    /// Names for the config file. Codes are key positions, so they aren't in any useful order.
    private static let keyCodes: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
        "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
        "return": kVK_Return, "space": kVK_Space, "tab": kVK_Tab, "escape": kVK_Escape,
        "delete": kVK_Delete, "minus": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal,
        "comma": kVK_ANSI_Comma, "period": kVK_ANSI_Period, "slash": kVK_ANSI_Slash,
        "semicolon": kVK_ANSI_Semicolon, "quote": kVK_ANSI_Quote, "grave": kVK_ANSI_Grave,
        "leftbracket": kVK_ANSI_LeftBracket, "rightbracket": kVK_ANSI_RightBracket,
        "backslash": kVK_ANSI_Backslash,
    ]

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id
        )
        guard status == noErr, id.signature == Self.signature, let action = actions[id.id] else {
            return OSStatus(eventNotHandledErr)
        }
        action()
        return noErr
    }
}

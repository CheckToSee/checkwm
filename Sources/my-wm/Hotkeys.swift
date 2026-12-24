import Carbon.HIToolbox
import Foundation

/// Registers system-wide hotkeys and runs an action when one is pressed.
/// Keep one instance alive for the whole life of the app.
final class Hotkeys {
    private static let signature: OSType = 0x6D79_776D  // "mywm"
    private var actions: [UInt32: () -> Void] = [:]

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
            NSLog("my-wm: could not install the hotkey handler (error %d)", status)
        }
    }

    /// `key` is a `kVK_...` code; `modifiers` combines `controlKey`, `optionKey` and so on.
    func register(key: Int, modifiers: Int, action: @escaping () -> Void) {
        let id = UInt32(actions.count + 1)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(key), UInt32(modifiers),
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &reference
        )
        guard status == noErr else {
            NSLog("my-wm: could not register hotkey for key %d (error %d)", key, status)
            return
        }
        actions[id] = action
    }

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

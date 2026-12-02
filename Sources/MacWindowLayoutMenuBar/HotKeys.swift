// MacWindowLayoutMenuBar
// Created with assistance from Claude (https://claude.ai) by Anthropic.
// MIT License — see LICENSE file for details.

import Carbon
import Cocoa

/// Global hot keys through Carbon's RegisterEventHotKey, which needs no extra
/// permission (unlike an event tap).
final class HotKeys {
    static let shared = HotKeys()

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handlerInstalled = false
    private static let signature: OSType = 0x5343_524E   // 'SCRN'

    /// ⌃⌥⌘ + key
    static let modifiers = UInt32(controlKey | optionKey | cmdKey)

    func register(keyCode: Int, id: UInt32, action: @escaping () -> Void) {
        installHandler()
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: HotKeys.signature, id: id)
        let status = RegisterEventHotKey(UInt32(keyCode), HotKeys.modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref = ref {
            refs.append(ref)
            actions[id] = action
        } else {
            NSLog("MacWindowLayoutMenuBar: hot key \(id) not registered (\(status)); another app may own it")
        }
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }

    fileprivate func fire(_ id: UInt32) {
        actions[id]?()
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if status == noErr {
                DispatchQueue.main.async { HotKeys.shared.fire(hkID.id) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

import AppKit
import Carbon.HIToolbox

/// 全局热键（Carbon RegisterEventHotKey，无需辅助功能授权）
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var installed = false
    private let signature: OSType = 0x53494E4B // 'SINK'

    private init() {}

    func register(_ items: [(id: UInt32, key: Int, mods: Int, action: () -> Void)]) {
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
                guard let event = event else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                let status = GetEventParameter(event,
                                               EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID),
                                               nil,
                                               MemoryLayout<EventHotKeyID>.size,
                                               nil,
                                               &hkID)
                if status == noErr {
                    DispatchQueue.main.async {
                        HotKeyCenter.shared.fire(hkID.id)
                    }
                }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }

        let modifiers = UInt32(items.first?.mods ?? 0)
        _ = modifiers

        for item in items {
            actions[item.id] = item.action
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: signature, id: item.id)
            let status = RegisterEventHotKey(UInt32(item.key), UInt32(item.mods), hkID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref = ref {
                hotKeyRefs.append(ref)
            }
        }
    }

    fileprivate func fire(_ id: UInt32) {
        actions[id]?()
    }
}

enum KeyCode {
    static let d = kVK_ANSI_D
    static let f = kVK_ANSI_F
    static let g = kVK_ANSI_G
    static let s = kVK_ANSI_S
    static let x = kVK_ANSI_X
    static let z = kVK_ANSI_Z
    static let t = kVK_ANSI_T
    static let n = kVK_ANSI_N
    static let h = kVK_ANSI_H
    static let p = kVK_ANSI_P
    static let l = kVK_ANSI_L
}

import Carbon
import Foundation

/// 输入法锁：切到英文键盘布局，被切走就立刻切回来
enum InputLock {
    private static let backupKey = "state.prevInput"
    private static var observer: NSObjectProtocol?
    private static var lockedID: String?

    static func currentID() -> String? {
        sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
    }

    static func apply() {
        let d = UserDefaults.standard
        if d.string(forKey: backupKey) == nil, let current = currentID() {
            d.set(current, forKey: backupKey)
        }
        let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        lockedID = sourceID(ascii)
        TISSelectInputSource(ascii)

        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { _ in
            guard let locked = lockedID, currentID() != locked, let source = find(locked) else {
                return
            }
            TISSelectInputSource(source)
        }
    }

    static func restore() {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        observer = nil
        lockedID = nil

        let d = UserDefaults.standard
        guard let previous = d.string(forKey: backupKey) else {
            return
        }
        d.removeObject(forKey: backupKey)
        if let source = find(previous) {
            TISSelectInputSource(source)
        }
    }

    private static func sourceID(_ source: TISInputSource) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func find(_ id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]
        return list?.first
    }
}

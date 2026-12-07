import AppKit
import Carbon

/// Метка наших собственных нажатий, чтобы не принимать их за набор пользователя.
let syntheticMarker: Int64 = 0x4453_4654

/// Следит за клавиатурой: запоминает текст, набранный после последнего клика/Enter,
/// и ловит двойное нажатие левого или правого Shift.
final class KeyWatcher {
    var onDoubleLeftShift: (() -> Void)?
    var onDoubleRightShift: (() -> Void)?

    /// Текст, набранный с последнего клика, Enter, стрелок или смены приложения.
    var buffer = ""
    /// Хвост, который мы только что перевели в другую раскладку (для повторного нажатия — вернуть назад).
    var lastConverted: String?
    /// Последнее исправление ошибок (для повторного нажатия — вернуть исходный текст).
    var lastFix: (original: String, fixed: String)?

    private var tap: CFMachPort?
    private var shiftDown: (code: Int64, at: TimeInterval)?
    private var lastTap: (code: Int64, at: TimeInterval)?
    private var interrupted = false

    private let leftShift: Int64 = 56, rightShift: Int64 = 60

    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: tapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.reset() }
        return true
    }

    func reset() {
        buffer = ""
        lastConverted = nil
        lastFix = nil
    }

    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) {
        if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker { return }
        switch type {
        case .flagsChanged: handleFlags(event)
        case .keyDown:
            interrupted = true
            lastTap = nil
            handleKey(event)
        default: // клик мышью — курсор мог переместиться
            lastTap = nil
            reset()
        }
    }

    private func handleFlags(_ event: CGEvent) {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        guard code == leftShift || code == rightShift else {
            // Cmd, Option, Control и т. п. — это не «чистое» двойное нажатие Shift
            interrupted = true
            lastTap = nil
            return
        }
        let flags = event.flags
        let sideBit: UInt64 = code == leftShift ? 0x2 : 0x4 // NX_DEVICELSHIFTKEYMASK / RSHIFT
        let isDown = flags.rawValue & sideBit != 0
        let now = ProcessInfo.processInfo.systemUptime
        let others: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]

        if isDown {
            if !flags.intersection(others).isEmpty { shiftDown = nil; lastTap = nil; return }
            shiftDown = (code, now)
            interrupted = false
            return
        }
        defer { shiftDown = nil }
        guard let down = shiftDown, down.code == code, !interrupted, now - down.at < 0.35 else {
            lastTap = nil
            return
        }
        if let prev = lastTap, prev.code == code, now - prev.at < 0.5 {
            lastTap = nil
            let action = code == rightShift ? onDoubleRightShift : onDoubleLeftShift
            DispatchQueue.main.async { action?() }
        } else {
            lastTap = (code, now)
        }
    }

    private func handleKey(_ event: CGEvent) {
        // Поле пароля: ничего не запоминаем.
        if IsSecureEventInputEnabled() { reset(); return }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) { reset(); return }
        switch code {
        case 51: // Backspace
            if flags.contains(.maskAlternate) { reset() } else if !buffer.isEmpty { buffer.removeLast() }
            lastConverted = nil
            lastFix = nil
            return
        case 36, 76, 48, 53, 117, 115, 119, 116, 121, 123, 124, 125, 126:
            // Enter, Tab, Esc, Delete, Home/End, PageUp/Down, стрелки — курсор ушёл
            reset()
            return
        default: break
        }
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &chars)
        guard length > 0 else { return }
        let text = String(utf16CodeUnits: chars, count: length)
        if text.unicodeScalars.contains(where: { $0.value >= 0xF700 && $0.value <= 0xF8FF }) {
            reset() // функциональные клавиши
            return
        }
        if text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return }
        buffer += text
        if buffer.count > 2000 { buffer = String(buffer.suffix(1500)) }
        lastConverted = nil
        lastFix = nil
    }
}

private func tapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let watcher = Unmanaged<KeyWatcher>.fromOpaque(refcon).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        watcher.reenable()
    } else {
        watcher.handle(type, event)
    }
    return Unmanaged.passUnretained(event)
}

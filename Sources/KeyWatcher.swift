import AppKit
import Carbon

/// Метка наших собственных нажатий, чтобы не принимать их за набор пользователя.
let syntheticMarker: Int64 = 0x4453_4654

/// Следит за клавиатурой: запоминает текст, набранный после последнего клика/Enter,
/// и ловит двойное нажатие левого или правого Shift.
///
/// Перехват работает в отдельном потоке и только копирует нужное из события:
/// нажатие сразу уходит дальше, даже если главный поток занят (например, ждёт зависшую программу).
/// Вся логика — на главном потоке, в том же порядке, в каком шли нажатия.
final class KeyWatcher {
    var onDoubleLeftShift: (() -> Void)?
    var onDoubleRightShift: (() -> Void)?

    /// Текст, набранный с последнего клика, Enter, стрелок или смены приложения.
    var buffer = ""
    /// Последний перевод раскладки (для повторного нажатия — вернуть исходный текст).
    var lastConverted: (original: String, converted: String)?
    /// Последнее исправление ошибок (для повторного нажатия — вернуть исходный текст).
    var lastFix: (original: String, fixed: String)?

    private var tap: CFMachPort?
    private var thread: Thread?
    private var shiftDown: (code: Int64, at: TimeInterval)?
    private var lastTap: (code: Int64, at: TimeInterval)?
    private var interrupted = false
    private var lastKeyAt: TimeInterval = 0

    private let leftShift: Int64 = 56, rightShift: Int64 = 60
    /// Через сколько секунд без набора забывать набранный текст.
    private let idleReset: TimeInterval = 120

    /// То, что нужно из события клавиатуры или мыши.
    fileprivate struct Input {
        let type: CGEventType
        let code: Int64
        let flags: CGEventFlags
        let text: String
        let time: TimeInterval
        let secure: Bool
    }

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
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "double-shift.keyboard"
        thread.qualityOfService = .userInteractive
        thread.start()
        self.thread = thread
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

    /// Вызывается на главном потоке.
    fileprivate func process(_ e: Input) {
        switch e.type {
        case .flagsChanged: handleFlags(e)
        case .keyDown:
            interrupted = true
            lastTap = nil
            handleKey(e)
        default: // клик мышью — курсор мог переместиться; Shift+клик — не двойной Shift
            interrupted = true
            lastTap = nil
            reset()
        }
    }

    private func handleFlags(_ e: Input) {
        guard e.code == leftShift || e.code == rightShift else {
            // Cmd, Option, Control и т. п. — это не «чистое» двойное нажатие Shift
            interrupted = true
            lastTap = nil
            return
        }
        let sideBit: UInt64 = e.code == leftShift ? 0x2 : 0x4 // NX_DEVICELSHIFTKEYMASK / RSHIFT
        let isDown = e.flags.rawValue & sideBit != 0
        let others: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]

        if isDown {
            if !e.flags.intersection(others).isEmpty { shiftDown = nil; lastTap = nil; return }
            shiftDown = (e.code, e.time)
            interrupted = false
            return
        }
        defer { shiftDown = nil }
        guard let down = shiftDown, down.code == e.code, !interrupted, e.time - down.at < 0.35 else {
            lastTap = nil
            return
        }
        if let prev = lastTap, prev.code == e.code, e.time - prev.at < 0.5 {
            lastTap = nil
            let action = e.code == rightShift ? onDoubleRightShift : onDoubleLeftShift
            DispatchQueue.main.async { action?() }
        } else {
            lastTap = (e.code, e.time)
        }
    }

    private func handleKey(_ e: Input) {
        // Поле пароля: ничего не запоминаем.
        if e.secure { reset(); return }
        if e.time - lastKeyAt > idleReset { reset() }
        lastKeyAt = e.time
        if e.flags.contains(.maskCommand) || e.flags.contains(.maskControl) { reset(); return }
        switch e.code {
        case 51: // Backspace
            if e.flags.contains(.maskAlternate) { reset() } else if !buffer.isEmpty { buffer.removeLast() }
            lastConverted = nil
            lastFix = nil
            return
        case 36, 76, 48, 53, 117, 115, 119, 116, 121, 123, 124, 125, 126:
            // Enter, Tab, Esc, Delete, Home/End, PageUp/Down, стрелки — курсор ушёл
            reset()
            return
        default: break
        }
        let text = e.text
        guard !text.isEmpty else { return }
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

/// Работает в потоке перехвата: только копирует данные и сразу отпускает событие.
private func tapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let watcher = Unmanaged<KeyWatcher>.fromOpaque(refcon).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        watcher.reenable()
        return Unmanaged.passUnretained(event)
    }
    if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker { return Unmanaged.passUnretained(event) }
    var text = ""
    if type == .keyDown {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &chars)
        text = String(utf16CodeUnits: chars, count: length)
    }
    let input = KeyWatcher.Input(
        type: type, code: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags,
        text: text, time: ProcessInfo.processInfo.systemUptime,
        secure: type == .keyDown && IsSecureEventInputEnabled())
    DispatchQueue.main.async { watcher.process(input) }
    return Unmanaged.passUnretained(event)
}

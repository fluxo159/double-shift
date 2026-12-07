import AppKit

/// Поле ввода, в котором сейчас курсор: весь его текст и положение курсора.
/// Читается через универсальный доступ macOS, поэтому видит и слова, к которым вернулись стрелками или мышью.
struct FocusedField {
    let element: AXUIElement
    let text: String
    let selection: NSRange

    var caret: Int { selection.location + selection.length }

    /// Элемент, в котором сейчас фокус клавиатуры (в любой программе).
    static func focusedElement(timeout: Float = 0.5) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    static func current() -> FocusedField? {
        if let app = NSWorkspace.shared.frontmostApplication, isElectron(app) {
            // Приложения на Electron (Slack, VS Code, Discord) открывают текст только по этой просьбе.
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        return focusedElement().flatMap(read)
    }

    private static func isElectron(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL else { return false }
        let framework = url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        return FileManager.default.fileExists(atPath: framework.path)
    }

    /// Сейчас в фокусе поле пароля?
    static func focusedIsSecure() -> Bool {
        guard let element = focusedElement(timeout: 0.3) else { return false }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        return (subrole as? String) == (kAXSecureTextFieldSubrole as String)
    }

    static func read(_ element: AXUIElement) -> FocusedField? {
        AXUIElementSetMessagingTimeout(element, 0.5)
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &settable) == .success,
              settable.boolValue else { return nil }
        var value: CFTypeRef?, range: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String,
              AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success,
              let range, CFGetTypeID(range) == AXValueGetTypeID() else { return nil }
        var cf = CFRange()
        guard AXValueGetValue(range as! AXValue, .cfRange, &cf) else { return nil }
        return FocusedField(element: element, text: text, selection: NSRange(location: cf.location, length: cf.length))
    }

    /// Фокус всё ещё в этом поле? Если человек переключился — печатать нельзя.
    var isStillFocused: Bool {
        guard let now = FocusedField.focusedElement(timeout: 0.3) else { return false }
        return CFEqual(now, element)
    }

    /// Ставит выделение и проверяет, что приложение его действительно поставило
    /// (браузеры и Electron делают это не сразу — даём второй шанс).
    private func select(_ r: NSRange) -> Bool {
        var cf = CFRange(location: r.location, length: r.length)
        guard let value = AXValueCreate(.cfRange, &cf),
              AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
        else { return false }
        for wait in [20_000, 80_000] as [useconds_t] {
            usleep(wait)
            if FocusedField.read(element)?.selection == r { return true }
        }
        return false
    }

    /// Применяет правки с конца (чтобы позиции не съезжали): выделяет участок и печатает замену поверх.
    /// Перед каждой правкой проверяет, что фокус всё ещё здесь. Останавливается при первой неудаче.
    /// Возвращает текст поля после правок и те правки, что успели примениться (для отмены).
    /// Вызывать только внутри `Typer.run`.
    func applyNow(_ fixes: [TextFix], caret: Int) -> (text: String?, applied: [TextFix]) {
        var applied: [TextFix] = []
        for f in Corrector.nonOverlapping(fixes).reversed() {
            guard isStillFocused, select(NSRange(location: f.offset, length: f.length)), isStillFocused else { break }
            if f.value.isEmpty {
                if f.length > 0 { Typer.backspaceNow() }
            } else {
                Typer.typeNow(f.value)
            }
            applied.append(f)
            usleep(10_000)
        }
        if !applied.isEmpty {
            usleep(30_000)
            _ = select(NSRange(location: Corrector.caret(caret, after: applied), length: 0))
        }
        return (FocusedField.read(element)?.text, applied)
    }
}

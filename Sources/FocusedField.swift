import AppKit

/// Поле ввода, в котором сейчас курсор: весь его текст и положение курсора.
/// Читается через универсальный доступ macOS, поэтому видит и слова, к которым вернулись стрелками или мышью.
struct FocusedField {
    let element: AXUIElement
    let text: String
    let selection: NSRange

    var caret: Int { selection.location + selection.length }

    static func current() -> FocusedField? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        if let app = NSWorkspace.shared.frontmostApplication {
            // Приложения на Electron (Slack, VS Code, Discord) открывают текст только по этой просьбе.
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return read(ref as! AXUIElement)
    }

    /// Сейчас в фокусе поле пароля?
    static func focusedIsSecure() -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return false }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(ref as! AXUIElement, kAXSubroleAttribute as CFString, &subrole)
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

    /// Ставит выделение и проверяет, что приложение его действительно поставило.
    private func select(_ r: NSRange) -> Bool {
        var cf = CFRange(location: r.location, length: r.length)
        guard let value = AXValueCreate(.cfRange, &cf),
              AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
        else { return false }
        usleep(20_000)
        return FocusedField.read(element)?.selection == r
    }

    /// Применяет правки с конца (чтобы позиции не съезжали): выделяет участок и печатает замену поверх.
    /// Возвращает текст поля после правок или nil, если приложение не дало поставить выделение.
    /// Вызывать только внутри `Typer.run`.
    func applyNow(_ fixes: [TextFix], caret: Int) -> String? {
        for f in Corrector.nonOverlapping(fixes).reversed() {
            guard select(NSRange(location: f.offset, length: f.length)) else { return nil }
            if f.value.isEmpty {
                if f.length > 0 { Typer.backspaceNow() }
            } else {
                Typer.typeNow(f.value)
            }
            usleep(10_000)
        }
        usleep(30_000)
        _ = select(NSRange(location: caret, length: 0))
        return FocusedField.read(element)?.text
    }
}

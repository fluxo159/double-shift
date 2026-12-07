import AppKit
import Carbon
import ServiceManagement

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static var shared: AppDelegate?

    static func main() {
        if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run() ? 0 : 1) }
        if let i = CommandLine.arguments.firstIndex(of: "--render-welcome"), i + 1 < CommandLine.arguments.count {
            _ = NSApplication.shared
            WelcomeWindow().render(to: CommandLine.arguments[i + 1])
            exit(0)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private let watcher = KeyWatcher()
    private var statusItem: NSStatusItem!
    private var busy = false
    private var accessTimer: Timer?
    private let welcome = WelcomeWindow()

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        setIcon(busy: false)
        watcher.onDoubleRightShift = { [weak self] in self?.switchLayout() }
        watcher.onDoubleLeftShift = { [weak self] in self?.fixMistakes() }
        welcome.onClose = { [weak self] in self?.buildMenu() }

        let firstLaunch = !UserDefaults.standard.bool(forKey: "welcomed")
        UserDefaults.standard.set(true, forKey: "welcomed")
        if AXIsProcessTrusted(), watcher.start() {
            buildMenu()
            if firstLaunch { welcome.show() }
        } else {
            buildMenu()
            welcome.show()
            // Системный запрос доступа (откроет настройки) — один раз, вместе с окном-подсказкой.
            let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(prompt)
            // Ждём, пока человек разрешит доступ в «Конфиденциальность → Универсальный доступ».
            accessTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
                guard let self, AXIsProcessTrusted(), self.watcher.start() else { return }
                t.invalidate()
                self.buildMenu()
            }
        }
    }

    /// Повторный запуск из Finder или Launchpad, когда программа уже работает, — показать подсказку.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        welcome.show()
        return false
    }

    // MARK: Меню

    private func setIcon(busy: Bool) {
        let name = busy ? "ellipsis.circle" : "keyboard"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: L("Двойной Shift", "Double Shift"))
    }

    private func buildMenu() {
        let menu = NSMenu()
        if !AXIsProcessTrusted() {
            menu.addItem(item(L("Разрешить доступ к клавиатуре…", "Allow keyboard access…"), #selector(openAccess)))
            menu.addItem(.separator())
        }
        menu.addItem(item(L("Как пользоваться…", "How to use…"), #selector(showWelcome)))
        let login = item(L("Открывать при входе", "Open at login"), #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item(L("Выйти", "Quit"), #selector(quit)))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func openAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch { NSSound.beep() }
        buildMenu()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showWelcome() { welcome.show() }

    /// В полях паролей (и пока система включила защищённый ввод) ничего не делаем.
    private var inSecureField: Bool {
        if IsSecureEventInputEnabled() { return true }
        return FocusedField.focusedIsSecure()
    }

    // MARK: Правый Shift ×2 — другая раскладка

    private func switchLayout() {
        guard !busy, !inSecureField else { return }
        guard let layouts = Layouts() else { NSSound.beep(); return }

        // Повторное нажатие сразу после перевода — вернуть как было.
        let tail: String
        if let last = watcher.lastConverted, watcher.buffer.hasSuffix(last) {
            tail = last
        } else {
            tail = layouts.tailToConvert(watcher.buffer)
        }

        if !tail.isEmpty {
            let dir = layouts.direction(of: tail)
            let converted = layouts.convert(tail, dir)
            busy = true
            Typer.replaceTail(old: tail, new: converted) { [self] in
                watcher.buffer = String(watcher.buffer.dropLast(tail.count)) + converted
                watcher.lastConverted = converted
                watcher.lastFix = nil
                layouts.select(after: dir)
                busy = false
            }
            return
        }

        // Набранного текста нет: переводим выделенное, а если ничего не выделено — слово слева от курсора.
        busy = true
        Typer.copySelection(selectWord: true) { [self] text, saved in
            guard let text else { busy = false; NSSound.beep(); return }
            let dir = layouts.direction(of: text)
            let converted = layouts.convert(text, dir)
            Typer.paste(converted, restoring: saved) { [self] in
                watcher.buffer = converted
                watcher.lastConverted = converted
                watcher.lastFix = nil
                layouts.select(after: dir)
                busy = false
            }
        }
    }

    // MARK: Левый Shift ×2 — исправить ошибки

    /// Последнее исправление в поле ввода — чтобы повторным нажатием вернуть как было.
    private struct FieldUndo { let element: AXUIElement; let text: String; let fixes: [TextFix]; let caret: Int }
    private var fieldUndo: FieldUndo?

    private func fixMistakes() {
        guard !busy, !inSecureField else { return }
        busy = true
        setIcon(busy: true)
        let finish = { [self] in busy = false; setIcon(busy: false) }

        if let field = FocusedField.current(), !field.text.isEmpty {
            fixInField(field, finish: finish)
        } else {
            fixTyped(finish: finish)
        }
    }

    /// Основной способ: читаем всё поле, поэтому работает и после возврата курсора к старому слову.
    private func fixInField(_ field: FocusedField, finish: @escaping () -> Void) {
        // Повторное нажатие сразу после исправления — вернуть как было.
        if let undo = fieldUndo, CFEqual(undo.element, field.element), undo.text == field.text {
            fieldUndo = nil
            Typer.run { [self] in
                _ = field.applyNow(undo.fixes, caret: undo.caret)
                DispatchQueue.main.async { [self] in watcher.reset(); finish() }
            }
            return
        }
        fieldUndo = nil

        guard let plan = Corrector.plan(text: field.text, selection: field.selection) else {
            NSSound.beep() // курсор не у слова
            finish()
            return
        }
        let context = (field.text as NSString).substring(with: plan.context)
        Speller.fixes(context) { [self] found in
            guard let found else { NSSound.beep(); finish(); return }
            let fixes = Corrector.relevant(found, for: plan)
            // Пока ждали ответ, текст могли изменить — тогда ничего не трогаем.
            guard !fixes.isEmpty, FocusedField.read(field.element)?.text == field.text else { finish(); return }
            let expected = Corrector.apply(fixes, to: field.text)
            let undo = FieldUndo(element: field.element, text: expected,
                                 fixes: Corrector.reverse(fixes, in: field.text), caret: field.caret)
            let caret = Corrector.caret(field.caret, after: fixes)
            Typer.run { [self] in
                let result = field.applyNow(fixes, caret: caret)
                DispatchQueue.main.async { [self] in
                    watcher.reset()
                    if result == expected { fieldUndo = undo } else if result == nil { NSSound.beep() }
                    finish()
                }
            }
        }
    }

    /// Запасной способ для приложений, которые не показывают текст поля:
    /// набранное подряд (стирается и печатается заново) или выделенное (через буфер обмена).
    private func fixTyped(finish: @escaping () -> Void) {
        // Повторное нажатие сразу после исправления — вернуть текст как был.
        if let last = watcher.lastFix, watcher.buffer.hasSuffix(last.fixed) {
            Typer.replaceTail(old: last.fixed, new: last.original) { [self] in
                watcher.buffer = String(watcher.buffer.dropLast(last.fixed.count)) + last.original
                watcher.lastFix = nil
                finish()
            }
            return
        }

        let typed = watcher.buffer
        if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
            Speller.fix(typed) { [self] fixed in
                // Пока ждали ответ, человек мог продолжить печатать — тогда ничего не трогаем.
                guard let fixed, watcher.buffer == typed else { if fixed == nil { NSSound.beep() }; finish(); return }
                guard fixed != typed else { finish(); return }
                Typer.replaceTail(old: typed, new: fixed) { [self] in
                    watcher.buffer = fixed
                    watcher.lastConverted = nil
                    watcher.lastFix = (typed, fixed)
                    finish()
                }
            }
            return
        }

        Typer.copySelection(selectWord: false) { [self] text, saved in
            guard let text, text.count <= 10_000 else {
                if text != nil { Typer.restore(NSPasteboard.general, saved) }
                NSSound.beep(); finish(); return
            }
            Speller.fix(text) { [self] fixed in
                guard let fixed, fixed != text else {
                    if fixed == nil { NSSound.beep() }
                    Typer.restore(NSPasteboard.general, saved) // ошибок нет — текст не трогаем
                    finish()
                    return
                }
                Typer.paste(fixed, restoring: saved) { [self] in
                    // Курсор стоит после вставленного текста — его можно вернуть так же, как набранный.
                    watcher.buffer = fixed
                    watcher.lastConverted = nil
                    watcher.lastFix = (text, fixed)
                    finish()
                }
            }
        }
    }
}

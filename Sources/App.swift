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

    /// Программа, которая была впереди в момент нажатия: если человек переключился, ничего не печатаем.
    private var frontPID: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    /// Подстроить набранный текст после нашей печати. Если человек успел напечатать что-то ещё,
    /// буфер уже не совпадает с экраном — тогда просто забываем его.
    private func updateBuffer(expected snapshot: String, _ change: () -> Void) {
        if watcher.buffer == snapshot { change() } else { watcher.reset() }
    }

    // MARK: Правый Shift ×2 — другая раскладка

    private func switchLayout() {
        guard !busy, !inSecureField else { return }
        guard let layouts = Layouts() else { NSSound.beep(); return }
        let snapshot = watcher.buffer

        // Повторное нажатие сразу после перевода — вернуть исходный текст.
        if let last = watcher.lastConverted, snapshot.hasSuffix(last.converted) {
            busy = true
            Typer.replaceTail(old: last.converted, new: last.original) { [self] in
                updateBuffer(expected: snapshot) {
                    watcher.buffer = String(snapshot.dropLast(last.converted.count)) + last.original
                    watcher.lastConverted = nil
                }
                layouts.select(after: layouts.direction(of: last.converted))
                busy = false
            }
            return
        }

        let tail = layouts.tailToConvert(snapshot)
        if !tail.isEmpty {
            let dir = layouts.direction(of: tail)
            let converted = layouts.convert(tail, dir)
            busy = true
            Typer.replaceTail(old: tail, new: converted) { [self] in
                updateBuffer(expected: snapshot) {
                    watcher.buffer = String(snapshot.dropLast(tail.count)) + converted
                    watcher.lastConverted = (tail, converted)
                    watcher.lastFix = nil
                }
                layouts.select(after: dir)
                busy = false
            }
            return
        }

        // Набранного текста нет: переводим выделенное, а если ничего не выделено — слово слева от курсора.
        busy = true
        let pid = frontPID
        let noSelection = FocusedField.current().map { $0.selection.length == 0 } ?? false
        Typer.copySelection(selectWord: true, noSelection: noSelection) { [self] text in
            guard let text, text.count <= Corrector.maxSelection, frontPID == pid else {
                busy = false; NSSound.beep(); return
            }
            let dir = layouts.direction(of: text)
            let converted = layouts.convert(text, dir)
            Typer.paste(converted) { [self] in
                // Курсор стоит после вставленного текста — повтор вернёт как было.
                watcher.buffer = converted
                watcher.lastConverted = (text, converted)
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
            NSSound.beep() // курсор не у слова или выделено слишком много
            finish()
            return
        }
        let context = (field.text as NSString).substring(with: plan.context)
        Speller.fixes(context) { [self] found in
            guard let found else { NSSound.beep(); finish(); return }
            let length = (field.text as NSString).length
            let fixes = Corrector.valid(Corrector.relevant(found, for: plan), length: length)
            // Пока ждали ответ, человек мог уйти в другое поле или изменить текст — тогда ничего не трогаем.
            guard !fixes.isEmpty, field.isStillFocused, FocusedField.read(field.element)?.text == field.text
            else { finish(); return }
            Typer.run { [self] in
                let (result, applied) = field.applyNow(fixes, caret: field.caret)
                DispatchQueue.main.async { [self] in
                    watcher.reset()
                    // Отмена — для тех правок, что действительно применились (даже если не все).
                    if !applied.isEmpty, let result {
                        fieldUndo = FieldUndo(element: field.element, text: result,
                                              fixes: Corrector.reverse(applied, in: field.text),
                                              caret: Corrector.caret(field.caret, after: applied))
                    }
                    if applied.count < fixes.count { NSSound.beep() }
                    finish()
                }
            }
        }
    }

    /// Запасной способ для приложений, которые не показывают текст поля:
    /// набранное подряд (стирается и печатается заново) или выделенное (через буфер обмена).
    private func fixTyped(finish: @escaping () -> Void) {
        let snapshot = watcher.buffer
        let pid = frontPID
        // Повторное нажатие сразу после исправления — вернуть текст как был.
        if let last = watcher.lastFix, snapshot.hasSuffix(last.fixed) {
            Typer.replaceTail(old: last.fixed, new: last.original) { [self] in
                updateBuffer(expected: snapshot) {
                    watcher.buffer = String(snapshot.dropLast(last.fixed.count)) + last.original
                    watcher.lastFix = nil
                }
                finish()
            }
            return
        }

        if !snapshot.trimmingCharacters(in: .whitespaces).isEmpty {
            Speller.fix(snapshot) { [self] fixed in
                // Пока ждали ответ, человек мог продолжить печатать или уйти в другую программу.
                guard let fixed, watcher.buffer == snapshot, frontPID == pid else {
                    if fixed == nil { NSSound.beep() }
                    finish(); return
                }
                guard fixed != snapshot else { finish(); return }
                Typer.replaceTail(old: snapshot, new: fixed) { [self] in
                    updateBuffer(expected: snapshot) {
                        watcher.buffer = fixed
                        watcher.lastConverted = nil
                        watcher.lastFix = (snapshot, fixed)
                    }
                    finish()
                }
            }
            return
        }

        Typer.copySelection(selectWord: false) { [self] text in
            guard let text, text.count <= Corrector.maxSelection else { NSSound.beep(); finish(); return }
            Speller.fix(text) { [self] fixed in
                guard let fixed else { NSSound.beep(); finish(); return }
                // Ошибок нет или человек ушёл в другую программу — текст не трогаем.
                guard fixed != text, frontPID == pid else { finish(); return }
                Typer.paste(fixed) { [self] in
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

import AppKit
import ServiceManagement

/// Текст на языке системы: русский для русской системы, иначе английский.
let isRussian = Locale.preferredLanguages.first?.hasPrefix("ru") ?? false
func L(_ ru: String, _ en: String) -> String { isRussian ? ru : en }

/// Окно «Как пользоваться»: открывается при первом запуске, пока нет доступа, и из меню.
final class WelcomeWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var accessRow: NSStackView?
    private var timer: Timer?
    var onClose: (() -> Void)?

    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    /// Для проверки: сохранить окно картинкой (`DoubleShift --render-welcome out.png`).
    func render(to path: String) {
        build()
        refresh()
        // Вне экрана, чтобы ничего не мелькнуло
        window?.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window?.orderFrontRegardless()
        window?.display()
        guard let view = window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.setFrameSize(view.fittingSize)
        // Через PDF: так рисуются все подписи и кнопки
        let pdf = view.dataWithPDF(inside: view.bounds)
        guard let image = NSImage(data: pdf) else { return }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.windowBackgroundColor.setFill()
        NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh).fill()
        image.draw(in: NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        onClose?()
    }

    // MARK: Содержимое

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 10),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("Двойной Shift", "Double Shift")
        w.isReleasedWhenClosed = false
        w.delegate = self

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let name = label(L("Двойной Shift", "Double Shift"), size: 22, weight: .bold)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let header = NSStackView(views: [icon, vstack([name, label(L("Версия ", "Version ") + version, secondary: true)], spacing: 2)])
        header.spacing = 14

        let rows = vstack([
            feature(L("Правый Shift два раза", "Right Shift twice"),
                    L("Набрали не в той раскладке («ghbdtn» вместо «привет») — текст переведётся, раскладка переключится.",
                      "Typed in the wrong layout (\u{201C}ghbdtn\u{201D} instead of \u{201C}привет\u{201D})? The text is converted and the layout switches.")),
            feature(L("Левый Shift два раза", "Left Shift twice"),
                    L("Исправит ошибки: весь текст, если курсор в конце; одно слово, если вы вернулись к нему курсором; или выделенное.",
                      "Fixes spelling: the whole text if the cursor is at the end, one word if you moved the cursor back to it, or the selection.")),
            feature(L("Нажать ещё раз сразу после", "Press again right after"),
                    L("Вернёт как было.", "Undoes the change.")),
        ], spacing: 12)

        let access = NSStackView()
        access.orientation = .vertical
        access.alignment = .leading
        access.spacing = 6
        accessRow = access

        let privacy = label(L("Исправление ошибок отправляет исправляемый текст в Яндекс.Спеллер и LanguageTool — только когда вы дважды нажимаете левый Shift. Программа не сохраняет на диск то, что вы печатаете. Смена раскладки работает без интернета.",
                              "Spell checking sends the text being fixed to Yandex.Speller and LanguageTool — only when you press left Shift twice. The app never saves what you type to disk. Layout conversion works offline."))
        // Обязательные подписи сервисов: шрифт и цвет как у основного текста.
        // Условия Яндекса требуют именно эту фразу — оставляем её по-русски и в английском интерфейсе.
        let yandex = link("Проверка правописания: Яндекс.Спеллер", "http://api.yandex.ru/speller/")
        let lt = link(L("Грамматика: LanguageTool", "Grammar: LanguageTool"), "https://languagetool.org")

        let login = NSButton(checkboxWithTitle: L("Открывать при входе в систему", "Open at login"),
                             target: self, action: #selector(toggleLogin(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let done = NSButton(title: L("Готово", "Done"), target: self, action: #selector(close))
        done.keyEquivalent = "\r"
        let bottom = NSStackView(views: [login, NSView(), done])
        bottom.distribution = .fill

        let content = vstack([header, rows, access, privacy, vstack([yandex, lt], spacing: 4), bottom], spacing: 20)
        content.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 22, right: 28)
        content.translatesAutoresizingMaskIntoConstraints = false
        for v in [rows, privacy, bottom] as [NSView] {
            v.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -56).isActive = true
        }
        let host = NSView()
        host.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            content.topAnchor.constraint(equalTo: host.topAnchor),
            content.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            host.widthAnchor.constraint(equalToConstant: 480),
        ])
        w.contentView = host
        window = w
    }

    /// Строка о доступе: зелёная галочка или кнопка «Разрешить».
    private func refresh() {
        guard let access = accessRow else { return }
        let trusted = AXIsProcessTrusted()
        let layoutsOK = Layouts() != nil
        let key = "\(trusted)-\(layoutsOK)"
        if access.identifier?.rawValue == key { return }
        access.identifier = NSUserInterfaceItemIdentifier(key)
        access.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if trusted {
            access.addArrangedSubview(label("✓ " + L("Доступ к клавиатуре разрешён — можно пользоваться.",
                                                    "Keyboard access granted — you're all set."), color: .systemGreen))
        } else {
            access.addArrangedSubview(label(L("Нужен доступ к клавиатуре. В настройках откройте «Универсальный доступ» и включите «Двойной Shift».",
                                              "Keyboard access is needed. In Settings, open Accessibility and turn on Double Shift."),
                                            weight: .semibold))
            access.addArrangedSubview(NSButton(title: L("Открыть настройки…", "Open Settings…"),
                                               target: self, action: #selector(openAccess)))
        }
        if !layoutsOK {
            access.addArrangedSubview(label(L("Для смены раскладки добавьте русскую и английскую раскладки: Настройки → Клавиатура → Источники ввода.",
                                              "For layout conversion, add both Russian and English layouts: Settings → Keyboard → Input Sources."),
                                            color: .systemOrange))
        }
        access.arrangedSubviews.forEach {
            ($0 as? NSTextField)?.preferredMaxLayoutWidth = 424
        }
    }

    @objc private func openAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func toggleLogin(_ sender: NSButton) {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch { NSSound.beep() }
        sender.state = service.status == .enabled ? .on : .off
    }

    @objc private func close() { window?.close() }

    // MARK: Мелочи вёрстки

    private func vstack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    private func feature(_ title: String, _ text: String) -> NSView {
        vstack([label(title, weight: .semibold), label(text, secondary: true)], spacing: 2)
    }

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                       secondary: Bool = false, color: NSColor? = nil) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color ?? (secondary ? .secondaryLabelColor : .labelColor)
        l.preferredMaxLayoutWidth = 424
        l.isSelectable = false
        return l
    }

    /// Подпись-ссылка: тот же шрифт и цвет, что у основного текста, только подчёркнута; по клику открывает сайт.
    private func link(_ text: String, _ url: String) -> NSView {
        let b = NSButton(title: "", target: self, action: #selector(openLink(_:)))
        b.isBordered = false
        b.identifier = NSUserInterfaceItemIdentifier(url)
        b.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        b.setAccessibilityRole(.link)
        return b
    }

    @objc private func openLink(_ sender: NSButton) {
        if let s = sender.identifier?.rawValue, let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}

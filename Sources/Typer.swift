import AppKit

/// Нажимает клавиши за пользователя: стирает и печатает текст, копирует и вставляет.
enum Typer {
    private static let queue = DispatchQueue(label: "double-shift.typer")
    private static let source = CGEventSource(stateID: .privateState)
    /// Менеджеры буфера обмена (например, ClipVault) не сохраняют записи с этой меткой.
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private static func post(_ code: CGKeyCode, flags: CGEventFlags = [], text: String? = nil) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            if let text {
                let units = Array(text.utf16)
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            e.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            e.post(tap: .cghidEventTap)
            usleep(1500)
        }
    }

    /// Выполнить на очереди нажатий (по порядку, не мешая основному потоку).
    static func run(_ block: @escaping () -> Void) { queue.async(execute: block) }
    /// Напечатать текст — только изнутри `run`.
    static func typeNow(_ text: String) { for ch in text { post(0, text: String(ch)) } }
    /// Нажать Backspace — только изнутри `run`.
    static func backspaceNow() { post(51) }

    /// Заменяет конец набранного текста: стирает `old` и печатает `new`
    /// (одинаковое начало не трогает, чтобы нажатий было меньше).
    static func replaceTail(old: String, new: String, done: @escaping () -> Void) {
        let common = zip(old, new).prefix { $0 == $1 }.count
        let erase = old.count - common
        let type = String(new.dropFirst(common))
        queue.async {
            for _ in 0..<erase { post(51) }
            for ch in type { post(0, text: String(ch)) }
            DispatchQueue.main.async(execute: done)
        }
    }

    // MARK: Работа с выделенным текстом через буфер обмена

    /// Копирует выделение и сразу возвращает буфер обмена как было (текст держим в памяти).
    /// Если ничего не выделено и `selectWord` — выделяет слово слева от курсора и копирует его.
    /// `noSelection`: система уже знает, что выделения нет (тогда первое копирование пропускаем —
    /// редакторы кода по Cmd+C без выделения копируют всю строку).
    static func copySelection(selectWord: Bool, noSelection: Bool = false, done: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        queue.async {
            var text = noSelection ? nil : copy(pb)
            if text == nil, selectWord {
                post(123, flags: [.maskAlternate, .maskShift]) // Option+Shift+←
                usleep(50_000)
                text = copy(pb)
            }
            DispatchQueue.main.async {
                restore(pb, saved)
                done(text)
            }
        }
    }

    private static func copy(_ pb: NSPasteboard) -> String? {
        let before = pb.changeCount
        post(8, flags: .maskCommand) // Cmd+C
        for _ in 0..<40 { // ждём до 0,4 с
            usleep(10_000)
            if pb.changeCount != before { return pb.string(forType: .string).flatMap { $0.isEmpty ? nil : $0 } }
        }
        return nil
    }

    /// Вставляет текст вместо выделения через буфер обмена и возвращает прежнее содержимое.
    /// Если за это время человек сам что-то скопировал — его копию не трогаем.
    static func paste(_ text: String, done: @escaping () -> Void) {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: transient)
        pb.writeObjects([item])
        let ours = pb.changeCount
        queue.async {
            post(9, flags: .maskCommand) // Cmd+V
            usleep(800_000) // медленным программам нужно время, чтобы забрать текст
            DispatchQueue.main.async {
                if pb.changeCount == ours { restore(pb, saved) }
                done()
            }
        }
    }

    private static func snapshot(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pb.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
    }

    private static func restore(_ pb: NSPasteboard, _ saved: [[NSPasteboard.PasteboardType: Data]]) {
        pb.clearContents()
        guard !saved.isEmpty else { return }
        pb.writeObjects(saved.map { dict in
            let item = NSPasteboardItem()
            for (t, v) in dict { item.setData(v, forType: t) }
            item.setData(Data(), forType: transient)
            return item
        })
    }
}

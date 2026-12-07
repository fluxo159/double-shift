import AppKit
import Carbon

/// Пара раскладок (русская и английская) и таблицы «какая буква на той же клавише».
final class Layouts {
    enum Direction { case ruToEn, enToRu }

    let ru: TISInputSource
    let en: TISInputSource
    private var ruToEn: [Character: Character] = [:]
    private var enToRu: [Character: Character] = [:]

    /// Берёт включённые в системе русскую и английскую раскладки.
    init?() {
        let filter = [
            kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]
        else { return nil }
        func language(_ s: TISInputSource) -> String? {
            guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceLanguages) else { return nil }
            return (Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String])?.first
        }
        guard let ru = list.first(where: { language($0) == "ru" }),
              let en = list.first(where: { language($0) == "en" }) else { return nil }
        self.ru = ru
        self.en = en
        let ruKeys = Layouts.keyChars(ru), enKeys = Layouts.keyChars(en)
        // Сначала клавиши без Shift, потом с Shift: так у цифр и знаков приоритет у обычного нажатия.
        for shift in [false, true] {
            for code in 0...50 where ![36, 48, 49].contains(code) {
                guard let r = ruKeys[Key(code: code, shift: shift)],
                      let e = enKeys[Key(code: code, shift: shift)] else { continue }
                if ruToEn[r] == nil { ruToEn[r] = e }
                if enToRu[e] == nil { enToRu[e] = r }
            }
        }
    }

    private struct Key: Hashable { let code: Int; let shift: Bool }

    private static func keyChars(_ source: TISInputSource) -> [Key: Character] {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return [:] }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var result: [Key: Character] = [:]
        for shift in [false, true] {
            let mods = UInt32(shift ? (shiftKey >> 8) & 0xFF : 0)
            for code in 0...50 {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, UInt16(code), UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &chars)
                guard status == noErr, length == 1 else { continue }
                let s = String(utf16CodeUnits: chars, count: 1)
                if let c = s.first { result[Key(code: code, shift: shift)] = c }
            }
        }
        return result
    }

    // MARK: Перевод текста

    /// В какую сторону переводить: по тому, каких букв больше.
    func direction(of text: String) -> Direction {
        var cyr = 0, lat = 0
        for s in text.unicodeScalars where CharacterSet.letters.contains(s) {
            if (0x0400...0x04FF).contains(s.value) { cyr += 1 } else if s.isASCII { lat += 1 }
        }
        if cyr != lat { return cyr > lat ? .ruToEn : .enToRu }
        return isCurrentRussian ? .ruToEn : .enToRu
    }

    func convert(_ text: String, _ dir: Direction) -> String {
        let map = dir == .ruToEn ? ruToEn : enToRu
        return String(text.map { map[$0] ?? $0 })
    }

    var isCurrentRussian: Bool {
        guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(cur, kTISPropertyInputSourceLanguages),
              let langs = Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String]
        else { return false }
        return langs.first == "ru"
    }

    /// Включает раскладку, на которую перевели текст.
    func select(after dir: Direction) {
        TISSelectInputSource(dir == .ruToEn ? en : ru)
    }

    // MARK: Какие слова переводить

    /// Последнее слово переводится всегда; к нему добавляются предыдущие слова,
    /// пока они выглядят набранными не в той раскладке (как есть — ошибка, после перевода — нормальное слово)
    /// и набраны в ту же сторону, что и последнее (не смешиваем перевод RU→EN и EN→RU в одной фразе).
    func tailToConvert(_ text: String) -> String {
        let chars = Array(text)
        var end = chars.count
        while end > 0, chars[end - 1].isWhitespace { end -= 1 }
        var start = end
        while start > 0, !chars[start - 1].isWhitespace { start -= 1 }
        if start == end { return "" }
        let dir = direction(of: String(chars[start..<end]))
        while true {
            var k = start
            while k > 0, chars[k - 1].isWhitespace { k -= 1 }
            if k == 0 || k == start { break }
            var m = k
            while m > 0, !chars[m - 1].isWhitespace { m -= 1 }
            let word = String(chars[m..<k])
            if direction(of: word) == dir, looksMistyped(word) { start = m } else { break }
        }
        return String(chars[start...])
    }

    /// Однобуквенные слова: проверка орфографии считает правильной любую букву, поэтому сверяем по списку.
    private static let oneLetter: [String: Set<String>] = [
        "en": ["a", "i"],
        "ru": ["а", "б", "в", "ж", "и", "к", "о", "с", "у", "я"],
    ]

    func looksMistyped(_ word: String) -> Bool {
        guard word.contains(where: { $0.isLetter }) else { return false }
        let dir = direction(of: word)
        // Слова заглавными проверка орфографии пропускает как сокращения — проверяем строчными
        let source = word.lowercased()
        let converted = convert(word, dir).lowercased()
        let (from, to) = dir == .ruToEn ? ("ru", "en") : ("en", "ru")
        let letters = source.filter { $0.isLetter }
        if letters.count == 1 {
            let target = converted.filter { $0.isLetter }
            return !(Layouts.oneLetter[from]?.contains(letters) ?? false)
                && (Layouts.oneLetter[to]?.contains(target) ?? false)
        }
        return !Layouts.spelledRight(source, from) && Layouts.spelledRight(converted, to)
    }

    static func spelledRight(_ word: String, _ language: String) -> Bool {
        let script: ClosedRange<UInt32> = language == "ru" ? 0x0400...0x04FF : 0x41...0x7A
        guard word.unicodeScalars.contains(where: { script.contains($0.value) && CharacterSet.letters.contains($0) })
        else { return false }
        let range = NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: language, wrap: false,
            inSpellDocumentWithTag: 0, wordCount: nil)
        return range.location == NSNotFound
    }
}

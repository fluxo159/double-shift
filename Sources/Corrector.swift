import Foundation

/// Логика без сети и без клавиатуры: что исправлять и как пересчитать позиции.
enum Corrector {
    /// Что исправить в поле ввода.
    struct Plan: Equatable {
        /// Участок, правки в котором применяются.
        let target: NSRange
        /// Участок, который отправляется на проверку (вокруг цели, чтобы был контекст).
        let context: NSRange
        /// true — исправить всё; false — только то, что задевает цель.
        let whole: Bool
    }

    /// Курсор в конце текста — исправить всё; есть выделение — выделенное;
    /// курсор внутри или рядом со словом — только это слово, но с контекстом вокруг.
    static func plan(text: String, selection: NSRange) -> Plan? {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return nil }
        if selection.length > 0, selection.location + selection.length <= length {
            // Слишком большое выделение не отправляем (лимиты сервисов)
            guard selection.length <= maxSelection else { return nil }
            return Plan(target: selection, context: paragraphs(ns, around: selection), whole: false)
        }
        let cursor = min(max(selection.location, 0), length)
        if ns.substring(from: cursor).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if length <= maxWhole {
                let all = NSRange(location: 0, length: length)
                return Plan(target: all, context: all, whole: true)
            }
            // Длинный текст: последний непустой абзац (не больше ~3000 символов)
            var last = cursor - 1
            while last > 0, let s = Unicode.Scalar(ns.character(at: last)),
                  CharacterSet.whitespacesAndNewlines.contains(s) { last -= 1 }
            let range = paragraphs(ns, around: NSRange(location: max(last, 0), length: 0))
            return Plan(target: range, context: range, whole: true)
        }
        guard let word = wordRange(ns, at: cursor) else { return nil }
        return Plan(target: word, context: paragraphs(ns, around: word), whole: false)
    }

    static func wordRange(_ ns: NSString, at cursor: Int) -> NSRange? {
        func isWord(_ u: unichar) -> Bool {
            guard let s = Unicode.Scalar(u) else { return false }
            return CharacterSet.alphanumerics.contains(s) || u == 0x2D || u == 0x27 || u == 0x2019
        }
        var start = cursor, end = cursor
        while start > 0, isWord(ns.character(at: start - 1)) { start -= 1 }
        while end < ns.length, isWord(ns.character(at: end)) { end += 1 }
        return start == end ? nil : NSRange(location: start, length: end - start)
    }

    /// Весь текст исправляется целиком, если он не длиннее этого (символов UTF-16).
    static let maxWhole = 4000
    /// Самое большое выделение, которое отправляется на проверку.
    static let maxSelection = 4000

    /// Абзац вокруг участка, не длиннее ~3000 символов.
    private static func paragraphs(_ ns: NSString, around r: NSRange) -> NSRange {
        let p = ns.paragraphRange(for: r)
        guard p.length > 3000 else { return p }
        let start = max(p.location, r.location - 1500)
        let end = min(p.location + p.length, r.location + r.length + 1500)
        return NSRange(location: start, length: end - start)
    }

    /// Правки из участка `plan.context` → в позициях всего поля, только нужные.
    static func relevant(_ fixes: [TextFix], for plan: Plan) -> [TextFix] {
        let t = plan.target
        return fixes
            .map { TextFix(offset: $0.offset + plan.context.location, length: $0.length, value: $0.value) }
            .filter { f in
                if plan.whole { return true }
                if f.length == 0 { return f.offset >= t.location && f.offset <= t.location + t.length }
                return f.offset < t.location + t.length && f.end > t.location
            }
    }

    // MARK: Работа со списком правок

    /// Только правки, которые целиком лежат внутри текста этой длины (защита от странного ответа сервиса).
    static func valid(_ fixes: [TextFix], length: Int) -> [TextFix] {
        fixes.filter { $0.offset >= 0 && $0.length >= 0 && $0.end <= length }
    }

    static func nonOverlapping(_ fixes: [TextFix]) -> [TextFix] {
        var out: [TextFix] = []
        for f in fixes.sorted(by: { $0.offset < $1.offset }) where f.offset >= 0 {
            if let last = out.last, f.offset < last.end { continue }
            out.append(f)
        }
        return out
    }

    static func apply(_ fixes: [TextFix], to text: String) -> String {
        let result = NSMutableString(string: text)
        for f in nonOverlapping(fixes).reversed() where f.end <= result.length {
            result.replaceCharacters(in: NSRange(location: f.offset, length: f.length), with: f.value)
        }
        return result as String
    }

    /// Соединяет правки Яндекса (в позициях исходного текста) и правки LanguageTool
    /// (в позициях текста после Яндекса) в один список в позициях исходного текста.
    static func merge(_ first: [TextFix], then second: [TextFix]) -> [TextFix] {
        var merged = first
        var extra: [TextFix] = []
        outer: for f in second.sorted(by: { $0.offset > $1.offset }) {
            var delta = 0
            for (i, y) in first.enumerated() {
                let newStart = y.offset + delta
                let newEnd = newStart + y.value.utf16.count
                if f.length == 0, f.offset == newStart {
                    // Вставка прямо перед словом, которое исправил Яндекс: приклеиваем к его правке
                    merged[i].value = f.value + merged[i].value
                    continue outer
                }
                if f.end <= newStart { break }
                if f.offset >= newStart, f.end <= newEnd {
                    // Правка внутри слова, которое уже исправил Яндекс (например, заглавная буква).
                    let v = NSMutableString(string: merged[i].value)
                    v.replaceCharacters(in: NSRange(location: f.offset - newStart, length: f.length), with: f.value)
                    merged[i].value = v as String
                    continue outer
                }
                if f.offset < newEnd { continue outer } // частично пересекается — пропускаем
                delta += y.value.utf16.count - y.length
            }
            extra.append(TextFix(offset: f.offset - delta, length: f.length, value: f.value))
        }
        return nonOverlapping(merged + extra)
    }

    /// Правки, которые вернут текст как был (в позициях уже исправленного текста).
    static func reverse(_ fixes: [TextFix], in original: String) -> [TextFix] {
        let ns = original as NSString
        var delta = 0
        return nonOverlapping(valid(fixes, length: ns.length)).map { f in
            let newLength = f.value.utf16.count
            let back = TextFix(offset: f.offset + delta, length: newLength,
                               value: ns.substring(with: NSRange(location: f.offset, length: f.length)))
            delta += newLength - f.length
            return back
        }
    }

    /// Где окажется курсор после правок (если он был внутри исправленного слова — в его конце).
    static func caret(_ old: Int, after fixes: [TextFix]) -> Int {
        var delta = 0
        for f in nonOverlapping(fixes) {
            let newLength = f.value.utf16.count
            if f.end <= old {
                delta += newLength - f.length
            } else if f.offset < old {
                return f.offset + delta + newLength
            } else {
                break
            }
        }
        return old + delta
    }
}

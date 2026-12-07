import Foundation

/// Проверка без клавиатуры: `DoubleShift --selftest` (исправление ошибок требует интернета).
enum SelfTest {
    static func run() -> Bool {
        var ok = true
        func check(_ name: String, _ got: String, _ want: String) {
            let pass = got == want
            ok = ok && pass
            print(pass ? "✓" : "✗", name, "→", got, pass ? "" : "(ждали: \(want))")
        }
        guard let l = Layouts() else { print("✗ не найдены русская и английская раскладки"); return false }

        check("en→ru", l.convert("ghbdtn vbh", .enToRu), "привет мир")
        check("ru→en", l.convert("руддщ цщкдв", .ruToEn), "hello world")
        check("заглавные", l.convert("Ghbdtn rfr ltkf", .enToRu), "Привет как дела")
        check("хвост: одно слово", l.tailToConvert("Открой сайт пщщпду"), "пщщпду")
        check("хвост: вся фраза", l.tailToConvert("ghbdtn vbh"), "ghbdtn vbh")
        check("хвост: с пробелом", l.tailToConvert("hello ghbdtn "), "ghbdtn ")
        check("хвост: англ. в рус.", l.tailToConvert("купи ьшдл"), "ьшдл")

        // Найдено на QA 07.12
        check("хвост: однобуквенные слова", l.tailToConvert("z gjqle ljvjq"), "z gjqle ljvjq")
        check("хвост: и / в", l.tailToConvert("ghbdtn b gjrf"), "ghbdtn b gjrf")
        check("хвост: заглавными", l.tailToConvert("GHBDTN VBH"), "GHBDTN VBH")
        check("хвост: не смешивать направления", l.tailToConvert("ьшдл ghbdtn"), "ghbdtn")
        check("хвост: правильная буква a", l.tailToConvert("a ghbdtn"), "ghbdtn")
        let ins = Corrector.merge([TextFix(offset: 11, length: 4, value: "дела")], then: [TextFix(offset: 11, length: 0, value: "твои ")])
        check("вставка перед правкой Яндекса", Corrector.apply(ins, to: "привет как дила"), "привет как твои дела")
        check("правка за концом текста", String(Corrector.reverse([TextFix(offset: 2, length: 5, value: "X")], in: "abc").count), "0")
        let long = String(repeating: "слово ", count: 800) + "последний абзац\n\n"
        let pl = Corrector.plan(text: long, selection: NSRange(location: (long as NSString).length, length: 0))
        check("длинный текст: последний непустой абзац",
              pl.map { (long as NSString).substring(with: $0.target).contains("последний абзац") ? "да" : "нет" } ?? "нет", "да")
        let big = String(repeating: "a", count: 5000)
        check("слишком большое выделение", Corrector.plan(text: big, selection: NSRange(location: 0, length: 5000)) == nil ? "нет" : "есть", "нет")

        // Логика правок без сети
        let m1 = Corrector.merge([TextFix(offset: 11, length: 4, value: "дела")], then: [TextFix(offset: 0, length: 6, value: "Привет")])
        check("слияние", Corrector.apply(m1, to: "привет как дила"), "Привет как дела")
        let m2 = Corrector.merge([TextFix(offset: 0, length: 4, value: "дела")], then: [TextFix(offset: 0, length: 4, value: "Дела")])
        check("слияние внутри слова", Corrector.apply(m2, to: "дила как"), "Дела как")
        let base = "ни кто не помагает мне"
        let fx = [TextFix(offset: 0, length: 6, value: "никто"), TextFix(offset: 10, length: 8, value: "помогает")]
        let done1 = Corrector.apply(fx, to: base)
        check("отмена", Corrector.apply(Corrector.reverse(fx, in: base), to: done1), base)
        check("курсор после правок", String(Corrector.caret(22, after: fx)), String((done1 as NSString).length))
        check("курсор внутри слова", String(Corrector.caret(13, after: fx)), "17")
        let text = "я сиводня пошол на роботу и ни чего"
        let p1 = Corrector.plan(text: text, selection: NSRange(location: 21, length: 0))
        check("план: слово под курсором", p1.map { (text as NSString).substring(with: $0.target) } ?? "нет", "роботу")
        let p2 = Corrector.plan(text: text + " ", selection: NSRange(location: (text as NSString).length + 1, length: 0))
        check("план: курсор в конце — всё", p2?.whole == true ? "всё" : "нет", "всё")

        // Слово под курсором с контекстом (сеть)
        if let p1 {
            var got: [TextFix]?
            var finished = false
            Speller.fixes(text) { got = $0; finished = true }
            let deadline = Date().addingTimeInterval(20)
            while !finished, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            check("исправить только слово", got.map { Corrector.apply(Corrector.relevant($0, for: p1), to: text) } ?? "нет ответа",
                  "я сиводня пошол на работу и ни чего")
        }

        let samples = [
            ("😀 как дила", "😀 как дела"),
            ("Как дила", "Как дела"),
            ("завтро я пайду на роботу если ни забуду", "Завтра я пойду на работу если не забуду"),
            ("я сиводня купил хлеп. мне нравица эта ида", "Я сегодня купил хлеб. Мне нравится эта еда"),
        ]
        for (text, want) in samples {
            var fixed: String?
            var done = false
            Speller.fix(text) { fixed = $0; done = true }
            let deadline = Date().addingTimeInterval(20)
            while !done, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            check("исправление", fixed ?? "нет ответа", want)
        }
        return ok
    }
}

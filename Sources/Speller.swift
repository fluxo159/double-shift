import Foundation

/// Одна правка: заменить `length` символов с позиции `offset` на `value`
/// (позиции в единицах UTF-16 — так их считают и macOS, и оба сервиса).
struct TextFix: Equatable {
    var offset: Int, length: Int, value: String
    var end: Int { offset + length }
}

/// Поиск ошибок в два шага (нужен интернет, оба сервиса бесплатные):
/// 1) Яндекс.Спеллер — опечатки с учётом частоты слов («как дила» → «как дела», «на роботу» → «на работу»);
/// 2) LanguageTool — то, что Яндекс пропустил, и заглавные буквы в начале предложений.
/// Все правки отдаются в позициях исходного текста.
enum Speller {
    /// Сеть без следов: ничего не пишет на диск (ни кэш, ни cookies).
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    /// Правки для текста или nil, если оба сервиса недоступны.
    static func fixes(_ text: String, completion: @escaping ([TextFix]?) -> Void) {
        DispatchQueue.global().async {
            let result = findFixes(text)
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Исправленный текст целиком (для набранного без поддержки универсального доступа).
    static func fix(_ text: String, completion: @escaping (String?) -> Void) {
        fixes(text) { completion($0.map { Corrector.apply($0, to: text) }) }
    }

    private static func findFixes(_ text: String) -> [TextFix]? {
        let first = yandex(text)
        let yandexFixes = Corrector.nonOverlapping(first ?? [])
        let second = languageTool(Corrector.apply(yandexFixes, to: text))
        if first == nil && second == nil { return nil }
        return Corrector.merge(yandexFixes, then: second ?? [])
    }

    // MARK: Сервисы

    private static func yandex(_ text: String) -> [TextFix]? {
        struct Match: Decodable { let pos: Int, len: Int, s: [String] }
        guard let data = post("https://speller.yandex.net/services/spellservice.json/checkText",
                              ["text": text, "lang": "ru,en", "options": "4"]), // 4 — не трогать ссылки
              let matches = try? JSONDecoder().decode([Match].self, from: data) else { return nil }
        return matches.compactMap { m in m.s.first.map { TextFix(offset: m.pos, length: m.len, value: $0) } }
    }

    private static func languageTool(_ text: String) -> [TextFix]? {
        struct Response: Decodable { let matches: [Match] }
        struct Match: Decodable { let offset: Int, length: Int, replacements: [Value], rule: Rule }
        struct Value: Decodable { let value: String }
        struct Rule: Decodable { let issueType: String? }
        let hasCyrillic = text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        guard let data = post("https://api.languagetool.org/v2/check",
                              ["text": text, "language": hasCyrillic ? "ru-RU" : "en-US"]),
              let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return response.matches.compactMap { m in
            guard m.rule.issueType != "style", let v = m.replacements.first?.value else { return nil }
            return TextFix(offset: m.offset, length: m.length, value: v)
        }
    }

    /// Синхронный POST-запрос формой; nil при любой ошибке.
    private static func post(_ url: String, _ fields: [String: String]) -> Data? {
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // "+" в форме значит пробел, поэтому экранируем его отдельно.
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)

        var result: Data?
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result = data }
            done.signal()
        }.resume()
        done.wait()
        return result
    }
}

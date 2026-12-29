import Foundation

// MARK: - Фразы ядра для экранов «Чертежи», «Электрика и трубы», «Отправить»
// Ключи — русские, перевод — каталог строк приложения; подстановки — «%@», без String(format:): неверный перевод не
// уронит приложение. Только Foundation — ядро проверяется тестами на Linux, где каталога нет и фраза остаётся русской.

enum ScreenText {
    /// Перевод русского ключа — то же, что `.tr`.
    static var localize: (String) -> String = { Bundle.main.localizedString(forKey: $0, value: $0, table: nil) }

    /// Русский ли интерфейс: от этого зависят формы счёта («2 места», «5 мест»).
    static var russian: () -> Bool = { (Bundle.main.preferredLocalizations.first ?? "ru").hasPrefix("ru") }

    /// Длина для человека: в приложении — метры или футы по его выбору, в тестах (Linux и Mac) — «0,45 м».
    static var length: (Double) -> String = { meters in
        #if canImport(SwiftUI) && !os(macOS)
        return Units.length(meters)
        #else
        return String(format: "%.2f", meters).replacingOccurrences(of: ".", with: ",") + " м"
        #endif
    }

    /// Небольшой размер: «20 см», а у кого футы — «8″».
    static func centimetres(_ meters: Double, digits: Int = 0) -> String {
        #if canImport(SwiftUI) && !os(macOS)
        if Units.imperial { return Units.length(meters) }
        #endif
        return fill("%@ см", number(meters * 100, digits: digits))
    }

    /// Десятичная запятая — русский и испанский, иначе точка.
    static var decimalComma: () -> Bool = {
        let code = Bundle.main.preferredLocalizations.first ?? "ru"
        return code.hasPrefix("ru") || code.hasPrefix("es")
    }

    static func tr(_ key: String) -> String { localize(key) }

    /// Число без лишних нулей: «10», «5,75».
    static func number(_ value: Double, digits: Int = 2) -> String {
        guard value.isFinite else { return "—" }
        var text = String(format: "%.\(max(0, digits))f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return decimalComma() ? text.replacingOccurrences(of: ".", with: ",") : text
    }

    /// Перевод шаблона и подстановка: «%@» — по порядку, «%1$@» — по номеру (в китайском порядок слов другой). Лишние
    /// места остаются пустыми.
    static func fill(_ key: String, _ args: String...) -> String { fill(key, args) }

    static func fill(_ key: String, _ args: [String]) -> String {
        let template = Array(tr(key))
        var out = "", next = 0, i = 0
        while i < template.count {
            guard template[i] == "%", i + 1 < template.count else { out.append(template[i]); i += 1; continue }
            if template[i + 1] == "@" {
                if next < args.count { out += args[next] }
                next += 1
                i += 2
            } else if template[i + 1] == "%" {
                out += "%"
                i += 2
            } else if i + 3 < template.count, let n = template[i + 1].wholeNumberValue, template[i + 2] == "$", template[i + 3] == "@" {
                if args.indices.contains(n - 1) { out += args[n - 1] }
                i += 4
            } else {
                out.append(template[i])
                i += 1
            }
        }
        return out
    }

    /// Счёт с «%@»: по‑русски три формы (1 место, 2 места, 5 мест), в переводах две — «один» и «много».
    static func count(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        guard russian() else { return fill(abs(n) == 1 ? one : many, String(n)) }
        let hundred = abs(n) % 100, ten = hundred % 10
        if (11...14).contains(hundred) { return fill(many, String(n)) }
        if ten == 1 { return fill(one, String(n)) }
        return fill((2...4).contains(ten) ? few : many, String(n))
    }

    /// «чертежи», «чертежи и смета», «чертежи, смета и акт» — части уже переведены.
    static func list(_ parts: [String]) -> String {
        guard let first = parts.first, let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
        let head = parts.dropFirst().dropLast().reduce(first) { fill("%@, %@", $0, $1) }
        return fill("%@ и %@", head, last)
    }

    /// Первая буква — заглавная: «чертежи и смета» → «Чертежи и смета».
    static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

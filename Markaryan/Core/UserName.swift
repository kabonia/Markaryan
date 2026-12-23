import Foundation

/// Как зовут человека — одно имя для «Дома», профиля, плитки с буквой в шапке и Ники. Своё имя (`MaketUserName`) главнее
/// реквизитов: «Реквизиты для КП» — о компании, их заполняют ради коммерческих предложений.
enum UserName {
    /// Имя, которое человек ввёл сам, иначе подписант из реквизитов; компания — не имя. nil — ещё не знаем.
    static func shown(own: String, signer: String) -> String? {
        [own, signer].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }

    /// Одна буква для плитки: «Ирина» → «И». nil — вместо буквы значок человека.
    static func letter(own: String, signer: String) -> String? {
        shown(own: own, signer: signer)?.first(where: \.isLetter).map { String($0).uppercased() }
    }

    /// Что введено в «Как к вам обращаться?»: без лишних пробелов, не длиннее 30 знаков.
    static func clean(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(30))
    }
}

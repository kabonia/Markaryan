import Foundation

// MARK: - Вход: что ввёл человек, что ответил сервер и какими словами это сказать
// Паролей нет: код из сообщения или письма, Apple или Google. Способы называет сервер (GET /v1/login).
// Только Foundation: проверяется тестами (Tests/SignIn). Запросы — SignIn+App.swift, экраны — Views/SignInView.swift.

/// Страна номера: код и как в ней пишут мобильный номер. Сам список — PhoneCountries.swift.
struct PhoneCountry: Equatable, Identifiable, Sendable {
    /// Регион по ISO: «AM».
    let id: String
    let code: String
    /// Сколько цифр бывает в номере после кода.
    let lengths: [Int]
    /// Группы цифр: 3‑3‑2‑2 → «900 123-45-67».
    let groups: [Int]
    /// Главная страна своего кода: «+7…» без подсказки — Россия, «+1…» — США.
    var main = true
    /// Номера начинаются с нуля, и он — часть номера; в остальных странах ноль впереди — для звонков внутри страны.
    var startsWithZero = false

    /// Обычная длина — та, которую показывает образец.
    var length: Int { groups.reduce(0, +) }
    var most: Int { max(length, lengths.max() ?? 0) }

    /// Флаг — две буквы региона особыми знаками: «AM» → 🇦🇲.
    var flag: String { String(String.UnicodeScalarView(id.unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) })) }

    /// Название на языке приложения — его знает сам iPhone.
    func name(_ language: String = AppLanguage.code) -> String { Locale(identifier: language).localizedString(forRegionCode: id) ?? id }

    /// Страны, куда сервер шлёт сообщения; не назвал — все.
    static func offered(_ codes: [String]?) -> [PhoneCountry] {
        guard let codes else { return all }
        return all.filter { codes.contains($0.code) }
    }

    /// Чья страна стоит сразу: по региону iPhone, иначе первая.
    static func start(region: String?, among list: [PhoneCountry]) -> PhoneCountry {
        list.first { $0.id == region } ?? list.first ?? all[0]
    }

    /// Поиск в списке: по названию, коду «+374» или «374».
    static func found(_ query: String, in list: [PhoneCountry], language: String = AppLanguage.code) -> [PhoneCountry] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return list }
        let digits = words.filter { $0.isASCII && $0.isNumber }
        if !digits.isEmpty { return list.filter { $0.code.hasPrefix(digits) } }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let hits = list.compactMap { item in item.name(language).range(of: words, options: options).map { (item, $0.lowerBound == item.name(language).startIndex) } }
        return hits.filter(\.1).map(\.0) + hits.filter { !$0.1 }.map(\.0)
    }

    /// «900 123-45-67»; недобранные цифры не показываются, лишние для образца — в последней группе.
    func pretty(_ digits: String) -> String {
        var rest = Substring(digits.prefix(most)), parts: [Substring] = []
        for (index, size) in groups.enumerated() where !rest.isEmpty {
            let take = index == groups.count - 1 ? rest.count : size
            parts.append(rest.prefix(take))
            rest = rest.dropFirst(take)
        }
        guard let first = parts.first else { return "" }
        guard parts.count > 1 else { return String(first) }
        return first + " " + parts.dropFirst().joined(separator: "-")
    }
    /// «+7 900 123-45-67».
    func whole(_ digits: String) -> String { "+\(code) \(pretty(digits))" }

    /// Без цифры для звонков внутри страны: «8 900…», «0 91…».
    func withoutTrunk(_ digits: String) -> String {
        if code == "7" { return digits.hasPrefix("8") ? String(digits.dropFirst()) : digits }
        return startsWithZero ? digits : String(digits.drop { $0 == "0" })
    }
}

/// Номер, как его набирают: цифры без кода страны. Вставили целиком («+374 91…», «8 900…») — страна узнаётся сама.
struct PhoneInput: Equatable, Sendable {
    var country: PhoneCountry
    private(set) var digits = ""

    var isWhole: Bool { country.lengths.contains(digits.count) }
    var pretty: String { country.pretty(digits) }
    var shown: String { country.whole(digits) }
    /// Что уходит на сервер.
    var full: String { "+" + country.code + digits }

    init(country: PhoneCountry, digits: String = "") {
        self.country = country
        self.digits = String(digits.prefix(country.most))
    }

    mutating func type(_ text: String, among list: [PhoneCountry]) {
        let clean = text.filter { $0.isASCII && $0.isNumber }
        if text.contains("+") || clean.count > country.most {
            // Сначала своя страна (у России и Казахстана код один), потом главные своих кодов.
            let ordered = [country] + list.filter { $0 != country && $0.main } + list.filter { !$0.main }
            if let found = ordered.first(where: { clean.hasPrefix($0.code) && $0.lengths.contains(clean.count - $0.code.count) }) {
                self = PhoneInput(country: found, digits: String(clean.dropFirst(found.code.count)))
                return
            }
        }
        digits = String(country.withoutTrunk(clean).prefix(country.most))
    }

    mutating func move(to next: PhoneCountry) {
        self = PhoneInput(country: next, digits: next.code == country.code ? digits : "")
    }
}

enum MailInput {
    static func clean(_ text: String) -> String { String(text.filter { !$0.isWhitespace }.prefix(120)) }
    /// Похоже на адрес: дальше проверит письмо.
    static func isWhole(_ text: String) -> Bool {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return domain.count > 1 && !domain.contains { $0.isEmpty } && (domain.last?.count ?? 0) > 1
    }
}

enum LoginCode {
    static let length = 6
    /// Цифры кода; вставили всё сообщение («Код СтройПлан 3D: 274913») — берём группу из шести цифр.
    static func typed(_ text: String) -> String {
        if let group = text.split(whereSeparator: { !$0.isNumber }).last(where: { $0.count == length }) { return String(group) }
        return String(text.filter(\.isASCII).filter(\.isNumber).prefix(length))
    }
}

// MARK: Ответы сервера

enum LoginKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case phone, email, apple, google

    var id: String { rawValue }
    /// Человека подтверждает код; Apple и Google подтверждают его сами.
    var byCode: Bool { self == .phone || self == .email }
    /// Русский ключ.
    var title: String {
        switch self {
        case .phone: "Телефон"
        case .email: "Почта"
        case .apple: "Apple"
        case .google: "Google"
        }
    }
}

/// Куда приходит код на номер: сообщение или мессенджер. Что подключено, говорит сервер.
enum LoginChannel: String, Sendable {
    case sms, whatsapp, telegram

    /// Русский ключ.
    var title: String {
        switch self {
        case .sms: "SMS"
        case .whatsapp: "WhatsApp"
        case .telegram: "Telegram"
        }
    }
    /// Заголовок над клетками кода — уже переведён.
    var codeTitle: String { self == .sms ? "Код из сообщения".tr : String(format: "Код в %@".tr, title.tr) }
    /// Кто пишет: в Telegram код приходит не от приложения, а из общего чата.
    var hint: String? { self == .telegram ? "Напишет чат «Verification Codes».".tr : nil }
}

/// Кто вошёл на этом iPhone.
struct LoginPerson: Codable, Equatable, Sendable {
    struct Way: Codable, Equatable, Sendable {
        var kind: String
        /// «+7 900 ••• •• 67», «an•••@mail.ru»: целиком сервер их не хранит.
        var shown: String
    }

    var name: String
    var phones: Int
    var ways: [Way]

    /// Одной строкой: пробелы внутри номера не рвутся.
    func shown(_ kind: LoginKind) -> String? { ways.first { $0.kind == kind.rawValue }?.shown.replacingOccurrences(of: " ", with: "\u{00A0}") }
}

struct LoginState: Codable, Equatable, Sendable {
    struct Ways: Codable, Equatable, Sendable {
        var phone: Bool?
        var email: Bool?
        var countries: [String]?
        /// Способы доставки кода на номер, первый — предложить сразу; нет — только SMS.
        var channels: [String]?
        var apple: Bool?
        /// Номер приложения в Google: с ним открывается их страница входа.
        var google: String?
    }

    var ways: Ways?
    var me: LoginPerson?

    /// Способ работает прямо сейчас.
    func has(_ kind: LoginKind) -> Bool {
        switch kind {
        case .phone: return ways?.phone == true && !PhoneCountry.offered(ways?.countries).isEmpty
        case .email: return ways?.email == true
        case .apple: return ways?.apple == true
        case .google: return ways?.google?.isEmpty == false
        }
    }
    /// Вход вообще работает: иначе о нём в приложении ни слова.
    var works: Bool { LoginKind.allCases.contains(where: has) }
    /// Показывать ли кнопку. Сервер ещё не ответил — всё, кроме Google: его страницу без ответа сервера не открыть. В пробной сборке
    /// видны и те способы, которые на сервере ещё не подключили.
    func offers(_ kind: LoginKind, trial: Bool) -> Bool { has(kind) || trial || (ways == nil && kind != .google) }
    /// Способы, которые знает эта сборка; пусто не бывает.
    var channels: [LoginChannel] {
        let known = (ways?.channels ?? []).compactMap(LoginChannel.init(rawValue:))
        return known.isEmpty ? [.sms] : known
    }
}

struct LoginSent: Decodable, Equatable, Sendable {
    var id: String
    /// Секунд до «Отправить ещё раз».
    var wait: Int?
    /// Как ушёл код на номер.
    var via: String?
}

struct LoginDone: Decodable, Equatable, Sendable {
    /// new — аккаунт завели сейчас, known — он уже был, linked — добавили способ входа.
    var status: String
    var joinedCredits: Int?
    var me: LoginPerson?
}

/// Отказ сервера: что показать у клеток кода и можно ли вводить дальше.
struct LoginRefusal: Error, Equatable, Sendable {
    var code: String?
    /// Уже переведено.
    var text: String
    var left: Int?

    /// Этот код больше не подойдёт — нужен новый.
    var needsNewCode: Bool { code == "tries" || code == "old" }

    /// `fallback` — слова сервера, уже переведённые.
    static func read(_ data: Data, fallback: String) -> LoginRefusal {
        struct Body: Decodable { var code: String?; var left: Int? }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        var text = fallback
        if body?.code == "wrong", let left = body?.left {
            text = "Код не подошёл.".tr + " " + String(format: "Осталось попыток: %lld".tr, left)
        }
        return LoginRefusal(code: body?.code, text: text, left: body?.left)
    }
}

/// Вход через Google их же страницей: в ответ приходит код, за него — подписанный токен (OAuth 2.0 с PKCE). Библиотека Google не нужна.
struct GoogleSignIn {
    /// «1234-abc.apps.googleusercontent.com».
    let client: String
    let verifier: String
    let nonce: String
    let state: String

    static let exchange = URL(string: "https://oauth2.googleapis.com/token")!

    /// Адрес, на который Google вернёт человека: имя приложения задом наперёд, как в их настройках.
    var scheme: String { client.split(separator: ".").reversed().joined(separator: ".") }
    private var back: String { scheme + ":/oauth2redirect" }

    /// `challenge` — отпечаток `verifier` (SHA‑256, base64url).
    func page(challenge: String) -> URL? {
        var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        parts?.queryItems = [("client_id", client), ("redirect_uri", back), ("response_type", "code"), ("scope", "openid email profile"),
                             ("code_challenge", challenge), ("code_challenge_method", "S256"), ("nonce", nonce), ("state", state)].map(URLQueryItem.init)
        return parts?.url
    }

    /// Код из ответа; чужой ответ (другое `state`) и отказ — nil.
    func code(from answer: URL) -> String? {
        let items = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        return value("state") == state ? value("code") : nil
    }

    func body(code: String) -> Data {
        var form = URLComponents()
        form.queryItems = [("client_id", client), ("code", code), ("code_verifier", verifier), ("grant_type", "authorization_code"), ("redirect_uri", back)].map(URLQueryItem.init)
        // В теле формы плюс — это пробел: свой плюс пишем кодом.
        return Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
    }
}

/// Случайные байты и отпечатки в адресах и запросах входа.
enum LoginSecret {
    static func random(_ count: Int = 32) -> String { text(Data((0..<count).map { _ in UInt8.random(in: .min ... .max) })) }
    /// Base64 для адресов: без «+», «/» и «=».
    static func text(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

enum LoginWelcome {
    static func title(_ name: String) -> String {
        name.isEmpty ? "С возвращением".tr : String(format: "С возвращением, %@".tr, name)
    }
    static func done(_ name: String) -> String {
        name.isEmpty ? "Готово".tr : String(format: "Готово, %@".tr, name)
    }
}

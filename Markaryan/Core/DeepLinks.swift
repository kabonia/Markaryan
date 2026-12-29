import Foundation
#if canImport(UIKit)
import SwiftUI
#endif

// MARK: - Ссылки smetapro://… : Siri, виджеты, Spotlight, «Команды»
//
// smetapro://voice                — голосовой помощник, сразу слушает
// smetapro://scan                 — скан комнаты; smetapro://scan/house — дом; smetapro://scan/ar — AR‑рулетка
// smetapro://estimate             — вкладка «Смета»
// smetapro://demo                 — студия с демо‑проектом «Дом в соснах»
// smetapro://project?id=<UUID>    — объект (без id — вкладка «Объекты»)
// smetapro://shopping             — закупка: все материалы одним списком
// smetapro://feature/<id>         — любая функция витрины по ShowcaseItem.id
// smetapro://home, smetapro://design — вкладки
// smetapro://together/<id>        — «Гуляем вместе»: войти в чужую прогулку по присланной ссылке
// smetapro://result/<место>?id=…  — готовый результат, платёж или задача (уведомления): адреса — ResultAddress.swift.
// smetapro://process/<вид>        — карточка процесса (Live Activity): её разбирает MarkaryanApp, здесь — nil.
//
// Разбор ссылок и ответы Siri — чистый Foundation: проверяются тестами на Linux (Tests/DeepLinks).
// Центр ссылок и переходы по экранам — в конце файла, только в приложении.

enum DeepLink: Hashable, Sendable {
    enum Scan: String, Hashable, Sendable { case room, house, ar }

    case voice
    case scan(Scan)
    case estimate
    case demo
    case project(UUID?)
    case shopping
    case feature(String)
    case home
    case design
    case result(ResultAddress)
    /// Кнопки на значке приложения: снять чек и записать замечание с фото.
    case receipt
    case remark
    /// «На что ушло» объекта — касание бюджета на экране блокировки.
    case spending(UUID?)
    /// «Гуляем вместе»: номер прогулки из присланной ссылки.
    case together(String)

    static let scheme = "smetapro"

    /// Наша ссылка или nil (чужая схема, smetapro://process/…, неизвестная команда, кривой id функции).
    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // smetapro://voice — команда в host; smetapro:voice и smetapro:///voice — в пути.
        var words = parts.path.split(separator: "/").map(String.init)
        if let host = parts.host, !host.isEmpty { words.insert(host, at: 0) }
        guard let head = words.first?.lowercased() else { return nil }
        let rest = Array(words.dropFirst())
        var query: [String: String] = [:]
        for item in parts.queryItems ?? [] {
            if let value = item.value, query[item.name.lowercased()] == nil { query[item.name.lowercased()] = value }
        }
        switch head {
        case "voice", "assistant", "listen", "say":
            self = .voice
        case "scan":
            switch (rest.first ?? query["kind"] ?? "room").lowercased() {
            case "room", "lidar": self = .scan(.room)
            case "house": self = .scan(.house)
            case "ar", "measure", "ruler": self = .scan(.ar)
            default: return nil
            }
        case "estimate", "smeta":
            self = .estimate
        case "demo", "pines":
            self = .demo
        case "project", "object":
            // Битый id — не повод потерять переход: откроем вкладку «Проект».
            self = .project((query["id"] ?? rest.first).flatMap(UUID.init(uuidString:)))
        case "shopping", "purchase", "shop":
            self = .shopping
        case "feature", "open":
            guard let id = query["id"] ?? rest.first, Self.isFeatureID(id) else { return nil }
            self = .feature(id)
        case "home":
            self = .home
        case "design":
            self = .design
        case ResultAddress.host:
            guard let address = ResultAddress(url: url) else { return nil }
            self = .result(address)
        case "receipt":
            self = .receipt
        case "remark":
            self = .remark
        case "spending":
            self = .spending((query["id"] ?? rest.first).flatMap(UUID.init(uuidString:)))
        case "together":
            // Номер — ровно 12 знаков ссылки: чужое не открываем.
            guard let id = rest.first ?? query["id"], id.count == 12, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
            self = .together(id)
        default:
            return nil
        }
    }

    /// Каноническая ссылка: её открывают виджеты, подсказки и «Команды».
    var url: URL {
        var c = URLComponents()
        c.scheme = Self.scheme
        switch self {
        case .voice: c.host = "voice"
        case .scan(let kind):
            c.host = "scan"
            if kind != .room { c.path = "/" + kind.rawValue }
        case .estimate: c.host = "estimate"
        case .demo: c.host = "demo"
        case .project(let id):
            c.host = "project"
            if let id { c.queryItems = [URLQueryItem(name: "id", value: id.uuidString)] }
        case .shopping: c.host = "shopping"
        case .feature(let id):
            c.host = "feature"
            c.path = "/" + id
        case .home: c.host = "home"
        case .design: c.host = "design"
        case .result(let address): return address.url
        case .receipt: c.host = "receipt"
        case .remark: c.host = "remark"
        case .spending(let id):
            c.host = "spending"
            if let id { c.queryItems = [URLQueryItem(name: "id", value: id.uuidString)] }
        case .together(let id):
            c.host = "together"
            c.path = "/" + id
        }
        return c.url ?? URL(fileURLWithPath: "/")
    }

    /// Короткое имя для аналитики: «voice», «scan_house», «feature_docs».
    var name: String {
        switch self {
        case .voice: return "voice"
        case .scan(let kind): return "scan_" + kind.rawValue
        case .estimate: return "estimate"
        case .demo: return "demo"
        case .project: return "project"
        case .shopping: return "shopping"
        case .feature(let id): return "feature_" + id
        case .home: return "home"
        case .design: return "design"
        case .result(let address): return "result_" + address.place.rawValue
        case .receipt: return "receipt"
        case .remark: return "remark"
        case .together: return "together"
        case .spending: return "spending"
        }
    }

    /// id функции витрины: латиница и цифры («photoRoom», «docs»), не длиннее 40 знаков.
    static func isFeatureID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 40 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

// MARK: - Ответы Siri: суммы «как говорят» и фразы про бюджет

/// Язык ответа по коду языка интерфейса («ru», «zh-Hans», «es-MX»); остальные — английский.
enum SiriLanguage: String, Sendable {
    case ru, en, es, zh

    init(code: String) {
        let c = code.lowercased()
        if c.hasPrefix("ru") { self = .ru } else if c.hasPrefix("es") { self = .es } else if c.hasPrefix("zh") { self = .zh } else { self = .en }
    }
}

/// Сумма для голоса и короткой карточки: «12 500», «812 тыс.», «1,2 млн», «1,5 млрд»; «1.2 million»; «1,2 millones»; «120万».
enum SiriMoney {
    static func spoken(_ value: Double, language: SiriLanguage = .ru, symbol: String? = nil) -> String {
        let v = value.isFinite ? abs(value) : 0
        let sign = value.isFinite && value <= -0.5 ? "−" : ""
        let number = language == .zh ? chinese(v) : western(v, language)
        guard let symbol, !symbol.isEmpty else { return sign + number }
        return sign + number + " " + symbol
    }

    private enum Scale { case thousand, million, billion }

    private static func western(_ v: Double, _ language: SiriLanguage) -> String {
        let decimal = language == .en ? "." : ","
        if v >= 999_950_000 {
            let x = rounded(v / 1e9, 1)
            return text(x, 1, decimal) + " " + word(.billion, x, language)
        }
        if v >= 999_500 {
            let x = rounded(v / 1e6, 1)
            return text(x, 1, decimal) + " " + word(.million, x, language)
        }
        if v >= 100_000 {
            let x = (v / 1e3).rounded()
            return grouped(Int64(x), separator(language)) + " " + word(.thousand, x, language)
        }
        return grouped(Int64(v.rounded()), separator(language))
    }

    private static func chinese(_ v: Double) -> String {
        let wan = v / 1e4
        if rounded(wan, 1) >= 10_000 { return text(rounded(v / 1e8, 2), 2, ".") + "亿" }
        if v >= 10_000 {
            let digits = wan < 10 ? 2 : 1
            return text(rounded(wan, digits), digits, ".") + "万"
        }
        return grouped(Int64(v.rounded()), ",")
    }

    private static func word(_ scale: Scale, _ x: Double, _ language: SiriLanguage) -> String {
        switch (language, scale) {
        case (.en, .thousand): return "thousand"
        case (.en, .million): return "million"
        case (.en, .billion): return "billion"
        case (.es, .thousand): return "mil"
        case (.es, .million): return x == 1 ? "millón" : "millones"
        case (.es, .billion): return "mil millones"
        case (_, .thousand): return "тыс."
        case (_, .million): return "млн"
        case (_, .billion): return "млрд"
        }
    }

    /// Разделитель тысяч: неразрывный пробел (как у CalculationEngine.money в ru_RU), запятая или точка.
    private static func separator(_ language: SiriLanguage) -> String {
        switch language {
        case .ru: return "\u{00A0}"
        case .es: return "."
        case .en, .zh: return ","
        }
    }

    private static func rounded(_ x: Double, _ digits: Int) -> Double {
        let p = pow(10, Double(digits))
        return (x * p).rounded() / p
    }

    /// Дробное без лишних нулей: 1.20 → «1,2», 2.0 → «2».
    private static func text(_ x: Double, _ digits: Int, _ decimal: String) -> String {
        var s = String(format: "%.\(digits)f", x)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s.replacingOccurrences(of: ".", with: decimal)
    }

    private static func grouped(_ n: Int64, _ separator: String) -> String {
        let digits = String(max(n, 0))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out += separator }
            out.append(ch)
        }
        return out
    }
}

/// Записанная трата: сколько, на что (как сказал человек) и в какую статью бюджета легла.
struct SiriExpense: Equatable, Sendable {
    var amount: Double
    var item: String
    var article: String
}

/// Деньги объекта для ответа Siri: траты, смета, свой бюджет и статьи.
struct SiriBudget: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        var title: String
        var planned: Double
        var actual: Double
        /// Перерасход больше 5 % — как в сводке объекта.
        var isOver: Bool { planned > 0 && actual > planned * 1.05 }
    }

    var project: String
    var spent: Double
    var planned: Double
    /// «Мой бюджет» на объект; 0 — не указан.
    var limit: Double
    var lines: [Line] = []

    /// С чем сравниваем траты: свой бюджет, если указан, иначе смета.
    var cap: Double { limit > 0 ? limit : planned }
    var capIsLimit: Bool { limit > 0 }
    var remaining: Double { cap - spent }
    var isOver: Bool { cap > 0 && spent > cap }
    /// Доля потраченного 0…1 для полосы (больше 1 — перерасход).
    var share: Double { cap > 0 ? min(max(spent / cap, 0), 9.99) : 0 }
    var overspent: [Line] { lines.filter(\.isOver) }
    /// Самые большие траты — для карточки Siri.
    var top: [Line] { Array(lines.filter { $0.actual > 0 }.sorted { $0.actual > $1.actual }.prefix(3)) }
}

/// Фразы ответа Siri. Шаблоны — русские ключи каталога строк; `tr` переводит шаблон (в приложении `{ $0.tr }`).
enum SiriReply {
    typealias Translate = (String) -> String

    /// «Записала 12 500 ₽ — плитка. Потрачено 1,2 млн из 2 млн ₽.» Статья — если человек назвал не её саму.
    static func expenseSaved(_ expense: SiriExpense, budget: SiriBudget, language: SiriLanguage = .ru, symbol: String = "₽",
                             tr: Translate = { $0 }) -> String {
        let amount = SiriMoney.spoken(expense.amount, language: language, symbol: symbol)
        let article = tr(expense.article)
        let first: String
        if expense.item.isEmpty {
            first = fill(tr("Записала %@ в статью «%@»."), [amount, article])
        } else if SiriText.same(expense.item, expense.article) || SiriText.same(expense.item, article) {
            first = fill(tr("Записала %@ — %@."), [amount, expense.item])
        } else {
            first = fill(tr("Записала %@ — %@, статья «%@»."), [amount, expense.item, article])
        }
        return first + " " + totals(budget, remaining: false, language: language, symbol: symbol, tr: tr)
    }

    /// «Потрачено 1,2 млн из 2 млн ₽.» и, если нужно, «Осталось 800 тыс. ₽.» или «Перерасход 150 тыс. ₽.»
    static func totals(_ b: SiriBudget, remaining: Bool = true, language: SiriLanguage = .ru, symbol: String = "₽",
                       tr: Translate = { $0 }) -> String {
        guard b.cap > 0 else { return fill(tr("Потрачено %@."), [SiriMoney.spoken(b.spent, language: language, symbol: symbol)]) }
        var text = fill(tr("Потрачено %@ из %@."), [SiriMoney.spoken(b.spent, language: language),
                                                    SiriMoney.spoken(b.cap, language: language, symbol: symbol)])
        if b.isOver {
            text += " " + fill(tr("Перерасход %@."), [SiriMoney.spoken(b.spent - b.cap, language: language, symbol: symbol)])
        } else if remaining {
            text += " " + fill(tr("Осталось %@."), [SiriMoney.spoken(b.remaining, language: language, symbol: symbol)])
        }
        return text
    }

    /// «Сколько потрачено»: «„Дача“: потрачено 1,2 млн из 2 млн ₽. Осталось 800 тыс. ₽. Больше плана: Отделка.»
    static func status(_ b: SiriBudget, language: SiriLanguage = .ru, symbol: String = "₽", tr: Translate = { $0 }) -> String {
        if b.spent <= 0 && b.cap <= 0 { return fill(tr("«%@»: трат и бюджета пока нет."), [b.project]) }
        if b.spent <= 0 {
            return fill(tr("«%@»: трат пока нет, бюджет — %@."), [b.project, SiriMoney.spoken(b.cap, language: language, symbol: symbol)])
        }
        var text: String
        if b.cap > 0 {
            text = fill(tr("«%@»: потрачено %@ из %@."), [b.project, SiriMoney.spoken(b.spent, language: language),
                                                       SiriMoney.spoken(b.cap, language: language, symbol: symbol)])
            if b.isOver {
                text += " " + fill(tr("Перерасход %@."), [SiriMoney.spoken(b.spent - b.cap, language: language, symbol: symbol)])
            } else {
                text += " " + fill(tr("Осталось %@."), [SiriMoney.spoken(b.remaining, language: language, symbol: symbol)])
            }
        } else {
            text = fill(tr("«%@»: потрачено %@. Бюджет не указан."), [b.project, SiriMoney.spoken(b.spent, language: language, symbol: symbol)])
        }
        let over = b.overspent.map { tr($0.title) }
        if !over.isEmpty { text += " " + fill(tr("Больше плана: %@."), [over.joined(separator: ", ")]) }
        return text
    }

    /// «Добавила задачу „Купить клей“ в „Дача“. Срок — 12 декабря. Открытых задач: 5.»
    static func taskAdded(title: String, project: String, open: Int, due: String? = nil, tr: Translate = { $0 }) -> String {
        var text = fill(tr("Добавила задачу «%@» в «%@»."), [title, project])
        if let due, !due.isEmpty { text += " " + fill(tr("Срок — %@."), [due]) }
        if open > 1 { text += " " + fill(tr("Открытых задач: %@."), [String(open)]) }
        return text
    }

    /// Подстановка в переведённый шаблон: «%@» по порядку, «%1$@»…«%9$@» по номеру, «%%» — знак процента.
    /// Без String(format:): неверный перевод не уронит приложение — лишние места останутся пустыми.
    static func fill(_ template: String, _ args: [String]) -> String {
        var out = ""
        var next = 0
        var i = template.startIndex
        while i < template.endIndex {
            let ch = template[i]
            let after = template.index(after: i)
            if ch == "%", after < template.endIndex {
                let c = template[after]
                if c == "@" {
                    if next < args.count { out += args[next] }
                    next += 1
                    i = template.index(after: after)
                    continue
                }
                if c == "%" {
                    out += "%"
                    i = template.index(after: after)
                    continue
                }
                if let n = c.wholeNumberValue, n >= 1 {
                    let dollar = template.index(after: after)
                    if dollar < template.endIndex, template[dollar] == "$" {
                        let at = template.index(after: dollar)
                        if at < template.endIndex, template[at] == "@" {
                            if n - 1 < args.count { out += args[n - 1] }
                            i = template.index(after: at)
                            continue
                        }
                    }
                }
            }
            out.append(ch)
            i = after
        }
        return out
    }
}

/// Сравнение слов из речи: регистр, «ё», окончания («на даче» ↔ «Дача»).
enum SiriText {
    static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func words(_ s: String) -> [String] { normalized(s).split(separator: " ").map(String.init) }

    /// Основа слова без окончания: «квартиру» → «кварти», «даче» → «дач».
    static func stem(_ w: String) -> String { w.count <= 3 ? w : String(w.prefix(max(3, w.count - 2))) }

    /// Подходит ли название объекта к тому, что сказали: хотя бы одно слово (от 3 букв) совпало по основе.
    static func matches(_ name: String, query: String) -> Bool {
        let asked = words(query).filter { $0.count >= 3 }
        let named = words(name)
        guard !asked.isEmpty, !named.isEmpty else { return false }
        return asked.contains { a in
            named.contains { n in stem(n).hasPrefix(stem(a)) || stem(a).hasPrefix(stem(n)) }
        }
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let x = normalized(a)
        return !x.isEmpty && x == normalized(b)
    }

    /// «Плитка» → «плитка» (середина фразы), «ГКЛ» и «iPhone» не трогаем.
    static func lowerFirst(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first, first.isUppercase else { return t }
        let second = t.dropFirst().first
        if let second, second.isUppercase { return t }
        return first.lowercased() + t.dropFirst()
    }

    /// «купить клей» → «Купить клей».
    static func upperFirst(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first else { return t }
        return first.uppercased() + t.dropFirst()
    }
}

// MARK: - В какой объект писать из Siri

/// Выбор без вопросов, где он ясен, и никогда — в архив: запись там на экранах не видна.
enum SiriTarget: Equatable {
    struct Choice: Equatable { var id: UUID; var name: String; var archived = false }

    case object(UUID)
    /// Живых объектов нет — «Без объекта».
    case loose
    /// Живых несколько, ни один не открыт — спросить.
    case ask
    /// Названный — в архиве.
    case archived(String)

    /// - Parameter open: открытый объект; nil — работают «Без объекта».
    static func pick(_ named: UUID?, open: UUID?, from choices: [Choice]) -> SiriTarget {
        if let named, let one = choices.first(where: { $0.id == named }) { return one.archived ? .archived(one.name) : .object(one.id) }
        if let open { return .object(open) }
        let live = choices.filter { !$0.archived }
        return live.count == 1 ? .object(live[0].id) : live.isEmpty ? .loose : .ask
    }
}

#if canImport(UIKit)
// MARK: - Центр ссылок: Siri, виджеты и onOpenURL кладут ссылку, RootView открывает экран

@MainActor final class DeepLinkCenter: ObservableObject {
    static let shared = DeepLinkCenter()

    /// Ссылка, которую ещё не открыли. Приложение могло только запускаться — RootView заберёт её, когда появится.
    @Published var pending: DeepLink?

    /// Из `onOpenURL`: наша ссылка — запомнить и вернуть true; чужая (и smetapro://process/…) — false.
    @discardableResult func handle(url: URL) -> Bool {
        guard let link = DeepLink(url: url) else { return false }
        pending = link
        return true
    }

    /// Открыть экран из кода (Siri, подсказки): то же, что ссылка.
    func open(_ link: DeepLink) { pending = link }

    /// Перейти: AppNavigator сам закроет лишние окна, выберет вкладку и откроет место.
    func perform(_ link: DeepLink, store: AppStore) {
        store.track("deeplink_" + link.name)
        ExampleHouse.shared.leave()
        let nav = AppNavigator.shared
        switch link {
        case .voice:
            // Приложение могло только что запуститься: Ника слушает, когда заставка ушла, а не под ней; окну и микрофону нужен
            // ещё миг.
            Task { @MainActor in
                await AppLaunch.shown()
                try? await Task.sleep(for: .milliseconds(350))
                AssistantBus.shared.listen()
            }
        case .scan(.room): nav.go(.scanRoom)
        case .scan(.house): nav.go(.houseOutside)
        case .scan(.ar): nav.go(.ruler)
        case .estimate: nav.go(.estimate)
        case .design: nav.go(.variants)
        case .home: nav.go(.tab(.home))
        case .project(let id):
            // Назвали объект (карточка бюджета, Siri) — он уже выбран: сразу «Объекты». Без номера — сам список.
            guard let id, store.projectWorkspaces.contains(where: { $0.id == id }) else { nav.go(.objects); return }
            // Объект из архива не открываем: правки в нём не видно ни на одном экране. Вернуть его можно в «Архиве».
            if MaketObjectArchive.shared.contains(id) { nav.go(.archive); return }
            if id != store.activeProjectID { store.selectProject(id) }
            nav.go(.tab(.objects))
        case .spending(let id):
            if let id, MaketObjectArchive.shared.contains(id) { nav.go(.archive); return }
            if let id, id != store.activeProjectID, store.projectWorkspaces.contains(where: { $0.id == id }) { store.selectProject(id) }
            nav.go(.spending)
        case .demo: nav.watchDemo(.demoStudio, mode: nil)
        case .shopping: nav.go(.shopping)
        // Прежние id витрины, а если это имя места («schedule», «payments») — само место, а не весь каталог.
        case .feature(let id): nav.go(AppPlace.old[id] ?? AppGuide.destination(id) ?? .feature(id))
        case .receipt: nav.go(.scanReceipt)
        case .remark: nav.go(.newRemark())
        case .together(let id): nav.joinWalk(id)
        case .result(let address): TaskCenter.shared.show(address)
        }
    }
}

/// Для RootView: забирает ссылку (при запуске из Siri или виджета — сразу, как экран появился) и открывает экран.
struct DeepLinkRouter: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = DeepLinkCenter.shared

    func body(content: Content) -> some View {
        content.onChange(of: center.pending, initial: true) { _, link in
            guard let link else { return }
            center.pending = nil
            center.perform(link, store: store)
        }
    }
}

extension View {
    /// Ссылки smetapro://…, Siri и виджеты: `.deepLinkRouting()` в цепочке RootView.
    func deepLinkRouting() -> some View { modifier(DeepLinkRouter()) }
}
#endif

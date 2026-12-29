import SwiftUI
import UIKit

/// Поддержка: обращения к менеджеру. Человек пишет здесь → менеджер получает в Telegram с номером аккаунта, балансом
/// и последними списаниями → его ответ приходит сюда. Сервер: /v1/support/tickets.
struct SupportTicket: Decodable, Identifiable, Equatable {
    struct Message: Decodable, Equatable, Identifiable {
        var from: String
        var text: String
        var at: String
        var photo: Bool?
        var credits: Int?
        var id: String { at + from + String(text.prefix(12)) }
        var isManager: Bool { from == "manager" }
        var date: Date? { SupportTicket.parse(at) }
    }
    var id: String
    var number: Int
    var topic: String
    var topicTitle: String
    var feature: String?
    var status: String
    var createdAt: String
    var updatedAt: String
    var messages: [Message]

    var statusTitle: String {
        switch status {
        case "answered": "Есть ответ"
        case "closed": "Закрыто"
        default: "Ждёт ответа"
        }
    }
    var statusColor: Color { status == "answered" ? Theme.success : status == "closed" ? Theme.muted : Theme.warning }
    var lastManagerAt: String? { messages.last(where: \.isManager)?.at }

    static func parse(_ value: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

@MainActor final class SupportCenter: ObservableObject {
    static let shared = SupportCenter()

    /// Темы — те же ключи, что на сервере.
    static let topics: [(key: String, title: String, icon: String)] = [
        ("broken", "Не работает функция", "exclamationmark.triangle.fill"),
        ("paid", "Оплатил, но не получил результат", "creditcard.trianglebadge.exclamationmark"),
        ("howto", "Не разобрался, как пользоваться", "questionmark.circle.fill"),
        ("payment", "Оплата и возврат", "rublesign.circle.fill"),
        ("idea", "Предложение", "lightbulb.fill"),
        ("other", "Другое", "ellipsis.bubble.fill"),
    ]
    /// О чём обращение — теми же словами, что на плитках.
    static let features = ["Скан комнаты", "План по фото", "Дом снаружи", "Дизайн комнаты", "Рендер", "3D‑студия", "Прогулка", "Чертежи", "Смета", "Калькуляторы",
                           "Закупка", "Работы", "Ника", "Кредиты", "Другое"]

    @Published private(set) var tickets: [SupportTicket] = []
    @Published private(set) var loading = false
    @Published var error: String?
    /// Позвать оператора из кода (голосом «позови оператора», из ответа помощника): «Помощник поддержки» открывает
    /// обращение с перепиской и сбрасывает флаг. Ставьте через `callOperator(note:)` — он же откроет чат поддержки.
    @Published var openOperator = false
    /// Когда человек последний раз открывал каждое обращение — чтобы показать «новый ответ».
    private var seenRaw: String {
        get { UserDefaults.standard.string(forKey: "supportSeen") ?? "{}" }
        set { UserDefaults.standard.set(newValue, forKey: "supportSeen") }
    }

    var unread: Int { tickets.filter(isUnread).count }
    func isUnread(_ t: SupportTicket) -> Bool {
        guard let at = t.lastManagerAt else { return false }
        return (seen[t.id] ?? "") < at
    }
    /// Читал ли человек ответ оператора от этого времени.
    func hasSeen(_ id: String, _ at: String) -> Bool { (seen[id] ?? "") >= at }
    func markSeen(_ t: SupportTicket) {
        var map = seen; map[t.id] = t.messages.last?.at ?? t.updatedAt
        seenRaw = (try? String(data: JSONEncoder().encode(map), encoding: .utf8)) ?? "{}"
        TaskCenter.shared.dismiss(Self.replyID(t))
        NewsCenter.read(ResultAddress(.ticket, id: t.id))
        objectWillChange.send()
    }

    private static func replyID(_ t: SupportTicket) -> String { "support-" + t.id }

    /// Оператор ответил — на плашке: «Открыть» ведёт в само обращение. О каждом ответе — один раз: плашку закрыли, а число
    /// непрочитанных остаётся в «Профиле».
    private func tellReplies() {
        let key = "supportTold"
        var told = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        for ticket in tickets where isUnread(ticket) && told[ticket.id] != ticket.lastManagerAt {
            told[ticket.id] = ticket.lastManagerAt
            let words = ticket.messages.last(where: \.isManager)?.text ?? ""
            TaskCenter.shared.ready(Self.replyID(ticket), kind: "support", title: "Оператор ответил".tr, symbol: "bubble.left.and.bubble.right.fill",
                                    stage: String(words.prefix(120)), place: nil, address: ResultAddress(.ticket, id: ticket.id))
        }
        UserDefaults.standard.set(told, forKey: key)
    }
    private var seen: [String: String] { (try? JSONDecoder().decode([String: String].self, from: Data(seenRaw.utf8))) ?? [:] }

    func refresh() async {
        guard let base = AIServerConfig.marketURL else { return }
        loading = true; defer { loading = false }
        guard let (data, response) = try? await URLSession.shared.data(for: request(base, "v1/support/tickets")),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        struct List: Decodable { var tickets: [SupportTicket] }
        guard let list = try? JSONDecoder().decode(List.self, from: data), list.tickets != tickets else { return }  // без лишней перерисовки RootView
        tickets = list.tickets
        tellReplies()
    }

    /// Вошли в аккаунт или вышли: переписка с оператором — у того, кто её вёл.
    func changedPerson() {
        tickets = []
        Task { await refresh() }
    }

    /// Новое обращение. Возвращает созданное или nil (текст ошибки — в `error`). `screen` — экран для менеджера
    /// (по умолчанию тот, что открыт сейчас).
    func create(topic: String, feature: String?, text: String, contact: String, photo: UIImage?, screen: String? = nil) async -> SupportTicket? {
        let place = String((screen ?? HelperCenter.shared.workScreen).prefix(80))
        var body: [String: Any] = ["topic": topic, "text": text, "contact": contact, "screen": place,
                                   "appVersion": Brand.appVersion, "device": UIDevice.current.model, "language": AppLanguage.code]
        if let feature { body["feature"] = feature }
        if let jpeg = photo.flatMap(Self.jpeg) { body["photo"] = jpeg.base64EncodedString() }
        // Операция прикладывается сама: последнее списание за двое суток и версия — оператору не нужно переспрашивать.
        let attachment = await operationNote()
        body["operation"] = attachment
        // Письмо о Нике — с её последними переходами (без слов человека): видно, что меняло экран.
        body["text"] = String((text + "\n\n" + attachment + NikaDiary.shared.letter(about: text, feature: feature)).prefix(2000))
        var ticket = await post("v1/support/tickets", body)
        if ticket == nil { ticket = await landed(text) }
        if let ticket { error = nil; upsert(ticket); markSeen(ticket) }
        return ticket
    }

    /// Ответ сервера потерялся, а письмо дошло (связь пропала на полпути): вторым обращением его не шлём.
    private func landed(_ text: String, in id: String? = nil) async -> SupportTicket? {
        await refresh()
        let start = Self.letters(text)
        return tickets.first { ticket in
            guard id == nil || ticket.id == id, let last = ticket.messages.last(where: { !$0.isManager }) else { return false }
            guard let date = last.date, abs(date.timeIntervalSinceNow) < 180 else { return false }
            return Self.letters(last.text).hasPrefix(start)
        }
    }

    private static func letters(_ text: String) -> String { String(text.filter { $0.isLetter || $0.isNumber }.prefix(80)) }

    /// «Приложено: операция 13:01 · −4 кредита («Примерка»), версия 3.2 (180)» — без фото и цен.
    func operationNote() async -> String {
        let billing = BillingCenter.shared
        if billing.history.isEmpty, billing.me?.enabled == true { await billing.loadHistory() }
        if let op = billing.history.first(where: { $0.isSpend }), Date().timeIntervalSince(op.date) < 2 * 86_400 {
            return String(format: "Приложено: операция %@ · −%@ («%@»), версия %@".tr,
                          op.date.formatted(date: .abbreviated, time: .shortened), CreditsText.count(op.credits), op.title, Brand.appVersion)
        }
        return String(format: "Приложено: версия %@".tr, Brand.appVersion)
    }

    func reply(_ ticket: SupportTicket, text: String, photo: UIImage?) async -> Bool {
        var body: [String: Any] = ["text": text]
        if let jpeg = photo.flatMap(Self.jpeg) { body["photo"] = jpeg.base64EncodedString() }
        var updated = await post("v1/support/tickets/\(ticket.id)/messages", body)
        if updated == nil { updated = await landed(text, in: ticket.id) }
        guard let updated else { return false }
        error = nil
        upsert(updated); markSeen(updated)
        return true
    }

    private func upsert(_ t: SupportTicket) {
        if let i = tickets.firstIndex(where: { $0.id == t.id }) { tickets[i] = t } else { tickets.insert(t, at: 0) }
    }

    private func post(_ path: String, _ body: [String: Any]) async -> SupportTicket? {
        guard let base = AIServerConfig.marketURL else { error = "Нет связи с сервером.".tr; return nil }
        var req = request(base, path)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if (response as? HTTPURLResponse)?.statusCode == 200, let t = try? JSONDecoder().decode(SupportTicket.self, from: data) { error = nil; return t }
            error = AIErrorText.server(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, fallback: "Не получилось отправить. Попробуйте ещё раз.")
        } catch {
            self.error = "Нет интернета — сообщение не отправлено.".tr
        }
        return nil
    }

    private func request(_ base: URL, _ path: String) -> URLRequest {
        AIServerConfig.request(base, path, timeout: 30)
    }

    /// Снимок экрана для менеджера: до 1600 px по длинной стороне, JPEG до ~1,4 МБ.
    nonisolated static func jpeg(_ image: UIImage) -> Data? {
        let side = max(image.size.width, image.size.height)
        let scale = min(1, 1600 / max(side, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        for quality in [0.75, 0.6, 0.45, 0.3] {
            if let data = resized.jpegData(compressionQuality: quality), data.count < 1_400_000 { return data }
        }
        return nil
    }
}

/// Недописанное «Написать нам»: закрыли окно — текст ждёт; отправили — стёрся.
struct SupportDraft: Codable {
    var topic: String
    var feature: String?
    var text: String

    static let key = "support.draft"
    /// Как связаться — одно на все обращения: второй раз не набирать.
    static let contactKey = "support.contact"

    static func read() -> SupportDraft? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(SupportDraft.self, from: $0) }
    }

    static func keep(_ draft: SupportDraft?) {
        guard let draft, let data = try? JSONEncoder().encode(draft) else { UserDefaults.standard.removeObject(forKey: key); return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// Снимок к недописанному: `letter` — номер обращения, в которое отвечают, или «new».
    static func photo(_ letter: String = "new") -> UIImage? {
        file(letter).flatMap { try? Data(contentsOf: $0) }.flatMap { UIImage(data: $0) }
    }

    @MainActor static func keep(photo: UIImage?, _ letter: String = "new") {
        guard let file = file(letter) else { return }
        guard let data = photo.flatMap(SupportCenter.jpeg) else { try? FileManager.default.removeItem(at: file); return }
        try? data.write(to: file, options: StoreFiles.writing)
    }

    private static func file(_ letter: String) -> URL? { StoreFiles.base?.appendingPathComponent("SupportDraft-\(letter).jpg") }

    /// Недописанный ответ в уже начатом обращении.
    static func reply(_ ticket: String) -> String { UserDefaults.standard.string(forKey: "support.reply." + ticket) ?? "" }
    static func keep(reply: String, _ ticket: String) { UserDefaults.standard.set(reply.isEmpty ? nil : reply, forKey: "support.reply." + ticket) }
}

// MARK: - Оператор из «Помощника поддержки»

/// Черновик обращения к оператору из переписки с помощником: тема и функция по смыслу, последний вопрос, короткая
/// переписка и снимок экрана, если человек присылал его помощнику. Показывает SupportComposeView (можно поправить).
struct SupportOperatorDraft: Identifiable {
    let id = UUID()
    var topic: String
    var feature: String?
    var text: String
    var photo: UIImage?
    /// Экран для менеджера: «Помощник поддержки · <экран, где был вопрос>».
    var screen: String
}

extension SupportCenter {
    /// Позвать оператора откуда угодно (голосовая команда «позови оператора», кнопка в ответе помощника):
    /// открывает «Помощника поддержки» (если он ещё не на экране) и сразу — обращение с перепиской.
    /// `note` — что человек сказал о проблеме: станет вопросом в обращении.
    func callOperator(note: String? = nil) {
        let helper = HelperCenter.shared
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            helper.messages.append(HelperMessage(role: .user, text: note))
        }
        openOperator = true
        if !helper.chatOnScreen { helper.isOpen = true }
    }

    /// Черновик обращения из текущей переписки помощника поддержки.
    func operatorDraft() -> SupportOperatorDraft {
        let helper = HelperCenter.shared
        let failure = helper.freshFailure.map { f in
            (f.action.map { "«\($0.tr)»: " } ?? "") + f.text
        }
        return Self.operatorDraft(messages: helper.messages, screen: helper.workScreen, failure: failure)
    }

    /// Сразу отправить обращение по черновику (без формы) — например, голосом «позови оператора, скажи что …».
    /// Версия приложения, устройство и язык уходят так же, как у обычного обращения (`create`).
    func createFromAssistant(_ draft: SupportOperatorDraft, contact: String = "") async -> SupportTicket? {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 3 else { error = "Опишите, что случилось.".tr; return nil }
        return await create(topic: draft.topic, feature: draft.feature, text: text, contact: contact, photo: draft.photo, screen: draft.screen)
    }

    /// Черновик: «последний вопрос + сбой + переписка (до 1500 знаков)»; весь текст — до 1950 знаков (сервер берёт 2000).
    static func operatorDraft(messages: [HelperMessage], screen: String, failure: String?) -> SupportOperatorDraft {
        let asked = messages.filter { $0.role == .user }.map(\.text).filter { !$0.isEmpty }
        let question = asked.last { !isOperatorRequest($0) } ?? ""
        let topic = operatorTopic(asked, failed: failure != nil)
        let feature = operatorFeature(asked, screen: screen, topic: topic)
        var text = squash(question, limit: 400)
        if let failure, !failure.isEmpty {
            text += (text.isEmpty ? "" : "\n\n") + "Ошибка в приложении:".tr + " " + squash(failure, limit: 220)
        }
        let header = "Переписка с помощником:".tr
        let room = min(1500, 1950 - text.count - header.count - 4)
        let log = transcript(messages, limit: room)
        if !log.isEmpty { text += (text.isEmpty ? "" : "\n\n") + header + "\n" + log }
        let photo = messages.last { $0.role == .user && $0.image != nil }?.image
        let place = String(("Помощник поддержки".tr + " · " + screen).prefix(80))
        return SupportOperatorDraft(topic: topic, feature: feature, text: text, photo: photo, screen: place)
    }

    /// Короткая переписка с конца: «Я: …» / «Помощник: …», каждая реплика до 300 знаков, всё — до `limit`.
    static func transcript(_ messages: [HelperMessage], limit: Int) -> String {
        guard limit > 40 else { return "" }
        let me = "Я".tr, bot = "Помощник".tr
        var lines: [String] = []
        var total = 0
        for message in messages.reversed() {
            let clean = HelperCenter.visible(message.text)
                .split(separator: "\n").filter { !$0.hasPrefix("✓") }.joined(separator: " ")
            var body = squash(clean, limit: 300)
            if body.isEmpty, message.image != nil { body = "[" + "Фото прикреплено".tr + "]" }
            guard !body.isEmpty else { continue }
            let line = (message.role == .user ? me : bot) + ": " + body
            if total + line.count + 1 > limit { break }
            lines.append(line)
            total += line.count + 1
        }
        return lines.reversed().joined(separator: "\n")
    }

    /// Просьба позвать человека: «позови оператора», «хочу живого человека», «соедините с менеджером».
    nonisolated static func isOperatorRequest(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        // Явная просьба: «позови оператора», «соедините с человеком», «хочу живого человека».
        let explicit = ["живого человека", "живой человек", "живым человеком", "real person", "live agent", "persona real", "真人", "转人工"]
        if explicit.contains(where: { t.contains($0) }) { return true }
        let who = ["оператор", "менеджер", "человек", "сотрудник", "operator", "human", "agent", "operador", "人工", "客服"]
        let call = ["позов", "позвать", "зови", "соедин", "свяж", "нужен", "нужна", "хочу", "дайте", "переключ", "подключ",
                    "call", "connect", "talk to", "speak to", "want", "need", "llama", "hablar", "quiero", "呼叫", "联系", "找", "要"]
        guard who.contains(where: { t.contains($0) }) else { return false }
        if call.contains(where: { t.contains($0) }) { return true }
        // Короткая реплика из одного-трёх слов: «оператор», «менеджера пожалуйста».
        return t.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "!" || $0 == "." }).count <= 3
    }

    /// Тема по смыслу переписки: «оплатил, но не получил» → paid, оплата → payment, сбой → broken, иначе howto.
    nonisolated static func operatorTopic(_ texts: [String], failed: Bool) -> String {
        let t = texts.joined(separator: " ").lowercased()
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        let money = has(["оплат", "заплат", "кредит", "списа", "деньг", "возврат", "подписк", "тариф", "баланс", "покупк", "пополн",
                         "refund", "pay", "charge", "credit", "subscription", "billing", "purchase", "reembolso", "pago", "cobro",
                         "退款", "付款", "扣费", "订阅", "积分", "余额"])
        let noResult = has(["не получил", "нет результата", "результата нет", "без результата", "не пришл", "не пришёл", "не пришел", "пропал", "не выдал",
                            "didn't get", "did not get", "no result", "not received", "never got", "no recibí", "sin resultado",
                            "没有收到", "没有结果"])
        if money && noResult { return "paid" }
        if money { return "payment" }
        let broken = has(["не работает", "не работа", "ошибк", "слома", "вылета", "вылет", "завис", "не грузит", "не загруж", "не открыва",
                          "не сохраня", "не получается", "не получилось", "баг", "глюк", "краш", "пусто", "чёрный экран", "черный экран",
                          "error", "crash", "broken", "bug", "doesn't work", "not working", "freez", "stuck",
                          "no funciona", "falla", "错误", "崩溃", "不能用", "打不开"])
        if broken || failed { return "broken" }
        return "howto"
    }

    /// Функция из списка поддержки: по словам человека, для оплаты — «Кредиты», иначе по экрану, где был вопрос.
    static func operatorFeature(_ texts: [String], screen: String, topic: String) -> String? {
        if let named = featureNamed(in: texts.joined(separator: " ")) { return named }
        if topic == "payment" || topic == "paid" { return "Кредиты" }
        return featureNamed(in: screen)
    }

    /// Функция из `features`, о которой говорит текст (nil — непонятно). Порядок — от точного к общему.
    private static func featureNamed(in text: String) -> String? {
        let t = text.lowercased()
        let rules: [(words: [String], feature: String)] = [
            (["дом снаружи", "макет дома", "обмер дома", "3d‑обмер", "3d-обмер", "дом по фото", "house scan", "house exterior"], "Дом снаружи"),
            (["план по фото", "фото плана", "floor plan"], "План по фото"),
            (["визуализ", "рендер", "render"], "Рендер"),
            (["прогулк", "3d‑тур", "3d-тур", "360", "walkthrough"], "Прогулка"),
            (["студи", "studio"], "3D‑студия"),
            (["чертеж", "чертёж", "drawing"], "Чертежи"),
            (["дизайн", "design"], "Дизайн комнаты"),
            (["скан", "лидар", "lidar", "scan"], "Скан комнаты"),
            (["закупк", "снять чек", "receipt", "shopping"], "Закупка"),
            (["калькулятор", "calculator"], "Калькуляторы"),
            (["смет", "цены", "estimate", "quote"], "Смета"),
            (["приёмк", "приемк", "замечан", "график работ", "бригад", "acceptance"], "Работы"),
            (["помощник", "голосов", "nika", "assistant"], "Ника"),
        ]
        if let rule = rules.first(where: { $0.words.contains(where: t.contains) }) { return rule.feature }
        // «Ника» — отдельным словом: иначе она находится в «технике» и «никогда».
        return Set(t.split { !$0.isLetter }.map(String.init)).isDisjoint(with: ["ника", "нику", "нике", "ники", "никой"]) ? nil : "Ника"
    }

    /// Одна строка без лишних пробелов, не длиннее `limit` (с «…»).
    nonisolated static func squash(_ text: String, limit: Int) -> String {
        let one = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard one.count > limit else { return one }
        return String(one.prefix(max(0, limit - 1))) + "…"
    }
}

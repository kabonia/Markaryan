import Foundation

// MARK: - «Что нового»: из чего складываются уведомления о чужих делах
//
// Две дороги. Ответ оператора и цены мастеров — с сервера: один короткий запрос «что нового после метки» (`NewsFeed`); прежний
// сервер его не знает — тогда новое находится сравнением с тем, что уже видели. Сданные работы, исправленные замечания и
// сообщения мастеров — из самих объектов (`WorksNews`): они приходят и по ссылке мастеру, и от второго участника, поэтому
// узнают их оба телефона, а принятое на одном на другом уже не новость. О каждом событии — один раз. Только Foundation
// (Tests/News); сеть, показ и диск — NewsCenter.

/// Новость, готовая к показу. Тексты уже переведены.
struct NewsNote: Equatable {
    /// Номер уведомления: то же событие ещё раз заменит прежнее, а не придёт вторым.
    var id: String
    /// nil — ответ оператора и предложение заказчику: их ждут, переключателя у них нет.
    var kind: NotifyKind?
    var title: String
    var body: String
    var link: ResultAddress
}

// MARK: Ответ сервера

struct NewsItem: Decodable, Equatable {
    var kind: String
    var id: String
    var title = ""
    /// Время сервера, как прислал: метки сравниваются строкой.
    var at: String
    var number: Int?
    var text: String?
    var bid: String?
    var name: String?
    var total: Double?
    var changed: Bool?
    var status: String?
    /// Предложение заказчику: на чём он задержался (`ProposalState.place`).
    var place: String?

    init(kind: String, id: String, title: String = "", at: String, number: Int? = nil, text: String? = nil, bid: String? = nil, name: String? = nil,
         total: Double? = nil, changed: Bool? = nil, status: String? = nil, place: String? = nil) {
        self.kind = kind; self.id = id; self.title = title; self.at = at; self.number = number; self.text = text
        self.bid = bid; self.name = name; self.total = total; self.changed = changed; self.status = status; self.place = place
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        id = try c.decode(String.self, forKey: .id)
        at = try c.decode(String.self, forKey: .at)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        number = (try? c.decodeIfPresent(Int.self, forKey: .number)) ?? nil
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? nil
        bid = (try? c.decodeIfPresent(String.self, forKey: .bid)) ?? nil
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        total = (try? c.decodeIfPresent(Double.self, forKey: .total)) ?? nil
        changed = (try? c.decodeIfPresent(Bool.self, forKey: .changed)) ?? nil
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil
        place = (try? c.decodeIfPresent(String.self, forKey: .place)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case kind, id, title, at, number, text, bid, name, total, changed, status, place }

    /// Событие: повтор того же ответа — то же событие, новая цена того же мастера — другое.
    var key: String { [kind, id, bid ?? "", at].joined(separator: "|") }

    /// Готовое на сервере: его объявляет свой раздел, когда заберёт результат.
    var isResult: Bool { ["estimate", "house", "file"].contains(kind) }
}

enum NewsFeed {
    enum Answer: Equatable {
        case page(mark: String, items: [NewsItem])
        /// Прежний сервер: этого адреса ещё нет.
        case old
        /// Нет связи или сервер занят: спросим в другой раз, метка прежняя.
        case trouble
    }

    static func answer(_ data: Data, status: Int) -> Answer {
        if status == 404 { return .old }
        guard (200...299).contains(status), let page = try? JSONDecoder().decode(Page.self, from: data), !page.mark.isEmpty else { return .trouble }
        return .page(mark: page.mark, items: page.items.compactMap(\.value))
    }

    private struct Page: Decodable {
        var mark: String
        var items: [Kept]
    }

    /// Новость, которую эта версия не понимает, не теряет остальные.
    private struct Kept: Decodable {
        let value: NewsItem?
        init(from decoder: Decoder) throws { value = try? NewsItem(from: decoder) }
    }

    /// Больше стольких цен одного запроса — одним уведомлением.
    static let priceLimit = 2

    /// Что показать. `isSeen` — человек это уже читал в приложении, `isSilent` — объект в архиве, `isHere` — запись о предложении на
    /// этом iPhone: без неё копию не подписать.
    static func notes(_ items: [NewsItem], told: [String: Date], isSeen: (NewsItem) -> Bool, isSilent: (NewsItem) -> Bool,
                      isHere: (NewsItem) -> Bool = { _ in true }) -> [NewsNote] {
        var keys = Set<String>()
        let fresh = items.filter { told[$0.key] == nil && keys.insert($0.key).inserted && !isSeen($0) && !isSilent($0) }
        var out: [NewsNote] = []
        // Оператор написал два раза подряд — одно уведомление, с последним ответом.
        let support = Dictionary(grouping: fresh.filter { $0.kind == "support" }, by: \.id)
        for id in support.keys.sorted() { if let last = support[id]?.max(by: { $0.at < $1.at }) { out.append(answer(last)) } }

        let prices = Dictionary(grouping: fresh.filter { $0.kind == "price" }, by: \.id)
        for id in prices.keys.sorted() {
            let list = (prices[id] ?? []).sorted { $0.at < $1.at }
            // Мастер поправил цену — считаем последнюю.
            let latest = Dictionary(list.map { ($0.bid ?? $0.name ?? $0.at, $0) }, uniquingKeysWith: { $1 }).values.sorted { $0.at < $1.at }
            if latest.count > priceLimit {
                out.append(NewsNote(id: "news-price-" + id, kind: .crew, title: String(format: "Мастера назвали цены: %lld".tr, latest.count),
                                    body: latest[0].title, link: ResultAddress(.priceRequest, id: id)))
            } else { out += latest.map(price) }
        }

        // Открыл и тут же подписал — говорим только о подписи.
        let offers = Dictionary(grouping: fresh.filter { $0.kind == "proposal" }, by: \.id)
        for id in offers.keys.sorted() {
            let list = offers[id] ?? []
            if let item = list.first(where: { $0.status == "signed" }) ?? list.last { out.append(proposal(item, here: isHere(item))) }
        }
        return out
    }

    /// «Анна: предложение открыто» и на чём задержалась; «Анна: предложение подписано — 412 000 ₽».
    private static func proposal(_ item: NewsItem, here: Bool) -> NewsNote {
        let name = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines), who = name.isEmpty ? "Заказчик".tr : name
        let number = item.text ?? ""
        let title: String, more: String
        if item.status == "signed" {
            title = String(format: "%@: предложение подписано — %@".tr, who, CalculationEngine.money(item.total ?? 0))
            more = (here ? "Подпишите и вы — заказчик получит копию." : "Копию со своей подписью отправьте с iPhone, где делали предложение.").tr
        } else {
            title = String(format: "%@: предложение открыто".tr, who)
            more = ProposalPlace.title(item.place).map(\.tr) ?? item.title
        }
        return NewsNote(id: "news-proposal-" + item.id, kind: nil, title: title, body: [number, more].filter { !$0.isEmpty }.joined(separator: " · "),
                        link: ResultAddress(.screen, id: "proposals"))
    }

    private static func answer(_ item: NewsItem) -> NewsNote {
        let words = (item.text ?? "").crewShort(160)
        return NewsNote(id: "news-support-" + item.id, kind: nil, title: "Оператор ответил".tr, body: words.isEmpty ? item.title : words, link: ResultAddress(.ticket, id: item.id))
    }

    /// «Иван назвал цену — 180 000 ₽».
    private static func price(_ item: NewsItem) -> NewsNote {
        let name = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines), who = name.isEmpty ? "Мастер".tr : name
        let title: String
        if let total = item.total, total > 0 {
            title = String(format: (item.changed == true ? "%@ изменил цену — %@" : "%@ назвал цену — %@").tr, who, CalculationEngine.money(total))
        } else {
            title = String(format: "%@ прислал предложение".tr, who)
        }
        return NewsNote(id: "news-price-\(item.id)-\(item.bid ?? item.at)", kind: .crew, title: title, body: item.title, link: ResultAddress(.priceRequest, id: item.id))
    }
}

/// Части страницы предложения: на чём заказчик задержался дольше всего. Русские ключи.
enum ProposalPlace {
    static func title(_ place: String?) -> String? {
        switch place {
        case "model": return "дольше всего — на комнате в 3D"
        case "price": return "дольше всего — на цене"
        case "terms": return "дольше всего — на сроках и платежах"
        case "sign": return "дошёл до подписи"
        default: return nil
        }
    }
}

// MARK: Мастера: из самих объектов

/// Сдали работу, исправили замечание, написали — то, что сейчас ждёт хозяина.
struct WorksNews: Equatable {
    /// Событие вместе с его временем: сдал ещё раз — новое событие.
    var key: String
    var note: NewsNote

    /// `name` — название объекта; nil — объект один.
    static func current(_ workspace: ProjectWorkspace, name: String?, known: Set<String> = []) -> [WorksNews] {
        guard let works = workspace.works else { return [] }
        let object = workspace.id
        func line(_ parts: String?...) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
        var out: [WorksNews] = []
        for item in works.handovers where item.waits {
            let title: String, link: ResultAddress
            if item.isTask {
                guard let task = workspace.tasks.first(where: { $0.id == item.id }), task.status != .done else { continue }
                (title, link) = (task.title, ResultAddress(.task, id: item.id.uuidString))
            } else {
                guard let work = works.schedule.first(where: { $0.id == item.id }) else { continue }
                (title, link) = (work.titleWithPlace, ResultAddress(.work, id: item.id.uuidString, object: object))
            }
            let who = item.worker.isEmpty ? "Мастер".tr : item.worker
            out.append(WorksNews(key: "done|\(item.id)|\(stamp(item.at))",
                                 note: NewsNote(id: "news-done-\(item.id)", kind: .acceptance, title: String(format: "%@: готово, принимайте".tr, who),
                                                body: line(title, item.note.crewShort(100), name), link: link)))
        }
        for remark in works.remarks where remark.awaitsCheck {
            out.append(WorksNews(key: "fixed|\(remark.id)|\(remark.fixedAt.map(stamp) ?? 0)",
                                 note: NewsNote(id: "news-fixed-\(remark.id)", kind: .acceptance, title: String(format: "Замечание %lld исправлено".tr, remark.number),
                                                body: line(remark.title, remark.assignee, name), link: ResultAddress(.remark, id: remark.id.uuidString, object: object))))
        }
        for report in works.reports where report.crew != nil && report.awaitsAccept {
            let words = report.lines.filter { !$0.isLostPhotos }.map { line($0.title, $0.note) }
            let needs = report.needs.split(separator: "\n").map(String.init)
            guard words.count + needs.count > 0 else { continue }
            // Отчёт за день растёт: рассказываем только то, что дописали с прошлого раза.
            let prefix = "say|\(report.id)|"
            let before = known.filter { $0.hasPrefix(prefix) }.map { $0.dropFirst(prefix.count).split(separator: "|").compactMap { Int($0) } }.first { $0.count == 2 }
            let old = (words: min(before?[0] ?? 0, words.count), needs: min(before?[1] ?? 0, needs.count))
            let said = needs.dropFirst(old.needs).map { String(format: "нужно: %@".tr, $0) } + words.dropFirst(old.words)
            let who = report.author.isEmpty ? "Мастер".tr : report.author
            out.append(WorksNews(key: prefix + "\(words.count)|\(needs.count)",
                                 note: NewsNote(id: "news-say-\(report.id)", kind: .crew, title: line(who, name), body: said.joined(separator: ". ").crewShort(160),
                                                link: ResultAddress(.report, id: report.id.uuidString, object: object))))
        }
        return out
    }

    private static func stamp(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

    /// Больше стольких новостей сразу — телефон не дребезжит десять раз подряд.
    static let limit = 4
    static let moreID = "news-more"

    /// Несколько новостей — каждая своим уведомлением; много — первые и одно на остальные, оно ведёт в «Работы».
    static func digest(_ notes: [NewsNote], limit: Int = limit) -> [NewsNote] {
        guard notes.count > limit else { return notes }
        let rest = Array(notes.dropFirst(limit - 1))
        // Остались одни сообщения — это «Сообщения мастеров»; есть сданная работа — «Приёмка».
        let kind: NotifyKind = rest.contains { $0.kind == .acceptance } ? .acceptance : .crew
        let more = NewsNote(id: moreID, kind: kind, title: String(format: "Ещё новости от мастеров: %lld".tr, rest.count),
                            body: rest.map(\.title).joined(separator: ". ").crewShort(160), link: ResultAddress(.screen, id: "works"))
        return Array(notes.prefix(limit - 1)) + [more]
    }
}

extension DailyReport.Line {
    /// «Фото не сохранились: 2» — пишет приложение, а не мастер.
    var isLostPhotos: Bool { title.hasPrefix("Фото не сохранились: %lld".tr.components(separatedBy: "%lld")[0]) }
}

// MARK: Память: о чём уже сказали

struct NewsLedger: Codable, Equatable {
    /// До какого события сервер уже рассказал.
    var mark: String?
    /// Когда сервер в последний раз ответил «не знаю такого адреса».
    var oldAt: Date?
    /// С какого времени следим: прежний сервер отдаёт всё сразу, и старое — не новость.
    var since: Date?
    /// Событие сервера → когда о нём узнали.
    var told: [String: Date] = [:]
    /// События мастеров, о которых знаем; nil — ещё ни разу не смотрели.
    var works: Set<String>?
    var photos = PhotoDay()
    var tips = NikaTips()
    /// Когда человек последний раз был в приложении.
    var opened: Date?
    /// Написал оператору, ответа ещё нет: проверяем чаще.
    var asked = false
    /// Объект → на какой час поставлено «Денег может не хватить».
    var short: [String: Date] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mark = (try? c.decodeIfPresent(String.self, forKey: .mark)) ?? nil
        oldAt = (try? c.decodeIfPresent(Date.self, forKey: .oldAt)) ?? nil
        since = (try? c.decodeIfPresent(Date.self, forKey: .since)) ?? nil
        told = (try? c.decodeIfPresent([String: Date].self, forKey: .told)) ?? [:]
        works = (try? c.decodeIfPresent(Set<String>.self, forKey: .works)) ?? nil
        photos = (try? c.decodeIfPresent(PhotoDay.self, forKey: .photos)) ?? PhotoDay()
        tips = (try? c.decodeIfPresent(NikaTips.self, forKey: .tips)) ?? NikaTips()
        opened = (try? c.decodeIfPresent(Date.self, forKey: .opened)) ?? nil
        asked = (try? c.decodeIfPresent(Bool.self, forKey: .asked)) ?? false
        short = (try? c.decodeIfPresent([String: Date].self, forKey: .short)) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case mark, oldAt, since, told, works, photos, tips, opened, asked, short }

    /// Прозвучало — месяц о том же молчим; денег снова хватает (`at` nil) — забыли, в следующий раз скажем сразу.
    mutating func tellsShort(_ object: UUID, at date: Date?, now: Date) -> Bool {
        let key = object.uuidString
        guard let date else { short[key] = nil; return false }
        if let told = short[key], told <= now, now.timeIntervalSince(told) < 30 * 86_400 { return false }
        short[key] = date
        return true
    }

    /// Помним дольше, чем сервер отдаёт новости (30 дней): старое не вернётся новым.
    static let memory: TimeInterval = 45 * 86_400
    /// Прежний сервер переспрашиваем: его могли обновить.
    static let oldPause: TimeInterval = 6 * 3600

    /// Спрашивать ли «что нового» одним запросом; false — недавно узнали, что сервер прежний.
    func asksFeed(now: Date) -> Bool { oldAt.map { now.timeIntervalSince($0) > Self.oldPause || $0 > now } ?? true }

    /// Записать, что сервер ответил; метка назад не идёт.
    mutating func take(_ answer: NewsFeed.Answer, now: Date) {
        switch answer {
        case .page(let mark, _):
            oldAt = nil
            self.mark = max(self.mark ?? mark, mark)
        case .old: oldAt = now
        case .trouble: break
        }
    }

    /// Об этих событиях знаем — сказали или человек видел их сам.
    mutating func learn(_ items: [NewsItem], now: Date) {
        for item in items where told[item.key] == nil { told[item.key] = now }
        told = told.filter { now.timeIntervalSince($0.value) < Self.memory }
    }

    /// Новости мастеров, о которых ещё не говорили, — и запомнить все нынешние. `silently` — человек в приложении: сам увидит.
    /// Первый раз — тоже молча: лежащее в объектах уже не новость.
    mutating func fresh(_ current: [WorksNews], silently: Bool) -> [WorksNews] {
        let known = works
        works = Set(current.map(\.key))
        guard let known, !silently else { return [] }
        return current.filter { !known.contains($0.key) && !$0.note.body.isEmpty }
    }

    /// Номера уведомлений о делах, которых больше нет: приняли, закрыли, прочитали — здесь или на другом телефоне.
    static func over(_ delivered: [String], current: [WorksNews]) -> [String] {
        let alive = Set(current.map(\.note.id))
        if alive.isEmpty, delivered.contains(WorksNews.moreID) { return [WorksNews.moreID] + over(delivered.filter { $0 != WorksNews.moreID }, current: current) }
        return delivered.filter { id in ["news-done-", "news-fixed-", "news-say-"].contains(where: id.hasPrefix) && !alive.contains(id) }
    }
}

// MARK: Когда проверить снова

enum RefreshPlan {
    /// Ждём ответа (мастеру отправили ссылку, оператору написали, считается смета) — чаще; просто пересобрать напоминания — реже.
    static let soon: TimeInterval = 30 * 60
    static let later: TimeInterval = 6 * 3600

    /// Раньше этого часа iPhone будить незачем: ночью новости всё равно беззвучны.
    static let night = (from: 23, to: 7)

    /// Не раньше этого времени попросим iPhone дать обновиться; когда на самом деле — решает он.
    static func next(waiting: Bool, now: Date, calendar: Calendar = .current) -> Date {
        let date = now.addingTimeInterval(waiting ? soon : later)
        let hour = calendar.component(.hour, from: date)
        guard hour >= night.from || hour < night.to else { return date }
        return calendar.nextDate(after: date, matching: DateComponents(hour: night.to, minute: 0, second: 0), matchingPolicy: .nextTime) ?? date
    }
}

// MARK: Ответ на «дождись до конца»

enum WaitAnswer {
    /// Код сервер отправляет сразу, а чем кончилось, узнаёт потом: ошибку он пишет в самом ответе (`httpStatus`).
    static func status(_ data: Data, http: Int) -> Int {
        struct Late: Decodable { var httpStatus: Int? }
        return (try? JSONDecoder().decode(Late.self, from: data))?.httpStatus ?? http
    }
}

// MARK: Запасное уведомление долгой работы

/// Смету и макет дома считает сервер, а телефон может узнать об этом поздно: iOS отложила ответ. На ожидаемое время с запасом
/// ставим «наверное, готово — проверьте»; пришёл настоящий ответ — он встаёт на его место, номер у них один.
enum SpareNotice {
    /// Только то, что досчитается и без приложения.
    static func fits(_ task: String) -> Bool { ["smeta-", "housescan-"].contains(where: task.hasPrefix) }

    /// `remaining` — сколько, по расчёту, ещё ждать.
    static func date(remaining: TimeInterval, now: Date) -> Date { now.addingTimeInterval(max(remaining * 1.25, remaining + 120)) }

    /// Оценка уточняется каждые несколько секунд — переставляем, когда разница заметна.
    static func moves(_ planned: Date?, to next: Date) -> Bool { planned.map { abs($0.timeIntervalSince(next)) > 60 } ?? true }

    /// Русский ключ.
    static func title(_ task: String) -> String {
        task.hasPrefix("housescan-") ? "Макет дома, наверное, уже готов" : "Смета, наверное, уже готова"
    }
}

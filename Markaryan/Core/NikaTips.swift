import Foundation

// MARK: - «Советы Ники»: одно полезное дело, не чаще раза в день
//
// Без сети и ИИ: из графика («Завтра приедет плитка — освободите место»), «Ждут вас» и «Дальше». То, о чём приложение напоминает
// само (срок задачи, платёж, закупка), и то, что пришло только что, совет не повторяет. Об одном и том же — не чаще раза в
// неделю; три дня никто не открывал приложение — советы замолкают. Только Foundation (Tests/Reminders); ставит ReminderCenter.

struct NikaTips: Codable, Equatable {
    static let hour = 11
    static let prefix = "tip-"
    /// На сколько дней вперёд ставим, считая от последнего входа в приложение: не открывают — не докучаем.
    static let ahead = 3
    /// О том же самом — не раньше чем через столько дней.
    static let pause = 7

    /// Объект глазами совета.
    struct Place {
        var id: UUID
        /// nil — объект один, его имя лишнее.
        var name: String?
        var works = ObjectWorks()
        /// «Ждут вас» на этот день — без сети, по тому, что записано.
        var waiting: (Date) -> [WaitingItem] = { _ in [] }
        /// Сколько позиций закупки ещё не куплено.
        var purchaseLeft = 0
        /// Следующий шаг из «Дальше», когда срочного нет.
        var next: Idea?
    }

    struct Idea: Equatable {
        /// Что это за дело: об одном и том же дважды за неделю не говорим.
        var key: String
        var title: String
        var text: String
        var link: ResultAddress
    }

    /// Дело → когда о нём сказали.
    var told: [String: Date] = [:]
    /// Стоящие советы: дело → когда придёт.
    var planned: [String: Date] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        told = (try? c.decodeIfPresent([String: Date].self, forKey: .told)) ?? [:]
        planned = (try? c.decodeIfPresent([String: Date].self, forKey: .planned)) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case told, planned }

    /// Советы на ближайшие дни — по одному на день, в 11:00. Запоминает, о чём они. `opened` — когда человек был в приложении.
    mutating func plan(_ places: [Place], opened: Date, now: Date, calendar: Calendar = .current) -> [Reminder] {
        for (key, date) in planned where date <= now { told[key] = date }
        planned = [:]
        told = told.filter { now.timeIntervalSince($0.value) < Double(Self.pause + 1) * 86_400 }
        var out: [Reminder] = []
        var moment = now
        guard let last = calendar.date(byAdding: .day, value: Self.ahead, to: opened) else { return [] }
        let clock = DateComponents(hour: Self.hour, minute: 0, second: 0)
        while let date = calendar.nextDate(after: moment, matching: clock, matchingPolicy: .nextTime), date <= last {
            moment = date
            guard let idea = best(places, on: date, calendar: calendar) else { continue }
            planned[idea.key] = date
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            // Номер — день: двух советов в один день не бывает.
            let id = Self.prefix + [day.year, day.month, day.day].compactMap { $0.map(String.init) }.joined(separator: "-")
            out.append(Reminder(id: id, kind: .nika, date: date, title: idea.title, body: idea.text, link: idea.link))
        }
        return out
    }

    /// Самое полезное на этот день: завтрашнее по графику, потом то, что ждёт человека, потом следующий шаг.
    private func best(_ places: [Place], on date: Date, calendar: Calendar) -> Idea? {
        func fresh(_ idea: Idea) -> Bool {
            guard planned[idea.key] == nil else { return false }
            guard let last = told[idea.key], let again = calendar.date(byAdding: .day, value: Self.pause, to: last) else { return true }
            return again <= date
        }
        let ranks: [(Place) -> [Idea]] = [
            { Self.tomorrow($0, on: date, calendar: calendar) },
            { Self.waiting($0, on: date, calendar: calendar) },
            { place in place.next.map { [$0] } ?? [] },
        ]
        for rank in ranks {
            for place in places { if let idea = rank(place).first(where: fresh) { return Self.named(idea, place) } }
        }
        return nil
    }

    private static func named(_ idea: Idea, _ place: Place) -> Idea {
        guard let name = place.name else { return idea }
        var out = idea
        out.text = [idea.text, name].filter { !$0.isEmpty }.joined(separator: " · ")
        return out
    }

    // MARK: Завтра по графику

    /// События и работы, которые начинаются завтра: доставка — освободить место, приёмка — посмотреть до акта, работа — купить.
    static func tomorrow(_ place: Place, on date: Date, calendar: Calendar) -> [Idea] {
        guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { return [] }
        let starts = place.works.schedule.filter { $0.status != .done && calendar.isDate($0.start, inSameDayAs: next) }
        let events = starts.filter { $0.kind == .event }, works = starts.filter { $0.kind == .work && $0.status == .waiting }
        var out = events.map { event -> Idea in
            let text: String
            if WorksWaiting.isAcceptance(event.title) { text = "Посмотрите работу до подписи акта: что не так — снимите замечанием.".tr }
            else if isDelivery(event.title) { text = "Освободите место и проход.".tr }
            else { text = event.note.crewShort(120) }
            return Idea(key: "event-\(event.id)", title: String(format: "Завтра: %@".tr, event.titleWithPlace), text: text,
                        link: ResultAddress(.work, id: event.id.uuidString, object: place.id))
        }
        // Работа начинается, а материалы не куплены — это и есть полезное; просто «завтра плитка» видно в графике.
        if let work = works.first, place.purchaseLeft > 0 {
            out.append(Idea(key: "start-\(work.id)", title: String(format: "Завтра по графику: %@".tr, work.titleWithPlace),
                            text: String(format: "В закупке не куплено позиций: %lld.".tr, place.purchaseLeft), link: ResultAddress(.shopping, object: place.id)))
        }
        return out
    }

    /// Привезут или приедут — на языках приложения.
    static func isDelivery(_ title: String) -> Bool {
        let t = title.lowercased().replacingOccurrences(of: "ё", with: "е")
        return ["привез", "привоз", "достав", "приед", "приезд", "deliver", "arriv", "entrega", "llega", "送货", "到货", "送达"].contains { t.contains($0) }
    }

    // MARK: Ждут вас

    /// Дела, которые сами о себе не напоминают: акт без подписи, непринятая работа, цены мастеров, опоздание по графику.
    /// То, что пришло меньше суток назад, пропускаем: об этом только что было своё уведомление.
    static func waiting(_ place: Place, on date: Date, calendar: Calendar) -> [Idea] {
        let quiet: Set<WaitingItem.Kind> = [.payment, .task, .purchase, .event, .remarkDue]
        return place.waiting(date).filter { item in
            guard item.isPressing, !quiet.contains(item.kind) else { return false }
            return item.date.map { date.timeIntervalSince($0) > 86_400 } ?? true
        }.map { Idea(key: $0.id, title: $0.title, text: $0.subtitle, link: ResultAddress(target: $0.target, object: place.id)) }
    }
}

// MARK: - Куда ведёт строка «Ждут вас» и «Дальше»

extension ResultAddress {
    /// Цель строки «Ждут вас» — адресом уведомления.
    init(target: WaitingItem.Target, object: UUID?) {
        switch target {
        case .remark(let id): self.init(.remark, id: id.uuidString, object: object)
        case .report(let id): self.init(.report, id: id.uuidString, object: object)
        case .act(let id): self.init(.act, id: id.uuidString, object: object)
        case .contract(let id): self.init(.screen, id: "contract", part: id.uuidString, object: object)
        case .payment(let id): self.init(.payment, id: id.uuidString, object: object)
        case .task(let id): self.init(.task, id: id.uuidString, object: object)
        case .work(let id): self.init(.work, id: id.uuidString, object: object)
        case .offers(let id): self.init(.priceRequest, id: id, object: object)
        case .purchase: self.init(.shopping, object: object)
        case .remarks: self.init(.screen, id: "remarks", object: object)
        case .schedule: self.init(.screen, id: "schedule", object: object)
        case .acceptance(let room): self.init(.screen, id: "acceptance", part: room?.uuidString, object: object)
        }
    }

    /// Место приложения — адресом: шаг из «Дальше». Места, до которого по адресу не дойти, открывают «Объекты».
    /// С именем `to`: у мест и у адресов есть одинаковые слова (`.shopping`), и без имени одно подменяло бы другое.
    init(to place: AppPlace, object: UUID?) {
        switch place {
        case .room(let id, _): self.init(.design, id: id.uuidString, object: object)
        case .task(let id): self.init(.task, id: id.uuidString, object: object)
        case .shopping: self.init(.shopping, object: object)
        case .acceptRoom(let id): self.init(.screen, id: "acceptance", part: id.uuidString, object: object)
        default: self.init(.screen, id: Self.screens.first { $0.value == place }?.key ?? "objects", object: object)
        }
    }

    /// Экраны без своей вещи, на которые ведут советы: имя в адресе → место.
    static let screens: [String: AppPlace] = [
        "home": .tab(.home), "objects": .tab(.objects), "works": .tab(.works), "reports": .reports, "remarks": .remarks, "schedule": .schedule, "acceptance": .acceptance, "tasks": .tasks,
        "estimate": .estimate, "addRoom": .addRoom, "facade": .facade, "repairPath": .repairPath, "send": .send, "parcel": .parcel, "contract": .contracts, "morning": .morning, "warranties": .warranties, "handsFree": .handsFree,
        "spending": .spending, "proposals": .issuedProposals, "liveHouse": .liveHouse,
    ]

    /// Место адреса `.screen`; nil — это другой адрес.
    var screen: AppPlace? {
        guard place == .screen else { return nil }
        if id == "acceptance", let room = part.flatMap(UUID.init(uuidString:)) { return .acceptRoom(room) }
        if id == "contract", let one = part.flatMap(UUID.init(uuidString:)) { return .contract(one) }
        return id.flatMap { Self.screens[$0] } ?? .tab(.objects)
    }
}

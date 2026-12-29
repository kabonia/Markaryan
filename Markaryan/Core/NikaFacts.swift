import Foundation

// MARK: - Что Ника знает об открытом объекте
// С каждой фразой помощник получает краткую сводку объекта: «сколько я потратил», «что сегодня», «какая площадь спальни» он
// отвечает по данным человека. Из тех же фактов берутся готовые вопросы: предлагаем только то, на что в сводке есть ответ, а
// новому человеку — с чего начать. Без адреса, имён и телефонов. Чистый Foundation, проверка — Tests/AppGuide; живые
// данные приложения собирает последняя часть файла.

struct NikaFacts: Equatable, Sendable {
    /// `look` — чем отделана: «стены — шалфей; пол — дуб»: по ней делают «как в спальне».
    struct Room: Equatable, Sendable { var name: String; var area = 0.0; var designed = false; var look = "" }
    struct Job: Equatable, Sendable { var title: String; var due: Date?; var started = false }
    struct Work: Equatable, Sendable { var title: String; var place = ""; var start: Date; var end: Date; var done = false }
    struct Payment: Equatable, Sendable { var title: String; var amount = 0.0; var due: Date? }
    struct Article: Equatable, Sendable { var title: String; var planned = 0.0; var actual = 0.0 }
    struct Remark: Equatable, Sendable { var title: String; var place = ""; var due: Date?; var fixed = false }
    struct Note: Equatable, Sendable { var day: String; var text: String }

    var object = ""
    /// «квартира», «город Сочи», «площадь 62 м²», «этаж 7».
    var details: [String] = []
    var others: [String] = []
    /// Что человек скрыл от помощника (`AssistantAccess.hiddenNote`); скрытого в фактах нет совсем — и вопросов о нём тоже.
    var hidden: String?

    /// Деньги видны помощнику.
    var money = true
    var budget = 0.0
    var planned = 0.0
    var spent = 0.0
    var articles: [Article] = []
    /// Неоплаченные этапы договора по порядку.
    var payments: [Payment] = []
    var toBuy: [String] = []
    var bought = 0

    /// Невыполненные задачи.
    var tasks: [Job] = []
    var tasksDone = 0
    var works: [Work] = []
    /// Незакрытые замечания.
    var remarks: [Remark] = []
    /// Акты, где мастер расписался, а хозяин ещё нет.
    var actsToSign = 0
    var stagesDone = 0
    var stages = 0
    var nextStage: String?

    var rooms: [Room] = []
    var calculations: [String] = []
    var photos = 0
    var captions: [String] = []
    var diary: Note?
    /// Роли без имён: «прораб», «электрик ×2».
    var team: [String] = []
    var now = Date()

    /// Объект ещё пуст: ни комнат, ни денег, ни дел.
    var isBlank: Bool {
        rooms.isEmpty && budget <= 0 && spent <= 0 && tasks.isEmpty && tasksDone == 0 && works.isEmpty && payments.isEmpty && toBuy.isEmpty && remarks.isEmpty && photos == 0
    }

    // MARK: Сроки

    private func isLate(_ due: Date?) -> Bool { due.map { $0 < Calendar.current.startOfDay(for: now) } ?? false }
    private func isToday(_ due: Date?) -> Bool { due.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false }

    /// Работы и доставки, которые идут сегодня.
    var today: [Work] {
        let day = Calendar.current.startOfDay(for: now)
        return works.filter { !$0.done && Calendar.current.startOfDay(for: $0.start) <= day && day <= Calendar.current.startOfDay(for: $0.end) }
    }

    var hasLate: Bool {
        tasks.contains { isLate($0.due) } || payments.contains { isLate($0.due) } || remarks.contains { isLate($0.due) } || works.contains { !$0.done && isLate($0.end) }
    }

    var hasToday: Bool { !today.isEmpty || tasks.contains { isToday($0.due) } || payments.contains { isToday($0.due) } }
}

// MARK: - Сводка для ответа

extension NikaFacts {
    /// Строки — по важности: не поместится — пропадёт последнее (`AssistantLimits.app`).
    /// - Parameters:
    ///   - money: сумма с валютой, `day`: день и месяц — на языке приложения.
    func summary(money: (Double) -> String, day date: (Date) -> String) -> String {
        // «25 дек. (через 3 дня)»: сроки модель считать не должна — она ошибается в днях.
        let day = { (when: Date) in date(when) + self.far(when) }
        var lines = ["Открытый объект: «\(object)»" + (details.isEmpty ? "" : " — " + details.joined(separator: ", "))]
        if !others.isEmpty {
            lines.append("Другие объекты: " + others.prefix(8).map { "«\($0)»" }.joined(separator: ", ") + (others.count > 8 ? " и ещё \(others.count - 8)" : ""))
        }
        if let hidden { lines.append(hidden) }
        if self.money { lines.append(budgetLine(money)) }
        lines += paymentLines(money, day) + workLines(day) + taskLines(day) + remarkLines(day)
        if self.money, bought + toBuy.count > 0 {
            lines.append("Закупка: куплено \(bought) из \(bought + toBuy.count)" + (toBuy.isEmpty ? "" : ", осталось: " + toBuy.prefix(8).joined(separator: ", ")))
        }
        if stages > 0 { lines.append("Этапы: пройдено \(stagesDone) из \(stages)" + (nextStage.map { ", следующий — «\($0)»" } ?? "")) }
        if !rooms.isEmpty {
            let list = rooms.prefix(12).map { room in
                room.name + (room.area > 0.5 && room.area.isFinite ? " \(Self.area(room.area)) м²" : "") + (room.look.isEmpty ? room.designed ? " (дизайн готов)" : "" : " (\(room.look))")
            }.joined(separator: ", ")
            let total = rooms.map(\.area).filter(\.isFinite).reduce(0, +)
            let whole = rooms.count > 1 && total > 0.5 ? ", всего \(Self.area(total)) м²" : ""
            lines.append("Планы и комнаты (\(rooms.count)\(whole)): \(list)")
        }
        if self.money { lines += articleLines(money) }
        if !calculations.isEmpty { lines.append("Последние расчёты: " + calculations.joined(separator: "; ")) }
        if photos > 0 { lines.append("Фото объекта: \(photos)" + (captions.isEmpty ? "" : " — последние: " + captions.map { "«\($0)»" }.joined(separator: ", "))) }
        if let diary { lines.append("Последняя запись в дневнике (\(diary.day)): \(diary.text)") }
        if !team.isEmpty { lines.append("Команда: " + team.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    /// « (сегодня)», « (через 3 дня)», « (2 дня назад)»; дальше двух месяцев — ничего: там важна сама дата.
    private func far(_ date: Date) -> String {
        let calendar = Calendar.current
        guard let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day, abs(days) <= 60 else { return "" }
        switch days {
        case 0: return " (сегодня)"
        case 1: return " (завтра)"
        case -1: return " (вчера)"
        default: return days > 0 ? " (через \(Self.days(days)))" : " (\(Self.days(-days)) назад)"
        }
    }

    /// «1 день», «3 дня», «12 дней».
    static func days(_ count: Int) -> String {
        let tens = count % 100, ones = count % 10
        if ones == 1, tens != 11 { return "\(count) день" }
        return (2...4).contains(ones) && !(12...14).contains(tens) ? "\(count) дня" : "\(count) дней"
    }

    /// «Сегодня вторник, 22 декабря 2026, 18:40» — по часам и поясу телефона, словами на языке приложения. Без этой строки «что на
    /// этой неделе?» и «сколько дней до сдачи?» остаются без ответа.
    static func clock(_ now: Date, language: String, calendar: Calendar = .current) -> String {
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.locale = Locale(identifier: language)
        format.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyyHHmm")
        return "Сейчас: " + format.string(from: now)
    }

    private func budgetLine(_ money: (Double) -> String) -> String {
        var parts: [String] = []
        if budget > 0 { parts.append("мой бюджет \(money(budget))") }
        if planned > 0 { parts.append("по плану \(money(planned))") }
        parts.append("потрачено \(money(spent))")
        if budget > 0 { parts.append(spent > budget ? "перерасход \(money(spent - budget))" : "осталось \(money(budget - spent))") }
        return "Бюджет: " + parts.joined(separator: ", ")
    }

    private func articleLines(_ money: (Double) -> String) -> [String] {
        articles.prefix(12).map { item in
            var line = "- \(item.title): план \(money(item.planned)), потрачено \(money(item.actual))"
            if item.planned > 0, item.actual > item.planned { line += " (больше плана на \(money(item.actual - item.planned)))" }
            return line
        }
    }

    private func paymentLines(_ money: (Double) -> String, _ day: (Date) -> String) -> [String] {
        guard !payments.isEmpty else { return [] }
        // Ближайшие — по сроку: просроченный четвёртый этап важнее первого без даты.
        let nearest = Self.sorted(payments) { $0.due ?? Date.distantFuture }
        let list = nearest.prefix(3).map { item -> String in
            let when = item.due.map { (isLate($0) ? "просрочен с " : "до ") + day($0) }
            return ([item.title, item.amount > 0 ? money(item.amount) : nil, when] as [String?]).compactMap { $0 }.joined(separator: ", ")
        }
        let total = payments.reduce(0) { $0 + $1.amount }
        return ["Осталось заплатить по договору: \(total > 0 ? money(total) + ". " : "")Ближайшие: " + list.joined(separator: "; ")]
    }

    private func workLines(_ day: (Date) -> String) -> [String] {
        guard !works.isEmpty else { return [] }
        func text(_ item: Work) -> String { item.title + (item.place.isEmpty ? "" : " (\(item.place))") }
        let running = today.prefix(4).map { "\(text($0)) до \(day($0.end))" }.joined(separator: "; ")
        var lines = [running.isEmpty ? "График: сегодня работ нет" : "График: сегодня " + running]
        let next = works.filter { !$0.done && $0.start > now && !Calendar.current.isDate($0.start, inSameDayAs: now) }.sorted { $0.start < $1.start }
        if !next.isEmpty { lines.append("Дальше по графику: " + next.prefix(3).map { "\(text($0)) с \(day($0.start))" }.joined(separator: "; ")) }
        let late = works.filter { !$0.done && isLate($0.end) }
        if !late.isEmpty { lines.append("Не закончено в срок: " + late.prefix(3).map { "\(text($0)), срок был \(day($0.end))" }.joined(separator: "; ")) }
        if let end = works.map(\.end).max() { lines.append("Сдача по графику: " + day(end)) }
        return lines
    }

    private func taskLines(_ day: (Date) -> String) -> [String] {
        guard !tasks.isEmpty || tasksDone > 0 else { return [] }
        var lines = ["Задачи: открыто \(tasks.count), сделано \(tasksDone)"]
        for task in tasks.sorted(by: { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }).prefix(8) {
            var notes = [task.started ? "в работе" : "к выполнению"]
            if let due = task.due {
                notes.append("срок \(day(due))")
                if isLate(due) { notes.append("просрочена") }
            }
            lines.append("- \(task.title) (\(notes.joined(separator: ", ")))")
        }
        return lines
    }

    private func remarkLines(_ day: (Date) -> String) -> [String] {
        var lines: [String] = []
        if !remarks.isEmpty {
            let check = remarks.filter(\.fixed).count
            // Просроченные и сегодняшние, за ними — ждущие проверки, дальше по сроку: строка вмещает пять.
            func rank(_ item: Remark) -> Double {
                if item.fixed { return 0 }
                return item.due?.timeIntervalSince(now) ?? .greatestFiniteMagnitude
            }
            func state(_ item: Remark) -> String {
                if item.fixed { return " — исправлено, проверить" }
                guard let due = item.due else { return "" }
                return isLate(due) ? " — просрочено" : " — до \(day(due))"
            }
            let list = Self.sorted(remarks, by: rank).prefix(5).map { item -> String in
                let place = item.place.isEmpty ? "" : " (\(item.place))"
                return item.title + place + state(item)
            }
            let waiting = check > 0 ? ", ждут вашей проверки \(check)" : ""
            lines.append("Замечания: открыто \(remarks.count)\(waiting): " + list.joined(separator: "; "))
        }
        if actsToSign > 0 { lines.append("Акты приёмки ждут вашей подписи: \(actsToSign)") }
        return lines
    }

    /// По порядку величины, равные — как были.
    private static func sorted<Item, Key: Comparable>(_ items: [Item], by key: (Item) -> Key) -> [Item] {
        let keyed = items.enumerated().map { (index: $0.offset, key: key($0.element), item: $0.element) }
        return keyed.sorted { a, b in a.key == b.key ? a.index < b.index : a.key < b.key }.map(\.item)
    }

    static func area(_ value: Double) -> String {
        guard value.isFinite, abs(value) < 1e9 else { return "0" }
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded).replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Готовые вопросы

/// Вопрос на экране «Чем помочь?» и в чате поддержки: касание — спросить. `text` — русский ключ, `value` — подстановка вместо `%@`.
struct ReadyQuestion: Equatable, Identifiable, Sendable {
    let id: String
    let text: String
    var value: String?
    let symbol: String

    /// На языке приложения.
    func title(_ tr: (String) -> String) -> String {
        guard let value else { return tr(text) }
        return tr(text).replacingOccurrences(of: "%@", with: value)
    }
}

extension NikaFacts {
    static let questionLimit = 4

    /// Не больше четырёх: сначала горящее, потом деньги и закупка, потом «что дальше». Пустой объект — с чего начать.
    /// - Parameter room: открыта страница комнаты — первым вопрос о ней.
    func questions(room: String? = nil) -> [ReadyQuestion] {
        var list: [ReadyQuestion] = []
        func ask(_ id: String, _ text: String, _ symbol: String, _ value: String? = nil) { list.append(ReadyQuestion(id: id, text: text, value: value, symbol: symbol)) }

        if let room, rooms.contains(where: { $0.name == room }) { ask("room", "Что сделать дальше в комнате «%@»?", "square.split.bottomrightquarter", room) }
        if hasLate { ask("late", "Что просрочено?", "exclamationmark.circle") }
        if hasToday { ask("today", "Что сегодня на объекте?", "calendar") }
        if actsToSign > 0 || remarks.contains(where: \.fixed) { ask("check", "Что ждёт моей проверки?", "checkmark.seal") }
        if money, !payments.isEmpty { ask("payment", "Когда и сколько платить?", "banknote") }
        if money, budget > 0 || spent > 0 {
            if budget > 0, spent > budget { ask("over", "Где перерасход?", "chart.line.uptrend.xyaxis") } else if budget > 0 { ask("left", "Сколько осталось в бюджете?", "chart.pie") } else {
                ask("spent", "На что ушли деньги?", "chart.pie")
            }
        }
        if money, !toBuy.isEmpty { ask("buy", "Что осталось купить?", "cart") }
        if remarks.contains(where: { !$0.fixed }) { ask("remarks", "Какие замечания не закрыты?", "wrench.and.screwdriver") }
        if !works.isEmpty { ask("finish", "Когда закончим по графику?", "flag.checkered") }
        if isBlank {
            ask("start", "С чего начать ремонт?", "flag")
            ask("cost", "Сколько стоит ремонт ванной 4 м²?", "rublesign.circle")
            ask("scan", "Как снять комнату камерой?", "viewfinder")
            ask("skills", "Что ты умеешь?", "sparkles")
        } else {
            ask("next", "Что делать дальше?", "arrow.right.circle")
            if rooms.isEmpty { ask("scan", "Как снять комнату камерой?", "viewfinder") } else if !rooms.contains(where: \.designed) {
                ask("style", "Какой стиль выбрать?", "paintpalette")
            }
            if money, !rooms.isEmpty, budget <= 0, spent <= 0 { ask("cost", "Сколько будет стоить мой ремонт?", "rublesign.circle") }
            if rooms.count > 1 { ask("area", "Какая общая площадь?", "square.dashed") }
        }
        return Array(list.prefix(Self.questionLimit))
    }
}

// MARK: - Примеры фраз

/// «Что можно сказать»: русские ключи по группам. Каждую телефон понимает и без сети (Tests/AppGuide) — пример не должен подвести.
enum NikaExamples {
    static let all: [(group: String, phrases: [String])] = [
        ("studio", ["Убери ковёр в спальне", "Добавь стену в гостиной", "Сдвинь диван к окну", "Поверни кровать", "Потолок 2,7 метра", "Добавь окно на третьей стене",
                    "Пол — светлый дуб", "Сделай в ванной как в спальне", "Отмени"]),
        ("measure", ["Начни скан комнаты", "Добавь комнату", "Отсканируй дом", "Открой рулетку"]),
        ("estimate", ["Посчитай плитку для ванной 4 м²", "Сколько стоит ремонт кухни?", "Проверь смету мастера", "Где мои чеки?"]),
        ("house", ["Покажи Дом в соснах", "Покажи кухню в 3D", "Прогулка по дому", "Свет на 18:00"]),
        ("object", ["Бюджет полтора миллиона", "Потратил 20 тысяч на плитку", "Добавь задачу позвонить плиточнику", "Запиши: привезли ламинат", "Открой мои объекты"]),
        ("new", ["Открой закупку", "Открой приёмку", "Покажи замечания", "Покажи фото труб до штукатурки", "Сделай видео для заказчика"]),
        ("reach", ["Позвони прорабу", "Найди магазин плитки рядом", "Найди мастера", "Позови оператора"]),
        // Дела (`NikaDeed`): показывать, когда приложение их делает.
        ("deeds", ["Напомни завтра в 9 позвонить плиточнику", "Добавь замечание: скол на плитке", "Добавь в закупку два мешка клея", "Отметь оплату аванса", "Перенеси на пятницу",
                   "Напиши прорабу, что плитка приехала", "Что решили по затирке?"]),
    ]

    static func phrases(_ group: String) -> [String] { all.first { $0.group == group }?.phrases ?? [] }

    /// Нет интернета или ИИ выключен: что телефон сделает сам.
    static let offline = ["Открой смету", "Добавь задачу купить клей", "Потратил 2 000 на краску"]
}

// MARK: - Факты из приложения

#if canImport(UIKit)
extension NikaFacts {
    /// Факты открытого объекта. Выключенное в «Что видит» сюда не попадает.
    @MainActor init(store: AppStore) {
        func name(_ text: String) -> String { let clean = Self.flat(text, 40); return clean.isEmpty ? "Без названия" : clean }
        let passport = store.passport
        let access = AssistantMemory.shared.access
        object = store.projectDisplayName
        if let kind = passport.kind { details.append(kind.title.lowercased()) }
        if let city = store.projectCityOrNil { details.append("город \(city)") }
        let area = passport.area.trimmingCharacters(in: .whitespacesAndNewlines)
        if !area.isEmpty { details.append("площадь \(area)" + (area.allSatisfy { $0.isNumber || $0 == "." || $0 == "," } ? " м²" : "")) }
        if let floor = passport.floor, passport.kind?.inBuilding == true { details.append("этаж \(floor)") }
        let stage = passport.stage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stage.isEmpty { details.append("стадия «\(stage)»") }
        others = store.projectWorkspaces.filter { $0.id != store.activeProjectID }.map { name($0.passport.name) }
        hidden = access.hiddenNote
        money = access.money
        if access.money { addMoney(store) }
        tasks = store.projectTasks.filter { $0.status != .done }.map { Job(title: Self.flat($0.title, 80), due: $0.dueDate, started: $0.status == .inProgress) }
        tasksDone = store.projectTasks.count - tasks.count
        addWorks(store.objectWorks, acts: access.photos)
        stages = store.milestones.count
        stagesDone = store.milestones.filter(\.completed).count
        nextStage = store.milestones.first { !$0.completed }?.title
        rooms = store.floorPlans.enumerated().map { index, plan in
            // Отделка — у первых комнат: сводка не резиновая.
            let look = index < 6 ? plan.chosenProposal.map { FinishLook($0).line { $0 } } ?? "" : ""
            return Room(name: name(plan.name.tr), area: plan.area, designed: !plan.proposals.isEmpty, look: Self.flat(look, 70))
        }
        calculations = store.calculations.sorted { $0.date > $1.date }.prefix(5).map { calc in
            let object = Self.flat(calc.object, 40)
            return calc.kind.title + (object.isEmpty ? "" : " — \(object)") + " (\(Self.day(calc.date)))"
        }
        if access.photos {
            photos = store.projectPhotos.count
            captions = Array(store.projectPhotos.sorted { $0.createdAt > $1.createdAt }.map { Self.flat($0.caption, 40) }.filter { !$0.isEmpty }.prefix(5))
        }
        if access.team {
            diary = store.diary.max { $0.date < $1.date }.map { Note(day: Self.day($0.date), text: Self.flat($0.text, 160)) }
            team = Self.roles(store.projectTeam.map { (ContactRole(rawValue: $0.role)?.title ?? $0.role).lowercased() })
        }
    }

    @MainActor private mutating func addMoney(_ store: AppStore) {
        budget = store.budgetLimit(for: store.activeProjectID)
        planned = store.budgetPlanned
        spent = store.budgetActual
        articles = store.budgetItems.filter { $0.included && ($0.planned > 0 || $0.actual > 0) }.map { Article(title: $0.title, planned: $0.planned, actual: $0.actual) }
        for line in store.paymentLines where !line.isPaid && line.isOpen {
            payments.append(Payment(title: Self.flat(line.stage.title, 60), amount: line.now, due: line.stage.due))
        }
        if let list = ShoppingListStore().load((store.activeProjectID ?? AppStore.looseWorkID).uuidString) {
            bought = list.items.filter { $0.status == .bought }.count
            toBuy = list.items.filter { $0.status != .bought }.map { Self.flat($0.name, 40) }
        }
    }

    private mutating func addWorks(_ all: ObjectWorks, acts: Bool) {
        works = all.schedule.map { Work(title: Self.flat($0.title, 60), place: Self.flat($0.place, 30), start: $0.start, end: $0.end, done: $0.status == .done) }
        remarks = all.remarks.filter { !$0.isClosed }.map { Remark(title: Self.flat($0.title, 60), place: Self.flat($0.place, 30), due: $0.due, fixed: $0.awaitsCheck) }
        if acts { actsToSign = all.acts.filter { $0.executorSignature != nil && $0.ownerSignature == nil }.count }
    }

    /// «прораб», «электрик ×2» — без имён и телефонов.
    private static func roles(_ list: [String]) -> [String] {
        var order: [String] = []
        for role in list where !order.contains(role) { order.append(role) }
        return order.map { role in
            let count = list.filter { $0 == role }.count
            return count > 1 ? "\(role) ×\(count)" : role
        }
    }

    private static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }

    private static func flat(_ text: String, _ limit: Int) -> String {
        AssistantLimits.clip(text.replacingOccurrences(of: "\n", with: " "), limit)
    }
}

/// Сводка для запроса к помощнику: где что лежит в этой версии приложения и что с объектом человека.
@MainActor enum AssistantKnowledge {
    static func snapshot(_ store: AppStore) -> String {
        var head = NikaFacts.clock(Date(), language: AppLanguage.code) + "\n" + AppGuide.layout { $0.tr }
        // Выключено на сервере: Ника скажет об этом сразу, а не «Открываю».
        if let off = offline { head += "\n" + off }
        let facts = NikaFacts(store: store).summary(money: CalculationEngine.money, day: { $0.formatted(.dateTime.day().month(.abbreviated)) })
        return head + "\n" + AssistantLimits.clip(facts, AssistantLimits.app - head.count - 1)
    }

    /// Вещь, на которую человек смотрит: «сколько это стоит?», «когда это закончат?» — о ней. Из данных объекта, а не с картинки:
    /// цена и срок — точные. Пусто — у этого экрана своей вещи нет, есть только надписи.
    static func subject(_ place: AppPlace?, store: AppStore) -> String {
        let money = { CalculationEngine.money($0) }
        let day: (Date) -> String = { $0.formatted(.dateTime.day().month(.wide)) }
        func room(_ id: UUID) -> [String] {
            guard let plan = store.floorPlans.first(where: { $0.id == id }) else { return [] }
            var lines = ["Комната «\(plan.name.tr)», \(NikaFacts.area(plan.area)) м²"]
            if let design = plan.chosenProposal {
                let look = FinishLook(design).line { $0 }
                if !look.isEmpty { lines.append("Отделка: " + look) }
                let things = design.furniture.prefix(12).map(\.name).filter { !$0.isEmpty }
                if !things.isEmpty { lines.append("Мебель: " + things.joined(separator: ", ")) }
            }
            if let quote = store.roomQuote(id) {
                lines.append("Ремонт этой комнаты по расчёту: \(money(quote.works.typical + quote.materials.typical)), от \(money(quote.works.low + quote.materials.low)) до \(money(quote.works.high + quote.materials.high))")
                lines.append("Из них работы \(money(quote.works.typical)), материалы \(money(quote.materials.typical))")
                if quote.furniture > 0 { lines.append("Мебель отдельно: \(money(quote.furniture))") }
            }
            return lines
        }
        let lines: [String]
        switch place {
        case .room(let id, _)?, .materialsRoom(let id)?, .priceRoom(let id)?, .drawingsRoom(let id)?, .networksRoom(let id)?, .studioRoom(let id)?: lines = room(id)
        case .wall(let id, let index)?: lines = ["Стена " + MaketWalls.letter(index)] + room(id)
        case .work(let id)?:
            lines = store.objectWorks.schedule.first { $0.id == id }.map { work in
                // Имя мастера не уходит — только роль, и то если команду не скрыли.
                let member = AssistantMemory.shared.access.team ? store.projectTeam.first { $0.id == work.assigneeID || $0.name == work.assignee } : nil
                let who = member.map { ", делает " + (ContactRole(rawValue: $0.role)?.title ?? $0.role).lowercased() } ?? ""
                return ["Работа графика «\(work.title)»" + (work.place.isEmpty ? "" : ", \(work.place)") + who, "Срок: \(day(work.start)) — \(day(work.end)), готово \(Int((work.status == .done ? 1 : work.progress) * 100)) %"]
            } ?? []
        case .remark(let id)?:
            lines = store.objectWorks.remarks.first { $0.id == id }.map { ["Замечание №\($0.number) «\($0.title)»" + ($0.room.isEmpty ? "" : ", \($0.room)"), $0.due.map { "Исправить до \(day($0))" } ?? ""] } ?? []
        case .task(let id)?:
            lines = store.projectTasks.first { $0.id == id }.map { ["Задача «\($0.title)»", $0.dueDate.map { "Срок: \(day($0))" } ?? "Срока нет"] } ?? []
        case .payment(let id)?:
            lines = store.paymentLines.first { $0.id == id }.map { ["Платёж «\($0.stage.title)»: \(money($0.now))", $0.stage.due.map { "Срок: \(day($0))" } ?? "Срока нет"] } ?? []
        case .savedEstimate(let id)?:
            lines = DocEstimateCenter.shared.saved.first { $0.id == id }.map { ["Смета «\($0.title)»: \(money($0.total)), от \(day($0.date))"] } ?? []
        case .estimate?, .price?:
            lines = store.objectQuote().map { ["Ремонт всего объекта по расчёту: \(money($0.works.typical + $0.materials.typical)), от \(money($0.works.low + $0.materials.low)) до \(money($0.works.high + $0.materials.high))"] } ?? []
        default: lines = []
        }
        let known = lines.filter { !$0.isEmpty }
        return known.isEmpty ? "" : "Человек смотрит на: " + known.joined(separator: "\n")
    }

    /// Функции, которые сервер сейчас выключил, — для Ники и поддержки; nil — всё работает.
    static var offline: String? {
        let names = AppCatalog.all.filter(\.isOff).map { "«" + $0.title.tr + "»" }
        guard !names.isEmpty else { return nil }
        return "Временно не работает: " + names.joined(separator: ", ") + ". Просят это — так и скажи, не обещай открыть."
    }

    /// Готовые вопросы для «Чем помочь?» — по тому, что у человека есть.
    /// - Parameter room: название комнаты, если открыта её страница или студия на ней.
    static func questions(_ store: AppStore?, room: String? = nil) -> [ReadyQuestion] {
        guard let store else { return NikaFacts().questions() }
        // Экран спрашивает при каждой перерисовке, а закупка читается с диска: одни и те же вопросы держим пять секунд.
        let key = "\(store.activeProjectID?.uuidString ?? "")|\(room ?? "")"
        if let ready, ready.key == key, abs(ready.at.timeIntervalSinceNow) < 5 { return ready.list }
        let list = NikaFacts(store: store).questions(room: room)
        ready = (key, Date(), list)
        return list
    }

    private static var ready: (key: String, at: Date, list: [ReadyQuestion])?
}
#endif

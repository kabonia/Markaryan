import SwiftUI
import Combine
import UIKit

/// Как попасть на объект: домофон, у кого ключи, когда можно шуметь и лифт. Лежит только на этом iPhone: участникам через сервер
/// не уходит (`ObjectSync.payload`), мастеру отправляют сами — сообщением.
struct ObjectEntry: Codable, Equatable {
    var code = "", keys = "", quiet = "", lift = ""

    init(code: String = "", keys: String = "", quiet: String = "", lift: String = "") {
        self.code = code; self.keys = keys; self.quiet = quiet; self.lift = lift
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        self.init(code: text(.code), keys: text(.keys), quiet: text(.quiet), lift: text(.lift))
    }

    var isEmpty: Bool { [code, keys, quiet, lift].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    /// Сообщение мастеру: только то, что вписано. Пусто — писать не о чем.
    func message(address: String, floor: Int?, _ tr: (String) -> String) -> String? {
        let rows = [("Адрес", address), ("Этаж", floor.map(String.init) ?? ""), ("Домофон", code), ("Ключи", keys), ("Шуметь можно", quiet), ("Лифт", lift)]
            .map { ($0.0, $0.1.trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { !$0.1.isEmpty }
        guard !isEmpty || !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return ([tr("Как попасть на объект")] + rows.map { tr($0.0) + ": " + $0.1 }).joined(separator: "\n")
    }
}

struct ObjectPassport: Codable, Equatable {
    var name = "Мой объект"
    var address = ""
    var stage = "Планирование"
    var area = ""
    var notes = ""
    // Тип объекта (Core/ProjectKind.swift). Всё Optional: старые сохранения и совместный доступ читаются как раньше.
    /// nil — ещё не определяли (до миграции).
    var kind: ProjectKind? = nil
    var kindSource: ProjectKindSource? = nil
    /// Уверенность последнего распознавания 0…1.
    var kindConfidence: Double? = nil
    /// Чип «Это квартира или дом?» отвечен или закрыт — больше не спрашиваем.
    var kindAsked: Bool? = nil
    /// Сколько раз чип показали без ответа.
    var kindAskShown: Int? = nil
    /// Этаж квартиры/помещения: 1, 2, … (0 — цоколь).
    var floor: Int? = nil
    var floorsInBuilding: Int? = nil
    /// Вид из окон; nil — «Авто» по этажу и городу.
    var outlook: WindowOutlook? = nil
    /// Точка объекта на карте (адрес выбран из подсказок); nil — не известна.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// Когда переезд: от него график считает запас дней.
    var moveIn: Date? = nil
    /// Домофон, ключи, часы шума, лифт; nil — не вписывали.
    var entry: ObjectEntry? = nil

    // Чтение — поле за полем (init(from:) в расширении ниже): неизвестный тип объекта из новой версии не теряет паспорт.
    fileprivate enum CodingKeys: String, CodingKey {
        case name, address, stage, area, notes, kind, kindSource, kindConfidence, kindAsked, kindAskShown, floor, floorsInBuilding, outlook
        case latitude, longitude, moveIn, entry
    }
}

enum ProjectTaskStatus: String, Codable, CaseIterable, Identifiable {
    case planned
    case inProgress
    case done

    var id: String { rawValue }
    var title: String {
        switch self {
        case .planned: "К выполнению"
        case .inProgress: "В работе"
        case .done: "Готово"
        }
    }
    var next: ProjectTaskStatus {
        switch self {
        case .planned: .inProgress
        case .inProgress: .done
        case .done: .planned
        }
    }
}

struct ProjectTask: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var assignee: String
    /// Срок. Перенесли — своё время напоминания едет вместе с ним: иначе «перезвонить» осталось бы на прежнем дне.
    var dueDate: Date? {
        didSet {
            guard dueDate != oldValue else { return }
            if let after = dueDate {
                if let before = oldValue, let moment = remindAt { remindAt = moment.addingTimeInterval(after.timeIntervalSince(before)) }
            } else {
                (remindAt, timed) = (nil, nil)
            }
            timeSetAt = Date()
        }
    }
    /// Когда напомнить, если человек выбрал сам («Перезвонить сегодня в 18:30»); nil — накануне в 9:00 (TaskMoments).
    var remindAt: Date? = nil {
        didSet { if remindAt != oldValue { timeSetAt = Date() } }
    }
    /// В сроке важен и час: мастер приедет к 8:00. У остальных задач время в `dueDate` случайное — показывать его нельзя.
    var timed: Bool? = nil
    /// Когда поставили или поменяли срок либо время напоминания: задаче на сегодня, записанной днём, утреннее напоминание
    /// уже не поможет. Прежняя версия приложения этого поля не пишет — по нему видно и чужую правку без времени.
    var timeSetAt: Date? = nil
    var status: ProjectTaskStatus
    var notes: String
    let createdAt: Date
    /// Телефон и Telegram исполнителя: позвонить или написать по задаче. Optional — старые сохранения читаются.
    var assigneePhone: String? = nil
    var assigneeTelegram: String? = nil
    /// Комната, для которой задача (id плана); nil — весь объект или старая задача: тогда комнату ищем по названию (`RoomTasks`).
    var roomID: UUID? = nil
    /// Стена комнаты, у которой поставили метку на макете.
    var wall: Int? = nil
    /// Фото места с меткой «здесь» (ProjectPhoto): мастер видит точку, а не «там, справа».
    var photo: UUID? = nil

    init(id: UUID = UUID(), title: String, assignee: String = "", dueDate: Date? = nil, status: ProjectTaskStatus = .planned, notes: String = "", createdAt: Date = .now,
         assigneePhone: String? = nil, assigneeTelegram: String? = nil, roomID: UUID? = nil) {
        self.id = id
        self.title = title
        self.assignee = assignee
        self.dueDate = dueDate
        timeSetAt = dueDate == nil ? nil : createdAt
        self.status = status
        self.notes = notes
        self.createdAt = createdAt
        self.assigneePhone = assigneePhone
        self.assigneeTelegram = assigneeTelegram
        self.roomID = roomID
    }

    fileprivate enum CodingKeys: String, CodingKey {
        case roomID
        case id, title, assignee, dueDate, status, notes, createdAt, assigneePhone, assigneeTelegram
        case remindAt, timed, timeSetAt, wall, photo
    }
}

/// A locally stored project workspace. Each workspace owns the data that describes and tracks one construction site.
struct ProjectWorkspace: Codable, Identifiable {
    /// var — копия объекта (дублирование, восстановление из файла) получает новый id и сохраняет все поля.
    var id: UUID
    var passport: ObjectPassport
    var checklistDone: Set<String>
    var diary: [DiaryEntry]
    var milestones: [ProjectMilestone]
    var budgetItems: [ProjectBudgetItem]
    var projectPhotos: [ProjectPhoto]
    var floorPlans: [FloorPlan]
    var tasks: [ProjectTask]
    /// Цены объекта: уровень (эконом/стандарт/премиум), свой коэффициент, что включать в смету, логистика, график,
    /// закрытые подсказки проверки сметы (StudioPriceBook.swift). nil — как раньше.
    var priceSettings: ObjectPriceSettings? = nil
    // Новые поля — Optional и читаются через try?: старые сохранения и соавторы на старой версии не ломаются.
    /// Команда объекта: прораб, дизайнер, мастера, магазины, УК.
    var team: [ObjectTeamMember]? = nil
    /// «Мой бюджет» на объект (раньше — только в UserDefaults этого iPhone).
    var budgetLimit: Double? = nil
    /// Работы комнат для расчёта материалов: id плана → RoomWorks (раньше — UserDefaults «roomWorks.<id>»).
    var roomWorks: [String: RoomWorks]? = nil
    /// Когда позицию меняли (здесь или у соавтора): «task:<id>» → время. Нужно для слияния совместного доступа.
    var stamps: [String: Date]? = nil
    /// Удалённые позиции («надгробия»): ключ → когда удалили. Правка новее удаления возвращает позицию.
    var deletedIDs: [String: Date]? = nil
    /// График платежей по договору: этапы — доли суммы договора (PaymentStage, CommercialProposal.swift). Оплата этапа —
    /// трата «payment-<id этапа>» в бюджете объекта (`AppStore.markPaymentPaid`).
    var paymentStages: [PaymentStage]? = nil
    /// Сумма договора для графика платежей, ₽.
    var paymentContractSum: Double? = nil
    /// «Работы и приёмка»: график объекта, замечания, отчёты мастера, акты с подписями (ObjectWorks.swift).
    var works: ObjectWorks? = nil
    /// «Деньги»: список трат и чеки объекта с фото и данными QR (ObjectMoney.swift).
    var money: ObjectMoney? = nil
    /// Список закупки — только в пути к соавторам и обратно: хранится он своим файлом (ShoppingListStore), в снимок объекта
    /// его кладёт `AppStore.workspaceSnapshot`, а пришедший записывает `AppStore.replaceWorkspace`.
    var shopping: ShoppingList? = nil

    init(
        id: UUID = UUID(),
        passport: ObjectPassport = ObjectPassport(),
        checklistDone: Set<String> = [],
        diary: [DiaryEntry] = [],
        milestones: [ProjectMilestone] = ProjectMilestone.defaults,
        budgetItems: [ProjectBudgetItem] = ProjectBudgetItem.defaults,
        projectPhotos: [ProjectPhoto] = [],
        floorPlans: [FloorPlan] = [],
        tasks: [ProjectTask] = []
    ) {
        self.id = id
        self.passport = passport
        self.checklistDone = checklistDone
        self.diary = diary
        self.milestones = milestones
        self.budgetItems = budgetItems
        self.projectPhotos = projectPhotos
        self.floorPlans = floorPlans
        self.tasks = tasks
    }

    private enum CodingKeys: String, CodingKey {
        case id, passport, checklistDone, diary, milestones, budgetItems, projectPhotos, floorPlans, tasks
        case priceSettings
        case team, budgetLimit, roomWorks, stamps, deletedIDs
        case paymentStages, paymentContractSum
        case works, money, shopping
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        // Одна испорченная запись (комната, задача…) не роняет весь объект: списки читаются поштучно.
        passport = LossyDecoding.value(values, .passport, ObjectPassport())
        checklistDone = LossyDecoding.value(values, .checklistDone, Set<String>())
        diary = LossyDecoding.list(values, .diary) ?? []
        milestones = LossyDecoding.list(values, .milestones) ?? ProjectMilestone.defaults
        budgetItems = LossyDecoding.list(values, .budgetItems) ?? ProjectBudgetItem.defaults
        projectPhotos = LossyDecoding.list(values, .projectPhotos) ?? []
        floorPlans = LossyDecoding.list(values, .floorPlans) ?? []
        tasks = LossyDecoding.list(values, .tasks) ?? []
        // Новое поле: ошибка в нём не должна терять объект целиком.
        priceSettings = (try? values.decodeIfPresent(ObjectPriceSettings.self, forKey: .priceSettings)) ?? nil
        team = LossyDecoding.list(values, .team)
        budgetLimit = (try? values.decodeIfPresent(Double.self, forKey: .budgetLimit)) ?? nil
        roomWorks = LossyDecoding.dictionary(values, .roomWorks)
        stamps = (try? values.decodeIfPresent([String: Date].self, forKey: .stamps)) ?? nil
        deletedIDs = (try? values.decodeIfPresent([String: Date].self, forKey: .deletedIDs)) ?? nil
        paymentStages = LossyDecoding.list(values, .paymentStages)
        paymentContractSum = (try? values.decodeIfPresent(Double.self, forKey: .paymentContractSum)) ?? nil
        works = LossyDecoding.book(values, .works, lists: ["schedule", "remarks", "reports", "acts", "checks", "scans", "links", "handovers", "contracts", "warranties"]) {
            (book: ObjectWorks) in
            let plans = book.schedule.count + book.remarks.count + book.reports.count + book.acts.count
            return plans + book.checks.count + book.scans.count + book.links.count + book.handovers.count + book.contracts.count + book.warranties.count
        }
        money = LossyDecoding.book(values, .money, lists: ["receipts", "spends"]) { (book: ObjectMoney) in book.receipts.count + book.spends.count }
        shopping = (try? values.decodeIfPresent(ShoppingList.self, forKey: .shopping)) ?? nil
    }

    var displayName: String {
        let name = passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Имя по умолчанию хранится по‑русски — показываем на языке интерфейса.
        return name.isEmpty || name == "Мой объект" ? "Мой объект".tr : (name == "Новый объект" ? name.tr : name)
    }
    var progress: Double {
        milestones.isEmpty ? 0 : Double(milestones.filter(\.completed).count) / Double(milestones.count)
    }
    var budgetPlanned: Double { budgetItems.filter(\.included).reduce(0) { $0 + $1.planned } }
    var budgetActual: Double { budgetItems.filter(\.included).reduce(0) { $0 + $1.actual } }
}

struct DiaryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    /// Когда это было. Записать могли и на следующий день — поэтому дату можно поправить.
    var date: Date
    var text: String
    init(id: UUID = UUID(), date: Date = .now, text: String) {
        self.id = id
        self.date = date
        self.text = text
    }
}
struct ProjectMilestone: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    var completed: Bool = false
    static let defaults = [
        ProjectMilestone(id: "brief", title: "Задача и бюджет", subtitle: "Зафиксировать цель и ориентир цены"),
        ProjectMilestone(id: "estimate", title: "Смета", subtitle: "Проверить объёмы, материалы и работы"),
        ProjectMilestone(id: "site", title: "Выезд на объект", subtitle: "Уточнить участок и состав работ"),
        ProjectMilestone(id: "contract", title: "Договор и график", subtitle: "Согласовать этапы и оплату"),
        ProjectMilestone(id: "work", title: "Работы и фотоотчёты", subtitle: "Контролировать ход работ"),
        ProjectMilestone(id: "acceptance", title: "Приёмка", subtitle: "Проверить результат и документы")
    ]
    /// Вехи по типу объекта: у квартиры вместо «Выезд на объект — участок» — «Замер и согласования».
    static func defaults(for kind: ProjectKind) -> [ProjectMilestone] {
        defaults.map { milestone in
            guard milestone.id == "site" else { return milestone }
            let site = kind.siteMilestone
            return ProjectMilestone(id: milestone.id, title: site.title, subtitle: site.subtitle, completed: milestone.completed)
        }
    }
}
struct ProjectBudgetItem: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    var planned: Double = 0
    var actual: Double = 0
    var included: Bool = true
    /// Из чего сложился план: смета по комнатам, цена дизайна, плитка стены… (BudgetSources.swift). nil — вписан руками или
    /// прежней версией.
    var shares: [BudgetShare]? = nil
    static let defaults = ["Подготовка", "Фундамент", "Коробка", "Кровля", "Инженерия", "Фасад", "Отделка", "Доставка и техника"].enumerated().map { ProjectBudgetItem(id: "budget-\($0.offset)", title: $0.element) }
    /// Статьи по типу объекта (старые `defaults` — дом).
    static func defaults(for kind: ProjectKind) -> [ProjectBudgetItem] {
        kind.budgetTitles.enumerated().map { ProjectBudgetItem(id: "budget-\($0.offset)", title: $0.element) }
    }
}

/// Доля плана статьи от одного источника. Повторный перенос того же источника заменяет его долю, а не прибавляет ещё одну.
struct BudgetShare: Codable, Equatable {
    /// Что за сумма: работы, материалы (стены — отдельно: одну из них могли заменить плиткой), мебель или всё вместе.
    enum Part: String, Codable { case all, works, materials, walls, furniture }

    /// «rooms» — смета по комнатам, «design-<комната>», «materials-<комната>», «wall-<комната>-<стена>», «doc-<номер>»…
    var source: String
    /// Комната: её доля заменяет ту же комнату в смете по комнатам.
    var room: String?
    var part: Part
    /// ₽; 0 — долю убрали (помним, чтобы её не вернул второй участник).
    var amount: Double
    /// Материал одной стены: какую часть стен комнаты он закрывает, 0…1.
    var covers: Double?
    var at: Date

    init(source: String, room: String? = nil, part: Part = .all, amount: Double, covers: Double? = nil, at: Date = Date()) {
        self.source = source
        self.room = room
        self.part = part
        self.amount = amount
        self.covers = covers
        self.at = at
    }

    // Доля с незнакомыми полями не должна уносить статью целиком.
    init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        source = (try? c?.decode(String.self, forKey: .source)) ?? ""
        room = (try? c?.decodeIfPresent(String.self, forKey: .room)) ?? nil
        part = (try? c?.decode(Part.self, forKey: .part)) ?? .all
        amount = (try? c?.decode(Double.self, forKey: .amount)) ?? 0
        covers = (try? c?.decodeIfPresent(Double.self, forKey: .covers)) ?? nil
        at = (try? c?.decode(Date.self, forKey: .at)) ?? .distantPast
    }

    private enum CodingKeys: String, CodingKey { case source, room, part, amount, covers, at }
}

struct ProjectPhoto: Codable, Identifiable {
    /// Номер и файл — var: у копии снимка они свои, а всё, что о нём записали, остаётся.
    var id: UUID
    let createdAt: Date
    var caption: String
    var filename: String
    // Привязка к месту («Фото и файлы»): Optional — старые сохранения и соавторы на старой версии читаются как раньше.
    /// Комната (id плана); nil — фото объекта целиком.
    var roomID: UUID? = nil
    /// Стена комнаты: номер стороны контура пола (0 — «Стена А»); nil — комната целиком.
    var wall: Int? = nil
    /// Скрытые работы — снято до закрытия стены или пола (трассы, гидроизоляция, армирование).
    var hidden: Bool? = nil
    /// Когда снято: камерой — сейчас, из галереи — дата самого снимка (`PhotoDate`) или та, что назвал человек. nil — неизвестно:
    /// тогда `createdAt` — это когда добавили.
    var takenAt: Date? = nil
    /// Провода и трубы, которые человек обвёл пальцем на фото до отделки: каждая линия — подряд x и y, доли снимка (`PhotoTrace`).
    var cables: [[Double]]? = nil
    var pipes: [[Double]]? = nil

    /// День фото: в списке, отчёте и акте.
    var date: Date { takenAt ?? createdAt }
}
struct PriceLine: Codable, Identifiable {
    let code: String
    var section: String
    var title: String
    var unit: String
    var materialRate: Double
    var laborRate: Double
    var quantityPerSquareMeter: Double
    var basis: String
    /// Nil keeps compatibility with the first price files and means that the line belongs to a house estimate.
    var appliesTo: [String]? = nil
    // Market range from the price collection (P25 / P75 of real offers) and how many offers it rests on.
    var materialLow: Double? = nil
    var materialHigh: Double? = nil
    var laborLow: Double? = nil
    var laborHigh: Double? = nil
    var materialSources: Int? = nil
    var laborSources: Int? = nil
    /// "material" / "labor": which side of the line has market data for the chosen city. Empty: base guide price.
    var marketData: [String]? = nil
    var lowData: Bool? = nil
    var id: String { code }
    var scopes: [String] { appliesTo ?? ["house"] }
    var hasMarketData: Bool { !(marketData ?? []).isEmpty }
}
struct PriceBook: Codable {
    var updatedAt: Date
    var lines: [PriceLine]
    /// City the market prices were collected for; nil — built-in base guide prices.
    var city: String? = nil
    /// city / region / nearby / national / import
    var coverage: String? = nil
    var distanceKm: Double? = nil
    var method: String? = nil
    var marketLineCount: Int { lines.filter(\.hasMarketData).count }
    /// Когда заложены встроенные базовые цены (ориентир): январь 2026. Постоянная дата — базовый прайс не выглядит
    /// «свежим рынком на сегодня».
    static let baseDate = Date(timeIntervalSince1970: 1_767_225_600)
    /// Встроенный ориентир (с коэффициентом региона или без), а не цены, собранные по городу.
    var isBase: Bool { coverage == nil || coverage == "base" || coverage == "base-regional" }
    /// «Базовые цены (ориентир)» или «Рынок, Сочи, 24 нояб. 2026 г.» — для строки версии прайса.
    var versionLabel: String {
        if isBase { return "Базовые цены (ориентир)" }
        if coverage == "import" { return "Свой прайс из файла, " + updatedAt.formatted(date: .abbreviated, time: .omitted) }
        return "Рынок, " + (city.map { $0 + ", " } ?? "") + updatedAt.formatted(date: .abbreviated, time: .omitted)
    }
    /// Базовый прайс с коэффициентом региона: работы × `labor`, материалы × `materials` (вместе с вилкой рынка).
    static func regional(labor: Double, materials: Double) -> PriceBook {
        var book = PriceBook.default
        guard labor != 1 || materials != 1 else { book.coverage = "base"; return book }
        book.lines = book.lines.map { line in
            var line = line
            line.laborRate = (line.laborRate * labor).rounded()
            line.materialRate = (line.materialRate * materials).rounded()
            line.laborLow = line.laborLow.map { ($0 * labor).rounded() }
            line.laborHigh = line.laborHigh.map { ($0 * labor).rounded() }
            line.materialLow = line.materialLow.map { ($0 * materials).rounded() }
            line.materialHigh = line.materialHigh.map { ($0 * materials).rounded() }
            return line
        }
        book.coverage = "base-regional"
        return book
    }
    static let `default` = PriceBook(updatedAt: PriceBook.baseDate, lines: [
        PriceLine(code: "survey", section: "Подготовка", title: "Выезд, геодезия и разметка", unit: "компл.", materialRate: 0, laborRate: 35_000, quantityPerSquareMeter: 0, basis: "fixed"),
        PriceLine(code: "temporary", section: "Подготовка", title: "Временное электроснабжение и бытовка", unit: "компл.", materialRate: 70_000, laborRate: 20_000, quantityPerSquareMeter: 0, basis: "fixed"),
        PriceLine(code: "excavation", section: "Фундамент", title: "Разработка грунта", unit: "м³", materialRate: 0, laborRate: 1_100, quantityPerSquareMeter: 0.45, basis: "area"),
        PriceLine(code: "sand", section: "Фундамент", title: "Песчано-щебёночное основание", unit: "м³", materialRate: 3_200, laborRate: 900, quantityPerSquareMeter: 0.25, basis: "area"),
        PriceLine(code: "concrete", section: "Фундамент", title: "Бетон для фундаментной плиты", unit: "м³", materialRate: 7_800, laborRate: 1_400, quantityPerSquareMeter: 0.30, basis: "area"),
        PriceLine(code: "rebar", section: "Фундамент", title: "Арматура и вязальная проволока", unit: "кг", materialRate: 82, laborRate: 28, quantityPerSquareMeter: 18, basis: "area"),
        PriceLine(code: "formwork", section: "Фундамент", title: "Опалубка и крепёж", unit: "м²", materialRate: 1_250, laborRate: 1_050, quantityPerSquareMeter: 0.55, basis: "area"),
        PriceLine(code: "waterproofing", section: "Фундамент", title: "Гидроизоляция фундамента", unit: "м²", materialRate: 520, laborRate: 360, quantityPerSquareMeter: 1.1, basis: "area"),
        PriceLine(code: "pump", section: "Фундамент", title: "Бетононасос и техника", unit: "смена", materialRate: 0, laborRate: 28_000, quantityPerSquareMeter: 0, basis: "fixed"),
        PriceLine(code: "block", section: "Коробка", title: "Кладка наружных стен", unit: "м² стен", materialRate: 2_500, laborRate: 1_350, quantityPerSquareMeter: 2.8, basis: "area"),
        PriceLine(code: "floor", section: "Коробка", title: "Перекрытия и армопояса", unit: "м² дома", materialRate: 4_800, laborRate: 2_000, quantityPerSquareMeter: 1, basis: "area"),
        PriceLine(code: "roof", section: "Кровля", title: "Стропильная система", unit: "м² кровли", materialRate: 3_500, laborRate: 1_700, quantityPerSquareMeter: 1.25, basis: "area"),
        PriceLine(code: "covering", section: "Кровля", title: "Кровельное покрытие и водосток", unit: "м² кровли", materialRate: 3_900, laborRate: 1_150, quantityPerSquareMeter: 1.25, basis: "area"),
        PriceLine(code: "windows", section: "Проёмы", title: "Окна и входные двери", unit: "м² проёмов", materialRate: 17_000, laborRate: 2_200, quantityPerSquareMeter: 0.20, basis: "area"),
        PriceLine(code: "facade", section: "Фасад", title: "Утепление и фасад", unit: "м² фасада", materialRate: 3_600, laborRate: 2_100, quantityPerSquareMeter: 2.8, basis: "area"),
        PriceLine(code: "electric", section: "Инженерия", title: "Электрика", unit: "м² дома", materialRate: 3_500, laborRate: 2_300, quantityPerSquareMeter: 1, basis: "area"),
        PriceLine(code: "water", section: "Инженерия", title: "Водоснабжение и канализация", unit: "м² дома", materialRate: 2_900, laborRate: 1_900, quantityPerSquareMeter: 1, basis: "area"),
        PriceLine(code: "septic", section: "Инженерия", title: "Септик и подключение", unit: "компл.", materialRate: 145_000, laborRate: 45_000, quantityPerSquareMeter: 0, basis: "fixed"),
        PriceLine(code: "roughFinish", section: "Отделка", title: "Черновая отделка", unit: "м² дома", materialRate: 5_800, laborRate: 3_800, quantityPerSquareMeter: 1, basis: "area"),
        PriceLine(code: "finish", section: "Отделка", title: "Чистовая отделка", unit: "м² дома", materialRate: 8_500, laborRate: 5_500, quantityPerSquareMeter: 1, basis: "area"),
        PriceLine(code: "delivery", section: "Логистика", title: "Доставка материалов", unit: "компл.", materialRate: 85_000, laborRate: 0, quantityPerSquareMeter: 0, basis: "fixed"),
        PriceLine(code: "waste", section: "Логистика", title: "Вывоз мусора", unit: "компл.", materialRate: 30_000, laborRate: 10_000, quantityPerSquareMeter: 0, basis: "fixed")
        ,PriceLine(code: "gazeboLayout", section: "Подготовка", title: "Разметка площадки", unit: "компл.", materialRate: 0, laborRate: 8_000, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboBase", section: "Основание", title: "Щебёночное основание", unit: "м³", materialRate: 3_300, laborRate: 800, quantityPerSquareMeter: 0.18, basis: "area", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboConcrete", section: "Основание", title: "Бетонные опоры", unit: "м³", materialRate: 8_100, laborRate: 2_000, quantityPerSquareMeter: 0.12, basis: "area", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboFrame", section: "Каркас", title: "Деревянный или металлический каркас", unit: "м²", materialRate: 4_700, laborRate: 2_500, quantityPerSquareMeter: 1, basis: "area", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboRoof", section: "Кровля", title: "Стропила, покрытие и водосток", unit: "м²", materialRate: 5_200, laborRate: 1_900, quantityPerSquareMeter: 1.25, basis: "area", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboFloor", section: "Отделка", title: "Настил пола", unit: "м²", materialRate: 2_900, laborRate: 1_300, quantityPerSquareMeter: 1, basis: "area", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboRail", section: "Отделка", title: "Ограждения и декоративные элементы", unit: "м²", materialRate: 1_600, laborRate: 1_200, quantityPerSquareMeter: 1, basis: "area", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboPaint", section: "Отделка", title: "Защита и покраска", unit: "м²", materialRate: 700, laborRate: 650, quantityPerSquareMeter: 1.6, basis: "area", appliesTo: ["gazebo"])
        ,PriceLine(code: "gazeboDelivery", section: "Логистика", title: "Доставка и монтаж", unit: "компл.", materialRate: 18_000, laborRate: 12_000, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["gazebo"])
        ,PriceLine(code: "metalMeasure", section: "Подготовка", title: "Замер и рабочая схема", unit: "компл.", materialRate: 0, laborRate: 12_000, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["metal"])
        ,PriceLine(code: "metalProfile", section: "Материал", title: "Профильная труба и прокат", unit: "кг", materialRate: 150, laborRate: 0, quantityPerSquareMeter: 22, basis: "area", appliesTo: ["metal"])
        ,PriceLine(code: "metalSheet", section: "Материал", title: "Листовой металл и крепёж", unit: "м²", materialRate: 1_900, laborRate: 0, quantityPerSquareMeter: 1.1, basis: "area", appliesTo: ["metal"])
        ,PriceLine(code: "metalWeld", section: "Изготовление", title: "Резка, сварка и сборка", unit: "кг", materialRate: 0, laborRate: 110, quantityPerSquareMeter: 22, basis: "area", appliesTo: ["metal"])
        ,PriceLine(code: "metalPrimer", section: "Защита", title: "Антикоррозионный грунт и окраска", unit: "м²", materialRate: 950, laborRate: 700, quantityPerSquareMeter: 1.5, basis: "area", appliesTo: ["metal"])
        ,PriceLine(code: "metalAnchors", section: "Монтаж", title: "Анкеры, крепёж и расходники", unit: "м²", materialRate: 650, laborRate: 500, quantityPerSquareMeter: 1, basis: "area", appliesTo: ["metal"])
        ,PriceLine(code: "metalInstall", section: "Монтаж", title: "Доставка и монтаж конструкции", unit: "м²", materialRate: 0, laborRate: 2_200, quantityPerSquareMeter: 1, basis: "area", appliesTo: ["metal"])
        ,PriceLine(code: "metalLift", section: "Логистика", title: "Подъёмная техника", unit: "смена", materialRate: 0, laborRate: 18_000, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["metal"])
        // Окна и двери (ориентир по крупным городам, 2026): ключи для рыночных цен города. Сметы дома, беседки и металла
        // их не берут (фильтр по appliesTo); окна и двери в смете дизайна считает каталог проёмов, а эти строки — когда
        // сервер нашёл цены города — заменяют его ориентир (StudioPriceBook.openingMarket).
        ,PriceLine(code: "winPvc", section: "Окна", title: "Окно ПВХ 70 мм, двухкамерный стеклопакет (изделие)", unit: "м²", materialRate: 7_500, laborRate: 0, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "winInstall", section: "Окна", title: "Монтаж окна по ГОСТ 30971 с монтажным комплектом", unit: "м²", materialRate: 650, laborRate: 2_200, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "winDismantle", section: "Окна", title: "Демонтаж старого окна", unit: "м²", materialRate: 0, laborRate: 700, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "winSlopes", section: "Окна", title: "Откосы ПВХ‑сэндвич", unit: "м.п.", materialRate: 800, laborRate: 1_200, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "winSill", section: "Окна", title: "Подоконник ПВХ 300 мм", unit: "м.п.", materialRate: 1_300, laborRate: 1_000, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "winDrip", section: "Окна", title: "Отлив", unit: "м.п.", materialRate: 600, laborRate: 500, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "winMosquito", section: "Окна", title: "Москитная сетка", unit: "шт", materialRate: 1_500, laborRate: 0, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "doorInterior", section: "Двери", title: "Дверь межкомнатная, экошпон (полотно, коробка, наличники)", unit: "шт", materialRate: 12_000, laborRate: 0, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "doorInstall", section: "Двери", title: "Установка межкомнатной двери", unit: "шт", materialRate: 0, laborRate: 4_500, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "doorExtension", section: "Двери", title: "Доборы (планка)", unit: "шт", materialRate: 900, laborRate: 0, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "doorDismantle", section: "Двери", title: "Демонтаж двери", unit: "шт", materialRate: 0, laborRate: 800, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "doorEntrance", section: "Двери", title: "Дверь входная металлическая, класс 2", unit: "шт", materialRate: 38_000, laborRate: 0, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
        ,PriceLine(code: "doorEntranceInstall", section: "Двери", title: "Установка входной двери", unit: "шт", materialRate: 0, laborRate: 5_500, quantityPerSquareMeter: 0, basis: "fixed", appliesTo: ["openings"])
    ])
}

struct AIAssistantLine: Codable, Identifiable {
    let id: String
    let section: String
    let title: String
    let quantity: Double
    let unit: String
    let material: Double
    let labor: Double
    let total: Double
}

struct AIAssistantContext: Codable {
    let estimateType: String
    let objectName: String
    let area: Double?
    let floors: Int?
    let reservePercent: Double?
    let materialTotal: Double?
    let laborTotal: Double?
    let total: Double?
    let lines: [AIAssistantLine]
    var city: String = "Сочи"

    func withCity(_ value: String) -> AIAssistantContext {
        AIAssistantContext(
            estimateType: estimateType,
            objectName: objectName,
            area: area,
            floors: floors,
            reservePercent: reservePercent,
            materialTotal: materialTotal,
            laborTotal: laborTotal,
            total: total,
            lines: lines,
            city: value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? city : value
        )
    }

    static let general = AIAssistantContext(estimateType: "Общий строительный вопрос", objectName: "", area: nil, floors: nil, reservePercent: nil, materialTotal: nil, laborTotal: nil, total: nil, lines: [])
}

struct AIAssistantLocalLink: Decodable, Identifiable {
    let title: String
    let url: String
    var id: String { url }
    var destination: URL? { URL(string: url) }
}

struct AIAssistantReply: Decodable {
    let answer: String
    let links: [AIAssistantLocalLink]?
    var localLinks: [AIAssistantLocalLink] { links ?? [] }
}
struct VisualizationResponse: Decodable {
    let imageBase64: String
}

enum AIAssistantError: LocalizedError {
    case serverAddress
    case server
    case message(String)
    var errorDescription: String? {
        switch self {
        case .serverAddress: return "Сначала укажите адрес сервера в настройках прайса."
        case .server: return "Сервер ИИ не ответил. Попробуйте позже."
        case .message(let text): return text
        }
    }
}
enum VisualizationError: LocalizedError {
    case serverAddress, server, imagePreparation, imageDecoding, message(String)
    var errorDescription: String? { switch self {
    case .serverAddress: return "Сначала укажите адрес сервера в настройках прайса."
    case .server: return "Сервер рендеров не ответил. Попробуйте позже."
    case .imagePreparation: return "Не удалось подготовить исходное фото."
    case .imageDecoding: return "Сервер вернул повреждённое изображение."
    case .message(let text): return text
    } }
}



enum ProjectPhotoError: LocalizedError {
    case encoding, tooLarge
    var errorDescription: String? { switch self { case .encoding: return "Не удалось подготовить фото."; case .tooLarge: return "Выберите фото меньшего размера." } }
}

struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void
    init<T: Encodable>(_ value: T) { encodeValue = value.encode }
    func encode(to encoder: Encoder) throws { try encodeValue(encoder) }
}
enum PriceBookError: LocalizedError { case empty, server; var errorDescription: String? { switch self { case .empty: return "В прайсе нет позиций."; case .server: return "Сервер не принял запрос." } } }
struct ARTransfer: Identifiable {
    let id = UUID()
    let kind: CalculationKind
    let key: String
    let value: Double
    /// Остальное, что уже известно: высота стены, вычтенные окна и двери. Поле формы → число.
    var extra: [String: Double] = [:]
}

// MARK: - Чтение без потерь

/// Испорченное поле — значение по умолчанию, испорченный элемент списка — пропуск. `dropped` считает пропуски:
/// AppStore тогда сохраняет копию исходных данных (Application Support/Backups), чтобы их можно было вернуть.
enum LossyDecoding {
    static var dropped = 0

    private struct Element<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// Список поштучно; nil — ключа нет или это не список.
    static func list<T: Decodable, K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> [T]? {
        guard container.contains(key) else { return nil }
        guard let elements = (try? container.decodeIfPresent([Element<T>].self, forKey: key)) ?? nil else {
            if (try? container.decodeNil(forKey: key)) != true { dropped += 1 }
            return nil
        }
        let values = elements.compactMap(\.value)
        dropped += elements.count - values.count
        return values
    }

    static func value<T: Decodable, K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K, _ fallback: T) -> T {
        do { return try container.decodeIfPresent(T.self, forKey: key) ?? fallback } catch { dropped += 1; return fallback }
    }

    static func optional<T: Decodable, K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> T? {
        (try? container.decodeIfPresent(T.self, forKey: key)) ?? nil
    }

    /// Книга из нескольких списков («Работы», «Деньги») читает себя сама и испорченную запись пропускает молча: сверяем, сколько записей
    /// лежало в списках и сколько прочиталось.
    static func book<T: Decodable, K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K, lists: [String], read: (T) -> Int) -> T? {
        guard container.contains(key), (try? container.decodeNil(forKey: key)) != true else { return nil }
        guard let value = try? container.decode(T.self, forKey: key) else { dropped += 1; return nil }
        if let raw = try? container.nestedContainer(keyedBy: Name.self, forKey: key) {
            let stored = lists.reduce(0) { $0 + ((try? raw.nestedUnkeyedContainer(forKey: Name(stringValue: $1)))?.count ?? 0) }
            dropped += max(0, stored - read(value))
        }
        return value
    }

    private struct Name: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Словарь поштучно (работы комнат: id комнаты → значение): испорченная запись — пропуск, а не потеря всех.
    static func dictionary<T: Decodable, K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> [String: T]? {
        guard container.contains(key) else { return nil }
        guard let elements = (try? container.decodeIfPresent([String: Element<T>].self, forKey: key)) ?? nil else {
            if (try? container.decodeNil(forKey: key)) != true { dropped += 1 }
            return nil
        }
        var values: [String: T] = [:]
        for (name, element) in elements {
            if let value = element.value { values[name] = value } else { dropped += 1 }
        }
        return values
    }
}

extension ObjectPassport {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        name = LossyDecoding.value(c, .name, name)
        address = LossyDecoding.value(c, .address, address)
        stage = LossyDecoding.value(c, .stage, stage)
        area = LossyDecoding.value(c, .area, area)
        notes = LossyDecoding.value(c, .notes, notes)
        kind = LossyDecoding.optional(c, .kind)
        kindSource = LossyDecoding.optional(c, .kindSource)
        kindConfidence = LossyDecoding.optional(c, .kindConfidence)
        kindAsked = LossyDecoding.optional(c, .kindAsked)
        kindAskShown = LossyDecoding.optional(c, .kindAskShown)
        floor = LossyDecoding.optional(c, .floor)
        floorsInBuilding = LossyDecoding.optional(c, .floorsInBuilding)
        outlook = LossyDecoding.optional(c, .outlook)
        latitude = LossyDecoding.optional(c, .latitude)
        longitude = LossyDecoding.optional(c, .longitude)
        moveIn = LossyDecoding.optional(c, .moveIn)
        entry = LossyDecoding.optional(c, .entry)
    }
}

extension ProjectTask {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = LossyDecoding.value(c, .title, "")
        assignee = LossyDecoding.value(c, .assignee, "")
        dueDate = LossyDecoding.optional(c, .dueDate)
        remindAt = LossyDecoding.optional(c, .remindAt)
        timed = LossyDecoding.optional(c, .timed)
        timeSetAt = LossyDecoding.optional(c, .timeSetAt)
        // Статус из новой версии, которого эта не знает, — «к выполнению», а не потеря задачи.
        let decodedStatus: ProjectTaskStatus? = LossyDecoding.optional(c, .status)
        status = decodedStatus ?? .planned
        notes = LossyDecoding.value(c, .notes, "")
        let decodedCreated: Date? = LossyDecoding.optional(c, .createdAt)
        createdAt = decodedCreated ?? Date()
        assigneePhone = LossyDecoding.optional(c, .assigneePhone)
        assigneeTelegram = LossyDecoding.optional(c, .assigneeTelegram)
        roomID = LossyDecoding.optional(c, .roomID)
        wall = LossyDecoding.optional(c, .wall)
        photo = LossyDecoding.optional(c, .photo)
    }

    /// Час срока («приедет к 8:00»); nil — у задачи только день.
    var clock: Date? { timed == true ? dueDate : nil }

    /// Та же задача со своим часом: `timed` — час важен и в самом сроке, `remindAt` — когда напомнить.
    func reminding(at moment: Date?, timed: Bool = true) -> ProjectTask {
        var next = self
        next.remindAt = moment
        next.timed = timed ? true : nil
        next.timeSetAt = timeSetAt ?? next.timeSetAt
        return next
    }

    /// Время задачи `own` — если срок у них один. Соавтор на прежней версии времени не знает и стирает его при сохранении.
    func keepingTime(of own: ProjectTask) -> ProjectTask {
        guard timeSetAt == nil, own.timeSetAt != nil, dueDate == own.dueDate else { return self }
        var next = self
        (next.remindAt, next.timed) = (own.remindAt, own.timed)
        next.timeSetAt = own.timeSetAt
        return next
    }
}

// MARK: - Команда объекта

/// Человек объекта: прораб, дизайнер, мастер, магазин, УК. Заметка — только на этом iPhone; в совместный доступ уходят
/// лишь участники с `shared` (без заметки).
struct ObjectTeamMember: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    /// `ContactRole.rawValue` («master», «foreman», «management»…) или своя подпись.
    var role: String
    var phone: String?
    var telegram: String?
    var note: String?
    /// Видно участникам объекта (совместный доступ).
    var shared: Bool
    /// Карточка в «Мои мастера и магазины», из которой добавили; nil — добавлен вручную.
    var contactID: UUID? = nil

    init(id: UUID = UUID(), name: String, role: String = "master", phone: String? = nil, telegram: String? = nil, note: String? = nil,
         shared: Bool = false, contactID: UUID? = nil) {
        self.id = id
        self.name = name
        self.role = role
        self.phone = phone
        self.telegram = telegram
        self.note = note
        self.shared = shared
        self.contactID = contactID
    }

    private enum CodingKeys: String, CodingKey { case id, name, role, phone, telegram, note, shared, contactID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = LossyDecoding.value(c, .name, "")
        role = LossyDecoding.value(c, .role, "other")
        phone = LossyDecoding.optional(c, .phone)
        telegram = LossyDecoding.optional(c, .telegram)
        note = LossyDecoding.optional(c, .note)
        shared = LossyDecoding.value(c, .shared, false)
        contactID = LossyDecoding.optional(c, .contactID)
    }
}

extension ObjectTeamMember {
    var person: TeamRename.Person { TeamRename.Person(id: id, name: name, phone: phone, telegram: telegram) }
}

extension ProjectWorkspace {
    /// Мастера переименовали или дали ему другой номер — его задачи, работы, траты и платежи остаются за ним.
    mutating func follow(_ renames: [TeamRename]) {
        guard !renames.isEmpty else { return }
        for i in tasks.indices {
            guard let change = renames.first(where: { $0.concerns(tasks[i].assignee) }) else { continue }
            tasks[i].assignee = change.new.name
            if tasks[i].assigneePhone == change.old.phone { tasks[i].assigneePhone = change.new.phone }
            if tasks[i].assigneeTelegram == change.old.telegram { tasks[i].assigneeTelegram = change.new.telegram }
        }
        if var book = works {
            for i in book.schedule.indices where book.schedule[i].assigneeID == nil { book.schedule[i].assignee = renames.name(book.schedule[i].assignee) }
            for i in book.remarks.indices where book.remarks[i].assigneeID == nil { book.remarks[i].assignee = renames.name(book.remarks[i].assignee) }
            works = book
        }
        if var book = money {
            for i in book.spends.indices { book.spends[i].payee = renames.name(book.spends[i].payee) }
            money = book
        }
        if var stages = paymentStages {
            for i in stages.indices {
                if let id = stages[i].payeeID { if let change = renames.first(where: { $0.new.id == id }) { stages[i].payee = change.new.name } }
                else { stages[i].payee = renames.name(stages[i].payee) }
            }
            paymentStages = stages
        }
    }
}

// MARK: - Совместный доступ: отметки правок, надгробия и слияние

extension ProjectWorkspace {
    /// Ключи отметок: «task:<id>», «budget:<id>», «plan:<id>», «design:<id>» (вариант дизайна), «passport»…
    enum SyncKey {
        static let task = "task:", budget = SpendMerge.itemKey, diary = "diary:", milestone = "milestone:", plan = "plan:"
        static let check = "check:", team = "team:", works = "works:", ownWork = "own:"
        static let passport = "passport", passportKind = "passport.kind", budgetLimit = "budgetLimit", priceSettings = "priceSettings"
        static let payments = "payments", worksBook = "worksBook", shopping = "shopping"
        /// Чего прежняя версия приложения не знает и присылает пустым: своя цена окна и двери (по проёму), схема сетей в ценах,
        /// стена у задачи и замечания, готовность к началу работы, день переезда.
        static let ownPrice = "ownPrice:", networks = "networks", wall = "wall:", prep = "prep:", moveIn = "moveIn"
        /// То же: фото места у задачи, когда закончили работу и сколько сохнет, удержание в акте, новый срок и неустойка по договору.
        static let photo = "photo:", doneAt = "doneAt:", dryDays = "dryDays:", hold = "hold:", extended = "extended:", held = "held:"
        /// И ещё: где на стене висит метка замечания, что сказало сравнение двух фото и какие работы человек делает сам.
        static let spot = "spot:", photoCheck = "photoCheck:", ownHands = "ownHands"
    }

    /// Надгробия старше 90 дней забываем.
    static let tombstoneLifetime: TimeInterval = 90 * 24 * 3600

    /// Позицию изменили (или вернули после удаления).
    mutating func touch(_ key: String, at now: Date = Date()) {
        var all = stamps ?? [:]
        all[key] = now
        stamps = all
        if deletedIDs?[key] != nil { deletedIDs?[key] = nil }
    }

    /// Позицию удалили.
    mutating func bury(_ key: String, at now: Date = Date()) {
        if stamps?[key] != nil { stamps?[key] = nil }
        var all = (deletedIDs ?? [:]).filter { now.timeIntervalSince($0.value) < Self.tombstoneLifetime }
        all[key] = now
        deletedIDs = all
    }

    /// Отметка варианта дизайна комнаты: «design:<id>».
    static let designKey = "design:"

    /// Комнату изменили. Удалённый вариант дизайна получает надгробие — иначе слияние вернуло бы его из комнаты соавтора, —
    /// а вернувшийся («Отменить») снова живой.
    mutating func recordPlan(from before: FloorPlan?, to plan: FloorPlan, at now: Date = Date()) {
        touch(SyncKey.plan + plan.id.uuidString, at: now)
        let prices = Dictionary((before?.segments ?? []).map { ($0.id, $0.ownPrice) }, uniquingKeysWith: { first, _ in first })
        for opening in plan.segments where opening.ownPrice != (prices[opening.id] ?? nil) { touch(SyncKey.ownPrice + opening.id.uuidString, at: now) }
        let left = Set(plan.proposals.map(\.id))
        for id in left where deletedIDs?[Self.designKey + id.uuidString] != nil { touch(Self.designKey + id.uuidString, at: now) }
        for proposal in before?.proposals ?? [] where !left.contains(proposal.id) { bury(Self.designKey + proposal.id.uuidString, at: now) }
    }

    /// Список до и после правки: новые и изменённые позиции — отметка, пропавшие — надгробие.
    mutating func recordList<T: Equatable>(_ prefix: String, from before: [T], to after: [T], key: (T) -> String, at now: Date = Date()) {
        guard before != after else { return }
        var old: [String: T] = [:]
        for item in before { old[key(item)] = item }
        var seen = Set<String>()
        for item in after {
            let k = key(item)
            seen.insert(k)
            if old[k] != item { touch(prefix + k, at: now) }
        }
        for k in old.keys where !seen.contains(k) { bury(prefix + k, at: now) }
    }

    /// Одно поле записей, о котором прежняя версия не знает: своя отметка — только когда менялось оно само.
    private mutating func recordField<T: Identifiable, Value: Equatable>(_ prefix: String, from before: [T], to after: [T], _ field: KeyPath<T, Value>, at now: Date) where T.ID == UUID {
        let old = Dictionary(before.map { ($0.id, $0[keyPath: field]) }, uniquingKeysWith: { first, _ in first })
        for item in after { if let was = old[item.id], was != item[keyPath: field] { touch(prefix + item.id.uuidString, at: now) } }
    }

    /// Что изменилось с прошлого сохранения открытого объекта. Комнаты сравниваются только когда менялись (`plansChanged`).
    mutating func recordChanges(from old: ProjectWorkspace, plansChanged: Bool, at now: Date = Date()) {
        recordList(SyncKey.task, from: old.tasks, to: tasks, key: { $0.id.uuidString }, at: now)
        recordField(SyncKey.wall, from: old.tasks, to: tasks, \.wall, at: now)
        recordField(SyncKey.photo, from: old.tasks, to: tasks, \.photo, at: now)
        // Статьи, траты и чеки — вместе: у каждой записи своя отметка, иначе одновременные траты двоих затирали бы друг друга.
        SpendMerge.record(from: old.ledger, to: ledger, touch: { touch($0, at: now) }, bury: { bury($0, at: now) })
        recordList(SyncKey.diary, from: old.diary, to: diary, key: { $0.id.uuidString }, at: now)
        recordList(SyncKey.milestone, from: old.milestones, to: milestones, key: { $0.id }, at: now)
        if old.checklistDone != checklistDone {
            for item in checklistDone.subtracting(old.checklistDone) { touch(SyncKey.check + item, at: now) }
            for item in old.checklistDone.subtracting(checklistDone) { bury(SyncKey.check + item, at: now) }
        }
        if old.passport != passport {
            if Self.mainPassport(old.passport) != Self.mainPassport(passport) { touch(SyncKey.passport, at: now) }
            if Self.kindPassport(old.passport) != Self.kindPassport(passport) { touch(SyncKey.passportKind, at: now) }
            if old.passport.moveIn != passport.moveIn { touch(SyncKey.moveIn, at: now) }
        }
        recordList(SyncKey.team, from: old.team ?? [], to: team ?? [], key: { $0.id.uuidString }, at: now)
        if old.budgetLimit != budgetLimit { touch(SyncKey.budgetLimit, at: now) }
        if old.priceSettings != priceSettings { touch(SyncKey.priceSettings, at: now) }
        if old.priceSettings?.networks != priceSettings?.networks { touch(SyncKey.networks, at: now) }
        if old.priceSettings?.ownHands != priceSettings?.ownHands { touch(SyncKey.ownHands, at: now) }
        recordList(SyncKey.ownWork, from: old.priceSettings?.ownWorks ?? [], to: priceSettings?.ownWorks ?? [], key: { $0.id.uuidString }, at: now)
        if old.paymentStages != paymentStages || old.paymentContractSum != paymentContractSum { touch(SyncKey.payments, at: now) }
        if old.works != works {
            touch(SyncKey.worksBook, at: now)
            recordWorks(from: old.works ?? ObjectWorks(), to: works ?? ObjectWorks(), at: now)
        }
        // Список закупки хранится отдельно; его правка (`AppStore.shoppingChanged`) — повод отправить объект соавторам.
        if old.stamps?[SyncKey.shopping] != stamps?[SyncKey.shopping] { touch(SyncKey.shopping, at: now) }
        if old.roomWorks != roomWorks {
            let before = old.roomWorks ?? [:], after = roomWorks ?? [:]
            for (planID, works) in after where before[planID] != works { touch(SyncKey.works + planID, at: now) }
        }
        guard plansChanged else { return }
        var before: [UUID: FloorPlan] = [:]
        for plan in old.floorPlans { before[plan.id] = plan }
        var seen = Set<UUID>()
        for plan in floorPlans {
            seen.insert(plan.id)
            if let previous = before[plan.id], !PlanChange.differs(previous, plan) { continue }
            recordPlan(from: before[plan.id], to: plan, at: now)
        }
        for id in before.keys where !seen.contains(id) {
            bury(SyncKey.plan + id.uuidString, at: now)
            if roomWorks?[id.uuidString] != nil { roomWorks?[id.uuidString] = nil }
        }
    }

    /// «Работы» — по одной записи: замечание одного участника не стирает график другого (WorksSync.swift).
    private mutating func recordWorks(from old: ObjectWorks, to new: ObjectWorks, at now: Date) {
        recordList(WorksKey.work, from: old.schedule, to: new.schedule, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.remark, from: old.remarks, to: new.remarks, key: { $0.id.uuidString }, at: now)
        recordField(SyncKey.prep, from: old.schedule, to: new.schedule, \.prep, at: now)
        recordField(SyncKey.wall, from: old.remarks, to: new.remarks, \.wall, at: now)
        recordField(SyncKey.spot, from: old.remarks, to: new.remarks, \.spot, at: now)
        recordField(SyncKey.photoCheck, from: old.remarks, to: new.remarks, \.photoCheck, at: now)
        recordField(SyncKey.doneAt, from: old.schedule, to: new.schedule, \.doneAt, at: now)
        recordField(SyncKey.dryDays, from: old.schedule, to: new.schedule, \.dryDays, at: now)
        recordField(SyncKey.hold, from: old.acts, to: new.acts, \.hold, at: now)
        recordField(SyncKey.extended, from: old.contracts, to: new.contracts, \.extended, at: now)
        recordField(SyncKey.held, from: old.contracts, to: new.contracts, \.held, at: now)
        recordList(WorksKey.report, from: old.reports, to: new.reports, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.act, from: old.acts, to: new.acts, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.check, from: old.checks, to: new.checks, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.scan, from: old.scans, to: new.scans, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.stage, from: old.stages, to: new.stages, key: { $0.id }, at: now)
        recordList(WorksKey.link, from: old.links, to: new.links, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.handover, from: old.handovers, to: new.handovers, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.contract, from: old.contracts, to: new.contracts, key: { $0.id.uuidString }, at: now)
        recordList(WorksKey.warranty, from: old.warranties, to: new.warranties, key: { $0.id.uuidString }, at: now)
    }

    /// Паспорт без полей типа, дня переезда (своя отметка) и домофона (не уходит): имя, адрес, этап, площадь, заметки, точка на карте.
    static func mainPassport(_ passport: ObjectPassport) -> ObjectPassport {
        var main = withKind(of: ObjectPassport(), into: passport)
        (main.moveIn, main.entry) = (nil, nil)
        return main
    }
    /// Только поля типа, которые видит человек: тип, откуда он, этаж, этажность, вид из окна.
    private static func kindPassport(_ passport: ObjectPassport) -> ObjectPassport {
        var kind = withKind(of: passport, into: ObjectPassport())
        (kind.kindConfidence, kind.kindAsked, kind.kindAskShown) = (nil, nil, nil)
        return kind
    }
    static func withKind(of source: ObjectPassport, into target: ObjectPassport) -> ObjectPassport {
        var out = target
        out.kind = source.kind
        out.kindSource = source.kindSource
        out.kindConfidence = source.kindConfidence
        out.kindAsked = source.kindAsked
        out.kindAskShown = source.kindAskShown
        out.floor = source.floor
        out.floorsInBuilding = source.floorsInBuilding
        out.outlook = source.outlook
        return out
    }

    /// Слить объект с сервера (`remote`) с этим iPhone (`local`): у каждой позиции побеждает более поздняя правка,
    /// удаление новее правки убирает позицию, правка новее удаления её возвращает. Фото и личные участники команды
    /// остаются свои. Позиции без отметок (старые версии приложения) — по прежним правилам: статус задачи вперёд,
    /// большая трата, выполненный этап. `own` — `remote` пришёл из своего же аккаунта: люди и заметки в нём все, и личный участник
    /// сливается как остальные записи.
    static func merged(local: ProjectWorkspace, remote: ProjectWorkspace, now: Date = Date(), own: Bool = false) -> ProjectWorkspace {
        let localStamps = local.stamps ?? [:], remoteStamps = remote.stamps ?? [:]
        var stamps = localStamps
        for (key, date) in remoteStamps where (stamps[key] ?? .distantPast) < date { stamps[key] = date }
        var deleted = local.deletedIDs ?? [:]
        for (key, date) in remote.deletedIDs ?? [:] where (deleted[key] ?? .distantPast) < date { deleted[key] = date }
        deleted = deleted.filter { now.timeIntervalSince($0.value) < tombstoneLifetime }

        func pick<T>(_ key: String, _ l: T, _ r: T, fallback: (T, T) -> T) -> T {
            let lt = localStamps[key], rt = remoteStamps[key]
            if lt == nil && rt == nil { return fallback(l, r) }
            return (lt ?? .distantPast) > (rt ?? .distantPast) ? l : r
        }
        // Поле, о котором прежняя версия не знает: отметки одинаковые, а с одной стороны пусто — его потеряла она, верно то, что есть.
        func known<T>(_ key: String, _ l: T?, _ r: T?) -> T? {
            let lt = localStamps[key] ?? .distantPast, rt = remoteStamps[key] ?? .distantPast
            return lt == rt ? r ?? l : lt > rt ? l : r
        }
        func alive(_ key: String) -> Bool {
            guard let buried = deleted[key] else { return true }
            return (stamps[key] ?? .distantPast) > buried
        }
        func list<T>(_ prefix: String, _ l: [T], _ r: [T], key: (T) -> String, fallback: (T, T) -> T) -> [T] {
            var localByKey: [String: T] = [:]
            for item in l { localByKey[key(item)] = item }
            var out: [T] = []
            var seen = Set<String>()
            for item in r {
                let k = key(item)
                guard seen.insert(k).inserted, alive(prefix + k) else { continue }
                if let mine = localByKey[k] { out.append(pick(prefix + k, mine, item, fallback: fallback)) } else { out.append(item) }
            }
            for item in l {
                let k = key(item)
                guard seen.insert(k).inserted, alive(prefix + k) else { continue }
                out.append(item)
            }
            return out
        }

        var out = remote
        out.projectPhotos = local.projectPhotos
        let main = pick(SyncKey.passport, local.passport, remote.passport) { _, r in r }
        let kind = pick(SyncKey.passportKind, local.passport, remote.passport) { l, r in r.kind == nil ? l : r }
        out.passport = withKind(of: kind, into: main)
        // Уверенность каждый iPhone считает сам, а ответ на «Это квартира или дом?» один на всех.
        if (out.passport.kind, out.passport.kindSource) == (local.passport.kind, local.passport.kindSource) { out.passport.kindConfidence = local.passport.kindConfidence }
        if local.passport.kindAsked == true || remote.passport.kindAsked == true { out.passport.kindAsked = true }
        out.passport.kindAskShown = [local.passport.kindAskShown, remote.passport.kindAskShown].compactMap { $0 }.max()
        out.passport.moveIn = known(SyncKey.moveIn, local.passport.moveIn, remote.passport.moveIn)
        // Домофон и ключи у каждого свои: они не уходят с телефона.
        out.passport.entry = local.passport.entry
        out.checklistDone = Set(local.checklistDone.union(remote.checklistDone).filter { alive(SyncKey.check + $0) })
        let rank: [ProjectTaskStatus: Int] = [.planned: 0, .inProgress: 1, .done: 2]
        out.tasks = list(SyncKey.task, local.tasks, remote.tasks, key: { $0.id.uuidString }) { l, r in
            var m = r
            if (rank[l.status] ?? 0) > (rank[r.status] ?? 0) { m.status = l.status }
            return m
        }
        // Контакты исполнителя, которые не уходят соавторам (ObjectSync.payload), остаются свои.
        let localTasks = Dictionary(local.tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        out.tasks = out.tasks.map { task in
            guard let mine = localTasks[task.id] else { return task }
            var m = task
            // Соавтор на прежней версии о комнате задачи не знает и присылает её без привязки — привязка остаётся своя.
            if m.roomID == nil { m.roomID = mine.roomID }
            if own { return m }
            if m.assignee.isEmpty { m.assignee = mine.assignee }
            guard m.assignee == mine.assignee else { return m }
            if m.assigneePhone == nil { m.assigneePhone = mine.assigneePhone }
            if m.assigneeTelegram == nil { m.assigneeTelegram = mine.assigneeTelegram }
            return m
        }
        out.tasks = out.tasks.map { task in localTasks[task.id].map { task.keepingTime(of: $0) } ?? task }
        /// Поле записи, которая есть у обоих.
        func field<T: Identifiable, Value>(_ prefix: String, _ item: T, _ l: [T]?, _ r: [T]?, _ path: KeyPath<T, Value?>) -> Value? where T.ID == UUID {
            guard let a = l?.first(where: { $0.id == item.id }), let b = r?.first(where: { $0.id == item.id }) else { return item[keyPath: path] }
            return known(prefix + item.id.uuidString, a[keyPath: path], b[keyPath: path])
        }
        for index in out.tasks.indices {
            out.tasks[index].wall = field(SyncKey.wall, out.tasks[index], local.tasks, remote.tasks, \.wall)
            out.tasks[index].photo = field(SyncKey.photo, out.tasks[index], local.tasks, remote.tasks, \.photo)
        }
        let items = list(SyncKey.budget, local.budgetItems, remote.budgetItems, key: { $0.id }) { l, r in
            var m = r
            m.actual = max(l.actual, r.actual)
            if m.planned == 0 { m.planned = l.planned }
            return m
        }
        // Траты и чеки складываются по записям, сумма статьи считается заново: обе траты на месте, ни одна не задвоена.
        let settled = SpendMerge(local: local.moneySide, remote: remote.moneySide, stamps: stamps, deleted: deleted).settled(items, now: now)
        out.budgetItems = settled.items
        out.money = settled.money.isEmpty ? nil : settled.money
        stamps = settled.stamps
        deleted = settled.deleted
        out.diary = list(SyncKey.diary, local.diary, remote.diary, key: { $0.id.uuidString }) { _, r in r }.sorted { $0.date > $1.date }
        out.milestones = list(SyncKey.milestone, local.milestones, remote.milestones, key: { $0.id }) { l, r in
            var m = r
            if l.completed { m.completed = true }
            return m
        }
        out.floorPlans = list(SyncKey.plan, local.floorPlans, remote.floorPlans, key: { $0.id.uuidString }) { _, r in r }
        // Комната — целиком, более поздняя правка, но варианты дизайна и рендеры, о которых она не знала, остаются.
        let mine = Dictionary(local.floorPlans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let theirs = Dictionary(remote.floorPlans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        out.floorPlans = out.floorPlans.map { plan in
            guard let own = mine[plan.id], let other = theirs[plan.id] else { return plan }
            var next = [own, other].reduce(plan) { $0.joining($1, mine: own) { alive(designKey + $0.uuidString) } }
            next.price(from: own, other) { known(SyncKey.ownPrice + $0.uuidString, $1, $2) }
            return next
        }

        // Команда: соавтор видит только общих участников и без заметок — свои заметки и личные участники остаются.
        let localTeam = local.team ?? [], remoteTeam = remote.team ?? []
        if !localTeam.isEmpty || !remoteTeam.isEmpty {
            var notes: [UUID: String] = [:]
            if own {
                // Личного участника копия по коду помечала удалённым той же датой, что и его правка. Удалили его, только если дата новее.
                for member in localTeam + remoteTeam {
                    let key = SyncKey.team + member.id.uuidString
                    let gone = [local, remote].filter { side in !(side.team ?? []).contains { $0.id == member.id } }.compactMap { $0.deletedIDs?[key] }.max()
                    deleted[key] = gone.flatMap { $0 > (stamps[key] ?? .distantPast) ? $0 : nil }
                }
            } else {
                for member in localTeam { if let note = member.note { notes[member.id] = note } }
            }
            var team: [ObjectTeamMember] = list(SyncKey.team, localTeam, remoteTeam, key: { $0.id.uuidString }) { _, r in r }.map { member in
                var m = member
                if m.note == nil { m.note = notes[m.id] }
                return m
            }
            // Личные участники этого iPhone остаются как есть: их «надгробие» в общих данных значит «скрыт от соавторов»,
            // а не «удалён», и общая версия соавтора не делает личного участника снова общим.
            for member in localTeam where !member.shared && !own {
                if let index = team.firstIndex(where: { $0.id == member.id }) { team[index] = member } else { team.append(member) }
            }
            out.team = team
        }

        // Работы комнат — только для комнат, которые остались.
        let planIDs = Set(out.floorPlans.map { $0.id.uuidString })
        let localWorks = local.roomWorks ?? [:], remoteWorks = remote.roomWorks ?? [:]
        var works: [String: RoomWorks] = [:]
        for id in Set(localWorks.keys).union(remoteWorks.keys) where planIDs.contains(id) {
            if let l = localWorks[id], let r = remoteWorks[id] {
                works[id] = pick(SyncKey.works + id, l, r) { _, r in r }
            } else {
                works[id] = localWorks[id] ?? remoteWorks[id]
            }
        }
        out.roomWorks = works.isEmpty && local.roomWorks == nil && remote.roomWorks == nil ? nil : works

        if let l = local.budgetLimit, let r = remote.budgetLimit {
            out.budgetLimit = pick(SyncKey.budgetLimit, l, r) { _, r in r }
        } else {
            out.budgetLimit = remote.budgetLimit ?? local.budgetLimit
        }
        // Цены объекта (уровень, свой коэффициент, свои цены): более поздняя правка, а не всегда версия сервера.
        if let l = local.priceSettings, let r = remote.priceSettings {
            out.priceSettings = pick(SyncKey.priceSettings, l, r) { _, r in r }
        } else {
            out.priceSettings = remote.priceSettings ?? local.priceSettings
        }
        let prices = WorkPriceOverride.keepingShare(out.priceSettings?.overrides, from: (local.priceSettings?.overrides ?? []) + (remote.priceSettings?.overrides ?? []))
        out.priceSettings?.overrides = prices
        out.priceSettings?.networks = known(SyncKey.networks, local.priceSettings?.networks, remote.priceSettings?.networks)
        out.priceSettings?.ownHands = known(SyncKey.ownHands, local.priceSettings?.ownHands, remote.priceSettings?.ownHands)
        // Свои работы — построчно: один добавил строку, другой в это время сменил уровень ремонта — остаётся и то, и другое.
        let ownWorks = list(SyncKey.ownWork, local.priceSettings?.ownWorks ?? [], remote.priceSettings?.ownWorks ?? [], key: { $0.id.uuidString }) { _, r in r }
        out.priceSettings?.ownWorks = ObjectOwnWork.onePerWall(ownWorks) { stamps[SyncKey.ownWork + $0.id.uuidString] ?? .distantPast }
        // График платежей и сумма договора — вместе, более поздняя правка (без отметок — версия сервера, если в ней он есть).
        let localPayments = (local.paymentStages, local.paymentContractSum), remotePayments = (remote.paymentStages, remote.paymentContractSum)
        let payments = pick(SyncKey.payments, localPayments, remotePayments) { l, r in r.0 == nil && r.1 == nil ? l : r }
        out.paymentStages = PaymentStage.keepingLinks(payments.0, from: (local.paymentStages ?? []) + (remote.paymentStages ?? []))
        out.paymentContractSum = payments.1
        // «Работы и приёмка» — по одной записи: замечания, отчёты, акты, проверки и график обоих участников остаются.
        let book = WorksMerge(localStamps: localStamps, remoteStamps: remoteStamps, deleted: deleted).merge(local.works, remote.works)
        out.works = book.works
        if var works = out.works {
            for index in works.remarks.indices {
                let item = works.remarks[index], mine = local.works?.remarks, theirs = remote.works?.remarks
                works.remarks[index].wall = field(SyncKey.wall, item, mine, theirs, \.wall)
                works.remarks[index].spot = field(SyncKey.spot, item, mine, theirs, \.spot)
                works.remarks[index].photoCheck = field(SyncKey.photoCheck, item, mine, theirs, \.knownCheck) ?? ""
            }
            for index in works.schedule.indices {
                let item = works.schedule[index], mine = local.works?.schedule, theirs = remote.works?.schedule
                works.schedule[index].prep = field(SyncKey.prep, item, mine, theirs, \.knownPrep) ?? []
                works.schedule[index].doneAt = field(SyncKey.doneAt, item, mine, theirs, \.doneAt)
                works.schedule[index].dryDays = field(SyncKey.dryDays, item, mine, theirs, \.dryDays)
            }
            for index in works.acts.indices { works.acts[index].hold = field(SyncKey.hold, works.acts[index], local.works?.acts, remote.works?.acts, \.hold) }
            for index in works.contracts.indices {
                let item = works.contracts[index], mine = local.works?.contracts, theirs = remote.works?.contracts
                works.contracts[index].extended = field(SyncKey.extended, item, mine, theirs, \.extended)
                works.contracts[index].held = field(SyncKey.held, item, mine, theirs, \.held)
            }
            out.works = works
        }
        for id in book.renumbered { stamps[WorksKey.remark + id.uuidString] = now }
        // Закупка — по одной позиции: отметка «куплено» одного не стирает правку другого.
        out.shopping = ShoppingList.merged(local: local.shopping, remote: remote.shopping, now: now)
        out.stamps = stamps.isEmpty ? nil : stamps
        out.deletedIDs = deleted.isEmpty ? nil : deleted
        return out
    }
}

// MARK: - Деньги объекта: статьи и траты вместе

extension ProjectWorkspace {
    /// Статьи расходов, траты и чеки — одним целым (MoneyLedger.swift).
    var ledger: MoneyLedger { MoneyLedger(items: budgetItems, money: money ?? ObjectMoney()) }

    /// Траты без отметок (объект из резервной копии, «Дублировать») получают их перед отправкой соавторам. Прежняя версия списка трат не
    /// хранит, но отметки возвращает — по ним видно, что в её суммах эти траты уже есть. Без отметки деньги прибавились бы второй раз.
    mutating func stampSpends() {
        for spend in money?.spends ?? [] where stamps?[SpendMerge.key(spend)] == nil { touch(SpendMerge.key(spend), at: spend.createdAt) }
    }

    fileprivate var moneySide: SpendMerge.Side {
        SpendMerge.Side(items: budgetItems, money: money ?? ObjectMoney(), stamps: stamps ?? [:], deleted: deletedIDs ?? [:])
    }
}

// MARK: - Команда в копии по коду

extension ProjectWorkspace {
    /// Для копии по коду: из команды — только «Видно участникам объекта» и без заметок, в задачах — без контактов остальных.
    mutating func hidePrivatePeople() {
        let people = team ?? [], known = people.filter(\.shared), hidden = people.filter { !$0.shared }
        if team != nil {
            // Отметка правки личного участника не уходит, вместо неё — «надгробие»: у соавтора участник, которого
            // сделали личным, пропадает, а не возвращается общим при следующем слиянии (у себя он остаётся — merged).
            var edits = stamps ?? [:], buried = deletedIDs ?? [:]
            for member in hidden {
                let key = SyncKey.team + member.id.uuidString
                if let stamp = edits.removeValue(forKey: key) { buried[key] = max(buried[key] ?? .distantPast, stamp) }
            }
            stamps = edits.isEmpty ? nil : edits
            deletedIDs = buried.isEmpty ? nil : buried
            team = known.map { member in
                var shared = member
                shared.note = nil
                return shared
            }
        }
        // Задачи: имя и контакты исполнителя уходят, только если это общий участник команды (или его нет в команде —
        // тогда имя, но без телефона и Telegram).
        func digits(_ s: String?) -> String { String((s ?? "").filter(\.isNumber).suffix(10)) }
        func handle(_ s: String?) -> String { (s ?? "").lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" } }
        func plain(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }
        let phones = Set(known.map { digits($0.phone) }.filter { !$0.isEmpty })
        let handles = Set(known.map { handle($0.telegram) }.filter { !$0.isEmpty })
        let names = Set(hidden.map { plain($0.name) }).subtracting(known.map { plain($0.name) })
        tasks = tasks.map { task in
            var t = task
            if !phones.contains(digits(t.assigneePhone)) { t.assigneePhone = nil }
            if !handles.contains(handle(t.assigneeTelegram)) { t.assigneeTelegram = nil }
            if names.contains(plain(t.assignee)) { t.assignee = "" }
            return t
        }
    }
}

// MARK: - Платежи по договору: график этапов и отметки оплаты

extension ProjectWorkspace {
    /// Статья платежа, для которого не выбрали обычные статьи: «payment-<id этапа>».
    static let paymentBudgetPrefix = SpendBook.paymentPrefix
    static func paymentBudgetID(_ stage: PaymentStage) -> String { MoneyLedger.paymentItemID(stage.id) }

    /// Сколько отдать по этапам, ₽: доли суммы договора (последний этап забирает остаток копеек) без неустойки.
    var paymentAmounts: [Double] {
        let stages = paymentStages ?? []
        return zip(stages, PaymentStage.amounts(stages, total: paymentContractSum ?? 0)).map { $0.owed($1) }
    }

    /// Оплачено по этапу, ₽; nil — этап ещё не оплачен.
    func paymentPaid(_ stage: PaymentStage) -> Double? { ledger.paid(stage) }
}

// MARK: - Копия объекта: дублирование и восстановление из файла

extension ProjectWorkspace {
    enum CopyMode {
        /// «Как шаблон»: без факта, фото, журнала и адреса.
        case template
        /// «Полная копия»: всё, кроме хода работ (этапы и задачи — заново).
        case full
        /// Восстановление из резервной копии: всё как было, но с новыми id (ничего не перезаписывается).
        case restore
    }

    /// Копия с новыми id объекта, комнат, задач и записей. Файлы копирует вызывающий: `plan` — скан комнаты,
    /// `photo` — имя файла копии фото (nil — фото не будет).
    func copy(_ mode: CopyMode, name: String, plan: (FloorPlan) -> FloorPlan, photo: (ProjectPhoto) -> String?) -> ProjectWorkspace {
        var out = self
        out.id = UUID()
        out.passport.name = name
        out.stamps = nil
        out.deletedIDs = nil
        out.shopping = nil
        var planIDs: [String: String] = [:]
        var apartments: [UUID: UUID] = [:]
        out.floorPlans = floorPlans.map { original in
            var clone = plan(original)
            planIDs[original.id.uuidString] = clone.id.uuidString
            if let apartment = original.apartmentID {
                let next = apartments[apartment] ?? UUID()
                apartments[apartment] = next
                clone.apartmentID = next
            }
            return clone
        }
        if let networks = priceSettings?.networks { out.priceSettings?.networks = networks.renamed(planIDs) }
        if let works = roomWorks {
            var mapped: [String: RoomWorks] = [:]
            for (planID, value) in works { if let next = planIDs[planID] { mapped[next] = value } }
            out.roomWorks = mapped
        }
        out.priceSettings?.ownWorks = ObjectOwnWork.moved(priceSettings?.ownWorks, to: planIDs)
        out.tasks = tasks.map { task in
            ProjectTask(title: task.title, assignee: task.assignee,
                        dueDate: mode == .restore ? task.dueDate : nil,
                        status: mode == .restore ? task.status : .planned,
                        notes: task.notes, createdAt: mode == .restore ? task.createdAt : Date(),
                        assigneePhone: task.assigneePhone, assigneeTelegram: task.assigneeTelegram,
                        roomID: task.roomID.flatMap { planIDs[$0.uuidString] }.flatMap { UUID(uuidString: $0) })
        }
        // Снимок места и стена: номера фото у копии новые, их переведём ниже; в шаблон снимки не идут.
        for (index, task) in tasks.enumerated() {
            out.tasks[index].photo = mode == .template ? nil : task.photo
            out.tasks[index].wall = out.tasks[index].roomID == nil ? nil : task.wall
        }
        // Объект из файла — и своё время напоминаний; у дубля и шаблона сроков нет вовсе.
        if mode == .restore {
            for (index, task) in tasks.enumerated() where task.remindAt != nil || task.timed == true {
                out.tasks[index] = out.tasks[index].reminding(at: task.remindAt, timed: task.timed == true)
            }
        }
        if mode != .restore {
            // У нового объекта свой переезд и свой домофон.
            out.passport.moveIn = nil
            out.passport.entry = nil
            out.milestones = milestones.map { milestone in
                var reset = milestone
                reset.completed = false
                return reset
            }
        }
        switch mode {
        case .template:
            out.passport.address = ""
            out.passport.latitude = nil
            out.passport.longitude = nil
            out.diary = []
            out.checklistDone = []
            out.projectPhotos = []
            for index in out.tasks.indices { out.tasks[index].photo = nil }
            out.money = nil
            // Шаблон: график работ остаётся (снова «ждёт»), замечания, отчёты и акты — нет.
            out.works = works?.template.starting(on: Date())
            // Шаблон — без оплат по договору: график остаётся, этапы снова не оплачены и без актов прежнего объекта.
            out.paymentStages = paymentStages.map { list in
                list.map { stage in
                    var clean = stage
                    clean.actIDs = nil
                    clean.penalty = nil
                    return clean
                }
            }
            out.budgetItems = budgetItems.filter { !$0.id.hasPrefix(Self.paymentBudgetPrefix) }.map { item in
                var clean = item
                clean.actual = 0
                clean.renameRooms(planIDs)
                return clean
            }
        case .full, .restore:
            // План статей помнит, какая доля от какой комнаты, — у копии комнаты свои.
            for index in out.budgetItems.indices { out.budgetItems[index].renameRooms(planIDs) }
            out.diary = diary.map { DiaryEntry(date: $0.date, text: $0.text) }
            // У копии свои id комнат и фото: замечания, акты, отчёты и чеки ссылаются на них — переводим на новые.
            func room(_ id: UUID?) -> UUID? { id.flatMap { planIDs[$0.uuidString] }.flatMap { UUID(uuidString: $0) } }
            var photoIDs: [UUID: UUID] = [:]
            out.projectPhotos = projectPhotos.compactMap { original in
                guard let file = photo(original) else { return nil }
                var clone = original
                (clone.id, clone.filename) = (UUID(), file)
                photoIDs[original.id] = clone.id
                clone.roomID = room(original.roomID)
                clone.wall = clone.roomID == nil ? nil : original.wall
                return clone
            }
            for index in out.tasks.indices { out.tasks[index].photo = out.tasks[index].photo.flatMap { photoIDs[$0] } }
            out.works = works?.remapped(room: { room($0) }, photo: { photoIDs[$0] }, plan: { plan($0) })
            // Платёж держит свои акты по номеру, а у актов копии номера новые; порядок тот же.
            let acts = Dictionary(zip(works?.acts ?? [], out.works?.acts ?? []).map { ($0.id, $1.id) }, uniquingKeysWith: { first, _ in first })
            out.paymentStages = paymentStages?.map { stage in
                var next = stage
                next.actIDs = stage.actIDs?.compactMap { acts[$0] }
                return next
            }
            // Дубль проходит этапы заново, как и вехи выше; «дизайн не нужен» остаётся — это про сам объект.
            if mode == .full { out.works?.stages.removeAll { $0.state == .done } }
            if var book = money {
                for index in book.receipts.indices {
                    book.receipts[index].photoID = book.receipts[index].photoID.flatMap { photoIDs[$0] }
                    for item in book.receipts[index].items.indices { book.receipts[index].items[item].roomID = room(book.receipts[index].items[item].roomID) }
                }
                out.money = book
            }
        }
        return out
    }
}

/// Изменилась ли комната: сначала дешёвые признаки, потом полное сравнение (JSON с упорядоченными ключами).
enum PlanChange {
    static func differs(_ a: FloorPlan, _ b: FloorPlan) -> Bool {
        if sameStorage(a, b) { return false }
        if a.name != b.name || a.editedAt != b.editedAt || a.segments.count != b.segments.count || a.objects.count != b.objects.count
            || a.proposals.count != b.proposals.count || a.ceilingHeight != b.ceilingHeight || a.apartmentID != b.apartmentID
            || a.level != b.level || a.modelFilename != b.modelFilename || a.scan3D != b.scan3D
            || a.measure != b.measure { return true }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let x = try? encoder.encode(a), let y = try? encoder.encode(b) else { return true }
        return x != y
    }

    /// Комнату точно не трогали: простые поля те же, а массивы — те же буферы в памяти (правка массива копирует его,
    /// copy-on-write). Так неизменённые комнаты не кодируются в JSON при каждой отметке правок.
    static func sameStorage(_ a: FloorPlan, _ b: FloorPlan) -> Bool {
        guard a.id == b.id, a.name == b.name, a.editedAt == b.editedAt, a.ceilingHeight == b.ceilingHeight,
              a.modelFilename == b.modelFilename, a.scan3D == b.scan3D, a.apartmentID == b.apartmentID, a.apartmentName == b.apartmentName,
              a.level == b.level, a.createdAt == b.createdAt, a.source == b.source, a.placement == b.placement, a.measure == b.measure, a.kind == b.kind else { return false }
        return sameBuffer(a.segments, b.segments) && sameBuffer(a.objects, b.objects) && sameBuffer(a.proposals, b.proposals)
            && sameBuffer(a.floorPolygon, b.floorPolygon) && sameBuffer(a.columns, b.columns) && sameBuffer(a.features, b.features)
    }

    private static func sameBuffer<T>(_ x: [T], _ y: [T]) -> Bool {
        guard x.count == y.count else { return false }
        if x.isEmpty { return true }
        return x.withUnsafeBufferPointer { p in y.withUnsafeBufferPointer { q in p.baseAddress == q.baseAddress } }
    }
}

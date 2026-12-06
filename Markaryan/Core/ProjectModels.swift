import SwiftUI
import Combine
import UIKit

struct ObjectPassport: Codable {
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

struct ProjectTask: Codable, Identifiable {
    let id: UUID
    var title: String
    var assignee: String
    var dueDate: Date?
    var status: ProjectTaskStatus
    var notes: String
    let createdAt: Date

    init(id: UUID = UUID(), title: String, assignee: String = "", dueDate: Date? = nil, status: ProjectTaskStatus = .planned, notes: String = "", createdAt: Date = .now) {
        self.id = id
        self.title = title
        self.assignee = assignee
        self.dueDate = dueDate
        self.status = status
        self.notes = notes
        self.createdAt = createdAt
    }
}

/// A locally stored project workspace. Each workspace owns the data that describes and tracks one construction site.
struct ProjectWorkspace: Codable, Identifiable {
    let id: UUID
    var passport: ObjectPassport
    var checklistDone: Set<String>
    var diary: [DiaryEntry]
    var milestones: [ProjectMilestone]
    var budgetItems: [ProjectBudgetItem]
    var projectPhotos: [ProjectPhoto]
    var floorPlans: [FloorPlan]
    var tasks: [ProjectTask]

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
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        passport = try values.decodeIfPresent(ObjectPassport.self, forKey: .passport) ?? ObjectPassport()
        checklistDone = try values.decodeIfPresent(Set<String>.self, forKey: .checklistDone) ?? []
        diary = try values.decodeIfPresent([DiaryEntry].self, forKey: .diary) ?? []
        milestones = try values.decodeIfPresent([ProjectMilestone].self, forKey: .milestones) ?? ProjectMilestone.defaults
        budgetItems = try values.decodeIfPresent([ProjectBudgetItem].self, forKey: .budgetItems) ?? ProjectBudgetItem.defaults
        projectPhotos = try values.decodeIfPresent([ProjectPhoto].self, forKey: .projectPhotos) ?? []
        floorPlans = try values.decodeIfPresent([FloorPlan].self, forKey: .floorPlans) ?? []
        tasks = try values.decodeIfPresent([ProjectTask].self, forKey: .tasks) ?? []
    }

    var displayName: String {
        let name = passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Мой объект" : name
    }
    var progress: Double {
        milestones.isEmpty ? 0 : Double(milestones.filter(\.completed).count) / Double(milestones.count)
    }
    var nextMilestone: ProjectMilestone? { milestones.first { !$0.completed } }
    var budgetPlanned: Double { budgetItems.filter(\.included).reduce(0) { $0 + $1.planned } }
    var budgetActual: Double { budgetItems.filter(\.included).reduce(0) { $0 + $1.actual } }
}

struct DiaryEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    var text: String
    init(id: UUID = UUID(), date: Date = .now, text: String) {
        self.id = id
        self.date = date
        self.text = text
    }
}
struct ProjectMilestone: Codable, Identifiable {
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
struct ProjectBudgetItem: Codable, Identifiable {
    let id: String
    let title: String
    var planned: Double = 0
    var actual: Double = 0
    var included: Bool = true
    static let defaults = ["Подготовка", "Фундамент", "Коробка", "Кровля", "Инженерия", "Фасад", "Отделка", "Доставка и техника"].enumerated().map { ProjectBudgetItem(id: "budget-\($0.offset)", title: $0.element) }
    /// Статьи по типу объекта (старые `defaults` — дом).
    static func defaults(for kind: ProjectKind) -> [ProjectBudgetItem] {
        kind.budgetTitles.enumerated().map { ProjectBudgetItem(id: "budget-\($0.offset)", title: $0.element) }
    }
}
struct ProjectPhoto: Codable, Identifiable {
    let id: UUID
    let createdAt: Date
    var caption: String
    let filename: String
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
    static let `default` = PriceBook(updatedAt: .now, lines: [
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
    case .server: return "Сервер визуализации не ответил. Попробуйте позже."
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
}

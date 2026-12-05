import Foundation

// MARK: - Голосовой помощник: фраза → план шагов
// Чистый Foundation (без SwiftUI/UIKit/Combine): разбор проверяется тестами на Linux (Tests/Assistant).
// Выполняет план экран помощника (Views/VoiceAssistant.swift); студийные шаги идут в открытую студию через AssistantBus.

/// Вкладка внизу экрана.
enum AssistantTab: String, Equatable, Sendable { case home, estimate, design, project, profile }

/// Что отсканировать.
enum AssistantScan: String, Equatable, Sendable { case room, house, ar, photo }

/// Поверхность для отделки в студии.
enum AssistantSurface: String, Equatable, Sendable { case floor, walls, ceiling, skirting }

/// Режим студии: план 2D, комната в 3D, дом снаружи.
enum AssistantStudioMode: String, Equatable, Sendable { case plan, inside, outside }

/// Ракурс камеры в 3D.
enum AssistantCamera: String, Equatable, Sendable { case top, corner, door }

/// Команды для открытой 2D/3D‑студии.
enum StudioCommand: Equatable, Sendable {
    case mode(AssistantStudioMode)
    /// kind — вид мебели из каталога: "sofa", "bed", "table", "chair", "storage", "kitchen", "appliance", "toilet", "sink",
    /// "shower", "bathtub", "washer", "mirror", "decor", "plant", "light", "desk", "tv";
    /// room — часть названия комнаты («гостин», «спальн»), nil — текущая; near — у чего: "window", "door", "wall", "center".
    case add(kind: String, room: String?, near: String?)
    case deleteSelected
    case duplicateSelected
    case rotateSelected(degrees: Double)
    /// query — слово про материал или цвет: «дуб», «мрамор», «серый», «бетон».
    case finish(surface: AssistantSurface, query: String, room: String?)
    /// Время суток для света в 3D, часы 0…24.
    case daylight(hour: Double)
    case camera(AssistantCamera)
    /// Этаж, с 1.
    case level(Int)
    case undo
    case redo
    case measure
    case render
    case walk
    case cineTour
}

/// Один шаг плана помощника.
enum AssistantCommand: Equatable, Sendable {
    case openTab(AssistantTab)
    /// Функция из витрины по ShowcaseItem.id: "scan", "photoRoom", "house", "ar", "photoScan", "parcel", "apartment", "design",
    /// "roomDesign", "studio", "live360", "walk", "finish", "facade", "materials", "docs" и остальные id из ShowcaseItem.all.
    case openFeature(String)
    /// Открыть студию: project — часть названия проекта или комнаты, nil — текущий проект или демо «Дом в соснах».
    case openStudio(project: String?, mode: AssistantStudioMode?)
    case studio(StudioCommand)
    case scan(AssistantScan)
    /// Калькулятор: kind = CalculationKind.rawValue ("tiles", "paint", "screed", "plaster", "slab", …);
    /// values — названные величины: "area", "length", "width", "height", "thickness", "count".
    case calculator(kind: String, values: [String: Double])
    /// Демо‑проект «Дом в соснах»: прогулка, мебель, отделка, смета — бесплатно.
    case openDemo
    case budget(Double)
    /// Трата: item — статья бюджета, если названа.
    case spend(Double, item: String?)
    case task(String)
    case note(String)
    /// Справка: topic — о чём («скан», «смета»), nil — центр помощи.
    case help(String?)
    /// Вопрос, а не команда: ответит помощник (сервер), ответ читается вслух.
    case ask(String)
    case cancel
}

struct AssistantStep: Equatable, Sendable {
    var command: AssistantCommand
    /// Подпись шага на экране: «Открываю гостиную», «Ставлю диван у окна».
    var title: String
}

struct AssistantPlan: Equatable, Sendable {
    var said: String
    var steps: [AssistantStep]
    /// 0…1: ниже 0,5 — переспросить или отдать фразу помощнику.
    var confidence: Double

    var isEmpty: Bool { steps.isEmpty }
}

/// Что сейчас на экране — чтобы понимать «здесь», «эту комнату», «сюда».
struct AssistantContext: Equatable, Sendable {
    var screen: String
    var studioOpen: Bool
    var studioMode: AssistantStudioMode?
    var currentRoom: String?
    var roomNames: [String]
    var projectNames: [String]
    var english: Bool

    init(screen: String = "", studioOpen: Bool = false, studioMode: AssistantStudioMode? = nil, currentRoom: String? = nil,
         roomNames: [String] = [], projectNames: [String] = [], english: Bool = false) {
        self.screen = screen
        self.studioOpen = studioOpen
        self.studioMode = studioMode
        self.currentRoom = currentRoom
        self.roomNames = roomNames
        self.projectNames = projectNames
        self.english = english
    }
}

enum AssistantParser {
    /// Разобрать фразу в план. Непонятное — один шаг `.ask` с низкой уверенностью (ответит помощник).
    static func parse(_ text: String, context: AssistantContext = AssistantContext()) -> AssistantPlan {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return AssistantPlan(said: text, steps: [], confidence: 0) }
        return AssistantPlan(said: clean, steps: [AssistantStep(command: .ask(clean), title: "Спрашиваю помощника")], confidence: 0.3)
    }
}

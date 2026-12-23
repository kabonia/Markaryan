import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

// MARK: - Бюджет и работы объекта в Dynamic Island и на экране блокировки (Live Activity).
// Общий файл приложения и расширения LiveActivity: модель карточки и чистая логика (её проверяет тест на Linux).
// Все тексты и суммы приходят из приложения уже переведёнными и отформатированными — своих строк у расширения нет.

struct BudgetActivityAttributes: Codable, Hashable {
    /// Подписи карточки на языке приложения (у расширения нет каталога строк).
    struct Labels: Codable, Hashable {
        var spent: String = "Потрачено"
        var over: String = "Перерасход"
        var left: String = "Осталось"
        var noBudget: String = "Бюджет не указан"
        var tasks: String = "Задачи"
        var today: String = "Сегодня"
        var noTasks: String = "Открытых задач нет"
    }

    struct ContentState: Codable, Hashable {
        var spent: Double
        /// С чем сравниваем траты (больший из «Мой бюджет» и сметы); 0 — не указан.
        var cap: Double
        /// «1 212 500 ₽», «2 000 000 ₽», «787 500 ₽» — отформатировано приложением.
        var spentText: String
        var capText: String
        /// Остаток (или перерасход, если траты больше бюджета).
        var restText: String
        /// Этап объекта: «Отделка».
        var stage: String
        /// Открытые задачи, из них на сегодня (со сроком сегодня или раньше, либо в работе).
        var openTasks: Int
        var todayTasks: Int
        /// Ближайшая задача и её срок.
        var nextTask: String
        var nextDue: Date?
        var labels: Labels = Labels()

        var share: Double { BudgetActivityPlan.share(spent: spent, cap: cap) }
        var isOver: Bool { cap > 0 && spent > cap }
    }

    /// Объект, к которому привязана карточка.
    var projectID: String
    var name: String

    /// Касание карточки — «На что ушло» этого объекта.
    static func url(_ projectID: String) -> URL {
        URL(string: "smetapro://spending?id=\(projectID)") ?? URL(string: "smetapro://spending") ?? URL(fileURLWithPath: "/")
    }
}

#if canImport(ActivityKit) && os(iOS)
extension BudgetActivityAttributes: ActivityAttributes {}
#endif

/// Чистая логика карточки: сравнение с бюджетом и «что сегодня».
enum BudgetActivityPlan {
    struct TaskInput: Equatable {
        var title: String
        var due: Date?
        var done: Bool
        var inProgress: Bool
    }

    struct Agenda: Equatable {
        var open: Int
        var today: Int
        var next: String
        var nextDue: Date?
    }

    /// Дольше восьми часов iOS карточку не держит.
    static let lifetime: TimeInterval = 8 * 3600

    /// Карточки больше нет: человек смахнул её (`true` — больше не навязываем) или iOS закончила по времени (поставим снова, когда
    /// откроют приложение). Раньше и то и другое выключало переключатель, и наутро бюджета на экране блокировки не было.
    static func isSwiped(hasEnded: Bool, startedAt: Date?, now: Date = Date()) -> Bool {
        guard !hasEnded, let startedAt else { return false }
        return now.timeIntervalSince(startedAt) < lifetime - 60
    }

    /// С чем сравниваем траты — как на «Деньгах» и у Siri: свой бюджет, а пока его нет — смета (`MoneyGauge.cap`).
    static func cap(planned: Double, limit: Double) -> Double { limit > 0 ? limit : max(0, planned) }

    /// Доля потраченного 0…1 для кольца; больше 1 — перерасход (не больше 9.99).
    static func share(spent: Double, cap: Double) -> Double {
        guard cap > 0, spent.isFinite else { return 0 }
        return min(max(spent / cap, 0), 9.99)
    }

    /// Открытые задачи, «на сегодня» (срок сегодня или просрочено, либо уже в работе) и ближайшая:
    /// сначала по сроку (без срока — в конце), при равенстве — та, что в работе, затем в исходном порядке.
    static func agenda(_ tasks: [TaskInput], now: Date, calendar: Calendar = .current) -> Agenda {
        let open = tasks.enumerated().filter { !$0.element.done }
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let today = open.filter { item in
            if item.element.inProgress { return true }
            guard let due = item.element.due else { return false }
            return due < endOfToday
        }.count
        let sorted = open.sorted { a, b in
            let da = a.element.due ?? .distantFuture
            let db = b.element.due ?? .distantFuture
            if da != db { return da < db }
            if a.element.inProgress != b.element.inProgress { return a.element.inProgress }
            return a.offset < b.offset
        }
        let first = sorted.first?.element
        return Agenda(open: open.count, today: today, next: first?.title ?? "", nextDue: first?.due)
    }

    /// Стоит ли отправлять обновление: карточка изменилась.
    static func changed(_ old: BudgetActivityAttributes.ContentState?, _ new: BudgetActivityAttributes.ContentState) -> Bool {
        old != new
    }
}

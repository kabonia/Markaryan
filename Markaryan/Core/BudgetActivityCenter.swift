import ActivityKit
import Combine
import SwiftUI
import UIKit

// MARK: - Бюджет объекта на экране блокировки и в Dynamic Island: запуск, обновление, остановка.
// Карточка следит за статьями бюджета, задачами, этапом, своим бюджетом и выбранным объектом:
// любое изменение доходит до неё через полсекунды (одно обновление на серию правок).

@MainActor
final class BudgetActivityCenter: ObservableObject {
    static let shared = BudgetActivityCenter()

    private static let onKey = "budgetLiveActivity.on"

    /// Человек включил карточку (запоминается между запусками).
    @Published private(set) var isOn = UserDefaults.standard.bool(forKey: BudgetActivityCenter.onKey)
    /// Live Activity выключены в настройках iOS — показать подсказку.
    @Published private(set) var blocked = false

    private weak var store: AppStore?
    private var bag: AnyCancellable?
    /// Карточка, которую запустили в этом сеансе: если человек смахнул её — выключаем переключатель.
    private var startedID: String?
    private var startedAt: Date?

    var systemAllows: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Подключить к данным приложения (повторный вызов с тем же хранилищем ничего не делает).
    func attach(_ store: AppStore) {
        guard self.store !== store else { refresh(); return }
        self.store = store
        let triggers: [AnyPublisher<Void, Never>] = [
            Self.ping(store.$budgetItems),
            Self.ping(store.$projectTasks),
            Self.ping(store.$passport),
            Self.ping(store.$activeProjectID),
            // «Мой бюджет» хранится в UserDefaults (ObjectBudget.setLimit).
            Self.ping(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)),
            // Закончилась по времени — ставится снова, когда открыли приложение: из фона iOS не даёт.
            Self.ping(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification))
        ]
        bag = Publishers.MergeMany(triggers)
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    private nonisolated static func ping<P: Publisher>(_ publisher: P) -> AnyPublisher<Void, Never> where P.Failure == Never {
        publisher.map { _ in Void() }.eraseToAnyPublisher()
    }

    /// Переключатель «Бюджет на экране блокировки».
    func setOn(_ on: Bool, store: AppStore) {
        if self.store !== store { attach(store) }
        if on, !systemAllows {
            blocked = true
            isOn = false
            UserDefaults.standard.set(false, forKey: Self.onKey)
            return
        }
        blocked = false
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.onKey)
        if on { refresh() } else { endAll() }
    }

    // MARK: Обновление

    private var activities: [Activity<BudgetActivityAttributes>] {
        Activity<BudgetActivityAttributes>.activities.filter { $0.activityState != .ended && $0.activityState != .dismissed }
    }

    func refresh() {
        guard let store else { return }
        if let startedID, !activities.contains(where: { $0.id == startedID }), isOn {
            let ended = Activity<BudgetActivityAttributes>.activities.first { $0.id == startedID && $0.activityState == .ended }
            self.startedID = nil
            if BudgetActivityPlan.isSwiped(hasEnded: ended != nil, startedAt: startedAt) {
                // Смахнули с экрана блокировки — не навязываем снова.
                isOn = false
                UserDefaults.standard.set(false, forKey: Self.onKey)
                return
            }
            // Закончившаяся ещё лежит на экране блокировки со старыми цифрами: убираем, ниже встанет свежая.
            if let ended { Task { await ended.end(nil, dismissalPolicy: .immediate) } }
        }
        guard isOn, systemAllows, let project = store.activeProjectID else {
            if !isOn, !activities.isEmpty { endAll() }
            return
        }
        let projectID = project.uuidString
        let state = Self.state(store)
        let mine = activities.filter { $0.attributes.projectID == projectID }
        let current = mine.first { $0.id == startedID } ?? mine.first
        for other in activities where other.id != current?.id {
            // Другой объект или лишняя копия — убрать.
            Task { await other.end(nil, dismissalPolicy: .immediate) }
        }
        guard let current else {
            start(projectID: projectID, name: Self.name(store), state: state)
            return
        }
        if startedID != current.id { startedAt = nil }
        startedID = current.id
        let name = Self.name(store)
        if current.attributes.name != name {
            // Название объекта — в атрибутах: переименовали — перезапускаем карточку.
            Task { await current.end(nil, dismissalPolicy: .immediate) }
            start(projectID: projectID, name: name, state: state)
        } else if BudgetActivityPlan.changed(current.content.state, state) {
            Task { await current.update(ActivityContent(state: state, staleDate: nil)) }
        }
    }

    private func start(projectID: String, name: String, state: BudgetActivityAttributes.ContentState) {
        let attributes = BudgetActivityAttributes(projectID: projectID, name: name)
        do {
            let activity = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
            startedID = activity.id
            startedAt = Date()
        } catch {
            startedID = nil
        }
    }

    private func endAll() {
        startedID = nil
        for activity in Activity<BudgetActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: Данные карточки

    private static func name(_ store: AppStore) -> String {
        let name = store.passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Мой объект".tr : name.tr
    }

    private static func labels() -> BudgetActivityAttributes.Labels {
        BudgetActivityAttributes.Labels(spent: "Потрачено".tr, over: "Перерасход".tr, left: "Осталось".tr,
                                        noBudget: "Бюджет не указан".tr, tasks: "Задачи".tr, today: "Сегодня".tr,
                                        noTasks: "Открытых задач нет".tr)
    }

    private static func restText(spent: Double, cap: Double, labels: BudgetActivityAttributes.Labels) -> String {
        guard cap > 0 else { return labels.noBudget }
        if spent > cap { return labels.over + " " + CalculationEngine.money(spent - cap) }
        return labels.left + " " + CalculationEngine.money(cap - spent)
    }

    private static func agenda(_ store: AppStore) -> BudgetActivityPlan.Agenda {
        let inputs = store.projectTasks.map { task in
            BudgetActivityPlan.TaskInput(title: task.title, due: task.dueDate, done: task.status == .done,
                                         inProgress: task.status == .inProgress)
        }
        return BudgetActivityPlan.agenda(inputs, now: Date())
    }

    static func state(_ store: AppStore) -> BudgetActivityAttributes.ContentState {
        let spent = store.budgetActual
        let cap = BudgetActivityPlan.cap(planned: store.budgetPlanned, limit: ObjectBudget.limit(store.activeProjectID))
        let labels = labels()
        let agenda = agenda(store)
        let stage = store.passport.stage.trimmingCharacters(in: .whitespacesAndNewlines)
        return BudgetActivityAttributes.ContentState(
            spent: spent, cap: cap,
            spentText: CalculationEngine.money(spent),
            capText: cap > 0 ? CalculationEngine.money(cap) : "",
            restText: restText(spent: spent, cap: cap, labels: labels),
            stage: stage.tr,
            openTasks: agenda.open, todayTasks: agenda.today,
            nextTask: agenda.next, nextDue: agenda.nextDue,
            labels: labels)
    }
}

// MARK: - Переключатель на сводке объекта

struct BudgetLiveActivityToggle: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = BudgetActivityCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: binding) { label }
                .tint(Theme.accent)
            if center.blocked {
                Label("Включите «Эфир активности» для СтройПлан 3D в Настройках iPhone", systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .animation(.easeInOut(duration: 0.25), value: center.blocked)
        .onAppear { center.attach(store) }
    }

    private var binding: Binding<Bool> {
        Binding(get: { center.isOn }, set: { on in
            center.setOn(on, store: store)
            Haptics.selection()
        })
    }

    private var label: some View {
        HStack(spacing: 14) {
            GradientIconTile("lock.iphone", palette: .green, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("Бюджет на экране блокировки").font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                Text("Траты, этап и задачи. Держится до 8 часов, обновляется, когда открываете приложение").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

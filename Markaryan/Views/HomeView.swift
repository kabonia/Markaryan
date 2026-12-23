import SwiftUI
import PhotosUI
import MapKit

extension View {
    /// Fades and lifts the dashboard blocks in one after another on the first appearance.
    func reveal(_ shown: Bool, delay: Double) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .animation(.spring(response: 0.55, dampingFraction: 0.86).delay(delay), value: shown)
    }
}

struct PriceAlertBanner: View {
    let text: String
    let onClose: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").font(.title3).foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 5) { Text("Цены обновились").font(.headline); Text(text.tr).font(.footnote).foregroundStyle(Theme.muted) }
            Spacer()
            Button(action: onClose) { Image(systemName: "xmark").foregroundStyle(Theme.muted).padding(4).tapArea(10) }.accessibilityLabel("Скрыть")
        }
        .padding(16).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}


struct ProjectBudgetTrackerView: View {
    @EnvironmentObject private var store: AppStore
    @State private var newTitle = ""
    private var remaining: Double { store.budgetPlanned - store.budgetActual }
    var body: some View {
        MaketList {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("План"); Spacer(); Text(CalculationEngine.money(store.budgetPlanned)).monospacedDigit() }
                    HStack { Text("Потрачено"); Spacer(); Text(CalculationEngine.money(store.budgetActual)).monospacedDigit().foregroundStyle(Theme.orange) }
                    if store.budgetPlanned > 0 { MaketRuler(progress: store.budgetActual / store.budgetPlanned, over: remaining < 0, height: 14) }
                    HStack {
                        Text(remaining < 0 ? "Перерасход" : "Остаток").fontWeight(.semibold)
                        Spacer()
                        Text(CalculationEngine.money(abs(remaining))).fontWeight(.bold).monospacedDigit().foregroundStyle(remaining < 0 ? Theme.danger : Theme.ink)
                    }
                }.font(.subheadline)
            }
            Section("Этапы") {
                ForEach(store.budgetItems) { item in budgetRow(item) }
                    .onDelete { offsets in delete(offsets.compactMap { store.budgetItems.indices.contains($0) ? store.budgetItems[$0].id : nil }) }
                HStack {
                    TextField("Новая статья, например «Забор»", text: $newTitle)
                    Button { addItem() } label: { Image(systemName: "plus.circle.fill").accessibilityLabel("Добавить").font(.title3).tapArea(10) }.disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                Text("Совет: в смете нажмите «В бюджет объекта» — плановые суммы заполнятся автоматически.").font(.footnote).foregroundStyle(Theme.muted)
                Text((shared ? "Совместный доступ включён: бюджет, включая фактические суммы, видят участники объекта."
                             : "Суммы бюджета хранятся на этом iPhone.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }.navigationTitle("Бюджет").helperScreen("Бюджет")
        .scrollDismissesKeyboard(.interactively)
    }

    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }
    /// Встроенные статьи переводим, названия пользователя показываем как есть.
    private static let builtInTitles = Set(ProjectKind.allCases.flatMap(\.budgetTitles))
    private func displayTitle(_ item: ProjectBudgetItem) -> String {
        Self.builtInTitles.contains(item.title) ? item.title.tr : item.title
    }

    /// Строка статьи читает и пишет данные по id: после удаления или синхронизации старый индекс не уронит приложение.
    private func budgetRow(_ item: ProjectBudgetItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: binding(item.id, \.included, fallback: false)) { Text(displayTitle(item)) }
            if item.included {
                HStack {
                    budgetField(String(format: "План, %@".tr, CalculationEngine.currencySymbol), id: item.id, keyPath: \.planned)
                    budgetField(String(format: "Факт, %@".tr, CalculationEngine.currencySymbol), id: item.id, keyPath: \.actual)
                }
                if item.actual > item.planned && item.planned > 0 {
                    Text("Перерасход \(CalculationEngine.money(item.actual - item.planned))").font(.footnote).foregroundStyle(Theme.danger)
                }
            }
        }
    }

    private func binding<Value>(_ id: String, _ keyPath: WritableKeyPath<ProjectBudgetItem, Value>, fallback: Value) -> Binding<Value> {
        Binding(
            get: { store.budgetItems.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback },
            set: { value in
                guard let index = store.budgetItems.firstIndex(where: { $0.id == id }) else { return }
                store.budgetItems[index][keyPath: keyPath] = value
            })
    }

    private func addItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        store.budgetItems.append(ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: title))
        newTitle = ""
        Haptics.success()
    }

    /// Удалить статьи вместе с их тратами; «Отменить» вернёт всё на свои места.
    private func delete(_ ids: [String]) {
        store.changeMoney(undo: "Статья удалена") { book in for id in ids { book.removeItem(id) } }
    }

    /// Целые рубли: разделители групп («12,500», «12.500» в английском и испанском) — не дробная часть; не больше 12 цифр.
    /// Whole rubles only: avoids the broken decimal-comma editing of the previous version.
    private func budgetField(_ title: String, id: String, keyPath: WritableKeyPath<ProjectBudgetItem, Double>) -> some View {
        TextField(title, text: Binding(
            get: {
                guard let value = store.budgetItems.first(where: { $0.id == id })?[keyPath: keyPath] else { return "" }
                return value == 0 ? "" : CalculationEngine.format(value.rounded())
            },
            set: { text in
                guard let index = store.budgetItems.firstIndex(where: { $0.id == id }) else { return }
                store.budgetItems[index][keyPath: keyPath] = Double(String(text.filter { $0.isASCII && $0.isNumber }.prefix(12))) ?? 0
            }))
            .keyboardType(.numberPad)
            .padding(10).background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Витрина‑карусель на главной: функции листаются сами (раз в 7 с; свайп перезапускает отсчёт) и пальцем.
// Играет только видимый слайд — остальные стоят (батарея и плавность). С «Уменьшением движения» и VoiceOver сама не листает.

/// Что открыть по «Живому рендеру 360°» с главной: последняя квартира с дизайном, иначе комната с дизайном, иначе пример.
struct HomeLiveWalk: Identifiable {
    let id = UUID()
    var apartment: Apartment
    var plan: FloorPlan?
    /// Открываем не своё, а образец: своих комнат с дизайном ещё нет.
    var isDemo = false

    /// Своих комнат с дизайном нет — «Живой рендер 360°» и «3D‑студия» покажут пример (без сборки самого примера).
    @MainActor static func usesDemo(_ store: AppStore) -> Bool {
        if store.apartments.contains(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) { return false }
        if store.floorPlans.contains(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) { return false }
        return true
    }

    @MainActor static func latest(_ store: AppStore) -> HomeLiveWalk {
        if let apartment = store.apartments.first(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) {
            return HomeLiveWalk(apartment: apartment, plan: nil)
        }
        if let plan = store.floorPlans.first(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) {
            return HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
        // Пример — весь «Дом в соснах»: прогулка идёт по обоим этажам, через проём лестницы.
        return HomeLiveWalk(apartment: DemoContent.villa(), plan: nil, isDemo: true)
    }
}

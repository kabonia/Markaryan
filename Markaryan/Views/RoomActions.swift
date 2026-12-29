import SwiftUI

// MARK: - Дела комнаты из «Ещё»: переименовать, этаж, отделить; и список «Какая комната?»
// Одни и те же окна у страницы комнаты, «Всей квартиры» и экранов одной комнаты («Сколько купить», «Цена этого дизайна»).

@MainActor enum RoomActions {
    /// Комната снята вместе с другими и стоит с ними одной квартирой — её можно отделить.
    static func isGrouped(_ plan: FloorPlan, _ store: AppStore) -> Bool {
        guard let group = plan.apartmentID else { return false }
        return store.floorPlans.contains { $0.apartmentID == group && $0.id != plan.id }
    }

    /// Комната остаётся сама по себе: размеры, дизайн и работы те же.
    static func ungroup(_ plan: FloorPlan, _ store: AppStore) {
        store.ungroupPlans([plan.id], in: store.activeProjectID ?? AppStore.looseWorkID)
        Haptics.success()
    }

    static func move(_ plan: FloorPlan, to level: Int, _ store: AppStore) {
        guard var fresh = store.floorPlans.first(where: { $0.id == plan.id }), (fresh.level ?? 0) != level else { return }
        fresh.level = level == 0 ? nil : level
        store.savePlan(fresh)
        store.track("apartment_level_set")
        Haptics.success()
    }
}

/// «Перенести на другой этаж»: этажи объекта и следующий новый, нынешний — с галочкой.
struct RoomLevelMenu: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let top = store.floorPlans.compactMap(\.level).max() ?? 0
        Menu {
            Picker("Этаж", selection: Binding(get: { plan.level ?? 0 }, set: { RoomActions.move(plan, to: $0, store) })) {
                ForEach(0...(top + 1), id: \.self) { level in
                    Text(verbatim: String(format: (level > top ? "На новый этаж %lld" : "Этаж %lld").tr, level + 1)).tag(level)
                }
            }
        } label: { Label("Перенести на другой этаж", systemImage: "square.stack.3d.up") }
    }
}

// MARK: - «Переименовать»: название и тип

/// Название и тип рядом: от типа — нормы, материалы и мебель. Название ещё не меняли сами — тип подставляет своё; своё
/// («Комната Маши») остаётся, а тип комната помнит.
struct RoomRenameSheet: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: RoomKind?
    /// Тип выбрали сейчас, касанием: догадку за выбор не выдаём.
    @State private var picked = false
    @FocusState private var writing: Bool

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var kinds: [RoomKind] {
        let home: [RoomKind] = [.living, .bedroom, .kids, .kitchen, .bathroom, .hall, .office]
        switch store.objectKind {
        case .apartment: return home
        case .house: return home + [.garage, .warehouse]
        case .premises: return [.shop, .cafe, .office, .warehouse, .hall, .kitchen, .bathroom, .other]
        }
    }

    var body: some View {
        MaketFitSheet(guess: 470) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Название комнаты")
                TextField("Название, например «Спальня»", text: $name)
                    .font(.headline).submitLabel(.done).focused($writing)
                    .padding(.horizontal, 14).frame(minHeight: 54).fieldSurface(14)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Тип комнаты").font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text("От него — мебель, материалы и розетки по нормам.").captionStyle()
                }
                FlowLayout(spacing: 8) {
                    ForEach(kinds, id: \.self) { chip($0) }
                }
                PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }
                    .maketDisabled(clean.isEmpty ? "Напишите название комнаты." : nil, dims: false)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .onAppear {
            guard name.isEmpty else { return }
            name = plan.name.tr
            kind = plan.chosenProposal == nil ? RoomKind.fromScan(plan) : RoomKind.detect(plan: plan, proposal: plan.chosenProposal)
        }
    }

    private func chip(_ item: RoomKind) -> some View {
        Button { choose(item) } label: {
            Text(item.purposeTitle.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(kind == item)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(kind == item ? .isSelected : [])
    }

    private func choose(_ item: RoomKind) {
        Haptics.selection()
        writing = false
        if isCommon(name) {
            name = MeasuredRoomNames.unique(item.purposeTitle.tr, among: store.floorPlans.filter { $0.id != plan.id }.map(\.name.tr))
        }
        kind = item
        picked = true
    }

    /// Обычное название — «Спальня 2», «Комната 3» — меняется вместе с типом, своё человек писал сам.
    private func isCommon(_ text: String) -> Bool {
        let own = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let known = ["Комната", "Ванная", "Коридор", "Зал"] + RoomKind.allCases.map(\.purposeTitle)
        return own.isEmpty || known.contains { MeasuredRoomNames.matches(own, $0.tr) }
    }

    /// Название не трогали или его подставил тип — храним русский ключ: он переводится на язык телефона.
    private func save() {
        guard !clean.isEmpty else { return }
        let key = clean == plan.name.tr ? plan.name : (kind.map(\.purposeTitle).flatMap { $0.tr == clean ? $0 : nil } ?? clean)
        store.renameRoom(plan.id, to: key, kind: picked ? kind : nil)
        Haptics.success()
        dismiss()
    }
}

// MARK: - «Какая комната?»

/// Комнаты объекта списком с картинками: первой — «Вся квартира», последней — «Добавить комнату» (где они нужны).
struct RoomChoiceSheet: View {
    enum Choice: Equatable { case whole, apartment(UUID), room(UUID), add }

    /// Русский ключ.
    let title: String
    /// Что открыто сейчас — с галочкой.
    let current: Choice?
    let whole: Bool
    let adds: Bool
    /// Первой — комната, с которой работали последней; иначе — в порядке объекта.
    let recent: Bool
    let pick: (Choice) -> Void
    @EnvironmentObject private var store: AppStore

    init(title: String, current: Choice?, whole: Bool = false, adds: Bool = false, recent: Bool = false, pick: @escaping (Choice) -> Void) {
        self.title = title
        self.current = current
        self.whole = whole
        self.adds = adds
        self.recent = recent
        self.pick = pick
    }

    /// Открыта комната — с галочкой она.
    init(title: String, current: UUID, whole: Bool = false, adds: Bool = false, recent: Bool = false, pick: @escaping (Choice) -> Void) {
        self.init(title: title, current: Choice.room(current), whole: whole, adds: adds, recent: recent, pick: pick)
    }

    private var plans: [FloorPlan] {
        recent ? store.floorPlans.sorted { ($0.editedAt ?? $0.createdAt) > ($1.editedAt ?? $1.createdAt) } : store.floorPlans
    }

    /// Отдельной строкой квартира нужна, только когда она — не весь объект.
    private var groups: [Apartment] {
        guard whole else { return [] }
        return store.apartments.filter { $0.rooms.count > 1 && $0.rooms.count < store.floorPlans.count }
    }

    var body: some View {
        MaketFitSheet(guess: 520) {
            VStack(alignment: .leading, spacing: 12) {
                WindowHeader(title: title)
                map
                MaketActionGroup {
                    if whole {
                        row(.whole, title: store.wholeTitle.tr, note: PlanCounts.rooms(store.floorPlans.count) + " · " + area(store.floorPlans)) {
                            Image(systemName: "square.split.2x2").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                    }
                    ForEach(groups) { group in
                        row(.apartment(group.id), title: group.name, note: PlanCounts.rooms(group.rooms.count) + " · " + area(group.rooms)) {
                            Image(systemName: "rectangle.3.group").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                    }
                    ForEach(plans) { plan in
                        row(.room(plan.id), title: plan.name.tr, note: note(plan)) { MaketRoomPicture(planID: plan.id, maxPixel: 300) }
                    }
                    if adds {
                        MaketActionRow(symbol: "plus", title: "Добавить комнату", detail: "камерой, по фото плана, размерами или рисунком", chevron: false) { pick(.add) }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    /// Комнаты на плане: где она, видно быстрее, чем в списке. Комнат меньше трёх — хватает строк.
    @ViewBuilder private var map: some View {
        let layout = MaketLayout.cached(store.floorPlans)
        if whole, store.floorPlans.count > 2, !layout.isEmpty {
            MaketModelView(layout: layout, rooms: MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks, works: store.objectWorks), threeD: false, selected: touched,
                           compactChips: true, showsSizes: false,
                           insets: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .frame(height: 230)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                // Те же комнаты — строками ниже.
                .accessibilityHidden(true)
        }
    }

    private var touched: Binding<UUID?> {
        Binding(get: { if case .room(let id) = current { return id } else { return nil } }, set: { id in
            guard let id else { return }
            Haptics.selection()
            pick(.room(id))
        })
    }

    private func area(_ plans: [FloorPlan]) -> String { Units.area(plans.reduce(0) { $0 + $1.area }) }

    private func note(_ plan: FloorPlan) -> String {
        let count = plan.proposals.count
        return Units.area(plan.area) + (count > 0 ? " · " + DesignText.variants(count) : "")
    }

    private func row(_ choice: Choice, title: String, note: String, @ViewBuilder picture: () -> some View) -> some View {
        let on = choice == current
        let image = picture()
        return Button { Haptics.selection(); pick(choice) } label: {
            HStack(spacing: 14) {
                image.frame(width: 68, height: 52).background(Theme.panelRaised)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if on { Image(systemName: "checkmark").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true) }
            }
            .padding(.vertical, 8).frame(minHeight: 68)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - План для ИИ

@MainActor enum RoomPlanPicture {
    /// План с номерами стен — его смотрит ИИ, когда расставляет мебель. Всегда светлый: на тёмном линии теряются.
    static func forAI(_ plan: FloorPlan) -> UIImage? {
        let ratio = max(0.7, min(1.6, plan.width / max(0.5, plan.depth)))
        let width: CGFloat = 1200
        let sheet = FloorPlanCanvas(plan: plan, proposal: nil, wallNumbers: true).frame(width: width, height: width / ratio)
        let renderer = ImageRenderer(content: sheet.environment(\.colorScheme, .light))
        renderer.scale = 1
        return renderer.uiImage
    }
}

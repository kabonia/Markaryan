import SwiftUI
import UIKit

// MARK: - Стиль «Макет»: общие детали экранов
// Белый гипс, одна зелёная деталь, мягкие тени. Цвета — только токены `Theme` (Core/Brand.swift), поэтому всё
// само переключается «День» ⇄ «Вечер». Стекло — только у Ники, вкладок и столбика кнопок над макетом.

// MARK: Иконки на гипсе

/// Объёмная иконка «Макет»: картинка набора Icon3D на гипсовой подставке. Нет картинки — тонкий SF Symbol.
struct MaketIcon: View {
    /// Имя картинки `i3d_…`.
    let asset: String
    var symbol = "square.grid.2x2"
    var size: CGFloat = 56
    /// Ролик `shelf-<clip>` вместо стеклянного значка — на том же месте и того же размера (нет ролика — значок).
    var clip: String? = nil

    var body: some View {
        if let clip, GlassStyle.on, MaketShelfClip.exists(clip) {
            MaketShelfClipIcon(name: clip, size: size, playing: true)
        } else if let glass = GlassIcon.name(forAsset: asset) {
            // «Стекло»: стеклянная плитка набора вместо гипсовой подставки.
            GlassIconImage(name: glass, size: size, radius: size * 0.28)
        } else {
            gypsumIcon
        }
    }

    private var gypsumIcon: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        return ZStack {
            shape.fill(Theme.gypsum)
            if UIImage(named: asset) != nil {
                Image(asset).resizable().interpolation(.high).scaledToFit()
                    .padding(size * 0.08)
                    .shadow(color: Theme.Model.shadow, radius: size * 0.04, x: 0, y: size * 0.03)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(Theme.Day.ink)
            }
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
        .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        .accessibilityHidden(true)
    }
}

// MARK: Статус — всегда цвет, значок и слово

enum MaketStatus: Equatable {
    case done, progress, problem, idle, ai

    var symbol: String {
        switch self {
        case .done: return "checkmark"
        case .progress: return "clock"
        case .problem: return "exclamationmark"
        case .idle: return "circle"
        case .ai: return "sparkles"
        }
    }

    /// Заливка кружка-значка.
    var fill: Color {
        switch self {
        case .done: return Theme.accent
        case .progress: return Theme.progressFill
        case .problem: return Theme.danger
        case .idle: return Theme.faint
        case .ai: return Theme.assistant
        }
    }

    /// Цвет слова.
    var ink: Color {
        switch self {
        case .done: return Theme.accent
        case .progress: return Theme.warning
        case .problem: return Theme.danger
        case .idle: return Theme.muted
        case .ai: return Theme.assistant
        }
    }
}

/// Кружок статуса со значком (на ярлыках комнат и в списках).
struct MaketStatusDot: View {
    let status: MaketStatus
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Circle().fill(status.fill)
            if status != .idle {
                Image(systemName: status.symbol)
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Ярлык статуса: значок и слово на светлой подложке своего цвета («✓ Готово», «◷ В работе», «! Проблема»).
struct MaketStatusPill: View {
    /// Русский ключ.
    let title: String
    let status: MaketStatus

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: status == .progress ? "clock" : (status == .idle ? "circle.dotted" : status.symbol))
                .font(.caption.weight(.heavy))
            Text(title.tr).font(.footnote.weight(.bold)).lineLimit(1)
        }
        .foregroundStyle(status.ink)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(status.fill.opacity(0.14), in: Capsule())
    }
}

// MARK: Полоска пути из шести шагов

struct MaketSegmentBar: View {
    /// Сколько шагов пройдено целиком.
    let done: Int
    /// Доля текущего шага 0…1.
    var current: Double = 0
    var count = 6

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track)
                        Capsule().fill(Theme.accent)
                            .frame(width: proxy.size.width * fill(index))
                    }
                }
                .frame(height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(format: "Шаг %lld из %lld".tr, min(done + 1, count), count)))
    }

    private func fill(_ index: Int) -> CGFloat {
        if index < done { return 1 }
        if index == done { return CGFloat(max(0, min(1, current))) }
        return 0
    }
}

// MARK: Кнопки «Макет»

/// Главная кнопка-капсула (зелёная) и запасная (гипс). Одна главная на экран.
struct MaketButton: View {
    /// Русский ключ.
    let title: String
    var icon: String? = nil
    var primary = true
    var fill = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.subheadline.weight(.bold)) }
                Text(title.tr).font(.headline).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(primary ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 20)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 52)
            .background {
                if primary {
                    Capsule().fill(Theme.accentGradient)
                        .shadow(color: Theme.accent.opacity(0.32), radius: 12, x: 0, y: 8)
                } else {
                    Capsule().fill(Theme.panelRaised)
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

// MARK: Ника

/// Место шара Ники внизу справа (раньше — капсула «Спросить Нику»). Капсулы и подписи больше нет: шар Ники один
/// на всех экранах (`NikaFloatingOrb` в окне помощника) и, пока его не двигали, встаёт сюда — над листом экрана.
struct NikaCapsule: View {
    var body: some View { NikaOrbSlot() }
}

// MARK: Шапка экранов объекта и комнаты

/// «‹  Квартира на Лесной ⌄  ···»: круглые кнопки по краям и капсула с названием и подписью.
struct MaketTopBar<Menu: View>: View {
    let title: String
    let subtitle: String
    var trailingSymbol = "ellipsis"
    /// Подпись под правой круглой кнопкой (например, «Выгрузка»); без неё — только значок.
    var trailingCaption: String? = nil
    /// Прямое действие правой кнопки вместо меню — когда пункт один и прятать его незачем.
    var trailingAction: (() -> Void)? = nil
    let back: () -> Void
    var titleAction: (() -> Void)? = nil
    @ViewBuilder var menu: () -> Menu

    var body: some View {
        HStack(spacing: 10) {
            round("chevron.left", label: "Назад", action: back)
            Button { titleAction?() } label: {
                VStack(spacing: 1) {
                    HStack(spacing: 5) {
                        Text(title).font(.headline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                        if titleAction != nil {
                            Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        }
                    }
                    Text(subtitle).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 52)
                .glassPanel(in: Capsule(), chip: true)
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(titleAction == nil)
            trailingControl
        }
    }

    /// Правая кнопка: меню «Ещё» или прямое действие; с подписью под кругом, если она задана.
    @ViewBuilder private var trailingControl: some View {
        let label: String = trailingCaption ?? "Ещё"
        if let trailingAction {
            Button { Haptics.tap(); trailingAction() } label: { trailingFace }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(Text(label.tr))
        } else {
            SwiftUI.Menu { menu() } label: { trailingFace }
                .accessibilityLabel(Text(label.tr))
        }
    }

    private var trailingFace: some View {
        VStack(spacing: 2) {
            Image(systemName: trailingSymbol)
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 48, height: 48)
                .glassPanel(in: Circle(), chip: true)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.75))
                .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
            if let trailingCaption {
                Text(trailingCaption.tr)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: 64)
                    .accessibilityHidden(true)
            }
        }
    }

    private func round(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol)
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 48, height: 48)
                .glassPanel(in: Circle(), chip: true)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.75))
                .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text(label.tr))
    }
}

// MARK: Сегменты «2D | 3D», «3D | Фото | Как станет»

struct MaketSegments<Value: Hashable>: View {
    @Binding var selection: Value
    /// (значение, русский ключ, значок)
    let items: [(Value, String, String?)]
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                let on = item.0 == selection
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { selection = item.0 }
                } label: {
                    HStack(spacing: 6) {
                        if let icon = item.2 { Image(systemName: icon).font(.subheadline.weight(.bold)) }
                        Text(item.1.tr).font(.headline.weight(.bold)).lineLimit(1)
                    }
                    .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background {
                        if on {
                            Capsule().fill(Theme.accentGradient)
                                .shadow(color: Theme.accent.opacity(0.3), radius: 8, x: 0, y: 4)
                                .matchedGeometryEffect(id: "seg", in: space)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .glassPanel(in: Capsule(), chip: true)
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
        .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }
}

// MARK: Столбик стеклянных кнопок над макетом

struct MaketToolItem: Identifiable {
    let id: String
    /// Русский ключ.
    let title: String
    let symbol: String
    let action: () -> Void
}

struct MaketToolColumn: View {
    let items: [MaketToolItem]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { Haptics.tap(); item.action() } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.symbol).font(.title3.weight(.medium))
                        Text(item.title.tr).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(Theme.ink)
                    .frame(width: 76, height: 70)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                if index < items.count - 1 {
                    Rectangle().fill(Theme.hairline).frame(width: 60, height: 0.75)
                }
            }
        }
        .padding(.vertical, 6)
        .glassSurface(in: Capsule())
    }
}

// MARK: Шторка снизу

/// Шторка: ручка сверху, скругление 30, тёплый белый (вечером — карточка), мягкая тень вверх.
struct MaketSheetSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .top)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                    .fill(Theme.sheet)
                    .shadow(color: Theme.raisedShadow, radius: 18, x: 0, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
            .overlay(alignment: .top) {
                Capsule().fill(Theme.track).frame(width: 40, height: 5).padding(.top, 6)
            }
    }
}

extension View {
    func maketSheet() -> some View { modifier(MaketSheetSurface()) }
}

/// Вкладка шторки: значок и подпись, выбранная — на мятной подложке.
struct MaketSheetTab: View {
    let title: String
    let symbol: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3.weight(.medium))
                Text(title.tr).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.accent : Theme.inkSecondary)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background {
                if on { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accentTint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Шесть кружков-этапов

struct MaketStageDots: View {
    let path: MaketPath
    @Binding var selected: MaketStage

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(MaketStage.allCases) { stage in
                Button { Haptics.selection(); withAnimation(.snappy) { selected = stage } } label: {
                    VStack(spacing: 6) {
                        dot(stage)
                        Text(stage.title.tr)
                            .font(.caption.weight(stage == selected ? .bold : .medium))
                            .foregroundStyle(stage == selected ? Theme.ink : Theme.muted)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .background(alignment: .top) {
                        if stage != MaketStage.allCases.last {
                            Rectangle().fill(path.isDone(stage) ? Theme.accent : Theme.track)
                                .frame(height: 2)
                                .offset(x: 30, y: 18)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(stage.title.tr))
                .accessibilityAddTraits(stage == selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func dot(_ stage: MaketStage) -> some View {
        let done = path.isDone(stage)
        let now = path.current == stage
        ZStack {
            if done {
                Circle().fill(Theme.accent)
                Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(Color.white)
            } else {
                Circle().fill(Theme.panel)
                Circle().strokeBorder(now ? Theme.accent : (stage.rawValue == (path.current?.rawValue ?? 9) - 1 ? Theme.progressFill : Theme.track), lineWidth: 2)
                Text(verbatim: "\(stage.number)").font(.footnote.weight(.bold))
                    .foregroundStyle(now ? Theme.accent : Theme.muted)
            }
        }
        .frame(width: 36, height: 36)
        .padding(3)
        .overlay {
            if stage == selected { Circle().strokeBorder(Theme.ink, lineWidth: 2.5) }
        }
    }
}

// MARK: - Этапы объекта

enum MaketStage: Int, CaseIterable, Identifiable, Hashable {
    case obmer, dizain, smeta, zakupka, remont, priemka

    var id: Int { rawValue }
    var number: Int { rawValue + 1 }

    /// Русский ключ.
    var title: String {
        switch self {
        case .obmer: return "Обмер"
        case .dizain: return "Дизайн"
        case .smeta: return "Смета"
        case .zakupka: return "Закупка"
        case .remont: return "Ремонт"
        case .priemka: return "Приёмка"
        }
    }

    var asset: String {
        switch self {
        case .obmer: return "i3d_tape"
        case .dizain: return "i3d_finish"
        case .smeta: return "i3d_estimate"
        case .zakupka: return "i3d_cart"
        case .remont: return "i3d_roller"
        case .priemka: return "i3d_acceptance"
        }
    }

    var symbol: String {
        switch self {
        case .obmer: return "ruler"
        case .dizain: return "sofa"
        case .smeta: return "doc.text"
        case .zakupka: return "cart"
        case .remont: return "paintroller"
        case .priemka: return "checkmark.shield"
        }
    }
}

/// Путь объекта из шести этапов — по тому, что реально лежит в объекте.
struct MaketPath: Equatable {
    var rooms = 0
    var area: Double = 0
    var designs = 0
    var planned: Double = 0
    var spent: Double = 0
    var itemsPlanned = 0
    var itemsBought = 0
    var tasks = 0
    var tasksDone = 0
    var milestonesDone: Set<String> = []
    /// Смета посчитана другим способом (документы, расчёты) — этап «Смета» пройден.
    var smetaElsewhere = false
    var designElsewhere = false

    init() {}

    init(plans: [FloorPlan], tasks list: [ProjectTask], milestones: [ProjectMilestone], budget: [ProjectBudgetItem]) {
        rooms = plans.count
        area = plans.reduce(0) { $0 + $1.area }
        designs = plans.filter { !$0.proposals.isEmpty }.count
        let included = budget.filter(\.included)
        planned = included.reduce(0) { $0 + $1.planned }
        spent = included.reduce(0) { $0 + $1.actual }
        itemsPlanned = included.filter { $0.planned > 0 }.count
        itemsBought = included.filter { $0.planned > 0 && $0.actual > 0 }.count
        tasks = list.count
        tasksDone = list.filter { $0.status == .done }.count
        milestonesDone = Set(milestones.filter(\.completed).map(\.id))
    }

    init(workspace: ProjectWorkspace) {
        self.init(plans: workspace.floorPlans, tasks: workspace.tasks, milestones: workspace.milestones, budget: workspace.budgetItems)
    }

    @MainActor static func active(_ store: AppStore) -> MaketPath {
        var path = MaketPath(plans: store.floorPlans, tasks: store.projectTasks, milestones: store.milestones, budget: store.budgetItems)
        let done = ProjectPath.done(store: store, links: ObjectLinks.shared, smeta: DocEstimateCenter.shared)
        path.smetaElsewhere = done.contains(.smeta)
        path.designElsewhere = done.contains(.design)
        return path
    }

    func isDone(_ stage: MaketStage) -> Bool {
        switch stage {
        case .obmer: return rooms > 0
        case .dizain: return designs > 0 || designElsewhere
        case .smeta: return planned > 0 || smetaElsewhere || milestonesDone.contains("estimate")
        case .zakupka:
            return milestonesDone.contains("contract") || (itemsPlanned > 0 && itemsBought >= itemsPlanned)
        case .remont:
            return milestonesDone.contains("work") || (tasks > 0 && tasksDone == tasks && milestonesDone.contains("acceptance"))
        case .priemka: return milestonesDone.contains("acceptance")
        }
    }

    /// Первый непройденный этап; nil — пройдены все.
    var current: MaketStage? { MaketStage.allCases.first { !isDone($0) } }

    /// Сколько этапов пройдено подряд с начала.
    var doneCount: Int { current?.rawValue ?? MaketStage.allCases.count }

    /// Доля этапа 0…1 (для полосок).
    func progress(_ stage: MaketStage) -> Double {
        if isDone(stage) { return 1 }
        switch stage {
        case .zakupka: return itemsPlanned > 0 ? Double(itemsBought) / Double(itemsPlanned) : 0
        case .remont: return tasks > 0 ? Double(tasksDone) / Double(tasks) : 0
        default: return 0
        }
    }

    var isEmpty: Bool { rooms == 0 && tasks == 0 && planned <= 0 && spent <= 0 && milestonesDone.isEmpty }

    /// Строка под названием этапа (уже переведённая).
    func detail(_ stage: MaketStage) -> String {
        switch stage {
        case .obmer:
            guard rooms > 0 else { return "Снимите комнаты камерой".tr }
            return String(format: "Комнат: %lld · %@".tr, rooms, Units.area(area, digits: 0))
        case .dizain:
            return designs > 0 ? String(format: "Дизайн готов в комнатах: %lld".tr, designs) : "Подберите стиль для комнат".tr
        case .smeta:
            return planned > 0 ? LiveHomeMoney.short(planned) : "Посчитайте по комнатам".tr
        case .zakupka:
            guard itemsPlanned > 0 else { return "Список покупок из сметы".tr }
            return String(format: "Куплено: %lld из %lld".tr, itemsBought, itemsPlanned)
        case .remont:
            guard tasks > 0 else { return "Задачи мастерам и фото работ".tr }
            return String(format: "%lld %% · задач готово: %lld из %lld".tr, Int((progress(.remont) * 100).rounded()), tasksDone, tasks)
        case .priemka:
            return isDone(.priemka) ? "Объект принят".tr : "Проверка по нормам и акт".tr
        }
    }

    /// «Ремонт · шаг 5 из 6» (переведено).
    var stepLine: String {
        guard let current else { return "Все этапы пройдены".tr }
        return String(format: "%@ · шаг %lld из %lld".tr, current.title.tr, current.number, MaketStage.allCases.count)
    }
}

// MARK: - Комнаты на макете

/// Статус комнаты на макете — из задач (как на прежнем герое): готово, в работе, снять трассы, не начато.
struct MaketRoomInfo: Identifiable, Equatable {
    let id: UUID
    /// Переведённое название.
    let name: String
    let area: Double
    let status: MaketStatus
    /// Русский ключ статуса: «готово», «в работе», «снять трассы», «не начато».
    let statusTitle: String

    @MainActor static func all(plans: [FloorPlan], tasks: [ProjectTask]) -> [MaketRoomInfo] {
        let rooms = plans.sorted { $0.createdAt < $1.createdAt }
        let bases = rooms.map { LiveHomeRooms.firstWord($0.name) }
        var counts: [String: Int] = [:]
        for base in bases where !base.isEmpty { counts[base, default: 0] += 1 }
        let texts = tasks.map { LiveHomeTaskText($0) }
        return rooms.enumerated().map { index, plan -> MaketRoomInfo in
            let base = bases[index]
            let full = plan.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let unique = !base.isEmpty && counts[base] == 1
            let matched = texts.filter { unique ? $0.mentions(base) : (full.count >= 3 && $0.text.contains(full)) }.map(\.task)
            let status = LiveHomeRooms.status(plan, tasks: matched)
            let pair: (MaketStatus, String)
            switch status {
            case .done: pair = (.done, "готово")
            case .inProgress: pair = (.progress, "в работе")
            case .needsScan: pair = (.problem, "снять трассы")
            case nil: pair = (.idle, "не начато")
            }
            return MaketRoomInfo(id: plan.id, name: plan.name.tr, area: plan.area, status: pair.0, statusTitle: pair.1)
        }
    }
}

/// Комнаты объекта в общих координатах: квартира со скана — как стоят на самом деле; отдельные комнаты — в ряд.
struct MaketLayout {
    struct Room: Identifiable {
        let id: UUID
        let name: String
        let outline: [PlanPoint]
        let label: PlanPoint
        let height: Double
    }

    let rooms: [Room]

    init(rooms: [Room]) { self.rooms = rooms }

    init(plans: [FloorPlan]) {
        var out: [Room] = []
        var placed = Set<UUID>()
        if let apartment = Apartment.group(plans).max(by: { $0.rooms.count < $1.rooms.count }), apartment.rooms.count > 1 {
            let level = apartment.levels.first ?? 0
            let layout = ApartmentLayout(apartment, level: level)
            for room in layout.rooms where room.plan.outline.count >= 3 {
                out.append(Room(id: room.id, name: room.name, outline: room.plan.outline, label: room.labelPoint,
                                height: room.plan.ceilingHeight))
                placed.insert(room.id)
            }
            // Другие этажи этого дома в ряд не выкладываем: макет — план одного этажа (первого), как на доске.
            for room in apartment.rooms { placed.insert(room.id) }
        }
        // Остальные комнаты — в ряд справа, с зазором.
        var cursor = out.flatMap(\.outline).map(\.x).max().map { $0 + 0.8 } ?? 0
        for plan in plans.sorted(by: { $0.createdAt < $1.createdAt }) where !placed.contains(plan.id) {
            let b = plan.bounds
            guard b.maxX - b.minX > 0.3, b.maxY - b.minY > 0.3 else { continue }
            let shift = PlanPoint(x: cursor - b.minX, y: -b.minY)
            let outline = plan.outline.map { $0 + shift }
            guard outline.count >= 3 else { continue }
            let center = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2) + shift
            out.append(Room(id: plan.id, name: plan.name, outline: outline, label: center, height: plan.ceilingHeight))
            cursor += (b.maxX - b.minX) + 0.8
        }
        rooms = out
    }

    var isEmpty: Bool { rooms.isEmpty }

    /// Площадь контура, м².
    static func area(_ outline: [PlanPoint]) -> Double {
        guard outline.count >= 3 else { return 0 }
        var total = 0.0
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            total += a.x * b.y - b.x * a.y
        }
        return abs(total) / 2
    }
}

/// Гипсовый макет квартиры: 3D — изометрия со стенами-«срезом» (видно мебель-места и пол), 2D — план сверху.
/// Ярлыки комнат со статусом; касание комнаты выделяет её. Поворот — ведите пальцем по 3D.
struct MaketModelView: View {
    let layout: MaketLayout
    var rooms: [MaketRoomInfo] = []
    var threeD = true
    @Binding var selected: UUID?
    /// Ярлыки над комнатами: свои (деньги, площадь) вместо статусов.
    var captions: [UUID: String] = [:]
    var showChips = true
    var compactChips = false
    /// Ярлыки только у этих комнат (карточка на главной); nil — у всех.
    var chipIDs: Set<UUID>? = nil
    /// false — макет только смотрят (карточка на главной): без касаний и поворота.
    var interactive = true
    /// Замечания на макете: красные номера с подписью.
    var pins: [MaketPin] = []
    /// Отступы, чтобы макет не прятался под шапку и шторку.
    var insets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)

    @State private var turn: Double = 0
    @GestureState private var dragTurn: Double = 0

    private var angle: Double { turn + dragTurn }

    var body: some View {
        GeometryReader { proxy in
            let frame = CGRect(x: insets.leading, y: insets.top,
                               width: max(10, proxy.size.width - insets.leading - insets.trailing),
                               height: max(10, proxy.size.height - insets.top - insets.bottom))
            let projection = MaketProjection(layout: layout, threeD: threeD, angle: angle, frame: frame)
            ZStack {
                Canvas { context, _ in draw(context, projection) }
                if showChips {
                    ForEach(visibleChips(projection)) { room in
                        chip(room, at: projection.point(room.label, z: 0))
                    }
                }
                ForEach(pins) { pin in
                    MaketPinView(pin: pin).position(projection.point(pin.point, z: 0))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                let hit = layout.rooms.last { projection.floorPath($0).contains(location) }
                Haptics.selection()
                withAnimation(.snappy) { selected = hit?.id == selected ? nil : hit?.id }
            }
            .gesture(rotate, including: threeD ? .all : .subviews)
            .allowsHitTesting(interactive)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(threeD ? "Макет квартиры в 3D" : "План квартиры"))
    }

    /// Ярлыки без наложений: выбранная комната первой, затем крупные; ярлык, который налез бы на уже
    /// поставленный, не показываем (а не сокращаем подпись).
    private func visibleChips(_ projection: MaketProjection) -> [MaketLayout.Room] {
        let candidates = layout.rooms.filter { (chipIDs?.contains($0.id) ?? true) || $0.id == selected }
        let ordered = candidates.sorted { a, b in
            if a.id == selected { return true }
            if b.id == selected { return false }
            return MaketLayout.area(a.outline) > MaketLayout.area(b.outline)
        }
        var taken: [CGRect] = []
        var out: [MaketLayout.Room] = []
        for room in ordered {
            let name = captions[room.id] ?? rooms.first { $0.id == room.id }?.name ?? room.name.tr
            let width = CGFloat(name.count) * (compactChips ? 7.2 : 8.6) + (compactChips ? 44 : 54)
            let height: CGFloat = (compactChips ? 30 : 36) + (threeD ? 0 : 12)
            let at = projection.point(room.label, z: 0)
            let rect = CGRect(x: at.x - width / 2, y: at.y - (compactChips ? 22 : 30) - height, width: width, height: height + 14)
                .insetBy(dx: -3, dy: -2)
            if taken.contains(where: { $0.intersects(rect) }) { continue }
            taken.append(rect)
            out.append(room)
        }
        return out
    }

    private var rotate: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dragTurn) { value, state, _ in state = Double(value.translation.width) / 180 }
            .onEnded { value in turn += Double(value.translation.width) / 180 }
    }

    private func draw(_ context: GraphicsContext, _ p: MaketProjection) {
        // Тень под макетом.
        if threeD, let bounds = p.footprint {
            context.fill(Path(ellipseIn: bounds.insetBy(dx: -18, dy: -6).offsetBy(dx: 0, dy: 16)),
                         with: .color(Theme.Model.shadow.opacity(0.5)))
        }
        // Полы.
        for room in layout.rooms {
            let path = p.floorPath(room)
            let on = room.id == selected
            context.fill(path, with: .color(on ? Theme.Model.floorSelected : Theme.Model.floor))
            if !threeD {
                context.stroke(path, with: .color(Theme.Model.cable.opacity(0.85)), lineWidth: 3.2)
            }
        }
        guard threeD else {
            drawDimensions(context, p)
            return
        }
        // Стены: от дальних к ближним.
        var faces: [(depth: Double, path: Path, lit: Bool, top: Path)] = []
        for room in layout.rooms {
            let h = min(room.height, 3) * 0.8
            let pts = room.outline
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                var face = Path()
                face.move(to: p.point(a, z: 0)); face.addLine(to: p.point(b, z: 0))
                face.addLine(to: p.point(b, z: h)); face.addLine(to: p.point(a, z: h)); face.closeSubpath()
                var top = Path()
                top.move(to: p.point(a, z: h)); top.addLine(to: p.point(b, z: h))
                let mid = PlanPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let dir = p.rotated(b) - p.rotated(a)
                faces.append((p.depth(mid), face, abs(dir.x) >= abs(dir.y), top))
            }
        }
        for face in faces.sorted(by: { $0.depth < $1.depth }) {
            context.fill(face.path, with: .color(face.lit ? Theme.Model.wallLit : Theme.Model.wallShade))
            context.stroke(face.path, with: .color(Theme.Model.edge), lineWidth: 0.6)
            context.stroke(face.top, with: .color(Theme.Model.wallTop), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            context.stroke(face.top, with: .color(Theme.Model.edge), lineWidth: 0.5)
        }
    }

    /// Размеры плана (2D): общая ширина сверху и длина слева — тонкие линии с засечками и подписью в метрах.
    private func drawDimensions(_ context: GraphicsContext, _ p: MaketProjection) {
        let all = layout.rooms.flatMap(\.outline)
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max(), maxX - minX > 0.5, maxY - minY > 0.5 else { return }
        let a = p.point(PlanPoint(x: minX, y: minY), z: 0)
        let b = p.point(PlanPoint(x: maxX, y: minY), z: 0)
        let c = p.point(PlanPoint(x: minX, y: maxY), z: 0)
        let color = Theme.Model.cable.opacity(0.7)
        var top = Path()
        top.move(to: CGPoint(x: a.x, y: a.y - 18)); top.addLine(to: CGPoint(x: b.x, y: b.y - 18))
        top.move(to: CGPoint(x: a.x, y: a.y - 24)); top.addLine(to: CGPoint(x: a.x, y: a.y - 12))
        top.move(to: CGPoint(x: b.x, y: b.y - 24)); top.addLine(to: CGPoint(x: b.x, y: b.y - 12))
        context.stroke(top, with: .color(color), lineWidth: 1)
        var left = Path()
        left.move(to: CGPoint(x: a.x - 18, y: a.y)); left.addLine(to: CGPoint(x: c.x - 18, y: c.y))
        left.move(to: CGPoint(x: a.x - 24, y: a.y)); left.addLine(to: CGPoint(x: a.x - 12, y: a.y))
        left.move(to: CGPoint(x: c.x - 24, y: c.y)); left.addLine(to: CGPoint(x: c.x - 12, y: c.y))
        context.stroke(left, with: .color(color), lineWidth: 1)
        let width = Text(Units.length(maxX - minX, digits: 1)).font(.caption2.weight(.semibold)).foregroundColor(Theme.muted)
        let depth = Text(Units.length(maxY - minY, digits: 1)).font(.caption2.weight(.semibold)).foregroundColor(Theme.muted)
        let topMid = CGPoint(x: (a.x + b.x) / 2, y: a.y - 18)
        context.fill(Path(roundedRect: CGRect(x: topMid.x - 26, y: topMid.y - 8, width: 52, height: 16), cornerRadius: 4), with: .color(Theme.background))
        context.draw(width, at: topMid)
        var rotated = context
        let leftMid = CGPoint(x: a.x - 18, y: (a.y + c.y) / 2)
        rotated.translateBy(x: leftMid.x, y: leftMid.y)
        rotated.rotate(by: .degrees(-90))
        rotated.fill(Path(roundedRect: CGRect(x: -26, y: -8, width: 52, height: 16), cornerRadius: 4), with: .color(Theme.background))
        rotated.draw(depth, at: .zero)
    }

    @ViewBuilder private func chip(_ room: MaketLayout.Room, at point: CGPoint) -> some View {
        let info = rooms.first { $0.id == room.id }
        let on = selected == room.id
        let dimmed = selected != nil && !on
        let status = info?.status ?? .idle
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if captions[room.id] == nil { MaketStatusDot(status: status, size: compactChips ? 18 : 22) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(captions[room.id] ?? info?.name ?? room.name.tr)
                        .font((compactChips ? Font.caption : Font.subheadline).weight(.bold))
                        .foregroundStyle(on ? Theme.onSelectedChip : Theme.Day.ink)
                        .lineLimit(1)
                    // На плане (2D) — площадь под названием, как на макете.
                    if !threeD && captions[room.id] == nil {
                        Text(Units.area(MaketLayout.area(room.outline), digits: 1))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(on ? Theme.onSelectedChip.opacity(0.8) : Theme.Day.muted)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.leading, captions[room.id] == nil ? 5 : 12).padding(.trailing, 12)
            .frame(minHeight: compactChips ? 28 : 34)
            .background(on ? Theme.selectedChip : Color.white, in: Capsule())
            .shadow(color: Theme.Model.shadow, radius: 6, x: 0, y: 3)
            Rectangle().fill(Color.white).frame(width: 2, height: compactChips ? 10 : 16)
            Circle().fill(status.fill).frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
        }
        .opacity(dimmed ? 0.45 : 1)
        .fixedSize()
        .position(x: point.x, y: point.y - (compactChips ? 22 : 30))
        .onTapGesture {
            Haptics.selection()
            withAnimation(.snappy) { selected = on ? nil : room.id }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: (info?.name ?? room.name.tr) + (info.map { ", " + $0.statusTitle.tr } ?? "")))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Проекция плана на экран: изометрия 3/4 сверху (3D) или вид сверху (2D), вписанная в рамку.
struct MaketProjection {
    let threeD: Bool
    let angle: Double
    let center: PlanPoint
    private var scale: CGFloat = 1
    private var offset: CGPoint = .zero
    private(set) var footprint: CGRect?

    init(layout: MaketLayout, threeD: Bool, angle: Double, frame: CGRect) {
        self.threeD = threeD
        self.angle = threeD ? angle : 0
        let all = layout.rooms.flatMap(\.outline)
        let xs = all.map(\.x), ys = all.map(\.y)
        center = PlanPoint(x: ((xs.min() ?? 0) + (xs.max() ?? 1)) / 2, y: ((ys.min() ?? 0) + (ys.max() ?? 1)) / 2)
        var raw: [CGPoint] = []
        for room in layout.rooms {
            let h = min(room.height, 3) * 0.8
            for point in room.outline {
                raw.append(project(point, z: 0))
                if threeD { raw.append(project(point, z: h)) }
            }
        }
        guard let minX = raw.map(\.x).min(), let maxX = raw.map(\.x).max(),
              let minY = raw.map(\.y).min(), let maxY = raw.map(\.y).max() else { return }
        let width = max(maxX - minX, 0.5), height = max(maxY - minY, 0.5)
        // Место под ярлыки сверху.
        let room = frame.inset(by: UIEdgeInsets(top: 44, left: 8, bottom: 8, right: 8))
        scale = min(room.width / width, room.height / height, 120)
        offset = CGPoint(x: room.midX - (minX + maxX) / 2 * scale, y: room.midY - (minY + maxY) / 2 * scale)
        let floor = layout.rooms.flatMap(\.outline).map { point($0, z: 0) }
        if let fx = floor.map(\.x).min(), let gx = floor.map(\.x).max(), let fy = floor.map(\.y).min(), let gy = floor.map(\.y).max() {
            footprint = CGRect(x: fx, y: gy - (gy - fy) * 0.25, width: gx - fx, height: (gy - fy) * 0.25)
        }
    }

    /// Точка плана, повёрнутая вокруг центра макета.
    func rotated(_ p: PlanPoint) -> PlanPoint {
        let dx = p.x - center.x, dy = p.y - center.y
        let c = cos(angle), s = sin(angle)
        return PlanPoint(x: dx * c - dy * s, y: dx * s + dy * c)
    }

    private func project(_ p: PlanPoint, z: Double) -> CGPoint {
        let r = rotated(p)
        if threeD {
            let u = (r.x - r.y) * 0.866
            // Изометрия ~40° сверху: высота стен видна, пол не сплющен в полоску.
            let v = (r.x + r.y) * 0.58 - z * 0.95
            return CGPoint(x: u, y: v)
        }
        return CGPoint(x: r.x, y: r.y)
    }

    func point(_ p: PlanPoint, z: Double) -> CGPoint {
        let raw = project(p, z: z)
        return CGPoint(x: raw.x * scale + offset.x, y: raw.y * scale + offset.y)
    }

    /// Глубина для порядка рисования: больше — ближе к зрителю.
    func depth(_ p: PlanPoint) -> Double {
        let r = rotated(p)
        return r.x + r.y
    }

    func floorPath(_ room: MaketLayout.Room) -> Path {
        var path = Path()
        guard let first = room.outline.first else { return path }
        path.move(to: point(first, z: 0))
        for p in room.outline.dropFirst() { path.addLine(to: point(p, z: 0)) }
        path.closeSubpath()
        return path
    }
}

// MARK: - Карточка-строка «Макет»

/// Строка списка: иконка на гипсе, заголовок, подпись и что-то справа.
struct MaketRow<Trailing: View>: View {
    let asset: String
    var symbol = "square"
    let title: String
    let subtitle: String
    var iconSize: CGFloat = 52
    var clip: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            MaketIcon(asset: asset, symbol: symbol, size: iconSize, clip: clip)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: - Пример «Дом в соснах»

/// Пример «Дом в соснах»: открыть готовый объект — всё можно нажимать, ничего не сломается.
@MainActor enum MaketDemo {
    static func open() {
        AssistantBus.shared.openStudio(demo: true, mode: .inside)
    }
}

// MARK: - Замечания на макете

struct MaketPin: Identifiable {
    let id: Int
    let point: PlanPoint
    /// Уже переведённая подпись.
    let title: String
}

/// Красный номер с подписью над точкой на полу.
struct MaketPinView: View {
    let pin: MaketPin

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(verbatim: "\(pin.id)").font(.caption.weight(.heavy)).foregroundStyle(Color.white)
                    .frame(width: 22, height: 22).background(Theme.danger, in: Circle())
                Text(pin.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.Day.ink).lineLimit(1)
            }
            .padding(.leading, 5).padding(.trailing, 12)
            .frame(minHeight: 32)
            .background(Color.white, in: Capsule())
            .shadow(color: Theme.Model.shadow, radius: 6, x: 0, y: 3)
            Rectangle().fill(Color.white).frame(width: 2, height: 14)
            Circle().fill(Theme.danger).frame(width: 10, height: 10).overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
        }
        .fixedSize()
        .offset(y: -28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(pin.id). " + pin.title))
    }
}

/// Стены комнаты: стороны контура пола с буквами «Стена А», «Стена Б»…
enum MaketWalls {
    static func letter(_ index: Int) -> String {
        let ru = ["А", "Б", "В", "Г", "Д", "Е", "Ж", "З", "И", "К", "Л", "М", "Н", "О", "П", "Р"]
        let en = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P"]
        let list = AppLanguage.isRussian ? ru : en
        return index >= 0 && index < list.count ? list[index] : "\(index + 1)"
    }

    /// «Стена Б» (переведено).
    static func title(_ index: Int) -> String { String(format: "Стена %@".tr, letter(index)) }

    /// «Стена Б · 3,20 м» — одно имя стены для мастера, примерки и правки плана.
    static func title(_ index: Int, length: Double) -> String { title(index) + " · " + Units.length(length) }

    /// Стороны контура: начало, конец, длина.
    static func sides(_ plan: FloorPlan) -> [(a: PlanPoint, b: PlanPoint, length: Double)] {
        let outline = plan.outline
        guard outline.count >= 3 else { return [] }
        return outline.indices.map { i -> (a: PlanPoint, b: PlanPoint, length: Double) in
            let a = outline[i], b = outline[(i + 1) % outline.count]
            return (a, b, a.distance(to: b))
        }
    }
}

extension MaketRoomInfo {
    /// Задачи комнаты: в тексте задачи упомянута комната (как у статусов на макете).
    static func tasks(of planID: UUID, plans: [FloorPlan], tasks: [ProjectTask]) -> [ProjectTask] {
        let rooms = plans.sorted { $0.createdAt < $1.createdAt }
        guard let plan = rooms.first(where: { $0.id == planID }) else { return [] }
        let bases = rooms.map { LiveHomeRooms.firstWord($0.name) }
        var counts: [String: Int] = [:]
        for base in bases where !base.isEmpty { counts[base, default: 0] += 1 }
        let base = LiveHomeRooms.firstWord(plan.name)
        let full = plan.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let unique = !base.isEmpty && counts[base] == 1
        return tasks.map { LiveHomeTaskText($0) }
            .filter { unique ? $0.mentions(base) : (full.count >= 3 && $0.text.contains(full)) }
            .map(\.task)
    }
}

/// Место шара Ники в ряду плавающих кнопок действий: пустое, 54 pt. Сам шар один — в окне помощника; пока его не
/// двигали, он встаёт сюда, рядом с кнопками, а не на них.
struct NikaOrbButton: View {
    var body: some View { NikaOrbSlot() }
}

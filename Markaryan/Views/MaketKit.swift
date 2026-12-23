import SwiftUI
import UIKit

// MARK: - Общие детали экранов объекта, комнаты и списков
// Вид «Площадка»: бетон, белые карточки, графитовые плашки и один жёлтый. Цвета — только токены `Theme`
// (Core/Brand.swift), поэтому всё само переключается «День» ⇄ «Вечер».

// MARK: Значки

/// Значок функции: ролик функции (живой); нет ролика — чёрный значок на светлой плитке.
struct MaketIcon: View {
    /// Имя картинки прежнего набора `i3d_…` или `glass-…`: по нему находится ролик.
    let asset: String
    var symbol = "square.grid.2x2"
    var size: CGFloat = 56
    /// Ролик `shelf-<clip>` явно — когда у функции свой ролик, а не тот, что у картинки.
    var clip: String? = nil

    private var name: String? {
        if let clip, MaketShelfClip.exists(clip) { return clip }
        return GlassIcon.name(forAsset: asset).flatMap { MaketShelfClip.forGlass($0) }
    }

    var body: some View {
        if let name {
            MaketShelfClipIcon(name: name, size: size, playing: true)
        } else {
            GradientIconTile(symbol, size: size)
        }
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
        case .done: return Theme.success
        case .progress, .ai: return Theme.fill
        case .problem: return Theme.danger
        case .idle: return Theme.faint
        }
    }

    /// Значок на заливке `fill`.
    var onFill: Color {
        switch self {
        case .progress, .ai: return Theme.onAccent
        case .done, .problem, .idle: return Theme.onStatus
        }
    }

    /// Цвет слова.
    var ink: Color {
        switch self {
        case .done: return Theme.success
        case .progress: return Theme.warning
        case .problem: return Theme.danger
        case .idle: return Theme.muted
        case .ai: return Theme.accentDeep
        }
    }

    /// Подложка ярлыка.
    var plate: Color {
        switch self {
        case .done: return Theme.successTint
        case .progress: return Theme.warningTint
        case .problem: return Theme.dangerTint
        case .idle: return Theme.panelRaised
        case .ai: return Theme.accentTint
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
                    .foregroundStyle(status.onFill)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Ярлык статуса: значок и слово на подложке своего цвета («✓ Готово», «◷ В работе», «! Проблема»).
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
        .background(status.plate, in: MaketPlate(limit: Theme.Radius.tag))
    }
}

// MARK: Полоска пути из шести этапов

// MARK: Кнопки

/// Кнопка экрана: главная — жёлтая, запасная — белая с графитовой линией. Одна главная на экран.
/// `fill` — во всю ширину (60 pt), иначе — по надписи (56 pt, в строке).
struct MaketButton: View {
    /// Русский ключ.
    let title: String
    var icon: String? = nil
    var primary = true
    var fill = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            MaketButtonFace(title: title, icon: icon, kind: primary ? .primary : .second, wide: fill)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

// MARK: Ника

/// Место шара Ники внизу справа (раньше — капсула «Спросить Нику»). Капсулы и подписи больше нет: шар Ники один
/// на всех экранах (`NikaFloatingOrb` в окне помощника) и, пока его не двигали, встаёт сюда — над листом экрана.
struct NikaCapsule: View {
    var body: some View { NikaOrbSlot() }
}

// MARK: Шапка экранов объекта и комнаты

/// Шапка внутреннего экрана: «‹», по центру название со стрелкой («Гостиная · 18,4 м² ⌄») и подпись, справа «Ещё».
/// «Назад» — круг 44, «Ещё» — капсула той же высоты, как системные кнопки iOS 26; название — прямо на фоне, без плашки.
struct MaketTopBar<Menu: View>: View {
    let title: String
    let subtitle: String
    var trailingSymbol = "ellipsis"
    /// Слово на правой кнопке («Отправить»); без него — «Ещё».
    var trailingCaption: String? = nil
    /// Прямое действие правой кнопки вместо меню — когда пункт один и прятать его незачем.
    var trailingAction: (() -> Void)? = nil
    let back: () -> Void
    var titleAction: (() -> Void)? = nil
    @ViewBuilder var menu: () -> Menu

    var body: some View {
        MaketTopBarLayout(gap: 8) {
            CircleGlassButton("chevron.left", label: "Назад", action: back)
            Button { titleAction?() } label: { titleFace }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(titleAction == nil)
            trailingControl
        }
        .frame(minHeight: 54)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var titleFace: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(title).maketFont(21, .black, relativeTo: .title3).tracking(-0.6).foregroundStyle(Theme.ink)
                if titleAction != nil {
                    Image(systemName: "chevron.down").font(.subheadline.weight(.black)).foregroundStyle(Theme.ink)
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    /// Правая кнопка: меню «Ещё» или прямое действие.
    @ViewBuilder private var trailingControl: some View {
        if let trailingAction {
            Button { Haptics.tap(); trailingAction() } label: { trailingFace }
                .buttonStyle(PressScaleStyle(scale: 0.94))
        } else if Menu.self == EmptyView.self {
            // Дел справа нет — и пустой кнопки «Ещё» нет.
            Color.clear.frame(width: 48, height: 48).accessibilityHidden(true)
        } else {
            SwiftUI.Menu { menu() } label: { trailingFace }
        }
    }

    private var trailingFace: some View {
        Text((trailingCaption ?? "Ещё").tr)
            .font(.callout.weight(.heavy))
            .maketHeaderPill()
            .fixedSize()
    }
}

/// Шапка: кнопки по краям, название — по центру экрана, а не между кнопками (справа слово, слева значок — середина между ними
/// сдвинута). Не помещается — прижимается к свободной стороне и сжимается; место считает `HeaderRow`.
private struct MaketTopBarLayout: Layout {
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes: [CGSize] = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        let wide = sizes.map(\.width).reduce(0, +) + gap * 2
        return CGSize(width: proposal.width ?? wide, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else {
            for view in subviews { view.place(at: bounds.origin, proposal: proposal) }
            return
        }
        let left = subviews[0].sizeThatFits(.unspecified).width
        let right = subviews[2].sizeThatFits(.unspecified).width
        let ideal = subviews[1].sizeThatFits(.unspecified).width
        let title = HeaderRow.title(ideal: ideal, total: bounds.width, left: left, right: right, gap: gap)
        let height = bounds.height
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.minX + title.x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: title.width, height: height))
    }
}

// MARK: Сегменты «2D | 3D», «3D | Фото | Как станет»

/// Графитовая плашка с сегментами; выбранный — жёлтый с чёрным. `fill` — во всю ширину (вкладки страницы комнаты).
struct MaketSegments<Value: Hashable>: View {
    @Binding var selection: Value
    /// (значение, русский ключ, значок)
    let items: [(Value, String, String?)]
    var fill = false
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                segment(item.0, title: item.1, icon: item.2)
            }
        }
        .padding(5)
        .background(Theme.bar, in: MaketPlate(limit: 15))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func segment(_ value: Value, title: String, icon: String?) -> some View {
        let on = value == selection
        return Button {
            Haptics.selection()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { selection = value }
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.subheadline.weight(.bold)) }
                Text(title.tr).font((fill ? Font.subheadline : Font.callout).weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.onBar)
            .padding(.horizontal, fill ? 4 : 16)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 44)
            .background {
                if on {
                    MaketPlate(limit: 11).fill(Theme.fill).matchedGeometryEffect(id: "seg", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Столбик кнопок над макетом

struct MaketToolItem: Identifiable {
    let id: String
    /// Русский ключ.
    let title: String
    let symbol: String
    let action: () -> Void
}

/// Столбик инструментов справа над макетом: белая плашка, значок и подпись 13, каждая кнопка 82×66.
struct MaketToolColumn: View {
    let items: [MaketToolItem]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                Button { Haptics.tap(); item.action() } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(.system(size: 21, weight: .semibold)).frame(height: 25)
                        Text(item.title.tr).maketFont(13, .bold, relativeTo: .footnote).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(Theme.ink)
                    .frame(width: 82, height: 66)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
            }
        }
        .padding(.vertical, 6)
        .softCard(raised: true)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

// MARK: Лист снизу

/// Лист снизу на экранах объекта и комнаты: карточка со скруглением 22 и ручкой сверху.
struct MaketSheetSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.top, 14)
            .frame(maxWidth: .infinity, alignment: .top)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.sheet, topTrailingRadius: Theme.Radius.sheet, style: .continuous)
                    .fill(Theme.sheet)
                    .shadow(color: Theme.raisedShadowTight, radius: 6, x: 0, y: -2)
                    .ignoresSafeArea(edges: .bottom)
            }
            .overlay(alignment: .top) {
                MaketPlate().fill(Theme.faint.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 6)
            }
    }
}

extension View {
    func maketSheet() -> some View { modifier(MaketSheetSurface()) }
}

/// Вкладка листа: значок и подпись, выбранная — жёлтая с чёрным.
struct MaketSheetTab: View {
    let title: String
    let symbol: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 21, weight: .semibold)).frame(height: 25)
                Text(title.tr).maketFont(13, .bold, relativeTo: .footnote).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.inkSecondary)
            .frame(maxWidth: .infinity, minHeight: 62)
            .background {
                if on { MaketPlate().fill(Theme.fill) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Шесть плиток-этапов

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
                            .font(.footnote.weight(stage == selected ? .heavy : .semibold))
                            .foregroundStyle(stage == selected ? Theme.ink : Theme.muted)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .background(alignment: .top) {
                        if stage != MaketStage.allCases.last {
                            Rectangle().fill(path.isDone(stage) ? Theme.fill : Theme.track)
                                .frame(height: 3)
                                .offset(x: 30, y: 19)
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
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ZStack {
            if done {
                shape.fill(Theme.fill)
                Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
            } else {
                shape.fill(Theme.panel)
                shape.strokeBorder(now ? Theme.accent : Theme.stroke, lineWidth: now ? 2 : 1)
                Text(verbatim: "\(stage.number)").font(.subheadline.weight(.heavy))
                    .foregroundStyle(now ? Theme.accent : Theme.muted)
            }
        }
        .frame(width: 36, height: 36)
        .padding(3)
        .overlay {
            if stage == selected { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.ink, lineWidth: 2.5) }
        }
    }
}

// MARK: - Комнаты на макете

/// Статус комнаты на макете — из задач, графика и актов (Core/RoomWorkState.swift): не начато, в работе, готово, принята.
struct MaketRoomInfo: Identifiable, Equatable {
    let id: UUID
    /// Переведённое название.
    let name: String
    let area: Double
    let status: MaketStatus
    /// Русский ключ статуса: «готово», «в работе», «не начато», «принята».
    let statusTitle: String

    @MainActor static func all(plans: [FloorPlan], tasks: [ProjectTask], works: ObjectWorks? = nil) -> [MaketRoomInfo] {
        let states = RoomWorkState.all(plans: plans, tasks: tasks, works: works)
        return plans.sorted { $0.createdAt < $1.createdAt }.map { plan -> MaketRoomInfo in
            let state = states[plan.id] ?? .notStarted
            return MaketRoomInfo(id: plan.id, name: plan.name.tr, area: plan.area, status: MaketStatus(state), statusTitle: state.title)
        }
    }
}

extension MaketStatus {
    init(_ state: RoomWorkState) {
        switch state {
        case .notStarted: self = .idle
        case .inProgress: self = .progress
        case .done, .accepted: self = .done
        }
    }
}

// MARK: - Карточка-строка «Макет»

/// Строка списка: ролик функции, заголовок, подпись и что-то справа.
struct MaketRow<Trailing: View>: View {
    let asset: String
    var symbol = "square"
    let title: String
    let subtitle: String
    var iconSize: CGFloat = 58
    var clip: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            MaketIcon(asset: asset, symbol: symbol, size: iconSize, clip: clip)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(2)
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
                Text(verbatim: "\(pin.id)").font(.footnote.weight(.heavy)).foregroundStyle(Color.white)
                    .frame(width: 24, height: 24).background(Theme.Day.danger, in: MaketPlate(limit: 7))
                Text(pin.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.Day.ink).lineLimit(1)
            }
            .padding(.leading, 5).padding(.trailing, 12)
            .frame(minHeight: 32)
            .background(Color.white, in: MaketPlate(limit: 10))
            .shadow(color: Theme.Model.shadow, radius: 5, x: 0, y: 2)
            Rectangle().fill(Color.white).frame(width: 2, height: 14)
            Circle().fill(Theme.Day.danger).frame(width: 10, height: 10).overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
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

    /// Стена редактора («Стена А · 3,20 м»); перегородка внутри комнаты буквы не имеет.
    static func title(_ wall: WallSide, names: WallNames) -> String {
        names.side(wall.number).map { title($0, length: wall.length) } ?? "Перегородка".tr + " · " + Units.length(wall.length)
    }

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
    /// Задачи комнаты: привязанные к ней и те, где она названа словами (как у статусов на макете).
    static func tasks(of planID: UUID, plans: [FloorPlan], tasks: [ProjectTask]) -> [ProjectTask] {
        RoomTasks.tasks(of: planID, plans: plans, tasks: tasks)
    }
}

extension WallNames {
    /// «Стена А» по номеру из разбора скана; перегородка внутри комнаты буквы не имеет.
    func name(_ number: Int) -> String { side(number).map(MaketWalls.title) ?? "Перегородка".tr }

    func title(_ wall: WallSide) -> String { MaketWalls.title(wall, names: self) }

    /// Метка в кружке на плане: буква стены, у перегородки — первая буква слова.
    func mark(_ number: Int) -> String { side(number).map(MaketWalls.letter) ?? String("Перегородка".tr.prefix(1)) }
}

/// Место шара Ники в ряду плавающих кнопок действий: пустое, 54 pt. Сам шар один — в окне помощника; пока его не
/// двигали, он встаёт сюда, рядом с кнопками, а не на них.
struct NikaOrbButton: View {
    var body: some View { NikaOrbSlot() }
}

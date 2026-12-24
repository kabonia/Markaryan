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
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(status.onFill)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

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

// MARK: Шапка экранов объекта и комнаты

/// Шапка внутреннего экрана: «‹», по центру название со стрелкой («Гостиная · 18,4 м² ⌄») и подпись, справа «Ещё».
/// «Назад» — круг 44, «Ещё» — капсула той же высоты, как системные кнопки iOS 26; название — прямо на фоне, без плашки.
/// Стоит там же, где системная шапка: сразу под строкой состояния, в листе — ниже его ручки. Своих отступов сверху экран не
/// добавляет; над прокруткой её ставит `maketHeader`.
struct MaketTopBar<Menu: View>: View {
    let title: String
    let subtitle: String
    var trailingSymbol = "ellipsis"
    /// Слово на правой кнопке («Отправить»); без него — «Ещё».
    var trailingCaption: String? = nil
    /// Прямое действие правой кнопки вместо меню — когда пункт один и прятать его незачем.
    var trailingAction: (() -> Void)? = nil
    /// Название — плашкой по центру: «Гостиная 18,0 м² ⌄».
    var centered = false
    let back: () -> Void
    var titleAction: (() -> Void)? = nil
    @ViewBuilder var menu: () -> Menu
    @State private var inSheet = false
    @Environment(\.openIntro) private var openIntro

    var body: some View {
        HStack(spacing: 12) {
            CircleGlassButton("chevron.left", label: "Назад", action: back)
            titleControl.frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
            trailingControl
        }
        .frame(minHeight: MaketRound.side)
        .padding(.top, inSheet ? 16 : 0)
        .background { SheetProbe { inSheet = $0 }.accessibilityHidden(true) }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Название с ⌄ нажимается, без неё — просто заголовок.
    @ViewBuilder private var titleControl: some View {
        if let titleAction {
            Button { Haptics.tap(); titleAction() } label: { titleFace }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            titleFace.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private var titleFace: some View {
        if centered { plate } else { words }
    }

    private var plate: some View {
        HStack(spacing: 7) {
            Text(title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted) }
            if titleAction != nil { Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary) }
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, 18).frame(minHeight: MaketRound.side)
        .background(Theme.panel, in: Capsule())
        .contentShape(Capsule())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(title).maketFont(20, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.ink)
                if titleAction != nil {
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(minHeight: MaketRound.side)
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
            SwiftUI.Menu {
                menu()
                if let openIntro { Button { openIntro() } label: { Label("Как работает", systemImage: "questionmark.circle") } }
            } label: { trailingFace }
        }
    }

    @ViewBuilder private var trailingFace: some View {
        if let trailingCaption, trailingCaption != "Ещё" {
            Text(trailingCaption.tr).font(.callout.weight(.semibold)).maketHeaderPill().fixedSize()
        } else {
            Image(systemName: trailingSymbol).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                .frame(width: MaketRound.side, height: MaketRound.side)
                .background(Theme.panel, in: Circle())
                .contentShape(Circle())
                .accessibilityLabel(Text("Ещё"))
        }
    }
}

/// «Ещё» в системной полосе — словом, как в своих шапках, а не значком с точками.
struct MaketMoreLabel: View {
    var body: some View { Text("Ещё").font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).frame(minWidth: 44, minHeight: 44) }
}

extension View {
    /// Шапка страницы над прокруткой: «Назад» и «Ещё» всегда под рукой, содержимое уезжает под неё. Ставится на саму
    /// прокрутку: `ScrollView { … }.maketHeader { MaketTopBar(…) }`.
    func maketHeader<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            bar()
                .padding(.horizontal, 16).padding(.bottom, 8)
                .readableWidth()
                .background { Theme.background.ignoresSafeArea(edges: .top) }
        }
    }
}

/// Стоит ли вид в листе: безопасной зоны сверху там нет, и шапке нужен свой отступ.
private struct SheetProbe: UIViewRepresentable {
    let found: (Bool) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.found = found
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.found = found }

    final class ProbeView: UIView {
        var found: (Bool) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            let sheet = isInSheet
            DispatchQueue.main.async { [weak self] in self?.found(sheet) }
        }

        private var isInSheet: Bool {
            var step: UIResponder? = self
            while let now = step, !(now is UIViewController) { step = now.next }
            guard var top = step as? UIViewController else { return false }
            while let parent = top.parent { top = parent }
            guard top.presentingViewController != nil else { return false }
            return top.modalPresentationStyle == .pageSheet || top.modalPresentationStyle == .formSheet
        }
    }
}

/// Сегменты во всю ширину: поровну, пока каждое слово помещается; иначе длинному — больше места (`SegmentWidths`).
struct SegmentRow: Layout {
    var gap: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes: [CGSize] = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        let ideal = sizes.map(\.width).reduce(0, +) + gap * CGFloat(max(0, sizes.count - 1))
        return CGSize(width: proposal.width ?? ideal, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ideals: [CGFloat] = subviews.map { $0.sizeThatFits(.unspecified).width }
        let widths = SegmentWidths.split(ideals, total: bounds.width - gap * CGFloat(max(0, ideals.count - 1)))
        var x = bounds.minX
        for (view, width) in zip(subviews, widths) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + gap
        }
    }
}

// MARK: Сегменты «2D | 3D», «3D | Фото | Как станет»

/// Дорожка с сегментами; выбранный — светлая плашка с чёрным. `fill` — во всю ширину (вкладки страницы комнаты): место
/// делится по длине слов, размер букв у всех сегментов один.
struct MaketSegments<Value: Hashable>: View {
    @Binding var selection: Value
    /// (значение, русский ключ, значок)
    let items: [(Value, String, String?)]
    var fill = false
    @Namespace private var space

    var body: some View {
        Group {
            if fill {
                ViewThatFits(in: .horizontal) {
                    SegmentRow { segments(15) }
                    SegmentRow { segments(14) }
                    SegmentRow { segments(13) }
                }
            } else {
                HStack(spacing: 2) { segments(16) }
            }
        }
        .padding(5)
        .background(Theme.segmentTrack, in: MaketRound())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func segments(_ size: CGFloat) -> some View {
        ForEach(items.indices, id: \.self) { index in
            let item = items[index]
            segment(item.0, title: item.1, icon: item.2, size: size)
        }
    }

    private func segment(_ value: Value, title: String, icon: String?, size: CGFloat) -> some View {
        let on = value == selection
        return Button {
            Haptics.selection()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { selection = value }
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.subheadline.weight(.semibold)) }
                Text(title.tr).maketFont(size, .semibold, relativeTo: fill ? .subheadline : .callout).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.onChosen : Theme.inkSecondary)
            .padding(.horizontal, fill ? 4 : 16)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 44)
            .background {
                if on {
                    MaketRound().fill(Theme.segmentThumb).matchedGeometryEffect(id: "seg", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).lineLimit(1).minimumScaleFactor(0.7)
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
                Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
            } else {
                shape.fill(Theme.panel)
                shape.strokeBorder(now ? Theme.accent : Theme.stroke, lineWidth: now ? 2 : 1)
                Text(verbatim: "\(stage.number)").font(.subheadline.weight(.semibold))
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
                Text(verbatim: "\(pin.id)").font(.footnote.weight(.semibold)).foregroundStyle(Color.white)
                    .frame(width: 24, height: 24).background(Theme.Day.danger, in: MaketPlate(limit: 7))
                Text(pin.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.Day.ink).lineLimit(1)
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

// MARK: - Квадратные кнопки со значком и кредиты точками

/// Квадратная кнопка раздела: жёлтый значок и слово под ним. Ставят по четыре в ряд — `MaketIconTiles`.
struct MaketIconTile: View {
    let symbol: String
    /// Русский ключ.
    let title: String
    /// На плашке, а не на странице: чуть светлее неё.
    var raised = false
    /// За плиткой что‑то просрочено: красная точка.
    var alarm = false

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(Theme.accent).frame(height: 26)
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 78)
        .background(raised ? Theme.panelRaised : Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .topTrailing) { if alarm { Circle().fill(Theme.danger).frame(width: 9, height: 9).padding(10) } }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(alarm ? "просрочено" : ""))
    }
}

/// Плашка внизу экрана, где сверху во всю ширину сцена, фото или камера: слова и кнопки — на ней.
/// Высота — по содержимому; на самом крупном шрифте не выше `limit`, дальше прокрутка.
struct MaketFloor<Content: View>: View {
    var limit: CGFloat = .infinity
    let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    init(limit: CGFloat = .infinity, @ViewBuilder content: () -> Content) {
        self.limit = limit
        self.content = content()
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize, limit < .infinity {
                ScrollView { words }.frame(height: limit)
            } else {
                words.fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 640)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 18, y: -4)
        .padding(.horizontal, 8).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Лицо круглой кнопки — для меню: само меню нажимается вместо кнопки.
struct CircleGlassLabel: View {
    let symbol: String
    let label: String
    init(_ symbol: String, label: String) { self.symbol = symbol; self.label = label }

    var body: some View {
        Image(systemName: symbol).font(.system(size: 17.6, weight: .semibold)).foregroundStyle(Theme.ink)
            .frame(width: 44, height: 44)
            .glassSurface(in: MaketRound(), tone: .light)
            .contentShape(Circle())
            .accessibilityLabel(Text(label.tr))
    }
}

/// Ряд квадратных кнопок; на крупном шрифте — по две.
struct MaketIconTiles<Content: View>: View {
    let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize > .xxLarge ? 2 : 4), spacing: 8) { content }
            .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

/// Кредиты точками: одна точка — один кредит, через цвет — порции по одному дизайну. Кредитов больше, чем места, — точка стоит дороже.
struct CreditDots: View {
    let count: Int
    /// Сколько кредитов в порции: цена дизайна комнаты.
    var portion = 7
    var columns = 24
    var rows = 5

    private var worth: Int { max(1, Int((Double(count) / Double(columns * rows)).rounded(.up))) }

    var body: some View {
        let dots = min(columns * rows, Int((Double(count) / Double(worth)).rounded(.up))), lines = max(1, Int((Double(dots) / Double(columns)).rounded(.up)))
        Canvas { context, size in
            let step = size.width / CGFloat(columns), side = step * 0.68
            for index in 0..<dots {
                let box = CGRect(x: CGFloat(index % columns) * step + (step - side) / 2, y: CGFloat(index / columns) * step + (step - side) / 2, width: side, height: side)
                let pale = portion > 0 && (index * worth / portion) % 2 == 1
                context.fill(Path(ellipseIn: box), with: .color(pale ? Theme.fill.opacity(0.45) : Theme.fill))
            }
        }
        .aspectRatio(CGFloat(columns) / CGFloat(lines), contentMode: .fit)
        .accessibilityHidden(true)
    }
}

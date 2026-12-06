import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Бюджет и работы объекта: Dynamic Island и экран блокировки («Mint Vault»).
// Модель — Markaryan/Core/BudgetActivityAttributes.swift (общий файл с приложением). Все подписи и суммы приходят
// из приложения уже переведёнными — своих строк у расширения нет (здесь только цифры, «%», «/» и SF Symbols).
// Всё тёмное, на графите, как карточки процессов. Тон зависит от доли трат: мята → янтарь (≥ 85 %) → красный (перерасход).
//
// Живость без анимаций в коде (снимки Live Activity не крутят циклы):
// - сами по себе движутся только системные таймеры: кольцо «сегодня» вокруг числа задач заполняется вместе с днём;
// - при каждом обновлении iOS анимирует: стрелку спидометра, дугу трат, полосу и искру на её краю, прокрутку цифр
//   (проценты, суммы, задачи), смену символа, «бегущую строку» ближайшей задачи и появление красного ореола.
//
// Блок ниже (всё после `BudgetLiveActivity`) самодостаточен: зависит только от SwiftUI и модели и не ссылается
// на виды процессов, поэтому его можно целиком перенести в общий файл, когда понадобится превью в приложении.

struct BudgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BudgetActivityAttributes.self) { context in
            BudgetLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(BudgetPalette.graphite)
                .activitySystemActionForegroundColor(BudgetPalette.mint)
                .widgetURL(BudgetActivityAttributes.url(context.attributes.projectID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    BudgetExpandedLeading(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    BudgetExpandedTrailing(state: context.state)
                }
                DynamicIslandExpandedRegion(.center) {
                    BudgetTitle(attributes: context.attributes, state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    BudgetIslandBottom(state: context.state)
                }
            } compactLeading: {
                BudgetCompactLeading(state: context.state)
            } compactTrailing: {
                BudgetCompactTrailing(state: context.state)
            } minimal: {
                BudgetMinimalView(state: context.state)
            }
            .widgetURL(BudgetActivityAttributes.url(context.attributes.projectID))
            .keylineTint(BudgetTone(context.state).mid)
        }
    }
}

// MARK: Палитра и тон

enum BudgetPalette {
    /// Графит карточек (тот же, что у процессов).
    static let graphite = Color(red: 0.102, green: 0.106, blue: 0.122)     // #1A1B1F
    static let graphiteLight = Color(red: 0.18, green: 0.184, blue: 0.204)
    static let mint = Color(red: 0.263, green: 0.878, blue: 0.663)         // #43E0A9
    static let amber = Color(red: 1.0, green: 0.71, blue: 0.278)
    static let danger = Color(red: 1, green: 0.47, blue: 0.4)
}

/// Тон карточки по доле трат: спокойно (мята), близко к пределу (янтарь), перерасход (красный), бюджета нет.
enum BudgetTone: Equatable {
    case calm, near, over, noCap

    init(_ state: BudgetActivityAttributes.ContentState) {
        if state.cap <= 0 { self = .noCap }
        else if state.isOver { self = .over }
        else if state.share >= 0.85 { self = .near }
        else { self = .calm }
    }

    var hi: Color {
        switch self {
        case .calm: return Color(red: 0.706, green: 0.973, blue: 0.863)
        case .near: return Color(red: 1.0, green: 0.878, blue: 0.639)
        case .over: return Color(red: 1.0, green: 0.702, blue: 0.659)
        case .noCap: return BudgetTone.calm.hi.opacity(0.5)
        }
    }

    var mid: Color {
        switch self {
        case .calm: return BudgetPalette.mint
        case .near: return BudgetPalette.amber
        case .over: return BudgetPalette.danger
        case .noCap: return BudgetTone.calm.mid.opacity(0.5)
        }
    }

    var deep: Color {
        switch self {
        case .calm: return Color(red: 0.055, green: 0.561, blue: 0.431)
        case .near: return Color(red: 0.878, green: 0.482, blue: 0.071)
        case .over: return Color(red: 0.851, green: 0.227, blue: 0.247)
        case .noCap: return BudgetTone.calm.deep.opacity(0.5)
        }
    }

    /// Полосы: от глубокого к светлому.
    var fill: LinearGradient {
        LinearGradient(colors: [deep, mid, hi], startPoint: .leading, endPoint: .trailing)
    }
}

extension BudgetActivityAttributes.ContentState {
    /// Целые проценты потраченного.
    var budgetPercent: Int { Int((share * 100).rounded()) }
    /// Положение на шкале спидометра 0…1: шкала до 120 %, 100 % — на 0.833.
    var gaugeFraction: Double { cap > 0 ? min(max(share, 0), 1.2) / 1.2 : 0 }
}

// MARK: Регионы (общие для виджета и, при переносе, для превью)

struct BudgetCompactLeading: View {
    let state: BudgetActivityAttributes.ContentState
    var body: some View { BudgetGauge(state: state, size: 24, line: 2.6, showsValue: false) }
}

struct BudgetCompactTrailing: View {
    let state: BudgetActivityAttributes.ContentState
    var body: some View {
        BudgetPercent(state: state, color: BudgetTone(state).hi)
            .font(.caption.weight(.bold))
            .lineLimit(1)
            .frame(maxWidth: 46, alignment: .trailing)
    }
}

struct BudgetMinimalView: View {
    let state: BudgetActivityAttributes.ContentState
    var body: some View { BudgetGauge(state: state, size: 22, line: 2.4, showsValue: false) }
}

struct BudgetExpandedLeading: View {
    let state: BudgetActivityAttributes.ContentState
    var body: some View {
        BudgetGauge(state: state, size: 56, line: 5).padding(.leading, 4).padding(.top, 2)
    }
}

struct BudgetExpandedTrailing: View {
    let state: BudgetActivityAttributes.ContentState
    var body: some View {
        BudgetTodayBadge(state: state, ring: 34, vertical: true).padding(.trailing, 4).padding(.top, 2)
    }
}

// MARK: Спидометр «потрачено из бюджета»: дуга с разрывом внизу, стрелка, зоны 85 % и 100 %

struct BudgetGauge: View {
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState
    var size: CGFloat = 56
    var line: CGFloat = 5
    var showsValue = true

    private var tone: BudgetTone { BudgetTone(state) }
    private var f: Double { state.gaugeFraction }

    var body: some View {
        ZStack {
            if state.isOver && !dim {
                // Красный ореол появляется при перерасходе (вставка анимируется при обновлении).
                Circle()
                    .fill(RadialGradient(colors: [BudgetPalette.danger.opacity(0.45), .clear], center: .center,
                                         startRadius: 0, endRadius: size * 0.72))
                    .frame(width: size * 1.4, height: size * 1.4)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
            arcs
            if size >= 40 { ticks }
            needle
            if showsValue {
                BudgetPercent(state: state, color: tone.hi)
                    .font(.system(size: size * 0.2, weight: .heavy, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: size * 0.6)
                    .offset(y: size * 0.31)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(state.labels.spent))
        .accessibilityValue(Text(verbatim: state.cap > 0 ? "\(state.budgetPercent)%" : "—"))
    }

    /// Дуга от a до b (0…1 по шкале) с разрывом внизу; градиент и обводка — до поворота, чтобы углы были в 0…360.
    private func arc(_ a: Double, _ b: Double) -> some Shape {
        Circle().trim(from: CGFloat(0.125 + 0.75 * a), to: CGFloat(0.125 + 0.75 * b))
    }

    private var arcs: some View {
        ZStack {
            arc(0, 1).stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: line, lineCap: .round))
            if size >= 40 {
                arc(0.708, 0.833).stroke(BudgetPalette.amber.opacity(0.3), style: StrokeStyle(lineWidth: line * 0.5, lineCap: .butt))
                arc(0.833, 1).stroke(BudgetPalette.danger.opacity(0.3), style: StrokeStyle(lineWidth: line * 0.5, lineCap: .butt))
            }
            if f > 0 {
                arc(0, max(0.02, f))
                    .stroke(AngularGradient(colors: [tone.deep, tone.mid, tone.hi], center: .center,
                                            startAngle: .degrees(45), endAngle: .degrees(45 + 270 * max(0.02, f))),
                            style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .shadow(color: dim ? .clear : tone.mid.opacity(0.6), radius: dim ? 0 : 3)
            }
        }
        .rotationEffect(.degrees(90))
        .padding(line / 2)
        .accessibilityHidden(true)
    }

    /// 13 делений по шкале; длинные — на 0, 100 % и 120 %.
    private var ticks: some View {
        Canvas { context, canvas in
            let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            let outer = canvas.width / 2 - line * 1.4
            for index in 0...12 {
                let long = index == 0 || index == 10 || index == 12
                let angle = (135 + 270 * Double(index) / 12) * Double.pi / 180
                let length = canvas.width * (long ? 0.1 : 0.05)
                var path = Path()
                path.move(to: CGPoint(x: c.x + outer * CGFloat(cos(angle)), y: c.y + outer * CGFloat(sin(angle))))
                path.addLine(to: CGPoint(x: c.x + (outer - length) * CGFloat(cos(angle)),
                                         y: c.y + (outer - length) * CGFloat(sin(angle))))
                context.stroke(path, with: .color(.white.opacity(long ? 0.5 : 0.35)), lineWidth: long ? 1.2 : 0.7)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Стрелка поворачивается при каждом обновлении трат; ступица — цвета тона.
    private var needle: some View {
        ZStack {
            Capsule()
                .fill(Color.white)
                .frame(width: max(1.2, line * 0.55), height: size * 0.36)
                .shadow(color: dim ? .clear : tone.hi.opacity(0.8), radius: dim ? 0 : 2)
                .offset(y: -size * 0.18)
                .rotationEffect(.degrees(-135 + 270 * f))
            Circle()
                .fill(tone.mid)
                .frame(width: line * 1.5, height: line * 1.5)
                .overlay(Circle().stroke(BudgetPalette.graphite, lineWidth: max(0.6, line * 0.25)))
        }
        .accessibilityHidden(true)
    }
}

/// «61%» — проценты прокручиваются цифрами (с «уменьшить движение» — простая смена).
struct BudgetPercent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState
    var color: Color

    var body: some View {
        Text(verbatim: state.cap > 0 ? "\(state.budgetPercent)%" : "—")
            .monospacedDigit()
            .foregroundStyle(color)
            .contentTransition(reduceMotion ? .opacity : .numericText(value: state.share))
    }
}

/// Название объекта и этап (этап — цветом тона).
struct BudgetTitle: View {
    let attributes: BudgetActivityAttributes
    let state: BudgetActivityAttributes.ContentState
    var centered = true

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 2) {
            Text(attributes.name)
                .font(.headline.weight(.bold)).lineLimit(1)
                .foregroundStyle(Color.white)
            if !state.stage.isEmpty {
                Text(state.stage)
                    .font(.caption2.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(BudgetTone(state).hi)
            }
        }
    }
}

/// «Сегодня 2»: число задач на сегодня внутри кольца, которое само заполняется вместе с днём.
struct BudgetTodayBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState
    var ring: CGFloat = 34
    var vertical = true

    var body: some View {
        Group {
            if vertical {
                VStack(spacing: 3) { dial; caption }
            } else {
                HStack(spacing: 5) { caption; dial }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(state.labels.today))
        .accessibilityValue(Text(verbatim: "\(state.todayTasks)"))
    }

    private var dial: some View {
        let tone = BudgetTone(state)
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 2.5)
            ProgressView(timerInterval: BudgetTodayBadge.today(), countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.circular)
            .tint(tone.mid)
            .opacity(0.55)
            Text(verbatim: "\(state.todayTasks)")
                .font(.system(size: ring * 0.42, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(Color.white)
                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(state.todayTasks)))
                .padding(3)
        }
        .frame(width: ring, height: ring)
    }

    private var caption: some View {
        Text(state.labels.today)
            .font(.caption2.weight(.semibold)).lineLimit(1)
            .foregroundStyle(Color.white.opacity(0.6))
    }

    /// Начало сегодняшнего дня … начало завтрашнего.
    static func today(_ now: Date = Date()) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return start...max(end, start.addingTimeInterval(1))
    }
}

/// Полоса трат: заливка цветом тона и искра на краю; метка 85 %; при перерасходе — отметка бюджета и штриховка сверх него.
struct BudgetBar: View {
    @Environment(\.isLuminanceReduced) private var dim
    let state: BudgetActivityAttributes.ContentState
    var height: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                if state.cap > 0 {
                    Capsule()
                        .fill(BudgetTone(state).fill)
                        .frame(width: fillWidth(geo.size.width))
                        .overlay(alignment: .trailing) { spark }
                }
                if state.isOver {
                    overflow(geo.size.width)
                } else if state.cap > 0 {
                    Rectangle().fill(Color.white.opacity(0.4))
                        .frame(width: 1)
                        .offset(x: geo.size.width * 0.85)
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func fillWidth(_ total: CGFloat) -> CGFloat {
        max(height, total * CGFloat(min(1, state.share)))
    }

    @ViewBuilder private var spark: some View {
        if !state.isOver && state.share > 0.02 {
            Capsule()
                .fill(Color.white.opacity(0.9))
                .frame(width: 3, height: height * 0.6)
                .padding(.trailing, 2)
                .shadow(color: dim ? .clear : BudgetTone(state).hi, radius: dim ? 0 : 4)
        }
    }

    /// Где на полосе был бы бюджет (100 %) и штриховка всего, что сверх него.
    private func overflow(_ total: CGFloat) -> some View {
        let capX = total / CGFloat(max(1, state.share))
        return ZStack(alignment: .leading) {
            Canvas { context, canvas in
                var path = Path()
                var x: CGFloat = -canvas.height
                while x < canvas.width {
                    path.move(to: CGPoint(x: x, y: canvas.height))
                    path.addLine(to: CGPoint(x: x + canvas.height, y: 0))
                    x += 4
                }
                context.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 1)
            }
            .frame(width: max(0, total - capX))
            .offset(x: capX)
            Rectangle().fill(Color.white.opacity(0.85))
                .frame(width: 1.5)
                .offset(x: max(0, capX - 0.75))
        }
        .allowsHitTesting(false)
    }
}

/// «1 212 500 ₽ / 2 000 000 ₽» — сумма прокручивается цифрами.
struct BudgetMoneyLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(state.spentText)
                .font(.system(.title3, design: .rounded).weight(.heavy)).monospacedDigit()
                .foregroundStyle(state.isOver ? BudgetTone.over.hi : Color.white)
                .contentTransition(reduceMotion ? .opacity : .numericText(value: state.spent))
            if !state.capText.isEmpty {
                Text(verbatim: "/ " + state.capText)
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.55))
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Остаток или перерасход.
struct BudgetRest: View {
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        Text(state.restText)
            .font(.caption.weight(.semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(state.isOver ? BudgetPalette.danger : Color.white.opacity(0.7))
    }
}

/// Ближайшая задача: «Задачи 5 · Купить клей · 12 дек.»; новая задача въезжает снизу.
struct BudgetNextTask: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        let tone = BudgetTone(state)
        HStack(spacing: 6) {
            Image(systemName: state.openTasks > 0 ? "checklist" : "checkmark.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(tone == .noCap ? BudgetPalette.mint : tone.mid)
                .contentTransition(.symbolEffect(.replace))
            if state.openTasks > 0 {
                Text(verbatim: "\(state.labels.tasks) \(state.openTasks)")
                    .font(.caption.weight(.bold)).monospacedDigit()
                    .foregroundStyle(Color.white)
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(state.openTasks)))
                    .layoutPriority(1)
                ZStack(alignment: .leading) {
                    Text(state.nextTask)
                        .font(.caption).lineLimit(1)
                        .foregroundStyle(Color.white.opacity(0.75))
                        .id(state.nextTask)
                        .transition(reduceMotion ? .opacity : .push(from: .bottom))
                }
                .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16, alignment: .leading)
                .clipped()
                if let due = state.nextDue { dueLabel(due) }
            } else {
                Text(state.labels.noTasks)
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(Color.white.opacity(0.75))
                Spacer(minLength: 0)
            }
        }
    }

    private func dueLabel(_ due: Date) -> some View {
        let late = due < Calendar.current.startOfDay(for: Date())
        let color: Color = late ? BudgetPalette.danger : BudgetTone.calm.hi
        return Text(due, format: .dateTime.day().month(.abbreviated))
            .font(.caption2.weight(.bold)).monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(late ? BudgetPalette.danger.opacity(0.16) : Color.white.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

// MARK: Развёрнутый остров (низ)

struct BudgetIslandBottom: View {
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                BudgetMoneyLine(state: state)
                Spacer(minLength: 6)
                BudgetRest(state: state)
            }
            BudgetBar(state: state)
            BudgetNextTask(state: state)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

// MARK: Экран блокировки

/// Фон карточки: сетка-чертёж, мягкое свечение цвета тона и тонкая линия сверху.
struct BudgetLockBackdrop: View {
    @Environment(\.isLuminanceReduced) private var dim
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        let tone = BudgetTone(state)
        ZStack(alignment: .top) {
            Canvas { context, size in
                let step: CGFloat = 14
                var path = Path()
                var x: CGFloat = 0
                while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += step }
                var y: CGFloat = 0
                while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += step }
                context.stroke(path, with: .color(.white.opacity(0.05)), lineWidth: 0.5)
            }
            if !dim {
                RadialGradient(colors: [tone.mid.opacity(0.30), .clear], center: UnitPoint(x: 0.1, y: 0.25),
                               startRadius: 4, endRadius: 220)
                LinearGradient(colors: [.clear, tone.mid.opacity(0.08)], startPoint: .top, endPoint: .bottom)
            }
            Rectangle().fill(tone.fill).frame(height: 1.5).opacity(0.7)
        }
        .accessibilityHidden(true)
    }
}

struct BudgetLockScreenView: View {
    let attributes: BudgetActivityAttributes
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                BudgetGauge(state: state, size: 62, line: 6, showsValue: true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center) {
                        Text(attributes.name)
                            .font(.headline.weight(.bold)).lineLimit(1)
                            .foregroundStyle(Color.white)
                        Spacer(minLength: 6)
                        BudgetTodayBadge(state: state, ring: 28, vertical: false)
                    }
                    BudgetMoneyLine(state: state)
                    HStack(alignment: .firstTextBaseline) {
                        BudgetRest(state: state)
                        Spacer(minLength: 6)
                        if !state.stage.isEmpty {
                            Text(state.stage)
                                .font(.caption2.weight(.semibold)).lineLimit(1)
                                .foregroundStyle(BudgetTone(state).hi)
                        }
                    }
                }
            }
            BudgetBar(state: state)
            BudgetNextTask(state: state)
        }
        .padding(15)
        .background(BudgetLockBackdrop(state: state))
    }
}

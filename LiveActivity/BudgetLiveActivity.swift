import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Бюджет и работы объекта: Dynamic Island и экран блокировки.
// Модель — Markaryan/Core/BudgetActivityAttributes.swift (общий файл с приложением). Все подписи и суммы приходят
// из приложения уже переведёнными — своих строк у расширения нет. Экран блокировки — светлая карточка в стиле
// приложения (изумруд на белом), остров — тёмный с мятным кольцом. Перерасход — красным.

private enum BudgetPalette {
    static let emerald = Color(red: 0.055, green: 0.561, blue: 0.431)      // #0E8F6E
    static let emeraldSoft = Color(red: 0.098, green: 0.706, blue: 0.549)  // #19B48C
    static let emeraldDeep = Color(red: 0.039, green: 0.420, blue: 0.325)  // #0A6B53
    static let mint = Color(red: 0.263, green: 0.878, blue: 0.663)         // #43E0A9
    static let danger = Color(red: 0.898, green: 0.282, blue: 0.302)       // #E5484D
    static let dangerOnDark = Color(red: 1, green: 0.47, blue: 0.4)
    static let ink = Color(red: 0.078, green: 0.086, blue: 0.102)          // #14161A
    static let muted = Color(red: 0.420, green: 0.435, blue: 0.471)        // #6B6F78
    static let card = Color(red: 0.98, green: 0.985, blue: 0.99)
    static let tint = Color(red: 0.886, green: 0.957, blue: 0.925)         // #E2F4EC

    static func ring(dark: Bool) -> AnyShapeStyle {
        if dark { return AnyShapeStyle(LinearGradient(colors: [mint, emeraldSoft], startPoint: .top, endPoint: .bottom)) }
        return AnyShapeStyle(AngularGradient(colors: [emeraldSoft, emerald, emeraldDeep, emeraldSoft], center: .center, startAngle: .degrees(0), endAngle: .degrees(360)))
    }

    static func alarm(dark: Bool) -> Color { dark ? dangerOnDark : danger }
}

struct BudgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BudgetActivityAttributes.self) { context in
            BudgetLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(BudgetPalette.card)
                .activitySystemActionForegroundColor(BudgetPalette.emerald)
                .widgetURL(BudgetActivityAttributes.url(context.attributes.projectID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    BudgetRing(state: context.state, size: 46, line: 4.5, dark: true).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    BudgetTodayBadge(state: context.state, dark: true).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    BudgetTitle(attributes: context.attributes, state: context.state, dark: true)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    BudgetIslandBottom(state: context.state).padding(.horizontal, 4).padding(.top, 2)
                }
            } compactLeading: {
                BudgetRing(state: context.state, size: 20, line: 2.5, dark: true, showsValue: false)
            } compactTrailing: {
                BudgetPercent(state: context.state, dark: true).font(.caption.weight(.bold))
            } minimal: {
                BudgetRing(state: context.state, size: 20, line: 2.5, dark: true, showsValue: false)
            }
            .widgetURL(BudgetActivityAttributes.url(context.attributes.projectID))
            .keylineTint(BudgetPalette.mint)
        }
    }
}

// MARK: Кольцо «потрачено из бюджета»: второй круг поверх — перерасход

struct BudgetRing: View {
    let state: BudgetActivityAttributes.ContentState
    var size: CGFloat = 52
    var line: CGFloat = 5
    var dark = false
    var showsValue = true

    var body: some View {
        ZStack {
            Circle().stroke(dark ? Color.white.opacity(0.14) : BudgetPalette.emerald.opacity(0.14), lineWidth: line)
            Circle().trim(from: 0, to: CGFloat(min(1, max(state.cap > 0 ? 0.02 : 0, state.share))))
                .stroke(state.isOver ? AnyShapeStyle(BudgetPalette.alarm(dark: dark)) : BudgetPalette.ring(dark: dark),
                        style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if state.isOver {
                Circle().trim(from: 0, to: CGFloat(min(1, state.share - 1)))
                    .stroke(BudgetPalette.alarm(dark: dark).opacity(0.55), style: StrokeStyle(lineWidth: line * 0.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(line * 1.4)
            }
            if showsValue {
                BudgetPercent(state: state, dark: dark)
                    .font(.system(size: size * 0.26, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1).padding(line * 1.6)
            }
        }
        .frame(width: size, height: size)
    }
}

/// «61%» — проценты прокручиваются цифрами (с «уменьшить движение» — простая смена).
struct BudgetPercent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState
    var dark = false

    var body: some View {
        Text(verbatim: state.cap > 0 ? "\(Int((state.share * 100).rounded()))%" : "—")
            .monospacedDigit()
            .foregroundStyle(color)
            .contentTransition(reduceMotion ? .opacity : .numericText(value: state.share))
    }

    private var color: Color {
        if state.isOver { return BudgetPalette.alarm(dark: dark) }
        return dark ? BudgetPalette.mint : BudgetPalette.ink
    }
}

/// Название объекта и этап.
struct BudgetTitle: View {
    let attributes: BudgetActivityAttributes
    let state: BudgetActivityAttributes.ContentState
    var dark = false

    var body: some View {
        VStack(alignment: dark ? .center : .leading, spacing: 2) {
            Text(attributes.name)
                .font(.headline.weight(.bold)).lineLimit(1)
                .foregroundStyle(dark ? Color.white : BudgetPalette.ink)
            if !state.stage.isEmpty {
                Text(state.stage)
                    .font(.caption2.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(dark ? BudgetPalette.mint : BudgetPalette.emeraldDeep)
            }
        }
    }
}

/// «Сегодня 2» — задачи со сроком сегодня, просроченные и в работе.
struct BudgetTodayBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState
    var dark = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(verbatim: "\(state.todayTasks)")
                .font(.system(.title3, design: .rounded).weight(.heavy)).monospacedDigit()
                .foregroundStyle(dark ? Color.white : BudgetPalette.ink)
                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(state.todayTasks)))
            Text(state.labels.today)
                .font(.caption2.weight(.semibold)).lineLimit(1)
                .foregroundStyle(dark ? Color.white.opacity(0.6) : BudgetPalette.muted)
        }
    }
}

/// Полоса трат; при перерасходе — вся красная.
struct BudgetBar: View {
    let state: BudgetActivityAttributes.ContentState
    var dark = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(dark ? Color.white.opacity(0.12) : BudgetPalette.emerald.opacity(0.12))
                Capsule().fill(fill).frame(width: width(geo.size.width))
            }
        }
        .frame(height: 7)
    }

    private var fill: AnyShapeStyle {
        if state.isOver { return AnyShapeStyle(BudgetPalette.alarm(dark: dark)) }
        return AnyShapeStyle(LinearGradient(colors: [BudgetPalette.emeraldSoft, dark ? BudgetPalette.mint : BudgetPalette.emerald],
                                            startPoint: .leading, endPoint: .trailing))
    }

    private func width(_ total: CGFloat) -> CGFloat {
        guard state.cap > 0 else { return 0 }
        return max(7, total * CGFloat(min(1, state.share)))
    }
}

/// «1 212 500 ₽ из 2 000 000 ₽».
struct BudgetMoneyLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: BudgetActivityAttributes.ContentState
    var dark = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(state.spentText)
                .font(.system(.title3, design: .rounded).weight(.heavy)).monospacedDigit()
                .foregroundStyle(state.isOver ? BudgetPalette.alarm(dark: dark) : (dark ? Color.white : BudgetPalette.ink))
                .contentTransition(reduceMotion ? .opacity : .numericText(value: state.spent))
            if !state.capText.isEmpty {
                Text(verbatim: "/ " + state.capText)
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(dark ? Color.white.opacity(0.55) : BudgetPalette.muted)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Остаток или перерасход.
struct BudgetRest: View {
    let state: BudgetActivityAttributes.ContentState
    var dark = false

    var body: some View {
        Text(state.restText)
            .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(color)
    }

    private var color: Color {
        if state.isOver { return BudgetPalette.alarm(dark: dark) }
        return dark ? Color.white.opacity(0.7) : BudgetPalette.emeraldDeep
    }
}

/// Ближайшая задача: «Задачи 5 · Купить клей · 12 дек.».
struct BudgetNextTask: View {
    let state: BudgetActivityAttributes.ContentState
    var dark = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state.openTasks > 0 ? "checklist" : "checkmark.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(dark ? BudgetPalette.mint : BudgetPalette.emerald)
            if state.openTasks > 0 {
                Text(verbatim: "\(state.labels.tasks) \(state.openTasks)")
                    .font(.caption.weight(.bold)).monospacedDigit()
                    .foregroundStyle(dark ? Color.white : BudgetPalette.ink)
                Text(state.nextTask)
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(dark ? Color.white.opacity(0.75) : BudgetPalette.muted)
                Spacer(minLength: 4)
                if let due = state.nextDue { dueLabel(due) }
            } else {
                Text(state.labels.noTasks)
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(dark ? Color.white.opacity(0.75) : BudgetPalette.muted)
                Spacer(minLength: 0)
            }
        }
    }

    private func dueLabel(_ due: Date) -> some View {
        let late = due < Calendar.current.startOfDay(for: Date())
        return Text(due, format: .dateTime.day().month(.abbreviated))
            .font(.caption2.weight(.bold)).monospacedDigit()
            .foregroundStyle(late ? BudgetPalette.alarm(dark: dark) : (dark ? BudgetPalette.mint : BudgetPalette.emeraldDeep))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(late ? BudgetPalette.alarm(dark: dark).opacity(0.14) : (dark ? Color.white.opacity(0.12) : BudgetPalette.tint), in: Capsule())
    }
}

// MARK: Развёрнутый остров (низ)

struct BudgetIslandBottom: View {
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                BudgetMoneyLine(state: state, dark: true)
                Spacer(minLength: 6)
                BudgetRest(state: state, dark: true)
            }
            BudgetBar(state: state, dark: true)
            BudgetNextTask(state: state, dark: true)
        }
    }
}

// MARK: Экран блокировки

struct BudgetLockScreenView: View {
    let attributes: BudgetActivityAttributes
    let state: BudgetActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                BudgetRing(state: state, size: 56, line: 5.5)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        BudgetTitle(attributes: attributes, state: state)
                        Spacer(minLength: 6)
                        BudgetTodayBadge(state: state)
                    }
                    BudgetMoneyLine(state: state)
                }
            }
            BudgetBar(state: state)
            HStack {
                Text(state.labels.spent)
                    .font(.caption.weight(.semibold)).foregroundStyle(BudgetPalette.muted)
                Spacer(minLength: 6)
                BudgetRest(state: state)
            }
            Divider().overlay(BudgetPalette.ink.opacity(0.06))
            BudgetNextTask(state: state)
        }
        .padding(16)
    }
}

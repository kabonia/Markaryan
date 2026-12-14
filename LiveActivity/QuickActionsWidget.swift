import SwiftUI
import WidgetKit

// MARK: - Виджет «Быстрые действия»: голос, скан, смета и «Дом в соснах» с экрана «Домой» и экрана блокировки.
// Данных приложения не читает (у расширения нет общей группы) — только ссылки smetapro://…, их разбирает DeepLinks.swift.

struct QuickActionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SmetaProQuickActions", provider: QuickActionsProvider()) { _ in
            QuickActionsWidgetView()
        }
        .configurationDisplayName("Быстрые действия")
        .description("Голосовой помощник, скан комнаты, смета и «Дом в соснах» — в одно касание.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

struct QuickActionsEntry: TimelineEntry {
    let date: Date
}

/// Содержимое не меняется — одна запись навсегда.
struct QuickActionsProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickActionsEntry { QuickActionsEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (QuickActionsEntry) -> Void) {
        completion(QuickActionsEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickActionsEntry>) -> Void) {
        completion(Timeline(entries: [QuickActionsEntry(date: Date())], policy: .never))
    }
}

/// Название как в приложении (Brand.name) и под значком: «СтройПлан 3D», «PlanObra 3D», «建筑规划 3D», «BuildPlan 3D».
private enum QuickBrand {
    static var name: String {
        switch language {
        case "ru": "СтройПлан 3D"
        case "es": "PlanObra 3D"
        case "zh": "建筑规划 3D"
        default: "BuildPlan 3D"
        }
    }
    static var speak: String {
        switch language {
        case "ru": "Сказать СтройПлан 3D…"
        case "es": "Decir a PlanObra 3D…"
        case "zh": "对建筑规划 3D 说…"
        default: "Tell BuildPlan 3D…"
        }
    }
    private static var language: String { String((Locale.preferredLanguages.first ?? "ru").prefix(2)) }
}

private enum QuickLink {
    static let voice = URL(string: "smetapro://voice")!
    static let scan = URL(string: "smetapro://scan")!
    static let estimate = URL(string: "smetapro://estimate")!
    static let demo = URL(string: "smetapro://demo")!
}

/// Фирменные цвета без файлов приложения: изумрудный градиент #19B48C → #0E8F6E → #0A6B53.
private enum QuickPalette {
    static let mint = Color(red: 0x19 / 255, green: 0xB4 / 255, blue: 0x8C / 255)
    static let emerald = Color(red: 0x0E / 255, green: 0x8F / 255, blue: 0x6E / 255)
    static let deep = Color(red: 0x0A / 255, green: 0x6B / 255, blue: 0x53 / 255)
    static let ink = Color(red: 0.08, green: 0.13, blue: 0.12)
    static let violet = Color(red: 0.42, green: 0.32, blue: 0.92)
    static let blue = Color(red: 0.16, green: 0.50, blue: 0.95)
    static let amber = Color(red: 0.95, green: 0.58, blue: 0.10)

    static var gradient: LinearGradient {
        LinearGradient(colors: [mint, emerald, deep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct QuickActionsWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .systemMedium: medium
        default: small
        }
    }

    // MARK: Экран «Домой»

    /// Маленький: шар помощника — нажали и говорите.
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: QuickBrand.name).font(.caption.weight(.heavy))
                Spacer(minLength: 0)
                Image(systemName: "sparkles").font(.caption.weight(.bold))
            }
            .foregroundStyle(Color.white.opacity(0.92))
            Spacer(minLength: 4)
            QuickOrb(size: 54)
            Spacer(minLength: 4)
            Text("Сказать…").font(.headline.weight(.heavy)).foregroundStyle(Color.white)
            Text("Трата, задача, вопрос").font(.caption2.weight(.medium)).foregroundStyle(Color.white.opacity(0.8))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { QuickPalette.gradient }
        .widgetURL(QuickLink.voice)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Голосовой помощник"))
    }

    /// Средний: четыре большие плитки.
    private var medium: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: QuickBrand.name).font(.caption.weight(.heavy))
                Spacer(minLength: 0)
                Text("Быстрые действия").font(.caption.weight(.semibold)).opacity(0.85)
            }
            .foregroundStyle(Color.white)
            HStack(spacing: 8) {
                tile(QuickLink.voice, "mic.fill", "Голос", QuickPalette.violet)
                tile(QuickLink.scan, "camera.metering.matrix", "Скан", QuickPalette.blue)
                tile(QuickLink.estimate, "doc.text.fill", "Смета", QuickPalette.amber)
                tile(QuickLink.demo, "house.lodge.fill", "Дом в соснах", QuickPalette.emerald)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(14)
        .containerBackground(for: .widget) { QuickPalette.gradient }
        .widgetURL(QuickLink.voice)
    }

    private func tile(_ url: URL, _ symbol: String, _ title: LocalizedStringKey, _ color: Color) -> some View {
        Link(destination: url) {
            VStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(colors: [color.opacity(0.85), color], startPoint: .top, endPoint: .bottom))
                    Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.white)
                }
                .frame(width: 36, height: 36)
                Text(title).font(.caption2.weight(.bold)).foregroundStyle(QuickPalette.ink)
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 2)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: Экран блокировки

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "mic.fill").font(.system(size: 22, weight: .semibold))
        }
        .widgetAccentable()
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(QuickLink.voice)
        .accessibilityLabel(Text("Голосовой помощник"))
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.circle.fill").font(.system(size: 26)).widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: QuickBrand.speak).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Text("Трата, задача, вопрос").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(QuickLink.voice)
    }
}

/// Шар помощника: конический градиент, блик и волны.
private struct QuickOrb: View {
    let size: CGFloat
    private let bars: [CGFloat] = [0.22, 0.38, 0.52, 0.38, 0.22]
    private let colors: [Color] = [Color(red: 0.55, green: 0.92, blue: 0.80), Color(red: 0.30, green: 0.70, blue: 0.98),
                                   Color(red: 0.30, green: 0.27, blue: 0.85), Color(red: 0.89, green: 0.25, blue: 0.49),
                                   Color(red: 0.91, green: 0.58, blue: 0.0), Color(red: 0.55, green: 0.92, blue: 0.80)]

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: colors, center: .center))
            Circle().fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0)], startPoint: .top, endPoint: .center))
                .padding(size * 0.06)
            HStack(spacing: size * 0.05) {
                ForEach(0..<bars.count, id: \.self) { i in
                    Capsule().fill(Color.white).frame(width: size * 0.06, height: size * bars[i])
                }
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 1.5))
        .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 4)
    }
}

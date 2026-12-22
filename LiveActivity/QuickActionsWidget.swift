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

/// Фирменные цвета без файлов приложения: графит #17181A и жёлтый #FFC400 («Площадка»).
private enum QuickPalette {
    static let graphite = Color(red: 0x17 / 255, green: 0x18 / 255, blue: 0x1A / 255)
    static let card = Color(red: 0x2B / 255, green: 0x2D / 255, blue: 0x31 / 255)
    static let signal = Color(red: 1, green: 0xC4 / 255, blue: 0)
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
                Text(verbatim: QuickBrand.name).font(.footnote.weight(.heavy))
                Spacer(minLength: 0)
                Image(systemName: "mic.fill").font(.footnote.weight(.bold)).foregroundStyle(QuickPalette.signal)
            }
            .foregroundStyle(Color.white.opacity(0.92))
            Spacer(minLength: 4)
            QuickOrb(size: 54)
            Spacer(minLength: 4)
            Text("Сказать…").font(.headline.weight(.heavy)).foregroundStyle(Color.white)
            Text("Трата, задача, вопрос").font(.footnote.weight(.medium)).foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { QuickPalette.graphite }
        .widgetURL(QuickLink.voice)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Голосовой помощник"))
    }

    /// Средний: четыре большие плитки.
    private var medium: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: QuickBrand.name).font(.footnote.weight(.heavy))
                Spacer(minLength: 0)
                Text("Быстрые действия").font(.footnote.weight(.semibold)).opacity(0.85)
            }
            .foregroundStyle(Color.white)
            HStack(spacing: 8) {
                tile(QuickLink.voice, "mic.fill", "Голос", main: true)
                tile(QuickLink.scan, "camera.metering.matrix", "Скан")
                tile(QuickLink.estimate, "doc.text.fill", "Смета")
                tile(QuickLink.demo, "house.lodge.fill", "Дом в соснах")
            }
            .frame(maxHeight: .infinity)
        }
        .padding(14)
        .containerBackground(for: .widget) { QuickPalette.graphite }
        .widgetURL(QuickLink.voice)
    }

    /// Плитка действия: главная — жёлтая с чёрным, остальные — графитовые карточки с белым.
    private func tile(_ url: URL, _ symbol: String, _ title: LocalizedStringKey, main: Bool = false) -> some View {
        let ink = main ? QuickPalette.graphite : Color.white
        return Link(destination: url) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 22, weight: .bold))
                    .foregroundStyle(main ? QuickPalette.graphite : QuickPalette.signal)
                    .frame(width: 36, height: 34)
                Text(title).font(.footnote.weight(.bold)).foregroundStyle(ink)
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 2)
            .background(main ? QuickPalette.signal : QuickPalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

/// Шар помощника: янтарный, с бликом и волнами — как в приложении.
private struct QuickOrb: View {
    let size: CGFloat
    private let bars: [CGFloat] = [0.22, 0.38, 0.52, 0.38, 0.22]
    private let colors: [Color] = [Color(red: 1, green: 0.886, blue: 0.541), Color(red: 1, green: 0.769, blue: 0),
                                   Color(red: 0.96, green: 0.55, blue: 0.05), Color(red: 1, green: 0.769, blue: 0),
                                   Color(red: 1, green: 0.886, blue: 0.541)]

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: colors, center: .center))
            Circle().fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0)], startPoint: .top, endPoint: .center))
                .padding(size * 0.06)
            HStack(spacing: size * 0.05) {
                ForEach(0..<bars.count, id: \.self) { i in
                    Capsule().fill(QuickPalette.graphite).frame(width: size * 0.06, height: size * bars[i])
                }
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 4)
    }
}

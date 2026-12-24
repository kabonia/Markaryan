import SwiftUI

// MARK: - Лист бумаги
// Смета мастера, предложение заказчику, заявка в магазин, акт: всё, что бывает на бумаге, выглядит бумагой — тёплый белый лист с
// тёмным текстом и вечером, и днём. Цвета проверяет tools/contrast.py.

enum PaperTone {
    static let ground = Theme.rgb(0xF7F3E9)
    static let ink = Theme.rgb(0x1B1C1F)
    static let muted = Theme.rgb(0x625F57)
    static let line = Theme.rgb(0xE2DCCD)
    static let red = Theme.rgb(0xA8261C)
    static let redTint = Theme.rgb(0xF9D9D2)
    static let amberTint = Theme.rgb(0xFBE7B4)
    static let green = Theme.rgb(0x2C6E31)
}

/// Сам лист: ровные края, отступы, светлая тема внутри. Радиус меньше, чем у карточек, — у бумаги углы острее.
struct PaperCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .foregroundStyle(PaperTone.ink)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PaperTone.ground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .environment(\.colorScheme, .light)
    }
}

/// Тонкая линия листа.
struct PaperLine: View {
    var strong = false
    var body: some View { Rectangle().fill(strong ? PaperTone.ink : PaperTone.line).frame(height: strong ? 1.5 : 1).accessibilityHidden(true) }
}

/// «Итого … 177 300 ₽» — под жирной чертой.
struct PaperTotal: View {
    let title: String
    let sum: String

    var body: some View {
        VStack(spacing: 10) {
            PaperLine(strong: true)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title.tr).font(.callout.weight(.semibold))
                Spacer(minLength: 8)
                Text(verbatim: sum).maketFont(20, .bold, relativeTo: .title3, digits: true).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(PaperTone.ink)
        .accessibilityElement(children: .combine)
    }
}

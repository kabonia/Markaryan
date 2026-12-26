import SwiftUI

// MARK: - «Простой вид»

/// Крупно: одно дело, четыре кнопки и голос. Для тех, кому обычная «Главная» мелкая; включают в «Профиле».
struct HomeSimple: View {
    let choice: NextStep.Choice
    /// Вернуть обычный вид.
    let back: () -> Void
    @Environment(\.openPlace) private var open

    static let key = "home.simple"

    private struct Big: Identifiable {
        let id: Int
        let spot: AppPlace
        let title: String
        let clip: String
    }

    private static let buttons = [
        Big(id: 0, spot: .scanReceipt, title: "Снять чек", clip: "receipt"), Big(id: 1, spot: .spending, title: "Траты", clip: "pay"),
        Big(id: 2, spot: .team, title: "Кто работает", clip: "team"), Big(id: 3, spot: .allRooms, title: "Комнаты", clip: "apartment"),
    ]

    var body: some View {
        let step = choice.step
        VStack(spacing: 14) {
            Color.clear.aspectRatio(1.9, contentMode: .fit)
                .overlay { MaketClipPicture(clip: "home-living") }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(verbatim: step.title).maketFont(32, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: step.detail.isEmpty ? step.kicker : step.detail).font(.title3).foregroundStyle(step.isLate ? Theme.danger : Theme.muted)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
            Button { Haptics.tap(); open(step.open) } label: {
                Text(step.button.tr).font(.title2.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 68).maketActionPlate(true)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            TilePairs(items: Self.buttons) { item in big(item) }
            Button { Haptics.tap(); open(.nika) } label: {
                Label("Спросить Нику голосом", systemImage: "mic.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(Theme.panelRaised, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            MaketLink("Вернуть обычный вид", chevron: false, action: back).padding(.top, 6)
        }
    }

    private func big(_ item: Big) -> some View {
        Button { Haptics.tap(); open(item.spot) } label: {
            HStack(spacing: 12) {
                MaketShelfClipIcon(name: item.clip, size: 58, radius: 18)
                Text(item.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(item.title.tr.wordLines).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
                    .wholeWords(item.title.tr)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 78, maxHeight: .infinity)
            .softCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

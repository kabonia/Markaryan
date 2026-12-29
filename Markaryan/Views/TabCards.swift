import SwiftUI

// MARK: - Крупные карточки вкладок «Деньги» и «Мастера»
// Здесь только вид: числа и слова считают экраны и ядро.

/// Дело, ради которого вкладку открывают второй раз: значок, имя и польза на тёплой плашке. Ставятся по две в ряд — `MaketIdeas`.
struct MaketIdea: View {
    let symbol: String
    /// Русские ключи.
    let title: String
    let note: String
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(Theme.accent).frame(height: 28)
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Две плашки рядом; на крупном шрифте — одна под другой.
struct MaketIdeas<Content: View>: View {
    let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        let layout = typeSize > .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout { content }.fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Деньги

/// Одно кольцо: сколько ещё можно потратить и хватит ли до конца. Касание — на что ушло.
struct MoneyRingCard: View {
    let gauge: MoneyGauge
    let forecast: MoneyForecast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    private var isOver: Bool { gauge.left < 0 }
    private var isBad: Bool { isOver || forecast.isShort }
    /// Полное кольцо — деньги ещё не тронуты; почти кончились — край всё равно видно.
    private var left: Double { isOver ? 1 : min(max(1 - gauge.share, 0.015), 1) }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.track, lineWidth: 20)
                Circle().trim(from: 0, to: drawn ? left : 0)
                    .stroke(isBad ? Theme.danger : Theme.fill, style: StrokeStyle(lineWidth: 20, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text((isOver ? "перерасход" : "осталось").tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
                    Text(verbatim: MoneyText.short(abs(gauge.left)))
                        .maketFont(38, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.5).foregroundStyle(isOver ? Theme.danger : Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.45).contentTransition(.numericText(value: gauge.left))
                }
                .padding(.horizontal, 30)
            }
            .frame(width: 212, height: 212)
            .padding(.top, 6)
            VStack(spacing: 3) {
                if let text = forecast.text ?? gauge.verdictText {
                    Text(verbatim: text).font(.headline.weight(.semibold)).foregroundStyle(isBad ? Theme.danger : Theme.ink)
                }
                Text(verbatim: String(format: "Потратили %@ из %@".tr, MoneyText.short(gauge.spent), MoneyText.short(gauge.cap))).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                if forecast.isShort, !forecast.why.isEmpty { Text(verbatim: forecast.why).font(.footnote).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .onAppear { withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85)) { drawn = true } }
        .accessibilityElement(children: .combine)
    }
}

/// «Где сберечь»: не больше трёх строк, у каждой — сколько и куда идти.
struct SavingsCard: View {
    let items: [MoneySaving]
    let open: (AppPlace) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Где сберечь").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button { Haptics.tap(); open(item.place) } label: {
                        PriceRow(item.title, detail: item.note, text: "−" + MoneyText.short(item.sum), chevron: true, separator: item.id != items.last?.id)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 6)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: - Мастера

/// «3 Ждут вас»: жёлтая плашка с числом, коротко что именно.
struct WaitingBanner: View {
    let count: Int
    /// Русский ключ.
    var title = "Ждут вас"
    let note: String
    /// Имена тех, кто ждёт: до двух кружков справа.
    let people: [String]
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 14) {
                Text(verbatim: "\(count)").maketFont(44, .light, relativeTo: .largeTitle, digits: true).tracking(-2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.tr).maketFont(19, .semibold, relativeTo: .title3).tracking(-0.4)
                    Text(verbatim: note).font(.subheadline.weight(.medium)).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if people.isEmpty { Image(systemName: "chevron.right").font(.headline.weight(.semibold)) } else {
                    HStack(spacing: -14) {
                        ForEach(people.prefix(2), id: \.self) { MWAvatar(name: $0, size: 44).overlay { Circle().strokeBorder(Theme.fill, lineWidth: 2.5) } }
                    }
                    .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .frame(minHeight: 82)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Объект сегодня: снимок этого дня, на нём — кто работает и что делает.
struct SiteTodayCard: View {
    let photo: UUID?
    let tag: String
    /// На объекте кто‑то есть: у метки зелёная точка.
    let live: Bool
    /// Назначенный на этот день; nil — никого: на картинке пустая комната, а не чужой мастер.
    let person: String?
    let title: String
    let note: String
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Color.clear.aspectRatio(354 / 232, contentMode: .fit)
                .overlay {
                    if let photo { ProjectPhotoByID(id: photo, maxPixel: 1200) } else { MaketClipPicture(clip: person == nil ? "home-bare" : "site-today", playing: person == nil) }
                }
                .clipped()
                .overlay { LinearGradient(stops: [.init(color: Color.black.opacity(0.12), location: 0), .init(color: Color.black.opacity(0), location: 0.4), .init(color: Color.black.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 8) {
                        if live { Circle().fill(Theme.rgb(0x6FD08C)).frame(width: 8, height: 8) }
                        Text(verbatim: tag).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(Theme.onScene)
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .background(Theme.photoTag.opacity(0.78), in: Capsule())
                    .padding(13)
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 12) {
                        if let person { MWAvatar(name: person, size: 44) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: title).maketFont(20, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.onScene).lineLimit(2)
                            if !note.isEmpty { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.85)).lineLimit(2) }
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

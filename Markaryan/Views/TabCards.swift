import SwiftUI

// MARK: - Крупные карточки вкладок «Деньги» и «Работы»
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

/// «Осталось»: карточка — бак, жёлтое — сколько денег ещё есть. Волна стоит на уровне остатка.
struct MoneyTankCard: View {
    let gauge: MoneyGauge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filled = false

    private var share: Double { 1 - gauge.share }

    var body: some View {
        face(Theme.ink)
            .overlay {
                GeometryReader { box in
                    let level = level(box.size.height)
                    ZStack(alignment: .topLeading) {
                        TankWave(level: level - 7, phase: 0.6).fill(Theme.fill.opacity(0.55))
                        TankWave(level: level, phase: 2.4)
                            .fill(LinearGradient(colors: [Theme.fill, Theme.rgb(0xF2A614)], startPoint: .top, endPoint: .bottom))
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            // Те же слова чёрным — видны только под водой.
            .overlay {
                face(Theme.onAccent)
                    .mask { GeometryReader { box in TankWave(level: level(box.size.height), phase: 2.4) } }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .onAppear { withAnimation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.75)) { filled = true } }
            .accessibilityElement(children: .combine)
    }

    /// Уровень остатка; почти пусто — дно всё равно видно.
    private func level(_ height: CGFloat) -> CGFloat { height * (1 - min(max(filled ? share : 1, 0.06), 0.96)) }

    private func face(_ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Осталось").font(.body.weight(.semibold))
            Text(verbatim: MoneyText.short(max(0, gauge.left)))
                .maketFont(52, .light, relativeTo: .largeTitle, digits: true).tracking(-2.2).lineLimit(1).minimumScaleFactor(0.45)
            Text(verbatim: String(format: "потратили %1$@ из %2$@".tr, MoneyText.short(gauge.spent), MoneyText.short(gauge.cap))).font(.body.weight(.medium))
            Spacer(minLength: 34)
            if let text = gauge.verdictText { Text(verbatim: text).font(.subheadline.weight(.semibold)) }
        }
        .multilineTextAlignment(.leading)
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 232, alignment: .topLeading)
        .foregroundStyle(color)
    }
}

/// Поверхность воды: всё, что ниже уровня `level`.
private struct TankWave: Shape {
    var level: CGFloat
    let phase: CGFloat

    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let height: CGFloat = 5
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for step in stride(from: CGFloat(0), through: 1, by: 0.05) {
            path.addLine(to: CGPoint(x: rect.minX + rect.width * step, y: rect.minY + level + sin(step * .pi * 2 + phase) * height))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Дело с картинкой справа: жёлтым — когда и кто, крупно — что, мелко — почему.
struct MaketPictureDeal: View {
    let caption: String
    let title: String
    let button: String
    let clip: String
    var isLate = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: caption).font(.subheadline.weight(.semibold)).foregroundStyle(isLate ? Theme.danger : Theme.accent)
                    Text(verbatim: title).maketFont(20, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.ink)
                    Text(button.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).padding(.top, 2)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize {
                    Color.clear.frame(width: 112).overlay { MaketClipPicture(clip: clip) }.clipped().accessibilityHidden(true)
                }
            }
            .frame(minHeight: 132)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// «7 680 ₽ можно вернуть за лишнее, до 28 декабря».
struct MoneyBackCard: View {
    let sum: String
    let note: String
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 14) {
                Text(verbatim: sum).maketFont(22, .semibold, relativeTo: .title3, digits: true).tracking(-0.6).foregroundStyle(Theme.success).lineLimit(1).fixedSize()
                Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(Theme.success.opacity(0.16), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Работы

/// «3 Ждут вас»: жёлтая плашка с числом, коротко что именно.
struct WaitingBanner: View {
    let count: Int
    let note: String
    /// Имена тех, кто ждёт: до двух кружков справа.
    let people: [String]
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 14) {
                Text(verbatim: "\(count)").maketFont(44, .light, relativeTo: .largeTitle, digits: true).tracking(-2)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ждут вас").maketFont(19, .semibold, relativeTo: .title3).tracking(-0.4)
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

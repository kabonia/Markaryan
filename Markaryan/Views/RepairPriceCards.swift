import SwiftUI

// MARK: - «Сколько стоит ремонт»: ползунок «просто — дорого» и «Что сделаю сам»
// Считает ядро: RepairQuote, TierScale и OwnHands.

/// Комната и сумма под одним пальцем: тянешь ползунок — перетекает и картинка, и цена. Отпустил — ползунок встаёт на посчитанный ремонт.
struct TierPicture: View {
    let quotes: [RepairQuote]
    @Binding var tier: WorkTier
    /// Где палец, пока тянут; nil — стоит на делении.
    @State private var drag: Double?

    private var index: Int { quotes.firstIndex { $0.tier == tier } ?? 0 }
    private var scale: TierScale { TierScale(sums: quotes.map(\.total.typical), position: drag ?? Double(index)) }
    private var quote: RepairQuote { quotes[index] }

    var body: some View {
        if !quotes.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                picture
                VStack(spacing: 4) {
                    slider
                    HStack(spacing: 0) {
                        ForEach(Array(quotes.enumerated()), id: \.element.tier) { place, item in name(item.tier, place) }
                    }
                }
                gain
            }
        }
    }

    // MARK: Картинка с ценой

    private var picture: some View {
        let scale = self.scale
        return ZStack(alignment: .bottomLeading) {
            StylePicture(style: Self.style(quotes[scale.low].tier))
            StylePicture(style: Self.style(quotes[scale.high].tier)).opacity(scale.share)
            LinearGradient(colors: [.clear, Color.black.opacity(0.62)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "≈ " + MoneyText.short(scale.sum)).maketFont(44, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.6).foregroundStyle(Theme.onScene)
                    .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(value: scale.sum))
                Text(verbatim: line).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.86)).lineLimit(2)
            }
            .padding(18)
        }
        .frame(height: 262)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(alignment: .topTrailing) { MaketTag("Пример отделки", kind: .photo).padding(12) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: quote.tier.title.tr + ", " + MoneyText.short(quote.total.typical)))
    }

    /// «от 610 до 790 тыс. ₽ · ≈ 12 400 ₽ за м²»; пока тянут — какой ремонт.
    private var line: String {
        guard drag == nil else { return quotes[scale.nearest].tier.title.tr }
        let meter = quote.perM2 > 0 ? String(format: "≈ %@ за м²".tr, MoneyText.short((quote.perM2 / 100).rounded() * 100)) : ""
        return [MoneyText.fromTo(quote.total.low, quote.total.high), meter].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Ползунок

    private var slider: some View {
        Slider(value: Binding(get: { drag ?? Double(index) }, set: { next in
            if TierScale(sums: scale.sums, position: next).nearest != scale.nearest { Haptics.selection() }
            drag = next
        }), in: 0...Double(max(1, quotes.count - 1)), onEditingChanged: { editing in if !editing { land() } })
            .tint(Theme.fill)
            .frame(minHeight: 44)
            .accessibilityLabel(Text("Какой ремонт"))
            .accessibilityValue(Text(verbatim: quote.tier.title.tr + ", " + MoneyText.short(quote.total.typical)))
            .accessibilityAdjustableAction { direction in pick(index + (direction == .increment ? 1 : -1)) }
    }

    private func land() { pick(scale.nearest) }

    private func pick(_ place: Int) {
        guard quotes.indices.contains(place) else { return }
        withAnimation(.snappy(duration: 0.3)) { drag = nil; tier = quotes[place].tier }
    }

    private func name(_ item: WorkTier, _ place: Int) -> some View {
        let on = place == scale.nearest
        let side: Alignment = place == 0 ? .leading : (place == quotes.count - 1 ? .trailing : .center)
        return Button { Haptics.selection(); pick(place) } label: {
            Text(item.title.tr).font(.subheadline.weight(on ? .semibold : .regular)).foregroundStyle(on ? Theme.ink : Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: side).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }

    // MARK: Что даёт доплата

    /// «+230 тыс. ₽ к простому: прочный ламинат. Прочные материалы, средние цены мастеров».
    private var gain: some View {
        let more = index > 0 ? quote.gain(over: quotes[index - 1]) : nil
        return VStack(alignment: .leading, spacing: 2) {
            if let more {
                let head = String(format: "+%@ — что это даёт".tr, MoneyText.short(more.more))
                Text(verbatim: head).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            Text(verbatim: words(more?.what ?? [])).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func words(_ what: [String]) -> String {
        (what + [quote.tier.plainDetail]).map(\.tr).joined(separator: ", ")
    }

    /// Чем показать уровень: простой — минимализм, обычный — тёплый, дорогой — неоклассика.
    static func style(_ tier: WorkTier) -> DesignStyle {
        let id = tier == .economy ? "minimal" : (tier == .premium ? "neoclassic" : "contemporary")
        return DesignStyle.all.first { $0.id == id } ?? DesignStyle.all[0]
    }
}

// MARK: - «Что сделаю сам»

/// Отметил работу — сумма тут же упала; рядом — сколько вечеров уйдёт.
struct OwnHandsCard: View {
    let offers: [OwnHands.Offer]
    let toggle: (String) -> Void
    @State private var all = false

    var body: some View {
        if !offers.isEmpty {
            let sum = OwnHands.sum(offers), shown = all ? offers : first
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader("Что сделаю сам", inCard: true)
                Text(verbatim: head(sum)).font(.subheadline.weight(sum.saves > 0 ? .semibold : .regular)).foregroundStyle(sum.saves > 0 ? Theme.success : Theme.muted)
                    .fixedSize(horizontal: false, vertical: true).contentTransition(.numericText())
                ForEach(shown) { row($0) }
                if shown.count < offers.count {
                    MaketLink(String(format: "Ещё работы: %lld".tr, offers.count - shown.count), chevron: false) { withAnimation(.snappy) { all = true } }
                }
                Text("Электрику, воду, стяжку и плитку оставьте мастерам: ошибка дороже.").captionStyle().fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
            .padding(16).softCard()
        }
    }

    /// Свёрнуто — самое выгодное и всё, что уже отмечено.
    private var first: [OwnHands.Offer] {
        let best = Set(offers.sorted { $0.saves > $1.saves }.prefix(3).map(\.id))
        return offers.filter { $0.mine || best.contains($0.id) }
    }

    private func head(_ sum: (saves: Double, evenings: Int)) -> String {
        guard sum.saves > 0 else { return "Отметьте работу — и сумма упадёт".tr }
        return String(format: "Сбережёте %@ · %@ по 3 часа".tr, MoneyText.short(sum.saves), Self.evenings(sum.evenings))
    }

    /// «3 вечера».
    static func evenings(_ count: Int) -> String {
        AppLanguage.isRussian ? "\(count) " + RussianAmount.plural(count, "вечер", "вечера", "вечеров") : String(format: "вечеров: %lld".tr, count)
    }

    private func row(_ offer: OwnHands.Offer) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { toggle(offer.id) } } label: {
            HStack(spacing: 12) {
                MaketCheckMark(on: offer.mine)
                VStack(alignment: .leading, spacing: 1) {
                    Text(offer.job.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: Self.evenings(offer.evenings)).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(verbatim: "−" + MoneyText.short(offer.saves)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(offer.mine ? Theme.success : Theme.ink)
            }
            .padding(.vertical, 8).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(offer.mine ? .isSelected : [])
    }
}

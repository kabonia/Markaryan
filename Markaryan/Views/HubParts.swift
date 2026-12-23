import SwiftUI

// Мелкие детали, общие для плиток «Денег» и «Сметы»: переключатель разделов, плитка-ссылка, цена функции.

struct HubSectionPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let segments: [PillSegment<Value>]
    @Environment(\.dynamicTypeSize) private var typeSize

    init(selection: Binding<Value>, segments: [PillSegment<Value>]) {
        _selection = selection
        self.segments = segments
    }

    var body: some View {
        if typeSize >= .xLarge {
            ScrollView(.horizontal, showsIndicators: false) {
                PillSegmented(selection: $selection, segments: segments)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 2)
            }
            .padding(.vertical, -10)
        } else {
            PillSegmented(selection: $selection, segments: segments)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Плитка‑ссылка вкладки‑хаба: объёмный значок, название, подпись и у платных функций — цена.
struct HubLinkTile: View {
    let icon: String
    let palette: IconPalette
    let title: String
    let subtitle: String
    /// Вид платной функции для `BillingCenter.credits(for:)` («vision», «smeta»…); nil — без цены.
    var priceKind: String? = nil

    init(icon: String, palette: IconPalette, title: String, subtitle: String, priceKind: String? = nil) {
        self.icon = icon
        self.palette = palette
        self.title = title
        self.subtitle = subtitle
        self.priceKind = priceKind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GradientIconTile(icon, palette: palette, size: 44)
            Spacer(minLength: 0)
            Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Text(subtitle.tr).font(.footnote).foregroundStyle(Theme.muted)
                .lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if let priceKind { HubPriceCaption(kind: priceKind) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
        .softCard()
    }
}

/// Цена платной функции под плиткой, как `PaidNote`: «Из пакета × 3», «Стоит [2 кредита]» (оценка — «Около»/«От»/«До»)
/// или чёрная метка «бесплатно». Пока цены не пришли с сервера — ничего.
struct HubPriceCaption: View {
    @ObservedObject private var billing = BillingCenter.shared
    let kind: String

    init(kind: String) {
        self.kind = kind
    }

    var body: some View {
        if let packs = billing.me?.packs?[BillingView.packKey(kind)], packs > 0, billing.me?.enabled == true {
            HStack(spacing: 4) {
                Text("Из пакета").foregroundStyle(Theme.muted)
                Image(systemName: "shippingbox.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(verbatim: "× \(packs)").foregroundStyle(Theme.ink).monospacedDigit()
            }
            .font(.footnote.weight(.bold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        } else if let credits = kind == "priceEstimate25" ? billing.priceEstimateCredits(items: BillingCenter.priceItemsLimit) : billing.credits(for: kind) {
            HStack(spacing: 6) {
                if billing.isEstimate(kind) { Text(prefix).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
                MaketPriceTag(credits: credits)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        } else if billing.me != nil {
            MaketPriceTag(credits: 0)
        }
    }

    private var prefix: String {
        guard billing.isEstimate(kind) else { return "Стоит".tr }
        return (kind == "priceEstimate25" ? "До" : kind == "smeta" && billing.smetaByContent ? "От" : "Около").tr
    }
}


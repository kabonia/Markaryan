import SwiftUI

// Мелкие детали, общие для плиток «Денег» и «Сметы»: переключатель разделов, плитка-ссылка, цена функции.

/// Цена платной функции под плиткой, как `PaidNote`: «Из пакета × 3», «Стоит [2 кредита]» (оценка — «Около»/«От»/«До»)
/// или чёрная метка «бесплатно». Пока цены не пришли с сервера — ничего.
struct HubPriceCaption: View {
    @ObservedObject private var billing = BillingCenter.shared
    let kind: String

    init(kind: String) {
        self.kind = kind
    }

    var body: some View {
        if kind == AIWork.quoteCheck.rawValue {
            // Чтение сметы и сверка цен — две работы: одна цена «от N», как на самом экране.
            if billing.me != nil { Text(verbatim: billing.price(.quoteCheck).text).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink) }
        } else {
            single
        }
    }

    @ViewBuilder private var single: some View {
        if let packs = billing.me?.packs?[BillingView.packKey(kind)], packs > 0, billing.me?.enabled == true {
            HStack(spacing: 4) {
                Text("Из пакета").foregroundStyle(Theme.muted)
                Image(systemName: "shippingbox.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(verbatim: "× \(packs)").foregroundStyle(Theme.ink).monospacedDigit()
            }
            .font(.footnote.weight(.semibold))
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

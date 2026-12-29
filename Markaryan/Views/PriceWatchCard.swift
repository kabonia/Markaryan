import SwiftUI

// MARK: - «Смета сама следит за ценами»: что подешевело и выключатель
// Правила — Core/PriceWatch.swift, запрос и уведомление — PriceWatch+App.swift.

struct PriceWatchCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var watcher = PriceWatcher.shared
    @Environment(\.openPlace) private var open

    var body: some View {
        let object = PriceWatcher.key(store), drops = watcher.watch.drops(of: object)
        if watcher.works, let list = watcher.watch.byObject[object], !list.isEmpty {
            if let top = drops.first, watcher.watch.on { news(top, drops.dropFirst(), object) } else { quiet(list) }
        }
    }

    /// «Ламинат подешевел на 12 % — сбережёте ≈ 10 400 ₽».
    private func news(_ top: PriceDrop, _ others: ArraySlice<PriceDrop>, _ object: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: String(format: "%@: дешевле на %lld %%".tr, top.title.tr, top.percent)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: String(format: "Купите сейчас — сбережёте ≈ %@".tr, MoneyText.short(top.saves))).font(.body.weight(.semibold)).foregroundStyle(Theme.success)
                Text(verbatim: price(top)).font(.subheadline).foregroundStyle(Theme.muted)
                ForEach(others) { item in
                    Text(verbatim: item.title.tr + " −\(item.percent) % · ≈ " + MoneyText.short(item.saves)).font(.subheadline).foregroundStyle(Theme.ink)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            MaketButtonRow {
                MaketButton(title: "Где купить", icon: "cart") { open(.compareShops) }
                MaketButton(title: "Понятно", primary: false) { withAnimation(.snappy) { watcher.seen(object) } }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.successTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// «было 1 450, стало 1 276 ₽ за м² — средняя цена города».
    private func price(_ item: PriceDrop) -> String {
        String(format: "было %@, стало %@ за %@ — средняя цена города".tr, CalculationEngine.format(item.was.rounded()), MoneyText.full(item.now), item.unit.tr)
    }

    private func quiet(_ list: [WatchedMaterial]) -> some View {
        Toggle(isOn: Binding(get: { watcher.watch.on }, set: { watcher.set($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Следить за ценами").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: about(list)).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).softCard()
    }

    private func about(_ list: [WatchedMaterial]) -> String {
        guard watcher.watch.on else { return "скажем, когда материал из сметы подешевеет".tr }
        let names = list.sorted { $0.quantity > $1.quantity }.prefix(3).map { $0.title.tr.lowercased() }.joined(separator: ", ")
        return String(format: "%@ — скажем, когда подешевеет".tr, names)
    }
}

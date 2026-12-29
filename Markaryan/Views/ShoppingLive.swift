import SwiftUI

// MARK: - «Закупка» в магазине: экран блокировки, напоминание у магазина, замена
// Логика — Core/ShoppingActivityCenter.swift и Core/MaterialFit.swift; сам список — ShoppingListView.swift.

/// Две строки для похода в магазин: список на экране блокировки и напоминание, когда рядом нужный магазин.
struct ShoppingStoreCard: View {
    let project: String
    /// Есть что взять. Всё уже в корзине — на экран блокировки ставить нечего.
    let isOpen: Bool
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var activity = ShoppingActivityCenter.shared
    @ObservedObject private var nearby = ShopNearbyCenter.shared
    @State private var nearOn = ShopNearbyCenter.shared.isOn

    var body: some View {
        let isLive = activity.project == project
        VStack(spacing: 0) {
            if isLive || isOpen {
                Button {
                    Haptics.tap()
                    if isLive { activity.stop() } else { activity.start(store, project) }
                } label: {
                    row(isLive ? "Список на экране блокировки" : "Показать на экране блокировки",
                        note: activity.blocked ? "Включите «Эфир активности» в Настройках iPhone" : isLive ? "отмечайте «Взял», не открывая приложение" : "«Взял» — прямо оттуда, в магазине", bad: activity.blocked) {
                        Image(systemName: isLive ? "checkmark.circle.fill" : "lock.iphone").font(.title3.weight(.semibold)).foregroundStyle(isLive ? Theme.success : Theme.accent)
                    }
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityAddTraits(isLive ? .isSelected : [])
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            Toggle(isOn: Binding(get: { nearOn }, set: { set($0) })) { words("Напомнить у магазина", note: note.text, bad: note.bad) }
                .padding(.vertical, 10).frame(minHeight: 60)
        }
        .padding(.horizontal, 16).softCard()
        .onChange(of: nearby.state) { _, _ in nearOn = nearby.isOn }
    }

    private func set(_ on: Bool) {
        nearOn = on
        Haptics.selection()
        Task {
            await nearby.setOn(on, store)
            nearOn = nearby.isOn
        }
    }

    private var note: (text: String, bad: Bool) {
        switch nearby.state {
        case .searching: return ("ищем магазины на карте…".tr, false)
        case .on(let count) where count > 0: return (String(format: "следим за магазинами: %lld".tr, count), false)
        case .noPlace: return ("Укажите адрес объекта — найдём магазины".tr, true)
        case .noStores: return ("Карта не нашла магазинов рядом. Проверьте интернет".tr, true)
        case .denied: return ("Нужен доступ к геопозиции — включите в Настройках".tr, true)
        case .blocked: return ("Уведомления выключены в настройках iPhone".tr, true)
        case .off, .on: return ("проезжаете мимо — скажем, что взять".tr, false)
        }
    }

    private func row<Mark: View>(_ title: String, note: String, bad: Bool, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(spacing: 12) {
            words(title, note: note.tr, bad: bad)
            mark()
        }
        .padding(.vertical, 10).frame(minHeight: 60).contentShape(Rectangle())
    }

    private func words(_ title: String, note: String, bad: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: note).font(.footnote).foregroundStyle(bad ? Theme.danger : Theme.muted)
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Нет в магазине? Замена

/// «Нет в магазине»: до трёх замен, которые подойдут по свойствам, и одна, которую брать нельзя.
struct ShoppingSwapSheet: View {
    let item: ShoppingItem
    let wet: Bool
    let swaps: [MaterialFit.Swap]
    let choose: (MaterialFit.Swap) -> Void
    /// «Поискать в других магазинах».
    let compare: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MaketFitSheet(guess: 460) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    WindowHeader(title: "Чем заменить")
                    Text(verbatim: item.name.tr + (wet ? " · " + "для мокрой комнаты".tr : "")).font(.subheadline).foregroundStyle(Theme.muted)
                }
                if swaps.contains(where: \.fits) {
                    VStack(spacing: 0) {
                        ForEach(swaps) { swap in
                            if swap.fits { good(swap) } else { bad(swap) }
                            if swap.id != swaps.last?.id { MWDivider() }
                        }
                    }
                    .padding(.horizontal, 16).softCard()
                    Text("Подбираем по свойствам материала. Перед покупкой сверьтесь с надписью на упаковке.").font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Надёжной замены по свойствам мы не знаем. Спросите продавца или посмотрите этот же товар в других магазинах.").font(.body).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { dismiss(); compare() } label: { SecondaryActionLabel(title: "Поискать в других магазинах", icon: "bag") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .presentationDragIndicator(.visible)
    }

    private func good(_ swap: MaterialFit.Swap) -> some View {
        Button {
            Haptics.success()
            choose(swap)
            dismiss()
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: swap.name.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: [swap.why.tr, swap.shop ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if let change = change(swap) { Text(verbatim: change).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(change.hasPrefix("−") ? Theme.success : Theme.ink).fixedSize() }
                Image(systemName: "arrow.left.arrow.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            .padding(.vertical, 12).frame(minHeight: 60).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func bad(_ swap: MaterialFit.Swap) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: swap.name.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.muted).strikethrough()
                Text(verbatim: swap.why.tr).font(.subheadline).foregroundStyle(Theme.danger)
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            StatusTag("нельзя", kind: .danger)
        }
        .padding(.vertical, 12).frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }

    /// «+40 ₽» за упаковку, когда знаем обе цены.
    private func change(_ swap: MaterialFit.Swap) -> String? {
        guard let price = swap.price else { return nil }
        guard let old = item.plannedPrice, abs(price - old) >= 1 else { return CalculationEngine.money(price) }
        return (price > old ? "+" : "−") + CalculationEngine.money(abs(price - old))
    }
}

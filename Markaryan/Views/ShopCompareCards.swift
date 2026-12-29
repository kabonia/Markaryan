import SwiftUI

// MARK: - «Сравнить магазины»: карточки экрана
//
// Ответ, магазины полосами, позиции с ценами, поиск и его итог. Собирает их Views/ShopCompareView.swift.

// MARK: Ответ

/// Один магазин и несколько: сумма, сколько позиций есть, и разница на одних и тех же позициях. Касание — что раскладываем.
struct ShopAnswerCard: View {
    let advice: ShopAdvice
    /// Где эти магазины; nil — карта их не нашла: про дорогу молчим.
    var roads: ShopRoads? = nil
    @Binding var variant: ShopVariant
    /// Открыть маршрут по выбранному варианту в Картах.
    var route: (() -> Void)? = nil

    private var isChoice: Bool { advice.one != nil && advice.many != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let one = advice.one {
                ShopOption(caption: caption(one), name: one.shop.title, plan: one.plan, count: advice.count,
                           on: isChoice ? variant == .one : nil) { pick(.one) }
            }
            if isChoice { Rectangle().fill(Theme.hairline).frame(height: 1).accessibilityHidden(true) }
            if let many = advice.many {
                ShopOption(caption: advice.lowest ? "По самым низким ценам" : "В нескольких магазинах — дешевле", name: ShopWords.shops(many.parts.count),
                           plan: many, count: advice.count, on: isChoice ? variant == .many : nil) { pick(.many) }
            }
            if let line = lead ?? difference { Text(verbatim: line).font(.headline.weight(.semibold)).foregroundStyle(Theme.accent) }
            if let road { Text(verbatim: road).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted) }
            if let route {
                Button { Haptics.tap(); route() } label: {
                    Label("Маршрут", systemImage: "arrow.triangle.turn.up.right.diamond").font(.body.weight(.semibold)).foregroundStyle(Theme.onHero)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if let warning { Label(warning, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .maketHero()
    }

    private func pick(_ next: ShopVariant) {
        guard isChoice, variant != next else { return }
        Haptics.selection()
        withAnimation(.snappy) { variant = next }
    }

    private func caption(_ one: ShopAdvice.One) -> String {
        if advice.many == nil { return "Выгоднее всего — в одном магазине" }
        return one.rivals > 0 ? "В одном магазине дешевле всего" : "Больше всего позиций в одном магазине"
    }

    /// Выбран один магазин: на сколько он дешевле других, если купить в них то же самое.
    private var lead: String? {
        guard advice.many == nil || variant == .one, let lead = advice.lead else { return nil }
        if lead.to - lead.from < 1 { return String(format: "Дешевле, чем %@, на %@".tr, lead.next.title, ShopWords.money(lead.from)) }
        return String(format: "Дешевле других на %@ — %@".tr, ShopWords.money(lead.from), ShopWords.money(lead.to))
    }

    /// Дорога выбранного варианта; для нескольких магазинов — что остаётся от выгоды после лишних километров.
    private var road: String? {
        guard let roads, let plan = (variant == .one ? advice.one?.plan ?? advice.many : advice.many ?? advice.one?.plan), let way = roads.cost(plan), way.km >= 1 else { return nil }
        let line = String(format: "Дорога ≈ %lld км, это ≈ %@".tr, Int(way.km.rounded()), ShopWords.money(way.money))
        guard variant == .many || advice.one == nil, let both = advice.way(roads), both.net >= 1, both.many > both.one else { return line }
        return line + ". " + String(format: "С её вычетом выгода — %@".tr, ShopWords.money(both.net))
    }

    /// Разницу считаем на позициях, которые есть в обоих вариантах: суммы сверху — за разное число позиций.
    private var difference: String? {
        guard let same = advice.same else {
            guard advice.one == nil, let many = advice.many else { return nil }
            let most = String(format: "В одном магазине — не больше %@.".tr, ShopWords.items(advice.fullest, of: advice.count))
            return many.items < advice.count ? most : [most, "В нескольких есть всё.".tr].joined(separator: " ")
        }
        let items = ShopWords.items(same.items)
        if same.saving >= 1 { return String(format: "Те же %@ — дешевле на %@".tr, items, ShopWords.money(same.saving)) }
        if same.saving > -1 { return String(format: "Те же %@ — столько же, зато есть и остальное".tr, items) }
        return String(format: "Те же %@ — дороже на %@, зато есть и остальное".tr, items, ShopWords.money(-same.saving))
    }

    private var warning: String? {
        let old = max(advice.one?.plan.stale ?? 0, advice.many?.stale ?? 0)
        return old > 0 ? String(format: "Есть цены старше двух недель (%lld) — проверьте на сайте".tr, old) : nil
    }
}

/// Строка ответа: «В одном магазине дешевле всего» · Лемана ПРО · 84 300 ₽ · 14 из 18 позиций.
private struct ShopOption: View {
    /// Русский ключ.
    let caption: String
    let name: String
    let plan: ShopPlan
    let count: Int
    /// Выбран ли этот вариант; nil — вариант один, выбирать нечего.
    let on: Bool?
    let action: () -> Void

    var body: some View {
        if let on {
            Button(action: action) { face }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityAddTraits(on ? .isSelected : [])
        } else {
            face.accessibilityElement(children: .combine)
        }
    }

    private var face: some View {
        HStack(alignment: .top, spacing: 12) {
            if let on { MaketCheckMark(on: on).padding(.top, 2) }
            VStack(alignment: .leading, spacing: 3) {
                Text(caption.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
                figures
                Text(verbatim: details).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }

    /// Имя и сумма в строку; не помещаются (длинное имя, крупный шрифт, iPhone SE) — друг под другом.
    private var figures: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title.lineLimit(1)
                Spacer(minLength: 4)
                sum
            }
            VStack(alignment: .leading, spacing: 0) {
                title
                sum
            }
        }
    }

    private var title: some View {
        Text(verbatim: name).maketFont(22, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.onHero)
    }

    private var sum: some View {
        Text(verbatim: ShopWords.money(plan.total)).maketFont(26, .semibold, relativeTo: .title).tracking(-0.8).monospacedDigit()
            .foregroundStyle(Theme.onHero).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText(value: plan.total))
    }

    /// «14 из 18 позиций · с доставкой 990 ₽», у нескольких — ещё и какие магазины.
    private var details: String {
        var parts = [ShopWords.items(plan.items, of: count)]
        if plan.delivery > 0 { parts.append(String(format: "с доставкой %@".tr, ShopWords.money(plan.delivery))) }
        let line = parts.joined(separator: " · ")
        guard plan.parts.count > 1 else { return line }
        let names = plan.parts.map(\.shop.title).joined(separator: ", ")
        return line + "\n" + names
    }
}

// MARK: Поиск и заметки

/// Ищем: сколько позиций, где и сколько ждать. Уйти можно — найденное ляжет в закупку само.
struct ShopRunningCard: View {
    let items: Int
    let city: String
    let since: Date

    var body: some View {
        AIWaitCard(.shopPrices, stage: String(format: "Ищем цены: %@".tr, ShopWords.items(items)) + " · " + city, startedAt: since,
                   expected: ShopSearch.expected(items))
    }
}

/// Поиск не вышел: что случилось и что нажать. `primary` — на экране нет другой жёлтой кнопки.
struct ShopFailureCard: View {
    let failure: ShopSearch.Failure
    let primary: Bool
    let retry: () -> Void
    let topUp: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text((failure.needsTopUp ? "Не хватает кредитов" : "Поиск не получился").tr).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                    Text(verbatim: failure.text).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ShopCloseButton(action: close)
            }
            if failure.needsTopUp { MaketButton(title: "Пополнить", icon: "plus", primary: primary, fill: true, action: topUp) }
            MaketButton(title: "Повторить", icon: "arrow.clockwise", primary: primary && !failure.needsTopUp, fill: true, action: retry)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .softCard()
    }
}

/// Поиск закончился: сколько нашли и до скольких не дошли.
struct ShopFoundCard: View {
    let found: ShopSearch.Found
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: found.priced > 0 ? "checkmark.circle.fill" : "magnifyingglass").font(.title3.weight(.semibold))
                .foregroundStyle(found.priced > 0 ? Theme.success : Theme.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: ShopSearch.text(found)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if let note = found.note { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
                if found.skipped > 0 {
                    Text(verbatim: String(format: "Не успели посмотреть: %@. Они остались для следующего поиска.".tr, ShopWords.items(found.skipped)))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ShopCloseButton(action: close)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .softCard()
    }
}

/// Крестик карточки: круг, как все крестики приложения, цель касания 44 pt.
struct ShopCloseButton: View {
    let action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 36, height: 36).quietPlate(in: Circle()).tapArea(4)
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text("Скрыть"))
    }
}

/// Заметка с кнопкой или без: чего не хватает и как это исправить.
struct ShopNoteCard<Action: View>: View {
    /// Русский ключ или готовая строка.
    let title: String
    let text: String
    let action: Action

    init(title: String, text: String, @ViewBuilder action: () -> Action) {
        self.title = title
        self.text = text
        self.action = action()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title.tr).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .softCard()
    }
}

extension ShopNoteCard where Action == EmptyView {
    init(title: String, text: String) { self.init(title: title, text: text) { EmptyView() } }
}

/// Строка чека похожа на позицию закупки, но не наверняка: спрашиваем.
struct ShopQuestionCard: View {
    let price: ShopPrice
    let need: ShopNeed
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Это тот же товар?").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                line("В чеке: %@", price.product + ", " + ShopWords.each(price.price, package, unit: need.unit))
                Text(verbatim: price.shop.title + " · " + ShopWords.source(price)).font(.subheadline).foregroundStyle(Theme.muted)
                line("В закупке: %@", need.name.trNumbers)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MaketButtonRow {
                MaketButton(title: "Да, тот же", primary: false, fill: true) { answer(true) }
                MaketButton(title: "Нет, другой", primary: false, fill: true) { answer(false) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .softCard()
    }

    private var package: ShoppingPackage? {
        guard price.size != 1 else { return nil }
        return need.pack.flatMap { $0.size == price.size ? $0 : nil } ?? ShoppingPackage(kind: need.pack?.kind ?? .pack, size: price.size, unit: need.unit)
    }

    private func line(_ key: String, _ value: String) -> some View {
        Text(verbatim: String(format: key.tr, value)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
    }
}

// MARK: Магазин полосой

/// Магазин: сколько позиций есть — полосой, сумма за них и сумма за общие с другими магазинами позиции.
struct ShopScoreRow: View {
    let score: ShopScore
    let count: Int
    let shared: Int
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: score.shop.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: ShopWords.money(score.total)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
                }
                MaketRuler(progress: Double(score.items) / Double(max(count, 1)), height: 14).accessibilityHidden(true)
                Text(verbatim: details).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var details: String {
        var parts = [ShopWords.items(score.items, of: count)]
        if let common = score.common, shared > 0, shared < score.items {
            parts.append(String(format: "на общих %lld — %@".tr, shared, ShopWords.money(common)))
        }
        if score.delivery > 0 { parts.append(String(format: "с доставкой %@".tr, ShopWords.money(score.delivery))) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Позиция и её цены

/// Позиция: сколько нужно и до четырёх цен. Касание цены — «Купить здесь», касание названия — подробности.
struct ShopRowCard: View {
    let row: ShopTable.Row
    let item: ShoppingItem?
    let choose: (ShopOffer) -> Void
    let open: () -> Void

    private var good: [ShopOffer] { row.offers.filter { !$0.odd } }
    /// Четыре самые выгодные; выбранная видна всегда.
    private var shown: [ShopOffer] {
        let top = Array(good.prefix(4))
        guard let taken = good.first(where: { item?.isTaken($0) == true }), !top.contains(taken) else { return top }
        return Array(top.prefix(3)) + [taken]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.tap(); open() } label: {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.need.name.trNumbers).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: ShopWords.need(row.need)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if row.offers.count > shown.count {
                        Text(verbatim: String(format: "ещё %lld".tr, row.offers.count - shown.count)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).padding(.top, 4).accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityHint(Text("Все цены и своя цена"))
            ForEach(shown) { offer in
                MWDivider()
                ShopOfferButton(offer: offer, need: row.need, best: good.count > 1 && offer.id == row.best?.id, taken: item?.isTaken(offer) == true) { choose(offer) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 2)
        .softCard()
    }
}

/// Цена магазина: сумма за нужное количество, почём упаковка, откуда и когда. Касание — «Купить здесь».
struct ShopOfferButton: View {
    let offer: ShopOffer
    let need: ShopNeed
    /// Самая низкая из нескольких.
    let best: Bool
    /// Этот магазин и эта цена уже стоят в закупке.
    let taken: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                MaketCheckMark(on: taken, size: 24)
                VStack(alignment: .leading, spacing: 3) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            name.lineLimit(1)
                            Spacer(minLength: 4)
                            sum
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            name
                            sum
                        }
                    }
                    Text(verbatim: ShopWords.each(offer, need)).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    Text(verbatim: ShopWords.source(offer.price)).font(.footnote).foregroundStyle(Theme.muted)
                    if !tags.isEmpty { FlowLayout(spacing: 6) { ForEach(tags) { MaketTag($0.id, kind: $0.kind) } }.padding(.top, 2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(taken ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(Text("Купить здесь"))
    }

    private var name: some View { Text(verbatim: offer.shop.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink) }

    private var sum: some View {
        Text(verbatim: ShopWords.money(offer.total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1)
    }

    /// Метка: русский ключ и вид.
    private struct Tag: Identifiable {
        let id: String
        let kind: MaketTag.Kind
    }

    private var tags: [Tag] {
        var out: [Tag] = []
        if best { out.append(Tag(id: "дешевле", kind: .action)) }
        if offer.odd { out.append(Tag(id: "похоже на ошибку", kind: .danger)) }
        if offer.stale { out.append(Tag(id: "проверьте", kind: .quiet)) }
        if offer.price.analog { out.append(Tag(id: "похожий товар", kind: .quiet)) }
        return out
    }
}

/// Позиция без цены: сколько нужно и искали ли её.
struct ShopUnpricedRow: View {
    let row: ShopTable.Row
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.need.name.trNumbers).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: details).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("Вписать цену").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.horizontal, 12).frame(minHeight: 40).quietPlate()
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var details: String {
        let need = ShopWords.need(row.need)
        guard let day = row.searched else { return need }
        return need + " · " + String(format: "искали %@, цен нет".tr, ShoppingList.dayText(day))
    }
}

// MARK: Низ экрана

/// «Разложить по магазинам» со второй строкой — что именно.
struct ShopApplyButton: View {
    let plan: ShopPlan
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text((plan.parts.count > 1 ? "Разложить по магазинам" : "Купить всё здесь").tr).maketFont(19, .semibold).tracking(-0.2)
                Text(verbatim: note).font(.subheadline.weight(.semibold))
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .maketButtonPlate(.primary)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .nikaOrbAvoids()
    }

    private var note: String {
        let place = plan.parts.count > 1 ? ShopWords.shops(plan.parts.count) : plan.parts[0].shop.title
        return place + " · " + ShopWords.items(plan.items)
    }
}

/// Разложено: закупка и сообщение тому, кто поедет. Словом не помещается — значком.
struct ShopDoneButtons: View {
    let message: String
    let open: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            MaketButtonRow {
                openButton
                ShareLink(item: message) { MaketButtonFace(title: "Отправить", kind: .second) }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            HStack(spacing: 10) {
                openButton
                ShareLink(item: message) {
                    Image(systemName: "square.and.arrow.up").font(.title3.weight(.semibold)).frame(width: 60).maketButtonPlate(.second, wide: true).frame(width: 64)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text("Отправить"))
            }
        }
        .nikaOrbAvoids()
    }

    private var openButton: some View { MaketButton(title: "Открыть закупку", primary: true, fill: true, action: open) }
}

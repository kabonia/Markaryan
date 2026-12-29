import SwiftUI
import StoreKit

// MARK: - «Кредиты»: один экран на всё приложение
// Остаток и на что его хватит, наборы App Store, итог покупки, все цены, пакеты, «На что ушли», «Восстановить покупки».
// Что продаётся и какими словами — Core/CreditOffers.swift, цены работ — Core/AIPrices.swift, покупает — BillingCenter.
// Правило App Store 3.1.1: в приложении только покупки через Apple, на оплату в других местах не ссылаемся.

/// Имя прежнее: его зовут все «Пополнить». Открыт по‑старому (`NavigationLink`, лист) — сам заводит страницу места, чтобы
/// «На что ушли» и «Написать оператору» открывались внутри, а не закрывали всё, что под ним.
struct BillingView: View {
    /// Сколько кредитов не хватило там, откуда пришли: строка сверху и набор, которого хватит.
    var missing: Int? = nil
    @Environment(\.placePage) private var page
    @Environment(\.creditsMissing) private var asked

    var body: some View {
        if page?.place != .credits {
            PlaceView(.credits).environment(\.creditsMissing, missing)
        } else {
            CreditsScreen(missing: missing ?? asked)
        }
    }
}

/// «Кредиты» окном поверх камеры, студии или листа: «Закрыть» возвращает к начатому.
struct CreditsWindow: View {
    var missing: Int? = nil
    var body: some View { PlaceWindow(.credits).environment(\.creditsMissing, missing) }
}

private struct CreditsMissingKey: EnvironmentKey { static let defaultValue: Int? = nil }

extension EnvironmentValues {
    /// Сколько кредитов не хватило делу, из которого открыли «Кредиты».
    var creditsMissing: Int? {
        get { self[CreditsMissingKey.self] }
        set { self[CreditsMissingKey.self] = newValue }
    }
}

// MARK: - Экран

private struct CreditsScreen: View {
    let missing: Int?
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Карточка выбирает, большая кнопка внизу покупает.
    @State private var selectedID: String?
    @State private var showPrices = false
    @State private var showPacks = false
    @State private var autopayOff = false
    /// Посчитали в «Сколько мне нужно» и своих не хватило.
    @State private var planned: Int?

    /// Оплата включена или сервер ещё не ответил: предложения App Store показываем и тогда — купленное засчитается, когда
    /// вернётся связь.
    private var sells: Bool { billing.me?.enabled != false }
    /// Деньги ушли — вместо наборов только итог.
    private var settled: Bool { billing.outcome?.paid == true }

    private var selected: CreditOffer? {
        let shelf = billing.shelf
        return shelf.all.first { $0.id == selectedID } ?? shelf.suggested(missing: planned ?? missing)
    }

    var body: some View {
        Group {
            if sells, !settled, let offer = selected {
                content.maketPinned { buyBar(offer) }
            } else {
                content
            }
        }
        .screenBackground()
        .pageTitle(Text("Кредиты"))
        .helperScreen("Кредиты")
        .featureIntro(.billing)
        .holdsScreen(billing.busy)
        .task { await billing.refresh() }
        // Закрыли экран — прошлый итог больше не новость; «кредиты придут сами» досылается и без экрана.
        .onDisappear { if !billing.busy, billing.outcome?.stays != true { billing.outcome = nil } }
        .confirmationDialog("Выключить автопродление?", isPresented: $autopayOff, titleVisibility: .visible) {
            Button("Выключить", role: .destructive) { Task { await billing.setAutopay(false) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Включить его снова в приложении нельзя.")
        }
    }

    private var content: some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Color.clear.frame(height: 0).id("top")
                if let outcome = billing.outcome { CreditsOutcomeCard(outcome: outcome, missing: missing, back: { dismiss() }) }
                CreditsBalanceCard(missing: settled ? nil : missing)
                if billing.me?.enabled == false {
                    InfoNote(text: "Сейчас все функции бесплатны. Когда включится оплата, баланс и цены появятся здесь.")
                } else {
                    if billing.me != nil, !settled { planner }
                    if !settled { offers }
                    Text(verbatim: CreditGift.meaning(rate: billing.rate)).font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
                }
                rows
                footer
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
            .animation(.snappy, value: billing.outcome)
        }
        .refreshable { await billing.refresh() }
        // «Восстановить покупки» — внизу, а итог — сверху: показываем его, а не оставляем искать.
        .onChange(of: billing.outcome) { _, now in if now != nil { withAnimation { reader.scrollTo("top", anchor: .top) } } }
        }
    }

    /// «Сколько мне нужно?» — посчитать до покупки, а не после.
    private var planner: some View {
        NavigationLink { CreditsPlanner { planned = $0; selectedID = nil } } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Сколько мне нужно?").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Отметьте, что хотите сделать, — скажем, хватит ли").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            .padding(16)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: Что купить

    @ViewBuilder private var offers: some View {
        let shelf = billing.shelf
        if shelf.isEmpty {
            CreditsOffersWait()
        } else {
            if !shelf.packs.isEmpty {
                SectionHeader("Пополнить")
                packs(shelf)
            }
            let other = (shelf.estimate.map { [$0] } ?? []) + shelf.bundles + shelf.subscriptions
            ForEach(other) { offer in
                CreditsOfferRow(offer: offer, picked: selected?.id == offer.id, pick: { pick(offer) })
            }
            .disabled(billing.busy)
            if billing.russia { russia }
        }
    }

    /// Наборы в ряд; на крупном шрифте — столбиком, иначе цена рвётся.
    @ViewBuilder private func packs(_ shelf: CreditShelf) -> some View {
        let layout = typeSize.isBig ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(shelf.packs) { offer in
                CreditsPackCard(offer: offer, picked: selected?.id == offer.id, best: shelf.best?.id == offer.id, pick: { pick(offer) })
            }
        }
        .padding(.top, 8)
        .disabled(billing.busy)
    }

    private func pick(_ offer: CreditOffer) {
        Haptics.selection()
        withAnimation(.snappy(duration: 0.2)) { selectedID = offer.id }
    }

    /// Российский App Store карты не принимает: говорим до кнопки, а не после отказа.
    private var russia: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text(verbatim: PaymentNote.russia).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "info.circle.fill") }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            MaketLink("Спросить оператора") { open(.support) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .softCard(fill: Theme.panelRaised)
    }

    // MARK: Закреплённая кнопка

    @ViewBuilder private func buyBar(_ offer: CreditOffer) -> some View {
        let product = billing.product(offer)
        let trial = product.flatMap { BillingView.trialLine($0) }
        Button { Haptics.tap(); Task { await billing.buy(offer) } } label: {
            MaketButtonFace(title: buyTitle(offer, trial: trial != nil))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(billing.busy)
        VStack(spacing: 2) {
            if let trial { Text(verbatim: trial).fontWeight(.semibold).foregroundStyle(Theme.ink) }
            Text(verbatim: offer.terms)
            if trial != nil, let note = billing.trialNote { Text(verbatim: note) }
        }
        .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func buyTitle(_ offer: CreditOffer, trial: Bool) -> String {
        if billing.busy { return "App Store проводит оплату…" }
        return trial ? "Попробовать бесплатно" : offer.buy
    }

    // MARK: Строки

    private var rows: some View {
        VStack(spacing: 14) {
            if sells, billing.me != nil {
                CreditsFold(title: "Все цены", detail: "за каждую работу ИИ", clip: "calc", symbol: "tag.fill", open: $showPrices) { CreditsPriceList() }
            }
            let units = PackUnit.list(billing.me?.packs ?? [:])
            if !units.isEmpty {
                CreditsFold(title: "Ваши пакеты", detail: "тратятся раньше кредитов", clip: "box", symbol: "shippingbox.fill", open: $showPacks) { CreditsPackList(units: units) }
            }
            MaketActionGroup {
                PlaceRow(.creditsHistory, "clock.arrow.circlepath", "На что ушли", "списания, возвраты и покупки", last: !sells)
                if sells {
                    MaketActionRow(symbol: "arrow.clockwise", title: "Восстановить покупки", detail: "если меняли iPhone или Apple ID",
                                   enabled: !billing.busy, chevron: false) { Task { await billing.restore() } }
                }
            }
            if let pay = billing.me?.autopay { autopay(pay) }
        }
    }

    /// Автопродление, оформленное не в App Store, в приложении можно только выключить (правило 3.1.1).
    private func autopay(_ pay: BillingMe.Autopay) -> some View {
        Toggle(isOn: Binding(get: { pay.on }, set: { on in if !on { autopayOff = true } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Автопродление подписки").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: pay.on ? (pay.title ?? "включено".tr) : "выключено".tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .disabled(!pay.on)
        .padding(16).softCard()
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sells {
                Label("ИИ не справился — кредиты вернутся сами.", systemImage: "arrow.uturn.backward.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { legal }
                VStack(alignment: .leading, spacing: 4) { legal }
            }
            .font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 2).padding(.top, 2)
    }

    @ViewBuilder private var legal: some View {
        Link(destination: BillingView.termsURL) { Text("Условия использования").maketWordLink().frame(minHeight: 44) }
        if let privacy = BillingView.privacyURL {
            Link(destination: privacy) { Text("Политика конфиденциальности").maketWordLink().frame(minHeight: 44) }
        }
    }
}

// MARK: - Остаток

/// Самоцвет, число и на что его хватит. Нет связи — прежний остаток с пометкой и одно «Повторить» на весь экран.
struct CreditsBalanceCard: View {
    var missing: Int? = nil
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Самоцвет изредка поворачивается, как монета на ребре.
    @State private var turned = false

    var body: some View {
        VStack(spacing: 6) {
            if billing.me?.enabled != false { gem }
            number
            ForEach(lines, id: \.self) { line in
                Text(verbatim: line).font(.body).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if billing.serverFailed { offline }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
    }

    private var gem: some View {
        CreditGem(size: 116)
            .rotation3DEffect(.degrees(turned ? 360 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .background { Circle().fill(Theme.fill.opacity(0.3)).frame(width: 150, height: 150).blur(radius: 44) }
            .padding(.top, 6)
            .task {
                guard !reduceMotion else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(turned ? 7 : 2.4))
                    guard !Task.isCancelled else { return }
                    turned = false
                    withAnimation(.easeInOut(duration: 1.1)) { turned = true }
                }
            }
    }

    @ViewBuilder private var number: some View {
        if billing.me?.enabled == false {
            Text(verbatim: billing.balance.text).font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
        } else if let credits = billing.shownCredits {
            VStack(spacing: 0) {
                MaketCountUp(value: Double(credits)) { "\(Int($0.rounded()))" }
                    .maketFont(76, .thin, relativeTo: .largeTitle, digits: true).tracking(-3)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(verbatim: CreditsText.word(credits)).font(.headline.weight(.semibold))
            }
            .foregroundStyle(Theme.ink)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: CreditsText.count(credits)))
        } else if billing.serverFailed {
            Text(verbatim: billing.balance.text).font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
        } else {
            SkeletonBlock(height: 48, radius: 12).frame(width: 150).accessibilityLabel(Text(verbatim: billing.balance.text))
        }
    }

    private var lines: [String] {
        var all: [String] = []
        guard let credits = billing.shownCredits, billing.me?.enabled != false else { return all }
        if let missing, missing > 0 {
            all.append(CreditsText.missing(missing))
        } else if let gift = CreditGift.line(billing.me) {
            all.append(gift)
        } else if let line = CreditBuys.line(credits, me: billing.me) {
            all.append(line)
        }
        if let plan = billing.me?.plan { all.append(plan.line()) }
        return all
    }

    private var offline: some View {
        VStack(spacing: 10) {
            Label { Text(verbatim: note).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "wifi.exclamationmark") }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
            MaketButton(title: "Повторить", icon: "arrow.clockwise", primary: false) { Task { await billing.retryOffers() } }
                .disabled(billing.offersState == .loading)
        }
        .padding(.top, 6)
    }

    private var note: String {
        billing.shownCredits == nil ? "Проверьте интернет: сервер не ответил.".tr : "Нет связи — это последний известный остаток.".tr
    }
}

// MARK: - Предложения

/// Наборов ещё нет: загрузка или «не пришли». «Повторить» здесь — только если его нет в карточке остатка.
private struct CreditsOffersWait: View {
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        if billing.offersState == .loading {
            HStack(spacing: 8) { ForEach(0..<3, id: \.self) { _ in SkeletonBlock(height: 128, radius: Theme.Radius.card) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Загружаем наборы…"))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Наборы не загрузились").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("App Store не ответил. Проверьте интернет.").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if !billing.serverFailed {
                    MaketButton(title: "Повторить", icon: "arrow.clockwise", primary: false) { Task { await billing.retryOffers() } }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
        }
    }
}

/// Набор: самоцвет с числом, цена и сколько выходит за один.
private struct CreditsPackCard: View {
    let offer: CreditOffer
    let picked: Bool
    let best: Bool
    let pick: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        Button(action: pick) {
            VStack(spacing: 2) {
                HStack(spacing: 5) {
                    CreditGem(size: 22)
                    Text(verbatim: "\(offer.credits ?? 0)").maketFont(27, .semibold, relativeTo: .title, digits: true).tracking(-0.8)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: CreditsText.count(offer.credits ?? 0)))
                Text(verbatim: offer.shown).font(.headline.weight(.semibold)).padding(.top, 8)
                if let each = offer.each { Text(verbatim: each).font(.footnote).multilineTextAlignment(.center).foregroundStyle(picked ? Theme.accentDeep : Theme.muted) }
            }
            .foregroundStyle(picked ? Theme.accentDeep : Theme.ink)
            .lineLimit(2).minimumScaleFactor(0.75)
            .padding(.vertical, 16).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { shape.fill(picked ? Theme.accentTint : Theme.panel) }
            .overlay { shape.strokeBorder(picked ? Theme.fill : Theme.hairline, lineWidth: picked ? 3 : 1) }
            .overlay(alignment: .top) { if best { MaketTag("Выгоднее", kind: .dark).offset(y: -13) } }
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// «Смета по проекту», другой пакет или подписка — строкой: что внутри и цена.
private struct CreditsOfferRow: View {
    let offer: CreditOffer
    let picked: Bool
    let pick: () -> Void
    @ObservedObject private var billing = BillingCenter.shared

    private var clip: String { if case .estimate = offer.kind { return "docs" } else { return "box" } }

    private var note: String? {
        if case .subscription(let credits) = offer.kind {
            return credits > 0 ? String(format: "%@ каждый месяц".tr, CreditsText.count(credits)) : nil
        }
        return offer.detail
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        Button(action: pick) {
            HStack(spacing: 12) {
                GradientIconTile("shippingbox.fill", size: 48, clip: clip)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: offer.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if let note { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
                    if let trial = billing.product(offer).flatMap({ BillingView.trialLine($0) }) {
                        Text(verbatim: trial).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success)
                    } else {
                        Text(verbatim: offer.shown).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                MaketCheckMark(on: picked)
            }
            .padding(14)
            .background { shape.fill(Theme.panel) }
            .overlay { shape.strokeBorder(picked ? Theme.fill : Theme.hairline, lineWidth: picked ? 3 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

// MARK: - Итог покупки

/// Чем кончилось: крупно — что случилось, строкой — что дальше, и одна кнопка по делу.
private struct CreditsOutcomeCard: View {
    let outcome: PurchaseOutcome
    let missing: Int?
    let back: () -> Void
    @ObservedObject private var billing = BillingCenter.shared
    @State private var writing = false

    private var symbol: String {
        switch outcome.tone {
        case .success: return "checkmark.circle.fill"
        case .info: return "clock.fill"
        case .problem: return "exclamationmark.triangle.fill"
        }
    }

    private var ink: Color {
        switch outcome.tone {
        case .success: return Theme.success
        case .info: return Theme.sky
        case .problem: return Theme.warning
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.title.weight(.semibold)).foregroundStyle(ink).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: outcome.title).font(.title2.weight(.semibold)).tracking(-0.6).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: outcome.detail(russia: billing.russia, signedIn: LoginCenter.shared.me != nil)).font(.body).foregroundStyle(Theme.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .onAppear { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        .sheet(isPresented: $writing) { NavigationStack { SupportComposeView(topic: outcome.letter.topic, feature: "Кредиты", text: outcome.letter.text) } }
    }

    @ViewBuilder private var buttons: some View {
        if outcome == .onItsWay {
            MaketButton(title: billing.resending ? "Проверяем…" : "Проверить", icon: "arrow.clockwise", primary: false, fill: true) {
                Task { await billing.resendUnfinished() }
            }
            .disabled(billing.resending)
        }
        if outcome.needsOperator {
            Button { Haptics.tap(); writing = true } label: { SecondaryActionLabel(title: "Написать оператору", icon: "bubble.left") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        if outcome.paid {
            // Пришли за нехваткой — возвращаем к начатому делу; пришли сами — просто закрыть карточку.
            PrimaryButton(title: missing == nil ? "Закрыть" : "Вернуться к делу", icon: "checkmark") {
                billing.outcome = nil
                if missing != nil { back() }
            }
        } else {
            MaketLink("Понятно", chevron: false) { billing.outcome = nil }
        }
    }
}

// MARK: - Цены и пакеты

/// Раскрывающаяся карточка: заголовок строкой, содержимое — здесь же, без перехода.
private struct CreditsFold<Content: View>: View {
    let title: String
    let detail: String
    let clip: String
    let symbol: String
    @Binding var open: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.tap(); withAnimation(.snappy) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    MaketActionRowLabel(symbol: symbol, title: title, detail: detail, chevron: false, clip: clip)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(open ? "Развёрнуто" : "Свёрнуто"))
            if open { content.padding(.bottom, 14) }
        }
        .padding(.horizontal, 14).padding(.vertical, 2)
        .softCard(radius: 22)
    }
}

/// Цена каждой работы ИИ — те же слова, что на плитках и кнопках.
private struct CreditsPriceList: View {
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(AIWork.priceList) { work in
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { words(work).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 6); price(work) }
                    VStack(alignment: .leading, spacing: 6) { words(work); price(work) }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
            Text("Точную цену покажем до запуска. Выйдет дешевле — разницу вернём. Скан, рулетка, калькуляторы и расчёт по ценам города — бесплатно.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    /// В списке плашка ни к чему: самоцвет и число.
    @ViewBuilder private func price(_ work: AIWork) -> some View {
        if let amount = CreditAmount(billing.price(work).text, size: 17, look: .plain, ink: Theme.ink) { amount } else { AIPriceTag(work) }
    }

    private func words(_ work: AIWork) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(work.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: work == .question ? NikaPayText.rule(billing.me?.questions) : work.note.tr)
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
    }
}

private struct CreditsPackList: View {
    let units: [PackUnit]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(units) { unit in
                HStack(spacing: 10) {
                    Text(unit.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 6)
                    PackTag(count: unit.left)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
            Text("Пока в пакете есть единицы, функции не тратят кредиты. Если ИИ не справился — единица возвращается.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }
}

// MARK: - Подписка: пробный период и ссылки (требования App Store)

extension BillingView {
    /// Под каким ключом сервер хранит остаток пакета (названия и цены функций — AIWork и AIPrices).
    static func packKey(_ kind: String) -> String { BillingMe.packKey(kind) }

    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static var privacyURL: URL? { (AIServerConfig.marketURL ?? AIServerConfig.baseURL)?.appendingPathComponent("privacy") }

    static func hasFreeTrial(_ product: Product) -> Bool {
        product.subscription?.introductoryOffer.map { $0.paymentMode == .freeTrial } ?? false
    }

    /// «7 дней бесплатно, затем $12.99 / месяц» — пока человек не брал пробный период.
    @MainActor static func trialLine(_ product: Product) -> String? {
        guard BillingCenter.shared.trialEligible, hasFreeTrial(product), let offer = product.subscription?.introductoryOffer else { return nil }
        return String(format: "%@ бесплатно, затем %@".tr, StorePrice.period(offer.period), StorePrice.shown(product))
    }
}

extension BillingCenter {
    /// Что входит в пробный период — честно и рядом с кнопкой.
    var trialNote: String? {
        guard trialEligible, let trial = me?.trial, storeProducts.contains(where: { BillingView.hasFreeTrial($0) }) else { return nil }
        return String(format: "Пробный период — %lld кредитов на пробу, полный пакет подписки — после первой оплаты. Отменить можно в любой момент в настройках Apple ID; если отменить до конца пробного периода, списания не будет.".tr, trial.credits)
    }
}

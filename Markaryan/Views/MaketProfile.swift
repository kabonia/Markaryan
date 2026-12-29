import SwiftUI

// MARK: - «Профиль»: одно окно из картинки в шапке
// Кто вы (касание картинки — «Ваше фото», имени — реквизиты), кредиты, четыре частых раздела, «Простой вид» и остальное строками. Настройки, уведомления и разрешения —
// SettingsViews.swift, данные и удаление — DataAccountView.swift, версия и служебное — AboutView.swift. Имя — одно на приложение
// (`UserName`), меняют его в «Имя и реквизиты».

struct MaketProfileView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @ObservedObject private var login = LoginCenter.shared
    @AppStorage(MaketUserName.key) private var ownName = ""
    @AppStorage(HomeSimple.key) private var simple = false

    private var name: String? { UserName.shown(own: ownName, signer: company.profile.signerName) }
    private var letter: String { UserName.letter(own: ownName, signer: company.profile.signerName) ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                person
                signIn
                ProfileCreditsCard().padding(.top, 4)
                tiles
                simpleRow
                rows
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle(Text("Профиль"))
        .helperScreen("Профиль")
        .task { await support.refresh() }
        .task { await login.refresh() }
    }

    /// Картинка — сменить фото, имя — реквизиты; имени ещё нет — тем же касанием спрашиваем его.
    private var person: some View {
        HStack(spacing: 16) {
            PlaceLink(place: .profileFace) {
                ProfileFaceTile(letter: letter, size: 80)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Day.ink)
                            .frame(width: 30, height: 30).background(Theme.onScene, in: Circle())
                            .overlay { Circle().strokeBorder(Theme.background, lineWidth: 2.5) }
                            .offset(x: 5, y: 3)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel(Text("Сменить фото"))
            naming
        }
    }

    private var naming: some View {
        PlaceLink(place: .requisites) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name ?? "Как к вам обращаться?".tr).maketFont(27, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    if let second {
                        Text(verbatim: second).font(.subheadline).foregroundStyle(Theme.muted)
                            .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "pencil").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44).background(Theme.panel, in: Circle()).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Изменить имя и реквизиты"))
    }

    /// Гостю — вход, вошедшему — его номер или почта. Сервер вход не включил — строки нет.
    @ViewBuilder private var signIn: some View {
        if let me = login.me {
            MaketActionGroup { PlaceRow(.account, "person.crop.circle.badge.checkmark", "Аккаунт", LoginKind.allCases.lazy.compactMap(me.shown).first ?? "", last: true) }
        } else if login.state.works {
            MaketActionGroup { PlaceRow(.account, "person.crop.circle.badge.plus", "Войти в аккаунт", "объекты и кредиты — на всех ваших телефонах", last: true) }
        }
    }

    /// Компания, если она вписана; имени нет — зачем оно; иначе сколько объектов.
    private var second: String? {
        let firm = company.profile.company.trimmingCharacters(in: .whitespacesAndNewlines)
        if !firm.isEmpty { return firm }
        if name == nil { return "имя — для приветствия и ваших документов".tr }
        let count = store.ownObjects
        return count > 0 ? String(format: "Объектов: %lld".tr, count) : nil
    }

    private var tiles: some View {
        MaketIconTiles {
            PlaceLink(place: .settings) { MaketIconTile(symbol: "gearshape", title: "Настройки") }
            PlaceLink(place: .help) { MaketIconTile(symbol: "questionmark.circle", title: "Помощь") }
            PlaceLink(place: .myFiles) { MaketIconTile(symbol: "folder", title: "Файлы") }
            ShareLink(item: AppLink.invite) { MaketIconTile(symbol: "paperplane", title: "Другу") }
                .accessibilityLabel(Text("Отправить другу"))
        }
    }

    /// «Простой вид»: на «Главной» остаётся одно дело и крупные кнопки.
    private var simpleRow: some View {
        Toggle(isOn: $simple.animation(.snappy)) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Простой вид").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("крупные кнопки на «Главной»").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(minHeight: 68)
        .softCard(radius: 22)
        .onChange(of: simple) { _, _ in Haptics.selection() }
    }

    private var rows: some View {
        MaketActionGroup {
            contact
            PlaceRow(.requisites, "person.text.rectangle", "Имя и реквизиты", "для предложений, договоров и актов", clip: "passport")
            PlaceRow(.siri, "mic", "Siri и виджеты", "записать трату, не открывая приложение", clip: "voice")
            PlaceRow(.privacy, "lock", "Данные и аккаунт", "согласие на ИИ, выгрузить, удалить", clip: "shield")
            PlaceRow(.about, "info.circle", "О приложении", "версия, отправить другу", last: true)
        }
    }

    /// Оператор ответил — строка ведёт прямо в этот разговор.
    @ViewBuilder private var contact: some View {
        if let answered = support.tickets.first(where: support.isUnread) {
            PlaceLink(place: .ticket(answered.id)) {
                MaketActionRowLabel(symbol: "bubble.left", title: "Написать нам", detail: String(format: "ответ по обращению №%lld".tr, answered.number),
                                    value: "новый ответ".tr, valueKind: .warning, separator: true)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            PlaceRow(.support, "bubble.left", "Написать нам", "ответит живой человек")
        }
    }
}

/// Самоцвет, остаток словами, на что хватит и «Пополнить»: вся карточка ведёт в «Кредиты». Загрузка — без «0» и прочерка.
private struct ProfileCreditsCard: View {
    @ObservedObject private var billing = BillingCenter.shared

    private var off: Bool { billing.me?.enabled == false }
    /// Не загрузилось и прошлого остатка нет: сначала повторить.
    private var failed: Bool { billing.me == nil && billing.serverFailed && billing.shownCredits == nil }

    var body: some View {
        Group {
            if failed {
                Button { Haptics.tap(); Task { await billing.refreshBalance() } } label: { card }
            } else {
                PlaceLink(place: off ? .creditsHistory : .credits) { card }
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .task { if billing.me == nil { await billing.refreshBalance() } }
    }

    private var card: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                if !off { CreditGem(size: 58) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: amount).maketFont(27, .semibold, relativeTo: .title, digits: true).tracking(-0.8)
                        .foregroundStyle(Theme.ink).contentTransition(.numericText()).lineLimit(2).minimumScaleFactor(0.7)
                    if let line { Text(verbatim: line).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if off { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true) }
            }
            if failed { MaketButtonFace(title: "Повторить", icon: "arrow.clockwise", kind: .primary) } else if !off { MaketButtonFace(title: "Пополнить", kind: .primary) }
        }
        .padding(18)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).fill(Theme.accentTint)
                .overlay(alignment: .topLeading) { Circle().fill(Theme.fill.opacity(0.26)).frame(width: 190, height: 190).blur(radius: 60).offset(x: -40, y: -60) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Сервер ещё молчит — последний известный остаток, как в шапке и в «Кредитах».
    private var amount: String {
        billing.me == nil ? billing.shownCredits.map(CreditsText.count) ?? billing.balance.text : billing.balance.text
    }

    private var line: String? {
        guard !off else { return "На что ушли кредиты".tr }
        guard let credits = billing.shownCredits else { return nil }
        if billing.me == nil, billing.serverFailed { return "Нет связи — это последний известный остаток.".tr }
        return CreditGift.line(billing.me) ?? CreditBuys.line(credits, me: billing.me)
    }
}

// MARK: Выбор темы

/// Выбор темы — три карточки с видом экрана: «Чёрный», «Светлый» и «Авто» (по солнцу).
/// Цвета карточек постоянные — каждая показывает свою тему, какая бы ни стояла сейчас.
struct MaketThemeChooser: View {
    @Binding var mode: AppearanceMode

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppearanceMode.allCases) { item in
                swatch(item)
            }
        }
    }

    private func swatch(_ item: AppearanceMode) -> some View {
        let selected = item == mode
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            guard item != mode else { return }
            Haptics.selection()
            mode = item
        } label: {
            VStack(spacing: 7) {
                preview(item)
                    .frame(maxWidth: .infinity)
                    .frame(height: 76)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(selected ? Theme.fill : Theme.stroke, lineWidth: selected ? 2.5 : 1))
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.body.weight(.semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Theme.onAccent, Theme.fill)
                                .padding(6)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text(item.title.tr)
                    .font(.footnote.weight(selected ? .bold : .semibold))
                    .foregroundStyle(selected ? Theme.ink : Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.25), value: selected)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(Text(item.title.tr))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func preview(_ item: AppearanceMode) -> some View {
        switch item {
        case .day: ThemeSwatchFace(day: true)
        case .evening: ThemeSwatchFace(day: false)
        case .auto:
            HStack(spacing: 0) {
                ThemeSwatchFace(day: true, showsPlate: false).frame(maxWidth: .infinity).clipped()
                ThemeSwatchFace(day: false, showsPlate: false).frame(maxWidth: .infinity).clipped()
            }
            .overlay {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(8)
                    .background(Theme.fill, in: MaketPlate())
            }
        }
    }
}

/// Лицо карточки темы: страница темы, на ней карточка с «Аа» и жёлтой кнопкой.
private struct ThemeSwatchFace: View {
    let day: Bool
    var showsPlate = true

    var body: some View {
        ZStack {
            page
            if showsPlate {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "Аа").font(.system(size: 17, weight: .semibold)).foregroundStyle(ink)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.fill).frame(width: 44, height: 12)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    private var page: Color { Theme.rgb(day ? 0xECECE9 : 0x0B0B0C) }
    private var card: Color { Theme.rgb(day ? 0xFFFFFF : 0x1A1A1C) }
    private var ink: Color { Theme.rgb(day ? 0x17181A : 0xF5F5F2) }
}

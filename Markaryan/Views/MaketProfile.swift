import SwiftUI

// MARK: - «Профиль»: одно окно из плитки с буквой
// Кто вы, кредиты и восемь строк. Настройки, уведомления и разрешения — SettingsViews.swift, данные и удаление — DataAccountView.swift,
// версия и служебное — AboutView.swift. Имя — одно на приложение (`UserName`), меняют его в «Имя и реквизиты».

struct MaketProfileView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @StateObject private var files = FilesCenter()
    @AppStorage(MaketUserName.key) private var ownName = ""

    private var name: String? { UserName.shown(own: ownName, signer: company.profile.signerName) }
    private var letter: String { UserName.letter(own: ownName, signer: company.profile.signerName) ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                person
                ProfileCreditsCard().maketAppear(1)
                rows.maketAppear(2)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle(Text("Профиль"))
        .pageTitleMode()
        .helperScreen("Профиль")
        .task { await support.refresh() }
        .task { files.load(store) }
    }

    /// Плитка с буквой и имя; имени ещё нет — тем же касанием спрашиваем его.
    private var person: some View {
        PlaceLink(place: .requisites) {
            HStack(spacing: 14) {
                MaketAvatarTile(letter: letter, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name ?? "Как к вам обращаться?".tr).font(.title2.weight(.semibold)).tracking(-0.6).foregroundStyle(Theme.ink)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Text(verbatim: second).font(.subheadline).foregroundStyle(Theme.muted)
                        .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "pencil").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Изменить имя и реквизиты"))
    }

    /// Компания, если она вписана; имени нет — зачем оно; иначе сколько объектов.
    private var second: String {
        let firm = company.profile.company.trimmingCharacters(in: .whitespacesAndNewlines)
        if !firm.isEmpty { return firm }
        return name == nil ? "имя — для приветствия и ваших документов".tr : String(format: "Объектов: %lld".tr, store.objects.count)
    }

    private var rows: some View {
        MaketActionGroup {
            PlaceRow(.requisites, "person.text.rectangle", "Имя и реквизиты", "для предложений, договоров и актов", clip: "passport")
            PlaceRow(.settings, "gearshape", "Настройки", "город, единицы, оформление, уведомления")
            PlaceRow(.help, "questionmark.circle", "Помощь и видеоуроки", "ролики, инструкции и частые вопросы", clip: "reel")
            contact
            PlaceRow(.myFiles, "folder", "Мои файлы", "рендеры, прогулки, ролики, проверки", clip: "photo",
                     value: files.loaded && !files.entries.isEmpty ? String(files.entries.count) : nil)
            PlaceRow(.siri, "mic", "Siri и виджеты", "записать трату, не открывая приложение", clip: "voice")
            PlaceRow(.privacy, "lock", "Данные и аккаунт", "согласие на ИИ, выгрузить, удалить", clip: "shield")
            PlaceRow(.about, "info.circle", "О приложении", "версия, отправить другу, оценить", last: true)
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

/// Остаток и «Пополнить»: на что хватит — словами, загрузка — без «0» и прочерка.
private struct ProfileCreditsCard: View {
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.openPlace) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: billing.balance.text).maketFont(30, .semibold, relativeTo: .largeTitle, digits: true).tracking(-0.9)
                    .foregroundStyle(Theme.onHero).contentTransition(.numericText())
                if let line { Text(verbatim: line).font(.subheadline).foregroundStyle(Theme.onHeroMuted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if billing.me?.enabled == false {
                MaketButton(title: "На что ушли", icon: nil, primary: false, fill: true) { open(.creditsHistory) }
            } else {
                MaketButton(title: "Пополнить", icon: "plus", fill: true) { open(.credits) }
            }
        }
        .maketHero(padding: 18)
        .task { if billing.me == nil { await billing.refreshBalance() } }
    }

    private var line: String? {
        guard billing.me?.enabled != false, let credits = billing.shownCredits else { return nil }
        return CreditGift.line(billing.me) ?? CreditBuys.line(credits, me: billing.me)
    }
}

// MARK: Выбор темы

/// Выбор темы — три карточки с видом экрана: «День» (светлый бетон), «Вечер» (графит) и «Авто» (по солнцу).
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
                    .overlay(shape.strokeBorder(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 2.5 : 1))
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

    private var page: Color { Theme.rgb(day ? 0xECECE9 : 0x17181A) }
    private var card: Color { Theme.rgb(day ? 0xFFFFFF : 0x26282B) }
    private var ink: Color { Theme.rgb(day ? 0x17181A : 0xF5F5F2) }
}

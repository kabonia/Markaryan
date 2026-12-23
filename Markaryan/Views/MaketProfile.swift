import SwiftUI
import UserNotifications
import StoreKit

// MARK: - «Макет · Профиль и поддержка»: профиль, настройки, данные и аккаунт, уведомления. Что присылать — Core/NotifyPrefs.swift,
// архив и удаление — Core/AccountData.swift. Прежний подробный профиль — «Все настройки».

// MARK: Профиль

struct MaketProfileView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @ObservedObject private var contacts = ContactsBook.shared
    /// «Как к вам обращаться?» — имя для приветствия и плитки в шапке.
    @AppStorage(MaketUserName.key) private var ownName = ""
    @State private var askingName = false
    @State private var draftName = ""

    private var name: String {
        let own = ownName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        let p = company.profile
        if !p.signerName.isEmpty { return p.signerName }
        if !p.company.isEmpty { return p.company }
        return "Мой профиль".tr
    }

    private var initials: String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first.map(String.init) }.joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }

    var body: some View {
        let unread = support.tickets.first { support.isUnread($0) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { draftName = ownName; askingName = true } label: { person }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .accessibilityHint(Text("Как к вам обращаться"))
                creditsCard.maketAppear(1)
                groupTitle("Мой ремонт")
                group {
                    link("house", "Мои объекты", "квартиры и дома — открыть или переключить", "\(store.objects.count)", .objects)
                    link("person.2", "Мастера и магазины", "телефоны бригады и поставщиков", "\(contacts.contacts.count)") { ContactsBookView() }
                    link("folder", "Мои файлы", "фото, акты, чеки и PDF по объекту", "\(store.projectPhotos.count)", .myFiles)
                }
                .maketAppear(2)
                groupTitle("Приложение")
                group {
                    link("gearshape", "Настройки", "город для цен, единицы, тема, голос Ники", nil) { MaketSettingsView() }
                    link("bell", "Уведомления", "что присылать: платежи, доставки, фото дня", nil) { MaketNotificationsView() }
                    link("lock", "Данные и аккаунт", "выгрузить всё архивом или удалить", nil) { MaketDataAccountView() }
                }
                .maketAppear(3)
                groupTitle("Помощь")
                group {
                    link("headphones", "Поддержка", unread.map { String(format: "ответ по обращению №%lld".tr, $0.number) } ?? "написать нам, если что‑то не получается",
                         nil, dot: unread != nil) { SupportView() }
                    link("questionmark.circle", "Все функции", "с ценами и роликами", nil, .allFunctions)
                    link("slider.horizontal.3", "Все настройки", "полный список: компания для КП, расчёты и остальное", nil) { ProfileTabView() }
                }
                .maketAppear(4)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground() }
        .navigationTitle(Text("Профиль"))
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Профиль")
        .task { await support.refresh() }
        .alert("Как к вам обращаться?", isPresented: $askingName) {
            TextField("Имя", text: $draftName).textContentType(.givenName)
            Button("Сохранить") { ownName = String(draftName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Имя видно только на этом iPhone — в приветствии на главной.")
        }
    }

    /// Плитка с буквами, имя и карандаш: касание — «Как к вам обращаться?».
    private var person: some View {
        HStack(spacing: 14) {
            Text(initials).font(.title2.weight(.bold)).foregroundStyle(Theme.onAccent)
                .frame(width: 64, height: 64).background(Theme.fill, in: MaketPlate())
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(String(format: "Объектов: %lld".tr, store.objects.count)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Image(systemName: "pencil").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var creditsCard: some View {
        let credits = billing.me?.enabled == true ? billing.me?.credits : nil
        let design = MaketPrice.credits(.photoDesign) ?? 0
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Кредиты").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
                Group {
                    if let credits { MaketCountUp(value: Double(credits)) { "\(Int($0.rounded()))" } } else { Text(verbatim: "—") }
                }
                .maketFont(40, .black, relativeTo: .largeTitle, digits: true).tracking(-1.2).foregroundStyle(Theme.onHero)
                if let credits, design > 0 {
                    Text(String(format: "хватит на %lld дизайнов по фото".tr, credits / design)).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
                } else {
                    Text("нужны только для ИИ: дизайн, рендер, смета по файлам").font(.subheadline).foregroundStyle(Theme.onHeroMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            NavigationLink { MaketCreditsView() } label: {
                MaketButtonFace(title: "Пополнить", wide: false)
            }
        }
        .maketHero()
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }

    /// Подпись над группой строк: о чём эта группа.
    private func groupTitle(_ title: String) -> some View {
        SectionHeader(title).padding(.top, 6).padding(.bottom, -4)
    }

    /// Экран, у которого есть место: второго такого же не заводим.
    private func link(_ symbol: String, _ title: String, _ detail: String?, _ value: String?, _ place: AppPlace) -> some View {
        PlaceLink(place: place) { MaketProfileRow(symbol: symbol, title: title, detail: detail, value: value, dot: false) }
            .buttonStyle(.plain)
    }

    private func link<Destination: View>(_ symbol: String, _ title: String, _ detail: String?, _ value: String?, dot: Bool = false,
                                         @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink { destination() } label: { MaketProfileRow(symbol: symbol, title: title, detail: detail, value: value, dot: dot) }
            .buttonStyle(.plain)
    }
}

struct MaketProfileRow: View {
    let symbol: String
    /// Русский ключ.
    let title: String
    /// Уже переведено или русский ключ.
    var detail: String? = nil
    var value: String? = nil
    var dot = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.body).foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                if let detail, !detail.isEmpty { Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer(minLength: 6)
            if dot { Circle().fill(Theme.danger).frame(width: 8, height: 8) }
            if let value { Text(value).font(.subheadline).foregroundStyle(Theme.muted) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: Настройки

struct MaketSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var appearance = AppearanceCenter.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @State private var imperial = Units.imperial
    @State private var pickRegion = false
    @AppStorage(HumanVoice.speakKey) private var speaks = true
    @State private var hintsReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header("Цены и единицы")
                card {
                    Button { pickRegion = true } label: {
                        MaketProfileRow(symbol: "globe", title: "Регион и цены", detail: "по этому городу считаются смета и закупка", value: store.userRegion?.city ?? store.projectCity)
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 14) {
                        icon("ruler")
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Единицы").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text("в чём показывать размеры").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Picker("Единицы", selection: $imperial) {
                            Text("м, м²").tag(false)
                            Text("ft").tag(true)
                        }
                        .pickerStyle(.segmented).frame(width: 130)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    Button { openSettings() } label: {
                        MaketProfileRow(symbol: "character.bubble", title: "Язык", detail: "меняется в настройках iPhone",
                                        value: Locale.current.localizedString(forLanguageCode: AppLanguage.code) ?? AppLanguage.code)
                    }
                    .buttonStyle(.plain)
                }
                header("Вид")
                card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            icon(appearance.mode.icon)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Тема").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text("«Авто» — днём светлая, вечером тёмная").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                        }
                        MaketThemeChooser(mode: $appearance.mode)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    Button { openSettings() } label: {
                        MaketProfileRow(symbol: "textformat.size", title: "Крупный текст", detail: "меняется в настройках iPhone")
                    }
                    .buttonStyle(.plain)
                    NavigationLink { MaketPermissionsView() } label: {
                        MaketProfileRow(symbol: "hand.raised", title: "Разрешения", detail: "камера, фото, микрофон — что разрешено")
                    }
                    .buttonStyle(.plain)
                }
                header("Ника")
                card {
                    toggleRow("mic", "Отвечать голосом", "Ника читает ответы вслух", isOn: $speaks)
                    NavigationLink { AssistantSettingsView() } label: {
                        MaketProfileRow(symbol: "brain", title: "Память, голос и ответы", detail: "что Ника помнит об объекте и как отвечает",
                                        value: "\(memory.memory.facts.count)")
                    }
                    .buttonStyle(.plain)
                }
                header("Подсказки")
                card {
                    Button {
                        MaketHintStore.resetAll()
                        Haptics.success()
                        hintsReset = true
                    } label: {
                        MaketProfileRow(symbol: "lightbulb", title: "Показать подсказки заново",
                                        detail: hintsReset ? "Готово — подсказки снова появятся на экранах" : "закрытые подсказки на экранах вернутся")
                    }
                    .buttonStyle(.plain)
                }
                card {
                    NavigationLink { AboutAppView() } label: {
                        MaketProfileRow(symbol: "info.circle", title: "О приложении", value: Brand.name + " · " + Brand.appVersion)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background { MeshBackground() }
        .navigationTitle(Text("Настройки"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $pickRegion) { RegionPickerView() }
        .onChange(of: imperial) { _, value in Units.imperial = value; Haptics.selection() }
    }

    private func header(_ title: String) -> some View {
        SectionHeader(title).padding(.top, 4)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.body).foregroundStyle(Theme.ink)
            .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func toggleRow(_ symbol: String, _ title: String, _ detail: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 14) {
            icon(symbol)
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                if let detail { Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted) }
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

// MARK: Уведомления

struct MaketNotificationsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var states: [NotifyKind: Bool] = [:]
    @State private var quiet = NotifyPrefs.quiet
    @State private var denied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("Только то, что ждёт вас. Остальное — в ленте объекта, без звука.", systemImage: "bell")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Label("Уведомления выключены в настройках iPhone — включить", systemImage: "exclamationmark.triangle")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    }
                }
                section("Ждут вас", "со звуком", kinds: NotifyKind.shown)
                Text("Тихие часы").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                HStack(spacing: 14) {
                    Image(systemName: "moon").font(.body).foregroundStyle(Theme.ink)
                        .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Не беспокоить").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("кроме «везут сегодня»").font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(verbatim: "22:00–8:00").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Toggle("", isOn: $quiet).labelsHidden()
                }
                .padding(12)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .padding(16)
        }
        .background { MeshBackground() }
        .navigationTitle(Text("Уведомления"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            for kind in NotifyKind.shown { states[kind] = NotifyPrefs.isOn(kind) }
        }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            denied = settings.authorizationStatus == .denied
        }
        .onChange(of: quiet) { _, value in NotifyPrefs.quiet = value }
    }

    private func section(_ title: String, _ note: String, kinds: [NotifyKind]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(note.tr).font(.footnote).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 0) {
                ForEach(kinds) { kind in
                    HStack(spacing: 14) {
                        Image(systemName: kind.symbol).font(.body).foregroundStyle(Theme.ink)
                            .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kind.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            if !kind.detail.isEmpty { Text(kind.detail.tr).font(.footnote).foregroundStyle(Theme.muted) }
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { states[kind] ?? NotifyPrefs.isOn(kind) },
                                                 set: { value in
                                                     states[kind] = value
                                                     NotifyPrefs.set(kind, value)
                                                     if kind == .tasks { store.syncReminders() }
                                                     if kind == .payments || kind == .deliveries { store.syncMoneyReminders() }
                                                     Haptics.selection()
                                                 }))
                            .labelsHidden().tint(Theme.accent)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                }
            }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }
}

// MARK: Данные и аккаунт

struct MaketDataAccountView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var access = ObjectAccessCenter.shared
    @State private var size: Int64 = 0
    @State private var archive: URL?
    @State private var preparing = false
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var deleted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Ваши данные").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                card {
                    if let archive {
                        ShareLink(item: archive) {
                            MaketProfileRow(symbol: "square.and.arrow.up", title: "Отправить архив", detail: archive.lastPathComponent)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button { Task { await prepare() } } label: {
                            HStack {
                                MaketProfileRow(symbol: "arrow.down.doc", title: "Выгрузить всё", detail: "планы, сметы, фото, акты — архивом")
                                if preparing { ProgressView().padding(.trailing, 12) }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(preparing)
                    }
                    PlaceLink(place: .whoSees) {
                        MaketProfileRow(symbol: "eye", title: "Кто видит объект", detail: access.summary(store.activeProjectID ?? AppStore.looseWorkID))
                    }
                    .buttonStyle(.plain)
                    .task(id: store.activeProjectID) { await access.freshen(store.activeProjectID ?? AppStore.looseWorkID, store: store) }
                    NavigationLink { ObjectMediaView() } label: {
                        MaketProfileRow(symbol: "photo.on.rectangle", title: "Фото и файлы",
                                        detail: ByteCountFormatter.string(fromByteCount: size, countStyle: .file) + " · " + String(format: "%lld фото".tr, store.projectPhotos.count))
                    }
                    .buttonStyle(.plain)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(Theme.danger) }
                Label("Фото уходят в ИИ только для вашей задачи — с ценой до запуска. Мастера видят только своё.", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Без входа тоже можно").font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("Всё хранится на этом iPhone и переезжает на новый вместе с резервной копией iCloud. Вход через Apple или по номеру — скоро: тогда семья и бригада зайдут по ссылке.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("Документы").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                card {
                    if let privacy = BillingView.privacyURL {
                        Link(destination: privacy) { MaketProfileRow(symbol: "doc.text", title: "Политика конфиденциальности") }.buttonStyle(.plain)
                    }
                    Link(destination: BillingView.termsURL) { MaketProfileRow(symbol: "doc.text", title: "Условия использования") }.buttonStyle(.plain)
                }
                card {
                    Button { confirmDelete = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "trash").font(.body).foregroundStyle(Theme.danger)
                                .frame(width: 34, height: 34).background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Удалить аккаунт").font(.body.weight(.semibold)).foregroundStyle(Theme.danger)
                                Text("сначала предложим выгрузить всё").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background { MeshBackground() }
        .navigationTitle(Text("Данные и аккаунт"))
        .navigationBarTitleDisplayMode(.inline)
        .task { size = await Task.detached(priority: .utility) { AccountData.size() }.value }
        .confirmationDialog("Удалить аккаунт?", isPresented: $confirmDelete, titleVisibility: .visible) {
            if archive == nil {
                Button("Сначала выгрузить всё") { Task { await prepare() } }
            }
            Button("Удалить всё", role: .destructive) {
                // Общие объекты и ссылки: закроются сейчас или при следующем запуске, даже если данные уже стёрты.
                ObjectSync.farewell(store)
                AccountData.scheduleWipe()
                deleted = true
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Удалятся объекты, фото, сметы, кредиты на балансе и настройки на этом iPhone. Общие объекты закроются, ссылки перестанут открываться. Вернуть будет нельзя. Подписку отменяют в настройках App Store.")
        }
        .alert("Аккаунт удалён", isPresented: $deleted) {
            Button("Закрыть приложение", role: .destructive) { exit(0) }
        } message: {
            Text("Данные сотрутся при следующем запуске — приложение откроется как новое.")
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }

    private func prepare() async {
        preparing = true
        error = nil
        defer { preparing = false }
        do {
            let made = try await AccountData.archive(store)
            archive = made.url
            error = made.warning
            made.warning == nil ? Haptics.success() : Haptics.warning()
        } catch {
            self.error = "Не удалось собрать архив: ".tr + error.localizedDescription
        }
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
                                .font(.body.weight(.bold))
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
                    .font(.title3.weight(.bold))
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
                    Text(verbatim: "Аа").font(.system(size: 17, weight: .black)).foregroundStyle(ink)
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

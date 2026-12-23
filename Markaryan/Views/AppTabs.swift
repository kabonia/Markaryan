import SwiftUI
import StoreKit
import Contacts
import ContactsUI

// MARK: - Объёмные плитки для строк: палитра по смыслу значка

extension IconPalette {
    /// Палитра плитки по имени SF Symbol: одинаковые по смыслу строки окрашены одинаково во всём приложении.
    static func forSymbol(_ symbol: String) -> IconPalette {
        let rules: [(String, IconPalette)] = [
            ("cart", .orange), ("receipt", .orange), ("hammer", .orange), ("paint", .orange),
            ("doc", .blue), ("questionmark", .blue), ("globe", .blue), ("viewfinder", .blue), ("camera", .blue),
            ("photo", .pink), ("gift", .pink), ("heart", .pink),
            ("book", .amber), ("star", .amber), ("lightbulb", .amber), ("bell", .amber),
            ("checkmark", .green), ("creditcard", .green), ("bubble", .green), ("rublesign", .green), ("mappin", .green),
            ("list", .teal), ("clipboard", .teal), ("arrow", .teal), ("ruler", .teal), ("chart", .teal),
            ("person", .violet), ("folder", .violet), ("wand", .violet), ("sparkles", .violet), ("cube", .violet),
            ("building", .slate), ("info", .slate), ("tray", .slate), ("gear", .slate), ("link", .slate)
        ]
        if let hit = rules.first(where: { symbol.contains($0.0) }) { return hit.1 }
        // Детерминированно (hashValue в Swift меняется между запусками).
        let sum = symbol.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return IconPalette.cycle(sum)
    }

    /// Палитра под старый цветовой параметр карточек (accent: Color).
    static func forAccent(_ color: Color) -> IconPalette {
        if color == Theme.sky { return .blue }
        if color == Theme.danger { return .pink }
        if color == Theme.sage { return .green }
        if color == Theme.success { return .green }
        if color == Theme.assistant { return .violet }
        return .green
    }
}

// MARK: - Вкладка «Проект»

struct NewProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var kind: ProjectKind?
    @State private var floor = 0
    /// Последний выбранный тип объекта — предвыбран в следующий раз.
    @AppStorage("newObject.kind") private var lastKind = ""
    /// Шагом «Моих объектов» (AppWindow): стек и «Назад» уже есть, закрывает окно тот, кто открыл.
    var embedded = false
    let onCreate: (String, String, ProjectKind?, Int?) -> Void

    var body: some View {
        SheetStack(on: !embedded) {
            MaketForm {
                Section {
                    TextField("Например: Квартира на Ленина", text: $name)
                    TextField("Адрес или район — по желанию", text: $address)
                }
                ObjectKindFormSection(kind: $kind, floor: $floor, hint: ProjectKindDetector.textHint(name + " " + address))
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        GradientIconTile("building.2.fill", palette: .green, size: 36)
                        Text("Для объекта автоматически создадутся отдельные этапы, бюджет, фото-дневник и журнал решений.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            .maketPinned { PrimaryButton(title: "Создать объект", icon: "plus") { create() } }
            .navigationTitle("Новый объект").helperScreen("Новый объект")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if kind == nil, let saved = ProjectKind(rawValue: lastKind) { kind = saved } }
            .toolbar {
                if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            }
            // Название или адрес уже введены — ссылка или голос окно не закроют.
            .holdsScreen(!name.isEmpty || !address.isEmpty)
        }
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    private func create() {
        if let kind { lastKind = kind.rawValue }
        let storey = floor > 0 && kind?.hasExterior != true ? floor : nil
        Haptics.success()
        if !embedded { dismiss() }
        // Форма больше не «занята»: окно закрывает тот, кто её открыл.
        let form = (name, address, kind)
        name = ""; address = ""
        DispatchQueue.main.async { onCreate(form.0, form.1, form.2, storey) }
    }
}

/// Просрочена ли задача и что о ней написать мастеру.
enum ProjectTaskFilter {
    /// Просрочена: срок раньше сегодняшнего дня, а задача не готова (как красная дата в строке).
    static func isOverdue(_ task: ProjectTask) -> Bool {
        guard let due = task.dueDate, task.status != .done else { return false }
        return due < Calendar.current.startOfDay(for: .now)
    }

    /// «Задача: … . Срок: … . Объект: …» — текст исполнителю (без цен).
    static func message(title: String, due: Date?, object: String) -> String {
        var parts = [String(format: "Задача: %@".tr, title)]
        if let due { parts.append(String(format: "Срок: %@".tr, due.formatted(date: .abbreviated, time: .omitted))) }
        parts.append(String(format: "Объект: %@".tr, object))
        return parts.joined(separator: ". ")
    }
}

/// Делегат системного выбора контакта: имя и выбранный номер телефона.
final class TaskContactPickerDelegate: NSObject, CNContactPickerDelegate {
    private let onPick: (String, String) -> Void

    init(onPick: @escaping (String, String) -> Void) {
        self.onPick = onPick
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contactProperty: CNContactProperty) {
        let contact = contactProperty.contact
        var parts: [String] = []
        if contact.isKeyAvailable(CNContactGivenNameKey) { parts.append(contact.givenName) }
        if contact.isKeyAvailable(CNContactFamilyNameKey) { parts.append(contact.familyName) }
        var name = parts.filter { !$0.isEmpty }.joined(separator: " ")
        if name.isEmpty, contact.isKeyAvailable(CNContactOrganizationNameKey) { name = contact.organizationName }
        let number = (contactProperty.value as? CNPhoneNumber)?.stringValue ?? ""
        let onPick = self.onPick
        DispatchQueue.main.async { onPick(name, number) }
    }
}

// MARK: - Профиль

struct ProfileTabView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @ObservedObject private var contacts = ContactsBook.shared
    /// «Оформление»: Авто, День, Вечер (Views/AppChrome.swift).
    @ObservedObject private var appearance = AppearanceCenter.shared
    /// «Память Ники»: что помощник знает о человеке.
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"
    @Environment(\.requestReview) private var requestReview
    /// Server and price settings for the owner and the developers: five taps on the version show them.
    @AppStorage("developerTools") private var developerTools = false
    @State private var imperial = Units.imperial
    @State private var versionTaps = 0
    @State private var showOnboarding = false
    @State private var pickRegion = false
    /// «Подсказки снова появятся» — подтверждение после «Показать подсказки заново».
    @State private var hintsReset = false

    private var syncNote: String {
        var note = "Цены синхронизируются с сервером"
        if let sync = store.lastPriceSync { note += " (последний раз \(sync.formatted(date: .abbreviated, time: .shortened)))" }
        return note + "."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Сверху — баланс, оформление, «Что делал ИИ», память помощника и единицы; ниже — как было.
                planCard.appearStagger(index: 0)
                quickGroup.appearStagger(index: 1)
                profileCard.appearStagger(index: 2)
                CreditsHistoryCard().appearStagger(index: 3)
                settingsGroup.appearStagger(index: 4)
                togglesGroup.appearStagger(index: 5)
                helpGroup.appearStagger(index: 6)
                SectionHeader("Приложение").padding(.top, 6)
                appGroup
                if developerTools {
                    ProfileGroup {
                        NavigationLink { PriceServerSettingsView() } label: {
                            ProfileRow(icon: "arrow.triangle.2.circlepath", palette: .slate, title: "Цены и синхронизация", value: "Прайс, сервер и статистика")
                        }
                        .buttonStyle(.plain)
                    }
                    InfoNote(text: syncNote)
                }
                footer
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Профиль").helperScreen("Профиль")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $pickRegion) { RegionPickerView() }
        .fullScreenCover(isPresented: $showOnboarding) { MaketOnboardingView { showOnboarding = false }.environmentObject(store) }
        .alert("Подсказки снова появятся", isPresented: $hintsReset) {
            Button("Хорошо", role: .cancel) {}
        } message: {
            Text("Памятки к функциям, подсказки студий, скана и голосового помощника покажутся, как в первый раз.")
        }
        .onChange(of: imperial) { _, value in Units.imperial = value; Haptics.selection() }
    }

    // MARK: Карточка профиля

    private var displayName: String {
        let p = company.profile
        if !p.signerName.isEmpty { return p.signerName }
        return p.company
    }

    private var initials: String {
        let words = displayName.split(separator: " ").prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    private var profileLine: String {
        var parts: [String] = []
        let p = company.profile
        if !p.signerName.isEmpty && !p.company.isEmpty { parts.append(p.company) }
        if let city = store.userRegion?.city { parts.append(city) }
        parts.append(String(format: "Объектов: %lld".tr, store.objects.count))
        return parts.joined(separator: " · ")
    }

    private var profileCard: some View {
        NavigationLink { ProposalProfileView() } label: {
            HStack(spacing: 16) {
                if displayName.isEmpty {
                    AppMark(size: 64)
                } else {
                    Text(initials)
                        .font(.title2.weight(.heavy)).foregroundStyle(Color.white)
                        .frame(width: 64, height: 64)
                        .background(IconPalette.orange.gradient, in: MaketPlate())
                        .overlay(MaketPlate().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                        .shadow(color: IconPalette.orange.deep.opacity(0.35), radius: 12, y: 6)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayName.isEmpty ? Brand.name : displayName)
                        .font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(displayName.isEmpty ? "Заполните реквизиты для КП".tr : profileLine)
                        .font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(18)
            .softCard()
        }
        .buttonStyle(.pressScale)
    }

    // MARK: Тариф и кредиты

    private var planTitle: String {
        guard let me = billing.me else { return "Тарифы и баланс".tr }
        if let plan = me.plan { return String(format: "до %@".tr, Self.date(plan.until)) }
        return CreditsText.count(me.credits)
    }

    private var planCard: some View {
        NavigationLink { BillingView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: billing.me?.plan != nil ? "crown" : "sparkles")
                    Text(billing.me?.plan != nil ? "Тариф Pro" : "Тарифы и кредиты")
                }
                .font(.footnote.weight(.heavy)).foregroundStyle(Color.white.opacity(0.92))
                Text(planTitle).font(.title2.weight(.heavy)).tracking(-0.5).foregroundStyle(Color.white)
                    .contentTransition(.numericText())
                Text("Кредиты, подписка и цены функций").font(.subheadline).foregroundStyle(Color.white.opacity(0.82))
                if let me = billing.me {
                    HStack(spacing: 10) {
                        meter("Кредиты", "\(me.credits)")
                        meter("Пакеты функций", "\((me.packs ?? [:]).values.reduce(0, +))")
                    }
                    .padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Theme.heroPanel
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 5, y: 2)
        }
        .buttonStyle(.pressScale)
    }

    private func meter(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Color.white.opacity(0.8)).lineLimit(1)
            Text(value).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Color.white)
                .contentTransition(.numericText())
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }

    /// «2026-03-12…» → «12 мар. 2026».
    private static func date(_ raw: String) -> String {
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: raw) { return d.formatted(date: .abbreviated, time: .omitted) }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        if let d = day.date(from: String(raw.prefix(10))) { return d.formatted(date: .abbreviated, time: .omitted) }
        return raw
    }

    // MARK: Оформление, «Что делал ИИ», память помощника, единицы

    /// «Память Ники» / «Память Макса»; своё имя помощника — «Память помощника».
    private var memoryTitle: String {
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return "Память Ники"
        case .max: return "Память Макса"
        case .custom: return "Память помощника"
        }
    }

    /// Выбор оформления с отзывом касанием (чип «День / Вечер» на «Доме» щёлкает сам).
    private var appearanceMode: Binding<AppearanceMode> {
        Binding(get: { appearance.mode }, set: { mode in
            guard mode != appearance.mode else { return }
            Haptics.selection()
            appearance.mode = mode
        })
    }

    private var quickGroup: some View {
        ProfileGroup {
            Menu {
                Picker("Оформление", selection: appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Label(mode.title.tr, systemImage: mode.icon).tag(mode)
                    }
                }
            } label: {
                ProfileRow(icon: appearance.mode.icon, palette: .blue, title: "Оформление", value: appearance.mode.title)
            }
            ProfileDivider()
            NavigationLink { CreditsHistoryView(filter: .ai) } label: {
                ProfileRow(icon: "sparkles", palette: .violet, title: "Что делал ИИ", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { AssistantSettingsView() } label: {
                ProfileRow(icon: "brain.head.profile", palette: .pink, title: memoryTitle,
                           value: memory.items.isEmpty ? nil : String(memory.items.count))
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Menu {
                Picker("Единицы", selection: $imperial) {
                    Text("Метры, м²").tag(false)
                    Text("Футы, кв. футы").tag(true)
                }
            } label: {
                ProfileRow(icon: "ruler", palette: .teal, title: "Единицы", value: imperial ? "ft, sq ft" : "м, см")
            }
        }
    }

    // MARK: Группы настроек

    private var languageName: String {
        let code = AppLanguage.code
        return (Locale.current.localizedString(forIdentifier: code) ?? code).capitalized
    }

    private var settingsGroup: some View {
        ProfileGroup {
            NavigationLink { MyFilesView() } label: {
                ProfileRow(icon: "folder.fill", palette: .violet, title: "Мои файлы", value: "PDF, видео, 4K")
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { ContactsBookView() } label: {
                ProfileRow(icon: "person.2.fill", palette: .teal, title: "Мои мастера и магазины",
                           value: contacts.contacts.isEmpty ? nil : String(contacts.contacts.count))
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Button { Haptics.tap(); pickRegion = true } label: {
                ProfileRow(icon: "mappin.and.ellipse", palette: .green, title: "Регион и цены", value: store.userRegion?.city ?? "Не выбран".tr)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Button {
                Haptics.tap()
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                ProfileRow(icon: "globe", palette: .blue, title: "Язык", value: languageName)
            }
            .buttonStyle(.plain)
        }
    }

    /// Голосовой помощник (голос, «Отвечать голосом» и др. — в его настройках) и тарифы.
    private var togglesGroup: some View {
        ProfileGroup {
            NavigationLink { AssistantSettingsView() } label: {
                ProfileRow(icon: "mic.fill", palette: .violet, title: "Голосовой помощник", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { BillingView() } label: {
                ProfileRow(icon: "creditcard.fill", palette: .green, title: "Тарифы и баланс", value: nil)
            }
            .buttonStyle(.plain)
        }
    }

    private var helpGroup: some View {
        ProfileGroup {
            NavigationLink { SupportView() } label: {
                ProfileRow(icon: "bubble.left.and.bubble.right.fill", palette: .green, title: "Поддержка",
                           value: support.unread > 0 ? nil : "Помощник и оператор", badge: support.unread)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { HelpCenterView() } label: {
                ProfileRow(icon: "questionmark.circle.fill", palette: .blue, title: "Помощь и видеоуроки", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { SmetaSiriGuideView() } label: {
                ProfileRow(icon: "waveform", palette: .violet, title: "Siri и виджеты", value: "«Добавь трату»")
            }
            .buttonStyle(.plain)
            ProfileDivider()
            // Одна строка вместо двух похожих: экскурсия по разделам и знакомство с возможностями — в меню.
            Menu {
                Button { HelperCenter.shared.startTour() } label: { Label("Экскурсия: что где находится — за минуту", systemImage: "map") }
                Button { showOnboarding = true } label: { Label("Знакомство: что умеет приложение", systemImage: "sparkles") }
                Button { FeatureIntro.resetAll(); Haptics.success(); hintsReset = true } label: {
                    Label("Показать подсказки заново", systemImage: "lightbulb")
                }
            } label: {
                ProfileRow(icon: "map.fill", palette: .amber, title: "Как пользоваться", value: nil)
            }
            ProfileDivider()
            NavigationLink { ProposalProfileView() } label: {
                ProfileRow(icon: "building.2.fill", palette: .slate, title: "Реквизиты для КП", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            NavigationLink { AboutAppView() } label: {
                ProfileRow(icon: "info.circle.fill", palette: .slate, title: "О приложении", value: nil)
            }
            .buttonStyle(.plain)
        }
    }

    private var appGroup: some View {
        ProfileGroup {
            ShareLink(item: Brand.inviteText) {
                ProfileRow(icon: "gift.fill", palette: .pink, title: "Поделиться приложением", value: nil)
            }
            .buttonStyle(.plain)
            ProfileDivider()
            Button { requestReview() } label: {
                ProfileRow(icon: "star.fill", palette: .amber, title: "Оценить приложение", value: nil)
            }
            .buttonStyle(.plain)
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("Данные объектов хранятся на этом iPhone. С совместным доступом объект (без фото) видят его участники.")
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Text("Версия \(Brand.appVersion)").font(.footnote).foregroundStyle(Theme.faint)
                .contentShape(Rectangle())
                .onTapGesture {
                    versionTaps += 1
                    guard versionTaps >= 5 else { return }
                    versionTaps = 0
                    withAnimation(.snappy) { developerTools.toggle() }
                    Haptics.success()
                }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

/// Белая сгруппированная карточка строк профиля.
private struct ProfileGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .softCard()
    }
}

private struct ProfileDivider: View {
    var body: some View {
        Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 68)
    }
}

/// Строка профиля: объёмная плитка, название, значение справа, значок непрочитанного, стрелка.
private struct ProfileRow: View {
    let icon: String
    let palette: IconPalette
    let title: String
    let value: String?
    var badge: Int = 0

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile(icon, palette: palette, size: 38)
            Text(title.tr).font(.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 8)
            if badge > 0 {
                Text(verbatim: String(badge)).font(.footnote.weight(.heavy).monospacedDigit()).foregroundStyle(Theme.onStatus)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.danger, in: MaketPlate())
                    .transition(.scale.combined(with: .opacity))
            } else if let value {
                Text(value.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

// MARK: - Карточки, которые используют другие экраны

/// «Сказать голосом» одним нажатием: голосовой помощник открывается поверх экрана и сразу слушает
/// (AssistantBus.listen()). Вместо старой карточки с полем команды — вне «Поддержки» текстовых чатов нет.
struct VoiceListenCard: View {
    var examples = "«Бюджет полтора миллиона» · «Потратил 20 тысяч на плитку» · «Задача купить клей»"

    var body: some View {
        Button { Haptics.tap(); AssistantBus.shared.listen() } label: {
            HStack(spacing: 14) {
                Image(systemName: "mic.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 54, height: 54)
                    .background(Theme.accentGradient, in: MaketPlate())
                    .overlay(MaketPlate().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: Theme.cardShadow, radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Сказать голосом").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(examples.tr).font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "waveform").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PremiumCardPressStyle())
        .accessibilityHint(Text("Голосовой помощник сразу начнёт слушать"))
    }
}

/// Строка‑ссылка в списках: объёмная плитка, название, польза, стрелка. Палитра — по смыслу значка.
struct AppTabRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var palette: IconPalette? = nil

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile(icon, palette: palette ?? IconPalette.forSymbol(icon), size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                Text(subtitle.tr).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
        }
        .padding(14)
        .panelCard(Theme.Radius.card)
    }
}

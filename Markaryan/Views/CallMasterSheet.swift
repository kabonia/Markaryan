import SwiftUI
import UIKit
import CoreLocation

// MARK: - «Вызвать мастера»: честный запрос с объёмами из сметы
//
// Что сделать, сколько, где и когда — без рыночной цены (она видна только пользователю и не задаёт мастеру «якорь»).
// Сверху — кому и готовый текст, внизу всегда «Отправить». Остальное — под «Уточнить»: адрес, срок, бюджет, материалы, что
// спросить и проверка по ИНН. «Нет своего мастера?» — сравнить цены, кто рядом и поиск на площадках.

/// Кнопка «Вызвать мастера». Подпись до 14 знаков — компактная капсула для строк («Позвать», «Найти мастера»),
/// длиннее — кнопка во всю ширину.
struct CallMasterButton: View {
    let scope: WorkScope
    let title: String
    @State private var open = false

    init(scope: WorkScope, title: String = "Вызвать мастера") {
        CraftUI.prepare()
        self.scope = scope
        self.title = title
    }

    private var compact: Bool { title.count <= 14 }

    var body: some View {
        Button { Haptics.tap(); open = true } label: { label }
            .buttonStyle(PremiumPressStyle())
            .nextStep(isPresented: $open) { inside in CallMasterSheet(scope: scope, embedded: inside) }
            .accessibilityHint(Text("Сообщение мастеру с объёмами работ, без цены рынка"))
    }

    @ViewBuilder private var label: some View {
        if compact {
            HStack(spacing: 5) {
                Image(systemName: "person.wave.2.fill")
                Text(title.tr).lineLimit(1)
            }
            .font(.footnote.weight(.bold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(Theme.accentTint, in: MaketPlate())
            .contentShape(MaketPlate())
        } else {
            SecondaryActionLabel(title: title, icon: "person.wave.2.fill")
        }
    }
}

/// Кому отправить запрос.
struct MasterRecipient: Hashable, Identifiable {
    enum Kind: Hashable { case team, book, new }
    var id: String
    var kind: Kind
    var name: String
    var phone: String?
    var telegram: String?
    var contactID: UUID?
    var role: ContactRole?
    var inn: String?

    init(contact: CraftContact) {
        id = "book." + contact.id.uuidString
        kind = .book
        name = contact.name
        phone = contact.phone
        telegram = contact.telegram
        contactID = contact.id
        role = contact.role
        inn = contact.inn
    }

    init(member: ObjectTeamMember) {
        id = "team." + member.id.uuidString
        kind = .team
        name = member.name
        phone = member.phone
        telegram = member.telegram
        contactID = member.contactID
        role = ContactRole(rawValue: member.role)
        inn = nil
    }

    init(newName: String, phone: String) {
        id = "new"
        kind = .new
        name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        self.phone = p.isEmpty ? nil : (PhoneRU.normalize(p) ?? p)
        telegram = nil
        contactID = nil
        role = .master
        inn = nil
    }

    var cleanPhone: String? {
        let p = phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return p.isEmpty ? nil : p
    }

    /// Обращение в сообщении: имя мастера (первое слово), у бригад и компаний — без имени.
    var greetingName: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, PhoneRU.normalize(clean) == nil else { return "" }
        switch role ?? .master {
        case .store, .supplier, .management, .brigade: return ""
        default: return clean.split(separator: " ").first.map(String.init) ?? clean
        }
    }
}

struct CallMasterSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    let scope: WorkScope
    /// Открыт шагом внутри другого окна: стек и «Назад» — его.
    private var embedded = false

    @State private var selected: MasterRecipient?
    @State private var useNew = false
    @State private var newName = ""
    @State private var newPhone = ""
    @State private var exactAddress = false
    @State private var withBudget = false
    @State private var budget = ""
    @State private var hasStart = false
    @State private var start = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    @State private var days = 0
    @State private var materials: CraftsmanBrief.Materials = .discuss
    @State private var askVisit = true
    @State private var short = false
    /// Текст, исправленный руками; nil — собирается из настроек.
    @State private var custom: String?
    /// Город и район объекта (по точке на карте) — для сообщения без точного адреса.
    @State private var area = ""
    @State private var notice: String?
    @State private var logged = false
    @State private var savedNew = false
    @State private var addedToTeam = false
    /// Раскрыто «Уточнить» и «Нет своего мастера?».
    @State private var detailed = false
    @State private var searching = false

    init(scope: WorkScope, embedded: Bool = false) {
        self.init(scope: scope, recipient: nil)
        self.embedded = embedded
    }

    /// Запрос конкретному человеку из книги (карточка контакта).
    init(scope: WorkScope, recipient: CraftContact?) {
        CraftUI.prepare()
        self.scope = scope
        _selected = State(initialValue: recipient.map(MasterRecipient.init(contact:)))
    }

    private var trade: Trade { scope.resolvedTrade }
    private var objectAddress: String { store.inObject ? store.passport.address.trimmingCharacters(in: .whitespacesAndNewlines) : "" }
    /// Место из объёма работ, но не адрес объекта (улица и дом): он идёт в сообщение только с «Точный адрес»,
    /// в поиск на площадках — никогда. Вместо адреса — город региона, если выбран.
    private var scopePlace: String? {
        guard let place = scope.place?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty else { return nil }
        let address = store.passport.address.trimmingCharacters(in: .whitespacesAndNewlines)
        return !address.isEmpty && place == address ? store.projectCityOrNil : place
    }
    private var city: String { store.userRegion?.city ?? scopePlace ?? "" }

    private var target: MasterRecipient? {
        if useNew { return MasterRecipient(newName: newName, phone: newPhone) }
        return selected
    }

    private var brief: CraftsmanBrief {
        var b = CraftsmanBrief(scope: scope)
        b.scope.place = scopePlace
        b.recipientName = target?.greetingName ?? ""
        b.exactAddress = exactAddress
        b.address = objectAddress
        b.area = area
        b.start = hasStart ? start : nil
        b.durationDays = days > 0 ? days : nil
        b.materials = materials
        b.budget = withBudget ? CallRecap.parsePrice(budget) : nil
        b.askVisit = askVisit
        return b
    }

    private var message: String { custom ?? brief.text(short: short) }

    /// Партнёрам — тот же текст, но без обращения к выбранному мастеру («Здравствуйте, Сергей!» ушло бы компании).
    private var partnerMessage: String {
        if let custom { return custom }
        var b = brief
        b.recipientName = ""
        return b.text(short: short)
    }

    var body: some View {
        SheetStack(on: !embedded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    recipientsCard
                    messageCard
                    followUps
                    details
                    MaketActionGroup {
                        MaketActionRow(symbol: "magnifyingglass", title: "Нет своего мастера?", detail: "рядом, на площадках и сравнить цены",
                                       clip: "crew") { withAnimation(.snappy) { searching.toggle() } }
                    }
                    if searching { NoMasterSection(scope: scope, trade: trade, message: partnerMessage) }
                }
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 28)
                .readableWidth(720)
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .maketPinned { sendBar }
            .holdsScreen(custom != nil || (useNew && !(newName + newPhone).isEmpty))
            .navigationTitle("Задание мастеру")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            }
            .task { await locateArea() }
        }
        .tint(Theme.accent)
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
        .callSummaryHost()
    }

    // MARK: Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                GradientIconTile(trade.icon, palette: .blue, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(trade.title.tr).font(.headline).foregroundStyle(Theme.ink)
                    if !scope.title.isEmpty, scope.title != trade.title {
                        Text(verbatim: scope.title.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                    }
                    if !scope.lines.isEmpty {
                        Text(String(format: "Работ: %lld".tr, scope.lines.count)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            if let labor = scope.marketLabor, labor > 0 {
                // Ориентир (каталог окон и дверей, смета студии) — не цена рынка города: так и подписываем.
                let guide = scope.marketLaborIsGuide == true
                Label {
                    Text(marketLine(labor, guide: guide))
                        .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                } icon: {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(Theme.muted)
                }
                Text((guide ? "Ориентир мастеру не пишем, чтобы он назвал свою цену." : "Цену рынка мастеру не пишем, чтобы он назвал свою.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .softCard()
    }

    /// Адрес, срок, бюджет, материалы, проверка и вопросы — кому это нужно; без них сообщение уже готово.
    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { Haptics.selection(); withAnimation(.snappy) { detailed.toggle() } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Уточнить").font(.headline).foregroundStyle(Theme.ink)
                        Text("адрес, срок, бюджет, материалы").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Image(systemName: detailed ? "chevron.up" : "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .softCard()
            if detailed {
                optionsCard
                questionsCard
                CraftCheckLinks(inn: target?.inn) { flash($0) }
            }
        }
    }

    /// Цена работы только для пользователя: «Ориентир 2026 ≈ …» или «По рынку (г. …) ≈ …».
    private func marketLine(_ labor: Double, guide: Bool) -> String {
        let money = CalculationEngine.money(labor)
        if guide { return String(format: "Ориентир 2026 ≈ %@ (только для вас)".tr, money) }
        return city.isEmpty
            ? String(format: "По рынку ≈ %@ (только для вас)".tr, money)
            : String(format: "По рынку г. %@ ≈ %@ (только для вас)".tr, city, money)
    }

    // MARK: Кому

    private var teamRecipients: [MasterRecipient] {
        guard store.inObject else { return [] }
        let members = store.projectTeam.filter { ($0.phone ?? "").isEmpty == false || ($0.telegram ?? "").isEmpty == false }
        // Сначала участники, чья карточка в книге с этой специальностью.
        return members.sorted { a, b in
            let ta = a.contactID.flatMap { book.contact($0) }?.trades.contains(trade) ?? false
            let tb = b.contactID.flatMap { book.contact($0) }?.trades.contains(trade) ?? false
            return ta && !tb
        }
        .prefix(6).map(MasterRecipient.init(member:))
    }

    private var bookRecipients: [MasterRecipient] {
        let teamIDs = Set(store.inObject ? store.projectTeam.compactMap(\.contactID) : [])
        let base = trade == .general ? book.contacts.filter { $0.role.isCraft || $0.role == .foreman } : book.masters(for: trade)
        return base.filter { c in
            !teamIDs.contains(c.id) && (!(c.phone ?? "").isEmpty || !(c.telegram ?? "").isEmpty)
        }
        .prefix(8).map(MasterRecipient.init(contact:))
    }

    /// Все из книги с номером — если своих мастеров этой специальности нет.
    private var otherBook: [CraftContact] {
        let shown = Set(bookRecipients.compactMap(\.contactID))
        return book.contacts.filter { !shown.contains($0.id) && !($0.phone ?? "").isEmpty }
    }

    private var recipientsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Кому отправить").font(.headline).foregroundStyle(Theme.ink)
            let team = teamRecipients
            if !team.isEmpty {
                Text("Команда объекта").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                ForEach(team) { r in recipientRow(r) }
            }
            let mine = bookRecipients
            if !mine.isEmpty {
                Text("Мастера из вашей книги").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                ForEach(mine) { r in recipientRow(r) }
            }
            if let preset = selected, preset.kind == .book, !mine.contains(preset), !team.contains(preset) {
                recipientRow(preset)
            }
            if !otherBook.isEmpty {
                Menu {
                    ForEach(otherBook) { c in
                        Button {
                            selected = MasterRecipient(contact: c)
                            useNew = false
                        } label: {
                            Text(verbatim: c.name + (c.subtitle.isEmpty ? "" : " · " + c.subtitle))
                        }
                    }
                } label: {
                    Label("Выбрать из книги", systemImage: "person.2").font(.subheadline.weight(.semibold))
                }
            }
            newMasterRow
        }
        .padding(16)
        .softCard()
    }

    private func recipientRow(_ r: MasterRecipient) -> some View {
        let on = !useNew && selected?.id == r.id
        return Button {
            Haptics.selection()
            selected = on ? nil : r
            useNew = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(on ? Theme.accent : Theme.faint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: r.name.isEmpty ? (r.phone.map(PhoneRU.display) ?? "") : r.name)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    if let phone = r.cleanPhone {
                        Text(verbatim: PhoneRU.display(phone)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
                    } else if let tg = r.telegram {
                        Text(verbatim: "Telegram " + tg).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var newMasterRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.selection()
                useNew.toggle()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: useNew ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title3).foregroundStyle(useNew ? Theme.accent : Theme.faint)
                    Text("Новый мастер").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(useNew ? .isSelected : [])
            if useNew {
                TextField("Имя", text: $newName)
                    .textContentType(.name)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .fieldSurface()
                HStack(spacing: 8) {
                    TextField("Телефон", text: $newPhone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .fieldSurface()
                    Button {
                        ContactImporter.pick { picked in
                            if !picked.name.isEmpty { newName = picked.name }
                            if let phone = picked.phone { newPhone = phone }
                        }
                    } label: {
                        Image(systemName: "person.crop.circle.badge.plus").font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("Выбрать из Контактов"))
                }
            }
        }
    }

    // MARK: Сообщение

    private var messageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Сообщение мастеру").font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                if custom != nil {
                    Button("Собрать заново") { custom = nil }.font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            TextEditor(text: Binding(get: { message }, set: { custom = $0 }))
                .font(.subheadline)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 200)
                .padding(8)
                .fieldSurface()
            Text("Без цены рынка: мастер назовёт свою. Текст можно поправить.").font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(16)
        .softCard()
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !objectAddress.isEmpty {
                Toggle(isOn: $exactAddress) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Точный адрес").foregroundStyle(Theme.ink)
                        Text("Без него — только город и район, адрес сообщите после договорённости").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            Toggle("Указать бюджет", isOn: $withBudget.animation(.snappy))
            if withBudget {
                TextField("Ваш бюджет на работу, ₽", text: $budget)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .fieldSurface()
            }
            Toggle("Начать с", isOn: $hasStart.animation(.snappy))
            if hasStart {
                DatePicker("Дата начала", selection: $start, in: Date()..., displayedComponents: .date)
            }
            Stepper(value: $days, in: 0...180) {
                Text(days > 0 ? String(format: "Срок, дней: %lld".tr, days) : "Срок не указан".tr).foregroundStyle(Theme.ink)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Материалы").font(.subheadline).foregroundStyle(Theme.ink)
                Picker("Материалы", selection: $materials) {
                    ForEach(CraftsmanBrief.Materials.allCases) { m in Text(m.title.tr).tag(m) }
                }
                .pickerStyle(.segmented)
            }
            Toggle("Спросить про замер", isOn: $askVisit)
            if scope.lines.count > CraftsmanBrief.shortLines {
                Toggle("Коротко для SMS", isOn: $short)
            }
        }
        .font(.subheadline)
        .tint(Theme.accent)
        .padding(16)
        .softCard()
    }

    // MARK: Отправить

    /// Есть телефон — сообщение; только Telegram — туда; никого не выбрали — приложение и человека выберет сам.
    private var sendBar: some View {
        VStack(spacing: 8) {
            if let notice {
                Label(notice.tr, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
            }
            PrimaryButton(title: "Отправить", icon: "paperplane.fill") { send() }
            Menu { ways } label: { MaketButtonFace(title: "Другим способом", icon: "ellipsis", kind: .second) }
        }
    }

    private func send() {
        if let target, target.cleanPhone == nil, let chat = ContactActions.telegramURL(handle: target.telegram, phone: nil) {
            telegram(chat)
            return
        }
        ContactActions.send(text: message, to: target?.cleanPhone) { if $0 { afterSend() } }
    }

    private func telegram(_ chat: URL) {
        ContactActions.telegram(chat, text: message)
        flash("Текст скопирован — вставьте в чат")
        afterSend()
    }

    @ViewBuilder private var ways: some View {
        let phone = target?.cleanPhone
        if let phone {
            Button {
                ContactActions.call(name: target?.name ?? "", phone: phone, trade: trade, contactID: target?.contactID)
                afterSend()
            } label: { Label("Позвонить", systemImage: "phone.fill") }
        }
        if let chat = ContactActions.telegramURL(handle: target?.telegram, phone: phone) {
            Button { telegram(chat) } label: { Label("Telegram", systemImage: "paperplane.fill") }
        }
        if let phone, let link = PhoneRU.whatsAppURL(phone, text: message) {
            Button { ContactActions.open(link); afterSend() } label: { Label("WhatsApp (может не открыться)", systemImage: "bubble.left.fill") }
        }
        Button { ContactActions.share([message]) { if $0 { afterSend() } } } label: { Label("Другое приложение", systemImage: "square.and.arrow.up") }
        Button {
            guard let url = CraftsmanBriefPDF.make(brief) else { HelperCenter.shared.failed(ActFileError.noSpace); return }
            ContactActions.share([url]) { if $0 { afterSend() } }
        } label: { Label("Задание (PDF)", systemImage: "doc.richtext") }
        Button { ContactActions.copy(message); flash("Текст скопирован") } label: { Label("Скопировать", systemImage: "doc.on.doc") }
    }

    /// После отправки: сохранить нового мастера в книгу и в команду объекта.
    @ViewBuilder private var followUps: some View {
        if logged, let t = target {
            let saves = t.kind == .new && t.cleanPhone != nil && !savedNew && book.find(phone: t.phone) == nil
            let joins = store.inObject && t.kind != .team && !addedToTeam && !inTeam(t)
            if saves || joins {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: String(format: "Запомнить: %@".tr, t.name.isEmpty ? (t.cleanPhone.map(PhoneRU.display) ?? "") : t.name))
                        .font(.headline).foregroundStyle(Theme.ink)
                    MaketButtonRow {
                        if saves { MaketButton(title: "В мои мастера", icon: "person.crop.circle.badge.plus", primary: false, fill: true) { saveNew(t) } }
                        if joins { MaketButton(title: "В команду объекта", icon: "person.3.fill", primary: false, fill: true) { addToTeam(t) } }
                    }
                }
                .padding(16)
                .softCard()
            }
        }
    }

    // MARK: Что спросить

    private var questionsCard: some View {
        FoldCard("Что спросить у мастера", note: "до того, как договориться") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(CraftChecklist.items(for: trade), id: \.self) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.circle").font(.body).foregroundStyle(Theme.faint).accessibilityHidden(true)
                        Text(item.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: Действия

    private func afterSend() {
        if let id = target?.contactID { book.touch(id) }
        guard !logged else { return }
        logged = true
        // Одна запись в журнал объекта за этот запрос.
        guard store.inObject else { return }
        let who = target.map { $0.name.isEmpty ? ($0.cleanPhone.map(PhoneRU.display) ?? "") : $0.name } ?? ""
        let what = scope.title.isEmpty ? trade.title.tr : scope.title.tr
        let text = who.isEmpty
            ? String(format: "Запрос мастеру (%@): %@, работ: %lld".tr, trade.who.tr, what, scope.lines.count)
            : String(format: "Запрос мастеру %@ (%@): %@, работ: %lld".tr, who, trade.who.tr, what, scope.lines.count)
        store.addDiary(text)
    }

    private func saveNew(_ t: MasterRecipient) {
        var c = CraftContact()
        c.name = t.name.isEmpty ? (t.cleanPhone.map(PhoneRU.display) ?? "") : t.name
        c.phone = t.cleanPhone
        c.trades = trade == .general ? [] : [trade]
        c.role = .master
        c.source = "manual"
        let id = book.upsert(c)
        selected = MasterRecipient(contact: book.contact(id) ?? c)
        useNew = false
        savedNew = true
        Haptics.success()
        flash("Сохранено в «Мои мастера»")
    }

    private func inTeam(_ t: MasterRecipient) -> Bool {
        let key = t.phone.flatMap(PhoneRU.normalize)
        return store.projectTeam.contains { m in
            (t.contactID != nil && m.contactID == t.contactID) || (key != nil && m.phone.flatMap(PhoneRU.normalize) == key)
        }
    }

    private func addToTeam(_ t: MasterRecipient) {
        store.projectTeam.append(ObjectTeamMember(name: t.name, role: (t.role ?? .master).rawValue, phone: t.cleanPhone, telegram: t.telegram,
                                                  note: trade.title.tr, shared: false, contactID: t.contactID))
        addedToTeam = true
        Haptics.success()
        flash("Добавлен в команду объекта")
    }

    private func flash(_ key: String) {
        notice = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if notice == key { notice = nil }
        }
    }

    /// Город и район по точке объекта — для сообщения без точного адреса.
    private func locateArea() async {
        guard area.isEmpty, store.inObject, let lat = store.passport.latitude, let lon = store.passport.longitude else { return }
        let location = CLLocation(latitude: lat, longitude: lon)
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "ru_RU")).first else { return }
        let parts = [placemark.locality, placemark.subLocality].compactMap { $0 }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0).inserted }
        if !unique.isEmpty { area = unique.joined(separator: ", ") }
    }
}

// MARK: - «Нет своего мастера?»

/// Сравнить цены мастеров по этим строкам, проверенные приёмкой, партнёры (с пометкой «Реклама»), кто рядом и площадки.
struct NoMasterSection: View {
    @EnvironmentObject private var store: AppStore
    let scope: WorkScope
    let trade: Trade
    let message: String

    /// Строки для тендера: только с объёмом.
    private var tenderLines: [TenderLineDraft] {
        scope.lines.compactMap { line in
            guard let q = line.quantity, q > 0, !line.unit.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return TenderLineDraft(name: line.name, unit: line.unit, quantity: q)
        }
    }

    /// Категория партнёров сервера по специальности.
    static func partnerCategory(_ trade: Trade) -> String {
        switch trade {
        case .roofer: return "roof"
        case .concrete: return "foundation"
        case .mason: return "walls"
        case .windows: return "windows"
        case .doors: return "doors"
        case .carpenter: return "gazebo"
        default: return "finishing"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if tenderLines.count >= 1 {
                let title = scope.title.isEmpty ? trade.title.tr : trade.title.tr + " · " + scope.title.tr
                TenderStartButton(title: title) { tenderLines }
            }
            // Каталог — только по выбранному городу (без него вышли бы подрядчики города по умолчанию).
            if let region = store.projectCityOrNil { VerifiedContractorsSection(city: region, trade: trade) }
            PartnerOfferSection(category: Self.partnerCategory(trade), summary: message, showsEmptyState: false)
            NearbyStoresButton(query: trade.mapQuery, title: "Рядом на карте")
            MasterSearchLinks(trade: trade)
        }
    }
}

// MARK: - «Задание мастеру» (PDF)

/// Лист A4: что и сколько (пустая колонка «Ваша цена»), где и когда — без цены рынка. Те же настройки, что у сообщения:
/// точный адрес — только если разрешили, бюджет — только свой.
@MainActor enum CraftsmanBriefPDF {
    static func make(_ brief: CraftsmanBrief) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let m: CGFloat = 40
        let priceWidth: CGFloat = 110
        let ink = UIColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1)
        let muted = UIColor(red: 0.40, green: 0.42, blue: 0.46, alpha: 1)
        let rule = UIColor(white: 0.82, alpha: 1)
        let trade = brief.scope.resolvedTrade
        let works = brief.scope.lines.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // Условия — тот же честный текст без обращения и без списка работ (он в таблице).
        var terms = brief
        terms.recipientName = ""
        terms.scope.trade = trade
        terms.scope.lines = []
        let termLines = Array(terms.text().components(separatedBy: "\n").dropFirst())
        let title = brief.scope.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let header = [trade.title.tr, title == trade.title ? "" : title.tr, brief.placeText,
                      Date().formatted(date: .long, time: .omitted)].filter { !$0.isEmpty }.joined(separator: " · ")
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y: CGFloat = 0
            func newPage() { ctx.beginPage(); y = m }
            func height(_ s: String, _ attrs: [NSAttributedString.Key: Any], _ width: CGFloat) -> CGFloat {
                let rect = (s as NSString).boundingRect(with: CGSize(width: width, height: 2000), options: .usesLineFragmentOrigin,
                                                        attributes: attrs, context: nil)
                return ceil(rect.height)
            }
            func text(_ s: String, _ font: UIFont, _ color: UIColor, gap: CGFloat = 4) {
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                let width = page.width - 2 * m
                let h = height(s, attrs, width)
                if y + h > page.height - m { newPage() }
                (s as NSString).draw(in: CGRect(x: m, y: y, width: width, height: h + 2), withAttributes: attrs)
                y += h + gap
            }
            func row(_ left: String, _ right: String, _ font: UIFont, _ color: UIColor) {
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                let leftWidth = page.width - 2 * m - priceWidth - 10
                let h = max(height(left, attrs, leftWidth), height(right, attrs, priceWidth))
                if y + h + 8 > page.height - m { newPage() }
                (left as NSString).draw(in: CGRect(x: m, y: y, width: leftWidth, height: h + 2), withAttributes: attrs)
                (right as NSString).draw(in: CGRect(x: page.width - m - priceWidth, y: y, width: priceWidth, height: h + 2), withAttributes: attrs)
                y += h + 4
                let path = UIBezierPath()
                path.move(to: CGPoint(x: m, y: y))
                path.addLine(to: CGPoint(x: page.width - m, y: y))
                path.lineWidth = 0.5
                rule.setStroke()
                path.stroke()
                y += 5
            }
            newPage()
            text("Задание мастеру".tr, .boldSystemFont(ofSize: 20), ink)
            text(header, .systemFont(ofSize: 11), muted, gap: 14)
            if !works.isEmpty {
                row("Работа и объём".tr, "Ваша цена, ₽".tr, .boldSystemFont(ofSize: 10.5), muted)
                for (index, work) in works.enumerated() {
                    var line = work
                    line.name = work.name.tr
                    row("\(index + 1). " + line.text, "__________", .systemFont(ofSize: 11), ink)
                }
                y += 8
            }
            for term in termLines where !term.trimmingCharacters(in: .whitespaces).isEmpty {
                text(term, .systemFont(ofSize: 11), ink)
            }
            y += 10
            text(String(format: "Подготовлено в приложении «%@»".tr, Brand.name), .systemFont(ofSize: 9), muted)
        }
        let unsafe = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let base = (trade.who.tr + (title.isEmpty ? "" : " — " + title.tr)).components(separatedBy: unsafe).joined(separator: " ")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Задание мастеру".tr + " — " + String(base.prefix(80)) + ".pdf")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

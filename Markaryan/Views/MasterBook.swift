import SwiftUI
import UIKit

// MARK: - «Мои мастера и магазины»: книга, карточка человека, названные цены
//
// Позвонить — главное, ради чего открывают и книгу, и карточку: трубка стоит в каждой строке, а в карточке это жёлтая
// кнопка. Человек из команды объекта получает здесь же «Ссылку мастеру» и «Договор».

/// Строка человека: касание — карточка или задание, трубка — сразу звонок. Одна в «Команде», в книге и в «Найти мастера».
struct PersonRow: View {
    let name: String
    let line: String
    var phone: String? = nil
    var telegram: String? = nil
    var rating: Int? = nil
    var trade: Trade? = nil
    var contactID: UUID? = nil
    /// Что сделает касание — для VoiceOver (русский ключ).
    var hint = "Открыть карточку"
    let action: () -> Void

    private var title: String {
        if !name.isEmpty { return name }
        return phone.map(PhoneRU.display) ?? "Без имени".tr
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { Haptics.tap(); action() } label: { face }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text(hint.tr))
            if let phone, !phone.isEmpty {
                round("phone.fill", "Позвонить: %@") { ContactActions.call(name: name, phone: phone, trade: trade, contactID: contactID) }
            } else if let chat = ContactActions.telegramURL(handle: telegram, phone: nil) {
                round("paperplane.fill", "Написать: %@") { ContactActions.open(chat) }
            }
        }
        .padding(.vertical, 11)
    }

    private var face: some View {
        HStack(spacing: 12) {
            MWAvatar(name: title, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                if !line.isEmpty { Text(verbatim: line).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2) }
                if let rating { stars(rating) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func stars(_ count: Int) -> some View {
        Text(verbatim: String(repeating: "★", count: count)).font(.subheadline).foregroundStyle(Theme.pick)
            .accessibilityLabel(Text(String(format: "Моя оценка: %lld из 5".tr, count)))
    }

    private func round(_ symbol: String, _ label: String, run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            Image(systemName: symbol).font(.headline).foregroundStyle(Theme.ink)
                .frame(width: 52, height: 48).quietPlate()
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text(String(format: label.tr, title)))
    }
}

extension CraftContact {
    /// Строка для списков: имя, чем занимается, оценка и звонок.
    @MainActor func row(hint: String = "Открыть карточку", action: @escaping () -> Void) -> PersonRow {
        PersonRow(name: name, line: subtitle, phone: phone, telegram: telegram, rating: rating, trade: mainTrade, contactID: id, hint: hint, action: action)
    }
}

// MARK: - Книга

/// Книга листом: свой стек, шаги остаются внутри него.
struct ContactsBookSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContactsBookView()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .tint(Theme.accent)
    }
}

/// Кнопка «Мои мастера и магазины»: открывает книгу листом.
struct ContactsBookButton: View {
    var title = "Мои мастера и магазины"
    @State private var open = false

    var body: some View {
        MaketButton(title: title, icon: "person.2.fill", primary: false, fill: true) { open = true }
            .sheet(isPresented: $open) { ContactsBookSheet() }
    }
}

/// Все люди и магазины: поиск, отбор, звонок с каждой строки. Страница внутри стека со своей цепочкой мест: карточка человека
/// ложится поверх книги, откуда бы её ни открыли. Листом — `ContactsBookSheet`.
struct ContactsBookView: View {
    var body: some View { PlaceStep { ContactsBookPage() } }

    /// Удаление с «Отменить».
    static func delete(_ contact: CraftContact) {
        ContactsBook.shared.remove(contact.id)
        UndoCenter.shared.deleted("Контакт удалён".tr) { _ = ContactsBook.shared.insertSeparately(contact) }
    }
}

private struct ContactsBookPage: View {
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.openPlace) private var open
    @State private var query = ""
    @State private var group: ContactGroup?
    @State private var trade: Trade?
    @State private var adding = false
    @State private var editing: ContactDraft?
    @State private var nearby = false
    @State private var confirmDeleteAll = false
    @AppStorage("callRecap.off") private var recapOff = false

    init() { CraftUI.prepare() }

    var body: some View {
        Group {
            if book.contacts.isEmpty {
                empty
            } else {
                list.maketPinned { PrimaryButton(title: "Добавить", icon: "plus") { adding = true } }
                    .searchable(text: $query, prompt: "Имя, специальность или номер")
            }
        }
        .screenBackground()
        .navigationTitle("Мои мастера и магазины")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Мои мастера и магазины")
        .confirmationDialog("Откуда добавить?", isPresented: $adding, titleVisibility: .visible) {
            Button("Из Контактов iPhone") { ContactImporter.pick { editing = ContactDraft(contact: $0, isNew: true) } }
            Button("Вписать имя и телефон") { editing = ContactDraft(contact: CraftContact(), isNew: true) }
            Button("Магазин рядом на карте") { nearby = true }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(item: $editing) { draft in ContactEditorView(contact: draft.contact, isNew: draft.isNew) }
        .sheet(isPresented: $nearby) { NearbyStoresSheet(query: "строительный магазин") }
        .confirmationDialog("Удалить все контакты?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Удалить все контакты", role: .destructive) { deleteAll() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Все мастера и магазины будут удалены с этого iPhone.")
        }
        .callSummaryHost()
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketEmptyState(clip: "crew", symbol: "person.2", title: "Здесь будут ваши мастера",
                                text: "Плиточник, электрик, магазин: позвонить, отправить задание и сравнить названные цены — в одно касание.",
                                button: "Добавить", icon: "plus") { adding = true }
                recapToggle
            }
            .padding(20)
            .readableWidth()
        }
    }

    private var list: some View {
        let found = CraftBook.filter(book.contacts, text: query, trade: trade, group: group)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                filters
                if found.isEmpty { MaketEmptyState.nothingFound(query) }
                ForEach(ContactGroup.allCases) { part in section(part, found.filter { $0.role.group == part }) }
                footer
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Отбор

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Все", on: group == nil && trade == nil) { group = nil; trade = nil }
                ForEach(ContactGroup.allCases.filter { part in book.contacts.contains { $0.role.group == part } }) { part in
                    chip(part.title, on: group == part) { group = group == part ? nil : part }
                }
                trades
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy, action) } label: {
            Text(title.tr).font(.subheadline.weight(.bold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var trades: some View {
        let used = Trade.workOrder.filter { item in book.contacts.contains { $0.trades.contains(item) } }
        if !used.isEmpty {
            Menu {
                Button("Любая специальность") { trade = nil }
                ForEach(used) { item in Button { trade = item } label: { Label(item.title.tr, systemImage: item.icon) } }
            } label: {
                Label((trade?.title ?? "Специальность").tr, systemImage: "line.3.horizontal.decrease")
                    .font(.subheadline.weight(.bold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(trade != nil)
            }
        }
    }

    // MARK: Люди

    @ViewBuilder private func section(_ part: ContactGroup, _ people: [CraftContact]) -> some View {
        if !people.isEmpty {
            SectionHeader(part.title, note: "\(people.count)")
            MWListCard {
                ForEach(people) { contact in
                    contact.row { open(.contact(contact.id)) }
                        .contextMenu { menu(contact) }
                    if contact.id != people.last?.id { MWDivider() }
                }
            }
        }
    }

    @ViewBuilder private func menu(_ contact: CraftContact) -> some View {
        if let phone = contact.phone, !phone.isEmpty {
            Button { ContactActions.call(name: contact.name, phone: phone, trade: contact.mainTrade, contactID: contact.id) } label: { Label("Позвонить", systemImage: "phone.fill") }
            Button { ContactActions.sms(phone: phone, body: nil) } label: { Label("Сообщение", systemImage: "message.fill") }
        }
        Button { editing = ContactDraft(contact: contact, isNew: false) } label: { Label("Изменить", systemImage: "pencil") }
        Button(role: .destructive) { ContactsBookView.delete(contact) } label: { Label("Удалить", systemImage: "trash") }
    }

    private func deleteAll() {
        let saved = book.contacts
        book.removeAll()
        UndoCenter.shared.deleted("Контакты удалены".tr) { for contact in saved { _ = ContactsBook.shared.insertSeparately(contact) } }
    }

    // MARK: Низ

    private var recapToggle: some View {
        Toggle(isOn: Binding(get: { !recapOff }, set: { recapOff = !$0 })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Итог разговора после звонка").font(.headline).foregroundStyle(Theme.ink)
                Text("Позвонили отсюда и вернулись — запишем, о чём договорились").captionStyle()
            }
        }
        .tint(Theme.success)
        .padding(16).softCard()
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 14) {
            recapToggle
            Text("Контакты хранятся только на этом iPhone и никуда не отправляются.").captionStyle()
            MaketLink("Удалить все контакты", chevron: false) { confirmDeleteAll = true }
        }
        .padding(.top, 8)
    }
}

// MARK: - Карточка

struct ContactCardView: View {
    let contactID: UUID
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var editing: ContactDraft?
    @State private var tasking = false
    @State private var contract: WorkContractView.Start?
    @State private var quote: QuoteDraft?
    @State private var notice: String?

    init(contactID: UUID) {
        CraftUI.prepare()
        self.contactID = contactID
    }

    var body: some View {
        if let contact = book.contact(contactID) { content(contact) } else {
            MaketEmptyState(symbol: "person", title: "Этого контакта уже нет", button: "Назад", page: true) { dismiss() }
        }
    }

    private func content(_ contact: CraftContact) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: contact.name.isEmpty ? "Без имени".tr : contact.name, subtitle: contact.role.title.tr, back: { dismiss() }) { menu(contact) }
                head(contact)
                deals(contact)
                quotes(contact)
                details(contact)
                if contact.role.isCraft || !contact.trades.isEmpty {
                    CraftChecklistCard(contact: contact)
                    CraftCheckLinks(inn: contact.inn) { notice = $0 }
                }
                if let notice { Label(notice.tr, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success) }
                manage(contact)
                Text(verbatim: source(contact)).captionStyle()
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { footer(contact) }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Мои мастера и магазины")
        .sheet(item: $editing) { draft in ContactEditorView(contact: draft.contact, isNew: draft.isNew) }
        .sheet(isPresented: $tasking) { CallMasterSheet(scope: WorkScope(trade: contact.mainTrade, title: "", lines: []), recipient: contact) }
        .sheet(item: $quote) { draft in QuoteSheet(contact: contact, draft: draft) }
        .navigationDestination(item: $contract) { start in PlaceStep { ContractStep(start: start) } }
        .callSummaryHost()
    }

    @ViewBuilder private func menu(_ contact: CraftContact) -> some View {
        Button { editing = ContactDraft(contact: contact, isNew: false) } label: { Label("Изменить", systemImage: "pencil") }
        Button { ContactVCard.share(contact) } label: { Label("Отправить контакт", systemImage: "square.and.arrow.up") }
        Button(role: .destructive) { delete(contact) } label: { Label("Удалить контакт", systemImage: "trash") }
    }

    // MARK: Кто это

    private func head(_ contact: CraftContact) -> some View {
        HStack(alignment: .top, spacing: 14) {
            MWAvatar(name: contact.name, size: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: contact.name.isEmpty ? "Без имени".tr : contact.name).maketFont(22, .black, relativeTo: .title2).foregroundStyle(Theme.ink)
                Text(verbatim: contact.subtitle).captionStyle()
                let phone = contact.phone ?? ""
                Text(verbatim: phone.isEmpty ? "Телефон не указан".tr : PhoneRU.display(phone)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(phone.isEmpty ? Theme.muted : Theme.ink).textSelection(.enabled)
                RatingStars(rating: contact.rating) { value in
                    var edited = contact
                    edited.rating = value
                    book.upsert(edited)
                }
                .padding(.leading, -9)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16).softCard()
    }

    // MARK: Дела с ним

    private var member: ObjectTeamMember? {
        guard let contact = book.contact(contactID) else { return nil }
        let key = contact.phoneKey
        return store.projectTeam.first { person in
            person.contactID == contact.id || (key != nil && person.phone.flatMap(PhoneRU.normalize) == key)
        }
    }

    @ViewBuilder private func deals(_ contact: CraftContact) -> some View {
        let craft = contact.role.isCraft || contact.role == .foreman
        let member = self.member
        if craft || store.inObject {
            MaketActionGroup {
                if craft {
                    MaketActionRow(symbol: "paperplane.fill", title: "Отправить задание", detail: "что сделать, где и когда", separator: store.inObject, clip: "send") { tasking = true }
                }
                if let member {
                    if store.masters.contains(where: { $0.id == member.id }) {
                        PlaceRow(.crewLink(member.id), "link", "Ссылка мастеру", store.crewLine(for: member.id), clip: "crew")
                        ContractMasterRow(memberID: member.id, separator: true) { contract = $0 }
                    }
                    PlaceRow(.team, "person.3", "В команде объекта", store.projectDisplayName, clip: "team", last: true)
                } else if store.inObject {
                    MaketActionRow(symbol: "person.badge.plus", title: "В команду объекта", detail: craft ? "тогда — ссылка, договор и его задачи" : "будет под рукой в «Работах»",
                                   chevron: false, clip: "team") { join(contact) }
                }
            }
        }
    }

    private func join(_ contact: CraftContact) {
        let member = ObjectTeamMember(name: contact.name, role: contact.role.rawValue, phone: contact.phone, telegram: contact.telegram, contactID: contact.id)
        withAnimation(.snappy) { store.projectTeam.append(member) }
        Haptics.success()
        UndoCenter.shared.offer("Добавлен в команду объекта") { store.projectTeam.removeAll { $0.id == member.id } }
    }

    // MARK: Названные цены

    @ViewBuilder private func quotes(_ contact: CraftContact) -> some View {
        let list = contact.datedQuotes
        SectionHeader("Названные цены", actionTitle: "Добавить") { quote = QuoteDraft() }
        if list.isEmpty {
            Text("Запишите, сколько мастер назвал и за что: потом сравните с другими.").captionStyle()
        } else {
            MWListCard {
                ForEach(list, id: \.index) { item in
                    Button { Haptics.tap(); quote = QuoteDraft(index: item.index, quote: item.quote) } label: { quoteRow(item.quote) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        .accessibilityHint(Text("Изменить цену"))
                    if item.index != list.last?.index { MWDivider() }
                }
            }
            MaketActionGroup {
                PlaceRow(.comparePrices, "person.3.sequence", "Сравнить цены мастеров", "кто сколько назвал и прислал", clip: "count", last: true)
            }
        }
    }

    private func quoteRow(_ quote: CraftQuote) -> some View {
        let days = quote.days.map { String(format: "срок, дней: %lld".tr, $0) }
        let line = [WorksWaiting.day(quote.date), days].compactMap { $0 }.joined(separator: " · ")
        return MWRow(title: quote.scope.isEmpty ? (quote.trade?.title ?? "Цена").tr : quote.scope, subtitle: line) { EmptyView() } trailing: {
            HStack(spacing: 8) {
                MWAmount(value: CalculationEngine.money(quote.amount))
                Image(systemName: "pencil").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
        }
    }

    // MARK: Подробности

    @ViewBuilder private func details(_ contact: CraftContact) -> some View {
        let company = contact.company.flatMap { $0.isEmpty || $0 == contact.name ? nil : $0 }
        let route = route(contact), site = site(contact.site)
        if route != nil || site != nil {
            MaketActionGroup {
                if let route { MaketActionRow(symbol: "car.fill", title: "Маршрут", detail: contact.address ?? "", separator: site != nil) { ContactActions.open(route) } }
                if let site { MaketActionRow(symbol: "safari", title: "Сайт", detail: site.host ?? "") { ContactActions.open(site) } }
            }
        }
        words("Компания", company)
        words("Цены и условия", contact.priceNote)
        words("Заметка — видите только вы", contact.note)
    }

    @ViewBuilder private func words(_ title: String, _ text: String?) -> some View {
        if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title.tr).captionStyle()
                Text(verbatim: text).font(.body).foregroundStyle(Theme.ink).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    private func site(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return URL(string: text.lowercased().hasPrefix("http") ? text : "https://" + text)
    }

    private func route(_ contact: CraftContact) -> URL? {
        if let lat = contact.latitude, let lon = contact.longitude { return CraftSearchLinks.yandexRoute(latitude: lat, longitude: lon) }
        guard let address = contact.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty else { return nil }
        return CraftSearchLinks.yandexMaps(query: address, latitude: nil, longitude: nil)
    }

    private func source(_ contact: CraftContact) -> String {
        let added = contact.createdAt.formatted(date: .abbreviated, time: .omitted)
        switch contact.source ?? "manual" {
        case "iosContacts": return String(format: "Из Контактов iPhone · %@".tr, added)
        case "tender": return String(format: "Из «Сравнить цены мастеров» · %@".tr, added)
        case "map": return String(format: "Из Apple Карт · %@".tr, added)
        case "partner": return String(format: "Партнёр приложения · %@".tr, added)
        default: return String(format: "Добавлен вручную · %@".tr, added)
        }
    }

    // MARK: Низ

    private func manage(_ contact: CraftContact) -> some View {
        MaketActionGroup {
            MaketActionRow(symbol: "pencil", title: "Изменить", detail: "имя, телефон, специальность, ИНН", separator: true) { editing = ContactDraft(contact: contact, isNew: false) }
            MaketActionRow(symbol: "square.and.arrow.up", title: "Отправить контакт", detail: "без ваших заметок и оценки", separator: true) { ContactVCard.share(contact) }
            MaketActionRow(symbol: "trash", title: "Удалить контакт", detail: "из команд объектов он не пропадёт", destructive: true, chevron: false) { delete(contact) }
        }
    }

    private func delete(_ contact: CraftContact) {
        dismiss()
        ContactsBookView.delete(contact)
    }

    @ViewBuilder private func footer(_ contact: CraftContact) -> some View {
        let max = site(contact.maxProfile)
        let mail = contact.email.flatMap { URL(string: "mailto:" + $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let write = WriteMenu(name: contact.name, phone: contact.phone, telegram: contact.telegram, max: max, mail: mail) {
            MaketButtonFace(title: "Написать", icon: "message", kind: .second)
        }
        if let phone = contact.phone, !phone.isEmpty {
            PrimaryButton(title: "Позвонить", icon: "phone.fill") {
                ContactActions.call(name: contact.name, phone: phone, trade: contact.mainTrade, contactID: contact.id)
            }
            write
        } else {
            PrimaryButton(title: "Добавить телефон", icon: "phone.badge.plus") { editing = ContactDraft(contact: contact, isNew: false) }
            if contact.telegram != nil || max != nil || mail != nil { write }
        }
    }
}

// MARK: - Цена мастера

/// Что правим в окне цены.
struct QuoteDraft: Identifiable {
    let id = UUID()
    /// Место в списке карточки (`datedQuotes`); nil — новая цена.
    var index: Int?
    var quote: CraftQuote?
}

/// Сколько назвал, за что и когда. Ошиблись нулём — исправить, лишнюю — удалить с «Отменить».
struct QuoteSheet: View {
    let contact: CraftContact
    let draft: QuoteDraft
    @Environment(\.dismiss) private var dismiss
    @State private var amount: String
    @State private var scope: String
    @State private var date: Date
    @FocusState private var typing: Bool

    init(contact: CraftContact, draft: QuoteDraft) {
        self.contact = contact
        self.draft = draft
        _amount = State(initialValue: draft.quote.map { CalculationEngine.format($0.amount) } ?? "")
        _scope = State(initialValue: draft.quote?.scope ?? "")
        _date = State(initialValue: draft.quote?.date ?? Date())
    }

    private var sum: Double? { CallRecap.parsePrice(amount) }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Сумма, ₽", text: $amount).keyboardType(.numbersAndPunctuation).font(.title3.weight(.heavy)).focused($typing)
                    if let sum { Text(verbatim: CalculationEngine.money(sum)).foregroundStyle(Theme.muted) }
                    TextField("За что: плитка в санузле, 28 м²", text: $scope, axis: .vertical).lineLimit(1...3)
                } header: { Text("Сколько назвал") } footer: { Text("Эту цену видите только вы.") }
                Section { DatePicker("Когда назвал", selection: $date, in: ...max(date, Date()), displayedComponents: .date) }
                if let index = draft.index {
                    Section { Button("Удалить цену", role: .destructive) { remove(index) } }
                }
            }
            .maketPinned {
                PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }.disabled(sum == nil)
                if sum == nil { MaketDisabledReason("Впишите сумму") }
            }
            .navigationTitle(draft.index == nil ? "Цена мастера" : "Изменить цену")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .onAppear { if draft.index == nil { typing = true } }
        }
        .presentationDragIndicator(.visible)
    }

    private func save() {
        guard let sum else { return }
        var quote = draft.quote ?? CraftQuote(amount: sum, trade: contact.mainTrade)
        quote.amount = sum
        quote.scope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        quote.date = date
        if let index = draft.index { ContactsBook.shared.setQuote(quote, at: index, of: contact.id) } else { ContactsBook.shared.addQuote(quote, to: contact.id) }
        Haptics.success()
        dismiss()
    }

    private func remove(_ index: Int) {
        dismiss()
        let id = contact.id
        guard let removed = ContactsBook.shared.removeQuote(at: index, of: id) else { return }
        UndoCenter.shared.deleted("Цена удалена".tr) { ContactsBook.shared.restoreQuote(removed, at: index, of: id) }
    }
}

// MARK: - Оценка, «Что спросить», «Проверить по ИНН»

/// Звёзды личной оценки 1–5; повторное касание той же звезды снимает оценку.
struct RatingStars: View {
    let rating: Int?
    let onChange: (Int?) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { value in
                let on = (rating ?? 0) >= value
                Button { Haptics.selection(); onChange(rating == value ? nil : value) } label: {
                    Image(systemName: on ? "star.fill" : "star").font(.title3).foregroundStyle(on ? Theme.pick : Theme.faint)
                        .frame(width: 42, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(format: "Моя оценка: %lld из 5".tr, value)))
                .accessibilityAddTraits((rating ?? 0) == value ? .isSelected : [])
            }
        }
    }
}

/// Карточка, которую раскрывают касанием заголовка.
struct FoldCard<Content: View>: View {
    /// Русские ключи.
    let title: String
    let note: String
    @State private var on: Bool
    private let content: Content

    init(_ title: String, note: String, on: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        _on = State(initialValue: on)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { Haptics.selection(); withAnimation(.snappy) { on.toggle() } } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
                        if !note.isEmpty { Text(note.tr).captionStyle() }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: on ? "chevron.up" : "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(on ? "раскрыто" : "свёрнуто"))
            if on { content }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

/// Чек‑лист договорённостей с отметками, которые хранятся в контакте.
struct CraftChecklistCard: View {
    let contact: CraftContact

    private var items: [String] { CraftChecklist.items(for: contact.mainTrade) }
    private var done: Set<String> { Set(contact.checked ?? []) }

    var body: some View {
        FoldCard("Что спросить у мастера", note: String(format: "Договорились: %lld из %lld".tr, items.filter { done.contains($0) }.count, items.count)) {
            VStack(alignment: .leading, spacing: 2) { ForEach(items, id: \.self) { row($0) } }
        }
    }

    private func row(_ item: String) -> some View {
        let on = done.contains(item)
        return Button { Haptics.selection(); ContactsBook.shared.setChecked(item, !on, for: contact.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Theme.success : Theme.faint)
                Text(item.tr).font(.body).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Официальные проверки мастера: самозанятый, ЕГРЮЛ/ЕГРИП, долги у приставов. ИНН копируется — формы не заполняются по ссылке.
struct CraftCheckLinks: View {
    let inn: String?
    var onNotice: ((String) -> Void)? = nil

    init(inn: String?, onNotice: ((String) -> Void)? = nil) {
        self.inn = inn
        self.onNotice = onNotice
    }

    private var clean: String? {
        let value = inn?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    var body: some View {
        FoldCard("Проверить по ИНН", note: "самозанятый или ИП, долги у приставов") {
            VStack(alignment: .leading, spacing: 10) {
                if let clean {
                    HStack(spacing: 8) {
                        Text(verbatim: "ИНН".tr + " " + clean).font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
                        if CraftChecks.isValidINN(clean) { StatusTag("ИНН корректный", kind: .success, icon: "checkmark") } else {
                            StatusTag("Проверьте цифры ИНН", kind: .warning, icon: "exclamationmark.triangle.fill")
                        }
                    }
                } else {
                    Text("Попросите ИНН: он нужен и для договора.").captionStyle()
                }
                ForEach(CraftChecks.services) { service in link(service.title, service.url) }
            }
        }
    }

    private func link(_ title: String, _ address: String) -> some View {
        Button {
            if let clean {
                ContactActions.copy(clean)
                onNotice?("ИНН скопирован — вставьте на сайте")
            }
            if let url = URL(string: address) { ContactActions.open(url) }
        } label: {
            HStack(spacing: 10) {
                Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

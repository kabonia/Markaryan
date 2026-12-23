import SwiftUI
import UIKit

// MARK: - «Команда»: люди объекта, карточка человека и «Кого пригласить»
//
// Позвонить — первое, что нужно от команды, поэтому звонок стоит и в строке, и жёлтой кнопкой в карточке. Всё остальное о
// человеке — тоже в карточке, на виду: отправить чертежи, договор, ссылка, его замечания и задачи.

struct WorksTeamMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var adding = false
    @State private var shown: UUID?

    var body: some View {
        let today = store.onSite()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: "Команда".tr, subtitle: store.projectDisplayName, back: { dismiss() }) { menu }
                if store.projectTeam.isEmpty {
                    MaketEmptyState(clip: "team", title: "Кто делает ремонт?", text: "Добавьте мастера, прораба, дизайнера или магазин: позвонить и отправить чертежи можно будет в одно касание.")
                } else {
                    if !today.isEmpty {
                        SectionHeader("Сегодня на объекте")
                        OnSiteCard(people: today)
                    }
                    SectionHeader("Все", note: "\(store.projectTeam.count)")
                    people
                }
                MaketActionGroup {
                    PlaceRow(.findMaster, "phone", "Найти мастера", "свои, рядом и на площадках", clip: "crew", last: store.activeProjectID == nil)
                    if let object = store.activeProjectID { WhoSeesRow(object: object) { open(.whoSees) } }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: "Добавить мастера", icon: "person.badge.plus") { adding = true }
            MaketButton(title: "Пригласить", icon: "person.2", primary: false, fill: true) { open(.invite) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Команда")
        .addsMaster($adding)
        .navigationDestination(item: $shown) { id in PlaceStep { TeamMemberPage(memberID: id) } }
    }

    @ViewBuilder private var menu: some View {
        Button { adding = true } label: { Label("Добавить мастера", systemImage: "person.badge.plus") }
        Button { open(.invite) } label: { Label("Пригласить в объект", systemImage: "person.2") }
        Button { open(.findMaster) } label: { Label("Мои мастера и магазины", systemImage: "person.crop.rectangle.stack") }
    }

    private var people: some View {
        MWListCard {
            ForEach(store.projectTeam) { member in
                TeamRow(member: member) { shown = member.id }
                if member.id != store.projectTeam.last?.id { MWDivider() }
            }
        }
    }
}

/// Строка человека: касание — карточка, трубка — сразу звонок.
private struct TeamRow: View {
    @EnvironmentObject private var store: AppStore
    let member: ObjectTeamMember
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button { Haptics.tap(); action() } label: {
                HStack(spacing: 12) {
                    MWAvatar(name: member.name, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                        Text(line).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityElement(children: .combine)
            if let phone = member.phone, !phone.isEmpty {
                Button { Haptics.tap(); ContactActions.call(name: member.name, phone: phone, contactID: member.contactID) } label: {
                    Image(systemName: "phone.fill").font(.headline).foregroundStyle(Theme.ink)
                        .frame(width: 52, height: 48).quietPlate()
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(Text(String(format: "Позвонить: %@".tr, member.name)))
            }
        }
        .padding(.vertical, 11)
    }

    private var line: String {
        let duties = store.duties(of: member)
        let count = duties.remarks.count + duties.works.count + duties.tasks.count
        return [TeamWords.role(member), count > 0 ? String(format: "дел: %lld".tr, count) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

enum TeamWords {
    static func role(_ member: ObjectTeamMember) -> String { ContactRole(rawValue: member.role)?.title.tr ?? member.role }
    static func phone(_ member: ObjectTeamMember) -> String { member.phone.map { PhoneRU.normalize($0).map(PhoneRU.display) ?? $0 } ?? "" }
}

/// «Написать»: SMS, Telegram, WhatsApp и готовые слова. Без номера и Telegram — серая.
struct WriteMenu<Label: View>: View {
    let name: String
    let phone: String?
    let telegram: String?
    @ViewBuilder let label: () -> Label

    private var number: String? { phone.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
    private var chat: URL? { ContactActions.telegramURL(handle: telegram, phone: number) }

    var body: some View {
        Menu {
            if let number { Button { ContactActions.sms(phone: number, body: nil) } label: { SwiftUI.Label("Сообщение", systemImage: "message.fill") } }
            if let chat { Button { ContactActions.telegram(chat, text: nil) } label: { SwiftUI.Label("Telegram", systemImage: "paperplane.fill") } }
            if let number, let link = PhoneRU.whatsAppURL(number, text: nil) {
                Button { ContactActions.open(link) } label: { SwiftUI.Label("WhatsApp (может не открыться)", systemImage: "bubble.left.fill") }
            }
            if let number {
                Section("Готовые сообщения") {
                    ForEach(["Пришлите, пожалуйста, фотоотчёт за сегодня.", "Когда будете на объекте?", "Перезвоните, пожалуйста, когда сможете."], id: \.self) { text in
                        Button(text.tr) { ContactActions.sms(phone: number, body: text.tr) }
                    }
                }
            }
        } label: { label() }
        .disabled(number == nil && chat == nil)
        .accessibilityLabel(Text(String(format: "Написать: %@".tr, name)))
    }
}

// MARK: - Карточка человека

struct TeamMemberPage: View {
    let memberID: UUID
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var editing = false
    @State private var contract: ContractStart?

    private struct ContractStart: Identifiable, Hashable { let id = UUID(); let start: WorkContractView.Start }
    private var member: ObjectTeamMember? { store.projectTeam.first { $0.id == memberID } }

    var body: some View {
        if let member { content(member) } else {
            MaketEmptyState(symbol: "person", title: "Человека уже нет в команде", button: "Назад", page: true) { dismiss() }
        }
    }

    private func content(_ member: ObjectTeamMember) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: member.name, subtitle: TeamWords.role(member), back: { dismiss() }) {
                    Button { editing = true } label: { Label("Изменить", systemImage: "pencil") }
                    Button(role: .destructive) { remove(member) } label: { Label("Убрать из команды", systemImage: "person.badge.minus") }
                }
                head(member)
                deals(member)
                duties(member)
                if let note = member.note, !note.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Заметка — видите только вы").captionStyle()
                        Text(note).font(.body).foregroundStyle(Theme.ink).textSelection(.enabled)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                }
                MaketActionGroup {
                    MaketActionRow(symbol: "pencil", title: "Изменить", detail: "имя, роль, телефон, заметка", separator: true) { editing = true }
                    MaketActionRow(symbol: "person.badge.minus", title: "Убрать из команды", detail: "его работы и замечания останутся", destructive: true, chevron: false) { remove(member) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { footer(member) }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Команда")
        .sheet(isPresented: $editing) { TeamMemberEditor(member: member, isNew: false) }
        .navigationDestination(item: $contract) { item in PlaceStep { ContractStep(start: item.start) } }
    }

    private func head(_ member: ObjectTeamMember) -> some View {
        HStack(spacing: 14) {
            MWAvatar(name: member.name, size: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text(member.name).maketFont(22, .black, relativeTo: .title2).foregroundStyle(Theme.ink)
                let phone = TeamWords.phone(member)
                Text(phone.isEmpty ? "Телефон не указан".tr : phone).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted).textSelection(.enabled)
                if member.shared { Label("Видно участникам объекта", systemImage: "eye").font(.footnote).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16).softCard()
    }

    private func deals(_ member: ObjectTeamMember) -> some View {
        let craft = store.masters.contains { $0.id == member.id }
        return MaketActionGroup {
            PlaceRow(.sendTo(member.id), "paperplane.fill", "Отправить", "чертежи, смету, замечания", clip: "send", last: !craft && member.contactID == nil)
            if craft {
                PlaceRow(.crewLink(member.id), "link", "Ссылка мастеру", store.crewLine(for: member.id), clip: "crew")
                ContractMasterRow(memberID: member.id, separator: member.contactID != nil) { contract = ContractStart(start: $0) }
            }
            if let contact = member.contactID, book.contact(contact) != nil {
                PlaceRow(.contact(contact), "person.crop.rectangle.stack", "Карточка в «Моих мастерах»", "названные цены, оценка, ИНН", last: true)
            }
        }
    }

    // MARK: Его дела

    @ViewBuilder private func duties(_ member: ObjectTeamMember) -> some View {
        let own = store.duties(of: member)
        let count = own.remarks.count + own.works.count + own.tasks.count
        SectionHeader("Его замечания и задачи", note: count > 0 ? "\(count)" : nil)
        if count == 0 {
            Text("Ничего не поручено. Мастера выбирают в работе графика, в замечании и в задаче.").captionStyle()
        }
        if !own.remarks.isEmpty { RemarkRows(remarks: own.remarks) }
        if !own.works.isEmpty || !own.tasks.isEmpty {
            MWListCard {
                ForEach(own.works) { work in
                    PlaceLink(place: .work(work.id)) { dutyRow("calendar", work.titleWithPlace, days(work), alarm: work.isLate()) }.buttonStyle(PressScaleStyle(scale: 0.98))
                    if work.id != own.works.last?.id || !own.tasks.isEmpty { MWDivider() }
                }
                ForEach(own.tasks) { task in
                    PlaceLink(place: .task(task.id)) { dutyRow("checklist", task.title, TaskWords.due(task), alarm: ProjectTaskFilter.isOverdue(task)) }.buttonStyle(PressScaleStyle(scale: 0.98))
                    if task.id != own.tasks.last?.id { MWDivider() }
                }
            }
        }
    }

    private func dutyRow(_ symbol: String, _ title: String, _ detail: String, alarm: Bool) -> some View {
        MWRow(title: title, subtitle: detail, subtitleTint: alarm ? Theme.danger : Theme.muted) { MWCircleIcon(symbol: symbol) } trailing: {
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
    }

    private func days(_ work: WorkItem) -> String { WorksWaiting.day(work.start) + " – " + WorksWaiting.day(work.end) }

    @ViewBuilder private func footer(_ member: ObjectTeamMember) -> some View {
        if let phone = member.phone, !phone.isEmpty {
            PrimaryButton(title: "Позвонить", icon: "phone.fill") { ContactActions.call(name: member.name, phone: phone, contactID: member.contactID) }
            WriteMenu(name: member.name, phone: phone, telegram: member.telegram) { MaketButtonFace(title: "Написать", icon: "message", kind: .second) }
        } else {
            PrimaryButton(title: "Добавить телефон", icon: "phone.badge.plus") { editing = true }
            if member.telegram != nil {
                WriteMenu(name: member.name, phone: nil, telegram: member.telegram) { MaketButtonFace(title: "Написать", icon: "message", kind: .second) }
            }
        }
    }

    private func remove(_ member: ObjectTeamMember) {
        dismiss()
        TeamRemoval.remove(member.id, store: store)
    }
}

/// «Договор с мастером» шагом своего экрана: «Платежи» и «Посчитать смету» открываются поверх договора.
struct ContractStep: View {
    let start: WorkContractView.Start
    @Environment(\.openPlace) private var open

    var body: some View { WorkContractView(start, openPayments: { open(.payments) }, openEstimate: { open(.price) }) }
}

/// Убрать участника из команды открытого объекта с «Отменить».
@MainActor enum TeamRemoval {
    static func remove(_ id: UUID, store: AppStore) {
        guard let index = store.projectTeam.firstIndex(where: { $0.id == id }) else { return }
        let removed = store.projectTeam.remove(at: index)
        let object = store.activeProjectID
        Haptics.warning()
        UndoCenter.shared.deleted("Убрали из команды".tr) {
            guard store.activeProjectID == object, !store.projectTeam.contains(where: { $0.id == removed.id }) else { return }
            store.projectTeam.insert(removed, at: min(index, store.projectTeam.count))
        }
    }
}

// MARK: - Добавить

extension View {
    /// «Добавить мастера»: из «Моих мастеров», из Контактов iPhone или вручную — одно и то же окно отовсюду.
    func addsMaster(_ on: Binding<Bool>, saved: @escaping (ObjectTeamMember) -> Void = { _ in }) -> some View { modifier(AddMasterFlow(on: on, saved: saved)) }
}

private struct AddMasterFlow: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    @Binding var on: Bool
    let saved: (ObjectTeamMember) -> Void
    @State private var picking = false
    @State private var editing: ObjectTeamMember?

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Откуда добавить?", isPresented: $on, titleVisibility: .visible) {
                if !book.contacts.isEmpty { Button("Из моих мастеров") { picking = true } }
                Button("Из Контактов iPhone") { ContactImporter.pick { editing = Self.member($0) } }
                Button("Вписать имя и телефон") { editing = ObjectTeamMember(name: "") }
                Button("Отмена", role: .cancel) {}
            }
            .sheet(isPresented: $picking) {
                TeamContactPicker(taken: Set(store.projectTeam.compactMap(\.contactID))) { contact in
                    let member = ObjectTeamMember(name: contact.name, role: contact.role.rawValue, phone: contact.phone, telegram: contact.telegram, contactID: contact.id)
                    store.projectTeam.append(member)
                    Haptics.success()
                    saved(member)
                }
            }
            .sheet(item: $editing) { member in TeamMemberEditor(member: member, isNew: true, saved: saved) }
    }

    private static func member(_ contact: CraftContact) -> ObjectTeamMember {
        ObjectTeamMember(name: contact.name, role: contact.role == .other ? "master" : contact.role.rawValue, phone: contact.phone, telegram: contact.telegram)
    }
}

/// Участник команды: имя, роль, телефон, Telegram, заметка (только на этом iPhone) и «Видно участникам объекта».
struct TeamMemberEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var member: ObjectTeamMember
    private let start: ObjectTeamMember
    private let isNew: Bool
    private let saved: (ObjectTeamMember) -> Void
    /// Карточка в книге, у которой остались прежние имя и номер.
    @State private var card: CraftContact?
    @State private var askBook = false

    init(member: ObjectTeamMember, isNew: Bool, saved: @escaping (ObjectTeamMember) -> Void = { _ in }) {
        _member = State(initialValue: member)
        start = member
        self.isNew = isNew
        self.saved = saved
    }

    private var cleanName: String { member.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func text(_ path: WritableKeyPath<ObjectTeamMember, String?>) -> Binding<String> {
        Binding(get: { member[keyPath: path] ?? "" }, set: { member[keyPath: path] = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Имя или название", text: $member.name).textContentType(.name)
                    TextField("Телефон", text: text(\.phone)).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    Picker("Роль", selection: $member.role) {
                        ForEach(ContactRole.allCases) { role in Label(role.title.tr, systemImage: role.icon).tag(role.rawValue) }
                        if ContactRole(rawValue: member.role) == nil { Text(member.role).tag(member.role) }
                    }
                }
                Section {
                    TextField("Telegram", text: text(\.telegram)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Заметка", text: text(\.note), axis: .vertical).lineLimit(2...5)
                } footer: { Text("Заметка остаётся только на этом iPhone.") }
                Section {
                    Toggle("Видно участникам объекта", isOn: $member.shared)
                } footer: { Text("Имя и телефон увидят те, кого вы пригласили по коду") }
                if !isNew {
                    Section {
                        Button("Убрать из команды", role: .destructive) {
                            dismiss()
                            TeamRemoval.remove(member.id, store: store)
                        }
                    }
                }
            }
            .maketPinned {
                PrimaryButton(title: isNew ? "Добавить" : "Сохранить", icon: "checkmark") { save() }.disabled(cleanName.isEmpty)
                if cleanName.isEmpty { MaketDisabledReason("Впишите имя") }
            }
            .navigationTitle((isNew ? "Новый человек" : "Изменить").tr)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .holdsScreen(member != start)
            .interactiveDismissDisabled(member != start)
            .confirmationDialog("Изменить и в «Моих мастерах»?", isPresented: $askBook, titleVisibility: .visible) {
                Button("Изменить и там") { updateCard(); dismiss() }
                Button("Только в этом объекте") { dismiss() }
            } message: { Text("Тогда новый номер подставится и в другие объекты.") }
        }
        .presentationDragIndicator(.visible)
    }

    private func cleaned() -> ObjectTeamMember {
        var clean = member
        func trim(_ text: String?) -> String? {
            let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : value
        }
        clean.name = cleanName
        clean.phone = trim(member.phone).map { PhoneRU.normalize($0) ?? $0 }
        clean.telegram = trim(member.telegram)
        clean.note = trim(member.note)
        return clean
    }

    private func save() {
        let clean = cleaned()
        if let index = store.projectTeam.firstIndex(where: { $0.id == clean.id }) {
            if store.projectTeam[index] != clean { store.projectTeam[index] = clean }
        } else {
            store.projectTeam.append(clean)
        }
        Haptics.success()
        saved(clean)
        if !isNew, let id = clean.contactID, let old = ContactsBook.shared.contact(id),
           old.name != clean.name || old.phone.flatMap(PhoneRU.normalize) != clean.phone.flatMap(PhoneRU.normalize) || (old.telegram ?? "") != (clean.telegram ?? "") {
            card = old
            askBook = true
        } else {
            dismiss()
        }
    }

    private func updateCard() {
        guard var card else { return }
        let clean = cleaned()
        card.name = clean.name
        card.phone = clean.phone
        card.telegram = clean.telegram
        ContactsBook.shared.upsert(card)
    }
}

/// Выбор из «Моих мастеров и магазинов» (кто уже в команде — не показан).
private struct TeamContactPicker: View {
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    let taken: Set<UUID>
    let pick: (CraftContact) -> Void
    @State private var query = ""

    private var available: [CraftContact] { CraftBook.filter(book.contacts, text: query, trade: nil, group: nil).filter { !taken.contains($0.id) } }

    var body: some View {
        NavigationStack {
            MaketList {
                if available.isEmpty {
                    Text(query.isEmpty ? "Все из «Моих мастеров» уже в команде." : "Ничего не нашлось").foregroundStyle(Theme.muted)
                }
                ForEach(available) { contact in
                    Button { pick(contact); dismiss() } label: {
                        HStack(spacing: 12) {
                            MWAvatar(name: contact.name, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(contact.name).font(.headline).foregroundStyle(Theme.ink)
                                Text(contact.subtitle).font(.subheadline).foregroundStyle(Theme.muted)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .accessibilityHint(Text("Добавить в команду объекта"))
                }
            }
            .searchable(text: $query, prompt: "Имя, специальность или номер")
            .navigationTitle("Из моих мастеров".tr)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
    }
}

// MARK: - «Кого пригласить»

/// Три способа, и что увидит человек — ещё до кода или ссылки: близкий по коду видит и деньги, подрядчик и мастер — нет.
struct InviteScreen: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var access = ObjectAccessCenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var chosen: ObjectAccess?
    @State private var family = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: "Кого пригласить".tr, subtitle: store.projectDisplayName, back: { dismiss() }) {
                    Button { open(.whoSees) } label: { Label("Кто видит объект", systemImage: "eye") }
                    Button { open(.joinByCode) } label: { Label("Открыть по коду", systemImage: "key") }
                }
                if store.inObject {
                    ForEach(ObjectAccess.allCases) { way in card(way) }
                    if let object = store.activeProjectID { MaketActionGroup { WhoSeesRow(object: object) { open(.whoSees) } } }
                } else {
                    MaketEmptyState(clip: "apartment", title: "Сначала назовите объект", text: "Приглашают в объект: в нём комнаты, смета и работы.", button: "Новый объект", icon: "plus") { open(.newObject) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Кого пригласить")
        .sheet(isPresented: $family) { if let object = store.activeProjectID { ObjectInviteSheet(object: object) } }
    }

    private func card(_ way: ObjectAccess) -> some View {
        let on = chosen == way
        return VStack(alignment: .leading, spacing: 12) {
            Button { Haptics.tap(); pick(way) } label: {
                HStack(spacing: 12) {
                    MWCircleIcon(symbol: symbol(way), size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(way.title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                        Text(way == .family && code != nil ? "Код уже есть — отправить или закрыть доступ".tr : way.line.tr).captionStyle()
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: way == .family ? "chevron.right" : on ? "chevron.up" : "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            if on { details(way) }
        }
        .padding(16).softCard()
    }

    private var code: String? { store.activeProjectID.flatMap { access.code($0) } }

    private func symbol(_ way: ObjectAccess) -> String {
        switch way {
        case .family: return "heart"
        case .contractor: return "building.2"
        case .master: return "hammer"
        }
    }

    /// У близкого — своё окно с кодом: в нём и список, что он увидит. У ссылок список раскрывается здесь.
    private func pick(_ way: ObjectAccess) {
        if way == .family { family = true } else { withAnimation(.snappy) { chosen = chosen == way ? nil : way } }
    }

    @ViewBuilder private func details(_ way: ObjectAccess) -> some View {
        list("Увидит", way.sees, "checkmark", Theme.success)
        list("Не увидит", way.hides, "xmark", Theme.muted)
        if way == .master { masterLinks } else {
            ContractorLinkButton(title: store.projectDisplayName, recipients: [], caption: "Откроется в браузере, без приложения. Действует 30 дней.",
                                 text: { _ in ObjectKit.text(store: store, audience: .contractor) }, images: { Array(ObjectKit.pictures(store: store).prefix(4)) })
        }
    }

    private func list(_ title: String, _ lines: [String], _ symbol: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
            ForEach(lines, id: \.self) { line in
                Label { Text(line.tr).foregroundStyle(Theme.inkSecondary) } icon: { Image(systemName: symbol).foregroundStyle(tint) }.font(.subheadline)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var masterLinks: some View {
        if store.masters.isEmpty {
            Text("Сначала добавьте мастера в «Команду».").captionStyle()
            MaketButton(title: "Добавить мастера", icon: "person.badge.plus", primary: false, fill: true) { open(.team) }
        } else {
            ForEach(store.masters) { member in
                MaketButton(title: String(format: "Ссылка: %@".tr, member.name), icon: "link", primary: false, fill: true) { open(.crewLink(member.id)) }
            }
        }
    }
}

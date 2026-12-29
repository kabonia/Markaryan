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
    @State private var showBook = false

    var body: some View {
        let pulses = store.crewPulses, waits = pulses.filter { $0.state == .waitsYou }.count
        // Цены, договор, отчёт ждут и без карточки мастера.
        let asks = waits > 0 ? 0 : store.waiting().filter(\.kind.isPerson).count
        let first = pulses.first { $0.state == .waitsYou && $0.target != nil }?.id
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if store.projectTeam.isEmpty {
                    MaketEmptyState(clip: "team", title: "Кто делает ремонт?", text: "Добавьте мастера, прораба, дизайнера или магазин: позвонить и отправить чертежи можно будет в одно касание.")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: asks > 0 ? String(format: "Ждут вас: %lld".tr, asks) : TeamWords.head(waits)).maketFont(34, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(waits + asks > 0 ? Theme.danger : Theme.ink).accessibilityAddTraits(.isHeader)
                        Text(verbatim: String(format: "работают сейчас: %lld".tr, pulses.filter { $0.state == .working || $0.state == .late }.count)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    MWListCard {
                        ForEach(pulses) { pulse in
                            row(pulse, first: pulse.id == first)
                            if pulse.id != pulses.last?.id { MWDivider() }
                        }
                    }
                }
                MaketActionGroup {
                    PlaceRow(.findMaster, "phone", "Найти мастера", "свои, рядом и на площадках", clip: "crew", last: store.activeProjectID == nil)
                    if let object = store.activeProjectID { WhoSeesRow(object: object) { open(.whoSees) } }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Команда".tr, subtitle: store.projectDisplayName, back: { dismiss() }) { menu }
        }
        .screenBackground()
        .maketPinned {
            // Кто‑то ждёт решения — главное там.
            MaketButton(title: "Добавить мастера", icon: "person.badge.plus", primary: first == nil, fill: true) { adding = true }
            MaketButton(title: "Пригласить", icon: "person.2", primary: false, fill: true) { open(.invite) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Команда")
        .addsMaster($adding)
        .navigationDestination(item: $shown) { id in PlaceStep { TeamMemberPage(memberID: id) } }
        .navigationDestination(isPresented: $showBook) { PlaceStep { ContactsBookView() } }
    }

    @ViewBuilder private var menu: some View {
        Button { adding = true } label: { Label("Добавить мастера", systemImage: "person.badge.plus") }
        Button { open(.invite) } label: { Label("Пригласить в объект", systemImage: "person.2") }
        Button { showBook = true } label: { Label("Мои мастера и магазины", systemImage: "person.crop.rectangle.stack") }
    }

    /// Человек, что делает и как идёт. Касание — карточка, «ждёт вас» — сразу к делу, трубка — звонок.
    private func row(_ pulse: CrewPulse, first: Bool) -> some View {
        let member = store.projectTeam.first { $0.id == pulse.id }
        return HStack(spacing: 10) {
            Button { Haptics.tap(); shown = pulse.id } label: {
                HStack(spacing: 12) {
                    MWAvatar(name: pulse.name, size: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: pulse.name).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(verbatim: TeamWords.doing(pulse, role: member.map(TeamWords.role) ?? "")).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                        // Магазину и дизайнеру работ не поручают — «без дела» не про них.
                        if pulse.state != .idle || store.masters.contains(where: { $0.id == pulse.id }) {
                            Text(pulse.tag.tr).font(.footnote.weight(.semibold)).foregroundStyle(TeamWords.ink(pulse.state)).padding(.horizontal, 10).padding(.vertical, 4)
                                .background(TeamWords.tint(pulse.state), in: Capsule())
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityElement(children: .combine)
            if pulse.state == .waitsYou, let target = pulse.target {
                MaketButton(title: "Решить", icon: nil, primary: first) { open(AppPlace(target)) }
            }
            if let phone = member?.phone, !phone.isEmpty {
                Button { Haptics.tap(); ContactActions.call(name: pulse.name, phone: phone, contactID: member?.contactID) } label: {
                    Image(systemName: "phone.fill").font(.headline).foregroundStyle(Theme.ink).frame(width: 48, height: 48).quietPlate()
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .accessibilityLabel(Text(String(format: "Позвонить: %@".tr, pulse.name)))
            }
        }
        .padding(.vertical, 10)
    }
}

extension AppStore {
    /// Команда глазами хозяина: кто ждёт — первым, магазины и УК без дел — последними.
    var crewPulses: [CrewPulse] {
        let works = objectWorks, crew = Set(masters.map(\.id))
        let all = CrewPulse.sorted(projectTeam.map { member in
            let own = projectTasks.filter { ContractorKit.same($0.assignee, member.name) }.map { (id: $0.id, title: $0.title.tr, done: $0.status == .done, going: $0.status == .inProgress) }
            return CrewPulse.make(id: member.id, name: member.name, works: works, tasks: own)
        })
        func aside(_ pulse: CrewPulse) -> Bool { pulse.state == .idle && !crew.contains(pulse.id) }
        return all.filter { !aside($0) } + all.filter(aside)
    }
}

enum TeamWords {
    /// «Один ждёт вас», «Ждут вас: 3», «Никто не ждёт».
    static func head(_ waits: Int) -> String {
        if waits == 0 { return "Никто вас не ждёт".tr }
        return waits == 1 ? "Один ждёт вас".tr : String(format: "Ждут вас: %lld".tr, waits)
    }

    /// «Паркет — гостиная, сделано 60 %», «сдал, примите: Плитка», «Плитка с 12 янв.»; дел нет — роль.
    static func doing(_ pulse: CrewPulse, role: String) -> String {
        if pulse.state == .idle { return role }
        if !pulse.reason.isEmpty { return pulse.reason.tr + ": " + pulse.subject }
        if let share = pulse.progress, share > 0 { return pulse.subject + ", " + String(format: "готово %lld %%".tr, Int((share * 100).rounded())) }
        guard let date = pulse.date else { return pulse.subject }
        return pulse.subject + ", " + String(format: (pulse.state == .waits ? "с %@" : "до %@").tr, WorksWaiting.day(date))
    }

    static func ink(_ state: CrewPulse.State) -> Color {
        switch state {
        case .waitsYou: return Theme.onAccent
        case .late: return Theme.danger
        case .working, .done: return Theme.success
        case .waits, .idle: return Theme.inkSecondary
        }
    }

    static func tint(_ state: CrewPulse.State) -> Color {
        switch state {
        case .waitsYou: return Theme.fill
        case .late: return Theme.dangerTint
        case .working, .done: return Theme.successTint
        case .waits, .idle: return Theme.panelRaised
        }
    }

    static func role(_ member: ObjectTeamMember) -> String { ContactRole(rawValue: member.role)?.title.tr ?? member.role }
    static func phone(_ member: ObjectTeamMember) -> String { member.phone.map { PhoneRU.normalize($0).map(PhoneRU.display) ?? $0 } ?? "" }
}

/// «Написать»: SMS, Telegram, WhatsApp и готовые слова. Без номера и Telegram — серая.
struct WriteMenu<Label: View>: View {
    let name: String
    let phone: String?
    let telegram: String?
    /// Письмо уже готово: в SMS и WhatsApp встаёт само, для Telegram копируется.
    var text: String? = nil
    /// Профиль MAX и почта — у людей из книги.
    var max: URL? = nil
    var mail: URL? = nil
    @ViewBuilder let label: () -> Label

    private var number: String? { phone.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
    private var chat: URL? { ContactActions.telegramURL(handle: telegram, phone: number) }

    var body: some View {
        Menu {
            if let number { Button { ContactActions.sms(phone: number, body: text) } label: { SwiftUI.Label("Сообщение", systemImage: "message.fill") } }
            if let chat {
                Button {
                    ContactActions.telegram(chat, text: text)
                    if text != nil { UndoCenter.shared.saved("Текст скопирован — вставьте в чат") }
                } label: { SwiftUI.Label("Telegram", systemImage: "paperplane.fill") }
            }
            if let number, let link = PhoneRU.whatsAppURL(number, text: text) {
                Button { ContactActions.open(link) } label: { SwiftUI.Label("WhatsApp (может не открыться)", systemImage: "bubble.left.fill") }
            }
            if let max { Button { ContactActions.open(max) } label: { SwiftUI.Label("MAX", systemImage: "bubble.left.and.bubble.right.fill") } }
            if let mail { Button { ContactActions.open(mail) } label: { SwiftUI.Label("Почта", systemImage: "envelope.fill") } }
            if let number, text == nil {
                Section("Готовые сообщения") {
                    ForEach(["Пришлите, пожалуйста, фотоотчёт за сегодня.", "Когда будете на объекте?", "Перезвоните, пожалуйста, когда сможете."], id: \.self) { text in
                        Button(text.tr) { ContactActions.sms(phone: number, body: text.tr) }
                    }
                }
            }
            Section {
                if let text {
                    Button { ContactActions.copy(text); UndoCenter.shared.saved("Текст скопирован") } label: { SwiftUI.Label("Скопировать текст", systemImage: "doc.on.doc") }
                    Button { ContactActions.share([text]) } label: { SwiftUI.Label("Другое приложение", systemImage: "square.and.arrow.up") }
                }
                if let number {
                    Button { ContactActions.copy(PhoneRU.normalize(number) ?? number); UndoCenter.shared.saved("Номер скопирован") } label: { SwiftUI.Label("Скопировать номер", systemImage: "number") }
                }
            }
        } label: { label() }
        .disabled(number == nil && chat == nil && max == nil && mail == nil)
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
    @State private var paying = false
    @State private var showing = false
    @State private var contract: WorkContractView.Start?
    private var member: ObjectTeamMember? { store.projectTeam.first { $0.id == memberID } }

    var body: some View {
        if let member { content(member) } else {
            MaketEmptyState(symbol: "person", title: "Человека уже нет в команде", button: "Назад", page: true) { dismiss() }
        }
    }

    private func content(_ member: ObjectTeamMember) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                head(member)
                actions(member)
                facts(member)
                topics(member)
                deals(member)
                MemberWorks(member: member)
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
                    MaketActionRow(symbol: "person.badge.minus", title: "Убрать из команды", detail: "его работы и замечания останутся", destructive: true, chevron: false) { remove(member) }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: member.name, subtitle: TeamWords.role(member), trailingCaption: "Изменить", trailingAction: { editing = true },
                        back: { dismiss() }) { EmptyView() }
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Команда")
        .sheet(isPresented: $paying) { NavigationStack { SpendForm(line: nil, article: nil, payee: member.name) }.presentationDragIndicator(.visible) }
        .sheet(isPresented: $editing) { TeamMemberEditor(member: member, isNew: false) }
        .navigationDestination(item: $contract) { start in PlaceStep { ContractStep(start: start) } }
    }

    private func head(_ member: ObjectTeamMember) -> some View {
        let phone = TeamWords.phone(member)
        return VStack(spacing: 4) {
            MWAvatar(name: member.name, size: 104).padding(.bottom, 8)
            Text(member.name).maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
            Text(phone.isEmpty ? "Телефон не указан".tr : phone).font(.body).monospacedDigit().foregroundStyle(Theme.muted).textSelection(.enabled)
            if member.shared { Label("Видно участникам объекта", systemImage: "eye").font(.footnote).foregroundStyle(Theme.muted) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    /// Заплатили, замечания, отставание — только то, что уже есть в объекте.
    @ViewBuilder private func facts(_ member: ObjectTeamMember) -> some View {
        // Оплата по договору — его, даже если в ней имя «как в паспорте».
        let own = Set(store.paymentStages.filter { store.pays($0, member.id, member.name) }.map(\.id))
        let facts = MasterFacts.make(id: member.id, name: member.name, works: store.objectWorks,
                                     spends: store.objectMoney.spends.map { ($0.stageID.map(own.contains) == true ? member.name : $0.payee, $0.amount) })
        let items: [(value: String, label: String)] = [
            facts.paid > 0 ? (MoneyText.short(facts.paid), "заплатили".tr) : nil,
            facts.total > 0 ? (String(format: "%lld из %lld".tr, facts.open, facts.total), "замечаний открыто".tr) : nil,
            facts.late.map { $0 > 0 ? (String(format: "+%lld дн.".tr, $0), "от графика".tr) : ("0", "дней опоздания".tr) }
        ].compactMap { $0 }
        if !items.isEmpty { MaketNumbers(items: items) }
    }

    /// «О чём спросить»: собрано из графика, замечаний и доставок — читается одним взглядом перед звонком.
    @ViewBuilder private func topics(_ member: ObjectTeamMember) -> some View {
        let list = CallTopic.list(id: member.id, name: member.name, works: store.objectWorks)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("О чём спросить").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                ForEach(list) { topic in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(topic.kind == .late ? Theme.danger : Theme.accent).frame(width: 6, height: 6).offset(y: -3).accessibilityHidden(true)
                        Text(verbatim: String(format: topic.text.tr, topic.subject, topic.date.map(WorksWaiting.day) ?? "")).font(.body).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    /// Четыре дела, ради которых открывают человека. Номера нет — на его месте «Добавить номер».
    private func actions(_ member: ObjectTeamMember) -> some View {
        MaketIconTiles {
            if let phone = member.phone, !phone.isEmpty {
                Button { Haptics.tap(); ContactActions.call(name: member.name, phone: phone, contactID: member.contactID) } label: { MaketIconTile(symbol: "phone", title: "Позвонить") }
                WriteMenu(name: member.name, phone: phone, telegram: member.telegram) { MaketIconTile(symbol: "message", title: "Написать") }
            } else {
                Button { Haptics.tap(); editing = true } label: { MaketIconTile(symbol: "phone.badge.plus", title: "Телефон") }
                    .accessibilityLabel(Text("Добавить телефон"))
                if member.telegram != nil {
                    WriteMenu(name: member.name, phone: nil, telegram: member.telegram) { MaketIconTile(symbol: "message", title: "Написать") }
                }
            }
            Button { Haptics.tap(); pay(member) } label: { MaketIconTile(symbol: "rublesign", title: "Заплатить") }
            PlaceLink(place: .sendTo(member.id)) { MaketIconTile(symbol: "paperplane", title: "Отправить") }
        }
    }

    /// Ему назначен платёж — открываем его; нет — записываем трату на его имя.
    private func pay(_ member: ObjectTeamMember) {
        if let next = store.paymentStages.first(where: { $0.payeeID == member.id && store.paymentPaid($0) == nil }) { open(.payment(next.id)) } else { paying = true }
    }

    @ViewBuilder private func deals(_ member: ObjectTeamMember) -> some View {
        let craft = store.masters.contains { $0.id == member.id }
        let inBook = member.contactID.flatMap { book.contact($0) } != nil
        if craft || inBook {
            MaketActionGroup {
                if craft {
                    PlaceRow(.crewLink(member.id), "link", "Ссылка мастеру", store.crewLine(for: member.id), clip: "crew")
                    if member.phone != nil || member.telegram != nil {
                        MaketActionRow(symbol: "video", title: "Показать комнату по видео", detail: "мастер увидит камеру и размеры", separator: true) { showing = true }
                    }
                    ContractMasterRow(memberID: member.id, separator: inBook) { contract = $0 }
                }
                if inBook, let contact = member.contactID {
                    PlaceRow(.contact(contact), "person.crop.rectangle.stack", "Карточка в «Моих мастерах»", "названные цены, оценка, ИНН", last: true)
                }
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
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
    }

    private func days(_ work: WorkItem) -> String { WorksWaiting.span(work.start, work.end) }

    private func remove(_ member: ObjectTeamMember) {
        dismiss()
        TeamRemoval.remove(member.id, store: store)
    }
}

/// «Его работы»: сделанное в ваших объектах — было, стало и сколько заняло.
private struct MemberWorks: View {
    let member: ObjectTeamMember
    @EnvironmentObject private var store: AppStore
    @State private var shown: MasterCard?

    var body: some View {
        let works = store.pastWorks(contactID: member.contactID, name: member.name, phone: member.phone), pictures = works.filter { $0.after != nil }
        if !works.isEmpty {
            MaketActionGroup {
                MaketActionRow(symbol: "photo.stack", title: "Его работы", detail: pictures.isEmpty ? "сделано в ваших объектах" : "было и стало, сколько заняло", value: "\(works.count)", clip: "photo") {
                    shown = MasterCard(id: member.id.uuidString, name: member.name, own: works)
                }
            }
            .sheet(item: $shown) { MasterWorksSheet(card: $0) }
        }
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
                MasterPicker(title: "Из моих мастеров", taken: Set(store.projectTeam.compactMap(\.contactID))) { contact in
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
                } footer: { Text("Заметка видна только вам.") }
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
            .pageTitle((isNew ? "Новый человек" : "Изменить").tr)
            .windowBar("Отмена") { dismiss() }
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

/// Выбор из «Моих мастеров и магазинов»: в команду, в замечание, «Кто назвал цену?». `taken` — кого не показывать.
struct MasterPicker: View {
    /// Русский ключ.
    let title: String
    var taken: Set<UUID> = []
    let pick: (CraftContact) -> Void
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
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
                                Text(verbatim: contact.name).font(.headline).foregroundStyle(Theme.ink)
                                Text(verbatim: contact.subtitle).font(.subheadline).foregroundStyle(Theme.muted)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .searchable(text: $query, prompt: "Имя, специальность или номер")
            .pageTitle(title.tr)
            .windowBar { dismiss() }
        }
        .tint(Theme.accent)
    }
}

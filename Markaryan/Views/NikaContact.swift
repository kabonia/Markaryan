import SwiftUI

// MARK: - Карточка человека: «позвони Сергею», «напиши прорабу, что плитка приехала»
// Кого искать — `NikaReach`, кто нашёлся — `NikaDesk.people`: сначала команда объекта, потом «Мои мастера». Один — сразу его карточка,
// несколько — выбор, никого — так и сказано, и кнопка «Добавить». Сообщение видно целиком, его можно поправить. Набирает и
// отправляет человек сам: Ника не звонит и не пишет за него никогда.

struct VoiceContactSheet: View {
    let reach: NikaReach
    let close: () -> Void
    @EnvironmentObject private var store: AppStore
    /// Кого выбрали из похожих.
    @State private var picked: VoiceContactCandidate?
    @State private var findMaster = false

    private var people: [VoiceContactCandidate] { NikaDesk.people(reach, store: store) }
    private var trade: Trade? { reach.trade.flatMap(Trade.init(rawValue:)) }

    var body: some View {
        let people = people, one = picked ?? (people.count == 1 ? people.first : nil)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let one {
                        NikaPersonCard(person: one, reach: reach, trade: trade, close: close, add: add)
                    } else if people.isEmpty {
                        nobody
                    } else {
                        ForEach(people) { row($0) }
                    }
                }
                .padding(20)
            }
            .screenBackground(mesh: false)
            .navigationTitle(title(one))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { close() } } }
            .sheet(isPresented: $findMaster) { CallMasterSheet(scope: scope) }
        }
    }

    private func title(_ one: VoiceContactCandidate?) -> String {
        if one != nil { return (reach.message ? "Написать" : "Позвонить").tr }
        return (reach.message ? "Кому написать?" : "Кому позвонить?").tr
    }

    private func row(_ person: VoiceContactCandidate) -> some View {
        Button { picked = person } label: {
            HStack(spacing: 12) {
                MWAvatar(name: person.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: person.name).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(verbatim: person.detail).captionStyle()
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .softCard()
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: Никого

    /// «Не нашла: Сергей» — и сразу, что сделать.
    private var nobody: some View {
        let who = reach.name.map(NikaPeople.title) ?? VoiceContactMatcher.whoText(role: reach.role, trade: reach.trade)
        let lost = HumanVoice.voiceSetting == "male" ? "Не нашёл: %@" : "Не нашла: %@"
        return VStack(alignment: .leading, spacing: 12) {
            Text(String(format: lost.tr, who)).sectionTitleStyle()
            Text("Нет ни в команде объекта, ни среди ваших мастеров. Добавьте — и дальше хватит одного слова.")
                .captionStyle()
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Добавить", icon: "person.badge.plus") { add() }
            if canFindMaster {
                Button { findMaster = true } label: { SecondaryActionLabel(title: "Найти мастера", icon: "magnifyingglass") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if reach.role == "store" || reach.role == "supplier" {
                NearbyStoresButton(query: "строительный магазин", title: "Магазины рядом")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    /// Команда объекта: добавить человека или его номер. Навигатор сам закроет этот лист.
    private func add() { AppNavigator.shared.open(.team) }

    private var canFindMaster: Bool { reach.name == nil && (reach.trade != nil || ["master", "brigade", "foreman"].contains(reach.role ?? "")) }

    /// Запрос мастеру той специальности, что назвали (прораб — ремонт под ключ).
    private var scope: WorkScope {
        let asked = trade ?? .general
        return WorkScope(trade: asked, title: asked.title, lines: [], place: store.projectCityOrNil)
    }
}

// MARK: - Один человек

private struct NikaPersonCard: View {
    let person: VoiceContactCandidate
    let reach: NikaReach
    let trade: Trade?
    let close: () -> Void
    let add: () -> Void
    @EnvironmentObject private var store: AppStore
    @State private var writing: Bool
    @State private var letter = ""
    @State private var asksHow = false
    @FocusState private var editing: Bool

    init(person: VoiceContactCandidate, reach: NikaReach, trade: Trade?, close: @escaping () -> Void, add: @escaping () -> Void) {
        self.person = person
        self.reach = reach
        self.trade = trade
        self.close = close
        self.add = add
        _writing = State(initialValue: reach.message)
    }

    private var phone: String? { person.phone.flatMap { PhoneRU.telURL($0) == nil ? nil : $0 } }
    private var telegram: URL? { ContactActions.telegramURL(handle: person.telegram, phone: nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            head
            if phone == nil, telegram == nil {
                Text("Номера нет — добавьте его, и позвоню сразу.").captionStyle().fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: "Добавить номер", icon: "phone.badge.plus") { add() }
            } else if writing {
                message
            } else {
                call
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .onAppear { if letter.isEmpty { letter = reach.letter(to: person.name, object: store.projectDisplayName) { $0.tr } } }
        .confirmationDialog("Чем отправить?", isPresented: $asksHow, titleVisibility: .visible) { ways }
    }

    private var head: some View {
        HStack(spacing: 12) {
            MWAvatar(name: person.name, size: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: person.name).sectionTitleStyle()
                Text(verbatim: person.detail).captionStyle()
                if let phone { Text(verbatim: PhoneRU.display(phone)).captionStyle().monospacedDigit() }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var call: some View {
        if let phone {
            // Через ContactActions: после звонка — «Итог разговора».
            PrimaryButton(title: "Позвонить", icon: "phone.fill") {
                ContactActions.call(name: person.name, phone: phone, trade: trade)
                close()
            }
        }
        Button { writing = true } label: { SecondaryActionLabel(title: "Написать", icon: "message") }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    @ViewBuilder private var message: some View {
        TextField("Сообщение", text: $letter, axis: .vertical)
            .lineLimit(3...10)
            .font(.body)
            .foregroundStyle(Theme.ink)
            .focused($editing)
            .padding(14)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        PrimaryButton(title: "Отправить", icon: "paperplane.fill") {
            editing = false
            if phone != nil, telegram != nil { asksHow = true } else if phone != nil { sms() } else { chat() }
        }
        .disabled(letter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        HStack(spacing: 16) {
            Button("Изменить") { editing = true }
            Button("Другое приложение") { ContactActions.share([letter]) }
            Spacer(minLength: 0)
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.quiet)
        if phone == nil, telegram != nil {
            Text("Telegram не принимает готовый текст: он скопируется — вставьте его в чат.").captionStyle().fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var ways: some View {
        Button("Сообщение (SMS)") { sms() }
        Button("Telegram — текст скопируется") { chat() }
        Button("Отмена", role: .cancel) {}
    }

    private func sms() { ContactActions.sms(phone: phone, body: letter) }
    private func chat() { if let telegram { ContactActions.telegram(telegram, text: letter) } }
}

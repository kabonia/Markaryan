import SwiftUI

// MARK: - «Договор с мастером»: список договоров и сам договор
//
// Пять коротких шагов (WorkContractSteps.swift), в каждом уже вписано разумное из объекта, — и готовый документ
// (WorkContractPage.swift): отправить мастеру, напечатать, приложить подписанную бумагу. Данные — AppStore+Contracts.swift,
// правила и текст — WorkContract.swift и WorkContractText.swift с тестами.

/// Договоры объекта: с кем, о чём, на какую сумму и что с договором.
struct WorkContractsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Раздел «Платежи», «Мои объекты», «Сколько стоит ремонт» — чужие экраны: открывает тот, кто показал этот.
    var openPayments: (() -> Void)?
    var openObjects: (() -> Void)?
    var openEstimate: (() -> Void)?
    @State private var opened: Opened?
    @State private var showSample = false
    @State private var checking = false
    @State private var removing: WorkContract?

    init(openPayments: (() -> Void)? = nil, openObjects: (() -> Void)? = nil, openEstimate: (() -> Void)? = nil) {
        self.openPayments = openPayments
        self.openObjects = openObjects
        self.openEstimate = openEstimate
    }

    private struct Opened: Identifiable, Hashable {
        let id = UUID()
        let start: WorkContractView.Start
    }

    var body: some View {
        let contracts = store.contracts
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !store.inObject {
                    noObject
                } else if contracts.isEmpty {
                    empty
                } else {
                    ForEach(contracts) { contract in row(contract) }
                    check
                    MWNote(text: "Договоры видят те, с кем вы вместе ведёте объект. Паспорта и подписанные бумаги остаются только на этом iPhone.".tr, symbol: "lock")
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Договоры".tr, subtitle: store.inObject ? store.projectDisplayName : "", trailingCaption: "Образец",
                        trailingAction: { showSample = true }, back: { dismiss() }) { EmptyView() }
        }
        .screenBackground()
        // На пустом экране жёлтая кнопка уже в карточке: второй такой же не ставим.
        .contractBar(store.inObject && !contracts.isEmpty) {
            PrimaryButton(title: "Составить договор", icon: "signature") { open(.new) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Договоры")
        .navigationDestination(item: $opened) { item in
            WorkContractView(item.start, openPayments: openPayments, openEstimate: openEstimate)
        }
        .navigationDestination(isPresented: $showSample) { ContractSampleView() }
        .navigationDestination(isPresented: $checking) { ContractCheckView(compose: { checking = false; open(.new) }) }
        .confirmationDialog("Удалить подписанный договор?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
                            titleVisibility: .visible, presenting: removing) { contract in
            Button("Удалить", role: .destructive) { remove(contract) }
            Button("Оставить", role: .cancel) {}
        } message: { _ in Text("С ним уйдёт и приложенная бумага с подписями. Платежи останутся.") }
        .task { store.sweepContractFiles() }
    }

    private func open(_ start: WorkContractView.Start) { opened = Opened(start: start) }

    // MARK: Пусто

    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            MaketEmptyState(clip: "docs", title: "Договора ещё нет",
                            text: "Работы, цену, сроки и платежи возьмём из объекта. Останется проверить и отправить мастеру — это пара минут, бесплатно.",
                            button: "Составить договор", icon: "signature") { open(.new) }
            check
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Зачем договор", inCard: true)
                reason("rublesign.circle", "Цена не вырастет посреди ремонта", "Она твёрдая: новые работы — только после вашего согласия.")
                reason("checkmark.shield", "Платите за сделанное", "Аванс небольшой, остальное — когда работы приняты.")
                reason("wrench.and.screwdriver", "Недоделки исправят бесплатно", "Срок исправления и гарантия записаны на бумаге.")
            }
            .padding(16).softCard()
        }
    }

    /// Договор принёс мастер — проверить его, а не составлять свой.
    private var check: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "doc.text.magnifyingglass", title: "Проверить чужой договор", detail: "снимите — опасные места покраснеют", clip: "quotecheck") { checking = true }
        }
    }

    private func reason(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                Text(text.tr).captionStyle()
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var noObject: some View {
        MaketEmptyState(symbol: "square.stack.3d.up", title: "Сначала выберите объект",
                        text: "Договор составляют по объекту: из него возьмём адрес, работы и сроки.",
                        button: openObjects == nil ? nil : "Выбрать объект", icon: "house", action: openObjects)
    }

    // MARK: Строка

    private func row(_ contract: WorkContract) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Button { open(.contract(contract.id)) } label: { rowFace(contract) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityHint("Открыть договор")
            Menu {
                Button { copy(contract) } label: { Label("Сделать копию", systemImage: "plus.square.on.square") }
                Button(role: .destructive) { askRemove(contract) } label: { Label("Удалить договор", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44).quietPlate()
            }
            .accessibilityLabel(String(format: "Ещё: %@".tr, contract.title))
        }
        .padding(14).softCard()
    }

    private func rowFace(_ contract: WorkContract) -> some View {
        let name = contract.master.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .top, spacing: 12) {
            MWAvatar(name: name.isEmpty ? "?" : name, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(name.isEmpty ? "Мастер не выбран".tr : name).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
                Text([contract.title, contract.subject].filter { !$0.isEmpty }.joined(separator: " · ")).captionStyle().lineLimit(2)
                if contract.price > 0 {
                    Text(CalculationEngine.money(contract.price)).maketFont(20, .semibold, relativeTo: .title3, digits: true).foregroundStyle(Theme.ink)
                }
                ContractStateTag(contract: contract).padding(.top, 2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Копия и удаление

    private func copy(_ contract: WorkContract) {
        guard let id = store.copyContract(contract.id) else { return }
        Haptics.success()
        UndoCenter.shared.offer("Копия договора готова".tr) { _ = store.removeContract(id) }
    }

    private func askRemove(_ contract: WorkContract) {
        if contract.isSigned { removing = contract } else { remove(contract) }
    }

    private func remove(_ contract: WorkContract) {
        removing = nil
        guard let undo = store.removeContract(contract.id) else { return }
        UndoCenter.shared.deleted("Договор удалён".tr, undo: undo)
    }
}

/// Что с договором: черновик с шагом, отправлен, подписан — словом и цветом.
struct ContractStateTag: View {
    let contract: WorkContract

    var body: some View {
        StatusTag(contract.stateNote(day: WorksWaiting.day), kind: kind, icon: icon)
    }

    private var kind: StatusTag.Kind {
        switch contract.state {
        case .signed: return .success
        case .sent: return .accent
        case .draft: return .neutral
        }
    }

    private var icon: String {
        switch contract.state {
        case .signed: return "checkmark"
        case .sent: return "paperplane"
        case .draft: return "pencil"
        }
    }
}

/// Строка «Договор» для карточки мастера: есть — открыть, нет — составить с ним.
struct ContractMasterRow: View {
    @EnvironmentObject private var store: AppStore
    let memberID: UUID
    var separator = false
    let open: (WorkContractView.Start) -> Void

    var body: some View {
        let contract = store.objectWorks.contracts(with: memberID).first
        MaketActionRow(symbol: "signature", title: contract?.title ?? "Составить договор",
                       detail: contract.map { $0.documentNote(money: ContractFormat.app.money, day: WorksWaiting.day) } ?? "работы, цена, сроки и гарантия — на бумаге",
                       separator: separator) {
            open(contract.map { .contract($0.id) } ?? .master(memberID))
        }
    }
}

// MARK: - Открытый договор

/// Договор, который сейчас на экране. Правки видны сразу, в объект записываются через полсекунды и при уходе: каждая буква
/// в каждом поле книгу объекта не трогает.
@MainActor final class ContractEditor: ObservableObject {
    @Published var contract: WorkContract { didSet { if contract != oldValue { changed() } } }
    /// Телефон мастера и паспорта — только на этом iPhone.
    @Published var papers: ContractPapers { didSet { if papers != oldValue { changed() } } }
    /// Работы объекта; nil — ещё считаем.
    @Published private(set) var pool: ContractPool?
    @Published private(set) var people: [ContractPerson] = []
    /// Мастер из списка: его специальность и предложение. nil — имя вписали сами.
    @Published private(set) var person: ContractPerson?
    /// Вписанного мастера — и в команду объекта: тогда у него появятся платежи и дела.
    @Published var joinsTeam = true
    /// Договор уже записан в объект.
    @Published private(set) var isKept: Bool
    /// Договора больше нет: удалили здесь или на другом телефоне.
    @Published private(set) var isGone = false
    /// Открытый шаг; nil — документ.
    @Published var step: WorkContract.Step?

    let store: AppStore
    private let start: WorkContractView.Start
    private let object: UUID?
    private var saved: WorkContract
    private var savedPapers: ContractPapers
    private var timer: Task<Void, Never>?
    /// Изменил не человек (заполнили сами, пришла правка второго участника) — записывать не нужно.
    private var isQuiet = false
    private var isTouched = false

    init(store: AppStore, start: WorkContractView.Start) {
        self.store = store
        self.start = start
        object = store.activeProjectID
        let found: WorkContract?, opened: ContractPapers
        if case .contract(let id) = start {
            found = store.objectWorks.contract(id)
            opened = store.contractFiles.papers(id)
        } else {
            found = nil
            opened = ContractPapers()
        }
        let first = found ?? WorkContract.draft(number: store.objectWorks.nextContractNumber, master: nil, from: store.contractSources([:], person: nil))
        contract = first
        papers = opened
        saved = first
        savedPapers = opened
        isKept = found != nil
        step = first.isSigned ? nil : first.step
        if case .contract = start, found == nil { isGone = true }
    }

    // MARK: Запись

    private func changed() {
        guard !isQuiet else { return }
        isTouched = true
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Записать сейчас. Новый договор, в котором ничего не выбрали, в объект не попадает: открыли, посмотрели и ушли.
    func flush() {
        timer?.cancel()
        // Объект могли сменить, пока экран открыт: в чужой не пишем.
        guard isTouched, !isGone, store.activeProjectID == object else { return }
        store.rememberContractOwner(contract)
        // Вписали только себя и ушли — имя запомним, а черновик без мастера и работ не заводим.
        guard isKept || contract.worksTouched || !papers.isEmpty || contract.master.name.contains(where: \.isLetter) else { return }
        if contract != saved || !isKept {
            store.keepContract(contract)
            isKept = true
            saved = store.objectWorks.contract(contract.id) ?? contract
            // Отправленный после правки снова черновик — так решает книга объекта.
            quietly { contract = saved }
        }
        if papers != savedPapers, store.contractFiles.save(papers, for: contract.id) { savedPapers = papers }
    }

    /// Второй участник поправил или удалил этот договор: берём его правку, если своей незаписанной нет.
    func follow() {
        guard isKept, !isGone, contract == saved, store.activeProjectID == object else { return }
        guard let now = store.objectWorks.contract(contract.id) else { isGone = true; return }
        guard now != contract else { return }
        saved = now
        quietly { contract = now }
    }

    private func quietly(_ change: () -> Void) {
        isQuiet = true
        change()
        isQuiet = false
    }

    /// Изменение, которое нужно в объекте сразу: отправили, подписали.
    func commit(_ change: (inout WorkContract) -> Void) {
        change(&contract)
        isTouched = true
        flush()
    }

    /// «Отменить» возвращает договор, даже если с экрана уже ушли.
    func offerUndo(_ text: String, _ before: WorkContract) {
        let store = store
        UndoCenter.shared.offer(text) { [weak self] in
            guard let self else { return store.keepContract(before) }
            contract = before
            flush()
        }
    }

    /// Договор понадобился целиком (отправить, скопировать, поставить платежи) — он должен быть в объекте.
    func keep() { commit { _ in } }

    func remove() -> (() -> Void)? {
        timer?.cancel()
        isGone = true
        return isKept ? store.removeContract(contract.id) : nil
    }

    // MARK: Данные объекта

    /// Работы и люди. Смета большого дома считается не мгновенно, поэтому — когда экран уже виден.
    func load() {
        guard pool == nil else { return }
        pool = store.contractPool()
        people = store.contractPeople()
        person = people.first { $0.memberID != nil && $0.memberID == contract.masterID }
        guard !isKept else { return }
        // Мастер понятен сразу — уже выбран: со страницы человека, из «Сравнить цены», единственный в команде.
        let guess: ContractPerson?
        switch start {
        case .contract: guess = nil
        case .new: guess = people.first { $0.offer != nil } ?? (people.filter { $0.memberID != nil }.count == 1 ? people.first { $0.memberID != nil } : nil)
        case .master(let id): guess = people.first { $0.memberID == id }
        case .tender(let id):
            let offer = TenderCenter.shared.tenders.first { $0.id == id }.flatMap(ContractOffer.init(winnerOf:))
            guess = people.first { $0.offer != nil && $0.offer == offer } ?? offer.map { ContractPerson(id: "offer", name: $0.name, phone: $0.phone, offer: $0) }
        }
        if let guess { quietly { pick(guess) } }
    }

    /// Пришли цены мастеров с сервера, поменяли команду — список людей свежий.
    func reloadPeople() {
        guard pool != nil else { return }
        let next = store.contractPeople()
        guard next != people else { return }
        people = next
        if let own = next.first(where: { $0.memberID != nil && $0.memberID == contract.masterID }) { person = own }
    }

    var sources: ContractSources { store.contractSources(pool ?? [:], person: person, contract: contract.id) }

    // MARK: Мастер

    func isPicked(_ item: ContractPerson) -> Bool { item.memberID != nil ? contract.masterID == item.memberID : person?.id == item.id }

    /// Выбрали мастера: стороны, работы, цена и сроки — под него. Поправленное руками остаётся.
    func pick(_ item: ContractPerson) {
        // Нажали на уже выбранного — ничего не пересобираем.
        guard !isPicked(item) || contract.master.name.isEmpty else { return }
        let before = contract, phone = papers.masterPhone, was = person
        var next = contract
        // Гарантию обещал прежний мастер — к новому она не относится.
        if let promised = person?.offer?.warrantyMonths, promised == next.warrantyMonths { next.warrantyMonths = 24 }
        person = item
        next.forgetMaster()
        next.master = item.offer?.party ?? .init(kind: item.kind, name: item.name)
        if next.master.taxID.isEmpty { next.master.taxID = item.taxID }
        next.masterID = item.memberID
        fill(&next)
        contract = next
        papers.masterPhone = item.memberID == nil ? item.phone : ""
        // Готовый договор пересобрался под другого — об этом сказано, и это можно вернуть.
        if isKept, before.step == nil, before.works.map(\.source) != next.works.map(\.source) || before.price != next.price {
            let store = store
            UndoCenter.shared.offer("Работы и цена — под этого мастера".tr) { [weak self] in
                if let self {
                    (person, contract, papers.masterPhone) = (was, before, phone)
                    flush()
                } else {
                    store.keepContract(before)
                    var papers = store.contractFiles.papers(before.id)
                    papers.masterPhone = phone
                    store.contractFiles.save(papers, for: before.id)
                }
            }
        }
    }

    /// «Вписать другого»: работы, цену и сроки подберём, когда назовут имя (`confirmMaster`).
    func typeOwn(name: String = "", phone: String = "") {
        person = nil
        var next = contract
        next.forgetMaster()
        next.masterID = nil
        next.master = .init(name: name)
        contract = next
        papers.masterPhone = phone
    }

    private func fill(_ contract: inout WorkContract) {
        guard pool != nil else { return }
        let master = ContractMaster(id: contract.masterID, name: contract.master.name, trades: person?.trades ?? [])
        contract.fill(for: master, from: sources, dayOff: store.contractDayOff)
        if let months = person?.offer?.warrantyMonths, months > 0 { contract.warrantyMonths = months }
    }

    /// Шаг с мастером пройден: вписанного — в команду, пустому договору — работы, цену и сроки.
    func confirmMaster() {
        var next = contract
        next.master.name = next.master.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.masterID == nil, joinsTeam {
            let own = person ?? ContractPerson(id: "own", name: next.master.name, phone: papers.masterPhone)
            var joined = own
            joined.phone = papers.masterPhone
            next.masterID = store.joinTeam(joined)
            // Телефон теперь в команде объекта — второй раз его не храним.
            if next.masterID != nil { papers.masterPhone = "" }
        }
        if (next.works.isEmpty && !next.worksTouched) || next.payments.isEmpty || next.start == nil { fill(&next) }
        contract = next
        isTouched = true
        flush()
        reloadPeople()
    }

    var masterPhone: String { store.contractPhone(contract, papers: papers) }

    // MARK: Документ

    var document: ContractDocument { ContractDocument.make(contract, papers: papers, masterPhone: masterPhone, format: .app) }

    /// Файл для мастера, печати и просмотра.
    func file() async -> URL? { await WorkContractPDF.file(document, name: contract.documentTitle) }
}

/// Договор: новый — по шагам, готовый — документом.
struct WorkContractView: View {
    enum Start: Hashable {
        /// Готовый договор или черновик — с того места, где остановились.
        case contract(UUID)
        case new
        /// Новый с этим участником команды — из карточки мастера.
        case master(UUID)
        /// Новый по предложению, которое выбрали в «Сравнить цены мастеров»: имя, работы, сумма и срок уже вписаны.
        case tender(String)
    }

    @EnvironmentObject private var store: AppStore
    private let start: Start
    private let openPayments: (() -> Void)?
    private let openEstimate: (() -> Void)?

    init(_ start: Start = .new, openPayments: (() -> Void)? = nil, openEstimate: (() -> Void)? = nil) {
        self.start = start
        self.openPayments = openPayments
        self.openEstimate = openEstimate
    }

    var body: some View { ContractScreen(store: store, start: start, openPayments: openPayments, openEstimate: openEstimate) }
}

private struct ContractScreen: View {
    @StateObject private var editor: ContractEditor
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var keyboard = FloatingTabBarState.shared
    let openPayments: (() -> Void)?
    let openEstimate: (() -> Void)?
    /// Шаг открыли из готового документа: «Готово» вернёт к нему.
    @State private var isEditing = false
    /// К какой карточке шага прокрутить: «Изменить» у «Гарантии» — сразу к гарантии.
    @State private var anchor: ContractAnchor?

    init(store: AppStore, start: WorkContractView.Start, openPayments: (() -> Void)?, openEstimate: (() -> Void)?) {
        _editor = StateObject(wrappedValue: ContractEditor(store: store, start: start))
        self.openPayments = openPayments
        self.openEstimate = openEstimate
    }

    var body: some View {
        content
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .hidesFloatingTabBar()
            .helperScreen("Договор")
            .task {
                editor.load()
                await TenderCenter.shared.refreshIfNeeded()
                editor.reloadPeople()
            }
            .onChange(of: store.objectWorks.contracts) { _, _ in editor.follow() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { editor.flush() } }
            .onDisappear { editor.flush() }
    }

    @ViewBuilder private var content: some View {
        if editor.isGone {
            MaketEmptyState(symbol: "trash", title: "Договор удалён", button: "К договорам", icon: "arrow.left", page: true) { dismiss() }
        } else if let step = editor.step {
            steps(step)
        } else {
            ContractPage(editor: editor, openPayments: openPayments, edit: edit, close: close)
        }
    }

    // MARK: Шаги

    private func steps(_ step: WorkContract.Step) -> some View {
        VStack(spacing: 0) {
            head(step)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(step.question.tr).screenTitleStyle().fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                            Text(step.why.tr).captionStyle().fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 2)
                        fields(step)
                    }
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 28)
                    .readableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
                .task(id: anchor) {
                    guard let anchor else { return }
                    // Карточки шага уже на месте — можно ехать к нужной.
                    try? await Task.sleep(for: .milliseconds(120))
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(anchor, anchor: .top) }
                    self.anchor = nil
                }
            }
            // Новый шаг — с начала, а не с того места, где остановилась прокрутка прошлого.
            .id(step)
        }
        // С открытой клавиатурой низ убран: на маленьком iPhone он закрыл бы поле, которое заполняют.
        .contractBar(!keyboard.keyboardShown) { next(step) }
    }

    private func head(_ step: WorkContract.Step) -> some View {
        VStack(spacing: 10) {
            MaketTopBar(title: "Договор с мастером".tr,
                        subtitle: isEditing ? editor.contract.title : String(format: "шаг %lld из %lld".tr, step.number, WorkContract.Step.allCases.count),
                        back: { back(step) }) { menu }
            if !isEditing {
                MaketRuler(progress: Double(step.number) / Double(WorkContract.Step.allCases.count), marks: WorkContract.Step.allCases.count, height: 14)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 6)
        .readableWidth()
    }

    @ViewBuilder private var menu: some View {
        Button { show(nil) } label: { Label("Посмотреть договор", systemImage: "doc.text") }
        Button(role: .destructive) { remove() } label: { Label("Удалить черновик", systemImage: "trash") }
    }

    @ViewBuilder private func fields(_ step: WorkContract.Step) -> some View {
        switch step {
        case .master: ContractMasterStep(editor: editor)
        case .works: ContractWorksStep(editor: editor, openEstimate: openEstimate)
        case .money: ContractMoneyStep(editor: editor)
        case .dates: ContractDatesStep(editor: editor)
        case .terms: ContractTermsStep(editor: editor)
        }
    }

    /// Закреплённый низ: одна кнопка и причина, если нажать пока нельзя.
    @ViewBuilder private func next(_ step: WorkContract.Step) -> some View {
        let reason = editor.contract.problem(in: step, money: CalculationEngine.money)
        let isLast = step.next == nil
        PrimaryButton(title: isEditing ? "Готово" : (isLast ? "Показать договор" : "Дальше"), icon: isEditing || isLast ? "checkmark" : "arrow.right") { forward(step) }
            .disabled(reason != nil)
        if let reason {
            MaketDisabledReason(reason).frame(maxWidth: .infinity, alignment: .leading)
        } else if step == .works {
            Text(ContractWords.works(editor.contract.works.count)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
        }
    }

    private func forward(_ step: WorkContract.Step) {
        if step == .master { editor.confirmMaster() }
        if isEditing { return show(nil) }
        // Назад и снова вперёд: черновик помнит самый дальний шаг.
        let reached = editor.contract.step?.number ?? 0
        if let next = step.next {
            editor.commit { if next.number > reached { $0.step = next } }
            show(next)
        } else {
            editor.commit { $0.step = nil }
            Haptics.success()
            show(nil)
        }
    }

    private func back(_ step: WorkContract.Step) {
        if isEditing {
            show(nil)
        } else if let previous = step.previous {
            show(previous)
        } else {
            close()
        }
    }

    private func show(_ next: WorkContract.Step?) {
        isEditing = false
        withAnimation(.easeInOut(duration: 0.2)) { editor.step = next }
    }

    /// «Изменить» в документе. Черновик, который ещё не дошли заполнить, продолжается по шагам.
    private func edit(_ next: WorkContract.Step, _ place: ContractAnchor?) {
        isEditing = editor.contract.step == nil
        anchor = place
        withAnimation(.easeInOut(duration: 0.2)) { editor.step = next }
    }

    private func close() {
        editor.flush()
        dismiss()
    }

    private func remove() {
        if let undo = editor.remove() { UndoCenter.shared.deleted("Договор удалён".tr, undo: undo) }
        dismiss()
    }
}

extension View {
    /// Закреплённый низ экранов договора: вид — как у `maketPinned`, но его можно убрать, не пересобирая экран под ним, —
    /// поле, в которое пишут, не теряет курсор.
    func contractBar<Bar: View>(_ shown: Bool = true, @ViewBuilder _ bar: () -> Bar) -> some View {
        let content = bar()
        return safeAreaInset(edge: .bottom, spacing: 0) {
            if shown {
                VStack(spacing: 8) { content }
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .readableWidth()
                    .background { Theme.background.ignoresSafeArea(edges: .bottom) }
                    .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
    }
}

/// К чему прокрутить шаг.
enum ContractAnchor: Hashable { case owner, address, materials, waste, warranty, fixing, penalty, extra }

extension WorkContract.Step {
    /// Вопрос шага — крупно, вместо названия. Русские ключи.
    var question: String {
        switch self {
        case .master: return "С кем договор?"
        case .works: return "Что делаем?"
        case .money: return "Сколько и когда платить?"
        case .dates: return "Когда начать и закончить?"
        case .terms: return "О чём ещё договоримся?"
        }
    }

    /// Зачем это хозяину — одной фразой.
    var why: String {
        switch self {
        case .master: return "Выберите мастера — работы, цена и сроки подставятся сами."
        case .works: return "Лишнее снимите. Чего нет в списке, мастер сможет посчитать отдельно."
        case .money: return "Платите за сделанное — тогда мастеру есть зачем закончить."
        case .dates: return "Без даты в договоре за опоздание не спросишь."
        case .terms: return "Всё уже заполнено. Проверьте и поправьте, если договорились иначе."
        }
    }
}

/// Короткие слова с числами для экранов договора.
enum ContractWords {
    private static func form(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        String(format: (AppLanguage.isRussian ? AmountWords.plural(n, one, few, many) : (n == 1 ? one : many)).tr, n)
    }

    static func works(_ n: Int) -> String { form(n, "Выбрана %lld работа", "Выбрано %lld работы", "Выбрано %lld работ") }
    static func workdays(_ n: Int) -> String { form(n, "%lld рабочий день", "%lld рабочих дня", "%lld рабочих дней") }
    static func pages(_ n: Int) -> String { form(n, "%lld страница", "%lld страницы", "%lld страниц") }
    static func payments(_ n: Int) -> String { form(n, "%lld платёж", "%lld платежа", "%lld платежей") }
}

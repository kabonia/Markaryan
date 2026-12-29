import Foundation

// MARK: - Договоры открытого объекта
//
// Список, запись, удаление с возвратом, данные для заполнения (смета комнат, смета по документам, график, «Сравнить цены
// мастеров», «Платежи», команда) и связь с разделом «Платежи». Правила — в чистых WorkContract.swift и WorkContractText.swift
// с тестами; экраны (Views/WorkContractViews.swift) зовут эти функции и книгу объекта сами не правят.

extension ContractFormat {
    /// Числа и даты договора на языке приложения. Рубли — на любом языке: цены в приложении в них. Один на запуск: язык
    /// меняется только вместе с перезапуском, а создавать форматы дат для каждой строки списка дорого.
    static let app: ContractFormat = {
        let locale = Locale(identifier: AppLanguage.code)
        let long = DateFormatter(), short = DateFormatter()
        long.locale = locale
        short.locale = locale
        if AppLanguage.isRussian {
            long.dateFormat = "d MMMM yyyy 'года'"
            short.dateFormat = "dd.MM.yyyy"
        } else {
            long.dateStyle = .long
            short.dateStyle = .medium
        }
        // Число и «₽» не разрываются на две строки.
        return ContractFormat(language: AppLanguage.code, money: { CalculationEngine.money($0).replacingOccurrences(of: " ", with: "\u{00A0}") },
                              number: { CalculationEngine.format($0) }, day: { long.string(from: $0) }, short: { short.string(from: $0) }, app: Brand.name)
    }()
}

/// Кого можно выбрать для договора: участник команды, мастер из записной книжки или тот, чьё предложение приняли.
struct ContractPerson: Identifiable, Equatable {
    var id: String
    var name: String
    var phone = ""
    /// Участник команды объекта; nil — ещё не в команде.
    var memberID: UUID?
    var contactID: UUID?
    var trades: Set<String> = []
    /// «плиточник», «выбрали его цену: 61 300 ₽».
    var note = ""
    var taxID = ""
    var kind: WorkContract.Party.Kind = .person
    var offer: ContractOffer?
}

/// Работы объекта, из которых собирают договор: откуда → строки.
typealias ContractPool = [WorkContract.Origin: [ContractOption]]

extension AppStore {
    // MARK: Список и запись

    /// Договоры объекта, свежие первыми.
    var contracts: [WorkContract] { objectWorks.contracts.sorted { $0.createdAt > $1.createdAt } }

    /// Личное и подписанные бумаги договоров этого объекта — только на этом iPhone.
    var contractFiles: ContractFiles { ContractFiles(object: activeProjectID ?? Self.looseWorkID) }

    /// Договоры для «Документов», «Библиотеки» и поиска: «Договор № 1 — Олег Петров, плитка», «подписан 12 дек. · 180 000 ₽».
    var contractDocs: [(id: UUID, title: String, note: String)] {
        contracts.map { ($0.id, $0.documentTitle, $0.documentNote(money: ContractFormat.app.money, day: WorksWaiting.day)) }
    }

    func keepContract(_ contract: WorkContract) { updateWorks { $0.keepContract(contract) } }

    /// Удалить договор. Вернётся вместе с паспортами и подписанной бумагой, если нажать «Отменить» или «Вернуть» в «Удалённом»:
    /// они ждут в корзине до следующего запуска. Платежи, которые из него поставили, остаются: деньги — отдельный раздел.
    func removeContract(_ id: UUID) -> (() -> Void)? {
        guard let index = objectWorks.contracts.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = objectWorks.contracts[index], papers = UndoTrash.put(files: [contractFiles.folder(id)])
        updateWorks { book in book.contracts.removeAll { $0.id == id } }
        return { [weak self] in
            guard let self else { return }
            if let papers { UndoTrash.restore(papers.id) }
            self.updateWorks { book in
                guard book.contract(id) == nil else { return }
                book.contracts.insert(removed, at: min(index, book.contracts.count))
            }
        }
    }

    /// «Внести в договор» из проверки сметы: черновик с этим мастером дополняем, нет его — заводим с его работами и ценой.
    /// Возвращает договор и как отменить.
    func writeForgotten(_ quote: ContractQuote) -> (id: UUID, undo: () -> Void)? {
        guard inObject else { return nil }
        if let before = objectWorks.draft(for: quote.contractor) {
            var next = before
            next.add(quote.forgotten)
            keepContract(next)
            return (next.id, { [weak self] in self?.keepContract(before) })
        }
        var contract = WorkContract.draft(number: objectWorks.nextContractNumber, master: nil, from: contractSources([:], person: nil))
        contract.take(quote)
        contract.add(quote.forgotten, grows: true)
        contract.apply(.thirds)
        keepContract(contract)
        let id = contract.id
        return (id, { [weak self] in _ = self?.removeContract(id) })
    }

    /// Папки договоров, которых в объекте уже нет (удалили на другом телефоне), — убрать. Зовём, когда открыли список.
    func sweepContractFiles() { contractFiles.sweep(keeping: Set(objectWorks.contracts.map(\.id))) }

    /// «Сделать копию»: новый черновик с теми же условиями. Телефон и паспорта — тоже: мастер тот же.
    func copyContract(_ id: UUID) -> UUID? {
        guard let source = objectWorks.contract(id) else { return nil }
        let copy = source.copy(number: objectWorks.nextContractNumber)
        contractFiles.save(contractFiles.papers(id), for: copy.id)
        keepContract(copy)
        return copy.id
    }

    // MARK: Стороны

    /// Телефон мастера: из личного к договору, иначе — из команды объекта.
    func contractPhone(_ contract: WorkContract, papers: ContractPapers) -> String {
        let own = papers.masterPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = own.isEmpty ? projectTeam.first { $0.id == contract.masterID }?.phone ?? "" : own
        return PhoneRU.display(raw)
    }

    /// Кого предложить: выбранные предложения мастеров, команда объекта, потом — мастера из записной книжки.
    func contractPeople() -> [ContractPerson] {
        let book = ContactsBook.shared.contacts
        var offers = contractOffers()
        var out: [ContractPerson] = []
        for member in projectTeam where !["store", "supplier", "management"].contains(member.role) {
            let contact = book.first { $0.id == member.contactID } ?? ContactsBook.shared.find(phone: member.phone)
            var person = ContractPerson(id: member.id.uuidString, name: member.name, phone: member.phone ?? "", memberID: member.id, contactID: member.contactID)
            var trades = (contact?.trades ?? []).map(\.rawValue)
            if trades.isEmpty { trades = [member.note ?? "", member.name].compactMap { Trade.match($0)?.rawValue } }
            person.trades = Set(trades)
            person.taxID = contact?.inn ?? ""
            person.note = trades.first.flatMap(Trade.init(rawValue:))?.title.tr ?? ContactRole(rawValue: member.role)?.title.tr ?? ""
            if let index = offers.firstIndex(where: { Self.samePerson($0, member) }) { person.offer = offers.remove(at: index) }
            out.append(person)
        }
        // Предложение выбрали, а в команде человека ещё нет.
        out += offers.map { ContractPerson(id: "offer-" + $0.name + $0.phone, name: $0.name, phone: $0.phone, offer: $0) }
        let known = Set(projectTeam.compactMap(\.contactID)), phones = Set(out.compactMap { PhoneRU.normalize($0.phone) })
        out += book.filter { contact in contact.role.isCraft && !known.contains(contact.id) && !(contact.phoneKey.map(phones.contains) ?? false) }
            .sorted { ($0.lastContactAt ?? $0.createdAt) > ($1.lastContactAt ?? $1.createdAt) }
            .map { contact in
                ContractPerson(id: "book-" + contact.id.uuidString, name: contact.name, phone: contact.phone ?? "", contactID: contact.id,
                               trades: Set(contact.trades.map(\.rawValue)), note: contact.mainTrade?.title.tr ?? contact.role.title.tr, taxID: contact.inn ?? "")
            }
        // Чьё предложение приняли — первым: договор чаще всего с ним.
        return out.filter { $0.offer != nil } + out.filter { $0.offer == nil }
    }

    private static func samePerson(_ offer: ContractOffer, _ member: ObjectTeamMember) -> Bool {
        if let phone = PhoneRU.normalize(offer.phone) { return member.phone.flatMap(PhoneRU.normalize) == phone }
        return offer.name.caseInsensitiveCompare(member.name) == .orderedSame
    }

    /// Предложения, которые выбрали в «Сравнить цены мастеров» этого объекта.
    func contractOffers() -> [ContractOffer] {
        TenderCenter.shared.tenders.filter { TenderCenter.shared.object(of: $0) == activeProjectID }.compactMap(ContractOffer.init(winnerOf:))
    }

    /// Записать мастера в команду объекта; этот номер или карточка там уже есть — вернуть его.
    func joinTeam(_ person: ContractPerson) -> UUID? {
        let name = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard inObject, !name.isEmpty else { return nil }
        let phone = PhoneRU.normalize(person.phone)
        if let known = projectTeam.first(where: { member in
            (person.contactID != nil && member.contactID == person.contactID) || (phone != nil && member.phone.flatMap(PhoneRU.normalize) == phone)
        }) { return known.id }
        let raw = person.phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let member = ObjectTeamMember(name: name, phone: phone ?? (raw.isEmpty ? nil : raw), contactID: person.contactID)
        projectTeam.append(member)
        return member.id
    }

    // MARK: Кто заказчик

    /// Имя и телефон хозяина: из прошлого договора — вписывать их каждый раз незачем.
    struct ContractOwner: Codable, Equatable {
        var party = WorkContract.Party()
        var phone = ""
    }

    static let contractOwnerKey = "contract.owner"

    var contractOwner: ContractOwner {
        if let last = contracts.first(where: { !$0.owner.name.isEmpty }) { return ContractOwner(party: last.owner, phone: last.ownerPhone) }
        if let data = UserDefaults.standard.data(forKey: Self.contractOwnerKey), let saved = try? JSONDecoder().decode(ContractOwner.self, from: data) { return saved }
        return ContractOwner(party: .init(name: UserDefaults.standard.string(forKey: MaketUserName.key) ?? ""))
    }

    func rememberContractOwner(_ contract: WorkContract) {
        guard !isExample, !contract.owner.name.isEmpty || !contract.ownerPhone.isEmpty,
              let data = try? JSONEncoder().encode(ContractOwner(party: contract.owner, phone: contract.ownerPhone)) else { return }
        UserDefaults.standard.set(data, forKey: Self.contractOwnerKey)
    }

    // MARK: Что делаем

    /// Работы из сметы комнат, сметы по документам и графика. Смета большого дома — сотни строк: считаем один раз, когда открыли экран.
    func contractPool() -> ContractPool {
        let rooms = contractRoomLines()
        return [.rooms: ContractOption.merged(rooms, rooms: floorPlans.count), .documents: contractDocumentWorks(), .schedule: contractScheduleWorks(rooms)]
    }

    /// Все работы сметы комнат. Чего в смете объекта сейчас нет (черновые, электрика, сантехника, вывоз), — тоже, но без галочки.
    private func contractRoomLines() -> [ContractOption] {
        let current = RepairQuote.turnkey(objectPriceSettings)
        var all = current
        all.includeRough = true
        all.includeElectrics = true
        all.includePlumbing = true
        all.includeLogistics = true
        // Комнаты — как в «Смете»: без дизайна у них обычная отделка и сантехника.
        let rooms: [(plan: FloorPlan, proposal: DesignProposal?)] = quoteRooms().map { ($0.plan, $0.design) }
        let names = roomNames
        return StudioEstimate.make(rooms, options: studioEstimateOptions(all)).lines.compactMap { line in
            guard line.labor >= 1 else { return nil }
            let stage = line.workStage, isOpening = line.code == nil && stage == .windowsDoors
            let title = isOpening ? (line.group == "Окна" ? "Установка окон" : "Установка дверей") : line.code.flatMap(WorksPriceBook.rate)?.title ?? line.title
            var option = ContractOption(key: line.id, title: title, place: names[line.roomID] ?? "", quantity: line.quantity, unit: line.unit, stage: stage.title,
                                        labor: line.labor.rounded(), material: line.material.rounded())
            switch stage {
            case .demolition, .rough: option.counted = current.includeRough == true
            case .electrical: option.counted = current.includeElectrics == true
            case .plumbing: option.counted = current.includePlumbing == true
            case .logistics: option.counted = current.includeLogistics == true
            case .windowsDoors, .finish, .furniture, .custom: break
            }
            option.trade = isOpening ? (line.group == "Окна" ? Trade.windows : .doors).rawValue : Trade.classify(title).rawValue
            return option
        }
    }

    /// Самая свежая смета по документам, положенная в объект, — с выбором «что надо, что не надо».
    private func contractDocumentWorks() -> [ContractOption] {
        guard let object = activeProjectID else { return [] }
        let links = ObjectLinks.shared.items(in: object, kind: .docEstimate).sorted { $0.addedAt > $1.addedAt }
        guard let result = links.lazy.compactMap({ DocEstimateCenter.shared.chosenResult($0.itemID) }).first?.forMasters else { return [] }
        return result.sections.flatMap { section in
            section.items.map { item in
                let material = item.materials.reduce(0) { $0 + ($1.sum ?? 0) }, machines = item.machines.reduce(0) { $0 + ($1.sum ?? 0) }
                let labor = item.laborSum ?? max(0, (item.sum ?? 0) - material - machines)
                return ContractOption(key: "doc-" + item.id, title: item.name, quantity: item.quantity > 0 ? item.quantity : nil, unit: item.unit,
                                      stage: section.title, labor: (labor + machines).rounded(), material: material.rounded(), trade: Trade.classify(item.name).rawValue)
            }
        }
    }

    /// Работы графика, которые ещё не сделаны. Цена — из сметы комнат: у этапа — его строк, у «Плитки в санузле» — плитки в этой
    /// комнате. Одну строку сметы двум работам не отдаём.
    private func contractScheduleWorks(_ rooms: [ContractOption]) -> [ContractOption] {
        let items = objectWorks.schedule.filter { $0.kind == .work && $0.status != .done }.sorted { $0.start < $1.start }
        var free = rooms
        return items.map { item in
            let stage = WorkStage(rawValue: item.source)?.title ?? "", trade = Trade.classify(item.title), place = item.place.trimmingCharacters(in: .whitespacesAndNewlines)
            func fits(_ line: ContractOption) -> Bool {
                // Этап разбили на несколько работ — чья какая часть цены, неизвестно.
                if !stage.isEmpty { return line.stage == stage && items.filter { $0.source == item.source }.count == 1 }
                return trade != .general && line.trade == trade.rawValue && (place.isEmpty || line.place.caseInsensitiveCompare(place) == .orderedSame)
            }
            let lines = free.filter(fits)
            let used = Set(lines.map(\.key))
            free.removeAll { used.contains($0.key) }
            return ContractOption(key: "plan-" + item.id.uuidString, title: item.title, place: item.place, stage: stage, labor: lines.reduce(0) { $0 + $1.labor },
                                  material: lines.reduce(0) { $0 + $1.material }, trade: trade.rawValue,
                                  assigneeID: item.assigneeID, start: item.start, end: item.end)
        }
    }

    // MARK: Заполнение

    /// Всё, что объект знает для договора с этим мастером. `contract` — какой договор заполняем: чужие платежи не берём.
    func contractSources(_ pool: ContractPool, person: ContractPerson?, contract: UUID? = nil) -> ContractSources {
        let owner = contractOwner, settings = objectPriceSettings
        var out = ContractSources()
        out.address = passport.address.trimmingCharacters(in: .whitespacesAndNewlines)
        out.city = projectCityOrNil ?? ""
        out.owner = owner.party
        out.ownerPhone = owner.phone
        out.options = pool
        out.offer = person?.offer
        if let offer = person?.offer { out.options[.offer] = offer.works }
        out.crew = settings.crewSize ?? 2
        out.dayRate = WorkSchedule.moscowDayRate * settings.laborFactor(regionName: userRegion?.region, city: userRegion?.city)
        // Платежи других договоров и других мастеров сюда не относятся. Есть назначенные ему — только они, иначе — те, где получателя нет.
        let taken = Set(objectWorks.contracts.filter { $0.id != contract }.flatMap(\.posted))
        let free = zip(paymentStages, contractPayRows).filter { stage, _ in !taken.contains(stage.id) }
        let his = free.filter { stage, _ in pays(stage, person?.memberID, person?.name ?? "") }
        let nobodys = free.filter { stage, _ in stage.payeeID == nil && stage.payee.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if let split = ContractPayments.payments((his.isEmpty ? nobodys : his).map(\.1)) {
            out.payments = split.payments
            out.paymentsTotal = split.price
            out.paymentsAreHis = !his.isEmpty
        }
        return out
    }

    /// Нерабочие дни: выходные (суббота — если в смете не сказано, что работают) и праздники.
    var contractDayOff: (Date) -> Bool {
        let saturdays = objectPriceSettings.workSaturdays ?? false
        return { !ProposalSchedule.isWorkday($0, saturdays: saturdays) }
    }

    // MARK: Связь с «Платежами»

    /// Раздел «Платежи» глазами договора.
    var contractPayRows: [ContractPayRow] {
        let stages = paymentStages
        return zip(stages, PaymentStage.amounts(stages, total: paymentContractSum)).map { stage, amount in
            ContractPayRow(id: stage.id, title: stage.title, condition: stage.condition, amount: amount, due: stage.due, isPaid: paymentPaid(stage) != nil)
        }
    }

    /// «Поставить платежи из договора»: его платежи — в раздел, чужие и оплаченные — на месте. Возвращает, как отменить.
    func postPayments(of id: UUID) -> (() -> Void)? {
        guard var contract = objectWorks.contract(id), !contract.payments.isEmpty else { return nil }
        let before = (paymentStages, paymentContractSum, contract.posted)
        let rows = ContractPayments.rows(current: contractPayRows, contract: contract)
        let split = ContractPayments.percents(rows), own = Set(contract.payments.map(\.id))
        let next = zip(rows, split.shares).map { row, share -> PaymentStage in
            var stage = before.0.first { $0.id == row.id } ?? PaymentStage(id: row.id, title: row.title, percent: share)
            stage.percent = share
            guard own.contains(row.id) else { return stage }
            stage.title = row.title
            stage.condition = row.condition
            stage.due = row.due
            // Имя — как в команде: в договоре оно полное, и по нему платёж не узнали бы ни акт, ни карточка мастера.
            stage.payee = projectTeam.first { $0.id == contract.masterID }?.name ?? contract.master.name
            stage.payeeID = contract.masterID
            return stage
        }
        setPaymentStages(next, contractSum: split.total)
        // Оплаченный платёж, которого в договоре больше нет, всё равно его: второй раз такие не поставим.
        contract.posted = rows.map(\.id).filter { own.contains($0) || before.2.contains($0) }
        keepContract(contract)
        return { [weak self] in
            guard let self, var back = self.objectWorks.contract(id) else { return }
            self.setPaymentStages(before.0, contractSum: before.1)
            back.posted = before.2
            self.keepContract(back)
        }
    }

    // MARK: Срок вышел

    /// Продлили: новый срок — от сегодняшнего дня, удержанное за опоздание снимается. Возвращает, как отменить.
    @discardableResult
    func extendContract(_ id: UUID, by days: Int) -> (() -> Void)? {
        guard var contract = objectWorks.contract(id) else { return nil }
        let before = contract
        contract.extend(by: days)
        return settle(contract, was: before, PaymentLine.returning(before.held ?? 0, to: penaltyLines(before)))
    }

    /// Удержать неустойку: записываем в договор и уменьшаем ближайшие неоплаченные платежи этого мастера. Возвращает, как отменить.
    @discardableResult
    func holdPenalty(_ id: UUID, amount: Double) -> (() -> Void)? {
        guard var contract = objectWorks.contract(id), amount > 0 else { return nil }
        let before = contract
        contract.held = amount
        return settle(contract, was: before, PaymentLine.deducting(amount, from: penaltyLines(before)))
    }

    /// Передумали удерживать: платежи — прежние, а из уже отданного остаётся доплатить. Возвращает, как отменить.
    func forgivePenalty(_ id: UUID) -> (() -> Void)? {
        guard var contract = objectWorks.contract(id), let held = contract.held else { return nil }
        let before = contract
        contract.held = nil
        return settle(contract, was: before, PaymentLine.returning(held, to: penaltyLines(before)))
    }

    /// Записать решение о сроке вместе с платежами, которые оно меняет.
    private func settle(_ contract: WorkContract, was: WorkContract, _ changed: [PaymentStage]) -> () -> Void {
        let old = paymentStages.filter { stage in changed.contains { $0.id == stage.id } }
        for stage in changed { updatePayment(stage.id) { ($0.penalty, $0.hold) = (stage.penalty, stage.hold) } }
        keepContract(contract)
        return { [weak self] in
            self?.keepContract(was)
            for stage in old { self?.updatePayment(stage.id) { ($0.penalty, $0.hold) = (stage.penalty, stage.hold) } }
        }
    }

    /// Платежи, из которых вычитают неустойку: по этому договору, потом — остальные этому мастеру.
    private func penaltyLines(_ contract: WorkContract) -> [PaymentLine] {
        let lines = paymentLines, own = lines.filter { contract.posted.contains($0.id) }
        return own + lines.filter { line in !own.contains { $0.id == line.id } && pays(line.stage, contract.masterID, contract.master.name) }
    }

    /// Откуда вычли удержанное за опоздание — строка на странице договора.
    func penaltyNote(_ contract: WorkContract) -> String {
        let lines = penaltyLines(contract), taken = lines.reduce(0) { $0 + ($1.stage.penalty ?? 0) }
        if taken < 1 { return (lines.contains(where: \.isPaid) ? "Платежи мастеру уже отданы: о возврате договоритесь сами." : "Вычтите из последнего платежа: сам платёж в разделе «Платежи» не заведён.").tr }
        if taken < (contract.held ?? 0) - 1 { return String(format: "Платежи уменьшены на %@, остальное уже отдано: о возврате договоритесь сами.".tr, CalculationEngine.money(taken)) }
        return "Ближайший платёж мастеру уже уменьшен.".tr
    }

    /// «по договору № 1» — подпись этапа в разделе «Платежи»; nil — этап ни к какому договору не относится.
    func contractLabel(ofPayment id: UUID) -> String? {
        objectWorks.contracts.first { $0.posted.contains(id) }.map { String(format: "по договору № %lld".tr, $0.number) }
    }
}

extension ContractOffer {
    /// Предложение, которое выбрали; никого не выбрали — nil. Строки без цены мастер не считал: в договор не берём.
    init?(winnerOf tender: Tender) {
        guard let bid = tender.winnerBid else { return nil }
        let firm = bid.company?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(name: bid.name, company: firm, phone: bid.phone, total: bid.total, days: bid.days, warrantyMonths: bid.warrantyMonths)
        works = tender.lines.enumerated().compactMap { index, line in
            guard let price = tender.price(bid, at: index), price > 0 else { return nil }
            return ContractOption(key: "offer-\(tender.id)-\(index)", title: line.name, quantity: line.quantity, unit: line.unit,
                                  price: (price * line.quantity).rounded(), trade: Trade.classify(line.name).rawValue)
        }
    }
}

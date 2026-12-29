import SwiftUI

// MARK: - «Один запрос всем» и «Почему он дороже»
// Кому отправить и кто ответил — Core/TenderAsk.swift, где мастер дороже других — Core/TenderHonest.swift.

/// Отметили мастеров — и запрос уходит каждому. iPhone сам сообщения не отправляет: открываем готовое, человек нажимает «Отправить».
/// Общим сообщением не шлём: мастера увидели бы номера друг друга.
@MainActor enum TenderSender {
    /// `each` — ушло; `finish` — все отправлены или человек остановился.
    static func send(_ text: String, pictures: [URL] = [], to people: [TenderAsk.Candidate], each: @escaping (TenderAsk.Candidate) -> Void, finish: @escaping () -> Void) {
        guard let next = people.first else { finish(); return }
        ContactActions.send(text: text, photos: pictures, to: next.phone) { isSent in
            guard isSent else { finish(); return }
            each(next)
            Task { @MainActor in
                // Прежнее окно ещё закрывается: следующее поверх него не откроется.
                try? await Task.sleep(for: .milliseconds(500))
                send(text, pictures: pictures, to: Array(people.dropFirst()), each: each, finish: finish)
            }
        }
    }
}

struct TenderSendCard: View {
    let tender: Tender
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    @ObservedObject private var book = ContactsBook.shared
    @State private var chosen: Set<String>?
    @State private var verified: [VerifiedContractor] = []
    @State private var all = false
    @State private var opened = false
    @State private var busy = false

    /// Есть ли кому отправить: мастера с номерами в «Моих мастерах».
    static var hasPeople: Bool { ContactsBook.shared.contacts.contains { $0.role.isCraft && $0.phoneKey != nil } }

    private var need: Set<String> { Set(tender.lines.map { Trade.classify($0.name).rawValue }).subtracting([Trade.general.rawValue]) }

    /// Свои мастера, потом проверенные по замерам; кому уже отправили и кто ответил — не здесь.
    private var people: [TenderAsk.Candidate] {
        let ask = center.ask(tender), done = Set(tender.bids.compactMap { PhoneRU.normalize($0.phone) })
        let own = book.contacts.filter { $0.role.isCraft }.compactMap { contact in
            contact.phoneKey.map { TenderAsk.Candidate(phone: $0, name: contact.name, trades: Set(contact.trades.map(\.rawValue)), rating: contact.rating, lastAt: contact.lastContactAt ?? contact.createdAt) }
        }
        let found = verified.compactMap { master in
            PhoneRU.normalize(master.phone).map { TenderAsk.Candidate(phone: $0, name: master.name, trades: Set(master.trades ?? []), isVerified: true) }
        }
        return TenderAsk.ranked(own + found, trades: need).filter { !ask.isSent($0.phone) && !done.contains($0.phone) }
    }

    var body: some View {
        let list = people, isFirst = center.ask(tender).people.isEmpty && tender.bids.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            if list.isEmpty || !(isFirst || opened) {
                if !list.isEmpty { MaketLink("Отправить ещё мастерам") { withAnimation(.snappy) { opened = true } } }
                share
            } else {
                form(list, isFirst: isFirst)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .task {
            guard let city = store.projectCityOrNil else { return }
            verified = await center.directory(city: city)
        }
    }

    private var share: some View {
        MaketLink("Отправить ссылку в Telegram или WhatsApp") { PriceRequestLink.share(tender) }
    }

    @ViewBuilder private func form(_ list: [TenderAsk.Candidate], isFirst: Bool) -> some View {
        let picked = picks(list), shown = all ? list : Array(list.prefix(6))
        Text(isFirst ? "Кому отправить" : "Кому отправить ещё").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
        VStack(spacing: 0) { ForEach(shown) { row($0, on: picked.contains($0.phone), last: $0.id == shown.last?.id) } }
        if list.count > shown.count { MaketLink(String(format: "Показать всех: %lld".tr, list.count)) { withAnimation(.snappy) { all = true } } }
        let ready = list.filter { picked.contains($0.phone) }
        PrimaryButton(title: busy ? "Готовим сообщение…" : ready.isEmpty ? "Отметьте мастеров" : String(format: "Отправить мастерам: %lld".tr, ready.count), icon: busy ? "hourglass" : "paperplane.fill") { send(ready) }
            .disabled(ready.isEmpty || busy)
        Text("Откроем готовое сообщение каждому, останется нажать «Отправить». Номера друг друга мастера не увидят.").captionStyle()
        share
    }

    private func picks(_ list: [TenderAsk.Candidate]) -> Set<String> { chosen ?? Set(TenderAsk.picked(list, trades: need)) }

    private func row(_ person: TenderAsk.Candidate, on: Bool, last: Bool) -> some View {
        Button { toggle(person) } label: {
            HStack(spacing: 12) {
                MWAvatar(name: person.name, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: person.name).font(.headline).foregroundStyle(Theme.ink)
                    Text(verbatim: about(person)).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                MaketCheckMark(on: on)
            }
            .padding(.vertical, 8).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    private func about(_ person: TenderAsk.Candidate) -> String {
        let trades = person.trades.compactMap(Trade.init(rawValue:)).sorted { $0.rawValue < $1.rawValue }.prefix(2).map { $0.title.tr }.joined(separator: ", ")
        let extra = person.isVerified ? "проверен замерами".tr : person.rating.map { String(format: "ваша оценка %lld".tr, $0) } ?? ""
        return [trades, extra].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func toggle(_ person: TenderAsk.Candidate) {
        var next = picks(people)
        if next.remove(person.phone) == nil {
            guard next.count < TenderAsk.most else {
                Haptics.warning()
                UndoCenter.shared.saved("За раз — до пяти мастеров")
                return
            }
            next.insert(person.phone)
        }
        Haptics.selection()
        chosen = next
    }

    private func send(_ list: [TenderAsk.Candidate]) {
        guard !busy else { return }
        busy = true
        chosen = Set(list.map(\.phone))
        Haptics.tap()
        Task {
            // План и фото не встали на страницу — ещё раз, но недолго: не успеют — пойдут вместе с сообщением.
            let center = center, id = tender.id
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await center.sendWaitingPictures(id) }
                group.addTask { try? await Task.sleep(for: .seconds(8)) }
                _ = await group.next()
                group.cancelAll()
            }
            let now = center.tenders.first { $0.id == tender.id } ?? tender
            TenderSender.send(PriceRequestLink.text(now), pictures: center.waitingPictures(now.id), to: list) { person in
                center.noteSent(now, phone: person.phone, name: person.name)
                chosen?.remove(person.phone)
            } finish: {
                busy = false
                // Остановились на середине — остальные отмечены, можно продолжить.
                opened = !(chosen ?? []).isEmpty
            }
        }
    }
}

/// «Ответили 2 из 5» — и напоминание тем, кто молчит.
struct TenderProgress: View {
    let tender: Tender
    let canRemind: Bool
    @ObservedObject private var center = TenderCenter.shared
    @State private var busy = false

    var body: some View {
        let ask = center.ask(tender), phones = tender.bids.map { PhoneRU.normalize($0.phone) ?? $0.phone }
        let count = ask.answered(phones), silent = ask.people.filter { !phones.contains($0.phone) }
        if !ask.people.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: silent.isEmpty ? "Все ответили".tr : String(format: "Ответили %lld из %lld".tr, count.done, count.of)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                HStack(spacing: 6) {
                    ForEach(0..<count.of, id: \.self) { index in Capsule().fill(index < count.done ? Theme.fill : Theme.hairline).frame(height: 8) }
                }
                .accessibilityHidden(true)
                if !silent.isEmpty {
                    Text(verbatim: String(format: "Ждём: %@".tr, silent.map(\.name).joined(separator: ", "))).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    // В первый час напоминать рано.
                    if canRemind, let last = silent.map(\.sentAt).max(), Date().timeIntervalSince(last) > 3_600 { MaketLink("Напомнить", chevron: false) { remind(silent) }.disabled(busy) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    private func remind(_ people: [TenderAsk.Person]) {
        busy = true
        let words = "Здравствуйте! Напоминаю про цену: по ссылке — список работ, впишите свою цену. Ждём ваш ответ.".tr + "\n" + tender.url
        TenderSender.send(words, to: people.map { TenderAsk.Candidate(phone: $0.phone, name: $0.name) }) { center.noteSent(tender, phone: $0.phone, name: $0.name) } finish: { busy = false }
    }
}

// MARK: - Почему он дороже

/// Где этот мастер дороже и где дешевле других — и готовые слова, чтобы договориться.
struct TenderWhy: View {
    let tender: Tender
    let bid: TenderBid
    @State private var opened = false

    var body: some View {
        let reasons = tender.reasons(bid) { Self.works(Trade.classify($0)).tr }
        if reasons.contains(where: { !$0.isSame }) {
            VStack(alignment: .leading, spacing: 0) {
                Button { Haptics.selection(); withAnimation(.snappy) { opened.toggle() } } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Почему такая цена").font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                            if !opened { Text(verbatim: short(reasons)).font(.subheadline).foregroundStyle(Theme.inkSecondary) }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).rotationEffect(.degrees(opened ? 180 : 0))
                    }
                    .padding(.vertical, 8).frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if opened { list(reasons).transition(.opacity) }
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
    }

    @ViewBuilder private func list(_ reasons: [Tender.Reason]) -> some View {
        let shown = Array(reasons.prefix(7))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: item.title.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Text(verbatim: Self.words(item)).font(.subheadline.weight(.semibold)).foregroundStyle(item.isSame ? Theme.muted : item.gap > 0 ? Theme.danger : Theme.success)
                }
                .padding(.vertical, 9)
                .accessibilityElement(children: .combine)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
            Text(tender.bids.count > 1 ? "По сравнению с другими мастерами в этом запросе." : "По сравнению с вашей сметой: других цен пока нет.").font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
            if let deal = Tender.deal(reasons) {
                WriteMenu(name: bid.name, phone: bid.phone, telegram: nil, text: message(deal)) {
                    MaketButtonFace(title: String(format: "Договориться: %@".tr, Self.lower(deal.title.tr)), icon: "message", kind: .second)
                }
                .padding(.vertical, 8)
            }
        }
    }

    /// «электрика дороже на 22 %, плитка дешевле на 14 %».
    private func short(_ reasons: [Tender.Reason]) -> String {
        reasons.filter { !$0.isSame }.prefix(2).map { Self.lower($0.title.tr) + " " + Self.words($0) }.joined(separator: ", ")
    }

    static func words(_ item: Tender.Reason) -> String {
        if item.isSame { return "как у всех".tr }
        return item.gap > 0 ? String(format: "дороже на %lld %%".tr, item.percent) : String(format: "дешевле на %lld %%".tr, -item.percent)
    }

    /// Чужих цен мастер из письма не узнаёт: только своя и та, о которой просим.
    private func message(_ deal: Tender.Reason) -> String {
        String(format: "Здравствуйте, %1$@! Смотрим ваши цены по «%2$@». %3$@: у вас %4$@. Сделаем за %5$@?".tr, bid.name, tender.title.tr, deal.title.tr, CalculationEngine.money(deal.own), CalculationEngine.money(deal.wish))
    }

    private static func lower(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    /// Дело по специальности: «Электрика», а не «Электрик».
    static func works(_ trade: Trade) -> String {
        switch trade {
        case .general: return "Остальные работы"
        case .demolition: return "Демонтаж"
        case .mason: return "Кладка"
        case .concrete: return "Фундамент и бетон"
        case .plasterer: return "Штукатурка"
        case .drywall: return "Гипсокартон"
        case .tiler: return "Плитка"
        case .painter: return "Покраска и обои"
        case .floorer: return "Полы"
        case .electrician: return "Электрика"
        case .plumber: return "Сантехника"
        case .windows: return "Окна"
        case .doors: return "Двери"
        case .carpenter: return "Работы по дереву"
        case .roofer: return "Кровля"
        case .facade: return "Фасад"
        case .heating: return "Отопление"
        case .furniture: return "Мебель"
        case .cleaning: return "Уборка"
        }
    }
}

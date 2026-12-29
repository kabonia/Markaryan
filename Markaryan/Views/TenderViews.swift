import SwiftUI
import UIKit

// MARK: - «Сравнить цены мастеров»: запрос по смете, присланные и названные цены, выбор мастера
//
// Мастер вписывает цены по ссылке в браузере, хозяин видит их рядом — вместе с названными по телефону. До «Отправить запрос»
// ничего не уходит: сначала — что увидят мастера. Правила — Core/TenderDraft.swift, сеть — Core/Tenders.swift, запись выбора в
// смету и команду — `store.recordWinner`.

/// Вход из любой сметы. `row` — строкой внутри чужой карточки, иначе — своей.
struct TenderStartButton: View {
    let title: String
    var about = ""
    var row = false
    let lines: () -> [TenderLineDraft]
    @State private var request: PriceRequest?

    var body: some View {
        Group {
            if row { button } else { MaketActionGroup { button } }
        }
        .sheet(item: $request) { PriceRequestSheet(request: $0) }
    }

    private var button: some View {
        MaketActionRow(symbol: "person.3.sequence.fill", title: "Сравнить цены мастеров", detail: "ссылка 3–5 мастерам: каждый впишет свою цену", clip: "crew") {
            request = PriceRequest(title: title, about: about, lines: lines())
        }
    }
}

/// С чем открыть «Что увидят мастера».
struct PriceRequest: Identifiable {
    let id = UUID()
    var title = ""
    var about = ""
    /// nil — работы выбирают из смет объекта или вписывают сами.
    var lines: [TenderLineDraft]?
}

/// Ссылка на запрос — в SMS, Telegram, WhatsApp: приложение мастеру не нужно.
@MainActor enum PriceRequestLink {
    static func share(_ tender: Tender) { ContactActions.share([text(tender)] + TenderCenter.shared.waitingPictures(tender.id)) }

    static func text(_ tender: Tender) -> String {
        let hasPictures = (tender.pictures ?? 0) > 0
        let words = hasPictures ? "Здравствуйте! Посчитайте, пожалуйста, работы: по ссылке — план, фото и список с объёмами, впишите свою цену. Это пять минут, приложение не нужно."
            : "Здравствуйте! Посчитайте, пожалуйста, работы: по ссылке — список с объёмами, впишите свою цену. Это пять минут, приложение не нужно."
        return words.tr + "\n" + tender.url
    }
}

// MARK: - «Что увидят мастера» — до отправки

struct PriceRequestSheet: View {
    let request: PriceRequest
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TenderDraft?
    /// Работы объекта, из которых можно собрать запрос.
    @State private var pool: [Source: [TenderLineDraft]] = [:]
    @State private var source = Source.given
    @State private var busy = false
    @State private var error: String?
    /// Запрос создан — вместо формы сразу он сам: осталось отправить ссылку.
    @State private var created: String?
    @State private var work = ""
    @State private var count = ""
    @State private var unit = "м²"
    /// План и фото, которые увидит мастер; план своих комнат подставляем сами.
    @State private var pictures: [PickedPhoto] = []
    /// Планы ещё рисуются: сколько их будет и чего ждёт «Отправить запрос».
    @State private var drawing = 0
    @State private var plansTask: Task<Void, Never>?
    @FocusState private var typing: Bool

    /// Откуда работы.
    private enum Source: Hashable {
        case given, documents, rooms, own

        /// Русский ключ.
        var title: String {
            switch self {
            case .given: return "Из этой сметы"
            case .documents: return "Смета по документам"
            case .rooms: return "Смета комнат"
            case .own: return "Впишу сам"
            }
        }
    }

    private static let units = ["м²", "м", "м³", "шт", "комплект"]

    var body: some View {
        NavigationStack {
            if let created {
                PlaceStep { TenderDetailView(tenderID: created, back: { dismiss() }) }
            } else {
                form
            }
        }
        .tint(Theme.accent)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
        .interactiveDismissDisabled(busy || created == nil && source == .own && !(draft?.lines.isEmpty ?? true))
        .task { load() }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Отметьте, на что нужны цены. Адрес объекта и цены по вашей смете мастера не увидят.").captionStyle()
                if request.lines == nil { sources }
                if source == .own { own }
                if let draft { works(draft) }
                pictureCard
                about
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { bar }
        .pageTitle("Что увидят мастера")
        .windowBar("Отмена", disabled: busy) { dismiss() }
        .holdsScreen(busy || (source == .own && !(draft?.lines.isEmpty ?? true)))
        .helperScreen("Что увидят мастера")
    }

    // MARK: Откуда

    private func load() {
        guard draft == nil else { return }
        defer { addPlans() }
        if let lines = request.lines {
            draft = TenderDraft(title: request.title, about: request.about, city: store.projectCityOrNil, lines: lines)
            return
        }
        // Смета большого дома — сотни строк: считаем один раз, когда открыли окно.
        let all = store.contractPool()
        let documents = (all[.documents] ?? []).map(\.priceLine), rooms = (all[.rooms] ?? []).filter(\.counted).map(\.priceLine)
        if !TenderDraft.sendable(documents).isEmpty { pool[.documents] = documents }
        if !TenderDraft.sendable(rooms).isEmpty { pool[.rooms] = rooms }
        source = pool[.documents] != nil ? .documents : (pool[.rooms] != nil ? .rooms : .own)
        fill(source)
    }

    private func fill(_ source: Source) {
        draft = TenderDraft(title: request.title, about: draft?.about ?? request.about, city: store.projectCityOrNil, lines: pool[source] ?? [])
    }

    @ViewBuilder private var sources: some View {
        let known = [Source.documents, .rooms].filter { pool[$0] != nil }
        if !known.isEmpty {
            MWChips(selection: $source, items: (known + [.own]).map { ($0, $0.title.tr) })
                .onChange(of: source) { was, now in
                    // Вписанное руками не пропадает, если заглянули в смету.
                    if was == .own { pool[.own] = draft?.lines.map(\.line) }
                    fill(now)
                }
        }
    }

    /// Своими словами: что, сколько и в чём.
    private var own: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Работа: положить плитку на пол", text: $work, axis: .vertical).lineLimit(1...3).focused($typing)
                .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 52).fieldSurface(focused: typing)
            HStack(spacing: 10) {
                TextField("Сколько", text: $count).keyboardType(.decimalPad)
                    .padding(.horizontal, 14).frame(minHeight: 52).fieldSurface()
                Picker("Единица", selection: $unit) { ForEach(Self.units, id: \.self) { Text($0.tr).tag($0) } }
                    .pickerStyle(.menu).labelsHidden().tint(Theme.ink)
                    .frame(minWidth: 96, minHeight: 52).fieldSurface()
            }
            MaketButton(title: "Добавить работу", icon: "plus", primary: false, fill: true) { addOwn() }.disabled(ownLine == nil)
        }
        .padding(16).softCard()
    }

    private var ownLine: TenderLineDraft? {
        guard let amount = CalculationEngine.parse(count) else { return nil }
        return TenderDraft.sendable([TenderLineDraft(name: work, unit: unit, quantity: amount)]).first
    }

    private func addOwn() {
        guard let line = ownLine, var next = draft else { return }
        next.lines.append(TenderDraft.Line(id: (next.lines.map(\.id).max() ?? -1) + 1, line: line))
        withAnimation(.snappy) { draft = next }
        (work, count) = ("", "")
        typing = true
        Haptics.success()
    }

    // MARK: Работы

    @ViewBuilder private func works(_ draft: TenderDraft) -> some View {
        if !draft.lines.isEmpty {
            let on = draft.lines.filter(\.on).count
            SectionHeader("Работы", note: String(format: "%lld из %lld".tr, on, draft.lines.count),
                          actionTitle: on == draft.lines.count ? "Снять все" : "Отметить все") { mark(on != draft.lines.count) }
            LazyVStack(spacing: 0) {
                ForEach(draft.lines) { item in
                    row(item)
                    if item.id != draft.lines.last?.id { MWDivider() }
                }
            }
            .padding(.horizontal, 14)
            .softCard()
        }
        if !draft.left.isEmpty {
            let names = draft.left.prefix(3).map(\.name).joined(separator: ", ") + (draft.left.count > 3 ? "…" : "")
            hint("exclamationmark.triangle", String(format: "Не вошли: %@. В одном запросе — до %lld работ: снимите лишние или отправьте второй.".tr, names, TenderDraft.maxLines), Theme.warning)
        }
        if draft.empty > 0 { hint("info.circle", String(format: "Без объёма, мастерам не уйдут: %lld".tr, draft.empty), Theme.muted) }
    }

    private func hint(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        Label { Text(verbatim: text).foregroundStyle(Theme.inkSecondary) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: TenderDraft.Line) -> some View {
        Button { toggle(item.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: item.on ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(item.on ? Theme.ink : Theme.faint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.line.name.tr).font(.body.weight(.semibold)).foregroundStyle(item.on ? Theme.ink : Theme.muted)
                    Text(verbatim: HouseTakeoff.fmt(item.line.quantity, 1) + " " + item.line.unit.trUnit(item.line.quantity)).captionStyle()
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10).frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(item.on ? .isSelected : [])
    }

    private func toggle(_ id: Int) {
        guard let index = draft?.lines.firstIndex(where: { $0.id == id }) else { return }
        Haptics.selection()
        draft?.lines[index].on.toggle()
    }

    private func mark(_ on: Bool) {
        guard var next = draft else { return }
        for index in next.lines.indices { next.lines[index].on = on }
        draft = next
    }

    // MARK: План и фото

    private var pictureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("План и фото").font(.headline).foregroundStyle(Theme.ink)
                Text("С ними мастер назовёт цену точнее.").captionStyle()
            }
            if drawing > 0 {
                HStack(spacing: 10) {
                    ForEach(0..<drawing, id: \.self) { _ in RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panelRaised).frame(width: 104, height: 138) }
                }
                .padding(.vertical, 2).accessibilityHidden(true)
            }
            PageStrip(images: pictures.map(\.image)) { index in withAnimation(.snappy) { _ = pictures.remove(at: index) } }
            if pictures.count < TenderCenter.maxPictures {
                SourcePicker(camera: "Снять", limit: TenderCenter.maxPictures - pictures.count, files: true, more: "Добавить фото") { picked in
                    withAnimation(.snappy) { pictures = Array((pictures + picked).prefix(TenderCenter.maxPictures)) }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    /// Планы комнат, о которых запрос; о комнатах в строках ни слова — смета всего объекта, берём первые три.
    private func addPlans() {
        guard pictures.isEmpty, store.inObject else { return }
        let names = draft?.lines.map(\.line.name).joined(separator: "\n").lowercased() ?? ""
        let named = store.floorPlans.filter { !$0.name.isEmpty && names.contains($0.name.tr.lowercased()) }
        guard source != .own else { return }
        let plans = HouseBuildBox(value: Array((named.isEmpty ? store.floorPlans : named).prefix(3)))
        guard !plans.value.isEmpty else { return }
        drawing = plans.value.count
        plansTask = Task {
            let drawn = await Task.detached(priority: .userInitiated) {
                HouseBuildBox(value: plans.value.map { DrawingsPDF.planPicture(plan: $0, proposal: nil, furniture: false, size: CGSize(width: 900, height: 780)) })
            }.value.value
            // Пока рисовали, человек мог добавить свои фото: планы — впереди них.
            pictures = Array((drawn.map { PickedPhoto(image: $0) } + pictures).prefix(TenderCenter.maxPictures))
            drawing = 0
        }
    }

    // MARK: Город и пояснение

    private func text(_ key: WritableKeyPath<TenderDraft, String>) -> Binding<String> {
        Binding(get: { draft?[keyPath: key] ?? "" }, set: { draft?[keyPath: key] = $0 })
    }

    @ViewBuilder private var about: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "mappin.circle", title: store.projectCityOrNil == nil ? "Выбрать город" : "Город", detail: "только город, без адреса",
                           value: store.projectCityOrNil) { store.showRegionPicker = true }
        }
        .onChange(of: store.projectCityOrNil) { _, city in draft?.city = city }
        VStack(alignment: .leading, spacing: 10) {
            Text("Название и пояснение").font(.headline).foregroundStyle(Theme.ink)
            TextField("Например: ванная под ключ", text: text(\.title)).padding(.horizontal, 14).frame(minHeight: 52).fieldSurface()
            TextField("Что важно знать: этаж, лифт, чьи материалы", text: text(\.about), axis: .vertical).lineLimit(2...6)
                .padding(.horizontal, 14).padding(.vertical, 12).fieldSurface()
        }
        .padding(16).softCard()
    }

    // MARK: Отправить

    @ViewBuilder private var bar: some View {
        let ready = !(draft?.sent.isEmpty ?? true)
        if let error { Text(error.tr).font(.subheadline).foregroundStyle(Theme.danger).multilineTextAlignment(.center) }
        PrimaryButton(title: busy ? "Готовим ссылку…" : "Отправить запрос", icon: "paperplane.fill") { send() }.disabled(!ready || busy)
        if ready { Text(TenderSendCard.hasPeople ? "Бесплатно. Дальше выберите, кому отправить." : "Бесплатно. Получится ссылка — отправьте её 3–5 мастерам.").captionStyle().multilineTextAlignment(.center) } else {
            MaketDisabledReason(source == .own ? "Впишите хотя бы одну работу" : "Отметьте хотя бы одну работу")
        }
    }

    /// Снимки для страницы: сторона до 1600 точек, без места съёмки, до полутора мегабайт.
    private func jpegs() async -> [Data] {
        await plansTask?.value
        let images = HouseBuildBox(value: pictures.map(\.image))
        return await Task.detached(priority: .userInitiated) {
            images.value.compactMap { image in
                autoreleasepool {
                    guard let data = ServerAIClient.jpeg(image, maxSide: 1600, quality: 0.8) else { return nil }
                    return data.count < 1_400_000 ? data : ServerAIClient.jpeg(image, maxSide: 1300, quality: 0.6)
                }
            }
        }.value
    }

    private func send() {
        guard let draft, !busy else { return }
        busy = true
        error = nil
        Task {
            do {
                let made = try await TenderCenter.shared.create(draft, object: store.inObject ? store.activeProjectID : nil)
                await TenderCenter.shared.attach(await jpegs(), to: made.id)
                Haptics.success()
                created = made.id
                // Мастера в книге есть — их отметят на следующем экране; некого отмечать — сразу «Отправить».
                if !TenderSendCard.hasPeople, let tender = TenderCenter.shared.tenders.first(where: { $0.id == made.id }) ?? made.tender { PriceRequestLink.share(tender) }
            } catch {
                self.error = error.localizedDescription
                Haptics.warning()
            }
            busy = false
        }
    }
}

// MARK: - Все запросы и названные цены

struct TendersListView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var request: PriceRequest?
    @State private var picking = false
    /// Кого выбрали: окно цены открывается, когда список закрылся.
    @State private var picked: CraftContact?
    @State private var quoting: CraftContact?

    var body: some View {
        let groups = board
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if center.isOffline { TenderOfflineNote() }
                if center.tenders.isEmpty && groups.isEmpty {
                    MaketEmptyState(clip: "crew", title: "Кто сколько возьмёт за работу?",
                                    text: "Отправьте 3–5 мастерам одну ссылку со списком работ. Каждый впишет свою цену, вы увидите их рядом.")
                }
                requests
                ForEach(groups) { group in table(group) }
                MaketActionGroup {
                    MaketActionRow(symbol: "phone.badge.plus", title: "Записать цену из разговора", detail: "мастер назвал по телефону — сравним с остальными", clip: "voice") { ask() }
                }
                // Каталог — только по городу, который выбрал человек: без выбора вышли бы чужие.
                if let city = store.projectCityOrNil { VerifiedContractorsSection(city: city) }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Сравнить цены мастеров".tr, subtitle: store.projectDisplayName, back: { dismiss() }) { menu }
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Новый запрос цен", icon: "plus") { request = PriceRequest() } }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Сравнить цены мастеров")
        .refreshable { await center.refresh() }
        .task { await center.refresh() }
        .sheet(item: $request) { PriceRequestSheet(request: $0) }
        .sheet(isPresented: $picking, onDismiss: { (quoting, picked) = (picked, nil) }) { MasterPicker(title: "Кто назвал цену?") { picked = $0 } }
        .sheet(item: $quoting) { QuoteSheet(contact: $0, draft: QuoteDraft()) }
    }

    @ViewBuilder private var menu: some View {
        Button { request = PriceRequest() } label: { Label("Новый запрос цен", systemImage: "plus") }
        Button { ask() } label: { Label("Записать цену из разговора", systemImage: "phone.badge.plus") }
        Button { open(.findMaster) } label: { Label("Найти мастера", systemImage: "magnifyingglass") }
    }

    /// Книга пуста — сначала мастер, потом его цена.
    private func ask() { if book.contacts.isEmpty { open(.findMaster) } else { picking = true } }

    // MARK: Запросы

    /// Сначала открытого объекта; новые цены — выше.
    private var tenders: [Tender] {
        func weight(_ tender: Tender) -> Int {
            let own = center.object(of: tender)
            let here = own == nil || own == store.activeProjectID
            let fresh = tender.winner == nil && center.news(tender) > 0
            return (here ? 0 : 2) + (fresh ? 0 : 1)
        }
        return center.tenders.enumerated().sorted { a, b in
            let x = weight(a.element), y = weight(b.element)
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }

    @ViewBuilder private var requests: some View {
        let list = tenders
        if !list.isEmpty {
            SectionHeader("Запросы цен", note: "\(list.count)")
            MWListCard {
                ForEach(list) { tender in
                    PlaceLink(place: .priceRequest(tender.id)) { row(tender) }.buttonStyle(PressScaleStyle(scale: 0.98))
                    if tender.id != list.last?.id { MWDivider() }
                }
            }
        }
    }

    private func row(_ tender: Tender) -> some View {
        let news = tender.winner == nil ? center.news(tender) : 0
        return MWRow(title: tender.title.tr, subtitle: line(tender)) {
            MWCircleIcon(symbol: tender.winner == nil ? "person.3.sequence.fill" : "checkmark.seal.fill", tint: tender.winner == nil ? Theme.accent : Theme.success)
        } trailing: {
            HStack(spacing: 8) {
                if news > 0 { StatusTag(String(format: "Новые: %lld".tr, news), kind: .accent) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
        }
    }

    private func line(_ tender: Tender) -> String {
        var parts: [String] = []
        if let winner = tender.winnerBid {
            parts = [String(format: "выбран %@".tr, winner.name), CalculationEngine.money(winner.total)]
        } else if tender.bids.isEmpty {
            parts = [(tender.stoppedAt == nil ? "ждём цены" : "запрос закрыт").tr]
        } else {
            parts = [String(format: "цен: %lld".tr, tender.bids.count)]
            if let low = tender.bids.map(\.total).min() { parts.append(String(format: "от %@".tr, CalculationEngine.money(low))) }
            if tender.stoppedAt != nil { parts.append("запрос закрыт".tr) }
        }
        if let object = center.object(of: tender), object != store.activeProjectID, let name = store.objectName(object) { parts.append(name) }
        return parts.joined(separator: " · ")
    }

    // MARK: Кто сколько назвал

    /// Названные по телефону — одной таблицей с присланными: дешёвые сверху. Звонков нет — всё уже видно в самих запросах.
    private var board: [PriceGroup] {
        let calls = PriceBoard.calls(book.contacts)
        return calls.isEmpty ? [] : PriceBoard.groups(calls + center.priceRows(for: store.inObject ? store.activeProjectID : nil))
    }

    @ViewBuilder private func table(_ group: PriceGroup) -> some View {
        SectionHeader(group.trade?.title ?? "Другие работы", note: "\(group.rows.count)")
        MWListCard {
            ForEach(group.rows) { row in
                price(row)
                if row.id != group.rows.last?.id { MWDivider() }
            }
        }
    }

    private func price(_ row: MasterPrice) -> some View {
        HStack(spacing: 10) {
            Button { Haptics.tap(); show(row) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                        Text(verbatim: about(row)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(3)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: CalculationEngine.money(row.amount)).font(.headline.monospacedDigit()).foregroundStyle(Theme.ink)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityElement(children: .combine)
            if let phone = row.phone, !phone.isEmpty {
                Button { Haptics.tap(); ContactActions.call(name: row.name, phone: phone, trade: row.trades.first) } label: {
                    Image(systemName: "phone.fill").font(.headline).foregroundStyle(Theme.ink).frame(width: 48, height: 48).quietPlate()
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(Text(String(format: "Позвонить: %@".tr, row.name)))
            }
        }
        .padding(.vertical, 11)
    }

    private func about(_ row: MasterPrice) -> String {
        let how: String
        if case .offer = row.source { how = "по ссылке".tr } else { how = "по телефону".tr }
        let days = row.days.map { String(format: "срок, дней: %lld".tr, $0) }
        return [row.scope.tr, how, days, row.date.map(WorksWaiting.day)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func show(_ row: MasterPrice) {
        switch row.source {
        case .call(let contact, _): open(.contact(contact))
        case .offer(let tender, _): open(.priceRequest(tender))
        }
    }
}

/// «Нет связи. Данные от 14:20» — цены на экране прежние, а не пропали.
struct TenderOfflineNote: View {
    @ObservedObject private var center = TenderCenter.shared
    @State private var busy = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash").font(.headline).foregroundStyle(Theme.warning).accessibilityHidden(true)
            Text(verbatim: words).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if busy { ProgressView() } else {
                MaketLink("Повторить", chevron: false) {
                    busy = true
                    Task { await center.refresh(); busy = false }
                }
            }
        }
        .padding(14).softCard(fill: Theme.warningTint)
        .accessibilityElement(children: .contain)
    }

    private var words: String {
        guard let at = center.refreshedAt else { return "Нет связи: цены мастеров не загрузились.".tr }
        let when = Calendar.current.isDateInToday(at) ? at.formatted(date: .omitted, time: .shortened) : at.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return String(format: "Нет связи. Данные от %@".tr, when)
    }
}

// MARK: - Проверенные мастера

/// Мастера города, которые сами отметили «Показывать меня другим заказчикам» и прошли приёмку. Рейтинг — доля проверок в
/// норме, а не отзывы. Нет связи или никого нет — секция не видна.
struct VerifiedContractorsSection: View {
    let city: String
    var trade: Trade? = nil
    @ObservedObject private var book = ContactsBook.shared
    @State private var list: [VerifiedContractor] = []

    init(city: String, trade: Trade? = nil) {
        self.city = city
        self.trade = trade
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !list.isEmpty {
                SectionHeader("Проверенные мастера", note: city.tr)
                Text("Рейтинг — по замерам на приёмке, а не по отзывам. Мастера сами согласились показать свои телефоны.").captionStyle()
                ForEach(list) { card($0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: city + "|" + (trade?.rawValue ?? "")) {
            list = await TenderCenter.shared.directory(city: city, trade: trade?.rawValue)
        }
    }

    private func card(_ master: VerifiedContractor) -> some View {
        let trades = (master.trades ?? []).compactMap(Trade.init(rawValue:))
        let line = [master.company ?? "", trades.map { $0.title.tr }.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: master.name).font(.cardTitle).foregroundStyle(Theme.ink)
                if !line.isEmpty { Text(verbatim: line).captionStyle() }
                RatingByChecks(rating: master.rating)
            }
            .fixedSize(horizontal: false, vertical: true)
            MaketButtonRow {
                MaketButton(title: "Позвонить", icon: "phone.fill", primary: false) { ContactActions.call(name: master.name, phone: master.phone, trade: trades.first) }
                WriteMenu(name: master.name, phone: master.phone, telegram: nil) { MaketButtonFace(title: "Написать", icon: "message", kind: .second, wide: false) }
            }
            HStack(spacing: 18) {
                if TenderContactSaver.isSaved(master.phone, in: book.contacts) {
                    Label("В моих мастерах", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success)
                } else {
                    MaketLink("В мои мастера", chevron: false) {
                        TenderContactSaver.save(name: master.name, company: master.company, phone: master.phone, trades: trades,
                                                note: "Из каталога проверенных мастеров".tr, ref: master.id)
                        Haptics.success()
                    }
                }
                if let address = master.contractorUrl, let url = URL(string: address) { MaketLink("Его замеры") { ContactActions.open(url) } }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

/// «92 % проверок в норме · объектов: 4»; рейтинга ещё нет — так и пишем.
private struct RatingByChecks: View {
    let rating: TenderRating?

    var body: some View {
        if let rating, let share = rating.share {
            Label(String(format: "%lld %% проверок в норме · объектов: %lld".tr, Int((share * 100).rounded()), rating.objects), systemImage: "ruler.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(share >= 0.9 ? Theme.success : (share >= 0.7 ? Theme.warning : Theme.danger))
        } else {
            Text("Рейтинга по замерам пока нет").captionStyle()
        }
    }
}

/// Мастер из ответов или каталога → «Мои мастера и магазины» (книга только на этом iPhone, без дублей по номеру).
@MainActor private enum TenderContactSaver {
    static func isSaved(_ phone: String, in contacts: [CraftContact]) -> Bool {
        guard let key = PhoneRU.normalize(phone) else { return false }
        return contacts.contains { $0.phoneKey == key }
    }

    static func save(name: String, company: String?, phone: String, trades: [Trade], note: String, ref: String, quote: CraftQuote? = nil) {
        var contact = CraftContact()
        contact.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let firm = company?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        contact.company = firm.isEmpty ? nil : firm
        contact.role = firm.isEmpty ? .master : .brigade
        contact.trades = trades
        contact.phone = PhoneRU.normalize(phone) ?? phone
        contact.note = note
        contact.source = "tender"
        contact.sourceRef = ref
        if let quote { contact.quotes = [quote] }
        ContactsBook.shared.upsert(contact)
    }
}

// MARK: - Один запрос: ответы, выбор, что дальше

struct TenderDetailView: View {
    let tenderID: String
    /// Окном «Что увидят мастера» — закрыть его; nil — страница закрывает себя сама.
    var back: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var view = Side.masters
    @State private var ask: Choice?
    @State private var asking = false
    /// Чью цену выбрали, пока не сказали, в какой объект её записать.
    @State private var placing: TenderBid?
    @State private var placed: TenderBid?
    @State private var busy = false
    @State private var removing = false
    @State private var closing = false
    /// Выбран мастер — остальные цены свёрнуты.
    @State private var others = false
    /// Запроса нет на сервере: два ответа «не найден» подряд.
    @State private var notFound = false
    @State private var note: String?
    @State private var contract: WorkContractView.Start?

    private enum Side: Hashable { case masters, works }

    /// Кого выбирают и что спросить про смету.
    private struct Choice {
        var bid: TenderBid
        var question: BudgetQuestion?
    }

    private var tender: Tender? { center.tenders.first { $0.id == tenderID } }

    var body: some View {
        Group {
            if let tender { page(tender) } else if notFound { gone } else { loading }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Цены мастеров")
        .task { await poll() }
        .onDisappear { if let tender { center.markSeen(tender) } }
    }

    private func leave() { if let back { back() } else { dismiss() } }

    // MARK: Нет запроса

    private var gone: some View {
        MaketEmptyState(symbol: "questionmark.folder", title: "Этого запроса уже нет", text: "Его удалили или создали на другом iPhone.", button: "Назад", page: true) { leave() }
    }

    /// Ещё ни разу не загружали: без сети — причина и «Повторить», а не вечное колёсико.
    private var loading: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if center.error == nil { ProgressView().frame(maxWidth: .infinity).padding(.top, 60) } else {
                    MaketEmptyState(symbol: "wifi.slash", title: "Не загрузилось", text: center.error ?? "", button: "Повторить", icon: "arrow.clockwise") {
                        Task { _ = await center.load(tenderID) }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Цены мастеров".tr, subtitle: "", trailingCaption: "Закрыть", trailingAction: leave, back: leave) { EmptyView() }
        }
        .screenBackground()
    }

    /// Пока ждём цены — один короткий запрос раз в 20 с. «Не найден» дважды подряд — показываем это и больше не спрашиваем.
    private func poll() async {
        var misses = 0
        while !Task.isCancelled {
            switch await center.load(tenderID) {
            case .found: misses = 0
            case .missing:
                misses += 1
                if misses >= 2 { notFound = true; return }
            case .failed: break
            }
            if tender?.winner != nil || tender?.stoppedAt != nil { return }
            try? await Task.sleep(for: .seconds(misses > 0 ? 3 : 20))
        }
    }

    // MARK: Экран

    private func page(_ tender: Tender) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if center.isOffline { TenderOfflineNote() }
                head(tender)
                if let error = center.error, !center.isOffline { Text(error.tr).font(.subheadline).foregroundStyle(Theme.danger) }
                if let note { Text(note.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary) }
                if let winner = tender.winnerBid { chosen(tender, winner) } else { answers(tender) }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Цены мастеров".tr, subtitle: tender.title.tr, back: leave) { menu(tender) }
        }
        .screenBackground()
        .refreshable { _ = await center.load(tenderID) }
        .modifier(PinnedWhen(on: hasBar(tender)) { bar(tender) })
        .navigationDestination(item: $contract) { start in PlaceStep { ContractStep(start: start) } }
        .sheet(item: $placing, onDismiss: { if let bid = placed { placed = nil; choose(bid, tender) } }) { bid in
            NavigationStack {
                ObjectPickerSheet(title: "В какой объект", current: store.activeProjectID) { object in
                    center.place(tender, in: object)
                    placed = bid
                }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(askTitle(tender), isPresented: $asking, titleVisibility: .visible) { askButtons(tender) } message: { Text(askText(tender)) }
        .confirmationDialog("Закрыть запрос?", isPresented: $closing, titleVisibility: .visible) {
            Button("Закрыть запрос") { close(tender) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Новых цен по ссылке не пришлют. Полученные останутся.") }
        .confirmationDialog("Удалить запрос?", isPresented: $removing, titleVisibility: .visible) {
            Button("Удалить запрос", role: .destructive) { remove(tender) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Ссылка перестанет открываться, присланные цены сотрутся.") }
    }

    @ViewBuilder private func menu(_ tender: Tender) -> some View {
        if canSend(tender) { Button { PriceRequestLink.share(tender) } label: { Label("Отправить ссылку", systemImage: "paperplane") } }
        if tender.winner != nil { Button { others = true } label: { Label("Выбрать другого", systemImage: "arrow.left.arrow.right") } }
        if canSend(tender) { Button { closing = true } label: { Label("Закрыть запрос", systemImage: "lock") } }
        Button(role: .destructive) { removing = true } label: { Label("Удалить запрос", systemImage: "trash") }
    }

    private func canSend(_ tender: Tender) -> Bool { tender.winner == nil && tender.stoppedAt == nil && !tender.url.isEmpty }

    // MARK: Жёлтая кнопка

    /// Цен нет — отправить ссылку; мастер выбран, а договора нет — договор. Есть из чего выбирать — кнопка у самой цены.
    private func hasBar(_ tender: Tender) -> Bool {
        if tender.winner != nil { return isHere(tender) && agreement(tender) == nil }
        return tender.bids.isEmpty && canSend(tender) && !TenderSendCard.hasPeople
    }

    @ViewBuilder private func bar(_ tender: Tender) -> some View {
        if tender.winner != nil {
            PrimaryButton(title: "Составить договор", icon: "signature") { contract = .tender(tender.id) }
        } else {
            PrimaryButton(title: "Отправить ссылку мастерам", icon: "paperplane.fill") { PriceRequestLink.share(tender) }
        }
    }

    // MARK: Шапка запроса

    private func head(_ tender: Tender) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: tender.title.tr).maketFont(21, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.onHero)
            Text(verbatim: summary(tender)).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            if let total = center.linesInEstimate(of: tender) {
                Text(String(format: "Ушли первые работы: %lld из %lld. Об остальных договоритесь с выбранным мастером.".tr, tender.lines.count, total))
                    .font(.footnote).foregroundStyle(Theme.onHeroMuted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
    }

    private func summary(_ tender: Tender) -> String {
        var parts = [String(format: "работ: %lld".tr, tender.lines.count), String(format: "цен: %lld".tr, tender.bids.count)]
        if let market = tender.marketTotal { parts.append(String(format: "по вашей смете ≈ %@".tr, CalculationEngine.money(market))) }
        if let count = tender.pictures, count > 0 { parts.append(String(format: "план и фото: %lld".tr, count)) }
        if tender.stoppedAt != nil { parts.append("запрос закрыт".tr) }
        return parts.joined(separator: " · ")
    }

    // MARK: Ответы

    @ViewBuilder private func answers(_ tender: Tender) -> some View {
        let hasPeople = canSend(tender) && TenderSendCard.hasPeople
        TenderProgress(tender: tender, canRemind: canSend(tender))
        if tender.bids.isEmpty, hasPeople { TenderSendCard(tender: tender) } else if tender.bids.isEmpty {
            MaketEmptyState(clip: "crew", symbol: "hourglass", title: tender.stoppedAt == nil ? "Ждём цены" : "Цен не прислали",
                            text: tender.stoppedAt == nil ? "Отправьте ссылку 3–5 мастерам. Они впишут цены в браузере, и ответы появятся здесь сами." : "Запрос закрыт. Можно сделать новый.")
        } else {
            PillSegmented(selection: $view, segments: [PillSegment("Мастера", value: Side.masters), PillSegment("По работам", value: Side.works)], style: .neutral)
            if view == .works { table(tender) } else {
                let list = tender.honestBids, top = list.map(\.total).max() ?? 0
                verdict(tender)
                ForEach(list) { row in card(row.bid, tender, isMain: row.id == list.first?.id, honest: row, top: top) }
            }
            if hasPeople { TenderSendCard(tender: tender) } else if canSend(tender) {
                MaketButton(title: "Отправить ссылку ещё", icon: "paperplane", primary: false, fill: true) { PriceRequestLink.share(tender) }
            }
        }
    }

    /// Вывод одной фразой: дешёвая цена часто дешёвая потому, что в ней не всё.
    @ViewBuilder private func verdict(_ tender: Tender) -> some View {
        switch tender.verdict {
        case .single: EmptyView()
        case .trap(let cheap, let better):
            words("Дешёвый оказался дороже".tr,
                  String(format: "%1$@ не посчитал часть работ. С ними выйдет ≈ %2$@, а у мастера %3$@ — %4$@.".tr, cheap.bid.name, CalculationEngine.money(cheap.total), better.bid.name,
                         CalculationEngine.money(better.total)))
        case .best(let first, let spread):
            words(String(format: "Дешевле всех — %@".tr, first.bid.name), spread > 0 ? String(format: "с самым дорогим разница ≈ %@".tr, CalculationEngine.money(spread)) : "цены одинаковые".tr)
        }
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).maketFont(26, .semibold, relativeTo: .title2).tracking(-0.8).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(verbatim: text.held).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
    }

    /// Полоса цены: жёлтое — что мастер назвал, красная штриховка — работы, которые он забыл.
    private func bar(_ row: Tender.Honest, top: Double) -> some View {
        GeometryReader { box in
            let own: CGFloat = top > 0 ? box.size.width * CGFloat(row.bid.total / top) : 0
            let more: CGFloat = top > 0 ? box.size.width * CGFloat(row.added / top) : 0
            HStack(spacing: 2) {
                Capsule().fill(Theme.fill).frame(width: max(6, own))
                if more > 1 {
                    Canvas { context, size in
                        context.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2))
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.dangerTint))
                        var lines = Path()
                        for x in stride(from: -size.height, to: size.width, by: 6) {
                            lines.move(to: CGPoint(x: x, y: size.height)); lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                        }
                        context.stroke(lines, with: .color(Theme.danger), lineWidth: 2)
                    }
                    .frame(width: max(6, more - 2))
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    /// «не посчитал: затирка, вывоз мусора — ещё ≈ 13 000 ₽».
    private func forgotten(_ row: Tender.Honest) -> String {
        let names = row.gaps.prefix(3).map(\.tr).joined(separator: ", ") + (row.gaps.count > 3 ? " " + String(format: "и ещё %lld".tr, row.gaps.count - 3) : "")
        let list = String(format: "Не посчитал: %@".tr, names)
        return row.added > 0 ? list + " — " + String(format: "ещё ≈ %@".tr, CalculationEngine.money(row.added)) : list
    }

    private func card(_ bid: TenderBid, _ tender: Tender, isMain: Bool = false, honest: Tender.Honest? = nil, top: Double = 0) -> some View {
        let isWinner = tender.winner == bid.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: bid.name).font(.cardTitle).foregroundStyle(Theme.ink)
                    if let firm = bid.company, !firm.isEmpty { Text(verbatim: firm).captionStyle() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    if let honest, honest.added > 0 {
                        Text(verbatim: CalculationEngine.money(bid.total)).font(.subheadline).strikethrough().monospacedDigit().foregroundStyle(Theme.muted)
                            .accessibilityLabel(Text(verbatim: String(format: "назвал %@".tr, CalculationEngine.money(bid.total))))
                    }
                    Text(verbatim: (honest.map { $0.added > 0 } == true ? "≈ " : "") + CalculationEngine.money(honest?.total ?? bid.total)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    if isMain, tender.bids.count > 1 { Text("дешевле всех").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success) }
                }
            }
            if let honest, tender.bids.count > 1 { bar(honest, top: top) }
            if let honest, !honest.isFull { Text(verbatim: forgotten(honest).held).font(.subheadline).foregroundStyle(Theme.danger) }
            tags(bid, tender)
            TenderWhy(tender: tender, bid: bid)
            RatingByChecks(rating: bid.rating)
            if let words = bid.comment, !words.isEmpty { Text(verbatim: "«\(words)»").font(.subheadline).foregroundStyle(Theme.ink) }
            if !isWinner {
                if isMain && tender.winner == nil {
                    PrimaryButton(title: "Выбрать", icon: "checkmark") { choose(bid, tender) }.disabled(busy)
                } else {
                    MaketButton(title: "Выбрать", icon: "checkmark", primary: false, fill: true) { choose(bid, tender) }.disabled(busy)
                }
            }
            contacts(bid, tender)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).softCard()
    }

    private func tags(_ bid: TenderBid, _ tender: Tender) -> some View {
        // Ярлыки разной длины — строкой с переносом: в равных колонках «гарантия, мес.: 24» на крупном шрифте обрезалась.
        ChipFlow(spacing: 6) {
            if let percent = tender.percentToMarket(bid) { market(percent) }
            if bid.missing > 0, tender.winner != nil { StatusTag(String(format: "без цены: %lld".tr, bid.missing), kind: .warning) }
            if bid.missing == 0, tender.bids.count > 1 { StatusTag("всё посчитано", kind: .success) }
            if let days = bid.days { StatusTag(String(format: "срок, дней: %lld".tr, days), kind: .neutral) }
            if let months = bid.warrantyMonths, months > 0 { StatusTag(String(format: "гарантия, мес.: %lld".tr, months), kind: .neutral) }
        }
    }

    /// Дороже сметы на 15 % и больше — красным; подозрительно дёшево — жёлтым: часто это забытые работы.
    private func market(_ percent: Int) -> some View {
        if percent > 15 { return StatusTag(String(format: "дороже сметы на %lld %%".tr, percent), kind: .danger) }
        if percent < -25 { return StatusTag(String(format: "дешевле сметы на %lld %%".tr, -percent), kind: .warning) }
        return StatusTag("около сметы", kind: .success)
    }

    /// Звонок, сообщение и «В мои мастера». В сообщении — только его цена: чужих и своей сметы мастер не видит.
    private func contacts(_ bid: TenderBid, _ tender: Tender) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            MaketButtonRow {
                MaketButton(title: "Позвонить", icon: "phone.fill", primary: false) { ContactActions.call(name: bid.name, phone: bid.phone, trade: tender.trades(of: bid).first) }
                WriteMenu(name: bid.name, phone: bid.phone, telegram: nil, text: message(bid, tender)) { MaketButtonFace(title: "Написать", icon: "message", kind: .second, wide: false) }
            }
            if TenderContactSaver.isSaved(bid.phone, in: book.contacts) {
                Label("В моих мастерах", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success)
            } else {
                MaketLink("В мои мастера", chevron: false) { keep(bid, tender) }
            }
        }
    }

    private func message(_ bid: TenderBid, _ tender: Tender) -> String {
        String(format: "Здравствуйте, %@! Вы прислали цену %@ за «%@». Хочу обсудить работы и сроки.".tr, bid.name, CalculationEngine.money(bid.total), tender.title.tr)
    }

    private func keep(_ bid: TenderBid, _ tender: Tender) {
        let trades = tender.trades(of: bid)
        TenderContactSaver.save(name: bid.name, company: bid.company, phone: bid.phone, trades: trades,
                                note: String(format: "Прислал цену: «%@», %@".tr, tender.title.tr, CalculationEngine.money(bid.total)), ref: bid.contractorId,
                                quote: CraftQuote(amount: bid.total, trade: trades.first, scope: tender.title, days: bid.days))
        Haptics.success()
        UndoCenter.shared.saved("Сохранено в «Мои мастера»")
    }

    // MARK: По работам

    /// Самая низкая цена — зелёная, выше обычной на четверть — красная. Цены читаются по месту строки.
    private func table(_ tender: Tender) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(tender.lines.enumerated()), id: \.offset) { position, line in
                lineRow(tender, line, position)
                if position < tender.lines.count - 1 { MWDivider() }
            }
        }
        .padding(.horizontal, 14).softCard()
    }

    private func lineRow(_ tender: Tender, _ line: TenderLine, _ position: Int) -> some View {
        let amount = HouseTakeoff.fmt(line.quantity, 1) + " " + line.unit.trUnit(line.quantity)
        let market = line.market.map { String(format: "по смете %@ за единицу".tr, CalculationEngine.money($0)) }
        let detail = [amount, market].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: line.name.tr).font(.headline).foregroundStyle(Theme.ink)
            Text(verbatim: detail).captionStyle()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(tender.bids) { bid in cell(tender, bid, position) } }
            }
            .scrollClipDisabled()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
    }

    private func cell(_ tender: Tender, _ bid: TenderBid, _ position: Int) -> some View {
        let price = tender.price(bid, at: position)
        let low = tender.bids.compactMap { tender.price($0, at: position) }.min()
        let high = tender.medianPrice(at: position).map { (price ?? 0) > $0 * 1.25 } ?? false
        let tint: Color = price == nil ? Theme.muted : (price == low ? Theme.success : (high ? Theme.danger : Theme.ink))
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: bid.name).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            Text(verbatim: price.map { CalculationEngine.money($0) } ?? "—").font(.headline.monospacedDigit()).foregroundStyle(tint)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .quietPlate(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Мастер выбран

    /// Запрос этого объекта: договор, приёмка и команда — его.
    private func isHere(_ tender: Tender) -> Bool {
        guard let object = center.object(of: tender) else { return store.inObject }
        return object == store.activeProjectID
    }

    private func member(_ winner: TenderBid) -> ObjectTeamMember? {
        guard let key = PhoneRU.normalize(winner.phone) else { return nil }
        return store.projectTeam.first { $0.phone.flatMap(PhoneRU.normalize) == key }
    }

    private func agreement(_ tender: Tender) -> WorkContract? {
        guard let winner = tender.winnerBid, let member = member(winner) else { return nil }
        return store.objectWorks.contracts(with: member.id).first
    }

    @ViewBuilder private func chosen(_ tender: Tender, _ winner: TenderBid) -> some View {
        SectionHeader("Выбрали", note: CalculationEngine.money(winner.total))
        card(winner, tender)
        if isHere(tender) { after(tender, winner) } else if let object = center.object(of: tender), let name = store.objectName(object) {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(format: "Запрос — по объекту «%@», а открыт другой. Договор и приёмка — в том объекте.".tr, name)).font(.subheadline).foregroundStyle(Theme.ink)
                MaketButton(title: "Открыть этот объект", icon: "building.2", primary: false, fill: true) { store.selectProject(object) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).softCard()
        }
        TenderReviewCard(tender: tender, winner: winner)
        if tender.bids.count > 1 {
            if others {
                SectionHeader("Остальные цены", note: "\(tender.bids.count - 1)")
                ForEach(tender.bids.filter { $0.id != winner.id }.sorted { $0.total < $1.total }) { bid in card(bid, tender) }
            } else {
                MaketLink("Выбрать другого") { withAnimation(.snappy) { others = true } }
            }
        }
    }

    private func after(_ tender: Tender, _ winner: TenderBid) -> some View {
        let member = member(winner), paper = agreement(tender)
        return MaketActionGroup {
            if let paper {
                MaketActionRow(symbol: "signature", title: paper.title, detail: paper.documentNote(money: ContractFormat.app.money, day: WorksWaiting.day),
                               separator: true, clip: "docs") { contract = .contract(paper.id) }
            }
            if let member { PlaceRow(.crewLink(member.id), "link", "Ссылка мастеру", store.crewLine(for: member.id), clip: "send") }
            PlaceRow(.acceptance, "checkmark.shield", "Приёмка", "когда работа сделана: проверить и подписать", clip: "shield", last: true)
        }
    }

    // MARK: Выбрать

    private func choose(_ bid: TenderBid, _ tender: Tender) {
        // Чей это запрос, не знаем (его сделали на другом телефоне): спросить, а не писать в тот объект, что открыт.
        if center.object(of: tender) == nil, store.inObject, store.objects.count > 1 { placing = bid; return }
        ask = Choice(bid: bid, question: store.winnerQuestion(bid, of: tender))
        asking = true
    }

    private func askTitle(_ tender: Tender) -> String {
        tender.winner == nil ? String(format: "Выбрать: %@?".tr, ask?.bid.name ?? "") : "Выбрать другого мастера?".tr
    }

    private func askText(_ tender: Tender) -> String {
        var lines: [String] = []
        if tender.winner == nil {
            lines.append("Мастер появится в команде, его цена — в плане расходов. Новых цен по ссылке больше не пришлют.".tr)
        } else {
            lines.append("Сумма и имя в смете поменяются, в команде будет новый мастер.".tr)
            if center.reviewedBid(of: tender) != nil { lines.append("Итог приёмки уже отправлен. Рейтинг останется у прежнего мастера.".tr) }
        }
        if let question = ask?.question { lines.append(question.title) }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private func askButtons(_ tender: Tender) -> some View {
        if let ask {
            if let question = ask.question {
                Button(question.button(.replace)) { confirm(ask.bid, tender, .replace) }
                Button(question.button(.add)) { confirm(ask.bid, tender, .add) }
            } else {
                Button("Выбрать") { confirm(ask.bid, tender, nil) }
            }
        }
        Button("Отмена", role: .cancel) {}
    }

    private func confirm(_ bid: TenderBid, _ tender: Tender, _ answer: BudgetAnswer?) {
        let old = tender.winnerBid
        busy = true
        note = nil
        Task {
            defer { busy = false }
            guard await center.choose(tender, bid: bid) else { Haptics.warning(); return }
            others = false
            // Сумма и мастер — в объект, для которого собирали цены, даже если сейчас открыт другой.
            guard let record = store.recordWinner(bid, of: tender, replacing: old, answer: answer) else {
                note = "Объекта этого запроса больше нет: в смету ничего не записали."
                return
            }
            Haptics.success()
            UndoCenter.shared.offer(String(format: "Выбран: %@".tr, bid.name)) { Self.undo(record, tender, old, store) }
        }
    }

    /// Сначала сервер, потом объект: иначе смета вернулась бы к прежней, а на странице остался бы новый мастер.
    private static func undo(_ record: AppStore.WinnerRecord, _ tender: Tender, _ old: TenderBid?, _ store: AppStore) {
        Task {
            let center = TenderCenter.shared
            let done: Bool
            if let old { done = await center.choose(tender, bid: old) } else { done = await center.cancelChoice(tender) }
            if done { store.undoWinner(record, of: tender) } else { HelperCenter.shared.failed(TenderError.text(center.error ?? "Нет связи с сервером.")) }
        }
    }

    // MARK: Закрыть и удалить

    private func close(_ tender: Tender) {
        Task { if await center.close(tender) { Haptics.success() } else { Haptics.warning() } }
    }

    private func remove(_ tender: Tender) {
        Task {
            switch await center.remove(tender) {
            case .deleted:
                leave()
                UndoCenter.shared.saved("Запрос удалён")
            case .hidden:
                leave()
                UndoCenter.shared.saved("Скрыт на этом iPhone. По ссылке цену ещё могут прислать.")
            case .failed: Haptics.warning()
            }
        }
    }
}

// MARK: - После работ: итог приёмки — в рейтинг мастера

/// Что уйдёт наружу, видно до отправки: ровно те пункты, по которым сервер сам посчитает «в норме», и те же числа на кнопке.
/// Фото «дефектов не видно», исправленное и старые замеры без чисел не уходят.
private struct TenderReviewCard: View {
    let tender: Tender
    let winner: TenderBid
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = TenderCenter.shared
    @State private var reviewed: TenderRating?
    @State private var sending = false
    /// Согласие показать итог на странице мастера; без него — только рейтинг.
    @State private var consent = false
    /// Показать ещё и фото «было — стало», и цену: отдельное согласие, это снимки вашего дома.
    @State private var showsWork = false
    /// Перерисовка в момент, когда сервер начинает принимать приёмку: кнопка появляется сама.
    @State private var clock = Date()

    var body: some View {
        // Проверки — объекта, для которого собирали цены: приёмка другого сюда не попадёт.
        let sent = AcceptanceMeasure.sendable(store.acceptanceChecks(of: center.object(of: tender)).compactMap(\.item))
        // Дата видна сразу, ещё до замеров, — а не только из ответа сервера.
        let opens = center.reviewOpens(tender)
        let early = opens.map { $0 > max(clock, Date()) } ?? false
        return FoldCard("После работ: оценка мастера", note: "итог приёмки — в его рейтинг") {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(format: "Проверьте работу в «Приёмке»: ровность стен и пола, замечания по фото. Итог уйдёт в рейтинг «%@» — его не накрутить отзывами.".tr, winner.name)).captionStyle()
                if let opens, early { hint("calendar", String(format: "Отправить можно с %@: когда работы сделаны, а не сразу после выбора.".tr, opens.formatted(date: .long, time: .shortened)), Theme.muted) }
                if sent.count >= 3 { ready(sent, early: early) } else {
                    Text(String(format: "Нужно хотя бы 3 проверки в «Приёмке» этого объекта, сейчас: %lld".tr, sent.count)).font(.subheadline).foregroundStyle(Theme.ink)
                }
                if let share = reviewed?.share {
                    hint("checkmark.circle.fill", String(format: "Рейтинг обновлён: %lld %% в норме".tr, Int((share * 100).rounded())), Theme.success)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: opens) {
            guard let opens, opens > Date() else { return }
            try? await Task.sleep(for: .seconds(opens.timeIntervalSinceNow + 1))
            clock = Date()
        }
    }

    private func hint(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        Label { Text(verbatim: text).foregroundStyle(Theme.ink) } icon: { Image(systemName: symbol).foregroundStyle(tint) }.font(.subheadline)
    }

    @ViewBuilder private func ready(_ sent: [AcceptanceItem], early: Bool) -> some View {
        let measures = sent.filter { $0.kind != AcceptanceItem.defectKind }
        let defects = sent.count - measures.count, good = sent.filter { $0.ok == true }.count
        SectionHeader("Что уйдёт", note: "\(sent.count)")
        ForEach(Array(measures.enumerated()), id: \.offset) { _, item in row(item) }
        if defects > 0 { hint("exclamationmark.triangle.fill", String(format: "Замечания по фото: %lld".tr, defects), Theme.danger) }
        Text(Units.imperial
             ? "Уходят только числа: вид проверки, отклонение и допуск. Здесь — в дюймах, на сервер уходят мм. Без фото, адресов, имён и комнат. Исправленные замечания и старые замеры без чисел не отправляются."
             : "Уходят только числа: вид проверки, отклонение и допуск в мм. Без фото, адресов, имён и комнат. Исправленные замечания и старые замеры без чисел не отправляются.").captionStyle()
        if !early {
            Toggle(isOn: $consent) {
                Text(String(format: "Показать итог другим заказчикам на странице «%@»".tr, winner.name)).font(.subheadline).foregroundStyle(Theme.ink)
            }
            .tint(Theme.accent)
            Text(consent ? "Итог увидят другие заказчики на странице мастера." : "Сейчас итог пойдёт только в рейтинг.").captionStyle()
            if consent, let work {
                Toggle(isOn: $showsWork) { Text("И эту работу: фото «было — стало», срок и цену").font(.subheadline).foregroundStyle(Theme.ink) }.tint(Theme.accent)
                Text(verbatim: [work.title, ScheduleWords.days(work.days), CalculationEngine.money(work.price ?? 0)].joined(separator: " · ")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                HStack(spacing: 8) {
                    WorkShot(file: work.before, link: nil).frame(height: 110)
                    WorkShot(file: work.after, link: nil).frame(height: 110)
                }
                Text("Проверьте снимки: на них не должно быть людей, адреса и документов. Имени и адреса мы не показываем.").captionStyle()
            }
            Text(String(format: "В норме: %lld из %lld".tr, good, sent.count)).font(.headline).foregroundStyle(Theme.ink)
            MaketButton(title: sending ? "Отправляем…" : "Отправить итог в рейтинг", icon: "star.fill", primary: false, fill: true) { send(sent, good: good, defects: defects) }
                .disabled(sending)
        }
    }

    /// Вид проверки, отклонение и допуск — в единицах из «м / ft».
    private func row(_ item: AcceptanceItem) -> some View {
        let kind = AcceptanceMeasureKind(rawValue: item.kind)
        let per = kind?.perMeter ?? false, good = item.ok ?? false
        let off = AcceptanceUnits.text(item.deviationMm ?? 0, perMeter: per), limit = AcceptanceUnits.text(item.toleranceMm ?? 0, perMeter: per)
        return Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind?.title.tr ?? item.kind).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(String(format: "Отклонение %@ · допуск %@".tr, off, limit)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
            }
        } icon: {
            Image(systemName: good ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(good ? Theme.success : Theme.danger)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(good ? "В норме".tr : "Больше допуска".tr)
    }

    /// Работа, у которой есть и «было», и «стало»: показывать без пары нечего. Только из объекта этого запроса; называется она работой, а не
    /// запросом: в его названии бывает адрес.
    private var work: ShownWork? {
        guard let object = center.object(of: tender), let pair = store.pastWorks(contactID: nil, name: winner.name, phone: winner.phone, in: object).first(where: { $0.before != nil && $0.after != nil }) else { return nil }
        var shown = pair
        shown.price = winner.total
        return shown
    }

    private func send(_ sent: [AcceptanceItem], good: Int, defects: Int) {
        let payload = sent.map(\.json), publish = consent, shown = showsWork ? work : nil
        sending = true
        Task {
            reviewed = await center.review(tender, checks: sent.count, ok: good, defects: defects, items: payload, publish: publish, work: shown)
            sending = false
            if reviewed == nil { Haptics.warning() } else { Haptics.success() }
        }
    }
}

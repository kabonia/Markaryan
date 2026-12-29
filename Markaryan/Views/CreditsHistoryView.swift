import SwiftUI

// MARK: - «На что ушли»: на что ушли кредиты, что за них получено (сразу открыть), что ещё идёт, где был возврат,
// покупки и «Удалённые» (оплаченное, которое удалили со своих мест). Логика — Core/CreditsHistory.swift,
// архив — Core/PaidArchive.swift, данные — BillingCenter.loadHistory() (GET /v1/billing/history).
// Фильтр «ИИ» и строки «Что делал ИИ» в тех же днях — Core/AIActionLog.swift (только на устройстве).

struct CreditsHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    /// «Что делал ИИ»: журнал действий помощника на этом iPhone.
    @ObservedObject private var aiLog = AIActionLog.shared
    @State private var filter: CreditFilter = .all
    @State private var showArchive = false
    @State private var files: [MyFiles.Item] = []
    @State private var archive: [PaidArchiveItem] = []
    @State private var openFile: MyFiles.Item?
    @State private var openSmeta: String?
    /// Операция помощника поддержки — открыть его чат прямо отсюда (Профиль на iPhone — лист, второй лист сверху не откроется из корня).
    @State private var showSupportChat = false
    @State private var openArchived: PaidArchiveItem?
    @State private var deleting: PaidArchiveItem?
    /// «Списались, а результата нет?» — обращение к оператору с темой «оплатил, но не получил».
    @State private var complain = false
    /// Оплаченный дизайн вернуть можно в любой объект: их несколько — спрашиваем, в какой.
    @State private var returning: PaidArchiveItem?
    @Environment(\.openPlace) private var openPlace
    /// Для снимков экрана: строки без сервера.
    var demo: [CreditOperation]? = nil

    /// `filter` — с какого фильтра открыть: Профиль → «Что делал ИИ» открывает сразу `.ai`.
    init(demo: [CreditOperation]? = nil, filter: CreditFilter = .all) {
        self.demo = demo
        _filter = State(initialValue: filter)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                CreditsSummaryCard(balance: demo == nil ? billing.shownCredits : 240, month: monthTotals,
                                   captions: CreditHistory.monthCaptions(from: billing.historyMonth?.from))
                filterChips
                // Что в выбранном разделе — строкой под фильтрами (у «ИИ» и «Удалённых» пояснение уже стоит ниже).
                if !showArchive, let caption = filterCaption {
                    Text(caption.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                if showArchive { archiveSection } else { historySection }
                complainRow
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground(mesh: false)
        .pageTitle("На что ушли кредиты")
        .sheet(isPresented: $complain) { NavigationStack { SupportComposeView(topic: "paid", feature: lost ?? "Кредиты") } }
        .helperScreen("На что ушли кредиты")
        .task { await start() }
        .refreshable { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: MyFiles.changed)) { _ in reloadLocal() }
        .onReceive(NotificationCenter.default.publisher(for: PaidArchive.changed)) { _ in reloadLocal() }
        .fullScreenCover(item: $openFile) { item in MyFileViewer(item: item) }
        .fullScreenCover(item: $openArchived) { item in PaidArchiveViewer(item: item, giveBack: { giveBack(item) }) }
        .navigationDestination(item: $openSmeta) { id in DocEstimateResultLoader(id: id) }
        .sheet(isPresented: $showSupportChat) { SupportAssistantView() }
        .confirmationDialog("Удалить навсегда?", isPresented: deleteBinding, titleVisibility: .visible) {
            Button("Удалить навсегда", role: .destructive) { deleteArchived() }
        } message: {
            Text("Файл удалится с устройства. Кредиты за него не вернутся.")
        }
        .confirmationDialog("В какой объект вернуть комнату?", isPresented: returnBinding, titleVisibility: .visible) {
            ForEach(store.listedObjects) { object in
                Button(object.displayName) { if let item = returning { giveBack(item, to: object.id) } }
            }
            Button("Отмена", role: .cancel) {}
        }
    }

    // MARK: Данные

    private var monthTotals: (spent: Int, returned: Int) {
        if let month = billing.historyMonth { return (month.spent, month.returned) }
        return CreditHistory.monthTotals(billing.history)
    }

    private var localFiles: [CreditLocalFile] {
        files.map { CreditLocalFile(id: $0.url.path, section: $0.section.rawValue, date: $0.date) }
    }

    private var matches: [String: CreditLocalFile] { CreditHistory.matchAll(billing.history, files: localFiles) }

    private func start() async {
        reloadLocal()
        if let demo {
            billing.showDemoHistory(demo, month: nil)
            return
        }
        await billing.loadHistory()
    }

    private func reload() async {
        reloadLocal()
        guard demo == nil else { return }
        await billing.loadHistory()
    }

    private func reloadLocal() {
        files = MyFiles.items()
        archive = PaidArchive.list()
    }

    // MARK: Фильтры

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CreditFilter.allCases) { item in
                    GlassChip(item.title, selected: !showArchive && filter == item) {
                        withAnimation(.snappy) { showArchive = false; filter = item }
                    }
                }
                GlassChip("Удалённые", icon: "archivebox.fill", selected: showArchive) {
                    withAnimation(.snappy) { showArchive = true }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    /// Пояснение к выбранному фильтру; nil — пояснение уже есть ниже.
    private var filterCaption: String? {
        switch filter {
        case .all: return "Все списания, возвраты и покупки кредитов — по дням."
        case .ai: return nil
        case .running: return "Задачи, которые ещё считаются. Если не получится — кредиты вернутся сами."
        case .refunds: return "Что вернули: задача не удалась или вышла дешевле оценки."
        case .purchases: return "Купленные кредиты, пакеты и подписка."
        }
    }

    // MARK: История

    @ViewBuilder private var historySection: some View {
        if filter == .all || filter == .running { RunningNow() }
        if filter == .ai {
            InfoNote(text: "Что Ника сделала по вашей просьбе. Журнал хранится только на этом iPhone 90 дней; «Стереть всё» в «Голосе Ники» стирает и его.")
            operationsList
        } else {
            serverHistory
        }
    }

    @ViewBuilder private var serverHistory: some View {
        switch billing.historyLoad {
        case .idle, .loading where billing.history.isEmpty:
            CreditsSkeleton()
        case .failed(let message) where billing.history.isEmpty:
            errorState(message)
        default:
            if case .failed = billing.historyLoad {
                retryRow("Не обновилось, показано прежнее") { await billing.loadHistory() }
            }
            operationsList
        }
    }

    /// Сервер не ответил, а показанное остаётся.
    private func retryRow(_ text: String, again: @escaping () async -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.headline).foregroundStyle(Theme.warning).accessibilityHidden(true)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            MaketLink("Повторить", chevron: false) { Task { await again() } }
        }
        .padding(14).softCard(fill: Theme.warningTint)
        .accessibilityElement(children: .contain)
    }

    /// Дальше по истории: колесо на экране — страницы идут одна за другой, пока не кончатся.
    @ViewBuilder private var nextPage: some View {
        if billing.historyMoreFailed {
            retryRow("Не загрузилось") { await billing.loadMoreHistory() }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
                .task(id: billing.historyNext) { await billing.loadMoreHistory() }
        }
    }

    @ViewBuilder private var operationsList: some View {
        let shown = billing.history.filter { filter.matches($0) }
        let actions = filter.showsAIActions ? aiLog.entries : []
        let hasMore = billing.historyNext != nil && filter != .ai
        let found = matches
        if shown.isEmpty && actions.isEmpty {
            // Подходящие операции могут быть дальше: догружаем, а не говорим «пусто».
            if hasMore { nextPage } else { emptyState }
        } else {
            // Сервер отдал не всё — действия ИИ старше последней загруженной операции подождут её дня.
            let loadedUntil = billing.historyNext != nil ? billing.history.last?.date : nil
            let days = CreditHistory.timeline(billing.history, actions: actions, filter: filter, loadedUntil: loadedUntil)
            ForEach(days, id: \.day) { group in
                SectionHeader(Self.dayTitle(group.day)).padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 70) }
                        switch row {
                        case .operation(let op):
                            CreditOperationRow(op: op, result: result(for: op, found)) { open(op) }
                        case .action(let entry):
                            AIActionRow(entry: entry, canUndo: aiLog.canUndo(entry)) { undo(entry) }
                        }
                    }
                }
                .softCard()
            }
            if hasMore { nextPage }
        }
    }

    private func undo(_ entry: AIActionEntry) -> Bool {
        let done = aiLog.undo(entry.id)
        if done { Haptics.success() } else { Haptics.warning() }
        return done
    }

    @ViewBuilder private var emptyState: some View {
        if filter == .ai {
            MaketEmptyState(clip: "nika", title: "ИИ пока ничего не делал",
                            text: "Когда вы попросите Нику поставить бюджет, записать трату или добавить задачу, это появится здесь — с кнопкой «Отменить».")
        } else {
            MaketEmptyState(symbol: "clock.arrow.circlepath", title: filter == .all ? "Пока нет операций" : "Здесь пусто",
                            text: filter == .all ? "Когда вы сделаете рендер, смету или прогулку, здесь будет видно, сколько это стоило и что получилось."
                                : "В этом разделе пока ничего нет.")
        }
    }

    private func errorState(_ message: String) -> some View {
        MaketEmptyState(symbol: "wifi.exclamationmark", title: "Не удалось загрузить историю", text: message,
                        button: "Повторить", icon: "arrow.clockwise") { Task { await billing.loadHistory() } }
    }

    // MARK: «Открыть»

    /// Есть ли что открыть: результат на месте (файл, смета, комната, архив), нечего (покупка, сбой) или результат удалён.
    private func result(for op: CreditOperation, _ found: [String: CreditLocalFile]) -> CreditOperationRow.Result {
        guard op.isSpend, op.state != .failed, op.state != .running else { return .none }
        if savedFile(op) != nil { return .open }
        if archived(op) != nil { return .open }
        switch CreditHistory.target(op) {
        case .file: return found[op.id] != nil ? .open : .missing
        case .smeta(let id): return DocEstimateCenter.shared.hasResult(id) ? .open : .missing
        case .room:
            // Комната записана при запуске, но её больше нет.
            guard let id = op.place?.planID else { return .open }
            return store.planInAnyObject(id) == nil ? .missing : .open
        case .helper, .receipts, .estimates, .quotes, .remarks, .parcel: return .open
        case .none: return .none
        }
    }

    /// О чём писать оператору: последняя работа, за которую списали, а получить нечего.
    private var lost: String? {
        let found = matches
        return billing.history.first { op in
            op.isSpend && (op.net > 0 || op.paidByPack)
                && (op.state == .failed || op.state == .partlyRefunded || result(for: op, found) == .missing)
        }.map { $0.work?.title ?? CreditHistory.title($0) }
    }

    /// Сохранённый разбор (проверка сметы, счёт, размеры, цены): строка истории знает его номер.
    private func savedFile(_ op: CreditOperation) -> String? {
        guard let ref = op.ref, let own = SavedResults.owner(ofRequest: ref), SavedResults.exists(own.kind, own.id) else { return nil }
        return FileEntry.id(.savedResult, own.kind.key(own.id))
    }

    private func archived(_ op: CreditOperation) -> PaidArchiveItem? {
        PaidArchive.find(kind: PaidArchive.kind(for: op), ref: op.ref, near: op.date, window: 3600, in: archive)
    }

    private func open(_ op: CreditOperation) {
        Haptics.tap()
        if let key = savedFile(op) { ResultOpener.open(ResultAddress(.saved, id: key)); return }
        switch CreditHistory.target(op) {
        case .file:
            if let match = matches[op.id], let item = files.first(where: { $0.url.path == match.id }) { openFile = item; return }
        case .smeta(let id):
            if DocEstimateCenter.shared.result(id) != nil { openSmeta = id; return }
        case .room:
            guard let id = op.place?.planID else { AppNavigator.shared.go(.allRooms); return }
            if store.planInAnyObject(id) != nil { ResultOpener.open(ResultAddress(.design, id: id.uuidString)); return }
        case .helper: showSupportChat = true; return
        case .receipts: AppNavigator.shared.go(.receipts); return
        case .estimates: AppNavigator.shared.go(.estimate); return
        case .quotes: AppNavigator.shared.go(.quoteCheck); return
        case .remarks: AppNavigator.shared.go(.remarks); return
        case .parcel: AppNavigator.shared.go(.parcel); return
        case .none: break
        }
        if let item = archived(op) { openArchived = item }
    }

    /// Внизу списка: кредиты ушли, а получить нечего.
    private var complainRow: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "questionmark.circle", title: "Списались, а результата нет?",
                           detail: "Напишите — проверим и вернём кредиты") { complain = true }
        }
    }

    // MARK: «Удалённые»

    @ViewBuilder private var archiveSection: some View {
        InfoNote(text: "Оплаченное, которое вы удалили из объектов, хранится здесь. Удалить навсегда можно только отсюда.")
        if archive.isEmpty {
            MaketEmptyState(clip: "archive", title: "Удалённого нет",
                            text: "Когда вы удалите оплаченный рендер, прогулку или смету, они останутся здесь.")
        } else {
            VStack(spacing: 0) {
                ForEach(Array(archive.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 70) }
                    PaidArchiveRow(item: item, onOpen: { openArchived = item }, onReturn: DesignArchive.isDesign(item) ? { giveBack(item) } : nil,
                                   onDelete: { deleting = item })
                }
            }
            .softCard()
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var returnBinding: Binding<Bool> {
        Binding(get: { returning != nil }, set: { if !$0 { returning = nil } })
    }

    /// Комната ещё есть в каком‑то объекте — вариант вернётся в неё; нет — спросить объект, если их несколько.
    private func giveBack(_ item: PaidArchiveItem) {
        let home = DesignArchive.room(item).flatMap { room in
            store.projectWorkspaces.first { !store.isRemoved($0.id) && $0.floorPlans.contains { $0.id == room.id } }
        }
        if let home { giveBack(item, to: home.id); return }
        if store.listedObjects.count > 1 { returning = item } else { giveBack(item, to: store.activeProjectID) }
    }

    private func giveBack(_ item: PaidArchiveItem, to object: UUID?) {
        returning = nil
        guard let room = store.returnDesign(item, to: object) else { Haptics.warning(); return }
        Haptics.success()
        reloadLocal()
        ResultOpener.open(ResultAddress(.design, id: room.uuidString))
    }

    private func deleteArchived() {
        guard let item = deleting else { return }
        PaidArchive.delete(item.id)
        deleting = nil
        Haptics.success()
        reloadLocal()
    }

    // MARK: Подписи

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Сегодня".tr }
        if calendar.isDateInYesterday(day) { return "Вчера".tr }
        let sameYear = calendar.isDate(day, equalTo: Date(), toGranularity: .year)
        return sameYear ? day.formatted(.dateTime.day().month(.wide)) : day.formatted(.dateTime.day().month(.wide).year())
    }
}

// MARK: - Итоги сверху

struct CreditsSummaryCard: View {
    let balance: Int?
    let month: (spent: Int, returned: Int)
    /// «потрачено в декабре», «вернули в декабре» — русские ключи.
    let captions: (spent: String, returned: String)
    @ScaledMetric(relativeTo: .footnote) private var narrow: CGFloat = 88

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) { cells.fixedSize(horizontal: true, vertical: false); Spacer(minLength: 0) }
            // Три числа рядом: подписи — в две строки. Крупный шрифт — столбиком.
            HStack(alignment: .top, spacing: 10) { cells.frame(minWidth: 0, idealWidth: narrow, maxWidth: .infinity, alignment: .leading) }
            VStack(alignment: .leading, spacing: 12) { cells }
        }
        .maketHero(padding: 18)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var cells: some View {
        HStack(alignment: .top, spacing: 8) {
            CreditGem(size: 30)
            cell(balance.map { "\($0)" } ?? "…", "на балансе")
        }
        cell("\(month.spent)", captions.spent)
        cell(month.returned > 0 ? "+\(month.returned)" : "0", captions.returned)
    }

    private func cell(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value).maketFont(27, .semibold, relativeTo: .title, digits: true).foregroundStyle(Theme.onHero).lineLimit(1).minimumScaleFactor(0.6)
            Text(caption.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.onHeroMuted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Строка операции

struct CreditOperationRow: View {
    enum Result { case open, missing, none }
    let op: CreditOperation
    var result: Result = .none
    var onOpen: () -> Void = {}

    var body: some View {
        if result == .open {
            Button(action: onOpen) { row }.buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityHint(Text("Открыть"))
        } else {
            row
        }
    }

    /// Вся строка нажимается: «Открыть» — подпись, а не отдельная мелкая кнопка.
    private var row: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(CreditHistory.symbol(op), size: 44, clip: op.work?.clip)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(CreditHistory.title(op).tr).font(.headline).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    amountText
                }
                if let room = op.place?.title, !room.isEmpty {
                    Text(verbatim: room).font(.subheadline).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.leading)
                }
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                footer
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 8) {
            statusTag
            Spacer(minLength: 4)
            if result == .open {
                HStack(spacing: 4) {
                    Text("Открыть")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
        }
        if result == .missing {
            Label("Результат удалён с этого iPhone", systemImage: "trash").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private var subtitle: String {
        var parts = [CreditHistory.date(op.at).map { $0.formatted(date: .omitted, time: .shortened) } ?? ""]
        if let count = op.count, count > 1 { parts.append(String(format: "%lld вопросов".tr, count)) }
        if let resolution = op.units?.resolution { parts.append(resolution) }
        if let pages = op.units?.pages { parts.append(String(format: "%lld листов".tr, pages)) }
        if let frames = op.units?.frames { parts.append(String(format: "%lld кадров".tr, frames)) }
        if let images = op.units?.images { parts.append(String(format: "%lld фото".tr, images)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var amountText: some View {
        let (text, color) = amount
        return Group {
            if let gem = CreditAmount(text, size: 17, look: .plain, ink: color) { gem } else {
                Text(text).font(.headline).monospacedDigit().foregroundStyle(color).lineLimit(1).fixedSize()
            }
        }
    }

    private var amount: (String, Color) {
        switch CreditHistory.amount(op) {
        case .spent(let n): return ("−" + CreditsText.count(n), Theme.ink)
        case .added(let n): return n >= 0 ? ("+" + CreditsText.count(n), Theme.success) : ("−" + CreditsText.count(-n), Theme.danger)
        case .pack(let extra): return (extra > 0 ? String(format: "из пакета + %@".tr, CreditsText.count(extra)) : "из пакета".tr, Theme.sky)
        case .free: return ("бесплатно".tr, Theme.accent)
        }
    }

    @ViewBuilder private var statusTag: some View {
        switch CreditHistory.badge(op) {
        case .done:
            StatusTag("Готово", kind: .success, icon: "checkmark")
        case .running:
            StatusTag("Идёт…", kind: .info)
        case .failed(let back):
            StatusTag(failedText(back), kind: .warning, icon: "arrow.uturn.backward")
        case .partly(let back):
            StatusTag(String(format: "Частичный возврат %lld".tr, back), kind: .warning, icon: "arrow.uturn.backward")
        case .cheaper(let back):
            StatusTag(String(format: "Готово · вернули %lld".tr, back), kind: .success, icon: "checkmark")
        case .purchaseRefunded:
            StatusTag("Деньги возвращены", kind: .neutral)
        }
    }

    private func failedText(_ back: Int) -> String {
        if back > 0 { return String(format: "Не завершено — вернули %lld".tr, back) }
        if op.paidByPack { return "Не завершено — вернули в пакет".tr }
        return "Не завершено".tr
    }
}

// MARK: - Строка «Что делал ИИ»

/// Действие помощника из журнала на устройстве: что сделано, что сказали, получилось ли — и «Отменить», пока можно.
struct AIActionRow: View {
    let entry: AIActionEntry
    var canUndo = false
    /// false — возвращать нечего: запись с тех пор поправили руками.
    var onUndo: () -> Bool = { false }
    @State private var gone = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(entry.source.symbol, palette: entry.ok ? .violet : .amber, size: 44)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // Заголовок уже переведён тем, кто записал действие.
                    Text(verbatim: entry.title).font(.headline)
                        .foregroundStyle(entry.undone ? Theme.muted : Theme.ink)
                        .strikethrough(entry.undone, color: Theme.muted)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if let credits = entry.credits { CreditAmount(short: "−\(credits)", words: "−" + CreditsText.count(credits), size: 16, look: .plain, ink: Theme.ink) }
                }
                if let said = entry.said {
                    Text(verbatim: "«\(said)»").font(.subheadline).italic().foregroundStyle(Theme.muted).lineLimit(3)
                }
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted)
                footer
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        [entry.at.formatted(date: .omitted, time: .shortened), entry.source.title.tr].joined(separator: " · ")
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 8) {
            if entry.undone {
                StatusTag("Отменено", kind: .neutral, icon: "arrow.uturn.backward")
            } else if entry.ok {
                StatusTag("Сделано", kind: .assistant, icon: "checkmark")
            } else {
                StatusTag("Не получилось", kind: .warning, icon: "exclamationmark")
            }
            Spacer(minLength: 4)
            if canUndo, !gone {
                Button { gone = !onUndo() } label: {
                    Label("Отменить", systemImage: "arrow.uturn.backward").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).frame(minHeight: 44).quietPlate()
                }
                .buttonStyle(.pressScale)
                .accessibilityHint(Text("Вернуть как было"))
            }
        }
        if gone { Text("Это уже поменяли — возвращать нечего").font(.subheadline).foregroundStyle(Theme.muted) }
        if !entry.ok, let detail = entry.detail {
            Text(verbatim: detail).font(.subheadline).foregroundStyle(Theme.muted)
        }
    }
}

// MARK: - Идёт сейчас (TaskCenter)

/// Задачи этого iPhone: ход и «Открыть». Отдельно от списка — он не собирается заново на каждый шаг задачи.
private struct RunningNow: View {
    @ObservedObject private var tasks = TaskCenter.shared

    var body: some View {
        let running = tasks.running
        if !running.isEmpty {
            SectionHeader("Идёт сейчас")
            VStack(spacing: 10) {
                ForEach(running) { item in
                    RunningTaskRow(item: item) {
                        // «Кредиты» — окно: сначала закрыть его, потом открыть экран задачи.
                        Task { if await AppNavigator.shared.closeWindows() { tasks.open(item.id) } }
                    }
                }
            }
        }
    }
}

private struct RunningTaskRow: View {
    let item: TaskCenter.Item
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(item.symbol, palette: .teal, size: 44)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    LiveDot()
                    Text(item.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                }
                Text(item.stage).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                ProgressView(value: item.progress)
            }
            Button(action: onOpen) {
                Text("Открыть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).frame(minHeight: 44).quietPlate()
            }
            .buttonStyle(.pressScale)
        }
        .padding(14)
        .softCard()
    }
}

// MARK: - Загрузка

private struct CreditsSkeleton: View {
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { _ in
                HStack(spacing: 12) {
                    SkeletonBlock(height: 44, width: 44, radius: 14)
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBlock(height: 14, width: 170)
                        SkeletonBlock(height: 11, width: 110)
                    }
                    Spacer()
                    SkeletonBlock(height: 14, width: 54)
                }
                .padding(14)
            }
        }
        .softCard()
        .accessibilityLabel(Text("Загрузка"))
    }
}

// MARK: - Архив: строка и просмотр

private struct PaidArchiveRow: View {
    let item: PaidArchiveItem
    let onOpen: () -> Void
    /// Дизайн можно вернуть в объект; у остального — nil.
    var onReturn: (() -> Void)? = nil
    let onDelete: () -> Void
    @State private var thumb: UIImage?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    preview
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.shownTitle).font(.headline).foregroundStyle(Theme.ink)
                        Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            Menu {
                Button(action: onOpen) { Label("Открыть", systemImage: "eye") }
                if let onReturn { Button(action: onReturn) { Label("Вернуть комнату", systemImage: "arrow.uturn.backward") } }
                ShareLink(items: PaidArchive.files(item)) { Label("Отправить", systemImage: "square.and.arrow.up") }
                Button(role: .destructive, action: onDelete) { Label("Удалить навсегда", systemImage: "trash") }
            } label: {
                // Подписанная кнопка вместо безымянного «…»: здесь же «Удалить навсегда».
                Text("Ещё").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).frame(minHeight: 44).quietPlate()
            }
            .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + item.shownTitle))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .task(id: item.id) { thumb = await Self.thumbnail(item) }
    }

    @ViewBuilder private var preview: some View {
        if let thumb {
            Image(uiImage: thumb).resizable().scaledToFill()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            GradientIconTile("archivebox.fill", palette: .slate, size: 44)
        }
    }

    private var subtitle: String {
        var parts = [item.createdAt.formatted(date: .abbreviated, time: .shortened)]
        if let project = item.projectName, !project.isEmpty { parts.append(project) }
        if item.files.count > 1 { parts.append(String(format: "%lld файлов".tr, item.files.count)) }
        return parts.joined(separator: " · ")
    }

    static func thumbnail(_ item: PaidArchiveItem) async -> UIImage? {
        guard let url = PaidArchive.files(item).first(where: { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }) else { return nil }
        return await UIImage(contentsOfFile: url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 120, height: 120))
    }
}

// MARK: - Пример для снимков экрана (маршрут «credits-history»)

extension CreditOperation {
    static func demo(now: Date = Date()) -> [CreditOperation] {
        let iso = ISO8601DateFormatter()
        func at(_ minutesAgo: Double) -> String { iso.string(from: now.addingTimeInterval(-minutesAgo * 60)) }
        func spend(_ id: String, _ ago: Double, _ kind: String, _ credits: Int, refunded: Int = 0, status: String = "done",
                   ref: String? = nil, subject: String? = nil, title: String = "") -> CreditOperation {
            CreditOperation(id: id, at: at(ago), type: "spend", kind: kind, title: title, credits: credits, refunded: refunded,
                            net: credits - refunded, status: status, ref: ref, subject: subject)
        }
        var helper = spend("helper", 300, "helper", 0)
        helper.free = true; helper.count = 12
        var pack = spend("pack", 26 * 60, "smeta", 0, ref: "demo-smeta", title: "Квартира на Ленина")
        pack.pack = ["smeta": 1, "smetaPage": 2]
        var pano = spend("pano", 3, "imageEdit", 9, status: "running", ref: "live360:demo:1:pano", subject: "live360")
        pano.units = CreditOperation.Units(resolution: "4K")
        let purchase = CreditOperation(id: "grant", at: at(3 * 24 * 60), type: "topup", kind: "purchase", title: "100 кредитов",
                                       credits: 100, refunded: 0, net: 100, status: "done", product: "credits_100")
        return [
            pano,
            spend("walk", 45, "imageEdit", 4, ref: "walk:demo:3", subject: "walk"),
            spend("render", 80, "imageEdit", 4, refunded: 4, status: "failed"),
            helper,
            spend("design", 25 * 60, "json", 7, refunded: 2),
            pack,
            spend("smeta2", 27 * 60, "smeta", 26, refunded: 11, status: "partly_refunded", title: "Дом в соснах"),
            purchase,
        ]
    }
}

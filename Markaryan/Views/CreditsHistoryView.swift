import SwiftUI
import AVKit

// MARK: - «История кредитов»: на что ушли кредиты, что за них получено (сразу открыть), что ещё идёт, где был возврат,
// покупки и архив «Оплаченные» (удалённые со своих мест оплаченные результаты). Логика — Core/CreditsHistory.swift,
// архив — Core/PaidArchive.swift, данные — BillingCenter.loadHistory() (GET /v1/billing/history).
// Фильтр «ИИ» и строки «Что делал ИИ» в тех же днях — Core/AIActionLog.swift (только на устройстве).

struct CreditsHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var tasks = TaskCenter.shared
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
                CreditsSummaryCard(balance: demo == nil ? billing.me?.credits : 240, month: monthTotals)
                    .appearStagger(index: 0)
                filterChips
                // Что в выбранном разделе — строкой под фильтрами (у «ИИ» и «Оплаченных» пояснение уже стоит ниже).
                if !showArchive, let caption = filterCaption {
                    Text(caption.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                if showArchive { archiveSection } else { historySection }
                Button { Haptics.tap(); complain = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "questionmark.circle").font(.title3).foregroundStyle(Theme.muted)
                        Text("Списались, а результата нет?").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 6)
                        Text("Написать").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .padding(14)
                    .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(20)
            .readableWidth(720)
        }
        .screenBackground(mesh: false)
        .navigationTitle("На что ушли кредиты")
        .sheet(isPresented: $complain) { NavigationStack { SupportComposeView(topic: "paid", feature: "Оплата и баланс") } }
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("История кредитов")
        .task { await start() }
        .refreshable { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: MyFiles.changed)) { _ in reloadLocal() }
        .onReceive(NotificationCenter.default.publisher(for: PaidArchive.changed)) { _ in reloadLocal() }
        .fullScreenCover(item: $openFile) { item in MyFileViewer(item: item) }
        .fullScreenCover(item: $openArchived) { item in PaidArchiveViewer(item: item) }
        .navigationDestination(item: $openSmeta) { id in DocEstimateResultLoader(id: id) }
        .sheet(isPresented: $showSupportChat) { SupportAssistantView() }
        .confirmationDialog("Удалить навсегда?", isPresented: deleteBinding, titleVisibility: .visible) {
            Button("Удалить навсегда", role: .destructive) { deleteArchived() }
        } message: {
            Text("Файл удалится с устройства. Кредиты за него не вернутся.")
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
                GlassChip("Оплаченные", icon: "archivebox.fill", selected: showArchive) {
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
        if filter == .all || filter == .running { runningNow }
        if filter == .ai {
            InfoNote(text: "Что помощник сделал по вашей просьбе. Журнал хранится только на этом iPhone 90 дней; «Забыть всё» в настройках помощника стирает его.")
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
            operationsList
        }
    }

    /// Задачи на этом iPhone, которые идут прямо сейчас (TaskCenter): ход и «Открыть».
    @ViewBuilder private var runningNow: some View {
        let running = tasks.running
        if !running.isEmpty {
            SectionHeader("Идёт сейчас")
            VStack(spacing: 10) {
                ForEach(running) { item in
                    RunningTaskRow(item: item) {
                        // На iPhone Профиль — лист: он закрывается, и только потом открывается экран задачи.
                        guard UIDevice.current.userInterfaceIdiom == .phone, store.tab == 4 else { tasks.open(item.id); return }
                        store.tab = 0
                        Task {
                            try? await Task.sleep(for: .milliseconds(600))
                            tasks.open(item.id)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var operationsList: some View {
        let shown = billing.history.filter { filter.matches($0) }
        let actions = filter.showsAIActions ? aiLog.entries : []
        if shown.isEmpty && actions.isEmpty {
            if billing.historyNext != nil, filter != .ai {
                // Подходящие операции могут быть дальше: догружаем, а не говорим «пусто».
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                    .task(id: billing.historyNext) { await billing.loadMoreHistory() }
            } else {
                emptyState
            }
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
                            CreditOperationRow(op: op, result: result(for: op)) { open(op) }
                                .onAppear { if op.id == shown.last?.id { Task { await billing.loadMoreHistory() } } }
                        case .action(let entry):
                            AIActionRow(entry: entry, canUndo: aiLog.canUndo(entry)) { undo(entry) }
                        }
                    }
                }
                .softCard()
            }
            if billing.historyLoadingMore && filter != .ai {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
            }
        }
    }

    private func undo(_ entry: AIActionEntry) {
        if aiLog.undo(entry.id) { Haptics.success() } else { Haptics.warning() }
    }

    @ViewBuilder private var emptyState: some View {
        if filter == .ai {
            ContentUnavailableView {
                Label("ИИ пока ничего не делал", systemImage: "sparkles")
            } description: {
                Text("Когда вы попросите помощника поставить бюджет, записать трату или добавить задачу, это появится здесь — с кнопкой «Отменить».")
            }
            .padding(.vertical, 20)
        } else {
            ContentUnavailableView {
                Label((filter == .all ? "Пока нет операций" : "Здесь пусто").tr, systemImage: "clock.arrow.circlepath")
            } description: {
                Text((filter == .all ? "Когда вы сделаете рендер, смету или прогулку, здесь будет видно, сколько это стоило и что получилось." : "В этом разделе пока ничего нет.").tr)
            }
            .padding(.vertical, 20)
        }
    }

    private func errorState(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Не удалось загрузить историю", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Повторить") { Task { await billing.loadHistory() } }
                .buttonStyle(.borderedProminent).tint(Theme.fill).foregroundStyle(Theme.onAccent)
        }
        .padding(.vertical, 20)
    }

    // MARK: «Открыть»

    /// Есть ли что открыть: результат на месте (файл, смета, архив), нечего (покупка, сбой) или результат удалён.
    private func result(for op: CreditOperation) -> CreditOperationRow.Result {
        guard op.isSpend, op.state != .failed, op.state != .running else { return .none }
        switch CreditHistory.target(op) {
        case .file:
            if matches[op.id] != nil || archived(op) != nil { return .open }
            return .missing
        case .smeta(let id):
            if DocEstimateCenter.shared.hasResult(id) || archived(op) != nil { return .open }
            return .missing
        case .helper, .tab:
            return .open
        case .none:
            return archived(op) != nil ? .open : .none
        }
    }

    private func archived(_ op: CreditOperation) -> PaidArchiveItem? {
        PaidArchive.find(kind: PaidArchive.kind(for: op), ref: op.ref, near: op.date, window: 3600, in: archive)
    }

    private func open(_ op: CreditOperation) {
        Haptics.tap()
        switch CreditHistory.target(op) {
        case .file:
            if let match = matches[op.id], let item = files.first(where: { $0.url.path == match.id }) { openFile = item; return }
        case .smeta(let id):
            if DocEstimateCenter.shared.result(id) != nil { openSmeta = id; return }
        case .helper:
            showSupportChat = true
            return
        case .tab(let tab):
            store.tab = tab
            return
        case .none:
            break
        }
        if let item = archived(op) { openArchived = item }
    }

    // MARK: Архив «Оплаченные»

    @ViewBuilder private var archiveSection: some View {
        InfoNote(text: "Оплаченные результаты, которые вы удалили из проектов и списков, хранятся здесь. Удалить навсегда можно только отсюда.")
        if archive.isEmpty {
            ContentUnavailableView {
                Label("Архив пуст", systemImage: "archivebox")
            } description: {
                Text("Когда вы удалите оплаченный рендер, прогулку или смету, они останутся здесь.")
            }
            .padding(.vertical, 20)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(archive.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 70) }
                    PaidArchiveRow(item: item, onOpen: { openArchived = item }, onDelete: { deleting = item })
                }
            }
            .softCard()
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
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

    /// Три цифры в ряд, как в макете: потрачено · вернули · на балансе.
    var body: some View {
        HStack(spacing: 0) {
            cell("\(month.spent)", "потрачено", Theme.ink)
            Divider().overlay(Theme.hairline).frame(height: 36)
            cell(month.returned > 0 ? "+\(month.returned)" : "0", "вернули", Theme.accent)
            Divider().overlay(Theme.hairline).frame(height: 36)
            cell(balance.map { "\($0)" } ?? "—", "на балансе", Theme.ink)
                .contentTransition(.numericText(value: Double(balance ?? 0)))
        }
        .padding(.vertical, 14)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
        .accessibilityElement(children: .combine)
    }

    private func cell(_ value: String, _ caption: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.heavy)).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
            Text(caption.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Строка операции

struct CreditOperationRow: View {
    enum Result { case open, missing, none }
    let op: CreditOperation
    var result: Result = .none
    var compact = false
    var onOpen: () -> Void = {}

    private var palette: IconPalette { IconPalette(rawValue: CreditHistory.palette(op)) ?? .slate }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(CreditHistory.symbol(op), palette: palette, size: compact ? 38 : 44)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(CreditHistory.title(op).tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    Spacer(minLength: 4)
                    amountText
                }
                Text(subtitle).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                if !compact { footer }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 8) {
            statusTag
            Spacer(minLength: 4)
            if result == .open {
                Button(action: onOpen) {
                    Text("Открыть").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Theme.accentGradient, in: MaketPlate())
                }
                .buttonStyle(.pressScale)
            }
        }
        if result == .missing {
            Label("Результат удалён с устройства", systemImage: "icloud.slash").font(.footnote).foregroundStyle(Theme.faint)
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
        return Text(text).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(color).lineLimit(1).fixedSize()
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
    var onUndo: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(entry.source.symbol, palette: entry.ok ? .violet : .amber, size: 44)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // Заголовок уже переведён тем, кто записал действие.
                    Text(verbatim: entry.title).font(.subheadline.weight(.semibold))
                        .foregroundStyle(entry.undone ? Theme.muted : Theme.ink)
                        .strikethrough(entry.undone, color: Theme.muted)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if let credits = entry.credits {
                        Text(verbatim: "−" + CreditsText.count(credits)).font(.subheadline.weight(.bold)).monospacedDigit()
                            .foregroundStyle(Theme.ink).lineLimit(1).fixedSize()
                    }
                }
                if let said = entry.said {
                    Text(verbatim: "«\(said)»").font(.footnote).italic().foregroundStyle(Theme.muted).lineLimit(2)
                }
                Text(subtitle).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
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
            if canUndo {
                Button(action: onUndo) {
                    Label("Отменить", systemImage: "arrow.uturn.backward").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.accentTint, in: MaketPlate())
                }
                .buttonStyle(.pressScale)
                .accessibilityHint(Text("Вернуть как было"))
            }
        }
        if !entry.ok, let detail = entry.detail {
            Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.faint).lineLimit(2)
        }
    }
}

// MARK: - Идёт сейчас (TaskCenter)

private struct RunningTaskRow: View {
    let item: TaskCenter.Item
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(item.symbol, palette: .teal, size: 44)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    LiveDot()
                    Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                }
                Text(item.stage).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                ProgressView(value: item.progress)
            }
            Button(action: onOpen) {
                Text("Открыть").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.accentTint, in: MaketPlate())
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
    let onDelete: () -> Void
    @State private var thumb: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            preview
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(subtitle).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Menu {
                Button(action: onOpen) { Label("Открыть", systemImage: "eye") }
                ShareLink(items: PaidArchive.files(item)) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                Button(role: .destructive, action: onDelete) { Label("Удалить навсегда", systemImage: "trash") }
            } label: {
                // Подписанная кнопка вместо безымянного «…»: здесь же «Удалить навсегда».
                HStack(spacing: 4) {
                    Image(systemName: "ellipsis").font(.footnote.weight(.bold)).accessibilityHidden(true)
                    Text("Ещё").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.panelRaised, in: MaketPlate())
            }
            .accessibilityLabel(Text("Ещё"))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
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

/// Просмотр элемента архива: картинки листаются, видео играет, смета открывается сметой; остальное — «Поделиться».
struct PaidArchiveViewer: View {
    let item: PaidArchiveItem
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    private var urls: [URL] { PaidArchive.files(item) }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(item.title.tr)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(items: urls) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel(Text("Поделиться"))
                    }
                }
        }
    }

    @ViewBuilder private var content: some View {
        if let estimate = smeta {
            DocEstimateResultView(result: estimate)
        } else if let video = urls.first(where: { ["mp4", "mov"].contains($0.pathExtension.lowercased()) }) {
            VideoPlayer(player: player)
                .onAppear { player = AVPlayer(url: video); player?.play() }
                .onDisappear { player?.pause() }
        } else if !images.isEmpty {
            TabView {
                ForEach(images, id: \.self) { url in
                    ArchiveImage(url: url)
                }
            }
            .tabViewStyle(.page)
            .background(Color.black)
        } else {
            ContentUnavailableView("Файл нельзя показать здесь", systemImage: "doc",
                                   description: Text("Откройте его через «Поделиться»."))
        }
    }

    private var images: [URL] { urls.filter { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) } }

    private var smeta: DocEstimateResult? {
        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "json" }), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DocEstimateResult.self, from: data)
    }
}

private struct ArchiveImage: View {
    let url: URL
    var body: some View {
        if let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.black
        }
    }
}

// MARK: - Вход из профиля: «На что ушли кредиты» с двумя последними операциями

struct CreditsHistoryCard: View {
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        NavigationLink { CreditsHistoryView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    GradientIconTile("clock.arrow.circlepath", palette: .teal, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("На что ушли кредиты").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("Что получили, что идёт, где был возврат").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
                }
                .padding(.horizontal, 14).padding(.top, 14)
                preview
            }
            .padding(.bottom, 6)
            .softCard()
        }
        .buttonStyle(.pressScale)
        .task { if billing.historyLoad == .idle { await billing.loadHistory() } }
    }

    @ViewBuilder private var preview: some View {
        let recent = Array(billing.history.prefix(2))
        if recent.isEmpty {
            Group {
                if billing.historyLoad == .loading {
                    SkeletonBlock(height: 12, width: 180)
                } else {
                    Text("Пока нет операций").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 8)
        } else {
            VStack(spacing: 0) {
                ForEach(recent) { op in
                    Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 64)
                    CreditOperationRow(op: op, compact: true)
                }
            }
        }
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

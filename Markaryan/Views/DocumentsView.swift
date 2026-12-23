import SwiftUI

// MARK: - «Документы»: единственный список бумаг объекта
// Что в списке и какими словами — Core/ObjectDocs. Строка открывает документ посмотреть; отправляют кнопкой внутри.

struct DocumentsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var history = ProposalHistoryStore.shared
    /// Готовая смета по документам и собранные презентации — с диска, не при каждой перерисовке.
    @State private var docEstimate = false
    @State private var presentations: [UUID: URL] = [:]
    @State private var preview: DocPreview?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if store.floorPlans.isEmpty { needRoom }
                ForEach(ObjectDocs.sections(input), id: \.section) { part in
                    section(part.section, part.rows)
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Документы".tr, subtitle: store.projectDisplayName, back: { dismiss() }) {
                Button { open(.files) } label: { Label("Фото и файлы", systemImage: "photo.on.rectangle") }
                Button { open(.requisites) } label: { Label("Реквизиты", systemImage: "building.columns") }
            }
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            if !store.floorPlans.isEmpty {
                PrimaryButton(title: "Отправить файлы", icon: "paperplane.fill") { open(.send) }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Документы объекта")
        .navigationDestination(item: $preview) { DocPreviewPage(doc: $0) }
        .task(id: Loading(object: store.activeProjectID, designs: designs, links: links.links.count)) { await load() }
    }

    private var needRoom: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Чертежи и смета соберутся сами, когда в объекте будет комната.").font(.body).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Добавить комнату", icon: "plus") { open(.addRoom) }
        }
        .padding(16)
        .softCard()
    }

    private func section(_ section: ObjectDocs.Section, _ rows: [ObjectDoc]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(section.title)
            MaketActionGroup {
                ForEach(rows) { row in
                    MaketActionRow(symbol: row.symbol, title: row.title, detail: row.note, value: row.badge.isEmpty ? nil : row.badge,
                                   disabledReason: row.problem, priceKind: price(row.open), separator: row.id != rows.last?.id) { go(row.open) }
                }
            }
        }
    }

    /// Цена ИИ — до нажатия: смета по документам и проверка сметы мастера.
    private func price(_ target: ObjectDoc.Open) -> String? {
        switch target {
        case .newEstimate: return "smeta"
        case .quoteCheck: return "quoteCheck"
        default: return nil
        }
    }

    // MARK: Что в списке

    private var estimates: [ObjectLinks.Link] {
        guard let object = store.activeProjectID else { return [] }
        return links.items(in: object, kind: .docEstimate).sorted { $0.addedAt > $1.addedAt }
    }

    private var input: ObjectDocs.Input {
        var input = ObjectDocs.Input()
        input.context = context
        input.estimates = estimates.map { link in
            ObjectDocs.Item(id: link.itemID, title: link.title, note: link.subtitle ?? Self.day(link.addedAt))
        }
        input.acts = acts
        input.contracts = store.contractDocs.map { ObjectDocs.Item(id: $0.id, title: $0.title, note: $0.note) }
        input.payments = !store.paymentStages.isEmpty
        input.proposals = proposals.map { record in
            let who = record.customer.isEmpty ? "" : record.customer.summary
            let title = [record.number, who].filter { !$0.isEmpty }.joined(separator: " — ")
            return ObjectDocs.Item(id: record.id, title: title.isEmpty ? "Предложение заказчику" : title, note: Self.day(record.date) + " · " + MoneyText.short(record.total))
        }
        input.presentations = shownPresentations
        return input
    }

    private var context: SendContext {
        var context = SendContext(rooms: store.floorPlans.count)
        context.hiddenPhotos = store.projectPhotos.filter { $0.hidden == true }.count
        context.docEstimate = docEstimate
        context.budgetLines = store.budgetItems.filter { $0.included && $0.planned > 0 }.count
        return context
    }

    private var acts: [ObjectDocs.Act] {
        store.objectWorks.acts.sorted { $0.date > $1.date }.compactMap { act in
            guard let state = ObjectDocs.Act.state(owner: act.ownerSignature != nil, master: act.executorSignature != nil, refused: act.refused) else { return nil }
            let title = "Акт приёмки".tr + (act.room.isEmpty ? "" : " — " + act.room.tr)
            return ObjectDocs.Act(id: act.id, title: title, note: String(format: "принято %@".tr, Self.day(act.date)), state: state)
        }
    }

    /// Предложения этого объекта: из его сметы, смет по документам и цен его комнат.
    private var proposals: [ProposalRecord] {
        guard let object = store.activeProjectID else { return [] }
        let estimates = estimates
        var keys = Set(estimates.map(\.itemID))
        keys.insert(ProposalDraftStore.object(object))
        keys.formUnion(store.floorPlans.map { ProposalDraftStore.room($0.id) })
        let titles = Set(estimates.map(\.title))
        return history.records.filter { $0.pdfFile != nil && ObjectDocs.owns(source: $0.source, title: $0.estimateTitle, keys: keys, titles: titles) }
    }

    private var designs: [UUID] { store.floorPlans.flatMap { $0.proposals.map(\.id) } }

    private var shownPresentations: [ObjectDocs.Item<UUID>] {
        store.floorPlans.flatMap { plan in
            plan.proposals.filter { presentations[$0.id] != nil }.reversed().map { design in
                ObjectDocs.Item(id: design.id, title: "Презентация".tr + " — " + plan.name.tr, note: design.title.tr)
            }
        }
    }

    private static func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

    private struct Loading: Equatable {
        var object: UUID?
        var designs: [UUID]
        var links: Int
    }

    private func load() async {
        docEstimate = ExportSendSheet.docEstimate(store) != nil
        let designs = designs
        let found = await Task.detached(priority: .userInitiated) { () -> [UUID: URL] in
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MarkaryanPresentations", isDirectory: true)
            var found: [UUID: URL] = [:]
            for id in designs {
                let files = (try? FileManager.default.contentsOfDirectory(at: base.appendingPathComponent(id.uuidString), includingPropertiesForKeys: nil)) ?? []
                if let pdf = files.first(where: { $0.pathExtension.lowercased() == "pdf" }) { found[id] = pdf }
            }
            return found
        }.value
        guard !Task.isCancelled else { return }
        presentations = found
    }

    // MARK: Куда ведёт

    private func go(_ target: ObjectDoc.Open) {
        switch target {
        case .drawings: open(.drawings)
        case .preview(let format): preview = DocPreview(title: format.title, source: .make(format))
        case .send(let format): open(.sendFile(format.rawValue))
        case .estimate(let id): open(.savedEstimate(id))
        case .newEstimate: open(.estimateDocs)
        case .quoteCheck: open(.quoteCheck)
        case .act(let id): open(.act(id))
        case .acceptance: open(.acceptance)
        case .contract(let id): open(.contract(id))
        case .contracts: open(.contracts)
        case .payments: open(.payments)
        case .proposal(let id):
            guard let record = history.records.first(where: { $0.id == id }) else { return }
            // Копию PDF удалили из «Моих файлов» — сделать предложение снова можно там же, где его делали.
            if let url = record.pdfURL { preview = DocPreview(title: "Предложение заказчику", source: .file(url)) } else { open(.proposal) }
        case .newProposal: open(.proposal)
        case .presentation(let id):
            if let url = presentations[id] { preview = DocPreview(title: "Презентация", source: .file(url)) }
        case .programs: open(.cad)
        }
    }
}

/// Документ, который открыли посмотреть: готовый файл или тот, что соберём сейчас.
struct DocPreview: Identifiable, Hashable {
    enum Source: Hashable { case file(URL), make(SendFormat) }

    /// Русский ключ.
    let title: String
    let source: Source
    var id: Source { source }
}

/// Документ на экране, внизу — «Отправить». Свой — через наше окно (кому и без цен ли), готовый PDF — как есть.
struct DocPreviewPage: View {
    let doc: DocPreview
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var url: URL?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let url {
                DrawingPDFView(url: url)
            } else if let error {
                MaketEmptyState(symbol: "exclamationmark.triangle", title: "Не получилось открыть", text: error, button: "Повторить", icon: "arrow.clockwise", page: true) { attempt += 1 }
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Собираем документ…").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .maketPinned { if let url { PrimaryButton(title: "Отправить", icon: "paperplane.fill") { send(url) } } }
        .navigationTitle(Text(doc.title.tr))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .hidesFloatingTabBar()
        .task(id: attempt) { await load() }
    }

    private func send(_ url: URL) {
        switch doc.source {
        case .file: ContactActions.share([url])
        case .make(let format): open(.sendFile(format.rawValue))
        }
    }

    private func load() async {
        guard url == nil else { return }
        error = nil
        switch doc.source {
        case .file(let ready):
            url = ready
        case .make(let format):
            let maker = SendMaker(store: store, plans: store.floorPlans, name: store.projectDisplayName, part: false, place: .document(format), recipient: .me,
                                  kit: .owner, docEstimate: ExportSendSheet.docEstimate(store), pictures: [])
            do {
                let files = try await maker.files(format)
                guard !Task.isCancelled else { return }
                if case .file(let made)? = files.first { url = made } else { error = "Не удалось собрать файл. Попробуйте ещё раз.".tr }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }
}

import SwiftUI
import PDFKit
import UIKit

// MARK: - «Чертежи»: лист на жёлтой карточке → кому показать → «Отправить»
// Сверху — открытый лист: листают пальцем, название под ним открывает список. Ниже — «Кому показать?»: у каждого свой набор.
// Настройки листов, список листов и лист во весь экран — DrawingSheets.swift. Названия листов и разделов — Core/DrawingIndex.
// Комплект собирается в фоне и только при смене набора, оформления, разделов или слоёв.

/// Что рисуем: комната, квартира одним этажом (как на экране) или квартира/дом по этажам.
enum DrawingSource {
    case room(FloorPlan, DesignProposal?)
    case layout(ApartmentLayout, String)
    case apartment(Apartment, house: Bool)

    /// Проект для листов; `engineering` — комнаты объекта, правки и настройки экрана «Инженерные сети» (nil — по своим комнатам).
    func project(info: DTitleInfo, engineering: DrawingEngineeringInput? = nil) -> DrawingProject {
        switch self {
        case .room(let plan, let proposal): return DrawingProject(room: plan, proposal: proposal, info: info, engineering: engineering)
        case .layout(let layout, let name): return DrawingProject(layout: layout, name: name, info: info, engineering: engineering)
        case .apartment(let apartment, let house): return DrawingProject(apartment: apartment, house: house, info: info, engineering: engineering)
        }
    }
}

struct DrawingSetView: View {
    let source: DrawingSource
    let objectName: String
    var address = ""
    /// Проводка и трубы — как на экране «Электрика и трубы» этого объекта (один источник для экрана и листов).
    var engineering: DrawingEngineeringInput? = nil
    /// Меняется вместе с источником (выбрали другую комнату, поправили план) — листы пересоберутся, выбранный мастер останется.
    var version: UUID? = nil
    /// Из чего выбирать: квартира целиком и комнаты; nil — открыли ради одного.
    var choices: DrawingChoices? = nil
    var onPick: ((DrawingChoice.Target) -> Void)? = nil
    /// Кому раздают листы этого объекта; nil — чертежи открыли сами по себе.
    var crew: DrawingCrew? = nil
    private let embedded: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var options: DrawingSheetOptions
    @State private var recipient: SendRecipient
    @State private var files: DrawingExport.Files?
    @StateObject private var progress = DrawingBuildProgress()
    /// Открытый лист: страница и он сам — чтобы вернуться к нему после пересборки.
    @State private var page = 0
    @State private var current: DrawingSheetEntry?
    @State private var error: String?
    /// Для этого мастера здесь нет ни одного листа — слова вместо листа; уже переведено.
    @State private var empty: String?
    @State private var attempt = 0
    @State private var sending: Task<Void, Never>?
    /// Почему не вышла печать; уже переведено.
    @State private var note: String?
    @State private var sheet: Sheet?
    @State private var fullScreen = false
    /// Напечатанный лист через камеру.
    @State private var alive: DrawingStage?
    /// Что мастерам уже ушло.
    @State private var handout = DrawingHandout()

    private enum Sheet: String, Identifiable {
        case choices, list, options, handout
        var id: String { rawValue }
    }

    /// `recipient` — чей набор открыть; `sections` — только эти разделы («Чертежи сетей» — `DrawingSection.networks`).
    /// `embedded` — страницей (PlaceScreen): стек и «Назад» уже есть.
    init(source: DrawingSource, objectName: String, address: String = "", engineering: DrawingEngineeringInput? = nil, recipient: SendRecipient = .me,
         sections: Set<String>? = nil, version: UUID? = nil, choices: DrawingChoices? = nil, crew: DrawingCrew? = nil, embedded: Bool = false, onPick: ((DrawingChoice.Target) -> Void)? = nil) {
        self.source = source
        self.objectName = objectName
        self.address = address
        self.engineering = engineering
        self.version = version
        self.choices = choices
        self.crew = crew
        self.onPick = onPick
        self.embedded = embedded
        _recipient = State(initialValue: recipient)
        _options = State(initialValue: DrawingSheetOptions(settings: .load(), sections: sections))
    }

    /// Чей набор листов.
    private var audience: DrawingAudience { recipient.drawings }
    private var ready: Bool { files != nil && sending == nil }

    /// Ключ сборки: меняется только по выбору человека — `.task(id:)` пересобирает комплект один раз.
    private struct BuildKey: Equatable {
        var options: DrawingSheetOptions
        var audience: DrawingAudience
        var attempt: Int
        var version: UUID?
        /// Организация и исполнитель — в штампе каждого листа.
        var company: String
        var signer: String
    }

    private var buildKey: BuildKey {
        let profile = ProposalProfileStore.shared.profile
        return BuildKey(options: options, audience: audience, attempt: attempt, version: version, company: profile.company, signer: profile.signerName)
    }

    var body: some View {
        SheetStack(on: !embedded) {
            GeometryReader { box in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        card(min(box.size.width, 700) - 32)
                        stale
                        people
                        extras
                    }
                    .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 24)
                    .readableWidth()
                }
            }
            .maketHeader {
                MaketTopBar(title: choices?.header ?? "Чертежи".tr, subtitle: choices?.note ?? "", back: { dismiss() },
                            titleAction: choices?.single == false ? { sheet = .choices } : nil) { menu }
            }
            .screenBackground()
            .maketPinned { bottom }
            .toolbar(.hidden, for: .navigationBar)
            .task(id: buildKey) { await build() }
            .onChange(of: page) { _, now in current = files?.index.entry(now) ?? current }
            .onDisappear { sending?.cancel() }
            .sheet(item: $sheet) { item in window(item) }
            .fullScreenCover(isPresented: $fullScreen) { big }
            .fullScreenCover(item: $alive) { stage in table(stage) }
            .onAppear { reload() }
            .onChange(of: crew?.target) { _, _ in reload() }
        }
    }

    // MARK: Лист на карточке

    /// Лист А3 целиком на жёлтой карточке; под ним — название и номер, касание открывает список листов.
    private func card(_ width: CGFloat) -> some View {
        VStack(spacing: 0) {
            sheetArea.frame(height: (width - 20) / 1.414)
                .background(Theme.paper)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(10)
            Button { Haptics.tap(); sheet = .list } label: { caption }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(files == nil)
                .accessibilityHint(Text("Все листы"))
        }
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private var caption: some View {
        HStack(spacing: 8) {
            if let files, let entry = files.index.entry(page) {
                Text(verbatim: entry.title).font(.headline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(verbatim: String(format: "%1$lld из %2$lld".tr, page + 1, files.index.entries.count)).font(.subheadline.weight(.medium)).monospacedDigit().opacity(0.66).fixedSize()
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            } else {
                Text(empty == nil && error == nil ? "Собираем листы…" : "Листов нет").font(.headline.weight(.semibold))
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(Theme.onAccent)
        .padding(.horizontal, 20).padding(.bottom, 14).padding(.top, 2)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    // MARK: Кому

    private var people: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Кому показать?").sectionTitleStyle().accessibilityAddTraits(.isHeader)
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(SendRecipient.sheets + SendRecipient.sheetsMore) { item in person(item).id(item) }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                }
                .padding(.horizontal, -16)
                .onAppear { reader.scrollTo(recipient, anchor: .center) }
            }
            VStack(spacing: 4) { about }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
        }
    }

    private func person(_ item: SendRecipient) -> some View {
        let on = recipient == item
        return Button { Haptics.selection(); withAnimation(.snappy) { recipient = item } } label: {
            VStack(spacing: 7) {
                Image(systemName: item.symbol).font(.title3.weight(.medium)).foregroundStyle(Theme.accent)
                    .frame(width: 62, height: 62)
                    .background(Theme.panel, in: Circle())
                    .overlay { Circle().strokeBorder(Theme.fill, lineWidth: on ? 3 : 0).padding(-4) }
                Text(item.name.tr).font(.footnote.weight(.semibold)).foregroundStyle(on ? Theme.ink : Theme.muted)
                    .lineLimit(item.name.tr.wordLines).minimumScaleFactor(0.7).multilineTextAlignment(.center).wholeWords(item.name.tr).frame(width: 88)
            }
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var about: some View {
        Text(audience.detail.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        if let warning = audience.warning {
            Label(warning.tr, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Ушло мастерам

    private func reload() { if let crew { handout = DrawingHandout.load(crew.object, crew.target) } }

    /// Листы, которые поменялись после отправки, у всех мастеров вместе.
    private var changed: [DrawingSheetEntry] {
        guard let files, !files.prints.isEmpty else { return [] }
        return handout.changed(DrawingCrew.trades.map { ($0.rawValue, $0.drawings) }, files.prints)
    }

    /// «Поменялись 2 листа — отправить новые»: старые у мастеров уже неверны.
    @ViewBuilder private var stale: some View {
        let list = changed
        if !list.isEmpty {
            MaketActionGroup {
                MaketActionRow(symbol: "arrow.triangle.2.circlepath", title: DrawingCrew.changed(list.count), detail: "У мастеров прежние — отправьте новые") { sheet = .handout }
            }
        }
    }

    // MARK: Ещё

    private var isHouse: Bool { if case .apartment(_, house: true) = source { true } else { false } }

    private var extras: some View {
        MaketActionGroup {
            if crew != nil { MaketActionRow(symbol: "person.2", title: "Раздать мастерам", detail: "каждому только его листы", separator: true) { sheet = .handout } }
            if let stage = files?.live.stage(page) {
                MaketActionRow(symbol: "cube.transparent", title: "Оживить лист", detail: isHouse ? "наведите телефон на распечатку — над ней встанет дом" : "наведите телефон на распечатку — над ней встанет квартира", separator: true) { alive = stage }
            }
            MaketActionRow(symbol: "slider.horizontal.3", title: "Оформление", detail: "рамка, размеры, мебель и разделы", separator: true) { sheet = .options }
            MaketActionRow(symbol: "printer", title: "Печать", detail: files?.index.printNote ?? "", separator: embedded) { printSheets() }.disabled(files == nil)
            if embedded { MaketActionRow(symbol: "cube.transparent", title: "Для программ", detail: "DXF, IFC, STEP и 3D‑модель", clip: "docs") { open(.cad) } }
        }
    }

    @ViewBuilder private var menu: some View {
        Button { sheet = .list } label: { Label("Все листы", systemImage: "list.bullet") }.disabled(files == nil)
        Button { fullScreen = true } label: { Label("На весь экран", systemImage: "arrow.up.left.and.arrow.down.right") }.disabled(files == nil)
    }

    // MARK: Лист

    private var sheetArea: some View {
        ZStack {
            if let empty {
                Text(empty).font(.subheadline).foregroundStyle(Theme.paperInk).multilineTextAlignment(.center).padding(20)
            } else if let shown = progress.shown {
                DrawingPDFView(url: shown, generation: progress.generation, page: files == nil ? nil : $page, strip: false)
                    .overlay(alignment: .topTrailing) {
                        if files != nil {
                            CircleGlassButton("arrow.up.left.and.arrow.down.right", label: "На весь экран", tone: .photo) { fullScreen = true }.padding(8)
                        }
                    }
            }
            if progress.waiting { ProgressView().tint(Theme.paperInk) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Низ

    @ViewBuilder private var bottom: some View {
        status
        MaketButtonRow {
            MaketButton(title: recipient.button, icon: recipient == .me ? "arrow.down.doc" : "paperplane.fill") { send() }
            MaketButton(title: "Этот лист", icon: "doc", primary: false) { sendSheet() }
                .accessibilityLabel(Text("Отправить этот лист"))
        }
        .disabled(!ready)
    }

    /// Строка над кнопками: что собирается, почему не вышло и «Повторить».
    @ViewBuilder private var status: some View {
        if let error {
            VStack(alignment: .leading, spacing: 4) {
                Text(error).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                Button("Повторить") { attempt += 1 }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let note {
            Label(note, systemImage: "exclamationmark.circle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        } else if progress.remaining {
            Label("Досчитываем остальные листы…", systemImage: "hourglass").font(.subheadline).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Окна

    @ViewBuilder private func window(_ item: Sheet) -> some View {
        switch item {
        case .choices:
            if let choices { DrawingChoiceSheet(choices: choices) { target in onPick?(target) } }
        case .list:
            if let index = files?.index {
                DrawingListSheet(index: index, standard: options.settings.resolvedStandard(), page: page) { picked in page = picked }
            }
        case .options:
            DrawingOptionsSheet(options: $options, audience: audience)
        case .handout:
            if let crew {
                DrawingHandoutView(crew: crew, object: objectName, project: { [source, info = DrawingExport.info(object: objectName, address: address, settings: options.settings), engineering] in
                    source.project(info: info, engineering: engineering)
                }, std: options.settings.resolvedStandard(), rooms: choices?.current.rooms ?? 1, handout: $handout)
            }
        }
    }

    @ViewBuilder private var big: some View {
        if let files {
            DrawingFullScreen(url: files.pdf, index: files.index, page: $page, live: files.live) { entry in try await sheetFile(entry, of: files.pdf) }
        }
    }

    @ViewBuilder private func table(_ stage: DrawingStage) -> some View {
        if let files, files.live.floors.indices.contains(stage.level) {
            SheetARView(stage: stage, title: files.index.entry(stage.page)?.title ?? "", floor: files.live.floors[stage.level], pdf: files.pdf)
        }
    }

    // MARK: Сборка

    /// Что собрать: проект строится в фоне (раскладка этажей, дом снаружи, проводка и трубы) вместе с листами.
    private struct Recipe {
        let source: DrawingSource
        let info: DTitleInfo
        let engineering: DrawingEngineeringInput?
        let std: DrawingStandard
        let audience: DrawingAudience
        /// Разделы по порядку сборки: первым — тот, где был открытый лист.
        let sections: [String]
        let hidden: Set<DLayer>
        let old: DrawingSheetEntry?
        /// Полный комплект как есть: все разделы, ничего не спрятано.
        let whole: Bool
    }

    /// Первый раздел собран: лист, за которым пришли, уже можно показать.
    private struct Start {
        let project: DrawingProject
        let made: [String: [DSheet]]
        let shown: URL?
        let last: Bool
    }

    /// В фоне: сначала раздел с нужным листом — он сразу на экране, потом остальные листы — они встают вокруг него.
    /// Прежний лист, пока идёт пересборка, остаётся на экране.
    private func build() async {
        error = nil
        note = nil
        empty = nil
        files = nil
        let token = progress.start()
        let recipe = Recipe(source: source, info: DrawingExport.info(object: objectName, address: address, settings: options.settings), engineering: engineering,
                            std: options.settings.resolvedStandard(), audience: audience, sections: options.order(audience, first: current?.section),
                            hidden: options.hiddenLayers, old: current, whole: audience == .full && options.sections == nil && options.hidden.isEmpty)
        let box = HouseBuildBox(value: recipe)
        do {
            let start = try await SendRunner.background { HouseBuildBox(value: try Self.start(box.value)) }
            guard progress.current(token) else { return }
            if let url = start.value.shown { progress.first(url, more: !start.value.last, token: token) }
            let result = try await SendRunner.background { HouseBuildBox(value: try Self.finish(box.value, start.value)) }.value
            try Task.checkCancellation()
            guard progress.current(token) else { return }
            page = result.index.page(like: current, for: recipe.audience)
            current = result.index.entry(page)
            files = result
            progress.full(result.pdf, token: token)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), progress.current(token) else { return }
            progress.failed(token: token)
            if let nothing = error as? DrawingEmptySet { empty = nothing.localizedDescription } else {
                self.error = "Не удалось собрать чертежи".tr + ": " + error.localizedDescription
            }
        }
    }

    nonisolated private static func start(_ recipe: Recipe) throws -> Start {
        // Проводка и трубы — один раз на весь комплект (они нужны и развёрткам стен).
        let project = recipe.source.project(info: recipe.info, engineering: recipe.engineering).withEngineering(recipe.std)
        var made: [String: [DSheet]] = [:]
        for section in recipe.sections {
            try Task.checkCancellation()
            let sheets = DrawingExport.sheets(project: project, std: recipe.std, audience: recipe.audience, sections: [section], hidden: recipe.hidden)
            made[section] = sheets
            guard !sheets.isEmpty else { continue }
            let index = DrawingIndex(sheets, levels: project.levels.count)
            let first = sheets[index.page(like: recipe.old, for: recipe.audience)]
            let url = try DrawingExport.pdf([first], project: project, std: recipe.std, audience: recipe.audience, suffix: " (1)")
            return Start(project: project, made: made, shown: url, last: section == recipe.sections.last && sheets.count == 1)
        }
        throw DrawingEmptySet(audience: recipe.audience)
    }

    nonisolated private static func finish(_ recipe: Recipe, _ start: Start) throws -> DrawingExport.Files {
        var made = start.made
        for section in recipe.sections where made[section] == nil {
            try Task.checkCancellation()
            made[section] = DrawingExport.sheets(project: start.project, std: recipe.std, audience: recipe.audience, sections: [section], hidden: recipe.hidden)
        }
        try Task.checkCancellation()
        // В файле разделы всегда в своём порядке, что бы ни собиралось первым.
        let sheets = DrawingSection.allCases.flatMap { made[$0.rawValue] ?? [] }
        let url = try DrawingExport.pdf(sheets, project: start.project, std: recipe.std, audience: recipe.audience)
        var files = DrawingExport.Files(pdf: url, dxf: nil, ifc: nil, sheets: sheets.count, index: DrawingIndex(sheets, levels: start.project.levels.count))
        files.live = DrawingLive(sheets, floors: start.project.levels)
        // Сравнивать с отправленным можно только полный комплект без спрятанных слоёв.
        if recipe.whole { files.prints = DrawingExport.prints(sheets, levels: start.project.levels.count) }
        return files
    }

    // MARK: Действия

    /// Готовый PDF этого набора: себе — без слов, остальным — с коротким сообщением.
    private func send() {
        guard ready, let files else { return }
        note = nil
        var items: [Any] = [files.pdf]
        if let words = SendKit.message([.drawings], for: recipient, object: objectName, in: SendContext(rooms: choices?.current.rooms ?? 1)) { items.insert(words, at: 0) }
        Haptics.success()
        ContactActions.share(items)
    }

    private func sendSheet() {
        guard ready, let files, let entry = files.index.entry(page) else { return }
        note = nil
        sending = Task {
            defer { sending = nil }
            do {
                let url = try await sheetFile(entry, of: files.pdf)
                guard !Task.isCancelled else { return }
                ContactActions.share([url])
            } catch {
                guard !Task.isCancelled else { return }
                note = "Не удалось собрать файл. Попробуйте ещё раз.".tr
            }
        }
    }

    private func sheetFile(_ entry: DrawingSheetEntry, of pdf: URL) async throws -> URL {
        let object = objectName
        return try await SendRunner.background { try DrawingExport.sheet(entry, of: pdf, object: object) }
    }

    /// AirPrint без подгонки: лист А3 печатается 1:1, и масштаб 1:100 остаётся точным.
    private func printSheets() {
        guard let url = files?.pdf else { return }
        guard UIPrintInteractionController.canPrint(url) else {
            Haptics.warning()
            note = "Печать недоступна: сохраните PDF и распечатайте с компьютера".tr
            return
        }
        note = nil
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = objectName
        info.orientation = .landscape
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
    }
}

/// Ход сборки комплекта: пока нет первого листа — индикатор; первый лист — на экран сразу; потом весь комплект
/// (тот же номер сборки — листы дописываются). Старые сборки (человек сменил набор) не перебивают новую.
@MainActor final class DrawingBuildProgress: ObservableObject {
    @Published private(set) var shown: URL?
    @Published private(set) var generation = 0
    @Published private(set) var waiting = false
    @Published private(set) var remaining = false
    private var token = 0

    func start() -> Int {
        token += 1
        waiting = true
        remaining = false
        return token
    }

    func current(_ t: Int) -> Bool { t == token }

    func first(_ url: URL, more: Bool, token t: Int) {
        guard t == token else { return }
        generation += 1
        shown = url
        waiting = false
        remaining = more
    }

    func full(_ url: URL, token t: Int) {
        guard t == token else { return }
        shown = url
        waiting = false
        remaining = false
    }

    func failed(token t: Int) {
        guard t == token else { return }
        waiting = false
        remaining = false
    }
}

/// PDFKit: лист целиком, вписанный в экран (вектор — чёткий при любом увеличении), щипок до миллиметра, двойное
/// касание — «вписать» или 100 %, смахивание — соседний лист, миниатюры листов снизу. `focus` — участок листа
/// (точки PDF), который показать крупно (снимок читаемости размеров).
struct DrawingPDFView: UIViewRepresentable {
    let url: URL
    /// Номер сборки: тот же — новые листы дописываются в открытый документ; другой — документ заменяется.
    var generation = 0
    var focus: CGRect? = nil
    /// Открытый лист (с нуля): листают пальцем — меняется здесь, поменяли здесь — откроется он. nil — не следим.
    var page: Binding<Int>? = nil
    /// Лист повёрнут на бок — вдоль телефона.
    var sideways = false
    /// Полоска миниатюр снизу.
    var strip = true
    /// Линейка по открытому листу; nil — выключена.
    var ruler: DrawingRuler? = nil
    var measured: ((DrawingRuler.Size?) -> Void)? = nil

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        let pdf = SheetPDFView()
        pdf.translatesAutoresizingMaskIntoConstraints = false
        pdf.focusRect = focus
        let thumbs = PDFThumbnailView()
        thumbs.pdfView = pdf
        thumbs.layoutMode = .horizontal
        thumbs.thumbnailSize = CGSize(width: 64, height: 46)
        thumbs.backgroundColor = UIColor(Theme.background)
        thumbs.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(pdf)
        container.addSubview(thumbs)
        NSLayoutConstraint.activate([
            pdf.topAnchor.constraint(equalTo: container.topAnchor),
            pdf.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pdf.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            pdf.bottomAnchor.constraint(equalTo: thumbs.topAnchor),
            thumbs.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            thumbs.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            thumbs.bottomAnchor.constraint(equalTo: container.safeAreaLayoutGuide.bottomAnchor),
            thumbs.heightAnchor.constraint(equalToConstant: strip ? 64 : 0)
        ])
        thumbs.isHidden = !strip
        context.coordinator.pdf = pdf
        let layer = SheetRulerLayer(pdf)
        layer.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(layer)
        NSLayoutConstraint.activate([
            layer.topAnchor.constraint(equalTo: pdf.topAnchor), layer.bottomAnchor.constraint(equalTo: pdf.bottomAnchor),
            layer.leadingAnchor.constraint(equalTo: pdf.leadingAnchor), layer.trailingAnchor.constraint(equalTo: pdf.trailingAnchor)
        ])
        context.coordinator.ruler = layer
        context.coordinator.thumbs = thumbs
        context.coordinator.watch(pdf)
        update(context.coordinator)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) { update(context.coordinator) }

    private func update(_ coordinator: Coordinator) {
        coordinator.page = page
        coordinator.pdf?.sideways = sideways
        coordinator.load(url, generation: generation, sideways: sideways, want: page?.wrappedValue)
        coordinator.show(page?.wrappedValue)
        coordinator.ruler?.use(ruler, sideways: sideways, measured: measured)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator: NSObject {
        weak var pdf: SheetPDFView?
        weak var thumbs: PDFThumbnailView?
        weak var ruler: SheetRulerLayer?
        var page: Binding<Int>?
        private var loadedSideways = false
        private var loaded: URL?
        private var loadedGeneration = -1

        func watch(_ pdf: SheetPDFView) {
            NotificationCenter.default.addObserver(self, selector: #selector(turned(_:)), name: .PDFViewPageChanged, object: pdf)
        }

        /// Номер открытого листа.
        private var current: Int? {
            guard let pdf, let document = pdf.document, let now = pdf.currentPage else { return nil }
            return document.index(for: now)
        }

        /// Лист перелистнули пальцем или по миниатюре.
        @objc private func turned(_ note: Notification) {
            // Ответ — следующим ходом: PDFKit сообщает о листе и посреди обновления экрана.
            Task { @MainActor [weak self] in
                guard let self, let page = self.page, let current = self.current, page.wrappedValue != current else { return }
                page.wrappedValue = current
            }
        }

        /// Открыть лист, который просит экран.
        func show(_ want: Int?) {
            guard let want, want != current, let pdf, let sheet = pdf.document?.page(at: want) else { return }
            pdf.go(to: sheet)
        }

        /// Тот же файл не перечитывается при каждом обновлении экрана; весь комплект той же сборки встаёт вокруг листа,
        /// который уже на экране (`want` — его номер в комплекте), — лист и увеличение не сбрасываются.
        func load(_ url: URL, generation: Int, sideways: Bool, want: Int?) {
            guard url != loaded || generation != loadedGeneration || sideways != loadedSideways, let pdf else { return }
            defer { loaded = url; loadedGeneration = generation; loadedSideways = sideways }
            guard let next = PDFDocument(url: url) else { return }
            if sideways {
                for index in 0..<next.pageCount { next.page(at: index)?.rotation = 90 }
            }
            let place = want ?? 0
            if generation == loadedGeneration, let document = pdf.document, document.pageCount == 1, next.pageCount > 1, place < next.pageCount {
                for index in 0..<next.pageCount where index != place {
                    if let sheet = next.page(at: index) { document.insert(sheet, at: min(index, document.pageCount)) }
                }
                // Миниатюры — заново по всем листам.
                pdf.layoutDocumentView()
                thumbs?.pdfView = nil
                thumbs?.pdfView = pdf
                return
            }
            pdf.document = next
        }
    }
}

/// Лист вписывается в экран после раскладки (и при повороте, пока человек не увеличил); PDFKit рисует вектор
/// в текущем масштабе — при увеличении линии и текст остаются чёткими.
final class SheetPDFView: PDFView {
    /// Участок листа (точки PDF), который показать крупно при открытии.
    var focusRect: CGRect?
    /// Лист повёрнут на бок (`DrawingPDFView.sideways`).
    var sideways = false
    private var fittedSize = CGSize.zero
    private var fitScale: CGFloat = 0
    private var didFocus = false
    /// Двойное касание и смахивание работают вместе с жестами PDFKit.
    private let gestureDelegate = SheetGestureDelegate()
    private var swipes: [UISwipeGestureRecognizer] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoScales = false
        displayMode = .singlePage
        displayDirection = .horizontal
        displaysPageBreaks = true
        pageShadowsEnabled = true
        interpolationQuality = .high
        backgroundColor = .clear
        let double = UITapGestureRecognizer(target: self, action: #selector(sheetDoubleTap(_:)))
        double.numberOfTapsRequired = 2
        double.delegate = gestureDelegate
        addGestureRecognizer(double)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(sheetSwipe(_:)))
            swipe.direction = direction
            swipe.delegate = gestureDelegate
            addGestureRecognizer(swipe)
            swipes.append(swipe)
        }
        // Листы разного формата (план на А2, остальные на А3): новый лист вписывается заново, если человек не увеличивал.
        NotificationCenter.default.addObserver(self, selector: #selector(sheetPageChanged(_:)), name: .PDFViewPageChanged, object: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var document: PDFDocument? {
        didSet {
            fittedSize = .zero
            fitScale = 0
            didFocus = false
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard document != nil, bounds.width > 1, bounds.height > 1, bounds.size != fittedSize else { return }
        // Новый размер (открытие, поворот): вписать, если человек не увеличивал.
        if fitScale == 0 || abs(scaleFactor - fitScale) < fitScale * 0.01 {
            fittedSize = bounds.size
            fitSheet()
            if let focusRect, !didFocus, let first = document?.page(at: 0) {
                didFocus = true
                scaleFactor = min(maxScaleFactor, max(fitScale, bounds.width / max(focusRect.width, 1)))
                go(to: focusRect, on: first)
            }
        }
    }

    /// Включена линейка: один палец меряет, лист двигают двумя.
    func dragsWithTwo(_ on: Bool) {
        swipes.forEach { $0.isEnabled = !on }
        func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        for scroll in scrolls(self) { scroll.panGestureRecognizer.minimumNumberOfTouches = on ? 2 : 1 }
    }

    /// Весь лист в экран.
    func fitSheet() {
        let s = scaleFactorForSizeToFit
        guard s > 0 else { return }
        minScaleFactor = s * 0.5
        maxScaleFactor = max(8, s * 60)
        scaleFactor = s
        fitScale = s
    }

    private var atFit: Bool { fitScale > 0 && abs(scaleFactor - fitScale) < fitScale * 0.01 }

    /// Двойное касание: «вписать» ↔ 100 % (1 пункт листа = 1 пункт экрана) с центром в точке касания.
    @objc private func sheetDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard document != nil else { return }
        guard atFit else { fitSheet(); return }
        let location = gesture.location(in: self)
        guard let tapped = self.page(for: location, nearest: true) else { return }
        let point = convert(location, to: tapped)
        scaleFactor = min(maxScaleFactor, max(1, fitScale * 2))
        let w = bounds.width / scaleFactor, h = bounds.height / scaleFactor
        go(to: CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h), on: tapped)
    }

    @objc private func sheetPageChanged(_ note: Notification) {
        if atFit { fitSheet() }
    }

    /// Смахивание — соседний лист (только когда лист вписан: при увеличении смахивание двигает лист).
    @objc private func sheetSwipe(_ gesture: UISwipeGestureRecognizer) {
        guard atFit else { return }
        // Лист на боку — телефон держат боком: «влево» для глаз — это вверх по экрану.
        let next: UISwipeGestureRecognizer.Direction = sideways ? .up : .left
        let back: UISwipeGestureRecognizer.Direction = sideways ? .down : .right
        if gesture.direction == next, canGoToNextPage { goToNextPage(nil) }
        if gesture.direction == back, canGoToPreviousPage { goToPreviousPage(nil) }
    }

}

/// Свои жесты листа распознаются вместе с жестами PDFKit (прокрутка, щипок).
final class SheetGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Запрос на просмотр: что рисовать и как назвать объект в штампе.
struct DrawingRequest: Identifiable {
    let id = UUID()
    let source: DrawingSource
    let name: String
    var address = ""
    /// Инженерные сети объекта — как на экране «Инженерные сети».
    var engineering: DrawingEngineeringInput? = nil
}

extension DrawingRequest {
    /// Чертежи открытого объекта: выбранная квартира или комната, а пока не выбирали — самая большая квартира, без неё —
    /// последняя правленая комната (`DrawingChoices`). nil — в объекте ещё нет комнат.
    @MainActor static func forObject(_ store: AppStore, picked: DrawingChoice.Target? = nil) -> DrawingRequest? {
        guard let choices = DrawingChoices(store.floorPlans, picked: picked) else { return nil }
        let address = store.passport.address, engineering = DrawingExport.engineering(store)
        switch choices.current.target {
        case .apartment(let id):
            guard let home = Apartment.group(store.floorPlans).first(where: { $0.id == id }) else { return nil }
            // Несколько этажей — листы по этажам, а не все комнаты друг на друге.
            let house = store.objectKind == .house
            let source: DrawingSource = home.levels.count > 1 || house ? .apartment(home, house: house) : .layout(home.layout, home.name.tr)
            return DrawingRequest(source: source, name: home.name.tr, address: address, engineering: engineering)
        case .room(let id):
            guard let plan = store.floorPlans.first(where: { $0.id == id }) else { return nil }
            let name = [store.projectDisplayName, plan.name.tr].filter { !$0.isEmpty }.joined(separator: ". ")
            return DrawingRequest(source: .room(plan, plan.chosenProposal), name: name, address: address, engineering: engineering)
        }
    }
}

#if DEBUG
/// Снимки листов (ScreenshotRoutes «drw-…»): первый лист нужного вида из комплекта примера «Дом в соснах».
struct DrawingSheetPreview: View {
    let kind: String
    /// Крупный фрагмент листа (верхний левый угол вида: оси и цепочки размеров) — снимок читаемости размеров.
    var zoom = false
    @State private var shown: (url: URL, focus: CGRect?)?

    var body: some View {
        ZStack {
            if let shown { DrawingPDFView(url: shown.url, focus: shown.focus) } else { ProgressView() }
        }
        .background(MeshBackground(intensity: 0.6, drifting: false).ignoresSafeArea())
        .task(id: kind) {
            let kind = kind, zoom = zoom
            let result = try? await Task.detached(priority: .userInitiated) { () throws -> (URL, CGRect?) in
                // Стандарт — как у просмотрщика по умолчанию (страна и язык устройства): ru — СПДС, en — США.
                let std = DrawingExportSettings().resolvedStandard()
                // Переводы названий (приборы, мебель, отделка) — из каталога приложения, как при выгрузке.
                DrawingExport.useAppCatalog()
                var info = DTitleInfo()
                info.object = DemoVilla.name
                if std.kind == .spds { info.stage = "Р" }
                // Считается только нужный раздел; архитектурным листам инженерные сети не нужны.
                var section = "AR"
                if kind.hasPrefix("eom") { section = "EOM" }
                if kind.hasPrefix("vk") { section = "VK" }
                if kind.hasPrefix("ov") { section = "OV" }
                var project = DrawingProject(apartment: DemoVilla.apartment(), house: true, info: info)
                if section == "AR" { project.engineeringInput = nil }
                var set = DrawingSet(std: std, project: project)
                set.sections = [section]
                let sheets = set.sheets()
                let picked = sheets.first { $0.kind == kind } ?? sheets.first
                let out = ExportFiles.url("drw-\(kind)\(zoom ? "-zoom" : "").pdf")
                try DrawingPDFWriter(standard: std).data(picked.map { [$0] } ?? []).write(to: out)
                // Фрагмент: 120 × 75 мм листа у верхнего левого угла вида (точки PDF: 72 на дюйм).
                var focus: CGRect?
                if zoom, let view = picked?.views.first {
                    let k = 72 / 25.4
                    let top = view.paperOrigin.y + view.modelBox.height / view.scale
                    focus = CGRect(x: (view.paperOrigin.x - 5) * k, y: (top - 70) * k, width: 120 * k, height: 75 * k)
                }
                return (out, focus)
            }.value
            if let result { shown = (result.0, result.1) }
        }
    }
}
#endif

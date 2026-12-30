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

/// Лист целиком, вписанный в экран (вектор — чёткий при любом увеличении), щипок до миллиметра, двойное касание —
/// «вписать» или 100 %, смахивание — соседний лист, миниатюры листов снизу. `focus` — участок листа (точки PDF),
/// который показать крупно (снимок читаемости размеров).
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
        container.clipsToBounds = true
        let pdf = SheetPDFView()
        pdf.focusRect = focus
        let thumbs = SheetStrip()
        let layer = SheetRulerLayer(pdf)
        for view in [pdf, thumbs, layer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        NSLayoutConstraint.activate([
            pdf.topAnchor.constraint(equalTo: container.topAnchor),
            pdf.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pdf.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            pdf.bottomAnchor.constraint(equalTo: thumbs.topAnchor),
            thumbs.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            thumbs.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            thumbs.bottomAnchor.constraint(equalTo: container.safeAreaLayoutGuide.bottomAnchor),
            thumbs.heightAnchor.constraint(equalToConstant: strip ? 64 : 0),
            layer.topAnchor.constraint(equalTo: pdf.topAnchor), layer.bottomAnchor.constraint(equalTo: pdf.bottomAnchor),
            layer.leadingAnchor.constraint(equalTo: pdf.leadingAnchor), layer.trailingAnchor.constraint(equalTo: pdf.trailingAnchor)
        ])
        thumbs.isHidden = !strip
        context.coordinator.watch(pdf, strip ? thumbs : nil, layer)
        update(context.coordinator)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) { update(context.coordinator) }

    private func update(_ coordinator: Coordinator) {
        coordinator.page = page
        coordinator.load(url, generation: generation, sideways: sideways, want: page?.wrappedValue)
        coordinator.show(page?.wrappedValue)
        coordinator.ruler?.use(ruler, sideways: sideways, measured: measured)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator: NSObject {
        private weak var pdf: SheetPDFView?
        private weak var thumbs: SheetStrip?
        weak var ruler: SheetRulerLayer?
        var page: Binding<Int>?
        private var loadedSideways = false
        private var loaded: URL?
        private var loadedGeneration = -1

        func watch(_ pdf: SheetPDFView, _ thumbs: SheetStrip?, _ ruler: SheetRulerLayer) {
            self.pdf = pdf
            self.thumbs = thumbs
            self.ruler = ruler
            // Лист перелистнули пальцем или по миниатюре.
            pdf.turned = { [weak self] index in
                self?.thumbs?.mark(index)
                guard let page = self?.page, page.wrappedValue != index else { return }
                page.wrappedValue = index
            }
            thumbs?.picked = { [weak pdf] index in pdf?.go(to: index, byHand: true) }
        }

        /// Открыть лист, который просит экран.
        func show(_ want: Int?) {
            guard let want, let pdf, want != pdf.index else { return }
            pdf.go(to: want)
            thumbs?.mark(pdf.index)
        }

        /// Тот же файл не перечитывается при каждом обновлении экрана; весь комплект той же сборки встаёт вокруг листа,
        /// который уже на экране (`want` — его номер в комплекте), — лист и увеличение не сбрасываются.
        func load(_ url: URL, generation: Int, sideways: Bool, want: Int?) {
            guard url != loaded || generation != loadedGeneration || sideways != loadedSideways, let pdf else { return }
            defer { loaded = url; loadedGeneration = generation; loadedSideways = sideways }
            guard let next = PDFDocument(url: url), next.pageCount > 0 else { return }
            let place = min(max(want ?? 0, 0), next.pageCount - 1)
            let grows = generation == loadedGeneration && sideways == loadedSideways && pdf.count == 1 && next.pageCount > 1
            pdf.open(next, at: place, sideways: sideways, keeps: grows)
            thumbs?.show(next, at: place)
        }
    }
}

// MARK: - Лист на экране
//
// Листы рисуем сами. Системный просмотрщик PDF (PDFView) разбирает каждую страницу в поисках текста и таблиц и на чертежах
// при листании роняет приложение внутри PDFKit; выключить разбор нельзя.

/// Страница PDF, какой её видно: (0, 0) — левый верхний угол, поворот страницы и «лист на боку» уже учтены.
struct SheetFace {
    let page: CGPDFPage
    let size: CGSize
    /// Точки PDF → точки листа на экране.
    let place: CGAffineTransform

    init(_ page: CGPDFPage, sideways: Bool) {
        self.page = page
        let box = page.getBoxRect(.cropBox), w = box.width, h = box.height
        let turn = ((Int(page.rotationAngle) + (sideways ? 90 : 0)) % 360 + 360) % 360
        switch turn {
        case 90: place = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: -box.minY, ty: -box.minX)
        case 180: place = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: box.maxX, ty: -box.minY)
        case 270: place = CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: box.maxY, ty: box.maxX)
        default: place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -box.minX, ty: box.maxY)
        }
        size = turn % 180 == 0 ? CGSize(width: w, height: h) : CGSize(width: h, height: w)
    }

    func draw(in context: CGContext) {
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.concatenate(place)
        context.interpolationQuality = .high
        context.drawPDFPage(page)
    }

    /// Картинка листа, вписанная в `box` точек экрана.
    func image(in box: CGSize, scale: CGFloat) -> UIImage? {
        let fit = min(box.width / max(size.width, 1), box.height / max(size.height, 1))
        guard fit > 0, fit.isFinite else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: size.width * fit, height: size.height * fit), format: format).image { shot in
            shot.cgContext.scaleBy(x: fit, y: fit)
            draw(in: shot.cgContext)
        }
    }
}

/// Лист плитками: рисуется то, что на экране, в текущем увеличении — линии и текст остаются чёткими.
private final class SheetTiles: CATiledLayer {
    /// Плитки рисуют фоновые потоки: ставится один раз, до показа.
    var face: SheetFace?
    override class func fadeDuration() -> CFTimeInterval { 0 }
    override func draw(in context: CGContext) { face?.draw(in: context) }
}

private final class SheetPaper: UIView {
    override class var layerClass: AnyClass { SheetTiles.self }

    init(_ face: SheetFace) {
        super.init(frame: CGRect(origin: .zero, size: face.size))
        isUserInteractionEnabled = false
        guard let tiles = layer as? SheetTiles else { return }
        tiles.face = face
        tiles.tileSize = CGSize(width: 1024, height: 1024)
        // Вниз — весь лист А1 в ладони, вверх — до миллиметра.
        tiles.levelsOfDetail = 12
        tiles.levelsOfDetailBias = 6
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Лист вписывается в экран после раскладки (и при повороте, пока человек не увеличил).
@MainActor final class SheetPDFView: UIScrollView, UIScrollViewDelegate {
    /// Участок листа (точки PDF), который показать крупно при открытии.
    var focusRect: CGRect?
    /// Перелистнули рукой: номер листа.
    var turned: ((Int) -> Void)?
    /// Номер открытого листа.
    private(set) var index = 0
    private(set) var sideways = false
    private var document: PDFDocument?
    private var face: SheetFace?
    /// Белый лист: под плитками — его картинка целиком, чтобы новый лист не открывался пустым.
    private let sheet = UIView()
    private let rough = UIImageView()
    private var paper: SheetPaper?
    private var fittedSize = CGSize.zero
    /// Для какого экрана нарисованы картинки листов.
    private var drawnSize = CGSize.zero
    private var didFocus = false
    private let images = NSCache<NSNumber, UIImage>()
    private var drawing: Task<Void, Never>?
    private var swipes: [UISwipeGestureRecognizer] = []
    /// Двойное касание и смахивание работают вместе с прокруткой и щипком.
    private let together = SheetGestureDelegate()

    var count: Int { document?.pageCount ?? 0 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        scrollsToTop = false
        images.countLimit = 6
        sheet.backgroundColor = .white
        sheet.isAccessibilityElement = true
        sheet.accessibilityTraits = .image
        rough.contentMode = .scaleToFill
        sheet.addSubview(rough)
        addSubview(sheet)
        let double = UITapGestureRecognizer(target: self, action: #selector(sheetDoubleTap(_:)))
        double.numberOfTapsRequired = 2
        double.delegate = together
        addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: self, action: #selector(sheetTap(_:)))
        single.require(toFail: double)
        addGestureRecognizer(single)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(sheetSwipe(_:)))
            swipe.direction = direction
            swipe.delegate = together
            addGestureRecognizer(swipe)
            swipes.append(swipe)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `keeps` — на экране уже этот лист, документ только дополнился: увеличение не сбрасываем.
    func open(_ document: PDFDocument, at index: Int, sideways: Bool, keeps: Bool) {
        self.document = document
        self.sideways = sideways
        images.removeAllObjects()
        didFocus = false
        self.index = index
        change(keeps: keeps)
    }

    /// Открыть лист; `byHand` — листнул человек: лист приезжает сбоку, экран узнаёт номер.
    func go(to next: Int, byHand: Bool = false) {
        guard next != index, next >= 0, next < count else { return }
        let forward = next > index, old = byHand && !UIAccessibility.isReduceMotionEnabled ? snapshotView(afterScreenUpdates: false) : nil
        index = next
        change()
        if let old, let superview {
            // Лист на боку листают вдоль телефона.
            let away = sideways ? CGAffineTransform(translationX: 0, y: forward ? bounds.height : -bounds.height) : CGAffineTransform(translationX: forward ? bounds.width : -bounds.width, y: 0)
            old.frame = frame
            superview.insertSubview(old, belowSubview: self)
            transform = away
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.transform = .identity
                old.transform = away.inverted()
            } completion: { _ in old.removeFromSuperview() }
        }
        if byHand {
            UIAccessibility.post(notification: .pageScrolled, argument: String(format: "%1$lld из %2$lld".tr, index + 1, count))
            turned?(index)
        }
    }

    private func change(keeps: Bool = false) {
        guard let source = document?.page(at: index), let page = source.pageRef else { return }
        let next = SheetFace(page, sideways: sideways), same = keeps && face?.size == next.size
        face = next
        sheet.accessibilityLabel = source.string
        let paper = SheetPaper(next)
        if !same {
            minimumZoomScale = 0.01
            maximumZoomScale = 100
            zoomScale = 1
            sheet.frame = CGRect(origin: .zero, size: next.size)
            contentSize = next.size
            rough.frame = sheet.bounds
            rough.image = images.object(forKey: NSNumber(value: index))
            fittedSize = .zero
        }
        self.paper?.removeFromSuperview()
        sheet.addSubview(paper)
        self.paper = paper
        setNeedsLayout()
        prepare()
    }

    /// Картинки открытого листа и соседних — заранее: перелистнули, и лист уже нарисован.
    private func prepare() {
        drawing?.cancel()
        guard bounds.width > 1, let document else { return }
        let box = bounds.size, scale = max(2, traitCollection.displayScale), now = index
        drawnSize = box
        let wanted = [now, now + 1, now - 1].filter { $0 >= 0 && $0 < document.pageCount && images.object(forKey: NSNumber(value: $0)) == nil }
        let faces = wanted.compactMap { number in document.page(at: number)?.pageRef.map { (number, SheetFace($0, sideways: sideways)) } }
        guard !faces.isEmpty else { return }
        drawing = Task { [weak self] in
            for (number, face) in faces {
                let image = await Task.detached(priority: .userInitiated) { autoreleasepool { face.image(in: box, scale: scale) } }.value
                guard !Task.isCancelled, let self, let image else { return }
                self.images.setObject(image, forKey: NSNumber(value: number))
                if number == self.index { self.rough.image = image }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let face, bounds.width > 1, bounds.height > 1 else { return }
        if bounds.size != fittedSize {
            // Новый размер (открытие, поворот): вписать, если человек не увеличивал.
            let first = fittedSize == .zero, fits = first || atFit
            fittedSize = bounds.size
            let fit = min(bounds.width / face.size.width, bounds.height / face.size.height)
            minimumZoomScale = fit
            maximumZoomScale = max(8, fit * 60)
            if fits { zoomScale = fit } else if zoomScale < fit { zoomScale = fit }
            if drawnSize != bounds.size { images.removeAllObjects() }
            prepare()
            if let focusRect, !didFocus {
                didFocus = true
                zoom(to: focusRect.applying(face.place), animated: false)
            }
        }
        middle()
    }

    /// Лист меньше экрана стоит посередине.
    private func middle() {
        let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        guard contentInset != inset else { return }
        contentInset = inset
        if x > 0 { contentOffset.x = -x }
        if y > 0 { contentOffset.y = -y }
    }

    private var atFit: Bool { zoomScale <= minimumZoomScale * 1.01 }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { sheet }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { middle() }

    // MARK: Точки листа

    /// Точка этого вида → точка листа PDF.
    func paper(_ point: CGPoint) -> CGPoint? { face.map { convert(point, to: sheet).applying($0.place.inverted()) } }
    /// Точка листа PDF → точка этого вида.
    func screen(_ point: CGPoint) -> CGPoint? { face.map { convert(point.applying($0.place), from: sheet) } }

    // MARK: Жесты

    /// Включена линейка: один палец меряет, лист двигают двумя.
    func dragsWithTwo(_ on: Bool) {
        swipes.forEach { $0.isEnabled = !on }
        panGestureRecognizer.minimumNumberOfTouches = on ? 2 : 1
    }

    /// Двойное касание: «вписать» ↔ 100 % (1 пункт листа = 1 пункт экрана) с центром в точке касания.
    @objc private func sheetDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard face != nil else { return }
        guard atFit else { return setZoomScale(minimumZoomScale, animated: true) }
        let point = gesture.location(in: sheet), scale = min(maximumZoomScale, max(1, minimumZoomScale * 2))
        let w = bounds.width / scale, h = bounds.height / scale
        zoom(to: CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h), animated: true)
    }

    /// Ссылка на листе: источник цены, сайт.
    @objc private func sheetTap(_ gesture: UITapGestureRecognizer) {
        guard let point = paper(gesture.location(in: self)), let mark = document?.page(at: index)?.annotation(at: point) else { return }
        guard let url = mark.url ?? (mark.action as? PDFActionURL)?.url, ["http", "https", "tel", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        UIApplication.shared.open(url)
    }

    /// Смахивание — соседний лист (только когда лист вписан: при увеличении смахивание двигает лист).
    @objc private func sheetSwipe(_ gesture: UISwipeGestureRecognizer) {
        guard atFit else { return }
        // Лист на боку — телефон держат боком: «влево» для глаз — это вверх по экрану.
        let next: UISwipeGestureRecognizer.Direction = sideways ? .up : .left
        let back: UISwipeGestureRecognizer.Direction = sideways ? .down : .right
        if gesture.direction == next { go(to: index + 1, byHand: true) }
        if gesture.direction == back { go(to: index - 1, byHand: true) }
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let next: Int
        switch direction {
        case .left, .next: next = index + 1
        case .right, .previous: next = index - 1
        default: return false
        }
        guard next >= 0, next < count else { return false }
        go(to: next, byHand: true)
        return true
    }
}

/// Миниатюры листов под документом.
@MainActor final class SheetStrip: UICollectionView, UICollectionViewDataSource, UICollectionViewDelegate {
    var picked: ((Int) -> Void)?
    private var document: PDFDocument?
    private var now = 0
    private let images = NSCache<NSNumber, UIImage>()

    init() {
        let line = UICollectionViewFlowLayout()
        line.scrollDirection = .horizontal
        line.itemSize = CGSize(width: 64, height: 46)
        line.minimumLineSpacing = 8
        line.sectionInset = UIEdgeInsets(top: 9, left: 16, bottom: 9, right: 16)
        super.init(frame: .zero, collectionViewLayout: line)
        backgroundColor = UIColor(Theme.background)
        showsHorizontalScrollIndicator = false
        register(Cell.self, forCellWithReuseIdentifier: "sheet")
        dataSource = self
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ document: PDFDocument, at index: Int) {
        self.document = document
        now = index
        images.removeAllObjects()
        reloadData()
    }

    func mark(_ index: Int) {
        guard index != now, index < numberOfItems(inSection: 0) else { return }
        now = index
        for case let cell as Cell in visibleCells { cell.mark(indexPath(for: cell)?.item == now) }
        scrollToItem(at: IndexPath(item: index, section: 0), at: .centeredHorizontally, animated: true)
    }

    /// Один лист — листать нечего.
    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { document.map { $0.pageCount > 1 ? $0.pageCount : 0 } ?? 0 }

    func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: "sheet", for: path)
        guard let cell = cell as? Cell else { return cell }
        let key = NSNumber(value: path.item)
        cell.picture.image = images.object(forKey: key)
        cell.mark(path.item == now)
        cell.accessibilityLabel = String(format: "%1$lld из %2$lld".tr, path.item + 1, document?.pageCount ?? 0)
        cell.drawing?.cancel()
        if cell.picture.image == nil, let page = document?.page(at: path.item)?.pageRef {
            let face = SheetFace(page, sideways: false), scale = max(2, traitCollection.displayScale)
            cell.drawing = Task { [weak self, weak cell] in
                let image = await Task.detached(priority: .utility) { autoreleasepool { face.image(in: CGSize(width: 64, height: 46), scale: scale) } }.value
                guard let image else { return }
                self?.images.setObject(image, forKey: key)
                if !Task.isCancelled { cell?.picture.image = image }
            }
        }
        return cell
    }

    func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
        Haptics.selection()
        picked?(path.item)
    }

    private final class Cell: UICollectionViewCell {
        let picture = UIImageView()
        var drawing: Task<Void, Never>?

        override init(frame: CGRect) {
            super.init(frame: frame)
            picture.contentMode = .scaleAspectFit
            picture.frame = contentView.bounds.insetBy(dx: 2, dy: 2)
            picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(picture)
            contentView.layer.cornerRadius = 6
            contentView.layer.borderColor = UIColor(Theme.accent).cgColor
            isAccessibilityElement = true
            accessibilityTraits = .button
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func mark(_ on: Bool) {
            contentView.layer.borderWidth = on ? 2 : 0
            accessibilityTraits = on ? [.button, .selected] : .button
        }
    }
}

/// Свои жесты листа распознаются вместе с прокруткой и щипком.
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

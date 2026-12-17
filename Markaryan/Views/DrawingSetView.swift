import SwiftUI
import PDFKit
import UIKit

// MARK: - Просмотр чертежей: листы миниатюрами, набор «кому что надо», стандарт страны, разделы и слои,
// «Поделиться» PDF / DXF / IFC, «Печать» в масштабе 1:1 (AirPrint), «Отправить электрику» и др.
// Комплект собирается в фоне (`Task.detached`) и только при смене набора, стандарта, разделов или слоёв
// (`.task(id:)` с равным ключом не перезапускается) — без перерисовок по кругу.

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

/// Слои, которые можно выключить при просмотре (как слои в CAD).
enum DrawingLayerGroup: String, CaseIterable, Identifiable {
    case dimensions, axes, furniture, marks, hatch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dimensions: return "Размеры"
        case .axes: return "Оси"
        case .furniture: return "Мебель"
        case .marks: return "Марки и номера"
        case .hatch: return "Штриховка"
        }
    }
    var layers: Set<DLayer> {
        switch self {
        case .dimensions: return [.dimension]
        case .axes: return [.axis, .axisBubble]
        case .furniture: return [.furniture, .kitchen, .equipment]
        case .marks: return [.mark, .roomTag]
        case .hatch: return [.wallHatch, .floorFinish, .groundHatch]
        }
    }
}

struct DrawingSetView: View {
    let source: DrawingSource
    let objectName: String
    var address = ""
    /// Инженерные сети — как на экране «Инженерные сети» этого объекта (один источник для экрана и листов).
    var engineering: DrawingEngineeringInput? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var settings = DrawingExportSettings.load()
    @State private var audience: DrawingAudience = .full
    @State private var sections: Set<String> = ["AR", "EOM", "VK", "OV"]
    @State private var hiddenGroups: Set<DrawingLayerGroup> = []
    @State private var files: DrawingExport.Files?
    @StateObject private var progress = DrawingBuildProgress()
    @State private var error: String?
    @State private var shareFile: SharedFile?
    @State private var showSettings = false

    /// Ключ сборки: меняется только по выбору человека — `.task(id:)` пересобирает комплект один раз.
    private struct BuildKey: Equatable {
        var standard: DrawingStandardKind?
        var stage: String
        var code: String
        var audience: DrawingAudience
        var sections: Set<String>
        var hidden: Set<DrawingLayerGroup>
    }

    private var key: BuildKey {
        BuildKey(standard: settings.standard, stage: settings.stage, code: settings.code, audience: audience, sections: sections, hidden: hiddenGroups)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controls
                ZStack {
                    if let shown = progress.shown {
                        DrawingPDFView(url: shown, generation: progress.generation)
                            .ignoresSafeArea(edges: .bottom)
                    }
                    if progress.waiting {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Собираем листы…").font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        .padding(20)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    } else if let error {
                        Text(error).font(.subheadline).foregroundStyle(Theme.muted).padding(20)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(MeshBackground(intensity: 0.6, drifting: false).ignoresSafeArea())
            .navigationTitle(Text("Чертежи"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Готово") }
                }
                ToolbarItem(placement: .primaryAction) { exportMenu }
            }
            .task(id: key) { await build() }
            .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
            .sheet(isPresented: $showSettings) { DrawingSettingsSheet(settings: $settings) }
            .onChange(of: settings) { _, value in value.save() }
        }
    }

    // MARK: Выбор набора, стандарта, разделов и слоёв

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DrawingAudience.allCases) { item in
                        chip(item.title.tr, selected: audience == item) { audience = item }
                    }
                }
                .padding(.horizontal, 16)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { showSettings = true } label: {
                        Label(settings.resolvedStandard().kind.title.tr, systemImage: "globe")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).frame(minHeight: 34)
                            .glassPanel(in: Capsule(), chip: true)
                    }
                    // Коды разделов — по стандарту листов (РФ АР/ЭОМ/ВК/ОВ, США и ISO A/E/P/M, КНР 建施/电施/水施/暖施),
                    // название — на языке интерфейса.
                    let standard = settings.resolvedStandard()
                    ForEach(["AR", "EOM", "VK", "OV"], id: \.self) { code in
                        chip(standard.sectionCode(code) + " · " + Self.sectionName(code).tr, selected: sections.contains(code)) {
                            if sections.contains(code) { if sections.count > 1 { sections.remove(code) } } else { sections.insert(code) }
                        }
                    }
                    Menu {
                        ForEach(DrawingLayerGroup.allCases) { group in
                            Button {
                                if hiddenGroups.contains(group) { hiddenGroups.remove(group) } else { hiddenGroups.insert(group) }
                            } label: {
                                Label(group.title.tr, systemImage: hiddenGroups.contains(group) ? "eye.slash" : "eye")
                            }
                        }
                    } label: {
                        Label("Слои", systemImage: "square.3.layers.3d")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).frame(minHeight: 34)
                            .glassPanel(in: Capsule(), chip: true)
                    }
                }
                .padding(.horizontal, 16)
            }
            if progress.remaining {
                Label("Досчитываем остальные листы…", systemImage: "hourglass")
                    .font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 16)
            } else if let files {
                Text(String(format: "Листов: %lld · масштаб при печати 1:1".tr, files.sheets))
                    .font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 10)
    }

    /// Название раздела (ключ каталога строк).
    static func sectionName(_ code: String) -> String {
        switch code {
        case "EOM": return "Электрика"
        case "VK": return "Водопровод и канализация"
        case "OV": return "Отопление и вентиляция"
        default: return "Архитектура"
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tap(); action() }) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .background { if selected { Capsule().fill(Theme.accent) } }
                .glassPanel(in: Capsule(), chip: true)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Выгрузка

    private var exportMenu: some View {
        Menu {
            Button { share(.pdf) } label: { Label("Поделиться PDF", systemImage: "doc.richtext") }
            Button { share(.dxf) } label: { Label("DXF для AutoCAD", systemImage: "square.and.arrow.up") }
            Button { share(.ifc) } label: { Label("IFC для ArchiCAD и Revit", systemImage: "building.2") }
            Button { printSheets() } label: { Label("Печать в масштабе", systemImage: "printer") }
            Menu {
                ForEach([DrawingAudience.electrician, .plumber, .hvac, .tiler, .furniture, .foreman, .client, .permit]) { item in
                    Button { send(item) } label: { Text(item.title.tr) }
                }
            } label: { Label("Отправить…", systemImage: "paperplane") }
        } label: {
            Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold))
        }
        .disabled(files == nil)
        .accessibilityLabel(Text("Выгрузка"))
    }

    private enum Format { case pdf, dxf, ifc }

    /// Что собрать: проект строится в фоне (раскладка этажей, дом снаружи, инженерные сети) вместе с листами.
    private struct Recipe {
        let source: DrawingSource
        let info: DTitleInfo
        let engineering: DrawingEngineeringInput?
        func make() -> DrawingProject { source.project(info: info, engineering: engineering) }
    }

    private func makeRecipe() -> Recipe {
        Recipe(source: source, info: DrawingExport.info(object: objectName, address: address, settings: settings), engineering: engineering)
    }

    private func hiddenLayers() -> Set<DLayer> { hiddenGroups.reduce(into: Set<DLayer>()) { $0.formUnion($1.layers) } }

    /// Сборка в фоне: листы, первый лист — сразу на экран, весь комплект — следом (листы 2…N дописываются в тот же
    /// документ просмотра, лист и увеличение не сбрасываются).
    private func build() async {
        error = nil
        files = nil
        let recipe = makeRecipe()
        let std = settings.resolvedStandard()
        let audience = audience, sections = sections, hidden = hiddenLayers()
        let progress = progress
        let token = progress.start()
        do {
            let result = try await Task.detached(priority: .userInitiated) { () throws -> DrawingExport.Files in
                // Инженерные сети — один раз на весь комплект (они нужны и развёрткам АР).
                let project = recipe.make().withEngineering(std)
                // Документы по очереди (АР, ЭОМ, ВК, ОВ — каждый со своей нумерацией): первый готовый лист — сразу на экран.
                let order = ["AR", "EOM", "VK", "OV"].filter { sections.contains($0) }
                var sheets: [DSheet] = []
                var shownFirst = false
                for (index, section) in order.enumerated() {
                    sheets += DrawingExport.sheets(project: project, std: std, audience: audience, sections: [section], hidden: hidden)
                    if !shownFirst, let sheet = sheets.first {
                        shownFirst = true
                        let first = try DrawingExport.pdf([sheet], project: project, std: std, audience: audience, suffix: " (1)")
                        await progress.first(first, more: sheets.count > 1 || index < order.count - 1, token: token)
                    }
                }
                let full = try DrawingExport.pdf(sheets, project: project, std: std, audience: audience)
                return DrawingExport.Files(pdf: full, dxf: nil, ifc: nil, sheets: sheets.count)
            }.value
            guard !Task.isCancelled, progress.current(token) else { return }
            progress.full(result.pdf, token: token)
            files = result
        } catch {
            guard !Task.isCancelled, progress.current(token) else { return }
            progress.failed(token: token)
            self.error = "Не удалось собрать чертежи".tr + ": " + error.localizedDescription
        }
    }

    private func share(_ format: Format) {
        guard let files else { return }
        if format == .pdf { shareFile = SharedFile(url: files.pdf); return }
        let recipe = makeRecipe(), std = settings.resolvedStandard(), audience = audience, sections = sections, hidden = hiddenLayers()
        Task {
            do {
                let out = try await Task.detached(priority: .userInitiated) {
                    try DrawingExport.write(project: recipe.make(), std: std, audience: audience, sections: sections, hidden: hidden, dxf: format == .dxf, ifc: format == .ifc)
                }.value
                if let url = format == .dxf ? out.dxf : out.ifc { shareFile = SharedFile(url: url) }
            } catch { self.error = error.localizedDescription }
        }
    }

    /// «Отправить электрику» и др.: свой набор листов в PDF — в «Поделиться».
    private func send(_ target: DrawingAudience) {
        let recipe = makeRecipe(), std = settings.resolvedStandard()
        Task {
            do {
                let out = try await Task.detached(priority: .userInitiated) { try DrawingExport.write(project: recipe.make(), std: std, audience: target) }.value
                shareFile = SharedFile(url: out.pdf)
            } catch { self.error = error.localizedDescription }
        }
    }

    /// AirPrint без подгонки: лист А3 печатается 1:1, и масштаб 1:100 остаётся точным.
    private func printSheets() {
        guard let url = files?.pdf, UIPrintInteractionController.canPrint(url) else { return }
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

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        let pdf = SheetPDFView()
        pdf.translatesAutoresizingMaskIntoConstraints = false
        pdf.focusRect = focus
        let thumbs = PDFThumbnailView()
        thumbs.pdfView = pdf
        thumbs.layoutMode = .horizontal
        thumbs.thumbnailSize = CGSize(width: 64, height: 46)
        thumbs.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.7)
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
            thumbs.heightAnchor.constraint(equalToConstant: 64)
        ])
        context.coordinator.pdf = pdf
        context.coordinator.thumbs = thumbs
        context.coordinator.load(url, generation: generation)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.load(url, generation: generation) }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var pdf: SheetPDFView?
        weak var thumbs: PDFThumbnailView?
        private var loaded: URL?
        private var loadedGeneration = -1

        /// Тот же файл не перечитывается при каждом обновлении экрана; весь комплект той же сборки — дописывается.
        func load(_ url: URL, generation: Int) {
            guard url != loaded || generation != loadedGeneration, let pdf else { return }
            defer { loaded = url; loadedGeneration = generation }
            guard let next = PDFDocument(url: url) else { return }
            if generation == loadedGeneration, let current = pdf.document, next.pageCount > current.pageCount {
                for index in current.pageCount..<next.pageCount {
                    if let page = next.page(at: index) { current.insert(page, at: current.pageCount) }
                }
                // Миниатюры — заново по всем листам (лист и увеличение просмотра не меняются).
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
    private var fittedSize = CGSize.zero
    private var fitScale: CGFloat = 0
    private var didFocus = false
    /// Двойное касание и смахивание работают вместе с жестами PDFKit.
    private let gestureDelegate = SheetGestureDelegate()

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
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(sheetSwipe(_:)))
            swipe.direction = direction
            swipe.delegate = gestureDelegate
            addGestureRecognizer(swipe)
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
        if gesture.direction == .left, canGoToNextPage { goToNextPage(nil) }
        if gesture.direction == .right, canGoToPreviousPage { goToPreviousPage(nil) }
    }

}

/// Свои жесты листа распознаются вместе с жестами PDFKit (прокрутка, щипок).
final class SheetGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Настройки выгрузки: стандарт страны (авто или вручную), стадия и шифр для штампа.
struct DrawingSettingsSheet: View {
    @Binding var settings: DrawingExportSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Стандарт оформления", selection: $settings.standard) {
                        Text("Авто — по стране и языку").tag(DrawingStandardKind?.none)
                        ForEach(DrawingStandardKind.allCases) { kind in Text(kind.title.tr).tag(Optional(kind)) }
                    }
                } footer: {
                    Text("РФ и СНГ — ГОСТ Р 21.101 и СПДС; ЕС — ISO 128, 129, 7200; США — NCS и AIA; Китай — GB/T 50001.")
                }
                Section {
                    Picker("Стадия", selection: $settings.stage) {
                        Text("Не указывать").tag("")
                        Text("П — проектная").tag("П")
                        Text("Р — рабочая").tag("Р")
                    }
                    TextField("Шифр объекта (необязательно)", text: $settings.code)
                } footer: {
                    Text("Организация и исполнитель в штампе — из профиля коммерческого предложения. Пустые графы остаются пустыми.")
                }
            }
            .navigationTitle(Text("Оформление листов"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Text("Готово") } } }
        }
        .presentationDetents([.medium, .large])
    }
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

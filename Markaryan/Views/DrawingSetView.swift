import SwiftUI
import PDFKit
import UIKit

// MARK: - Просмотр чертежей: листы миниатюрами, набор «кому что надо», стандарт страны, разделы и слои;
// внизу — «Выгрузить PDF», «Печать» в масштабе 1:1 (AirPrint) и «Другие форматы» (DXF, IFC, листы одному мастеру).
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
    private let embedded: Bool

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
    /// Что сейчас собирается для выгрузки (DXF, IFC, листы мастеру); уже переведено. nil — ничего.
    @State private var preparing: String? = nil
    /// Короткое предупреждение под чипами (например, «Нужен хотя бы один раздел»); уже переведено.
    @State private var hint: String? = nil
    /// Почему не сработала выгрузка или печать — строка над кнопками внизу; уже переведено.
    @State private var exportNote: String? = nil

    /// `audience` — с какого набора открыть (из «Инженерных сетей» — «Прорабу и бригаде»).
    /// `embedded` — страницей (PlaceScreen): стек и «Назад» уже есть.
    init(source: DrawingSource, objectName: String, address: String = "", engineering: DrawingEngineeringInput? = nil,
         audience: DrawingAudience = .full, embedded: Bool = false) {
        self.embedded = embedded
        self.source = source
        self.objectName = objectName
        self.address = address
        self.engineering = engineering
        _audience = State(initialValue: audience)
    }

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
        SheetStack(on: !embedded) {
            VStack(spacing: 0) {
                controls
                ZStack {
                    if let shown = progress.shown {
                        // Не под нижнюю панель: миниатюры листов остаются видны над кнопками выгрузки.
                        DrawingPDFView(url: shown, generation: progress.generation)
                    }
                    if progress.waiting {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Собираем листы…").font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        .padding(20)
                        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    } else if let error {
                        Text(error).font(.subheadline).foregroundStyle(Theme.muted).padding(20)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { exportPanel }
            .background(MeshBackground(intensity: 0.6, drifting: false).ignoresSafeArea())
            .navigationTitle(Text("Чертежи"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Text("Готово") }
                    }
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
        VStack(alignment: .leading, spacing: 6) {
            groupTitle("Для кого комплект")
            audienceRow
            Text(Self.audienceDetail(audience).tr)
                .font(.footnote).foregroundStyle(Theme.muted)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
            groupTitle("Что показать на листах")
                .padding(.top, 4)
            contentRow
            statusLine
        }
        .padding(.vertical, 10)
    }

    /// Заголовок ряда чипов: что выбирает этот ряд.
    private func groupTitle(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
    }

    /// Наборы листов: кому отдаём комплект.
    private var audienceRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DrawingAudience.allCases) { item in
                    chip(Self.audienceName(item).tr, selected: audience == item) { audience = item }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// Оформление листов, разделы (вкл./выкл.) и «Скрыть лишнее».
    private var contentRow: some View {
        // Коды разделов — по стандарту листов (РФ АР/ЭОМ/ВК/ОВ, США и ISO A/E/P/M, КНР 建施/电施/水施/暖施),
        // название — на языке интерфейса и первым, код — после.
        let standard = settings.resolvedStandard()
        let standardTitle: String = "Оформление:".tr + " " + Self.standardName(standard.kind).tr
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { Haptics.tap(); showSettings = true } label: {
                    Label(standardTitle, systemImage: "globe")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(minHeight: 34)
                        .glassPanel(in: MaketPlate(), chip: true)
                }
                .accessibilityHint(Text("Рамка и подписи листа, стадия и шифр"))
                ForEach(["AR", "EOM", "VK", "OV"], id: \.self) { code in
                    chip(Self.sectionName(code).tr + " · " + standard.sectionCode(code), selected: sections.contains(code)) {
                        toggleSection(code)
                    }
                }
                layersMenu
            }
            .padding(.horizontal, 16)
        }
    }

    /// Слои: что скрыть на всех листах; у каждого пункта — показан он сейчас или скрыт.
    private var layersMenu: some View {
        let title: String = hiddenGroups.isEmpty ? "Скрыть лишнее".tr : String(format: "Скрыто: %lld".tr, hiddenGroups.count)
        return Menu {
            Section("Скрыть или показать на всех листах") {
                ForEach(DrawingLayerGroup.allCases) { group in
                    let off = hiddenGroups.contains(group)
                    Button {
                        if off { hiddenGroups.remove(group) } else { hiddenGroups.insert(group) }
                    } label: {
                        Label(group.title.tr + " — " + (off ? "скрыто" : "показано").tr, systemImage: off ? "eye.slash" : "eye")
                    }
                }
            }
        } label: {
            Label(title, systemImage: "eye.slash")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .glassPanel(in: MaketPlate(), chip: true)
        }
    }

    /// Строка под чипами: предупреждение, ход сборки или сколько листов.
    @ViewBuilder private var statusLine: some View {
        if let hint {
            Label(hint, systemImage: "exclamationmark.circle")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.warning).padding(.horizontal, 16)
        } else if progress.remaining {
            Label("Досчитываем остальные листы…", systemImage: "hourglass")
                .font(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, 16)
        } else if let files, files.sheets == 0 {
            Label("Листов нет — включите другой раздел", systemImage: "exclamationmark.circle")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.warning).padding(.horizontal, 16)
        } else if let files {
            Text(String(format: "Листов: %lld · листайте вбок или по миниатюрам снизу".tr, files.sheets))
                .font(.footnote).foregroundStyle(Theme.muted).lineLimit(2).padding(.horizontal, 16)
        }
    }

    /// Раздел вкл./выкл.; последний оставшийся не выключается — говорим почему.
    private func toggleSection(_ code: String) {
        if sections.contains(code) {
            guard sections.count > 1 else {
                flashHint("Нужен хотя бы один раздел".tr)
                return
            }
            sections.remove(code)
        } else {
            sections.insert(code)
        }
    }

    private func flashHint(_ text: String) {
        Haptics.warning()
        hint = text
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if hint == text { hint = nil }
        }
    }

    /// Название раздела (ключ каталога строк).
    static func sectionName(_ code: String) -> String {
        switch code {
        case "EOM": return "Электрика"
        case "VK": return "Вода и канализация"
        case "OV": return "Отопление и вентиляция"
        default: return "Планы и отделка"
        }
    }

    /// Короткое имя набора для чипа: кому комплект (ключ каталога строк). Полное имя набора остаётся в имени файла.
    static func audienceName(_ audience: DrawingAudience) -> String {
        switch audience {
        case .full: return "Полный комплект"
        case .client: return "Заказчику"
        case .foreman: return "Прорабу и бригаде"
        case .electrician: return "Электрику"
        case .plumber: return "Сантехнику"
        case .hvac: return "Отопление и вентиляция"
        case .tiler: return "Плиточнику"
        case .furniture: return "Мебельщику"
        case .permit: return "Для согласования"
        case .cad: return "Архитектору"
        }
    }

    /// Что внутри набора — строка под чипами (ключ каталога строк).
    static func audienceDetail(_ audience: DrawingAudience) -> String {
        switch audience {
        case .full: return "Все листы: планы, разрезы, отделка, электрика, вода и отопление"
        case .client: return "Дизайн‑проект: планы, мебель, полы, потолки, отделка и фасады"
        case .foreman: return "Для стройки: обмер, монтаж, плитка, отделка, электрика, вода и отопление"
        case .electrician: return "Только электрика: розетки, свет и щиток"
        case .plumber: return "Только вода и канализация"
        case .hvac: return "Только отопление и вентиляция"
        case .tiler: return "Раскладка плитки, полы, развёртки стен и отделка"
        case .furniture: return "Кухня и ниши: мебель с развёртками стен"
        case .permit: return "Перепланировка: обмер, что сносим и строим, план и разрез"
        case .cad: return "Все листы; файлы DXF и IFC — внизу, в «Других форматах»"
        }
    }

    /// Оформление листов коротко — для чипа (ключ каталога строк).
    static func standardName(_ kind: DrawingStandardKind) -> String {
        switch kind {
        case .spds: return "ГОСТ (Россия)"
        case .iso: return "ISO (Европа)"
        case .us: return "США (NCS)"
        case .gb: return "Китай (GB)"
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tap(); action() }) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .background { if selected { MaketPlate().fill(Theme.fill) } }
                .glassPanel(in: MaketPlate(), chip: true)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Выгрузка

    /// Шапка: то же, что на нижней панели, одним меню с подписью.
    private var exportMenu: some View {
        Menu {
            Button { share(.pdf) } label: { Label("Выгрузить PDF", systemImage: "arrow.down.doc") }
            Button { printSheets() } label: { Label("Печать", systemImage: "printer") }
            formatItems
        } label: {
            Text("Выгрузить").font(.body.weight(.semibold))
        }
        .disabled((files?.sheets ?? 0) == 0 || preparing != nil)
        .accessibilityLabel(Text("Выгрузить"))
    }

    /// DXF, IFC и листы одному мастеру — у каждого пункта строка «что это».
    @ViewBuilder private var formatItems: some View {
        Button { share(.dxf) } label: {
            Label("Чертёж для AutoCAD (DXF)", systemImage: "pencil.and.ruler")
            Text("файл для проектировщика; не просили — берите PDF")
        }
        Button { share(.ifc) } label: {
            Label("Модель для архитектора (IFC)", systemImage: "building.2")
            Text("бесплатно · стены, окна, двери, помещения")
        }
        Menu {
            ForEach([DrawingAudience.electrician, .plumber, .hvac, .tiler, .furniture, .foreman, .client, .permit]) { item in
                Button { send(item) } label: { Text(Self.audienceName(item).tr) }
            }
        } label: {
            Label("Отправить мастеру только его листы", systemImage: "paperplane")
        }
    }

    /// Нижняя панель: выгрузка всегда на виду, с подписями. Пока листы собираются — кнопки серые, и сказано почему.
    private var exportPanel: some View {
        let ready = (files?.sheets ?? 0) > 0 && preparing == nil
        return VStack(alignment: .leading, spacing: 8) {
            panelStatus
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    MaketButton(title: "Выгрузить PDF", icon: "arrow.down.doc", fill: true) { share(.pdf) }
                    MaketButton(title: "Печать", icon: "printer", primary: false) { printSheets() }
                }
                moreFormats.opacity(ready ? 1 : 0.5)
            }
            .disabled(!ready)
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            Theme.background.opacity(0.96)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 0.75) }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    /// Строка над кнопками: что собирается или почему не вышло.
    @ViewBuilder private var panelStatus: some View {
        if let preparing {
            Label(preparing, systemImage: "hourglass")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        } else if let exportNote {
            Label(exportNote, systemImage: "exclamationmark.circle")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        } else if files == nil, error != nil {
            // Сборка не вышла: кнопки приглушены — объясняем почему и что сделать.
            Label("Чертежи не собрались — выгружать пока нечего. Измените настройки листов или откройте экран заново.",
                  systemImage: "exclamationmark.triangle")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
        } else if files == nil && (progress.waiting || progress.remaining) {
            Label("Собираем листы…", systemImage: "hourglass")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
    }

    /// «Другие форматы»: капсула‑меню с подписью, что внутри.
    private var moreFormats: some View {
        Menu {
            formatItems
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "ellipsis.circle").font(.subheadline.weight(.bold)).accessibilityHidden(true)
                Text("Другие форматы").font(.subheadline.weight(.bold)).lineLimit(1)
                Text("DXF, IFC, листы мастеру").font(.footnote).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Theme.panelRaised, in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
            .contentShape(MaketPlate())
        }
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
        guard let files, preparing == nil else { return }
        exportNote = nil
        if format == .pdf { shareFile = SharedFile(url: files.pdf); return }
        // Пока файл собирается — строка «Готовим файл…» над кнопками, повторные нажатия не запускают сборку заново.
        preparing = (format == .dxf ? "Готовим файл DXF…" : "Готовим файл IFC…").tr
        let recipe = makeRecipe(), std = settings.resolvedStandard(), audience = audience, sections = sections, hidden = hiddenLayers()
        Task {
            do {
                let out = try await Task.detached(priority: .userInitiated) {
                    try DrawingExport.write(project: recipe.make(), std: std, audience: audience, sections: sections, hidden: hidden, dxf: format == .dxf, ifc: format == .ifc)
                }.value
                preparing = nil
                if let url = format == .dxf ? out.dxf : out.ifc { shareFile = SharedFile(url: url) }
            } catch {
                preparing = nil
                self.error = error.localizedDescription
            }
        }
    }

    /// «Отправить электрику» и др.: свой набор листов в PDF — в «Поделиться».
    private func send(_ target: DrawingAudience) {
        guard preparing == nil else { return }
        exportNote = nil
        preparing = "Готовим листы для мастера…".tr
        let recipe = makeRecipe(), std = settings.resolvedStandard()
        Task {
            do {
                let out = try await Task.detached(priority: .userInitiated) { try DrawingExport.write(project: recipe.make(), std: std, audience: target) }.value
                preparing = nil
                shareFile = SharedFile(url: out.pdf)
            } catch {
                preparing = nil
                self.error = error.localizedDescription
            }
        }
    }

    /// AirPrint без подгонки: лист А3 печатается 1:1, и масштаб 1:100 остаётся точным.
    private func printSheets() {
        guard let url = files?.pdf else { return }
        guard UIPrintInteractionController.canPrint(url) else {
            Haptics.warning()
            exportNote = "Печать недоступна: сохраните PDF и распечатайте с компьютера".tr
            return
        }
        exportNote = nil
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
            MaketForm {
                Section {
                    Picker("Стандарт оформления", selection: $settings.standard) {
                        Text("Авто — по стране и языку").tag(DrawingStandardKind?.none)
                        ForEach(DrawingStandardKind.allCases) { kind in Text(kind.title.tr).tag(Optional(kind)) }
                    }
                } footer: {
                    // Сначала — что делать обычному человеку, потом — какие стандарты стоят за вариантами.
                    Text("Если не уверены — оставьте «Авто»: рамка и подписи будут как принято в вашей стране.")
                        + Text(verbatim: "\n")
                        + Text("РФ и СНГ — ГОСТ Р 21.101 и СПДС; ЕС — ISO 128, 129, 7200; США — NCS и AIA; Китай — GB/T 50001.")
                }
                Section {
                    Picker("Стадия", selection: $settings.stage) {
                        Text("Не указывать").tag("")
                        Text("П — проектная").tag("П")
                        Text("Р — рабочая").tag("Р")
                    }
                    TextField("Шифр объекта (необязательно)", text: $settings.code)
                } footer: {
                    Text("Стадия и шифр нужны только для официального проекта — можно не заполнять.")
                        + Text(verbatim: "\n")
                        + Text("Организация и исполнитель в штампе — из профиля коммерческого предложения. Пустые графы остаются пустыми.")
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

extension DrawingRequest {
    /// Чертежи открытого объекта: квартира из нескольких комнат — одним комплектом (как «План PDF» квартиры), иначе —
    /// последняя правленая комната (как «Открыть чертежи» на странице комнаты). nil — в объекте ещё нет комнат.
    @MainActor static func forObject(_ store: AppStore) -> DrawingRequest? {
        let plans = store.floorPlans
        guard let first = plans.first else { return nil }
        let address = store.passport.address
        let engineering = DrawingExport.engineering(store)
        if let apartment = Apartment.group(plans).max(by: { $0.rooms.count < $1.rooms.count }), apartment.rooms.count > 1 {
            let name = apartment.name.tr
            // Несколько этажей — листы по этажам, а не все комнаты друг на друге.
            let source: DrawingSource = apartment.levels.count > 1 ? .apartment(apartment, house: store.objectKind == .house)
                : .layout(ApartmentLayout(apartment), name)
            return DrawingRequest(source: source, name: name, address: address, engineering: engineering)
        }
        let recent = plans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) } ?? first
        let name = [store.projectDisplayName, recent.name].filter { !$0.isEmpty }.joined(separator: ". ")
        return DrawingRequest(source: .room(recent, recent.proposals.last), name: name, address: address, engineering: engineering)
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

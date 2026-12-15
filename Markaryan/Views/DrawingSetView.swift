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
    @State private var building = false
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
                    if let files {
                        DrawingPDFView(url: files.pdf)
                            .ignoresSafeArea(edges: .bottom)
                    }
                    if building {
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
                    ForEach([("AR", "АР"), ("EOM", "ЭОМ"), ("VK", "ВК"), ("OV", "ОВ")], id: \.0) { code, title in
                        chip(title, selected: sections.contains(code)) {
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
            if let files {
                Text(String(format: "Листов: %lld · масштаб при печати 1:1".tr, files.sheets))
                    .font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 10)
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

    private func build() async {
        building = true
        error = nil
        let recipe = makeRecipe()
        let std = settings.resolvedStandard()
        let audience = audience, sections = sections, hidden = hiddenLayers()
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try DrawingExport.write(project: recipe.make(), std: std, audience: audience, sections: sections, hidden: hidden)
            }.value
            guard !Task.isCancelled else { return }
            files = result
        } catch {
            if !Task.isCancelled { self.error = "Не удалось собрать чертежи".tr + ": " + error.localizedDescription }
        }
        building = false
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

/// PDFKit: листы во весь экран, щипок до миллиметра, миниатюры листов снизу.
struct DrawingPDFView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        let pdf = PDFView()
        pdf.autoScales = true
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        pdf.backgroundColor = .clear
        pdf.minScaleFactor = 0.1
        pdf.maxScaleFactor = 40
        pdf.translatesAutoresizingMaskIntoConstraints = false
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
        context.coordinator.load(url)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.load(url) }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var pdf: PDFView?
        private var loaded: URL?
        /// Тот же файл не перечитывается при каждом обновлении экрана.
        func load(_ url: URL) {
            guard url != loaded else { return }
            loaded = url
            pdf?.document = PDFDocument(url: url)
        }
    }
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
    @State private var url: URL?

    var body: some View {
        ZStack {
            if let url { DrawingPDFView(url: url) } else { ProgressView() }
        }
        .background(MeshBackground(intensity: 0.6, drifting: false).ignoresSafeArea())
        .task(id: kind) {
            let kind = kind
            url = try? await Task.detached(priority: .userInitiated) { () throws -> URL in
                var info = DTitleInfo()
                info.object = DemoVilla.name
                info.stage = "Р"
                let std = DrawingExportSettings().resolvedStandard(country: "RU", language: "ru")
                let sheets = DrawingSet(std: std, project: DrawingProject(apartment: DemoVilla.apartment(), house: true, info: info)).sheets()
                let picked = sheets.filter { $0.kind == kind }.prefix(1)
                let out = ExportFiles.url("drw-\(kind).pdf")
                try DrawingPDFWriter(standard: std).data(Array(picked.isEmpty ? sheets.prefix(1) : picked)).write(to: out)
                return out
            }.value
        }
    }
}
#endif

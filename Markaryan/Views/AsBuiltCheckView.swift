import SwiftUI
import UIKit

// MARK: - «Сравнить с планом»
// План комнаты + скан после ремонта → где стены и проёмы разошлись: карта, итог, список. Разошлось — одно замечание приёмки этой
// комнаты. Расчёт — Core/AsBuiltCheck.swift, «Отчёт о замерах» — Views/AsBuiltActPDF.swift, комнаты полоской — `PlanCompareScreen`.

/// Пример: гостиная из демо‑квартиры и её «повторный скан» с отклонениями.
enum AsBuiltSamples {
    static let design: FloorPlan = {
        let base = DemoContent.apartment().rooms.first(where: { $0.name == "Гостиная" })
            ?? FloorPlan(name: "Гостиная", source: .lidar,
                         segments: AsBuiltSamples.box.indices.map {
                             PlanSegment(kind: .wall, start: AsBuiltSamples.box[$0], end: AsBuiltSamples.box[($0 + 1) % 4], height: 2.8)
                         } + [PlanSegment(kind: .door, start: PlanPoint(x: 6.5, y: 1.5), end: PlanPoint(x: 6.5, y: 2.4), height: 2.1),
                              PlanSegment(kind: .window, start: PlanPoint(x: 1.2, y: 0), end: PlanPoint(x: 4.8, y: 0), height: 1.6)],
                         objects: [], floorPolygon: AsBuiltSamples.box, ceilingHeight: 2.8, modelFilename: nil)
        return AsBuiltCheck.demoDesign(from: base)
    }()
    static let asBuilt: FloorPlan = AsBuiltCheck.demoAsBuilt(from: design)
    private static let box = [PlanPoint(x: 0, y: 0), PlanPoint(x: 6.5, y: 0), PlanPoint(x: 6.5, y: 5), PlanPoint(x: 0, y: 5)]
}

struct AsBuiltCheckView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let design: FloorPlan
    var isSample = false
    /// Какую комнату сравниваем: полоска комнат сверху; nil — комната одна, пришли из неё.
    private let room: Binding<UUID>?
    /// «Назад» у примера — к своей комнате, а не вон с экрана.
    private let back: (() -> Void)?
    private let example: (() -> Void)?
    @State private var asBuilt: FloorPlan?
    @State private var report: AsBuiltReport?
    @State private var tolerances = AsBuiltTolerances.standard
    @AppStorage("asBuiltTolerances") private var toleranceData = Data()
    @State private var selected: String?
    @State private var showTolerances = false
    @State private var showPicker = false
    @State private var scanning = false
    /// План поверх комнаты через камеру.
    @State private var overlaying = false
    @State private var knownPlans: Set<FloorPlan.ID> = []
    @State private var awaitingScan = false
    /// Скан, уже взятый как факт: его «открыть план» от RoomScanView гасим здесь.
    @State private var interceptID: FloorPlan.ID?
    @State private var makingAct = false
    /// Итог уже в приёмке — для этого скана.
    @State private var recorded: UUID?

    init(design: FloorPlan, asBuilt: FloorPlan? = nil, isSample: Bool = false, room: Binding<UUID>? = nil, back: (() -> Void)? = nil,
         example: (() -> Void)? = nil) {
        self.design = design
        self.isSample = isSample
        self.room = room
        self.back = back
        self.example = example
        _asBuilt = State(initialValue: asBuilt)
    }

    private var lidar: Bool { HouseScanRecorder.hasLiDAR }
    private var scans: [RoomAfterScan] { isSample ? [] : store.objectWorks.scans.filter { $0.roomID == design.id && $0.plan != nil } }
    /// Другие сохранённые планы — если готовую комнату сняли отдельно.
    private var others: [FloorPlan] { isSample ? [] : store.floorPlans.filter { $0.id != design.id } }
    private var place: AcceptancePlace { store.acceptancePlace(design.id) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let room { strip(room) }
                    if let report, asBuilt != nil { result(report, proxy: proxy) } else { sourceChooser }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .readableWidth()
            }
            .maketHeader {
                MaketTopBar(title: "Сравнить с планом".tr, subtitle: isSample ? "Пример".tr : design.name.tr, back: { (back ?? { dismiss() })() }) { menu }
            }
        }
        .screenBackground()
        .maketPinned { footer }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .sheet(isPresented: $showTolerances) {
            AsBuiltToleranceSheet(tolerances: $tolerances)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPicker) {
            AsBuiltPlanPicker(scans: scans.compactMap(\.plan), plans: others) { plan in
                showPicker = false
                asBuilt = AsBuiltCheck.prepareScan(plan)
            }
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: scanClosed) {
            RoomScanView().environmentObject(store)
        }
        .fullScreenCover(isPresented: $overlaying) { PlanOverlayView(design: design, report: report).environmentObject(store) }
        .onChange(of: store.planToOpen) { _, id in
            // Скан приёмки сам сохраняет план и просит открыть его — здесь он нужен как факт, а не как новый экран.
            guard let id else { return }
            if id == interceptID {
                swallowOpenRequest()
            } else if awaitingScan, !knownPlans.contains(id), let plan = store.floorPlans.first(where: { $0.id == id }) {
                interceptID = id
                adoptScan(plan)
                swallowOpenRequest()
            }
        }
        .onAppear {
            if let saved = try? JSONDecoder().decode(AsBuiltTolerances.self, from: toleranceData) { tolerances = saved.sanitized }
            recompute()
        }
        .onChange(of: tolerances) { _, value in
            toleranceData = (try? JSONEncoder().encode(value)) ?? Data()
            recompute()
        }
        .onChange(of: asBuilt?.id) { _, _ in
            selected = nil
            recompute()
        }
    }

    private func strip(_ room: Binding<UUID>) -> some View {
        PlaceStrip(selection: Binding(get: { room.wrappedValue }, set: { if let id = $0 { room.wrappedValue = id } }), whole: false)
    }

    @ViewBuilder private var menu: some View {
        Button { showTolerances = true } label: { Label("Насколько строго", systemImage: "slider.horizontal.3") }
        if report != nil, asBuilt != nil, !isSample {
            Button { asBuilt = nil } label: { Label("Выбрать другой скан", systemImage: "square.stack.3d.up") }
        }
        if let example { Button { example() } label: { Label("Посмотреть пример", systemImage: "sparkles") } }
    }

    // MARK: Жёлтая кнопка

    @ViewBuilder private var footer: some View {
        if isSample {
            PrimaryButton(title: store.floorPlans.isEmpty ? "Добавить комнату" : "Сравнить свою комнату", icon: store.floorPlans.isEmpty ? "plus" : "viewfinder") {
                if let back { back() } else { AppNavigator.shared.open(.addRoom) }
            }
        } else if let report, let asBuilt {
            if recorded == asBuilt.id {
                PrimaryButton(title: "Готово", icon: "checkmark") { dismiss() }
            } else {
                PrimaryButton(title: "Записать в приёмку", icon: "checkmark") { record(report, scan: asBuilt.id) }
            }
            MaketButton(title: "Отчёт о замерах (PDF)", icon: "doc.richtext", primary: false, fill: true) { makeAct(report) }.disabled(makingAct)
        } else {
            PrimaryButton(title: "Отсканировать комнату", icon: "viewfinder") { startScan() }.disabled(!lidar)
            if !lidar { MaketDisabledReason("Нужен iPhone Pro: он снимает комнату с точными размерами") }
        }
    }

    // MARK: Источник факта

    private var sourceChooser: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Комната готова? Снимите её ещё раз").font(.cardTitle).foregroundStyle(Theme.ink)
                // Двумя абзацами: в одном система мерила высоту с переносом «пла-ном», рисовала без него и обрезала конец.
                VStack(alignment: .leading, spacing: 0) {
                    Text("Сравним стены, двери, окна и высоту с планом.")
                    Text("Покажем, где и на сколько разошлось.")
                }
                .captionStyle()
                AsBuiltDeviationMap(design: design, report: nil, selected: nil).frame(height: 220)
                Label("Сканируйте при свете, мебель лучше вынести.", systemImage: "sun.max").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            if !isSample, CameraStage.isSupported { overlayRow }
            if !scans.isEmpty || !others.isEmpty || example != nil {
                MaketActionGroup {
                    ForEach(scans) { scan in scanRow(scan) }
                    if !others.isEmpty {
                        MaketActionRow(symbol: "square.stack.3d.up", title: "Взять сохранённый скан", detail: "если готовую комнату сняли отдельно",
                                       separator: example != nil) { showPicker = true }
                    }
                    if let example { MaketActionRow(symbol: "sparkles", title: "Посмотреть пример", detail: "как выглядит сравнение", action: example) }
                }
            }
        }
    }

    /// Скан не нужен: план ложится на комнату прямо в камере любого iPhone.
    private var overlayRow: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "camera.viewfinder", title: "План поверх комнаты", detail: "через камеру: зелёное сошлось, красное — нет", value: "бесплатно") { overlaying = true }
        }
    }

    private func scanRow(_ scan: RoomAfterScan) -> some View {
        let issues: String? = scan.issues.map { $0 == 0 ? "по плану".tr : String(format: "не по плану: %lld".tr, $0) }
        return MaketActionRow(symbol: "viewfinder", title: String(format: "Скан после ремонта, %@".tr, WorksWaiting.day(scan.date)), detail: issues ?? "ещё не сравнивали",
                              separator: true, clip: "scan") {
            guard let plan = scan.plan else { return }
            if scan.issues != nil { recorded = plan.id }
            asBuilt = AsBuiltCheck.prepareScan(plan)
        }
    }

    // MARK: Результат

    @ViewBuilder
    private func result(_ report: AsBuiltReport, proxy: ScrollViewProxy) -> some View {
        // Проём в допуске, а окно всё равно другого размера: это тоже главное.
        let changed = Set(BuiltImpact.list(design: design, report: report).filter { $0.verdict != .fits }.map(\.id)).subtracting(report.worst.map(\.id))
        AsBuiltSummaryCard(names: WallNames(design), report: report, orders: report.findings.filter { changed.contains($0.id) }, isSample: isSample)
        if !isSample, recorded != asBuilt?.id {
            Text(report.issues.isEmpty ? "Всё по плану: запишем это в приёмку комнаты.".tr : String(format: "Не по плану: %lld. Запишем одним замечанием с картой.".tr, report.issues.count))
                .captionStyle()
        }

        if !report.issues.isEmpty {
            let furniture = design.chosenProposal?.furniture ?? []
            BuiltImpactCard(list: BuiltImpact.list(design: design, report: report, furniture: furniture), hasDesign: !furniture.isEmpty)
        }
        if !isSample, CameraStage.isSupported { overlayRow }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Карта отклонений").font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                Text("Щипок — крупнее").font(.footnote).foregroundStyle(Theme.muted)
            }
            AsBuiltZoomableMap(design: design, report: report, selected: $selected)
                .frame(height: 340)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            AsBuiltLegend()
        }
        .padding(16)
        .softCard()
        .id("asBuiltMap")

        ForEach(AsBuiltGroup.allCases) { group in
            let items = report.findings(in: group)
            if !items.isEmpty {
                AsBuiltGroupCard(names: WallNames(design), group: group, findings: items, selected: selected) { finding in
                    Haptics.selection()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        selected = selected == finding.id ? nil : finding.id
                        proxy.scrollTo("asBuiltMap", anchor: .top)
                    }
                }
            }
        }

        MaketActionGroup {
            MaketActionRow(symbol: "square.and.arrow.up", title: "Отправить словами", detail: "короткий список — в мессенджер", separator: true) {
                ContactActions.share([AsBuiltText.summary(report, design: design)])
            }
            if !isSample {
                MaketActionRow(symbol: "viewfinder", title: "Снять ещё раз", detail: "после исправлений", disabledReason: lidar ? nil : "Нужен iPhone Pro",
                               separator: true) { startScan() }
                MaketActionRow(symbol: "square.stack.3d.up", title: "Другой скан", detail: "сравнить с другим сохранённым",
                               disabledReason: scans.count > 1 || !others.isEmpty ? nil : "Других сканов пока нет", separator: true) { showPicker = true }
            }
            MaketActionRow(symbol: "slider.horizontal.3", title: "Насколько строго", detail: "по строительным нормам; можно строже или мягче") { showTolerances = true }
        }

        Text(verbatim: AsBuiltText.toleranceLine(report.tolerances))
            .font(.footnote).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Что не по плану — одно замечание этой комнаты с картой; сошлось — отметка «по плану».
    private func record(_ report: AsBuiltReport, scan: UUID) {
        let names = WallNames(design)
        let lines = report.issues.map { AsBuiltText.title($0, names) + ": " + AsBuiltText.value($0) }
        let map = AsBuiltActPDF.mapImage(design: design, report: report)
        let remark = store.addPlanCheck(lines, compared: report.findings.count, photo: map, in: place, scan: scan)
        recorded = scan
        Haptics.success()
        guard let remark else { return }
        UndoCenter.shared.saved(String(format: "Замечание %lld записано".tr, remark.number), button: "Открыть") { AppNavigator.shared.open(.remark(remark.id)) }
    }

    // MARK: Действия

    private func recompute() {
        guard let asBuilt else { report = nil; return }
        report = AsBuiltCheck.compare(design: design, asBuilt: asBuilt, tolerances: tolerances)
    }

    private func startScan() {
        Haptics.tap()
        knownPlans = Set(store.floorPlans.map(\.id))
        awaitingScan = true
        scanning = true
    }

    /// Скан закрыт: новый план (если сохранён) сразу берём как факт; просьбу RoomScanView «открыть план»,
    /// которая придёт чуть позже, гасим ещё пару секунд. Закрыли без сохранения — просто остаёмся на экране.
    private func scanClosed() {
        guard awaitingScan else { return }
        if let plan = store.floorPlans.first(where: { !knownPlans.contains($0.id) }) {
            interceptID = plan.id
            if store.planToOpen == plan.id { swallowOpenRequest() }
            adoptScan(plan)
            let adopted = plan.id
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                if interceptID == adopted { interceptID = nil }
            }
        } else {
            awaitingScan = false
        }
    }

    /// Комната — факт для этой проверки: просьбу её открыть снимаем, пока мост в RootView её не забрал.
    private func swallowOpenRequest() { store.planToOpen = nil }

    private func adoptScan(_ plan: FloorPlan) {
        awaitingScan = false
        Haptics.success()
        // Скан готовой комнаты живёт внутри неё, а не отдельной комнатой объекта.
        asBuilt = AsBuiltCheck.prepareScan(store.keepAfterScan(plan, of: design))
    }

    private func makeAct(_ report: AsBuiltReport) {
        guard !makingAct else { return }
        makingAct = true
        let scanName = asBuilt?.name
        Task { @MainActor in
            // Дать кнопке посереть до отрисовки PDF.
            try? await Task.sleep(for: .milliseconds(30))
            let map = AsBuiltActPDF.mapImage(design: design, report: report)
            let url = AsBuiltActPDF.make(report: report, design: design, asBuiltName: scanName, map: map)
            makingAct = false
            if let url { ContactActions.share([url]) } else { HelperCenter.shared.failed(ActFileError.noSpace) }
        }
    }
}

// MARK: - Итог

private struct AsBuiltSummaryCard: View {
    let names: WallNames
    let report: AsBuiltReport
    /// Проёмы в допуске, но окно или дверь заказывать другого размера.
    let orders: [AsBuiltFinding]
    let isSample: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Theme.panelRaised, lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: CGFloat(report.score) / 100)
                        .stroke(AsBuiltPalette.verdict(report.verdict), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text(verbatim: "\(report.score)").font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink)
                        Text("из 100").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 6) {
                    if isSample { StatusTag("Пример", kind: .info, icon: "sparkles") }
                    Text(report.verdict.title.tr)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AsBuiltPalette.verdict(report.verdict))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(AsBuiltText.alignmentNote(report.alignment))
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                countChip(report.okCount, "в допуске", AsBuiltPalette.ok)
                countChip(report.warnCount, "замечания", AsBuiltPalette.warn)
                countChip(report.failCount, "исправить", AsBuiltPalette.fail)
            }
            if !report.alignment.reliable {
                Label("Скан плохо совпал с проектом — возможно, это другая комната или скан неполный.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            if !report.worst.isEmpty || !orders.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Главное").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    ForEach(report.worst + orders) { finding in
                        let color = finding.status == .ok ? AsBuiltPalette.warn : AsBuiltPalette.status(finding.status)
                        HStack(spacing: 8) {
                            Circle().fill(color).frame(width: 8, height: 8)
                            Text(verbatim: AsBuiltText.title(finding, names)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(verbatim: AsBuiltText.value(finding)).font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(color)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
    }

    private func countChip(_ count: Int, _ title: LocalizedStringKey, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: "\(count)").font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(title).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Список

private struct AsBuiltGroupCard: View {
    let names: WallNames
    let group: AsBuiltGroup
    let findings: [AsBuiltFinding]
    let selected: String?
    let onTap: (AsBuiltFinding) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(group.title.tr).font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                let worst = findings.map(\.status).max() ?? .ok
                StatusTag(worst.title, kind: worst == .ok ? .success : (worst == .warn ? .warning : .danger))
            }
            .padding(.bottom, 8)
            ForEach(Array(findings.enumerated()), id: \.element.id) { index, finding in
                if index > 0 { Divider().overlay(Theme.hairline) }
                Button { onTap(finding) } label: { row(finding) }
                    .buttonStyle(.plain)
            }
        }
        .padding(14)
        .panelCard()
    }

    private func row(_ finding: AsBuiltFinding) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: finding.status == .ok ? "checkmark.circle.fill" : (finding.status == .warn ? "exclamationmark.circle.fill" : "xmark.octagon.fill"))
                .foregroundStyle(AsBuiltPalette.status(finding.status))
                .font(.subheadline)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: AsBuiltText.title(finding, names)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                let detail = AsBuiltText.detail(finding)
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(verbatim: AsBuiltText.value(finding))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(finding.status == .ok ? Theme.inkSecondary : AsBuiltPalette.status(finding.status))
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(selected == finding.id ? Theme.accentTint : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }
}

// MARK: - Карта

/// Карта с масштабом щипком и сдвигом; двойное касание — вернуть.
private struct AsBuiltZoomableMap: View {
    let design: FloorPlan
    let report: AsBuiltReport
    @Binding var selected: String?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        AsBuiltDeviationMap(design: design, report: report, selected: selected, zoom: scale)
            .scaleEffect(scale)
            .offset(offset)
            .background(Theme.panel)
            .contentShape(Rectangle())
            .gesture(
                MagnifyGesture()
                    .onChanged { value in scale = min(5, max(1, lastScale * value.magnification)) }
                    .onEnded { _ in
                        lastScale = scale
                        if scale <= 1.01 { withAnimation(.spring) { offset = .zero; lastOffset = .zero } }
                    }
                    .simultaneously(with:
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                guard scale > 1.01 else { return }
                                offset = CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height)
                            }
                            .onEnded { _ in lastOffset = offset }
                    )
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if scale > 1.01 {
                    Text(verbatim: "×\(AsBuiltText.number(Double(scale), 1))")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Theme.panelRaised, in: MaketPlate())
                        .padding(8)
                }
            }
    }
}

/// Карта отклонений: проект — серый пунктир, факт — сплошные линии цвета статуса, подписи ±мм.
/// Используется и на экране, и для картинки в акте.
struct AsBuiltDeviationMap: View {
    let design: FloorPlan
    let report: AsBuiltReport?
    let selected: String?
    /// Масштаб щипка — подписи остаются того же размера на экране.
    var zoom: CGFloat = 1

    var body: some View {
        Canvas { context, size in
            draw(&context, size: size)
        }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let b = design.bounds
        let pad: CGFloat = 34
        let w = max(b.maxX - b.minX, 0.5), h = max(b.maxY - b.minY, 0.5)
        let k = min((size.width - 2 * pad) / CGFloat(w), (size.height - 2 * pad) / CGFloat(h))
        let ox = (size.width - CGFloat(w) * k) / 2, oy = (size.height - CGFloat(h) * k) / 2
        func p(_ q: PlanPoint) -> CGPoint { CGPoint(x: ox + CGFloat(q.x - b.minX) * k, y: oy + CGFloat(q.y - b.minY) * k) }
        let z = max(zoom, 1)
        let thin = 1.4 / z
        let dash: [CGFloat] = [5 / z, 4 / z]
        let grey = Color(red: 0.62, green: 0.64, blue: 0.68)

        // Пол проекта.
        let outline = design.floorPolygon.count >= 3 ? design.floorPolygon : []
        if !outline.isEmpty {
            var floor = Path()
            floor.addLines(outline.map(p))
            floor.closeSubpath()
            context.fill(floor, with: .color(Theme.panelRaised.opacity(0.7)))
        }
        // Стены проекта.
        var walls = Path()
        for wall in design.walls { walls.move(to: p(wall.start)); walls.addLine(to: p(wall.end)) }
        if design.walls.isEmpty, !outline.isEmpty { walls.addLines(outline.map(p)); walls.closeSubpath() }
        context.stroke(walls, with: .color(grey), style: StrokeStyle(lineWidth: 2 / z, lineCap: .round, dash: dash))
        for opening in design.segments where opening.kind != .wall {
            var path = Path()
            path.move(to: p(opening.start)); path.addLine(to: p(opening.end))
            context.stroke(path, with: .color(grey.opacity(0.8)), style: StrokeStyle(lineWidth: 5 / z, lineCap: .butt, dash: dash))
        }
        for column in design.columns {
            var path = Path()
            path.addLines(column.footprint.map(p)); path.closeSubpath()
            context.stroke(path, with: .color(grey), style: StrokeStyle(lineWidth: thin, dash: dash))
        }
        guard let report else { return }

        // Факт: стены без пункта (лишние куски) — тонко.
        var built = Path()
        for wall in report.aligned.walls { built.move(to: p(wall.start)); built.addLine(to: p(wall.end)) }
        context.stroke(built, with: .color(Theme.ink.opacity(0.25)), lineWidth: thin)

        let ordered = report.findings.sorted { a, b in (a.id == selected ? 1 : 0, a.status.rawValue) < (b.id == selected ? 1 : 0, b.status.rawValue) }
        for finding in ordered {
            let color = AsBuiltPalette.status(finding.status)
            let isSelected = finding.id == selected
            switch finding.group {
            case .walls, .openings:
                let shape = finding.isMissing ? finding.designShape : finding.actualShape
                guard shape.count >= 2 else { continue }
                var path = Path()
                path.move(to: p(shape[0])); path.addLine(to: p(shape[1]))
                let width: CGFloat = (finding.group == .walls ? 4 : 6) / z
                if isSelected { context.stroke(path, with: .color(Theme.fill.opacity(0.7)), style: StrokeStyle(lineWidth: width + 10 / z, lineCap: .round)) }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: finding.group == .walls ? .round : .butt,
                                                                               dash: finding.isMissing ? dash : []))
            case .columns:
                let shape = finding.isMissing ? finding.designShape : finding.actualShape
                guard shape.count >= 3 else { continue }
                var path = Path()
                path.addLines(shape.map(p)); path.closeSubpath()
                if isSelected { context.stroke(path, with: .color(Theme.fill.opacity(0.7)), lineWidth: 8 / z) }
                if finding.isMissing {
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2 / z, dash: dash))
                } else {
                    context.fill(path, with: .color(color.opacity(0.35)))
                    context.stroke(path, with: .color(color), lineWidth: 1.5 / z)
                }
            case .corners:
                guard finding.status != .ok || isSelected, let corner = finding.designShape.first else { continue }
                let c = p(corner), r = (isSelected ? 8 : 6) / z
                context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
            case .height, .area:
                continue
            }
        }

        // Подписи: отклонения и выбранный пункт.
        for finding in ordered where (finding.status != .ok || finding.id == selected) && finding.group != .area {
            let anchor = p(finding.anchor)
            var at = anchor
            if let outward = finding.outward {
                at = CGPoint(x: anchor.x + CGFloat(outward.x) * 18 / z, y: anchor.y + CGFloat(outward.y) * 18 / z)
            } else if finding.group == .height {
                at = CGPoint(x: anchor.x, y: anchor.y)
            }
            let color = AsBuiltPalette.status(finding.status)
            let label = finding.group == .height ? "↕ " + AsBuiltText.value(finding) : AsBuiltText.value(finding)
            let text = context.resolve(Text(verbatim: label).font(.system(size: 11 / z, weight: .semibold).monospacedDigit())
                .foregroundColor(finding.id == selected ? Theme.onAccent : Theme.onStatus))
            let measured = text.measure(in: CGSize(width: 400, height: 100))
            // Подпись у стены с краю не выходит за рисунок: «+26 мм» обрезалась до «26 мм».
            let halfWidth = measured.width / 2 + 6 / z, halfHeight = measured.height / 2 + 3.5 / z
            at.x = min(max(at.x, halfWidth), max(halfWidth, size.width - halfWidth))
            at.y = min(max(at.y, halfHeight), max(halfHeight, size.height - halfHeight))
            let box = CGRect(x: at.x - measured.width / 2 - 5 / z, y: at.y - measured.height / 2 - 2.5 / z,
                             width: measured.width + 10 / z, height: measured.height + 5 / z)
            context.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(finding.id == selected ? Theme.fill : color))
            context.draw(text, at: at)
        }
    }
}

private struct AsBuiltLegend: View {
    var body: some View {
        HStack(spacing: 12) {
            item(dashed: true, color: Color(red: 0.62, green: 0.64, blue: 0.68), "Проект")
            item(dashed: false, color: AsBuiltPalette.ok, "В допуске")
            item(dashed: false, color: AsBuiltPalette.warn, "Замечание")
            item(dashed: false, color: AsBuiltPalette.fail, "Исправить")
        }
        .font(.footnote)
        .foregroundStyle(Theme.muted)
    }

    private func item(dashed: Bool, color: Color, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height / 2)); path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: dashed ? [3, 3] : []))
            }
            .frame(width: 16, height: 6)
            Text(title).lineLimit(1)
        }
    }
}

// MARK: - Допуски

private struct AsBuiltToleranceSheet: View {
    @Binding var tolerances: AsBuiltTolerances
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    stepper("Стены, мм на 2 м", value: $tolerances.wallPer2m, range: 2...50, step: 1)
                    stepper("Стены, не больше, мм", value: $tolerances.wallMax, range: 5...100, step: 1)
                    stepper("Проёмы, мм", value: $tolerances.opening, range: 2...60, step: 1)
                    stepper("Колонны, мм", value: $tolerances.column, range: 2...60, step: 1)
                    stepper("Углы, градусы", value: $tolerances.angle, range: 0.1...3, step: 0.1, digits: 1)
                    stepper("Высота потолка, мм", value: $tolerances.height, range: 5...100, step: 1)
                    stepper("Площадь, проценты", value: $tolerances.area, range: 0.2...5, step: 0.1, digits: 1)
                } footer: {
                    Text("По умолчанию — строительные нормы для чистовой отделки.")
                }
                Section {
                    stepper("Замечание — до превышения в", value: $tolerances.remarkFactor, range: 1...3, step: 0.1, digits: 1, suffix: "×")
                } footer: {
                    Text("Чуть больше допуска — замечание, намного больше — исправить.")
                }
                Section {
                    Button("Вернуть по умолчанию") { Haptics.tap(); tolerances = .standard }
                        .disabled(tolerances == .standard)
                }
            }
            .pageTitle("Допуски")
            .windowBar { dismiss() }
        }
    }

    private func stepper(_ title: LocalizedStringKey, value: Binding<Double>, range: ClosedRange<Double>, step: Double, digits: Int = 0, suffix: String = "") -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title).foregroundStyle(Theme.ink)
                Spacer()
                Text(verbatim: "±" + AsBuiltText.number(value.wrappedValue, digits) + suffix)
                    .monospacedDigit().foregroundStyle(Theme.accent)
            }
        }
    }
}

// MARK: - Выбор плана

private struct AsBuiltPlanPicker: View {
    /// Сканы этой комнаты после ремонта — первыми.
    let scans: [FloorPlan]
    let plans: [FloorPlan]
    let onPick: (FloorPlan) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MaketList {
                if plans.isEmpty && scans.isEmpty {
                    Text("Других планов пока нет — отсканируйте комнату.").foregroundStyle(Theme.muted)
                }
                if !scans.isEmpty {
                    Section("Сканы после ремонта") {
                        ForEach(scans) { plan in Button { Haptics.tap(); onPick(plan) } label: { AsBuiltPlanRow(plan: plan) } }
                    }
                }
                Section {
                    ForEach(plans) { plan in
                        Button { Haptics.tap(); onPick(plan) } label: { AsBuiltPlanRow(plan: plan) }
                    }
                } footer: {
                    Text("Выберите скан готовой комнаты — его сравним с проектом.")
                }
            }
            .pageTitle("Скан готовой комнаты")
            .windowBar("Отмена") { dismiss() }
        }
    }
}

private struct AsBuiltPlanRow: View {
    let plan: FloorPlan

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: plan.source == .lidar ? "viewfinder" : "square.dashed")
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: plan.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: Units.area(plan.area) + " · " + (plan.editedAt ?? plan.createdAt).formatted(date: .abbreviated, time: .omitted))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }
}

// MARK: - Цвета и тексты

enum AsBuiltPalette {
    static let ok = Theme.success
    static let warn = Theme.adaptive(Theme.hex(0x9A5B00), Theme.hex(0xFFC24D))
    static let fail = Theme.danger

    static func status(_ status: AsBuiltStatus) -> Color {
        switch status {
        case .ok: return ok
        case .warn: return warn
        case .fail: return fail
        }
    }

    static func verdict(_ verdict: AsBuiltVerdict) -> Color {
        switch verdict {
        case .accepted: return ok
        case .remarks: return warn
        case .rework: return fail
        }
    }

    /// Для акта: бумага белая и вечером — цвета всегда дневные.
    static func uiStatus(_ status: AsBuiltStatus) -> UIColor {
        UIColor(self.status(status)).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    }
}

/// Названия, значения и пояснения пунктов — для экрана, акта и текста «Поделиться».
enum AsBuiltText {
    static func number(_ value: Double, _ digits: Int) -> String {
        NumberText.string(value, min: digits, max: digits, locale: .current)
    }

    static func signed(_ value: Double, _ digits: Int = 0) -> String {
        let rounded = digits == 0 ? value.rounded() : value
        let text = number(abs(rounded), digits)
        if abs(rounded) < pow(10, Double(-digits)) / 2 { return number(0, digits) }
        return (rounded > 0 ? "+" : "−") + text
    }

    /// Отклонение со знаком: «+12 мм» или «+0.472″».
    static func mm(_ value: Double) -> String {
        let size = value.rounded()
        return (size == 0 ? "" : size > 0 ? "+" : "−") + AcceptanceUnits.text(abs(size))
    }

    /// `names` — стены зовём буквами, как на чертеже этой комнаты.
    static func title(_ f: AsBuiltFinding, _ names: WallNames) -> String {
        switch f.kind {
        case .wall: return names.name(f.number)
        case .wallMissing: return names.name(f.number) + " — " + "нет в скане".tr
        case .wallExtra: return String(format: "Лишняя стена %d".tr, f.number)
        case .corner:
            if let other = f.wall { return String(format: "Угол стен %@ и %@".tr, names.mark(f.number), names.mark(other)) }
            return String(format: "Угол %d".tr, f.number)
        case .opening, .openingKind, .openingMissing, .openingExtra:
            let name = String(format: (f.isDoor ? "Дверь %d" : "Окно %d").tr, f.number)
            switch f.kind {
            case .openingMissing: return name + " — " + "нет в скане".tr
            case .openingExtra: return name + " — " + "нет в проекте".tr
            case .openingKind: return name + " — " + "другой тип проёма".tr
            default: return name
            }
        case .column, .columnMissing, .columnExtra:
            let name = String(format: (f.isPilaster ? "Пилон %d" : "Колонна %d").tr, f.number)
            switch f.kind {
            case .columnMissing: return name + " — " + "нет в скане".tr
            case .columnExtra: return name + " — " + "нет в проекте".tr
            default: return name
            }
        case .ceiling: return "Высота потолка".tr
        case .area: return "Площадь пола".tr
        }
    }

    static func value(_ f: AsBuiltFinding) -> String {
        if f.isMissing { return "нет".tr }
        if f.isExtra { return "лишнее".tr }
        if f.kind == .openingKind { return "тип".tr }
        switch f.unit {
        case .mm: return mm(f.value)
        case .degrees: return signed(f.value, 1) + "°"
        case .percent: return signed(f.value, 1) + " %"
        }
    }

    static func detail(_ f: AsBuiltFinding) -> String {
        var parts: [String] = []
        switch f.kind {
        case .wall:
            if let d = f.design, let a = f.actual { parts.append(String(format: "длина %@ → %@".tr, Units.length(d), Units.length(a))) }
            if f.offsets.count == 2 { parts.append(String(format: "у начала %@, у конца %@".tr, mm(f.offsets[0]), mm(f.offsets[1]))) }
        case .corner:
            if let d = f.design, let a = f.actual { parts.append(String(format: "проект %@°, факт %@°".tr, number(d, 1), number(a, 1))) }
        case .opening:
            if let s = f.alongShift, abs(s) >= 0.5 { parts.append(String(format: "сдвиг %@".tr, mm(s))) }
            if let s = f.widthDelta, abs(s) >= 0.5 { parts.append(String(format: "ширина %@".tr, mm(s))) }
            if let s = f.heightDelta, abs(s) >= 0.5 { parts.append(String(format: "высота %@".tr, mm(s))) }
            if let s = f.sillDelta, abs(s) >= 0.5 { parts.append(String(format: "низ %@".tr, mm(s))) }
        case .column:
            if let s = f.shift { parts.append(String(format: "сдвиг %@".tr, AcceptanceUnits.text(s.rounded()))) }
            if let s = f.widthDelta, abs(s) >= 0.5 { parts.append(String(format: "размер %@".tr, mm(s))) }
        case .ceiling:
            if let d = f.design, let a = f.actual { parts.append(String(format: "проект %@, факт %@".tr, Units.length(d), Units.length(a, digits: 3))) }
        case .area:
            if let d = f.design, let a = f.actual { parts.append(String(format: "проект %@, факт %@".tr, Units.area(d, digits: 2), Units.area(a, digits: 2))) }
        case .wallMissing, .openingMissing, .columnMissing:
            parts.append("в скане не найдено".tr)
        case .wallExtra, .openingExtra, .columnExtra:
            parts.append("есть в скане, в проекте нет".tr)
        case .openingKind:
            parts.append("в скане другой тип проёма".tr)
        }
        if !f.isMissing, !f.isExtra, f.kind != .openingKind {
            let size = f.unit == .mm ? AcceptanceUnits.text(f.tolerance) : number(f.tolerance, 1) + (f.unit == .degrees ? "°" : " %")
            parts.append(String(format: "допуск ±%@".tr, size))
        }
        return parts.joined(separator: " · ")
    }

    static func toleranceLine(_ t: AsBuiltTolerances) -> String {
        String(format: "Допуски: стены ±%@ на 2 м (не больше ±%@), проёмы ±%@, колонны ±%@, углы ±%@°, высота ±%@, площадь ±%@ %%.".tr,
               AcceptanceUnits.text(t.wallPer2m), AcceptanceUnits.text(t.wallMax), AcceptanceUnits.text(t.opening), AcceptanceUnits.text(t.column),
               number(t.angle, 1), AcceptanceUnits.text(t.height), number(t.area, 1))
    }

    static func alignmentNote(_ alignment: AsBuiltAlignment) -> String {
        String(format: "Скан совмещён с проектом по %d%% стен, точность совмещения %@".tr,
               Int((alignment.matchedWalls * 100).rounded()), AcceptanceUnits.text((alignment.rms * 1000).rounded()))
    }

    static func summary(_ report: AsBuiltReport, design: FloorPlan) -> String {
        var lines = [String(format: "Сравнение с планом: %@".tr, design.name),
                     report.verdict.title.tr + " — " + String(format: "%d из 100".tr, report.score),
                     String(format: "В допуске: %d, замечаний: %d, исправить: %d".tr, report.okCount, report.warnCount, report.failCount)]
        if !report.issues.isEmpty {
            lines.append("")
            let names = WallNames(design)
            for f in report.issues.sorted(by: { $0.status > $1.status }) {
                let what = title(f, names) + ": " + value(f)
                lines.append("• " + what + " (" + f.status.title.tr + ")")
            }
        }
        lines.append("")
        lines.append(Brand.shareFooter)
        return lines.joined(separator: "\n")
    }
}

/// Системный лист «Поделиться» для файла акта.

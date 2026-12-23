import SwiftUI
import UIKit

// MARK: - Приёмка по LiDAR: экран
// Проект (нарисованный план) + повторный скан готовой комнаты → карта отклонений, итог, список и акт приёмки.
// Расчёт — Core/AsBuiltCheck.swift; акт — Views/AsBuiltActPDF.swift.

/// Вход из витрины и каталога: выбрать проект (план) и перейти к приёмке. Без своих планов — пример.
struct AsBuiltCheckHubView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Group {
            if store.floorPlans.isEmpty {
                AsBuiltCheckView(design: AsBuiltSamples.design, asBuilt: AsBuiltSamples.asBuilt, isSample: true)
            } else {
                MaketList {
                    Section {
                        ForEach(store.floorPlans) { plan in
                            NavigationLink { AsBuiltCheckView(design: plan) } label: { AsBuiltPlanRow(plan: plan) }
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Какой план считать проектом?")
                            Text("Выберите, какой комната должна быть по плану")
                                .font(.footnote).foregroundStyle(Theme.muted).textCase(nil)
                        }
                    } footer: {
                        Text("Потом отсканируйте готовую комнату — сравним с проектом по нормам СП.")
                    }
                    Section {
                        NavigationLink {
                            AsBuiltCheckView(design: AsBuiltSamples.design, asBuilt: AsBuiltSamples.asBuilt, isSample: true)
                        } label: {
                            Label("Посмотреть пример приёмки", systemImage: "sparkles")
                        }
                    }
                }
            }
        }
        .navigationTitle("Приёмка по LiDAR")
        .navigationBarTitleDisplayMode(.inline)
    }
}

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
    let design: FloorPlan
    var isSample = false
    @State private var asBuilt: FloorPlan?
    @State private var report: AsBuiltReport?
    @State private var tolerances = AsBuiltTolerances.standard
    @AppStorage("asBuiltTolerances") private var toleranceData = Data()
    @State private var selected: String?
    @State private var showTolerances = false
    @State private var showPicker = false
    @State private var scanning = false
    @State private var knownPlans: Set<FloorPlan.ID> = []
    @State private var awaitingScan = false
    /// Скан, уже взятый как факт: его «открыть план» от RoomScanView гасим здесь.
    @State private var interceptID: FloorPlan.ID?
    @State private var tabBeforeScan = 0
    @State private var actFile: AsBuiltActFile?
    @State private var makingAct = false
    @State private var actError = false

    init(design: FloorPlan, asBuilt: FloorPlan? = nil, isSample: Bool = false) {
        self.design = design
        self.isSample = isSample
        _asBuilt = State(initialValue: asBuilt)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let report, asBuilt != nil {
                        result(report, proxy: proxy)
                    } else {
                        sourceChooser
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .background { MeshBackground() }
        .navigationTitle("Приёмка по LiDAR")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Вместо «…»: одна подписанная кнопка; «Отсканировать заново» и «Другой план» — строками под результатом.
            ToolbarItem(placement: .topBarTrailing) {
                Button { Haptics.tap(); showTolerances = true } label: {
                    Label("Допуски", systemImage: "slider.horizontal.3")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(minHeight: 44)
                }
            }
        }
        .sheet(isPresented: $showTolerances) {
            AsBuiltToleranceSheet(tolerances: $tolerances)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPicker) {
            AsBuiltPlanPicker(plans: store.floorPlans.filter { $0.id != design.id }) { plan in
                showPicker = false
                asBuilt = AsBuiltCheck.prepareScan(plan)
            }
            .presentationDetents([.medium, .large])
        }
        .alert("Не удалось сохранить акт", isPresented: $actError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Проверьте свободное место на устройстве и попробуйте ещё раз.")
        }
        .sheet(item: $actFile) { file in
            AsBuiltActivitySheet(items: [file.url]).ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: scanClosed) {
            RoomScanView().environmentObject(store)
        }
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

    // MARK: Источник факта

    private var sourceChooser: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 48, height: 48)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Приёмка готовой комнаты").font(.headline).foregroundStyle(Theme.ink)
                        Text(verbatim: design.name).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                Text("Отсканируйте комнату после ремонта — сравним с проектом: стены, углы, проёмы, колонны, высоту и площадь. Отклонения покажем на плане и соберём акт приёмки.")
                    .font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelCard()

            StepsBar(steps: ["Проект", "Скан готовой комнаты", "Отклонения и акт"], current: 1,
                     hint: "отсканируйте комнату после ремонта или возьмите уже сохранённый скан")

            AsBuiltDeviationMap(design: design, report: nil, selected: nil)
                .frame(height: 240)
                .padding(10)
                .panelCard()
                .overlay(alignment: .topLeading) {
                    StatusTag("Проект", kind: .neutral, icon: "square.dashed").padding(18)
                }

            PrimaryButton(title: "Отсканировать сейчас", icon: "viewfinder") { startScan() }
            Button { Haptics.tap(); showPicker = true } label: {
                SecondaryActionLabel(title: "Взять сохранённый скан", icon: "square.stack.3d.up")
            }
            .buttonStyle(.plain)
            .maketDisabled(store.floorPlans.filter { $0.id != design.id }.isEmpty
                           ? "Других сохранённых планов нет — отсканируйте комнату кнопкой выше" : nil)

            VStack(alignment: .leading, spacing: 6) {
                asBuiltHint("iphone.gen3", "Нужен iPhone или iPad Pro с LiDAR.")
                asBuiltHint("sun.max", "Сканируйте при свете, мебель лучше вынести.")
                asBuiltHint("ruler", "Допуски по умолчанию — по СП 71.13330; их можно изменить.")
            }
            .padding(.top, 4)
        }
    }

    private func asBuiltHint(_ icon: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text).font(.footnote).foregroundStyle(Theme.muted) } icon: {
            Image(systemName: icon).font(.footnote).foregroundStyle(Theme.accent)
        }
    }

    // MARK: Результат

    @ViewBuilder
    private func result(_ report: AsBuiltReport, proxy: ScrollViewProxy) -> some View {
        AsBuiltSummaryCard(report: report, isSample: isSample)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Карта отклонений").font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                Text("Щипок — масштаб").font(.footnote).foregroundStyle(Theme.faint)
            }
            AsBuiltZoomableMap(design: design, report: report, selected: $selected)
                .frame(height: 340)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            AsBuiltLegend()
        }
        .padding(14)
        .panelCard()
        .id("asBuiltMap")

        VStack(alignment: .leading, spacing: 8) {
            Button { makeAct(report) } label: {
                HStack(spacing: 8) {
                    if makingAct { ProgressView().tint(Theme.onAccent) } else { Image(systemName: "doc.richtext") }
                    Text("Акт приёмки (PDF)").font(.headline)
                }
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity).frame(minHeight: 54)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(makingAct)
            Text("Бесплатно. Карта, отклонения в мм и нормы — для подрядчика или застройщика.")
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }

        ForEach(AsBuiltGroup.allCases) { group in
            let items = report.findings(in: group)
            if !items.isEmpty {
                AsBuiltGroupCard(group: group, findings: items, selected: selected) { finding in
                    Haptics.selection()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        selected = selected == finding.id ? nil : finding.id
                        proxy.scrollTo("asBuiltMap", anchor: .top)
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("Ещё").font(.headline).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            MaketActionGroup {
                ShareLink(item: AsBuiltText.summary(report, design: design)) {
                    MaketActionRowLabel(symbol: "square.and.arrow.up", title: "Отправить итог текстом",
                                        detail: "короткий список замечаний — в мессенджер", palette: .green, separator: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketActionRow(symbol: "viewfinder", title: "Отсканировать заново",
                               detail: "после исправлений — сравним ещё раз", palette: .blue, separator: true) { startScan() }
                MaketActionRow(symbol: "square.stack.3d.up", title: "Взять другой скан",
                               detail: "сравнить проект с другим сохранённым планом",
                               disabledReason: store.floorPlans.filter { $0.id != design.id }.isEmpty ? "Других сохранённых планов нет" : nil,
                               palette: .teal, separator: true) { showPicker = true }
                MaketActionRow(symbol: "slider.horizontal.3", title: "Допуски",
                               detail: "по умолчанию — СП 71.13330; можно строже или мягче", palette: .slate) { showTolerances = true }
            }
        }

        Text(verbatim: AsBuiltText.toleranceLine(report.tolerances))
            .font(.footnote).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Действия

    private func recompute() {
        guard let asBuilt else { report = nil; return }
        report = AsBuiltCheck.compare(design: design, asBuilt: asBuilt, tolerances: tolerances)
    }

    private func startScan() {
        Haptics.tap()
        knownPlans = Set(store.floorPlans.map(\.id))
        tabBeforeScan = store.tab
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

    /// Не даём приложению увести на вкладку плана: сбрасываем запрос и возвращаем прежнюю вкладку.
    private func swallowOpenRequest() {
        store.planToOpen = nil
        let tab = tabBeforeScan
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            if store.tab != tab { store.tab = tab }
        }
    }

    private func adoptScan(_ plan: FloorPlan) {
        awaitingScan = false
        var named = plan
        named.name = String(format: "Приёмка: %@".tr, design.name)
        store.savePlan(named)
        Haptics.success()
        asBuilt = AsBuiltCheck.prepareScan(named)
    }

    private func makeAct(_ report: AsBuiltReport) {
        guard !makingAct else { return }
        makingAct = true
        Haptics.tap()
        let scanName = asBuilt?.name
        Task { @MainActor in
            // Дать кнопке показать индикатор до синхронной отрисовки PDF.
            try? await Task.sleep(for: .milliseconds(30))
            let map = AsBuiltActPDF.mapImage(design: design, report: report)
            let url = AsBuiltActPDF.make(report: report, design: design, asBuiltName: scanName, map: map)
            makingAct = false
            if let url { actFile = AsBuiltActFile(url: url) } else { Haptics.warning(); actError = true }
        }
    }
}

struct AsBuiltActFile: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - Итог

private struct AsBuiltSummaryCard: View {
    let report: AsBuiltReport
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
                        Text(verbatim: "\(report.score)").font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink)
                        Text("из 100").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 6) {
                    if isSample { StatusTag("Пример", kind: .info, icon: "sparkles") }
                    Text(report.verdict.title.tr)
                        .font(.title3.weight(.bold))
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
                countChip(report.failCount, "доработка", AsBuiltPalette.fail)
            }
            if !report.alignment.reliable {
                Label("Скан плохо совпал с проектом — возможно, это другая комната или скан неполный.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            if !report.worst.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Главное").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                    ForEach(report.worst) { finding in
                        HStack(spacing: 8) {
                            Circle().fill(AsBuiltPalette.status(finding.status)).frame(width: 8, height: 8)
                            Text(verbatim: AsBuiltText.title(finding)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(verbatim: AsBuiltText.value(finding)).font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(AsBuiltPalette.status(finding.status))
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
                Text(verbatim: AsBuiltText.title(finding)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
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
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.inkSecondary)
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
            let text = context.resolve(Text(verbatim: label).font(.system(size: 11 / z, weight: .bold).monospacedDigit())
                .foregroundColor(finding.id == selected ? Theme.onAccent : Theme.onStatus))
            let measured = text.measure(in: CGSize(width: 400, height: 100))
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
            item(dashed: false, color: AsBuiltPalette.fail, "Доработка")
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
                    Text("По умолчанию — ориентиры СП 71.13330 для помещений под чистовую отделку.")
                }
                Section {
                    stepper("Замечание — до превышения в", value: $tolerances.remarkFactor, range: 1...3, step: 0.1, digits: 1, suffix: "×")
                } footer: {
                    Text("Небольшое превышение допуска — замечание; больше — нужна доработка.")
                }
                Section {
                    Button("Вернуть по умолчанию") { Haptics.tap(); tolerances = .standard }
                        .disabled(tolerances == .standard)
                }
            }
            .navigationTitle("Допуски")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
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
    let plans: [FloorPlan]
    let onPick: (FloorPlan) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MaketList {
                if plans.isEmpty {
                    Text("Других планов пока нет — отсканируйте комнату.").foregroundStyle(Theme.muted)
                }
                Section {
                    ForEach(plans) { plan in
                        Button { Haptics.tap(); onPick(plan) } label: { AsBuiltPlanRow(plan: plan) }
                    }
                } footer: {
                    Text("Выберите скан готовой комнаты — его сравним с проектом.")
                }
            }
            .navigationTitle("Скан готовой комнаты")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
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
                Text(verbatim: AsBuiltText.number(plan.area, 1) + " " + "м²".tr + " · " + (plan.editedAt ?? plan.createdAt).formatted(date: .abbreviated, time: .omitted))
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
        let formatter = NumberFormatter()
        formatter.locale = Locale.current
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.\(digits)f", value)
    }

    static func signed(_ value: Double, _ digits: Int = 0) -> String {
        let rounded = digits == 0 ? value.rounded() : value
        let text = number(abs(rounded), digits)
        if abs(rounded) < pow(10, Double(-digits)) / 2 { return number(0, digits) }
        return (rounded > 0 ? "+" : "−") + text
    }

    static func title(_ f: AsBuiltFinding) -> String {
        switch f.kind {
        case .wall: return String(format: "Стена %d".tr, f.number)
        case .wallMissing: return String(format: "Стена %d".tr, f.number) + " — " + "нет в скане".tr
        case .wallExtra: return String(format: "Лишняя стена %d".tr, f.number)
        case .corner:
            if let other = f.wall { return String(format: "Угол стен %d и %d".tr, f.number, other) }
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
        case .mm: return signed(f.value) + " " + "мм".tr
        case .degrees: return signed(f.value, 1) + "°"
        case .percent: return signed(f.value, 1) + " %"
        }
    }

    static func detail(_ f: AsBuiltFinding) -> String {
        var parts: [String] = []
        func mm(_ v: Double) -> String { signed(v) + " " + "мм".tr }
        switch f.kind {
        case .wall:
            if let d = f.design, let a = f.actual { parts.append(String(format: "длина %@ → %@ м".tr, number(d, 2), number(a, 2))) }
            if f.offsets.count == 2 { parts.append(String(format: "у начала %@, у конца %@".tr, mm(f.offsets[0]), mm(f.offsets[1]))) }
        case .corner:
            if let d = f.design, let a = f.actual { parts.append(String(format: "проект %@°, факт %@°".tr, number(d, 1), number(a, 1))) }
        case .opening:
            if let s = f.alongShift, abs(s) >= 0.5 { parts.append(String(format: "сдвиг %@".tr, mm(s))) }
            if let s = f.widthDelta, abs(s) >= 0.5 { parts.append(String(format: "ширина %@".tr, mm(s))) }
            if let s = f.heightDelta, abs(s) >= 0.5 { parts.append(String(format: "высота %@".tr, mm(s))) }
            if let s = f.sillDelta, abs(s) >= 0.5 { parts.append(String(format: "низ %@".tr, mm(s))) }
        case .column:
            if let s = f.shift { parts.append(String(format: "сдвиг %@ мм".tr, number(s, 0))) }
            if let s = f.widthDelta, abs(s) >= 0.5 { parts.append(String(format: "размер %@".tr, mm(s))) }
        case .ceiling:
            if let d = f.design, let a = f.actual { parts.append(String(format: "проект %@ м, факт %@ м".tr, number(d, 2), number(a, 3))) }
        case .area:
            if let d = f.design, let a = f.actual { parts.append(String(format: "проект %@ м², факт %@ м²".tr, number(d, 2), number(a, 2))) }
        case .wallMissing, .openingMissing, .columnMissing:
            parts.append("в скане не найдено".tr)
        case .wallExtra, .openingExtra, .columnExtra:
            parts.append("есть в скане, в проекте нет".tr)
        case .openingKind:
            parts.append("в скане другой тип проёма".tr)
        }
        if !f.isMissing, !f.isExtra, f.kind != .openingKind {
            let unit = f.unit == .mm ? " " + "мм".tr : (f.unit == .degrees ? "°" : " %")
            parts.append(String(format: "допуск ±%@".tr, number(f.tolerance, f.unit == .mm ? 0 : 1) + unit))
        }
        return parts.joined(separator: " · ")
    }

    static func toleranceLine(_ t: AsBuiltTolerances) -> String {
        String(format: "Допуски: стены ±%@ мм на 2 м (не больше ±%@ мм), проёмы ±%@ мм, колонны ±%@ мм, углы ±%@°, высота ±%@ мм, площадь ±%@ %%.".tr,
               number(t.wallPer2m, 0), number(t.wallMax, 0), number(t.opening, 0), number(t.column, 0),
               number(t.angle, 1), number(t.height, 0), number(t.area, 1))
    }

    static func alignmentNote(_ alignment: AsBuiltAlignment) -> String {
        String(format: "Скан совмещён с проектом по %d%% стен, точность совмещения %@ мм".tr,
               Int((alignment.matchedWalls * 100).rounded()), number(alignment.rms * 1000, 0))
    }

    static func summary(_ report: AsBuiltReport, design: FloorPlan) -> String {
        var lines = [String(format: "Приёмка по LiDAR: %@".tr, design.name),
                     report.verdict.title.tr + " — " + String(format: "%d из 100".tr, report.score),
                     String(format: "В допуске: %d, замечаний: %d, доработка: %d".tr, report.okCount, report.warnCount, report.failCount)]
        if !report.issues.isEmpty {
            lines.append("")
            for f in report.issues.sorted(by: { $0.status > $1.status }) {
                lines.append("• " + title(f) + ": " + value(f) + " (" + f.status.title.tr + ")")
            }
        }
        lines.append("")
        lines.append(Brand.shareFooter)
        return lines.joined(separator: "\n")
    }
}

/// Системный лист «Поделиться» для файла акта.
struct AsBuiltActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import SceneKit
import Metal

// MARK: - The plan by hand

/// «Изменить размеры»: каждая стена, потолок, окна и двери строками — и сводка площадей. Читают размеры в `PlanMeasurementsView`.
/// Corrections of the plan: wall lengths, the ceiling, doors and windows, square corners. The furniture of every
/// concept moves with the walls. Nothing is saved until «Сохранить».
struct PlanEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: FloorPlan.ID

    @State private var draft: FloorPlan?
    /// План удалён, пока экран был открыт (или ссылка устарела) — «План удалён», а не вечный спиннер.
    @State private var planMissing = false
    /// План, с которого снят черновик: что дописалось в хранилище после (детали и замеры скана), переносится при сохранении.
    @State private var original: FloorPlan?
    @State private var history: [FloorPlan] = []
    @State private var error: String?
    @State private var notice: String?
    @State private var wallNumber = 1
    @State private var showWallLength = false
    @State private var showCeiling = false
    @State private var opening: OpeningDraft?
    @State private var confirmDiscard = false
    @State private var wallToRemove: Int?
    /// Окно или дверь, чей тип и цену выбирают («Тип и цена»).
    @State private var typing: TypeTarget? = nil
    @State private var showOpenings = false

    struct TypeTarget: Identifiable {
        /// id проёма.
        let id: UUID
    }

    struct OpeningDraft: Identifiable {
        let id = UUID()
        /// nil — a new opening.
        let segmentID: UUID?
        let spec: PlanEditor.OpeningSpec
    }

    struct OpeningRow: Identifiable {
        let id: UUID
        let title: String
        let detail: String
        let icon: String
        let spec: PlanEditor.OpeningSpec
        /// «ПВХ · 2‑кам. · Г+П/О · ≈ 40 500 ₽» или «Тип не выбран»; у проёма без двери — nil.
        var typeLine: String? = nil
    }

    var body: some View {
        Group {
            if let draft { content(draft) }
            else if planMissing { MaketEmptyState(symbol: "trash", title: "План удалён", page: true) }
            else { ProgressView().tint(Theme.orange).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.background)
        .navigationTitle("Изменить размеры").helperScreen("Изменить размеры")
        .assistantScreen("planEditor", title: "Изменить размеры".tr, tools: Self.assistantTools,
                         details: { assistantDetails }, handle: { action in voiceHandle(action) })
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(history.isEmpty ? "Закрыть" : "Отменить") { if history.isEmpty { dismiss() } else { confirmDiscard = true } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { save() }.disabled(history.isEmpty)
            }
        }
        .holdsScreen(!history.isEmpty)
        .confirmationDialog("Выйти без сохранения?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
        }
        // Есть несохранённые правки — свайп вниз лист не закрывает: «Отмена» спросит «Выйти без сохранения?».
        .interactiveDismissDisabled(!history.isEmpty)
        .confirmationDialog(wallToRemove.map { String(format: "Убрать: %@?".tr, wallTitle($0)) } ?? "", isPresented: Binding(get: { wallToRemove != nil }, set: { if !$0 { wallToRemove = nil } }), titleVisibility: .visible) {
            Button("Убрать стену", role: .destructive) {
                if let number = wallToRemove { apply({ try PlanEditor.removeWall($0, number: number) }, notice: String(format: "Убрано: %@.".tr, wallTitle(number))) }
                wallToRemove = nil
            }
        } message: {
            Text("Её двери и окна уйдут вместе с ней, пол останется. Отменить можно кнопкой «Отменить последнюю правку».")
        }
        .sheet(isPresented: $showWallLength) {
            MaketNumberSheet(title: wallTitle(wallNumber), hint: "длина по рулетке, от угла до угла", initial: wallLength(wallNumber)) { applyWallLength($0) }
        }
        .sheet(isPresented: $showCeiling) {
            MaketNumberSheet(title: "Потолок".tr, hint: "от пола до потолка", initial: draft?.ceilingHeight ?? 2.7) { applyCeiling($0) }
        }
        .sheet(item: $opening) { item in
            NavigationStack {
                OpeningFormView(walls: draft.map { PlanWalls.numbered($0) } ?? [], initial: item.spec, isNew: item.segmentID == nil,
                                onSave: { spec in try saveOpening(item.segmentID, spec) },
                                onDelete: { if let id = item.segmentID { removeOpening(id) } },
                                ceiling: draft?.ceilingHeight ?? 2.7, plan: draft)
            }
        }
        .sheet(item: $typing) { target in
            if let plan = draft {
                // Тип пишется в черновик одной правкой: «Отменить последнюю правку» его снимает.
                OpeningTypeSheet(plan: Binding(get: { draft ?? plan }, set: { writeType($0) }), segmentID: target.id)
            }
        }
        .sheet(isPresented: $showOpenings) {
            OpeningsListView(plans: draft.map { [$0] } ?? [], onSave: { writeType($0) })
        }
        .onAppear {
            if draft == nil {
                draft = store.floorPlans.first { $0.id == planID }
                original = draft
                planMissing = draft == nil
            }
        }
    }

    /// «Стена А» — та же буква, что на макете комнаты.
    private func wallTitle(_ number: Int) -> String {
        guard let draft, let side = WallNames(draft).side(number) else { return "Перегородка".tr }
        return MaketWalls.title(side)
    }

    private func wallLength(_ number: Int) -> Double { draft.flatMap { plan in PlanWalls.numbered(plan).first { $0.number == number }?.length } ?? 0 }

    private func editWall(_ number: Int) {
        wallNumber = number
        showWallLength = true
    }

    private func content(_ plan: FloorPlan) -> some View {
        let walls = PlanWalls.numbered(plan)
        let names = WallNames(plan)
        let report = MeasureReport(plan)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketPlanDrawing(polygon: plan.outline, openings: plan.segments.filter { $0.kind != .wall }, partitions: plan.partitions,
                                 columns: plan.columns, checked: report.checked,
                                 title: Units.area(plan.area, digits: 1)) { side in
                    if let wall = walls.first(where: { names.side($0.number) == side }) { editWall(wall.number) }
                }
                .frame(height: 300)
                .softCard()
                RoomTapeRow(report: report) { side in if let wall = walls.first(where: { names.side($0.number) == side }) { editWall(wall.number) } }

                SectionHeader("Стены")
                ForEach(walls, id: \.number) { wall in
                    let checked = names.side(wall.number).map(report.checked.contains) == true
                    row(title: wallTitle(wall.number), value: Units.length(wall.length) + (checked ? " ✓" : ""), icon: "ruler", onDelete: { wallToRemove = wall.number }) {
                        editWall(wall.number)
                    }
                }
                row(title: "Высота потолка", value: (plan.measure?.ceilingGuessed == true ? "≈ " : "") + Units.length(plan.ceilingHeight), icon: "arrow.up.and.down") { showCeiling = true }
                Button { straighten() } label: { SecondaryActionLabel(title: "Выпрямить углы", icon: "square.dashed") }
                    .buttonStyle(PremiumPressStyle())

                let rows = openingRows(plan)
                HStack(alignment: .firstTextBaseline) {
                    Text("Окна и двери").font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if rows.contains(where: { $0.spec.kind != .opening }) {
                        Button { Haptics.tap(); showOpenings = true } label: {
                            Text("Виды и цены").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44)
                        }
                        .buttonStyle(.quiet)
                    }
                }
                .padding(.top, 6)
                if rows.isEmpty {
                    Text("На плане нет дверей и окон. Добавьте их, чтобы мебель не закрывала проходы и окна.").font(.footnote).foregroundStyle(Theme.muted)
                }
                if !rows.isEmpty {
                    Text("Нажмите на дверь или окно — поменяете тип и размеры. Скан мог принять окно за проём.").font(.footnote).foregroundStyle(Theme.muted)
                }
                ForEach(rows) { item in openingRow(item) }
                MaketButtonRow {
                    Button { newOpening(.door, walls: walls) } label: { SecondaryActionLabel(title: "Дверь", icon: "plus") }
                    Button { newOpening(.window, walls: walls) } label: { SecondaryActionLabel(title: "Окно", icon: "plus") }
                }
                .buttonStyle(PremiumPressStyle())

                if !plan.objects.isEmpty {
                    SectionHeader("Предметы со скана")
                    ForEach(plan.objects) { object in
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox").foregroundStyle(Theme.orange).frame(width: 24)
                            Text(object.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            Text("\(PlanEditor.meters(object.width)) × \(PlanEditor.meters(object.depth)) м").font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                            Button { removeObject(object.id, name: object.name) } label: {
                                Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Убрать \(object.name)")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panelCard(14)
                    }
                    Text("Уберите то, чего в комнате не будет: дизайн расставит мебель на освободившемся месте.").font(.footnote).foregroundStyle(Theme.muted)
                }
                totals(plan)
                InfoNote(text: "Мебель дизайна двигается вместе со стенами. Модель «Как снято, в 3D» остаётся прежней.")
            }
            .padding(20)
        }
        // Результат правки и «Отменить» — всегда на виду, а не в начале и в конце длинной страницы.
        .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
    }

    /// Площади, периметр, плинтус, откосы — для закупки и мастера; всё это можно отправить текстом.
    @ViewBuilder private func totals(_ plan: FloorPlan) -> some View {
        let rows = PlanMeasurements.list(plan)
        let groups = rows.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        ForEach(groups, id: \.self) { group in
            MeasurementGroupCard(title: group, rows: rows.filter { $0.group == group })
        }
        ShareLink(item: PlanMeasurementsView.shareText(plan)) { SecondaryActionLabel(title: "Отправить размеры текстом", icon: "square.and.arrow.up") }
            .buttonStyle(PremiumPressStyle())
        // Правки ещё не сохранены — считать было бы по старым размерам, да и экран занят.
        if history.isEmpty {
            MaketActionGroup {
                PlaceLink(place: .materialsRoom(plan.id)) {
                    MaketActionRowLabel(symbol: "function", title: "Сколько купить", detail: "размеры комнаты уже подставлены", separator: false)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    /// Что получилось (или почему нет) и кнопка «Отменить последнюю правку» — закреплены внизу экрана.
    @ViewBuilder private var statusBar: some View {
        let hasMessage = error != nil || notice != nil
        if hasMessage || !history.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let error {
                    Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let notice {
                    Label(notice.tr, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(Theme.success)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !history.isEmpty {
                    Button { Haptics.tap(); undo() } label: {
                        Label("Отменить последнюю правку", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.orange)
                            .frame(maxWidth: .infinity).frame(minHeight: 44)
                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PremiumPressStyle())
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
    }

    private func row(title: String, value: String, icon: String, onDelete: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button { Haptics.tap(); action() } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon).foregroundStyle(Theme.orange).frame(width: 24)
                    Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(value).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Image(systemName: "pencil").font(.caption).foregroundStyle(Theme.muted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard(14)
            }
            .buttonStyle(PremiumCardPressStyle())
            if let onDelete {
                Button { Haptics.tap(); onDelete() } label: {
                    Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                        .frame(width: 44, height: 44).panelCard(14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Убрать: \(title.tr)")
            }
        }
    }

    private func openingRows(_ plan: FloorPlan) -> [OpeningRow] {
        return plan.segments.filter { $0.kind != .wall }.compactMap { segment in
            guard let spec = PlanEditor.spec(of: segment.id, in: plan) else { return nil }
            let title = segment.kind == .window ? "Окно" : (segment.kind == .door ? "Дверь" : "Проём")
            // Всё, что нужно знать: где (стена, от угла) и какой (ширина, высота, от пола).
            var detail = wallTitle(spec.wall) + " · " + String(format: "от угла %@ м".tr, PlanEditor.meters(spec.from))
            detail += "\n" + String(format: "Ширина %@ · высота %@ м".tr, PlanEditor.meters(spec.width), PlanEditor.meters(spec.height))
            if segment.kind == .window { detail += String(format: " · от пола %@ м".tr, PlanEditor.meters(spec.sill)) }
            return OpeningRow(id: segment.id, title: title, detail: detail, icon: segment.kind == .window ? "window.vertical.closed" : (segment.kind == .door ? "door.left.hand.open" : "rectangle.dashed"), spec: spec,
                              typeLine: Self.typeLine(segment, lines: store.openingLines(segment).lines))
        }
    }

    /// Тип и цена проёма одной строкой; у проёма без двери — nil.
    /// `lines` — те же строки, что в «Окнах и дверях» и в смете; без них — ориентир по региону.
    static func typeLine(_ segment: PlanSegment, factor: Double = 1, lines: [OpeningPriceLine]? = nil) -> String? {
        guard segment.kind == .window || segment.kind == .door else { return nil }
        guard let label = OpeningLabels.typeLabel(segment, localized: true) else { return "Тип не выбран".tr }
        let priced = lines ?? OpeningCatalog.lines(for: segment, wallThickness: 0, factor: factor)
        let total = priced.reduce(0) { $0 + $1.total }
        guard total > 0 else { return label }
        // Своя цена по счёту — без «примерно».
        if lines != nil, segment.ownPrice != nil { return label + " · " + CalculationEngine.money(total) }
        let guide: String = "примерно".tr
        return label + " · ≈ " + CalculationEngine.money(total) + ", " + guide
    }

    /// Дверь, окно или проём: все размеры двумя строками; у проёма — «Это окно» / «Это дверь» одним нажатием.
    private func openingRow(_ item: OpeningRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { Haptics.tap(); opening = OpeningDraft(segmentID: item.id, spec: item.spec) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.icon).foregroundStyle(Theme.orange).frame(width: 24).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(item.detail.tr).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        if let typeLine = item.typeLine {
                            Text(typeLine).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "pencil").font(.caption).foregroundStyle(Theme.muted).padding(.top, 4)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard(14)
            }
            .buttonStyle(PremiumCardPressStyle())
            if item.spec.kind == .window || item.spec.kind == .door {
                Button { Haptics.tap(); typing = TypeTarget(id: item.id) } label: {
                    Label("Тип и цена", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PremiumPressStyle())
            }
            if item.spec.kind == .opening {
                MaketButtonRow {
                    Button { convert(item, to: .window) } label: { SecondaryActionLabel(title: "Это окно", icon: "window.vertical.closed") }
                        .buttonStyle(PremiumPressStyle())
                    Button { convert(item, to: .door) } label: { SecondaryActionLabel(title: "Это дверь", icon: "door.left.hand.open") }
                        .buttonStyle(PremiumPressStyle())
                }
            }
            if item.spec.kind == .door, item.spec.width > 1.3 {
                Label("Дверь шире 1,3 м — возможно, это проём или окно до пола. Нажмите на строку, чтобы поправить.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.orange)
            }
        }
    }

    /// Проём → окно или дверь с обычными размерами; дальше — точно в форме.
    private func convert(_ item: OpeningRow, to kind: PlanSegment.Kind) {
        var spec = item.spec
        spec.kind = kind
        if kind == .window {
            // Высокий проём от пола — окно в пол: размеры остаются как есть. Низкий — обычное окно с подоконником.
            let ceiling = draft?.ceilingHeight ?? 2.7
            if spec.height >= 1.9 { spec.sill = 0; spec.height = min(spec.height, ceiling) }
            else {
                if spec.sill < 0.3 { spec.sill = 0.85 }
                spec.height = min(spec.height, max(0.5, ceiling - spec.sill - 0.05))
            }
        } else if kind == .door {
            spec.sill = 0
        }
        Haptics.tap()
        do { try saveOpening(item.id, spec) } catch { self.error = error.localizedDescription }
    }

    /// Applies one edit to the draft; a refused edit leaves the draft as it was and says why.
    private func apply(_ edit: (FloorPlan) throws -> FloorPlan, notice text: String) {
        guard let current = draft else { return }
        do {
            let edited = try edit(current)
            history.append(current)
            draft = edited
            error = nil
            notice = text
            Haptics.success()
        } catch {
            self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Изменить размеры")
            notice = nil
            Haptics.warning()
        }
    }

    /// Длина по рулетке: стена отмечается сверенной, приблизительный план с первой стены подгоняется целиком. false — не сошлось.
    private func applyWallLength(_ length: Double) -> Bool {
        guard let current = draft else { return false }
        let number = wallNumber, count = history.count
        if let side = WallNames(current).side(number), let result = MaketTape.check(current, wall: side, length: length) {
            apply({ _ in result.plan }, notice: MeasureWords.outcome(result.outcome, wall: side))
        } else {
            apply({ try PlanEditor.setWallLength($0, wall: number, to: length) }, notice: wallTitle(number) + " · " + Units.length(length))
        }
        return history.count > count
    }

    private func applyCeiling(_ height: Double) -> Bool {
        let count = history.count
        apply({ plan in
            var edited = try PlanEditor.setCeilingHeight(plan, to: height)
            edited.measure?.ceilingGuessed = nil
            return edited
        }, notice: "Потолок".tr + ": " + Units.length(height))
        return history.count > count
    }

    private func straighten() {
        guard let current = draft else { return }
        do {
            let result = try PlanEditor.straightened(current)
            error = nil
            guard result.corners > 0 else { notice = "Углы уже прямые."; return }
            history.append(current)
            draft = result.plan
            notice = String(format: "Выпрямлено углов: %lld.".tr, result.corners)
            Haptics.success()
        } catch {
            self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Изменить размеры")
            notice = nil
            Haptics.warning()
        }
    }

    private func newOpening(_ kind: PlanSegment.Kind, walls: [WallSide]) {
        let free = walls.filter { $0.doors.isEmpty && $0.windows.isEmpty }
        guard let wall = (free.isEmpty ? walls : free).max(by: { $0.length < $1.length }) else { return }
        var spec: PlanEditor.OpeningSpec = kind == .window ? .window(wall: wall.number, from: 0) : .door(wall: wall.number, from: 0)
        // Низкий потолок или короткая стена: типовые размеры ужимаются, чтобы форма сразу сохранялась.
        let ceiling = draft?.ceilingHeight ?? 2.7
        spec.width = min(spec.width, max(0.3, wall.length - 0.1))
        if kind == .window { spec.height = max(0.3, min(spec.height, ceiling - 0.05 - spec.sill)) }
        else { spec.height = min(spec.height, ceiling - 0.05) }
        spec.from = max(0, (wall.length - spec.width) / 2)
        opening = OpeningDraft(segmentID: nil, spec: spec)
    }

    private func saveOpening(_ id: UUID?, _ spec: PlanEditor.OpeningSpec) throws {
        guard let current = draft else { return }
        let edited: FloorPlan
        if let id {
            edited = try PlanEditor.updateOpening(current, id: id, to: spec)
        } else {
            edited = try PlanEditor.addOpening(current, spec).plan
        }
        history.append(current)
        draft = edited
        error = nil
        let name = spec.kind == .window ? "Окно" : (spec.kind == .door ? "Дверь" : "Проём")
        notice = id == nil ? String(format: "%@ — %@.".tr, name.tr, wallTitle(spec.wall)) : String(format: "%@: изменения внесены.".tr, name.tr)
    }

    private func removeOpening(_ id: UUID) {
        guard let current = draft else { return }
        history.append(current)
        let kind = current.segments.first { $0.id == id }?.kind
        draft = PlanEditor.removeOpening(current, id: id)
        error = nil
        notice = kind == .window ? "Окно удалено." : (kind == .door ? "Дверь удалена." : "Проём удалён.")
    }

    /// Тип окна или двери из листа «Тип и цена» (или списка всех окон и дверей) — одна правка черновика.
    private func writeType(_ plan: FloorPlan) {
        guard let current = draft else { return }
        history.append(current)
        draft = plan
        error = nil
        notice = "Тип и цена сохранены."
    }

    private func removeObject(_ id: UUID, name: String) {
        guard let current = draft else { return }
        history.append(current)
        draft = PlanEditor.removeObject(current, id: id)
        error = nil
        notice = String(format: "Убрано: %@.".tr, name.tr)
        Haptics.success()
    }

    private func undo() {
        guard let previous = history.popLast() else { return }
        draft = previous
        error = nil
        notice = nil
    }

    private func save() {
        guard keep() else { return }
        dismiss()
    }

    /// Записать правки и остаться: голосом «сохрани» экран не закрывает — человек продолжает с того же места.
    @discardableResult private func keep() -> Bool {
        guard var draft else { return false }
        if let original, let stored = store.floorPlans.first(where: { $0.id == planID }) {
            draft = PlanEditor.carryingLateScan(draft, original: original, stored: stored)
        }
        store.savePlan(draft)
        store.track("plan_edited")
        Haptics.success()
        self.draft = draft
        original = draft
        history = []
        return true
    }
}

/// A door, an opening without a door or a window: on which wall, where, how big.
struct OpeningFormView: View {
    @Environment(\.dismiss) private var dismiss
    let walls: [WallSide]
    let initial: PlanEditor.OpeningSpec
    let isNew: Bool
    let onSave: (PlanEditor.OpeningSpec) throws -> Void
    let onDelete: () -> Void
    /// Высота потолка комнаты — чтобы окно в пол и высокие проёмы вставали без подбора цифр.
    var ceiling: Double = 2.7
    /// Комната — для подсказок в разделе «Тип» (санузел, детская); nil — без них.
    var plan: FloorPlan? = nil
    /// Подоконник ниже этого (м) — окно в пол: тот же порог, что у `PlanSegment.isFloorWindow` (смета без подоконника,
    /// плинтус с разрывом, чертежи), иначе окно с подоконником 5–9 см в форме было обычным, а в смете — в пол.
    private static let floorSill = 0.1

    @State private var floorWindow = false
    /// Форма заполнена из плана — только после этого смена типа меняет размеры.
    @State private var ready = false
    @State private var kind: PlanSegment.Kind = .door
    @State private var wall = 1
    @State private var from = ""
    @State private var width = ""
    @State private var height = ""
    @State private var sill = ""
    @State private var hingeAtEnd = false
    /// Тип окна и двери: сохраняются вместе с размерами (смена «Что это» берёт тип своего вида).
    @State private var window: WindowSpec? = nil
    @State private var door: DoorSpec? = nil
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        let names = plan.map(WallNames.init)
        return MaketForm {
            if let side = walls.first(where: { $0.number == wall }) {
                Section {
                    OpeningWallSketch(length: side.length, ceiling: ceiling, opening: sketch(side.length), fits: sketch(side.length).offset + sketch(side.length).width <= side.length + 0.005)
                        .frame(height: 150)
                } footer: { Text("Отступ меряйте от угла с жёлтой точкой.") }
            }
            Section {
                Picker("Что это", selection: $kind) {
                    Text("Дверь").tag(PlanSegment.Kind.door)
                    Text("Проём").tag(PlanSegment.Kind.opening)
                    Text("Окно").tag(PlanSegment.Kind.window)
                }
                .pickerStyle(.segmented)
                Picker("Стена", selection: $wall) {
                    ForEach(walls, id: \.number) { side in
                        Text(names?.title(side) ?? Units.length(side.length)).tag(side.number)
                    }
                }
            }
            Section {
                field("От угла", text: $from)
                field("Ширина", text: $width)
                field("Высота", text: $height)
                if kind == .window {
                    Toggle("Окно в пол", isOn: $floorWindow)
                    if !floorWindow { field("Подоконник от пола", text: $sill) }
                }
                if kind == .door { Toggle("Петли с другой стороны", isOn: $hingeAtEnd) }
            } header: {
                Text("Размеры, м")
            } footer: {
                Text(String(format: "Можно вводить в сантиметрах: 80 — это 0,8 м. Потолок здесь — %@ м.".tr, PlanEditor.meters(ceiling)))
            }
            if kind == .window || kind == .door { typeSection }
            if let error {
                Section { Label(error.tr, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger) }
            }
            if !isNew {
                Section { Button("Удалить", role: .destructive) { onDelete(); dismiss() } }
            }
        }
        .tint(Theme.accent)
        .navigationTitle(title.tr)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Готово") { save() } }
        }
        .onAppear(perform: load)
        .onChange(of: kind) { oldKind, newKind in
            guard ready else { return }
            // Typical sizes when a door becomes a window and back.
            let current = PlanEditor.parseMeters(height) ?? 0
            // Высокий проём, ставший окном, — это окно в пол: высоту не трогаем, подоконника нет.
            if newKind == .window && current > 1.9 { floorWindow = true; sill = PlanEditor.meters(0) }
            if newKind == .window && current <= 1.9 && (PlanEditor.parseMeters(sill) ?? 0) < Self.floorSill && !floorWindow { sill = PlanEditor.meters(0.85) }
            if oldKind == .window && newKind != .window && current < 1.8 { height = PlanEditor.meters(min(2.1, ceiling - 0.05)) }
        }
        .onChange(of: floorWindow) { _, on in
            guard ready else { return }
            if on { sill = PlanEditor.meters(0) }
            else if (PlanEditor.parseMeters(sill) ?? 0) < Self.floorSill {
                let tall = PlanEditor.parseMeters(height) ?? 1.5
                sill = PlanEditor.meters(max(0, min(0.85, ceiling - tall)))
            }
        }
    }

    /// Проём с введёнными размерами — для рисунка стены.
    private func sketch(_ length: Double) -> MaketOpeningDraft {
        MaketOpeningDraft(kind: kind, wall: 0, offset: PlanEditor.parseMeters(from) ?? initial.from, width: PlanEditor.parseMeters(width) ?? initial.width,
                          height: PlanEditor.parseMeters(height) ?? initial.height,
                          sill: kind == .window ? (floorWindow ? 0 : PlanEditor.parseMeters(sill) ?? initial.sill) : 0)
    }

    /// Заголовок по тому, что выбрано сейчас в «Что это».
    private var title: String {
        switch kind {
        case .window: return isNew ? "Новое окно" : "Окно"
        case .door: return isNew ? "Новая дверь" : "Дверь"
        case .opening, .wall: return isNew ? "Новый проём" : "Проём"
        }
    }

    /// «Тип»: профиль и стеклопакет окна или вид и материал двери, с ценой по ориентиру.
    private var typeSection: some View {
        let label = kind == .window ? window.map { OpeningLabels.window($0, localized: true) } : door.map { OpeningLabels.door($0, localized: true) }
        return Section {
            NavigationLink {
                OpeningTypeEditor(kind: kind, width: PlanEditor.parseMeters(width) ?? initial.width,
                                  height: PlanEditor.parseMeters(height) ?? initial.height,
                                  sill: kind == .window ? (floorWindow ? 0 : (PlanEditor.parseMeters(sill) ?? initial.sill)) : 0,
                                  plan: plan, window: $window, door: $door)
            } label: {
                HStack {
                    Text("Тип и цена")
                    Spacer(minLength: 8)
                    Text(label ?? "Тип не выбран".tr).foregroundStyle(label == nil ? Theme.muted : Theme.accent)
                        .lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Тип")
        } footer: {
            Text("Профиль, стеклопакет и створки окна, вид и материал двери — с примерной ценой.")
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title.tr)
            Spacer()
            TextField("0,00", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        kind = initial.kind
        wall = initial.wall
        from = PlanEditor.meters(initial.from)
        width = PlanEditor.meters(initial.width)
        height = PlanEditor.meters(initial.height)
        sill = PlanEditor.meters(initial.sill)
        floorWindow = initial.kind == .window && initial.sill < Self.floorSill
        hingeAtEnd = initial.hingeAtEnd
        window = initial.window
        door = initial.door
        DispatchQueue.main.async { ready = true }
    }

    private func save() {
        guard let start = PlanEditor.parseMeters(from), let size = PlanEditor.parseMeters(width), let tall = PlanEditor.parseMeters(height) else {
            error = "Заполните размеры числами."
            return
        }
        var bottom = kind == .window ? (floorWindow ? 0 : (PlanEditor.parseMeters(sill) ?? 0.85)) : 0
        // Окно помещается по высоте, но мешает подоконник — опускаем подоконник, а не отказываем.
        if kind == .window, tall <= ceiling + 0.001, bottom + tall > ceiling + 0.001 {
            bottom = max(0, ceiling - tall)
            sill = PlanEditor.meters(bottom)
            if bottom < Self.floorSill { floorWindow = true }
            error = String(format: "Подоконник опущен до %@ м, чтобы окно поместилось под потолок %@ м. Нажмите «Готово» ещё раз.".tr, sill, PlanEditor.meters(ceiling))
            return
        }
        // Всё, чего в форме нет (тип окна или двери), остаётся из исходного проёма.
        var spec = initial
        spec.kind = kind
        spec.wall = wall
        spec.from = start
        spec.width = size
        spec.height = tall
        spec.sill = bottom
        spec.hingeAtEnd = kind == .door && hingeAtEnd
        spec.window = kind == .window ? window : nil
        spec.door = kind == .door ? door : nil
        do {
            try onSave(spec)
            dismiss()
        } catch {
            self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Изменить размеры")
        }
    }
}

// MARK: - Рендеры студии комнаты: Application Support/StudioRenders/<концепция>/render-<время>.jpg (новые — первыми)

enum StudioRenders {
    static func folder(_ id: UUID) -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudioRenders", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func list(_ id: UUID) -> [UIImage] {
        entries(id).map(\.image)
    }

    /// Последние 12 рендеров концепции (новые первыми) и горизонтальный угол обзора, с которым каждый снят
    /// (в имени файла: `render-<мс>-fov<десятые доли градуса>.jpg`; у файлов прошлых версий угла нет — nil).
    static func entries(_ id: UUID) -> [(image: UIImage, fov: Double?)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            .prefix(12).compactMap { url -> (image: UIImage, fov: Double?)? in
                guard let image = UIImage(contentsOfFile: url.path) else { return nil }
                return (image, fov(of: url.deletingPathExtension().lastPathComponent))
            }
    }

    static func save(_ image: UIImage, proposal id: UUID, fov: Double? = nil) {
        let stamp = String(format: "render-%013lld", Int64(Date().timeIntervalSince1970 * 1000))
        let name = stamp + (fov.map { String(format: "-fov%04lld", Int64(($0 * 10).rounded())) } ?? "") + ".jpg"
        try? image.jpegData(compressionQuality: 0.9)?.write(to: folder(id).appendingPathComponent(name), options: .atomic)
    }

    private static func fov(of name: String) -> Double? {
        guard let range = name.range(of: "-fov", options: .backwards), let tenths = Int(name[range.upperBound...]),
              tenths > 0, tenths < 1800 else { return nil }
        return Double(tenths) / 10
    }
}

// MARK: - Цена кадров с замком геометрии

/// Цена под кнопкой функции, которая рисует через общий конвейер: наибольшее, что спишет задача из `frames` кадров
/// (кадры и запас проверочных перерисовок, `GeometryLockedRender.credits`). Больше этого задача не списывает.
/// Пакет кадров — «Из пакета», как у `PaidNote`; при выключенной оплате ничего не показывает.
struct LockedPriceNote: View {
    let frames: Int
    var kind = "imageEdit"
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        if let packs = billing.me?.packs?[BillingView.packKey(kind)], packs > 0, billing.me?.enabled == true {
            HStack(spacing: 6) { Text("Из пакета").font(.footnote).foregroundStyle(Theme.muted); PackTag(count: packs) }
        } else if billing.me?.enabled == true, let credits = GeometryLockedRender.credits(frames: max(1, frames)) ?? billing.credits(for: kind) {
            HStack(spacing: 6) {
                Text("До").font(.footnote).foregroundStyle(Theme.muted)
                CreditTag(credits: credits)
            }
        }
    }
}

// MARK: - Геометрически точный рендер для экранов дизайна

/// Общий путь экранов дизайна к фотореализму: точный эскиз из 3D (SketchRig: кадр, линии, глубина, классы)
/// → GeometryLockedRender (правила на сервере по рецепту, проверка геометрии на iPhone, повтор с поправкой,
/// точный 3D‑кадр вместо искажённого). Рендер комнаты, презентация, превью стиля, материалы, студия — все через него.
@MainActor enum LockedShots {
    /// Кадр интерьера для ИИ: 4:3, 2K.
    static let interiorSize = CGSize(width: 2048, height: 1536)

    /// Эскиз комнаты: сцена с обжитыми мелочами из 3D (книги, пледы, растения — ИИ их не придумывает), камера кадра.
    /// Нет Metal — эскиз только по картинке (проверка по её собственным линиям).
    static func room(plan: FloorPlan, proposal: DesignProposal?, viewpoint: Int = 0, shot: InteriorShot? = nil, size: CGSize = interiorSize) -> SketchPasses? {
        let scene = Room3DBuilder.scene(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, livedIn: true)
        if let camera = scene.rootNode.childNode(withName: "camera", recursively: false), let device = MTLCreateSystemDefaultDevice(),
           let passes = capture(rig: SketchRig(scene: scene, device: device), scene: scene, from: camera, size: size, interior: true) {
            return passes
        }
        return Room3DBuilder.snapshot(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, size: size).map { SketchPasses(image: $0) }
    }

    /// Точные проходы с камеры `node`: отдельная камера‑эскиз (без виньетки, ореолов и автоэкспозиции) там же и с тем же
    /// углом обзора по горизонтали. Сцена и сама камера `node` не меняются.
    static func capture(rig: SketchRig, scene: SCNScene, from node: SCNNode, size: CGSize, interior: Bool,
                        exposure: Float? = nil, hidden: [SCNNode] = []) -> SketchPasses? {
        let aspect = Double(size.width / max(1, size.height))
        let fov = node.camera.map { RenderSketch.horizontalFOV($0, aspect: aspect) } ?? 74
        let shooter = SCNNode()
        shooter.name = "sketchShooter"
        shooter.camera = RenderSketch.sketchCamera(from: node.camera, fov: fov)
        scene.rootNode.addChildNode(shooter)
        // Модельное положение, а не presentation: камеру часто только что поставили (или сцену только что собрали),
        // а дерево presentation обновляется лишь после фиксации транзакции — эскиз снялся бы из старой позы.
        shooter.simdWorldTransform = node.simdWorldTransform
        defer { shooter.removeFromParentNode() }
        return rig.capture(pointOfView: shooter, size: size, exposure: exposure, hidden: hidden, interior: interior)
    }

    /// То же, что `room`, но разбор кадра идёт вне главного потока: интерфейс не замирает на 2K‑эскизе.
    static func roomAsync(plan: FloorPlan, proposal: DesignProposal?, viewpoint: Int = 0, shot: InteriorShot? = nil,
                          size: CGSize = interiorSize) async -> SketchPasses? {
        let scene = Room3DBuilder.scene(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, livedIn: true)
        if let camera = scene.rootNode.childNode(withName: "camera", recursively: false), let device = MTLCreateSystemDefaultDevice(),
           let passes = await captureAsync(rig: SketchRig(scene: scene, device: device), scene: scene, from: camera, size: size, interior: true) {
            return passes
        }
        return Room3DBuilder.snapshot(plan: plan, proposal: proposal, mode: .interior, viewpoint: viewpoint, shot: shot, size: size).map { SketchPasses(image: $0) }
    }

    /// То же, что `capture`, но главный поток занят только снимками SceneKit: камера‑эскиз ставится и убирается вокруг
    /// них до первого `await` (состояние сцены — ровно то, что было при вызове), а разбор глубины, нормалей, рёбер,
    /// классов и масок идёт в фоне.
    static func captureAsync(rig: SketchRig, scene: SCNScene, from node: SCNNode, size: CGSize, interior: Bool,
                             exposure: Float? = nil, hidden: [SCNNode] = []) async -> SketchPasses? {
        let aspect = Double(size.width / max(1, size.height))
        let fov = node.camera.map { RenderSketch.horizontalFOV($0, aspect: aspect) } ?? 74
        let shooter = SCNNode()
        shooter.name = "sketchShooter"
        shooter.camera = RenderSketch.sketchCamera(from: node.camera, fov: fov)
        scene.rootNode.addChildNode(shooter)
        shooter.simdWorldTransform = node.simdWorldTransform
        let shot = rig.snapshot(pointOfView: shooter, size: size, exposure: exposure, hidden: hidden, interior: interior)
        shooter.removeFromParentNode()
        guard let shot else { return nil }
        return await SketchRig.analyzeDetached(shot)
    }

    /// Один кадр через общий конвейер (повторы связи, проверка, поправки и запасной точный кадр — внутри).
    /// `run` — запуск, из запаса которого берутся перерисовки (nil — последний начатый у `job`); `report` — этапы кадра
    /// (рисуем, проверяем, исправляем) для своей подписи хода; `libraryTitle` — подпись в «Мои файлы».
    static func render(_ sketch: SketchPasses, recipe: RenderRecipe, facts: String, products: [MaterialReference] = [],
                       requestKey: String?, library: MyFiles.Section?, useAnchor: Bool, job: RenderJobState, store: AppStore,
                       outsidePlate: UIImage? = nil, composeOutside: Bool = false, run: RenderRun? = nil,
                       libraryTitle: String? = nil, report: ((RenderStep?) -> Void)? = nil) async throws -> LockedRenderResult {
        var request = LockedRenderRequest(sketch: sketch, recipe: recipe, facts: facts)
        request.run = run
        request.products = products
        request.requestKey = requestKey
        request.library = library
        request.libraryTitle = libraryTitle
        request.useAnchor = useAnchor
        request.outsidePlate = outsidePlate
        request.composeOutside = composeOutside
        return try await GeometryLockedRender.render(request, job: job, store: store, report: report)
    }

    /// Стиль концепции для рецепта: английское описание из каталога стилей, иначе название как есть.
    static func style(_ proposal: DesignProposal?) -> String? {
        guard let name = proposal?.style.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return DesignStyle.named(name)?.english ?? name
    }

    /// Ближайшая к кадру пропорция, которую понимает рецепт (1:1, 4:3, 3:4, 16:9, 9:16): кадр 9:16 (вертикальный
    /// снимок, сторис) ИИ рисует вертикальным 9:16, а не 3:4 с обрезкой краёв.
    static func aspect(of image: UIImage) -> String {
        let ratio = Double(image.size.width / max(1, image.size.height))
        let options: [(Double, String)] = [(1, "1:1"), (4.0 / 3, "4:3"), (3.0 / 4, "3:4"), (16.0 / 9, "16:9"), (9.0 / 16, "9:16")]
        return options.min { abs(log($0.0 / ratio)) < abs(log($1.0 / ratio)) }?.1 ?? "4:3"
    }

    /// Картинка ровно в `size` пикселей (заполнение с обрезкой краёв, как у кадра ИИ другой пропорции).
    nonisolated static func filled(_ image: UIImage, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let source = image.size
        guard source.width > 0, source.height > 0 else { return image }
        let k = max(size.width / source.width, size.height / source.height)
        let w = source.width * k, h = source.height * k
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
    }

    /// Снимок вида, обрезанный по центру до пропорции рецепта (`aspect(of:)`), и угол объектива после обрезки.
    /// Карточка на экране редко бывает ровно 1:1 или 4:3: ИИ рисует кадр в пропорции рецепта, и его потом тянуло к
    /// размеру эскиза по ширине и высоте порознь — дом или предмет выходил сплюснутым на 5–15 %.
    nonisolated static func standard(_ image: UIImage, fov: Double) -> (image: UIImage, fov: Double) {
        let w = Double(image.size.width), h = Double(image.size.height)
        guard w > 0, h > 0 else { return (image, fov) }
        let ratio = w / h
        let options: [Double] = [1, 4.0 / 3, 3.0 / 4, 16.0 / 9, 9.0 / 16]
        guard let target = options.min(by: { abs(log($0 / ratio)) < abs(log($1 / ratio)) }), abs(target / ratio - 1) > 0.01 else { return (image, fov) }
        if target < ratio {
            // Кадр шире нужного: режем бока — горизонтальный угол объектива сужается.
            let width = (h * target).rounded()
            let narrowed = 2 * atan(tan(fov * Double.pi / 360) * width / w) * 180 / Double.pi
            return (filled(image, size: CGSize(width: width, height: h)), narrowed)
        }
        // Кадр выше нужного: режем верх и низ — горизонтальный угол тот же.
        return (filled(image, size: CGSize(width: w, height: (w / target).rounded())), fov)
    }

    /// Снимок любого SceneKit‑вида не меньше `minimum` по длинной стороне (для эскиза «только по картинке»).
    static func snapshot(_ view: SCNView, minimum: CGFloat = 2048) -> UIImage? {
        guard let scene = view.scene, let pointOfView = view.pointOfView else { return view.snapshot() }
        let bounds = view.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return view.snapshot() }
        let k = max(1, minimum / max(bounds.width, bounds.height))
        let size = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded())
        let renderer = SCNRenderer(device: view.device ?? MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        renderer.pointOfView = pointOfView
        renderer.autoenablesDefaultLighting = view.autoenablesDefaultLighting
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }
}

// MARK: - Голос в «Правке плана»: стены, проёмы, потолок, углы, предметы скана

extension PlanEditorView {
    static let assistantTools: [AssistantTool] = [
        AssistantTool("plan.addWall", "Добавить стену‑перегородку поперёк комнаты",
                      args: ["axis": "string? — x или y; нет — поперёк короткой стороны", "at": "number? — где: доля 0…1 вдоль комнаты, по умолчанию 0,5"]),
        AssistantTool("plan.removeWall", "Убрать стену по номеру (её двери и окна уйдут вместе с ней)", args: ["number": "int — номер стены"]),
        AssistantTool("plan.setWallLength", "Задать длину стены (дальняя часть комнаты сдвинется вдоль неё)",
                      args: ["number": "int — номер стены", "meters": "number — длина, м"]),
        AssistantTool("plan.setCeilingHeight", "Задать высоту потолка", args: ["meters": "number — высота, м"]),
        AssistantTool("plan.addOpening", "Добавить дверь, окно, арку или проём без двери",
                      args: ["kind": "string — door, window, arch или opening", "wall": "int? — номер стены; нет — самая длинная свободная",
                             "width": "number? — ширина, м"]),
        AssistantTool("plan.removeOpening", "Убрать дверь, окно, арку или проём",
                      args: ["kind": "string? — door, window, arch или opening", "wall": "int? — номер стены"]),
        AssistantTool("plan.straighten", "Выпрямить углы плана, которые чуть кривые"),
        AssistantTool("plan.removeObject", "Убрать предмет, который нашёл сканер (мебель, технику)", args: ["name": "string — что убрать"]),
        AssistantTool("plan.undo", "Отменить последнюю правку плана"),
        AssistantTool("plan.save", "Сохранить правки плана"),
    ]

    /// Что видит помощник: стены с номерами и длинами, проёмы, потолок, предметы скана, колонны и детали помещения.
    @MainActor var assistantDetails: String {
        guard let plan = draft else { return "Правка плана: план загружается." }
        func m(_ value: Double) -> String { PlanEditor.meters(value) }
        var lines = ["Правка плана «\(plan.name.tr)»: черновик, правки остаются после кнопки «Сохранить» (несохранённых правок: \(history.count)). "
                     + "Площадь \(m(plan.area)) м², потолок \(m(plan.ceilingHeight)) м."]
        lines.append("Стены по часовой от входа: " + AssistantPlanVoice.wallLines(plan).joined(separator: "; ") + ".")
        // На чертеже стены подписаны буквами, а инструменты принимают номера.
        let names = WallNames(plan)
        let letters = PlanWalls.numbered(plan).compactMap { wall in names.side(wall.number).map { "\(MaketWalls.letter($0)) — номер \(wall.number)" } }
        lines.append("На экране у стен буквы, человек называет их так, в ответах говори буквой: " + letters.joined(separator: ", ") + ".")
        let openings = plan.segments.filter { $0.kind != .wall }.compactMap { segment -> String? in
            guard let spec = PlanEditor.spec(of: segment.id, in: plan) else { return nil }
            let kind = segment.kind == .window ? "окно" : (segment.kind == .door ? "дверь" : "проём без двери")
            return "\(kind) \(m(spec.width))×\(m(spec.height)) м на стене \(spec.wall), от угла \(m(spec.from)) м"
        }
        if !openings.isEmpty { lines.append("Двери и окна: " + openings.joined(separator: "; ") + ".") }
        if !plan.objects.isEmpty {
            lines.append("Предметы со скана: " + plan.objects.map { "\($0.name.tr) \(m($0.width))×\(m($0.depth)) м" }.joined(separator: "; ") + ".")
        }
        lines += AssistantPlanVoice.columnsAndFeatures(plan)
        if let error { lines.append("Последняя ошибка: \(error.tr)") }
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    /// Одна правка черновика голосом (как кнопки экрана); ошибка — понятным текстом.
    @MainActor private func voiceApply(_ title: String, _ edit: (FloorPlan) throws -> FloorPlan) -> AssistantOutcome {
        guard let current = draft else { return AssistantScreenText.failed("План ещё загружается".tr) }
        do {
            let edited = try edit(current)
            history.append(current)
            draft = edited
            error = nil
            notice = title
            Haptics.success()
            return AssistantScreenText.done(title, detail: "Чтобы оставить, нажмите «Сохранить»".tr)
        } catch {
            self.error = error.localizedDescription
            notice = nil
            Haptics.warning()
            return AssistantScreenText.failed(error.localizedDescription.tr)
        }
    }

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? {
        guard Self.assistantTools.contains(where: { $0.name == action.name }) else { return nil }
        guard let current = draft else { return AssistantScreenText.failed("План ещё загружается".tr) }
        func askWall(_ question: String) -> AssistantOutcome {
            AssistantScreenText.failed(question, detail: "Назовите букву стены на плане".tr)
        }
        let names = WallNames(current)
        /// «Стена Б» — как на чертеже; у перегородки букв нет.
        func called(_ number: Int) -> String { names.side(number).map { MaketWalls.title($0) } ?? "Перегородка".tr }
        switch action.name {
        case "plan.addWall":
            var share = action.number("at") ?? 0.5
            if share > 1 { share /= max(0.5, max(current.width, current.depth)) }
            share = min(0.9, max(0.1, share))
            let axis = action.string("axis").flatMap { ["x", "y"].contains($0.lowercased()) ? $0.lowercased() : nil }
            return voiceApply("Стена добавлена".tr) { try PlanEditor.partition($0, axis: axis, at: share).plan }
        case "plan.removeWall":
            guard let number = action.int("number"), number > 0 else { return askWall("Какую стену убрать?".tr) }
            return voiceApply(String(format: "Убрано: %@".tr, called(number))) { try PlanEditor.removeWall($0, number: number) }
        case "plan.setWallLength":
            guard let number = action.int("number"), number > 0 else { return askWall("Какую стену поменять?".tr) }
            guard let meters = action.number("meters"), meters > 0 else { return AssistantScreenText.failed("Какая длина?".tr) }
            let length = meters > 50 ? meters / 100 : meters
            return voiceApply(called(number) + ": " + PlanEditor.meters(length) + " " + "м".tr) {
                try PlanEditor.setWallLength($0, wall: number, to: length)
            }
        case "plan.setCeilingHeight":
            guard let meters = action.number("meters"), meters > 0 else { return AssistantScreenText.failed("Какая высота потолка?".tr) }
            let height = meters > 10 ? meters / 100 : meters
            return voiceApply(String(format: "Потолок: %@ м.".tr, PlanEditor.meters(height))) { try PlanEditor.setCeilingHeight($0, to: height) }
        case "plan.addOpening":
            switch AssistantPlanVoice.newOpening(kind: action.string("kind") ?? "door", in: current, wall: action.int("wall"), width: action.number("width")) {
            case .failure(let problem):
                return AssistantScreenText.failed(problem.localizedDescription)
            case .success(let opening):
                return voiceApply(opening.name.tr + " — " + called(opening.side.number)) { try AssistantPlanVoice.adding(opening, to: $0) }
            }
        case "plan.removeOpening":
            let found = AssistantPlanVoice.openings(kind: action.string("kind"), in: current, wall: action.int("wall"))
            guard !found.isEmpty else { return AssistantScreenText.failed("Такого проёма здесь нет".tr) }
            guard found.count == 1 else {
                let numbers = Array(Set(found.map { $0.side.number })).sorted().map(called).joined(separator: ", ")
                return AssistantScreenText.failed("Какой именно?".tr, detail: String(format: "Есть здесь: %@. На какой стене?".tr, numbers))
            }
            let target = found[0]
            return voiceApply(AssistantPlanVoice.removedTitle(target.opening.segment.kind).tr) { AssistantPlanVoice.removing(target, from: $0) }
        case "plan.straighten":
            do {
                let result = try PlanEditor.straightened(current)
                error = nil
                guard result.corners > 0 else { notice = "Углы уже прямые."; return AssistantScreenText.done("Углы уже прямые.".tr) }
                history.append(current)
                draft = result.plan
                let text = String(format: "Выпрямлено углов: %lld.".tr, result.corners)
                notice = text
                Haptics.success()
                return AssistantScreenText.done(text, detail: "Чтобы оставить, нажмите «Сохранить»".tr)
            } catch {
                self.error = error.localizedDescription
                notice = nil
                return AssistantScreenText.failed(error.localizedDescription.tr)
            }
        case "plan.removeObject":
            let name = action.string("name") ?? ""
            let objects = current.objects
            guard !objects.isEmpty else { return AssistantScreenText.failed("Предметов со скана нет".tr) }
            guard let index = FurnitureEditor.match(name, in: ProStudioController.scannedFurniture(current, merged: false))
                    ?? AssistantScreenText.match(name, in: objects.map { $0.name.tr }), objects.indices.contains(index) else {
                return AssistantScreenText.failed(String(format: "Не вижу здесь: %@".tr, name),
                                                  detail: String(format: "Есть: %@".tr, objects.map { $0.name.tr.lowercased() }.joined(separator: ", ")))
            }
            let object = objects[index]
            removeObject(object.id, name: object.name)
            return AssistantScreenText.done(String(format: "Убрано: %@.".tr, object.name.tr), detail: "Чтобы оставить, нажмите «Сохранить»".tr)
        case "plan.undo":
            guard !history.isEmpty else { return AssistantScreenText.failed("Нечего отменять".tr) }
            undo()
            return AssistantScreenText.done("Отменено".tr)
        case "plan.save":
            guard !history.isEmpty else { return AssistantScreenText.done("Правок нет — сохранять нечего".tr) }
            keep()
            return AssistantScreenText.done("План сохранён".tr)
        default:
            return nil
        }
    }
}

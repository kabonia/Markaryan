import SwiftUI

// MARK: - Тип и цена окна или двери

/// Тип окна или двери и цена сразу: профиль, стеклопакет, створки и комплектация окна; вид, материал, створки,
/// коробка и наличники двери. Готовые наборы — одним нажатием, подсказки по нормам — только когда к месту.
/// Пишет в `plan` один раз, по «Готово» (в студии и редакторе плана это один шаг «Отменить»); «Отмена» ничего не меняет.
struct OpeningTypeSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Binding var plan: FloorPlan
    let segmentID: UUID
    /// Вторая сторона общей двери (тот же проём из соседней комнаты): хозяин пишет её своим путём;
    /// nil — сразу в хранилище объекта.
    let onTwin: ((FloorPlan) -> Void)?

    @State private var kind: PlanSegment.Kind = .window
    @State private var window = WindowSpec()
    @State private var door = DoorSpec()
    @State private var loaded = false
    @State private var confirmApply = false

    init(plan: Binding<FloorPlan>, segmentID: UUID, onTwin: ((FloorPlan) -> Void)? = nil) {
        _plan = plan
        self.segmentID = segmentID
        self.onTwin = onTwin
    }

    var body: some View {
        NavigationStack {
            Group {
                if let segment = original { content(segment) } else { missing }
            }
            .background(Theme.background)
            .navigationTitle(navigationTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { save() }.disabled(original == nil) }
            }
            .confirmationDialog(applyTitle, isPresented: $confirmApply, titleVisibility: .visible) {
                Button("Применить") { applyToRoomWindows() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Профиль, стеклопакет, комплектация и цвет станут как у этого окна; створки каждого окна останутся своими.")
            }
        }
        .onAppear(perform: load)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Состояние

    /// Проём, как он сейчас в плане.
    private var original: PlanSegment? { plan.segments.first { $0.id == segmentID } }

    /// Проём с выбранным здесь типом — для цены и подсказок.
    private var draft: PlanSegment? {
        guard var segment = original else { return nil }
        if kind == .window { segment.window = window }
        if kind == .door {
            if segment.kind == .opening { segment.kind = .door }
            segment.door = door
        }
        return segment
    }

    private var regionLabel: String {
        RegionPriceFactor.label(regionName: store.userRegion?.region, city: store.userRegion?.city ?? store.projectCity)
    }

    private var lines: [OpeningPriceLine] {
        guard let draft, draft.kind != .opening else { return [] }
        return store.openingLines(draft).lines
    }

    /// Толщина стены в проёме по скану, м: есть у двери между двумя отсканированными комнатами.
    private var scannedWall: Double? {
        OpeningTwins.wallThickness(of: segmentID, in: store.floorPlans)
    }

    /// Та же дверь, увиденная из соседней комнаты (по всем комнатам объекта, эта — в своей текущей версии).
    private var twinSegment: PlanSegment? {
        let all = Self.withAllRooms([plan], store: store.floorPlans)
        guard let twin = OpeningTwins.twin(of: segmentID, in: all) else { return nil }
        return all.first { $0.id == twin.planID }?.segments.first { $0.id == twin.segmentID }
    }

    /// Похоже на входную: полотно без второй стороны в квартире из нескольких комнат (по всем комнатам объекта,
    /// эта — в своей текущей версии). Только подсказка — вид двери меняется по нажатию.
    private var looksLikeEntrance: Bool {
        OpeningTwins.entranceCandidates(in: Self.withAllRooms([plan], store: store.floorPlans)).contains(segmentID)
    }

    private var navigationTitle: String {
        switch kind {
        case .window: return "Тип окна".tr
        case .door: return "Тип двери".tr
        case .opening, .wall: return "Проём".tr
        }
    }

    private var otherWindows: Int {
        plan.segments.filter { $0.kind == .window && $0.id != segmentID }.count
    }

    private var applyTitle: String {
        String(format: "Применить этот тип ко всем окнам комнаты (%lld шт.)?".tr, otherWindows + 1)
    }

    // MARK: Экран

    private func content(_ segment: PlanSegment) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                OpeningHeaderCard(segment: segment, kind: kind, roomName: plan.name.tr, accuracy: MeasureWords.short(plan), typeLabel: draft.flatMap { OpeningLabels.typeLabel($0, localized: true) })
                if kind == .opening {
                    openingCard
                } else if kind == .window {
                    OpeningPresetsRow(chips: windowPresets(segment))
                    WindowTypeForm(spec: $window, width: segment.length, height: segment.height, floorWindow: segment.isFloorWindow)
                } else {
                    if door.kind == .interior && looksLikeEntrance {
                        EntranceDoorChip {
                            withAnimation(.snappy) { door = Self.entranceDoor(house: store.objectKind == .house) }
                        }
                    }
                    OpeningPresetsRow(chips: doorPresets(segment))
                    DoorTypeForm(spec: $door, wallThickness: scannedWall)
                }
                if let draft, kind != .opening {
                    OpeningHints(segment: draft, plan: plan, city: store.userRegion?.city ?? store.projectCity,
                                 latitude: store.userRegion?.latitude ?? 55.75, house: store.objectKind == .house)
                    OpeningPriceCard(lines: lines, regionLabel: regionLabel, own: draft.ownPrice != nil)
                    OpeningOwnPriceCard(window: kind == .window, price: kind == .window ? $window.ownPrice : $door.ownPrice)
                }
                actions(segment)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { priceBar }
    }

    private var missing: some View {
        VStack(spacing: 12) {
            Image(systemName: "questionmark.square.dashed").font(.largeTitle).foregroundStyle(Theme.faint)
            Text("Этого проёма уже нет на плане.").font(.subheadline).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Проём без двери: тип не нужен; можно поставить в него дверь (раздвижную, например).
    private var openingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Проём без двери: тип и цена не нужны. Если в нём будет дверь — поставьте её, и выберите вид: распашная, раздвижная или пенал.")
                .font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            Button { Haptics.tap(); kind = .door } label: { SecondaryActionLabel(title: "Поставить дверь", icon: "door.left.hand.closed") }
                .buttonStyle(PremiumPressStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(20)
    }

    @ViewBuilder private func actions(_ segment: PlanSegment) -> some View {
        if kind == .window && otherWindows > 0 {
            Button { Haptics.tap(); confirmApply = true } label: {
                SecondaryActionLabel(title: "Применить ко всем окнам комнаты", icon: "square.on.square")
            }
            .buttonStyle(PremiumPressStyle())
        }
        if (segment.kind == .window && segment.window != nil) || (segment.kind == .door && segment.door != nil) {
            Button(role: .destructive) { resetType() } label: {
                Label("Сбросить тип", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity).frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    /// Цена всегда на виду: итог по ориентиру и «Готово».
    private var priceBar: some View {
        let total = lines.reduce(0) { $0 + $1.total }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text((draft?.ownPrice == nil ? "Примерно, 2026" : "Ваша цена").tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                Text(total > 0 ? (draft?.ownPrice == nil ? "≈ " : "") + CalculationEngine.money(total) : "—")
                    .font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: total))
                    .animation(.snappy, value: total)
            }
            Spacer(minLength: 8)
            Button { save() } label: {
                Text("Готово").font(.headline).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 28).frame(minHeight: 48)
                    .background(Theme.accentGradient, in: MaketPlate())
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(original == nil)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }

    // MARK: Готовые наборы

    /// Другой набор: своя цена по счёту остаётся, пока её не сбросят.
    static func keepingPrice(_ spec: WindowSpec, _ old: WindowSpec?) -> WindowSpec { var out = spec; out.ownPrice = old?.ownPrice; return out }
    static func keepingPrice(_ spec: DoorSpec, _ old: DoorSpec?) -> DoorSpec { var out = spec; out.ownPrice = old?.ownPrice; return out }

    private func windowPresets(_ segment: PlanSegment) -> [OpeningPresetChip] {
        Self.windowPresetSpecs(width: segment.length, floor: segment.isFloorWindow).map { preset in
            OpeningPresetChip(title: preset.title, icon: preset.icon, selected: kind == .window && window.typeOnly == preset.spec) {
                withAnimation(.snappy) { window = Self.keepingPrice(preset.spec, window) }
            }
        }
    }

    private func doorPresets(_ segment: PlanSegment) -> [OpeningPresetChip] {
        Self.doorPresetSpecs(width: segment.length).map { preset in
            OpeningPresetChip(title: preset.title, icon: preset.icon, selected: kind == .door && door.typeOnly == preset.spec) {
                withAnimation(.snappy) { door = Self.keepingPrice(preset.spec, door) }
            }
        }
    }

    /// Готовые окна: название (ключ каталога), значок и тип под ширину этого окна.
    static func windowPresetSpecs(width: Double, floor: Bool) -> [(title: String, icon: String, spec: WindowSpec)] {
        [
            ("Типовое ПВХ", "window.vertical.closed", Self.window(.pvc, .triple, sashes: Self.sashes(width: width), floor: floor)),
            ("Тёплое ПВХ", "thermometer.medium", Self.window(.pvc, .doubleEnergy, sashes: Self.sashes(width: width), floor: floor)),
            ("Панорамное (тёплый алюминий)", "rectangle.split.3x1", Self.window(.aluminiumWarm, .triple, sashes: Self.panoramic(width: width), floor: floor)),
            ("Балкон: холодный алюминий", "wind", Self.balcony(width: width)),
            ("Деревянное евроокно", "tree", Self.window(.wood, .triple, sashes: Self.sashes(width: width), floor: floor))
        ]
    }

    /// Готовые двери; шире 1,3 м — двустворчатые (кроме входной).
    static func doorPresetSpecs(width: Double) -> [(title: String, icon: String, spec: DoorSpec)] {
        let leaves = width > 1.3 ? 2 : 1
        return [
            ("Экошпон", "door.left.hand.closed", Self.door(.interior, .ecoVeneer, leaves: leaves)),
            ("Эмаль белая", "paintbrush", Self.door(.interior, .enamel, leaves: leaves)),
            ("Раздвижная", "door.sliding.right.hand.closed", Self.door(.sliding, .ecoVeneer, leaves: leaves)),
            ("Пенал в стену", "rectangle.portrait.and.arrow.right", Self.door(.pocket, .enamel, leaves: leaves)),
            ("Входная в квартиру", "lock.shield", Self.door(.entrance, .steel, leaves: 1, threshold: true)),
            ("Входная в дом", "house", Self.door(.entrance, .steelThermo, leaves: 1, threshold: true)),
            ("Балконная ПВХ", "door.french.closed", Self.door(.balcony, .pvc, leaves: leaves, threshold: true))
        ]
    }

    // MARK: Типовые значения

    /// Створки по ширине окна — обычная раскладка модели (`WindowSpec.typicalSashes`).
    static func sashes(width: Double) -> [WindowSash] {
        WindowSpec.typicalSashes(width: width)
    }

    /// Панорама: большие глухие поля и одна‑две открывающиеся створки.
    static func panoramic(width: Double) -> [WindowSash] {
        if width < 1.6 { return [.fixed, .tiltTurn] }
        if width < 3.2 { return [.fixed, .tiltTurn, .fixed] }
        return [.tiltTurn, .fixed, .fixed, .tiltTurn]
    }

    static func window(_ profile: WindowProfile, _ glazing: WindowGlazing, sashes: [WindowSash], floor: Bool) -> WindowSpec {
        var spec = WindowSpec()
        spec.profile = profile
        spec.glazing = glazing
        spec.sashes = sashes
        spec.sill = !floor
        spec.slopes = true
        spec.ebb = true
        spec.mosquitoNet = false
        spec.colorOutside = nil
        return spec
    }

    /// Холодное остекление балкона: раздвижные створки, без подоконника и откосов.
    static func balcony(width: Double) -> WindowSpec {
        var spec = Self.window(.aluminiumCold, .single, sashes: WindowSpec.typicalSashes(width: width, opener: .slide), floor: true)
        spec.slopes = false
        return spec
    }

    static func door(_ kind: DoorKind, _ material: DoorMaterial, leaves: Int, threshold: Bool = false) -> DoorSpec {
        var spec = DoorSpec()
        spec.kind = kind
        spec.material = material
        spec.leaves = leaves
        spec.opensOut = false
        spec.threshold = threshold
        spec.extensionCm = nil
        spec.trimBothSides = true
        return spec
    }

    /// Окно без выбранного типа: типовое ПВХ с двухкамерным стеклопакетом, створки по ширине (окно в пол — без подоконника).
    static func defaultWindow(for segment: PlanSegment) -> WindowSpec {
        Self.window(.pvc, WindowProfile.pvc.typicalGlazing, sashes: Self.sashes(width: segment.length), floor: segment.isFloorWindow)
    }

    /// Входная — как готовый набор «Входная в квартиру» (сталь) или «Входная в дом» (сталь с терморазрывом), с порогом.
    static func entranceDoor(house: Bool) -> DoorSpec {
        Self.door(.entrance, house ? .steelThermo : .steel, leaves: 1, threshold: true)
    }

    /// Все комнаты объекта для поиска пар дверей и входной: показанные — в их текущей версии, остальные — из хранилища.
    static func withAllRooms(_ shown: [FloorPlan], store plans: [FloorPlan]) -> [FloorPlan] {
        let stored = plans.map { plan in shown.first { $0.id == plan.id } ?? plan }
        let extra = shown.filter { plan in !plans.contains { $0.id == plan.id } }
        return stored + extra
    }

    /// Дверь без выбранного типа: межкомнатная из экошпона; шире 1,3 м — двустворчатая; стена по скану толще коробки — с доборами.
    /// Лидар видел открытое полотно (`scanOpensOut`) — открывание как на скане; видел его из соседней комнаты — зеркально.
    static func defaultDoor(for segment: PlanSegment, wallThickness: Double? = nil, twin: PlanSegment? = nil) -> DoorSpec {
        var spec = Self.door(.interior, .ecoVeneer, leaves: segment.length > 1.3 ? 2 : 1)
        if let wallThickness { spec.extensionCm = DoorSpec.suggestedExtensionCm(wallThickness: wallThickness) }
        if let out = segment.scanOpensOut ?? twin?.scanOpensOut.map({ !$0 }) { spec.opensOut = out }
        return spec
    }

    // MARK: Правки

    private func load() {
        guard !loaded, let segment = original else { return }
        loaded = true
        kind = segment.kind
        window = segment.window ?? Self.defaultWindow(for: segment)
        // Тип общей двери мог быть выбран со стороны соседней комнаты — он и показывается.
        door = segment.door ?? twinSegment?.door.map { Self.twinDoor($0) }
            ?? Self.defaultDoor(for: segment, wallThickness: scannedWall, twin: twinSegment)
    }

    private func save() {
        guard let index = plan.segments.firstIndex(where: { $0.id == segmentID }) else { dismiss(); return }
        guard kind != .opening else { dismiss(); return }
        var edited = plan
        var segment = edited.segments[index]
        if kind == .window {
            segment.window = window
        } else {
            if segment.kind == .opening { segment.kind = .door }
            segment.door = door
        }
        edited.segments[index] = segment
        // Проём стал дверью — входом (стеной 1) может стать он: детали, мебель и замеры остаются у своих стен.
        if segment.kind != plan.segments[index].kind { edited = PlanEditor.renumbered(edited, from: plan) }
        edited.editedAt = Date()
        plan = edited
        if kind == .door {
            let mirrored = Self.twinDoor(door)
            writeTwin(of: edited) { twin in
                if twin.kind == .opening { twin.kind = .door }
                twin.door = mirrored
            }
        }
        Haptics.success()
        dismiss()
    }

    private func resetType() {
        guard let index = plan.segments.firstIndex(where: { $0.id == segmentID }) else { dismiss(); return }
        var edited = plan
        edited.segments[index].window = nil
        edited.segments[index].door = nil
        edited.editedAt = Date()
        plan = edited
        writeTwin(of: edited) { $0.door = nil }
        Haptics.tap()
        dismiss()
    }

    /// Общая дверь двух комнат — одна дверь: её тип пишется и второй стороне, иначе чертежи, смета и ведомость
    /// соседней комнаты расходятся с этой. Пишет хозяин листа (`onTwin`), без него — хранилище объекта.
    private func writeTwin(of edited: FloorPlan, _ change: (inout PlanSegment) -> Void) {
        let all = Self.withAllRooms([edited], store: store.floorPlans)
        guard let twin = OpeningTwins.twin(of: segmentID, in: all), twin.planID != edited.id,
              var other = all.first(where: { $0.id == twin.planID }),
              let index = other.segments.firstIndex(where: { $0.id == twin.segmentID }) else { return }
        let before = other.segments[index]
        var segment = before
        change(&segment)
        guard segment.kind != before.kind || segment.door != before.door else { return }
        let original = other
        other.segments[index] = segment
        if segment.kind != before.kind { other = PlanEditor.renumbered(other, from: original) }
        other.editedAt = Date()
        if let onTwin {
            onTwin(other)
        } else if store.floorPlans.contains(where: { $0.id == other.id }) {
            store.savePlan(other)
        }
    }

    /// Та же дверь из соседней комнаты: всё как здесь, только открывание зеркально — наружу из этой комнаты
    /// значит внутрь соседней (у раздвижной и пенала открывания нет).
    static func twinDoor(_ spec: DoorSpec) -> DoorSpec {
        var mirrored = spec
        if spec.kind != .sliding && spec.kind != .pocket { mirrored.opensOut.toggle() }
        return mirrored
    }

    /// Тип этого окна — всем окнам комнаты: профиль, стеклопакет, комплектация и цвет; створки у каждого свои.
    private func applyToRoomWindows() {
        var edited = plan
        for index in edited.segments.indices where edited.segments[index].kind == .window {
            let target = edited.segments[index]
            edited.segments[index].window = target.id == segmentID ? window : Self.adapted(window, to: target)
        }
        edited.editedAt = Date()
        plan = edited
        Haptics.success()
        dismiss()
    }

    /// Тот же тип для другого окна: створки — его собственные (или по его ширине), у окна в пол — без подоконника.
    static func adapted(_ spec: WindowSpec, to target: PlanSegment) -> WindowSpec {
        var result = spec
        result.sashes = target.window?.sashes
            ?? WindowSpec.typicalSashes(width: target.length, opener: spec.sashes.first(where: \.opens) ?? .tiltTurn)
        if target.isFloorWindow { result.sill = false }
        return result
    }
}

// MARK: - Тип внутри формы проёма

/// Тип окна или двери внутри формы проёма (редактор плана): готовые наборы, те же разделы, подсказки и цена,
/// что в `OpeningTypeSheet`, но пишет в форму — план меняется только по «Готово» формы (и отменяется как одна правка).
struct OpeningTypeEditor: View {
    @EnvironmentObject private var store: AppStore
    let kind: PlanSegment.Kind
    let width: Double
    let height: Double
    /// Низ окна от пола, м.
    let sill: Double
    /// Комната — для подсказок (санузел, детская); nil — без них.
    var plan: FloorPlan? = nil
    @Binding var window: WindowSpec?
    @Binding var door: DoorSpec?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if kind == .window {
                    OpeningPresetsRow(chips: Self.chips(OpeningTypeSheet.windowPresetSpecs(width: width, floor: sill < 0.1), current: window?.typeOnly) { window = OpeningTypeSheet.keepingPrice($0, window) })
                    WindowTypeForm(spec: windowBinding, width: width, height: height, floorWindow: sill < 0.1)
                } else if kind == .door {
                    OpeningPresetsRow(chips: Self.chips(OpeningTypeSheet.doorPresetSpecs(width: width), current: door?.typeOnly) { door = OpeningTypeSheet.keepingPrice($0, door) })
                    DoorTypeForm(spec: doorBinding)
                }
                if let plan {
                    OpeningHints(segment: segment, plan: plan, city: store.userRegion?.city ?? store.projectCity,
                                 latitude: store.userRegion?.latitude ?? 55.75, house: store.objectKind == .house)
                }
                OpeningPriceCard(lines: lines, regionLabel: RegionPriceFactor.label(regionName: store.userRegion?.region, city: store.userRegion?.city ?? store.projectCity),
                                 own: segment.ownPrice != nil)
                OpeningOwnPriceCard(window: kind == .window, price: kind == .window ? windowBinding.ownPrice : doorBinding.ownPrice)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .navigationTitle(kind == .window ? "Тип окна".tr : "Тип двери".tr)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Открыли тип — значит, выбирают: без типа берём типовой, чтобы цена была видна сразу.
            if kind == .window && window == nil { window = OpeningTypeSheet.defaultWindow(for: segment) }
            if kind == .door && door == nil { door = OpeningTypeSheet.defaultDoor(for: segment) }
        }
    }

    private static func chips<Spec: Equatable>(_ presets: [(title: String, icon: String, spec: Spec)], current: Spec?, set: @escaping (Spec) -> Void) -> [OpeningPresetChip] {
        presets.map { preset in
            OpeningPresetChip(title: preset.title, icon: preset.icon, selected: current == preset.spec) {
                withAnimation(.snappy) { set(preset.spec) }
            }
        }
    }

    /// Проём с этими размерами и типом — для цены и подсказок.
    private var segment: PlanSegment {
        PlanSegment(kind: kind == .window ? .window : .door, start: PlanPoint(x: 0, y: 0), end: PlanPoint(x: max(0.1, width), y: 0),
                    height: max(0.1, height), elevation: kind == .window ? max(0, sill) : 0,
                    window: kind == .window ? window : nil, door: kind == .door ? door : nil)
    }

    private var lines: [OpeningPriceLine] { store.openingLines(segment).lines }

    private var windowBinding: Binding<WindowSpec> {
        Binding(get: { window ?? OpeningTypeSheet.defaultWindow(for: segment) }, set: { window = $0 })
    }

    private var doorBinding: Binding<DoorSpec> {
        Binding(get: { door ?? OpeningTypeSheet.defaultDoor(for: segment) }, set: { door = $0 })
    }
}

// MARK: - Шапка

private struct OpeningHeaderCard: View {
    let segment: PlanSegment
    let kind: PlanSegment.Kind
    let roomName: String
    /// Как обмерили комнату: «скан, ±2–3 см». Уже переведено.
    let accuracy: String
    let typeLabel: String?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 48, height: 48)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "%@ %lld × %lld см".tr, kindTitle, Int((segment.length * 100).rounded()), Int((segment.height * 100).rounded())))
                    .font(.headline).foregroundStyle(Theme.ink).monospacedDigit()
                Text(roomName + " · " + accuracy).font(.footnote).foregroundStyle(Theme.muted)
                if kind != .opening {
                    Text(typeLabel ?? "Тип не выбран".tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(20)
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch kind {
        case .window: return "window.vertical.closed"
        case .door: return "door.left.hand.open"
        case .opening, .wall: return "rectangle.portrait"
        }
    }

    private var kindTitle: String {
        switch kind {
        case .window: return "Окно".tr
        case .door: return "Дверь".tr
        case .opening, .wall: return "Проём".tr
        }
    }
}

// MARK: - Готовые наборы

struct OpeningPresetChip: Identifiable {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    var id: String { title }
}

private struct OpeningPresetsRow: View {
    let chips: [OpeningPresetChip]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Готовые наборы".tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chips) { chip in
                        GlassChip(chip.title, icon: chip.icon, selected: chip.selected, action: chip.action)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

/// «Похоже, это входная · Сделать входной»: дверь без второй стороны в квартире из нескольких комнат.
/// Подсказка, а не автозамена: вид двери меняется только по нажатию.
struct EntranceDoorChip: View {
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                Text("Похоже, это входная").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text("Сделать входной").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent).lineLimit(1)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(Theme.accentTint, in: MaketPlate())
            .contentShape(MaketPlate())
        }
        .buttonStyle(PremiumPressStyle())
        .accessibilityHint(Text("Стальная входная дверь с порогом"))
    }
}

// MARK: - Карточка раздела формы

struct OpeningFormCard<Content: View>: View {
    let title: String
    var detail: String? = nil
    let content: Content

    init(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                .accessibilityAddTraits(.isHeader)
            content
            if let detail {
                Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(20)
    }
}

/// Вариант с пояснением: кружок‑отметка, название и строка «чем хорош».
private struct OpeningOptionRow: View {
    let title: String
    let note: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Theme.accent : Theme.faint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(note.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Переключатель строки формы.
private struct OpeningToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink) }
            .tint(Theme.accent)
    }
}

// MARK: - Окно

struct WindowTypeForm: View {
    @Binding var spec: WindowSpec
    let width: Double
    let height: Double
    let floorWindow: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OpeningFormCard("Рама") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(WindowProfile.allCases) { profile in
                        OpeningOptionRow(title: OpeningLabels.profileName(profile), note: OpeningLabels.profileNote(profile), selected: spec.profile == profile) {
                            spec.profile = profile
                            // Стеклопакет — из тех, что профиль держит (холодный алюминий — одинарное стекло или тонкий однокамерный).
                            if !profile.glazings.contains(spec.glazing) { spec.glazing = profile.typicalGlazing }
                        }
                    }
                }
            }
            OpeningFormCard("Стеклопакет", detail: OpeningLabels.glazingNote(spec.glazing)) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(spec.profile.glazings) { glazing in
                            GlassChip(OpeningLabels.glazingName(glazing), selected: spec.glazing == glazing) { spec.glazing = glazing }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            WindowSashesCard(sashes: $spec.sashes, width: width, height: height)
            OpeningFormCard("Комплектация") {
                VStack(spacing: 10) {
                    if !floorWindow { OpeningToggle(title: "Подоконник", isOn: $spec.sill) }
                    OpeningToggle(title: "Откосы", isOn: $spec.slopes)
                    OpeningToggle(title: "Отлив", isOn: $spec.ebb)
                    OpeningToggle(title: "Москитная сетка", isOn: $spec.mosquitoNet)
                }
            }
            WindowColorCard(color: $spec.colorOutside)
        }
    }
}

/// Створки: рисунок окна, касание меняет открывание створки, − / + — их число.
private struct WindowSashesCard: View {
    @Binding var sashes: [WindowSash]
    let width: Double
    let height: Double

    var body: some View {
        OpeningFormCard("Створки", detail: "Нажмите на створку — поменяете открывание") {
            SashStrip(sashes: $sashes, aspect: width / max(0.3, height))
            HStack(spacing: 10) {
                Text(String(format: "Створок: %lld".tr, sashes.count)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 8)
                stepButton("minus", label: "Меньше створок", enabled: sashes.count > 1) { sashes.removeLast() }
                stepButton("plus", label: "Больше створок", enabled: sashes.count < 6) { sashes.append(sashes.last == .slide ? .slide : .fixed) }
            }
            Text(legend).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var legend: String {
        sashes.enumerated().map { "\($0.offset + 1) — \(OpeningLabels.sashName($0.element).tr.lowercased())" }.joined(separator: ", ")
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { action() } } label: {
            Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(enabled ? Theme.ink : Theme.faint)
                .frame(width: 44, height: 34).quietPlate()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(label.tr))
    }
}

/// Окно, разделённое на створки, со знаком открывания на каждой — как рисуют оконщики: линии сходятся к петлям.
/// Нажатие по створке: глухая → поворотная → поворотно‑откидная → откидная → раздвижная → глухая.
struct SashStrip: View {
    @Binding var sashes: [WindowSash]
    /// Ширина окна к высоте — рисунок похож на настоящее окно.
    let aspect: Double

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(sashes.enumerated()), id: \.offset) { index, sash in
                Button { cycle(index) } label: {
                    SashCell(sash: sash, hingeLeft: hingeLeft(index))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(format: "Створка %lld: %@".tr, index + 1, OpeningLabels.sashName(sash).tr)))
                .accessibilityHint(Text("Нажмите, чтобы сменить открывание".tr))
            }
        }
        .padding(5)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.ink.opacity(0.75), lineWidth: 3))
        .aspectRatio(CGFloat(min(3.2, max(0.55, aspect))), contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: 190)
    }

    /// Петли — у края окна: створки левой половины открываются от левого края, правой — от правого.
    private func hingeLeft(_ index: Int) -> Bool {
        sashes.count == 1 || Double(index) < Double(sashes.count - 1) / 2
    }

    private func cycle(_ index: Int) {
        guard sashes.indices.contains(index) else { return }
        let order: [WindowSash] = [.fixed, .turn, .tiltTurn, .tilt, .slide]
        let current = order.firstIndex(of: sashes[index]) ?? 0
        Haptics.selection()
        withAnimation(.snappy) { sashes[index] = order[(current + 1) % order.count] }
    }
}

private struct SashCell: View {
    let sash: WindowSash
    let hingeLeft: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(sash == .fixed ? Color(red: 0.90, green: 0.95, blue: 0.99) : Color(red: 0.84, green: 0.92, blue: 0.98))
            SashSymbol(sash: sash, hingeLeft: hingeLeft)
                .stroke(Theme.paperInk.opacity(0.65), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: sash == .slide ? [] : [5, 3]))
                .padding(8)
            Rectangle().strokeBorder(Theme.paperInk.opacity(0.7), lineWidth: 2)
            if AppLanguage.isRussian {
                Text(OpeningLabels.sashLetter(sash)).font(.footnote.weight(.heavy)).foregroundStyle(Theme.paperInk)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.white.opacity(0.9), in: MaketPlate())
                    .padding(.bottom, 6)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Знак открывания створки: поворотная — треугольник вершиной к петлям, откидная — вершиной вниз, раздвижная — стрелка ⇄.
private struct SashSymbol: Shape {
    let sash: WindowSash
    let hingeLeft: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let hingeX = hingeLeft ? rect.minX : rect.maxX
        let handleX = hingeLeft ? rect.maxX : rect.minX
        func turn() {
            path.move(to: CGPoint(x: handleX, y: rect.minY))
            path.addLine(to: CGPoint(x: hingeX, y: rect.midY))
            path.addLine(to: CGPoint(x: handleX, y: rect.maxY))
        }
        func tilt() {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        switch sash {
        case .fixed:
            break
        case .turn:
            turn()
        case .tilt:
            tilt()
        case .tiltTurn:
            turn()
            tilt()
        case .slide:
            let inset = rect.width * 0.18, head = min(8, rect.width * 0.12)
            path.move(to: CGPoint(x: rect.minX + inset, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.midY))
            path.move(to: CGPoint(x: rect.minX + inset + head, y: rect.midY - head))
            path.addLine(to: CGPoint(x: rect.minX + inset, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX + inset + head, y: rect.midY + head))
            path.move(to: CGPoint(x: rect.maxX - inset - head, y: rect.midY - head))
            path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - inset - head, y: rect.midY + head))
        }
        return path
    }
}

/// Цвет снаружи: белый, типовые ламинации и свой (RAL).
private struct WindowColorCard: View {
    @Binding var color: String?

    private struct Option: Identifiable {
        let title: String
        /// Что записать в `colorOutside`: nil — белый.
        let value: String?
        let swatch: Color
        var id: String { title }
    }

    private static let options: [Option] = [
        Option(title: "Белый", value: nil, swatch: Color.white),
        Option(title: "Антрацит RAL 7016", value: "Антрацит RAL 7016", swatch: Color(red: 0.22, green: 0.24, blue: 0.26)),
        Option(title: "Золотой дуб", value: "Золотой дуб", swatch: Color(red: 0.72, green: 0.50, blue: 0.27)),
        Option(title: "Орех", value: "Орех", swatch: Color(red: 0.42, green: 0.27, blue: 0.16))
    ]

    var body: some View {
        OpeningFormCard("Цвет снаружи", detail: isWhite ? nil : "Не белый — это ламинация плёнкой или покраска: дороже и дольше изготовление.") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.options) { option in
                        swatchChip(option.title, swatch: option.swatch, selected: current == option.value) { color = option.value }
                    }
                }
                .padding(.vertical, 2)
            }
            TextField("Свой цвет, например RAL 8017".tr, text: custom)
                .textInputAutocapitalization(.sentences)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .fieldSurface(12)
        }
    }

    private var current: String? {
        let value = (color ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private var isWhite: Bool { current == nil }

    private var isPreset: Bool { Self.options.contains { $0.value == current } }

    /// Своё значение (не из набора); набор — поле пустое.
    private var custom: Binding<String> {
        Binding(get: { isPreset ? "" : (color ?? "") },
                set: { value in color = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value })
    }

    private func swatchChip(_ title: String, swatch: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 6) {
                Circle().fill(swatch).frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(Theme.ink.opacity(0.2), lineWidth: 1))
                Text(title.tr).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
            .padding(.leading, 8).padding(.trailing, 13)
            .frame(minHeight: 44)
            .background {
                MaketChoicePlate(selected: selected)
            }
            .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Дверь

struct DoorTypeForm: View {
    @Binding var spec: DoorSpec
    /// Толщина стены в проёме по скану, м (nil — не измерена): по ней — доборы.
    var wallThickness: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OpeningFormCard("Вид двери", detail: Self.kindNote(spec.kind)) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(DoorKind.allCases) { kind in
                            GlassChip(OpeningLabels.doorKindName(kind), icon: Self.icon(kind), selected: spec.kind == kind) { setKind(kind) }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            OpeningFormCard("Полотно", detail: Self.materialNote(spec.material)) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(spec.kind.materials) { material in
                            GlassChip(OpeningLabels.doorMaterialName(material), selected: spec.material == material) { spec.material = material }
                        }
                    }
                    .padding(.vertical, 2)
                }
                PillSegmented(selection: $spec.leaves,
                              segments: [PillSegment("Одна створка", value: 1), PillSegment("Две створки", value: 2)],
                              style: .neutral)
            }
            DoorKitCard(spec: $spec, wallThickness: wallThickness)
        }
    }

    private func setKind(_ kind: DoorKind) {
        spec.kind = kind
        if !kind.materials.contains(spec.material) { spec.material = kind.defaultMaterial }
        if kind == .sliding || kind == .pocket { spec.opensOut = false }
        if kind == .entrance || kind == .balcony { spec.threshold = true }
    }

    static func icon(_ kind: DoorKind) -> String {
        switch kind {
        case .interior: return "door.left.hand.closed"
        case .entrance: return "lock.shield"
        case .balcony: return "door.french.closed"
        case .sliding: return "door.sliding.right.hand.closed"
        case .pocket: return "rectangle.portrait.and.arrow.right"
        }
    }

    static func kindNote(_ kind: DoorKind) -> String {
        switch kind {
        case .interior: return "Распашная в комнату: нужен свободный угол под створку."
        case .entrance: return "Стальная дверь в квартиру или дом: класс защиты и утепление — по месту."
        case .balcony: return "Из того же профиля, что окна, со стеклопакетом и порогом."
        case .sliding: return "Полотно едет вдоль стены: рядом не ставьте розетки и выключатели."
        case .pocket: return "Полотно уходит в стену: кассету ставят до штукатурки."
        }
    }

    static func materialNote(_ material: DoorMaterial) -> String {
        switch material {
        case .laminate: return "Самая недорогая, боится влаги и ударов."
        case .ecoVeneer: return "Плёнка под дерево: практично и недорого."
        case .veneer: return "Тонкий слой натурального дерева: красиво, дороже."
        case .solidWood: return "Цельное дерево: тяжёлая и дорогая, служит долго."
        case .enamel: return "Крашеная гладкая: под любой цвет стен."
        case .glass: return "Закалённое стекло: светло, но слышно всё."
        case .steel: return "Сталь с утеплителем: для квартиры в подъезде."
        case .steelThermo: return "С терморазрывом: не промерзает, для улицы."
        case .pvc: return "Тёплая и недорогая, как пластиковые окна."
        case .aluminium: return "Прочная и узкая рама, для больших остеклений."
        }
    }
}

/// Коробка, наличники, доборы, порог и открывание наружу.
private struct DoorKitCard: View {
    @Binding var spec: DoorSpec
    let wallThickness: Double?

    var body: some View {
        OpeningFormCard("Коробка и наличники", detail: "Коробка закрывает 7–8 см стены. Стена толще — нужны доборы.") {
            VStack(spacing: 10) {
                if let wallThickness { scannedWall(wallThickness) }
                if spec.kind != .sliding && spec.kind != .pocket {
                    OpeningToggle(title: "Открывается наружу", isOn: $spec.opensOut)
                }
                OpeningToggle(title: "Наличники с двух сторон", isOn: $spec.trimBothSides)
                OpeningToggle(title: "Порог", isOn: $spec.threshold)
                OpeningToggle(title: "Доборы", isOn: hasExtension)
                if let extra = spec.extensionCm {
                    HStack(spacing: 10) {
                        Text(String(format: "Ширина доборов: %lld см".tr, Int(extra.rounded()))).font(.subheadline).foregroundStyle(Theme.inkSecondary).monospacedDigit()
                        Spacer(minLength: 8)
                        stepButton("minus", label: "Уже", enabled: extra > 5) { spec.extensionCm = max(5, extra - 5) }
                        stepButton("plus", label: "Шире", enabled: extra < 40) { spec.extensionCm = min(40, extra + 5) }
                    }
                }
            }
        }
    }

    private var hasExtension: Binding<Bool> {
        Binding(get: { spec.extensionCm != nil }, set: { on in
            spec.extensionCm = on ? (spec.extensionCm ?? wallThickness.flatMap { DoorSpec.suggestedExtensionCm(wallThickness: $0) } ?? 10) : nil
        })
    }

    /// «Толщина стены 18 см · из скана» и подсказка, нужны ли доборы.
    private func scannedWall(_ thickness: Double) -> some View {
        let suggested = DoorSpec.suggestedExtensionCm(wallThickness: thickness)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(format: "Толщина стены: %lld см".tr, Int((thickness * 100).rounded())))
                .font(.subheadline).foregroundStyle(Theme.inkSecondary).monospacedDigit()
            Text("из скана".tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Theme.accentTint, in: MaketPlate())
            Spacer(minLength: 8)
            if let suggested, spec.extensionCm != suggested {
                Button {
                    Haptics.selection()
                    spec.extensionCm = suggested
                } label: {
                    Text(String(format: "Доборы %lld см".tr, Int(suggested.rounded()))).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minHeight: 34)
                }
                .buttonStyle(.quiet)
            }
        }
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(enabled ? Theme.ink : Theme.faint)
                .frame(width: 44, height: 34).quietPlate()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(label.tr))
    }
}

// MARK: - Подсказки по нормам

/// Короткие подсказки — только те, что к месту: тепло окна для климата, широкие створки, окно в пол, детская,
/// монтаж по ГОСТ 30971, полотно под проём, санузел, улица, раздвижная и пенал. Внизу — всегда про замер.
struct OpeningHints: View {
    let segment: PlanSegment
    let plan: FloorPlan
    let city: String
    let latitude: Double
    /// Объект — дом: входная дверь ведёт на улицу.
    var house = false

    struct Hint: Identifiable {
        let text: String
        var warning = false
        var id: String { text }
    }

    var body: some View {
        let hints = Self.hints(segment: segment, plan: plan, city: city, latitude: latitude, house: house)
        VStack(alignment: .leading, spacing: 10) {
            Text("Подсказки".tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                .accessibilityAddTraits(.isHeader)
            ForEach(hints) { hint in
                Label {
                    Text(hint.text).font(.footnote).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: hint.warning ? "exclamationmark.triangle.fill" : "lightbulb")
                        .foregroundStyle(hint.warning ? Theme.danger : Theme.accent)
                }
            }
            Text(verbatim: MeasureWords.title(MeasureReport(plan)) + ". " + MeasureWords.orderNote.tr)
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(20)
    }

    static func hints(segment: PlanSegment, plan: FloorPlan, city: String, latitude: Double, house: Bool = false) -> [Hint] {
        let room = RoomKind.detect(plan: plan, proposal: plan.proposals.last)
        if segment.kind == .window, let spec = segment.window { return windowHints(spec, segment: segment, room: room, city: city, latitude: latitude) }
        if segment.kind == .door, let spec = segment.door { return doorHints(spec, segment: segment, room: room, house: house) }
        return []
    }

    private static func windowHints(_ spec: WindowSpec, segment: PlanSegment, room: RoomKind, city: String, latitude: Double) -> [Hint] {
        var hints: [Hint] = []
        if spec.profile == .aluminiumCold {
            hints.append(Hint(text: "Холодный алюминий не держит тепло — только для балкона, лоджии или веранды без отопления.".tr, warning: true))
        } else {
            // СП 50.13330: окну нужно R ≥ 0,00005·ГСОП + 0,3 — та же формула и ГСОП города, что у энергоаудита дома.
            let gsop = EnergyAudit.gsop(city: city, latitude: latitude)
            let need = WindowGlazing.requiredR(gsop: gsop)
            let ok = spec.isWarmEnough(gsop: gsop)
            let place = city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Ваш климат".tr : city
            hints.append(Hint(text: String(format: "%@: окну нужно R ≥ %@ м²·°С/Вт. %@ — %@".tr, place,
                                           CalculationEngine.format((need * 100).rounded() / 100),
                                           OpeningLabels.glazingName(spec.glazing).tr, (ok ? "подходит" : "будет холодно у стекла").tr),
                              warning: !ok))
        }
        if spec.hasHeavySash(windowWidth: segment.length) {
            hints.append(Hint(text: "Створка шире 90 см тяжёлая и провисает — разделите импостом.".tr, warning: true))
        }
        if segment.isFloorWindow {
            hints.append(Hint(text: "Окно в пол: снизу закалённое стекло или триплекс — безопаснее.".tr))
        }
        if room == .kids && spec.openingSashes > 0 {
            hints.append(Hint(text: "В детской поставьте детский замок на ручку окна.".tr))
        }
        if spec.profile != .aluminiumCold {
            hints.append(Hint(text: "Монтаж по ГОСТ 30971: лента внутри, пена, паропроницаемая лента снаружи — иначе шов промерзает и откосы сыреют.".tr))
        }
        return hints
    }

    private static func doorHints(_ spec: DoorSpec, segment: PlanSegment, room: RoomKind, house: Bool) -> [Hint] {
        var hints: [Hint] = []
        let opening = Int((segment.length * 1000).rounded())
        if spec.kind.isInteriorFamily && spec.leaves == 1 {
            if let leaf = DoorSpec.suggestedLeafMM(openingMM: opening) {
                hints.append(Hint(text: String(format: "Проём %@ мм → полотно %@ мм (коробка 25–30 мм и зазоры)".tr, "\(opening)", "\(leaf)")))
            } else {
                hints.append(Hint(text: "Нестандартный проём: полотно на заказ или расширение проёма.".tr, warning: true))
            }
        }
        if room == .bathroom && spec.kind.isInteriorFamily {
            hints.append(Hint(text: "В санузел обычно ставят полотно 600–700 мм с WC‑фиксатором. Оставьте зазор 1–1,5 см под дверью — для вытяжки.".tr))
        }
        if spec.kind == .entrance {
            hints.append(Hint(text: "Класс взломостойкости: 1 — простые инструменты, эконом; 2 — стандарт для квартиры; 3 — повышенный, броненакладки; 4 — сейф‑дверь.".tr))
            if house && spec.material != .steelThermo {
                hints.append(Hint(text: "Дверь на улицу — с терморазрывом, иначе зимой иней на полотне.".tr, warning: true))
            }
        }
        if spec.kind == .balcony && !spec.threshold {
            hints.append(Hint(text: "Балконной двери нужен порог — без него дует и затекает вода.".tr, warning: true))
        }
        if spec.kind == .sliding {
            hints.append(Hint(text: "Раздвижной нужен участок стены рядом: без розеток, выключателей и мебели на пути полотна.".tr))
        }
        if spec.kind == .pocket {
            hints.append(Hint(text: "Пенал ставят до штукатурки: в стене нужна кассета, эту стену потом не штробят.".tr))
        }
        return hints
    }
}

// MARK: - Цена

/// Цена изделия по ориентиру: итог, материал и работа, строки «из чего цена», регион и пометка «ориентир».
/// «Своя цена»: сколько стоит окно по счёту — само и с установкой. Пустое поле — примерная цена.
struct OpeningOwnPriceCard: View {
    let window: Bool
    @Binding var price: OpeningOwnPrice?
    @State private var item = ""
    @State private var whole = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Своя цена").font(.headline).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if price?.isEmpty == false {
                    Button("Вернуть примерную") { item = ""; whole = ""; price = nil }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            Text("Есть счёт — впишите сумму за одну штуку: она заменит примерную и в смете.").captionStyle().fixedSize(horizontal: false, vertical: true)
            field(window ? "Окно, ₽" : "Дверь, ₽", $item)
            field("С установкой, ₽", $whole)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .onAppear {
            guard !loaded else { return }
            loaded = true
            item = text(price?.item)
            whole = text(price?.withInstall)
        }
        .onChange(of: item) { _, _ in write() }
        .onChange(of: whole) { _, _ in write() }
    }

    private func text(_ value: Double?) -> String { value.map { String(Int($0.rounded())) } ?? "" }

    private func number(_ text: String) -> Double? {
        let digits = text.filter { !$0.isWhitespace }
        return digits.isEmpty ? nil : CalculationEngine.parse(digits)
    }

    private func write() {
        let own = OpeningOwnPrice(item: number(item), withInstall: number(whole))
        price = own.isEmpty ? nil : own
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(title.tr).font(.body).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            TextField("примерно".tr, text: text).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                .font(.headline.monospacedDigit()).frame(maxWidth: 150)
        }
        .padding(.horizontal, 14).frame(minHeight: 52)
        .fieldSurface(14)
    }
}

struct OpeningPriceCard: View {
    let lines: [OpeningPriceLine]
    let regionLabel: String
    /// Цена из счёта, а не примерная.
    var own = false
    @State private var expanded = false

    var body: some View {
        let total = lines.reduce(0) { $0 + $1.total }
        let material = lines.reduce(0) { $0 + $1.material }
        let labor = lines.reduce(0) { $0 + $1.labor }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Цена".tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text((own ? "ваша цена" : "примерно").tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.accentTint, in: MaketPlate())
            }
            Text(total > 0 ? (own ? "" : "≈ ") + CalculationEngine.money(total) : "—")
                .maketFont(30, .heavy, relativeTo: .title).monospacedDigit().tracking(-0.6).foregroundStyle(Theme.ink)
            HStack(spacing: 10) {
                part("Изделие и материалы", material)
                part("Работа", labor)
            }
            if !lines.isEmpty {
                Button { Haptics.tap(); withAnimation(.snappy) { expanded.toggle() } } label: {
                    HStack {
                        Text(expanded ? "Скрыть расчёт".tr : "Из чего цена".tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded {
                    VStack(spacing: 8) {
                        ForEach(lines) { line in OpeningPriceLineRow(line: line) }
                    }
                    .transition(.opacity)
                }
            }
            Text(OpeningCatalog.priceNote.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if !regionLabel.isEmpty {
                Label(regionLabel, systemImage: "mappin.and.ellipse").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(20)
    }

    private func part(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            Text(CalculationEngine.money(value)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct OpeningPriceLineRow: View {
    let line: OpeningPriceLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(line.title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text("\(CalculationEngine.format((line.quantity * 100).rounded() / 100)) \(line.unit.tr) × \(CalculationEngine.money(line.materialRate + line.laborRate))")
                    .font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            }
            Spacer(minLength: 8)
            Text(CalculationEngine.money(line.total)).font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

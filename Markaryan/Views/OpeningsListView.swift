import SwiftUI

// MARK: - Все окна и двери

/// Все окна и двери квартиры (или комнат этажа в студии): по комнатам — марка, тип, размер и цена по ориентиру;
/// итоги, «этот тип — всем окнам / межкомнатным дверям» и «Замер и монтаж»: ведомость замерщику (без цены),
/// оконные и дверные компании рядом из Apple Карт, партнёры города. Общая дверь двух комнат считается один раз.
///
/// Открывается листом: свой NavigationStack и «Готово». `onEdit(план, проём)` — тип открывает хозяин; без него лист
/// сам открывает `OpeningTypeSheet` и пишет правку через `onSave` (нет — `AppStore.savePlan`).
struct OpeningsListView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let plans: [FloorPlan]
    let onEdit: ((UUID, UUID) -> Void)?
    let onSave: ((FloorPlan) -> Void)?
    /// Вторая сторона общей двери после «Тип и цена» (студия — тем же шагом «Отменить»); nil — как `onSave`.
    let onTwin: ((FloorPlan) -> Void)?

    @State private var editing: OpeningEditTarget? = nil
    @State private var applyRequest: OpeningApplyRequest? = nil
    /// Цены всех проёмов считаются, когда поменялись комнаты или цены, а не при каждой перерисовке.
    @State private var kept = Kept<ModelKey, (OpeningsListModel, Set<UUID>)>()
    private struct ModelKey: Equatable {
        let prices: Int
        let names: [String]
        let edited: [Date?]
        let openings: [[PlanSegment]]
    }
    /// Страницей (PlaceScreen): стек и «Назад» уже есть; листом — свой стек и «Готово».
    private let embedded: Bool

    init(plans: [FloorPlan], onEdit: ((UUID, UUID) -> Void)? = nil, onSave: ((FloorPlan) -> Void)? = nil,
         onTwin: ((FloorPlan) -> Void)? = nil, embedded: Bool = false) {
        self.embedded = embedded
        self.plans = plans
        self.onEdit = onEdit
        self.onSave = onSave
        self.onTwin = onTwin
    }

    var body: some View {
        let plans = current
        let (model, entrance) = kept.value(ModelKey(prices: store.quoteKey, names: plans.map(\.name), edited: plans.map(\.editedAt), openings: plans.map(\.segments))) {
            (OpeningsListModel(plans: plans) { store.openingLines($0).lines }, entranceIDs)
        }
        return SheetStack(on: !embedded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.rooms.isEmpty {
                        empty
                    } else {
                        OpeningsSummaryCard(model: model, regionLabel: regionLabel)
                        applyButtons(model)
                        ForEach(model.rooms) { room in roomSection(room, entrance: entrance) }
                        OpeningsMeasureCard(text: Self.scheduleText(model, address: address, city: store.projectCityOrNil), scope: workScope(model),
                                            hasWindows: model.windowsCount > 0, hasDoors: model.doorsCount > 0)
                        // Партнёрам — город, не адрес: точный адрес человек даёт сам, когда договорится.
                        PartnerOfferSection(category: model.windowsCount > 0 ? "windows" : "doors",
                                            summary: Self.scheduleText(model, address: "", city: store.projectCityOrNil))
                    }
                }
                .padding(20)
            }
            .background(Theme.background)
            .pageTitle("Окна и двери")
            .windowBar(shown: !embedded) { dismiss() }
            .sheet(item: $editing) { target in
                OpeningTypeSheet(plan: binding(target), segmentID: target.segmentID, onTwin: { other in writeTwin(other) })
            }
            .confirmationDialog(applyTitle, isPresented: applying, titleVisibility: .visible, presenting: applyRequest) { request in
                Button("Применить") { apply(request) }
                Button("Отмена", role: .cancel) {}
            } message: { request in
                Text(applyMessage(request))
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Данные

    /// Планы как сейчас: без хозяина — свежие из хранилища (после правки типа здесь же), иначе — от хозяина.
    private var current: [FloorPlan] {
        guard onSave == nil && onEdit == nil else { return plans }
        return plans.map { plan in store.floorPlans.first { $0.id == plan.id } ?? plan }
    }

    private var regionLabel: String {
        store.priceCity.note
    }

    private var address: String { store.passport.address.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Двери, похожие на входную (`OpeningTwins.entranceCandidates`): ищем по всем комнатам объекта — в листе может
    /// быть одна комната, а вторая сторона двери видна только из соседней.
    private var entranceIDs: Set<UUID> {
        OpeningTwins.entranceCandidates(in: OpeningTypeSheet.withAllRooms(current, store: store.floorPlans))
    }

    private var applying: Binding<Bool> {
        Binding(get: { applyRequest != nil }, set: { if !$0 { applyRequest = nil } })
    }

    private var applyTitle: String {
        guard let request = applyRequest else { return "" }
        return String(format: "Применить тип «%@» к %lld шт.?".tr, request.label, request.count)
    }

    /// Что останется своим у каждого проёма: у окон — створки и размеры, у дверей ещё доборы, порог и открывание.
    private func applyMessage(_ request: OpeningApplyRequest) -> String {
        let text = request.door != nil
            ? "Створки, доборы, порог и сторона открывания у каждой двери останутся своими."
            : "Створки и размеры у каждого проёма останутся своими."
        return text.tr
    }

    // MARK: Экран

    private var empty: some View {
        MaketEmptyState(symbol: "window.vertical.closed", title: plans.isEmpty ? "Сначала добавьте комнату" : "Окон и дверей ещё нет",
                        text: plans.isEmpty ? "Окна и двери комнат соберутся здесь: виды, цены и список для замерщика."
                                            : "Добавьте их на плане комнаты — здесь появятся виды, цены и список для замерщика.",
                        button: plans.isEmpty ? "Добавить комнату" : (plans.count == 1 ? "Открыть комнату" : "Все комнаты"), icon: plans.isEmpty ? "plus" : "arrow.right") {
            if !embedded { dismiss() }
            AppNavigator.shared.open(plans.isEmpty ? .addRoom : (plans.count == 1 ? .room(plans[0].id, .dims) : .allRooms))
        }
    }

    private func roomSection(_ room: OpeningsListModel.Room, entrance: Set<UUID>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(room.name.tr).font(.headline).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(room.rows) { row in
                OpeningsListRowView(row: row) { edit(row) }
                    .contextMenu {
                        if let offer = request(from: row) {
                            Button { applyRequest = offer } label: {
                                Label(row.segment.kind == .window ? "Этот тип — всем окнам".tr : "Этот тип — всем межкомнатным дверям".tr,
                                      systemImage: "square.on.square")
                            }
                        }
                    }
                if entrance.contains(row.id) && Self.mayBeEntrance(row.segment) {
                    EntranceDoorChip { makeEntrance(row) }
                        .padding(.leading, 12)
                }
            }
        }
    }

    /// «Всем окнам — как у ОК‑1» и «Всем межкомнатным дверям — как у Д‑1»: по первому проёму с выбранным типом.
    @ViewBuilder private func applyButtons(_ model: OpeningsListModel) -> some View {
        let rows = model.rooms.flatMap(\.rows)
        let windowSource = rows.first { $0.segment.kind == .window && $0.segment.window != nil }
        let doorSource = rows.first { $0.segment.kind == .door && $0.segment.door?.kind == .interior && $0.sharedWith == nil }
        let windowRequest = windowSource.flatMap(request(from:))
        let doorRequest = doorSource.flatMap(request(from:))
        if windowRequest != nil || doorRequest != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let windowRequest, let windowSource {
                    applyButton(String(format: "Всем окнам — как у %@".tr, windowSource.mark), detail: windowRequest.label) { applyRequest = windowRequest }
                }
                if let doorRequest, let doorSource {
                    applyButton(String(format: "Всем межкомнатным дверям — как у %@".tr, doorSource.mark), detail: doorRequest.label) { applyRequest = doorRequest }
                }
            }
        }
    }

    private func applyButton(_ title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.on.square").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                }
                Spacer(minLength: 8)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    // MARK: Правки

    /// Кандидат во входные: дверь с полотном без типа или межкомнатная (входную и балконную не трогаем).
    static func mayBeEntrance(_ segment: PlanSegment) -> Bool {
        guard segment.isDoorLeaf else { return false }
        guard let kind = segment.door?.kind else { return true }
        return kind == .interior
    }

    /// Получит тип «всем межкомнатным»: дверь межкомнатная или без типа. Сторона без типа у общей двери, чья вторая
    /// сторона — балконная, раздвижная или входная, не межкомнатная: иначе одна дверь станет двумя разными.
    static func takesInteriorType(_ target: PlanSegment, twin: PlanSegment?) -> Bool {
        guard target.kind == .door else { return false }
        return (target.door?.kind ?? twin?.door?.kind ?? .interior) == .interior
    }

    /// «Сделать входной»: тип как у готового набора «Входная в квартиру» («в дом» — для дома). Сменить — нажатием на строку.
    private func makeEntrance(_ row: OpeningsListModel.Row) {
        guard var plan = current.first(where: { $0.id == row.planID }),
              let index = plan.segments.firstIndex(where: { $0.id == row.id }) else { return }
        plan.segments[index].door = OpeningTypeSheet.entranceDoor(house: store.objectKind == .house)
        plan.editedAt = Date()
        write(plan)
        Haptics.success()
    }

    private func edit(_ row: OpeningsListModel.Row) {
        // Вторая сторона общей двери: тип правим у той, что посчитана, — иначе правка не попадёт в итог.
        var planID = row.planID, segmentID = row.id
        if row.sharedWith != nil, let twin = OpeningTwins.twin(of: row.id, in: current) {
            planID = twin.planID
            segmentID = twin.segmentID
        }
        if let onEdit { onEdit(planID, segmentID); return }
        guard let plan = current.first(where: { $0.id == planID }) else { return }
        editing = OpeningEditTarget(planID: planID, segmentID: segmentID, snapshot: plan)
    }

    private func binding(_ target: OpeningEditTarget) -> Binding<FloorPlan> {
        Binding(get: { current.first { $0.id == target.planID } ?? target.snapshot },
                set: { write($0) })
    }

    private func write(_ plan: FloorPlan) {
        if let onSave { onSave(plan) } else { store.savePlan(plan) }
    }

    /// Вторая сторона общей двери: хозяину списка, если её комната у него (студия держит свою копию плана — иначе
    /// следующая правка той комнаты записала бы старую дверь поверх); иначе — в хранилище объекта, как раньше.
    private func writeTwin(_ other: FloorPlan) {
        if plans.contains(where: { $0.id == other.id }), let owner = onTwin ?? onSave {
            owner(other)
        } else if store.floorPlans.contains(where: { $0.id == other.id }) {
            store.savePlan(other)
        }
    }

    /// Тип строки — всем таким же: окна — всем окнам, межкомнатная дверь — всем межкомнатным. nil — нечего применять.
    private func request(from row: OpeningsListModel.Row) -> OpeningApplyRequest? {
        let segment = row.segment
        // Образец — только окно с типом или межкомнатная дверь с типом.
        guard (segment.kind == .window && segment.window != nil) || (segment.kind == .door && segment.door?.kind == .interior) else { return nil }
        let plans = current
        var twinOf: [UUID: UUID] = [:]
        for (first, second) in OpeningTwins.pairs(in: plans) {
            twinOf[first] = second
            twinOf[second] = first
        }
        let all = Dictionary(plans.flatMap(\.segments).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let targets = plans.flatMap(\.segments).filter { target in
            guard target.id != segment.id else { return false }
            if segment.kind == .window { return target.kind == .window }
            if segment.kind == .door { return Self.takesInteriorType(target, twin: twinOf[target.id].flatMap { all[$0] }) }
            return false
        }
        // Общая дверь двух комнат — одна дверь: в счёт идёт одна её сторона, пара самого образца — нет
        // (тип всё равно запишется обеим сторонам одной двери).
        var seen = Set<UUID>()
        var count = 0
        for target in targets {
            seen.insert(target.id)
            if let twin = twinOf[target.id], twin == segment.id || seen.contains(twin) { continue }
            count += 1
        }
        guard count > 0 else { return nil }
        if segment.kind == .window, let spec = segment.window {
            return OpeningApplyRequest(sourceID: segment.id, window: spec, door: nil, count: count, label: OpeningLabels.window(spec, localized: true))
        }
        if segment.kind == .door, let spec = segment.door, spec.kind == .interior {
            return OpeningApplyRequest(sourceID: segment.id, window: nil, door: spec, count: count, label: OpeningLabels.door(spec, localized: true))
        }
        return nil
    }

    private func apply(_ request: OpeningApplyRequest) {
        let plans = current
        // Пары общих дверей и все проёмы до правки: открывание стороны без типа — зеркально второй стороне.
        var twinOf: [UUID: UUID] = [:]
        var firstSides = Set<UUID>()
        for (first, second) in OpeningTwins.pairs(in: plans) {
            twinOf[first] = second
            twinOf[second] = first
            firstSides.insert(first)
        }
        let before = Dictionary(plans.flatMap(\.segments).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for plan in plans {
            var edited = plan
            var changed = false
            for index in edited.segments.indices where edited.segments[index].id != request.sourceID {
                let target = edited.segments[index]
                if let window = request.window, target.kind == .window {
                    edited.segments[index].window = OpeningTypeSheet.adapted(window, to: target)
                    changed = true
                } else if var door = request.door, Self.takesInteriorType(target, twin: twinOf[target.id].flatMap({ before[$0] })) {
                    // Тип — как у образца; створки, доборы (по толщине своей стены), порог и открывание — свои.
                    door.leaves = target.door?.leaves ?? (target.length > 1.3 ? 2 : 1)
                    if let own = target.door {
                        door.extensionCm = own.extensionCm
                        door.threshold = own.threshold
                        door.opensOut = own.opensOut
                    } else {
                        door.extensionCm = OpeningTwins.wallThickness(of: target.id, in: plans)
                            .flatMap { DoorSpec.suggestedExtensionCm(wallThickness: $0) }
                        door.threshold = false
                        if let twinID = twinOf[target.id], let twinDoor = before[twinID]?.door {
                            door.opensOut = (twinDoor.kind == .sliding || twinDoor.kind == .pocket) ? false : !twinDoor.opensOut
                        } else if let out = target.scanOpensOut ?? twinOf[target.id].flatMap({ before[$0]?.scanOpensOut }).map({ !$0 }) {
                            // Лидар видел открытое полотно (из этой комнаты или из соседней) — открывание как на скане.
                            door.opensOut = out
                        } else {
                            // Обе стороны без типа: в первую комнату дверь открывается внутрь, значит из второй — наружу.
                            door.opensOut = twinOf[target.id] != nil && !firstSides.contains(target.id)
                        }
                    }
                    edited.segments[index].door = door
                    changed = true
                }
            }
            if changed {
                edited.editedAt = Date()
                write(edited)
            }
        }
        applyRequest = nil
        Haptics.success()
    }

    // MARK: Замерщику

    /// Ведомость для замерщика или компании: марки, комнаты, размеры, типы и комплектация. Цены по смете нет —
    /// мастер называет свою.
    /// `address` — точный адрес (только в текст, который человек отправляет сам); без него — `city`.
    static func scheduleText(_ model: OpeningsListModel, address: String, city: String? = nil) -> String {
        let rows = model.rooms.flatMap(\.rows)
        let windows = rows.filter { $0.segment.kind == .window }
        let doors = rows.filter { $0.segment.kind == .door && $0.sharedWith == nil }
        var lines = ["Здравствуйте! Нужен замер и монтаж.".tr]
        if !windows.isEmpty {
            lines += ["", String(format: "Окна — %lld шт.:".tr, windows.count)]
            lines += windows.map(scheduleLine)
        }
        if !doors.isEmpty {
            lines += ["", String(format: "Двери — %lld шт.:".tr, doors.count)]
            lines += doors.map(scheduleLine)
        }
        if !address.isEmpty {
            lines += ["", String(format: "Адрес: %@".tr, address)]
        } else if let city = city?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty {
            lines += ["", String(format: "Город: %@".tr, city)]
        }
        lines += ["", String(format: "Размеры предварительные: %@. Нужен точный замер.".tr, model.measured)]
        return lines.joined(separator: "\n")
    }

    /// «ОК‑1 · Кухня · 1300×1400 мм · ПВХ · 2‑кам. · Г+П/О · подоконник, откосы, отлив».
    static func scheduleLine(_ row: OpeningsListModel.Row) -> String {
        let segment = row.segment
        var parts = [row.mark, row.roomName.tr, "\(Int((segment.length * 100).rounded()) * 10)×\(Int((segment.height * 100).rounded()) * 10) " + "мм".tr]
        parts.append(OpeningLabels.typeLabel(segment, localized: true) ?? "тип обсудим".tr)
        let kit = kitText(segment)
        if !kit.isEmpty { parts.append(kit) }
        return parts.joined(separator: " · ")
    }

    /// Комплектация для сообщения: подоконник, откосы, отлив, сетка; у двери — наличники, доборы, порог.
    static func kitText(_ segment: PlanSegment) -> String {
        // Уже переведённые куски, по порядку.
        var parts: [String] = []
        if segment.kind == .window, let spec = segment.window {
            if spec.sill && !segment.isFloorWindow { parts.append("подоконник".tr) }
            if spec.slopes { parts.append("откосы".tr) }
            if spec.ebb { parts.append("отлив".tr) }
            if spec.mosquitoNet { parts.append("москитная сетка".tr) }
        } else if segment.kind == .door, let spec = segment.door {
            let trims: String = spec.trimBothSides ? "наличники с двух сторон" : "наличники с одной стороны"
            parts.append(trims.tr)
            if let extra = spec.extensionCm, extra > 0 {
                let millimetres = Int((extra * 10).rounded())
                parts.append(String(format: "доборы %lld мм".tr, millimetres))
            }
            if spec.threshold { parts.append("порог".tr) }
            if spec.opensOut && spec.kind != .sliding && spec.kind != .pocket { parts.append("открывание наружу".tr) }
        }
        return parts.joined(separator: ", ")
    }

    /// Что отправить мастеру: строки ведомости; цена работы — только для человека, не в сообщении. Это ориентир
    /// каталога (`OpeningCatalog`, 2026), не рынок города: `marketLaborIsGuide`. Место — город, не адрес объекта
    /// (точный адрес мастер получит только с «Точный адрес» в листе).
    private func workScope(_ model: OpeningsListModel) -> WorkScope {
        let rows = model.rooms.flatMap(\.rows).filter { ($0.segment.kind == .window || $0.segment.kind == .door) && $0.sharedWith == nil }
        let lines = rows.map { row -> ScopeLine in
            let segment = row.segment
            let size = "\(Int((segment.length * 100).rounded()) * 10)×\(Int((segment.height * 100).rounded()) * 10) " + "мм".tr
            let type = OpeningLabels.typeLabel(segment, localized: true) ?? (segment.kind == .window ? "Окно".tr : "Дверь".tr)
            return ScopeLine(name: "\(row.mark) · \(row.roomName.tr) · \(size) · \(type)", quantity: 1, unit: "шт".tr)
        }
        let title: String
        if model.windowsCount > 0 && model.doorsCount > 0 { title = "Замер и монтаж окон и дверей".tr }
        else if model.windowsCount > 0 { title = "Замер и монтаж окон".tr }
        else { title = "Замер и монтаж дверей".tr }
        let labor = model.lines.reduce(0) { $0 + $1.labor }
        return WorkScope(trade: model.windowsCount > 0 ? .windows : .doors, title: title, lines: lines,
                         place: store.projectCityOrNil, marketLabor: labor > 0 ? labor : nil, marketLaborIsGuide: true)
    }
}

// MARK: - Модель списка

struct OpeningEditTarget: Identifiable {
    let id = UUID()
    let planID: UUID
    let segmentID: UUID
    /// План на момент нажатия — если его уже нет в списке.
    let snapshot: FloorPlan
}

struct OpeningApplyRequest: Identifiable {
    let id = UUID()
    let sourceID: UUID
    let window: WindowSpec?
    let door: DoorSpec?
    let count: Int
    let label: String
}

/// Строки по комнатам, номера в списке (ОК‑n, Д‑n, ДВх‑n, ДБ‑n, П‑n — сквозные по всем комнатам, у каждого проёма свой;
/// буквы — как на чертежах, но на чертежах марка своя у каждого плана и общая у одинаковых по типу и размеру),
/// цены и итоги по `OpeningCatalog`.
struct OpeningsListModel {
    struct Row: Identifiable {
        let id: UUID
        let planID: UUID
        let roomName: String
        let mark: String
        let segment: PlanSegment
        /// Цена изделия с монтажом по ориентиру; у дубля общей двери — 0 (она посчитана в другой комнате, у стороны с типом).
        let price: Double
        /// Та же дверь видна из другой комнаты: её имя.
        let sharedWith: String?
    }

    struct Room: Identifiable {
        let id: UUID
        let name: String
        let rows: [Row]
    }

    let rooms: [Room]
    /// Строки цены всех комнат: общие двери — один раз.
    let lines: [OpeningPriceLine]
    let windowsCount: Int
    let doorsCount: Int
    let untypedCount: Int

    var windowsTotal: Double { lines.filter { $0.group == "Окна" }.reduce(0) { $0 + $1.total } }
    var doorsTotal: Double { lines.filter { $0.group == "Двери" }.reduce(0) { $0 + $1.total } }
    var total: Double { lines.reduce(0) { $0 + $1.total } }

    /// Чем обмерили комнаты — строкой для замерщика: «скан, ±2–3 см; по рулетке».
    let measured: String

    /// `price` — строки цены проёма: одни и те же в списке, карточке и смете.
    init(plans: [FloorPlan], price: (PlanSegment) -> [OpeningPriceLine]) {
        // Общая дверь двух комнат: считается одна сторона, как в `OpeningCatalog.lines(for: plans)` — с выбранным
        // типом (обе с типом или обе без — первая); другая — дубль (её цена и счёт — там), марка — общая.
        var duplicateOf: [UUID: UUID] = [:]
        var twin: [UUID: UUID] = [:]
        // Посчитанная сторона пары: по её типу — буквы общей марки (входная — ДВх, даже если первой в списке идёт сторона без типа).
        var counted: [UUID: PlanSegment] = [:]
        for match in OpeningTwins.matches(in: plans) {
            let first = plans[match.first.plan].segments[match.first.segment]
            let second = plans[match.second.plan].segments[match.second.segment]
            let firstTyped = first.window != nil || first.door != nil
            let secondTyped = second.window != nil || second.door != nil
            let keeper = firstTyped || !secondTyped ? first : second
            let copy = keeper.id == first.id ? second : first
            duplicateOf[copy.id] = keeper.id
            twin[first.id] = second.id
            twin[second.id] = first.id
            counted[first.id] = keeper
            counted[second.id] = keeper
        }
        var roomOf: [UUID: String] = [:]
        for plan in plans {
            for segment in plan.segments where segment.kind != .wall { roomOf[segment.id] = plan.name }
        }
        func order(_ kind: PlanSegment.Kind) -> Int {
            switch kind {
            case .window: return 0
            case .door: return 1
            case .opening, .wall: return 2
            }
        }
        var counters: [String: Int] = [:]
        var marks: [UUID: String] = [:]
        var rooms: [Room] = []
        var windows = 0, doors = 0, untyped = 0
        var lines: [OpeningPriceLine] = []
        for plan in plans {
            let openings = plan.segments.filter { $0.kind != .wall }
                .enumerated().sorted { (order($0.element.kind), $0.offset) < (order($1.element.kind), $1.offset) }.map(\.element)
            var rows: [Row] = []
            for segment in openings {
                let mark: String
                if let other = twin[segment.id], let existing = marks[other] {
                    mark = existing
                } else {
                    let prefix = OpeningLabels.markPrefix(counted[segment.id] ?? segment)
                    let number = (counters[prefix] ?? 0) + 1
                    counters[prefix] = number
                    mark = "\(prefix)‑\(number)"
                }
                marks[segment.id] = mark
                let duplicate = duplicateOf[segment.id]
                let cost = duplicate == nil && segment.kind != .opening ? price(segment) : []
                lines += cost
                rows.append(Row(id: segment.id, planID: plan.id, roomName: plan.name, mark: mark, segment: segment, price: cost.reduce(0) { $0 + $1.total },
                                sharedWith: duplicate.flatMap { roomOf[$0] }))
                if duplicate == nil {
                    if segment.kind == .window { windows += 1; if segment.window == nil { untyped += 1 } }
                    if segment.kind == .door { doors += 1; if segment.door == nil { untyped += 1 } }
                }
            }
            if !rows.isEmpty { rooms.append(Room(id: plan.id, name: plan.name, rows: rows)) }
        }
        self.rooms = rooms
        self.lines = lines
        var words: [String] = []
        for plan in plans where plan.segments.contains(where: { $0.kind != .wall }) {
            let word = MeasureWords.short(plan)
            if !words.contains(word) { words.append(word) }
        }
        self.measured = words.joined(separator: "; ")
        self.windowsCount = windows
        self.doorsCount = doors
        self.untypedCount = untyped
    }
}

// MARK: - Итоги

private struct OpeningsSummaryCard: View {
    let model: OpeningsListModel
    let regionLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                tile("Окна", icon: "window.vertical.closed", count: model.windowsCount, total: model.windowsTotal)
                tile("Двери", icon: "door.left.hand.closed", count: model.doorsCount, total: model.doorsTotal)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Всего, примерно".tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 8)
                Text(model.total > 0 ? "≈ " + CalculationEngine.money(model.total) : "—")
                    .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            if model.untypedCount > 0 {
                Label(String(format: "Без типа: %lld шт. Нажмите на строку — выберите тип, и цена станет точнее.".tr, model.untypedCount),
                      systemImage: "hand.tap")
                    .font(.footnote).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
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

    private func tile(_ title: String, icon: String, count: Int, total: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title.tr, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            Text("\(count) " + "шт".tr).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            Text(total > 0 ? "≈ " + CalculationEngine.money(total) : "—").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Строка проёма

private struct OpeningsListRowView: View {
    let row: OpeningsListModel.Row
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Text(row.mark).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.accent)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .frame(minWidth: 52)
                    .background(Theme.accentTint, in: MaketPlate())
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).monospacedDigit()
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if row.price > 0 {
                    Text("≈ " + CalculationEngine.money(row.price)).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        .lineLimit(1).fixedSize()
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelCard(16)
        }
        .buttonStyle(PremiumCardPressStyle())
        .accessibilityHint(Text("Тип и цена".tr))
    }

    private var title: String {
        let segment = row.segment
        let kind: String
        switch segment.kind {
        case .window: kind = "Окно".tr
        case .door: kind = "Дверь".tr
        case .opening, .wall: kind = "Проём".tr
        }
        return String(format: "%@ %lld × %lld см".tr, kind, Int((segment.length * 100).rounded()), Int((segment.height * 100).rounded()))
    }

    private var detail: String {
        if let shared = row.sharedWith { return String(format: "Та же дверь, что в «%@» — посчитана там".tr, shared.tr) }
        if row.segment.kind == .opening { return "Проём без двери".tr }
        return OpeningLabels.typeLabel(row.segment, localized: true) ?? "Тип не выбран".tr
    }
}

// MARK: - Замер и монтаж

private struct OpeningsMeasureCard: View {
    let text: String
    let scope: WorkScope
    let hasWindows: Bool
    let hasDoors: Bool
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Кто поставит".tr).font(.headline).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Перед заказом мастер приедет и замерит точно. Отправьте ему список — без ваших цен.")
                .font(.footnote).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            CallMasterButton(scope: scope, title: "Отправить список замерщику")
            HStack(spacing: 10) {
                ShareLink(item: text) { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }
                    .buttonStyle(PremiumPressStyle())
                Button {
                    UIPasteboard.general.string = text
                    Haptics.success()
                    copied = true
                } label: {
                    SecondaryActionLabel(title: copied ? "Скопировано" : "Скопировать", icon: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(PremiumPressStyle())
            }
            PlaceLink(place: .findMaster) { SecondaryActionLabel(title: "Найти мастера", icon: "person.crop.circle.badge.plus") }
                .buttonStyle(PremiumPressStyle())
            if hasWindows { NearbyStoresButton(query: "пластиковые окна", title: "Оконные компании рядом") }
            if hasDoors { NearbyStoresButton(query: "межкомнатные двери", title: "Двери рядом") }
            Text("Компании рядом — из Apple Карт: звоните и стройте маршрут прямо из списка.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(20)
    }
}

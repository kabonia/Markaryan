import SwiftUI
import UIKit

// MARK: - «Все комнаты»: сканы и планы объекта списком
// Порядок простой: либо работаешь в объекте, либо «Без объекта» — сканы, обмеры и нарисованные планы сохраняются туда.
// Здесь видно всё сразу (в объекте и в «Без объекта»): открыть, выбрать несколько и объединить в одну квартиру,
// перенести в другой объект, разделить обратно на комнаты, удалить. Скан сделан без объекта — приложение сразу
// спрашивает «Куда сохранить?» (PlanSaveWhereHost у корня).

extension AppStore {
    /// Комнаты рабочего места: у открытого — живые (с последними правками), у другого — сохранённые.
    func plans(in workspace: UUID) -> [FloorPlan] {
        workspace == activeProjectID ? floorPlans : (projectWorkspaces.first { $0.id == workspace }?.floorPlans ?? [])
    }

    /// Правка в другом объекте — так же, как в открытом: открыть его, поправить, вернуться. Отметки правок
    /// (совместный доступ), работы комнат и удаление — обычным путём, как при правке на экране объекта.
    func editPlans(in workspace: UUID, _ body: () -> Void) {
        guard projectWorkspaces.contains(where: { $0.id == workspace }) else { return }
        let previous = activeProjectID
        if workspace != previous { selectProject(workspace) }
        body()
        if let previous, previous != workspace { selectProject(previous) }
    }

    /// Перенести комнаты (с концепциями, рендерами и работами) из одного объекта в другой.
    func movePlans(_ ids: [UUID], from source: UUID, to target: UUID) {
        guard source != target, !ids.isEmpty else { return }
        editPlans(in: source) { for id in ids { moveFloorPlan(id, to: target) } }
    }

    /// Объединить комнаты в одну квартиру. Комнаты одного скана остаются на своих местах; другие сканы и отдельные
    /// комнаты встают рядом справа, с зазором 0,6 м, — их можно подвинуть в студии. Возвращает id квартиры.
    @discardableResult
    func groupPlans(_ ids: [UUID], name: String, in workspace: UUID) -> UUID? {
        let chosen = Set(ids)
        var result: UUID?
        editPlans(in: workspace) {
            let picked = floorPlans.filter { chosen.contains($0.id) }
            guard picked.count >= 2 else { return }
            // Кучки: комнаты одной квартиры двигаются вместе, отдельная комната — сама по себе.
            var clusters: [[FloorPlan]] = []
            var clusterOf: [UUID: Int] = [:]
            for plan in picked {
                if let group = plan.apartmentID, let at = clusterOf[group] {
                    clusters[at].append(plan)
                } else {
                    if let group = plan.apartmentID { clusterOf[group] = clusters.count }
                    clusters.append([plan])
                }
            }
            let anchor = clusters.indices.max { clusters[$0].count < clusters[$1].count } ?? 0
            var placements: [UUID: PlanPlacement] = [:]
            for plan in clusters[anchor] { placements[plan.id] = plan.placement ?? .identity }
            var box = Self.placedBox(clusters[anchor])
            for (at, cluster) in clusters.enumerated() where at != anchor {
                guard let own = Self.placedBox(cluster) else {
                    for plan in cluster { placements[plan.id] = plan.placement ?? .identity }
                    continue
                }
                let dx = (box.map { $0.maxX + 0.6 } ?? 0) - own.minX
                let dy = (box.map { $0.minY } ?? 0) - own.minY
                for plan in cluster {
                    var placed = plan.placement ?? .identity
                    placed.x += dx
                    placed.y += dy
                    placements[plan.id] = placed
                }
                let moved: PlanBox = (minX: own.minX + dx, minY: own.minY + dy, maxX: own.maxX + dx, maxY: own.maxY + dy)
                if let current = box {
                    box = (minX: min(current.minX, moved.minX), minY: min(current.minY, moved.minY),
                           maxX: max(current.maxX, moved.maxX), maxY: max(current.maxY, moved.maxY))
                } else {
                    box = moved
                }
            }
            let id = clusters[anchor].first?.apartmentID ?? UUID()
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = clean.isEmpty ? "Квартира".tr : clean
            floorPlans = floorPlans.map { plan in
                guard let placement = placements[plan.id] else { return plan }
                var joined = plan
                joined.apartmentID = id
                joined.apartmentName = title
                joined.placement = placement
                return joined
            }
            result = id
        }
        return result
    }

    /// Разделить: выбранные комнаты выходят из своих квартир и остаются каждая сама по себе.
    func ungroupPlans(_ ids: [UUID], in workspace: UUID) {
        let chosen = Set(ids)
        editPlans(in: workspace) {
            floorPlans = floorPlans.map { plan in
                guard chosen.contains(plan.id), plan.apartmentID != nil else { return plan }
                var single = plan
                single.apartmentID = nil
                single.apartmentName = nil
                return single
            }
        }
    }

    /// Удалить комнаты насовсем (как «Удалить комнату»: скан, концепции, рендеры, прогулки; оплаченное — в «Оплаченных»).
    func deletePlans(_ ids: [UUID], in workspace: UUID) {
        let chosen = Set(ids)
        editPlans(in: workspace) {
            for plan in floorPlans.filter({ chosen.contains($0.id) }) { deletePlan(plan) }
        }
    }

    func renamePlan(_ id: UUID, to name: String, in workspace: UUID) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        editPlans(in: workspace) {
            guard var plan = floorPlans.first(where: { $0.id == id }) else { return }
            plan.name = clean
            savePlan(plan)
        }
    }

    func renameGroup(_ id: UUID, to name: String, in workspace: UUID) {
        editPlans(in: workspace) { renameApartment(id, to: name) }
    }

    typealias PlanBox = (minX: Double, minY: Double, maxX: Double, maxY: Double)

    /// Рамка комнат в координатах квартиры (стены и пол после `placement`).
    nonisolated static func placedBox(_ plans: [FloorPlan]) -> PlanBox? {
        var box: PlanBox?
        for plan in plans {
            let placement = plan.placement ?? .identity
            for point in plan.floorPolygon + plan.segments.flatMap({ [$0.start, $0.end] }) {
                let p = placement.apply(point)
                if let b = box {
                    box = (minX: min(b.minX, p.x), minY: min(b.minY, p.y), maxX: max(b.maxX, p.x), maxY: max(b.maxY, p.y))
                } else {
                    box = (minX: p.x, minY: p.y, maxX: p.x, maxY: p.y)
                }
            }
        }
        return box
    }
}

/// Подписи «2 скана, 1 план».
enum PlanCounts {
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tail = n % 100, last = n % 10
        if (11...14).contains(tail) { return many }
        if last == 1 { return one }
        if (2...4).contains(last) { return few }
        return many
    }

    /// «2 скана, 1 план» — сканы датчиком отдельно от планов (обмер по контуру, рисунок, план по фото).
    static func summary(_ plans: [FloorPlan]) -> String {
        let scans = plans.filter { $0.source == .lidar }.count
        let drawn = plans.count - scans
        var parts: [String] = []
        if scans > 0 { parts.append("\(scans) " + plural(scans, "скан", "скана", "сканов").tr) }
        if drawn > 0 { parts.append("\(drawn) " + plural(drawn, "план", "плана", "планов").tr) }
        return parts.isEmpty ? "пусто".tr : parts.joined(separator: ", ")
    }

    static func rooms(_ n: Int) -> String { "\(n) " + plural(n, "комната", "комнаты", "комнат").tr }

    static func kind(_ plan: FloorPlan) -> String { plan.source == .lidar ? "Скан".tr : "План".tr }
}

/// Порядок списка комнат — запоминается.
enum RoomListSort: String, CaseIterable, Identifiable {
    case recent, name, area
    var id: String { rawValue }
    /// Русский ключ.
    var title: String {
        switch self {
        case .recent: return "Сначала новые"
        case .name: return "По названию"
        case .area: return "По площади"
        }
    }
}

// MARK: - Экран «Все комнаты»

struct MaketPlanLibraryView: View {
    /// Куда переносят комнаты, у которых есть фото, замечания или задачи: взять их с собой или нет.
    private struct MoveAsk { let ids: [UUID]; let target: UUID; let text: String }
    @State private var moveAsk: MoveAsk?
    let workspaceID: UUID

    @EnvironmentObject private var store: AppStore
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var moving = false
    @State private var grouping = false
    @State private var groupName = ""
    @State private var deleting = false
    @State private var renamingPlan: FloorPlan?
    @State private var renamingGroup: Apartment?
    @State private var newName = ""
    @State private var query = ""
    @AppStorage("rooms.sort") private var sort = RoomListSort.recent
    @Environment(\.openPlace) private var openPlace

    private var loose: Bool { workspaceID == AppStore.looseWorkID }
    private var plans: [FloorPlan] { store.plans(in: workspaceID) }
    private var title: String {
        loose ? "Без объекта".tr : (store.projectWorkspaces.first { $0.id == workspaceID }?.displayName ?? "Объект".tr)
    }

    /// Квартиры и отдельные комнаты — свежие сверху.
    private enum Entry: Identifiable {
        case group(Apartment)
        case single(FloorPlan)
        var id: UUID { switch self { case .group(let a): return a.id; case .single(let p): return p.id } }
        var title: String { switch self { case .group(let a): return a.name; case .single(let p): return p.name.tr } }
        var area: Double { switch self { case .group(let a): return a.rooms.reduce(0) { $0 + $1.area }; case .single(let p): return p.area } }
        var date: Date {
            switch self {
            case .group(let a): return a.rooms.map(\.createdAt).max() ?? .distantPast
            case .single(let p): return p.createdAt
            }
        }
    }

    private var entries: [Entry] {
        let all = plans
        let groups = Apartment.group(all).map(Entry.group)
        let singles = all.filter { $0.apartmentID == nil }.map(Entry.single)
        let found = (groups + singles).filter { entry in
            let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !wanted.isEmpty else { return true }
            switch entry {
            case .group(let a): return ([a.name] + a.rooms.map(\.name.tr)).contains { $0.localizedCaseInsensitiveContains(wanted) }
            case .single(let p): return p.name.tr.localizedCaseInsensitiveContains(wanted)
            }
        }
        switch sort {
        case .recent: return found.sorted { $0.date > $1.date }
        case .name: return found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .area: return found.sorted { $0.area > $1.area }
        }
    }

    /// Снятые дома и «Дом из комнат» — у открытого объекта: в чужом объекте их не открыть.
    private var here: Bool { workspaceID == (store.activeProjectID ?? AppStore.looseWorkID) }

    private var chosen: [FloorPlan] { plans.filter { selected.contains($0.id) } }

    var body: some View {
        let entries = self.entries
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if loose && !plans.isEmpty { looseNote }
                if plans.count > 1 { tools }
                if plans.isEmpty {
                    empty
                } else if entries.isEmpty {
                    MaketEmptyState.nothingFound(query)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 86) }
                            switch entry {
                            case .group(let apartment): groupBlock(apartment)
                            case .single(let plan): row(plan, nested: false)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .softCard()
                    addRow
                }
                if here, !selecting { houses }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, selecting ? 130 : 40)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Все комнаты")
        .navigationTitle(Text("Все комнаты"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !plans.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selecting ? "Готово" : "Выбрать") {
                        withAnimation(.snappy) { selecting.toggle(); selected = [] }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .overlay(alignment: .bottom) { if selecting { actionBar.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .hidesFloatingTabBar()
        .sheet(isPresented: $moving) {
            NavigationStack {
                ObjectPickerSheet(title: "Куда перенести", current: loose ? nil : workspaceID) { target in
                    let ids = chosen.map(\.id), question = store.moveQuestion(ids)
                    finishAction()
                    // Записей у комнат нет — спрашивать нечего, «Отменить» есть и так.
                    guard question.hasMore else { store.moveRooms(ids, to: target); return }
                    // Вопрос — когда закроется выбор объекта.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        moveAsk = MoveAsk(ids: ids, target: target, text: question.text)
                    }
                }
            }
        }
        .confirmationDialog(moveAsk?.text ?? "", isPresented: Binding(get: { moveAsk != nil }, set: { if !$0 { moveAsk = nil } }),
                            titleVisibility: .visible, presenting: moveAsk) { ask in
            Button("Перенести всё") { store.moveRooms(ask.ids, to: ask.target) }
            Button((ask.ids.count == 1 ? "Только комнату" : "Только комнаты").tr) { store.moveRooms(ask.ids, to: ask.target, everything: false) }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Объединить в одну квартиру", isPresented: $grouping) {
            TextField("Название, например «Квартира»", text: $groupName)
            Button("Объединить") {
                let id = store.groupPlans(chosen.map(\.id), name: groupName, in: workspaceID)
                groupName = ""
                finishAction()
                if id != nil { Haptics.success() }
            }
            Button("Отмена", role: .cancel) { groupName = "" }
        } message: {
            Text("Комнаты станут одной квартирой: общий план, 3D и прогулка. Разделить можно в любой момент.")
        }
        .confirmationDialog(deleteTitle, isPresented: $deleting, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                store.deletePlans(chosen.map(\.id), in: workspaceID)
                finishAction()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Удалятся размеры, дизайн, рендеры и прогулки этих комнат. Оплаченное останется в «Оплаченных».")
        }
        .alert("Переименовать", isPresented: Binding(get: { renamingPlan != nil || renamingGroup != nil },
                                                    set: { if !$0 { renamingPlan = nil; renamingGroup = nil } })) {
            TextField("Название", text: $newName)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) { renamingPlan = nil; renamingGroup = nil; newName = "" }
        }
    }

    // MARK: Шапка

    /// Чьи это комнаты, сколько их и общая площадь.
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).maketFont(27, .black, relativeTo: .title).tracking(-0.7).foregroundStyle(Theme.ink).lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            if !plans.isEmpty {
                Text(verbatim: PlanCounts.rooms(plans.count) + " · " + Units.area(plans.reduce(0) { $0 + $1.area }))
                    .font(.headline).foregroundStyle(Theme.muted)
            }
            if selecting {
                Text("Отметьте комнаты — внизу появятся действия.").captionStyle()
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
                TextField("Найти комнату", text: $query).autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint).frame(width: 44, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel(Text("Очистить"))
                }
            }
            .padding(.leading, 12).frame(minHeight: 48)
            .fieldSurface(14)
            Menu {
                Picker("Порядок", selection: $sort) { ForEach(RoomListSort.allCases) { Text($0.title.tr).tag($0) } }
            } label: {
                Image(systemName: "arrow.up.arrow.down").font(.headline).foregroundStyle(Theme.ink)
                    .frame(width: 48, height: 48).glassPanel(in: MaketPlate(), chip: true)
            }
            .accessibilityLabel(Text(String(format: "Порядок: %@".tr, sort.title.tr)))
        }
    }

    /// Снятые дома и сборка дома из комнат.
    private var houses: some View {
        VStack(alignment: .leading, spacing: 10) {
            HouseScansInline()
            if plans.count > 1 || store.objectKind == .house {
                MaketActionGroup {
                    PlaceRow(.houseFromRooms, "square.stack.3d.up", "Дом из комнат", "комнаты — этажами, под одной крышей", clip: "house", last: true)
                }
            }
        }
    }

    private var looseNote: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.to.line").font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Сделаны, пока объект не был выбран").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Text("Перенесите в объект — там будут смета, этапы и команда.").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                selected = Set(plans.map(\.id))
                moving = true
            } label: {
                Text("Перенести").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Theme.fill, in: MaketPlate())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .accessibilityLabel(Text("Перенести всё в объект"))
        }
        .padding(14)
        .softCard()
    }

    // MARK: Список

    private func groupBlock(_ apartment: Apartment) -> some View {
        let ids = Set(apartment.rooms.map(\.id))
        let all = ids.isSubset(of: selected)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
            Button {
                if selecting {
                    Haptics.selection()
                    if all { selected.subtract(ids) } else { selected.formUnion(ids) }
                } else {
                    open(apartment: apartment)
                }
            } label: {
                HStack(spacing: 14) {
                    MaketPlanThumb(plan: apartment.rooms.first, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(apartment.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                            badge(String(format: "%lld в одном".tr, apartment.rooms.count))
                        }
                        Text(verbatim: apartment.rooms.map(\.name).joined(separator: " + ") + " · "
                             + Units.area(apartment.rooms.reduce(0) { $0 + $1.area }, digits: 0))
                            .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    trailing(on: all)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { groupMenu(apartment) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selecting && all ? [.isButton, .isSelected] : .isButton)
            if !selecting { more(apartment.name) { groupMenu(apartment) } }
            }
            ForEach(apartment.rooms) { plan in
                Divider().overlay(Theme.hairline).padding(.leading, 86)
                row(plan, nested: true)
            }
        }
    }

    /// Видимое «Ещё» у строки: долгое нажатие — только ускорение.
    private func more<Items: View>(_ name: String, @ViewBuilder items: () -> Items) -> some View {
        Menu { items() } label: {
            Image(systemName: "ellipsis").font(.headline).foregroundStyle(Theme.muted)
                .frame(width: 48, height: 52).contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Ещё".tr + ", " + name))
    }

    @ViewBuilder private func groupMenu(_ apartment: Apartment) -> some View {
        Button { newName = apartment.name; renamingGroup = apartment } label: { Label("Переименовать", systemImage: "pencil") }
        Button { store.ungroupPlans(apartment.rooms.map(\.id), in: workspaceID) } label: { Label("Разделить на комнаты", systemImage: "scissors") }
        Button { selected = Set(apartment.rooms.map(\.id)); moving = true } label: { Label("Перенести в другой объект", systemImage: "arrow.left.arrow.right") }
        Button(role: .destructive) { selected = Set(apartment.rooms.map(\.id)); deleting = true } label: { Label("Удалить", systemImage: "trash") }
    }

    @ViewBuilder private func roomMenu(_ plan: FloorPlan) -> some View {
        Button { newName = plan.name.tr; renamingPlan = plan } label: { Label("Переименовать", systemImage: "pencil") }
        if here {
            Button { withAnimation(.snappy) { _ = store.duplicateRoom(plan.id) } } label: { Label("Сделать копию", systemImage: "plus.square.on.square") }
        }
        Button { selected = [plan.id]; moving = true } label: { Label("Перенести в другой объект", systemImage: "arrow.left.arrow.right") }
        if plan.apartmentID != nil {
            Button { store.ungroupPlans([plan.id], in: workspaceID) } label: { Label("Отделить от остальных комнат", systemImage: "scissors") }
        }
        Button(role: .destructive) { selected = [plan.id]; deleting = true } label: { Label("Удалить комнату", systemImage: "trash") }
    }

    private func row(_ plan: FloorPlan, nested: Bool) -> some View {
        let on = selected.contains(plan.id)
        return HStack(spacing: 0) {
            Button {
            if selecting {
                Haptics.selection()
                if on { selected.remove(plan.id) } else { selected.insert(plan.id) }
            } else {
                open(plan: plan)
            }
        } label: {
            HStack(spacing: 14) {
                MaketPlanThumb(plan: plan, size: nested ? 44 : 56)
                    .padding(.leading, nested ? 12 : 0)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(plan.name.tr).font(nested ? .subheadline.weight(.semibold) : .headline)
                            .foregroundStyle(Theme.ink).lineLimit(1)
                    }
                    // Площадь и насколько ей верить: «18,4 м² · скан, ±2–3 см».
                    Text(verbatim: Units.area(plan.area, digits: 1) + " · " + MeasureWords.short(plan))
                        .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                }
                Spacer(minLength: 6)
                trailing(on: on)
            }
            .padding(.horizontal, 14).padding(.vertical, nested ? 9 : 12)
            .contentShape(Rectangle())
        }
            .buttonStyle(.plain)
            .contextMenu { roomMenu(plan) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selecting && on ? [.isButton, .isSelected] : .isButton)
            if !selecting { more(plan.name.tr) { roomMenu(plan) } }
        }
    }

    @ViewBuilder private func trailing(on: Bool) -> some View {
        if selecting {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.title2.weight(.semibold))
                .foregroundStyle(on ? Theme.accent : Theme.faint)
                .accessibilityHidden(true)
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.bold))
            .foregroundStyle(Theme.accentDeep)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Theme.accentTint, in: MaketPlate())
            .lineLimit(1).fixedSize()
    }

    private var addRow: some View {
        Button { Haptics.tap(); add() } label: { SecondaryActionLabel(title: "Добавить комнату", icon: "plus") }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .opacity(selecting ? 0 : 1)
    }

    private var empty: some View {
        MaketEmptyState(clip: "scan", title: "Комнат ещё нет", text: loose ? "Комнаты, снятые без объекта, появятся здесь." : "Снимите, нарисуйте или введите размеры — комната появится здесь.",
                        button: "Добавить комнату", icon: "plus") { add() }
    }

    // MARK: Действия с выбранными

    private var actionBar: some View {
        let picked = chosen
        let grouped = picked.contains { $0.apartmentID != nil }
        return HStack(spacing: 0) {
            barButton("square.on.square", picked.count >= 2 ? String(format: "Объединить · %lld".tr, picked.count) : "Объединить".tr,
                      tint: Theme.accent, enabled: picked.count >= 2) {
                groupName = picked.compactMap(\.apartmentName).first ?? ""
                grouping = true
            }
            barButton("arrow.left.arrow.right", "Перенести".tr, tint: Theme.ink, enabled: !picked.isEmpty) { moving = true }
            barButton("scissors", "Разделить".tr, tint: Theme.ink, enabled: grouped) {
                store.ungroupPlans(picked.map(\.id), in: workspaceID)
                finishAction()
            }
            barButton("xmark", "Удалить".tr, tint: Theme.danger, enabled: !picked.isEmpty) { deleting = true }
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
        .glassPanel(in: MaketPlate(), raised: true)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func barButton(_ symbol: String, _ title: String, tint: Color, enabled: Bool, run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3.weight(.semibold))
                Text(title).font(.footnote.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(enabled ? tint : Theme.faint)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .disabled(!enabled)
    }

    private var deleteTitle: String {
        let n = selected.count
        return n == 1 ? "Удалить комнату?".tr : "Удалить".tr + " \(n) " + PlanCounts.plural(n, "комнату", "комнаты", "комнат").tr + "?"
    }

    private func finishAction() {
        withAnimation(.snappy) { selected = []; selecting = false }
    }

    private func rename() {
        if let plan = renamingPlan { store.renamePlan(plan.id, to: newName, in: workspaceID) }
        if let group = renamingGroup { store.renameGroup(group.id, to: newName, in: workspaceID) }
        renamingPlan = nil
        renamingGroup = nil
        newName = ""
    }

    // MARK: Открыть, снять, нарисовать — в этом объекте

    /// Комнату открывают там, где она лежит: другой объект (или «Без объекта») сначала становится открытым.
    private func activate() {
        guard workspaceID != store.activeProjectID else { return }
        if loose { store.workWithoutObject() } else { store.selectProject(workspaceID) }
    }

    private func open(plan: FloorPlan) {
        Haptics.tap()
        activate()
        openPlace(.room(plan.id))
    }

    private func open(apartment: Apartment) {
        Haptics.tap()
        activate()
        openPlace(.apartment(apartment.id))
    }

    private func add() {
        activate()
        openPlace(.addRoom)
    }
}

/// Миниатюра комнаты из любого объекта: «как станет», иначе снимок 3D‑модели сверху, иначе значок на гипсе.
struct MaketPlanThumb: View {
    let plan: FloorPlan?
    var size: CGFloat = 56
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            Theme.gypsum
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "square.split.bottomrightquarter").font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
        .accessibilityHidden(true)
        .task(id: plan.map(ObjectModelSnapshot.key)) {
            guard let plan else { return }
            if let look = RoomLookStore.load(plan.id) { image = look; return }
            if let cached = ObjectModelSnapshot.cached(plan) { image = cached; return }
            let made = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
            if let made { image = made }
        }
    }
}

// MARK: - Карточка «Без объекта» во вкладке «Объекты»

struct MaketLooseWorkCard: View {
    let open: () -> Void
    @EnvironmentObject private var store: AppStore
    @State private var moving = false

    var body: some View {
        let plans = store.plans(in: AppStore.looseWorkID)
        let here = store.activeProjectID == AppStore.looseWorkID
        HStack(spacing: 14) {
            Image(systemName: "tray.full.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                .frame(width: 52, height: 52)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: plans.isEmpty ? "Без объекта".tr : "Без объекта".tr + ": " + PlanCounts.summary(plans))
                    .font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                Text(here ? "Сейчас вы работаете без объекта — сканы и планы сохраняются сюда." : "Сделаны, пока объект не был выбран.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if !plans.isEmpty {
                Button { Haptics.tap(); moving = true } label: {
                    Text("Перенести").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Theme.fill, in: MaketPlate())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .accessibilityLabel(Text("Перенести всё в объект"))
            }
        }
        .padding(16)
        .maketGlass(radius: 26)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .onTapGesture { Haptics.tap(); open() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("Открыть «Без объекта»"), open)
        .sheet(isPresented: $moving) {
            NavigationStack {
                ObjectPickerSheet(title: "Перенести всё в объект") { target in
                    store.moveRooms(plans.map(\.id), to: target)
                }
            }
        }
    }
}

// MARK: - «Куда сохранить?» — скан или план сделан без объекта

/// У корня: новый скан или план открывается, а объект не выбран, — спросить, куда его положить.
@MainActor struct PlanSaveWhereHost: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @State private var ask: PlanSaveWhereAsk?
    /// Уже спросили про эти комнаты (за запуск): повторное открытие не спрашивает снова.
    private static var asked: Set<UUID> = []

    func body(content: Content) -> some View {
        content
            .onChange(of: store.planToOpen) { _, id in if let id { consider([id]) } }
            .onChange(of: store.apartmentToOpen) { _, id in
                if let id { consider(store.floorPlans.filter { $0.apartmentID == id }.map(\.id)) }
            }
            .sheet(item: $ask) { PlanSaveWhereSheet(ids: $0.ids) }
    }

    private func consider(_ ids: [UUID]) {
        guard store.activeProjectID == AppStore.looseWorkID else { return }
        let fresh = store.floorPlans.filter {
            ids.contains($0.id) && $0.createdAt > Date().addingTimeInterval(-15 * 60) && !Self.asked.contains($0.id)
        }
        guard !fresh.isEmpty else { return }
        Self.asked.formUnion(fresh.map(\.id))
        Task { @MainActor in
            // Сначала откроется сама комната: окно, вставшее раньше, навигатор закрыл бы вместе с камерой.
            try? await Task.sleep(for: .milliseconds(150))
            await AppNavigator.shared.idle()
            guard store.activeProjectID == AppStore.looseWorkID else { return }
            ask = PlanSaveWhereAsk(ids: fresh.map(\.id))
        }
    }
}

struct PlanSaveWhereAsk: Identifiable {
    let id = UUID()
    let ids: [UUID]
}

struct PlanSaveWhereSheet: View {
    let ids: [UUID]
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var archive = MaketObjectArchive.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    private var plans: [FloorPlan] { store.plans(in: AppStore.looseWorkID).filter { ids.contains($0.id) } }
    private var objects: [ProjectWorkspace] { store.objects.filter { !archive.contains($0.id) } }

    private var what: String {
        let plans = self.plans
        let area = Units.area(plans.reduce(0) { $0 + $1.area }, digits: 0)
        if plans.count == 1, let plan = plans.first {
            return String(format: "%@ «%@» · %@".tr, PlanCounts.kind(plan), plan.name.tr, area)
        }
        return PlanCounts.rooms(plans.count) + " · " + area
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Куда сохранить?").maketFont(26, .heavy, relativeTo: .title).tracking(-0.5).foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(verbatim: what).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    if !objects.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(objects.enumerated()), id: \.element.id) { index, object in
                                if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 70) }
                                Button { save(to: object.id) } label: { objectRow(object) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                        .softCard()
                    }
                    HStack(spacing: 10) {
                        TextField("Новый объект, например «Дача»", text: $newName)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 16).frame(height: 50)
                            .fieldSurface()
                            .submitLabel(.done)
                            .onSubmit(createAndSave)
                        Button("Создать", action: createAndSave)
                            .font(.headline.weight(.heavy))
                            .padding(.horizontal, 18).frame(minHeight: 50)
                            .maketActionPlate(!clean.isEmpty)
                            .disabled(clean.isEmpty)
                    }
                    VStack(spacing: 6) {
                        MaketButton(title: "Оставить без объекта", icon: "tray", primary: false, fill: true) { dismiss() }
                        Text("Перенести в объект можно в любой момент: «Мои объекты», строка «Без объекта».")
                            .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .screenBackground()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func objectRow(_ object: ProjectWorkspace) -> some View {
        HStack(spacing: 14) {
            GradientIconTile(object.kind.symbolFill, palette: object.kind.palette, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(object.displayName).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                Text(verbatim: object.passport.address.isEmpty ? PlanCounts.summary(object.floorPlans) : object.passport.address)
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private var clean: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func createAndSave() {
        guard !clean.isEmpty else { return }
        save(to: store.addObject(name: clean))
    }

    /// Перенести и сразу работать в этом объекте: открытая комната остаётся на экране, дальнейшее идёт туда же.
    private func save(to target: UUID) {
        store.movePlans(plans.map(\.id), from: AppStore.looseWorkID, to: target)
        store.selectProject(target)
        Haptics.success()
        dismiss()
    }
}

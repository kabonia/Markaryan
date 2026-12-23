import SwiftUI
import UIKit
import PhotosUI

// MARK: - Комната в стиле «Макет»
// 3D‑макет комнаты с замечаниями, «Фото» комнаты, «Как станет»; столбик кнопок (Стены, Слои, Рулетка, Фото);
// шторка: Размеры, Отделка, Работы, Деньги, Фото. Стена «под плиткой» — трассы по проекту и фото до закрытия.

struct RoomScreenView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open

    let planID: UUID
    /// Вкладка из места (`.room(id, .estimate)`); «Размеры» — макет во весь экран, шторка свёрнута.
    var shown: RoomTab = .dims
    var onTab: (RoomTab) -> Void = { _ in }
    /// Варианты дизайна, рендеры и остальное, что ещё не переехало на вкладки.
    var openAll: () -> Void = {}

    enum Segment: Hashable { case model, photos, after }

    @State private var segment: Segment = .model
    @State private var tab: RoomTab? = nil
    @State private var wallsList = false
    @State private var switching = false
    /// Что открыли с вкладок этой комнаты.
    @State private var step: Step?

    private enum Step: Hashable { case openings, materials, price, networks }

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == planID } }

    var body: some View {
        if let plan {
            content(plan)
                .onChange(of: shown, initial: true) { _, now in
                    if now != (tab ?? .dims) { withAnimation { tab = now == .dims ? nil : now } }
                }
                .onChange(of: tab) { _, now in onTab(now ?? .dims) }
        } else {
            MaketStateView(kind: .empty) { dismiss() }
                .padding(20)
                .background { MeshBackground() }
        }
    }

    private func content(_ plan: FloorPlan) -> some View {
        let tasks = MaketRoomInfo.tasks(of: plan.id, plans: store.floorPlans, tasks: store.projectTasks)
        let remarks = tasks.filter { $0.status != .done }
        let expanded = tab != nil
        return GeometryReader { geo in
            let sheetHeight: CGFloat = expanded ? geo.size.height * 0.58 : 200
            ZStack(alignment: .top) {
                MeshBackground()
                Group {
                    switch segment {
                    case .model:
                        MaketModelView(layout: MaketLayout(plans: [plan]), threeD: true, selected: .constant(nil), showChips: false,
                                       pins: pins(plan, remarks: remarks),
                                       insets: EdgeInsets(top: 150, leading: 16, bottom: sheetHeight + 70, trailing: expanded ? 16 : 96))
                            .ignoresSafeArea(edges: .bottom)
                    case .photos:
                        ScrollView { RoomPhotoGrid(planID: plan.id).padding(.horizontal, 16) }
                            .padding(.top, 140).padding(.bottom, sheetHeight)
                    case .after:
                        MaketAfterInline(plan: plan, openDesign: { openAll() }, tryStyle: { PhotoDesignView.next.room = plan.id; open(.designPhoto) })
                            .padding(.horizontal, 16).padding(.top, 140).padding(.bottom, sheetHeight + 20)
                    }
                }
                VStack(spacing: 12) {
                    MaketTopBar(title: plan.name.tr + " · " + Units.area(plan.area, digits: 1), subtitle: store.projectDisplayName,
                                back: { dismiss() }, titleAction: { switching = true }) {
                        Button { open(.sendRoom(plan.id)) } label: { Label("Отправить", systemImage: "paperplane") }
                        Button { copy(plan.id) } label: { Label("Сделать копию", systemImage: "plus.square.on.square") }
                        Button { wallsList = true } label: { Label("Стена под плиткой", systemImage: "square.3.layers.3d") }
                        Button { step = .networks } label: { Label("Электрика и трубы", systemImage: "bolt.horizontal") }
                        Button { openStudio(plan, mode: .plan) } label: { Label("План в 3D‑студии", systemImage: "square.on.square") }
                        Button { openAll() } label: { Label("Все функции комнаты", systemImage: "square.grid.2x2") }
                    }
                    MaketSegments(selection: $segment, items: [(.model, "3D", "cube"), (.photos, "Фото", nil), (.after, "Как станет", nil)])
                }
                .padding(.horizontal, 16).padding(.top, 4)
            }
            .overlay(alignment: .trailing) {
                if !expanded && segment == .model {
                    MaketToolColumn(items: [
                        MaketToolItem(id: "walls", title: "Стены", symbol: "square.split.bottomrightquarter") { withAnimation { tab = .dims } },
                        MaketToolItem(id: "layers", title: "Слои", symbol: "square.3.layers.3d") { wallsList = true },
                        MaketToolItem(id: "tape", title: "Рулетка", symbol: "ruler") { open(.ruler) },
                        MaketToolItem(id: "photo", title: "Фото", symbol: "camera") { withAnimation { segment = .photos } }
                    ])
                    .padding(.trailing, 12).padding(.bottom, sheetHeight * 0.4)
                }
            }
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: 12) {
                    if !expanded { NikaCapsule().padding(.trailing, 16) }
                    sheet(plan, tasks: tasks, remarks: remarks)
                        .frame(height: sheetHeight, alignment: .top)
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: expanded)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Комната")
        .navigationDestination(item: $step) { screen($0, plan: plan) }
        .sheet(isPresented: $wallsList) {
            // Стена — место: навигатор дождётся, пока лист закроется, и положит её на страницу под ним.
            WallPickerSheet(plan: plan) { index in wallsList = false; open(.wall(plan.id, index)) }
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog("Комнаты", isPresented: $switching) {
            Button(store.objectKind.wholeTitle.tr) { open(.objectMap) }
            ForEach(store.floorPlans.filter { $0.id != planID }) { other in
                Button(other.name.tr) { open(.room(other.id, shown)) }
            }
            Button("Добавить комнату") { open(.addRoom) }
        }
    }

    /// Копия с размерами, вариантами и работами — рядом с оригиналом, сразу открыта (рендеры остаются у оригинала).
    private func copy(_ id: UUID) {
        guard let new = store.duplicateRoom(id) else { return }
        Haptics.success()
        open(.room(new, shown))
    }

    @ViewBuilder private func screen(_ step: Step, plan: FloorPlan) -> some View {
        switch step {
        case .openings: OpeningsListView(plans: [plan], embedded: true)
        case .materials: RoomMaterialsView(plan: plan)
        case .price: if let design = plan.proposals.last { MarketEstimateView(plan: plan, proposal: design) }
        case .networks: EngineeringScreen(focus: EngineeringFocus(room: plan.id.uuidString))
        }
    }

    /// Замечания по кругу внутри комнаты: от центра к углам.
    private func pins(_ plan: FloorPlan, remarks: [ProjectTask]) -> [MaketPin] {
        let outline = plan.outline
        guard outline.count >= 3 else { return [] }
        let b = plan.bounds
        let center = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        return remarks.prefix(6).enumerated().map { index, task -> MaketPin in
            let corner = outline[(index * 2) % outline.count]
            let point = center + (corner - center) * 0.5
            return MaketPin(id: index + 1, point: point, title: task.title)
        }
    }

    // MARK: Шторка

    private func sheet(_ plan: FloorPlan, tasks: [ProjectTask], remarks: [ProjectTask]) -> some View {
        let expanded = tab != nil
        return VStack(spacing: 0) {
            Button { withAnimation { tab = expanded ? nil : .dims } } label: { Color.clear.frame(height: 14) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(expanded ? "Свернуть" : "Развернуть"))
            HStack(spacing: 12) {
                MaketIcon(asset: "i3d_acceptance", symbol: "checkmark.shield", size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    if let due = remarks.compactMap(\.dueDate).min() {
                        Label(String(format: "Приёмка %@".tr, due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), systemImage: "clock")
                            .font(.footnote.weight(.bold)).foregroundStyle(Theme.warning)
                    }
                    Text(remarks.isEmpty ? "Замечаний нет".tr : String(format: "Замечаний: %lld".tr, remarks.count))
                        .font(.headline).foregroundStyle(Theme.ink)
                }
                Spacer(minLength: 6)
                MaketButton(title: "Приёмка") { open(.acceptRoom(plan.id)) }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
            Divider().overlay(Theme.hairline)
            HStack(spacing: 2) {
                ForEach(RoomTab.allCases, id: \.self) { item in
                    MaketSheetTab(title: item.title, symbol: item.symbol, on: tab == item) { toggle(item) }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            if expanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case .dims: dims(plan)
                        case .design: finish(plan)
                        case .works: works(plan, tasks: tasks)
                        case .estimate: money(plan)
                        case .photos: RoomPhotoGrid(planID: plan.id)
                        case nil: EmptyView()
                        }
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
            }
            Spacer(minLength: 0)
        }
        .maketSheet()
    }

    private func toggle(_ next: RoomTab) { withAnimation { tab = tab == next ? nil : next } }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.body).foregroundStyle(Theme.ink)
            Spacer(minLength: 6)
            Text(value).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.vertical, 4)
    }

    private func dims(_ plan: FloorPlan) -> some View {
        let sides = MaketWalls.sides(plan)
        let perimeter = sides.reduce(0) { $0 + $1.length }
        let height = plan.ceilingHeight
        let method = MaketMeasureLog.method(plan)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Размеры").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Spacer()
                Text(method.title.tr + " · " + plan.createdAt.formatted(.dateTime.day().month(.abbreviated)) + " · " + method.accuracy.tr)
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            HStack(spacing: 8) {
                MeasureTile(value: Units.area(plan.area, digits: 1), caption: "пол")
                MeasureTile(value: Units.area(plan.netWallArea, digits: 1), caption: "стены")
                MeasureTile(value: Units.length(height, digits: 2), caption: "высота")
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Стены").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Spacer()
                Text(String(format: "периметр %@".tr, Units.length(perimeter))).font(.footnote).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 0) {
                ForEach(Array(sides.enumerated()), id: \.offset) { index, side in
                    Button { open(.wall(plan.id, index)) } label: {
                        HStack(spacing: 12) {
                            Text(MaketWalls.letter(index)).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                                .frame(width: 34, height: 34)
                                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(MaketWalls.title(index)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text(openingsLine(plan, side: side)).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Text(Units.length(side.length)).font(.body.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < sides.count - 1 { Divider().overlay(Theme.hairline).padding(.leading, 58) }
                }
            }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            Button { step = .networks } label: {
                HStack(spacing: 12) {
                    MaketIcon(asset: "glass-draw", symbol: "bolt.horizontal", size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Электрика и трубы").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("Розетки, свет, вода, слив, отопление — по нормам; где нельзя сверлить").font(.footnote).foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            MaketActionGroup {
                MaketActionRow(symbol: "pencil.and.ruler", title: "Поправить размеры", detail: "стены на плане — в 3D‑студии", separator: true) {
                    openStudio(plan, mode: .plan)
                }
                MaketActionRow(symbol: "ruler", title: "Измерить рулеткой", detail: "камерой", separator: true) { open(.ruler) }
                MaketActionRow(symbol: "viewfinder", title: "Переснять", detail: "снять комнату камерой ещё раз", separator: true) { open(.scanRoom) }
                MaketActionRow(symbol: "door.left.hand.closed", title: "Окна и двери", detail: "вид, размер и цена", separator: true) { step = .openings }
                MaketActionRow(symbol: "list.bullet.rectangle", title: "Все размеры и детали", detail: "короба, розетки, как снято в 3D") { openAll() }
            }
        }
    }

    /// «окно 1,45 × 1,50 м · дверь 0,80 м» или «окон и дверей нет» — проёмы на этой стене.
    private func openingsLine(_ plan: FloorPlan, side: (a: PlanPoint, b: PlanPoint, length: Double)) -> String {
        let found = plan.segments.filter { $0.kind != .wall }.filter { segment in
            let mid = PlanPoint(x: (segment.start.x + segment.end.x) / 2, y: (segment.start.y + segment.end.y) / 2)
            return PlanMath.distance(mid, toSegment: side.a, side.b) < 0.2
        }
        guard !found.isEmpty else { return "окон и дверей нет".tr }
        return found.map { segment -> String in
            let name: String
            switch segment.kind {
            case .window: name = "окно".tr
            case .door: name = "дверь".tr
            default: name = "проём".tr
            }
            return name + " " + Units.length(segment.length, digits: 2) + " × " + Units.length(segment.height, digits: 2)
        }.joined(separator: " · ")
    }

    private func finish(_ plan: FloorPlan) -> some View {
        let proposal = plan.proposals.last
        return VStack(alignment: .leading, spacing: 12) {
            if let proposal {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "Отделка · %@".tr, proposal.style.isEmpty ? proposal.title : proposal.style))
                        .font(.title3.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer()
                    Text(proposal.createdAt.formatted(.dateTime.day().month(.abbreviated))).font(.footnote).foregroundStyle(Theme.muted)
                }
                VStack(spacing: 0) {
                    finishRow("square.grid.3x3", "Пол", proposal.floor)
                    finishRow("rectangle.split.3x3", "Стены", proposal.walls)
                    finishRow("light.panel", "Потолок", proposal.ceiling)
                    ForEach(Array(proposal.materials.prefix(6).enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox").font(.body).foregroundStyle(Theme.ink)
                                .frame(width: 40, height: 40).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                if !item.`where`.isEmpty { Text(item.`where`).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1) }
                            }
                            Spacer(minLength: 6)
                            Text(item.amount).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
                .padding(.vertical, 4)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                if proposal.budgetMax > 0 {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(format: "%@ целиком, с работами".tr, plan.name.tr)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                        Spacer()
                        Text(LiveHomeMoney.short(proposal.budgetMin) + " – " + LiveHomeMoney.short(proposal.budgetMax))
                            .font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    }
                    .padding(14)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
                MaketButton(title: "Открыть в 3D", icon: "cube", fill: true) { openStudio(plan, mode: .inside) }
            } else {
                Text("Отделку ещё не выбрали — примерьте её в 3D‑студии или подберите стиль.").font(.subheadline).foregroundStyle(Theme.muted)
                MaketButton(title: "Сделать дизайн", icon: "wand.and.stars", fill: true) { openAll() }
            }
            MaketActionGroup {
                MaketActionRow(symbol: "rectangle.stack", title: "Варианты и правки", detail: "выбрать, сравнить, поправить словами, рендеры", separator: true) { openAll() }
                if proposal == nil {
                    MaketActionRow(symbol: "cube", title: "Открыть в 3D", detail: "мебель, отделка и свет", separator: true) { openStudio(plan, mode: .inside) }
                }
                MaketActionRow(symbol: "figure.walk", title: "Прогулка", detail: "пройтись по комнате", separator: true) { open(.walkRoom(plan.id)) }
                MaketActionRow(symbol: "paintbrush", title: "Примерить отделку", detail: "на фото или на своей стене") { open(.tryFinish) }
            }
        }
    }

    private func finishRow(_ symbol: String, _ title: String, _ finish: DesignFinish) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.body).foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(finish.material.isEmpty ? title.tr : title.tr + " · " + finish.material)
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(finish.isEmpty ? "—" : [finish.color, finish.details].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func works(_ plan: FloorPlan, tasks: [ProjectTask]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if tasks.isEmpty {
                Text("Задач по этой комнате пока нет. Упомяните комнату в названии задачи — она появится здесь.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            ForEach(tasks) { task in
                HStack(spacing: 10) {
                    MaketStatusDot(status: task.status == .done ? .done : (task.status == .inProgress ? .progress : .idle), size: 20)
                    Text(task.title).font(.body).foregroundStyle(Theme.ink).lineLimit(2)
                    Spacer(minLength: 4)
                    if let due = task.dueDate {
                        Text(due.formatted(.dateTime.day().month(.abbreviated))).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
            MaketActionGroup {
                MaketActionRow(symbol: "exclamationmark.bubble", title: "Снять замечание", detail: "фото и что исправить", separator: true) { open(.newRemark(plan.id)) }
                MaketActionRow(symbol: "checkmark.shield", title: "Приёмка", detail: "проверить и подписать акт", separator: true) { open(.acceptRoom(plan.id)) }
                MaketActionRow(symbol: "checklist", title: "Все задачи", detail: "по всему объекту") { open(.tasks) }
            }
        }
    }

    private func money(_ plan: FloorPlan) -> some View {
        let total = store.floorPlans.reduce(0) { $0 + $1.area }
        let share = total > 0 ? store.budgetPlanned * plan.area / total : 0
        let proposal = plan.proposals.last
        return VStack(alignment: .leading, spacing: 10) {
            row("Доля сметы по площади".tr, share > 0 ? "≈ " + LiveHomeMoney.short(share) : "—")
            if let proposal, proposal.budgetMax > 0 {
                row("Бюджет концепции".tr, LiveHomeMoney.short(proposal.budgetMin) + " – " + LiveHomeMoney.short(proposal.budgetMax))
            }
            MaketActionGroup {
                MaketActionRow(symbol: "shippingbox", title: "Сколько купить", detail: "упаковки и мешки по размерам комнаты", separator: true) { step = .materials }
                if proposal != nil {
                    MaketActionRow(symbol: "rublesign.circle", title: "Цена этого дизайна", detail: "материалы и работы по ценам города", priceKind: "priceEstimate25",
                                   separator: true) { step = .price }
                }
                MaketActionRow(symbol: "doc.text", title: "Смета объекта", detail: "все комнаты вместе") { open(.estimate) }
            }
        }
    }

    private func openStudio(_ plan: FloorPlan, mode: AssistantStudioMode) {
        if let id = plan.apartmentID, store.apartments.contains(where: { $0.id == id }) {
            AssistantBus.shared.openStudio(apartmentID: id, mode: mode)
        } else {
            AssistantBus.shared.openStudio(planID: plan.id, mode: mode)
        }
    }
}

// MARK: - «Как станет» внутри экрана комнаты

struct MaketAfterInline: View {
    let plan: FloorPlan
    var openDesign: () -> Void
    /// «Примерить другой стиль» — дизайн по фото этой комнаты.
    var tryStyle: () -> Void = {}
    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .overlay(alignment: .bottomLeading) {
                            Text("Сделано ИИ").font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Theme.assistantTint, in: MaketPlate()).padding(12)
                        }
                        .overlay(alignment: .topTrailing) {
                            Text("Как станет").font(.footnote.weight(.bold)).foregroundStyle(Color.white)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Theme.heroShade, in: MaketPlate()).padding(12)
                        }
                        .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 8)
                    if let proposal = plan.proposals.last {
                        HStack(alignment: .firstTextBaseline) {
                            Text(String(format: "Стиль %@".tr, proposal.style.isEmpty ? proposal.title : proposal.style))
                                .font(.headline.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer()
                            Text(proposal.createdAt.formatted(.dateTime.day().month(.abbreviated))).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                } else if loaded {
                    VStack(spacing: 10) {
                        MaketIcon(asset: "i3d_photo_design", symbol: "sparkles", size: 80)
                        Text("Пока нет картинки «как станет»").font(.headline).foregroundStyle(Theme.ink)
                        Text("Подберите стиль — ИИ нарисует комнату по вашему плану").font(.subheadline)
                            .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        MaketButton(title: "Подобрать стиль", icon: "sparkles", fill: true, action: openDesign)
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity)
                    .softCard(radius: 28)
                } else {
                    MaketStateView(kind: .loading) {}
                }
                Button { Haptics.tap(); tryStyle() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles").font(.headline).foregroundStyle(Theme.assistant)
                            .frame(width: 40, height: 40).background(Theme.assistantTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Примерить другой стиль").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text("по фото этой комнаты").font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 6)
                        Text(String(format: "ИИ · %@".tr, MaketPrice.label(MaketPrice.credits(.photoDesignStyle))))
                            .font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.assistantTint, in: MaketPlate())
                    }
                    .padding(12)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .scrollIndicators(.hidden)
        .task(id: plan.id) {
            if let look = RoomLookStore.load(plan.id) { image = look }
            else { image = await ObjectVisuals.latestRender(object: nil, plans: [plan]) }
            loaded = true
        }
    }
}

// MARK: - Выбор стены

struct WallPickerSheet: View {
    let plan: FloorPlan
    var pick: (Int) -> Void

    var body: some View {
        NavigationStack {
            MaketList {
                Section {
                    ForEach(Array(MaketWalls.sides(plan).enumerated()), id: \.offset) { index, side in
                        Button { pick(index) } label: {
                            HStack {
                                Text(MaketWalls.title(index)).foregroundStyle(Theme.ink)
                                Spacer()
                                Text(Units.length(side.length)).foregroundStyle(Theme.muted)
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.faint)
                            }
                        }
                    }
                } footer: {
                    Text("Стены — по часовой стрелке от первой стены скана.")
                }
            }
            .navigationTitle(Text("Стена под плиткой"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Стена «под плиткой»

/// Трасса на развёртке стены: система, точки (вдоль стены, высота) в метрах и длина.
struct WallTrace: Identifiable {
    let id: String
    let system: MEPSystem
    let points: [CGPoint]
    let length: Double
    /// Свой цвет и подпись (схема «Инженерные сети»: отопление, слаботочка, газ…); nil — по системе.
    var tint: Color? = nil
    /// Русский ключ: «Отопление», «Слаботочка».
    var label: String? = nil
}

enum WallTraces {
    /// Трассы комнаты по проекту (вода, канализация, электрика), что идут по этой стене. Точка на стене — если ближе 15 см
    /// к её линии; координаты — расстояние от начала стены и высота.
    static func traces(plan: FloorPlan, wall index: Int) -> [WallTrace] {
        let sides = MaketWalls.sides(plan)
        guard sides.indices.contains(index) else { return [] }
        let side = sides[index]
        let proposal = plan.proposals.last
        let room = RoomKind.detect(plan: plan, proposal: proposal)
        let electric = ElectricPlanner.plan(for: plan, proposal: proposal, room: room)
        let mep = MEPRoom.plan(plan: plan, electric: electric, furniture: proposal?.furniture ?? [], room: room)
        return traces(runs: mep.runs.map { WallRun(id: $0.id, system: $0.system, nodes: $0.nodes) }, a: side.a, b: side.b)
    }

    /// Трасса для развёртки: id, система, узлы; свой цвет и подпись — по желанию.
    struct WallRun {
        let id: String
        let system: MEPSystem
        let nodes: [MEPNode]
        var tint: Color? = nil
        var label: String? = nil
    }

    /// Куски трасс, что идут по стене a→b (ближе 15 см к её линии): расстояние от начала стены и высота.
    static func traces(runs: [WallRun], a: PlanPoint, b: PlanPoint) -> [WallTrace] {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = max(a.distance(to: b), 0.01)
        func onWall(_ node: MEPNode) -> CGPoint? {
            let t = ((node.x - a.x) * dx + (node.y - a.y) * dy) / (length * length)
            guard t > -0.02, t < 1.02 else { return nil }
            let px = a.x + dx * t, py = a.y + dy * t
            let off = ((node.x - px) * (node.x - px) + (node.y - py) * (node.y - py)).squareRoot()
            guard off < 0.15 else { return nil }
            return CGPoint(x: min(max(t, 0), 1) * length, y: node.z)
        }
        var out: [WallTrace] = []
        for run in runs {
            var current: [CGPoint] = []
            var pieces: [[CGPoint]] = []
            for node in run.nodes {
                if let p = onWall(node) { current.append(p) } else if !current.isEmpty { pieces.append(current); current = [] }
            }
            if !current.isEmpty { pieces.append(current) }
            for (n, piece) in pieces.enumerated() where piece.count >= 2 {
                let len = zip(piece, piece.dropFirst()).reduce(0.0) { $0 + hypot(Double($1.1.x - $1.0.x), Double($1.1.y - $1.0.y)) }
                out.append(WallTrace(id: "\(run.id)-\(n)", system: run.system, points: piece, length: len, tint: run.tint, label: run.label))
            }
        }
        return out
    }

    static func color(_ system: MEPSystem) -> Color {
        switch system {
        case .hotWater: return Theme.Model.hot
        case .coldWater: return Theme.Model.cold
        case .sewer: return Theme.Model.drain
        case .power, .lighting: return Theme.Model.cable
        }
    }

    /// Русский ключ: «ГВС», «ХВС», «Слив», «Кабель».
    static func short(_ system: MEPSystem) -> String {
        switch system {
        case .hotWater: return "ГВС"
        case .coldWater: return "ХВС"
        case .sewer: return "Слив"
        case .power, .lighting: return "Кабель"
        }
    }

    static func long(_ system: MEPSystem) -> String {
        switch system {
        case .hotWater: return "горячая вода"
        case .coldWater: return "холодная вода"
        case .sewer: return "канализация"
        case .power, .lighting: return "электрика"
        }
    }
}

struct WallUnderTileView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: UUID
    let wall: Int
    /// Трассы уже посчитаны (схема «Инженерные сети» всего объекта) — показать их, а не комнатные.
    var provided: [WallTrace]? = nil

    @State private var under = true
    @State private var traces: [WallTrace] = []
    @State private var pickerItem: PhotosPickerItem?
    @State private var camera = false
    @State private var cameraImage: UIImage?
    @State private var viewing: ProjectPhoto?
    @State private var material = false

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == planID } }
    private var photos: [ProjectPhoto] {
        store.projectPhotos.filter { $0.roomID == planID && $0.wall == wall }
    }

    var body: some View {
        let sides = plan.map(MaketWalls.sides) ?? []
        let length = sides.indices.contains(wall) ? sides[wall].length : 2
        let height = plan?.ceilingHeight ?? 2.7
        VStack(spacing: 12) {
            MaketTopBar(title: MaketWalls.title(wall), subtitle: (plan?.name.tr ?? "") + " · " + "под плиткой".tr, back: { dismiss() }) {
                Button { material = true } label: { Label("Материал на стене", systemImage: "square.grid.3x3.fill") }
                Button { ContactActions.share([snapshot(length: length, height: height)]) } label: {
                    Label("Поделиться схемой", systemImage: "square.and.arrow.up")
                }
            }
            .padding(.horizontal, 16)
            MaketSegments(selection: $under, items: [(false, "Плитка", nil), (true, "Под плиткой", "square.3.layers.3d")])
            WallCanvas(length: length, height: height, traces: under ? traces : [])
                .padding(.horizontal, 20)
                .frame(maxHeight: .infinity)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    advice(height: height)
                    legend
                    HStack {
                        Text("Фото до закрытия стены").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                        Spacer()
                        if let last = photos.first { Text(last.createdAt.formatted(.dateTime.day().month(.abbreviated))).font(.subheadline).foregroundStyle(Theme.muted) }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                                Button { viewing = photo } label: {
                                    LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 400)
                                        .frame(width: 92, height: 92)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(alignment: .topLeading) {
                                            Text(verbatim: "\(index + 1)").font(.footnote.weight(.heavy)).foregroundStyle(Color.white)
                                                .frame(width: 22, height: 22).background(Theme.heroShade, in: MaketPlate()).padding(6)
                                        }
                                }
                                .buttonStyle(PressScaleStyle(scale: 0.96))
                            }
                            PhotosPicker(selection: $pickerItem, matching: .images) {
                                addTile("photo.badge.plus", "Из галереи")
                            }
                            Button { camera = true } label: { addTile("camera", "Снять") }
                                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                        }
                    }
                }
                .padding(16)
            }
            .frame(height: 330)
            .maketSheet()
        }
        .background { MeshBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Стена под плиткой")
        .navigationDestination(isPresented: $material) { WallMaterialView(planID: planID, wall: wall) }
        .task(id: planID) {
            if let provided {
                traces = provided
                return
            }
            guard let plan else { return }
            let index = wall
            let found = await Task.detached(priority: .userInitiated) { WallTraces.traces(plan: plan, wall: index) }.value
            traces = found
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { save(image) }
                pickerItem = nil
            }
        }
        .sheet(isPresented: $camera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
        .onChange(of: cameraImage) { _, image in
            guard let image else { return }
            save(image)
            cameraImage = nil
        }
        .sheet(item: $viewing) { photo in MaketPhotoViewer(photo: photo) }
    }

    private func save(_ image: UIImage) {
        let caption = (plan?.name.tr ?? "") + " · " + MaketWalls.title(wall)
        if (try? store.addProjectPhoto(image, caption: caption, roomID: planID, wall: wall, hidden: true)) != nil { Haptics.success() }
    }

    private func addTile(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .frame(width: 92, height: 92)
        .quietPlate(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Где можно сверлить: выше самой высокой трассы плюс 15 см (по проекту); трасс нет — так и пишем.
    @ViewBuilder private func advice(height: Double) -> some View {
        let top = traces.flatMap(\.points).map { Double($0.y) }.max()
        let cables = traces.contains { $0.system == .power || $0.system == .lighting }
        let safe = top.map { min($0 + 0.15, height) }
        HStack(spacing: 12) {
            Image(systemName: traces.isEmpty ? "checkmark" : "exclamationmark")
                .font(.headline.weight(.heavy)).foregroundStyle(traces.isEmpty ? Theme.onStatus : Theme.onAccent)
                .frame(width: 40, height: 40).background(traces.isEmpty ? Theme.success : Theme.fill, in: MaketPlate())
            VStack(alignment: .leading, spacing: 2) {
                if let safe, safe < height - 0.1 {
                    Text(String(format: "Сверлить можно выше %@".tr, Units.length(safe))).font(.headline).foregroundStyle(Theme.ink)
                } else if traces.isEmpty {
                    Text("Трасс по проекту на этой стене нет").font(.headline).foregroundStyle(Theme.ink)
                } else {
                    Text("Трассы на всю высоту — сверлите только между ними").font(.headline).foregroundStyle(Theme.ink)
                }
                Text(cables ? "кроме вертикальных полос — там кабель; сверьтесь с фото до закрытия" : "схема по проекту — сверьтесь с фото до закрытия")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background((traces.isEmpty ? Theme.accentTint : Theme.progressFill.opacity(0.14)), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    /// Строка легенды: подпись, пояснение, цвет, тонкая ли линия (кабель), длина на стене.
    private struct LegendEntry: Identifiable {
        let id: String
        let short: String
        let long: String
        let color: Color
        let thin: Bool
        let sum: Double
    }

    /// По системам (ГВС, ХВС, слив, кабель) или — у схемы «Инженерные сети» — по слоям, что есть на стене.
    private var legendEntries: [LegendEntry] {
        if traces.contains(where: { $0.label != nil }) {
            var order: [String] = []
            var found: [String: LegendEntry] = [:]
            for trace in traces {
                let key = trace.label ?? WallTraces.short(trace.system)
                let previous = found[key]
                if previous == nil { order.append(key) }
                let long = trace.label == nil ? WallTraces.long(trace.system) : "по схеме инженерных сетей"
                found[key] = LegendEntry(id: key, short: key, long: previous?.long ?? long,
                                         color: previous?.color ?? trace.tint ?? WallTraces.color(trace.system),
                                         thin: trace.system == .power || trace.system == .lighting, sum: (previous?.sum ?? 0) + trace.length)
            }
            return order.compactMap { found[$0] }
        }
        let systems: [MEPSystem] = [.hotWater, .coldWater, .sewer, .power]
        return systems.map { system in
            let sum = traces.filter { $0.system == system || (system == .power && $0.system == .lighting) }.reduce(0) { $0 + $1.length }
            return LegendEntry(id: system.rawValue, short: WallTraces.short(system), long: WallTraces.long(system), color: WallTraces.color(system),
                               thin: system == .power, sum: sum)
        }
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(legendEntries) { entry in
                HStack(spacing: 10) {
                    MaketPlate().fill(entry.color).frame(width: 26, height: entry.thin ? 3 : 6)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: entry.short.tr + " · " + (entry.sum > 0 ? Units.length(entry.sum) : "—"))
                            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        Text(entry.long.tr).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .softCard(radius: 18)
            }
        }
    }

    @MainActor private func snapshot(length: Double, height: Double) -> UIImage {
        let renderer = ImageRenderer(content: WallCanvas(length: length, height: height, traces: traces)
            .frame(width: 900, height: 900).padding(30).background(Color.white)
            .environment(\.colorScheme, .light))
        renderer.scale = 2
        return renderer.uiImage ?? UIImage()
    }
}

/// Развёртка стены: плитка сеткой, размеры по краям; трассы цветом и запретные полосы для сверления.
struct WallCanvas: View {
    let length: Double
    let height: Double
    let traces: [WallTrace]

    var body: some View {
        GeometryReader { proxy in
            let margin: CGFloat = 30
            let scale = min((proxy.size.width - margin * 2) / CGFloat(max(length, 0.5)), (proxy.size.height - margin * 2) / CGFloat(max(height, 0.5)))
            let w = CGFloat(length) * scale, h = CGFloat(height) * scale
            let origin = CGPoint(x: (proxy.size.width - w) / 2 + margin * 0.3, y: (proxy.size.height - h) / 2 - 6)
            Canvas { context, _ in
                let rect = CGRect(origin: origin, size: CGSize(width: w, height: h))
                context.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(Theme.Model.tileFill))
                // Плитка 30 × 60 см.
                var grid = Path()
                var x = rect.minX + 0.3 * scale
                while x < rect.maxX - 1 { grid.move(to: CGPoint(x: x, y: rect.minY)); grid.addLine(to: CGPoint(x: x, y: rect.maxY)); x += 0.3 * scale }
                var y = rect.maxY - 0.6 * scale
                while y > rect.minY + 1 { grid.move(to: CGPoint(x: rect.minX, y: y)); grid.addLine(to: CGPoint(x: rect.maxX, y: y)); y -= 0.6 * scale }
                context.stroke(grid, with: .color(Theme.Model.tileLine), lineWidth: 1)
                context.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(Theme.Model.edge), lineWidth: 1.5)
                func point(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * scale, y: rect.maxY - p.y * scale) }
                // Запретные полосы: 10 см по обе стороны трассы.
                for trace in traces {
                    var band = Path()
                    band.addLines(trace.points.map(point))
                    context.stroke(band, with: .color(Theme.Model.noDrill), style: StrokeStyle(lineWidth: 0.2 * scale, lineCap: .round, lineJoin: .round))
                }
                for trace in traces {
                    var line = Path()
                    line.addLines(trace.points.map(point))
                    let cable = trace.system == .power || trace.system == .lighting
                    context.stroke(line, with: .color(trace.tint ?? WallTraces.color(trace.system)),
                                   style: StrokeStyle(lineWidth: cable ? 2.5 : (trace.system == .sewer ? 9 : 5), lineCap: .round, lineJoin: .round,
                                                      dash: cable ? [7, 5] : []))
                }
                // Размеры.
                var dim = Path()
                dim.move(to: CGPoint(x: rect.minX, y: rect.maxY + 18)); dim.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY + 18))
                dim.move(to: CGPoint(x: rect.minX - 18, y: rect.minY)); dim.addLine(to: CGPoint(x: rect.minX - 18, y: rect.maxY))
                context.stroke(dim, with: .color(Theme.muted), lineWidth: 1)
                context.draw(Text(Units.length(length)).font(.caption.weight(.bold)).foregroundColor(Theme.muted),
                             at: CGPoint(x: rect.midX, y: rect.maxY + 18))
                var vertical = context
                vertical.translateBy(x: rect.minX - 18, y: rect.midY)
                vertical.rotate(by: .degrees(-90))
                vertical.draw(Text(Units.length(height)).font(.caption.weight(.bold)).foregroundColor(Theme.muted), at: .zero)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(traces.isEmpty ? "Стена в плитке" : "Стена под плиткой: трассы по проекту"))
    }
}

import SwiftUI

// MARK: - Пример «Дом в соснах»: готовый объект, в котором можно всё нажимать
// Дом во всю ширину с ползунком «ночь — день», комнаты снимками, прогулка, 3D, смета и план по этажам. Своё не меняется; «Сделать своим»
// заводит отдельный объект.

struct DemoObjectView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var level = 0
    @State private var threeD = true
    /// Ползунок света: 0 — ночь, 1 — день.
    @State private var daylight = 0.35
    @State private var room: FloorPlan?
    @State private var estimate = false
    /// «Сделать своим» уже нажали: вторая такая же копия не нужна.
    @State private var adopted = false

    private let house = DemoVilla.apartment()
    private let sum = ReelFacts.pineHouse(AppLanguage.isRussian ? .ru : .en).estimateTotal ?? 0

    /// Комнаты этажа: первыми — у которых есть готовый рендер.
    private var rooms: [FloorPlan] {
        let floor = house.rooms.filter { ($0.level ?? 0) == level }
        return floor.filter { DemoPictures.image($0.id) != nil } + floor.filter { DemoPictures.image($0.id) == nil }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 14) {
                    lamp
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) { ForEach(rooms) { plan in tile(plan) } }.padding(.horizontal, 20)
                    }
                    .frame(height: 176)
                    .padding(.horizontal, -20)
                    MaketClipShelf(items: doors, columns: 4)
                    SectionHeader("План по этажам", note: Units.area(house.area, digits: 0)).padding(.top, 8)
                    model
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 24)
                .readableWidth()
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: .top)
        .screenBackground()
        .overlay(alignment: .top) { band }
        .pageTitle(DemoVilla.name.tr)
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Пример «Дом в соснах»")
        .maketPinned {
            MaketButtonRow {
                MaketButton(title: "Сделать своим", fill: true) { adopt() }
                MaketButton(title: "Свой объект", primary: false, fill: true) { open(.newObject) }
            }
        }
        .sheet(item: $room) { plan in DemoRoomSheet(plan: plan) }
        .sheet(isPresented: $estimate) { PinesEstimateSheet() }
    }

    /// Всегда на виду: это не ваш объект и как выйти.
    private var band: some View {
        HStack(spacing: 10) {
            Text("Это пример").font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
            Spacer(minLength: 4)
            Button { Haptics.tap(); dismiss() } label: {
                Text("Выйти").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 18).frame(minHeight: 44).background(Theme.sceneAccent, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
        .padding(.leading, 18).padding(.trailing, 5).padding(.vertical, 5)
        .background(Theme.photoTag.opacity(0.82), in: Capsule())
        .padding(.horizontal, 16).padding(.top, 4)
        .readableWidth(720)
    }

    /// Дом ночью и днём: свет меняет ползунок под ним.
    private var hero: some View {
        Color.clear.aspectRatio(390 / 396, contentMode: .fit)
            .overlay(alignment: .top) {
                ZStack {
                    Image("house-evening").resizable().scaledToFill()
                    Image("house-lit").resizable().scaledToFill().opacity(1 - abs(daylight - 0.35) / 0.35)
                    Image("house-day").resizable().scaledToFill().opacity(min(max((daylight - 0.35) / 0.65, 0), 1))
                }
            }
            .clipped()
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.45), location: 0), .init(color: Color.black.opacity(0), location: 0.3),
                                       .init(color: Theme.background.opacity(0), location: 0.5), .init(color: Theme.background, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 3) {
                    Text(DemoVilla.name.tr).maketFont(32, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: Units.area(house.area, digits: 0) + " · " + String(format: "комнат: %lld".tr, house.rooms.count)).font(.body).foregroundStyle(Theme.inkSecondary)
                }
                .padding(.horizontal, 20).padding(.bottom, 6)
            }
            .accessibilityElement(children: .combine)
    }

    private var lamp: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.fill")
            Slider(value: $daylight, in: 0...1).tint(Theme.fill).accessibilityLabel(Text("Ночь и день"))
            Image(systemName: "sun.max.fill")
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
    }

    /// Макет по этажам: коснулись комнаты — её готовый дизайн.
    private var model: some View {
        let layout = MaketLayout.cached(house.rooms, level: level)
        return VStack(spacing: 0) {
            MaketModelView(layout: layout, threeD: threeD, selected: picked, showChips: false,
                           insets: EdgeInsets(top: 14, leading: 10, bottom: 10, trailing: 10))
                .frame(height: 280)
                .clipped()
            HStack(spacing: 10) {
                MaketSegments(selection: $threeD, items: [(false, "2D", nil), (true, "3D", nil)])
                Spacer(minLength: 0)
                if layout.levels.count > 1 {
                    MaketSegments(selection: $level, items: layout.levels.map { ($0, MaketLayout.floorTitle($0), nil) })
                }
            }
            .padding(12)
        }
        .maketHero(padding: 0)
    }

    private var picked: Binding<UUID?> {
        Binding(get: { room?.id }, set: { id in room = id.flatMap { id in house.rooms.first { $0.id == id } } })
    }

    private var doors: [MaketGlassFunction] {
        [MaketGlassFunction(id: "walk", icon: "tour", title: "Прогулка", note: "") { AppNavigator.shared.watchDemo(.demoWalk) },
         MaketGlassFunction(id: "studio", icon: "studio", title: "В 3D", note: "") { AppNavigator.shared.watchDemo(.demoStudio) },
         MaketGlassFunction(id: "estimate", icon: "smeta", title: "Смета", note: MoneyText.short(sum)) { estimate = true },
         MaketGlassFunction(id: "clips", icon: "reel", title: "Ролики", note: "") { open(.clips()) }]
    }

    private func adopt() {
        guard !adopted else { return }
        adopted = true
        // Отдельным объектом: девятнадцать чужих комнат в своей квартире ни к чему.
        store.startObject(name: DemoVilla.name.tr, kind: .house)
        store.adoptExample()
        Haptics.success()
        AppNavigator.shared.go(.objectMap)
    }

    private func tile(_ plan: FloorPlan) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Button { Haptics.tap(); room = plan } label: {
            DemoRoomPicture(plan: plan).frame(width: 138, height: 176)
                .overlay { LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.75)], startPoint: .center, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(plan.name.tr).font(.subheadline.weight(.semibold)).lineLimit(plan.name.tr.wordLines).minimumScaleFactor(0.6).wholeWords(plan.name.tr)
                        Text(verbatim: Units.area(plan.area, digits: 1)).font(.footnote).opacity(0.8)
                    }
                    .foregroundStyle(Theme.onScene).multilineTextAlignment(.leading).padding(13)
                }
                .clipShape(shape).contentShape(shape)
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// Готовые рендеры комнат примера — по номеру комнаты.
@MainActor private enum DemoPictures {
    private static let ready: [UUID: UIImage] = {
        guard let demo = DemoRenders.apartment else { return [:] }
        var out: [UUID: UIImage] = [:]
        for frame in demo.frames {
            guard let index = frame.room, demo.map.rooms.indices.contains(index) else { continue }
            let id = demo.map.rooms[index].id
            if out[id] == nil { out[id] = frame.image }
        }
        return out
    }()

    static func image(_ room: UUID) -> UIImage? { ready[room] }
}

/// Рендер комнаты примера, а если его нет — снимок её 3D‑модели.
private struct DemoRoomPicture: View {
    let plan: FloorPlan
    @State private var model: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image = DemoPictures.image(plan.id) ?? model {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    RoomSketch(plan: plan)
                }
            }
            .background(Theme.panelRaised)
            .clipped()
            .accessibilityHidden(true)
            .task(id: plan.id) {
                guard DemoPictures.image(plan.id) == nil else { return }
                let plan = self.plan
                model = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
            }
    }
}

/// Готовый дизайн комнаты примера: картинка, стиль и материалы.
private struct DemoRoomSheet: View {
    let plan: FloorPlan

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: plan.name.tr)
                DemoRoomPicture(plan: plan).frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(alignment: .topLeading) { MaketTag("Пример", kind: .photo).padding(12) }
                if let design = plan.chosenProposal { words(design) }
                MaketButtonRow {
                    MaketButton(title: "Прогулка", icon: "figure.walk", primary: false, fill: true) { AppNavigator.shared.watchDemo(.demoWalk) }
                    MaketButton(title: "Открыть в 3D", icon: "cube", primary: false, fill: true) { AppNavigator.shared.watchDemo(.demoStudio) }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }

    private func words(_ design: DesignProposal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: Units.area(plan.area, digits: 1) + " · " + design.style.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            if !design.summary.isEmpty { Text(design.summary.tr).captionStyle() }
            ForEach(Array(design.materials.enumerated()), id: \.offset) { _, item in
                Text(verbatim: item.where.tr + ": " + item.name.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .softCard()
    }
}

/// Смета примера «Дом в соснах»: итог и разделы под ключ — живые полосы, сумма «набегает».
struct PinesEstimateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var shown = false
    private let facts = ReelFacts.pineHouse(AppLanguage.isRussian ? .ru : .en)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HeroImageCard(image: Image("DemoPinesHero"), title: "Дом в соснах", subtitle: "2 этажа · 19 комнат · 432 м² · смета 31,4 млн ₽", tag: "Пример", height: 220)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Смета под ключ").captionStyle()
                        Text(CalculationEngine.money(shown ? (facts.estimateTotal ?? 0) : 0))
                            .maketFont(38, .semibold, relativeTo: .largeTitle).monospacedDigit().tracking(-1)
                            .foregroundStyle(Theme.ink)
                            .contentTransition(.numericText(value: shown ? (facts.estimateTotal ?? 0) : 0))
                    }
                    VStack(spacing: 14) {
                        ForEach(Array(facts.sections.enumerated()), id: \.offset) { index, section in
                            sectionRow(section, index: index)
                        }
                    }
                    .padding(16)
                    .softCard()
                    InfoNote(text: "Это пример: цены — по рынку, разделы — как в полной смете дома. Свою смету посчитаете по своему проекту.")
                    MaketButton(title: "Открыть в 3D", icon: "cube", primary: false, fill: true) { AppNavigator.shared.watchDemo(.demoStudio) }
                }
                .padding(20)
            }
            .screenBackground()
            .pageTitle("Смета примера")
            .windowBar { dismiss() }
            .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.9).delay(0.2)) { shown = true } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func sectionRow(_ section: ReelFacts.Section, index: Int) -> some View {
        let total = max(1, facts.estimateTotal ?? 1)
        let share = section.amount / total
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(CalculationEngine.money(section.amount)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    MaketPlate().fill(Theme.panelRaised)
                    MaketPlate().fill(Theme.fill).frame(width: geo.size.width * (shown ? share : 0))
                        .animation(.spring(response: 0.7, dampingFraction: 0.85).delay(0.08 * Double(index)), value: shown)
                }
            }
            .frame(height: 8)
        }
    }
}

extension AppStore {
    /// Пример «Дом в соснах» — копией в открытый объект: комнаты с дизайном, их можно менять как свои. Возвращает его номер.
    @discardableResult
    func adoptExample() -> UUID {
        let id = UUID(), start = Date()
        let rooms = DemoContent.villa().rooms.enumerated().map { index, plan -> FloorPlan in
            var copy = plan
            copy.id = UUID()
            copy.apartmentID = id
            copy.apartmentName = "Пример: Дом в соснах".tr
            copy.createdAt = start.addingTimeInterval(Double(index) * 0.001)
            copy.proposals = plan.proposals.map { proposal in var p = proposal; p.id = UUID(); return p }
            return copy
        }
        floorPlans.append(contentsOf: rooms)
        track("example_opened")
        return id
    }
}

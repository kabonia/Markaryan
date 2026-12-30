import SwiftUI
import SceneKit

// MARK: - Студия: панели, свет, ракурсы, подсказки, демо (STUDIO_PLAN.md §2.5–2.14)
// Светлое стекло везде. Каждый кусок — отдельная структура с явными параметрами: тело ProStudioView остаётся маленьким.

/// Демо‑проект студии «Дом в соснах»: план, дом снаружи и название.
@MainActor enum StudioDemo {
    static func project() -> (plans: [FloorPlan], house: HouseResult?, title: String) {
        return (DemoContent.villa().rooms, nil, "Дом в соснах")
    }
}

/// Суммы для студии: «1,25 млн», «54 900 ₽» (дробная часть и валюта — как в настройках денег).
enum StudioMoney {
    static func short(_ value: Double) -> String {
        if value >= 1_000_000 {
            let millions = StudioNumber.decimal(value / 1_000_000, digits: value >= 10_000_000 ? 1 : 2)
            return String(format: "%@ млн".tr, millions)
        }
        return CalculationEngine.money(value)
    }

    static func full(_ value: Double) -> String { CalculationEngine.money(value) }

    /// Сумма без знака валюты — крупной цифрой, валюта отдельной подписью: «184 200», «1,25 млн».
    static func shortNumber(_ value: Double) -> String {
        let text = short(value), sign = CalculationEngine.currencySymbol
        guard text.hasSuffix(sign) else { return text }
        // Пробел перед знаком неразрывный — убираем любой.
        return String(text.dropLast(sign.count)).trimmingCharacters(in: .whitespaces)
    }

    /// Подпись валюты под крупной суммой: «рублей» у рубля, иначе сам знак («$», «€»).
    static var currencyCaption: String {
        CalculationEngine.currencySymbol == "₽" ? "рублей".tr : CalculationEngine.currencySymbol
    }

    /// «+54 900 ₽» / «−12 000 ₽».
    static func delta(_ value: Double) -> String { (value >= 0 ? "+" : "−") + CalculationEngine.money(abs(value)) }
}

/// Палитра плитки комнаты по её виду.
enum StudioPalette {
    static func room(_ kind: RoomKind) -> IconPalette {
        switch kind {
        case .living: return .orange
        case .bedroom, .kids: return .blue
        case .kitchen, .cafe: return .green
        case .bathroom: return .teal
        case .hall: return .amber
        case .office: return .violet
        default: return .slate
        }
    }

    /// Значок и цвет группы сметы «По работам»: отделка, окна и двери, черновые, инженерия, логистика, мебель.
    static func group(_ group: String) -> (String, IconPalette) {
        switch group {
        case "Полы": return ("square.grid.3x3.fill", .amber)
        case "Стены": return ("square.split.2x2", .blue)
        case "Потолок": return ("light.panel", .slate)
        case "Плинтус": return ("ruler", .teal)
        case "Окна": return ("window.vertical.closed", .blue)
        case "Двери": return ("door.left.hand.closed", .amber)
        case "Мебель": return ("sofa.fill", .orange)
        case "Демонтаж": return ("hammer.fill", .slate)
        case "Черновые", "Черновые работы": return ("square.3.layers.3d", .violet)
        case "Электрика": return ("bolt.fill", .amber)
        case "Сантехника": return ("drop.fill", .teal)
        case "Логистика", "Доставка и вывоз мусора": return ("shippingbox.fill", .green)
        case "Отделка": return ("paintbrush.fill", .blue)
        case "Свои работы": return ("person.crop.circle", .violet)
        default: return ("square", .slate)
        }
    }

    static func icon(_ kind: RoomKind) -> String {
        switch kind {
        case .living: return "sofa.fill"
        case .bedroom, .kids: return "bed.double.fill"
        case .kitchen, .cafe: return "fork.knife"
        case .bathroom: return "shower.fill"
        case .hall: return "door.left.hand.closed"
        case .office: return "desktopcomputer"
        default: return "square.split.bottomrightquarter"
        }
    }
}

// MARK: - Общие кусочки

/// Заголовок панели: «Каталог» 24 heavy и круглая «закрыть».
struct StudioPanelHeader: View {
    let title: String
    var subtitle: String? = nil
    let close: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).maketFont(24, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                if let subtitle { Text(subtitle.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer(minLength: 8)
            if let close {
                Button { Haptics.tap(); close() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 34, height: 34).quietPlate(in: Circle())
                        .tapArea(5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Закрыть"))
            }
        }
    }
}

/// Чип выбора внутри панелей: тихая плашка, выбранный — светлая. Жёлтый — только у главного действия («Готово»).
struct StudioChip: View {
    let title: String
    var icon: String? = nil
    var selected = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
                Text(title.tr).maketFont(15, .semibold, relativeTo: .subheadline).lineLimit(1)
            }
            .foregroundStyle(selected ? Theme.onChosen : Theme.ink)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(selected ? Theme.chosen : Theme.panelRaised, in: MaketPlate())
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Время суток: «Свет 14:00» и ползунок с небом

struct StudioLightCard: View {
    @Binding var hour: Double
    var range: ClosedRange<Double> = 6...23
    var title = "Время суток"
    /// Часы и название уже стоят над лентой (`StudioLightSheet`).
    var titled = true
    @GestureState private var dragging = false

    static func clock(_ hour: Double) -> String {
        let h = Int(hour.rounded(.down)), m = Int(((hour - hour.rounded(.down)) * 60).rounded())
        return String(format: "%02lld:%02lld", m == 60 ? h + 1 : h, m == 60 ? 0 : m)
    }

    /// Утро, день, закат, вечер — цвета неба, а не интерфейса: от темы не зависят.
    private static let sky = LinearGradient(stops: [.init(color: Theme.rgb(0xFFB86B), location: 0), .init(color: Theme.rgb(0xFFE7A3), location: 0.3),
                                                    .init(color: Theme.rgb(0xA9CDEE), location: 0.55), .init(color: Theme.rgb(0xFFB86B), location: 0.78),
                                                    .init(color: Theme.rgb(0x334A6B), location: 1)], startPoint: .leading, endPoint: .trailing)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if titled {
                HStack {
                    Text(title.tr).maketFont(16, .semibold).foregroundStyle(Theme.ink)
                    Spacer(minLength: 4)
                    Text(Self.clock(hour)).maketFont(16, .semibold).monospacedDigit().foregroundStyle(Theme.ink)
                }
            }
            GeometryReader { geo in
                let width = max(1, geo.size.width - 28)
                let t = (hour - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    MaketPlate().fill(Self.sky)
                        .frame(height: 8)
                        .padding(.horizontal, 14)
                    Circle().fill(Theme.paper).frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                        .shadow(color: Theme.raisedShadow, radius: 3, y: 2)
                        .scaleEffect(dragging ? 1.1 : 1)
                        .offset(x: CGFloat(max(0, min(1, t))) * width)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { value in
                        let x = max(0, min(1, (value.location.x - 14) / width))
                        let raw = range.lowerBound + Double(x) * (range.upperBound - range.lowerBound)
                        let stepped = (raw * 4).rounded() / 4
                        if stepped != hour { hour = stepped; if stepped.truncatingRemainder(dividingBy: 1) == 0 { Haptics.selection() } }
                    })
            }
            .frame(height: 44)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title.tr))
        .accessibilityValue(Text(Self.clock(hour)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: hour = min(range.upperBound, hour + 0.5)
            case .decrement: hour = max(range.lowerBound, hour - 0.5)
            @unknown default: break
            }
        }
    }
}

// MARK: - Рулетка в 3D

/// Карточка рулетки в 3D: что меряем, итог или что коснуться; «Готово» — снова выбор предметов.
struct StudioMeasureBar: View {
    @ObservedObject var studio: ProStudioController

    /// Русский ключ: что сделать на экране для выбранного замера.
    private var hint: String {
        switch studio.measureKind {
        case .length: return studio.measure.isEmpty ? "Коснитесь двух точек" : "Коснитесь второй точки"
        case .area: return "Коснитесь пола комнаты"
        case .height: return "Коснитесь пола — покажем высоту потолка"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "ruler").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(studio.measureText ?? hint.tr)
                    .maketFont(studio.measureText == nil ? 15 : 20, studio.measureText == nil ? .semibold : .heavy, relativeTo: .subheadline)
                    .monospacedDigit().foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Готово") { Haptics.tap(); studio.tool = .select }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
            PillSegmented(selection: $studio.measureKind,
                          segments: ProStudioController.MeasureKind.allCases.map { PillSegment($0.title, value: $0) }, style: .neutral)
        }
        .padding(12)
        .frame(maxWidth: 420, alignment: .leading)
        .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

// MARK: - Шаблоны окон и дверей каталога

enum StudioCatalogPanel {
    struct OpeningTile: Identifiable {
        let title: String
        let icon: String
        let spec: PlanEditor.OpeningSpec
        var id: String { title }
    }

    static let openings: [OpeningTile] = [
        OpeningTile(title: "Окно 120×150", icon: "window.vertical.closed", spec: .window(wall: 0, from: 0)),
        // Окно в пол: подоконника нет (sill 0) — форма включает «Окно в пол», 3D рисует порог, смета не считает подоконник.
        OpeningTile(title: "Окно в пол 90×220", icon: "window.vertical.open",
                    spec: PlanEditor.OpeningSpec(kind: .window, wall: 0, from: 0, width: 0.9, height: 2.2, sill: 0)),
        OpeningTile(title: "Дверь 80×210", icon: "door.left.hand.closed", spec: .door(wall: 0, from: 0)),
        OpeningTile(title: "Двустворчатая 140×210", icon: "door.french.closed",
                    spec: PlanEditor.OpeningSpec(kind: .door, wall: 0, from: 0, width: 1.4, height: 2.1, sill: 0)),
        OpeningTile(title: "Проём 90×210", icon: "rectangle.portrait",
                    spec: PlanEditor.OpeningSpec(kind: .opening, wall: 0, from: 0, width: 0.9, height: 2.1, sill: 0)),
        // С типом: такие окна и двери сразу идут в смету (тип можно сменить в «Тип и цена»).
        OpeningTile(title: "Окно ПВХ 3‑створчатое 210×150", icon: "window.casement",
                    spec: typedTemplate(.window, width: 2.1, height: 1.5, sill: 0.85,
                                        window: windowType(.pvc, .triple, sashes: [.tiltTurn, .fixed, .tiltTurn]))),
        OpeningTile(title: "Панорамное 240×250", icon: "window.vertical.open",
                    spec: typedTemplate(.window, width: 2.4, height: 2.5, sill: 0,
                                        window: windowType(.aluminiumWarm, .triple, sashes: [.fixed, .slide, .slide, .fixed], sill: false))),
        OpeningTile(title: "Входная 96×205", icon: "door.left.hand.closed",
                    spec: typedTemplate(.door, width: 0.96, height: 2.05,
                                        door: doorType(.entrance, .steel, opensOut: true, threshold: true))),
        OpeningTile(title: "Раздвижная 80×200", icon: "door.sliding.right.hand.closed",
                    spec: typedTemplate(.door, width: 0.8, height: 2.0, door: doorType(.sliding, .ecoVeneer))),
        OpeningTile(title: "Скрытая 80×210", icon: "rectangle.portrait.fill",
                    spec: typedTemplate(.door, width: 0.8, height: 2.1, door: doorType(.interior, .enamel, trimBothSides: false))),
        OpeningTile(title: "Балконный блок ПВХ 70×220", icon: "door.sliding.right.hand.closed",
                    spec: typedTemplate(.door, width: 0.7, height: 2.2, door: doorType(.balcony, .pvc, threshold: true))),
    ]

    /// Шаблон проёма с типом окна или двери (wall и from не важны — их задаёт касание стены).
    private static func typedTemplate(_ kind: PlanSegment.Kind, width: Double, height: Double, sill: Double = 0,
                                      window: WindowSpec? = nil, door: DoorSpec? = nil) -> PlanEditor.OpeningSpec {
        var spec = PlanEditor.OpeningSpec(kind: kind, wall: 0, from: 0, width: width, height: height, sill: sill)
        spec.window = kind == .window ? window : nil
        spec.door = kind == .door ? door : nil
        return spec
    }

    private static func windowType(_ profile: WindowProfile, _ glazing: WindowGlazing, sashes: [WindowSash], sill: Bool = true) -> WindowSpec {
        var spec = WindowSpec()
        spec.profile = profile
        spec.glazing = glazing
        spec.sashes = sashes
        spec.sill = sill
        return spec
    }

    private static func doorType(_ kind: DoorKind, _ material: DoorMaterial, opensOut: Bool = false, threshold: Bool = false,
                                 trimBothSides: Bool = true) -> DoorSpec {
        var spec = DoorSpec()
        spec.kind = kind
        spec.material = material
        spec.opensOut = opensOut
        spec.threshold = threshold
        spec.trimBothSides = trimBothSides
        return spec
    }
}

// MARK: - Отделка: пол, стены, потолок, плинтус

struct StudioFinishPanel: View {
    @ObservedObject var studio: ProStudioController
    let close: (() -> Void)?
    /// false — без заголовка «Отделка»: вкладка «Отделка» нижнего листа студии (заголовок — сама вкладка).
    var showsHeader = true
    /// Полоса внизу после касания пола или стены (`StudioSurfaceStrip`): только цена и образцы в ряд.
    var strip = false
    @ObservedObject private var materials = UserMaterialStore.shared
    /// Свои цвета стен.
    @AppStorage(OwnPaints.key) private var ownPaints = ""
    @State private var adding: AddOwnSheet.Start?
    @State private var allRooms = false
    /// Ширина сетки образцов (меряется): сколько колонок влезает во всю ширину.
    @State private var gridWidth: CGFloat = 0

    /// Образец не уже 100, колонок не меньше трёх: подпись 13 помещается целыми словами.
    private static let tileMinimum: CGFloat = 100
    private static let spacing: CGFloat = 10

    private var columnCount: Int {
        guard gridWidth > 0 else { return 3 }
        return max(3, Int((gridWidth + Self.spacing) / (Self.tileMinimum + Self.spacing)))
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: columnCount)
    }

    private var room: StudioRoom? { studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus] : nil }

    /// Комнаты, к которым применится образец: в фокусе или все.
    private var targets: [StudioRoom] {
        if allRooms { return studio.rooms }
        return room.map { [$0] } ?? []
    }

    var body: some View {
        Group { if strip { row } else { panel } }
            .sheet(item: $adding) { start in AddOwnSheet(start: start) { lay($0) } }
    }

    /// Образцы в ряд: «Добавить своё» первым, дальше — что подходит этой поверхности.
    private var row: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(priceLine).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                .lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    Button { Haptics.tap(); adding = ownStart } label: {
                        VStack(spacing: 4) {
                            Image(systemName: ownStart == .paint ? "paintpalette" : "camera").font(.system(size: 22, weight: .medium)).foregroundStyle(Theme.ink)
                                .frame(width: Self.stripTile - 8, height: Self.stripTile - 8)
                                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(4)
                            Text(ownStart == .paint ? "Свой цвет" : "Снять свой").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary)
                                .lineLimit(2).multilineTextAlignment(.center).frame(minHeight: 34, alignment: .top)
                        }
                        .frame(width: Self.stripTile)
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityLabel(Text(ownTitle.tr))
                    swatches
                }
                .padding(.horizontal, 16)
            }
            .frame(height: Self.stripTile + 4 + stripText)
        }
    }

    private static let stripTile: CGFloat = 88
    /// Под картинкой в полосе: название до трёх строк и цена.
    @ScaledMetric(relativeTo: .footnote) private var stripText: CGFloat = 70

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsHeader {
                StudioPanelHeader(title: "Отделка" + (allRooms ? "" : (room.map { " · " + $0.plan.name.tr } ?? "")), close: close)
            }
            roomChips
            StudioSurfacePicker(selection: $studio.finishSurface)
            if !targets.isEmpty {
                Text(priceLine).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if let ownLine {
                    Text(ownLine).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ScrollView {
                AddOwnButton(title: ownTitle) { adding = ownStart }.padding(.vertical, 2)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) { swatches }
                    .padding(.vertical, 4)
                    .background {
                        GeometryReader { box in
                            Color.clear
                                .onAppear { gridWidth = box.size.width }
                                .onChange(of: box.size.width) { _, width in gridWidth = width }
                        }
                    }
            }
            // Линия — край прокрутки: образцы уходят под «Кисть», а не обрываются сами.
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.top, -12)
            Toggle(isOn: $studio.brush) {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Кисть").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                        // Пояснение — только когда кисть в руке: до этого место нужно образцам.
                        if studio.brush {
                            Text("Коснитесь пола или стены в 3D, комнаты — на плане").maketFont(13, .regular, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        }
                    }
                } icon: {
                    Image(systemName: "paintbrush.pointed.fill").foregroundStyle(Theme.accent)
                }
            }
        }
    }

    // MARK: «Добавить своё»

    /// На потолок и плинтус кладут только цвет.
    private var ownStart: AddOwnSheet.Start {
        switch studio.finishSurface {
        case .floor: return .floor
        case .walls: return .wall
        default: return .paint
        }
    }

    private var ownTitle: String {
        switch ownStart {
        case .floor: return "Добавить свой пол"
        case .wall: return "Свои обои, плитка, краска"
        default: return "Добавить свой цвет"
        }
    }

    /// Добавленное сразу лежит в комнате.
    private func lay(_ result: OwnResult) {
        switch result {
        case .material(let material, _):
            if material.uses.contains(.floor), studio.finishSurface == .floor { layFloor(material) } else { layWall(material) }
            studio.toast = String(format: "«%@» — в комнате".tr, material.name)
        case .paint(let paint):
            let swatch = Self.swatch(paint)
            switch studio.finishSurface {
            case .ceiling: apply { studio.setCeiling(swatch, room: $0) }
            case .skirting: apply { studio.setSkirting(paint.hex, room: $0) }
            default: apply { studio.setWallPaint(swatch, room: $0) }
            }
            studio.toast = String(format: "«%@» — в комнате".tr, paint.name)
        case .piece(let piece):
            studio.add(piece)
            studio.toast = String(format: "«%@» — в комнате".tr, piece.name.tr)
        case .photo, .file: break
        }
    }

    private static func swatch(_ paint: OwnPaints.Paint) -> FinishSwatch { FinishSwatch(id: "own-" + paint.hex, name: paint.name, hex: paint.hex) }
    private var ownSwatches: [FinishSwatch] { OwnPaints.read(ownPaints).map(Self.swatch) }

    private func layFloor(_ material: UserMaterial) { apply { studio.setFloor(FinishFloor(id: material.key, name: material.name), room: $0) } }

    private func layWall(_ material: UserMaterial) {
        guard let finish = WallFinishCatalog.finish(material.key) else { return }
        apply { studio.setWallPattern(finish, room: $0) }
    }

    /// Полы и рисунки стен: свои материалы — первыми.
    private var floors: [FinishFloor] { materials.items(for: .floor).map { FinishFloor(id: $0.key, name: $0.name) } + FinishCatalog.floors }
    private var patterns: [WallFinish] { materials.items(for: .wall).compactMap { WallFinishCatalog.finish($0.key) } + WallFinishCatalog.all }

    /// Сколько своего материала купить: «Нужно 20,2 м² с запасом 10 % · 24 300 ₽».
    private var ownLine: String? {
        let floor = studio.finishSurface == .floor
        guard floor || studio.finishSurface == .walls else { return nil }
        var amount = 0.0, cost = 0.0, priced = true, any = false
        for item in targets {
            let surfaces = RoomMaterials.surfaces(item.plan)
            guard let material = UserMaterialFiles.material(floor ? item.proposal?.floor.pattern : item.proposal?.walls.pattern) else { continue }
            any = true
            let need = (floor ? surfaces.floor : surfaces.wallsNet) * 1.1
            amount += need
            if let price = material.pricePerM2 { cost += need * price } else { priced = false }
        }
        guard any else { return nil }
        let text = String(format: "Своего материала нужно %@ с запасом 10 %%".tr, StudioNumber.area(amount))
        return priced && cost > 0 ? text + " · " + StudioMoney.full(cost) : text
    }

    private var roomChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(studio.rooms.enumerated()), id: \.element.id) { index, item in
                    StudioChip(title: item.plan.name, selected: !allRooms && studio.focus == index) { allRooms = false; studio.focus = index }
                }
                if studio.rooms.count > 1 {
                    StudioChip(title: "Все комнаты", icon: "square.grid.2x2", selected: allRooms) { allRooms = true }
                }
            }
        }
    }

    /// Цены отделки комнат, к которым применится образец, — как у сметы открытого объекта.
    private var prices: FinishPrices { FinishPrices(targets.map { ($0.plan, $0.proposal) }, options: StudioEstimate.defaultOptions ?? .init()) }

    /// «Пол 36,4 м² · ≈ 203 700 ₽ с работой» — по комнате в фокусе или по всем («Все комнаты · …»).
    private var priceLine: String {
        let surface = studio.finishSurface, now = prices.now(surface.rawValue)
        let quantity = surface == .skirting ? StudioNumber.decimal(now.quantity, digits: 1) + " " + "м".tr : StudioNumber.area(now.quantity)
        let line = studio.surfaceName(surface).tr + " " + quantity + " · ≈ " + StudioMoney.full(now.total) + " " + "с работой".tr
        return allRooms ? "Все комнаты".tr + " · " + line : line
    }

    /// Применить к комнате в фокусе или ко всем комнатам этажа одним шагом «Отменить».
    private func apply(_ change: @escaping (Int) -> Void) {
        Haptics.selection()
        if allRooms {
            studio.batch { for index in studio.rooms.indices { change(index) } }
        } else {
            change(studio.focus)
        }
    }

    @ViewBuilder private var swatches: some View {
        let p = room?.proposal
        switch studio.finishSurface {
        case .floor:
            let prices = prices
            ForEach(floors) { item in
                let on = p?.floor.pattern == item.id
                swatch(item.name, color: Color(hex: FinishNames.floors[item.id]?.hex ?? "#999999") ?? .gray, image: ProStudioView.floorImage(item),
                       on: on,
                       price: priceNote(on: on, prices) { $0.floor.pattern = item.id }) { apply { studio.setFloor(item, room: $0) } }
            }
        case .walls:
            // Краска и рисунок — два разных вида отделки, на стене только один: заголовки во всю ширину сетки.
            Section {
                ForEach(ownSwatches + FinishCatalog.walls) { item in
                    swatch(item.name, color: item.color, on: p?.walls.color == item.hex && (p?.walls.pattern ?? "").isEmpty, round: true) {
                        apply { studio.setWallPaint(item, room: $0) }
                    }
                }
            } header: {
                gridHeader("Краска", detail: "Ровный цвет стен")
            }
            Section {
                let prices = prices
                ForEach(patterns) { item in
                    let on = p?.walls.pattern == item.id
                    // Цвет образца — цвет самой отделки, не интерфейс: тема на него не влияет.
                    swatch(item.name, color: Color(hex: item.hex) ?? .gray, finish: item, on: on,
                           price: priceNote(on: on, prices) { $0.walls.pattern = item.id }) { apply { studio.setWallPattern(item, room: $0) } }
                }
            } header: {
                gridHeader("Обои, плитка, рейки, кирпич", detail: "Вместо краски: выбор рисунка снимает краску, и наоборот")
            }
        case .ceiling:
            ForEach(FinishCatalog.ceilings + ownSwatches) { item in
                swatch(item.name, color: item.color, on: p?.ceiling.color == item.hex, round: true) { apply { studio.setCeiling(item, room: $0) } }
            }
        case .skirting:
            ForEach(ProStudioView.skirtings + ownSwatches.map { ($0.hex, $0.name) }, id: \.0) { hex, name in
                // Цвет образца — цвет самого плинтуса, не интерфейс: тема на него не влияет.
                swatch(name, color: Color(hex: hex) ?? .white, on: (p?.skirting ?? "#F4F4F2") == hex, round: true) { apply { studio.setSkirting(hex, room: $0) } }
            }
        }
    }

    /// Заголовок группы образцов во всю ширину сетки. Строки — русские ключи.
    @ViewBuilder private func gridHeader(_ title: String, detail: String) -> some View {
        if strip {
            // В полосе заголовки не нужны: краска — кругом, рисунок — квадратом.
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(detail.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    /// Третья строка образца: на сколько изменится смета (материал с запасом и работа) — «+12 400 ₽», «−3 100 ₽»;
    /// у положенного — «сейчас», без разницы — «та же цена».
    private func priceNote(on: Bool, _ prices: FinishPrices, _ lay: (inout DesignProposal) -> Void) -> String? {
        guard !targets.isEmpty else { return nil }
        if on, !allRooms { return "сейчас".tr }
        let delta = prices.change(lay)
        return abs(delta) < 1 ? "та же цена".tr : StudioMoney.delta(delta)
    }

    private func swatch(_ name: String, color: Color, image: UIImage? = nil, finish: WallFinish? = nil, on: Bool, round: Bool = false,
                        price: String? = nil, _ action: @escaping () -> Void) -> some View {
        let title = name.tr
        return Button(action: action) {
            VStack(spacing: 4) {
                StudioSwatchPicture(color: color, image: image, finish: finish, on: on, round: round)
                Text(title).maketFont(13, on ? .bold : .semibold, relativeTo: .footnote)
                    .foregroundStyle(on ? Theme.ink : Theme.inkSecondary)
                    .lineLimit(3).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .top)
                if let price {
                    Text(price).maketFont(13, .semibold, relativeTo: .footnote).monospacedDigit()
                        .foregroundStyle(on && !allRooms ? Theme.accent : Theme.muted)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: strip ? Self.stripTile : nil)
            .reelSpot("отделка " + name)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(price.map { title + ", " + $0 } ?? title))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

}

/// Коснулись пола, стены или потолка в 3D: материалы этой поверхности полосой внизу, меняется сразу. Комната видна целиком.
struct StudioSurfaceStrip: View {
    @ObservedObject var studio: ProStudioController
    let pick: ProStudioController.SurfacePick
    /// Вся «Отделка»: все комнаты разом, плинтус, кисть.
    let all: () -> Void
    /// Меню комнаты: название, размеры, удалить.
    let room: () -> Void
    let done: () -> Void

    private var title: String {
        let name = studio.rooms.indices.contains(pick.room) ? " · " + studio.rooms[pick.room].plan.name.tr : ""
        return studio.surfaceName(pick.surface).tr + name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: title).maketFont(21, .semibold, relativeTo: .title3).tracking(-0.4).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Menu {
                    Button(action: all) { Label("Вся отделка", systemImage: "paintbrush") }
                    Button(action: room) { Label("Комната: название и размеры", systemImage: "square.dashed") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                        .frame(width: 46, height: 46).background(Theme.panelRaised, in: Circle())
                }
                .accessibilityLabel(Text("Ещё"))
                StudioDoneButton(action: done)
            }
            .padding(.horizontal, 20)
            StudioFinishPanel(studio: studio, close: nil, showsHeader: false, strip: true)
        }
        .padding(.top, 14).padding(.bottom, 10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 18, y: -2)
        .padding(.horizontal, 8).padding(.bottom, 4)
    }
}

/// Картинка образца отделки: квадрат во всю ширину колонки (у краски — круг), рамка выбранного.
/// Рисунок стены в кружке или плитке: пока образец рисуется — цвет отделки.
struct WallFinishPicture: View {
    let finish: WallFinish
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(hex: finish.hex) ?? .gray
            if let image = image ?? WallFinishCatalog.readySample(finish) { Image(uiImage: image).resizable().scaledToFill() }
        }
        .task(id: finish.id) { image = await WallFinishCatalog.sample(finish) }
    }
}

private struct StudioSwatchPicture: View {
    let color: Color
    let image: UIImage?
    var finish: WallFinish? = nil
    let on: Bool
    let round: Bool

    var body: some View {
        if round {
            picture(Circle())
        } else {
            picture(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func picture<S: InsettableShape>(_ shape: S) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let finish { WallFinishPicture(finish: finish) } else if let image { Image(uiImage: image).resizable().scaledToFill() } else { color }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
            .padding(4)
            .overlay(shape.strokeBorder(on ? Theme.pick : Color.clear, lineWidth: 3))
            .overlay(alignment: .topTrailing) { if on { MaketCheckMark(on: true).padding(2) } }
    }
}

/// «Пол | Стены | Потолок | Плинтус» вкладки «Отделка»: белый выбранный на серой дорожке, как системный, но плотнее —
/// длинные слова других языков («Baseboard», «Zócalo») влезают на 390 pt, а не обрезаются.
private struct StudioSurfacePicker: View {
    @Binding var selection: AssistantSurface
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Item: Identifiable {
        let surface: AssistantSurface
        let title: String
        var id: String { title }
    }

    private static let items = [
        Item(surface: .floor, title: "Пол"), Item(surface: .walls, title: "Стены"),
        Item(surface: .ceiling, title: "Потолок"), Item(surface: .skirting, title: "Плинтус"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.items) { item in segment(item) }
        }
        .padding(3)
        .background(MaketPlate().fill(Theme.segmentTrack))
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func segment(_ item: Item) -> some View {
        let on = item.surface == selection
        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82)) { selection = item.surface }
        } label: {
            Text(LocalizedStringKey(item.title))
                .maketFont(15, .semibold, relativeTo: .subheadline)
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? Theme.onChosen : Theme.inkSecondary)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background {
                    if on {
                        MaketPlate().fill(Theme.chosen)
                            .matchedGeometryEffect(id: "surface", in: namespace)
                    }
                }
                .contentShape(MaketPlate())
                .tapArea(4, .vertical)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension LayoutIssue {
    /// Замечание на языке приложения.
    var text: String { Self.text(phrase, values) }

    /// То же для сохранённого с дизайном готовой фразой.
    static func text(saved note: String) -> String { split(note).map { text($0.phrase, $0.values) } ?? note.tr }

    private static func text(_ phrase: String, _ values: [String]) -> String {
        String(format: phrase.tr, arguments: values.map { value in
            Double(value.replacingOccurrences(of: ",", with: ".")).map { StudioNumber.decimal($0, digits: value.count > 3 ? 2 : 1) } ?? word(value)
        })
    }

    /// Имя предмета или комнаты; комната во фразе — с маленькой буквы, а в каталоге — с большой.
    private static func word(_ value: String) -> String {
        let title = value.prefix(1).uppercased() + value.dropFirst()
        return value.tr == value && title.tr != title ? title.tr.lowercased() : value.tr
    }
}

// MARK: - Смета: кольцо, разбивка, PDF

struct StudioEstimatePanel: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var studio: ProStudioController
    let sendPDF: () -> Void
    /// «Цена этого дизайна» для комнаты в фокусе: цены магазинов города (nil — у комнаты нет дизайна).
    let market: (() -> Void)?
    let close: (() -> Void)?
    /// «Мебель к покупке»: вся мебель дизайна с подобранными товарами (nil — ссылки нет).
    var furniture: (() -> Void)? = nil

    enum Split: Hashable { case rooms, stages, works, purchase }
    @State private var split: Split = .rooms
    /// Раскрытые строки «Комнаты» / «Этапы» / «Работы»: под строкой — позиции сметы.
    @State private var expanded: Set<String> = []
    /// Коммерческое предложение из сметы дизайна: реквизиты, сроки, оплата и PDF.
    @State private var proposalOpen = false
    /// Комнаты на экране сметой объекта — та же сумма, что на «Смете» и на странице комнаты; nil — смета студии (не объект).
    @State private var live: RepairQuote?
    /// «Добавить» у подсказок про окна и двери: список проёмов.
    @State private var openingsOpen = false
    /// Смета всего объекта, когда в студии открыта только его часть (один этаж, одна комната): план трат — общий, и перенос
    /// одной комнаты стёр бы в нём остальные. nil — в студии и так весь объект.
    @State private var whole: RepairQuote?
    /// Смета всего дома, когда на экране один из его этажей: она — в PDF, предложении и сроках. nil — этаж один.
    @State private var house: RepairQuote?
    /// В плане уже есть суммы — заменить или прибавить.
    @State private var budgetAsk: BudgetQuestion?
    /// «Срок ремонта по смете»: этапы по смете, сроки и .ics для календаря.
    @State private var scheduleOpen = false
    /// «Сравнить три варианта ↓» в «Как считаем»: раскрыть сравнение уровней внизу панели.
    @State private var compareRequest = 0
    /// Раскрыты «Уровень ремонта и что считаем» и «Проверить: 5 мест».
    @State private var settingsOpen = false
    @State private var checksOpen = false
    /// Раскрыто «Уложиться в сумму».
    @State private var budgetOpen = false
    /// «Цены фасада и кровли» — страница снятого дома (номер обмера); nil — своего дома нет.
    var housePrices: (() -> Void)? = nil

    /// Смета, которую показывает панель.
    private var estimate: StudioEstimate { live?.furnished ?? studio.estimate }

    /// Комнаты студии с дизайном — как их считает смета.
    private var roomInputs: [(plan: FloorPlan, proposal: DesignProposal?)] {
        studio.rooms.map { (plan: $0.plan, proposal: $0.proposal?.placed(in: $0.plan)) }
    }

    /// Комнаты студии — планы открытого объекта (не демо): настройки цен, проверка и бюджет — объекта.
    private var isObject: Bool {
        guard let first = studio.rooms.first?.id else { return false }
        return store.floorPlans.contains { $0.id == first }
    }

    /// Настройки цен объекта поменялись — смета пересчитывается здесь же (студия пересчитает при следующей правке).
    private func recompute() {
        live = isObject ? RepairQuote.studio(roomInputs, options: store.studioEstimateOptions(), floor: studio.levels.count > 1) : nil
        countWhole()
    }

    private func countWhole() {
        let here = Set(studio.rooms.map(\.id))
        let part = isObject && store.floorPlans.contains { !here.contains($0.id) }
        whole = part ? store.objectQuote(store.studioRooms(roomInputs)) : nil
        house = studio.levels.count > 1 ? studio.wholeQuote : nil
    }

    /// «Этаж 1»; nil — этаж один.
    private var floorName: String? {
        guard studio.levels.count > 1, let at = studio.levels.firstIndex(of: studio.level) else { return nil }
        return String(format: "Этаж %lld".tr, at + 1)
    }

    /// «Этаж 1 · Весь дом ≈ 4 200 000 ₽» над итогом этажа.
    private var floorLine: String? {
        guard let floorName, let house else { return nil }
        return floorName + " · " + studio.setting.kind.wholeTitle.tr + " ≈ " + StudioMoney.full(house.estimate.repair)
    }

    /// Что уходит в план трат: всегда весь объект вместе с мебелью.
    private var forBudget: StudioEstimate { whole?.furnished ?? estimate }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let close { StudioPanelHeader(title: "Смета дизайна", close: close) }
                    StudioEstimateTotalCard(estimate: estimate, area: pricedArea, floor: floorLine)
                    missingRow
                    PillSegmented(selection: $split, segments: [PillSegment("Комнаты", value: Split.rooms), PillSegment("Этапы", value: Split.stages),
                                                                 PillSegment("Работы", value: Split.works), PillSegment("Закупка", value: Split.purchase)], style: .neutral)
                    list
                    pdfButton
                    budgetRow
                    settingsRow(proxy)
                    checksRow
                    StudioOutsideEstimate(studio: studio, prices: housePrices)
                    if isObject && estimate.total > 0 {
                        TierCompareCard(rooms: roomInputs, expandRequest: compareRequest).id(Self.compareAnchor)
                    }
                    documentsBlock
                    let crew = StudioCrew.scopes(estimate, title: [studio.title, floorName].compactMap { $0 }.joined(separator: " · "), place: crewPlace)
                    WhoToCallCard(scopes: crew, city: "", note: StudioCrew.note(crew))
                }
                .padding(.bottom, 24)
                .onReceive(StudioReel.bus) { word in
                    if word == "budget" { budgetOpen = true }
                    if word == "budget-show" { proxy.scrollTo("reel-budget", anchor: .top) }
                }
            }
        }
        .sheet(isPresented: $proposalOpen) { proposalSheet }
        .sheet(isPresented: $scheduleOpen) {
            NavigationStack { WorkScheduleView(estimate: house?.estimate ?? live?.estimate ?? estimate, title: studio.title, savesSettings: isObject, showsClose: true) }
        }
        .sheet(isPresented: $openingsOpen) {
            OpeningsListView(plans: studio.rooms.map(\.plan), onSave: { plan in
                guard let index = studio.rooms.firstIndex(where: { $0.id == plan.id }) else { return }
                studio.replacePlan(room: index, with: plan)
            }, onTwin: { plan in
                guard let index = studio.rooms.firstIndex(where: { $0.id == plan.id }) else { return }
                studio.replaceTwinPlan(room: index, with: plan)
            })
        }
        .confirmationDialog(Text(verbatim: budgetAsk?.title ?? ""), isPresented: Binding(get: { budgetAsk != nil }, set: { if !$0 { budgetAsk = nil } }),
                            titleVisibility: .visible) {
            if let ask = budgetAsk {
                Button(ask.button(.replace)) { putToBudget(.replace) }
                Button(ask.button(.add)) { putToBudget(.add) }
            }
            Button("Оставить как есть", role: .cancel) {}
        }
        .onAppear { recompute() }
        .onChange(of: studio.estimate) { _, _ in recompute() }
        .onChange(of: store.objectPriceSettings) { _, _ in recompute() }
        .onChange(of: store.objectLaborFactor) { _, _ in recompute() }
        .onChange(of: store.workPriceOverrides) { _, _ in recompute() }
    }

    /// Якорь карточки «Сравнить варианты» для прокрутки из «Как считаем».
    private static let compareAnchor = "studio.estimate.compare"

    /// «Сравнить три варианта ↓»: раскрыть сравнение и прокрутить к нему; nil — сравнения на панели нет.
    private func compareAction(_ proxy: ScrollViewProxy) -> (() -> Void)? {
        guard isObject && estimate.total > 0 else { return nil }
        return {
            compareRequest += 1
            withAnimation(.snappy) { proxy.scrollTo(Self.compareAnchor, anchor: .top) }
        }
    }

    // MARK: Уровень, состав и проверка — строками под сметой

    private var tierTitle: String { store.objectPriceSettings.tier?.title ?? "Как в дизайне" }

    /// «Уложиться в сумму»: ведёте ползунок — пол, стены и уровень подбираются под деньги.
    @ViewBuilder private var budgetRow: some View {
        if !estimate.lines.isEmpty, studio.rooms.contains(where: { $0.proposal != nil }) {
            MaketActionGroup {
                MaketActionRow(symbol: "target", title: "Уложиться в сумму", detail: "подберём отделку под ваши деньги",
                               value: budgetOpen ? "Скрыть" : nil, chevron: !budgetOpen) {
                    withAnimation(.snappy) { budgetOpen.toggle() }
                }
            }
            // Подбор считается по комнатам открытого этажа: на другом — заново.
            if budgetOpen { Color.clear.frame(height: 1).id("reel-budget") }
            if budgetOpen { StudioBudgetCard(studio: studio, isObject: isObject).id(studio.level) }
        }
    }

    /// «Уровень ремонта: Стандарт · Изменить»: что считаем и по каким ценам. Раскрывается на месте.
    @ViewBuilder private func settingsRow(_ proxy: ScrollViewProxy) -> some View {
        MaketActionGroup {
            MaketActionRow(symbol: "slider.horizontal.3", title: "Что считаем и по каким ценам",
                           detail: isObject ? "Уровень ремонта".tr + ": " + tierTitle.tr : "Цены вашего региона, ориентир 2026",
                           value: settingsOpen ? "Скрыть" : "Изменить", chevron: false) {
                withAnimation(.snappy) { settingsOpen.toggle() }
            }
        }
        if settingsOpen {
            if isObject { EstimatePriceSettingsCard(compare: compareAction(proxy)) } else { PriceRegionChip() }
        }
    }

    @State private var hintsKept = Kept<HintsKey, [EstimateHint]>()
    /// Что проверить: забытые работы и окна с дверями без типа.
    private var checkCount: Int {
        let hints = isObject ? store.keptHints(roomInputs, estimate: estimate, in: hintsKept).count : 0
        return hints + (OpeningTally(studio.rooms.map(\.plan)).untyped > 0 ? 1 : 0)
    }

    /// В пустой смете проверять нечего — строки нет.
    @ViewBuilder private var checksRow: some View {
        if checkCount > 0 || !estimate.lines.isEmpty { checksGroup }
    }

    @ViewBuilder private var checksGroup: some View {
        let count = checkCount
        let word = StudioWords.form(count, "Проверить: %lld место", "Проверить: %lld места", "Проверить: %lld мест")
        MaketActionGroup {
            MaketActionRow(symbol: count > 0 ? "exclamationmark.triangle" : "checkmark.circle",
                           title: count > 0 ? String(format: word.tr, count) : "Окна, двери и проверка",
                           detail: count > 0 ? "забытые работы, окна и двери без типа" : "всё важное посчитано",
                           value: checksOpen ? "Скрыть" : "Показать", chevron: false) {
                withAnimation(.snappy) { checksOpen.toggle() }
            }
        }
        if checksOpen {
            StudioOpeningsEstimateCard(studio: studio)
            if isObject { EstimateHintsCard(rooms: roomInputs, estimate: estimate, openings: { openingsOpen = true }) }
        }
    }

    private var pdfButton: some View {
        PrimaryButton(title: "Смета PDF", icon: "arrow.down.doc") { sendPDF() }
            .maketDisabled(estimate.lines.isEmpty ? "Смета пока пустая: добавьте мебель или отделку в комнаты." : nil)
    }

    /// Что ещё можно сделать со сметой: у каждой строки — «что это».
    private var documentsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Дальше")
            if canApplyToBudget {
                documentLink(store.budgetButton(store.budgetTransfer(forBudget)).text,
                             detail: whole == nil ? "Суммы по этапам станут планом трат" : "Все комнаты объекта: суммы по этапам станут планом трат", icon: "chart.bar.doc.horizontal") { applyToBudget() }
            }
            if !estimate.lines.isEmpty { documentLinks }
            if let furniture {
                documentLink("Мебель к покупке", detail: "Список мебели дизайна с подобранными товарами", icon: "sofa") { furniture() }
            }
            if let market { marketLink(market) }
        }
        .padding(16)
        .softCard()
    }

    /// Ссылка под кнопкой PDF: название и строка «что это». Строки — русские ключи.
    private func documentLink(_ title: String, detail: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).maketFont(17, .semibold).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail.tr).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                    .padding(.top, 3).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
    }

    /// «Цена этого дизайна» — платная: что даёт и цена видны до касания. Название — как у экрана, который откроется.
    private func marketLink(_ action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            documentLink("Цена этого дизайна", detail: "Настоящие цены города по комнате, со ссылками на магазины", icon: "cart", action)
            PaidNote(kind: "priceEstimate25").padding(.leading, 32)
        }
    }

    /// Под «Выгрузить смету PDF»: КП (реквизиты, налоги, оплата, сроки) и срок ремонта по этапам.
    private var documentLinks: some View {
        VStack(alignment: .leading, spacing: 10) {
            documentLink("Предложение заказчику", detail: "PDF с ценой, сроками и вашими данными — если вы мастер",
                         icon: "doc.text") { proposalOpen = true }
            if estimate.works > 0 {
                documentLink("Срок ремонта по смете", detail: "Этапы и даты, можно добавить в календарь", icon: "calendar") { scheduleOpen = true }
            }
        }
    }

    /// «Предложение заказчику»: у объекта — та же смета, что и с экрана «Смета», у одной комнаты из нескольких — её сумма и свой черновик.
    @ViewBuilder private var proposalSheet: some View {
        let one = studio.wholeRooms.count == 1 ? studio.wholeRooms.first : nil
        if isObject, let id = store.activeProjectID, whole == nil || one == nil {
            let rooms = store.studioRooms(roomInputs), made = store.roomsProposal(store.objectQuote(rooms), rooms: rooms)
            ProposalExportSheet(result: made.result, furnished: made.furnished, key: ProposalDraftStore.object(id))
        } else {
            let quote = (isObject ? live : nil) ?? studio.wholeQuote, rooms = studio.wholeRooms.map { RepairQuote.room($0.plan, design: $0.proposal) }
            let made = store.roomsProposal(quote, rooms: rooms, title: isObject ? nil : studio.title)
            ProposalExportSheet(result: made.result, furnished: made.furnished, key: one.map { ProposalDraftStore.room($0.plan.id) } ?? studio.title)
        }
    }

    /// Чистая площадь комнат, что есть в смете, — для «≈ … за м²».
    private var pricedArea: Double {
        let ids = Set(estimate.lines.map(\.roomID))
        return studio.rooms.filter { ids.contains($0.id) }.reduce(0) { $0 + $1.plan.netFloorArea }
    }

    /// Город для задания мастеру: без точного адреса; город не выбран — без города (не запасной Brand.city).
    private var crewPlace: String? { store.projectCityOrNil }

    /// Бюджет — только у настоящего объекта: комнаты студии — это планы открытого объекта (не демо).
    private var canApplyToBudget: Bool { estimate.total > 0 && isObject }

    /// Суммы по этапам ремонта — плановые суммы статей бюджета (у дома и помещения — их статьи).
    /// Повтор той же сметы заменяет прежнюю; вписанное руками и другую смету — только после вопроса. «План обновлён · Отменить»
    /// показывает общий центр.
    private func applyToBudget() {
        if let ask = store.budgetQuestion(store.budgetTransfer(forBudget)) { budgetAsk = ask } else { putToBudget(nil) }
    }

    private func putToBudget(_ answer: BudgetAnswer?) {
        if store.putToBudget(store.budgetTransfer(forBudget), answer: answer) > 0 { Haptics.success() }
    }

    /// «Не вошло: электрика, вывоз мусора · Добавить» — чтобы сумму не приняли за полную.
    @ViewBuilder private var missingRow: some View {
        let missing = live?.missingBesideGoods ?? []
        if isObject, !estimate.lines.isEmpty, let text = RepairQuote.missingText(missing) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(text).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if missing.contains(where: { $0.setting != nil }) {
                    Button("Добавить") {
                        Haptics.tap()
                        var settings = store.objectPriceSettings
                        RepairQuote.include(missing, in: &settings)
                        store.objectPriceSettings = settings
                    }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private struct Row: Identifiable {
        let id: String
        let icon: String
        let palette: IconPalette
        let title: String
        let detail: String
        let total: Double
        var materials: Double = 0
        var works: Double = 0
        var furniture: Double = 0
        var lines: [StudioEstimate.Line] = []
    }

    private var rows: [Row] {
        let e = estimate
        switch split {
        case .rooms:
            // Мебель — своей строкой: сумма комнаты та же, что на её странице.
            let goods = e.lines.filter { $0.furniture > 0 }
            let rooms = StudioEstimate(lines: e.lines.filter { $0.furniture <= 0 }).byRoom().map { room in
                let roomLines = e.lines.filter { $0.roomID == room.roomID && $0.furniture <= 0 }
                let works = roomLines.reduce(0) { $0 + $1.labor }
                let materials = roomLines.reduce(0) { $0 + $1.material }
                // Строки на весь объект: щит, коллектор, подъём материалов, вывоз мусора, уборка.
                if room.roomID == StudioEstimate.objectRoomID {
                    return Row(id: room.roomID.uuidString, icon: "building.2.fill", palette: .slate, title: StudioEstimate.objectRoomName.tr,
                               detail: String(format: "%lld поз.".tr, roomLines.count), total: room.total,
                               materials: materials, works: works, lines: roomLines)
                }
                let studioRoom = studio.rooms.first { $0.id == room.roomID }
                let kind = studioRoom.map { RoomKind.detect(plan: $0.plan, proposal: $0.proposal) } ?? .other
                let area = studioRoom.map { StudioArea.text($0.plan) } ?? StudioNumber.area(0)
                let net = studioRoom?.plan.netFloorArea ?? 0
                // ₽ работ за м² пола — так сравнивают бригады; иначе — что в смете комнаты.
                let tail = works > 0 && net >= 1
                    ? MaketMeasureText.price(works / net, width == .regular ? "работы %@/м²" : "работы ≈ %@ за м²").replacingOccurrences(of: "/", with: "/\u{2060}")
                    : String(format: "%lld поз.".tr, roomLines.count)
                return Row(id: room.roomID.uuidString, icon: StudioPalette.icon(kind), palette: StudioPalette.room(kind), title: room.name.tr,
                           detail: area + " · " + tail, total: room.total, materials: materials, works: works, lines: roomLines)
            }
            guard !goods.isEmpty else { return rooms }
            return rooms + [Row(id: "goods", icon: "sofa.fill", palette: .orange, title: "Мебель".tr, detail: StudioItemsText.count(goods.count), total: e.furniture,
                                furniture: e.furniture, lines: goods)]
        case .stages:
            return EstimateBreakdown.make(e, plans: studio.rooms.map(\.plan)).stages.map { stage in
                let style = StudioPalette.group(stage.stage.group)
                return Row(id: "stage-" + stage.id, icon: style.0, palette: style.1, title: stage.stage.title.tr,
                           detail: String(format: "%lld поз.".tr, stage.lines.count), total: stage.total,
                           materials: stage.materials, works: stage.works, furniture: stage.furniture, lines: stage.lines)
            }
        case .works:
            return e.byGroup().map { group in
                let style = StudioPalette.group(group.group)
                let groupLines = e.lines.filter { $0.group == group.group }
                return Row(id: group.group, icon: style.0, palette: style.1, title: group.group.tr, detail: String(format: "%lld поз.".tr, groupLines.count),
                           total: group.total, materials: groupLines.reduce(0) { $0 + $1.material }, works: groupLines.reduce(0) { $0 + $1.labor },
                           furniture: groupLines.reduce(0) { $0 + $1.furniture }, lines: groupLines)
            }
        case .purchase:
            return e.lines.filter { $0.material > 0 || $0.furniture > 0 }.map { line in
                let qty = line.unit == "шт." ? StudioNumber.decimal(max(1, line.quantity), digits: 0) + " " + "шт.".tr
                    : StudioNumber.decimal(line.quantity * line.spare, digits: 1) + " " + line.unit.trUnit(line.quantity)
                // Мебель с выбранным товаром — по цене товара.
                let chosen: String = (line.group == "Мебель" && line.source == .user) ? " · " + "цена товара".tr : ""
                return Row(id: line.id, icon: line.group == "Мебель" ? "shippingbox.fill" : "cart.fill", palette: line.group == "Мебель" ? .orange : .green,
                           title: line.title.trFinish, detail: line.room.tr + " · " + qty + chosen, total: line.material + line.furniture)
            }
        }
    }

    private var list: some View {
        let items = rows
        let top = max(1, items.map(\.total).max() ?? 1)
        return VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, row in
                rowView(row, top: top)
                if index < items.count - 1 { Divider().padding(.leading, 66) }
            }
            if items.isEmpty {
                Text("Добавьте мебель или отделку — здесь появится смета").maketFont(14, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).padding(24)
            }
        }
        .softCard(radius: 24)
    }

    @ViewBuilder private func rowView(_ row: Row, top: Double) -> some View {
        let open = expanded.contains(row.id)
        let expandable = !row.lines.isEmpty
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                GradientIconTile(row.icon, palette: row.palette, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).maketFont(16, .semibold).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(row.detail).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        .lineLimit(split == .rooms && width == .regular && !typeSize.isBig ? 1 : 2).minimumScaleFactor(0.85)
                    StudioSplitBar(materials: row.materials, works: row.works, furniture: row.furniture, total: row.total, top: top)
                }
                Text(StudioMoney.full(row.total)).maketFont(16, .semibold).foregroundStyle(Theme.ink).monospacedDigit().lineLimit(1).layoutPriority(1)
                if expandable {
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard expandable else { return }
                Haptics.selection()
                withAnimation(.snappy) { if open { expanded.remove(row.id) } else { expanded.insert(row.id) } }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(expandable ? .isButton : [])
            .accessibilityHint(expandable ? Text((open ? "Свернуть позиции" : "Показать позиции").tr) : Text(""))
            if open { StudioEstimateLinesList(lines: row.lines, showRoom: split == .works || split == .stages || row.id == "goods").padding(.leading, 52) }
        }
        .padding(.vertical, 10).padding(.horizontal, 14)
    }
}

/// Итог сметы: кольцо (материалы и работы) — та же сумма, что на «Смете», «≈ … за м²» и мебель отдельной строкой.
struct StudioEstimateTotalCard: View {
    let estimate: StudioEstimate
    /// Чистая площадь комнат в смете, м² (0 — не показываем цену за м²).
    let area: Double
    /// Чей это итог, когда в доме несколько этажей (уже переведено).
    var floor: String? = nil

    var body: some View {
        let e = estimate
        let parts: [(String, Double, Color)] = [("Материалы", e.materials, StudioSplitBar.materialsColor),
                                               ("Работы", e.works, StudioSplitBar.worksColor)]
        let total = max(1, e.repair)
        return VStack(alignment: .leading, spacing: 12) {
            if let floor {
                Text(verbatim: floor).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Theme.panelRaised, lineWidth: 17)
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        let start = parts.prefix(index).reduce(0) { $0 + $1.1 } / total
                        Circle().trim(from: CGFloat(start), to: CGFloat(start + part.1 / total))
                            .stroke(part.2, style: StrokeStyle(lineWidth: 17, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 0) {
                        Text(StudioMoney.shortNumber(e.repair)).maketFont(20, .semibold, relativeTo: .title3).foregroundStyle(Theme.ink)
                            .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).contentTransition(.numericText(value: e.repair))
                        // Под числом — валюта из настроек денег: «рублей» у рубля, иначе знак («$», «€»).
                        Text(StudioMoney.currencyCaption).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 22)
                }
                .frame(width: 136, height: 136)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Итого"))
                .accessibilityValue(Text(StudioMoney.full(e.repair)))
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Circle().fill(part.2).frame(width: 8, height: 8)
                                Text(part.0.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                            }
                            Text(StudioMoney.full(part.1)).maketFont(16, .semibold).foregroundStyle(Theme.ink).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Spacer(minLength: 0)
            }
            if area >= 1, e.materials + e.works > 0 {
                // Ремонт без мебели на квадратный метр — так считают и сравнивают бригады.
                Text(MaketMeasureText.price(e.repair / area, "≈ %@ за м²") + " · " + "без мебели".tr)
                    .maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary).monospacedDigit()
            }
            if e.furniture >= 1 {
                HStack(alignment: .firstTextBaseline) {
                    Text("Мебель отдельно").maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.inkSecondary)
                    Spacer(minLength: 8)
                    Text(StudioMoney.full(e.furniture)).maketFont(16, .semibold).foregroundStyle(Theme.ink).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .softCard(radius: 28)
    }
}

/// Полоса строки сметы: длина — доля от самой дорогой строки, цвета — материалы, работы, мебель.
struct StudioSplitBar: View {
    // Три разных по светлоте тона вида «Площадка»: различимы и без цвета (дальтонизм, ч/б печать).
    static let materialsColor = Theme.fill
    static let worksColor = Theme.ink
    static let furnitureColor = Theme.faint

    let materials: Double
    let works: Double
    let furniture: Double
    let total: Double
    let top: Double

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.width * CGFloat(max(0, min(1, total / max(1, top))))
            let sum = max(1, materials + works + furniture)
            ZStack(alignment: .leading) {
                MaketPlate().fill(Theme.panelRaised)
                if materials + works + furniture > 0 {
                    HStack(spacing: 0) {
                        Rectangle().fill(Self.materialsColor).frame(width: full * CGFloat(materials / sum))
                        Rectangle().fill(Self.worksColor).frame(width: full * CGFloat(works / sum))
                        Rectangle().fill(Self.furnitureColor).frame(width: full * CGFloat(furniture / sum))
                    }
                    .clipShape(MaketPlate())
                } else {
                    MaketPlate().fill(Theme.fill).frame(width: full)
                }
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Позиции под раскрытой строкой: название, объём и сумма.
struct StudioEstimateLinesList: View {
    @EnvironmentObject private var store: AppStore
    let lines: [StudioEstimate.Line]
    /// «По работам»: под позицией — комната.
    let showRoom: Bool
    /// «Своя цена» работы из строки (касание строки или ссылка «своя цена ›»): та же правка, что в «Моём прайсе».
    @State private var editing: WorkRate?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(lines) { line in
                lineRow(line)
            }
        }
        .sheet(item: $editing) { rate in WorkRateEditor(rate: rate, factor: store.objectLaborFactor, tier: store.objectPriceSettings.tier ?? .standard) }
    }

    /// Расценка работы в строке — её можно заменить своей ценой; nil — у строки нет расценки.
    private func rate(_ line: StudioEstimate.Line) -> WorkRate? {
        guard let code = line.code else { return nil }
        return WorksPriceBook.rate(code)
    }

    /// Строка позиции. У работы с расценкой касание открывает «Своя цена», под суммой — видимая ссылка.
    @ViewBuilder private func lineRow(_ line: StudioEstimate.Line) -> some View {
        let editable: WorkRate? = rate(line)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: line.title.trFinish).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2)
                Text(detail(line)).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(line.source == .user ? Theme.accent : Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(StudioMoney.full(line.total)).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary).monospacedDigit()
                if editable != nil {
                    Text("своя цена ›").maketFont(13, .semibold, relativeTo: .footnote).maketWordLink().lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard let editable else { return }
            Haptics.tap()
            editing = editable
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(editable != nil ? .isButton : [])
        .accessibilityHint(editable != nil ? Text("Поставить свою цену работы") : Text(""))
        .contextMenu {
            if let editable {
                Button { editing = editable } label: { Label("Своя цена", systemImage: "pencil") }
            }
        }
        .accessibilityActions {
            if let editable {
                Button("Своя цена") { editing = editable }
            }
        }
    }

    private func detail(_ line: StudioEstimate.Line) -> String {
        let digits = line.unit == "шт." ? 0 : 1
        var parts = [StudioNumber.decimal(line.quantity, digits: digits) + " " + line.unit.trUnit(line.quantity)]
        if showRoom { parts.append(line.room.tr) }
        if line.labor > 0 && line.material + line.furniture > 0 {
            parts.append(String(format: "работа %@".tr, StudioMoney.full(line.labor)))
        }
        // Откуда цена работы: ваша, рынок города или ориентир; мебель с выбранным товаром — «цена товара».
        if let source = line.source, line.labor > 0 { parts.append(source.title.tr) }
        if line.group == "Мебель", line.source == .user, line.furniture > 0 { parts.append("цена товара".tr) }
        return parts.joined(separator: " · ")
    }
}

/// «Кого позвать» в смете студии: работы по специальностям, объёмы без цен (цена работы — только пользователю).
enum StudioCrew {
    static func scopes(_ estimate: StudioEstimate, title: String, place: String?) -> [WorkScope] {
        let works = estimate.lines.filter { $0.labor > 0 && $0.group != "Мебель" }
        guard !works.isEmpty else { return [] }
        let lines = works.map { line in
            ScopeLine(name: line.group.tr + ": " + line.title.trFinish + " (" + line.room.tr + ")", quantity: (line.quantity * 10).rounded() / 10, unit: line.unit)
        }
        // Специальности, где цена работы хоть в одной строке не рынок города (ориентир студии или ваша): в «Вызвать мастера» —
        // «Ориентир 2026», а не «По рынку». Специальность — тем же разбором, что и группы `CrewScopes`.
        var guideTrades = Set<Trade>()
        for (line, work) in zip(lines, works) where work.source != .market {
            guideTrades.insert(Trade.classify(line.name))
        }
        return CrewScopes.from(lines: lines, labor: works.map(\.labor), title: title, city: place ?? "").map { scope -> WorkScope in
            var marked = scope
            if let trade = scope.trade, guideTrades.contains(trade) { marked.marketLaborIsGuide = true }
            return marked
        }
    }

    /// Подпись «Кого позвать» (ключ каталога): цена работы — ориентир сметы, рынок города или по специальностям то и другое.
    static func note(_ scopes: [WorkScope]) -> String {
        let priced = scopes.filter { ($0.marketLabor ?? 0) > 0 }
        let guides = priced.filter { $0.marketLaborIsGuide == true }.count
        if guides == priced.count {
            return "Работы по специальностям. Цена работы — ориентир сметы, видна только вам: в сообщение мастеру она не попадёт."
        }
        if guides == 0 {
            return "Работы по специальностям. Цена работы — по рынку, видна только вам: в сообщение мастеру она не попадёт."
        }
        return "Работы по специальностям. Цена работы — рынок города или ориентир 2026, видна только вам: в сообщение мастеру она не попадёт."
    }
}

/// Площадь комнаты, как её считает смета: чистый пол (без колонн); контур — в скобках, если он заметно больше.
enum StudioArea {
    static func text(_ plan: FloorPlan) -> String {
        let net = plan.netFloorArea
        let text = StudioNumber.area(net)
        guard plan.area - net >= 0.05 else { return text }
        return text + " " + String(format: "(по контуру %@)".tr, StudioNumber.area(plan.area))
    }
}

// MARK: - Как считаем: уровень, что включать, проверка сметы, сравнение вариантов

/// «Как считаем» смету объекта: регион, уровень и что ещё включать — черновые работы, электрика и сантехника по точкам,
/// подъём материалов и вывоз мусора. Настройки объекта (AppStore.objectPriceSettings), без объекта — только регион.
struct EstimatePriceSettingsCard: View {
    @EnvironmentObject private var store: AppStore
    /// «Сравнить три варианта ↓»: раскрыть сравнение уровней ниже на экране (nil — ссылки нет).
    var compare: (() -> Void)? = nil

    /// Чего человек не выключил — включено.
    private var settings: ObjectPriceSettings { RepairQuote.turnkey(store.objectPriceSettings) }

    private func toggle(_ key: WritableKeyPath<ObjectPriceSettings, Bool?>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: key] ?? false },
                set: { value in
                    var next = store.objectPriceSettings
                    next[keyPath: key] = value
                    store.objectPriceSettings = next
                    Haptics.selection()
                })
    }

    /// Уровень для переключателя: отклик даёт сам переключатель.
    private var tier: Binding<WorkTier?> {
        Binding(get: { store.objectPriceSettings.tier }, set: { store.chooseTier($0) })
    }

    /// Четыре уровня цен: у каждого строка «что меняет», видна под переключателем.
    private var tierChoices: [MaketChoice<WorkTier?>] {
        [
            MaketChoice(id: WorkTier?.none, symbol: "paintpalette", title: "Как в дизайне",
                        detail: "Материалы — те, что выбраны в дизайне; работы — по средним ценам"),
            MaketChoice(id: WorkTier?.some(.economy), symbol: "arrow.down.circle", title: WorkTier.economy.title,
                        detail: "Уложиться в бюджет: работы −20 %, материалы и мебель ≈ −25 %"),
            MaketChoice(id: WorkTier?.some(.standard), symbol: "equal.circle", title: WorkTier.standard.title,
                        detail: "Обычный ремонт: средние цены работ и материалов"),
            MaketChoice(id: WorkTier?.some(.premium), symbol: "star", title: WorkTier.premium.title,
                        detail: "Дорогой ремонт: работы +35 %, материалы и мебель ≈ +60 %")
        ]
    }

    /// Уровень ремонта: все четыре варианта видны сразу, под ними — что меняет выбранный.
    @ViewBuilder private var tierPicker: some View {
        Label("Уровень ремонта", systemImage: "slider.horizontal.3").maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
        MaketModeSwitch(tierChoices, selection: tier)
        if let chosen = settings.tier {
            Text(chosen.summary.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        if let compare {
            Button { Haptics.tap(); compare() } label: {
                Text("Сравнить три уровня ↓").maketFont(13, .semibold, relativeTo: .footnote).maketWordLink()
                    .frame(minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
                    .tapArea(6, .vertical)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Эконом, Стандарт и Премиум рядом: итог, работы и материалы"))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Подпись цен — своей строкой: рядом с заголовком «Цены: ориентир по Москве, 2026» обрезалась.
            Text("Как считаем").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
            PriceRegionChip()
            if store.activeProjectID != nil {
                tierPicker
                Divider()
                Toggle("С черновыми работами", isOn: toggle(\.includeRough))
                Text("Демонтаж, грунтовка, штукатурка, стяжка, гидроизоляция и шпаклёвка — по работам каждой комнаты.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Toggle("Электрика по точкам", isOn: toggle(\.includeElectrics))
                if settings.includeElectrics == true {
                    Toggle("По видам работ: штроба, кабель, подрозетник", isOn: toggle(\.electricItemized)).padding(.leading, 14)
                }
                Toggle("Сантехника по точкам", isOn: toggle(\.includePlumbing))
                Toggle("Подъём материалов и вывоз мусора", isOn: toggle(\.includeLogistics))
                if settings.includeLogistics == true { logistics }
            } else {
                Text("Откройте объект, чтобы выбрать уровень и добавить черновые работы, электрику, сантехнику и вывоз мусора.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 14, weight: .medium))
        .tint(Theme.accent)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    /// Этаж, лифт и транспорт для мусора; правила тишины.
    @ViewBuilder private var logistics: some View {
        let current = settings.logisticsSettings(floor: store.passport.floor)
        VStack(alignment: .leading, spacing: 10) {
            Stepper(value: Binding(get: { current.floor }, set: { value in
                var next = store.objectPriceSettings
                next.floor = value
                store.objectPriceSettings = next
            }), in: 1...60) {
                Text(String(format: "Этаж: %lld".tr, current.floor)).monospacedDigit()
            }
            .accessibilityValue(Text(String(format: "Этаж: %lld".tr, current.floor)))
            Toggle("Грузовой лифт", isOn: Binding(get: { current.lift }, set: { value in
                var next = store.objectPriceSettings
                next.freightLift = value
                store.objectPriceSettings = next
            }))
            // У сегментов заголовок не виден — подпись своей строкой, под ними — чем варианты отличаются.
            Text("Чем вывозить мусор").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
            Picker("Вывоз мусора", selection: Binding(get: { current.transport }, set: { value in
                var next = store.objectPriceSettings
                next.debrisTransport = value
                store.objectPriceSettings = next
            })) {
                Text("По объёму").tag(DebrisTransport?.none)
                ForEach(DebrisTransport.allCases) { item in Text(item.title.tr).tag(DebrisTransport?.some(item)) }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(Text("Чем вывозить мусор"))
            Text(Self.transportNote(current.transport)).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Label(LogisticsEstimate.noiseNote.tr, systemImage: "speaker.wave.2")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 14)
    }

    /// Чем отличаются способы вывоза: сколько мешков за раз (уже переведено).
    static func transportNote(_ transport: DebrisTransport?) -> String {
        switch transport {
        case nil: return String(format: "До %lld мешков — Газель, больше — контейнер".tr, DebrisTransport.gazelle.bagsPerTrip)
        case .container: return String(format: "Большой контейнер у дома, около %lld мешков за раз".tr, DebrisTransport.container.bagsPerTrip)
        case .gazelle: return String(format: "Машина по рейсам, около %lld мешков за рейс".tr, DebrisTransport.gazelle.bagsPerTrip)
        }
    }
}

/// «Проверка сметы»: забытые работы (гидроизоляция, грунт, откосы, доборы, вывоз мусора…) — «Добавить» и «Не нужно».
struct EstimateHintsCard: View {
    @EnvironmentObject private var store: AppStore
    let rooms: [(plan: FloorPlan, proposal: DesignProposal?)]
    let estimate: StudioEstimate
    /// «Добавить» у окон и дверей: открыть список проёмов (тип, откосы, подоконник, доборы).
    var openings: (() -> Void)? = nil
    /// На своей странице: всё учтено — так и сказать, а не пустой экран.
    var page = false
    @State private var kept = Kept<HintsKey, [EstimateHint]>()

    var body: some View {
        let hints = store.keptHints(rooms, estimate: estimate, in: kept)
        if hints.isEmpty, page {
            MaketEmptyState(symbol: "checkmark.seal", title: "Ничего не забыли", text: "Гидроизоляция, грунт, откосы, вывоз мусора — всё нужное уже в смете.")
        } else if !hints.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label("Проверка сметы", systemImage: "checklist").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                ForEach(hints) { hint in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Theme.danger)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hint.title.tr).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(Self.detail(hint.detail)).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        HStack(spacing: 10) {
                            if canAdd(hint) {
                                Button { add(hint) } label: {
                                    Text("Добавить").maketFont(15, .semibold, relativeTo: .subheadline)
                                        .padding(.horizontal, 16).frame(minHeight: 44).maketActionPlate()
                                }
                                .buttonStyle(.pressScale)
                                    .accessibilityLabel(Text(String(format: "Добавить: %@".tr, hint.title.tr)))
                            }
                            Button("Не нужно") { Haptics.tap(); store.dismissEstimateHint(hint) }
                                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                                .accessibilityLabel(Text(String(format: "Не нужно: %@".tr, hint.title.tr)))
                        }
                        .padding(.leading, 22)
                    }
                }
                Text("Подсказки по технологии ремонта, не нормы. «Не нужно» скрывает подсказку на этом объекте.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard(radius: 22)
        }
    }

    private func canAdd(_ hint: EstimateHint) -> Bool {
        guard let fix = hint.fix else { return false }
        return fix != .openings || openings != nil
    }

    private func add(_ hint: EstimateHint) {
        Haptics.success()
        if hint.fix == .openings { openings?() } else { store.applyEstimateHint(hint) }
    }

    /// «Ванная: пол и заход…» — комната и пояснение переводятся по отдельности.
    static func detail(_ text: String) -> String {
        guard let range = text.range(of: ": ") else { return text.tr }
        return String(text[..<range.lowerBound]).tr + ": " + String(text[range.upperBound...]).tr
    }
}

/// «Сравнить три уровня ремонта»: Эконом, Стандарт и Премиум сразу — итог, работы, материалы, ₽/м², срок; «Выбрать этот вариант».
struct TierCompareCard: View {
    @EnvironmentObject private var store: AppStore
    let rooms: [(plan: FloorPlan, proposal: DesignProposal?)]
    /// Растёт, когда «Сравнить три уровня ↓» просит раскрыть карточку.
    var expandRequest: Int = 0
    @State private var open = false
    @State private var tiers: [TierSummary] = []
    /// «Срок ремонта по смете» варианта: этапы, даты и .ics.
    @State private var scheduleTier: TierSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.tap()
                if !open { recompute() }
                withAnimation(.snappy) { open.toggle() }
            } label: {
                HStack {
                    Label("Сравнить три уровня ремонта", systemImage: "rectangle.split.3x1").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Эконом, Стандарт и Премиум"))
            if open {
                ForEach(tiers) { item in row(item) }
                Text(String(format: "Ориентир 2026: работы ×0,8 / ×1 / ×1,35, материалы классом ниже или выше выбранных в дизайне. Срок — для команды из %lld чел.".tr,
                            store.objectPriceSettings.crew))
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
        .onChange(of: store.objectPriceSettings) { _, _ in if open { recompute() } }
        .onChange(of: expandRequest) { _, _ in
            guard !open else { return }
            recompute()
            withAnimation(.snappy) { open = true }
        }
        .sheet(item: $scheduleTier) { item in
            NavigationStack {
                WorkScheduleView(estimate: item.estimate, title: store.projectDisplayName, subtitle: item.tier.title.tr, showsClose: true)
            }
        }
    }

    private func recompute() { tiers = store.compareTiers(rooms) }

    @ViewBuilder private func rowButtons(_ item: TierSummary, chosen: Bool) -> some View {
        if !chosen {
            Button { Haptics.success(); store.chooseTier(item.tier) } label: {
                Text("Выбрать этот вариант")
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            .accessibilityLabel(Text(String(format: "Выбрать вариант «%@»".tr, item.tier.title.tr)))
        }
        if item.works > 0 {
            Button { Haptics.tap(); scheduleTier = item } label: {
                Label("Срок ремонта по смете", systemImage: "calendar")
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            .accessibilityLabel(Text(String(format: "Срок ремонта по смете: %@".tr, item.tier.title.tr)))
        }
    }

    @ViewBuilder private func row(_ item: TierSummary) -> some View {
        let chosen = store.objectPriceSettings.tier == item.tier
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.tier.title.tr).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                if chosen {
                    Text("выбрано").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.accentTint, in: MaketPlate())
                }
                Spacer()
                Text(StudioMoney.full(item.total)).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).monospacedDigit()
            }
            Text(String(format: "работы %@ · материалы %@".tr, StudioMoney.full(item.works), StudioMoney.full(item.materials)))
                .font(.footnote).foregroundStyle(Theme.inkSecondary).monospacedDigit()
            if item.perM2 > 0 {
                Text(MaketMeasureText.price(item.perM2, "≈ %@ за м²") + " · " + String(format: "≈ %lld нед.".tr, item.weeks))
                    .font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            }
            Text(item.tier.summary.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            // Две кнопки в строку, а если не помещаются (длинные подписи, крупный шрифт) — одна под другой.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { rowButtons(item, chosen: chosen) }
                VStack(alignment: .leading, spacing: 8) { rowButtons(item, chosen: chosen) }
            }
        }
        .padding(12)
        .background(chosen ? Theme.accentTint.opacity(0.6) : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Дом снаружи в смете: сколько материала и работ на фасад и кровлю

/// Раздел «Снаружи»: выбранные фасад и кровля × размеры дома. Цен на них в приложении нет — в сумму они не входят, об этом
/// сказано сразу; цены со ссылками — на странице снятого дома.
struct StudioOutsideEstimate: View {
    @ObservedObject var studio: ProStudioController
    let prices: (() -> Void)?
    @State private var open = false

    var body: some View {
        if let twin = studio.twin, !studio.twinIsSample || studio.rooms.isEmpty { StudioOutsideCard(twin: twin, prices: prices, open: $open) }
    }
}

private struct StudioOutsideCard: View {
    @ObservedObject var twin: TwinSceneController
    let prices: (() -> Void)?
    @Binding var open: Bool

    private struct Item: Identifiable { let id: String; let section: String; let line: TakeoffLine }

    private var items: [Item] {
        let look = twin.look
        let materials = HouseTakeoff.lines(twin.twin, covering: look.covering, facade: look.facade).filter { !$0.unit.isEmpty }
        let works = HouseTakeoff.works(twin.twin, covering: look.covering, facade: look.facade).filter { !$0.unit.isEmpty }
        return materials.map { Item(id: "m|" + $0.id, section: $0.section, line: $0) } + works.map { Item(id: "w|" + $0.id, section: "Работы", line: $0) }
    }

    var body: some View {
        let list = items
        VStack(alignment: .leading, spacing: 12) {
            Button { Haptics.selection(); withAnimation(.snappy) { open.toggle() } } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "house").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Дом снаружи").maketFont(17, .semibold).foregroundStyle(Theme.ink)
                        Text(twin.look.facade.title.tr + " · " + twin.look.covering.title.tr).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                        Text("Количество есть, в сумму не вошло: цены на фасад и кровлю смотрите отдельно")
                            .maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.faint)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                ForEach(list) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(item.line.name { $0.tr }).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(HouseTakeoff.fmt(item.line.quantity, item.line.quantity < 20 ? 1 : 0) + " " + item.line.unit.trUnit(item.line.quantity))
                            .maketFont(15, .semibold, relativeTo: .subheadline).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                }
                if let prices {
                    Button("Узнать цены на фасад и кровлю") { Haptics.tap(); prices() }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
        }
        .padding(16)
        .softCard()
    }
}

// MARK: - Окна и двери в смете

/// Окна и двери проекта: всего и без типа. Общая дверь двух комнат — одна; если тип есть с одной стороны, она уже в смете.
struct OpeningTally: Equatable {
    var windows = 0
    var doors = 0
    var untypedWindows = 0
    var untypedDoors = 0
    var untyped: Int { untypedWindows + untypedDoors }
    var total: Int { windows + doors }

    init(_ plans: [FloorPlan]) {
        var doorIDs = Set<UUID>()
        var untypedDoorIDs = Set<UUID>()
        for plan in plans {
            for segment in plan.windowsOnly {
                windows += 1
                if segment.window == nil { untypedWindows += 1 }
            }
            for segment in plan.doorLeaves {
                doorIDs.insert(segment.id)
                if segment.door == nil { untypedDoorIDs.insert(segment.id) }
            }
        }
        doors = doorIDs.count
        untypedDoors = untypedDoorIDs.count
        for pair in OpeningTwins.pairs(in: plans) where doorIDs.contains(pair.0) && doorIDs.contains(pair.1) {
            doors -= 1
            if untypedDoorIDs.contains(pair.0) || untypedDoorIDs.contains(pair.1) { untypedDoors -= 1 }
        }
        doors = max(0, doors)
        untypedDoors = max(0, min(untypedDoors, doors))
    }
}

/// Типовые окна и двери для «Посчитать типовые»: ПВХ, двухкамерный стеклопакет, поворотно‑откидная створка; межкомнатная — экошпон.
enum OpeningPresets {
    /// Тип всем окнам и дверям без типа. Возвращает план и сколько проёмов получили тип.
    /// Створки раскладываются по ширине каждого окна, у окна в пол нет подоконника (PlanEditor.applyWindowType).
    static func typed(_ plan: FloorPlan) -> (plan: FloorPlan, count: Int) {
        let count = plan.windowsOnly.filter { $0.window == nil }.count + plan.doorLeaves.filter { $0.door == nil }.count
        guard count > 0 else { return (plan, 0) }
        var window = WindowSpec()
        window.glazing = .triple
        let withWindows = PlanEditor.applyWindowType(plan, window, onlyUntyped: true)
        return (PlanEditor.applyDoorType(withWindows, DoorSpec(), onlyUntyped: true), count)
    }
}

/// Карточка в смете: «Окна и двери не в смете» с «Выбрать тип» и «Посчитать типовые»; когда всё с типом — ссылка «Все окна и двери».
struct StudioOpeningsEstimateCard: View {
    @ObservedObject var studio: ProStudioController
    @State private var showList = false

    var body: some View {
        let tally = OpeningTally(studio.rooms.map(\.plan))
        Group {
            if tally.untyped > 0 {
                missingCard(tally)
            } else if tally.total > 0 {
                Button { Haptics.tap(); showList = true } label: {
                    HStack(spacing: 12) {
                        GradientIconTile("window.vertical.closed", palette: .blue, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Все окна и двери").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                            Text(String(format: "Окна: %lld · двери: %lld — тип, цена, замер".tr, tally.windows, tally.doors))
                                .maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.faint)
                    }
                    .padding(12)
                    .softCard(radius: 20)
                }
                .buttonStyle(.pressScale)
            }
        }
        .sheet(isPresented: $showList) {
            // Лист «Тип и цена» пишет план один раз, по «Готово», — это один шаг «Отменить» в студии.
            OpeningsListView(plans: studio.rooms.map(\.plan), onSave: { plan in
                guard let index = studio.rooms.firstIndex(where: { $0.id == plan.id }) else { return }
                studio.replacePlan(room: index, with: plan)
            }, onTwin: { plan in
                guard let index = studio.rooms.firstIndex(where: { $0.id == plan.id }) else { return }
                studio.replaceTwinPlan(room: index, with: plan)
            })
        }
    }

    private func missingCard(_ tally: OpeningTally) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile("window.vertical.closed", palette: .amber, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Окна и двери не в смете").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                    Text(String(format: "Без типа: окна — %lld, двери — %lld".tr, tally.untypedWindows, tally.untypedDoors))
                        .maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                }
            }
            Text("Тип меняет цену в разы. Выберите тип или посчитайте типовые: ПВХ с двухкамерным стеклопакетом, межкомнатные двери из экошпона.")
                .maketFont(13, .regular, relativeTo: .footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { Haptics.tap(); showList = true } label: {
                    Text("Выбрать тип").maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressScale)
                Button { typical() } label: {
                    Text("Посчитать типовые").maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressScale)
            }
        }
        .padding(14)
        .softCard(radius: 22)
    }

    /// Всем окнам и дверям без типа — типовой; одним шагом «Отменить».
    private func typical() {
        var count = 0
        studio.batch {
            for index in studio.rooms.indices {
                let result = OpeningPresets.typed(studio.rooms[index].plan)
                guard result.count > 0 else { continue }
                studio.replacePlan(room: index, with: result.plan)
                count += result.count
            }
        }
        guard count > 0 else { return }
        Haptics.success()
        studio.toast = "Посчитали типовые: поменяйте тип у любого окна или двери".tr
    }
}

// MARK: - Площади и проверка

struct StudioInfoPanel: View {
    @ObservedObject var studio: ProStudioController
    let canRename: Bool
    let rename: () -> Void
    let close: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StudioPanelHeader(title: "Площади и проверка", subtitle: studio.title, close: close)
                VStack(spacing: 0) {
                    row("Помещений", String(studio.plans.count))
                    row("Площадь", StudioNumber.area(studio.plans.reduce(0) { $0 + $1.netFloorArea }))
                    if studio.levels.count > 1 { row("Этажей", String(studio.levels.count)) }
                    row("Потолки", ceilings)
                    row("Источник", sources)
                    if let date = lastEdit { row("Изменён", date.formatted(date: .abbreviated, time: .shortened)) }
                    row("Смета, ориентир", StudioMoney.full(studio.estimate.repair))
                }
                .softCard(radius: 22)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(studio.rooms) { room in
                        HStack {
                            Text(room.plan.name.tr).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(StudioArea.text(room.plan)).maketFont(13, .regular, relativeTo: .footnote).foregroundStyle(Theme.muted).monospacedDigit()
                        }
                    }
                }
                .padding(14)
                .softCard(radius: 22)
                checks
                if canRename {
                    Button { Haptics.tap(); rename() } label: {
                        Label("Переименовать…", systemImage: "pencil").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.pressScale)
                }
            }
            .padding(.bottom, 24)
        }
    }

    /// Проверка расстановки: узкие проходы, закрытые двери, предмет на предмете. Касание — к этому предмету.
    @ViewBuilder private var checks: some View {
        let found = studio.rooms.indices.flatMap { room in (studio.issues[room] ?? []).map { (room: room, issue: $0) } }
        SectionHeader("Проверка расстановки", note: found.isEmpty ? nil : String(found.count))
        if found.isEmpty {
            Label("Замечаний нет: проходы свободны, двери открываются", systemImage: "checkmark.circle.fill")
                .maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.success)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            MaketActionGroup {
                ForEach(Array(found.enumerated()), id: \.offset) { index, item in
                    MaketActionRow(symbol: "exclamationmark.triangle", title: item.issue.text, detail: studio.rooms[item.room].plan.name.tr,
                                   separator: index < found.count - 1) { show(item.room, item.issue) }
                }
            }
        }
    }

    private func show(_ room: Int, _ issue: LayoutIssue) {
        close?()
        guard studio.rooms.indices.contains(room) else { return }
        studio.focus = room
        if let item = issue.items.first, studio.rooms[room].furniture.indices.contains(item) {
            studio.selection = ProStudioController.Selection(room: room, item: item)
            if studio.mode == .plan { StudioObjectBus.shared.frameRequest += 1 } else { studio.lookAtSelection() }
        } else {
            studio.frameRoom(room)
        }
    }

    private var ceilings: String {
        // Разные высоты — по возрастанию, каждая в единицах «Вид и привязки» (до сантиметра).
        let values = Set(studio.plans.map { (($0.ceilingHeight > 1.5 ? $0.ceilingHeight : 2.7) * 100).rounded() / 100 })
        let units = StudioPrefs.shared.units
        return values.sorted().map { units.length($0) }.joined(separator: ", ")
    }

    private var sources: String {
        let lidar = studio.plans.contains { $0.source == .lidar }
        let contour = studio.plans.contains { $0.source == .contour }
        if lidar && contour { return "скан и вручную".tr }
        return (lidar ? "скан комнаты" : "вручную").tr
    }

    private var lastEdit: Date? { studio.plans.compactMap { $0.editedAt ?? $0.proposals.compactMap(\.editedAt).max() }.max() }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title.tr).maketFont(15, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(value).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).multilineTextAlignment(.trailing).monospacedDigit()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}

// MARK: - Подсказки: одна при первом входе, все — «Ещё» → «Как пользоваться»

/// Цели подсказок: 0 — предмет, 1 — разделы внизу, 2 — столбик справа, 3 — шар Ники.
struct StudioCoachTargets: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

extension View {
    /// Отметить вид как цель подсказки `step`.
    func studioCoachTarget(_ step: Int) -> some View {
        anchorPreference(key: StudioCoachTargets.self, value: .bounds) { [step: $0] }
    }
}

struct StudioCoachOverlay: View {
    @Binding var step: Int?
    /// Первый вход: только эта подсказка, без «1 из 4».
    var single = false
    /// iPad: действия столбиком справа, меню — над предметом.
    var wide = false
    let targets: [Int: Anchor<CGRect>]
    /// Точка над выбранным предметом от холста (шаг 1), если есть.
    let anchor: CGPoint?
    let finish: () -> Void

    private struct Step { let title: String; let body: String; let icon: String }
    private var steps: [Step] { wide ? Self.pad : Self.phone }
    private static let phone = [
        Step(title: "Коснитесь предмета",
             body: "Внизу появятся «Цвет, размер», «Заменить», «Повернуть» и «Убрать». Тяните — предмет поедет, цена сразу в смете.",
             icon: "hand.point.up.left.fill"),
        Step(title: "Внизу — всё для комнаты",
             body: "Мебель, отделка, свет, дизайн от ИИ и фото. Коснитесь предмета в «Мебели» — он сам встанет в комнату. «Готово» опускает лист.",
             icon: "rectangle.bottomthird.inset.filled"),
        Step(title: "Сверху — как смотреть",
             body: "«План» — чертёж, «3D» — макет, «Внутри» — как будто вы в комнате. Название открывает другие комнаты и этажи, «…» — всё остальное.",
             icon: "cube"),
        said,
    ]
    private static let said = Step(title: "Или просто скажите",
                                   body: "Коснитесь шара и скажите: «поставь диван у окна», «покрась стены в белый». Всё сохраняется само.",
                                   icon: "mic.fill")
    private static let pad = [
        Step(title: "Коснитесь предмета",
             body: "Над ним появятся «Повернуть», «Копия», «Изменить» и «Удалить». Тяните — предмет поедет, цена сразу в смете.",
             icon: "hand.point.up.left.fill"),
        Step(title: "Внизу — из чего состоит дом",
             body: "Комнаты, стены, мебель, отделка и смета. Коснитесь предмета в «Мебели» — он сам встанет в комнату. «Готово» опускает лист.",
             icon: "rectangle.bottomthird.inset.filled"),
        Step(title: "Справа — что сделать",
             body: "«Дизайн» предложит обстановку, «Рендер» нарисует картинку, похожую на фото, «Прогулка» проведёт по комнатам. Остальное — в «Ещё».",
             icon: "sidebar.right"),
        said,
    ]

    var body: some View {
        GeometryReader { geo in
            let index = min(max(0, step ?? 0), steps.count - 1)
            let center = spot(index, geo)
            ZStack(alignment: .bottom) {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addEllipse(in: CGRect(x: center.x - 90, y: center.y - 90, width: 180, height: 180))
                }
                .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                .ignoresSafeArea()
                .onTapGesture { next() }
                Circle().strokeBorder(Color.white, lineWidth: 2).frame(width: 180, height: 180)
                    .shadow(color: Theme.cardShadow, radius: 14)
                    .position(center)
                    .allowsHitTesting(false)
                card(index)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 118)
                    .frame(maxWidth: 480)
            }
        }
        .transition(.opacity)
    }

    private func spot(_ index: Int, _ geo: GeometryProxy) -> CGPoint {
        if index == 0, let anchor { return anchor }
        if let target = targets[index] {
            let rect = geo[target]
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        return CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.42)
    }

    private func card(_ index: Int) -> some View {
        let item = steps[index]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(item.icon, palette: .green, size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.title.tr).maketFont(20, .semibold, relativeTo: .title3).foregroundStyle(Theme.ink)
                        Spacer(minLength: 4)
                        if !single {
                            Text(String(format: "%lld из %lld".tr, index + 1, steps.count)).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.accentDeep)
                                .padding(.horizontal, 8).padding(.vertical, 4).background(Theme.accentTint, in: MaketPlate())
                        }
                    }
                    Text(item.body.tr).maketFont(16, .regular).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if index == 0 {
                HStack(spacing: 8) {
                    gesture("hand.tap", "Коснитесь — выбрать")
                    gesture("hand.point.up.left", "Тяните — двигать")
                    gesture("hand.draw", "Два пальца — повернуть")
                }
            }
            HStack(spacing: 10) {
                if !single { HStack(spacing: 5) {
                    ForEach(0..<steps.count, id: \.self) { i in
                        MaketPlate().fill(i == index ? Theme.fill : Theme.panelRaised).frame(width: i == index ? 18 : 7, height: 7)
                    }
                } }
                Spacer()
                if !single {
                    Button("Пропустить") { finish() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
                Button { next() } label: {
                    Text((single || index == steps.count - 1 ? "Понятно" : "Дальше").tr).maketFont(16, .semibold)
                        .padding(.horizontal, 22).frame(minHeight: 48).maketActionPlate()
                }
                .buttonStyle(.pressScale)
            }
        }
        .padding(18)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
    }

    private func gesture(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.accent)
            Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center).lineLimit(title.tr.wordLines).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func next() {
        Haptics.tap()
        let index = (step ?? 0) + 1
        withAnimation(.easeInOut(duration: 0.25)) {
            if single || index >= steps.count { finish() } else { step = index }
        }
    }
}

// MARK: - Помощник внутри студии

/// Помощник в студии: панель разговора и плавающий шар живут в своём окне поверх всех экранов (AssistantOverlay),
/// поэтому своего листа у студии больше нет. Шар в верхней панели студии открывает ту же панель.
/// Вид оставлен для ProStudio (ставит его фоном) — ничего не рисует и касаний не ловит.
struct StudioAssistantHost: View {
    let studio: ProStudioController

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// «1 предмет», «3 предмета», «5 предметов»; на других языках — строка каталога «%lld предметов».
enum StudioItemsText {
    static func count(_ n: Int) -> String {
        AppLanguage.isRussian ? "\(n) \(ShoppingText.plural(n, "предмет", "предмета", "предметов"))" : String(format: "%lld предметов".tr, n)
    }
}

// MARK: - Снимки экрана

#if DEBUG
/// Студия на демо‑проекте в нужном состоянии: studio-2d, studio-3d, studio-catalog, studio-finish, studio-estimate,
/// studio-inspector, studio-outside, studio-2d-walls/-openings/-measure/-columns/-level2, studio-house-cut/-cut-level2/
/// -cut-turn/-cut-sofa (дом в разрезе: этаж, поворот, диван);
/// «inspector-menu» и «2d-menu» — выбран диван, видно только тёмное меню над ним (лист предмета закрыт).
struct StudioDemoRoute: View {
    let state: String

    var body: some View {
        let demo = StudioDemo.project()
        let first = RoomKind.leading(demo.plans)
        ProStudioView(plans: demo.plans, focus: first.map { ($0.id, nil) }, title: demo.title, house: demo.house,
                      startOutside: state == "outside", persist: false,
                      startMode: Self.mode(state), startPanel: Self.panel(state), isDemo: true,
                      setting: state.hasPrefix("apartment") ? ObjectSetting.sampleApartment : nil) { studio in
            switch state {
            // Тот же пример как квартира на 12 этаже: без дома снаружи, «Вся квартира» без фасадов и кровли.
            case "apartment-whole": studio.enterHouse(.outside)
            // Выбран диван (как на макете) и открыт лист «Размер».
            case "inspector", "2d":
                Self.selectSofa(studio)
                studio.openRequest = "object-size"
            case "inspector-menu", "2d-menu": Self.selectSofa(studio)
            case "2d-walls": studio.planTool = .walls
            case "2d-openings": studio.planTool = .openings
            case "2d-measure": studio.planTool = .measure
            case "2d-columns": studio.planTool = StudioPlanCanvas.supportsColumns ? .columns : .select
            case "2d-level2": if let upper = studio.levels.dropFirst().first { studio.setLevel(upper) }
            case "house": studio.enterHouse(.outside)
            case "house-cut": studio.enterHouse(studio.houseCutPreset)
            // Разрез по второму этажу: первый — целиком под ним.
            case "house-cut-level2":
                if let upper = studio.levels.dropFirst().first { studio.setLevel(upper) }
                studio.enterHouse(studio.houseCutPreset)
            // Разрез, повёрнутый на четверть («В разрезе» ещё раз), и разрез с выбранным диваном (камера у него).
            case "house-cut-turn", "house-cut-sofa":
                studio.enterHouse(studio.houseCutPreset)
                Task { @MainActor in
                    var tries = 0
                    while !studio.wholeHouse, tries < 80 { tries += 1; try? await Task.sleep(nanoseconds: 250_000_000) }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if state == "house-cut-turn" { studio.setHousePreset(studio.houseCutPreset) } else { Self.selectSofa(studio) }
                }
            // Слой «Сети»: проводка и трубы в 3D, на плане и в разрезе дома.
            case "3d-networks", "2d-networks": studio.layers.networks = true
            case "house-cut-networks":
                studio.enterHouse(studio.houseCutPreset)
                studio.layers.networks = true
            case "finish": studio.finishSurface = .floor
            case "render": studio.openRequest = "render"
            case "settings", "2d-settings": studio.openRequest = "settings"
            case "light": studio.openRequest = "light"; studio.daylightHour = 18.5
            case "sheet", "2d-sheet": studio.openRequest = "sheet-furniture"
            case "2d-sheet-full": studio.openRequest = "sheet-full"
            default: break
            }
        }
    }

    /// Первый диван проекта; дивана нет — самый крупный предмет. В 3D камера подлетает к нему.
    static func selectSofa(_ studio: ProStudioController) {
        guard let r = studio.rooms.indices.first(where: { studio.rooms[$0].furniture.contains { StudioPriceBook.priceKind($0) == "sofa" } }),
              let i = studio.rooms[r].furniture.firstIndex(where: { StudioPriceBook.priceKind($0) == "sofa" }) else {
            studio.selectLargest()
            return
        }
        studio.focus = r
        studio.tool = .select
        studio.selection = ProStudioController.Selection(room: r, item: i)
        if studio.mode != .plan { studio.lookAtSelection(animated: false) }
    }

    static func mode(_ state: String) -> ProStudioController.Mode? {
        if state.hasPrefix("2d") { return .plan }
        switch state {
        case "outside": return .outside
        default: return .inside
        }
    }

    static func panel(_ state: String) -> StudioPanel? {
        switch state {
        case "catalog": return .catalog
        case "finish": return .finish
        case "estimate": return .estimate
        default: return nil
        }
    }
}
#endif

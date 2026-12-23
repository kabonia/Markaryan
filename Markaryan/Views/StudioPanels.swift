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
        let text = short(value)
        let tail = " " + CalculationEngine.currencySymbol
        return text.hasSuffix(tail) ? String(text.dropLast(tail.count)) : text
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
                Text(title.tr).maketFont(24, .heavy, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                if let subtitle { Text(subtitle.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer(minLength: 8)
            if let close {
                Button { Haptics.tap(); close() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 34, height: 34).quietPlate(in: Circle())
                        .tapArea(5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Закрыть"))
            }
        }
    }
}

/// Чип выбора внутри панелей (как на макете): белый с тонкой рамкой, выбранный — жёлтый с чёрным текстом.
struct StudioChip: View {
    let title: String
    var icon: String? = nil
    var selected = false
    /// Заливка выбранного чипа — жёлтая, как всё выбранное.
    var tint: Color = Theme.fill
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).lineLimit(1)
            }
            .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 13).frame(height: 34)
            .background(selected ? AnyShapeStyle(tint) : AnyShapeStyle(Theme.panel), in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(selected ? Color.clear : Theme.stroke, lineWidth: 1))
            .tapArea(5, .vertical)
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Тост под строкой режимов: стеклянная капсула, касание прячет. С `undo` — справа «Отменить» (последний шаг).
struct StudioToastView: View {
    let text: String
    let hide: () -> Void
    var undo: (() -> Void)? = nil

    var body: some View {
        Group {
            if let undo {
                HStack(spacing: 4) {
                    Button(action: hide) {
                        Text(text.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading).lineLimit(2)
                            .padding(.leading, 14).padding(.vertical, 9)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    Button { Haptics.tap(); undo(); hide() } label: {
                        Text("Отменить").maketFont(13, .bold, relativeTo: .footnote).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .glassSurface(in: MaketPlate())
            } else {
                Button(action: hide) {
                    Text(text.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center).lineLimit(3)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .glassSurface(in: MaketPlate())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - Свет: «Свет 14:00» и ползунок с небом

struct StudioLightCard: View {
    @Binding var hour: Double
    var range: ClosedRange<Double> = 6...23
    var title = "Свет"
    @GestureState private var dragging = false

    static func clock(_ hour: Double) -> String {
        let h = Int(hour.rounded(.down)), m = Int(((hour - hour.rounded(.down)) * 60).rounded())
        return String(format: "%02lld:%02lld", m == 60 ? h + 1 : h, m == 60 ? 0 : m)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 4)
                Text(Self.clock(hour)).maketFont(13, .bold, relativeTo: .footnote).monospacedDigit().foregroundStyle(Theme.accent)
            }
            GeometryReader { geo in
                let width = max(1, geo.size.width - 18)
                let t = (hour - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    MaketPlate()
                        .fill(LinearGradient(stops: [.init(color: Color(red: 1, green: 0.72, blue: 0.42), location: 0),
                                                     .init(color: Color(red: 1, green: 0.906, blue: 0.639), location: 0.45),
                                                     .init(color: Color(red: 0.557, green: 0.773, blue: 1), location: 0.75),
                                                     .init(color: Color(red: 0.200, green: 0.290, blue: 0.420), location: 1)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(height: 6)
                        .padding(.horizontal, 9)
                    Circle().fill(Color.white).frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                        .scaleEffect(dragging ? 1.15 : 1)
                        .offset(x: CGFloat(max(0, min(1, t))) * width)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { value in
                        let x = max(0, min(1, (value.location.x - 9) / width))
                        let raw = range.lowerBound + Double(x) * (range.upperBound - range.lowerBound)
                        let stepped = (raw * 4).rounded() / 4
                        if stepped != hour { hour = stepped; if stepped.truncatingRemainder(dividingBy: 1) == 0 { Haptics.selection() } }
                    })
            }
            .frame(height: 22)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 150)
        .glassCard(radius: 18)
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

// MARK: - Ракурсы 3D и рулетка (колонка слева)

struct StudioPresetColumn: View {
    @ObservedObject var studio: ProStudioController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Дом (и квартира в несколько уровней): целиком — у дома сразу в разрезе, с фасадами, участком и мебелью.
            if studio.hasHouse {
                chip(studio.setting.kind.wholeTitle, studio.setting.kind.symbolFill, on: false) {
                    studio.enterHouse(studio.setting.kind.hasExterior ? .cutaway : .outside)
                }
            }
            ForEach(ProStudioController.CameraPreset.allCases) { preset in
                chip(preset.title, preset.icon, on: studio.cameraPreset == preset && studio.tool != .measure) {
                    if studio.tool == .measure { studio.tool = .select }
                    studio.applyCamera(preset)
                }
            }
            chip("Рулетка", "ruler", on: studio.tool == .measure) {
                studio.tool = studio.tool == .measure ? .select : .measure
            }
            if studio.tool == .measure {
                StudioMeasureKindPicker(studio: studio)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { action() } } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(title.tr).maketFont(13, .bold, relativeTo: .footnote).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background {
                if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill) }
            }
            .glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Что меряет рулетка в 3D: «Длина», «Площадь», «Высота» и под ними — что коснуться для выбранного замера.
/// Общий для колонки комнаты и колонки «Весь дом».
struct StudioMeasureKindPicker: View {
    @ObservedObject var studio: ProStudioController

    /// Русский ключ: что сделать на экране для выбранного замера.
    private var hint: String {
        switch studio.measureKind {
        case .length: return "Коснитесь двух точек"
        case .area: return "Коснитесь пола комнаты"
        case .height: return "Коснитесь пола — покажем высоту потолка"
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(ProStudioController.MeasureKind.allCases) { kind in
                let on: Bool = studio.measureKind == kind
                Button { Haptics.selection(); studio.measureKind = kind } label: {
                    Text(kind.title.tr).maketFont(13, .bold, relativeTo: .footnote)
                        .foregroundStyle(on ? Theme.onAccent : Theme.inkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(on ? Theme.fill : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Text(hint.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2).padding(.bottom, 2)
        }
        .padding(4)
        .frame(width: 104)
        .glassCard(radius: 14)
    }
}

// MARK: - Мини‑план под карточкой света

struct StudioMiniPlan: View {
    @ObservedObject var studio: ProStudioController
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text((studio.rooms.count > 1 ? "План этажа" : "План комнаты").tr).maketFont(13, .heavy, relativeTo: .footnote).foregroundStyle(Theme.muted)
                Canvas { context, size in draw(context, size: size) }
                    .frame(width: 126, height: 74)
                // Мини‑план — кнопка: подпись говорит, что касание открывает 2D.
                Text("Открыть план ›").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.accent)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(10)
            .glassCard(radius: 16)
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Открыть план 2D"))
        .accessibilityAddTraits(.isButton)
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        let b = studio.bounds
        let w = max(0.5, b.maxX - b.minX), h = max(0.5, b.maxY - b.minY)
        let scale = min(size.width / w, size.height / h) * 0.94
        let ox = (size.width - w * scale) / 2, oy = (size.height - h * scale) / 2
        func point(_ p: PlanPoint) -> CGPoint { CGPoint(x: ox + (p.x - b.minX) * scale, y: oy + (p.y - b.minY) * scale) }
        for (index, room) in studio.rooms.enumerated() {
            let outline = room.plan.outline.map(room.toApartment)
            guard let first = outline.first else { continue }
            var path = Path()
            path.move(to: point(first))
            for p in outline.dropFirst() { path.addLine(to: point(p)) }
            path.closeSubpath()
            context.fill(path, with: .color(index == studio.focus ? Theme.fill.opacity(0.45) : Theme.panelRaised))
            context.stroke(path, with: .color(Theme.ink.opacity(0.85)), lineWidth: 1.2)
        }
    }
}

// MARK: - Каталог: категории, поиск, крупные карточки

struct StudioCatalogPanel: View {
    @ObservedObject var studio: ProStudioController
    let library: [ImportedModels.Meta]
    let add: (FurnitureCatalog.Entry) -> Void
    let addModel: (ImportedModels.Meta) -> Void
    let fromPhoto: () -> Void
    let fromFile: () -> Void
    let close: (() -> Void)?

    enum Top: String, CaseIterable { case furniture, openings, build, finish
        var title: String { switch self { case .furniture: return "Мебель"; case .openings: return "Окна и двери"; case .build: return "Стройка"; case .finish: return "Отделка" } }
    }
    enum Tile: String, CaseIterable, Identifiable { case living, bedroom, kitchen, bathroom, light, decor, mine
        var id: String { rawValue }
        var title: String {
            switch self { case .living: return "Гостиная"; case .bedroom: return "Спальня"; case .kitchen: return "Кухня"; case .bathroom: return "Ванная"
            case .light: return "Свет"; case .decor: return "Декор"; case .mine: return "Мои 3D" }
        }
        var icon: String {
            switch self { case .living: return "sofa.fill"; case .bedroom: return "bed.double.fill"; case .kitchen: return "fork.knife"; case .bathroom: return "shower.fill"
            case .light: return "lamp.floor.fill"; case .decor: return "leaf.fill"; case .mine: return "cube.transparent" }
        }
        var palette: IconPalette {
            switch self { case .living: return .orange; case .bedroom: return .blue; case .kitchen: return .green; case .bathroom: return .teal
            case .light: return .amber; case .decor: return .pink; case .mine: return .violet }
        }
    }

    @State private var top: Top = .furniture
    @State private var tile: Tile?
    @State private var query = ""

    private var currentTile: Tile {
        if let tile { return tile }
        guard studio.rooms.indices.contains(studio.focus) else { return .living }
        let room = studio.rooms[studio.focus]
        switch RoomKind.detect(plan: room.plan, proposal: room.proposal) {
        case .bedroom, .kids: return .bedroom
        case .kitchen, .cafe: return .kitchen
        case .bathroom: return .bathroom
        default: return .living
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StudioPanelHeader(title: "Каталог", close: close)
            search
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Top.allCases, id: \.self) { item in
                        StudioChip(title: item.title, selected: top == item) {
                            if item == .finish { studio.panel = .finish } else { top = item }
                        }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !query.isEmpty { searchResults } else { content }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.muted)
            TextField("Диван, плитка, дверь, светильник…", text: $query)
                .maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }.buttonStyle(.plain)
                    .accessibilityLabel(Text("Очистить"))
            }
        }
        .padding(.horizontal, 12).frame(height: 42)
        .fieldSurface()
    }

    @ViewBuilder private var content: some View {
        switch top {
        case .furniture:
            roomTiles
            let list = entries(currentTile)
            if currentTile == .mine {
                Text("Мои 3D").maketFont(19, .heavy).foregroundStyle(Theme.ink)
                mine
            } else {
                Text(currentTile.title.tr + " · " + StudioItemsText.count(list.count)).maketFont(19, .heavy).foregroundStyle(Theme.ink)
                grid(list)
            }
        case .openings:
            Text("Окна и двери").maketFont(19, .heavy).foregroundStyle(Theme.ink)
            openingTiles(Self.openings)
        case .build:
            Text("Стройка").maketFont(19, .heavy).foregroundStyle(Theme.ink)
            buildTiles
        case .finish:
            EmptyView()
        }
    }

    private var roomTiles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Tile.allCases) { item in
                    Button { Haptics.selection(); tile = item } label: {
                        VStack(spacing: 6) {
                            GradientIconTile(item.icon, palette: item.palette, size: 54, selected: currentTile == item)
                            Text(item.title.tr).maketFont(13, .bold, relativeTo: .footnote).foregroundStyle(currentTile == item ? Theme.accent : Theme.inkSecondary).lineLimit(1)
                        }
                        .frame(width: 66)
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityAddTraits(currentTile == item ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func entries(_ tile: Tile) -> [FurnitureCatalog.Entry] {
        switch tile {
        case .living: return FurnitureCatalog.entries(for: .living)
        case .bedroom: return FurnitureCatalog.entries(for: .bedroom)
        case .kitchen: return FurnitureCatalog.entries(for: .kitchen)
        case .bathroom: return FurnitureCatalog.entries(for: .bathroom)
        case .light: return FurnitureCatalog.all.filter { $0.kind == "light" }
        case .decor: return FurnitureCatalog.all.filter { ["decor", "plant"].contains($0.kind) }
        case .mine: return []
        }
    }

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 9, alignment: .top), count: 3)

    private func grid(_ list: [FurnitureCatalog.Entry]) -> some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
            ForEach(list) { entry in card(entry) }
        }
    }

    private func card(_ entry: FurnitureCatalog.Entry) -> some View {
        Button { Haptics.success(); add(entry) } label: {
            VStack(alignment: .leading, spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panelRaised)
                    Image(systemName: ProStudioView.icon(entry.kind, name: entry.name)).font(.system(size: 34, weight: .regular)).foregroundStyle(Theme.inkSecondary)
                }
                .aspectRatio(1, contentMode: .fit)
                .wowFlySource(entry.name)
                .overlay(alignment: .topLeading) {
                    Text("3D").maketFont(13, .heavy, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(Theme.panel, in: MaketPlate()).padding(7)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.onAccent)
                        .frame(width: 26, height: 26).background(Theme.accentGradient, in: MaketPlate())
                        .shadow(color: Theme.cardShadow, radius: 4, y: 2).padding(7)
                }
                Text(entry.name.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(Self.sizeLabel(entry.width, entry.depth))
                    .maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1)
                let price = StudioPriceBook.furniture(entry.item)
                if price > 0 { Text("≈ " + StudioMoney.full(price)).maketFont(13, .heavy, relativeTo: .footnote).foregroundStyle(Theme.ink).monospacedDigit().lineLimit(1) }
            }
        }
        .buttonStyle(.pressScale)
        .draggable(entry.name)
        .accessibilityHint(Text("Добавить"))
    }

    /// «220 × 95 см» — в единицах «Вид и привязки».
    private static func sizeLabel(_ width: Double, _ depth: Double) -> String {
        StudioSizeText.pair(width, depth, StudioNumber.currentUnits)
    }

    private var mine: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
            actionCard("Из файла", "doc.badge.plus", fromFile)
            actionCard("По фото", "camera.viewfinder", fromPhoto)
            ForEach(library) { meta in
                Button { Haptics.success(); addModel(meta) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panelRaised)
                            if let thumb = ImportedModels.thumbnail(meta.key) { Image(uiImage: thumb).resizable().scaledToFit().padding(8) } else { Image(systemName: "cube").font(.system(size: 30)).foregroundStyle(Theme.inkSecondary) }
                        }
                        .aspectRatio(1, contentMode: .fit)
                        Text(meta.name).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2)
                    }
                }
                .buttonStyle(.pressScale)
            }
        }
    }

    private func actionCard(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accentTint)
                    Image(systemName: icon).font(.system(size: 30, weight: .medium)).foregroundStyle(Theme.accent)
                }
                .aspectRatio(1, contentMode: .fit)
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2)
            }
        }
        .buttonStyle(.pressScale)
    }

    // Окна и двери: шаблон проёма, затем касание стены на плане.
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

    private func openingTiles(_ list: [OpeningTile]) -> some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
            ForEach(list) { item in
                bigTile(item.title, item.icon, palette: .blue) {
                    studio.openingTemplate = item.spec
                    studio.panel = nil
                    studio.mode = .plan
                    studio.planTool = .openings
                    studio.toast = item.spec.kind == .window ? "Коснитесь стены — поставим окно".tr : "Коснитесь стены — поставим дверь".tr
                }
            }
        }
    }

    private var buildTiles: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
            ForEach(FurnitureCatalog.all.filter { ["stairs", "towel", "boiler"].contains($0.kind) }) { entry in
                bigTile(entry.name, ProStudioView.icon(entry.kind, name: entry.name), palette: .amber) { add(entry) }
            }
            bigTile("Изменить стены", "square.split.2x2", palette: .slate) {
                studio.panel = nil
                studio.mode = .plan
                studio.planTool = .walls
            }
            if StudioPlanCanvas.supportsColumns {
                bigTile("Колонна", "square.fill", palette: .slate) {
                    studio.panel = nil
                    studio.mode = .plan
                    studio.planTool = .columns
                }
            }
        }
    }

    private func bigTile(_ title: String, _ icon: String, palette: IconPalette, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); withAnimation(.snappy) { action() } } label: {
            VStack(spacing: 8) {
                GradientIconTile(icon, palette: palette, size: 48)
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .padding(.horizontal, 4)
            .quietPlate(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.pressScale)
    }

    @ViewBuilder private var searchResults: some View {
        let q = query.lowercased()
        let found = FurnitureCatalog.all.filter { $0.name.lowercased().contains(q) || $0.name.tr.lowercased().contains(q) }
        let openings = Self.openings.filter { $0.title.lowercased().contains(q) || $0.title.tr.lowercased().contains(q) }
        let floors = FinishCatalog.floors.filter { $0.name.lowercased().contains(q) || $0.name.tr.lowercased().contains(q) }
        if found.isEmpty && openings.isEmpty && floors.isEmpty {
            Text("Ничего не нашли — попробуйте «стол» или «окно»").maketFont(14, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity).padding(.top, 30)
        } else {
            if !found.isEmpty { grid(found) }
            if !openings.isEmpty { openingTiles(openings) }
            if !floors.isEmpty {
                Text("Отделка").maketFont(17, .heavy).foregroundStyle(Theme.ink)
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
                    ForEach(floors) { floor in
                        Button { Haptics.success(); studio.setFloor(floor); studio.toast = "Пол".tr + ": " + floor.name.tr } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Group {
                                    if let image = ProStudioView.floorImage(floor) { Image(uiImage: image).resizable().scaledToFill() } else { Color.gray.opacity(0.3) }
                                }
                                .aspectRatio(1, contentMode: .fill)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                Text(floor.name.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2)
                            }
                        }
                        .buttonStyle(.pressScale)
                    }
                }
            }
        }
    }
}

// MARK: - Отделка: пол, стены, потолок, плинтус

struct StudioFinishPanel: View {
    @ObservedObject var studio: ProStudioController
    let close: (() -> Void)?
    /// false — без заголовка «Отделка»: вкладка «Отделка» нижнего листа студии (заголовок — сама вкладка).
    var showsHeader = true
    @State private var allRooms = false
    /// Ширина сетки образцов (меряется): сколько колонок влезает во всю ширину.
    @State private var gridWidth: CGFloat = 0

    /// Образец не уже 72 pt, колонок не меньше трёх: на 390 pt — четыре во всю ширину.
    private static let tileMinimum: CGFloat = 72
    private static let spacing: CGFloat = 10

    private var columnCount: Int {
        guard gridWidth > 0 else { return 4 }
        return max(3, Int((gridWidth + Self.spacing) / (Self.tileMinimum + Self.spacing)))
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: columnCount)
    }

    /// Ширина одного образца — под неё подбирается размер подписи.
    private var tileWidth: CGFloat {
        let count = CGFloat(columnCount)
        let width = gridWidth > 0 ? gridWidth : 358
        return max(56, (width - Self.spacing * (count - 1)) / count)
    }

    private var room: StudioRoom? { studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus] : nil }

    /// Комнаты, к которым применится образец: в фокусе или все.
    private var targets: [StudioRoom] {
        if allRooms { return studio.rooms }
        return room.map { [$0] } ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsHeader {
                StudioPanelHeader(title: "Отделка" + (allRooms ? "" : (room.map { " · " + $0.plan.name.tr } ?? "")), close: close)
            }
            roomChips
            StudioSurfacePicker(selection: $studio.finishSurface)
            if !targets.isEmpty {
                Text(priceLine).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary).monospacedDigit()
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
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
            Toggle(isOn: $studio.brush) {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Кисть").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                        Text("Коснитесь пола или стены в 3D, комнаты — на плане").maketFont(13, .regular, relativeTo: .footnote).foregroundStyle(Theme.muted)
                    }
                } icon: {
                    Image(systemName: "paintbrush.pointed.fill").foregroundStyle(Theme.accent)
                }
            }
            .tint(Theme.accent)
        }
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

    /// Пол и стены: ₽ за м² с запасом материала и работой.
    private static func unitCost(_ price: StudioPriceBook.Price) -> Double { price.material * StudioEstimate.waste + price.labor }

    /// «Пол 36,4 м² · ≈ 203 700 ₽ с работой» — по комнате в фокусе или по всем («Все комнаты · …»).
    private var priceLine: String {
        var amount = 0.0, total = 0.0
        let title: String
        let quantity: String
        switch studio.finishSurface {
        case .floor:
            for item in targets {
                let area = RoomMaterials.surfaces(item.plan).floor
                amount += area
                total += area * Self.unitCost(StudioPriceBook.floor(item.proposal?.floor.pattern))
            }
            title = "Пол"
            quantity = StudioNumber.area(amount)
        case .walls:
            for item in targets {
                let area = RoomMaterials.surfaces(item.plan).wallsNet
                amount += area
                total += area * Self.unitCost(StudioPriceBook.walls(pattern: item.proposal?.walls.pattern))
            }
            title = "Стены"
            quantity = StudioNumber.area(amount)
        case .ceiling:
            for item in targets {
                let area = RoomMaterials.surfaces(item.plan).ceiling
                amount += area
                total += area * StudioPriceBook.ceiling.total
            }
            title = "Потолок"
            quantity = StudioNumber.area(amount)
        case .skirting:
            for item in targets {
                let s = RoomMaterials.surfaces(item.plan)
                let run = max(0, s.perimeter - s.doorsWidth)
                amount += run
                total += run * StudioPriceBook.skirting.total
            }
            title = "Плинтус"
            quantity = StudioNumber.decimal(amount, digits: 1) + " " + "м".tr
        }
        let line = title.tr + " " + quantity + " · ≈ " + StudioMoney.full(total) + " " + "с работой".tr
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

    /// Пол и рисунок стен: что сейчас лежит в комнатах и сколько там м² — для цены под образцом.
    private struct Current {
        var area: Double
        var pattern: String?
    }

    @ViewBuilder private var swatches: some View {
        let p = room?.proposal
        let width = tileWidth
        switch studio.finishSurface {
        case .floor:
            let current = targets.map { Current(area: RoomMaterials.surfaces($0.plan).floor, pattern: $0.proposal?.floor.pattern) }
            ForEach(FinishCatalog.floors) { item in
                let on = p?.floor.pattern == item.id
                swatch(item.name, color: Color(hex: FinishNames.floors[item.id]?.hex ?? "#999999") ?? .gray, image: ProStudioView.floorImage(item),
                       on: on, width: width,
                       price: priceNote(item.id, on: on, current, price: StudioPriceBook.floor(_:))) { apply { studio.setFloor(item, room: $0) } }
            }
        case .walls:
            // Краска и рисунок — два разных вида отделки, на стене только один: заголовки во всю ширину сетки.
            Section {
                ForEach(FinishCatalog.walls) { item in
                    swatch(item.name, color: item.color, on: p?.walls.color == item.hex && (p?.walls.pattern ?? "").isEmpty, round: true, width: width) {
                        apply { studio.setWallPaint(item, room: $0) }
                    }
                }
            } header: {
                gridHeader("Краска", detail: "Ровный цвет стен")
            }
            Section {
                let current = targets.map { Current(area: RoomMaterials.surfaces($0.plan).wallsNet, pattern: $0.proposal?.walls.pattern) }
                ForEach(WallFinishCatalog.all) { item in
                    let on = p?.walls.pattern == item.id
                    // Цвет образца — цвет самой отделки, не интерфейс: тема на него не влияет.
                    swatch(item.name, color: Color(hex: item.hex) ?? .gray, image: ProStudioView.wallTexture(item), on: on, width: width,
                           price: priceNote(item.id, on: on, current, price: StudioPriceBook.walls(pattern:))) { apply { studio.setWallPattern(item, room: $0) } }
                }
            } header: {
                gridHeader("Обои, плитка, рейки, кирпич", detail: "Вместо краски: выбор рисунка снимает краску, и наоборот")
            }
        case .ceiling:
            ForEach(FinishCatalog.ceilings) { item in
                swatch(item.name, color: item.color, on: p?.ceiling.color == item.hex, round: true, width: width) { apply { studio.setCeiling(item, room: $0) } }
            }
        case .skirting:
            ForEach(ProStudioView.skirtings, id: \.0) { hex, name in
                // Цвет образца — цвет самого плинтуса, не интерфейс: тема на него не влияет.
                swatch(name, color: Color(hex: hex) ?? .white, on: (p?.skirting ?? "#F4F4F2") == hex, round: true, width: width) { apply { studio.setSkirting(hex, room: $0) } }
            }
        }
    }

    /// Заголовок группы образцов во всю ширину сетки. Строки — русские ключи.
    private func gridHeader(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).maketFont(13, .heavy, relativeTo: .footnote).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    /// Третья строка образца: на сколько изменится смета (материал с запасом и работа) — «+12 400 ₽», «−3 100 ₽»;
    /// у положенного — «сейчас», без разницы — «та же цена».
    private func priceNote(_ id: String, on: Bool, _ current: [Current], price: (String?) -> StudioPriceBook.Price) -> String? {
        guard !current.isEmpty else { return nil }
        if on, !allRooms { return "сейчас".tr }
        let fresh = Self.unitCost(price(id))
        let delta = current.reduce(0.0) { $0 + $1.area * (fresh - Self.unitCost(price($1.pattern))) }
        return abs(delta) < 1 ? "та же цена".tr : StudioMoney.delta(delta)
    }

    private func swatch(_ name: String, color: Color, image: UIImage? = nil, on: Bool, round: Bool = false, width: CGFloat,
                        price: String? = nil, _ action: @escaping () -> Void) -> some View {
        let title = name.tr
        return Button(action: action) {
            VStack(spacing: 4) {
                StudioSwatchPicture(color: color, image: image, on: on, round: round)
                Text(title).font(.system(size: Self.labelSize(title, width: width), weight: .semibold))
                    .foregroundStyle(on ? Theme.accent : Theme.inkSecondary)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .top)
                if let price {
                    Text(price).maketFont(13, .bold, relativeTo: .footnote).monospacedDigit()
                        .foregroundStyle(on && !allRooms ? Theme.accent : Theme.muted)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(price.map { title + ", " + $0 } ?? title))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// Кегль подписи образца: 13 pt, а если самое длинное слово не влезает в ширину образца — меньше (не меньше 8,5),
    /// чтобы слова не рвались посередине («Микроцемент», «Состаренная доска»).
    private static func labelSize(_ title: String, width: CGFloat) -> CGFloat {
        let base: CGFloat = 13
        let font = UIFont.systemFont(ofSize: base, weight: .semibold)
        let room = max(20, width - 4)
        var size = base
        for word in title.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            let wide = (String(word) as NSString).size(withAttributes: [.font: font]).width
            if wide > room { size = min(size, max(8.5, (base * room / wide * 10).rounded(.down) / 10)) }
        }
        return size
    }
}

/// Картинка образца отделки: квадрат во всю ширину колонки (у краски — круг), рамка выбранного.
private struct StudioSwatchPicture: View {
    let color: Color
    let image: UIImage?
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
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { color }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
            .padding(4)
            .overlay(shape.strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 2.5))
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
                .maketFont(14, .bold, relativeTo: .subheadline)
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? Theme.onAccent : Theme.inkSecondary)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background {
                    if on {
                        MaketPlate().fill(Theme.fill)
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

// MARK: - Смета: кольцо, разбивка, PDF

struct StudioEstimatePanel: View {
    @EnvironmentObject private var store: AppStore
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
    /// Смета, пересчитанная после правки настроек цен (уровень, черновые, электрика…); nil — смета студии.
    @State private var live: StudioEstimate?
    /// «Добавить» у подсказок про окна и двери: список проёмов.
    @State private var openingsOpen = false
    /// «Срок ремонта по смете»: этапы по смете, сроки и .ics для календаря.
    @State private var scheduleOpen = false
    /// «Сравнить три варианта ↓» в «Как считаем»: раскрыть сравнение уровней внизу панели.
    @State private var compareRequest = 0

    /// Смета, которую показывает панель.
    private var estimate: StudioEstimate { live ?? studio.estimate }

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
        live = isObject ? StudioEstimate.make(roomInputs, options: store.studioEstimateOptions()) : nil
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    StudioPanelHeader(title: "Смета дизайна", subtitle: "Ориентир 2026 по ценам вашего региона", close: close)
                    StudioEstimateTotalCard(estimate: estimate, area: pricedArea)
                    if isObject { EstimatePriceSettingsCard(compare: compareAction(proxy)) } else { PriceRegionChip() }
                    StudioOpeningsEstimateCard(studio: studio)
                    if isObject { EstimateHintsCard(rooms: roomInputs, estimate: estimate, openings: { openingsOpen = true }) }
                    PillSegmented(selection: $split, segments: [PillSegment("Комнаты", value: Split.rooms), PillSegment("Этапы", value: Split.stages),
                                                                 PillSegment("Работы", value: Split.works), PillSegment("Закупка", value: Split.purchase)], style: .neutral)
                    list
                    if isObject && estimate.total > 0 {
                        TierCompareCard(rooms: roomInputs, expandRequest: compareRequest).id(Self.compareAnchor)
                    }
                    if canApplyToBudget {
                        Button { applyToBudget() } label: {
                            Label("Перенести в бюджет объекта", systemImage: "chart.bar.doc.horizontal").maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.accent)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.pressScale)
                    }
                    documentsBlock
                    let crew = StudioCrew.scopes(estimate, title: studio.title, place: crewPlace)
                    WhoToCallCard(scopes: crew, city: "", note: StudioCrew.note(crew))
                }
                .padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $proposalOpen) { ProposalExportSheet(result: proposalResult, key: proposalKey) }
        .sheet(isPresented: $scheduleOpen) {
            NavigationStack { WorkScheduleView(estimate: estimate, title: studio.title, savesSettings: isObject, showsClose: true) }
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
        .onAppear { if isObject { recompute() } }
        .onChange(of: studio.estimate) { _, _ in live = nil }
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

    /// Документы из сметы: главная кнопка PDF и под ней — что ещё можно получить, у каждого строка «что это».
    private var documentsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { Haptics.tap(); sendPDF() } label: {
                Label("Выгрузить смету PDF", systemImage: "arrow.down.doc").maketFont(16, .bold).foregroundStyle(Theme.onAccent)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: Theme.cardShadow, radius: 10, y: 6)
            }
            .buttonStyle(.pressScale)
            .maketDisabled(estimate.lines.isEmpty ? "Смета пока пустая: добавьте мебель или отделку в комнаты." : nil)
            if !estimate.lines.isEmpty { documentLinks }
            if let furniture {
                documentLink("Мебель к покупке", detail: "Список мебели дизайна с подобранными товарами", icon: "sofa") { furniture() }
            }
            if let market { marketLink(market) }
        }
    }

    /// Ссылка под кнопкой PDF: название и строка «что это». Строки — русские ключи.
    private func documentLink(_ title: String, detail: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.faint)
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
            documentLink("Коммерческое предложение", detail: "PDF для заказчика: цена, сроки, оплата и ваши данные — если вы мастер",
                         icon: "doc.text") { proposalOpen = true }
            if estimate.works > 0 {
                documentLink("Срок ремонта по смете", detail: "Этапы и даты, можно добавить в календарь", icon: "calendar") { scheduleOpen = true }
            }
        }
    }

    /// Смета дизайна как документ для КП: разделы по видам работ, строки по комнатам.
    private var proposalResult: DocEstimateResult {
        estimate.proposal(title: studio.title, city: store.projectCity,
                          rooms: studio.rooms.map { (plan: $0.plan, proposal: $0.proposal?.placed(in: $0.plan)) })
    }

    /// Имя черновика предложения: вся квартира — объект, одна комната — комната.
    private var proposalKey: String {
        if isObject, let id = store.activeProjectID { return ProposalDraftStore.object(id) }
        return studio.rooms.first.map { ProposalDraftStore.room($0.plan.id) } ?? studio.title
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
    private func applyToBudget() {
        let count = store.applyStudioEstimateToBudget(estimate)
        guard count > 0 else { return }
        Haptics.success()
        studio.toast = String(format: "Бюджет обновлён, статей: %lld".tr, count)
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
            return e.byRoom().map { room in
                let roomLines = e.lines.filter { $0.roomID == room.roomID }
                let works = roomLines.reduce(0) { $0 + $1.labor }
                let materials = roomLines.reduce(0) { $0 + $1.material }
                let furniture = roomLines.reduce(0) { $0 + $1.furniture }
                // Строки на весь объект: щит, коллектор, подъём материалов, вывоз мусора, уборка.
                if room.roomID == StudioEstimate.objectRoomID {
                    return Row(id: room.roomID.uuidString, icon: "building.2.fill", palette: .slate, title: StudioEstimate.objectRoomName.tr,
                               detail: String(format: "%lld поз.".tr, roomLines.count), total: room.total,
                               materials: materials, works: works, furniture: furniture, lines: roomLines)
                }
                let studioRoom = studio.rooms.first { $0.id == room.roomID }
                let kind = studioRoom.map { RoomKind.detect(plan: $0.plan, proposal: $0.proposal) } ?? .other
                let count = roomLines.filter { $0.group == "Мебель" }.count
                let area = studioRoom.map { StudioArea.text($0.plan) } ?? StudioNumber.area(0)
                let net = studioRoom?.plan.netFloorArea ?? 0
                // ₽ работ за м² пола — так сравнивают бригады; иначе — что в смете комнаты.
                let tail = works > 0 && net >= 1
                    ? String(format: "работы ≈ %@ за м²".tr, StudioMoney.full((works / net / 10).rounded() * 10))
                    : StudioItemsText.count(count)
                return Row(id: room.roomID.uuidString, icon: StudioPalette.icon(kind), palette: StudioPalette.room(kind), title: room.name.tr,
                           detail: area + " · " + tail, total: room.total, materials: materials, works: works, furniture: furniture, lines: roomLines)
            }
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
                    : StudioNumber.decimal(line.quantity * (line.group == "Полы" || line.group == "Стены" ? StudioEstimate.waste : 1), digits: 1) + " " + line.unit.tr
                // Мебель с выбранным товаром — по цене товара.
                let chosen: String = (line.group == "Мебель" && line.source == .user) ? " · " + "цена товара".tr : ""
                return Row(id: line.id, icon: line.group == "Мебель" ? "shippingbox.fill" : "cart.fill", palette: line.group == "Мебель" ? .orange : .green,
                           title: line.title.tr, detail: line.room.tr + " · " + qty + chosen, total: line.material + line.furniture)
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
                    Text(row.title).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(row.detail).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    StudioSplitBar(materials: row.materials, works: row.works, furniture: row.furniture, total: row.total, top: top)
                }
                Text(StudioMoney.full(row.total)).maketFont(15, .heavy, relativeTo: .subheadline).foregroundStyle(Theme.ink).monospacedDigit().lineLimit(1)
                if expandable {
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.faint)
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
            if open { StudioEstimateLinesList(lines: row.lines, showRoom: split == .works || split == .stages).padding(.leading, 52) }
        }
        .padding(.vertical, 10).padding(.horizontal, 14)
    }
}

/// Итог сметы: кольцо (материалы, работы, мебель), суммы и «≈ … за м²».
struct StudioEstimateTotalCard: View {
    let estimate: StudioEstimate
    /// Чистая площадь комнат в смете, м² (0 — не показываем цену за м²).
    let area: Double

    var body: some View {
        let e = estimate
        let parts: [(String, Double, Color)] = [("Материалы", e.materials, StudioSplitBar.materialsColor),
                                               ("Работы", e.works, StudioSplitBar.worksColor),
                                               ("Мебель", e.furniture, StudioSplitBar.furnitureColor)]
        let total = max(1, e.total)
        return VStack(alignment: .leading, spacing: 12) {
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
                        Text(StudioMoney.shortNumber(e.total)).maketFont(20, .heavy, relativeTo: .title3).foregroundStyle(Theme.ink)
                            .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).contentTransition(.numericText(value: e.total))
                        // Под числом — валюта из настроек денег: «рублей» у рубля, иначе знак («$», «€»).
                        Text(StudioMoney.currencyCaption).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 22)
                }
                .frame(width: 136, height: 136)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Итого"))
                .accessibilityValue(Text(StudioMoney.full(e.total)))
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
                Text(String(format: "≈ %@ за м²".tr, StudioMoney.full(((e.materials + e.works) / area / 10).rounded() * 10)) + " · " + "без мебели".tr)
                    .maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary).monospacedDigit()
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
        .sheet(item: $editing) { rate in WorkRateEditor(rate: rate, factor: store.objectLaborFactor) }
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
                Text(line.title.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2)
                Text(detail(line)).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(line.source == .user ? Theme.accent : Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(StudioMoney.full(line.total)).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary).monospacedDigit()
                if editable != nil {
                    Text("своя цена ›").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.accent).lineLimit(1)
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
        var parts = [StudioNumber.decimal(line.quantity, digits: digits) + " " + line.unit.tr]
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
            ScopeLine(name: line.group.tr + ": " + line.title.tr + " (" + line.room.tr + ")", quantity: (line.quantity * 10).rounded() / 10, unit: line.unit)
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

    private var settings: ObjectPriceSettings { store.objectPriceSettings }

    private func toggle(_ key: WritableKeyPath<ObjectPriceSettings, Bool?>) -> Binding<Bool> {
        Binding(get: { store.objectPriceSettings[keyPath: key] ?? false },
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
                Text("Сравнить три варианта ↓").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.accent)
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
            Text("Как считаем").maketFont(15, .bold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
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
                ForEach(DebrisTransport.allCases) { item in Text(item.title.tr).tag(item) }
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
    static func transportNote(_ transport: DebrisTransport) -> String {
        switch transport {
        case .container: return String(format: "Большой контейнер у дома, около %lld мешков за раз".tr, transport.bagsPerTrip)
        case .gazelle: return String(format: "Машина по рейсам, около %lld мешков за рейс".tr, transport.bagsPerTrip)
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

    var body: some View {
        let hints = store.activeProjectID == nil ? [] : store.estimateHints(rooms, estimate: estimate)
        if !hints.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label("Проверка сметы", systemImage: "checklist").maketFont(15, .bold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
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
                                Button { add(hint) } label: { Text("Добавить").maketFont(13, .semibold, relativeTo: .footnote) }
                                    .buttonStyle(.borderedProminent).tint(Theme.fill).foregroundStyle(Theme.onAccent).controlSize(.small)
                                    .accessibilityLabel(Text(String(format: "Добавить: %@".tr, hint.title.tr)))
                            }
                            Button { Haptics.tap(); store.dismissEstimateHint(hint) } label: { Text("Не нужно").maketFont(13, .semibold, relativeTo: .footnote) }
                                .buttonStyle(.bordered).tint(Theme.inkSecondary).controlSize(.small)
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

/// «Сравнить варианты»: Эконом, Стандарт и Премиум сразу — итог, работы, материалы, ₽/м², срок; «Выбрать этот вариант».
struct TierCompareCard: View {
    @EnvironmentObject private var store: AppStore
    let rooms: [(plan: FloorPlan, proposal: DesignProposal?)]
    /// Растёт, когда «Сравнить три варианта ↓» просит раскрыть карточку.
    var expandRequest: Int = 0
    /// На своей странице («Смета» → «Сравнить варианты») — сразу раскрыта.
    var startsOpen = false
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
                    Label("Сравнить варианты", systemImage: "square.split.3x1").maketFont(15, .bold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.faint)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Эконом, Стандарт и Премиум"))
            if open {
                ForEach(tiers) { item in row(item) }
                Text(String(format: "Ориентир 2026: работы ×0,8 / ×1 / ×1,35, материалы классом ниже или выше выбранных в дизайне. Срок — для бригады из %lld чел.".tr,
                            store.objectPriceSettings.crew))
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
        .onAppear { if startsOpen, !open { recompute(); open = true } }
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
                Text("Выбрать этот вариант").maketFont(13, .semibold, relativeTo: .footnote)
            }
            .buttonStyle(.bordered).tint(Theme.accent).controlSize(.small)
            .accessibilityLabel(Text(String(format: "Выбрать вариант «%@»".tr, item.tier.title.tr)))
        }
        if item.works > 0 {
            Button { Haptics.tap(); scheduleTier = item } label: {
                Label("Срок ремонта по смете", systemImage: "calendar").maketFont(13, .semibold, relativeTo: .footnote)
            }
            .buttonStyle(.bordered).tint(Theme.inkSecondary).controlSize(.small)
            .accessibilityLabel(Text(String(format: "Срок ремонта по смете: %@".tr, item.tier.title.tr)))
        }
    }

    @ViewBuilder private func row(_ item: TierSummary) -> some View {
        let chosen = store.objectPriceSettings.tier == item.tier
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.tier.title.tr).maketFont(15, .bold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                if chosen {
                    Text("выбрано").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.accentTint, in: MaketPlate())
                }
                Spacer()
                Text(StudioMoney.full(item.total)).maketFont(15, .heavy, relativeTo: .subheadline).foregroundStyle(Theme.ink).monospacedDigit()
            }
            Text(String(format: "работы %@ · материалы и мебель %@".tr, StudioMoney.full(item.works), StudioMoney.full(item.materials)))
                .font(.footnote).foregroundStyle(Theme.inkSecondary).monospacedDigit()
            if item.perM2 > 0 {
                Text(String(format: "≈ %@ за м²".tr, StudioMoney.full((item.perM2 / 10).rounded() * 10)) + " · " + String(format: "≈ %lld нед.".tr, item.weeks))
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

/// Итоги сметы объекта «По комнатам | По этапам»: полоса работы / материалы, сумма и ₽ работ за м²; касание раскрывает строки.
struct EstimateBreakdownCard: View {
    let estimate: StudioEstimate
    let plans: [FloorPlan]
    enum Mode: Hashable { case rooms, stages }
    @State private var mode: Mode = .rooms
    @State private var expanded: Set<String> = []

    private struct Item: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let materials: Double
        let works: Double
        let furniture: Double
        let lines: [StudioEstimate.Line]
        var total: Double { materials + works + furniture }
    }

    private var items: [Item] {
        let breakdown = EstimateBreakdown.make(estimate, plans: plans)
        switch mode {
        case .rooms:
            return breakdown.rooms.map { room in
                let object = room.id == StudioEstimate.objectRoomID
                var detail = object ? "щит, подъём, вывоз мусора".tr : StudioNumber.area(room.netArea)
                if room.worksPerM2 > 0 { detail += " · " + String(format: "работы ≈ %@ за м²".tr, StudioMoney.full((room.worksPerM2 / 10).rounded() * 10)) }
                return Item(id: room.id.uuidString, icon: object ? "building.2" : "square.dashed", title: room.name.tr, detail: detail,
                            materials: room.materials, works: room.works, furniture: room.furniture,
                            lines: estimate.lines.filter { $0.roomID == room.id })
            }
        case .stages:
            return breakdown.stages.map { stage in
                Item(id: stage.id, icon: stage.stage.icon, title: stage.stage.title.tr, detail: String(format: "%lld поз.".tr, stage.lines.count),
                     materials: stage.materials, works: stage.works, furniture: stage.furniture, lines: stage.lines)
            }
        }
    }

    var body: some View {
        let list = items
        let top = max(1, list.map(\.total).max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            PillSegmented(selection: $mode, segments: [PillSegment("По комнатам", value: Mode.rooms), PillSegment("По этапам", value: Mode.stages)], style: .neutral)
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                    let open = expanded.contains(item.id)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent).frame(width: 26)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(1)
                                Text(item.detail).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1)
                                StudioSplitBar(materials: item.materials, works: item.works, furniture: item.furniture, total: item.total, top: top)
                            }
                            Text(StudioMoney.full(item.total)).maketFont(15, .heavy, relativeTo: .subheadline).foregroundStyle(Theme.ink).monospacedDigit().lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.faint)
                                .rotationEffect(.degrees(open ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.selection()
                            withAnimation(.snappy) { if open { expanded.remove(item.id) } else { expanded.insert(item.id) } }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityValue(Text(String(format: "работы %@, материалы %@".tr, StudioMoney.full(item.works), StudioMoney.full(item.materials + item.furniture))))
                        .accessibilityHint(Text((open ? "Свернуть позиции" : "Показать позиции").tr))
                        if open { StudioEstimateLinesList(lines: item.lines, showRoom: mode == .stages).padding(.leading, 38) }
                    }
                    .padding(.vertical, 10).padding(.horizontal, 14)
                    if index < list.count - 1 { Divider().padding(.leading, 52) }
                }
                if list.isEmpty {
                    Text("Подберите отделку в студии — здесь появятся итоги по комнатам и этапам.").maketFont(14, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center).padding(24)
                }
            }
            .softCard(radius: 22)
        }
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
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.faint)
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
                    Text("Окна и двери не в смете").maketFont(15, .bold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                    Text(String(format: "Без типа: окна — %lld, двери — %lld".tr, tally.untypedWindows, tally.untypedDoors))
                        .maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                }
            }
            Text("Тип меняет цену в разы. Выберите тип или посчитайте типовые: ПВХ с двухкамерным стеклопакетом, межкомнатные двери из экошпона.")
                .maketFont(13, .regular, relativeTo: .footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { Haptics.tap(); showList = true } label: {
                    Text("Выбрать тип").maketFont(14, .bold, relativeTo: .subheadline).foregroundStyle(Theme.onAccent)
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

// MARK: - О проекте

struct StudioInfoPanel: View {
    @ObservedObject var studio: ProStudioController
    let canRename: Bool
    let rename: () -> Void
    let close: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StudioPanelHeader(title: "О проекте", subtitle: studio.title, close: close)
                VStack(spacing: 0) {
                    row("Помещений", String(studio.plans.count))
                    row("Площадь", StudioNumber.area(studio.plans.reduce(0) { $0 + $1.netFloorArea }))
                    if studio.levels.count > 1 { row("Этажей", String(studio.levels.count)) }
                    row("Потолки", ceilings)
                    row("Источник", sources)
                    if let date = lastEdit { row("Изменён", date.formatted(date: .abbreviated, time: .shortened)) }
                    row("Смета, ориентир", StudioMoney.full(studio.estimate.total))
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
            Text(title.tr).maketFont(14, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(value).maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(1).monospacedDigit()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}

// MARK: - Подсказки первого входа: подсветка цели и карточка

/// Цели подсказок: 0 — холст/предмет, 1 — нижний лист с вкладками, 2 — рельс справа (2D/3D), 3 — «Скажите, что сделать».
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
    let targets: [Int: Anchor<CGRect>]
    /// Точка над выбранным предметом от холста (шаг 1), если есть.
    let anchor: CGPoint?
    let finish: () -> Void

    private struct Step { let title: String; let body: String; let icon: String }
    private static let steps = [
        Step(title: "Нажмите на предмет",
             body: "Над предметом — кнопки: «Повернуть», «Копия», «Зеркально», «Удалить». «Изменить» — размер, цвет и замена. Цена сразу попадёт в смету.",
             icon: "hand.point.up.left.fill"),
        Step(title: "Вкладки внизу",
             body: "Комнаты, стены и проёмы, мебель, отделка, поиск. Потяните лист вверх — увидите больше. Коснитесь предмета в каталоге — он встанет в центр комнаты.",
             icon: "rectangle.bottomthird.inset.filled"),
        Step(title: "Справа — главное",
             body: "«Дизайн», «Рендер», «Прогулка», этажи, «Смета», «Выгрузка» чертежей и файлов, «Ещё». 2D и 3D — переключатель вверху. В 3D разведите пальцы — камера опустится к глазам.",
             icon: "sidebar.right"),
        Step(title: "Скажите, что сделать",
             body: "Нажмите на светящийся шар вверху и скажите: «поставь диван у окна», «покрась стены в белый». Всё сохраняется само.",
             icon: "mic.fill"),
    ]

    var body: some View {
        GeometryReader { geo in
            let index = min(max(0, step ?? 0), Self.steps.count - 1)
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
                    .padding(.horizontal, 22)
                    .padding(.bottom, 118)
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
        // Капсула голоса — сверху посередине, даже если экран её не отметил.
        if index == 3 { return CGPoint(x: geo.size.width * 0.45, y: max(34, geo.safeAreaInsets.top + 26)) }
        return CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.42)
    }

    private func card(_ index: Int) -> some View {
        let item = Self.steps[index]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(item.icon, palette: .green, size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.title.tr).maketFont(20, .bold, relativeTo: .title3).foregroundStyle(Theme.ink)
                        Spacer(minLength: 4)
                        Text(String(format: "%lld из %lld".tr, index + 1, Self.steps.count)).maketFont(13, .bold, relativeTo: .footnote).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Theme.accentTint, in: MaketPlate())
                    }
                    Text(item.body.tr).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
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
                HStack(spacing: 5) {
                    ForEach(0..<Self.steps.count, id: \.self) { i in
                        MaketPlate().fill(i == index ? Theme.fill : Theme.panelRaised).frame(width: i == index ? 18 : 7, height: 7)
                    }
                }
                Spacer()
                Button("Пропустить") { finish() }.maketFont(14, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                Button { next() } label: {
                    Text((index == Self.steps.count - 1 ? "Понятно" : "Дальше").tr).maketFont(15, .bold, relativeTo: .subheadline).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 20).frame(height: 42).background(Theme.accentGradient, in: MaketPlate())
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
            Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func next() {
        Haptics.tap()
        let index = (step ?? 0) + 1
        withAnimation(.easeInOut(duration: 0.25)) {
            if index >= Self.steps.count { finish() } else { step = index }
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
        let first = demo.plans.first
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

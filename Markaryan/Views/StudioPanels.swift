import SwiftUI
import SceneKit

// MARK: - Студия: панели, инспектор, свет, ракурсы, подсказки, демо (STUDIO_PLAN.md §2.5–2.14)
// Светлое стекло везде. Каждый кусок — отдельная структура с явными параметрами: тело ProStudioView остаётся маленьким.

/// Демо‑проект студии «Дом в соснах»: план, дом снаружи и название.
@MainActor enum StudioDemo {
    static func project() -> (plans: [FloorPlan], house: HouseResult?, title: String) {
        return (DemoContent.villa().rooms, nil, "Дом в соснах")
    }
}

/// Суммы для студии: «1,25 млн», «54 900 ₽».
enum StudioMoney {
    static func short(_ value: Double) -> String {
        if value >= 1_000_000 {
            let millions = ProStudioController.metres(value / 1_000_000, digits: value >= 10_000_000 ? 1 : 2)
            return String(format: "%@ млн".tr, millions)
        }
        return CalculationEngine.money(value)
    }

    static func full(_ value: Double) -> String { CalculationEngine.money(value) }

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
                Text(title.tr).font(.system(size: 24, weight: .heavy)).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                if let subtitle { Text(subtitle.tr).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer(minLength: 8)
            if let close {
                Button { Haptics.tap(); close() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 34, height: 34).background(Theme.panelRaised, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Закрыть"))
            }
        }
    }
}

/// Чип выбора внутри панелей: серый, выбранный — тёмная заливка с белым текстом.
struct StudioChip: View {
    let title: String
    var icon: String? = nil
    var selected = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
                Text(title.tr).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(selected ? Color.white : Theme.ink)
            .padding(.horizontal, 13).frame(height: 34)
            .background(selected ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Тост под строкой режимов: стеклянная капсула, касание прячет.
struct StudioToastView: View {
    let text: String
    let hide: () -> Void

    var body: some View {
        Button(action: hide) {
            Text(text.tr).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center).lineLimit(3)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .glassSurface(in: Capsule())
        }
        .buttonStyle(.plain)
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
                Text(title.tr).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 4)
                Text(Self.clock(hour)).font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(Theme.accent)
            }
            GeometryReader { geo in
                let width = max(1, geo.size.width - 18)
                let t = (hour - range.lowerBound) / (range.upperBound - range.lowerBound)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(stops: [.init(color: Color(red: 1, green: 0.72, blue: 0.42), location: 0),
                                                     .init(color: Color(red: 1, green: 0.906, blue: 0.639), location: 0.45),
                                                     .init(color: Color(red: 0.557, green: 0.773, blue: 1), location: 0.75),
                                                     .init(color: Color(red: 0.357, green: 0.373, blue: 0.78), location: 1)],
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
            // Дом в несколько этажей: весь дом целиком — снаружи и в разрезе.
            if studio.levels.count > 1 {
                chip(studio.setting.kind.wholeTitle, studio.setting.kind.symbolFill, on: false) { studio.enterHouse(.outside) }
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
                VStack(spacing: 4) {
                    ForEach(ProStudioController.MeasureKind.allCases) { kind in
                        Button { Haptics.selection(); studio.measureKind = kind } label: {
                            Text(kind.title.tr).font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(studio.measureKind == kind ? Theme.accent : Theme.inkSecondary)
                                .frame(maxWidth: .infinity, minHeight: 28)
                                .background(studio.measureKind == kind ? Theme.accentTint : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .frame(width: 104)
                .glassCard(radius: 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func chip(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { action() } } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(title.tr).font(.system(size: 12.5, weight: .bold)).lineLimit(1)
            }
            .foregroundStyle(on ? Color.white : Theme.ink)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background {
                if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.ink) }
            }
            .glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Мини‑план под карточкой света

struct StudioMiniPlan: View {
    @ObservedObject var studio: ProStudioController
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text((studio.rooms.count > 1 ? "ПЛАН ЭТАЖА" : "ПЛАН КОМНАТЫ").tr).font(.system(size: 9, weight: .heavy)).tracking(0.8).foregroundStyle(Theme.muted)
                Canvas { context, size in draw(context, size: size) }
                    .frame(width: 126, height: 74)
            }
            .padding(10)
            .glassCard(radius: 16)
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(Text("2D"))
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
            context.fill(path, with: .color(index == studio.focus ? Theme.accent.opacity(0.22) : Color.white.opacity(0.7)))
            context.stroke(path, with: .color(Theme.ink.opacity(0.85)), lineWidth: 1.2)
        }
    }
}

// MARK: - Инспектор выбранного предмета (2D и 3D)

struct StudioInspector: View {
    @ObservedObject var studio: ProStudioController
    /// «Точно…» — лист с размерами.
    let exact: () -> Void
    /// «В 3D» (в 2D) или «На плане» (в 3D).
    let switchView: () -> Void

    var body: some View {
        if let item = studio.selectedItem, let s = studio.selection {
            VStack(alignment: .leading, spacing: 10) {
                header(item)
                if studio.inspectorExpanded { sizeEditor(item) }
                if item.asset == nil { swatches(item) }
                if let issue = studio.issues[s.room]?.first(where: { $0.items.contains(s.item) }) {
                    Label(issue.message.tr, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.danger).lineLimit(2)
                }
                actions
            }
            .padding(EdgeInsets(top: 10, leading: 10, bottom: 12, trailing: 12))
            .glassCard(radius: 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func header(_ item: DesignFurniture) -> some View {
        HStack(spacing: 10) {
            thumbnail(item)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name.tr).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Button { Haptics.tap(); withAnimation(.snappy) { studio.inspectorExpanded.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text(sizeLine(item)).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                        Image(systemName: studio.inspectorExpanded ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Размеры"))
            }
            Spacer(minLength: 6)
            let price = StudioPriceBook.furniture(item)
            VStack(alignment: .trailing, spacing: 1) {
                Text(price > 0 ? StudioMoney.full(price) : "цена —".tr).font(.system(size: 16, weight: .heavy)).tracking(-0.3)
                    .foregroundStyle(price > 0 ? Theme.accent : Theme.muted).monospacedDigit().lineLimit(1)
                Text("в смете").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
            }
        }
    }

    private func sizeLine(_ item: DesignFurniture) -> String {
        let cm = { (v: Double) in String(Int((v * 100).rounded())) }
        var line = cm(item.width) + " × " + cm(item.depth) + " × " + cm(item.estimatedHeight) + " " + "см".tr
        if let id = item.material, let material = FurnitureMaterialCatalog.all.first(where: { $0.id == id }) { line += " · " + material.name.tr }
        return line
    }

    @ViewBuilder private func thumbnail(_ item: DesignFurniture) -> some View {
        if let key = item.photo, let image = UIImage(contentsOfFile: FurniturePhotos.folder.appendingPathComponent(key + ".jpg").path) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        } else if let key = item.asset, let image = ImportedModels.thumbnail(key) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 58, height: 58)
                .background(Color(red: 0.953, green: 0.957, blue: 0.965))
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        } else {
            GradientIconTile(ProStudioView.icon(item.kind, name: item.name), palette: .slate, size: 58)
        }
    }

    private func sizeEditor(_ item: DesignFurniture) -> some View {
        HStack(spacing: 8) {
            field("Ш", item.width) { studio.resizeSelected(width: $0, depth: item.depth, height: item.estimatedHeight) }
            field("Г", item.depth) { studio.resizeSelected(width: item.width, depth: $0, height: item.estimatedHeight) }
            field("В", item.estimatedHeight) { studio.resizeSelected(width: item.width, depth: item.depth, height: $0) }
            Button { Haptics.tap(); exact() } label: {
                Text("Точно…").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
        }
    }

    private func field(_ title: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        let clamp = { (v: Double) in (max(0.05, min(6, v)) * 100).rounded() / 100 }
        return VStack(spacing: 3) {
            Text(title.tr + ", " + "см".tr).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted)
            HStack(spacing: 2) {
                Button { Haptics.selection(); set(clamp(value - 0.05)) } label: { Image(systemName: "minus").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 26).tapArea(9, .vertical) }
                Text(String(Int((value * 100).rounded()))).font(.system(size: 13, weight: .bold)).monospacedDigit().frame(minWidth: 30)
                Button { Haptics.selection(); set(clamp(value + 0.05)) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 26).tapArea(9, .vertical) }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.ink)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityElement(children: .combine)
    }

    private func swatches(_ item: DesignFurniture) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(FurnitureEditorView.colors.prefix(5)), id: \.0) { hex, name in
                Button { Haptics.selection(); studio.colorSelected(hex) } label: {
                    Circle().fill(Color(hex: hex) ?? .gray).frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                        .padding(3)
                        .overlay(Circle().strokeBorder(item.color == hex ? Theme.accent : Color.clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(name.tr))
            }
            Menu {
                ForEach(Array(FurnitureEditorView.colors.dropFirst(5)), id: \.0) { hex, name in
                    Button(name.tr) { studio.colorSelected(hex) }
                }
                Divider()
                ForEach(FurnitureMaterialCatalog.all) { material in
                    Button(material.name.tr) { studio.materialSelected(material.id) }
                }
            } label: {
                Text(String(format: "+ %lld материалов".tr, FurnitureMaterialCatalog.all.count + max(0, FurnitureEditorView.colors.count - 5)))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Theme.accentTint, in: Capsule())
            }
            Spacer(minLength: 0)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            action("Повернуть", "rotate.right") { studio.rotateSelected() }
            action("Копия", "plus.square.on.square") { studio.duplicateSelected() }
            action(studio.mode == .plan ? "В 3D" : "На плане", studio.mode == .plan ? "cube" : "square.grid.2x2", accent: true) { switchView() }
            action("Удалить", "trash", danger: true) { studio.deleteSelected() }
        }
    }

    private func action(_ title: String, _ icon: String, accent: Bool = false, danger: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); withAnimation(.snappy) { run() } } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title.tr).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(danger ? Theme.danger : (accent ? Theme.accent : Theme.inkSecondary))
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(accent ? Theme.accentTint : Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressScale)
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
                .font(.system(size: 15)).foregroundStyle(Theme.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }.buttonStyle(.plain)
                    .accessibilityLabel(Text("Очистить"))
            }
        }
        .padding(.horizontal, 12).frame(height: 42)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        switch top {
        case .furniture:
            roomTiles
            let list = entries(currentTile)
            if currentTile == .mine {
                Text("Мои 3D").font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.ink)
                mine
            } else {
                Text(currentTile.title.tr + " · " + String(format: "%lld предметов".tr, list.count)).font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.ink)
                grid(list)
            }
        case .openings:
            Text("Окна и двери").font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.ink)
            openingTiles(Self.openings)
        case .build:
            Text("Стройка").font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.ink)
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
                            Text(item.title.tr).font(.system(size: 11, weight: .bold)).foregroundStyle(currentTile == item ? Theme.accent : Theme.inkSecondary).lineLimit(1)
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
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.953, green: 0.957, blue: 0.965))
                    Image(systemName: ProStudioView.icon(entry.kind, name: entry.name)).font(.system(size: 34, weight: .regular)).foregroundStyle(Theme.inkSecondary)
                }
                .aspectRatio(1, contentMode: .fit)
                .wowFlySource(entry.name)
                .overlay(alignment: .topLeading) {
                    Text("3D").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(Theme.inkSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(Color.white.opacity(0.9), in: Capsule()).padding(7)
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .heavy)).foregroundStyle(Color.white)
                        .frame(width: 26, height: 26).background(Theme.accentGradient, in: Circle())
                        .shadow(color: Theme.accent.opacity(0.4), radius: 4, y: 2).padding(7)
                }
                Text(entry.name.tr).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(Self.sizeLabel(entry.width, entry.depth))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
                let price = StudioPriceBook.furniture(entry.item)
                if price > 0 { Text("≈ " + StudioMoney.full(price)).font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.ink).monospacedDigit().lineLimit(1) }
            }
        }
        .buttonStyle(.pressScale)
        .draggable(entry.name)
        .accessibilityHint(Text("Добавить"))
    }

    private static func sizeLabel(_ width: Double, _ depth: Double) -> String {
        let w = Int((width * 100).rounded())
        let d = Int((depth * 100).rounded())
        return "\(w) × \(d) " + "см".tr
    }

    private var mine: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
            actionCard("Из файла", "doc.badge.plus", fromFile)
            actionCard("По фото", "camera.viewfinder", fromPhoto)
            ForEach(library) { meta in
                Button { Haptics.success(); addModel(meta) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: 0.953, green: 0.957, blue: 0.965))
                            if let thumb = ImportedModels.thumbnail(meta.key) { Image(uiImage: thumb).resizable().scaledToFit().padding(8) } else { Image(systemName: "cube").font(.system(size: 30)).foregroundStyle(Theme.inkSecondary) }
                        }
                        .aspectRatio(1, contentMode: .fit)
                        Text(meta.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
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
                Text(title.tr).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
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
        OpeningTile(title: "Окно в пол 90×220", icon: "window.vertical.open",
                    spec: PlanEditor.OpeningSpec(kind: .window, wall: 0, from: 0, width: 0.9, height: 2.2, sill: 0.05)),
        OpeningTile(title: "Дверь 80×210", icon: "door.left.hand.closed", spec: .door(wall: 0, from: 0)),
        OpeningTile(title: "Двустворчатая 140×210", icon: "door.french.closed",
                    spec: PlanEditor.OpeningSpec(kind: .door, wall: 0, from: 0, width: 1.4, height: 2.1, sill: 0)),
        OpeningTile(title: "Проём 90×210", icon: "rectangle.portrait",
                    spec: PlanEditor.OpeningSpec(kind: .opening, wall: 0, from: 0, width: 0.9, height: 2.1, sill: 0)),
        OpeningTile(title: "Балконная дверь 70×220", icon: "door.sliding.right.hand.closed",
                    spec: PlanEditor.OpeningSpec(kind: .door, wall: 0, from: 0, width: 0.7, height: 2.2, sill: 0)),
    ]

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
                Text(title.tr).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .padding(.horizontal, 4)
            .background(Color(red: 0.953, green: 0.957, blue: 0.965), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.pressScale)
    }

    @ViewBuilder private var searchResults: some View {
        let q = query.lowercased()
        let found = FurnitureCatalog.all.filter { $0.name.lowercased().contains(q) || $0.name.tr.lowercased().contains(q) }
        let openings = Self.openings.filter { $0.title.lowercased().contains(q) || $0.title.tr.lowercased().contains(q) }
        let floors = FinishCatalog.floors.filter { $0.name.lowercased().contains(q) || $0.name.tr.lowercased().contains(q) }
        if found.isEmpty && openings.isEmpty && floors.isEmpty {
            Text("Ничего не нашли — попробуйте «стол» или «окно»").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity).padding(.top, 30)
        } else {
            if !found.isEmpty { grid(found) }
            if !openings.isEmpty { openingTiles(openings) }
            if !floors.isEmpty {
                Text("Отделка").font(.system(size: 17, weight: .heavy)).foregroundStyle(Theme.ink)
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
                    ForEach(floors) { floor in
                        Button { Haptics.success(); studio.setFloor(floor); studio.toast = "Пол".tr + ": " + floor.name.tr } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Group {
                                    if let image = ProStudioView.floorImage(floor) { Image(uiImage: image).resizable().scaledToFill() } else { Color.gray.opacity(0.3) }
                                }
                                .aspectRatio(1, contentMode: .fill)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                Text(floor.name.tr).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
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
    @State private var allRooms = false

    private static let columns = Array(repeating: GridItem(.fixed(64), spacing: 12), count: 4)

    private var room: StudioRoom? { studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StudioPanelHeader(title: "Отделка" + (allRooms ? "" : (room.map { " · " + $0.plan.name.tr } ?? "")), close: close)
            roomChips
            PillSegmented(selection: $studio.finishSurface, segments: [
                PillSegment("Пол", value: AssistantSurface.floor), PillSegment("Стены", value: AssistantSurface.walls),
                PillSegment("Потолок", value: AssistantSurface.ceiling), PillSegment("Плинтус", value: AssistantSurface.skirting),
            ], style: .neutral)
            if let room { Text(priceLine(room)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkSecondary).monospacedDigit() }
            ScrollView {
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) { swatches }
                    .padding(.vertical, 4)
            }
            Toggle(isOn: $studio.brush) {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Кисть").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        Text("Коснитесь пола или стены в 3D, комнаты — на плане").font(.system(size: 12)).foregroundStyle(Theme.muted)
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

    private func priceLine(_ room: StudioRoom) -> String {
        let s = RoomMaterials.surfaces(room.plan)
        let p = room.proposal
        switch studio.finishSurface {
        case .floor:
            let price = StudioPriceBook.floor(p?.floor.pattern)
            return "Пол".tr + " " + ProStudioController.metres(s.floor, digits: 1) + " м² · ≈ " + StudioMoney.full(s.floor * (price.material * StudioEstimate.waste + price.labor)) + " " + "с работой".tr
        case .walls:
            let price = StudioPriceBook.walls(pattern: p?.walls.pattern)
            return "Стены".tr + " " + ProStudioController.metres(s.wallsNet, digits: 1) + " м² · ≈ " + StudioMoney.full(s.wallsNet * (price.material * StudioEstimate.waste + price.labor)) + " " + "с работой".tr
        case .ceiling:
            return "Потолок".tr + " " + ProStudioController.metres(s.ceiling, digits: 1) + " м² · ≈ " + StudioMoney.full(s.ceiling * StudioPriceBook.ceiling.total) + " " + "с работой".tr
        case .skirting:
            let run = max(0, s.perimeter - s.doorsWidth)
            return "Плинтус".tr + " " + ProStudioController.metres(run, digits: 1) + " м · ≈ " + StudioMoney.full(run * StudioPriceBook.skirting.total) + " " + "с работой".tr
        }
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
            ForEach(FinishCatalog.floors) { item in
                swatch(item.name, color: Color(hex: FinishNames.floors[item.id]?.hex ?? "#999999") ?? .gray, image: ProStudioView.floorImage(item),
                       on: p?.floor.pattern == item.id) { apply { studio.setFloor(item, room: $0) } }
            }
        case .walls:
            ForEach(FinishCatalog.walls) { item in
                swatch(item.name, color: item.color, on: p?.walls.color == item.hex && (p?.walls.pattern ?? "").isEmpty, round: true) { apply { studio.setWallPaint(item, room: $0) } }
            }
            ForEach(WallFinishCatalog.all) { item in
                swatch(item.name, color: Color(hex: item.hex) ?? .gray, image: ProStudioView.wallTexture(item), on: p?.walls.pattern == item.id) { apply { studio.setWallPattern(item, room: $0) } }
            }
        case .ceiling:
            ForEach(FinishCatalog.ceilings) { item in
                swatch(item.name, color: item.color, on: p?.ceiling.color == item.hex, round: true) { apply { studio.setCeiling(item, room: $0) } }
            }
        case .skirting:
            ForEach(ProStudioView.skirtings, id: \.0) { hex, name in
                swatch(name, color: Color(hex: hex) ?? .white, on: (p?.skirting ?? "#F4F4F2") == hex, round: true) { apply { studio.setSkirting(hex, room: $0) } }
            }
        }
    }

    private func swatch(_ name: String, color: Color, image: UIImage? = nil, on: Bool, round: Bool = false, _ action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: round ? 32 : 16, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    if let image { Image(uiImage: image).resizable().scaledToFill() } else { color }
                }
                .frame(width: 64, height: 64)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
                .overlay(shape.inset(by: -4).strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 2.5))
                Text(name.tr).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(on ? Theme.accent : Theme.inkSecondary)
                    .lineLimit(2).multilineTextAlignment(.center).frame(width: 70, height: 26, alignment: .top)
            }
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(Text(name.tr))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Смета: кольцо, разбивка, PDF

struct StudioEstimatePanel: View {
    @ObservedObject var studio: ProStudioController
    let sendPDF: () -> Void
    /// Точная смета по ценам магазинов для комнаты в фокусе (nil — у комнаты нет дизайна).
    let market: (() -> Void)?
    let close: (() -> Void)?

    enum Split: Hashable { case rooms, works, purchase }
    @State private var split: Split = .rooms

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StudioPanelHeader(title: "Смета дизайна", subtitle: "Ориентир по средним ценам, без доставки", close: close)
                totalCard
                PillSegmented(selection: $split, segments: [PillSegment("По комнатам", value: Split.rooms), PillSegment("По работам", value: Split.works),
                                                             PillSegment("Закупка", value: Split.purchase)], style: .neutral)
                list
                Button { Haptics.tap(); sendPDF() } label: {
                    Label("Отправить смету в PDF", systemImage: "doc.richtext").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Theme.accent.opacity(0.3), radius: 10, y: 6)
                }
                .buttonStyle(.pressScale)
                .disabled(studio.estimate.lines.isEmpty)
                if let market {
                    Button { Haptics.tap(); market() } label: {
                        Label("Точная смета по ценам магазинов", systemImage: "cart").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity)
                            .tapArea(12, .vertical)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 24)
        }
    }

    private var totalCard: some View {
        let e = studio.estimate
        let parts: [(String, Double, Color)] = [("Материалы", e.materials, Color(red: 0.067, green: 0.655, blue: 0.518)),
                                               ("Работы", e.works, Color(red: 0.184, green: 0.42, blue: 1)),
                                               ("Мебель", e.furniture, Color(red: 0.949, green: 0.529, blue: 0.227))]
        let total = max(1, e.total)
        return HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Theme.panelRaised, lineWidth: 17)
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    let start = parts.prefix(index).reduce(0) { $0 + $1.1 } / total
                    Circle().trim(from: CGFloat(start), to: CGFloat(start + part.1 / total))
                        .stroke(part.2, style: StrokeStyle(lineWidth: 17, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) {
                    Text(StudioMoney.short(e.total).replacingOccurrences(of: " ₽", with: "")).font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.ink)
                        .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).contentTransition(.numericText(value: e.total))
                    Text("рублей").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 22)
            }
            .frame(width: 136, height: 136)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Circle().fill(part.2).frame(width: 8, height: 8)
                            Text(part.0.tr).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted)
                        }
                        Text(StudioMoney.full(part.1)).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .softCard(radius: 28)
    }

    private struct Row: Identifiable {
        let id: String
        let icon: String
        let palette: IconPalette
        let title: String
        let detail: String
        let total: Double
    }

    private var rows: [Row] {
        let e = studio.estimate
        switch split {
        case .rooms:
            return e.byRoom().map { room in
                let studioRoom = studio.rooms.first { $0.id == room.roomID }
                let kind = studioRoom.map { RoomKind.detect(plan: $0.plan, proposal: $0.proposal) } ?? .other
                let count = e.lines.filter { $0.roomID == room.roomID && $0.group == "Мебель" }.count
                let area = studioRoom.map { ProStudioController.metres($0.plan.area, digits: 1) } ?? "0"
                return Row(id: room.roomID.uuidString, icon: StudioPalette.icon(kind), palette: StudioPalette.room(kind), title: room.name.tr,
                           detail: area + " м² · " + "пол, стены".tr + " · " + String(format: "%lld предметов".tr, count), total: room.total)
            }
        case .works:
            let icons: [String: (String, IconPalette)] = ["Полы": ("square.grid.3x3.fill", .amber), "Стены": ("square.split.2x2", .blue),
                                                          "Потолок": ("light.panel", .slate), "Плинтус": ("ruler", .teal), "Мебель": ("sofa.fill", .orange)]
            return e.byGroup().map { group in
                let style: (String, IconPalette) = icons[group.group] ?? ("square", .slate)
                let count = e.lines.filter { $0.group == group.group }.count
                return Row(id: group.group, icon: style.0, palette: style.1, title: group.group.tr, detail: String(format: "%lld поз.".tr, count), total: group.total)
            }
        case .purchase:
            return e.lines.filter { $0.material > 0 || $0.furniture > 0 }.map { line in
                let qty = line.unit == "шт." ? "1 " + "шт.".tr : ProStudioController.metres(line.quantity * (line.group == "Полы" || line.group == "Стены" ? StudioEstimate.waste : 1), digits: 1) + " " + line.unit
                return Row(id: line.id, icon: line.group == "Мебель" ? "shippingbox.fill" : "cart.fill", palette: line.group == "Мебель" ? .orange : .green,
                           title: line.title.tr, detail: line.room.tr + " · " + qty, total: line.material + line.furniture)
            }
        }
    }

    private var list: some View {
        let items = rows
        let top = max(1, items.map(\.total).max() ?? 1)
        return VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 12) {
                    GradientIconTile(row.icon, palette: row.palette, size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(row.detail).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
                        GeometryReader { geo in
                            Capsule().fill(Theme.panelRaised).overlay(alignment: .leading) {
                                Capsule().fill(Theme.accent).frame(width: geo.size.width * CGFloat(row.total / top))
                            }
                        }
                        .frame(height: 4)
                    }
                    Text(StudioMoney.full(row.total)).font(.system(size: 15, weight: .heavy)).foregroundStyle(Theme.ink).monospacedDigit().lineLimit(1)
                }
                .padding(.vertical, 10).padding(.horizontal, 14)
                if index < items.count - 1 { Divider().padding(.leading, 66) }
            }
            if items.isEmpty {
                Text("Добавьте мебель или отделку — здесь появится смета").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).padding(24)
            }
        }
        .softCard(radius: 24)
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
                    row("Площадь", ProStudioController.metres(studio.plans.reduce(0) { $0 + $1.area }, digits: 1) + " м²")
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
                            Text(room.plan.name.tr).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(ProStudioController.metres(room.plan.area, digits: 1) + " м²").font(.system(size: 13)).foregroundStyle(Theme.muted).monospacedDigit()
                        }
                    }
                }
                .padding(14)
                .softCard(radius: 22)
                if canRename {
                    Button { Haptics.tap(); rename() } label: {
                        Label("Переименовать…", systemImage: "pencil").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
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
        let values = Set(studio.plans.map { ProStudioController.metres($0.ceilingHeight > 1.5 ? $0.ceilingHeight : 2.7) })
        return values.sorted().joined(separator: ", ") + " м"
    }

    private var sources: String {
        let lidar = studio.plans.contains { $0.source == .lidar }
        let contour = studio.plans.contains { $0.source == .contour }
        if lidar && contour { return "скан и вручную".tr }
        return (lidar ? "скан LiDAR" : "вручную").tr
    }

    private var lastEdit: Date? { studio.plans.compactMap { $0.editedAt ?? $0.proposals.compactMap(\.editedAt).max() }.max() }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title.tr).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1).monospacedDigit()
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}

// MARK: - Подсказки первого входа: подсветка цели и карточка

/// Цели подсказок (0 — холст/предмет, 1 — «Каталог», 2 — переключатель 2D/3D).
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

    private struct Step { let title: String; let body: String }
    private static let steps = [
        Step(title: "Нажмите на предмет", body: "Над предметом появится меню: повернуть, заменить ткань, удалить. Цена сразу попадёт в смету."),
        Step(title: "Каталог", body: "Мебель, окна и двери, отделка. Нажмите — предмет встанет в комнату."),
        Step(title: "2D и 3D", body: "Переключайте план и 3D, гуляйте по комнатам. Всё сохраняется само."),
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
                    .shadow(color: Theme.accent.opacity(0.8), radius: 14)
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
        return CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.42)
    }

    private func card(_ index: Int) -> some View {
        let item = Self.steps[index]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile("hand.point.up.left.fill", palette: .green, size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.title.tr).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 4)
                        Text(String(format: "%lld из %lld".tr, index + 1, Self.steps.count)).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Theme.accentTint, in: Capsule())
                    }
                    Text(item.body.tr).font(.system(size: 15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if index == 0 {
                HStack(spacing: 8) {
                    gesture("hand.tap", "Тап — выбрать")
                    gesture("hand.point.up.left", "Удержать — двигать")
                    gesture("hand.draw", "Два пальца — повернуть")
                }
            }
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    ForEach(0..<Self.steps.count, id: \.self) { i in
                        Capsule().fill(i == index ? Theme.accent : Theme.panelRaised).frame(width: i == index ? 18 : 7, height: 7)
                    }
                }
                Spacer()
                Button("Пропустить") { finish() }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.muted)
                Button { next() } label: {
                    Text((index == Self.steps.count - 1 ? "Понятно" : "Дальше").tr).font(.system(size: 15, weight: .bold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 20).frame(height: 42).background(Theme.accentGradient, in: Capsule())
                }
                .buttonStyle(.pressScale)
            }
        }
        .padding(18)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
    }

    private func gesture(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.accent)
            Text(title.tr).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(Color(red: 0.953, green: 0.957, blue: 0.965), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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

/// Пока открыта студия, RootView не показывает лист помощника — его показывает студия (шар в верхней панели).
struct StudioAssistantHost: View {
    @ObservedObject var studio: ProStudioController
    @State private var shown = false

    var body: some View {
        Color.clear
            .onReceive(AssistantBus.shared.$assistantOpen.removeDuplicates()) { open in
                guard open != shown else { return }
                if open, studio.panel != nil {
                    // Два листа сразу iOS не показывает: сначала убираем панель.
                    studio.panel = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        if AssistantBus.shared.assistantOpen { shown = true }
                    }
                } else {
                    shown = open
                }
            }
            .sheet(isPresented: Binding(get: { shown }, set: { value in
                shown = value
                if !value { AssistantBus.shared.assistantOpen = false }
            })) {
                VoiceAssistantSheet()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(Theme.Radius.sheet)
            }
    }
}

// MARK: - Снимки экрана

#if DEBUG
/// Студия на демо‑проекте в нужном состоянии: studio-2d, studio-3d, studio-catalog, studio-finish, studio-estimate,
/// studio-inspector, studio-outside, studio-2d-walls/-openings/-measure/-columns/-level2.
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
            case "inspector", "2d": studio.selectLargest()
            case "2d-walls": studio.planTool = .walls
            case "2d-openings": studio.planTool = .openings
            case "2d-measure": studio.planTool = .measure
            case "2d-columns": studio.planTool = StudioPlanCanvas.supportsColumns ? .columns : .select
            case "2d-level2": if let upper = studio.levels.dropFirst().first { studio.setLevel(upper) }
            case "house": studio.enterHouse(.outside)
            case "house-cut": studio.enterHouse(.inside)
            case "finish": studio.finishSurface = .floor
            default: break
            }
        }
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

import CoreLocation
import MapKit
import SwiftUI

// MARK: - «Отметить на карте» и «Поставить на карту»
//
// Карту двигают под неподвижным прицелом — палец не закрывает угол. «Поставить угол» ставит его под прицел; стоящий угол
// можно перетащить или выбрать и подвинуть прицелом. Длины сторон и площадь — сразу. Второй режим ставит на карту участок,
// у которого форма уже есть (стороны или выписка МСК): карту двигают, участок вертят.
// Поверх карты — всё графитовое, в любой теме.

struct ParcelMapView: View {
    enum Mode {
        /// Отметить углы; `outline` — уже стоящие (правка).
        case corners([[Double]])
        /// Поставить готовую форму.
        case place(ParcelPlan)
    }

    let mode: Mode
    /// Площадь по выписке: сверяем на ходу.
    var document: Double?
    /// Где открыть карту, если участка на ней ещё нет: адрес участка или объекта.
    var address = ""
    var region: GeoPoint?
    /// Готово: углы [широта, долгота] или поставленный план.
    let done: (ParcelPlan) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var network = AppNetwork.shared
    @State private var camera: MapCameraPosition = .automatic
    @State private var outline: [[Double]] = []
    /// Прежние положения углов: «Отменить» возвращает и угол, и сдвиг.
    @State private var past: [[[Double]]] = []
    @State private var selected: Int?
    /// Выбранный угол едет за прицелом.
    @State private var aiming = false
    /// Середина карты — для участка, который ставим.
    @State private var center = CLLocationCoordinate2D(latitude: 55.75, longitude: 37.62)
    /// Карта сдвинулась — ручки углов пересчитать.
    @State private var tick = 0
    @State private var turn = 0.0
    @State private var here: CLLocation?
    @State private var locating = false
    @State private var message: String?
    @State private var asksLeave = false
    @State private var searching = false
    @State private var query = ""
    @State private var nothingFound = false
    @State private var opened = false
    @FocusState private var typing: Bool

    private static let space = "parcel.map"
    private let words = ParcelWords.app

    private var shape: ParcelPlan? { if case .place(let plan) = mode { return plan } else { return nil } }
    private var plan: ParcelPlan { ParcelPlan(outline: outline, way: .map) }
    private var trouble: ParcelShape.Trouble? { ParcelShape.trouble(plan.corners) }
    /// Участок уже был отмечен: новый угол встаёт в ближнюю сторону, а не в конец обхода.
    private var isEditing: Bool { if case .corners(let old) = mode { return old.count >= 3 } else { return false } }
    private var changed: Bool { if case .corners(let old) = mode { return outline != old } else { return turn != 0 } }

    var body: some View {
        MapReader { proxy in
            GeometryReader { geo in
                ZStack {
                    map
                    if let grid = grid(proxy, geo.size) { if shape == nil { handles(grid) } else { stamp(grid) } }
                    crosshair
                }
                .coordinateSpace(.named(Self.space))
                .overlay(alignment: .bottom) { panel }
            }
        }
        .overlay(alignment: .top) { header }
        .background(Theme.bar.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .hidesAssistantOrb()
        .holdsScreen(changed)
        .interactiveDismissDisabled(changed)
        .confirmationDialog("Границы не сохранены", isPresented: $asksLeave, titleVisibility: .visible) {
            Button("Выйти без сохранения", role: .destructive) { dismiss() }
            Button("Остаться", role: .cancel) {}
        }
        .task { await open() }
    }

    // MARK: Карта

    private var map: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            if shape == nil, outline.count >= 3 {
                MapPolygon(coordinates: outline.map(Self.coordinate)).foregroundStyle(Theme.fill.opacity(trouble == nil ? 0.28 : 0.12))
            }
            if shape == nil, outline.count >= 2 {
                MapPolyline(coordinates: line).stroke(trouble.isCrossed ? Theme.sceneDanger : Theme.sceneAccent, lineWidth: 3.5)
            }
            if let here {
                MapCircle(center: here.coordinate, radius: max(1, here.horizontalAccuracy)).foregroundStyle(Theme.onScene.opacity(0.22)).stroke(Theme.onScene, lineWidth: 1.5)
            }
        }
        .mapStyle(.hybrid)
        .onMapCameraChange(frequency: .continuous) { context in
            center = context.camera.centerCoordinate
            tick &+= 1
            if aiming, let selected, outline.indices.contains(selected) { outline[selected] = aim }
        }
    }

    private static func coordinate(_ p: [Double]) -> CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: p[0], longitude: p[1]) }
    private var line: [CLLocationCoordinate2D] {
        let points = outline.map(Self.coordinate)
        return points.count >= 3 ? points + [points[0]] : points
    }

    /// Точка земли под прицелом — середина карты: её карта держит посреди видимой части, ровно там, где стоит прицел.
    /// Переводом точки экрана (`MapProxy.convert`) место не узнаём: он прибавляет верхнее поле экрана ещё раз, и угол вставал ниже прицела.
    private var aim: [Double] { [center.latitude, center.longitude] }

    /// Масштаб карты у прицела: по нему ставим ручки и форму. Карту спрашиваем о трёх точках на экране — угол за его краем она
    /// может не перевести, а участок от этого не должен рассыпаться. Берём только расстояния между ними: само место — середина карты,
    /// иначе углы и длины уезжали вверх от контура. `tick` — пересчитать, когда карта сдвинулась.
    private func grid(_ proxy: MapProxy, _ size: CGSize) -> ParcelMapGrid? {
        guard tick >= 0, size.width > 200, size.height > 200 else { return nil }
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        guard let zero = proxy.convert(middle, from: .named(Self.space)),
              let right = proxy.convert(CGPoint(x: middle.x + 80, y: middle.y), from: .named(Self.space)),
              let up = proxy.convert(CGPoint(x: middle.x, y: middle.y - 80), from: .named(Self.space)) else { return nil }
        let sides = GeoMath.local([[right.latitude, right.longitude], [up.latitude, up.longitude]], origin: GeoPoint(lat: zero.latitude, lon: zero.longitude))
        guard sides[0].x > 0, sides[1].y > 0 else { return nil }
        return ParcelMapGrid(origin: GeoPoint(lat: center.latitude, lon: center.longitude), middle: middle, x: 80 / sides[0].x, y: 80 / sides[1].y)
    }

    private var crosshair: some View {
        ZStack {
            Circle().strokeBorder(Theme.onScene, lineWidth: 2).frame(width: 34, height: 34)
            Rectangle().fill(Theme.onScene).frame(width: 2, height: 54)
            Rectangle().fill(Theme.onScene).frame(width: 54, height: 2)
            Circle().fill(Theme.sceneAccent).frame(width: 7, height: 7)
        }
        .shadow(color: .black.opacity(0.55), radius: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .opacity(shape == nil ? 1 : 0)
    }

    // MARK: Углы и длины

    private func handles(_ grid: ParcelMapGrid) -> some View {
        let points = outline.map(grid.screen)
        return ZStack {
            ForEach(plan.sideLengths.indices, id: \.self) { index in
                let a = points[index], b = points[(index + 1) % points.count]
                if outline.count > 2 || index == 0, hypot(a.x - b.x, a.y - b.y) > 46 {
                    Text(verbatim: words.length(plan.sideLengths[index]))
                        .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.onScene)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Theme.darkGlass, in: MaketPlate(limit: 7))
                        .position(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            ForEach(outline.indices, id: \.self) { index in
                corner(index, points[index], grid)
            }
        }
    }

    private func corner(_ index: Int, _ point: CGPoint, _ grid: ParcelMapGrid) -> some View {
        let on = selected == index
        return Text(verbatim: "\(index + 1)")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(on ? Theme.onAccent : Theme.onScene)
            .frame(width: on ? 34 : 28, height: on ? 34 : 28)
            .background(on ? Theme.fill : Theme.darkGlass, in: Circle())
            .overlay(Circle().strokeBorder(Theme.onScene, lineWidth: 2))
            .frame(width: 48, height: 48)
            .contentShape(Circle())
            .onTapGesture { Haptics.selection(); withAnimation(.snappy) { selected = on ? nil : index; aiming = false } }
            .highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space)).onChanged { value in
                    // Палец держит угол за край: точка сдвигается ровно на столько, на сколько прошёл палец.
                    if dragged == nil { remember(); dragged = point; selected = index; aiming = false }
                    guard let from = dragged, outline.indices.contains(index) else { return }
                    let to = CGPoint(x: from.x + value.translation.width, y: from.y + value.translation.height)
                    outline[index] = grid.geo(to)
                }
                .onEnded { _ in dragged = nil; Haptics.tap() }
            )
            .position(point)
            .accessibilityLabel(Text("Угол \(index + 1)"))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
    @State private var dragged: CGPoint?

    // MARK: Готовая форма под картой

    /// Рисуем там, где участок и правда ляжет на карту: середина участка — под прицелом, то есть в середине карты.
    private func stamp(_ grid: ParcelMapGrid) -> some View {
        let origin = GeoPoint(lat: center.latitude, lon: center.longitude)
        let placed = ParcelShape.placed(shape ?? ParcelPlan(corners: []), at: origin, turned: turn)
        func screen(_ p: SIMD2<Double>) -> CGPoint { grid.screen(GeoMath.geo(p, origin: origin)) }
        return ZStack {
            Path { path in path.addLines(placed.polygon.map(screen)); path.closeSubpath() }.fill(Theme.fill.opacity(0.28))
            Path { path in path.addLines(placed.polygon.map(screen)); path.closeSubpath() }.stroke(Theme.sceneAccent, style: StrokeStyle(lineWidth: 3.5, lineJoin: .round))
            ForEach(placed.buildings) { building in
                Path { path in path.addLines(building.footprint.map(screen)); path.closeSubpath() }.fill(Theme.onScene.opacity(0.7))
            }
            ForEach(placed.corners.indices, id: \.self) { index in
                Text(verbatim: "\(index + 1)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.onScene)
                    .frame(width: 24, height: 24).background(Theme.darkGlass, in: Circle()).position(screen(placed.corners[index].v))
            }
        }
        .contentShape(Rectangle())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Шапка и поиск

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                CircleGlassButton("chevron.left", label: "Назад", tone: .dark) { if changed { asksLeave = true } else { dismiss() } }
                Text(shape == nil ? "Границы на карте" : "Поставьте участок на место")
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(2).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.darkGlass, in: MaketPlate(limit: 14))
                CircleGlassButton("magnifyingglass", label: "Найти адрес", tone: .dark) {
                    withAnimation(.snappy) { searching.toggle() }
                    typing = searching
                }
            }
            if searching { searchField }
            if !network.online { note("Нет интернета: снимок местности может не открыться. Стороны можно вписать без карты.", symbol: "wifi.slash") }
            if let message { note(message, symbol: "location.fill") }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 14).padding(.top, 6)
        .readableWidth()
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label { Text(verbatim: text.tr).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.darkGlass, in: MaketPlate(limit: 12))
            .transition(.opacity)
    }

    private var searchField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Посёлок, улица, дом или координаты", text: $query)
                    .focused($typing).submitLabel(.search).autocorrectionDisabled()
                    .foregroundStyle(Theme.onScene).tint(Theme.sceneAccent)
                    .onSubmit { Task { await find() } }
                Button { Task { await find() } } label: { Text("Найти").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sceneAccent).frame(minWidth: 52, minHeight: 44) }
            }
            if nothingFound { Text("Не нашли. Впишите ближайший посёлок — дальше найдёте на снимке.").font(.footnote).foregroundStyle(Theme.onScene) }
        }
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Theme.darkGlass, in: MaketPlate(limit: 14))
    }

    // MARK: Низ

    private var panel: some View {
        VStack(spacing: 10) {
            if shape == nil { cornersPanel } else { placePanel }
        }
        .padding(14)
        .background(Theme.bar, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 10).padding(.bottom, 8)
        .readableWidth()
    }

    @ViewBuilder private var cornersPanel: some View {
        status
        if let selected, outline.indices.contains(selected) {
            PrimaryButton(title: aiming ? "Угол здесь" : "Подвинуть прицелом", icon: aiming ? "checkmark" : "scope") {
                if aiming { aiming = false; self.selected = nil; Haptics.success() } else { startAiming(selected) }
            }
            HStack(spacing: 8) {
                small("Убрать угол", "trash") { removeCorner(selected) }
                small("Не трогать", "xmark") { withAnimation(.snappy) { self.selected = nil; aiming = false } }
            }
        } else {
            PrimaryButton(title: "Поставить угол", icon: "scope") { add(aim) }
                .disabled(outline.count >= ParcelShape.maxCorners)
            HStack(spacing: 8) {
                small("Отменить", "arrow.uturn.backward", enabled: !past.isEmpty) { undoCorner() }
                small(locating ? "Ищем…" : "Я на углу", "location.fill", enabled: !locating) { Task { await locate() } }
                small("Готово", "checkmark", enabled: trouble == nil, strong: true) { save() }
            }
        }
    }

    @ViewBuilder private var status: some View {
        let areas = outline.count >= 3 && !trouble.isCrossed ? words.areas(plan, document: document) : nil
        VStack(spacing: 2) {
            if outline.isEmpty {
                Text("Подведите прицел к углу участка").font(.headline).foregroundStyle(Theme.onScene)
            } else if let trouble {
                Text(verbatim: words.trouble(trouble)).font(.headline).foregroundStyle(trouble.isCrossed ? Theme.sceneDanger : Theme.onScene)
            } else if let areas {
                Text(verbatim: areas.text).font(.headline).foregroundStyle(areas.ok ? Theme.onScene : Theme.sceneAccent)
            } else {
                Text(verbatim: words.text("Участок %@", words.area(plan.area))).font(.headline).foregroundStyle(Theme.onScene)
            }
            if outline.count >= 3, trouble == nil {
                Text(verbatim: words.fence(plan)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var placePanel: some View {
        Text("Двигайте карту, пока участок не ляжет на своё место, и поверните его.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 10) {
            turnButton("rotate.left", "Повернуть влево", 1)
            Slider(value: $turn, in: -180...180).tint(Theme.fill)
                .accessibilityLabel(Text("Поворот участка")).accessibilityValue(Text(verbatim: "\(Int(turn.rounded()))°"))
            turnButton("rotate.right", "Повернуть вправо", -1)
        }
        PrimaryButton(title: "Участок здесь", icon: "checkmark") {
            guard let shape else { return }
            var placed = ParcelShape.placed(shape, at: GeoPoint(lat: center.latitude, lon: center.longitude), turned: turn)
            placed.entered = shape.entered
            Haptics.success()
            done(placed)
            dismiss()
        }
        small(locating ? "Ищем…" : "Показать, где я", "location.fill", enabled: !locating) { Task { await locate() } }
    }

    private func turnButton(_ symbol: String, _ label: LocalizedStringKey, _ step: Double) -> some View {
        Button { Haptics.selection(); turn = ParcelShape.normal(turn + step) } label: {
            Image(systemName: symbol).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
    }

    private func small(_ title: String, _ symbol: String, enabled: Bool = true, strong: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.headline.weight(.semibold)).accessibilityHidden(true)
                Text(verbatim: title.tr).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(enabled ? (strong ? Theme.sceneAccent : Theme.onScene) : Theme.onHeroMuted.opacity(0.7))
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Theme.onScene.opacity(0.1), in: MaketPlate(limit: 13))
            .overlay(MaketPlate(limit: 13).stroke(strong && enabled ? Theme.sceneAccent : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(!enabled)
    }

    // MARK: Действия

    private func open() async {
        guard !opened else { return }
        opened = true
        if case .corners(let old) = mode { outline = old }
        if outline.count >= 3 { look(plan.anchor ?? GeoPoint(lat: outline[0][0], lon: outline[0][1]), metres: max(60, plan.perimeter * 0.7)); return }
        if let shape, let anchor = shape.anchor { look(anchor, metres: max(60, shape.perimeter * 0.7)); return }
        let around = max(120, (shape?.perimeter ?? 0) * 0.7)
        if let region { look(region, metres: 30_000) }
        if !address.isEmpty, let found = await Self.geocode(address, near: region) {
            // Пока искали адрес, человек уже начал сам — карту из‑под рук не уводим.
            if outline.isEmpty, turn == 0 { look(found, metres: around) }
        } else if region == nil {
            withAnimation(.snappy) { searching = true }
        }
    }

    private func look(_ point: GeoPoint, metres: Double) {
        let middle = CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
        center = middle
        withAnimation(.easeInOut(duration: 0.5)) { camera = .region(MKCoordinateRegion(center: middle, latitudinalMeters: metres, longitudinalMeters: metres)) }
    }

    private func add(_ point: [Double]) {
        // Второе касание на том же месте — не новый угол.
        if let last = outline.last, let near = GeoMath.local([point], origin: GeoPoint(lat: last[0], lon: last[1])).first, GeoMath.length(near, SIMD2(0, 0)) < 0.3 { return }
        Haptics.success()
        remember()
        let origin = GeoPoint(lat: point[0], lon: point[1])
        let index = isEditing ? ParcelShape.place(for: SIMD2(0, 0), in: GeoMath.local(outline, origin: origin)) : outline.count
        withAnimation(.snappy) { outline.insert(point, at: index) }
        message = nil
    }

    private func remember() {
        past.append(outline)
        if past.count > 60 { past.removeFirst() }
    }

    private func undoCorner() {
        guard let last = past.popLast() else { return }
        withAnimation(.snappy) { outline = last; selected = nil; aiming = false }
    }

    private func removeCorner(_ index: Int) {
        guard outline.indices.contains(index) else { return }
        remember()
        withAnimation(.snappy) { outline.remove(at: index); selected = nil; aiming = false }
    }

    /// Угол — под прицел, дальше он едет вместе с серединой карты.
    private func startAiming(_ index: Int) {
        let point = Self.coordinate(outline[index])
        withAnimation(.easeInOut(duration: 0.35)) { camera = .region(MKCoordinateRegion(center: point, latitudinalMeters: 50, longitudinalMeters: 50)) }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard selected == index, !aiming else { return }
            remember()
            aiming = true
        }
    }

    private func save() {
        guard trouble == nil else { return }
        Haptics.success()
        done(plan)
        dismiss()
    }

    /// Место телефона — подсказка: карта едет туда, круг показывает точность, а угол человек ставит сам.
    private func locate() async {
        if PreciseLocation.denied {
            withAnimation { message = "Доступ к месту выключен. Включите его в «Настройках» iPhone или найдите участок на снимке." }
            return
        }
        locating = true
        let found = await PreciseLocation.current()
        locating = false
        guard let found else {
            withAnimation { message = "Место не определилось. Выйдите на открытое место и попробуйте ещё раз." }
            return
        }
        here = found
        look(GeoPoint(lat: found.coordinate.latitude, lon: found.coordinate.longitude), metres: max(50, found.horizontalAccuracy * 6))
        let accuracy = words.length(found.horizontalAccuracy.rounded(.up))
        withAnimation {
            message = String(format: (shape == nil ? "Вы внутри круга, точность ±%@. Сверьте угол с забором на снимке и поставьте его." : "Вы внутри круга, точность ±%@.").tr, accuracy)
        }
    }

    private func find() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        typing = false
        // Координаты из навигатора: «55.7558, 37.6173».
        let numbers = text.components(separatedBy: CharacterSet(charactersIn: " ,;")).compactMap(Double.init)
        if numbers.count == 2, abs(numbers[0]) <= 90, abs(numbers[1]) <= 180 {
            look(GeoPoint(lat: numbers[0], lon: numbers[1]), metres: 150)
            withAnimation(.snappy) { searching = false; nothingFound = false }
            return
        }
        let found = await Self.geocode(text, near: region)
        nothingFound = found == nil
        guard let found else { return }
        look(found, metres: 250)
        withAnimation(.snappy) { searching = false }
    }

    private static func geocode(_ text: String, near: GeoPoint?) async -> GeoPoint? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let near { request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: near.lat, longitude: near.lon), latitudinalMeters: 200_000, longitudinalMeters: 200_000) }
        guard let item = (try? await MKLocalSearch(request: request).start())?.mapItems.first else { return nil }
        return GeoPoint(lat: item.placemark.coordinate.latitude, lon: item.placemark.coordinate.longitude)
    }
}

/// Земля ↔ экран у прицела: точек на метр по обеим осям.
private struct ParcelMapGrid {
    let origin: GeoPoint
    let middle: CGPoint
    let x: Double
    let y: Double

    func screen(_ geo: [Double]) -> CGPoint {
        let p = GeoMath.local([geo], origin: origin)[0]
        return CGPoint(x: middle.x + p.x * x, y: middle.y - p.y * y)
    }

    func geo(_ point: CGPoint) -> [Double] { GeoMath.geo(SIMD2((point.x - middle.x) / x, (middle.y - point.y) / y), origin: origin) }
}

private extension Optional where Wrapped == ParcelShape.Trouble {
    var isCrossed: Bool { if case .crossed = self { return true } else { return false } }
}
private extension ParcelShape.Trouble {
    var isCrossed: Bool { if case .crossed = self { return true } else { return false } }
}

import SwiftUI

// MARK: - «Вид и привязки» студии: привязки, вид плана, единицы. Всё хранится в UserDefaults («studio.prefs.<имя>»).

/// Числа на экранах студии — только для показа (разбор ввода — `StudioSizeText`, `CalculationEngine.parse`).
/// Десятичный знак — как в суммах (`CalculationEngine.locale`): «4,08» по‑русски, «4.08» по‑английски; без разделителя тысяч.
enum StudioNumber {
    /// «4,08» / «4.08»: `digits` знаков после запятой; бесконечность и мусор — ноль.
    static func decimal(_ value: Double, digits: Int) -> String {
        let places = max(0, min(6, digits))
        let safe = value.isFinite ? value : 0
        var text = String(format: "%.\(places)f", safe)
        // «-0,0» после округления — просто «0,0».
        if text.hasPrefix("-"), let parsed = Double(text), parsed == 0 { text.removeFirst() }
        let mark = separator
        return mark == "." ? text : text.replacingOccurrences(of: ".", with: mark)
    }

    /// Площадь: «36,4 м²» / «36.4 m²».
    static func area(_ squareMetres: Double) -> String {
        String(format: "%@ м²".tr, decimal(squareMetres, digits: 1))
    }

    /// Длина в единицах «Вид и привязки»: «4,08 м», «408 см», «4080 мм» (единица переведена).
    static func length(_ metres: Double) -> String { currentUnits.length(metres) }

    /// Длина в заданных единицах (холст плана передаёт свои, чтобы не читать настройки на каждом кадре).
    static func length(_ metres: Double, units: StudioUnits) -> String { units.length(metres) }

    /// Десятичный знак приложения — тот же, что в суммах.
    static var separator: String { CalculationEngine.locale.decimalSeparator ?? "," }

    /// Единицы «Вид и привязки» прямо из UserDefaults: читаются из любого места, не только с главного потока.
    static var currentUnits: StudioUnits {
        StudioUnits(rawValue: UserDefaults.standard.string(forKey: StudioPrefs.key("units")) ?? "") ?? .cm
    }
}

/// Единицы размеров в студии: подписи плана, поля размеров предмета.
enum StudioUnits: String, CaseIterable, Identifiable {
    case cm, m, mm
    var id: String { rawValue }

    /// Русский ключ («см», «м», «мм»): показывайте через `.tr` (PillSegment переводит сам).
    var title: String {
        switch self {
        case .cm: return "см"
        case .m: return "м"
        case .mm: return "мм"
        }
    }

    /// Сколько единиц в метре.
    var factor: Double {
        switch self {
        case .cm: return 100
        case .m: return 1
        case .mm: return 1000
        }
    }

    /// Длина с единицей: 2,2 → «220 см», «2,20 м», «2200 мм».
    func length(_ meters: Double) -> String {
        switch self {
        case .cm: return String(format: "%lld см".tr, Self.whole(meters * 100))
        case .m: return StudioNumber.decimal(meters, digits: 2) + " " + "м".tr
        case .mm: return String(format: "%lld мм".tr, Self.whole(meters * 1000))
        }
    }

    /// Число без единицы — подписи стен на плане и поля ввода: «220», «2,20», «2200».
    func number(_ meters: Double) -> String {
        switch self {
        case .cm: return "\(Self.whole(meters * 100))"
        case .m: return StudioNumber.decimal(meters, digits: 2)
        case .mm: return "\(Self.whole(meters * 1000))"
        }
    }

    /// Два размера: «220 × 95 см», «2,20 × 0,95 м», «2200 × 950 мм».
    func pair(_ a: Double, _ b: Double) -> String {
        switch self {
        case .cm: return String(format: "%lld × %lld см".tr, Self.whole(a * 100), Self.whole(b * 100))
        case .m: return String(format: "%@ × %@ м".tr, StudioNumber.decimal(a, digits: 2), StudioNumber.decimal(b, digits: 2))
        case .mm: return String(format: "%lld × %lld мм".tr, Self.whole(a * 1000), Self.whole(b * 1000))
        }
    }

    /// Целое без переполнения: бесконечность и мусор дают 0.
    private static func whole(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(max(-1_000_000_000, min(1_000_000_000, value.rounded())))
    }
}

/// Настройки «Вид и привязки»: одни на все проекты, переживают перезапуск.
@MainActor
final class StudioPrefs: ObservableObject {
    static let shared = StudioPrefs()

    /// Шаг сетки привязки, м.
    static let gridStep = 0.1

    /// Мебель и двери прилипают к стене.
    @Published var snapWalls: Bool = true { didSet { Self.store(snapWalls, "snapWalls") } }
    /// Предметы встают вплотную и по одной линии с соседями.
    @Published var snapObjects: Bool = true { didSet { Self.store(snapObjects, "snapObjects") } }
    /// Центр предмета — по сетке 10 см.
    @Published var snapGrid: Bool = false { didSet { Self.store(snapGrid, "snapGrid") } }
    /// Стены на плане не тянутся пальцем.
    @Published var lockWalls: Bool = false { didSet { Self.store(lockWalls, "lockWalls") } }
    /// Видны только стены и проёмы (2D и 3D).
    @Published var hideFurniture: Bool = false { didSet { Self.store(hideFurniture, "hideFurniture") } }
    /// Длины стен внутри комнат.
    @Published var dimsInside: Bool = true { didSet { Self.store(dimsInside, "dimsInside") } }
    /// Общие размеры снаружи плана.
    @Published var dimsOutside: Bool = false { didSet { Self.store(dimsOutside, "dimsOutside") } }
    /// Единицы подписей и полей.
    @Published var units: StudioUnits = .cm { didSet { UserDefaults.standard.set(units.rawValue, forKey: Self.key("units")) } }
    /// «Пропорции: Держать» листа предмета (и углы рамки на плане): ширина, глубина и высота меняются вместе.
    /// Ключ прежний («studio.object.keepProportions») — выбор человека сохраняется.
    @Published var keepProportions: Bool = false { didSet { UserDefaults.standard.set(keepProportions, forKey: Self.keepProportionsKey) } }

    nonisolated static let keepProportionsKey = "studio.object.keepProportions"

    private init() {
        snapWalls = Self.flag("snapWalls", true)
        snapObjects = Self.flag("snapObjects", true)
        snapGrid = Self.flag("snapGrid", false)
        lockWalls = Self.flag("lockWalls", false)
        hideFurniture = Self.flag("hideFurniture", false)
        dimsInside = Self.flag("dimsInside", true)
        dimsOutside = Self.flag("dimsOutside", false)
        units = StudioUnits(rawValue: UserDefaults.standard.string(forKey: Self.key("units")) ?? "") ?? .cm
        keepProportions = UserDefaults.standard.bool(forKey: Self.keepProportionsKey)
    }

    /// «Скрыть мебель» вместе со слоем «Мебель» студии — так предметы прячутся и в 3D; выбор снимается.
    func setHideFurniture(_ hide: Bool, studio: ProStudioController) {
        if hideFurniture != hide { hideFurniture = hide }
        if studio.layers.furniture == hide { studio.layers.furniture = !hide }
        if hide, studio.selection != nil { studio.selection = nil }
    }

    /// На входе в студию: сохранённое «Скрыть мебель» действует и в 3D.
    func apply(to studio: ProStudioController) {
        if hideFurniture, studio.layers.furniture { studio.layers.furniture = false }
    }

    /// Центр на сетке 10 см (координаты квартиры, м).
    static func snappedToGrid(_ point: PlanPoint) -> PlanPoint {
        PlanPoint(x: (point.x / gridStep).rounded() * gridStep, y: (point.y / gridStep).rounded() * gridStep)
    }

    nonisolated static func key(_ name: String) -> String { "studio.prefs." + name }

    nonisolated private static func flag(_ name: String, _ fallback: Bool) -> Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: key(name)) == nil ? fallback : defaults.bool(forKey: key(name))
    }

    nonisolated private static func store(_ value: Bool, _ name: String) {
        UserDefaults.standard.set(value, forKey: key(name))
    }
}

// MARK: - «Свет»: одно дело — который час

/// Кнопка «Свет»: крупные часы, лента неба и четыре готовых времени. Комната видна над панелью и меняется сразу. Ракурсы, слои и
/// привязки — в «Виде» («Ещё»).
struct StudioLightSheet: View {
    @ObservedObject var studio: ProStudioController
    /// iPad: карточка студии внизу справа, а не системный лист посередине дома, — закрывает её студия.
    var close: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let fraction: CGFloat = 0.4

    /// Русские ключи. С 19:30 в комнате горят лампы.
    private static let times: [(title: String, hour: Double)] = [("Утро", 8), ("День", 13), ("Закат", 18.5), ("Вечер", 21)]

    var body: some View {
        if close != nil {
            controls.glassCard(radius: Theme.Radius.sheet)
        } else {
            sheet
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Text("Свет").maketFont(24, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { Haptics.tap(); if let close { close() } else { dismiss() } } label: {
                    Text("Готово").font(.headline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 20).frame(minHeight: 44).background(Theme.fill, in: Capsule())
                }
                .buttonStyle(.pressScale)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: StudioLightCard.clock(studio.daylightHour)).maketFont(44, .light, relativeTo: .largeTitle, digits: true).tracking(-1.4)
                    .foregroundStyle(Theme.ink).contentTransition(.numericText())
                Text(studio.evening ? "горят лампы" : "светит солнце").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            StudioLightCard(hour: $studio.daylightHour, range: 6...23, titled: false)
            HStack(spacing: 6) {
                ForEach(Self.times, id: \.title) { time in
                    let on = abs(studio.daylightHour - time.hour) < 0.6
                    Button {
                        Haptics.selection()
                        withAnimation(reduceMotion ? nil : .snappy) { studio.daylightHour = time.hour }
                    } label: {
                        Text(time.title.tr).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 46).maketChoice(on)
                            .reelSpot("свет " + time.title)
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 20)
    }

    private var sheet: some View {
        ScrollView { controls }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .background(Theme.sheet.ignoresSafeArea())
            .presentationDetents([.fraction(Self.fraction), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .fraction(Self.fraction)))
            .presentationBackground(Theme.sheet)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(Theme.Radius.sheet)
    }
}

// MARK: - Фон студии

/// «Чёрный» или «Светлый» — только у студии: остальное приложение остаётся в своём оформлении.
struct StudioBackdropChoice: View {
    @ObservedObject private var appearance = AppearanceCenter.shared

    var body: some View {
        let light = Binding(get: { appearance.studioIsLight }, set: { appearance.setStudio(light: $0) })
        HStack(spacing: 12) {
            Text("Фон студии").maketFont(17, .semibold).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
            PillSegmented(selection: light, segments: [PillSegment("Чёрный", value: false), PillSegment("Светлый", value: true)], style: .neutral).frame(width: 196)
        }
        .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 60)
        .softCard(radius: 22)
    }
}

// MARK: - Лист «Вид»: откуда смотрим, свет, что показывать, привязки, единицы («Ещё» → «Вид»)

/// Один лист вместо трёх меню. Переключатели остаются на месте — включить можно сразу несколько, а план или 3D видны
/// над листом. Сверху — то, что меняют чаще: ракурс и время суток.
struct StudioSettingsSheet: View {
    @ObservedObject var studio: ProStudioController
    @ObservedObject private var prefs = StudioPrefs.shared
    /// «Пол на чертеже»: цвета комнат по назначению или рисунок пола — тот же ключ, что читает план.
    @AppStorage(StudioPlanStyle.key) private var planStyle = StudioPlanStyle.usual
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Доля экрана под листом: столько же хозяин оставляет плану и 3D.
    static let fraction: CGFloat = 0.56

    private var rooms: Bool { !studio.rooms.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                StudioBackdropChoice()
                if rooms, studio.mode != .outside { angles }
                if studio.mode == .inside, rooms { cameraRow(studio.cameraRig) }
                if studio.mode == .outside, let twin = studio.twin { cameraRow(twin.cameraRig) }
                if studio.mode == .outside {
                    card { StudioLightCard(hour: $studio.sunHour, range: 6...21, title: "Солнце, 21 июня") }
                } else if rooms {
                    card { StudioLightCard(hour: $studio.daylightHour, range: 6...23) }
                }
                if rooms {
                    section("Что показывать") { visibleRows }
                    section("Чертёж") { planRows }
                    section("Привязки") { snapRows }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.sheet.ignoresSafeArea())
        .presentationDetents([.fraction(Self.fraction), .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(Self.fraction)))
        .presentationBackground(Theme.sheet)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    private var header: some View {
        WindowHeader(title: "Вид")
    }

    // MARK: Откуда смотрим

    private struct Angle: Identifiable {
        let id: String
        let title: String
        let icon: String
        let on: Bool
        let run: () -> Void
    }

    /// «Сверху», «Угол», «От двери», у дома — «Дом с улицы» и «Дом в разрезе», и «Показать целиком».
    private var angleItems: [Angle] {
        let studio = studio
        let inside = studio.mode == .inside && !studio.wholeHouse
        var items = ProStudioController.CameraPreset.allCases.map { preset in
            Angle(id: preset.rawValue, title: preset.title, icon: preset.icon, on: inside && studio.cameraPreset == preset) {
                if studio.wholeHouse { studio.exitHouse() }
                if studio.mode != .inside { studio.mode = .inside }
                if studio.tool == .measure { studio.tool = .select }
                studio.applyCamera(preset)
            }
        }
        if studio.hasHouse {
            let exterior = studio.setting.kind.hasExterior
            items += StudioHousePreset.whole(exterior: exterior).map { preset in
                Angle(id: "house-" + preset.rawValue, title: preset.title(exterior: exterior), icon: preset.icon(exterior: exterior),
                      on: studio.mode == .inside && studio.wholeHouse && studio.housePreset == preset) { studio.setHousePreset(preset) }
            }
        }
        items.append(Angle(id: "fit", title: "Показать целиком", icon: "arrow.up.left.and.arrow.down.right", on: false) { studio.openRequest = "fit" })
        return items
    }

    private var angles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(angleItems) { item in
                    Button {
                        Haptics.selection()
                        withAnimation(reduceMotion ? nil : .snappy) { item.run() }
                    } label: {
                        Label { Text(item.title.tr) } icon: { Image(systemName: item.icon) }
                            .maketFont(15, .semibold, relativeTo: .subheadline)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .maketChoice(item.on)
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityAddTraits(item.on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    /// «Камера»: ближе, дальше, повернуть — кнопками, если жесты неудобны.
    private func cameraRow(_ rig: StudioCameraRig) -> some View {
        HStack(spacing: 12) {
            Text("Камера").maketFont(17, .semibold).foregroundStyle(Theme.ink)
            Spacer(minLength: 4)
            StudioNavControls(rig: rig)
        }
    }

    // MARK: Разделы

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(.horizontal, 16).padding(.vertical, 12).softCard()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr).maketFont(20, .semibold, relativeTo: .title3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 16)
                .softCard()
        }
    }

    private func row(_ title: String, detail: String? = nil, last: Bool = false, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).maketFont(17, .semibold).foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail.tr).maketFont(15, .regular, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    /// Слои плана и 3D.
    @ViewBuilder private var visibleRows: some View {
        let exterior = studio.setting.kind.hasExterior
        let scanned = studio.rooms.contains { room in room.plan.scan3D.map { RoomScan3DStore.ready($0.folder) } ?? false }
        row("Мебель", isOn: furniture)
        row("Подписи комнат", isOn: $studio.layers.labels)
        row("Размеры внутри комнат", detail: planNote, isOn: planOnly($prefs.dimsInside))
        row("Размеры снаружи", detail: "по наружной грани стен", isOn: planOnly($prefs.dimsOutside))
        row(exterior ? "Потолок и крыша" : "Потолок", isOn: $studio.layers.ceiling)
        row("Сетка", isOn: $studio.layers.grid)
        row("Электрика и трубы", detail: "провода, розетки, вода, отопление", last: !scanned, isOn: $studio.layers.networks)
        if scanned {
            // Комнаты, снятые камерой: поверх макета — как комната выглядела при съёмке.
            let layers = studio.layers.scan ? studio.scanLayers : []
            row("Скан комнаты поверх макета", detail: "как комната выглядела при съёмке", last: layers.isEmpty, isOn: $studio.layers.scan)
            ForEach(Array(layers.enumerated()), id: \.element.layer) { index, state in
                row(state.layer.studioTitle, last: index == layers.count - 1, isOn: scanLayer(state.layer))
            }
        }
    }

    @ViewBuilder private var planRows: some View {
        row("Закрепить стены", detail: "чтобы не сдвинуть случайно", isOn: planOnly($prefs.lockWalls))
        choice("Пол", selection: planStyleBinding, segments: StudioPlanStyle.allCases.map { PillSegment($0.title, value: $0) })
        Rectangle().fill(Theme.hairline).frame(height: 1)
        choice("Размеры в", selection: $prefs.units, segments: StudioUnits.allCases.map { PillSegment($0.title, value: $0) })
    }

    @ViewBuilder private var snapRows: some View {
        row("К стенам", detail: "мебель и двери прилипают к стене", isOn: $prefs.snapWalls)
        row("К предметам", detail: "встают вплотную и по одной линии", isOn: $prefs.snapObjects)
        row(String(format: "К сетке %@".tr, StudioNumber.length(StudioPrefs.gridStep, units: prefs.units)), last: true, isOn: $prefs.snapGrid)
    }

    private func choice<Value: Hashable>(_ title: String, selection: Binding<Value>, segments: [PillSegment<Value>]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(title.tr).maketFont(17, .semibold).foregroundStyle(Theme.ink).fixedSize()
                Spacer(minLength: 8)
                PillSegmented(selection: selection, segments: segments, style: .neutral).frame(width: 196)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title.tr).maketFont(17, .semibold).foregroundStyle(Theme.ink)
                PillSegmented(selection: selection, segments: segments, style: .neutral)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
    }

    // MARK: Привязки к студии

    private var planNote: String? { studio.mode == .plan ? nil : "покажем на чертеже" }

    private var planStyleBinding: Binding<StudioPlanStyle> {
        Binding(get: { planStyle }, set: { fresh in
            planStyle = fresh
            toPlan()
        })
    }

    /// Мебель прячется и на плане, и в 3D.
    private var furniture: Binding<Bool> {
        let studio = studio
        return Binding(get: { studio.layers.furniture && !StudioPrefs.shared.hideFurniture },
                       set: { StudioPrefs.shared.setHideFurniture(!$0, studio: studio) })
    }

    private func scanLayer(_ layer: RoomModelItem.Layer) -> Binding<Bool> {
        let studio = studio
        return Binding(get: { studio.scanLayers.first { $0.layer == layer }?.on ?? false },
                       set: { on in studio.setScanLayer(layer, on: on) })
    }

    /// Замок стен и размеры видны только на чертеже: включили из 3D — студия сама показывает его, результат сразу на виду.
    private func planOnly(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { fresh in
            value.wrappedValue = fresh
            if fresh { toPlan() }
        })
    }

    private func toPlan() {
        guard studio.mode != .plan, !studio.rooms.isEmpty else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)) { studio.mode = .plan }
    }
}

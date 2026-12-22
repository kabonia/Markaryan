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

// MARK: - Лист «Вид и привязки» (из меню «Ещё»)

/// Лист по макету: ручка, заголовок 20, «ПРИВЯЗКИ» (3 строки), «ПЛАН» (4 строки) и «Единицы» — плоские строки 52 pt
/// с тонкими линиями, без карточек. Открывается ровно по высоте содержимого (на телефоне 390×844 — без прокрутки),
/// план над листом остаётся живым: переключатель сразу виден на нём, помощник «Скажите, что сделать» доступен.
struct StudioSettingsSheet: View {
    @ObservedObject var studio: ProStudioController
    /// Высота листа на экране, pt (0 — лист закрыт): хозяин экрана вписывает план в полосу над листом.
    var onHeight: ((CGFloat) -> Void)? = nil
    @ObservedObject private var prefs = StudioPrefs.shared
    /// «Вид плана»: цвета комнат по назначению или текстуры пола — тот же ключ, что читает план.
    @AppStorage(StudioPlanStyle.key) private var planStyle = StudioPlanStyle.colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Высота содержимого; до первого замера — оценка (7 строк, вид плана, 2 раздела, единицы).
    @State private var contentHeight: CGFloat = 0

    private static let estimatedHeight: CGFloat = 612

    private var fittedHeight: CGFloat { contentHeight > 0 ? contentHeight : Self.estimatedHeight }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                sectionLabel("Привязки")
                row("К стенам", detail: "мебель и двери прилипают к стене", isOn: $prefs.snapWalls)
                divider
                row("К предметам", detail: "встают вплотную и по одной линии", isOn: $prefs.snapObjects)
                divider
                row(String(format: "К сетке %@".tr, StudioNumber.length(StudioPrefs.gridStep, units: prefs.units)), detail: nil, isOn: $prefs.snapGrid)
                sectionLabel("План", note: studio.mode == .plan || studio.rooms.isEmpty ? nil : "замок и размеры — на 2D‑плане")
                row("Закрепить стены", detail: "чтобы не сдвинуть стену случайно", isOn: planOnly($prefs.lockWalls))
                divider
                row("Скрыть мебель", detail: "видны только стены и проёмы", isOn: hideFurniture)
                divider
                row("Размеры внутри комнат", detail: nil, isOn: planOnly($prefs.dimsInside))
                divider
                row("Размеры снаружи", detail: "по наружной грани стен", isOn: planOnly($prefs.dimsOutside))
                divider
                planStyleRow
                unitsRow
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 12)
            .background {
                GeometryReader { box in
                    Color.clear
                        .onAppear { measured(box.size.height) }
                        .onChange(of: box.size.height) { _, height in measured(height) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.panel.ignoresSafeArea())
        .presentationDetents([.height(fittedHeight), .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(fittedHeight)))
        .presentationBackground(Theme.panel)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
        .onDisappear { onHeight?(0) }
    }

    private func measured(_ height: CGFloat) {
        let rounded = height.rounded(.up)
        guard rounded > 0, abs(rounded - contentHeight) > 0.5 else { return }
        contentHeight = rounded
        onHeight?(rounded)
    }

    // MARK: Шапка и разделы

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Вид и привязки").maketFont(20, .heavy, relativeTo: .title3).tracking(-0.4).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button { Haptics.tap(); dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 34, height: 34).background(Theme.panelRaised, in: MaketPlate())
                    .tapArea(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
    }

    /// «ПРИВЯЗКИ», «ПЛАН»: 12 pt, жирно, разрядка; справа — тихое пояснение (в 3D: что видно только на плане).
    private func sectionLabel(_ title: String, note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.tr)
                .maketFont(13, .heavy, relativeTo: .footnote)
                .foregroundStyle(Theme.muted)
                .accessibilityAddTraits(.isHeader)
            if let note {
                Spacer(minLength: 4)
                Text(note.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.faint)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 2)
    }

    /// Плоская строка: заголовок 15, пояснение 12, переключатель справа; высота от 52 pt.
    private func row(_ title: String, detail: String?, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Theme.accent)
        .frame(minHeight: 52)
    }

    private var divider: some View {
        Rectangle().fill(Theme.stroke).frame(height: 0.75)
    }

    private var unitsRow: some View {
        HStack(spacing: 12) {
            Text("Единицы").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            PillSegmented(selection: $prefs.units,
                          segments: StudioUnits.allCases.map { PillSegment($0.title, value: $0) },
                          style: .neutral)
                .frame(width: 192)
        }
        .frame(minHeight: 52)
        .padding(.top, 10)
    }

    /// «Вид плана»: цвета комнат или текстуры пола; из 3D переключатель переводит на план, как замок и размеры.
    private var planStyleRow: some View {
        HStack(spacing: 12) {
            Text("Вид плана").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            PillSegmented(selection: planStyleBinding,
                          segments: StudioPlanStyle.allCases.map { PillSegment($0.title, value: $0) },
                          style: .neutral)
                .frame(width: 192)
        }
        .frame(minHeight: 52)
    }

    private var planStyleBinding: Binding<StudioPlanStyle> {
        let studio = studio
        let animation: Animation? = reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)
        return Binding(get: { planStyle }, set: { fresh in
            planStyle = fresh
            if studio.mode != .plan, !studio.rooms.isEmpty {
                withAnimation(animation) { studio.mode = .plan }
            }
        })
    }

    // MARK: Привязки к студии

    /// «Скрыть мебель» прячет предметы и в 3D (слой студии).
    private var hideFurniture: Binding<Bool> {
        Binding(get: { prefs.hideFurniture }, set: { prefs.setHideFurniture($0, studio: studio) })
    }

    /// Замок стен и размеры видны только на плане: из 3D переключатель сам переводит студию на план — результат сразу на виду.
    private func planOnly(_ value: Binding<Bool>) -> Binding<Bool> {
        let studio = studio
        let animation: Animation? = reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)
        return Binding(get: { value.wrappedValue }, set: { fresh in
            value.wrappedValue = fresh
            if studio.mode != .plan, !studio.rooms.isEmpty {
                withAnimation(animation) { studio.mode = .plan }
            }
        })
    }
}

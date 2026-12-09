import SwiftUI

// MARK: - «Вид и привязки» студии: привязки, вид плана, единицы. Всё хранится в UserDefaults («studio.prefs.<имя>»).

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
        case .m: return PlanEditor.meters(meters) + " " + "м".tr
        case .mm: return String(format: "%lld мм".tr, Self.whole(meters * 1000))
        }
    }

    /// Число без единицы — подписи стен на плане и поля ввода: «220», «2,20», «2200».
    func number(_ meters: Double) -> String {
        switch self {
        case .cm: return "\(Self.whole(meters * 100))"
        case .m: return PlanEditor.meters(meters)
        case .mm: return "\(Self.whole(meters * 1000))"
        }
    }

    /// Два размера: «220 × 95 см», «2,20 × 0,95 м», «2200 × 950 мм».
    func pair(_ a: Double, _ b: Double) -> String {
        switch self {
        case .cm: return String(format: "%lld × %lld см".tr, Self.whole(a * 100), Self.whole(b * 100))
        case .m: return String(format: "%@ × %@ м".tr, PlanEditor.meters(a), PlanEditor.meters(b))
        case .mm: return String(format: "%lld × %lld мм".tr, Self.whole(a * 1000), Self.whole(b * 1000))
        }
    }

    /// Число из поля — в метрах: «220» при см → 2,2. Единица в самом тексте («2,2 м», «95 см») важнее выбранной.
    func meters(from text: String) -> Double? {
        let lower = text.lowercased()
        if lower.contains("м") || lower.contains("m") { return PlanEditor.parseMeters(text) }
        let digits = String(lower.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." })
        guard !digits.isEmpty, let value = Double(digits), value.isFinite else { return nil }
        return value / factor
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

    private init() {
        snapWalls = Self.flag("snapWalls", true)
        snapObjects = Self.flag("snapObjects", true)
        snapGrid = Self.flag("snapGrid", false)
        lockWalls = Self.flag("lockWalls", false)
        hideFurniture = Self.flag("hideFurniture", false)
        dimsInside = Self.flag("dimsInside", true)
        dimsOutside = Self.flag("dimsOutside", false)
        units = StudioUnits(rawValue: UserDefaults.standard.string(forKey: Self.key("units")) ?? "") ?? .cm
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

struct StudioSettingsSheet: View {
    @ObservedObject var studio: ProStudioController
    @ObservedObject private var prefs = StudioPrefs.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPanelHeader(title: "Вид и привязки", close: { dismiss() })
                section("ПРИВЯЗКИ") {
                    row("К стенам", detail: "мебель и двери прилипают к стене", isOn: $prefs.snapWalls)
                    divider
                    row("К предметам", detail: "встают вплотную и по одной линии", isOn: $prefs.snapObjects)
                    divider
                    row("К сетке 10 см", detail: nil, isOn: $prefs.snapGrid)
                }
                section("ПЛАН") {
                    row("Закрепить стены", detail: "чтобы не сдвинуть стену случайно", isOn: $prefs.lockWalls)
                    divider
                    row("Скрыть мебель", detail: "видны только стены и проёмы", isOn: hideFurniture)
                    divider
                    row("Размеры внутри комнат", detail: nil, isOn: $prefs.dimsInside)
                    divider
                    row("Размеры снаружи", detail: nil, isOn: $prefs.dimsOutside)
                }
                unitsRow
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.fraction(0.78), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
    }

    /// «Скрыть мебель» прячет предметы и в 3D (слой студии).
    private var hideFurniture: Binding<Bool> {
        Binding(get: { prefs.hideFurniture }, set: { prefs.setHideFurniture($0, studio: studio) })
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr)
                .font(.system(size: 12.5, weight: .bold)).tracking(0.6)
                .foregroundStyle(Theme.muted)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .softCard(radius: 20)
        }
    }

    private func row(_ title: String, detail: String?, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail.tr).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Theme.accent)
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
        .padding(.vertical, 4)
    }

    private var divider: some View {
        Rectangle().fill(Theme.stroke).frame(height: 0.75).padding(.leading, 16)
    }

    private var unitsRow: some View {
        HStack(spacing: 12) {
            Text("Единицы").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            PillSegmented(selection: $prefs.units,
                          segments: StudioUnits.allCases.map { PillSegment($0.title, value: $0) },
                          style: .neutral)
                .frame(width: 186)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 62)
        .softCard(radius: 20)
    }
}

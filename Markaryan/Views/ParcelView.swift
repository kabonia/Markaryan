import SwiftUI
import MapKit
import CoreLocation

/// «Макет дома снаружи» → «Участок»: два шага — данные из выписки ЕГРН и проверка, можно ли строить жилой дом.
/// Участок сохраняется и уходит в пакет скана. Кадастровую карту убрали: Росреестр не отвечает приложениям.
struct ParcelView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    /// Страницей (PlaceScreen): стек и «Назад» уже есть; листом — свой стек и «Готово».
    var embedded = false
    @State private var parcel: CadastralParcel?
    /// Объект, чей это участок.
    @State private var object: UUID?
    @State private var number = ""
    @State private var area = ""
    @State private var category = Self.categories[0]
    @State private var use = Self.uses[0]
    @State private var camera: MapCameraPosition = .automatic
    @FocusState private var typing: Bool

    static let categories = ["Земли населённых пунктов", "Земли сельскохозяйственного назначения", "Земли промышленности", "Другое"]
    static let uses = ["Для индивидуального жилищного строительства", "Для ведения личного подсобного хозяйства", "Ведение садоводства",
                       "Для сельскохозяйственного производства", "Другое"]

    private var areaValue: Double? { CalculationEngine.parse(area).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        SheetStack(on: !embedded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header.appearStagger(index: 0)
                    StepsBar(steps: ["Данные", "Проверка"], current: parcel == nil ? 0 : 1,
                             hint: parcel == nil ? "введите площадь и вид использования из выписки ЕГРН" : "смотрите, можно ли строить дом")
                    FeatureGuideCard(.parcel)
                    StepCard(number: 1, title: "Данные из выписки ЕГРН") {
                        Text("Возьмите выписку ЕГРН или договор: там площадь, категория земли и вид разрешённого использования.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        TextField("Площадь, м²", text: $area)
                            .keyboardType(.decimalPad).focused($typing)
                            .foregroundStyle(Theme.ink).padding(14).fieldSurface(14, focused: typing)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Категория земли").font(.footnote).foregroundStyle(Theme.muted)
                            Picker("Категория земли", selection: $category) { ForEach(Self.categories, id: \.self) { Text($0.tr).tag($0) } }
                                .pickerStyle(.menu).tint(Theme.ink)
                            Text("Вид разрешённого использования").font(.footnote).foregroundStyle(Theme.muted)
                            Picker("Вид разрешённого использования", selection: $use) { ForEach(Self.uses, id: \.self) { Text($0.tr).tag($0) } }
                                .pickerStyle(.menu).tint(Theme.ink)
                        }
                        TextField("Кадастровый номер (можно не вводить)", text: $number)
                            .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing)
                            .foregroundStyle(Theme.ink).padding(14).fieldSurface(14, focused: typing)
                        PrimaryButton(title: "Проверить участок", icon: "checkmark.seal") { save() }
                    }
                    if let parcel {
                        check(parcel).transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(20)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: parcel?.cadNumber)
            .screenBackground()
            .navigationTitle("Участок")
            .featureIntro(.parcel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if !embedded { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } } }
            .onAppear(perform: fill)
        }
    }

    /// Крупный заголовок с объёмной иконкой и итогом проверки.
    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            GradientIconTile("map.fill", palette: .green, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text("Участок").screenTitleStyle()
                Text("Можно ли строить жилой дом").captionStyle()
            }
            Spacer(minLength: 0)
            if let parcel {
                let findings = ParcelRules.check(parcel: parcel, buildings: [])
                let problems = findings.filter { $0.level == .problem }.count
                // Есть предупреждение — не обещаем «Можно строить».
                let doubts = problems == 0 && findings.contains { $0.level == .warning }
                StatusTag(problems > 0 ? "Есть ограничения" : (doubts ? "Проверьте" : "Можно строить"),
                          kind: problems > 0 ? .danger : (doubts ? .warning : .success),
                          icon: problems == 0 && !doubts ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
            }
        }
    }

    private func check(_ parcel: CadastralParcel) -> some View {
        StepCard(number: 2, title: "Проверка") {
            if !parcel.isEmpty {
                Map(position: $camera) {
                    MapPolygon(coordinates: parcel.outline.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) })
                        .foregroundStyle(Theme.mint.opacity(0.22))
                        .stroke(Theme.mint, lineWidth: 2.5)
                }
                .mapStyle(.hybrid)
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(alignment: .topLeading) {
                    HeroTag(title: parcel.cadNumber).padding(10).allowsHitTesting(false)
                }
                .overlay(alignment: .bottomTrailing) {
                    if let a = parcel.areaDocument {
                        Text("\(ParcelRules.format(a)) м²").font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 7).glassSurface(in: MaketPlate()).padding(10)
                    }
                }
                .onAppear {
                    let c = parcel.centroid
                    camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), latitudinalMeters: 160, longitudinalMeters: 160))
                }
            }
            ForEach(ParcelRules.check(parcel: parcel, buildings: [])) { finding in FindingRow(finding: finding) }
            // Без границы участка отступы и застройку считать не по чему — не обещаем.
            if !parcel.isEmpty {
                Text("Отступы дома от границ и процент застройки посчитаются, когда снимете макет дома снаружи.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }

    private func fill() {
        if object == nil {
            let current = store.activeProjectID ?? AppStore.looseWorkID
            object = current
            parcel = ParcelStore.load(current)
        }
        guard let parcel else { return }
        number = parcel.cadNumber == "без номера" ? "" : parcel.cadNumber
        // Без разделителя тысяч: «1,200» прочиталось бы как 1,2 м².
        area = parcel.areaDocument.map { $0 == $0.rounded() ? String(format: "%.0f", $0) : String(format: "%.1f", $0).replacingOccurrences(of: ".", with: ",") } ?? ""
        if let value = parcel.category, Self.categories.contains(value) { category = value }
        if let value = parcel.permittedUse, Self.uses.contains(value) { use = value }
    }

    private func save() {
        typing = false
        let cleaned = number.trimmingCharacters(in: .whitespaces)
        var saved = CadastralParcel(cadNumber: cleaned.isEmpty ? "без номера" : cleaned, areaDocument: areaValue,
                                    category: category, permittedUse: use, outline: [], source: "Вручную (выписка ЕГРН)")
        // Граница, если она уже была (снята раньше), остаётся.
        if let old = parcel, !old.isEmpty, old.cadNumber == saved.cadNumber { saved.outline = old.outline }
        parcel = saved
        ParcelStore.save(saved, object: object ?? AppStore.looseWorkID)
        Haptics.success()
    }
}

extension URL: Identifiable { public var id: String { absoluteString } }

struct FindingRow: View {
    let finding: ParcelFinding

    private var icon: (String, IconPalette) {
        switch finding.level {
        case .ok: return ("checkmark", .green)
        case .warning: return ("exclamationmark", .amber)
        case .problem: return ("xmark", .pink)
        case .info: return ("info", .blue)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(icon.0, palette: icon.1, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                if !finding.detail.isEmpty { Text(finding.detail.tr).font(.footnote).foregroundStyle(Theme.muted) }
                if let norm = finding.norm { Text(norm).font(.footnote.weight(.medium)).foregroundStyle(Theme.accent) }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 18)
    }
}

/// Участок объекта: у каждого объекта — свой файл в «HouseScans».
enum ParcelStore {
    private static var shared: URL { HouseScanStore.root.appendingPathComponent("parcel.json") }
    private static func url(_ object: UUID) -> URL { HouseScanStore.root.appendingPathComponent("parcel-" + object.uuidString + ".json") }

    /// Участок прежних версий был один на все объекты — он остаётся у объекта, который открыт сейчас.
    private static func adoptShared(_ object: UUID) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: shared.path), !fm.fileExists(atPath: url(object).path) else { return }
        try? fm.moveItem(at: shared, to: url(object))
    }

    static func remove(_ object: UUID) { try? FileManager.default.removeItem(at: url(object)) }

    static func load(_ id: UUID?) -> CadastralParcel? {
        let object = id ?? AppStore.looseWorkID
        adoptShared(object)
        guard let data = try? Data(contentsOf: url(object)) else { return nil }
        return try? JSONDecoder().decode(CadastralParcel.self, from: data)
    }
    static func save(_ parcel: CadastralParcel, object: UUID) {
        try? FileManager.default.createDirectory(at: HouseScanStore.root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(parcel).write(to: url(object), options: .atomic)
    }
}

/// Точная геопозиция (до 10–20 м) — для поиска участка и привязки скана к карте и солнцу.
@MainActor final class PreciseLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    private var best: CLLocation?
    private var timeout: Task<Void, Never>?

    static func current() async -> CLLocation? { await PreciseLocation().locate() }

    private func locate() async -> CLLocation? {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            if manager.authorizationStatus == .notDetermined {
                // Пока человек читает системный вопрос, 8 секунд не идут (раньше позиция терялась, если ответить не сразу);
                // запасной предел — 2 минуты, если вопрос так и не закрыли.
                manager.requestWhenInUseAuthorization()
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(120))
                    self?.finish(self?.best)
                }
            } else {
                startUpdates()
            }
        }
    }

    /// До 8 секунд ждём точку точнее 15 м, иначе берём лучшую из полученных.
    private func startUpdates() {
        guard continuation != nil else { return }
        manager.startUpdatingLocation()
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            self?.finish(self?.best)
        }
    }

    private func finish(_ location: CLLocation?) {
        manager.stopUpdatingLocation()
        timeout?.cancel()
        continuation?.resume(returning: location)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: self.startUpdates()
            case .denied, .restricted: self.finish(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            for location in locations where location.horizontalAccuracy >= 0 {
                if self.best == nil || location.horizontalAccuracy < self.best!.horizontalAccuracy { self.best = location }
            }
            if let best = self.best, best.horizontalAccuracy <= 15 { self.finish(best) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in if self.best == nil { self.finish(nil) } }
    }
}


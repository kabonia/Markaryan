import SwiftUI
import MapKit
import CoreLocation

/// «3D‑обмер дома» → «Участок»: два шага — данные из выписки ЕГРН и проверка, можно ли строить жилой дом.
/// Участок сохраняется и уходит в пакет скана. Кадастровую карту убрали: Росреестр не отвечает приложениям.
struct ParcelView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var parcel: CadastralParcel? = ParcelStore.load()
    @State private var number = ""
    @State private var area = ""
    @State private var category = Self.categories[0]
    @State private var use = Self.uses[0]
    @State private var camera: MapCameraPosition = .automatic
    @FocusState private var typing: Bool

    static let categories = ["Земли населённых пунктов", "Земли сельскохозяйственного назначения", "Земли промышленности", "Другое"]
    static let uses = ["Для индивидуального жилищного строительства", "Для ведения личного подсобного хозяйства", "Ведение садоводства",
                       "Для сельскохозяйственного производства", "Другое"]

    private var areaValue: Double? { Double(area.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    StepsBar(steps: ["Данные", "Проверка"], current: parcel == nil ? 0 : 1,
                             hint: parcel == nil ? "введите площадь и вид использования из выписки ЕГРН" : "смотрите, можно ли строить дом")
                    FeatureGuideCard(.parcel)
                    StepCard(number: 1, title: "Данные из выписки ЕГРН") {
                        Text("Возьмите выписку ЕГРН или договор: там площадь, категория земли и вид разрешённого использования.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        TextField("Площадь, м²", text: $area)
                            .keyboardType(.decimalPad).focused($typing)
                            .padding(12).background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Категория земли").font(.caption).foregroundStyle(Theme.muted)
                            Picker("Категория земли", selection: $category) { ForEach(Self.categories, id: \.self) { Text($0.tr).tag($0) } }
                                .pickerStyle(.menu).tint(Theme.ink)
                            Text("Вид разрешённого использования").font(.caption).foregroundStyle(Theme.muted)
                            Picker("Вид разрешённого использования", selection: $use) { ForEach(Self.uses, id: \.self) { Text($0.tr).tag($0) } }
                                .pickerStyle(.menu).tint(Theme.ink)
                        }
                        TextField("Кадастровый номер (можно не вводить)", text: $number)
                            .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing)
                            .padding(12).background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                        PrimaryButton(title: "Проверить участок", icon: "checkmark.seal") { save() }
                    }
                    if let parcel { check(parcel) }
                }
                .padding(20)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
            .navigationTitle("Участок")
            .featureIntro(.parcel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
            .onAppear(perform: fill)
        }
    }

    private func check(_ parcel: CadastralParcel) -> some View {
        StepCard(number: 2, title: "Проверка") {
            if !parcel.isEmpty {
                Map(position: $camera) {
                    MapPolygon(coordinates: parcel.outline.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) })
                        .foregroundStyle(Theme.gold.opacity(0.18))
                        .stroke(Theme.gold, lineWidth: 2)
                }
                .mapStyle(.hybrid)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onAppear {
                    let c = parcel.centroid
                    camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), latitudinalMeters: 160, longitudinalMeters: 160))
                }
            }
            ForEach(ParcelRules.check(parcel: parcel, buildings: [])) { finding in FindingRow(finding: finding) }
            Text("Отступы дома от границ и процент застройки посчитаются после 3D‑обмера дома.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
    }

    private func fill() {
        guard let parcel else { return }
        number = parcel.cadNumber == "без номера" ? "" : parcel.cadNumber
        area = parcel.areaDocument.map { ParcelRules.format($0) } ?? ""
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
        ParcelStore.save(saved)
        Haptics.success()
    }
}

extension URL: Identifiable { public var id: String { absoluteString } }

struct FindingRow: View {
    let finding: ParcelFinding

    private var icon: (String, Color) {
        switch finding.level {
        case .ok: return ("checkmark.circle.fill", Theme.success)
        case .warning: return ("exclamationmark.triangle.fill", Theme.gold)
        case .problem: return ("xmark.octagon.fill", Theme.danger)
        case .info: return ("info.circle.fill", Theme.sky)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon.0).foregroundStyle(icon.1)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title.tr).font(.subheadline.weight(.semibold))
                if !finding.detail.isEmpty { Text(finding.detail.tr).font(.caption).foregroundStyle(Theme.muted) }
                if let norm = finding.norm { Text(norm).font(.caption2).foregroundStyle(Theme.gold) }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).panelCard(14)
    }
}

/// Последний найденный участок (один файл в «HouseScans»).
enum ParcelStore {
    private static var url: URL { HouseScanStore.root.appendingPathComponent("parcel.json") }
    static func load() -> CadastralParcel? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CadastralParcel.self, from: data)
    }
    static func save(_ parcel: CadastralParcel) {
        try? FileManager.default.createDirectory(at: HouseScanStore.root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(parcel).write(to: url)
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
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.startUpdatingLocation() }
            // До 8 секунд ждём точку точнее 15 м, иначе берём лучшую из полученных.
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                self?.finish(self?.best)
            }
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
            case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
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


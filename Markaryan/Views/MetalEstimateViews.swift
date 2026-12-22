import SwiftUI

// MARK: - «Металлоконструкции»: canopy, frame building or fence → steel by the profile, works, machines, delivery

struct MetalParams: Codable, Equatable {
    var type = "canopy"
    var length = 6.0
    var width = 4.0
    var height = 2.7
    var roof = "single"
    var cover = "polycarb"
    var walls = "profwall"
    var floor = true
    var gates = 1
    var wickets = 1
    var doors = 1
    var filling = "profwall"
    var paint = true
    var vat = false
    /// Налоговый режим исполнителя (`TaxMode.rawValue`); nil — сохранено раньше: по флагу `vat`.
    var taxMode: String? = nil
    var contingency = 5.0

    init() {}

    /// Сохранённые раньше параметры открываются без потерь: каждое поле читается отдельно, нет поля — значение по умолчанию.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        type = v(.type, "canopy"); length = v(.length, 6); width = v(.width, 4); height = v(.height, 2.7)
        roof = v(.roof, "single"); cover = v(.cover, "polycarb"); walls = v(.walls, "profwall"); floor = v(.floor, true)
        gates = v(.gates, 1); wickets = v(.wickets, 1); doors = v(.doors, 1); filling = v(.filling, "profwall"); paint = v(.paint, true)
        vat = v(.vat, false); taxMode = v(.taxMode, nil as String?); contingency = v(.contingency, 5)
    }

    /// Режим налогов сметы: выбранный, у старых параметров — «НДС 22 % сверху» по флагу `vat`.
    var tax: TaxMode { TaxMode(parsing: taxMode) ?? (vat ? .vatOnTop : .noVAT) }

    func payload(city: String, region: UserRegion?) -> [String: Any] {
        var body: [String: Any] = [
            "type": type, "length": length, "width": width, "height": height, "roof": roof, "cover": cover, "walls": walls,
            "floor": floor, "gates": gates, "wickets": wickets, "doors": doors, "filling": filling, "paint": paint, "city": city,
            // Старый сервер читает только `vat` (22 % сверху), новый — `taxMode`.
            "options": ["vat": tax == .vatOnTop, "taxMode": tax.serverValue, "contingencyPct": contingency],
        ]
        if let lat = region?.latitude, let lon = region?.longitude { body["lat"] = lat; body["lon"] = lon }
        return body
    }
}

enum MetalOptions {
    static let type = [("canopy", "Навес"), ("hangar", "Ангар / склад"), ("fence", "Забор")]
    static let roof = [("single", "Односкатная"), ("gable", "Двускатная"), ("arch", "Арочная")]
    static let cover = [("polycarb", "Поликарбонат"), ("profroof", "Профнастил"), ("metaltile", "Металлочерепица")]
    static let walls = [("profwall", "Профлист (холодный)"), ("sandwich", "Сэндвич‑панели (тёплый)"), ("open", "Без стен")]
    static let filling = [("profwall", "Профнастил"), ("picket", "Евроштакетник"), ("mesh3d", "3D‑сетка")]
    static let note = ["canopy": "Навес для машины, террасы или площадки: стойки на бетонных опорах, стропила или фермы, обрешётка, кровля, водосток.",
                       "hangar": "Каркасное здание — склад, ангар, гараж, мастерская: рамы с шагом 6 м на фундаментах, прогоны, стены и кровля, ворота, пол.",
                       "fence": "Забор на столбах 60×60 с шагом 2,5 м, лаги, заполнение, ворота и калитки."]
}

struct MetalEstimateParamsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("metalParams.v1") private var saved = ""
    @State private var p = MetalParams()
    @State private var lengthText = "6"
    @State private var widthText = "4"
    @State private var heightText = "2,7"
    @State private var busy = false
    @State private var error: String?
    @State private var result: DocEstimateResult?
    @FocusState private var focused: String?

    private var fence: Bool { p.type == "fence" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    GradientIconTile("wrench.and.screwdriver.fill", palette: .teal, size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        KickerLabel("Металлоконструкции")
                        Text("Посчитаем по весу металла").font(.system(.title, weight: .heavy)).tracking(-0.8).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                StepsBar(steps: ["Опишите конструкцию", "Смета"], current: busy || result != nil ? 1 : 0,
                         hint: busy ? "считаем смету…" : "впишите размеры и выберите профиль — внизу «Рассчитать смету»")
                FeatureGuideCard(.metalEstimate)
                RegionChip()
                Text("Металл считается по длине каждого профиля и весу метра, работа — по тоннам, окраска — по площади поверхности. Цены — реальные предложения вашего города, раз в неделю.")
                    .font(.subheadline).foregroundStyle(Theme.muted)

                ParamCard("Что строим", icon: "square.on.square.dashed", palette: .teal) {
                    OptionChips(MetalOptions.type, selection: $p.type)
                    Text((MetalOptions.note[p.type] ?? "").tr).font(.footnote).foregroundStyle(Theme.muted)
                }
                ParamCard("Размеры", icon: "ruler.fill", palette: .blue) {
                    HStack(spacing: 12) {
                        NumberInputField(title: fence ? "Длина забора, м" : "Длина, м", text: $lengthText, id: "length", focused: $focused)
                        if !fence { NumberInputField(title: "Ширина, м", text: $widthText, id: "width", focused: $focused) }
                        NumberInputField(title: fence ? "Высота, м" : "Высота, м", text: $heightText, id: "height", focused: $focused)
                    }
                    Text(fence ? "Площадь заполнения \(CalculationEngine.format(p.length * p.height)) м²" : "Площадь \(CalculationEngine.format(p.length * p.width)) м²")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    if let sizeLimitNote { Label(sizeLimitNote, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
                }
                switch p.type {
                case "canopy":
                    ParamCard("Кровля", icon: "house.fill", palette: .blue) {
                        OptionChips(MetalOptions.roof, selection: $p.roof)
                        OptionChips(MetalOptions.cover, selection: $p.cover)
                    }
                case "hangar":
                    ParamCard("Стены и кровля", icon: "building.2.fill", palette: .amber) { OptionChips(MetalOptions.walls, selection: $p.walls) }
                    ParamCard("Ворота, двери, пол", icon: "door.garage.closed", palette: .orange) {
                        Stepper("Секционные ворота 4×4 м: \(p.gates)", value: $p.gates, in: 0...6)
                        Stepper("Входные двери: \(p.doors)", value: $p.doors, in: 0...6)
                        Toggle("Бетонный пол", isOn: $p.floor)
                    }
                default:
                    ParamCard("Заполнение", icon: "square.grid.3x3.fill", palette: .slate) { OptionChips(MetalOptions.filling, selection: $p.filling) }
                    ParamCard("Ворота и калитки", icon: "door.left.hand.open", palette: .orange) {
                        Stepper("Распашные ворота 4 м: \(p.gates)", value: $p.gates, in: 0...6)
                        Stepper("Калитки: \(p.wickets)", value: $p.wickets, in: 0...6)
                    }
                }
                ParamCard("Защита и начисления", icon: "shield.lefthalf.filled", palette: .green) {
                    Toggle("Грунтовка и окраска металла", isOn: $p.paint)
                    taxPicker
                    Stepper("Непредвиденные: \(Int(p.contingency)) %", value: $p.contingency, in: 0...20)
                }

                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger) }
                if busy {
                    HStack(spacing: 10) { ProgressView().tint(Theme.accent); Text("Считаем металл и цены…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
                        .frame(maxWidth: .infinity).padding(16).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)).shimmer()
                } else {
                    PrimaryButton(title: "Рассчитать смету", icon: "sparkles") { Task { await calculate() } }
                        .disabled(!canCalculate).opacity(canCalculate ? 1 : 0.5)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground(mesh: false)
        .navigationTitle("Металлоконструкции").navigationBarTitleDisplayMode(.inline).featureIntro(.metalEstimate)
        .helperScreen("Смета металлоконструкций", details: "\(MetalOptions.type.first { $0.0 == p.type }?.1 ?? ""): \(CalculationEngine.format(p.length))×\(CalculationEngine.format(p.width))×\(CalculationEngine.format(p.height)) м")
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } } }
        .navigationDestination(item: $result) { r in DocEstimateResultView(result: r) }
        .onAppear(perform: load)
        .onChange(of: p) { _, new in if let data = try? JSONEncoder().encode(new) { saved = String(decoding: data, as: UTF8.self) } }
        .onChange(of: lengthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.length = min(x, 200) } }
        .onChange(of: widthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.width = min(x, 48) } }
        .onChange(of: heightText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.height = min(x, 12) } }
        .task { await store.ensureRegion() }
    }

    /// Налоги вместо переключателя НДС: самозанятый, УСН с НДС 5 / 7 %, НДС 22 % сверху или в том числе (как в смете дома).
    private var taxPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Налоги").foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Picker("Налоги", selection: Binding(get: { p.tax }, set: { mode in
                    p.taxMode = mode.rawValue
                    p.vat = mode == .vatOnTop
                }).animation()) {
                    ForEach(TaxMode.allCases) { mode in Text(mode.title.tr).tag(mode) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Theme.accent)
            }
            Text(p.tax.estimateHint.tr).font(.footnote).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Больше предела калькулятор берёт предел — сказать об этом, а не обрезать молча.
    private var sizeLimitNote: String? {
        let l = CalculationEngine.parse(lengthText) ?? 0, w = CalculationEngine.parse(widthText) ?? 0, h = CalculationEngine.parse(heightText) ?? 0
        guard l > 200 || (!fence && w > 48) || h > 12 else { return nil }
        return "Считаем не больше 200 м в длину, 48 м в ширину и 12 м в высоту — расчёт идёт по пределу.".tr
    }

    private var canCalculate: Bool {
        let l = CalculationEngine.parse(lengthText) ?? 0, w = CalculationEngine.parse(widthText) ?? 0, h = CalculationEngine.parse(heightText) ?? 0
        return h >= 1 && (fence ? l >= 4 : l >= 2 && w >= 2)
    }

    private func load() {
        if let data = saved.data(using: .utf8), let old = try? JSONDecoder().decode(MetalParams.self, from: data) { p = old }
        lengthText = CalculationEngine.inputText(p.length); widthText = CalculationEngine.inputText(p.width); heightText = CalculationEngine.inputText(p.height)
    }

    private func calculate() async {
        focused = nil; busy = true; error = nil
        defer { busy = false }
        do {
            result = try await HouseEstimateAPI.post("v1/metal/estimate", body: p.payload(city: store.projectCity, region: store.userRegion))
            Haptics.success()
            store.track("metal_estimate_\(p.type)")
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось посчитать. Проверьте интернет и попробуйте ещё раз."
        }
    }
}

import SwiftUI

// MARK: - «Металлоконструкции»: canopy, frame building or fence → steel by the profile, works, machines, delivery

extension MetalParams {
    /// What goes to the server.
    func payload(city: String, region: UserRegion?) -> [String: Any] {
        var body: [String: Any] = [
            "type": type, "length": length, "width": width, "height": height, "roof": roof, "cover": cover, "walls": walls,
            "floor": floor, "gates": gates, "wickets": wickets, "doors": doors, "filling": filling, "paint": paint, "city": city,
            // Старый сервер читает только `vat` (22 % сверху), новый — `taxMode`.
            "options": ["vat": tax == .vatOnTop, "taxMode": tax.serverValue, "contingencyPct": contingency],
        ]
        if let lat = region?.latitude, let lon = region?.longitude { body["lat"] = lat; body["lon"] = lon }
        // Область — для города, которого нет в таблице сервера: иначе работы в Одинцове считаются как в дальнем регионе.
        if let region, !region.region.isEmpty, region.city.trimmingCharacters(in: .whitespacesAndNewlines) == city { body["region"] = region.region }
        return body
    }
}

struct MetalEstimateParamsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("metalParams.v1") private var remembered = ""
    /// Смета, в которой нажали «Изменить»: её свои цены, строки и «не считаем» перейдут в новую.
    private let from: String?
    @StateObject private var live = LiveEstimate()
    @State private var p = MetalParams()
    @State private var lengthText = ""
    @State private var widthText = ""
    @State private var heightText = ""
    @State private var loaded = false
    @State private var moreOpen = false
    @State private var busy = false
    @State private var error: String?
    @State private var kept: KeptEstimate?
    @State private var facts: DocEstimateResult.PriceFacts?
    @State private var cutting = false
    /// Забор на участке через камеру.
    @State private var onSite = false
    @AppStorage("price.noCityAsked") private var cityAsked = false
    @State private var askCity = false
    @FocusState private var focused: String?

    init(from saveID: String? = nil) { from = saveID }

    private var problem: String? {
        p.problem(length: CalculationEngine.parse(lengthText), width: CalculationEngine.parse(widthText), height: CalculationEngine.parse(heightText))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketSegments(selection: $p.type.animation(.snappy), items: MetalOptions.type.map { ($0.0, $0.1, nil) }, fill: true)
                BuildSketchView(sketch: p.sketch, roof: p.type == "fence" ? 0x8C99A8 : p.cover == "metaltile" && p.type == "canopy" ? 0x7C5340 : 0x8C99A8, height: 236)
                LiveSum(live: live, area: p.isFence ? nil : p.length * p.width, note: p.isFence ? String(format: "%@ забора".tr, Units.length(p.length)) : Units.area(p.length * p.width, digits: 0))
                if p.isFence { MaketButton(title: "Поставить на участке камерой", icon: "camera.viewfinder", primary: false, fill: true) { focused = nil; onSite = true } }
                sizeRulers
                kindCards
                LiveSections(live: live)
                PriceCityRow()
                note(MetalOptions.note[p.type] ?? "")
                moreCard
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
                if CADCanopy(p) != nil { MaketActionGroup { CuttingRow { focused = nil; cutting = true } } }
                note("Металл считаем по длине каждого профиля и весу метра, работу — по тоннам, окраску — по площади.")
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .maketPinned { bar }
        .screenBackground()
        .pageTitle("Навес, ангар, забор").featureIntro(.metalEstimate)
        .helperScreen("Навес, ангар, забор", details: "\(MetalOptions.type.first { $0.0 == p.type }?.1 ?? ""): \(CalculationEngine.format(p.length))×\(CalculationEngine.format(p.width))×\(CalculationEngine.format(p.height)) м")
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } } }
        .navigationDestination(item: $kept) { kept in PlaceStep { KeptEstimateView(kept: kept) } }
        .sheet(isPresented: $cutting) { CADCanopySheet(canopy: CADCanopy(p) ?? CADCanopy(), title: "Навес") }
        .fullScreenCover(isPresented: $onSite) {
            FenceOnSite(params: $p, live: live) { meters in lengthText = CalculationEngine.inputText(meters) }
                .onAppear { heightText = CalculationEngine.inputText(p.height) }
                .onDisappear { heightText = CalculationEngine.inputText(p.height); count() }
        }
        .noCityDialog(isPresented: $askCity) { Task { await calculate() } }
        .onAppear(perform: load)
        .task(id: store.priceCity.city) { facts = await store.housePriceFacts() }
        .onChange(of: p) { _, now in
            guard loaded else { return }
            if from == nil { remembered = OwnEstimate.answers(now) }
            count()
        }
        .onChange(of: store.priceCity.city) { _, _ in if loaded { count() } }
        .onDisappear { live.stop() }
        .onChange(of: lengthText + p.type) { _, _ in if let x = CalculationEngine.parse(lengthText), x > 0 { p.length = min(x, p.longest) } }
        .onChange(of: widthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.width = min(x, 48) } }
        .onChange(of: heightText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.height = min(x, 12) } }
    }

    private func note(_ text: String) -> some View {
        Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var sizeRulers: some View {
        let big = p.type != "canopy"
        return VStack(alignment: .leading, spacing: 8) {
            CalculatorRuler(title: "Длина", unit: "м", id: "length", scale: big ? RulerScale(low: 1, high: p.longest, step: 1) : RulerScale(low: 2, high: 60, step: 0.5, major: 4), text: $lengthText, focused: $focused)
            if !p.isFence {
                CalculatorRuler(title: "Ширина", unit: "м", id: "width", scale: big ? RulerScale(low: 4, high: 48, step: 0.5, major: 4) : RulerScale(low: 2, high: 24, step: 0.5, major: 4), text: $widthText, focused: $focused)
            }
            CalculatorRuler(title: "Высота", unit: "м", id: "height", scale: RulerScale(low: 1, high: 12, step: 0.1), text: $heightText, focused: $focused)
            if let sizeLimitNote { Label(sizeLimitNote, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private var kindCards: some View {
        switch p.type {
        case "canopy":
            ParamCard("Крыша", icon: "house.fill") {
                OptionChips(MetalOptions.roof, selection: $p.roof)
                OptionChips(MetalOptions.cover, selection: $p.cover, title: "Покрытие")
            }
        case "hangar":
            ParamCard("Стены и крыша", icon: "building.2.fill") { OptionChips(MetalOptions.walls, selection: $p.walls) }
            ParamCard("Ворота, двери, пол", icon: "door.garage.closed") {
                Stepper(String(format: "Секционные ворота 4×4 м: %lld".tr, p.gates), value: $p.gates, in: 0...6)
                Stepper(String(format: "Входные двери: %lld".tr, p.doors), value: $p.doors, in: 0...6)
                Toggle("Бетонный пол", isOn: $p.floor)
            }
        default:
            ParamCard("Заполнение", icon: "square.grid.3x3.fill") { OptionChips(MetalOptions.filling, selection: $p.filling) }
            ParamCard("Ворота и калитки", icon: "door.left.hand.open") {
                Stepper(String(format: "Распашные ворота 4 м: %lld".tr, p.gates), value: $p.gates, in: 0...6)
                Stepper(String(format: "Калитки: %lld".tr, p.wickets), value: $p.wickets, in: 0...6)
            }
        }
    }

    private var moreCard: some View {
        DisclosureGroup(isExpanded: $moreOpen) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Грунтовка и окраска металла", isOn: $p.paint)
                SmetaTaxRow(tax: p.tax) { mode in p.taxMode = mode.rawValue; p.vat = mode == .vatOnTop }
                Stepper(String(format: "Непредвиденные: %lld %%".tr, Int(p.contingency)), value: $p.contingency, in: 0...20)
            }
            .padding(.top, 10)
        } label: { SmetaFoldLabel(symbol: "shield.lefthalf.filled", title: "Окраска, налоги и запас", detail: p.paint ? "с окраской" : "без окраски") }
            .disclosureCard()
    }

    /// Больше предела калькулятор берёт предел — сказать об этом, а не обрезать молча.
    private var sizeLimitNote: String? {
        let l = CalculationEngine.parse(lengthText) ?? 0, w = CalculationEngine.parse(widthText) ?? 0, h = CalculationEngine.parse(heightText) ?? 0
        guard l > p.longest || (!p.isFence && w > 48) || h > 12 else { return nil }
        return p.isFence ? "Считаем забор до 1000 м в длину и 12 м в высоту — расчёт идёт по пределу.".tr
            : "Считаем не больше 200 м в длину, 48 м в ширину и 12 м в высоту — расчёт идёт по пределу.".tr
    }

    private var bar: some View {
        VStack(spacing: 8) {
            Text(DocEstimateResult.PriceFacts.freeText(facts, city: store.priceCity.city)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            PrimaryButton(title: busy ? "Считаем…" : live.result == nil ? "Посчитать" : "Сохранить смету", icon: busy ? "hourglass" : live.result == nil ? "function" : "bookmark") {
                focused = nil
                if store.priceCity.isChosen || cityAsked { Task { await calculate() } } else { cityAsked = true; askCity = true }
            }
            .disabled(busy)
            .maketDisabled(busy ? nil : problem, dims: false)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let answers = from.flatMap { id in DocEstimateCenter.shared.saved.first { $0.id == id }?.answers }
        p = OwnEstimate.form(MetalParams.self, from: answers) ?? OwnEstimate.form(MetalParams.self, from: remembered) ?? MetalParams()
        lengthText = CalculationEngine.inputText(p.length)
        widthText = CalculationEngine.inputText(p.width)
        heightText = CalculationEngine.inputText(p.height)
        count()
    }

    /// Сумма на экране: тот же бесплатный расчёт, что и по кнопке, — без сохранения.
    private func count() {
        guard problem == nil else { return }
        live.ask("v1/metal/estimate", p.payload(city: store.priceCity.city, region: store.userRegion))
    }

    private func calculate() async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let result = try await HouseEstimateAPI.post("v1/metal/estimate", body: p.payload(city: store.priceCity.city, region: store.userRegion))
            kept = store.keepEstimate(result, p, from: from)
            Haptics.success()
            store.track("metal_estimate_\(p.type)")
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось посчитать. Проверьте интернет и попробуйте ещё раз."
        }
    }
}

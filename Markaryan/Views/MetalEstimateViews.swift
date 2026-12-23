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
                VStack(alignment: .leading, spacing: 4) {
                    Text("Что строим?").screenTitleStyle().accessibilityAddTraits(.isHeader)
                    Text("выберите, что строим, и впишите размеры").captionStyle()
                }
                VStack(alignment: .leading, spacing: 10) {
                    MaketSegments(selection: $p.type, items: MetalOptions.type.map { ($0.0, $0.1, nil) }, fill: true)
                    note(MetalOptions.note[p.type] ?? "")
                }
                PriceCityRow()
                sizeCard
                kindCards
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
        .navigationTitle("Навес, ангар, забор").navigationBarTitleDisplayMode(.inline).featureIntro(.metalEstimate)
        .helperScreen("Навес, ангар, забор", details: "\(MetalOptions.type.first { $0.0 == p.type }?.1 ?? ""): \(CalculationEngine.format(p.length))×\(CalculationEngine.format(p.width))×\(CalculationEngine.format(p.height)) м")
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } } }
        .navigationDestination(item: $kept) { kept in PlaceStep { KeptEstimateView(kept: kept) } }
        .sheet(isPresented: $cutting) { CADCanopySheet(canopy: CADCanopy(p) ?? CADCanopy(), title: "Навес") }
        .noCityDialog(isPresented: $askCity) { Task { await calculate() } }
        .onAppear(perform: load)
        .task(id: store.priceCity.city) { facts = await store.housePriceFacts() }
        .onChange(of: p) { _, now in if loaded, from == nil { remembered = OwnEstimate.answers(now) } }
        .onChange(of: lengthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.length = min(x, 200) } }
        .onChange(of: widthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.width = min(x, 48) } }
        .onChange(of: heightText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.height = min(x, 12) } }
    }

    private func note(_ text: String) -> some View {
        Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var sizeCard: some View {
        ParamCard("Размеры", icon: "ruler.fill") {
            HStack(alignment: .bottom, spacing: 10) {
                NumberInputField(title: "Длина, м", text: $lengthText, id: "length", focused: $focused)
                if !p.isFence { NumberInputField(title: "Ширина, м", text: $widthText, id: "width", focused: $focused) }
                NumberInputField(title: "Высота, м", text: $heightText, id: "height", focused: $focused)
            }
            note(p.isFence ? String(format: "Площадь заполнения %@ м²".tr, CalculationEngine.format(p.length * p.height))
                 : String(format: "Площадь %@ м²".tr, CalculationEngine.format(p.length * p.width)))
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
        guard l > 200 || (!p.isFence && w > 48) || h > 12 else { return nil }
        return "Считаем не больше 200 м в длину, 48 м в ширину и 12 м в высоту — расчёт идёт по пределу.".tr
    }

    private var bar: some View {
        VStack(spacing: 8) {
            Text(DocEstimateResult.PriceFacts.freeText(facts, city: store.priceCity.city)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            PrimaryButton(title: busy ? "Считаем…" : "Посчитать", icon: busy ? "hourglass" : "function") {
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

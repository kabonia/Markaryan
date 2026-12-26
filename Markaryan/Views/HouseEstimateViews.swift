import SwiftUI

// MARK: - «Смета дома»: a few choices → a full estimate from the geometry and the city's weekly real prices

extension HouseParams {
    /// What goes to the server (and, in words, to the AI estimator for a check by documents).
    func payload(city: String, region: UserRegion?) -> [String: Any] {
        var body: [String: Any] = [
            "length": length, "width": width, "floors": floors, "floorHeights": heights, "floorHeight": heights.first ?? 2.8,
            "basement": ["on": basement, "height": basementHeight, "walls": basementWalls, "insulate": basementInsulate],
            "foundations": foundations, "foundation": foundations.first ?? "strip",
            "walls": walls, "wallThick": thickness, "slabs": slabs,
            "roof": roof, "roofCover": roofCover, "pitch": pitch, "roofInsulation": roofInsulation,
            "facade": facade, "facadeInsulation": ["material": facadeInsulation, "thickness": facadeInsulationThick],
            "sound": ["partitions": soundPartitions, "slabs": soundSlabs],
            "finish": finish, "city": city,
            "engineering": ["electric": electric, "water": water, "sewer": sewer, "heating": heating, "well": well],
            // Старый сервер читает только `vat` (22 % сверху), новый — `taxMode`.
            "options": ["vat": tax == .vatOnTop, "taxMode": tax.serverValue, "contingencyPct": contingency],
        ]
        if bathrooms > 0 { body["bathrooms"] = bathrooms }
        if let lat = region?.latitude, let lon = region?.longitude { body["lat"] = lat; body["lon"] = lon }
        // Область — для коэффициента города, которого нет в таблице сервера (как `RegionPriceFactor` на телефоне).
        if let region, !region.region.isEmpty, region.city.trimmingCharacters(in: .whitespacesAndNewlines) == city.trimmingCharacters(in: .whitespacesAndNewlines) {
            body["region"] = region.region
        }
        return body
    }
}

enum HouseEstimateAPI {
    static func estimate(_ params: HouseParams, city: String, region: UserRegion?) async throws -> DocEstimateResult {
        try await post("v1/house/estimate", body: params.payload(city: city, region: region))
    }

    /// The parameter estimates (house, metal structures): computed on the server from the geometry and the weekly prices.
    static func post(_ path: String, body: [String: Any]) async throws -> DocEstimateResult {
        guard let base = AIServerConfig.marketURL else { throw DocEstimateError.noServer }
        var request = AIServerConfig.request(base, path, method: "POST", timeout: 30)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw DocEstimateError.server(AIErrorText.server(data, status: code))
        }
        return try JSONDecoder().decode(DocEstimateResult.self, from: data)
    }
}

/// «Смета дома»: на виду размеры, этажи, стены и отделка; фундамент, крыша, фасад и инженерия — обычные, свёрнуты одной строкой.
struct HouseEstimateParamsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("houseParams.v1") private var remembered = ""
    /// Размеры обмера «Дом снаружи»; nil — ответы сметы (`from`) или прошлой анкеты.
    private let prefill: HouseParams?
    /// Номер обмера: на его странице будет эта сумма.
    private let house: String?
    /// Когда обмеряли.
    private let date: Date?
    /// Смета, в которой нажали «Изменить»: её свои цены, строки и «не считаем» перейдут в новую.
    private let from: String?

    @StateObject private var live = LiveEstimate()
    @State private var p = HouseParams()
    @State private var lengthText = ""
    @State private var widthText = ""
    @State private var loaded = false
    @State private var moreOpen = false
    @State private var busy = false
    @State private var error: String?
    @State private var kept: KeptEstimate?
    /// Последний расчёт: после возврата со сметы — «Кого позвать» и «Вызвать мастера» здесь же.
    @State private var last: KeptEstimate?
    @State private var facts: DocEstimateResult.PriceFacts?
    /// Без города спрашиваем один раз: дальше человек уже знает, что цены средние.
    @AppStorage("price.noCityAsked") private var cityAsked = false
    @State private var askCity = false
    @State private var aiSent = false
    @State private var sendingAI = false
    /// Оценка ИИ‑сметчика (ничего не списано): показываем цену и ждём «Запустить».
    @State private var aiQuote: (id: String, quote: DocEstimateQuote)?
    @State private var showQuote = false
    /// На точный расчёт не хватает кредитов: рядом с ошибкой — «Пополнить».
    @State private var needsTopUp = false
    @FocusState private var focused: String?

    init(prefill: HouseParams? = nil, house: String? = nil, date: Date? = nil, from saveID: String? = nil) {
        self.prefill = prefill
        self.house = house
        self.date = date
        from = saveID
    }

    private var problem: String? { p.problem(length: CalculationEngine.parse(lengthText), width: CalculationEngine.parse(widthText)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LiveSum(live: live, area: p.area + p.basementArea, note: String(format: "%@ внутри".tr, Units.area(p.area + p.basementArea, digits: 0)))
                BuildSketchView(sketch: p.sketch, wall: p.wallTint, roof: p.roofTint, height: 244)
                if let date { measuredNote(date) }
                sizeRulers
                LiveSections(live: live)
                PriceCityRow()
                heightsCard
                ParamCard("Стены", icon: "square.grid.3x3.fill") {
                    OptionChips(HouseOptions.walls, selection: Binding(get: { p.walls }, set: { p.walls = $0; p.wallThick = 0 }))
                    OptionChips((HouseOptions.thickness[p.walls] ?? []).map { (String($0), String(format: "%lld мм".tr, $0)) },
                                selection: Binding(get: { String(p.thickness) }, set: { p.wallThick = Int($0) ?? 0 }), title: "Толщина стены")
                }
                ParamCard("Отделка", icon: "paintbrush.pointed.fill") {
                    OptionChips(HouseOptions.finish, selection: $p.finish)
                    note(HouseOptions.finishNote[p.finish] ?? "")
                }
                moreCard
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
                aiCard
                if let last { HouseCrewSection(result: last.result, title: houseTitle) { kept = last } }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .maketPinned { bar }
        .screenBackground()
        .pageTitle("Дом").featureIntro(.houseEstimate)
        .helperScreen("Смета дома", details: p.description)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } } }
        .navigationDestination(item: $kept) { kept in PlaceStep { KeptEstimateView(kept: kept) } }
        .onAppear(perform: load)
        .task(id: store.priceCity.city) { facts = await store.housePriceFacts() }
        .onChange(of: p) { _, now in remember(now); if loaded { count() } }
        .onChange(of: store.priceCity.city) { _, _ in if loaded { count() } }
        .onDisappear { live.stop() }
        .onChange(of: lengthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.length = min(x, 40) } }
        .onChange(of: widthText) { _, v in if let x = CalculationEngine.parse(v), x > 0 { p.width = min(x, 30) } }
        .noCityDialog(isPresented: $askCity) { Task { await calculate() } }
        .confirmationDialog("Точный расчёт ИИ‑сметчиком", isPresented: $showQuote, titleVisibility: .visible) {
            Button("Сделать") { Task { await confirmAI() } }
            Button("Отмена", role: .cancel) { aiQuote = nil }
        } message: { Text(quoteMessage) }
    }

    // MARK: Анкета

    private func note(_ text: String) -> some View {
        Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func measuredNote(_ date: Date) -> some View {
        Label(String(format: "По вашему обмеру, %@".tr, date.formatted(.dateTime.day().month(.wide))), systemImage: "ruler.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
            .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
    }

    /// Длина, ширина и этажи: рисунок и сумма меняются вслед за пальцем.
    private var sizeRulers: some View {
        VStack(alignment: .leading, spacing: 8) {
            CalculatorRuler(title: "Длина", unit: "м", id: "length", scale: RulerScale(low: 4, high: 40, step: 0.5, major: 4), text: $lengthText, focused: $focused)
            CalculatorRuler(title: "Ширина", unit: "м", id: "width", scale: RulerScale(low: 4, high: 30, step: 0.5, major: 4), text: $widthText, focused: $focused)
            if let sizeLimitNote { Label(sizeLimitNote, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
            PillSegmented(selection: $p.floors.animation(.snappy), segments: [PillSegment("1 этаж", value: 1), PillSegment("2 этажа", value: 2), PillSegment("3 этажа", value: 3)], style: .neutral)
        }
    }

    private var heightsCard: some View {
        ParamCard("Высота этажей и цоколь", icon: "arrow.up.and.down") {
            ForEach(0..<p.floors, id: \.self) { i in
                HeightRow(title: String(format: "%lld этаж".tr, i + 1), value: $p.floorHeights[i])
            }
            note("Высота этажа — от пола до пола следующего, до 8 м: второй свет, гараж, мастерская.")
            Toggle("Цокольный этаж", isOn: $p.basement.animation(.snappy))
            if p.basement {
                HeightRow(title: "Цоколь".tr, value: $p.basementHeight)
                OptionChips([("monolith", "Монолит"), ("fbs", "Блоки ФБС")], selection: $p.basementWalls, title: "Стены цоколя")
                note("ФБС — готовые бетонные блоки с завода: быстрее монолита, но нужен кран.")
                Toggle("Гидроизоляция, утепление и дренаж", isOn: $p.basementInsulate)
            }
            note(areaLine)
        }
    }

    /// «Фундамент, крыша, фасад, инженерия — обычные · изменить». Фундамент не подходит стенам — раскрывается сама.
    private var moreCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { Haptics.selection(); withAnimation(.snappy) { moreOpen.toggle() } } label: {
                HStack(spacing: 12) {
                    Text(p.foldedText).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Text((moreOpen ? "свернуть" : "изменить").tr).font(.subheadline.weight(.semibold)).maketWordLink()
                }
                .padding(16).frame(minHeight: 60).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .softCard()
            if moreOpen { ForEach(p.parts) { part in partCard(part) } }
        }
        .onChange(of: p.problemPart) { _, part in if part != nil { withAnimation(.snappy) { moreOpen = true } } }
    }

    @ViewBuilder private func partCard(_ part: HouseParams.Part) -> some View {
        switch part {
        case .foundation: foundationCard
        case .slabs: ParamCard("Межэтажные перекрытия", icon: "square.3.layers.3d") { OptionChips(HouseOptions.slabs, selection: $p.slabs) }
        case .roof: roofCard
        case .facade: facadeCard
        case .sound:
            ParamCard("Шумоизоляция", icon: "speaker.slash.fill") {
                Toggle("Перегородки", isOn: $p.soundPartitions)
                if p.floors > 1 || p.basement { Toggle("Межэтажные перекрытия", isOn: $p.soundSlabs) }
                note("Минвата в перегородках, звукоизоляционный мат под стяжкой — тише между комнатами и этажами.")
            }
        case .engineering: engineeringCard
        case .taxes:
            ParamCard("Налоги и резерв", icon: "percent") {
                SmetaTaxRow(tax: p.tax) { mode in p.taxMode = mode.rawValue; p.vat = mode == .vatOnTop }
                Stepper(String(format: "Непредвиденные: %lld %%".tr, Int(p.contingency)), value: $p.contingency, in: 0...20)
            }
        }
    }

    private var foundationCard: some View {
        ParamCard("Фундамент", icon: "square.stack.3d.down.right.fill") {
            MultiOptionChips(HouseOptions.foundation, selected: p.foundations) { p.toggleFoundation($0) }
            if p.needsRigidBase {
                Label("Винтовые сваи и столбы не держат тяжёлые стены — добавьте плиту или ленту, выберите буронабивные сваи или лёгкие стены.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            note(p.foundationHint)
            note("Можно сочетать: «сваи + плита», «сваи + лента», «лента + плита», «УШП на сваях».")
            note("УШП — утеплённая плита с тёплым полом внутри. Буронабивные сваи — бетон, залитый в пробуренные скважины. Ростверк — балка, которая связывает сваи сверху.")
        }
    }

    private var roofCard: some View {
        ParamCard("Крыша", icon: "house.fill") {
            OptionChips(HouseOptions.roof, selection: Binding(get: { p.roof }, set: { p.setRoof($0) }))
            if p.flatRoof {
                OptionChips(HouseOptions.flatCover, selection: $p.roofCover, title: "Покрытие")
            } else {
                OptionChips(HouseOptions.roofCover, selection: $p.roofCover, title: "Покрытие")
                Stepper(String(format: "Уклон: %lld°".tr, Int(p.pitch)), value: $p.pitch, in: (p.roof == "shed" ? 5 : 10)...60, step: 5)
                OptionChips(HouseOptions.roofInsulation, selection: $p.roofInsulation, title: "Утепление")
                note(HouseOptions.roofInsulationNote[p.roofInsulation] ?? "")
            }
        }
    }

    private var facadeCard: some View {
        ParamCard("Фасад", icon: "building.2.fill") {
            OptionChips(HouseOptions.facadeInsulation, selection: $p.facadeInsulation.animation(.snappy), title: "Утепление")
            if p.facadeInsulation != "none" {
                OptionChips(HouseOptions.insulationThick.map { (String($0), String(format: "%lld мм".tr, $0)) },
                            selection: Binding(get: { String(p.facadeInsulationThick) }, set: { p.facadeInsulationThick = Int($0) ?? 100 }), title: "Толщина утеплителя")
            }
            OptionChips(HouseOptions.facade, selection: $p.facade, title: "Отделка фасада")
            note(HouseOptions.facadeNote(p))
        }
    }

    private var engineeringCard: some View {
        ParamCard("Инженерия", icon: "bolt.fill") {
            Toggle("Электрика", isOn: $p.electric)
            Toggle("Водопровод", isOn: $p.water)
            OptionChips(HouseOptions.sewer, selection: $p.sewer, title: "Канализация")
            OptionChips(HouseOptions.heating, selection: $p.heating, title: "Отопление")
            Toggle("Скважина на воду", isOn: $p.well)
            Stepper(p.bathrooms == 0 ? "Санузлов: по площади".tr : String(format: "Санузлов: %lld".tr, p.bathrooms), value: $p.bathrooms, in: 0...6)
        }
    }

    private var areaLine: String {
        var line = String(format: "Площадь дома %@ м² · на участке займёт %@ м²".tr, CalculationEngine.format(p.area), CalculationEngine.format(p.length * p.width))
        if p.basement { line += " · " + String(format: "цоколь %@ м²".tr, CalculationEngine.format(p.basementArea)) }
        return line
    }

    /// Размеры больше 40 × 30 м считаются как 40 × 30 — сказать об этом, а не обрезать молча.
    private var sizeLimitNote: String? {
        let length = CalculationEngine.parse(lengthText) ?? 0, width = CalculationEngine.parse(widthText) ?? 0
        guard length > 40 || width > 30 else { return nil }
        return "Смета дома считает до 40 × 30 м — расчёт идёт по 40 × 30. Для большего здания — «Смета по документам».".tr
    }

    /// «Дом 12×10 м, 2 эт.» — заголовок задания мастеру.
    private var houseTitle: String {
        String(format: "Дом %@×%@ м, этажей: %lld".tr, CalculationEngine.format(p.length), CalculationEngine.format(p.width), p.floors)
    }

    private var bar: some View {
        VStack(spacing: 8) {
            Text(DocEstimateResult.PriceFacts.freeText(facts, city: store.priceCity.city)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            PrimaryButton(title: busy ? "Считаем…" : "Сохранить смету", icon: busy ? "hourglass" : "bookmark") {
                focused = nil
                if store.priceCity.isChosen || cityAsked { Task { await calculate() } } else { cityAsked = true; askCity = true }
            }
            .disabled(busy)
            .maketDisabled(busy ? nil : problem, dims: false)
        }
    }

    // MARK: Ответы

    /// Что показать первым: размеры обмера, ответы сметы, в которой нажали «Изменить», или прошлую анкету.
    private func load() {
        guard !loaded else { return }
        loaded = true
        let answers = from.flatMap { id in DocEstimateCenter.shared.saved.first { $0.id == id }?.answers }
        p = prefill ?? OwnEstimate.form(HouseParams.self, from: answers) ?? OwnEstimate.form(HouseParams.self, from: remembered) ?? HouseParams()
        lengthText = CalculationEngine.inputText(p.length)
        widthText = CalculationEngine.inputText(p.width)
        if p.problemPart != nil { moreOpen = true }
        count()
    }

    /// Сумма на экране: тот же бесплатный расчёт, что и по кнопке, — без сохранения.
    private func count() {
        guard problem == nil else { return }
        live.ask("v1/house/estimate", p.payload(city: store.priceCity.city, region: store.userRegion))
    }

    /// Размеры чужого обмера и старой сметы свою прошлую анкету не затирают.
    private func remember(_ now: HouseParams) {
        guard loaded, prefill == nil, from == nil else { return }
        remembered = OwnEstimate.answers(now)
    }

    private func calculate() async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let result = try await HouseEstimateAPI.estimate(p, city: store.priceCity.city, region: store.userRegion)
            let done = store.keepEstimate(result, p, house: house, from: from)
            last = done
            kept = done
            Haptics.success()
            store.track("house_estimate")
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось посчитать. Проверьте интернет и попробуйте ещё раз."
        }
    }

    // MARK: Точный расчёт

    /// До отправки — что это и сколько стоит; после — где появится результат и ссылка туда.
    @ViewBuilder private var aiCard: some View {
        if aiSent {
            VStack(spacing: 10) {
                AIWaitCard(.smeta, stage: "Смета считается")
                PlaceLink(place: .estimate) { MaketButtonFace(title: "Открыть «Мои сметы»", icon: "doc.text", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        } else {
            MaketActionGroup {
                MaketActionRow(symbol: "doc.text.magnifyingglass", title: "Точный расчёт ИИ‑сметчиком",
                               detail: "найдёт цены под ваш дом; точную цену расчёта покажем до запуска",
                               disabledReason: sendingAI ? "Считаем позиции и цену…" : (store.priceCity.searchBlock ?? problem), priceKind: "smeta", clip: "ai") {
                    Task { await sendToAI() }
                }
            }
            if needsTopUp {
                PlaceLink(place: .credits) { MaketButtonFace(title: "Пополнить", icon: "plus.circle", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if store.priceCity.searchBlock != nil {
                PlaceLink(place: .city) { Text("Выбрать город").font(.subheadline.weight(.semibold)).maketWordLink() }
            }
        }
    }

    private var aiTitle: String { "Дом \(CalculationEngine.format(p.length))×\(CalculationEngine.format(p.width))" }
    private var aiOptions: DocEstimateResult.Options {
        .init(vat: p.tax == .vatOnTop, vatPct: p.tax.rate > 0 ? p.tax.rate : 22, deliveryPct: 0,
              contingencyPct: p.contingency, deliveryMode: "lines", taxMode: p.tax.serverValue)
    }

    /// Сначала бесплатная оценка (сколько позиций и кредитов), списание — только после «Сделать» в подтверждении.
    private func sendToAI() async {
        // Второе нажатие, пока запрос уходит, не должно создавать вторую задачу.
        guard !sendingAI else { return }
        sendingAI = true
        defer { sendingAI = false }
        focused = nil; error = nil; needsTopUp = false
        do {
            switch try await DocEstimateCenter.shared.quote(title: aiTitle, city: store.priceCity.city, text: p.description, docs: [], options: aiOptions) {
            case .quoted(let id, let quote, _):
                aiQuote = (id, quote)
                showQuote = true
            case .started:
                // Старый сервер без оценок сразу запустил расчёт.
                aiSent = true
                Haptics.success()
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось отправить. Попробуйте ещё раз."
        }
    }

    private func confirmAI() async {
        guard let pending = aiQuote, !sendingAI else { return }
        sendingAI = true
        error = nil
        defer { sendingAI = false }
        do {
            try await DocEstimateCenter.shared.confirm(pending.id, title: aiTitle, options: aiOptions, agreed: pending.quote.agreed)
            aiQuote = nil
            aiSent = true
            Haptics.success()
        } catch let need as AIPayNeeded {
            // Цена стала выше показанной: ничего не списано — тот же вопрос ещё раз, уже с новой ценой.
            aiQuote?.quote.reprice(need.price)
            BillingCenter.shared.setBalance(need.balance)
            self.error = need.errorDescription
            Haptics.warning()
            showQuote = true
        } catch {
            needsTopUp = (error as? DocEstimateError)?.needsTopUp == true
            if needsTopUp { Task { await BillingCenter.shared.refresh() } }
            self.error = (error as? LocalizedError)?.errorDescription ?? "Не удалось запустить. Попробуйте ещё раз."
        }
    }

    private var quoteMessage: String {
        guard let quote = aiQuote?.quote else { return "" }
        if let pack = quote.packCredits {
            return pack == 0 ? "Расчёт покрывает ваш пакет смет.".tr
                : String(format: "Из пакета смет и ещё около %lld кредитов.".tr, pack)
        }
        let top = max(quote.maxCredits, quote.credits)
        return String(format: "Позиций: %lld. Около %lld кредитов, не больше %lld — итог по факту, лишнее вернётся.".tr, quote.positions, quote.credits, top)
    }
}

/// Посчитанная смета дома или навеса; не записалась — об этом сказано под суммой.
struct KeptEstimateView: View {
    let kept: KeptEstimate
    var body: some View {
        DocEstimateResultView(result: kept.result, saveID: kept.id, note: kept.id == nil ? "Смета не сохранилась: на iPhone нет места" : nil)
    }
}

extension View {
    /// «Выберите город для цен» — один раз перед расчётом без города.
    func noCityDialog(isPresented: Binding<Bool>, goOn: @escaping () -> Void) -> some View { modifier(NoCityDialog(isPresented: isPresented, goOn: goOn)) }
}

private struct NoCityDialog: ViewModifier {
    @Binding var isPresented: Bool
    let goOn: () -> Void
    @Environment(\.openPlace) private var open

    func body(content: Content) -> some View {
        content.confirmationDialog("Выберите город для цен", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Выбрать") { open(.city) }
            Button("Посчитать без города") { goOn() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Без города посчитаем по ценам Москвы.") }
    }
}

/// После расчёта дома: итог со ссылкой на смету, «Кого позвать» по специальностям и «Вызвать мастера» на весь дом.
struct HouseCrewSection: View {
    let result: DocEstimateResult
    let title: String
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { Haptics.tap(); open() } label: {
                HStack(spacing: 12) {
                    GradientIconTile("doc.text.fill", palette: .green, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Смета готова").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(MoneyText.short(result.totals.typical.total)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .padding(14)
                .softCard(radius: 20)
            }
            .buttonStyle(PremiumCardPressStyle())
            WhoToCallCard(scopes: CrewScopes.from(doc: result, title: title), city: result.city)
            CallMasterButton(scope: wholeScope)
        }
    }

    /// Весь дом одной бригаде: разделы сметы с объёмами работ, без цен.
    private var wholeScope: WorkScope {
        let lines = result.sections.map { ScopeLine(name: $0.title, quantity: nil, unit: "") }
        return WorkScope(trade: .general, title: title, lines: lines, place: result.city.isEmpty ? nil : result.city)
    }
}

/// Высота этажа: ползунок 2,2…8 м с шагом 10 см и кнопки «−/+» для точной подстройки.
struct HeightRow: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 2.2...8.0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Button { set(value - 0.1) } label: { Image(systemName: "minus.circle.fill").font(.title2).frame(width: 44, height: 44).contentShape(Rectangle()) }.disabled(value <= range.lowerBound + 0.001)
                    .accessibilityLabel(Text(String(format: "Уменьшить: %@".tr, title)))
                Text(Units.length(value, digits: 1)).font(.subheadline.weight(.semibold)).monospacedDigit().frame(minWidth: 56)
                    .accessibilityHidden(true)
                Button { set(value + 0.1) } label: { Image(systemName: "plus.circle.fill").font(.title2).frame(width: 44, height: 44).contentShape(Rectangle()) }.disabled(value >= range.upperBound - 0.001)
                    .accessibilityLabel(Text(String(format: "Увеличить: %@".tr, title)))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.accent)
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range, step: 0.1).tint(Theme.fill)
                .accessibilityLabel(title).accessibilityValue(Units.length(value, digits: 1))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: set(value + 0.1)
                    case .decrement: set(value - 0.1)
                    @unknown default: break
                    }
                }
        }
    }

    private func set(_ v: Double) { value = min(range.upperBound, max(range.lowerBound, (v * 10).rounded() / 10)); Haptics.tap() }
}

/// Несколько вариантов сразу (фундамент: «сваи + плита»).
struct MultiOptionChips: View {
    let options: [(String, String)]
    let selected: [String]
    let toggle: (String) -> Void
    init(_ options: [(String, String)], selected: [String], toggle: @escaping (String) -> Void) { self.options = options; self.selected = selected; self.toggle = toggle }

    var body: some View {
        ChipFlow(spacing: 8) {
            ForEach(options, id: \.0) { option in
                let on = selected.contains(option.0)
                Button { withAnimation(.snappy) { toggle(option.0) }; Haptics.tap() } label: {
                    HStack(spacing: 5) {
                        if on { Image(systemName: "checkmark").font(.caption2.weight(.semibold)) }
                        Text(option.1.tr).font(.subheadline.weight(on ? .semibold : .regular))
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                    .background(on ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(Theme.panelRaised), in: MaketPlate())
                    .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Chips that wrap onto the next line instead of running off the screen.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: - Shared pieces of the parameter screens

struct ParamCard<Content: View>: View {
    let title: String
    var icon: String? = nil
    var palette: IconPalette = .green
    @ViewBuilder var content: Content
    init(_ title: String, icon: String? = nil, palette: IconPalette = .green, @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.palette = palette; self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let icon { GradientIconTile(icon, palette: palette, size: 36) }
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            }
            content
        }
        .font(.subheadline).foregroundStyle(Theme.ink).tint(Theme.accent)
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

struct OptionChips: View {
    let options: [(String, String)]
    @Binding var selection: String
    var title: String?
    init(_ options: [(String, String)], selection: Binding<String>, title: String? = nil) { self.options = options; _selection = selection; self.title = title }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title.tr).font(.footnote).foregroundStyle(Theme.muted) }
            ChipFlow(spacing: 8) {
                ForEach(options, id: \.0) { option in
                    let on = selection == option.0
                    Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = option.0 }; Haptics.selection() } label: {
                        Text(option.1.tr).font(.subheadline.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                            .background(on ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(Theme.panelRaised), in: MaketPlate())
                            .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

struct NumberInputField: View {
    let title: String
    @Binding var text: String
    let id: String
    var focused: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            TextField("0", text: $text).keyboardType(.decimalPad).focused(focused, equals: id)
                .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).padding(12).fieldSurface(14)
        }
    }
}

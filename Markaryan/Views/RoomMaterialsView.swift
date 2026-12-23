import SwiftUI

/// Расчёт материалов комнаты по скану: выбираете работы — получаете плитку по раскладке, клей, затирку, маяки,
/// штукатурку, стяжку, гидроизоляцию, краску… с упаковками и нормами; при желании — цены вашего города.
struct RoomMaterialsView: View {
    @EnvironmentObject private var store: AppStore
    let plan: FloorPlan
    /// Встроено в страницу комнаты (без своей прокрутки и заголовка, размеры уже показаны выше).
    var embedded = false
    @State private var works: RoomWorks
    @State private var room: RoomKind
    @State private var estimate: MarketEstimate?
    @State private var pricing = false
    @State private var priceError: String?
    @State private var addedToBudget = false

    private static let floorFormats = ["200×200", "300×300", "300×600", "600×600", "600×1200", "800×800"]
    private static let wallFormats = ["200×200", "200×400", "250×400", "300×600", "600×600", "600×1200"]

    // Визуализация с этими материалами.
    @State private var look = RoomLook()
    @State private var rendering = false
    @State private var render: UIImage?
    /// «Готово за 49 с» под визуализацией (только что нарисованной).
    @State private var renderTime: String?
    @State private var renderError: String?
    @State private var openedRender = false
    @State private var before: UIImage?

    init(plan: FloorPlan, embedded: Bool = false) {
        self.plan = plan
        self.embedded = embedded
        let kind = RoomKind.fromScan(plan) ?? RoomKind.keyword(plan.name) ?? .living
        _room = State(initialValue: kind)
        // Сохранённые работы читаются и из объекта (`store.roomWorks(for:)` в onAppear); здесь — копия этого iPhone.
        if let saved = AppStore.legacyRoomWorks(plan.id) {
            _works = State(initialValue: saved)
        } else {
            _works = State(initialValue: RoomWorks.suggested(for: kind, design: plan.proposals.last))
        }
    }

    private var groups: [MaterialGroup] { RoomMaterials.calculate(plan, works: works) }
    private var surfaces: RoomSurfaces { RoomMaterials.surfaces(plan) }

    @ViewBuilder var body: some View {
        if embedded {
            panel
        } else {
            ScrollView { panel.padding(20).readableWidth() }
                .screenBackground(mesh: false)
                .navigationTitle("Расчёт материалов")
                .featureIntro(.roomMaterials)
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !embedded { summary }
            roomPicker
            worksSection
            results
            actions
            if let estimate { priceSection(estimate) }
            if !groups.isEmpty { visualSection }
            InfoNote(text: "Нормы — типовые нормы производителей (Ceresit, Knauf, Litokol) и СП 71.13330. Плитка посчитана раскладкой по вашей комнате, с запасом 10 %. Толщины слоёв зависят от кривизны стен и пола — проверьте их правилом перед закупкой.")
        }
        .onChange(of: works) { _, value in
            // Работы комнаты — в объекте (синхронизация, резервная копия, удаление вместе с комнатой).
            store.setRoomWorks(value, for: plan.id)
            estimate = nil; addedToBudget = false
        }
        .onAppear {
            // Объект — главный источник (соавтор мог поменять работы); UserDefaults в init — запасной на один выпуск.
            if let saved = store.roomWorks(for: plan.id), saved != works { works = saved }
            if render == nil { render = RoomLookStore.load(plan.id); before = RoomLookStore.loadBase(plan.id) }
        }
        .sheet(isPresented: $openedRender) {
            if let render { NavigationStack { RenderResultView(image: render, title: plan.name) } }
        }
    }

    // MARK: Размеры

    private var summary: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            PlanStat(value: Units.area(surfaces.floor), title: "Пол")
            PlanStat(value: Units.area(surfaces.wallsNet), title: "Стены без проёмов")
            PlanStat(value: Units.length(surfaces.height), title: "Высота")
            PlanStat(value: Units.run(surfaces.perimeter), title: plan.columns.isEmpty ? "Периметр" : "Периметр с колоннами")
            // Двери — только с полотном (проём без двери не дверь), как в расчёте плинтуса и смете окон и дверей.
            PlanStat(value: "\(plan.doorLeaves.count)", title: "Двери")
            PlanStat(value: "\(surfaces.windows)", title: "Окна")
        }
    }

    private var roomPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Тип помещения", icon: "square.split.bottomrightquarter.fill", palette: .blue)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array([RoomKind.bathroom, .kitchen, .living, .bedroom, .hall, .garage].enumerated()), id: \.element) { index, kind in
                        GlassChip(kind.purposeTitle, selected: room == kind) {
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                                room = kind
                                works = RoomWorks.suggested(for: kind, design: plan.proposals.last)
                            }
                        }
                        .appearStagger(index: index, step: 0.03)
                    }
                }
                .padding(.vertical, 4)
            }
            Text("Набор работ подставлен для этого помещения — включите или выключите нужное.").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Работы

    private var worksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Работы", icon: "hammer.fill", palette: .orange)
            card {
                choice("Демонтаж пола", Binding(get: { works.demolishFloor ?? .keep }, set: { works.demolishFloor = $0 }), DemolitionFloor.allCases) { $0.title }
                Divider()
                choice("Демонтаж стен", Binding(get: { works.demolishWalls ?? .keep }, set: { works.demolishWalls = $0 }), DemolitionWalls.allCases) { $0.title }
            }
            card {
                Toggle("Плитка на пол", isOn: $works.floorTiles)
                if works.floorTiles { formatPicker("Формат", formats: Self.floorFormats, width: $works.floorTileWidthMM, length: $works.floorTileLengthMM) }
                Divider()
                Toggle("Плитка на стены", isOn: $works.wallTiles)
                if works.wallTiles {
                    formatPicker("Формат", formats: Self.wallFormats, width: $works.wallTileWidthMM, length: $works.wallTileLengthMM)
                    stepper("Высота облицовки", value: $works.wallTileHeight, range: 0...max(0.5, plan.ceilingHeight), step: 0.1,
                            text: works.wallTileHeight < 0.3 ? "до потолка".tr : Units.length(works.wallTileHeight))
                }
                if works.floorTiles || works.wallTiles {
                    stepper("Шов", value: $works.jointMM, range: 1...10, step: 0.5, text: "\(ParcelRules.format(works.jointMM, digits: 1)) " + "мм".tr)
                }
            }
            card {
                Toggle("Гидроизоляция (санузел)", isOn: $works.waterproofing)
                if works.waterproofing { Toggle("Душевая зона без поддона", isOn: $works.showerZone).font(.subheadline) }
            }
            card {
                Toggle("Штукатурка стен по маякам", isOn: $works.plaster)
                if works.plaster {
                    PillSegmented(selection: $works.plasterCement, segments: [
                        PillSegment("Гипсовая", value: false),
                        PillSegment("Цементная", value: true),
                    ], style: .neutral)
                    .accessibilityLabel("Штукатурка")
                    stepper("Средний слой", value: $works.plasterThicknessMM, range: 5...50, step: 5, text: "\(Int(works.plasterThicknessMM)) " + "мм".tr)
                    if !works.plasterCement {
                        Toggle("Машинная штукатурка", isOn: Binding(get: { works.plasterMachine == true }, set: { works.plasterMachine = $0 })).font(.subheadline)
                    }
                }
                Divider()
                Toggle("Стяжка пола", isOn: $works.screed)
                if works.screed {
                    stepper("Толщина", value: $works.screedThicknessMM, range: 30...100, step: 5, text: "\(Int(works.screedThicknessMM)) " + "мм".tr)
                    Toggle("Мокрая стяжка (ЦПС)", isOn: Binding(get: { works.screedWet == true }, set: { works.screedWet = $0 })).font(.subheadline)
                }
                Toggle("Наливной пол", isOn: $works.selfLeveling)
                if works.selfLeveling { stepper("Толщина", value: $works.selfLevelingMM, range: 2...30, step: 1, text: "\(Int(works.selfLevelingMM)) " + "мм".tr) }
                surveyHint
            }
            card {
                choice("Шпаклёвка стен", Binding(get: { works.resolvedPutty }, set: { works.putty = $0 }), PuttyFinish.allCases) { $0.title }
                countStepper("Грунт стен, слоёв", \.primerCoats, auto: autoPrimerCoats, autoText: "\(autoPrimerCoats) · " + "авто".tr, range: 0...4)
                Divider()
                choice("Потолок", Binding(get: { works.resolvedCeiling }, set: { works.ceiling = $0 }), CeilingKind.allCases) { $0.title }
                if plan.windows.contains(where: { $0.window == nil }) {
                    Divider()
                    choice("Откосы окон", Binding(get: { works.slopes ?? .off }, set: { works.slopes = $0 }), SlopeKind.allCases) { $0.title }
                }
            }
            card {
                // Стены — либо краска, либо обои (обои считаются полосами по высоте с раппортом).
                Toggle("Покраска стен", isOn: Binding(get: { works.paintWalls }, set: { (on: Bool) in
                    works.paintWalls = on
                    if on { works.wallpaper = nil }
                }))
                Toggle("Обои на стены", isOn: Binding(get: { works.wallpaper == true }, set: { (on: Bool) in
                    works.wallpaper = on ? true : nil
                    if on { works.paintWalls = false }
                }))
                if works.wallpaper == true {
                    stepper("Раппорт рисунка", value: Binding(get: { works.wallpaperRapportCm ?? 0 }, set: { works.wallpaperRapportCm = $0 > 0 ? $0 : nil }),
                            range: 0...100, step: 1, text: rapportText)
                }
                if works.resolvedCeiling == .paint { Toggle("Покраска потолка", isOn: $works.paintCeiling) }
                Toggle("Ламинат", isOn: $works.laminate).disabled(works.floorTiles)
                if works.floorTiles {
                    MaketDisabledReason("Ламинат выключен: на полу уже плитка.")
                }
                Toggle("Плинтус", isOn: $works.skirting)
            }
            card {
                if room == .bathroom || room == .kitchen || works.plumbingPoints != nil {
                    countStepper("Сантехточек", \.plumbingPoints, auto: nil, autoText: "по дизайну".tr, range: 0...40)
                }
                countStepper("Электроточек", \.electricPointsOverride, auto: nil, autoText: "по плану электрики".tr, range: 0...80)
                Text("Демонтаж, грунт, шпаклёвка, откосы и точки идут в смету «С черновыми работами».")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Theme.accent)
    }

    /// «32 см» или «без раппорта».
    private var rapportText: String {
        let rapport = works.wallpaperRapportCm ?? 0
        return rapport > 0 ? "\(Int(rapport)) " + "см".tr : "без раппорта".tr
    }

    /// Слоёв грунта на стенах, если не задать своё: перед штукатуркой, шпаклёвкой и финишем — по слою.
    private var autoPrimerCoats: Int {
        (works.plaster ? 1 : 0) + (works.resolvedPutty != .off ? 1 : 0) + (works.paintWalls || works.wallpaper == true ? 1 : 0)
    }

    /// Выбор из меню справа: подпись слева, значение справа (как «Формат»).
    private func choice<Option: Hashable & Identifiable>(_ title: String, _ selection: Binding<Option>, _ options: [Option],
                                                          label: @escaping (Option) -> String) -> some View {
        HStack(spacing: 8) {
            Text(title.tr).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Picker(title.tr, selection: selection) {
                ForEach(options) { option in Text(label(option).tr).tag(option) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    /// Своя цифра (слоёв, точек) или автоматически (nil): «↺» возвращает автоматический счёт.
    private func countStepper(_ title: String, _ path: WritableKeyPath<RoomWorks, Int?>, auto: Int?, autoText: String,
                              range: ClosedRange<Int>) -> some View {
        let value = works[keyPath: path]
        return Stepper(value: Binding(get: { value ?? auto ?? 0 }, set: { works[keyPath: path] = $0 }), in: range) {
            HStack(spacing: 8) {
                Text(title.tr).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(value.map { String($0) } ?? autoText).fontWeight(.semibold).monospacedDigit()
                if value != nil {
                    // Подписанная кнопка: вернуть автоматический счёт.
                    Button { works[keyPath: path] = nil } label: {
                        Label("Авто", systemImage: "arrow.uturn.backward.circle").labelStyle(.titleAndIcon)
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.quiet)
                    .accessibilityLabel(Text("Считать автоматически"))
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .font(.subheadline)
            .foregroundStyle(Theme.ink)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 18)
    }

    /// Заголовок блока: объёмная плитка и название.
    private func heading(_ title: String, icon: String, palette: IconPalette) -> some View {
        HStack(spacing: 10) {
            GradientIconTile(icon, palette: palette, size: 30)
            Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func formatPicker(_ title: String, formats: [String], width: Binding<Double>, length: Binding<Double>) -> some View {
        let current = "\(Int(width.wrappedValue))×\(Int(length.wrappedValue))"
        return HStack {
            Text(title.tr).foregroundStyle(Theme.muted)
            Spacer()
            Menu {
                ForEach(formats, id: \.self) { format in
                    Button(format + " " + "мм".tr) {
                        let parts = format.split(separator: "×").compactMap { Double($0) }
                        if parts.count == 2 { width.wrappedValue = parts[1] >= parts[0] ? parts[1] : parts[0]; length.wrappedValue = min(parts[0], parts[1]) }
                    }
                }
            } label: {
                Label(current + " " + "мм".tr, systemImage: "chevron.up.chevron.down").font(.subheadline.weight(.semibold))
            }
        }
    }

    /// Толщины по лидару: стены и пол измерены сканом — средний слой до ровной плоскости. Кнопка подставляет их.
    @ViewBuilder private var surveyHint: some View {
        if let survey = plan.survey, works.plaster || works.screed || works.selfLeveling {
            let layers = SurveyLayers(survey)
            let parts = surveyParts(layers)
            if !parts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Label("По лидару: ".tr + parts.joined(separator: ", "), systemImage: "ruler")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    if works.selfLeveling && !works.screed && layers.needsScreed {
                        Label("Перепад пола больше 30 мм — под наливной пол нужна стяжка.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                    }
                    // Только включённые работы: кнопка меняет то, что видно в подсказке выше.
                    let fitted: RoomWorks = { var w = works; w.fit(to: layers, onlyEnabled: true); return w }()
                    if fitted != works {
                        Button("Взять толщины со скана") {
                            withAnimation(.snappy) { works.fit(to: layers, onlyEnabled: true) }
                        }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                    }
                }
            }
        }
    }

    /// «штукатурка 20 мм, стяжка 45 мм» — по включённым работам.
    private func surveyParts(_ layers: SurveyLayers) -> [String] {
        var parts: [String] = []
        if works.plaster, let mm = layers.plasterMM { parts.append(String(format: "штукатурка %lld мм".tr, Int(mm))) }
        if works.screed, let mm = layers.screedMM { parts.append(String(format: "стяжка %lld мм".tr, Int(mm))) }
        if works.selfLeveling, let mm = layers.selfLevelingMM { parts.append(String(format: "наливной пол %lld мм".tr, Int(mm))) }
        return parts
    }

    private func stepper(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack { Text(title.tr).foregroundStyle(Theme.muted); Spacer(); Text(text).fontWeight(.semibold).monospacedDigit() }
        }
    }

    // MARK: Результат

    @ViewBuilder private var results: some View {
        if groups.isEmpty {
            InfoNote(text: "Включите хотя бы одну работу — материалы посчитаются сразу.")
        } else {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        GradientIconTile("shippingbox.fill", palette: IconPalette.cycle(index), size: 30)
                        Text(group.title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                    }
                    .accessibilityAddTraits(.isHeader)
                    ForEach(group.lines) { line in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(line.name.trNumbers).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                Spacer(minLength: 10)
                                Text("\(ParcelRules.format(line.quantity, digits: line.quantity < 10 ? 1 : 0)) \(line.unit.tr)")
                                    .font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.ink)
                                    .contentTransition(.numericText(value: line.quantity))
                            }
                            if let packs = line.packs, let pack = line.pack {
                                Text("Купить: \(packs) × \(pack.trNumbers)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                            }
                            Text(line.norm.trNumbers).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        if line.id != group.lines.last?.id { Divider() }
                    }
                }
                .padding(16).softCard(radius: 18)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: group.lines.count)
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if !groups.isEmpty {
                ShareLink(item: shareText) {
                    SecondaryActionLabel(title: estimate == nil ? "Отправить список материалов" : "Отправить расчёт с ценами", icon: "square.and.arrow.up")
                }
                .buttonStyle(PremiumPressStyle())
                NavigationLink {
                    ShoppingListView(importing: .room(plan, groups: groups, prices: estimate))
                } label: {
                    SecondaryActionLabel(title: "В список покупок", icon: "cart.badge.plus")
                }
                .buttonStyle(PremiumPressStyle())
                if estimate == nil {
                    PrimaryButton(title: pricing ? "Ищем цены…" : "Цены в вашем городе", icon: "rublesign.circle") { Task { await price() } }
                        .disabled(pricing)
                    PaidNote(kind: "priceEstimate25", items: groups.reduce(0) { $0 + $1.lines.count })
                }
                if let priceError { Label(priceError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
            }
        }
    }

    private func price() async {
        guard let base = AIServerConfig.marketURL else { priceError = "Поиск цен работает через сервер приложения."; return }
        pricing = true; priceError = nil
        defer { pricing = false }
        let items = groups.flatMap(\.lines).map { line -> MarketEstimateRequestItem in
            if let packs = line.packs, let pack = line.pack {
                return MarketEstimateRequestItem(name: "\(line.name) (\(pack))", kind: "material", unit: "шт", quantity: Double(packs))
            }
            return MarketEstimateRequestItem(name: line.name, kind: "material", unit: line.unit, quantity: (line.quantity * 10).rounded() / 10)
        }
        do {
            let asked = works
            let found = try await ServerAIClient(base: base).priceEstimate(city: store.projectCity, items: Array(items.prefix(40)))
            // Пока искали, набор работ поменяли — цены не для этих материалов.
            guard works == asked else { priceError = "Размеры изменились, пока искали цены. Нажмите ещё раз."; return }
            estimate = found
            Haptics.success()
        } catch {
            priceError = error.localizedDescription
        }
    }

    /// Сумма материалов — в плановый бюджет объекта, статья «Отделка» (раздел «Проект»).
    private func addToBudget(_ total: Double) {
        guard total > 0 else { return }
        if let index = store.budgetItems.firstIndex(where: { $0.title == "Отделка" }) {
            store.budgetItems[index].planned += total.rounded()
        } else {
            var item = ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: "Отделка")
            item.planned = total.rounded()
            store.budgetItems.append(item)
        }
        addedToBudget = true
        Haptics.success()
    }

    private func priceSection(_ estimate: MarketEstimate) -> some View {
        let total = estimate.items.reduce(0) { $0 + $1.total }
        return VStack(alignment: .leading, spacing: 10) {
            KickerLabel(String(format: "Цены · %@".tr, estimate.city), icon: "rublesign.circle.fill")
            Text(CalculationEngine.money(total)).font(.system(.largeTitle, design: .default, weight: .heavy)).tracking(-1).monospacedDigit()
                .foregroundStyle(Theme.ink).contentTransition(.numericText(value: total))
            VariantsRow(low: estimate.items.reduce(0) { $0 + $1.totalLow }, typical: total, high: estimate.items.reduce(0) { $0 + $1.totalHigh })
            ForEach(estimate.items) { row in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name.tr).font(.footnote)
                        if let example = row.example { Text(example).font(.footnote).foregroundStyle(Theme.muted) }
                    }
                    Spacer()
                    Text(row.hasPrice ? CalculationEngine.money(row.total) : "—").font(.footnote.weight(.semibold).monospacedDigit())
                }
                PriceSourceLinks(sources: row.sources ?? [], hasPrice: row.hasPrice)
            }
            Button {
                addToBudget(total)
            } label: {
                SecondaryActionLabel(title: addedToBudget ? "Добавлено в бюджет «Отделка»" : "В бюджет объекта", icon: addedToBudget ? "checkmark" : "plus.circle")
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(addedToBudget || total <= 0)
            Text("Цены — реальные предложения магазинов и маркетплейсов вашего города: ссылка под каждой позицией. «Ориентир» — проверенного предложения не нашлось, цена примерная. «Отправить» перешлёт расчёт с ценами и ссылками.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(18).softCard()
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: Отправить

    private var shareText: String {
        var text = RoomMaterials.text(plan, groups: groups) { $0.trNumbers }
        guard let estimate else { return text + "\n\n" + Brand.shareFooter }
        let total = estimate.items.reduce(0) { $0 + $1.total }
        text += "\n\n" + String(format: "Цены · %@".tr, estimate.city.uppercased())
        for row in estimate.items {
            text += "\n• \(row.name.trNumbers): \(row.hasPrice ? CalculationEngine.money(row.total) : "нет цены".tr)"
            if let url = row.sources?.first?.url, !url.isEmpty { text += " — \(url)" } else if row.hasPrice { text += " (" + "ориентир".tr + ")" }
        }
        text += "\n" + "ИТОГО материалы".tr + ": " + CalculationEngine.money(total) + "\n\n" + Brand.shareFooter
        return text
    }

    // MARK: Визуализация с этими материалами

    private var visualSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Визуализация с этими материалами", icon: "photo.fill", palette: .violet)
            Text("Покажем вашу комнату — точные стены, окна и двери из скана — с отделкой из расчёта. Цвета можно поменять.")
                .font(.footnote).foregroundStyle(Theme.muted)
            OptionChips(RoomLook.floorTones, selection: $look.floorTone, title: works.floorTiles ? "Плитка на полу" : "Пол")
            if works.floorTiles || works.wallTiles { OptionChips(RoomLook.tileLooks, selection: $look.tileLook, title: "Вид плитки") }
            OptionChips(RoomLook.wallColors, selection: $look.wallColor, title: "Цвет стен")
            if let render {
                if let before {
                    BeforeAfterSlider(before: before, after: render).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    Text("Двигайте шторку: слева 3D‑вид из скана, справа — с отделкой. Нажмите «Открыть», чтобы увеличить.").font(.footnote).foregroundStyle(Theme.muted)
                    Button("Открыть картинку") { openedRender = true }.font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                } else {
                    Button { openedRender = true } label: {
                        Image(uiImage: render).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                            .overlay(alignment: .bottomLeading) { MadeByAIBadge().padding(10) }
                    }
                    .buttonStyle(PremiumCardPressStyle())
                }
                ShareLink(item: Image(uiImage: render), preview: SharePreview(plan.name, image: Image(uiImage: render))) {
                    SecondaryActionLabel(title: "Отправить картинку", icon: "square.and.arrow.up")
                }
                .buttonStyle(PremiumPressStyle())
                if let renderTime { PerfDoneLabel(text: renderTime) }
                SavePictureToObjectButton(image: render, title: "Комната «\(plan.name)» с отделкой")
            }
            if rendering {
                VStack(spacing: 10) {
                    SkeletonBlock(height: 180, radius: 20)
                    HStack(spacing: 10) {
                        Image(systemName: "wand.and.stars").foregroundStyle(Theme.accent).symbolEffect(.pulse, isActive: rendering)
                        Text("Рисуем комнату… обычно 1–2 минуты, иногда дольше. Остановить — на плашке задачи.").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity)
            } else if RoomMaterialsRender.running.contains(plan.id) {
                // Рендер, начатый до того, как экран закрыли и открыли снова, ещё идёт: второй платный запуск не начинаем.
                Label("Рендер этой комнаты ещё идёт — он появится в «Мои файлы».", systemImage: "hourglass").font(.subheadline).foregroundStyle(Theme.muted)
            } else {
                PrimaryButton(title: render == nil ? "Показать комнату с этой отделкой" : "Нарисовать заново", icon: "wand.and.stars") { Task { await visualize() } }
                    .maketDisabled(store.photorealAvailable || store.usesAIServer
                                   ? nil : "Картинки ИИ сейчас не подключены — расчёт и список материалов работают и без них.", dims: false)
                LockedPriceNote(frames: 1)
            }
            if let renderError { Label(renderError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    /// Комната с выбранной отделкой — через общий геометрически точный конвейер: точный эскиз из 3D, ИИ меняет только
    /// материалы и свет, iPhone сверяет линии; искажённый кадр перерисовывается, не вышло — точный 3D‑кадр с пометкой.
    /// Выбранная отделка строится в 3D до съёмки эскиза (цвет и рисунок пола, цвет стен, плитка на стенах): ИИ видит её
    /// на кадре 1 и не перекрашивает комнату сам, а швы плитки есть на эскизе и не считаются выдуманными линиями.
    private func visualize() async {
        let dressed = look.proposal(plan: plan, works: works, room: room)
        // Кнопка гаснет сразу: съёмка эскиза тоже идёт под индикатором, второе нажатие не начнёт второй запуск.
        guard !RoomMaterialsRender.running.contains(plan.id) else { return }
        rendering = true; renderError = nil; renderTime = nil
        let planID = plan.id
        RoomMaterialsRender.running.insert(planID)
        defer { rendering = false; RoomMaterialsRender.running.remove(planID) }
        guard let sketch = await LockedShots.roomAsync(plan: plan, proposal: dressed) else { renderError = "Не получилось построить вид комнаты."; return }
        var recipe = RenderRecipe(feature: .materials, view: .interior, fov: sketch.fov, aspect: "4:3")
        recipe.light = .day
        recipe.outside = .plain
        recipe.style = look.finishes(works: works)
        let facts = Room3DBuilder.facts(plan: plan, proposal: dressed) + " The room right after renovation, ready to move in."
        let job = RenderJobState.shared("materials-\(plan.id)")
        job.begin(frames: 1)
        // Плашка задачи: ход и «Остановить» (ключ «render:materials-…» — та же задача, что «render-materials-…»).
        let liveID = "render-materials-\(plan.id)"
        LiveProgress.shared.start(liveID, kind: "render", title: "Комната с отделкой".tr, symbol: "wand.and.stars", stage: "Рисуем фото комнаты…".tr,
                                  place: plan.name, expected: 60)
        do {
            // Свой ключ на каждое нажатие: повтор после обрыва связи или возврата из фона присоединяется к рисующемуся
            // кадру (или берёт готовый из кэша) и не оплачивается второй раз; «Нарисовать заново» — новый вариант.
            let requestKey = "render:materials-\(plan.id):\(UUID().uuidString.prefix(8))"
            let result = try await LockedShots.render(sketch, recipe: recipe, facts: facts, requestKey: requestKey,
                                                      library: .renders, useAnchor: false, job: job, store: store)
            render = result.image
            renderTime = result.seconds.map { PerfText.done($0) }
            if result.fallback {
                // Точный 3D‑кадр — только на этот раз и с пометкой: облик комнаты (картинка объекта, его галерея) не
                // заменяется им, прежний одобренный облик остаётся; «Нарисовать заново» доступно. Шторка «до/после»
                // не нужна — обе стороны были бы одним и тем же кадром.
                before = nil
                renderError = result.fallbackMessage(" ")
                Haptics.warning()
            } else {
                before = sketch.beauty
                RoomLookStore.save(result.image, for: plan.id)
                RoomLookStore.saveBase(sketch.beauty, for: plan.id)
                Haptics.success()
            }
            LiveProgress.shared.finish(liveID, stage: result.doneMessage(), action: "Смотреть".tr)
        } catch {
            LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true)
            // Остановили с плашки — без извинений.
            if error is CancellationError || (error as? RenderStop) == .cancelled { return }
            renderError = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Визуализация комнаты")
        }
    }
}

/// Ссылки на предложения, по которым взята цена; без ссылки — пометка «ориентир».
struct PriceSourceLinks: View {
    let sources: [MarketEstimateSource]
    var hasPrice = true
    var body: some View {
        if !sources.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sources.prefix(3), id: \.url) { source in
                        if let url = URL(string: source.url) {
                            Link(destination: url) {
                                Label(source.title.isEmpty ? (url.host ?? "источник") : source.title, systemImage: "link").font(.footnote.weight(.semibold)).lineLimit(1)
                                    .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.accentTint, in: MaketPlate()).foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
            }
        } else if hasPrice {
            Text("ориентир — без ссылки").font(.footnote.weight(.semibold)).foregroundStyle(Theme.gold)
        }
    }
}

/// Цвета и вид отделки для картинки — простые варианты, без каталога.
struct RoomLook: Equatable {
    var floorTone = "light"
    var tileLook = "stone"
    var wallColor = "white"

    static let floorTones = [("light", "Светлый"), ("medium", "Средний"), ("dark", "Тёмный")]
    static let tileLooks = [("stone", "Под камень"), ("concrete", "Под бетон"), ("wood", "Под дерево"), ("plain", "Однотонная")]
    static let wallColors = [("white", "Белые"), ("beige", "Бежевые"), ("grey", "Серые"), ("warm", "Тёплые"), ("green", "Шалфей")]

    /// Пол и стены по‑английски (для фактов сцены и рецепта).
    private func surfaces(works: RoomWorks) -> (floor: String, walls: String) {
        let tone = ["light": "light", "medium": "medium-tone", "dark": "dark"][floorTone] ?? "light"
        let tile = ["stone": "marble-look", "concrete": "concrete-look", "wood": "wood-look", "plain": "plain matte"][tileLook] ?? "matte"
        let wall = ["white": "warm white", "beige": "soft beige", "grey": "light grey", "warm": "warm sand", "green": "muted sage green"][wallColor] ?? "white"
        var floor: String
        if works.floorTiles {
            floor = "\(tone) \(tile) porcelain floor tiles \(Int(works.floorTileLengthMM))x\(Int(works.floorTileWidthMM)) mm with thin \(Int(works.jointMM)) mm grout lines"
        } else if works.laminate {
            floor = "\(tone) oak laminate flooring"
        } else {
            floor = "\(tone) smooth floor finish"
        }
        var walls: String
        if works.wallTiles {
            let height = works.wallTileHeight < 0.3 ? "floor to ceiling" : "up to \(String(format: "%.1f", works.wallTileHeight)) m, \(wall) matte paint above"
            walls = "\(tile) wall tiles \(Int(works.wallTileWidthMM))x\(Int(works.wallTileLengthMM)) mm \(height)"
        } else {
            walls = "smooth walls painted matte \(wall)"
        }
        return (floor, walls)
    }

    /// Отделка по‑английски для рецепта (стиль кадра): пол, стены, потолок — только материалы и цвета.
    func finishes(works: RoomWorks) -> String {
        let parts = surfaces(works: works)
        let skirting = works.skirting ? " Neat skirting boards." : ""
        return "Floor: \(parts.floor). Walls: \(parts.walls). Ceiling: flat, painted matte white.\(skirting)"
    }

    /// Цвет пола по тону и виду плитки (или ламината), #RRGGBB.
    private func floorHex(works: RoomWorks) -> String {
        let index = ["light": 0, "medium": 1, "dark": 2][floorTone] ?? 0
        let tones: [String]
        if works.floorTiles {
            switch tileLook {
            case "concrete": tones = ["#C9C6C0", "#9C9993", "#5F5D5A"]
            case "wood": tones = ["#CDB08C", "#A27B55", "#5E4330"]
            case "plain": tones = ["#E8E6E1", "#BDB8B0", "#55524E"]
            default: tones = ["#E4E0D8", "#B9B2A6", "#5E5A55"]
            }
        } else {
            tones = ["#D2B48C", "#A47C52", "#5B4030"]
        }
        return tones[index]
    }

    /// Комната с этой отделкой для 3D‑эскиза: пустая (как на экране), пол — плитка или доска выбранного тона, стены —
    /// выбранного цвета, плитка на стенах — рисунком с швами. Высота раскладки на стене в 3D не повторяется:
    /// швы выше неё ИИ просто не рисует, а отсутствие линии проверка не наказывает.
    func proposal(plan: FloorPlan, works: RoomWorks, room: RoomKind) -> DesignProposal? {
        guard var proposal = OfflineDesigner.propose(plan: plan, style: "", purpose: room.purposeTitle, wishes: "") else { return nil }
        proposal.furniture = []
        proposal.zones = []
        let wall = ["white": "#F3F0EA", "beige": "#E6D9C4", "grey": "#D5D5D2", "warm": "#E8D8BE", "green": "#B7C2AE"][wallColor] ?? "#F3F0EA"
        proposal.palette = [wall, floorHex(works: works)]
        proposal.floor.color = floorHex(works: works)
        proposal.floor.pattern = ""
        if works.floorTiles {
            proposal.floor.material = "Керамогранит"
            proposal.floor.details = ""
        } else if works.laminate {
            proposal.floor.material = "Ламинат"
            proposal.floor.details = ""
        }
        proposal.walls.color = wall
        proposal.walls.material = works.wallTiles ? "Керамическая плитка" : "Краска"
        proposal.walls.pattern = works.wallTiles ? (["stone": "tile-marble", "concrete": "tile-square", "wood": "tile-square", "plain": "tile-square"][tileLook] ?? "tile-square") : ""
        proposal.ceiling.color = "#FFFFFF"
        proposal.ceiling.english = "flat matte painted ceiling"
        // Факты сцены описывают ту же отделку, что и 3D, а не встроенный «современный» стиль (плитку на стенах факты
        // называют по каталогу рисунка; размер и высоту раскладки рецепт берёт из `finishes`).
        let parts = surfaces(works: works)
        proposal.floor.english = parts.floor
        proposal.walls.english = parts.walls
        proposal.renderPromptEnglish = finishes(works: works)
        return proposal
    }
}

/// Последняя картинка комнаты с отделкой — в телефоне, чтобы не рисовать заново.
enum RoomLookStore {
    private static func url(_ id: UUID) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("RoomLooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(id.uuidString).jpg")
    }
    static func load(_ id: UUID) -> UIImage? { url(id).flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init(data:)) }
    static func save(_ image: UIImage, for id: UUID) { if let url = url(id), let data = image.jpegData(compressionQuality: 0.85) { try? data.write(to: url) } }
    /// «До»: 3D‑вид комнаты из скана, по которому рисовали.
    static func loadBase(_ id: UUID) -> UIImage? { url(id).map { $0.deletingPathExtension().appendingPathExtension("base.jpg") }.flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init(data:)) }
    static func saveBase(_ image: UIImage, for id: UUID) {
        if let url = url(id)?.deletingPathExtension().appendingPathExtension("base.jpg"), let data = image.jpegData(compressionQuality: 0.8) { try? data.write(to: url) }
    }
}

/// Рендеры отделки комнат в работе (по плану): экран закрыли и открыли снова — кнопка не начнёт второй платный рендер.
@MainActor enum RoomMaterialsRender {
    static var running: Set<UUID> = []
}

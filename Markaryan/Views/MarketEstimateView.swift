import SwiftUI

// MARK: - Market estimate of a design project: every material and work at market prices with sources

struct MarketEstimateSource: Codable, Hashable {
    var title: String
    var url: String
    var price: Double?
}

struct MarketEstimateRow: Codable, Identifiable, Hashable {
    var id: String { name + "|" + kind }
    var name: String
    var kind: String
    var unit: String?
    var quantity: Double?
    var low: Double?
    var typical: Double?
    var high: Double?
    var example: String?
    var sources: [MarketEstimateSource]?
    var missing: Bool?

    var total: Double { (quantity ?? 0) * (typical ?? 0) }
    var totalLow: Double { (quantity ?? 0) * (low ?? typical ?? 0) }
    var totalHigh: Double { (quantity ?? 0) * (high ?? typical ?? 0) }
    var hasPrice: Bool { missing != true && (typical ?? 0) > 0 }
}

struct MarketEstimate: Codable {
    var city: String
    var updatedAt: String
    var items: [MarketEstimateRow]
}

/// What goes to the price search: name, amount and whether it is a material or a work.
struct MarketEstimateRequestItem {
    var name: String
    var kind: String
    var amount: String = ""
    var unit: String = ""
    var quantity: Double = 0
    var dictionary: [String: Any] { ["name": name, "kind": kind, "amount": amount, "unit": unit, "quantity": quantity] }

    /// Materials of the concept and the finishes with areas from the scan, plus the usual works.
    /// The same amounts as «Материалы комнаты» and the studio estimate: net floor and walls (minus openings, plus columns),
    /// skirting without door widths, electrics by the ElectricPlanner points, typed windows and doors one by one.
    static func items(plan: FloorPlan, proposal: DesignProposal) -> [MarketEstimateRequestItem] {
        let s = RoomMaterials.surfaces(plan)
        let floor = rounded(s.floor)
        let ceiling = rounded(s.ceiling)
        let walls = rounded(s.wallsNet)
        let skirting = rounded(max(0, s.perimeter - s.doorsWidth))
        var list: [MarketEstimateRequestItem] = []
        func finish(_ value: DesignFinish, _ surface: String, _ area: Double) {
            guard !value.material.isEmpty, area > 0 else { return }
            list.append(.init(name: "\(value.material) — \(surface)", kind: "material", unit: "м²", quantity: rounded(area * 1.1)))
        }
        finish(proposal.floor, "пол", floor)
        finish(proposal.walls, "стены", walls)
        finish(proposal.ceiling, "потолок", ceiling)
        for material in proposal.materials.prefix(12) where !list.contains(where: { $0.name.hasPrefix(material.name) }) {
            list.append(conceptMaterial(material, floor: floor, walls: walls, ceiling: ceiling))
        }
        list += openings(plan)
        let electric = ElectricPlanner.plan(for: plan, proposal: proposal, room: RoomKind.detect(plan: plan, proposal: proposal))
        let wiring = electric.sockets.count + electric.switches.count
        list += [
            .init(name: "Подготовка и выравнивание пола", kind: "work", unit: "м²", quantity: floor),
            .init(name: "Укладка напольного покрытия\(proposal.floor.material.isEmpty ? "" : ": \(proposal.floor.material)")", kind: "work", unit: "м²", quantity: floor),
            .init(name: "Шпаклёвка и подготовка стен", kind: "work", unit: "м²", quantity: walls),
            .init(name: "Отделка стен\(proposal.walls.material.isEmpty ? "" : ": \(proposal.walls.material)")", kind: "work", unit: "м²", quantity: walls),
            .init(name: "Отделка потолка\(proposal.ceiling.material.isEmpty ? "" : ": \(proposal.ceiling.material)")", kind: "work", unit: "м²", quantity: ceiling),
        ]
        if skirting > 0 { list.append(.init(name: "Монтаж плинтуса", kind: "work", unit: "м.п.", quantity: skirting)) }
        if wiring > 0 { list.append(.init(name: "Электромонтаж: розетки и выключатели", kind: "work", unit: "шт", quantity: Double(wiring))) }
        if !electric.lights.isEmpty { list.append(.init(name: "Монтаж светильников", kind: "work", unit: "шт", quantity: Double(electric.lights.count))) }
        return list
    }

    private static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    /// A material of the concept: the surface it is for gives the area; otherwise the amount the designer wrote («12 м²», «3 шт»).
    private static func conceptMaterial(_ material: DesignMaterial, floor: Double, walls: Double, ceiling: Double) -> MarketEstimateRequestItem {
        let place = material.where.lowercased()
        let area: Double? = place.contains("пол") && !place.contains("потол") ? floor : place.contains("стен") ? walls : place.contains("потол") ? ceiling : nil
        if let area, area > 0 { return .init(name: material.name, kind: "material", amount: material.amount, unit: "м²", quantity: rounded(area * 1.1)) }
        let text = material.amount.trimmingCharacters(in: .whitespaces)
        let digits = text.prefix { $0.isNumber || $0 == "," || $0 == "." || $0 == " " }
        if let value = CalculationEngine.parse(String(digits).replacingOccurrences(of: " ", with: "")), value > 0 {
            let unit = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
            return .init(name: material.name, kind: "material", amount: material.amount, unit: unit, quantity: value)
        }
        return .init(name: material.name, kind: "material", amount: material.amount)
    }

    /// Windows and doors with a chosen type: the product by its size and the installation. Untyped openings are not priced
    /// (as in the studio estimate) — the type changes the price several times over.
    private static func openings(_ plan: FloorPlan) -> [MarketEstimateRequestItem] {
        var list: [MarketEstimateRequestItem] = []
        let mm = { (metres: Double) in String(Int((metres * 1000).rounded())) }
        for segment in plan.segments where segment.kind == .window {
            guard let spec = segment.window else { continue }
            let size = mm(segment.length) + "×" + mm(segment.height) + " мм"
            list.append(.init(name: "Окно \(spec.profile.title), \(spec.glazing.title), \(size)", kind: "material", unit: "шт", quantity: 1))
            list.append(.init(name: "Монтаж окна по ГОСТ 30971 (\(spec.profile.title))", kind: "work", unit: "м²", quantity: rounded(segment.length * segment.height)))
        }
        for segment in plan.segments where segment.isDoorLeaf {
            guard let spec = segment.door else { continue }
            let size = mm(segment.length) + "×" + mm(segment.height) + " мм"
            list.append(.init(name: "Дверь: \(spec.kind.title), \(spec.material.title), \(size)", kind: "material", unit: "шт", quantity: 1))
            list.append(.init(name: "Установка двери: \(spec.kind.title)", kind: "work", unit: "шт", quantity: 1))
        }
        return list
    }

    /// The scope for a craftsman: what to do and how much, without prices (the market sum is shown only to the user).
    static func scopeText(plan: FloorPlan, proposal: DesignProposal, city: String) -> String {
        let floor = CalculationEngine.format(rounded(RoomMaterials.surfaces(plan).floor))
        var lines = [String(format: "Здравствуйте! Нужна отделка помещения «%@», %@ м², %@.".tr, plan.name.tr, floor, city)]
        let works = items(plan: plan, proposal: proposal).filter { $0.kind == "work" && $0.quantity > 0 }
        lines += works.map { "• \($0.name) — \(CalculationEngine.format($0.quantity)) \($0.unit)" }
        lines.append("Подскажите вашу цену за работу и сроки?".tr)
        return lines.joined(separator: "\n")
    }
}

/// Whom to call: the works split by trade, the volume and the market price of the WORK for each (shown only to the user).
enum CrewScopes {
    /// Work rows of a market estimate grouped by `Trade.classify`, in the order they first appear.
    static func from(rows: [MarketEstimateRow], title: String, city: String) -> [WorkScope] {
        var works: [Work] = []
        for row in rows where row.kind == "work" {
            works.append(Work(line: ScopeLine(name: row.name, quantity: row.quantity, unit: row.unit ?? ""), labor: row.hasPrice ? row.total : 0))
        }
        return group(works, title: title, city: city)
    }

    /// Works of a document or parameter estimate (house, metal): every work row with its labour sum.
    /// Цена работы — ориентир, а не рынок города, если вся смета по ориентиру (`isGuidePrices`) или у работы цена
    /// оценочная (`price.estimated`: книги цен по городу нет — медиана по России или региональный ориентир сервера).
    static func from(doc: DocEstimateResult, title: String) -> [WorkScope] {
        var works: [Work] = []
        // «Техника и доставка» — аренда и рейсы, не работа мастера (как в `DocCrewCard`): её сумма не цена работы.
        for section in doc.sections where section.title != "Техника и доставка" {
            for work in section.items {
                works.append(Work(line: ScopeLine(name: work.name, quantity: work.quantity, unit: work.unit), labor: work.laborSum ?? 0,
                                  guide: doc.isGuidePrices || work.price?.estimated == true))
            }
        }
        return group(works, title: title, city: doc.city)
    }

    /// Any work lines with their labour sums (same order): the studio estimate, a parameter estimate.
    static func from(lines: [ScopeLine], labor: [Double], title: String, city: String) -> [WorkScope] {
        let works = lines.enumerated().map { index, line in Work(line: line, labor: index < labor.count ? labor[index] : 0) }
        return group(works, title: title, city: city)
    }

    private struct Work {
        let line: ScopeLine
        let labor: Double
        /// Цена работы — ориентир (не рынок города): специальность с такой работой подписана «ориентир 2026».
        var guide = false
    }

    private static func group(_ works: [Work], title: String, city: String) -> [WorkScope] {
        var order: [Trade] = []
        var lines: [Trade: [ScopeLine]] = [:]
        var labor: [Trade: Double] = [:]
        var guides = Set<Trade>()
        for work in works {
            let trade = Trade.classify(work.line.name)
            if lines[trade] == nil { order.append(trade) }
            lines[trade, default: []].append(work.line)
            labor[trade, default: 0] += work.labor
            if work.guide && work.labor > 0 { guides.insert(trade) }
        }
        return order.map { trade in
            let sum = labor[trade] ?? 0
            return WorkScope(trade: trade, title: title, lines: lines[trade] ?? [], place: city.isEmpty ? nil : city, marketLabor: sum > 0 ? sum : nil,
                             marketLaborIsGuide: sum > 0 && guides.contains(trade) ? true : nil)
        }
    }
}

// MARK: - «Указать мою оценку»: своя сумма в тексте подрядчику

/// Текст подрядчику — объёмы и город, без рыночной суммы: она видна только вам и не задаёт ему цену. «Указать мою оценку»
/// (по умолчанию выключено) добавляет к тексту сумму, которую человек впишет сам.
struct OwnEstimateField: View {
    @Binding var on: Bool
    @Binding var amount: String
    /// Работы по смете — подсказка только для вас (в текст не попадает); nil или 0 — без подсказки.
    var reference: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Указать мою оценку", isOn: $on.animation(.snappy))
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).tint(Theme.accent)
            if on {
                HStack(spacing: 8) {
                    TextField("Сумма за работу", text: $amount)
                        .keyboardType(.numbersAndPunctuation).submitLabel(.done)
                        .font(.headline.monospacedDigit())
                    Text(CalculationEngine.currencySymbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                .padding(12).fieldSurface(12)
                if let reference, reference > 0 {
                    Text(String(format: "По смете работы ≈ %@ — эту сумму видите только вы".tr, CalculationEngine.money(reference)))
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text((on ? "Ваша сумма попадёт в сообщение подрядчику." : "Подрядчик получит объёмы и город — без рыночной цены, чтобы назвал свою.").tr)
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 18)
    }

    /// Текст подрядчику: объёмы и — если оценка включена и вписана — «Моя оценка работ: …».
    static func message(_ summary: String, on: Bool, amount: String) -> String {
        guard on, let value = CalculationEngine.parse(amount.filter { !$0.isWhitespace }), value > 0 else { return summary }
        return summary + "\n" + String(format: "Моя оценка работ: %@.".tr, CalculationEngine.money(value))
    }
}

/// Подрядчики города (партнёры) с «Указать мою оценку» над ними: без неё в текст идут только объёмы.
struct PartnerOfferWithEstimate: View {
    @EnvironmentObject private var store: AppStore
    /// Категория работ для партнёров (как у `PartnerOfferSection`).
    let category: String
    /// Текст подрядчику без цен.
    let summary: String
    /// Работы по смете — подсказка только для вас.
    var reference: Double? = nil
    @State private var on = false
    @State private var amount = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.userRegion != nil { OwnEstimateField(on: $on, amount: $amount, reference: reference) }
            PartnerOfferSection(category: category, summary: OwnEstimateField.message(summary, on: on, amount: amount))
        }
    }
}

/// «Кого позвать»: one row per trade — icon, number of works, the market price of the work (only for the user) and «Позвать».
struct WhoToCallCard: View {
    let scopes: [WorkScope]
    let city: String
    /// Подпись под заголовком: откуда цена работы (рынок или ориентир) и что мастер её не увидит. nil — по строкам:
    /// все по рынку — «по рынку», есть ориентир (`marketLaborIsGuide`) — «ориентир сметы» или «рынок города или ориентир 2026».
    var note: String? = nil

    private var resolvedNote: String {
        if let note { return note }
        if scopes.contains(where: { $0.marketLaborIsGuide == true }) { return StudioCrew.note(scopes) }
        return "Работы по специальностям. Цена работы — по рынку, видна только вам: в сообщение мастеру она не попадёт."
    }

    var body: some View {
        if !scopes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Кого позвать")
                Text(resolvedNote.tr)
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    ForEach(Array(scopes.enumerated()), id: \.offset) { index, scope in
                        row(scope)
                        if index < scopes.count - 1 { Divider().padding(.leading, 62) }
                    }
                }
                .softCard(radius: 20)
            }
        }
    }

    private func row(_ scope: WorkScope) -> some View {
        let trade = scope.trade ?? .general
        return HStack(spacing: 12) {
            GradientIconTile(trade.icon, palette: .blue, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(trade.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(String(format: "Работ: %lld".tr, scope.lines.count)).font(.footnote).foregroundStyle(Theme.muted)
                if let labor = scope.marketLabor, labor > 0 {
                    Text(laborLine(labor, guide: scope.marketLaborIsGuide == true))
                        .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.inkSecondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 6)
            CallMasterButton(scope: scope, title: "Позвать")
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    /// «≈ X · по рынку г. …»; ориентир (смета без книги цен города, ориентир студии) — «≈ X · ориентир 2026».
    private func laborLine(_ labor: Double, guide: Bool) -> String {
        let money = CalculationEngine.money(labor)
        if guide { return "≈ " + money + " · " + "ориентир 2026".tr }
        return city.isEmpty ? "≈ " + money : String(format: "≈ %@ · по рынку г. %@".tr, money, city)
    }
}

struct MarketEstimateView: View {
    @EnvironmentObject private var store: AppStore
    let plan: FloorPlan
    let proposal: DesignProposal
    @State private var estimate: MarketEstimate?
    @State private var loading = false
    @State private var error: String?
    @State private var budgetDone = false
    /// «Закупка объекта» из блока «Что дальше».
    @State private var openShopping = false
    /// Ключ платного запроса: повтор после обрыва связи вернёт тот же ответ без второго списания.
    @State private var requestKey = UUID().uuidString

    private var rows: [MarketEstimateRow] { estimate?.items ?? [] }
    private var total: Double { rows.reduce(0) { $0 + $1.total } }
    private var low: Double { rows.reduce(0) { $0 + $1.totalLow } }
    private var high: Double { rows.reduce(0) { $0 + $1.totalHigh } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    GradientIconTile("rublesign", palette: .green, size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        KickerLabel("Смета по рынку")
                        Text(proposal.title.tr).font(.system(.title, weight: .heavy)).tracking(-0.8).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        Text(String(format: "%@ · %@ м²".tr, plan.name, CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10))).captionStyle()
                    }
                }
                StepsBar(steps: ["Дизайн", "Цены города", "Смета"], current: estimate == nil ? 1 : 2, hint: stepHint)
                if let estimate {
                    totalCard(estimate)
                    section("Материалы", rows.filter { $0.kind == "material" }, city: estimate.city)
                    section("Работы", rows.filter { $0.kind == "work" }, city: estimate.city)
                    WhoToCallCard(scopes: CrewScopes.from(rows: rows, title: roomTitle, city: estimate.city), city: estimate.city)
                    InfoNote(text: "Цены найдены в магазинах, на маркетплейсах и в прайсах мастеров вашего города: «обычно» — типичная цена, вилка — от недорогих до дорогих предложений. Нажмите на источник, чтобы проверить цену. Количество материалов — с запасом 10%.")
                    nextSteps(estimate)
                    // Подрядчику — только объёмы и город: рыночная сумма видна только вам и не задаёт ему цену.
                    PartnerOfferWithEstimate(category: "finishing", summary: MarketEstimateRequestItem.scopeText(plan: plan, proposal: proposal, city: estimate.city),
                                             reference: rows.filter { $0.kind == "work" }.reduce(0) { $0 + $1.total })
                } else if loading {
                    VStack(spacing: 14) {
                        GradientIconTile("magnifyingglass", palette: .green, size: 64)
                            .symbolEffect(.pulse)
                        Text("Ищем цены в магазинах и у мастеров \(store.projectCity)…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                        Text("Обычно 15–40 секунд. Можно свернуть приложение — пришлём уведомление.").font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        VStack(spacing: 10) {
                            SkeletonBlock(height: 64, radius: 18)
                            SkeletonBlock(height: 64, radius: 18)
                            SkeletonBlock(height: 64, radius: 18)
                        }
                        .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                } else {
                    if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger) }
                    // Что получите — до нажатия: что ищем, сколько ждать и сколько стоит.
                    Text("Найдём цены материалов и работ для этой комнаты в магазинах и у мастеров вашего города: обычную цену и вилку, со ссылками на источники. Обычно 15–40 секунд.")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    PrimaryButton(title: "Посчитать по рыночным ценам", icon: "magnifyingglass") { Task { await load() } }
                    PaidNote(kind: "priceEstimate25", items: MarketEstimateRequestItem.items(plan: plan, proposal: proposal).count)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Смета по рынку").helperScreen("Смета дизайн‑проекта по рынку", details: estimate.map { shareText($0) } ?? "").featureIntro(.marketEstimate)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $openShopping) { ShoppingListView() }
        // Платный расчёт — только по кнопке; готовая смета этого дизайна открывается сразу, без нового списания.
        .task { if estimate == nil { estimate = MarketEstimateCache.load(proposal.id) } }
    }

    /// «Санузел, 4,2 м²» — заголовок задания мастеру.
    private var roomTitle: String {
        String(format: "%@, %@ м²".tr, plan.name.tr, CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10))
    }

    /// Что происходит сейчас — строкой под шагами.
    private var stepHint: String {
        if estimate != nil { return "смета готова — добавьте её в бюджет объекта или отправьте" }
        if loading { return "ищем цены материалов и работ в вашем городе" }
        return "нажмите «Посчитать по рыночным ценам»"
    }

    /// Куда идти со сметой дальше: бюджет объекта, закупка, отправить.
    private func nextSteps(_ estimate: MarketEstimate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // «Что дальше» — шаги с пояснением: бюджет объекта и закупка.
            MaketNextSteps([
                MaketNextStep(symbol: "chart.pie", title: "В бюджет объекта",
                              detail: "Сумма комнаты — строкой в бюджет: видно план и сколько потрачено.") { toBudget() },
                MaketNextStep(symbol: "cart", title: "Закупка объекта",
                              detail: "Список покупок: что и сколько купить.") { openShopping = true }
            ], prominent: false)
            if budgetDone {
                Label("Смета добавлена в бюджет объекта — смотрите во вкладке «Проект».", systemImage: "checkmark.circle.fill")
                    .font(.footnote).foregroundStyle(Theme.success)
            } else if !store.inObject {
                Text("Сейчас без объекта — бюджет и задачи попадут в «Без объекта». Выберите объект на главной.").font(.footnote).foregroundStyle(Theme.muted)
            }
            ShareLink(item: shareText(estimate)) {
                HStack(spacing: 8) { Text("Отправить смету".tr).font(.headline); Image(systemName: "square.and.arrow.up").font(.subheadline.weight(.semibold)) }
                    .frame(maxWidth: .infinity).frame(minHeight: 54).foregroundStyle(Theme.onAccent)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                    .shadow(color: Theme.cardShadow, radius: 13, x: 0, y: 12)
            }
            .buttonStyle(PremiumPressStyle())
            // Сохранённая смета не обновляется сама: свежие цены — новым (платным) расчётом, по кнопке.
            Button { Task { await load() } } label: {
                Label("Пересчитать по свежим ценам".tr, systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.quiet)
            .disabled(loading)
            // Пересчёт — платный, как и первый расчёт: цена до нажатия.
            PaidNote(kind: "priceEstimate25", items: MarketEstimateRequestItem.items(plan: plan, proposal: proposal).count)
            if loading { ProgressView().frame(maxWidth: .infinity) }
            if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
        }
    }

    /// Одна строка бюджета на комнату; повторное нажатие обновляет сумму, а не дублирует.
    private func toBudget() {
        let id = "market-\(plan.id.uuidString)"
        let planned = total.rounded()
        if let index = store.budgetItems.firstIndex(where: { $0.id == id }) {
            store.budgetItems[index].planned = planned
        } else {
            var item = ProjectBudgetItem(id: id, title: String(format: "Отделка: %@".tr, plan.name))
            item.planned = planned
            store.budgetItems.append(item)
        }
        budgetDone = true
        Haptics.success()
    }

    private func load() async {
        guard let base = AIServerConfig.marketURL else { error = "Поиск цен работает через сервер приложения — он не подключён в этой сборке."; return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let result = try await ServerAIClient(base: base).priceEstimate(city: store.projectCity, items: MarketEstimateRequestItem.items(plan: plan, proposal: proposal), requestKey: requestKey)
            estimate = result
            MarketEstimateCache.save(result, for: proposal.id)
            requestKey = UUID().uuidString
            Haptics.success()
        } catch {
            self.error = error.localizedDescription; HelperCenter.shared.failed(error, action: "Посчитать смету по рынку")
        }
    }

    private func totalCard(_ estimate: MarketEstimate) -> some View {
        let materials = rows.filter { $0.kind == "material" }.reduce(0) { $0 + $1.total }
        let works = total - materials
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                KickerLabel("Рынок · \(estimate.city)", icon: "mappin.and.ellipse")
                Spacer()
                StatusTag("Цены города", kind: .success, icon: "checkmark")
            }
            Text(CalculationEngine.money(total)).maketFont(40, .heavy, relativeTo: .largeTitle).tracking(-1.2).monospacedDigit().foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.6).lineLimit(1).contentTransition(.numericText(value: total))
            if high > low { Text("Вилка: \(CalculationEngine.money(low)) – \(CalculationEngine.money(high))").font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Theme.muted) }
            if total > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 3) {
                        MaketPlate().fill(Theme.accentGradient).frame(width: max(6, proxy.size.width * materials / total))
                        MaketPlate().fill(Theme.ink)
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
            HStack {
                legend("Материалы", materials, Theme.fill)
                Spacer()
                legend("Работы", works, Theme.sky)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: Theme.Radius.hero, raised: true)
    }

    private func legend(_ title: String, _ value: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) { Circle().fill(color).frame(width: 8, height: 8); Text(title.tr).font(.captionMedium).foregroundStyle(Theme.muted) }
            Text(CalculationEngine.money(value)).font(.system(.headline, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
        }
    }

    private func section(_ title: String, _ items: [MarketEstimateRow], city: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !items.isEmpty {
                SectionHeader(title)
                ForEach(Array(items.enumerated()), id: \.element.id) { index, row in
                    MarketEstimateRowCard(row: row, city: city, scopeTitle: roomTitle).appearStagger(index: index, step: 0.03)
                }
            }
        }
    }

    private func shareText(_ estimate: MarketEstimate) -> String {
        var lines = ["СМЕТА ПО РЫНОЧНЫМ ЦЕНАМ · \(plan.name)", "Город: \(estimate.city)", ""]
        for row in estimate.items where row.hasPrice {
            lines.append("\(row.name): \(CalculationEngine.format(row.quantity ?? 0)) \(row.unit ?? "") × \(CalculationEngine.money(row.typical ?? 0)) = \(CalculationEngine.money(row.total))")
        }
        lines += ["", "Итого: \(CalculationEngine.money(total)) (вилка \(CalculationEngine.money(low)) – \(CalculationEngine.money(high)))", "", Brand.shareFooter]
        return lines.joined(separator: "\n")
    }
}

/// One line of the estimate: price per unit, line total, the market range, a product example and sources.
struct MarketEstimateRowCard: View {
    let row: MarketEstimateRow
    /// Город цен: подпись цены работы «по рынку» и место в задании мастеру.
    var city: String = ""
    /// «Санузел, 4,2 м²» — заголовок задания мастеру из строки работы.
    var scopeTitle: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(row.kind == "work" ? "hammer.fill" : "shippingbox.fill", palette: row.kind == "work" ? .blue : .amber, size: 36)
                Text(row.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if row.hasPrice { Text(CalculationEngine.money(row.total)).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink) }
            }
            if row.hasPrice {
                Text("\(CalculationEngine.format(row.quantity ?? 0)) \(row.unit ?? "") × \(CalculationEngine.money(row.typical ?? 0))")
                    .font(.footnote).foregroundStyle(Theme.muted)
                rangeBar
                if let example = row.example, !example.isEmpty {
                    Label(example.tr, systemImage: "tag").font(.footnote).foregroundStyle(Theme.ink).lineLimit(2)
                }
                PriceSourceLinks(sources: row.sources ?? [])
            } else {
                Text("Нет надёжных рыночных данных — уточните цену у продавца.").font(.footnote).foregroundStyle(Theme.muted)
            }
            if row.kind == "work" {
                HStack {
                    Spacer(minLength: 0)
                    CallMasterButton(scope: scope, title: "Найти мастера")
                }
            }
        }
        .padding(14)
        .softCard(radius: 20)
    }

    /// Одна работа строки — задание мастеру: объём без цены, цена рынка — только для вас.
    private var scope: WorkScope {
        WorkScope(trade: Trade.classify(row.name), title: scopeTitle.isEmpty ? row.name : scopeTitle,
                  lines: [ScopeLine(name: row.name, quantity: row.quantity, unit: row.unit ?? "")],
                  place: city.isEmpty ? nil : city, marketLabor: row.hasPrice && row.total > 0 ? row.total : nil)
    }

    /// Low — typical — high on one line.
    private var rangeBar: some View {
        let low = row.low ?? row.typical ?? 0, high = row.high ?? row.typical ?? 0, typical = row.typical ?? 0
        let position = high > low ? (typical - low) / (high - low) : 0.5
        return VStack(spacing: 4) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    MaketPlate().fill(Theme.panelRaised).frame(height: 6)
                    MaketPlate().fill(Theme.accentTint).frame(height: 6)
                    Circle().fill(Theme.accentGradient).overlay(Circle().strokeBorder(.white, lineWidth: 2)).frame(width: 14, height: 14).offset(x: max(0, min(proxy.size.width - 12, proxy.size.width * position - 6)))
                }
            }
            .frame(height: 12)
            HStack {
                Text(CalculationEngine.money(low)); Spacer(); Text("обычно \(CalculationEngine.money(typical))").fontWeight(.semibold); Spacer(); Text(CalculationEngine.money(high))
            }
            .font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
        }
    }
}

/// Готовые сметы по рынку — по одной на дизайн‑проект, в файлах (оплаченный результат не теряется при закрытии экрана).
enum MarketEstimateCache {
    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("market-estimates", isDirectory: true)
    }

    static func load(_ id: UUID) -> MarketEstimate? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(id.uuidString + ".json")) else { return nil }
        return try? JSONDecoder().decode(MarketEstimate.self, from: data)
    }

    static func save(_ estimate: MarketEstimate, for id: UUID) {
        guard let data = try? JSONEncoder().encode(estimate) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(id.uuidString + ".json"), options: [.atomic])
    }
}

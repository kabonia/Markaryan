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
    /// Свой материал с ценой с его карточки: в магазинах не искали.
    var own: Bool? = nil

    var isOwn: Bool { own == true }
    var total: Double { (quantity ?? 0) * (typical ?? 0) }
    var totalLow: Double { (quantity ?? 0) * (low ?? typical ?? 0) }
    var totalHigh: Double { (quantity ?? 0) * (high ?? typical ?? 0) }
    var hasPrice: Bool { missing != true && (typical ?? 0) > 0 }
}

extension MarketEstimateRow {
    init(own name: String, unit: String, quantity: Double, price: Double) {
        self.init(name: name, kind: "material", unit: unit, quantity: quantity, low: price, typical: price, high: price, own: true)
    }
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
        // Свой материал с ценой в магазинах не ищем: его строка — `ownRows`.
        func finish(_ value: DesignFinish, _ surface: String, _ area: Double) {
            guard !value.material.isEmpty, area > 0, StudioPriceBook.ownMaterialPrice(value.pattern) == nil else { return }
            list.append(.init(name: "\(value.material) — \(surface)", kind: "material", unit: "м²", quantity: rounded(area * 1.1)))
        }
        finish(proposal.floor, "пол", floor)
        finish(proposal.walls, "стены", walls)
        finish(proposal.ceiling, "потолок", ceiling)
        for material in proposal.materials.prefix(12) where !list.contains(where: { $0.name.hasPrefix(material.name) }) && !ownNames(proposal).contains(material.name) {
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

    private static func ownNames(_ proposal: DesignProposal) -> Set<String> {
        Set([proposal.floor, proposal.walls].filter { StudioPriceBook.ownMaterialPrice($0.pattern) != nil }.map(\.material))
    }

    /// Свои материалы на полу и стенах — с ценой с их карточки, без поиска.
    static func ownRows(plan: FloorPlan, proposal: DesignProposal) -> [MarketEstimateRow] {
        let s = RoomMaterials.surfaces(plan)
        return [(proposal.floor, "пол", s.floor), (proposal.walls, "стены", s.wallsNet)].compactMap { finish, surface, area in
            guard area > 0, let price = StudioPriceBook.ownMaterialPrice(finish.pattern) else { return nil }
            return MarketEstimateRow(own: "\(finish.material) — \(surface)", unit: "м²", quantity: rounded(area * 1.1), price: price)
        }
    }

    private static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    /// A material of the concept: pieces and metres as the designer wrote («3 шт», «18 м»); the rest by the area of its surface.
    private static func conceptMaterial(_ material: DesignMaterial, floor: Double, walls: Double, ceiling: Double) -> MarketEstimateRequestItem {
        let place = material.where.lowercased()
        let area: Double? = place.contains("пол") && !place.contains("потол") ? floor : place.contains("стен") ? walls : place.contains("потол") ? ceiling : nil
        let text = material.amount.trimmingCharacters(in: CharacterSet(charactersIn: " \u{00a0}≈~"))
        let digits = text.prefix { $0.isNumber || $0 == "," || $0 == "." || $0 == " " }
        let unit = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        let value = CalculationEngine.parse(String(digits).replacingOccurrences(of: " ", with: "")) ?? 0
        // «Светильники, потолок, 6 шт», «клей, пол и стены, ≈ 6 меш.» — вещи и мешки: раньше их считали метрами потолка и пола.
        let inPieces = value > 0 && !unit.isEmpty && !["м²", "м2", "кв"].contains { unit.lowercased().hasPrefix($0) }
        if let area, area > 0, !inPieces {
            return .init(name: material.name, kind: "material", amount: material.amount, unit: "м²", quantity: rounded(area * 1.1))
        }
        if value > 0 { return .init(name: material.name, kind: "material", amount: material.amount, unit: unit, quantity: value) }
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

/// Поиск цен дизайна живёт дольше экрана: вышли и вернулись — ждём тот же ответ, а не платим за второй.
@MainActor final class DesignPrices: ObservableObject {
    static let shared = DesignPrices()

    /// Найденное: дизайн → цены (на диске — `MarketEstimateCache`).
    @Published private(set) var found: [UUID: MarketEstimate] = [:]
    /// Ищем сейчас: дизайн → когда начали.
    @Published private(set) var searching: [UUID: Date] = [:]
    @Published private(set) var failures: [UUID: SavedFailure] = [:]

    private init() {}

    /// Готовое — с диска: цены могли купить раньше или удалить в «Файлах».
    func open(_ design: UUID) {
        guard searching[design] == nil else { return }
        found[design] = MarketEstimateCache.load(design)
    }

    /// Ключ по содержанию: оборвалась связь или закрыли приложение — тот же запрос сервер отдаст без второй оплаты.
    /// Цены уже есть — «свежие» ищутся новым запросом.
    private func requestKey(_ design: UUID, city: String, asks: [MarketEstimateRequestItem]) -> String {
        var parts: [String] = [city, found[design]?.updatedAt ?? ""]
        for ask in asks { parts.append(ask.name + "|" + ask.unit + "|" + String(ask.quantity)) }
        return "design-prices-" + design.uuidString + "-" + AILaunch.mark(parts)
    }

    func search(_ design: UUID, plan: FloorPlan, store: AppStore, asks: [MarketEstimateRequestItem], price: AIPrice) {
        let city = store.priceCity.city
        guard searching[design] == nil, !city.isEmpty, !ExampleHouse.shared.stops(.materialPrices) else { return }
        guard let base = AIServerConfig.marketURL else {
            failures[design] = SavedFailure("Поиск цен работает через сервер приложения — он не подключён в этой сборке.")
            return
        }
        failures[design] = nil
        searching[design] = Date()
        let key = requestKey(design, city: city, asks: asks)
        let launch = AILaunch(.materialPrices, price: price, place: AIPlace(title: plan.name, planID: plan.id, objectID: store.activeProjectID), key: key)
        Task {
            do {
                let result = try await launch.run { try await ServerAIClient(base: base).priceEstimate(city: city, items: asks, requestKey: key) }
                found[design] = result
                MarketEstimateCache.save(result, for: design)
                if store.planInAnyObject(plan.id) == nil {
                    // Комнату удалили, пока искали: оплаченное — в «Оплаченные», как всё остальное этой комнаты.
                    DataDeletion.remove(.marketEstimate, key: design.uuidString, title: "Цена этого дизайна".tr + " · " + plan.name.tr)
                    found[design] = nil
                }
                Haptics.success()
            } catch {
                failures[design] = SavedFailure(error)
                HelperCenter.shared.noted(error, action: "Цена этого дизайна")
            }
            searching[design] = nil
        }
    }
}

/// Строка «Цена этого дизайна» у комнаты: ищем — так и сказано, нашли — сумма справа, ещё не искали — цена поиска.
struct DesignPriceRow: View {
    let plan: FloorPlan
    @ObservedObject private var prices = DesignPrices.shared

    var body: some View {
        let design = plan.chosenProposal?.id
        let sum = design.flatMap { total($0) }
        let searching = design.map { prices.searching[$0] != nil } ?? false
        PlaceRow(.priceRoom(plan.id), "rublesign.circle", "Цена этого дизайна",
                 searching ? "Ищем цены…" : "по магазинам и мастерам вашего города",
                 clip: "mats", price: sum == nil && !searching ? "priceEstimate25" : nil, value: sum, last: true)
            .task(id: design) { if let design { prices.open(design) } }
    }

    private func total(_ design: UUID) -> String? {
        let sum = (prices.found[design]?.items ?? []).reduce(0) { $0 + $1.total }
        return sum > 0 ? MoneyText.short(sum) : nil
    }
}

/// «Цена этого дизайна»: материалы и работы комнаты по предложениям магазинов и мастеров города. Платно, один раз: готовая
/// цена открывается снова бесплатно.
struct MarketEstimateView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let plan: FloorPlan
    let proposal: DesignProposal
    @ObservedObject private var prices = DesignPrices.shared
    @State private var openShopping = false

    private var estimate: MarketEstimate? { prices.found[proposal.id] }
    private var loading: Bool { prices.searching[proposal.id] != nil }
    private var failure: SavedFailure? { prices.failures[proposal.id] }

    private var asks: [MarketEstimateRequestItem] { MarketEstimateRequestItem.items(plan: plan, proposal: proposal) }
    private var own: [MarketEstimateRow] { MarketEstimateRequestItem.ownRows(plan: plan, proposal: proposal) }
    private var rows: [MarketEstimateRow] { own + (estimate?.items ?? []) }
    private var total: Double { rows.reduce(0) { $0 + $1.total } }
    private var low: Double { rows.reduce(0) { $0 + $1.totalLow } }
    private var high: Double { rows.reduce(0) { $0 + $1.totalHigh } }
    private var price: AIPrice { BillingCenter.shared.price(.materialPrices, items: asks.count) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(proposal.title.tr).sectionTitleStyle().fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(roomTitle).captionStyle()
                }
                if let started = prices.searching[proposal.id] { AIWaitCard(.materialPrices, startedAt: started, place: .room, onHide: { dismiss() }) }
                if let estimate { ready(estimate) } else if !loading { intro }
            }
            .padding(20)
            .readableWidth()
        }
        .maketPinned { bar }
        .screenBackground()
        .pageTitle("Цена этого дизайна")
        .helperScreen("Цена этого дизайна", details: estimate.map { shareText($0) } ?? "").featureIntro(.marketEstimate)
        .navigationDestination(isPresented: $openShopping) { ShoppingListView() }
        // Платный поиск — только по кнопке; готовая цена этого дизайна открывается сразу, без нового списания.
        .task { prices.open(proposal.id) }
    }

    /// «Санузел, 4,2 м²» — и заголовок задания мастеру.
    private var roomTitle: String {
        String(format: "%@, %@ м²".tr, plan.name.tr, CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10))
    }

    // MARK: До поиска

    @ViewBuilder private var intro: some View {
        Text("Найдём цены материалов и работ этой комнаты в магазинах и у мастеров вашего города — со ссылками. Бесплатная сумма комнаты остаётся в «Смете».")
            .font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        PriceCityRow()
        errorLabel
    }

    @ViewBuilder private var errorLabel: some View {
        if let failure {
            Label(failure.text, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            if failure.needsTopUp { PlaceLink(place: .credits) { Text("Пополнить").font(.subheadline.weight(.semibold)).maketWordLink() }.frame(minHeight: 44) }
        }
    }

    // MARK: Готово

    @ViewBuilder private func ready(_ estimate: MarketEstimate) -> some View {
        totalCard(estimate)
        section("Материалы", rows.filter { $0.kind == "material" }, city: estimate.city)
        section("Работы", rows.filter { $0.kind == "work" }, city: estimate.city)
        MaketActionGroup {
            BudgetPutRow(transfer: { store.designTransfer(room: plan.id, rows: rows.map { (name: $0.name, sum: $0.total, isWork: $0.kind == "work") }) })
            MaketActionRow(symbol: "cart", title: "Закупка", detail: "что и сколько купить", separator: true, clip: "cart") { openShopping = true }
            PlaceRow(.estimate, "banknote", "Открыть смету", "сумма всех комнат", clip: "smeta", last: true)
        }
        WhoToCallCard(scopes: CrewScopes.from(rows: rows, title: roomTitle, city: estimate.city), city: estimate.city)
        // Подрядчику — только объёмы и город: найденная сумма видна только вам и не задаёт ему цену.
        PartnerOfferWithEstimate(category: "finishing", summary: MarketEstimateRequestItem.scopeText(plan: plan, proposal: proposal, city: estimate.city),
                                 reference: rows.filter { $0.kind == "work" }.reduce(0) { $0 + $1.total })
        VStack(alignment: .leading, spacing: 8) {
            // Свежие цены — новым платным поиском: сама цена не обновляется.
            PaidButton(title: loading ? "Ищем цены…" : "Найти свежие цены", icon: "arrow.clockwise", work: .materialPrices, items: asks.count, busy: loading) { search() }
                .maketDisabled(loading ? "Обычно до минуты" : store.priceCity.searchBlock)
            errorLabel
        }
        Text("Обычная цена — середина найденных предложений. Материалы — с запасом 10 %.").captionStyle()
    }

    @ViewBuilder private var bar: some View {
        if let estimate {
            ShareLink(item: shareText(estimate)) { MaketButtonFace(title: "Отправить", icon: "paperplane.fill") }.buttonStyle(PressScaleStyle(scale: 0.98))
        } else if !loading {
            VStack(spacing: 8) {
                PaidButton(title: "Найти цены", icon: "magnifyingglass", work: .materialPrices, items: asks.count, primary: true) { search() }
                    .nikaOrbAvoids()
                    .maketDisabled(store.priceCity.searchBlock, dims: false)
                if store.priceCity.searchBlock != nil {
                    PlaceLink(place: .city) { Text("Выбрать город").font(.subheadline.weight(.semibold)).maketWordLink() }.frame(minHeight: 44)
                }
            }
        }
    }

    private func search() {
        guard store.priceCity.isChosen else { return }
        prices.search(proposal.id, plan: plan, store: store, asks: asks, price: price)
    }

    private func totalCard(_ estimate: MarketEstimate) -> some View {
        let materials = rows.filter { $0.kind == "material" }.reduce(0) { $0 + $1.total }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MoneyText.short(total)).maketFont(38, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.4).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if high > low { Text(MoneyText.usual(low, high)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink) }
                Text(String(format: "Цены города: %@".tr, estimate.city)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            SmetaSplit(slices: [SmetaSlice(title: "Работы", value: total - materials, color: StudioSplitBar.worksColor),
                                SmetaSlice(title: "Материалы", value: materials, color: StudioSplitBar.materialsColor)])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
    }

    @ViewBuilder private func section(_ title: String, _ items: [MarketEstimateRow], city: String) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title)
                // Два одинаковых окна — две одинаковые строки: номер по порядку, а не по названию.
                ForEach(Array(items.enumerated()), id: \.offset) { _, row in MarketEstimateRowCard(row: row, city: city, scopeTitle: roomTitle) }
            }
        }
    }

    private func shareText(_ estimate: MarketEstimate) -> String {
        var lines: [String] = ["Цена этого дизайна".tr + " · " + plan.name.tr, String(format: "Цены города: %@".tr, estimate.city), ""]
        for row in rows where row.hasPrice {
            let volume = CalculationEngine.format(row.quantity ?? 0) + " " + (row.unit ?? "").tr
            let unitPrice = CalculationEngine.unitMoney(row.typical ?? 0)
            lines.append(row.name.tr + ": " + volume + " × " + unitPrice + " = " + CalculationEngine.money(row.total))
        }
        var sum = "Итого".tr + ": " + CalculationEngine.money(total)
        if high > low { sum += ", " + MoneyText.usual(low, high) }
        lines += ["", sum, "", Brand.shareFooter]
        return lines.joined(separator: "\n")
    }
}

/// Строка цены: сумма, цена за единицу, «от и до», пример товара и ссылки.
struct MarketEstimateRowCard: View {
    let row: MarketEstimateRow
    /// Город цен: место в задании мастеру.
    var city: String = ""
    /// «Санузел, 4,2 м²» — заголовок задания мастеру из строки работы.
    var scopeTitle: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PriceRow(row.name, detail: row.hasPrice ? unitPrice : "Цену не нашли — уточните у продавца", text: row.hasPrice ? MoneyText.full(row.total) : "—",
                     mark: row.isOwn ? .own : nil, separator: false)
            if row.hasPrice, !row.isOwn {
                let low = row.low ?? row.typical ?? 0, high = row.high ?? row.typical ?? 0
                if high > low { Text(String(format: "за %@ — %@".tr, (row.unit ?? "").tr, MoneyText.fromTo(low, high))).font(.subheadline).foregroundStyle(Theme.muted) }
                if let example = row.example, !example.isEmpty { Label(example.tr, systemImage: "tag").font(.subheadline).foregroundStyle(Theme.ink) }
                PriceSourceLinks(sources: row.sources ?? [])
            }
            if row.kind == "work" { CallMasterButton(scope: scope, title: "Позвать") }
        }
        .padding(.horizontal, 16).padding(.bottom, 12).padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    /// «12 м² × 1 200 ₽».
    private var unitPrice: String {
        CalculationEngine.format(row.quantity ?? 0) + " " + (row.unit ?? "").tr + " × " + CalculationEngine.unitMoney(row.typical ?? 0)
    }

    /// Одна работа строки — задание мастеру: объём без цены, найденная цена — только для вас.
    private var scope: WorkScope {
        WorkScope(trade: Trade.classify(row.name), title: scopeTitle.isEmpty ? row.name : scopeTitle,
                  lines: [ScopeLine(name: row.name, quantity: row.quantity, unit: row.unit ?? "")],
                  place: city.isEmpty ? nil : city, marketLabor: row.hasPrice && row.total > 0 ? row.total : nil)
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

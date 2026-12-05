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
    static func items(plan: FloorPlan, proposal: DesignProposal) -> [MarketEstimateRequestItem] {
        let floor = (plan.area * 10).rounded() / 10
        let openings = plan.windows.reduce(0) { $0 + $1.length * $1.height } + plan.doors.reduce(0) { $0 + $1.length * $1.height }
        let walls = max(0, (plan.perimeter * plan.ceilingHeight - openings) * 10).rounded() / 10
        let perimeter = (plan.perimeter * 10).rounded() / 10
        var list: [MarketEstimateRequestItem] = []
        func finish(_ value: DesignFinish, _ surface: String, _ area: Double) {
            guard !value.material.isEmpty, area > 0 else { return }
            list.append(.init(name: "\(value.material) — \(surface)", kind: "material", unit: "м²", quantity: (area * 1.1 * 10).rounded() / 10))
        }
        finish(proposal.floor, "пол", floor)
        finish(proposal.walls, "стены", walls)
        finish(proposal.ceiling, "потолок", floor)
        for material in proposal.materials.prefix(12) where !list.contains(where: { $0.name.hasPrefix(material.name) }) {
            list.append(.init(name: material.name, kind: "material", amount: material.amount))
        }
        list += [
            .init(name: "Подготовка и выравнивание пола", kind: "work", unit: "м²", quantity: floor),
            .init(name: "Укладка напольного покрытия\(proposal.floor.material.isEmpty ? "" : ": \(proposal.floor.material)")", kind: "work", unit: "м²", quantity: floor),
            .init(name: "Шпаклёвка и подготовка стен", kind: "work", unit: "м²", quantity: walls),
            .init(name: "Отделка стен\(proposal.walls.material.isEmpty ? "" : ": \(proposal.walls.material)")", kind: "work", unit: "м²", quantity: walls),
            .init(name: "Отделка потолка\(proposal.ceiling.material.isEmpty ? "" : ": \(proposal.ceiling.material)")", kind: "work", unit: "м²", quantity: floor),
            .init(name: "Монтаж плинтуса", kind: "work", unit: "м.п.", quantity: perimeter),
            .init(name: "Электромонтаж: розетки и выключатели", kind: "work", unit: "шт", quantity: max(4, (plan.perimeter / 3).rounded())),
        ]
        return list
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
                        Text(String(format: "%@ · %@ м²".tr, plan.name, CalculationEngine.format((plan.area * 10).rounded() / 10))).captionStyle()
                    }
                }
                StepsBar(steps: ["Дизайн", "Цены города", "Смета"], current: estimate == nil ? 1 : 2, hint: stepHint)
                if let estimate {
                    totalCard(estimate)
                    section("Материалы", rows.filter { $0.kind == "material" })
                    section("Работы", rows.filter { $0.kind == "work" })
                    InfoNote(text: "Цены найдены в магазинах, на маркетплейсах и в прайсах мастеров вашего города: «обычно» — типичная цена, вилка — от недорогих до дорогих предложений. Нажмите на источник, чтобы проверить цену. Количество материалов — с запасом 10%.")
                    nextSteps(estimate)
                    PartnerOfferSection(category: "finishing", summary: "Здравствуйте! Смета ремонта «\(plan.name)» по рыночным ценам: около \(CalculationEngine.money(total)). Подскажите вашу цену?")
                } else if loading {
                    VStack(spacing: 14) {
                        GradientIconTile("magnifyingglass", palette: .green, size: 64)
                            .symbolEffect(.pulse)
                        Text("Ищем цены в магазинах и у мастеров \(store.projectCity)…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                        Text("Обычно 15–40 секунд. Можно свернуть приложение — пришлём уведомление.").font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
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
                    PrimaryButton(title: "Посчитать по рыночным ценам", icon: "magnifyingglass") { Task { await load() } }
                    PaidNote(kind: "priceEstimate25")
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Смета по рынку").helperScreen("Смета дизайн‑проекта по рынку", details: estimate.map { shareText($0) } ?? "").featureIntro(.marketEstimate)
        .navigationBarTitleDisplayMode(.inline)
        .task { if estimate == nil && !loading { await load() } }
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
            SectionHeader("Что дальше")
            HStack(spacing: 10) {
                Button { toBudget() } label: { SecondaryActionLabel(title: "В бюджет объекта", icon: "chart.pie") }
                NavigationLink { ObjectPurchaseView() } label: { SecondaryActionLabel(title: "Закупка объекта", icon: "cart") }
            }
            .buttonStyle(PremiumPressStyle())
            if budgetDone {
                Label("Смета добавлена в бюджет объекта — смотрите во вкладке «Проект».", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(Theme.success)
            } else if !store.inObject {
                Text("Сейчас без объекта — бюджет и задачи попадут в «Без объекта». Выберите объект на главной.").font(.caption2).foregroundStyle(Theme.muted)
            }
            ShareLink(item: shareText(estimate)) {
                HStack(spacing: 8) { Text("Отправить смету".tr).font(.headline); Image(systemName: "square.and.arrow.up").font(.subheadline.weight(.semibold)) }
                    .frame(maxWidth: .infinity).frame(minHeight: 54).foregroundStyle(Theme.onAccent)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                    .shadow(color: Theme.accent.opacity(0.4), radius: 13, x: 0, y: 12)
            }
            .buttonStyle(PremiumPressStyle())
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
            estimate = try await ServerAIClient(base: base).priceEstimate(city: store.projectCity, items: MarketEstimateRequestItem.items(plan: plan, proposal: proposal))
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
            Text(CalculationEngine.money(total)).font(.system(size: 40, weight: .heavy)).tracking(-1.2).monospacedDigit().foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.6).lineLimit(1).contentTransition(.numericText(value: total))
            if high > low { Text("Вилка: \(CalculationEngine.money(low)) – \(CalculationEngine.money(high))").font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Theme.muted) }
            if total > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 3) {
                        Capsule().fill(Theme.accentGradient).frame(width: max(6, proxy.size.width * materials / total))
                        Capsule().fill(Theme.sky)
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
            HStack {
                legend("Материалы", materials, Theme.accent)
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

    private func section(_ title: String, _ items: [MarketEstimateRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !items.isEmpty {
                SectionHeader(title)
                ForEach(Array(items.enumerated()), id: \.element.id) { index, row in
                    MarketEstimateRowCard(row: row).appearStagger(index: index, step: 0.03)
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
                    .font(.caption).foregroundStyle(Theme.muted)
                rangeBar
                if let example = row.example, !example.isEmpty {
                    Label(example.tr, systemImage: "tag").font(.caption).foregroundStyle(Theme.ink).lineLimit(2)
                }
                PriceSourceLinks(sources: row.sources ?? [])
            } else {
                Text("Нет надёжных рыночных данных — уточните цену у продавца.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(14)
        .softCard(radius: 20)
    }

    /// Low — typical — high on one line.
    private var rangeBar: some View {
        let low = row.low ?? row.typical ?? 0, high = row.high ?? row.typical ?? 0, typical = row.typical ?? 0
        let position = high > low ? (typical - low) / (high - low) : 0.5
        return VStack(spacing: 4) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panelRaised).frame(height: 6)
                    Capsule().fill(Theme.accentTint).frame(height: 6)
                    Circle().fill(Theme.accentGradient).overlay(Circle().strokeBorder(.white, lineWidth: 2)).frame(width: 14, height: 14).offset(x: max(0, min(proxy.size.width - 12, proxy.size.width * position - 6)))
                }
            }
            .frame(height: 12)
            HStack {
                Text(CalculationEngine.money(low)); Spacer(); Text("обычно \(CalculationEngine.money(typical))").fontWeight(.semibold); Spacer(); Text(CalculationEngine.money(high))
            }
            .font(.caption2).monospacedDigit().foregroundStyle(Theme.muted)
        }
    }
}

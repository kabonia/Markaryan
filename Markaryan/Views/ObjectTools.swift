import SwiftUI
import UIKit

// MARK: - Закупка объекта: материалы из всех комнат и расчётов одним списком

struct PurchaseLine: Identifiable, Hashable {
    var name: String
    var quantity: Double
    var unit: String
    var packs: Int?
    var pack: String?
    var from: [String]
    var id: String { name + "|" + unit + "|" + (pack ?? "") }
}

enum ObjectPurchase {
    /// Комнаты — те же, что в «Закупке», — и расчёты из калькуляторов, добавленные в объект. Одинаковое — складывается:
    /// количество суммируется, а упаковки считаются заново по сумме (три комнаты по 0,3 мешка — один мешок, не три).
    @MainActor static func lines(store: AppStore) -> [PurchaseLine] {
        var merged: [String: PurchaseLine] = [:]
        func add(_ line: PurchaseLine) {
            if var old = merged[line.id] {
                old.quantity += line.quantity
                old.packs = ObjectPurchase.packs(for: old.quantity, unit: old.unit, pack: old.pack) ?? ObjectPurchase.sum(old.packs, line.packs)
                old.from += line.from.filter { !old.from.contains($0) }
                merged[line.id] = old
            } else { merged[line.id] = line }
        }
        for (plan, works) in store.purchaseRooms() {
            for group in RoomMaterials.calculate(plan, works: works) {
                for l in group.lines { add(PurchaseLine(name: l.name, quantity: l.quantity, unit: l.unit, packs: l.packs, pack: l.pack, from: [plan.name])) }
            }
        }
        if let object = store.activeProjectID {
            for link in ObjectLinks.shared.items(in: object, kind: .calculation) {
                guard let calc = store.calculations.first(where: { $0.id.uuidString == link.itemID }) else { continue }
                for l in calc.result.purchasableLines(for: calc.kind) {
                    add(PurchaseLine(name: "\(calc.kind.title): \(l.label)", quantity: l.value, unit: l.unit, from: [calc.kind.title]))
                }
            }
        }
        return merged.values.sorted { $0.name < $1.name }
    }

    /// Упаковок на всё количество, если подпись упаковки разбирается и её единица — та же, что у количества.
    static func packs(for quantity: Double, unit: String, pack: String?) -> Int? {
        guard let package = ShoppingPackage.parse(pack), package.size > 0, quantity > 0,
              ShoppingUnits.normalize(unit) == package.unit else { return nil }
        return max(1, Int((quantity / package.size - 1e-9).rounded(.up)))
    }

    private static func sum(_ a: Int?, _ b: Int?) -> Int? {
        guard a != nil || b != nil else { return nil }
        return (a ?? 0) + (b ?? 0)
    }

    /// Отметки «куплено» старого экрана закупки (UserDefaults «purchaseBought.<объект>») — один раз в список покупок
    /// объекта (по названию позиции), затем старый ключ удаляется: отметки живут в одном месте.
    @MainActor static func migrateLegacyBought(store: AppStore) {
        guard let object = store.activeProjectID else { return }
        let key = "purchaseBought.\(object.uuidString)"
        guard let marks = UserDefaults.standard.stringArray(forKey: key) else { return }
        let names = Set(marks.compactMap { $0.components(separatedBy: "|").first?.lowercased() }.filter { !$0.isEmpty })
        guard !names.isEmpty else { UserDefaults.standard.removeObject(forKey: key); return }
        let io = ShoppingListStore()
        let projectKey = object.uuidString
        var list = io.load(projectKey) ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName)
        if list.items.isEmpty {
            for payload in ShoppingImportPayload.project(store: store) { list.merge(payload.lines, from: payload.source) }
        }
        var changed = false
        for item in list.items where item.status != .bought && names.contains(item.name.lowercased()) {
            list.toggleBought(item.id)
            changed = true
        }
        if changed {
            do { try io.save(list) } catch { return }   // не записалось — попробуем при следующем открытии
        }
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - Эконом / средний / премиум

/// Три варианта одной закупки или сметы: дешёвые предложения рынка, обычные и дорогие.
struct VariantsRow: View {
    let low: Double
    let typical: Double
    let high: Double
    var body: some View {
        HStack(spacing: 8) {
            variant("Эконом", "дешёвые предложения", low, Theme.sage)
            variant("Средний", "обычные цены", typical, Theme.accent)
            variant("Премиум", "дорогие материалы", high, Theme.inkSecondary)
        }
    }
    /// Вариант с пояснением мелким: что значит «эконом», «средний», «премиум».
    private func variant(_ title: String, _ note: String, _ value: Double, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(color)
            Text(CalculationEngine.money(value)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).minimumScaleFactor(0.6).lineLimit(1)
            Text(note.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Смета → план работ и бюджет объекта

/// «В бюджет объекта» и «В план работ» — строками, одинаково у сметы дома, навеса и по документам.
/// Повторный перенос той же сметы обновляет её суммы: ключ — номер сметы, а не название.
struct EstimateToObjectRows: View {
    @EnvironmentObject private var store: AppStore
    let result: DocEstimateResult
    /// Номер в «Моих сметах»; nil — смета не записана.
    let id: String?
    var separator = true

    var body: some View {
        BudgetPutRow(transfer: { store.documentTransfer(id: id ?? result.title, title: result.title, sections: sections) })
        MaketActionRow(symbol: "checklist", title: "В план работ", detail: "по задаче на каждый раздел, неделя на раздел", separator: separator) { toTasks() }
    }

    /// Разделы сметы; доставка, резерв и НДС — отдельной строкой, чтобы бюджет сошёлся с итогом.
    private var sections: [(title: String, sum: Double)] {
        var out = result.sections.filter { $0.total > 0 }.map { (title: $0.title, sum: $0.total.rounded()) }
        let extras = result.totals.typical.total - out.reduce(0) { $0 + $1.sum }
        if extras >= 1 { out.append((title: "Доставка, резерв и НДС по смете".tr, sum: extras)) }
        return out
    }

    private func toTasks() {
        var date = Calendar.current.startOfDay(for: Date())
        let existing = Set(store.projectTasks.map(\.title))
        var added: [ProjectTask] = []
        for section in result.sections where !existing.contains(section.title) {
            date = Calendar.current.date(byAdding: .day, value: 7, to: date) ?? date
            let note = String(format: "Из сметы «%@»: %@".tr, result.title, CalculationEngine.money(section.total))
            added.append(ProjectTask(title: section.title, dueDate: date, notes: note))
        }
        Haptics.success()
        guard !added.isEmpty else {
            UndoCenter.shared.saved("Задачи этой сметы уже в плане", button: "Открыть") { AppNavigator.shared.open(.tasks) }
            return
        }
        store.projectTasks += added
        let ids = Set(added.map(\.id))
        UndoCenter.shared.offer(String(format: "Добавлено задач: %lld".tr, added.count)) { store.projectTasks.removeAll { ids.contains($0.id) } }
    }
}

// MARK: - Ссылка для подрядчика

/// Готовая смета → «Ссылка для подрядчика»: работы и объёмы без цен, в браузере. Страница объекта ссылкой — в «Отправить».
struct ContractorLinkButton: View {
    let title: String
    let text: () -> String
    var images: () -> [UIImage] = { [] }
    /// Для кого ссылка: по этому слову «Кто видит объект» говорит, что в ней видно.
    var to = OpenLink.estimate
    var caption = "Откроется в браузере без приложения: работы и объёмы без цен. Действует 30 дней."
    @State private var busy = false
    @State private var link: SharedFile?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { Task { await make() } } label: {
                SecondaryActionLabel(title: busy ? "Готовим ссылку…" : "Ссылка для подрядчика", icon: "link.badge.plus")
            }
            .buttonStyle(PremiumPressStyle()).disabled(busy)
            if let error {
                Text(error).font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(caption.tr).captionStyle().fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $link) { item in ActivityShareSheet(items: [item.url]) }
    }

    private func make() async {
        busy = true; error = nil
        defer { busy = false }
        do {
            link = SharedFile(url: try await ObjectPageLink.create(title: title, text: text(), images: images(), to: to))
            Haptics.success()
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Комплект объекта: всё одним PDF

@MainActor enum ObjectKit {
    /// Текст комплекта: владельцу — всё с бюджетом, подрядчику — без бюджета и смет (ContractorKit).
    static func text(store: AppStore, audience: KitAudience = .owner) -> String {
        ContractorKit.text(input(store: store), audience: audience, money: { CalculationEngine.money($0) })
    }

    /// Данные объекта для текста: комнаты, материалы, ссылки, этапы, график, задачи, замечания, платежи по договору, бюджет.
    static func input(store: AppStore) -> ContractorKit.Input {
        var input = ContractorKit.Input(name: store.projectDisplayName, address: store.passport.address)
        input.rooms = store.floorPlans.map { plan in
            String(format: "%1$@: пол %2$@, периметр %3$@, потолок %4$@".tr, plan.name.tr, Units.area(plan.area), Units.length(plan.perimeter), Units.length(plan.ceilingHeight))
        }
        input.materials = ObjectPurchase.lines(store: store).map { l in
            "\(l.name.tr): \(CalculationEngine.format((l.quantity * 10).rounded() / 10)) \(l.unit.trUnit(l.quantity))" + (l.packs.map { " (\($0) × \((l.pack ?? "").tr))" } ?? "")
        }
        if let object = store.activeProjectID {
            for kind in [ObjectLinks.Kind.houseScan, .docEstimate, .calculation] {
                let items = ObjectLinks.shared.items(in: object, kind: kind)
                // Сметы и расчёты — с суммами: только владельцу.
                input.links.append(ContractorKit.LinkGroup(title: kind.title, lines: items.map { "\($0.title)\($0.subtitle.map { " — " + $0 } ?? "")" },
                                                           ownerOnly: kind != .houseScan))
            }
        }
        input.stages = store.milestones.map { (title: $0.title.tr, done: $0.completed) }
        input.tasks = store.projectTasks.map { t in
            ContractorKit.Job(title: t.title, assignee: t.assignee, due: t.dueDate.map { $0.formatted(date: .abbreviated, time: .omitted) }, status: t.status.title.tr)
        }
        // Копеек в тексте нет, а этапы вместе — ровно цена договора: остаток округления уходит в следующий этап.
        var sum = 0.0, told = 0.0
        input.payments = store.paymentLines.map { line in
            sum += line.full
            let amount = sum.rounded() - told
            told += amount
            return ContractorKit.Payment(title: line.stage.title.tr, condition: line.stage.condition.tr, amount: amount, paid: line.paid >= line.full - 0.5 ? max(line.paid, amount) : line.paid)
        }
        input.works = store.kitWorks
        input.remarks = store.kitRemarks
        input.budget = store.budgetItems.filter(\.included).map { ContractorKit.BudgetLine(title: $0.title.tr, planned: $0.planned, actual: $0.actual) }
        input.budgetTotal = store.budgetPlanned
        let profile = ProposalProfileStore.shared.profile
        if !profile.company.isEmpty { input.preparedBy = profile.company + (profile.phone.isEmpty ? "" : ", " + profile.phone) }
        return input
    }

    /// Первые `limit` картинок объекта для ссылки. План каждой комнаты рисуется долго — не на главном потоке, как и в PDF.
    static func pictures(store: AppStore, limit: Int = 4) async throws -> [UIImage] {
        let input = HouseBuildBox(value: (pictures: pictureIDs(store), plans: store.floorPlans))
        return try await SendRunner.background { HouseBuildBox(value: try draw(input.value.pictures, input.value.plans, limit: limit)) }.value
    }

    private static func pictureIDs(_ store: AppStore) -> [String] {
        store.activeProjectID.map { ObjectLinks.shared.items(in: $0, kind: .picture).map(\.itemID) } ?? []
    }

    /// Рендеры объекта, затем вид и план каждой комнаты.
    nonisolated private static func draw(_ pictures: [String], _ plans: [FloorPlan], limit: Int) throws -> [UIImage] {
        var images = Array(pictures.lazy.compactMap { ObjectPictures.load($0) }.prefix(limit))
        for plan in plans where images.count < limit {
            try Task.checkCancellation()
            if let look = RoomLookStore.look(plan.id) { images.append(look) }
            if images.count < limit { images.append(DrawingsPDF.planPicture(plan: plan, proposal: plan.proposals.last, furniture: true)) }
        }
        return images
    }

    /// Снимок для PDF на главном потоке: тексты, id картинок и комнаты. Рисуется и пишется файл — в фоне.
    static func pdfInput(store: AppStore, audience: KitAudience = .owner) -> ObjectKitPDFInput {
        let content = input(store: store)
        let subtitle = [store.passport.address, Date().formatted(date: .long, time: .omitted), ProposalProfileStore.shared.profile.company]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return ObjectKitPDFInput(name: store.projectDisplayName, subtitle: subtitle, brand: Brand.name,
                                 text: ContractorKit.text(content, audience: audience, money: { CalculationEngine.money($0) }),
                                 pictureIDs: pictureIDs(store), plans: store.floorPlans, cover: audience.cover, filePrefix: audience.filePrefix)
    }

    /// Комплект объекта одним PDF. Планы всех комнат рисуются долго — не на главном потоке; nil — не получилось.
    static func pdf(store: AppStore, audience: KitAudience = .owner) async -> URL? {
        let input = HouseBuildBox(value: pdfInput(store: store, audience: audience))
        return await Task.detached(priority: .userInitiated) { ObjectKit.render(input.value) }.value
    }

    /// Рисование и запись PDF (на любом потоке).
    nonisolated static func render(_ input: ObjectKitPDFInput) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let text = input.text
        guard let images = try? draw(input.pictureIDs, input.plans, limit: 12) else { return nil }
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y: CGFloat = 0
            func newPage() { ctx.beginPage(); y = margin }
            func ensure(_ h: CGFloat) { if y + h > page.height - margin { newPage() } }
            // Обложка
            ctx.beginPage()
            Brand.markInk.setFill()
            UIRectFill(page)
            let gold = Brand.markFill
            (input.cover.tr as NSString).draw(at: CGPoint(x: margin, y: 220), withAttributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: gold, .kern: 3])
            (input.name as NSString).draw(in: CGRect(x: margin, y: 245, width: page.width - 2 * margin, height: 120),
                                          withAttributes: [.font: UIFont.systemFont(ofSize: 34, weight: .black), .foregroundColor: UIColor.white])
            (input.subtitle as NSString).draw(in: CGRect(x: margin, y: 380, width: page.width - 2 * margin, height: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: gold])
            (input.brand as NSString).draw(at: CGPoint(x: margin, y: page.height - 60), withAttributes: [.font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: gold])
            // Картинки по две на страницу
            for image in images {
                let w = page.width - 2 * margin
                let h = min(360, w * image.size.height / max(1, image.size.width))
                if y == 0 { newPage() }
                ensure(h + 12)
                image.draw(in: CGRect(x: margin, y: y, width: w, height: h))
                y += h + 16
            }
            // Текст
            newPage()
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10.5), .foregroundColor: Brand.markInk]
            let head: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11.5, weight: .heavy), .foregroundColor: Brand.markInk]
            for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).enumerated() {
                let heading = ContractorKit.heading(raw), line = heading ?? raw
                let isHead = heading != nil || index == 0
                let attrs = isHead ? head : body
                let rect = (line as NSString).boundingRect(with: CGSize(width: page.width - 2 * margin, height: 1000), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
                ensure(rect.height + (isHead ? 10 : 3))
                if isHead { y += 8 }
                (line as NSString).draw(in: CGRect(x: margin, y: y, width: page.width - 2 * margin, height: rect.height + 2), withAttributes: attrs)
                y += rect.height + 3
            }
        }
        let url = ExportFiles.url(DrawingFileName.clean(input.filePrefix.tr + " — " + input.name) + ".pdf")
        do { try data.write(to: url); return url } catch { return nil }
    }
}

/// Что нужно для комплекта PDF (снимок данных объекта).
struct ObjectKitPDFInput {
    var name: String
    var subtitle: String
    var brand: String
    var text: String
    var pictureIDs: [String]
    var plans: [FloorPlan]
    /// Обложка и начало имени файла (`KitAudience`): «Объект без цен — …» не спутать со своим.
    var cover = KitAudience.owner.cover
    var filePrefix = KitAudience.owner.filePrefix
}

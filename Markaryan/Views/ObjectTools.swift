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
    /// Комнаты, где открывали расчёт материалов, + расчёты из калькуляторов, добавленные в объект. Одинаковое — складывается:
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
        for plan in store.floorPlans {
            guard let works = store.roomWorks(for: plan.id) else { continue }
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
            Text(title.tr).font(.footnote.weight(.bold)).foregroundStyle(color)
            Text(CalculationEngine.money(value)).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink).minimumScaleFactor(0.6).lineLimit(1)
            Text(note.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Смета → план работ и бюджет объекта

struct EstimateToObjectButtons: View {
    @EnvironmentObject private var store: AppStore
    let result: DocEstimateResult
    @State private var done: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { toBudget() } label: { SecondaryActionLabel(title: "В бюджет объекта", icon: "chart.pie") }.buttonStyle(PremiumPressStyle())
                Button { toTasks() } label: { SecondaryActionLabel(title: "План работ", icon: "checklist") }.buttonStyle(PremiumPressStyle())
            }
            if let done { Label(done, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(Theme.success) }
            else if !store.inObject { Text("Сейчас без объекта — бюджет и задачи попадут в «Без объекта». Выберите объект на главной.").font(.footnote).foregroundStyle(Theme.muted) }
        }
    }

    /// Каждый раздел сметы — строка бюджета (план); доставка, резерв и НДС — отдельной строкой, чтобы бюджет
    /// сошёлся с итогом сметы. Повторное нажатие обновляет суммы этой сметы, а строки, которые вы завели сами
    /// (даже с тем же названием), не трогает.
    private func toBudget() {
        let estimateKey = "estimate-\(result.title)-\(result.createdAt)"
        var current = Set<String>()
        func put(id: String, legacy: String?, title: String, amount: Double) {
            current.formUnion([id, legacy].compactMap { $0 })
            if let index = store.budgetItems.firstIndex(where: { $0.id == id || (legacy != nil && $0.id == legacy) }) {
                store.budgetItems[index].planned = amount.rounded()
            } else {
                var item = ProjectBudgetItem(id: id, title: title)
                item.planned = amount.rounded()
                store.budgetItems.append(item)
            }
        }
        var sum = 0.0
        for section in result.sections where section.total > 0 {
            put(id: "\(estimateKey)-\(section.title)", legacy: "estimate-\(section.title)", title: section.title, amount: section.total)
            sum += section.total.rounded()
        }
        let extras = result.totals.typical.total - sum
        if extras >= 1 {
            put(id: "\(estimateKey)-extras", legacy: nil, title: "Доставка, резерв и НДС по смете".tr, amount: extras)
        }
        // Раздел убрали из сметы («не надо», опция) — его план не остаётся в бюджете. Есть траты — строку оставляем с нулевым планом.
        store.budgetItems.removeAll { $0.id.hasPrefix(estimateKey + "-") && !current.contains($0.id) && $0.actual == 0 }
        for index in store.budgetItems.indices where store.budgetItems[index].id.hasPrefix(estimateKey + "-") && !current.contains(store.budgetItems[index].id) {
            store.budgetItems[index].planned = 0
        }
        done = String(format: "Разделы сметы добавлены в бюджет «%@»".tr, store.projectDisplayName)
        Haptics.success()
    }

    /// Разделы сметы по порядку — задачи со сроками по неделе на раздел.
    private func toTasks() {
        var date = Calendar.current.startOfDay(for: Date())
        let existing = Set(store.projectTasks.map(\.title))
        for section in result.sections where !existing.contains(section.title) {
            date = Calendar.current.date(byAdding: .day, value: 7, to: date) ?? date
            store.projectTasks.append(ProjectTask(title: section.title, dueDate: date, notes: "Из сметы «\(result.title)»: \(CalculationEngine.money(section.total))"))
        }
        let stages = result.sections.count
        done = AppLanguage.isRussian
            ? "План работ: \(stages) " + ShoppingText.plural(stages, "этап", "этапа", "этапов") + " в задачах объекта"
            : String(format: "План работ: %lld этапов в задачах объекта".tr, stages)
        Haptics.success()
    }
}

// MARK: - Ссылка для подрядчика

struct ContractorLinkButton: View {
    let title: String
    /// Текст ссылки: nil — подрядчику по договору, имя — одному исполнителю.
    let text: (String?) -> String
    var images: () -> [UIImage] = { [] }
    /// Исполнители объекта: если есть — спросим, кому ссылка.
    var recipients: [String] = []
    /// Для кого ссылка, если не для одного мастера: по этому слову «Кто видит объект» говорит, что в ней видно.
    private let to: String
    var caption = "Откроется в браузере без приложения: размеры, смета и картинки. Действует 30 дней."
    @State private var busy = false
    @State private var asking = false
    @State private var link: SharedLink?
    @State private var error: String?
    struct SharedLink: Identifiable { let id = UUID(); let url: URL }

    init(title: String, text: @escaping () -> String, images: @escaping () -> [UIImage] = { [] }) {
        self.title = title
        self.text = { _ in text() }
        self.images = images
        self.to = OpenLink.estimate
    }

    init(title: String, recipients: [String], caption: String, text: @escaping (String?) -> String, images: @escaping () -> [UIImage]) {
        self.title = title
        self.text = text
        self.images = images
        self.recipients = recipients
        self.caption = caption
        self.to = OpenLink.contractor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { if recipients.isEmpty { Task { await make(nil) } } else { asking = true } } label: {
                SecondaryActionLabel(title: busy ? "Готовим ссылку…" : "Ссылка для подрядчика", icon: "link.badge.plus")
            }
            .buttonStyle(PremiumPressStyle()).disabled(busy)
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.danger) }
            else { Text(caption.tr).font(.footnote).foregroundStyle(Theme.muted) }
        }
        .confirmationDialog("Кому ссылка?", isPresented: $asking, titleVisibility: .visible) {
            Button("Подрядчику по договору") { Task { await make(nil) } }
            ForEach(recipients, id: \.self) { name in
                Button(String(format: "Исполнителю: %@".tr, name)) { Task { await make(name) } }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Бюджет, сметы и итоги в ссылку не попадут. Исполнитель увидит только свои задачи.")
        }
        .sheet(item: $link) { item in ActivityShareSheet(items: [item.url]) }
    }

    private func make(_ recipient: String?) async {
        guard let base = AIServerConfig.marketURL else { error = "Нет связи с сервером.".tr; return }
        busy = true; error = nil
        defer { busy = false }
        var request = AIServerConfig.request(base, "v1/share", method: "POST", timeout: 60)
        let pictures = images().prefix(4).compactMap { SupportCenter.jpeg($0)?.base64EncodedString() }
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["title": title, "text": text(recipient), "images": pictures, "to": recipient ?? to])
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            guard (response as? HTTPURLResponse)?.statusCode == 200, let value = json["url"] as? String, let url = URL(string: value) else {
                error = (json["error"] as? String) ?? "Не получилось сделать ссылку.".tr; return
            }
            link = SharedLink(url: url)
            Haptics.success()
        } catch { self.error = "Нет интернета.".tr }
    }
}

// MARK: - Комплект объекта: всё одним PDF

@MainActor enum ObjectKit {
    /// Текст комплекта: владельцу — всё с бюджетом, подрядчику — без бюджета и смет (ContractorKit).
    static func text(store: AppStore, audience: KitAudience = .owner) -> String {
        ContractorKit.text(input(store: store), audience: audience, money: { CalculationEngine.money($0) })
    }

    /// Кому можно отдать комплект: исполнители из задач объекта.
    static func recipients(store: AppStore) -> [String] { ContractorKit.recipients(store.projectTasks.map(\.assignee)) }

    /// Данные объекта для текста: комнаты, материалы, ссылки, этапы, задачи, платежи по договору, бюджет.
    static func input(store: AppStore) -> ContractorKit.Input {
        var input = ContractorKit.Input(name: store.projectDisplayName, address: store.passport.address)
        input.rooms = store.floorPlans.map { plan in
            "\(plan.name): пол \(CalculationEngine.format((plan.area * 10).rounded() / 10)) м², периметр \(CalculationEngine.format((plan.perimeter * 10).rounded() / 10)) м, потолок \(CalculationEngine.format((plan.ceilingHeight * 100).rounded() / 100)) м"
        }
        input.materials = ObjectPurchase.lines(store: store).map { l in
            "\(l.name): \(CalculationEngine.format((l.quantity * 10).rounded() / 10)) \(l.unit)" + (l.packs.map { " (\($0) × \(l.pack ?? ""))" } ?? "")
        }
        if let object = store.activeProjectID {
            for kind in [ObjectLinks.Kind.houseScan, .docEstimate, .calculation] {
                let items = ObjectLinks.shared.items(in: object, kind: kind)
                // Сметы и расчёты — с суммами: только владельцу.
                input.links.append(ContractorKit.LinkGroup(title: kind.title, lines: items.map { "\($0.title)\($0.subtitle.map { " — " + $0 } ?? "")" },
                                                           ownerOnly: kind != .houseScan))
            }
        }
        input.stages = store.milestones.map { (title: $0.title, done: $0.completed) }
        input.tasks = store.projectTasks.map { t in
            ContractorKit.Job(title: t.title, assignee: t.assignee, due: t.dueDate.map { $0.formatted(date: .abbreviated, time: .omitted) }, status: t.status.title)
        }
        let contractSum = store.paymentContractSum
        input.payments = store.paymentStages.map { stage in
            ContractorKit.Payment(title: stage.title, condition: stage.condition, amount: (contractSum * stage.percent / 100).rounded(), paid: store.paymentPaid(stage) ?? 0)
        }
        input.budget = store.budgetItems.filter(\.included).map { ContractorKit.BudgetLine(title: $0.title, planned: $0.planned, actual: $0.actual) }
        input.budgetTotal = store.budgetPlanned
        let profile = ProposalProfileStore.shared.profile
        if !profile.company.isEmpty { input.preparedBy = profile.company + (profile.phone.isEmpty ? "" : ", " + profile.phone) }
        return input
    }

    /// Картинки объекта: визуализации, добавленные в объект, и планы комнат.
    static func pictures(store: AppStore) -> [UIImage] {
        var list: [UIImage] = []
        if let object = store.activeProjectID {
            list += ObjectLinks.shared.items(in: object, kind: .picture).compactMap { ObjectPictures.load($0.itemID) }
        }
        for plan in store.floorPlans {
            if let look = RoomLookStore.load(plan.id) { list.append(look) }
            list.append(DrawingsPDF.planPicture(plan: plan, proposal: plan.proposals.last, furniture: true))
        }
        return list
    }

    /// Снимок для PDF на главном потоке: тексты, id картинок и комнаты. Рисуется и пишется файл — в фоне.
    static func pdfInput(store: AppStore, audience: KitAudience = .owner, payments: Bool = true) -> ObjectKitPDFInput {
        var content = input(store: store)
        if !payments { content.payments = [] }
        let pictureIDs = store.activeProjectID.map { ObjectLinks.shared.items(in: $0, kind: .picture).map(\.itemID) } ?? []
        let subtitle = [store.passport.address, Date().formatted(date: .long, time: .omitted), ProposalProfileStore.shared.profile.company]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return ObjectKitPDFInput(name: store.projectDisplayName, subtitle: subtitle, brand: Brand.name,
                                 text: ContractorKit.text(content, audience: audience, money: { CalculationEngine.money($0) }),
                                 pictureIDs: pictureIDs, plans: store.floorPlans, forOwner: audience.forOwner)
    }

    /// Комплект объекта одним PDF. Планы всех комнат рисуются долго — не на главном потоке; nil — не получилось.
    static func pdf(store: AppStore, audience: KitAudience = .owner, payments: Bool = true) async -> URL? {
        let input = HouseBuildBox(value: pdfInput(store: store, audience: audience, payments: payments))
        return await Task.detached(priority: .userInitiated) { ObjectKit.render(input.value) }.value
    }

    /// Рисование и запись PDF (на любом потоке).
    nonisolated static func render(_ input: ObjectKitPDFInput) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let text = input.text
        // Картинки: визуализации объекта, затем вид и план каждой комнаты — не больше 12.
        var images: [UIImage] = Array(input.pictureIDs.compactMap { ObjectPictures.load($0) }.prefix(12))
        for plan in input.plans where images.count < 12 {
            if let look = RoomLookStore.load(plan.id) { images.append(look) }
            if images.count < 12 { images.append(DrawingsPDF.planPicture(plan: plan, proposal: plan.proposals.last, furniture: true)) }
        }
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y: CGFloat = 0
            func newPage() { ctx.beginPage(); y = margin }
            func ensure(_ h: CGFloat) { if y + h > page.height - margin { newPage() } }
            // Обложка
            ctx.beginPage()
            Brand.markInk.setFill()
            UIRectFill(page)
            let gold = Brand.markFill
            ((input.forOwner ? "КОМПЛЕКТ ОБЪЕКТА" : "КОМПЛЕКТ ДЛЯ ПОДРЯДЧИКА") as NSString).draw(at: CGPoint(x: margin, y: 220), withAttributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: gold, .kern: 3])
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
            for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
                let isHead = line == line.uppercased() && line.count > 3 && line.rangeOfCharacter(from: .letters) != nil
                let attrs = isHead ? head : body
                let rect = (line as NSString).boundingRect(with: CGSize(width: page.width - 2 * margin, height: 1000), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
                ensure(rect.height + (isHead ? 10 : 3))
                if isHead { y += 8 }
                (line as NSString).draw(in: CGRect(x: margin, y: y, width: page.width - 2 * margin, height: rect.height + 2), withAttributes: attrs)
                y += rect.height + 3
            }
        }
        // «/» и «:» в названии объекта ломают путь файла — заменяем.
        let safeName = input.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((input.forOwner ? "Объект — " : "Подрядчику — ") + "\(safeName).pdf")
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
    /// false — версия для подрядчика: без бюджета и смет.
    var forOwner = true
}

/// В разделе «Объекты»: закупка, комплект PDF и ссылка для подрядчика.
struct ObjectToolsSection: View {
    @EnvironmentObject private var store: AppStore
    @State private var kit: SharedFile?
    @State private var buildingKit = false
    @State private var kitProblem: String?
    @State private var askingKit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Весь объект")
            NavigationLink { ShoppingListView() } label: {
                AppTabRow(icon: "cart.fill", title: "Закупка объекта", subtitle: "Материалы всех комнат и расчётов одним списком, с ценами и отметкой «куплено»", palette: .orange)
            }
            .buttonStyle(PremiumCardPressStyle())
            Button { askingKit = true } label: {
                AppTabRow(icon: "doc.richtext.fill", title: "Комплект объекта (PDF)", subtitle: "Картинки, планы, размеры, материалы, сметы и бюджет — одним файлом", palette: .blue)
                    .overlay(alignment: .trailing) {
                        if buildingKit { ProgressView().padding(.trailing, 16).accessibilityLabel(Text("Собираем PDF…")) }
                    }
            }
            .buttonStyle(PremiumCardPressStyle())
            .disabled(buildingKit)
            if let kitProblem {
                Label(kitProblem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
            }
            NavigationLink { TendersListView() } label: {
                AppTabRow(icon: "person.3.sequence.fill", title: "Тендеры подрядчиков", subtitle: "Цены бригад по вашей точной смете, сравнение и рейтинг по замерам", palette: .violet)
            }
            .buttonStyle(PremiumCardPressStyle())
            ContractorLinkButton(title: store.projectDisplayName, recipients: ObjectKit.recipients(store: store),
                                 caption: "Откроется в браузере без приложения: размеры, материалы, этапы, задачи и платежи — без бюджета и смет. Действует 30 дней.",
                                 text: { ObjectKit.text(store: store, audience: $0.map(KitAudience.assignee) ?? .contractor) },
                                 images: { Array(ObjectKit.pictures(store: store).prefix(4)) })
        }
        .confirmationDialog("Для кого комплект?", isPresented: $askingKit, titleVisibility: .visible) {
            Button("Для себя — с бюджетом") { Task { await buildKit(.owner) } }
            Button("Подрядчику по договору") { Task { await buildKit(.contractor) } }
            ForEach(ObjectKit.recipients(store: store), id: \.self) { name in
                Button(String(format: "Исполнителю: %@".tr, name)) { Task { await buildKit(.assignee(name)) } }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Подрядчику — без бюджета, смет и итогов: только этапы, задачи и платежи.")
        }
        .sheet(item: $kit) { file in ActivityShareSheet(items: [file.url]) }
    }

    /// Комплект PDF в фоне: пока собирается — индикатор, не получилось — понятная ошибка.
    @MainActor private func buildKit(_ audience: KitAudience) async {
        guard !buildingKit else { return }
        buildingKit = true
        kitProblem = nil
        defer { buildingKit = false }
        if let url = await ObjectKit.pdf(store: store, audience: audience) {
            kit = SharedFile(url: url)
            Haptics.success()
        } else {
            kitProblem = "Не удалось собрать PDF. Попробуйте ещё раз.".tr
            Haptics.warning()
        }
    }
}

import SwiftUI
import UIKit
import Vision

// MARK: - «Снять чек»: камера сразу, QR — бесплатно, без него прочитает ИИ
// Одна дорога на все входы: «Деньги», закупка после «Оплатил», квитанция к платежу, «Приложить чек» к трате. Куда ляжет сумма,
// решает `MoneyLedger.ReceiptTarget`; одна покупка второй раз не записывается.

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - Чтение чека ИИ — отдельно от экрана

/// Чек читается, даже если с экрана ушли: вернулись — снимок и ответ на месте, второй раз кредиты не тратятся. Приложение
/// закрыли — ответ отдаст `PaidDelivery`.
@MainActor final class ReceiptJob: ObservableObject {
    enum Phase: Equatable {
        case reading(Date)
        case ready(ReceiptReading)
        case failed(SavedFailure)
    }

    static let shared = ReceiptJob()
    static let action = "Снять чек"
    private static let tool = "receipt"

    @Published private(set) var phase: Phase?
    private(set) var photo: UIImage?
    private(set) var object: UUID?
    private var launch: AILaunch?
    /// Экран чека, который сейчас открыт: свой ответ он покажет сам. Ушли — скажем плашкой и вернём туда, откуда снимали.
    var watched: AppPlace?
    private var place = AppPlace.scanReceipt

    var isReading: Bool { if case .reading = phase { return true } else { return false } }
    /// Этот чек снимали здесь: квитанция одного платежа в другом не нужна.
    func isFor(_ place: AppPlace, _ object: UUID?) -> Bool { self.place == place && self.object == object }

    /// Ответ, который пришёл без экрана.
    func collect(_ object: UUID?) {
        guard phase == nil, let answer = PaidDelivery.take(tool: Self.tool, object: object),
              let reading = try? JSONDecoder().decode(ReceiptReading.self, from: answer.data), reading.isReadable else { return }
        photo = answer.images.first.flatMap(UIImage.init(data:))
        self.object = object
        place = .scanReceipt
        phase = .ready(reading)
    }

    func start(_ image: UIImage, price: AIPrice, from place: AppPlace, store: AppStore) {
        guard !isReading, !ExampleHouse.shared.stops(.receipt) else { return }
        self.place = place
        photo = image
        object = store.activeProjectID
        launch = AILaunch(.receipt, price: price, place: AIPlace(title: store.inObject ? store.projectDisplayName : "", objectID: store.activeProjectID))
        run(store)
    }

    /// Тот же снимок тем же запуском: готовый ответ сервер отдаёт без второй оплаты.
    func again(_ store: AppStore) { if !isReading, photo != nil, launch != nil { run(store) } }

    func clear() {
        guard !isReading else { return }
        phase = nil
        photo = nil
        launch = nil
    }

    private func run(_ store: AppStore) {
        guard let photo, let launch else { return }
        guard let base = AIServerConfig.baseURL else { phase = .failed(.noServer); return }
        phase = .reading(Date())
        HelperCenter.shared.worked(Self.action)
        let titles = store.articleChoices().map(\.title).joined(separator: ", ")
        Task {
            do {
                let reading = try await launch.run { try await Self.read(photo, base: base, titles: titles) }
                guard reading.isReadable else { throw ClaudeError.unread("", refunded: false) }
                phase = .ready(reading)
                Haptics.success()
                let place = self.place
                if watched != place {
                    UndoCenter.shared.saved("Чек прочитан", button: "Открыть") { AppNavigator.shared.open(place) }
                }
            } catch {
                phase = .failed(SavedFailure(error, reading: .receipt))
                HelperCenter.shared.noted(error, action: Self.action)
                Haptics.warning()
            }
        }
    }

    private static func read(_ photo: UIImage, base: URL, titles: String) async throws -> ReceiptReading {
        let json = #"""
        {"type":"object","properties":{"store":{"type":"string"},"date":{"type":"string"},"total":{"type":"number"},
          "category":{"type":"string"},
          "items":{"type":"array","items":{"type":"object","properties":{"name":{"type":"string"},"sum":{"type":"number"},
            "count":{"type":"number"},"unit":{"type":"string"}},"required":["name","sum"]}},
          "more":{"type":"array","items":{"type":"object","properties":{"store":{"type":"string"},"date":{"type":"string"},"total":{"type":"number"},"category":{"type":"string"},
            "items":{"type":"array","items":{"type":"object","properties":{"name":{"type":"string"},"sum":{"type":"number"},"count":{"type":"number"},"unit":{"type":"string"}},"required":["name","sum"]}}},"required":["total"]}}},
          "required":["total"]}
        """#
        let schema = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        var system = "На фото — кассовый чек или накладная строительного магазина. Верни магазин, дату (ДД.ММ.ГГГГ), итоговую сумму в рублях, "
        system += "позиции — название, сумма, count — сколько штук, метров или килограммов, unit — «шт», «кг», «м», как напечатано (не видно — не пиши), "
        system += "и одну статью расходов из списка, к которой относится покупка: " + titles + ". "
        system += "Чеков на фото несколько — первый верни как обычно, остальные так же, каждый отдельно, в more; один и тот же чек дважды не повторяй."
        let data = try await ServerAIClient(base: base).structured(system: system, turns: [ClaudeTurn(role: .user, text: "Прочитай чек.", image: photo)],
                                                                   toolName: tool, toolDescription: "Данные чека", schema: schema, maxTokens: 3000)
        return try JSONDecoder().decode(ReceiptReading.self, from: data)
    }
}

// MARK: - Экран

struct ReceiptScreen: View {
    /// Квитанция к платежу по договору.
    private let payment: PaymentStage?
    /// Только что купленное из закупки: точная сумма чека делится по его статьям.
    private let purchase: PurchaseDraft?
    private let list: Binding<ShoppingList>?
    /// Приложить к уже записанной трате: её сумма станет точной.
    private let attach: UUID?
    /// «Готово» закрывает и окно, из которого пришли; nil — просто назад.
    private let onDone: (() -> Void)?

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var job = ReceiptJob.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @ObservedObject private var features = AIFeatures.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open

    @State private var source: PhotoSource?
    @State private var opened = false
    @State private var step = Step.start
    @State private var photo: UIImage?
    @State private var fiscal: FiscalQR?
    @State private var sum = ""
    @State private var shop = ""
    @State private var items: [ReceiptItem] = []
    /// Строки чека, которые не идут в ремонт: сумма записи без них.
    @State private var skipped: Set<Int> = []
    /// Строки не сошлись с итогом: на сколько и какие проверить.
    @State private var gap: Double?
    @State private var doubts: Set<Int> = []
    @State private var day: Date?
    @State private var suggested: String?
    @State private var article: String?
    /// Квитанция меньше платежа: остальное остаётся в графике.
    @State private var keepsRest = true
    /// «Это другая покупка».
    @State private var isOther = false
    @State private var isSame = false
    @State private var saved: Saved?

    /// Комната и статья каждой покупки: подобраны сами, человек может поменять.
    @State private var places: [ReceiptPlace] = []
    /// Пачка чеков на одном снимке.
    @State private var papers: [ReceiptEyes.Paper] = []
    @State private var batchSkipped: Set<UUID> = []
    @State private var repeats = 0
    @State private var recorded = 0
    @State private var rest = PurchaseArticle.other

    private enum Step { case start, looking, unread, result, batch }

    private struct Saved {
        let receipt: ReceiptRecord
        let undo: MoneyUndo
        /// Список закупки до записи — для «Отменить запись».
        let list: ShoppingList?
        /// Сколько чеков записали разом и на какую сумму.
        var count = 1
        var total: Double
        /// Что отмечено купленным в закупке.
        var marked: [String] = []
    }

    init(payment: PaymentStage? = nil, purchase: PurchaseDraft? = nil, list: Binding<ShoppingList>? = nil, attach: UUID? = nil, onDone: (() -> Void)? = nil) {
        self.payment = payment
        self.purchase = purchase
        self.list = list
        self.attach = attach
        self.onDone = onDone
    }

    /// Прочитанный чек: пример «Дом в соснах».
    init(demo items: [ReceiptItem], shop: String) {
        self.init()
        _opened = State(initialValue: true)
        _step = State(initialValue: .result)
        _shop = State(initialValue: shop)
        _day = State(initialValue: Date())
        _items = State(initialValue: items)
        _skipped = State(initialValue: Set(items.indices.filter { items[$0].looksPersonal }.prefix(1)))
        let left = items.reduce(0) { $0 + $1.sum } - (items.first(where: \.looksPersonal)?.sum ?? 0)
        _sum = State(initialValue: MoneyText.field(left))
    }

    #if DEBUG
    /// Пачка чеков для снимка.
    init(demo papers: [ReceiptEyes.Paper], repeats: Int) {
        self.init()
        _opened = State(initialValue: true)
        _step = State(initialValue: .batch)
        _papers = State(initialValue: papers)
        _repeats = State(initialValue: repeats)
    }
    #endif

    var body: some View {
        // ZStack: вид страницы меняется (снимок — итог), а окна, камера и `.task` держатся за неизменный корень — иначе закрылись бы.
        ZStack { page }
            .photoSource($source) { picked in if let image = picked.first?.image { take(image) } }
            .holdsScreen(photo != nil && saved == nil)
            .featureIntro(.receipt)
            .task { await begin() }
            .onAppear { job.watched = place }
            .onDisappear { if job.watched == place { job.watched = nil } }
            .onChange(of: job.phase) { _, phase in follow(phase) }
            .onAppear { if step == .result, places.count != items.count { sort() } }
    }

    @ViewBuilder private var page: some View {
        if let saved {
            MoneyPage(title) { done(saved) }
                .maketPinned { PrimaryButton(title: "Готово", icon: "checkmark") { if let onDone { onDone() } else { dismiss() } } }
        } else {
            switch step {
            case .start: MoneyPage(title) { start }
            case .looking: MoneyPage(title) { looking }
            case .unread: MoneyPage(title) { picture; unread }.maketPinned { readBar }
            case .result:
                MoneyPage(title) { result }
                    .maketPinned { MoneySaveBar(title: saveTitle, icon: isRefund ? "minus.circle" : "plus.circle", reason: reason) { save() } }
            case .batch:
                MoneyPage(title) { batch }
                    .modifier(PinnedWhen(on: !papers.isEmpty) { MoneySaveBar(title: String(format: "Записать все · %@".tr, CalculationEngine.money(batchTotal)), icon: "plus.circle", reason: chosen.isEmpty ? "Выберите хотя бы один чек" : nil) { saveAll() } })
            }
        }
    }

    private var title: String { payment == nil ? "Снять чек" : "Квитанция" }

    // MARK: Начало

    /// Сразу камера: за чеком сюда и приходят. Закрыли её или камеры нет — остаются кнопки.
    private func begin() async {
        guard !opened else { return }
        opened = true
        job.collect(store.activeProjectID)
        if job.isFor(place, store.activeProjectID), let phase = job.phase, let image = job.photo {
            photo = image
            step = .unread
            follow(phase)
            return
        }
        guard PhotoSource.hasCamera, !MaketCamera.blocked else { return }
        // После перехода: обложка, вставшая раньше, сорвала бы анимацию страницы.
        try? await Task.sleep(for: .milliseconds(450))
        if photo == nil, step == .start, !Task.isCancelled { source = .camera }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            MaketEmptyState(clip: "receipt", title: "Снимите чек целиком", text: "Покупки сами лягут в свои комнаты. Чеков несколько — разложите на столе и снимите один раз.")
            SourcePicker(camera: "Снять чек") { picked in if let image = picked.first?.image { take(image) } }
            Button { wipe(); withAnimation(.snappy) { step = .result } } label: {
                Text("Вписать сумму самому").font(.body.weight(.semibold)).maketWordLink().frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var looking: some View {
        VStack(alignment: .leading, spacing: 14) {
            picture
            HStack(spacing: 10) { ProgressView(); Text("Читаем чек…").font(.body).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, minHeight: 60)
        }
    }

    @ViewBuilder private var picture: some View {
        if let photo {
            Image(uiImage: photo).resizable().scaledToFit()
                .overlay { if step == .batch { ReceiptBoxes(boxes: papers.compactMap(\.box)) } }
                .frame(maxHeight: 240)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text("Фото чека"))
        }
    }

    /// «Чеки» без тех, чью трату удалили: такой чек пачка записывает снова.
    private var written: ObjectMoney {
        let book = store.ledger
        var out = store.objectMoney
        out.receipts.removeAll { book.recorded($0).amount == 0 }
        return out
    }

    private func take(_ image: UIImage) {
        if job.isFor(place, store.activeProjectID) { job.clear() }
        wipe()
        photo = image
        withAnimation(.snappy) { step = .looking }
        Task {
            let codes = await ReceiptEyes.codes(image)
            guard photo === image else { return }
            let found = ReceiptBatch.unique(codes, known: written)
            // Квитанция, закупка и «Приложить чек» ждут один чек: пачку раскладываем только с чистого «Снять чек».
            if isPlain, found.fresh.count + found.recorded > 1, !found.fresh.isEmpty {
                let papers = await ReceiptEyes.papers(image, found.fresh, all: codes)
                guard photo === image else { return }
                show(papers, repeats: found.repeats, recorded: found.recorded)
                return
            }
            if let qr = codes.first?.qr {
                fiscal = qr
                sum = MoneyText.field(qr.sum)
                day = qr.date
                let rows = await ReceiptEyes.rows(image)
                guard photo === image else { return }
                items = ReceiptText.items(rows, total: qr.sum) ?? []
                if shop.isEmpty { shop = ReceiptEyes.store(rows) }
            } else if let paper = await ReceiptEyes.paper(image) {
                guard photo === image else { return }
                // Кода нет, но строки сошлись с «ИТОГ»: ИИ не нужен.
                sum = MoneyText.field(paper.total)
                shop = paper.store
                items = paper.items
            } else {
                guard photo === image else { return }
                withAnimation(.snappy) { step = .unread }
                return
            }
            sort()
            Haptics.success()
            withAnimation(.snappy) { step = .result }
        }
    }

    /// Просто «Снять чек»: не к платежу, не к закупке и не к готовой трате.
    private var isPlain: Bool { payment == nil && purchase == nil && attach == nil }

    /// Каждой покупке — комната и статья.
    private func sort() {
        let list = ShoppingListStore().current((store.activeProjectID ?? AppStore.looseWorkID).uuidString)
        places = ReceiptItem.sorted(items, ledger: store.ledger, list: list, rooms: rooms)
    }

    private var rooms: [UUID: String] { Dictionary(store.floorPlans.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) }

    private func show(_ papers: [ReceiptEyes.Paper], repeats: Int, recorded: Int) {
        self.papers = papers
        self.repeats = repeats
        self.recorded = recorded
        batchSkipped = []
        Haptics.success()
        withAnimation(.snappy) { step = .batch }
    }

    /// Новый чек — с чистого листа: магазин, покупки и статья прошлого к нему не относятся.
    private func wipe() {
        photo = nil
        fiscal = nil
        sum = ""
        shop = ""
        items = []
        places = []
        papers = []
        skipped = []
        gap = nil
        doubts = []
        day = nil
        suggested = nil
        article = nil
        isOther = false
        isSame = false
        saved = nil
    }

    // MARK: QR не нашли

    private var gate: AIGate { billing.gate(.receipt, online: network.online) }
    private var canRead: Bool { AIServerConfig.baseURL != nil && features.isEnabled("vision") }

    /// Как читается этот снимок: чужой чек ещё могут читать, но о нём здесь не говорим.
    private var phase: ReceiptJob.Phase? { job.photo === photo ? job.phase : nil }

    @ViewBuilder private var unread: some View {
        switch phase {
        case .reading(let since): AIWaitCard(.receipt, startedAt: since)
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 6) {
                Text(failure.text).font(.body.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                Text("Снимок на месте. Сумму можно вписать и самому.").captionStyle()
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            SourcePicker(camera: "Снять чек", more: "Другое фото") { picked in if let image = picked.first?.image { take(image) } }
        case .ready, nil:
            VStack(alignment: .leading, spacing: 6) {
                Text(fiscal == nil ? "Чек плохо видно" : "Сумма есть, покупки — нет").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                Text(fiscal == nil ? "Прочитаем сумму, магазин и покупки по фото — или впишите сумму сами." : "Прочитаем покупки по фото и разложим по комнатам и статьям.").captionStyle()
            }
            .photoQuality(photo.map { [$0] } ?? [], paper: true) { _, fresh in if let image = fresh.first?.image { take(image) } }
            SourcePicker(camera: "Снять чек", more: "Другое фото") { picked in if let image = picked.first?.image { take(image) } }
        }
    }

    @ViewBuilder private var readBar: some View {
        if job.isReading, phase != nil {
            Text("Читаем чек…").font(.headline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, minHeight: 48)
        } else {
            if job.isReading {
                Text("Читаем предыдущий чек — этот прочитаем следом.").font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            } else if canRead {
                readButton
            }
            Button { withAnimation(.snappy) { step = .result } } label: { SecondaryActionLabel(title: fiscal == nil ? "Вписать сумму самому" : "Оставить одной суммой", icon: "pencil") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    @ViewBuilder private var readButton: some View {
        let gate = gate
        if let note = gate.note { Text(note).font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading) }
        PrimaryButton(title: isFailed && gate.action == .run ? "Повторить" : gate.button("Прочитать чек"), icon: icon(gate)) { read(gate) }.disabled(!gate.enabled)
    }

    /// Не вышло по дороге — повтор бесплатный, тем же запуском; снимок не прочитался — это уже новый запрос с ценой.
    private var isFailed: Bool { if case .failed(let failure) = phase { return !failure.needsNewPhotos && !failure.needsTopUp } else { return false } }

    /// Где этот чек ждут: у платежа, в закупке или просто «Снять чек».
    private var place: AppPlace { payment.map { .payment($0.id) } ?? (purchase == nil ? .scanReceipt : .shopping) }

    private func icon(_ gate: AIGate) -> String {
        switch gate.action {
        case .topUp: return "plus"
        case .retry: return "arrow.clockwise"
        case .run, .wait: return isFailed ? "arrow.clockwise" : "text.viewfinder"
        }
    }

    private func read(_ gate: AIGate) {
        switch gate.action {
        case .topUp: open(.credits)
        case .retry: Task { await billing.refresh() }
        case .wait: break
        case .run:
            if isFailed { job.again(store) } else if let photo { job.start(photo, price: gate.price, from: place, store: store) }
        }
    }

    private func follow(_ phase: ReceiptJob.Phase?) {
        guard case .ready(let reading) = phase, step != .result, step != .batch, job.photo === photo else { return }
        if isPlain, !reading.more.isEmpty {
            let all = [reading] + reading.more
            // Такой чек уже есть — второй раз не предлагаем.
            let fresh = all.filter { written.similarReceipt(total: $0.total, date: $0.date, storeName: $0.store) == nil }
            let gaps = fresh.compactMap(\.mismatch).map(abs)
            gap = gaps.isEmpty ? nil : gaps.reduce(0, +)
            show(fresh.map { ReceiptEyes.Paper(total: $0.total, date: $0.date, store: $0.store, items: $0.items, category: $0.category) }, repeats: 0, recorded: all.count - fresh.count)
            return
        }
        // Из кода сумма точная: ИИ дополняет только покупки и магазин.
        if fiscal == nil {
            sum = MoneyText.field(reading.total)
            day = reading.date
        }
        if !reading.store.isEmpty { shop = reading.store }
        items = reading.items
        skipped = []
        gap = reading.mismatch
        doubts = Set(reading.differs)
        suggested = reading.category
        sort()
        withAnimation(.snappy) { step = .result }
    }

    // MARK: Итог

    private var isRefund: Bool { fiscal?.kind == 2 }
    private var amount: Double? { MoneyText.input(sum).flatMap { $0 >= 1 ? $0 : nil } }
    private var kept: [ReceiptItem] { items.indices.filter { !skipped.contains($0) }.map { items[$0] } }
    private var names: [String] { kept.map(\.name) }
    private var what: String { AppStore.purchaseText(names) }

    /// Этот самый чек уже в «Потрачено».
    private var isDuplicate: Bool { fiscal.flatMap { store.objectMoney.duplicate(of: $0) }.map { store.ledger.recorded($0).amount != 0 } ?? false }

    /// Покупка, к которой этот чек уже приложен: сняли его раньше, чем нажали «Оплатил».
    private var known: SpendPurchase? {
        guard let receipt = fiscal.flatMap({ store.objectMoney.duplicate(of: $0) }) else { return nil }
        let id = store.objectMoney.spends.first { $0.receiptID == receipt.id }?.purchaseID
        return id.flatMap { store.ledger.purchase($0) }
    }

    /// Похожая покупка, записанная без чека: приложить, а не прибавить ещё раз.
    private var twin: SpendPurchase? {
        guard payment == nil, purchase == nil, attach == nil, !isRefund, !isDuplicate, let amount else { return nil }
        return store.recordedPurchase(total: amount, date: day, items: kept)
    }

    private var similar: ReceiptRecord? {
        guard !isDuplicate, let amount else { return nil }
        return store.objectMoney.similarReceipt(total: isRefund ? -amount : amount, date: day ?? Date(), storeName: shop)
    }

    /// Платёж, к которому прикладываем, и сколько по нему останется, если записать эту сумму; nil — платят целиком или уже заплатили.
    private var line: PaymentLine? { payment.flatMap { stage in store.paymentLines.first { $0.id == stage.id } } }
    private var left: Double? {
        guard let line, !line.isPaid, !isRefund, let amount, amount < line.now - 0.5 else { return nil }
        return line.now - amount
    }

    private var asksArticle: Bool { isPlain && !isSame && (twin == nil || isOther) }
    /// Покупки прочитаны — раскладываем сами, спрашивать статью незачем.
    private var isSorted: Bool { asksArticle && !isRefund && !items.isEmpty && places.count == items.count }

    private var target: MoneyLedger.ReceiptTarget? {
        if let payment { return .payment(payment, title: store.paymentTitle(payment)) }
        if let purchase { return .shopping(purchase) }
        if let attach { return .purchase(attach) }
        if isSame, let twin { return .purchase(twin.id) }
        if isSorted, let amount { return .split(shares(kept, keptPlaces, total: amount, rest: spare)) }
        return article.map { .item($0) }
    }

    private var keptPlaces: [ReceiptPlace] { places.indices.filter { !skipped.contains($0) }.map { places[$0] } }
    /// Непонятые строки — туда же, что сказал ИИ, иначе в «Прочие расходы».
    private var spare: String { suggested.flatMap { title in store.ledger.items.contains { $0.title == title } ? title : nil } ?? PurchaseArticle.other }

    private func shares(_ items: [ReceiptItem], _ places: [ReceiptPlace], total: Double, rest: String) -> [MoneyLedger.ReceiptTarget.Share] {
        ReceiptSort.parts(items, places, total: total, rest: rest).map { MoneyLedger.ReceiptTarget.Share(article: $0.article, amount: $0.amount, names: $0.names) }
    }

    /// Русский ключ: почему записать нельзя.
    private var reason: String? {
        if isDuplicate { return "Этот чек уже записан в объекте" }
        if amount == nil { return "Впишите сумму с чека" }
        if isRefund, payment != nil { return "Это чек возврата — к оплате этапа он не подходит" }
        if isRefund, purchase != nil || attach != nil { return "Это чек возврата — к покупке он не подходит" }
        if twin != nil, !isSame, !isOther { return "Ответьте выше: та же покупка или другая" }
        return target == nil ? "Выберите статью" : nil
    }

    private var saveTitle: String {
        if let payment { return store.paymentPaid(payment) == nil ? "Записать оплату" : "Приложить к платежу" }
        if attach != nil || isSame { return "Приложить чек" }
        return isRefund ? "Вычесть из «Потрачено»" : "Добавить в «Потрачено»"
    }

    @ViewBuilder private var result: some View {
        picture
        VStack(alignment: .leading, spacing: 0) {
            MoneySumField(text: $sum, label: "Сумма чека", isRefund: isRefund)
            if fiscal != nil { Label("Сумма из QR‑кода", systemImage: "qrcode").font(.subheadline).foregroundStyle(Theme.muted).padding(.bottom, 8) }
            if isRefund { Text("Возврат: сумма вычитается из статьи.").captionStyle().padding(.bottom, 8) }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Магазин или что купили").font(.subheadline).foregroundStyle(Theme.muted)
                TextField("Например, Леруа Мерлен", text: $shop).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).submitLabel(.done)
                    .accessibilityLabel(Text("Магазин или что купили"))
            }
            .padding(.vertical, 10).frame(minHeight: 64)
            if let day {
                Text(verbatim: day.formatted(.dateTime.day().month(.wide).year())).font(.subheadline).foregroundStyle(Theme.muted).padding(.bottom, 10)
            }
        }
        .padding(.horizontal, 16).softCard()
        if let gap { MismatchNote(gap: gap, marked: !doubts.isEmpty) { source = PhotoSource.hasCamera ? .camera : .gallery } }
        if isSorted {
            VStack(alignment: .leading, spacing: 8) {
                Text("Разложили сами").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                ReceiptPlacesCard(items: items, places: $places, skipped: Binding(get: { skipped }, set: skip), rest: spare, doubts: doubts)
            }
        } else {
            ReceiptItemsCard(items: items, skipped: isRefund ? nil : Binding(get: { skipped }, set: skip), doubts: doubts)
        }
        note
        if let left { PaymentRestToggle(left: left, keeps: $keepsRest) }
        if items.isEmpty, fiscal != nil, photo != nil, canRead, asksArticle, !isDuplicate, !isRefund {
            MaketActionGroup {
                MaketActionRow(symbol: "text.viewfinder", title: "Разложить покупки по комнатам", detail: "строки чека плохо видно — прочитает ИИ", chevron: false, clip: "receipt") {
                    withAnimation(.snappy) { step = .unread }
                }
            }
        }
        if let twin, !isOther { ReceiptTwinCard(twin: twin, isSame: $isSame, isOther: $isOther) }
        if asksArticle, !isSorted, !isDuplicate {
            VStack(alignment: .leading, spacing: 10) {
                Text("Куда записать").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                ArticleChips(selected: $article, suggested: hint)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
        SourcePicker(camera: "Снять чек", more: photo == nil ? "Добавить фото чека" : "Другое фото") { picked in if let image = picked.first?.image { replace(image) } }
    }

    /// Сняли отметку со строки — сумма записи меньше на неё; вернули — снова полная. Вписанное руками при этом не теряется.
    private func skip(_ next: Set<Int>) {
        let change = ReceiptItem.skippedSum(items, skipped) - ReceiptItem.skippedSum(items, next)
        if let amount = MoneyText.input(sum) { sum = MoneyText.field(max(0, amount + change)) }
        withAnimation(.snappy) { skipped = next }
    }

    /// Сумму вписали сами, а потом сняли чек: вписанное остаётся, только если в снимке нет QR.
    private func replace(_ image: UIImage) {
        guard photo == nil, amount != nil else { return take(image) }
        let typed = (sum: sum, shop: shop, article: article)
        photo = image
        Task {
            guard let qr = await ReceiptEyes.codes(image).first?.qr, photo === image else { return }
            fiscal = qr
            sum = MoneyText.field(qr.sum)
            day = qr.date
            if sum != typed.sum { Haptics.success() }
        }
    }

    private var hint: String? {
        if let suggested, store.ledger.items.contains(where: { $0.title == suggested }) { return suggested }
        return store.ledger.article(for: names.isEmpty ? shop : names.joined(separator: " "))
    }

    @ViewBuilder private var note: some View {
        if isDuplicate {
            warning("Этот чек уже записан в объекте", "Второй раз его сумму не прибавим.")
            if let purchase, let list, let known {
                MaketButton(title: "Да, та же покупка", icon: "checkmark", primary: false, fill: true) {
                    store.claimReceipt(known, for: purchase, list: list)
                    Haptics.success()
                    Task { await PurchaseFacts.shared.refresh(store) }
                    if let onDone { onDone() } else { dismiss() }
                }
            }
        } else if let similar {
            warning("Похоже, такой чек уже есть", String(format: "%@ — %@. Если это другая покупка, записывайте.".tr, (similar.date ?? similar.createdAt).moneyDay, CalculationEngine.money(similar.total)))
        } else if let payment {
            let paid = store.paymentPaid(payment) != nil
            Text(paid ? "Платёж уже отмечен — сумма не изменится." : "Сумма чека станет оплатой этого этапа.").captionStyle()
        } else if purchase != nil {
            Text("Точная сумма чека заменит цены списка. Статьи расходов подберём сами.").captionStyle()
        }
    }

    private func warning(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title.tr, systemImage: "exclamationmark.circle").font(.body.weight(.semibold)).foregroundStyle(Theme.warning)
            Text(text.tr).captionStyle()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Запись

    private func save() {
        guard reason == nil, let amount, let target else { return }
        var goods = kept
        if isSorted { for (index, place) in keptPlaces.enumerated() where goods.indices.contains(index) { goods[index].roomID = place.room } }
        let record = ReceiptRecord(photoID: nil, total: isRefund ? -amount : amount, date: day ?? Date(), storeName: shop.trimmingCharacters(in: .whitespacesAndNewlines),
                                   what: what, fn: fiscal?.fn ?? "", fd: fiscal?.fd ?? "", fp: fiscal?.fp ?? "", items: goods)
        let before = list?.wrappedValue, line = left != nil && keepsRest ? line : nil
        var written = store.saveReceipt(record, photo: photo, to: target, marksList: isPlain && !isRefund)
        if let line, written.purchase != nil {
            store.keepRest(line, paying: amount)
            written.undo.stage = line.stage
        }
        if let purchase { list?.wrappedValue.markSpendRecorded(purchase.itemIDs, purchase: written.purchase) }
        let filed = store.ledger.receipt(store.ledger.numbered(record).id) ?? record
        finish(Saved(receipt: filed, undo: written.undo, list: before, total: isRefund ? written.undo.change : filed.total, marked: written.undo.boughtNames))
    }

    private func finish(_ result: Saved) {
        job.clear()
        Haptics.success()
        withAnimation(.snappy) { saved = result }
        Task { await PurchaseFacts.shared.refresh(store) }
    }

    // MARK: Пачка

    private var chosen: [ReceiptEyes.Paper] { papers.filter { !batchSkipped.contains($0.id) } }
    private var batchTotal: Double { chosen.reduce(0) { $0 + ($1.isRefund ? -$1.total : $1.total) } }

    @ViewBuilder private var batch: some View {
        picture
        if let gap { MismatchNote(gap: gap, marked: false) { source = PhotoSource.hasCamera ? .camera : .gallery } }
        if papers.isEmpty { MaketEmptyState(symbol: "checkmark", title: "Эти чеки уже записаны", text: "Второй раз их суммы не прибавим.") } else { batchCard }
        SourcePicker(camera: "Снять чек", more: "Другое фото") { picked in if let image = picked.first?.image { take(image) } }
    }

    private var batchCard: some View {
        ReceiptBatchCard(papers: papers, repeats: repeats, recorded: recorded, skipped: $batchSkipped, rest: rest,
                         restChoices: store.articleChoices().map(\.title) + (store.ledger.items.contains { $0.title == PurchaseArticle.other } ? [] : [PurchaseArticle.other])) { rest = $0 }
    }

    private func saveAll() {
        let list = ShoppingListStore().current((store.activeProjectID ?? AppStore.looseWorkID).uuidString)
        let all = chosen.map { paper -> (receipt: ReceiptRecord, target: MoneyLedger.ReceiptTarget) in
            let places = ReceiptItem.sorted(paper.items, ledger: store.ledger, list: list, rooms: rooms)
            var goods = paper.items
            for index in goods.indices { goods[index].roomID = places[index].room }
            let total = paper.isRefund ? -paper.total : paper.total
            let record = ReceiptRecord(photoID: nil, total: total, date: paper.date ?? Date(), storeName: paper.store, what: AppStore.purchaseText(paper.items.map(\.name)),
                                       fn: paper.qr?.fn ?? "", fd: paper.qr?.fd ?? "", fp: paper.qr?.fp ?? "", items: goods)
            let known = paper.category.flatMap { title in store.ledger.items.contains { $0.title == title } ? title : nil }
            return (record, .split(shares(paper.items, places, total: total, rest: known ?? rest)))
        }
        guard let first = all.first?.receipt, let undo = store.saveReceipts(all, photo: photo) else { return }
        finish(Saved(receipt: first, undo: undo, list: nil, count: all.count, total: undo.change, marked: undo.boughtNames))
    }

    @ViewBuilder private func done(_ saved: Saved) -> some View {
        let places = saved.count > 1 ? "" : store.ledger.recorded(saved.receipt).itemIDs.compactMap { store.ledger.item($0)?.displayTitle }.joined(separator: ", ")
        let homes = Set(saved.count > 1 ? [] : saved.receipt.items.compactMap(\.roomID)).compactMap { rooms[$0] }.sorted().joined(separator: ", ")
        // Возврат из статьи, где ещё не тратили: в «Потрачено» ничего не ушло.
        let isEmpty = isRefund && abs(saved.total) < SpendBook.noise
        VStack(alignment: .leading, spacing: 8) {
            Label(isEmpty ? "Чек сохранён" : payment == nil ? "Записано в «Потрачено»" : "Чек приложен к платежу", systemImage: "checkmark.circle.fill")
                .font(.headline.weight(.semibold)).foregroundStyle(Theme.success)
            Text(verbatim: CalculationEngine.money(isEmpty ? saved.receipt.total : saved.total)).maketFont(38, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.4).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            if isEmpty { Text("Вычитать не из чего: покупки в этой статье нет.").captionStyle() }
            if saved.count > 1 { Text(verbatim: String(format: "Чеков: %lld".tr, saved.count)).captionStyle() }
            if !places.isEmpty { Text(verbatim: places).captionStyle() }
            if !homes.isEmpty { Text(verbatim: String(format: "Комнаты: %@".tr, homes)).captionStyle() }
            if !saved.marked.isEmpty {
                Text(verbatim: String(format: "В закупке отмечено: %@".tr, AppStore.purchaseText(saved.marked))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .accessibilityElement(children: .combine)
        MaketActionGroup {
            if payment == nil, purchase == nil, attach == nil {
                MaketActionRow(symbol: "camera", title: "Снять ещё чек", separator: true, clip: "receipt") { more() }
            }
            MaketActionRow(symbol: "arrow.uturn.backward", title: "Отменить запись", detail: "сумма уйдёт из «Потрачено», фото удалим", destructive: true, chevron: false) { undo(saved) }
        }
    }

    private func more() {
        wipe()
        step = .start
        if PhotoSource.hasCamera { source = .camera }
    }

    private func undo(_ saved: Saved) {
        guard store.undoMoney(saved.undo) else { return dismiss() }
        if let purchase, let before = saved.list { list?.wrappedValue.restoreMarks(purchase.itemIDs, from: before) }
        withAnimation(.snappy) { self.saved = nil }
    }
}

// MARK: - Покупки чека, та же покупка, «Отметить купленным»

/// Что куплено по чеку: «Плиточный клей · 4 × 450 ₽», справа — сумма. Пока чек не записан, строку можно снять: «не в ремонт».
struct ReceiptItemsCard: View {
    let items: [ReceiptItem]
    /// Снятые строки; nil — только читать.
    var skipped: Binding<Set<Int>>? = nil
    /// Строки, которые стоит проверить: сумма не сошлась с итогом.
    var doubts: Set<Int> = []
    @State private var showsAll = false
    private static let short = 6

    var body: some View {
        if !items.isEmpty {
            let shown = showsAll || doubts.contains { $0 >= Self.short } ? items : Array(items.prefix(Self.short))
            VStack(spacing: 0) {
                ForEach(shown.indices, id: \.self) { index in
                    let separator = index + 1 < shown.count || items.count > shown.count
                    if let skipped, items.count > 1 { tick(shown[index], index, skipped, separator: separator) } else { row(shown[index], index, separator: separator) }
                }
                if items.count > shown.count {
                    MaketLink("Все покупки", chevron: false) { withAnimation(.snappy) { showsAll = true } }.frame(maxWidth: .infinity, minHeight: 48)
                }
            }
            .padding(.horizontal, 16).softCard()
        }
    }

    private func row(_ item: ReceiptItem, _ index: Int, separator: Bool) -> some View {
        PriceRow(item.name, detail: doubts.contains(index) ? "проверьте сумму".tr : Self.count(item), text: CalculationEngine.money(item.sum), separator: separator)
    }

    private func tick(_ item: ReceiptItem, _ index: Int, _ skipped: Binding<Set<Int>>, separator: Bool) -> some View {
        let on = !skipped.wrappedValue.contains(index)
        let doubt = on && doubts.contains(index)
        let detail = doubt ? "проверьте сумму".tr : !on ? "не в ремонт".tr : item.looksPersonal ? "это в ремонт?".tr : Self.count(item)
        return Button {
            Haptics.selection()
            var next = skipped.wrappedValue
            if on, next.count + 1 < items.count { next.insert(index) } else { next.remove(index) }
            skipped.wrappedValue = next
        } label: {
            HStack(spacing: 12) {
                MaketCheckMark(on: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).font(.callout.weight(.semibold)).foregroundStyle(on ? Theme.ink : Theme.muted)
                    if !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(doubt ? Theme.warning : on && item.looksPersonal ? Theme.accent : Theme.muted) }
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: CalculationEngine.money(item.sum)).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(on ? Theme.ink : Theme.muted)
                    .strikethrough(!on).lineLimit(1).fixedSize()
            }
            .padding(.vertical, 10).frame(minHeight: 52)
            .overlay(alignment: .bottom) { if separator { Rectangle().fill(Theme.hairline).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// «4 × 450 ₽»; количество не разобрали — пусто.
    static func count(_ item: ReceiptItem) -> String {
        guard let count = item.count, let each = item.each, abs(count - 1) > 1e-6 else { return "" }
        let unit = item.unit.isEmpty || item.unit == "шт" ? "" : " " + item.unit
        return ShoppingText.number(count) + unit + " × " + CalculationEngine.money(each)
    }
}

/// «Похоже, эта покупка уже записана»: что, сколько и когда — и два ответа. Раньше чек к записанной покупке удваивал сумму.
struct ReceiptTwinCard: View {
    let twin: SpendPurchase
    @Binding var isSame: Bool
    @Binding var isOther: Bool

    var body: some View {
        let words = [twin.date?.moneyDay ?? "", twin.what.isEmpty ? twin.payee : twin.what].filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Похоже, эта покупка уже записана").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: CalculationEngine.money(twin.total) + (words.isEmpty ? "" : " · " + words)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            ContractFlow {
                ContractChip("Приложить чек к ней", selected: isSame) { isSame = true; isOther = false }
                ContractChip("Это другая покупка", selected: isOther) { withAnimation(.snappy) { isOther = true; isSame = false } }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

/// «Отметить купленным: 3» — товары чека, которые ещё стоят в закупке. Сумма чека уже в «Потрачено», второй раз не прибавится.
struct MarkBoughtRow: View {
    @EnvironmentObject private var store: AppStore
    let receipt: ReceiptRecord
    @State private var list = ShoppingList(projectKey: "", title: "")

    private var key: String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }

    var body: some View {
        let ids = list.isEmpty ? [] : list.matches(receipt.items, unrecorded: store.ledger.recorded(receipt).amount != 0).map(\.id)
        Group {
            if !ids.isEmpty {
                MaketActionGroup {
                    MaketActionRow(symbol: "cart", title: String(format: "Отметить купленным: %lld".tr, ids.count),
                                   detail: ids.compactMap { list.item($0)?.name.tr }.joined(separator: ", "), chevron: false, clip: "cart") {
                        store.markBought(by: receipt, list: $list)
                        Haptics.success()
                    }
                }
            }
        }
        .onAppear { if let fresh = ShoppingListStore().load(key) { list = fresh } }
        .onChange(of: list) { _, now in
            guard !now.projectKey.isEmpty else { return }
            try? ShoppingListStore().save(now)
            Task { await PurchaseFacts.shared.refresh(store) }
        }
    }
}

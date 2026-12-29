import SwiftUI

// MARK: - Блок «перед запуском ИИ» и метка цены — одни на всё приложение
// Цена, сколько останется, сколько ждать, «не получится — кредиты вернутся» и жёлтая кнопка. Слова и расчёт — AIPrices.swift
// (`AIGate`), запуск с ценой с кнопки и ключом повтора — AILaunch.swift: дороже показанного не спишется.
//   AIGateBox(.planPhoto, verb: "Сделать план", place: AIPlace(title: "Кухня", planID: id)) { _ in try await store.readPlan() }

/// `action` работает внутри `AILaunch.run`: клиентам цену и ключ не передавать, ошибку — не глотать, а бросать дальше.
/// `blocked` — чего не хватает на самом экране («Сначала выберите фото»): кнопка серая, причина под ней.
struct AIGateBox: View {
    private let work: AIWork
    private let items: Int?
    private let frames: Int?
    private let verb: String
    private let busyVerb: String
    private let place: AIPlace?
    private let blocked: String?
    private let secondary: Bool
    private let overScene: Bool
    private let asks: Bool
    private let refund: String?
    private let action: (AILaunch) async throws -> Void

    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @Environment(\.inExample) private var inExample
    @State private var running = false
    /// Задание человека: говорит его здесь или Нике — до запуска.
    @StateObject private var task = AITask()
    /// Цена вышла выше той, что на кнопке: ничего не списано, спрашиваем с новой ценой.
    @State private var need: AIPayNeeded?
    /// Прошлый запуск не дошёл до конца: повтор — с тем же ключом, второй раз не спишется.
    @State private var unfinished: String?
    @State private var topUp = false

    /// - Parameters:
    ///   - verb: русский ключ кнопки («Сделать», «Посчитать», «Сделать ещё раз»). - busyVerb: пока работает.
    ///   - secondary: белая кнопка — платное повторение, когда жёлтая на экране другая.
    ///   - asks: сначала выслушать задание (карточка с микрофоном над ценой).
    ///   - overScene: блок стоит поверх камеры или студии — «Пополнить» открывает окно, а не страницу.
    ///   - refund: русский ключ — что вернём, если возвращается не всё.
    init(_ work: AIWork, items: Int? = nil, frames: Int? = nil, verb: String = "Сделать", busyVerb: String = "ИИ работает…",
         place: AIPlace? = nil, blocked: String? = nil, secondary: Bool = false, overScene: Bool = false, asks: Bool = true, refund: String? = nil,
         action: @escaping (AILaunch) async throws -> Void) {
        self.work = work
        self.items = items
        self.frames = frames
        self.verb = verb
        self.busyVerb = busyVerb
        self.place = place
        self.blocked = blocked
        self.secondary = secondary
        self.overScene = overScene
        self.asks = asks && !overScene
        self.refund = refund
        self.action = action
    }

    private var gate: AIGate {
        guard let need else { return billing.gate(work, items: items, frames: frames, online: network.online) }
        let balance = billing.me?.credits ?? need.balance
        return AIGate(price: .credits(need.price), balance: balance, online: network.online)
    }

    var body: some View {
        let gate = self.gate
        let _ = task.now(work.title.tr, price: gate.price, blocked: blocked, running: running) { asked(gate) }
        VStack(alignment: .leading, spacing: 10) {
            if asks, !running { AITaskCard(task: task) }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    priceText(gate).fixedSize()
                    Spacer(minLength: 0)
                    noteText(gate).multilineTextAlignment(.trailing).fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    priceText(gate)
                    noteText(gate)
                }
            }
            if let need {
                Text(need.errorDescription ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            button(gate)
            if let blocked, !running {
                MaketDisabledReason(blocked)
            } else {
                Text(promise(gate)).font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .aiTask(task)
        .task { if billing.me == nil { await billing.refreshBalance() } }
        .sheet(isPresented: $topUp) { CreditsWindow(missing: gate.missing) }
        .onChange(of: items) { forgetPrice() }
        .onChange(of: frames) { forgetPrice() }
    }

    private func priceText(_ gate: AIGate) -> some View {
        HStack(alignment: .center, spacing: 7) {
            if gate.price.credits != nil { CreditGem(size: 24) }
            Text(verbatim: line(gate)).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
        }
    }

    /// «Найти цены — бесплатно»: одно «бесплатно» крупно не говорит, что именно.
    private func line(_ gate: AIGate) -> String {
        let price = gate.price.text(rate: billing.rate)
        if case .free = gate.price { return verb.tr + " — " + price }
        return price
    }

    @ViewBuilder private func noteText(_ gate: AIGate) -> some View {
        if let note = gate.note { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
    }

    /// «Обычно до минуты. Не получится — кредиты вернутся.»
    private func promise(_ gate: AIGate) -> String {
        var parts: [String] = []
        if let wait = AIWait(rawValue: work.rawValue) { parts.append(wait.text { $0.tr }.time) }
        switch gate.price {
        case .free: break
        case .pack: parts.append("Не получится — вернём в пакет.".tr)
        default: parts.append((refund ?? "Не получится — кредиты вернутся.").tr)
        }
        return parts.joined(separator: " ")
    }

    @ViewBuilder private func button(_ gate: AIGate) -> some View {
        let missing = gate.missing
        let title = running ? busyVerb.tr : gate.button(verb)
        let face = MaketButtonFace(title: title, icon: running ? nil : icon(gate), kind: secondary && missing == nil ? .second : .primary)
        if let missing, !overScene, !running, !inExample {
            NavigationLink { BillingView(missing: missing).environment(\.windowTop, false) } label: { face }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            Button { press(gate) } label: { face }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(running || !gate.enabled || (blocked != nil && gate.action == .run))
        }
    }

    private func icon(_ gate: AIGate) -> String {
        switch gate.action {
        case .topUp: return "plus"
        case .retry: return "arrow.clockwise"
        case .run, .wait: return "sparkles"
        }
    }

    private func press(_ gate: AIGate) {
        guard !ExampleHouse.shared.stops(work) else { return }
        Haptics.tap()
        switch gate.action {
        case .run: start(gate.price)
        case .topUp: topUp = true
        case .retry: Task { await billing.refreshBalance() }
        case .wait: break
        }
    }

    /// Начать попросили Нику: цену человек уже услышал и согласился.
    private func asked(_ gate: AIGate) -> AssistantOutcome {
        switch gate.action {
        case .run:
            start(gate.price)
            return AssistantScreenText.done(String(format: "Начинаю: %@".tr, work.title.tr), detail: task.words.isEmpty ? nil : task.words)
        case .topUp:
            topUp = true
            return AssistantScreenText.failed("Не хватает кредитов".tr)
        case .retry, .wait:
            Task { await billing.refreshBalance() }
            return AssistantScreenText.failed(gate.note ?? "Баланс ещё загружается — скажите ещё раз через пару секунд".tr)
        }
    }

    private func start(_ price: AIPrice) {
        guard !running else { return }
        let launch = AILaunch(work, price: price, place: place, key: unfinished ?? UUID().uuidString, wish: task.words)
        running = true
        Task {
            defer { running = false }
            do {
                try await launch.run { try await action(launch) }
                forgetPrice()
            } catch let asked as AIPayNeeded {
                need = asked
                unfinished = launch.key
                billing.setBalance(asked.balance)
                Haptics.warning()
            } catch {
                unfinished = launch.key
                HelperCenter.shared.failed(error, action: work.title) { start(price) }
            }
        }
    }

    /// Дело получилось или стало другим: новая цена и новый ключ.
    private func forgetPrice() {
        need = nil
        unfinished = nil
    }
}

// MARK: - Метка цены на плитке

/// Платная кнопка со своей подачей (в строке, под карточкой): «Найти цены · 7 кредитов». Прайс пришёл — цена на ней появится сама.
struct PaidButton: View {
    /// Русский ключ.
    let title: String
    var icon: String? = nil
    let work: AIWork
    var items: Int? = nil
    var frames: Int? = nil
    var primary = false
    /// Пока идёт — без цены: «Ищем цены…».
    var busy = false
    let action: () -> Void
    @ObservedObject private var billing = BillingCenter.shared

    private var words: String {
        let price = billing.price(work, items: items, frames: frames)
        switch price {
        case .credits, .pack: return busy ? title.tr : title.tr + " · " + price.text
        default: return title.tr
        }
    }

    var body: some View {
        MaketButton(title: words, icon: icon, primary: primary, fill: true, action: action)
    }
}

/// Самоцвет с числом, «бесплатно» — чёрная, пока грузится — тихая.
struct AIPriceTag: View {
    @ObservedObject private var billing = BillingCenter.shared
    private let work: AIWork
    private let items: Int?
    private let frames: Int?

    init(_ work: AIWork, items: Int? = nil, frames: Int? = nil) {
        self.work = work
        self.items = items
        self.frames = frames
    }

    var body: some View {
        let price = billing.price(work, items: items, frames: frames)
        MaketTag(price.text, kind: Self.kind(price), price: true)
    }

    static func kind(_ price: AIPrice) -> MaketTag.Kind {
        switch price {
        case .free: return .dark
        case .credits, .pack: return .action
        case .loading, .failed, .atLaunch: return .quiet
        }
    }
}

extension AIWork {
    /// Ролик работы на плитке и в строке (`DemoRenders/shelf-<имя>.mp4`); nil — спокойный значок.
    var clip: String? {
        switch self {
        case .photoDesign: return "dphoto"
        case .facade: return "facade"
        case .roomDesign: return "magic"
        case .render, .picture: return "render"
        case .photo360: return "tour"
        case .house360, .houseOutside: return "housescan"
        case .walkVideo: return "reel"
        case .planPhoto: return "planfoto"
        case .roomSize: return "photomeasure"
        case .scanDetails: return "scan"
        case .parcel: return "facadesite"
        case .smeta: return "docs"
        case .quoteCheck: return "quotecheck"
        case .materialPrices: return "mats"
        case .receipt: return "receipt"
        case .photoCount: return "count"
        case .defects, .fixCheck: return "remarks"
        case .similar: return "cart"
        case .ownMaterial: return "finish"
        case .photoQuestion, .question: return "nika"
        case .yardBuild: return "studio"
        }
    }
}

import SwiftUI
import CryptoKit

// MARK: - Предложение ссылкой: отправить, узнать ответ, подписать
//
// Заказчик открывает страницу в браузере: комната в 3D, цена или три на выбор, сроки, платежи и подпись пальцем. Что на странице и
// что с неё возвращается — Core/ProposalTiers.swift, сама страница — сервер. Ответы забираем, когда открыты «Выданные» и когда
// приложение проверяет новости. Подписал заказчик — вторую подпись мастер ставит сам, и копия PDF с обеими и датами ложится на ту
// же страницу.

@MainActor final class ProposalLinks: ObservableObject {
    static let shared = ProposalLinks()

    /// Прежний сервер страниц предложений не знает; нет связи; отказал словами.
    enum Failure: LocalizedError {
        case old, offline, said(String)
        var errorDescription: String? {
            switch self {
            case .old: return "Ссылка на предложение пока недоступна: сервер обновляется. Отправьте PDF.".tr
            case .offline: return "Нет связи с интернетом. Проверьте связь и попробуйте ещё раз.".tr
            case .said(let text): return text
            }
        }
    }

    /// Что показать, пока ссылка делается: русский ключ; nil — ничего не делаем.
    @Published private(set) var step: String?
    /// Живые страницы, о которых здесь нет записи: сделаны на другом телефоне или до переустановки.
    @Published private(set) var elsewhere: [Elsewhere] = []

    struct Elsewhere: Identifiable {
        let id: String
        let number: String
        let title: String
        let client: String
        let state: ProposalState
        let page: URL
    }

    private var asking = false

    // MARK: Сделать ссылку

    /// Отправить страницей. Ничего не поменяли — та же ссылка; поменяли — новая, а прежняя закроется; подписанное остаётся, новое
    /// уйдёт под следующим номером. `plans` — комнаты для 3D; не собрались — ссылка уйдёт без них, `hasRoom` скажет об этом.
    func send(_ form: ProposalForm, plans: [FloorPlan], profile: ProposalProfile) async throws -> (form: ProposalForm, url: String, hasRoom: Bool) {
        guard step == nil else { throw CancellationError() }
        let history = ProposalHistoryStore.shared
        var form = form
        form.details.number = form.details.number.trimmingCharacters(in: .whitespacesAndNewlines)
        var page = Self.page(form, profile)
        // Комната на странице — какой была: переставили мебель — страница уже другая.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let rooms = plans.isEmpty ? nil : try? encoder.encode(plans)
        func choice(_ rooms: Data?) -> ProposalRecord.Page {
            ProposalRecord.page(form.details.number, mark: Self.mark(page.body, rooms), in: history.records, next: ProposalNumbering.peek())
        }
        if case .same(let link) = choice(rooms) { return (form, link.url, true) }
        step = "Готовим страницу…"
        defer { step = nil }
        // Сначала узнаём, умеет ли сервер: иначе тяжёлая модель ушла бы зря. В том же ответе — не подписал ли заказчик прежнюю страницу.
        await take(try await Self.ask("v1/share/proposals"))
        let current = form.current
        var model: ModelLinkMade?, picture: Data?
        if !plans.isEmpty {
            step = "Собираем комнату в 3D…"
            do {
                let sent = try await ModelShare.uploadShown(ModelGoods(title: current.title.tr, plans: plans)) { [weak self] share in
                    if share > 0.01, self?.step != nil { self?.step = "Отправляем комнату…" }
                }
                (model, picture) = (sent.link, sent.picture)
            } catch let failure as ModelLinkFailure {
                if case .offline = failure { throw Failure.offline }
            } catch is CancellationError { throw CancellationError() } catch {}
            // Комната уходила минуту — за это время прежнюю страницу могли подписать.
            if let json = try? await Self.ask("v1/share/proposals") { await take(json) }
        }
        step = "Готовим страницу…"
        var instead: ProposalLink?
        switch choice(model == nil ? nil : rooms) {
        case .same(let link): return (form, link.url, model != nil)
        case .new(let number, let old):
            instead = old
            if number != form.details.number {
                form.details.number = number
                page = Self.page(form, profile)
            }
        }
        var body = page.body
        if let model { body["model"] = model.id }
        if let picture, picture.count < 1_400_000 { body["picture"] = picture.base64EncodedString() }
        do {
            let json = try await Self.ask("v1/share/proposal", method: "POST", body: try? JSONSerialization.data(withJSONObject: body), timeout: 60)
            guard let id = json["id"] as? String, let url = json["url"] as? String else { throw Failure.old }
            let until = (json["until"] as? String).flatMap { ISO8601DateFormatter.server.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            let link = ProposalLink(id: id, url: url, until: until, key: json["key"] as? String, tiers: page.tiers, mark: Self.mark(page.body, model == nil ? nil : rooms),
                                    validTo: Calendar.current.date(byAdding: .day, value: max(1, profile.validityDays), to: Date()), old: (instead?.old ?? []) + [instead?.key].compactMap { $0 })
            if let instead { hide(instead.id) }
            let record = history.issue(&form)
            history.change(record.id) { next in
                // Под тем же номером ушла новая страница: прежние ответы и подписи — не о ней.
                next.link = link
                next.signs = nil
                next.answer = nil
            }
            await closeOld(record.id)
            return (form, url, model != nil)
        } catch {
            // Страницы нет — и модель, которую никто не увидит, не нужна.
            if let model { ModelShare.forget(model) }
            throw error
        }
    }

    /// Что уйдёт на страницу, кроме комнаты, и какие на ней цены.
    private static func page(_ form: ProposalForm, _ profile: ProposalProfile) -> (body: [String: Any], tiers: [ProposalTier]) {
        let current = form.current, options = form.details.threePrices ? ProposalTiers.options(current) : []
        let tiers = options.count > 1 ? options.map(\.tier) : []
        let priced: [(tier: ProposalTier?, result: DocEstimateResult)] = tiers.isEmpty ? [(nil, current)] : options.map { ($0.tier, $0.result) }
        let maker = (name: profile.isFilled ? profile.company : profile.signerName, phone: profile.phone, about: [profile.inn.isEmpty ? "" : "ИНН".tr + " " + profile.inn, profile.email].filter { !$0.isEmpty }.joined(separator: " · "))
        return (ProposalPageBody.make(priced, details: form.details, maker: maker, warranty: profile.warranty, payText: profile.paymentTerms, validityDays: profile.validityDays,
                                      best: tiers.firstIndex(of: .good) ?? 0, tr: { $0.tr }, day: { $0.formatted(date: .long, time: .omitted) }), tiers)
    }

    /// Одинаковые страницы — одинаковый отпечаток; срок цены сдвигается каждый день и в него не входит.
    private static func mark(_ body: [String: Any], _ rooms: Data?) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: body.filter { $0.key != "until" }, options: .sortedKeys) else { return UUID().uuidString }
        return SHA256.hash(data: data + (rooms ?? Data())).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Что ответили

    /// Забрать состояние всех ссылок. Подписал — сохраняем и его подпись: она нужна для копии.
    func refresh() async {
        let history = ProposalHistoryStore.shared
        guard !asking, !ScreenshotMode.active else { return }
        asking = true
        defer { asking = false }
        if let json = try? await Self.ask("v1/share/proposals") { await take(json) }
    }

    private func take(_ json: [String: Any]) async {
        let history = ProposalHistoryStore.shared
        var strangers: [Elsewhere] = []
        let hidden = UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? []
        defer { elsewhere = strangers }
        for item in json["proposals"] as? [[String: Any]] ?? [] {
            guard let id = item["id"] as? String, let state = ProposalState(json: item) else { continue }
            guard let record = history.records.first(where: { $0.link?.id == id }) else {
                // Метка «#own» — чтобы хозяин, который смотрит сам, не попал в «открывали».
                if !hidden.contains(id), let page = (item["url"] as? String).flatMap({ URL(string: $0 + "#own") }) {
                    strangers.append(Elsewhere(id: id, number: item["number"] as? String ?? "", title: item["title"] as? String ?? "", client: item["client"] as? String ?? "",
                                               state: state, page: page))
                }
                continue
            }
            var sign: ProposalSigns.Sign?
            if let signed = state.signed, record.signs?.client == nil { sign = try? await Self.ink(id, signed, number: record.number) }
            history.change(record.id) { next in
                next.link?.state = state
                guard let signed = state.signed else { return }
                if next.answer == nil { next.answer = .accepted }
                if signed.total > 0 { next.total = signed.total }
                if let sign { next.signs = ProposalSigns(maker: next.signs?.maker, client: sign) }
            }
        }
        for record in history.records where record.link?.old?.isEmpty == false { await closeOld(record.id) }
    }

    /// Подпись заказчика рисунком, как он расписался на странице; nil — рисунка нет или он не записался.
    private static func ink(_ id: String, _ signed: ProposalState.Signed, number: String) async throws -> ProposalSigns.Sign? {
        let one = try await ask("v1/share/proposal/" + id)
        guard let text = (one["signed"] as? [String: Any])?["image"] as? String, let png = Data(base64Encoded: text), let file = ProposalRecord.keep(png, number: number, ext: "png") else { return nil }
        return .init(file: file, name: signed.name, at: signed.at)
    }

    /// Страницы, вместо которых ушла новая: пока они открываются, по ним можно подписать прежнюю цену. Не закрылись — повторит `refresh`.
    private func closeOld(_ id: UUID) async {
        let history = ProposalHistoryStore.shared
        for key in history.records.first(where: { $0.id == id })?.link?.old ?? [] {
            if await Self.shut(key) { history.change(id) { $0.link?.old?.removeAll { $0 == key } } }
        }
    }

    private static func shut(_ key: String) async -> Bool {
        (try? await ask("v1/share/links/close", method: "POST", body: try? JSONSerialization.data(withJSONObject: ["key": key]))) != nil
    }

    private static let hiddenKey = "proposal.hiddenLinks"
    /// Запись удалили здесь или вместо страницы ушла новая: прежняя страница — не «с другого iPhone».
    func hide(_ id: String) {
        UserDefaults.standard.set(((UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? []) + [id]).suffix(200).map { $0 }, forKey: Self.hiddenKey)
    }

    /// Закрыть ссылку раньше срока: страница перестаёт открываться.
    func close(_ record: ProposalRecord) async -> Bool {
        guard let key = record.link?.key, await Self.shut(key) else { return false }
        ProposalHistoryStore.shared.change(record.id) { $0.link = nil }
        return true
    }

    // MARK: Подписи

    /// Вторая подпись — наша: PDF с обеими ложится в «Выданные» и на страницу заказчика. nil — сделать PDF не вышло.
    func countersign(_ record: ProposalRecord, png: Data, profile: ProposalProfile, logo: UIImage?) async throws -> URL? {
        guard step == nil, let paper = record.signedPaper(record.link?.signedTier) else { return nil }
        step = "Готовим копию…"
        defer { step = nil }
        var client = record.signs?.client
        if client == nil, let link = record.link, let signed = link.state.signed {
            // Рисунок подписи мог не дойти: без него копия ушла бы с пустым местом.
            client = try await Self.ink(link.id, signed, number: record.number)
            guard client != nil else { return nil }
        }
        guard let file = ProposalRecord.keep(png, number: record.number, ext: "png") else { return nil }
        let signs = ProposalSigns(maker: .init(file: file, name: Self.makerName(profile), at: Date()), client: client)
        guard let url = await Self.paper(paper.result, paper.details, signs, date: record.date, profile: profile, logo: logo) else { return nil }
        let kept = ProposalRecord.keepPDF(url, number: record.number)
        ProposalHistoryStore.shared.change(record.id) { next in
            next.signs = signs
            if let kept { next.pdfFile = kept }
        }
        if let link = record.link, link.state.signed != nil { try await send(link, of: record.id, pdf: url) }
        return url
    }

    /// Копия не дошла с первого раза — отправить ещё раз готовый PDF.
    func resend(_ record: ProposalRecord) async throws {
        guard step == nil, let link = record.link, let pdf = record.pdfURL else { return }
        step = "Отправляем копию…"
        defer { step = nil }
        try await send(link, of: record.id, pdf: pdf)
    }

    private func send(_ link: ProposalLink, of id: UUID, pdf: URL) async throws {
        guard let data = try? Data(contentsOf: pdf) else { return }
        _ = try await Self.ask("v1/share/proposal/" + link.id + "/copy", method: "PUT", body: data, type: "application/pdf", timeout: 90)
        ProposalHistoryStore.shared.change(id) { $0.link?.state.copy = true }
    }

    static func makerName(_ profile: ProposalProfile) -> String { profile.signerName.isEmpty ? profile.company : profile.signerName }

    /// PDF с подписями; рисуется в стороне от экрана.
    static func paper(_ result: DocEstimateResult, _ details: ProposalDetails, _ signs: ProposalSigns, date: Date = Date(), profile: ProposalProfile, logo: UIImage?) async -> URL? {
        func ink(_ sign: ProposalSigns.Sign?) -> ProposalPaperSigns.Sign? {
            sign.flatMap { sign in (try? Data(contentsOf: ProposalRecord.folder.appendingPathComponent(sign.file))).map { .init(png: $0, name: sign.name, at: sign.at) } }
        }
        let both = ProposalPaperSigns(maker: ink(signs.maker), client: ink(signs.client))
        return await Task.detached(priority: .userInitiated) {
            CommercialProposalPDF.make(result, profile: profile, logo: logo, details: details, date: date, signs: both)
        }.value
    }

    // MARK: Сеть

    @discardableResult
    private static func ask(_ path: String, method: String = "GET", body: Data? = nil, type: String = "application/json", timeout: TimeInterval = 20) async throws -> [String: Any] {
        guard let base = AIServerConfig.baseURL else { throw Failure.old }
        var request = AIServerConfig.request(base, path, method: method, timeout: timeout, contentType: type)
        request.httpBody = body
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw Failure.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            if status == 404, !path.hasPrefix("v1/share/proposal/") { throw Failure.old }
            throw Failure.said(AIErrorText.server(data, status: status))
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

private extension ISO8601DateFormatter {
    static var server: ISO8601DateFormatter {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }
}

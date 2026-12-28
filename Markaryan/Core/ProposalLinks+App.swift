import SwiftUI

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
    private var asking = false

    // MARK: Сделать ссылку

    /// `plans` — комнаты для 3D; не собрались — ссылка уйдёт без них, `hasRoom` скажет об этом.
    func make(_ form: ProposalForm, plans: [FloorPlan], profile: ProposalProfile) async throws -> (link: ProposalLink, hasRoom: Bool) {
        guard step == nil else { throw CancellationError() }
        step = "Готовим страницу…"
        defer { step = nil }
        // Сначала узнаём, умеет ли сервер: иначе тяжёлая модель ушла бы зря.
        _ = try await Self.ask("v1/share/proposals")
        let current = form.current, options = form.details.threePrices ? ProposalTiers.options(current) : []
        let tiers = options.count > 1 ? options.map(\.tier) : []
        let priced: [(tier: ProposalTier?, result: DocEstimateResult)] = tiers.isEmpty ? [(nil, current)] : options.map { ($0.tier, $0.result) }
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
        }
        step = "Готовим страницу…"
        var details = form.details
        details.number = details.number.trimmingCharacters(in: .whitespacesAndNewlines)
        let maker = (name: profile.isFilled ? profile.company : profile.signerName, phone: profile.phone, about: [profile.inn.isEmpty ? "" : "ИНН".tr + " " + profile.inn, profile.email].filter { !$0.isEmpty }.joined(separator: " · "))
        var body = ProposalPageBody.make(priced, details: details, maker: maker, warranty: profile.warranty, payText: profile.paymentTerms, validityDays: profile.validityDays,
                                         best: tiers.firstIndex(of: .good) ?? 0, tr: { $0.tr }, day: { $0.formatted(date: .long, time: .omitted) })
        if let model { body["model"] = model.id }
        if let picture, picture.count < 1_400_000 { body["picture"] = picture.base64EncodedString() }
        do {
            let json = try await Self.ask("v1/share/proposal", method: "POST", body: try? JSONSerialization.data(withJSONObject: body), timeout: 60)
            guard let id = json["id"] as? String, let url = json["url"] as? String else { throw Failure.old }
            let until = (json["until"] as? String).flatMap { ISO8601DateFormatter.server.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            return (ProposalLink(id: id, url: url, until: until, key: json["key"] as? String, tiers: tiers), model != nil)
        } catch {
            // Страницы нет — и модель, которую никто не увидит, не нужна.
            if let model { ModelShare.forget(model) }
            throw error
        }
    }

    // MARK: Что ответили

    /// Забрать состояние всех ссылок. Подписал — сохраняем и его подпись: она нужна для копии.
    func refresh() async {
        let history = ProposalHistoryStore.shared
        guard !asking, !ScreenshotMode.active, history.records.contains(where: { $0.link.map { !$0.isOver() } ?? false }) else { return }
        asking = true
        defer { asking = false }
        guard let json = try? await Self.ask("v1/share/proposals"), let list = json["proposals"] as? [[String: Any]] else { return }
        for item in list {
            guard let id = item["id"] as? String, let state = ProposalState(json: item), let record = history.records.first(where: { $0.link?.id == id }) else { continue }
            var sign: ProposalSigns.Sign?
            if let signed = state.signed, record.signs?.client == nil, let one = try? await Self.ask("v1/share/proposal/" + id),
               let text = (one["signed"] as? [String: Any])?["image"] as? String, let png = Data(base64Encoded: text), let file = ProposalRecord.keep(png, number: record.number, ext: "png") {
                sign = .init(file: file, name: signed.name, at: signed.at)
            }
            history.change(record.id) { next in
                next.link?.state = state
                guard let signed = state.signed else { return }
                if next.answer == nil { next.answer = .accepted }
                if signed.total > 0 { next.total = signed.total }
                if let sign { next.signs = ProposalSigns(maker: next.signs?.maker, client: sign) }
            }
        }
    }

    /// Закрыть ссылку раньше срока: страница перестаёт открываться.
    func close(_ record: ProposalRecord) async -> Bool {
        guard let key = record.link?.key else { return false }
        guard (try? await Self.ask("v1/share/links/close", method: "POST", body: try? JSONSerialization.data(withJSONObject: ["key": key]))) != nil else { return false }
        ProposalHistoryStore.shared.change(record.id) { $0.link = nil }
        return true
    }

    // MARK: Подписи

    /// Вторая подпись — наша: PDF с обеими ложится в «Выданные» и на страницу заказчика. nil — сделать PDF не вышло.
    func countersign(_ record: ProposalRecord, png: Data, profile: ProposalProfile, logo: UIImage?) async throws -> URL? {
        guard step == nil, let paper = record.signedPaper(record.link?.signedTier), let file = ProposalRecord.keep(png, number: record.number, ext: "png") else { return nil }
        step = "Готовим копию…"
        defer { step = nil }
        let maker = ProposalSigns.Sign(file: file, name: Self.makerName(profile), at: Date())
        let signs = ProposalSigns(maker: maker, client: record.signs?.client)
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

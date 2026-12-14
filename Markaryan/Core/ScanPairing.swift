import Foundation

// MARK: - Лидар и ИИ в паре
// Лидар точно знает место и размер детали, но вид угадывает по форме сетки: короб, шкаф у стены и колонна для него
// похожи. ИИ по кадру камеры видит, что это, но место и размер по картинке — примерные. В паре: находки лидара
// проецируются на кадры, которые уходят ИИ (рамка на картинке), и идут подсказками «L1 — короб, ширина 0,32 м…»;
// ИИ отвечает по номеру: «L1 — стояк в коробе», «L2 — шкаф (мебель)». Место и размер остаются от лидара, вид
// и название — от ИИ, если это то же тело (короб ↔ выступ, балка ↔ короб на потолке). Где лидар не уверен, ИИ с ним
// не согласен или видит мебель — короткий вопрос человеку прямо во время скана (`ScanQuestions`).
// Только Foundation — проверяется тестом (Tests/Scan).

/// Подсказка лидара на кадре для ИИ: номер «L1»…, чья находка, вид, размер словами и рамка на картинке кадра.
struct ScanLidarHint: Sendable, Equatable {
    var id: String
    /// `PlanFeature.id` находки лидара.
    var feature: UUID
    var kind: PlanFeature.Kind
    var size: String
    /// [x0, y0, x1, y1] в долях картинки для ИИ (0,0 — верхний левый угол).
    var box: [Double]
    /// Лидар сам не уверен («проверить»).
    var unsure: Bool
}

/// Что ИИ сказал о находке лидара.
struct ScanPairVerdict: Sendable, Equatable {
    enum Answer: Sendable, Equatable {
        /// Тот же вид.
        case same
        /// На самом деле это другое.
        case other(PlanFeature.Kind)
        /// Мебель, вещь или в рамке ничего нет.
        case rejected
    }

    var answer: Answer
    /// Название и заметка ИИ («Короб под стояк в углу»).
    var title: String?
    var note: String?
    var confidence: Double
}

enum ScanPairing {
    /// Рамка на кадре меньше этой доли картинки по стороне — слишком мелко, ИИ не разглядит.
    static let minSide = 0.04
    /// Другой вид того же тела ИИ меняет, только если уверен не меньше этого.
    static let adoptConfidence = 0.6
    /// Заметка к находке, которую ИИ счёл мебелью или пустым местом (ключ перевода).
    static let furnitureNote = "похоже на мебель — проверьте"

    // MARK: Находка → кадр

    /// Видимой должна быть хотя бы такая доля детали: длинная балка или карниз целиком в кадр не попадают.
    static let minShare = 0.35

    /// Рамка видимой части находки на картинке кадра для ИИ: [x0, y0, x1, y1] в долях и какая доля детали в кадре.
    /// Деталь — короб на плане от низа до верха (у арки — весь проём от пола); по его граням — точки через ~15 см:
    /// в кадре те, что перед камерой (дальше 10 см) и внутри картинки. nil — видно меньше `minShare` или слишком
    /// мелко. Находка — в координатах скана, как кадр (`floorY` — уровень пола).
    static func frameBox(_ f: PlanFeature, in frame: ScanKeyframe, floorY: Double, ceiling: Double) -> (box: [Double], share: Double)? {
        let m = frame.cameraToWorld
        guard m.count == 16, frame.fx > 0, frame.fy > 0, frame.imageWidth > 0, frame.imageHeight > 0,
              let rect = PlanFeatureShape.rect(f) else { return nil }
        let span = PlanFeatureShape.span(f, ceiling: max(ceiling, (f.bottom ?? 0) + (f.height ?? 0)))
        let low = f.kind == .arch ? 0 : span.bottom
        let high = max(span.top, low + 0.02)
        func steps(_ length: Double) -> Int { max(1, min(24, Int((length / 0.15).rounded(.up)))) }
        let nx = steps(rect.width), ny = steps(rect.depth), nh = steps(high - low)
        var total = 0, seen = 0
        var u0 = Double.infinity, u1 = -Double.infinity, v0 = Double.infinity, v1 = -Double.infinity
        for i in 0...nx {
            for j in 0...ny {
                for k in 0...nh where i == 0 || i == nx || j == 0 || j == ny || k == 0 || k == nh {
                    total += 1
                    let p = rect.center + rect.axisX * ((Double(i) / Double(nx) - 0.5) * rect.width)
                        + rect.axisY * ((Double(j) / Double(ny) - 0.5) * rect.depth)
                    let h = low + (high - low) * Double(k) / Double(nh)
                    let d = [p.x - m[12], floorY + h - m[13], p.y - m[14]]
                    // В осях камеры (ARKit: x — вправо по кадру датчика, y — вверх, смотрит в −z).
                    let x = m[0] * d[0] + m[1] * d[1] + m[2] * d[2]
                    let y = m[4] * d[0] + m[5] * d[1] + m[6] * d[2]
                    let z = m[8] * d[0] + m[9] * d[1] + m[10] * d[2]
                    guard z < -0.1 else { continue }
                    let px = frame.cx + x / -z * frame.fx
                    let py = frame.cy - y / -z * frame.fy
                    let q = imagePoint(sx: px / frame.imageWidth, sy: py / frame.imageHeight, turn: frame.turn)
                    guard q.u >= 0, q.u <= 1, q.v >= 0, q.v <= 1 else { continue }
                    seen += 1
                    u0 = min(u0, q.u); u1 = max(u1, q.u); v0 = min(v0, q.v); v1 = max(v1, q.v)
                }
            }
        }
        guard total > 0, seen > 0 else { return nil }
        let share = Double(seen) / Double(total)
        guard share >= minShare, u1 - u0 >= minSide, v1 - v0 >= minSide else { return nil }
        func r(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
        return ([r(u0), r(v0), r(u1), r(v1)], share)
    }

    /// Точка кадра датчика (доли) → точка картинки для ИИ — обратное к `ScanDetailsProjection.sensorPoint`.
    static func imagePoint(sx: Double, sy: Double, turn: Int) -> (u: Double, v: Double) {
        switch ((turn % 4) + 4) % 4 {
        case 1: return (1 - sy, sx)
        case 2: return (1 - sx, 1 - sy)
        case 3: return (sy, 1 - sx)
        default: return (sx, sy)
        }
    }

    /// Подсказки лидара по кадрам (ключ — id кадра): каждая находка — на одном‑двух кадрах, где она крупнее, целиком
    /// и ближе к середине; не больше `perFrame` на кадр и `most` разных находок. Сначала то, в чём лидар не уверен.
    /// Отметки и решения человека не подсказываются — их ИИ не перепроверяет.
    static func hints(_ features: [PlanFeature], frames: [ScanKeyframe], floorY: Double, ceiling: Double,
                      perFrame: Int = 6, most: Int = 30) -> [String: [ScanLidarHint]] {
        struct View { var frame: Int; var box: [Double]; var score: Double }
        var candidates: [(feature: PlanFeature, views: [View])] = []
        for f in features where f.source == .lidar && !f.confirmed {
            var views: [View] = []
            for (i, frame) in frames.enumerated() {
                guard let seen = frameBox(f, in: frame, floorY: floorY, ceiling: ceiling) else { continue }
                let b = seen.box
                let area = (b[2] - b[0]) * (b[3] - b[1])
                let middle = hypot((b[0] + b[2]) / 2 - 0.5, (b[1] + b[3]) / 2 - 0.5)
                // Крупнее (до четверти кадра), целиком, ближе к середине — лучше; почти на весь кадр — вплотную, хуже.
                let score = min(area, 0.25) * seen.share * (1 - min(0.7, middle)) * (area > 0.8 ? 0.3 : 1)
                views.append(View(frame: i, box: b, score: score))
            }
            guard !views.isEmpty else { continue }
            candidates.append((f, Array(views.sorted { $0.score > $1.score }.prefix(2))))
        }
        candidates.sort { a, b in
            if a.feature.needsCheck != b.feature.needsCheck { return a.feature.needsCheck }
            return (a.views.first?.score ?? 0) > (b.views.first?.score ?? 0)
        }
        var out: [String: [ScanLidarHint]] = [:]
        var next = 1
        for candidate in candidates where next <= most {
            let f = candidate.feature
            let hint = ScanLidarHint(id: "L\(next)", feature: f.id, kind: f.kind, size: size(f), box: [], unsure: f.needsCheck)
            var placed = false
            for view in candidate.views {
                let key = frames[view.frame].id
                guard out[key, default: []].count < perFrame else { continue }
                var copy = hint
                copy.box = view.box
                out[key, default: []].append(copy)
                placed = true
            }
            if placed { next += 1 }
        }
        return out
    }

    /// Размер находки словами для ИИ (запрос — по‑русски, метры с запятой): «ширина 0,32 м, глубина 0,28 м, высота 2,70 м».
    static func size(_ f: PlanFeature) -> String {
        func m(_ value: Double?) -> String? {
            guard let value, value.isFinite, value > 0.004 else { return nil }
            return String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") + " м"
        }
        let parts: [(String, Double?)]
        switch f.kind {
        case .beam, .crossbar, .ceilingBox, .ceilingLevel, .cornice:
            parts = [("длина", f.length ?? f.width), ("ширина", f.depth), ("опущена на", f.height)]
        case .arch:
            parts = [("ширина", f.width), ("подъём", f.height), ("пята на высоте", f.bottom)]
        case .slopedCeiling:
            parts = [("вдоль стены", f.width), ("заложение", f.depth), ("подъём", f.height), ("низ от пола", f.bottom)]
        case .step, .podium, .threshold:
            parts = [("ширина", f.width), ("глубина", f.depth), ("высота", f.height)]
        case .riser, .pipe:
            parts = [("ширина", f.width), ("высота", f.length ?? f.height)]
        default:
            parts = [("ширина", f.width ?? f.length), ("глубина", f.depth), ("высота", f.height), ("от пола", f.bottom)]
        }
        let text = parts.compactMap { name, value in m(value).map { name + " " + $0 } }.joined(separator: ", ")
        return String(text.prefix(80))
    }

    // MARK: Ответ ИИ → находки лидара

    /// Ответ ИИ → решения по находкам лидара (ключ — id находки) и находки ИИ без подсказки (их место — по рамке,
    /// `ScanDetailsProjection`). О находке ИИ написал дважды — решение по самой уверенной строке, остальные — отдельно.
    /// Сервер без подсказок (нет `rejected`) — решений нет, все находки — по рамке.
    static func verdicts(_ reply: ScanDetailsReply, hints: [String: [ScanLidarHint]]) -> (verdicts: [UUID: ScanPairVerdict], unpaired: [ScanDetailItem]) {
        guard let rejected = reply.rejected else { return ([:], reply.items) }
        var byID: [String: ScanLidarHint] = [:]
        for list in hints.values {
            for hint in list where byID[hint.id] == nil { byID[hint.id] = hint }
        }
        var best: [String: Int] = [:]
        for (i, item) in reply.items.enumerated() {
            guard let id = item.lidar, byID[id] != nil else { continue }
            if let j = best[id], reply.items[j].confidence >= item.confidence { continue }
            best[id] = i
        }
        var verdicts: [UUID: ScanPairVerdict] = [:]
        var unpaired: [ScanDetailItem] = []
        for (i, item) in reply.items.enumerated() {
            guard let id = item.lidar, let hint = byID[id], best[id] == i else {
                unpaired.append(item)
                continue
            }
            verdicts[hint.feature] = ScanPairVerdict(answer: item.kind == hint.kind ? .same : .other(item.kind), title: item.title,
                                                     note: item.note, confidence: item.confidence)
        }
        for id in rejected {
            guard let hint = byID[id], verdicts[hint.feature] == nil else { continue }
            verdicts[hint.feature] = ScanPairVerdict(answer: .rejected, title: nil, note: nil, confidence: 0.7)
        }
        return (verdicts, unpaired)
    }

    /// Тело, которое меряет лидар: у стены в рост, у стены низкое, под потолком, на полу, ниша, проём, скат.
    /// Внутри тела ИИ может поправить вид — размер лидара от этого не меняется.
    static func body(_ kind: PlanFeature.Kind) -> Int? {
        switch kind {
        case .box, .protrusion, .pilasterTrim: return 1
        case .ledge, .radiatorBox, .tileLedge, .windowSill, .radiator: return 2
        case .beam, .crossbar, .ceilingBox, .ceilingLevel, .cornice: return 3
        case .step, .podium, .threshold: return 4
        case .niche: return 5
        case .arch, .transom: return 6
        case .slopedCeiling: return 7
        default: return nil
        }
    }

    /// Как понимать ответ ИИ о находке лидара.
    enum Reading: Equatable {
        /// ИИ видит то же.
        case agree
        /// То же тело, другой вид (короб → выступ стены): вид — от ИИ, место и размер — от лидара.
        case adopt(PlanFeature.Kind)
        /// ИИ видит то, что внутри или на теле (стояк в коробе): вид лидара остаётся, название — от ИИ.
        case keep
        /// ИИ видит другое или не уверен — спросить человека.
        case disagree
        /// ИИ видит мебель или пустое место — спросить человека.
        case furniture
    }

    static func reading(_ lidar: PlanFeature.Kind, _ verdict: ScanPairVerdict) -> Reading {
        switch verdict.answer {
        case .same:
            return .agree
        case .rejected:
            return .furniture
        case .other(let kind):
            if [.riser, .pipe].contains(kind), [.box, .protrusion].contains(lidar) { return .keep }
            guard let a = body(lidar), a == body(kind), verdict.confidence >= adoptConfidence else { return .disagree }
            return .adopt(kind)
        }
    }

    /// Находки лидара с решениями ИИ: место и размер — всегда лидара. Согласен — уверенность выше, название ИИ;
    /// то же тело — вид ИИ; не согласен или мебель — «проверить» (и вопрос человеку). Подтверждённые человеком — как есть.
    static func applied(_ features: [PlanFeature], verdicts: [UUID: ScanPairVerdict]) -> [PlanFeature] {
        guard !verdicts.isEmpty else { return features }
        return features.map { f in
            guard f.source == .lidar, !f.confirmed, let verdict = verdicts[f.id] else { return f }
            return applied(f, verdict)
        }
    }

    static func applied(_ f: PlanFeature, _ verdict: ScanPairVerdict) -> PlanFeature {
        var out = f
        switch reading(f.kind, verdict) {
        case .agree:
            out.confidence = max(f.confidence, verdict.confidence)
            out.title = f.title ?? verdict.title
            out.note = f.note ?? verdict.note
        case .keep:
            out.title = f.title ?? verdict.title
            out.note = f.note ?? verdict.note
        case .adopt(let kind):
            out.kind = kind
            out.title = verdict.title ?? f.title
            out.note = f.note ?? verdict.note
            out.confidence = max(f.confidence, verdict.confidence)
        case .disagree:
            out.needsCheck = true
            out.note = f.note ?? verdict.title
        case .furniture:
            out.needsCheck = true
            out.note = furnitureNote
        }
        return out
    }

    /// Решения ИИ по находкам скана → те же детали готового плана: поиск по полной сетке после скана находит их заново,
    /// с новыми id. Та же деталь — место пересекается (с запасом 10 см) и вид тот же или того же тела; скаты — тот же скат.
    /// `live` — находки лидара, о которых решали (как их видел лидар), в тех же координатах, что и `found`.
    static func carried(_ verdicts: [UUID: ScanPairVerdict], from live: [PlanFeature], to found: [PlanFeature]) -> [UUID: ScanPairVerdict] {
        let judged = live.filter { verdicts[$0.id] != nil }
        guard !judged.isEmpty else { return [:] }
        var out: [UUID: ScanPairVerdict] = [:]
        for f in found where f.source == .lidar {
            guard let rect = PlanFeatureShape.rect(f) else { continue }
            var best: (verdict: ScanPairVerdict, distance: Double)?
            for old in judged {
                guard old.kind == f.kind || (body(old.kind) != nil && body(old.kind) == body(f.kind)),
                      let verdict = verdicts[old.id], let r = PlanFeatureShape.rect(old),
                      r.grown(by: 0.1).overlaps(rect.grown(by: 0.1)) else { continue }
                if old.kind == .slopedCeiling, f.kind == .slopedCeiling, !PlanFeatures.sameSlope(old, f) { continue }
                let distance = r.center.distance(to: rect.center)
                if distance < (best?.distance ?? .infinity) { best = (verdict, distance) }
            }
            if let best { out[f.id] = best.verdict }
        }
        return out
    }
}

// MARK: - Вопросы человеку во время скана

/// Вопрос о находке лидара: лидар не уверен, ИИ с ним не согласен или ИИ видит мебель. Показывается, пока находка
/// на камере (её подпись подсвечена); ответ — «Да», другой вид, «Нет» (убрать) или «Другое».
struct ScanQuestion: Identifiable, Equatable {
    enum Reason: Equatable {
        /// «Это арка?» — лидар не уверен.
        case unsure
        /// «Лидар: короб · ИИ: стояк» — видят разное.
        case disagree
        /// «Это короб? ИИ: похоже на мебель».
        case furniture
    }

    var feature: UUID
    var reason: Reason
    /// Вид по лидару.
    var kind: PlanFeature.Kind
    /// Вид по ИИ (при несогласии, если ИИ назвал вид из списка).
    var alternative: PlanFeature.Kind?
    /// Как назвал ИИ («Встроенный шкаф»).
    var aiTitle: String?
    var id: UUID { feature }
}

enum ScanQuestions {
    /// Между вопросами — не меньше стольких секунд; за комнату — не больше стольких вопросов.
    static let pause = 6.0
    static let most = 5
    /// Находка должна продержаться столько секунд: пока сетка растёт, «лидар не уверен» часто проходит само.
    static let settle = 8.0
    /// Вопрос без ответа закрывается сам через столько секунд (находка остаётся «проверить» на проверке скана).
    static let timeout = 14.0

    /// О чём спрашивать: от этого зависит смета (короба, балки, арки, ступени…), а не мелочи (розетки, плинтусы).
    /// Порядок — важность.
    static let important: [PlanFeature.Kind] = [.arch, .box, .protrusion, .beam, .crossbar, .ceilingBox, .ceilingLevel, .slopedCeiling,
                                                .niche, .step, .podium, .ledge, .radiatorBox, .riser, .radiator]

    /// Все вопросы по важности: мебель, несогласие, неуверенность лидара; внутри — по виду и от менее уверенных.
    /// `lidar` — находки лидара как есть (до решений ИИ); `decided` — то, что человек уже отметил, исправил или убрал.
    static func candidates(_ lidar: [PlanFeature], verdicts: [UUID: ScanPairVerdict], decided: Set<UUID>) -> [ScanQuestion] {
        var out: [(question: ScanQuestion, rank: Int, order: Int, confidence: Double)] = []
        for f in lidar where f.source == .lidar && !f.confirmed && !decided.contains(f.id) {
            guard let order = important.firstIndex(of: f.kind) else { continue }
            let question: ScanQuestion
            let rank: Int
            if let verdict = verdicts[f.id] {
                switch ScanPairing.reading(f.kind, verdict) {
                case .furniture:
                    question = ScanQuestion(feature: f.id, reason: .furniture, kind: f.kind)
                    rank = 0
                case .disagree:
                    var alternative: PlanFeature.Kind?
                    if case .other(let kind) = verdict.answer, kind != .other, kind != f.kind { alternative = kind }
                    question = ScanQuestion(feature: f.id, reason: .disagree, kind: f.kind, alternative: alternative, aiTitle: verdict.title)
                    rank = 1
                case .agree, .adopt, .keep:
                    // ИИ подтвердил, что это за деталь; размер, если надо, сверят на проверке скана.
                    continue
                }
            } else if f.needsCheck, f.note != ScanFeatureFinder.beyondReachNote {
                question = ScanQuestion(feature: f.id, reason: .unsure, kind: f.kind)
                rank = 2
            } else {
                continue
            }
            out.append((question, rank, order, f.confidence))
        }
        out.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if a.order != b.order { return a.order < b.order }
            return a.confidence < b.confidence
        }
        return out.map(\.question)
    }

    /// Следующий вопрос — только о том, что сейчас видно на камере (`visible`), ещё не спрошенном и продержавшемся
    /// `settle` секунд (`since` — когда находка появилась, `now` — сейчас, секунды скана).
    static func next(_ lidar: [PlanFeature], verdicts: [UUID: ScanPairVerdict], decided: Set<UUID>, visible: Set<UUID>,
                     asked: Set<UUID>, since: [UUID: Double], now: Double) -> ScanQuestion? {
        candidates(lidar, verdicts: verdicts, decided: decided).first { q in
            visible.contains(q.feature) && !asked.contains(q.feature) && now - (since[q.feature] ?? now) >= settle
        }
    }
}

import Foundation

// MARK: - «Участок»: слова экрана — итог сверху, расстояния, забор
// Ключи — русские, перевод и единицы подставляет приложение (`ParcelWords.app`), тесты — свои. Чистый Foundation.

struct ParcelWords {
    /// Перевод ключа.
    var tr: (String) -> String = { $0 }
    /// Длина словами: «2,4 м».
    var length: (Double) -> String = { ParcelWords.metres($0) + " м" }
    /// Площадь словами: «612 м²».
    var area: (Double) -> String = { ParcelRules.format($0) + " м²" }

    static func metres(_ value: Double) -> String {
        let tenth = (value * 10).rounded() / 10
        return ParcelRules.format(tenth, digits: tenth == tenth.rounded() ? 0 : 1)
    }

    func text(_ key: String, _ args: String...) -> String {
        var line = ParcelText(key)
        line.args = args
        return line.render(tr)
    }

    // MARK: Итог

    /// Одна строка о доме — самая крупная на экране.
    struct Headline: Equatable {
        enum Mood { case good, bad, plain }
        var text: String
        /// Пояснение под ней; пусто — добавить нечего.
        var note = ""
        var mood: Mood
        /// Дом стоит неудачно, но место на участке есть.
        var canMove = false
    }

    static func size(_ building: ParcelBuilding) -> String {
        let a = max(building.width, building.length), b = min(building.width, building.length)
        return metres(a) + "×" + metres(b)
    }

    /// `room` — поместится ли дом где‑нибудь ещё (считается отдельно: поиск места дольше чертежа); nil — ещё не знаем.
    func headline(_ parcel: CadastralParcel, room: Bool?) -> Headline {
        let verdict = ParcelRules.verdict(category: parcel.category, use: parcel.permittedUse)
        if verdict.answer == .no { return Headline(text: verdict.title.render(tr), note: verdict.detail.render(tr), mood: .bad) }
        guard let plan = parcel.layout else {
            return Headline(text: verdict.title.render(tr), note: tr("Отметьте границы — скажем, где поставить дом и сколько нужно забора."),
                            mood: verdict.answer == .yes ? .good : .plain)
        }
        guard let house = plan.buildings.first(where: { $0.kind == .house }) else {
            return Headline(text: text("Участок %@", area(plan.area)), note: tr("Поставьте дом — проверим расстояния до соседей и улицы."), mood: .plain)
        }
        let size = Self.size(house)
        let troubles = self.troubles(house, in: plan)
        if troubles.isEmpty {
            let share = plan.coverage, limit = plan.maxCoverage ?? ParcelRules.usualCoverage
            if share > limit {
                return Headline(text: text("Дом %@ встаёт, но застроено слишком много", size), note: coverage(plan), mood: .bad)
            }
            switch verdict.answer {
            case .yes: return Headline(text: text("Дом %@ поставить можно", size), note: tr("Расстояния до границ соблюдены."), mood: .good)
            default: return Headline(text: text("Дом %@ на участок встаёт", size), note: verdict.answer == .ask ? tr("Можно ли строить жильё — выберите категорию земли ниже.") : verdict.detail.render(tr), mood: .plain)
            }
        }
        if room == false {
            return Headline(text: text("Дом %@ не помещается", size), note: tr("Мешают расстояния до границ. Возьмите дом поменьше или узнайте местные правила."), mood: .bad)
        }
        return Headline(text: text("Дом %@ здесь поставить нельзя", size), note: troubles[0], mood: .bad, canMove: room == true)
    }

    /// «Застроено 18 % из 30 %».
    func coverage(_ plan: ParcelPlan) -> String {
        text("Застроено %@ % из %@ %", ParcelRules.percent(plan.coverage), ParcelRules.percent(plan.maxCoverage ?? ParcelRules.usualCoverage))
    }

    /// «Забор: 104 м».
    func fence(_ plan: ParcelPlan) -> String { text("Забор: %@", length(plan.perimeter.rounded())) }

    /// «Дом 12×10».
    func name(_ building: ParcelBuilding) -> String { tr(building.kind.title) + " " + Self.size(building) }

    /// Что сказать о постройке одной строкой: первая беда или «до ближайшей границы 3,4 м».
    func status(_ building: ParcelBuilding, in plan: ParcelPlan) -> (text: String, ok: Bool) {
        let troubles = self.troubles(building, in: plan)
        if let first = troubles.first {
            return (troubles.count > 1 ? first + " " + text("и ещё %@", String(troubles.count - 1)) : first, false)
        }
        guard let near = ParcelRules.gaps(building, in: plan).map(\.distance).min() else { return ("", true) }
        return (text("До ближайшей границы %@ — можно", length(near)), true)
    }

    /// «По выписке 612 м², на карте 598 м² — сходится»; nil — площади в выписке нет.
    func areas(_ plan: ParcelPlan, document: Double?) -> (text: String, ok: Bool)? {
        guard let document, document > 0, plan.area > 0 else { return nil }
        let ok = ParcelRules.areaMatches(document: document, drawn: plan.area)
        let key = plan.anchor != nil
            ? (ok ? "По выписке %@, на карте %@ — сходится" : "По выписке %@, на карте %@ — проверьте углы")
            : (ok ? "По выписке %@, на чертеже %@ — сходится" : "По выписке %@, на чертеже %@ — проверьте размеры")
        return (text(key, area(document), area(plan.area)), ok)
    }

    // MARK: Расстояния

    enum Direction { case left, right, up, down }

    /// С какой стороны чертежа граница: по направлению наружу.
    static func direction(_ side: Int, of plan: ParcelPlan) -> Direction {
        let polygon = plan.polygon
        guard polygon.indices.contains(side) else { return .up }
        let d = polygon[(side + 1) % polygon.count] - polygon[side]
        let out = GeoMath.signedArea(polygon) > 0 ? SIMD2(d.y, -d.x) : SIMD2(-d.y, d.x)
        if abs(out.x) > abs(out.y) { return out.x > 0 ? .right : .left }
        return out.y > 0 ? .up : .down
    }

    /// «До соседа слева 2,4 м, нужно 3 м». Две границы с одной стороны — с номерами углов.
    func gap(_ gap: ParcelGap, in plan: ParcelPlan) -> String {
        let direction = Self.direction(gap.side, of: plan)
        let key: String
        switch (gap.kind, direction) {
        case (.neighbor, .left): key = "До соседа слева %@, нужно %@"
        case (.neighbor, .right): key = "До соседа справа %@, нужно %@"
        case (.neighbor, .up): key = "До соседа сверху %@, нужно %@"
        case (.neighbor, .down): key = "До соседа снизу %@, нужно %@"
        case (.street, .left): key = "До улицы слева %@, нужно %@"
        case (.street, .right): key = "До улицы справа %@, нужно %@"
        case (.street, .up): key = "До улицы сверху %@, нужно %@"
        case (.street, .down): key = "До улицы снизу %@, нужно %@"
        case (.lane, .left): key = "До проезда слева %@, нужно %@"
        case (.lane, .right): key = "До проезда справа %@, нужно %@"
        case (.lane, .up): key = "До проезда сверху %@, нужно %@"
        case (.lane, .down): key = "До проезда снизу %@, нужно %@"
        }
        let line = text(key, length(gap.distance), length(gap.need))
        let twins = plan.corners.indices.filter { plan.side($0) == gap.kind && Self.direction($0, of: plan) == direction }
        return twins.count > 1 ? line + " " + text("(граница %@)", side(gap.side, of: plan)) : line
    }

    /// Имя стороны: «1–2».
    func side(_ index: Int, of plan: ParcelPlan) -> String { "\(index + 1)–\((index + 1) % max(plan.corners.count, 1) + 1)" }

    /// Что не так у постройки с границами — словами; пусто — всё хорошо.
    func troubles(_ building: ParcelBuilding, in plan: ParcelPlan) -> [String] {
        guard ParcelRules.isInside(building, plan) else { return [text("%@ выходит за границу участка", building.kind.title)] }
        return ParcelRules.gaps(building, in: plan).filter { !$0.ok }.sorted { $0.distance - $0.need < $1.distance - $1.need }.map { gap($0, in: plan) }
    }

    /// «Дом и туалет: 7 м, советуют 12 м».
    func clash(_ clash: ParcelClash) -> String {
        clash.need == 0 ? text("%@ и %@ налезают друг на друга", clash.first.title, clash.second.title)
            : text("%@ и %@: %@, советуют %@", clash.first.title, clash.second.title, length(clash.distance), length(clash.need))
    }

    func side(_ kind: ParcelSideKind) -> String {
        switch kind {
        case .neighbor: return tr("Сосед")
        case .street: return tr("Улица")
        case .lane: return tr("Проезд")
        }
    }

    // MARK: Углы и стороны

    func trouble(_ trouble: ParcelShape.Trouble) -> String {
        switch trouble {
        case .fewCorners(let left): return left == 1 ? tr("Поставьте ещё один угол") : text("Поставьте ещё углы: %@", String(left))
        case .crossed: return tr("Стороны пересеклись: проверьте порядок углов")
        case .tiny: return tr("Углы стоят слишком близко друг к другу")
        case .huge: return tr("Участок получился больше 100 гектаров — проверьте углы")
        }
    }

    func trouble(_ trouble: ParcelSides.Trouble, sides count: Int) -> String {
        func name(_ i: Int) -> String { "\(i + 1)–\((i + 1) % max(count, 1) + 1)" }
        switch trouble {
        case .empty(let i): return text("Впишите сторону %@", name(i))
        case .longSide(let i): return text("Сторона %@ длиннее всех остальных вместе — проверьте цифру", name(i))
        case .mismatch(let gap): return text("Размеры не сходятся на %@ — перемерьте диагональ или снимите отметку «прямой угол»", length(gap))
        case .crossed: return tr("С такими размерами стороны пересекаются — проверьте порядок сторон")
        }
    }

    /// Строка о прочитанной выписке: что нашли.
    func found(_ extract: ParcelExtract) -> String {
        extract.hasBorders ? text("Углов в выписке: %@", String(extract.points.count)) : tr("Таблицы углов на этих листах нет")
    }
}

import Foundation

// MARK: - Калькулятор голосом: спросили — услышали ответ, а не «открыла калькулятор»
// «Сколько бетона на дорожку десять на полтора?» — «1,5 куба при толщине 10 см». Чего не назвали и что меняет ответ — молчать про
// это нельзя: тогда ответа нет, и человек впишет размер сам. Только Foundation — Tests/RepairQuote.

enum CalculatorVoice {
    /// Размеры, без которых ответ всё равно честный: толщину и слои скажем вслух.
    private static let spoken: Set<String> = ["thickness", "layers", "coats"]

    /// Названное → поля калькулятора. Проёмы и двери не назвали — их нет: чужой пример ответ не портит.
    static func inputs(_ kind: CalculationKind, _ named: [String: String]) -> [String: String] {
        guard !named.isEmpty else { return [:] }
        var values = named
        for field in kind.sizeFields where field.allowsZero && values[field.id] == nil { values[field.id] = "0" }
        return values
    }

    /// Ответ словами; nil — не хватает размера, от которого он зависит.
    static func answer(_ kind: CalculationKind, named: [String: String]) -> String? {
        guard !named.isEmpty else { return nil }
        let values = whole(kind, named)
        guard let result = try? CalculationEngine.calculate(kind, values: values), let main = count(kind, result), missing(kind, named: named).isEmpty else { return nil }
        return say(kind, values, result, main)
    }

    /// Размеры, без которых ответ был бы выдумкой: не названное удвоили — ответ поехал.
    static func missing(_ kind: CalculationKind, named: [String: String]) -> [FieldSpec] {
        let values = whole(kind, named)
        guard let main = (try? CalculationEngine.calculate(kind, values: values)).flatMap({ count(kind, $0) }) else { return [] }
        return kind.sizeFields.filter { field in
            guard named[field.id] == nil, !field.allowsZero, !spoken.contains(field.id) else { return false }
            var other = values
            other[field.id] = CalculationEngine.inputText((CalculationEngine.parse(field.initial) ?? 1) * 2)
            guard let changed = (try? CalculationEngine.calculate(kind, values: other)).flatMap({ count(kind, $0) }) else { return true }
            return abs(changed.value - main.value) >= 1e-6
        }
    }

    /// Названное, а остальное — обычное.
    private static func whole(_ kind: CalculationKind, _ named: [String: String]) -> [String: String] {
        Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first }).merging(inputs(kind, named)) { _, new in new }
    }

    /// Калькулятор уже открыт и его числа — свои: «а если толщина пятнадцать?».
    static func answer(_ kind: CalculationKind, values: [String: String]) -> String? {
        guard let result = try? CalculationEngine.calculate(kind, values: values), let main = count(kind, result) else { return nil }
        return say(kind, values, result, main)
    }

    private static func say(_ kind: CalculationKind, _ values: [String: String], _ result: CalculationResult, _ main: (value: Double, words: String)) -> String {
        var text = main.words
        if let thick = values["thickness"].flatMap(CalculationEngine.parse), thick > 0 {
            text = ScreenText.fill("%1$@ при толщине %2$@", text, size(thick))
        } else if let field = kind.sizeFields.first(where: { ["layers", "coats"].contains($0.id) }), let layers = values[field.id].flatMap(CalculationEngine.parse), layers >= 1 {
            text = ScreenText.fill("%1$@, слоёв: %2$@", text, CalculationEngine.format(layers))
        }
        // «8 шт.» — точка уже есть.
        if !text.hasSuffix(".") { text += "." }
        if let extra = result.lines.first(where: { $0.label == "Бетон с запасом" }), extra.value > main.value + 1e-6 {
            text += " " + ScreenText.fill("С запасом — %@.", cubes(extra.value))
        } else if let reserve = values["reserve"].flatMap(CalculationEngine.parse), reserve > 0 {
            text += " " + ScreenText.fill("Запас %@ уже внутри.", CalculationEngine.format(reserve) + " %")
        }
        // Цену материала не вписали — сумма только за работу.
        if let total = result.total, total > 0 { text += " " + ScreenText.fill(result.cost == nil ? "Работа — примерно %@." : "Это примерно %@.", CalculationEngine.money(total)) }
        return text
    }

    /// Главное число: у бетона — сам объём, у остального — то, что везут.
    private static func count(_ kind: CalculationKind, _ result: CalculationResult) -> (value: Double, words: String)? {
        if let volume = result.lines.first(where: { $0.label == "Объём по геометрии" }) { return (volume.value, cubes(volume.value)) }
        guard let line = MaterialPile.main(kind, result), line.value > 0 else { return nil }
        let number = CalculationEngine.format((line.value * 100).rounded() / 100)
        if ScreenText.russian(), let noun = MaterialPile.noun(kind, Int(line.value.rounded())) { return (line.value, number + " " + noun) }
        return (line.value, number + " " + ScreenText.tr(line.unit))
    }

    /// «1,5 куба», «3 куба», «5 кубов»; на других языках — м³.
    static func cubes(_ value: Double) -> String {
        let shown = (value * 100).rounded() / 100, number = CalculationEngine.format(shown)
        guard ScreenText.russian() else { return number + " " + ScreenText.tr("м³") }
        guard shown.rounded() == shown else { return number + " куба" }
        let n = Int(shown), hundred = n % 100, ten = n % 10
        if (11...14).contains(hundred) { return number + " кубов" }
        return number + (ten == 1 ? " куб" : ((2...4).contains(ten) ? " куба" : " кубов"))
    }

    /// 100 мм говорят «10 см», 15 мм — «15 мм».
    private static func size(_ mm: Double) -> String {
        if mm >= 50, mm.truncatingRemainder(dividingBy: 10) == 0 { return CalculationEngine.format(mm / 10) + " " + ScreenText.tr("см") }
        return CalculationEngine.format(mm) + " " + ScreenText.tr("мм")
    }

    /// Сколько весят мешки: «420 кг» — чтобы понять, сколько рейсов на лифте. nil — калькулятор не про мешки.
    static func weight(_ kind: CalculationKind, _ values: [String: String], _ result: CalculationResult) -> Double? {
        guard let pile = MaterialPile.make(kind, result), pile.shape == .bag, let bag = values["package"].flatMap(CalculationEngine.parse), bag > 0 else { return nil }
        return Double(pile.count) * bag
    }

    /// Обычные толщины слоя, мм: нажал — и мешков стало меньше или больше.
    static func thicknesses(_ kind: CalculationKind) -> [Double] {
        switch kind {
        case .plaster: return [5, 10, 15, 20, 30]
        case .screed: return [30, 50, 70, 100]
        case .selfLeveling: return [3, 5, 10, 20]
        case .slab: return [100, 150, 200, 250, 300]
        case .insulation: return [50, 100, 150, 200]
        default: return []
        }
    }
}

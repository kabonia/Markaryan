import Foundation

// MARK: - Деньги словами: короткие суммы и «от … до …»
// Чистый Foundation (Tests/RepairQuote). Пробелы неразрывные: знак ₽ и «млн» не уезжают на другую строку.
// Точные рубли (`full`) — в строках сметы и файлах, короткие — в итогах и на плитках.

/// «От — обычно — до», ₽.
struct MoneyRange: Equatable, Hashable {
    var low: Double
    var typical: Double
    var high: Double

    init(low: Double, typical: Double, high: Double) {
        self.low = low
        self.typical = typical
        self.high = high
    }

    /// Точная сумма, без разброса (своя цена).
    init(exact value: Double) { self.init(low: value, typical: value, high: value) }

    static let zero = MoneyRange(exact: 0)

    static func + (a: MoneyRange, b: MoneyRange) -> MoneyRange {
        MoneyRange(low: a.low + b.low, typical: a.typical + b.typical, high: a.high + b.high)
    }

    /// До понятного шага: «от 320 000», а не «от 318 462». Край не уходит за обычную цену.
    func rounded(to step: Double) -> MoneyRange {
        guard step > 0 else { return self }
        func near(_ value: Double) -> Double { (value / step).rounded() * step }
        let middle = near(typical)
        return MoneyRange(low: min(near(low), middle), typical: middle, high: max(near(high), middle))
    }

    /// Шаг округления под размер суммы: тысяча у ванной, десять тысяч у квартиры.
    static func step(for value: Double) -> Double {
        switch abs(value) {
        case ..<100_000: return 1_000
        case ..<1_000_000: return 5_000
        case ..<10_000_000: return 10_000
        default: return 100_000
        }
    }

    /// Для экрана: края — понятным шагом, а обычная сумма — с той точностью, с какой её пишет `MoneyText.short`, чтобы расчёт и
    /// сохранённая смета показали одно число. `sum` — итог, по которому берут шаг.
    func shown(as sum: Double) -> MoneyRange {
        let step = Self.step(for: sum), ends = rounded(to: step), middle = rounded(to: abs(sum) < 1_000_000 ? 1_000 : step).typical
        return MoneyRange(low: min(ends.low, middle), typical: middle, high: max(ends.high, middle))
    }
}

enum MoneyText {
    static let space = "\u{00A0}"

    private static var sign: String { space + CalculationEngine.currencySymbol }

    /// В каком масштабе писать сумму: рубли, тысячи или миллионы.
    private enum Scale {
        case units, thousands, millions

        init(_ value: Double) {
            let v = abs(value)
            // 999 600 ₽ — уже «1 млн», а не «1 000 тыс.».
            self = v >= 999_500 ? .millions : (v >= 10_000 ? .thousands : .units)
        }

        /// Число в этом масштабе: миллионы — до сотых (от десяти — до десятых).
        func number(_ value: Double) -> String {
            switch self {
            case .units: return CalculationEngine.format(value.rounded())
            case .thousands: return CalculationEngine.format((value / 1_000).rounded())
            case .millions:
                let digits = abs(value) >= 9_995_000 ? 10.0 : 100.0
                return CalculationEngine.format((value / 1_000_000 * digits).rounded() / digits)
            }
        }

        /// «31,4 млн», «195–265 тыс.», «950».
        func text(_ number: String) -> String {
            switch self {
            case .units: return number
            case .thousands: return MoneyText.joined(String(format: PriceText.tr("%@ тыс."), number))
            case .millions: return MoneyText.joined(String(format: PriceText.tr("%@ млн"), number))
            }
        }
    }

    /// Обе суммы: у меньшей единица — только если она другая («910 тыс.» и «1,23 млн ₽», но «195» и «265 тыс. ₽»).
    private struct Pair {
        var low: String
        var high: String
        var sameUnit: Bool
        var isSingle: Bool { sameUnit && low == high }

        init(_ one: Double, _ two: Double, digits: Bool = false) {
            let a = min(one, two), b = max(one, two)
            var big = Scale(b)
            var small = a == 0 ? big : Scale(a)
            if digits && big == .thousands {
                big = .units
                small = .units
            }
            if small == .units && big == .thousands {
                // «от 9 500 до 12 000 ₽»; далеко друг от друга — «от 5 до 150 тыс. ₽».
                if abs(b) < 100_000 { big = .units } else if abs(a) >= 1_000 { small = .thousands }
            }
            sameUnit = small == big
            let number = small.number(a)
            // Рубли рядом с тысячами без знака прочли бы как тысячи: «от 500 ₽ до 150 тыс. ₽».
            low = sameUnit ? number : small.text(number) + (small == .units ? MoneyText.sign : "")
            high = big.number(b)
            unit = big
        }

        private var unit: Scale
        var highText: String { unit.text(high) + MoneyText.sign }
        var spanText: String { sameUnit ? unit.text(low + "–" + high) + MoneyText.sign : low + MoneyText.space + "–" + MoneyText.space + highText }
    }

    fileprivate static func joined(_ text: String) -> String { text.replacingOccurrences(of: " ", with: space) }

    /// «320 000 ₽» — до рубля.
    static func full(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return joined(CalculationEngine.format(value.rounded())) + sign
    }

    /// «31,4 млн ₽», «320 тыс. ₽», «9 500 ₽» — всегда одной строкой.
    static func short(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let scale = Scale(value)
        return scale.text(scale.number(value)) + sign
    }

    /// «195–265 тыс. ₽», «1,2–1,6 млн ₽», «910 тыс. – 1,23 млн ₽». Края совпали — одна сумма.
    static func span(_ low: Double, _ high: Double) -> String {
        guard low.isFinite, high.isFinite else { return "—" }
        let pair = Pair(low, high)
        return pair.isSingle ? pair.highText : pair.spanText
    }

    /// «от 28,3 до 35,8 млн ₽»; края совпали — «≈ 320 тыс. ₽».
    static func fromTo(_ low: Double, _ high: Double) -> String {
        guard low.isFinite, high.isFinite else { return "—" }
        let pair = Pair(low, high)
        guard !pair.isSingle else { return "≈" + space + pair.highText }
        return String(format: PriceText.tr("от %@ до %@"), pair.low, pair.highText)
    }

    /// Строка под обычной ценой — одно выражение на все сметы: «обычно от 28,3 до 35,8 млн ₽».
    static func usual(_ low: Double, _ high: Double) -> String {
        String(format: PriceText.tr("обычно %@"), fromTo(low, high))
    }

    /// Крупный итог: «от» и «до» экран пишет мелко, а суммы — отсюда: «320 000» и «430 000 ₽», «1,15» и «1,54 млн ₽».
    /// Края совпали — одна сумма: `low` пустая.
    static func headline(_ low: Double, _ high: Double) -> (low: String, high: String) {
        guard low.isFinite, high.isFinite else { return ("", "—") }
        let pair = Pair(low, high, digits: true)
        return (pair.isSingle ? "" : pair.low, pair.highText)
    }

    // MARK: Сумма из поля ввода

    /// «9 554,50», «120 тыс», «1,2 млн» → рубли; nil — числа не разобрать. «12,500» и «12.500» — двенадцать тысяч пятьсот: ровно
    /// три цифры после знака — это тысячи, копеек столько не бывает.
    static func input(_ text: String) -> Double? {
        let lower = text.lowercased()
        var factor = 1.0
        if ["млн", "милл", "mill", "百万"].contains(where: lower.contains) {
            factor = 1_000_000
        } else if ["тыс", "thous", "mil"].contains(where: lower.contains) || ["к", "k", "千"].contains(where: lower.trimmingCharacters(in: .whitespaces).hasSuffix) {
            factor = 1_000
        } else if lower.contains("万") {
            factor = 10_000
        }
        var digits = lower.filter { ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }
        while let last = digits.last, !last.isNumber { digits.removeLast() }
        guard digits.contains(where: \.isNumber) else { return nil }
        if factor == 1, Set(digits.filter { !$0.isNumber }).count == 1 {
            let parts = digits.split(whereSeparator: { !$0.isNumber })
            let isGrouped = parts.count > 1 && parts[0].count <= 3 && parts[0] != "0" && parts.dropFirst().allSatisfy { $0.count == 3 }
            if isGrouped { digits = parts.joined() }
        }
        guard let value = CalculationEngine.parse(digits).map({ $0 * factor }), value.isFinite, value < 1e12 else { return nil }
        return (value * 100).rounded() / 100
    }

    /// Сумма для поля ввода: «9554», «9554,5» — без пробелов, чтобы её было легко поправить; от десяти тысяч — с пробелами
    /// между тысячами, иначе «1200000» не прочесть. Ноль — пустое поле.
    static func field(_ value: Double) -> String {
        guard value.isFinite, abs(value) >= 0.005 else { return "" }
        let whole = value.rounded()
        guard abs(value - whole) < 0.005 else { return String(format: "%.2f", value).replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ",") }
        let digits = String(format: "%.0f", abs(whole))
        guard digits.count > 4 else { return (whole < 0 ? "-" : "") + digits }
        let grouped = digits.reversed().enumerated().map { ($0.offset > 0 && $0.offset % 3 == 0 ? "\u{00A0}" : "") + String($0.element) }.joined()
        return (whole < 0 ? "-" : "") + String(grouped.reversed())
    }
}

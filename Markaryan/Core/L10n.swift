import SwiftUI

// Перевод строк, которые компоненты получают как String (кнопки, карточки, подсказки): ищем в каталоге
// Localizable.xcstrings; нет перевода — показываем как есть. Язык — по настройке iPhone.
extension String {
    var tr: String { Bundle.main.localizedString(forKey: self, value: self, table: nil) }

    /// Единица после числа: «5 коробок», «47 точек»; на других языках — обычный перевод.
    func trUnit(_ count: Double) -> String { AppLanguage.isRussian ? UnitWords.after(count, self) : tr }
}

extension String {
    /// Перевод строки с числами внутри: «Плитка 600×600 мм — пол» ищется в каталоге как «Плитка {n}×{n} мм — пол», числа
    /// возвращаются на места по порядку.
    var trNumbers: String {
        let exact = tr
        guard exact == self, !AppLanguage.isRussian,
              let numbers = try? NSRegularExpression(pattern: "[0-9]+(?:[.,\u{00A0}\u{202F}][0-9]+)*") else { return exact }
        let whole = NSRange(startIndex..., in: self)
        let found = numbers.matches(in: self, range: whole).compactMap { Range($0.range, in: self).map { String(self[$0]) } }
        guard !found.isEmpty else { return exact }
        let key = numbers.stringByReplacingMatches(in: self, range: whole, withTemplate: "{n}")
        let pieces = key.tr.components(separatedBy: "{n}")
        guard key.tr != key, pieces.count == found.count + 1 else { return exact }
        return zip(pieces, found).map { $0 + $1 }.joined() + (pieces.last ?? "")
    }

    /// Отделка своим цветом: в «Краска: My color» переводится слово, а своё название остаётся.
    var trFinish: String {
        let whole = tr
        guard whole == self, let mark = range(of: ": ") else { return whole }
        let kind = String(self[..<mark.lowerBound])
        return ["Краска", "Потолок"].contains(kind) ? kind.tr + ": " + String(self[mark.upperBound...]).tr : whole
    }
}

extension Substring {
    var tr: String { String(self).tr }
}

extension LocalizedStringKey {
    var tr: LocalizedStringKey { self }
}

extension AttributedString {
    var tr: AttributedString { self }
}

enum AppLanguage {
    /// Язык интерфейса, который выбрала система для приложения (ru, en, es, zh-Hans…).
    static var code: String { Bundle.main.preferredLocalizations.first ?? "ru" }
    static var isRussian: Bool { code.hasPrefix("ru") }
    /// Язык чисел на экране.
    static var numbers: Locale { isRussian ? Locale(identifier: "ru_RU") : .current }
}

/// Числа на экране. Форматтер дорог в создании, а подписи рисунков пересчитываются на каждом кадре: на каждый вид числа он один.
enum NumberText {
    private static let kept = NSCache<NSString, NumberFormatter>()

    static func string(_ value: Double, min: Int, max: Int, grouping: Bool? = nil, locale: Locale) -> String {
        let key = "\(locale.identifier) \(min) \(max) \(grouping.map(String.init) ?? "")" as NSString
        let formatter = kept.object(forKey: key) ?? {
            let made = NumberFormatter()
            made.locale = locale
            if let grouping {
                made.numberStyle = .decimal
                made.usesGroupingSeparator = grouping
            }
            made.minimumFractionDigits = min
            made.maximumFractionDigits = max
            kept.setObject(made, forKey: key)
            return made
        }()
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

/// Единицы измерения: метрические или американские (футы, дюймы, кв. футы). По умолчанию — как в стране iPhone,
/// человек может переключить («м / ft»); выбор хранится в UserDefaults.
enum Units {
    static let key = "units.imperial"
    static var imperial: Bool {
        get {
            if UserDefaults.standard.object(forKey: key) != nil { return UserDefaults.standard.bool(forKey: key) }
            return Locale.current.measurementSystem == .us
        }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private static func number(_ value: Double, digits: Int) -> String {
        NumberText.string(value, min: digits, max: digits, locale: AppLanguage.numbers)
    }

    // MARK: Крупное число, единица — в подписи: «18,4», ниже «площадь, м²»

    /// В футах единица остаётся при числе: «198 sq ft», «8′ 10″».
    static func number(area squareMeters: Double) -> String { imperial ? area(squareMeters) : number(squareMeters, digits: 1) }
    static func number(length meters: Double) -> String { imperial ? length(meters) : number(meters, digits: 2) }
    /// «площадь, м²»; `title` — русский ключ.
    static func areaUnitTitle(_ title: String) -> String { imperial ? title.tr : title.tr + ", " + "м²".tr }
    static func lengthUnitTitle(_ title: String) -> String { imperial ? title.tr : title.tr + ", " + "м".tr }

    /// Длина: «8,00 м» или «26′ 3″» (до дюйма; меньше фута — «5 ½″»).
    static func length(_ meters: Double, digits: Int = 2) -> String {
        // NaN, бесконечность и огромные длины (ввод «99999999999999999999′») — метрами: Int() на них падает.
        guard imperial, meters.isFinite, abs(meters) < 1e6 else { return "\(number(meters, digits: digits)) " + "м".tr }
        let totalInches = (meters / 0.0254 * 2).rounded() / 2   // до ½ дюйма
        let feet = Int(totalInches / 12)
        let inches = totalInches - Double(feet) * 12
        let inchText = inches.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(inches))" : "\(Int(inches)) ½"
        return feet > 0 ? "\(feet)′ \(inchText)″" : "\(inchText)″"
    }

    /// Погрешность: «±2 см» или «±¾″».
    static func tolerance(_ meters: Double) -> String {
        guard imperial else { return "±\(number(meters * 100, digits: 0)) " + "см".tr }
        return "±\(number(meters / 0.0254, digits: 1))″"
    }

    /// Площадь: «64,0 м²» или «689 sq ft».
    static func area(_ squareMeters: Double, digits: Int = 1) -> String {
        guard imperial else { return "\(number(squareMeters, digits: digits)) " + "м²".tr }
        return "\(number(squareMeters * 10.7639, digits: 0)) sq ft"
    }

    /// Объём: «15,7 м³» или «20.5 yd³».
    static func volume(_ cubicMeters: Double) -> String {
        guard imperial else { return "\(number(cubicMeters, digits: cubicMeters < 10 ? 2 : 1)) " + "м³".tr }
        return "\(number(cubicMeters * 1.30795, digits: 1)) yd³"
    }

    /// Масса сыпучего: «25,1 т» или «27.7 tons» (короткие американские тонны).
    static func weight(_ tonnes: Double) -> String {
        guard imperial else { return "\(number(tonnes, digits: 1)) " + "т".tr }
        return "\(number(tonnes * 1.10231, digits: 1)) tons"
    }

    /// Разница с рулеткой: «+0,4 см» или «+0.2″».
    static func delta(cm: Double) -> String {
        let sign = cm >= 0 ? "+" : "−"
        guard imperial else { return "\(sign)\(number(abs(cm), digits: 1)) " + "см".tr }
        return "\(sign)\(number(abs(cm) / 2.54, digits: 2))″"
    }

    /// Длина погонная для сметы: «36,0 м» или «118 ft».
    static func run(_ meters: Double) -> String {
        guard imperial else { return "\(number(meters, digits: 1)) " + "м".tr }
        return "\(number(meters / 0.3048, digits: 0)) ft"
    }
}

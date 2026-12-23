import Foundation

// MARK: - Приёмка в мм: вид проверки, допуск по СП 71.13330.2017, отклонение, ввод и вид чисел в мм или дюймах.
// Чистый Foundation (Tests/Acceptance). «В норме» на сервере каталога считается так же: |отклонение| ≤ допуск,
// по числам, округлённым как в теле запроса. Наружу (в рейтинг подрядчика) уходят только числа: kind, deviationMm,
// toleranceMm, для вертикали и горизонтали — lengthM; без фото, адресов и имён.

/// Что меряли. rawValue — `kind` для сервера (до 40 знаков).
enum AcceptanceMeasureKind: String, CaseIterable, Codable, Identifiable {
    case flatnessWallPaint = "flatness_wall_paint"
    case flatnessWallTile = "flatness_wall_tile"
    case flatnessFloorLaminate = "flatness_floor_laminate"
    case flatnessFloorTile = "flatness_floor_tile"
    case flatnessCeiling = "flatness_ceiling"
    case verticalWall = "vertical_wall"
    case slopeFloor = "slope_floor"
    case horizontalCeiling = "horizontal_ceiling"
    case tileJoint = "tile_joint"
    case tileLippage = "tile_lippage"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flatnessWallPaint: return "Ровность стены под покраску / обои"
        case .flatnessWallTile: return "Ровность стены под плитку"
        case .flatnessFloorLaminate: return "Ровность пола под ламинат, паркет"
        case .flatnessFloorTile: return "Ровность пола под плитку"
        case .flatnessCeiling: return "Ровность потолка"
        case .verticalWall: return "Вертикаль стены"
        case .slopeFloor: return "Горизонталь пола"
        case .horizontalCeiling: return "Горизонталь потолка"
        case .tileJoint: return "Отклонение ширины шва плитки"
        case .tileLippage: return "Уступ между плитками"
        }
    }

    /// Допуск, мм (для вертикали и горизонтали — мм на 1 м).
    var toleranceMm: Double {
        switch self {
        case .flatnessWallPaint, .flatnessFloorLaminate, .flatnessCeiling: return 2
        case .flatnessWallTile: return 3
        case .flatnessFloorTile: return 4
        case .verticalWall, .horizontalCeiling: return 1
        case .slopeFloor: return 2
        case .tileJoint: return 0.5
        case .tileLippage: return 1
        }
    }

    /// Отклонение считается на 1 м длины (вертикаль, горизонталь), а не просветом.
    var perMeter: Bool { self == .verticalWall || self == .slopeFloor || self == .horizontalCeiling }

    /// Чем мерить вручную.
    var tool: String {
        switch self {
        case .verticalWall, .slopeFloor, .horizontalCeiling: return "уровень или лазерный нивелир"
        case .tileJoint: return "щуп или штангенциркуль"
        case .tileLippage: return "линейка и щуп"
        default: return "2‑метровое правило и щуп"
        }
    }

    /// Подпись допуска. Номера таблиц не пишем: точные значения — в действующей редакции СП и в договоре.
    var norm: String {
        switch self {
        case .flatnessWallPaint: return "ориентир по СП 71.13330.2017: стена под покраску или обои — неровности до 2 мм на 2 м"
        case .flatnessWallTile: return "ориентир по СП 71.13330.2017: основание под плитку — неровности до 3 мм на 2 м"
        case .flatnessFloorLaminate: return "ориентир по СП 71.13330.2017: просвет под 2‑метровой рейкой до 2 мм (ламинат, паркет, линолеум)"
        case .flatnessFloorTile: return "ориентир по СП 71.13330.2017: просвет под 2‑метровой рейкой до 4 мм (плитка)"
        case .flatnessCeiling: return "ориентир по СП 71.13330.2017: неровности потолка до 2 мм на 2 м"
        case .verticalWall: return "ориентир по СП 71.13330.2017: отклонение от вертикали до 1 мм на 1 м"
        case .slopeFloor: return "ориентир по СП 71.13330.2017: отклонение от горизонтали до 2 мм на 1 м"
        case .horizontalCeiling: return "ориентир по СП 71.13330.2017: отклонение от горизонтали до 1 мм на 1 м"
        case .tileJoint: return "ориентир по СП 71.13330.2017: отклонение ширины шва до ±0,5 мм"
        case .tileLippage: return "ориентир по СП 71.13330.2017: уступ между соседними плитками до 1 мм"
        }
    }

    /// Одна строка справки под допусками.
    static let normNote = "Точные допуски смотрите в действующей редакции СП и в договоре."

    /// Ровность по поверхности замера лидаром (rawValue `SurfaceKind`).
    static func flatness(surface: String) -> AcceptanceMeasureKind? {
        switch surface {
        case "wallPaint": return .flatnessWallPaint
        case "wallTile": return .flatnessWallTile
        case "floorLaminate": return .flatnessFloorLaminate
        case "floorTile": return .flatnessFloorTile
        case "ceiling": return .flatnessCeiling
        default: return nil
        }
    }

    /// Вертикаль или горизонталь для той же поверхности.
    static func slope(surface: String) -> AcceptanceMeasureKind? {
        switch surface {
        case "wallPaint", "wallTile": return .verticalWall
        case "floorLaminate", "floorTile": return .slopeFloor
        case "ceiling": return .horizontalCeiling
        default: return nil
        }
    }
}

/// Пункт для сервера: замер с отклонением и допуском или замечание (`kind == "defect"`).
struct AcceptanceItem: Equatable {
    var kind: String
    var deviationMm: Double?
    var toleranceMm: Double?

    static let defectKind = "defect"
    /// Не больше пунктов за один запрос (лимит тела /review).
    static let maxPerRequest = 200

    /// Как решает сервер: замечание — не в норме; замер известного вида — |отклонение| ≤ допуск; иначе пункт не считается
    /// (неизвестный вид сервер тоже не считает).
    var ok: Bool? {
        if kind == Self.defectKind { return false }
        guard AcceptanceMeasureKind(rawValue: kind) != nil,
              let deviationMm, let toleranceMm, toleranceMm > 0, deviationMm.isFinite else { return nil }
        return AcceptanceMeasure.ok(deviationMm: deviationMm, toleranceMm: toleranceMm)
    }

    /// Тело для JSON: числа до 0,1 мм (до 0,01 мм для значений меньше 1 мм). Вертикаль и горизонталь уже пересчитаны
    /// на 1 м — так и пишем `lengthM: 1`: сервер считает их допуск как мм/м × lengthM, а без длины пункт не засчитывает.
    var json: [String: Any] {
        var out: [String: Any] = ["kind": String(kind.prefix(40))]
        if let deviationMm { out["deviationMm"] = AcceptanceMeasure.round(deviationMm) }
        if let toleranceMm { out["toleranceMm"] = AcceptanceMeasure.round(toleranceMm) }
        if AcceptanceMeasureKind(rawValue: kind)?.perMeter == true { out["lengthM"] = 1.0 }
        return out
    }
}

enum AcceptanceMeasure {
    static let mmPerInch = 25.4
    static let mmPerFootPerMmPerMeter = 0.3048   // мм/м → мм/фут

    /// Сервер сравнивает числа, уже округлённые в `json`, — здесь так же, иначе 2,03 мм при допуске 2 мм
    /// было бы «отклонением» в акте и «в норме» в рейтинге.
    static func ok(deviationMm: Double, toleranceMm: Double) -> Bool { abs(Self.round(deviationMm)) <= Self.round(toleranceMm) + 1e-9 }

    static func round(_ mm: Double) -> Double {
        let step = abs(mm) < 1 ? 100.0 : 10.0
        return (mm * step).rounded() / step
    }

    /// Пункты, которые уйдут: только те, что сервер посчитает, не больше лимита. Одни и те же — для «Что уйдёт»,
    /// чисел на кнопке и тела запроса.
    static func sendable(_ items: [AcceptanceItem]) -> [AcceptanceItem] {
        Array(items.filter { $0.ok != nil }.prefix(AcceptanceItem.maxPerRequest))
    }

    static func payload(_ items: [AcceptanceItem]) -> [[String: Any]] { sendable(items).map(\.json) }

    // MARK: Вид чисел и ввод

    /// «2,5 мм», «1 мм/м» или «0.079″», «0.012″/ft». Показываем то же округлённое число, что уходит на сервер.
    /// Дюймы — с тремя знаками (с четырьмя меньше 0,05″): допуск, введённый так, как он показан, остаётся в норме.
    /// Разделитель и группировка — по языку, как у Units.length.
    static func format(mm: Double, perMeter: Bool = false, imperial: Bool, locale: Locale,
                       mmLabel: String = "мм", perMeterLabel: String = "мм/м") -> String {
        let shown = Self.round(mm)
        if imperial {
            let inches = (perMeter ? shown * mmPerFootPerMmPerMeter : shown) / mmPerInch
            return number(inches, digits: abs(inches) < 0.05 ? 4 : 3, minDigits: 2, locale: locale) + "″" + (perMeter ? "/ft" : "")
        }
        let digits = shown == shown.rounded() ? 0 : (abs(shown) < 1 ? 2 : 1)
        return number(shown, digits: digits, locale: locale) + " " + (perMeter ? perMeterLabel : mmLabel)
    }

    /// Ввод человека («2,5», «0.1», «-3») в мм; в дюймах — если включены футы.
    static func parse(_ text: String, perMeter: Bool = false, imperial: Bool) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "″", with: "").replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: " ", with: "")
        guard let value = Double(cleaned), value.isFinite, abs(value) < 10_000 else { return nil }
        guard imperial else { return value }
        let mm = value * mmPerInch
        return perMeter ? mm / mmPerFootPerMmPerMeter : mm
    }

    static func number(_ value: Double, digits: Int, minDigits: Int? = nil, locale: Locale) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = locale
        f.minimumFractionDigits = min(minDigits ?? digits, digits)
        f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }
}

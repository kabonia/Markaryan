import Foundation

// MARK: - Названия разделов и наборов чертежей: сначала обычное слово, код — вторым
// Марки разделов (АР, ЭОМ, ВК, ОВ), DXF и IFC нужны проектировщику; хозяину и мастеру — «Электрика», «Вода и
// канализация», «Чертёж для проектировщика». На самих листах марки и надписи — по стандарту, как были.

/// Раздел чертежей. `rawValue` — ключ раздела листа (`DSheet.section`).
enum DrawingSection: String, CaseIterable, Identifiable {
    case architecture = "AR", electric = "EOM", water = "VK", heating = "OV"

    var id: String { rawValue }

    /// Обычное название (ключ каталога строк).
    var name: String {
        switch self {
        case .architecture: return "Планы и отделка"
        case .electric: return "Электрика"
        case .water: return "Вода и канализация"
        case .heating: return "Отопление и вентиляция"
        }
    }

    var symbol: String {
        switch self {
        case .architecture: return "square.split.bottomrightquarter"
        case .electric: return "bolt.fill"
        case .water: return "drop.fill"
        case .heating: return "thermometer.medium"
        }
    }

    /// «Электрика · ЭОМ»: код — как в штампе листов этого стандарта (РФ — ЭОМ, США — E, Китай — 电施).
    func label(_ std: DrawingStandard) -> String { ScreenText.tr(name) + " · " + std.sectionCode(rawValue) }

    /// «Чертежи сетей»: проводка, трубы, отопление — без планов отделки.
    static let networks: Set<String> = [electric.rawValue, water.rawValue, heating.rawValue]
}

extension DrawingAudience {
    /// Разделы, которые есть в наборе: у электрика — одна электрика, а не все четыре.
    var sections: Set<DrawingSection> {
        switch self {
        case .full, .cad, .foreman: return Set(DrawingSection.allCases)
        case .electrician: return [.electric]
        case .plumber: return [.water]
        case .hvac: return [.heating]
        case .client, .tiler, .furniture, .permit: return [.architecture]
        }
    }

    /// Что внутри набора — строкой под выбором (ключ каталога строк).
    var detail: String {
        switch self {
        case .full: return "Все листы: планы, разрезы, отделка, электрика, вода и отопление"
        case .client: return "Дизайн‑проект: планы, мебель, полы, потолки, отделка и фасады"
        case .foreman: return "Для стройки: обмер, монтаж, плитка, отделка, электрика, вода и отопление"
        case .electrician: return "Только электрика: розетки, свет и щиток"
        case .plumber: return "Только вода и канализация"
        case .hvac: return "Только отопление и вентиляция"
        case .tiler: return "Раскладка плитки, полы, развёртки стен и отделка"
        case .furniture: return "Кухня и ниши: мебель с развёртками стен"
        case .permit: return "Перепланировка: обмер, что сносим и строим, план и разрез"
        case .cad: return "Все листы и файлы для программ: чертёж DXF и модель IFC"
        }
    }

    /// Оговорка под набором (ключ каталога строк): «Для согласования» выглядит официальным проектом, но это заготовка.
    var warning: String? {
        self == .permit ? "Заготовка для проектной организации, не официальный проект" : nil
    }

    /// Короткая подпись набора в имени файла: «Чертежи — Дом в соснах — электрику.pdf». Пусто — полный комплект.
    /// Дизайн‑проект уходит и заказчику, и близкому: в имени — что внутри, а не кому.
    var fileSuffix: String {
        switch self {
        case .full: return ""
        case .client: return "дизайн‑проект"
        case .foreman: return "мастеру"
        case .electrician: return "электрику"
        case .plumber: return "сантехнику"
        case .hvac: return "отопление и вентиляция"
        case .tiler: return "плиточнику"
        case .furniture: return "мебельщику"
        case .permit: return "для согласования"
        case .cad: return "архитектору"
        }
    }
}

/// В наборе нет ни одного листа: сантехнику нечего отдать, пока на плане нет сантехники. Пустой PDF не пишем — говорим,
/// что сделать.
struct DrawingEmptySet: LocalizedError, Equatable {
    let audience: DrawingAudience

    /// Уже переведено.
    var errorDescription: String? {
        ScreenText.tr(audience == .full ? "В наборе нет ни одного листа. Включите разделы или выберите другую комнату."
                      : "Здесь нет листов для этого мастера. Выберите все комнаты или другого получателя.")
    }
}

import Foundation

// MARK: - Забытые работы с ценой: «чего нет в проекте» и «что забыли вписать»
// Название работы (от проверки сметы или от ИИ) → сколько она примерно стоит при объёмах этой же сметы. Цены — «Прайс работ» с
// поправкой на город. Не узнали работу или объёма не из чего взять — цены нет: так и скажем, а не придумаем. Tests/PaperMarks.

/// Объёмы, которые уже есть в смете: по ним считаем забытое.
struct WorkVolumes: Equatable {
    /// Площадь пола, стен, плитки, ламината и покраски, м²; 0 — в смете не нашли.
    var floor = 0.0, walls = 0.0, tile = 0.0, laminate = 0.0, paint = 0.0
    var hasDemolition = false

    /// Вид работы по корню названия. Без вида — то, что делают на той же площади: затирка плитки — не ещё одна плитка.
    private static let roots: [(kind: String, pattern: String)] = [
        ("", "затирк|фуг|подложк|грунт|праймер|гидроизол|плинтус|порож|шлифов|циклев|(^|[^а-я])(лак|кле[йя])"),
        ("tile", "плитк|керамогранит"), ("laminate", "ламинат|паркет|кварцвинил|линолеум"), ("screed", "стяжк"), ("leveling", "наливн"),
        ("plaster", "штукатур"), ("putty", "шпакл|шпатл"), ("paint", "окраск|покраск"), ("paper", "обо[иея]"),
    ]

    init(_ lines: [(name: String, unit: String, quantity: Double)]) {
        var sums: [String: Double] = [:]
        for line in lines where line.quantity > 0 {
            let n = SmetaMatch.normalize(line.name)
            func has(_ pattern: String) -> Bool { SmetaMatch.has(n, pattern) }
            if has("демонтаж|разборк|снятие|сбивк") { hasDemolition = true; continue }
            guard SmetaMatch.has(line.unit.lowercased(), "[мm][2²]|кв|sq|平|㎡") else { continue }
            // Строка — одна работа, по первому корню; «под покраску» — для чего она, а не что: иначе те же стены сложились бы дважды.
            let work = n.replacingOccurrences(of: "(^|[^а-я])под [а-я]+", with: " ", options: .regularExpression)
            let found = Self.roots.compactMap { root in work.range(of: root.pattern, options: .regularExpression).map { (root.kind, $0.lowerBound) } }
            guard var kind = found.min(by: { $0.1 < $1.1 })?.0, !kind.isEmpty else { continue }
            if ["plaster", "putty", "paint"].contains(kind), has("потол") && !has("стен") || kind == "paint" && has("обо[иея]") { continue }
            // Обои под покраску: потом их красят — это те же стены.
            if kind == "paper", has("под (п?окраск)") { kind = "painted paper" }
            sums[kind, default: 0] += line.quantity
        }
        func sum(_ kind: String) -> Double { sums[kind] ?? 0 }
        (tile, laminate, paint) = (sum("tile"), sum("laminate"), sum("paint"))
        // Комнаты посчитаны отдельными строками — складываем; одна и та же стена в шпаклёвке и штукатурке — берём самую большую работу.
        floor = max(sum("screed"), sum("leveling"), laminate)
        walls = max(sum("plaster"), sum("putty"), max(paint, sum("painted paper")) + sum("paper"))
    }

    /// Пол не назван, но есть стены: у обычной комнаты стен втрое больше.
    var area: Double { floor > 0 ? floor : walls > 0 ? walls / 3 : tile }
}

enum ForgottenWorks {
    struct Priced: Identifiable, Equatable {
        /// Как назвали: русский ключ проверки или слова ИИ.
        let title: String
        /// ₽; nil — не посчитать.
        let sum: Double?
        var id: String { title }
    }

    /// Чем считать: слова в названии → цена. Порядок важен: «вывоз мусора после демонтажа» — вывоз.
    /// `tier`, `materials` — уровень ремонта и поправка материалов на город: суммы те же, что в смете комнат.
    static func price(_ title: String, volumes v: WorkVolumes, tier: WorkTier = .standard, factor: Double = 1, materials: Double = 1,
                      overrides: [String: WorkPriceOverride] = [:]) -> Double? {
        let n = SmetaMatch.normalize(title)
        func has(_ pattern: String) -> Bool { SmetaMatch.has(n, pattern) }
        func rate(_ code: String, _ quantity: Double) -> Double? {
            guard quantity > 0 else { return nil }
            let line = WorkPricer(tier: tier, laborFactor: factor, materialsFactor: materials, overrides: overrides)
                .line(WorkQuantity(code: code, quantity: quantity), id: code, roomID: StudioEstimate.objectRoomID, room: "")
            return line?.total
        }
        let side = (v.area > 0 ? v.area : 0).squareRoot() * 4.4
        let cover = v.area > 0 ? v.area * 90 : nil
        let sum: Double?
        if has("^(защит|укрыв|пл[её]нк)") { sum = cover
        } else if has("мусор|вывоз|контейнер|отход") {
            // Мешков: после демонтажа — около двух с половиной на метр пола, без него — меньше одного.
            guard v.area > 0 else { return nil }
            let bags = (v.area * (v.hasDemolition ? 2.5 : 0.8)).rounded(.up)
            sum = [rate("log.bags", bags), rate(bags > 70 ? "log.container" : "log.gazelle", (bags / (bags > 70 ? 160 : 35)).rounded(.up))].compactMap { $0 }.reduce(0, +)
        } else if has("уборк|клининг") { sum = rate("log.cleaning", v.area)
        } else if has("гидроизол") { sum = rate("rough.waterproofing", v.tile > 0 ? min(max(v.tile * 0.35, 4), 14) : 0)
        } else if has("грунт") { sum = rate("rough.primer", v.walls > 0 ? v.walls * 2 : v.area * 5)
        } else if has("шпакл|шпатл") { sum = rate("finish.putty.paint", v.paint > 0 ? v.paint : v.walls)
        } else if has("затирк|фуг") { sum = v.tile > 0 ? v.tile * 180 : nil
        } else if has("подложк") { sum = v.laminate > 0 ? v.laminate * 150 : nil
        } else if has("демпфер") { sum = side > 0 ? side * 40 : nil
        // Порожков пять–семь штук: сколько они стоят, по площади не узнать.
        } else if has("порож") && !has("плинтус") { sum = nil
        } else if has("плинтус") { sum = rate("finish.skirting", side)
        } else if has("(^|[^а-я])щит|электрощит|автомат|(^|[^а-я])узо([^а-я]|$)") { sum = rate("el.panel", 1)
        } else if has("стяжк") { sum = rate("rough.screed.semidry", v.area)
        } else if has("наливн|выравнив.* пол") { sum = rate("rough.selfLeveling", v.area)
        } else if has("штукатур") { sum = rate("rough.plaster.gypsum", v.walls > 0 ? v.walls : v.area * 2.7)
        } else if has("демонтаж") && has("плитк") { sum = rate("demo.tile", v.tile)
        } else if has("демонтаж") { sum = rate("demo.laminate", v.area)
        } else if has("защит|укрыв|пл[её]нк") { sum = cover
        } else if has("подъем|подъём|разгрузк|доставк") { sum = v.area > 0 ? rate("log.lift", v.area * 0.12).map { $0 + 4_000 } : nil
        } else if has("расходник|расходн.* матер|крепеж|крепёж") { sum = v.area > 0 ? v.area * 250 : nil
        } else { sum = nil }
        return sum.flatMap { $0 >= 300 ? ($0 / 100).rounded() * 100 : nil }
    }

    /// `works` — виды работ по‑русски в том же порядке: название бывает на другом языке.
    static func list(_ titles: [String], works: [String] = [], volumes: WorkVolumes, tier: WorkTier = .standard, factor: Double = 1, materials: Double = 1,
                     overrides: [String: WorkPriceOverride] = [:]) -> [Priced] {
        var seen = Set<String>()
        return titles.enumerated().filter { seen.insert($0.element.lowercased()).inserted }.map { index, title in
            let named = works.indices.contains(index) ? title + " " + works[index] : title
            return Priced(title: title, sum: price(named, volumes: volumes, tier: tier, factor: factor, materials: materials, overrides: overrides))
        }
    }

    static func total(_ list: [Priced]) -> Double { list.reduce(0) { $0 + ($1.sum ?? 0) } }
}

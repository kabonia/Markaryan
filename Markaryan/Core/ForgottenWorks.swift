import Foundation

// MARK: - Забытые работы с ценой: «чего нет в проекте» и «что забыли вписать»
// Название работы (от проверки сметы или от ИИ) → сколько она примерно стоит при объёмах этой же сметы. Цены — «Прайс работ» с
// поправкой на город. Не узнали работу или объёма не из чего взять — цены нет: так и скажем, а не придумаем. Tests/PaperMarks.

/// Объёмы, которые уже есть в смете: по ним считаем забытое.
struct WorkVolumes: Equatable {
    /// Площадь пола, стен, плитки, ламината и покраски, м²; 0 — в смете не нашли.
    var floor = 0.0, walls = 0.0, tile = 0.0, laminate = 0.0, paint = 0.0
    var hasDemolition = false

    init(_ lines: [(name: String, unit: String, quantity: Double)]) {
        for line in lines where line.quantity > 0 {
            let n = SmetaMatch.normalize(line.name)
            func has(_ pattern: String) -> Bool { SmetaMatch.has(n, pattern) }
            if has("демонтаж|разборк|снятие|сбивк") { hasDemolition = true; continue }
            guard SmetaMatch.has(line.unit.lowercased(), "м2|м²|кв") else { continue }
            let q = line.quantity
            // Комнаты посчитаны отдельными строками — складываем; одна и та же стена в грунте и штукатурке — берём самую большую работу.
            if has("плитк|керамогранит") { tile += q }
            if has("ламинат|паркет|кварцвинил|линолеум") { laminate += q }
            if has("окраск|покраск") && !has("потол") { paint += q }
            if has("стяжк|наливн") { floorBase += q }
            if has("штукатур") { plaster += q }
            if has("шпакл|шпатл") && !has("потол") { putty += q }
            if has("обо[иея]") { paper += q }
        }
        floor = max(floorBase, laminate)
        walls = max(plaster, putty, paint + paper)
    }

    private var floorBase = 0.0, plaster = 0.0, putty = 0.0, paper = 0.0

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
    static func price(_ title: String, volumes v: WorkVolumes, factor: Double = 1, overrides: [String: WorkPriceOverride] = [:]) -> Double? {
        let n = SmetaMatch.normalize(title)
        func has(_ pattern: String) -> Bool { SmetaMatch.has(n, pattern) }
        func rate(_ code: String, _ quantity: Double) -> Double? {
            guard quantity > 0, let item = WorksPriceBook.rate(code) else { return nil }
            return quantity * (WorksPriceBook.price(code, factor: factor, overrides: overrides).value + (item.material ?? 0))
        }
        let side = (v.area > 0 ? v.area : 0).squareRoot() * 4.4
        let sum: Double?
        if has("мусор|вывоз|контейнер|отход") {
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
        } else if has("плинтус|порож") { sum = rate("finish.skirting", side)
        } else if has("щит|автомат|(^|[^а-я])узо([^а-я]|$)") { sum = rate("el.panel", 1)
        } else if has("стяжк") { sum = rate("rough.screed.semidry", v.area)
        } else if has("наливн|выравнив.* пол") { sum = rate("rough.selfLeveling", v.area)
        } else if has("штукатур") { sum = rate("rough.plaster.gypsum", v.walls > 0 ? v.walls : v.area * 2.7)
        } else if has("демонтаж") && has("плитк") { sum = rate("demo.tile", v.tile)
        } else if has("демонтаж") { sum = rate("demo.laminate", v.area)
        } else if has("защит|укрыв|пл[её]нк") { sum = v.area > 0 ? v.area * 90 : nil
        } else if has("подъем|подъём|разгрузк|доставк") { sum = v.area > 0 ? rate("log.lift", v.area * 0.12).map { $0 + 4_000 } : nil
        } else if has("расходник|расходн.* матер|крепеж|крепёж") { sum = v.area > 0 ? v.area * 250 : nil
        } else { sum = nil }
        return sum.flatMap { $0 >= 300 ? ($0 / 100).rounded() * 100 : nil }
    }

    static func list(_ titles: [String], volumes: WorkVolumes, factor: Double = 1, overrides: [String: WorkPriceOverride] = [:]) -> [Priced] {
        var seen = Set<String>()
        return titles.filter { seen.insert($0.lowercased()).inserted }.map { Priced(title: $0, sum: price($0, volumes: volumes, factor: factor, overrides: overrides)) }
    }

    static func total(_ list: [Priced]) -> Double { list.reduce(0) { $0 + ($1.sum ?? 0) } }
}

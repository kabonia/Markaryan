import Foundation

// MARK: - Сколько купить после примерки: плитка штуками, клей мешками, затирка, краска банками — с подрезкой и запасом
// Чистый Foundation (Tests/Dizain).

struct FinishNeeds: Equatable {
    struct Line: Equatable {
        /// Русский ключ: «Плитка», «Клей для плитки», «Затирка», «Краска», «Грунтовка».
        var name: String
        var amount: Double
        /// Русский ключ: «шт», «кг», «л», «м²».
        var unit: String
        /// Упаковки: «2 мешка по 25 кг»; nil — продают поштучно или как есть.
        var packs: Int?
        var pack: String?
    }

    var lines: [Line]
    /// Примерно сколько это стоит, ₽; nil — цен нет.
    var cost: Double?

    /// Запас на подрезку и бой.
    static let cut = 0.10
    static let glueBag = 25.0, gluePerM2 = 5.0

    /// Плитка `width × height` метров на площадь `area` м². `pieces` — если уже разложили по настоящей стене.
    static func tile(area: Double, width: Double, height: Double, pieces: Int? = nil, pricePerM2: Double? = nil) -> FinishNeeds {
        guard area > 0, width > 0.01, height > 0.01 else { return FinishNeeds(lines: [], cost: nil) }
        let count = pieces ?? Int((area * (1 + cut) / (width * height) - 1e-9).rounded(.up))
        let glue = area * gluePerM2, bags = Int((glue / glueBag - 1e-9).rounded(.up))
        let usual = RoomWorks()
        let grout = max(1, (area * RoomMaterials.groutRate(widthMM: width * 1000, lengthMM: height * 1000, thicknessMM: usual.tileThicknessMM, jointMM: usual.jointMM)).rounded(.up))
        return FinishNeeds(lines: [Line(name: "Плитка", amount: Double(count), unit: "шт"),
                                   Line(name: "Клей для плитки", amount: glue.rounded(.up), unit: "кг", packs: bags, pack: "мешок 25 кг"),
                                   Line(name: "Затирка", amount: grout, unit: "кг")],
                           cost: pricePerM2.map { (Double(count) * width * height * $0).rounded() })
    }

    /// Краска: `cover` — сколько м² закрывает банка в два слоя, `can` — её подпись («банка 2,7 л»); `name` — «Краска для потолка».
    static func paint(area: Double, cover: Double, litres: Double, can: String, price: Double? = nil, name: String = "Краска") -> FinishNeeds {
        guard area > 0, cover > 0 else { return FinishNeeds(lines: [], cost: nil) }
        let cans = Int((area * 1.05 / cover - 1e-9).rounded(.up))
        return FinishNeeds(lines: [Line(name: name, amount: Double(cans) * litres, unit: "л", packs: cans, pack: can),
                                   Line(name: "Грунтовка", amount: (area * 0.15).rounded(.up), unit: "л")],
                           cost: price.map { (Double(cans) * $0).rounded() })
    }

    /// Пол квадратными метрами: доска, ламинат, свой материал.
    static func floor(area: Double, pricePerM2: Double? = nil) -> FinishNeeds {
        guard area > 0 else { return FinishNeeds(lines: [], cost: nil) }
        let need = (area * (1 + cut) * 10).rounded(.up) / 10
        return FinishNeeds(lines: [Line(name: "Напольное покрытие", amount: need, unit: "м²")], cost: pricePerM2.map { (need * $0).rounded() })
    }

    /// Грунтовка стен и потолка — одной строкой. У части нет цены — нет и общей: она вышла бы меньше настоящей.
    static func + (a: FinishNeeds, b: FinishNeeds) -> FinishNeeds {
        var lines = a.lines
        for line in b.lines {
            if let at = lines.firstIndex(where: { $0.name == line.name && $0.unit == line.unit }) {
                lines[at].amount += line.amount
                if let packs = lines[at].packs, let more = line.packs { lines[at].packs = packs + more }
            } else {
                lines.append(line)
            }
        }
        let parts = [a, b].filter { !$0.lines.isEmpty }, costs = parts.compactMap(\.cost)
        return FinishNeeds(lines: lines, cost: costs.isEmpty || costs.count < parts.count ? nil : costs.reduce(0, +))
    }
}

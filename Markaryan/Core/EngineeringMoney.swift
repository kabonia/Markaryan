import Foundation

// MARK: - «Электрика и сантехника — примерно …»: что в сумме и чего в ней нет
// Количества по схеме — точки, щиток, тёплый пол, сантехприборы, коллектор — на расценки сметы (коды `WorksPriceBook`).
// Радиаторы, котёл, трубы отопления и вентиляция в схеме есть, а в эту сумму не входят: так и пишем рядом с ней.
// Цены даёт экран; здесь — только счёт, он проверяется тестами на Linux (Tests/Engineering).

struct EngineeringMoney: Equatable {
    /// Строка расценки: код и количество.
    struct Line: Equatable {
        let code: String
        let quantity: Double
    }

    let lines: [Line]
    /// Электроточек и сантехточек — для подписи под суммой.
    let points: Int
    let fixtures: Int
    /// Тёплый пол, который приложение учло само, м²; 0 — его нет.
    let floorHeating: Double
    /// Что есть в схеме, но не в сумме (ключи каталога строк).
    let missing: [String]

    init(_ plan: EngineeringPlan) {
        let small: Set<EngDevice.Kind> = [.rj45, .tvOutlet, .intercom]
        let water: Set<EngDevice.Kind> = [.coldOutlet, .hotOutlet, .drainOutlet]
        var points = 0, heated = 0.0
        var fixtureKeys = Set<String>()
        for device in plan.devices {
            let kind = device.kind
            if (kind.isSocket && kind != .powerSocket) || kind.isSwitch || kind.isLight || small.contains(kind) { points += 1 }
            if water.contains(kind) { fixtureKeys.insert((device.roomID?.uuidString ?? "") + "|" + device.purpose) }
            if kind == .floorHeating { heated += (device.value ?? 0) / 150 }
        }
        self.points = points
        fixtures = fixtureKeys.count
        floorHeating = heated
        lines = [Line(code: "el.point", quantity: Double(points)),
                 Line(code: "el.power32", quantity: Double(plan.devices.filter { $0.kind == .powerSocket }.count)),
                 Line(code: "el.panel", quantity: plan.panel == nil ? 0 : 1),
                 Line(code: "el.floorHeating", quantity: heated),
                 Line(code: "pl.point", quantity: Double(fixtureKeys.count)),
                 Line(code: "pl.collector", quantity: plan.devices.contains { $0.kind == .collector } ? 1 : 0)].filter { $0.quantity > 0 }
        var absent: [String] = []
        if plan.spec.contains(where: { $0.section == .hvac && $0.group == "Отопление" }) { absent.append("отопление") }
        if plan.spec.contains(where: { $0.section == .hvac && $0.group == "Вентиляция" }) { absent.append("вентиляция") }
        if plan.hasGas { absent.append("подключение газа") }
        missing = absent
    }

    /// Работы и материалы, ₽: цена за единицу — по коду расценки.
    func total(work: (String) -> Double, material: (String) -> Double) -> (work: Double, materials: Double) {
        lines.reduce(into: (work: 0.0, materials: 0.0)) { sum, line in
            sum.work += work(line.code) * line.quantity
            sum.materials += material(line.code) * line.quantity
        }
    }

    /// «Отопление и вентиляция не входят» — уже переведено; nil — в сумме всё, что есть в схеме.
    var missingText: String? {
        guard !missing.isEmpty else { return nil }
        let list = ScreenText.sentence(ScreenText.list(missing.map(ScreenText.tr)))
        return ScreenText.fill(missing.count == 1 ? "%@ не входит" : "%@ не входят", list)
    }

    /// «Учтён тёплый пол в санузлах» (ключ каталога строк): его поставило приложение — рядом «изменить»; nil — нет.
    var floorHeatingNote: String? { floorHeating > 0 ? "Учтён тёплый пол в санузлах" : nil }
}

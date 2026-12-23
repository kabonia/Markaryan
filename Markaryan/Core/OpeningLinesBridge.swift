import Foundation

// MARK: - Цена окна и двери одной функцией, пока раздел «Смета» не влит
// Тот же вызов — в разделе «Смета» (RepairQuote+App.swift): там ещё цены города и «Прайс работ». Вольётся — этот файл удалить
// целиком, экраны менять не нужно.

extension AppStore {
    /// Окно или дверь строками цены: примерная, а своя цена по счёту — поверх неё.
    func openingLines(_ segment: PlanSegment) -> (lines: [OpeningPriceLine], source: WorksPriceBook.Source?) {
        let factor = RegionPriceFactor.factor(regionName: userRegion?.region, city: userRegion?.city ?? projectCity)
        let guide = OpeningCatalog.lines(for: segment, wallThickness: OpeningTwins.wallThickness(of: segment.id, in: floorPlans) ?? 0, factor: factor)
        guard let own = segment.ownPrice, !guide.isEmpty else { return (guide, nil) }
        let window = segment.kind == .window, code = window ? "win.own" : "door.own"
        let group = window ? OpeningCatalog.windowsGroup : OpeningCatalog.doorsGroup
        var lines = guide.map { line -> OpeningPriceLine in
            var line = line
            if own.item != nil { line.materialRate = 0 }
            if own.install != nil { line.laborRate = 0 }
            return line
        }.filter { $0.total > 0.005 }
        if let item = own.item {
            lines.insert(OpeningPriceLine(code: code, title: window ? "Окно — ваша цена" : "Дверь — ваша цена", unit: "шт", quantity: 1, materialRate: item, laborRate: 0, group: group), at: 0)
        }
        if let install = own.install {
            lines.append(OpeningPriceLine(code: code + ".install", title: "Установка — ваша цена", unit: "шт", quantity: 1, materialRate: 0, laborRate: install, group: group))
        }
        return (lines, own.install != nil ? .user : nil)
    }
}

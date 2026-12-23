import Foundation

// MARK: - Порядок найденного в «Поиске»
// Точное раньше похожего. Функции первыми, но не больше трёх, дальше «Все · 8»: «договор» — это и экран, и свои бумаги.
// Функция нашлась только похожая, а своё точно — функции ниже: «Олег» — это Олег. Чистый Foundation, тест — Tests/Search.

struct SearchBoard: Equatable {
    enum Block: Hashable {
        case functions, calculators, files
        case records(FoundRecord.Section)
    }

    /// Насколько точно нашли: 0 — слово в слово, 1 — с опечаткой, 2 — только похожее; nil — ничего.
    struct Hit: Equatable {
        var count = 0
        var rank = 0
    }

    static let functionLimit = 3

    /// Разделы сверху вниз — они же чипы над списком.
    private(set) var blocks: [Block] = []
    private(set) var counts: [Block: Int] = [:]
    var total: Int { counts.values.reduce(0, +) }
    var isEmpty: Bool { blocks.isEmpty }
    /// Своего нет, а функции — только похожие: сказать об этом прямо.
    private(set) var onlySimilar = false

    init(functions: Hit, calculators: Hit, records: [(section: FoundRecord.Section, count: Int)], recordsTypo: Bool, files: Int) {
        let own: [Block] = records.map { .records($0.section) }
        for item in records { counts[.records(item.section)] = item.count }
        if files > 0 { counts[.files] = files }
        if functions.count > 0 { counts[.functions] = functions.count }
        if calculators.count > 0 { counts[.calculators] = calculators.count }

        let has = !own.isEmpty || files > 0
        let mine = own + (files > 0 ? [.files] : [])
        let best = min(functions.count > 0 ? functions.rank : 9, calculators.count > 0 ? calculators.rank : 9)
        var ours: [Block] = []
        if functions.count > 0 { ours.append(.functions) }
        if calculators.count > 0 { ours.append(.calculators) }
        // Калькулятор назвали точно, а функция лишь похожа — калькулятор раньше.
        if ours.count == 2, calculators.rank < functions.rank { ours.reverse() }
        blocks = has && best > (recordsTypo ? 1 : 0) ? mine + ours : ours + mine
        onlySimilar = !has && best == 2
    }

    /// Что показать под чипом; nil — «Все».
    func shown(_ filter: Block?) -> [Block] { filter.map { blocks.contains($0) ? [$0] : [] } ?? blocks }

    /// Сколько строк показать сразу: функций под «Все» — три, остального — до восьми, дальше «Все · 24».
    func limit(_ block: Block, filter: Block?) -> Int {
        guard filter == nil else { return Int.max }
        return block == .functions || block == .calculators ? Self.functionLimit : 8
    }
}

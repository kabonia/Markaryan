import Foundation

// MARK: - Смета книгой Excel: «Сводка», «Смета», «Опции», «Примечания»
// Как отдаёт смету сметчик: сводный расчёт по разделам, позиции с формулами (количество × цена), цены без НДС и с НДС
// рядом, опции отдельным листом, что не входит и допущения. Ставка НДС, доставка и резерв — жёлтые ячейки на «Сводке»:
// поменял — книга пересчиталась. Итог книги равен итогу в приложении.
// Здесь — только сборка листов из готовых чисел; числа из сметы достаёт EstimateScope+Doc.

struct WorkbookResource: Equatable {
    var name: String
    var unit: String
    var quantity: Double
    /// Цена за единицу, ₽.
    var price: Double
    var sum: Double
    var note = ""
}

struct WorkbookItem: Equatable {
    var number: String
    var name: String
    var unit: String
    var quantity: Double
    /// Цена работы за единицу, ₽.
    var price: Double
    /// Стоимость работы; у аренды и рейса — сумма строки.
    var labor: Double
    var kind: ScopeItem.Kind = .work
    var materials: [WorkbookResource] = []
    var machines: [WorkbookResource] = []
    /// Обоснование объёма.
    var note = ""
    var section = ""

    var materialsSum: Double { materials.reduce(0) { $0 + $1.sum } }
    var machinesSum: Double { machines.reduce(0) { $0 + $1.sum } + (kind == .work ? 0 : labor) }
    var worksSum: Double { kind == .work ? labor : 0 }
}

struct WorkbookSection: Equatable {
    var title: String
    var items: [WorkbookItem]
}

struct WorkbookOption: Equatable {
    var item: WorkbookItem
    /// Сколько опция добавит к итогу сметы.
    var add: ScopeOutcome.Add
}

struct WorkbookInput: Equatable {
    var title = ""
    var city = ""
    /// Дата расчёта: «2026-12-22».
    var date = ""
    var area: Double? = nil
    var objectType = ""
    /// Налоговый режим словами: «НДС 22 % сверху».
    var taxTitle = ""
    var tax = ScopeTax.none
    var sections: [WorkbookSection] = []
    var options: [WorkbookOption] = []
    var excluded: [WorkbookItem] = []
    /// Итоги сметы в приложении — книга должна прийти к ним же.
    var totals = ScopeTotals()
    /// Итог по дешёвым и дорогим предложениям рынка.
    var marketLow = 0.0
    var marketHigh = 0.0
    var assumptions: [String] = []
    var sources: [String] = []
    /// Заключение проверки: вывод и замечания.
    var review: [String] = []
    /// Откуда цены — одной фразой.
    var priceNote = ""
    var brand = ""
}

enum EstimateWorkbook {
    static let summaryName = "Сводка"
    static let estimateName = "Смета"
    static let optionsName = "Опции"
    static let notesName = "Примечания"

    /// Ячейки ставок на «Сводке»: на них ссылаются все листы.
    private static let vatRow = 9
    private static let netRow = 10
    private static let areaRow = 6
    private static var vatRef: String { XLSXWriter.sheetRef(summaryName) + "$C$\(vatRow)" }
    private static var netRef: String { XLSXWriter.sheetRef(summaryName) + "$C$\(netRow)" }

    static func data(_ input: WorkbookInput, date: Date = Date()) -> Data { XLSXWriter.data(sheets(input), date: date) }

    /// Имя файла: «Смета — <название>».
    static func fileName(_ input: WorkbookInput) -> String { "Смета — " + String(input.title.prefix(60)) }

    static func sheets(_ input: WorkbookInput) -> [XLSXSheet] {
        let rates = Rates(input)
        let estimate = estimateSheet(input, rates)
        var options: (sheet: XLSXSheet, totalRow: Int, net: Double, gross: Double)? = nil
        if !input.options.isEmpty { options = optionsSheet(input, rates) }
        var result = [summarySheet(input, rates, estimate, options), estimate.sheet]
        if let options { result.append(options.sheet) }
        result.append(notesSheet(input))
        return result
    }

    // MARK: Ставки

    /// Ставки книги. Берём их из итогов приложения (доставка / материалы, резерв / прямые затраты, НДС / итог без НДС),
    /// чтобы книга пришла к тому же итогу до копейки.
    struct Rates: Equatable {
        /// НДС, доля: сверху или «в том числе»; 0 — без НДС.
        var vat = 0.0
        /// НДС в розничной цене материалов, доля (вычитается при НДС 22 % сверху).
        var net = 0.0
        /// Цены позиций уже с НДС («в том числе»): цена без НДС выделяется из них.
        var gross = false
        /// Доставка процентом от материалов, доля.
        var delivery = 0.0
        /// Непредвиденные, доля.
        var contingency = 0.0

        init(_ input: WorkbookInput) {
            let t = input.totals
            let tax = input.tax
            gross = tax.included
            net = tax.netMaterials ? tax.rate / 100 : 0
            if tax.onTop { vat = t.subtotal > 0.5 && t.vat > 0.005 ? Self.snap(t.vat / t.subtotal, tax.rate / 100) : tax.rate / 100 }
            else if tax.included { vat = tax.rate / 100 }
            let trips = input.sections.flatMap(\.items).filter { $0.kind == .delivery }.reduce(0) { $0 + $1.labor }
            let percentPart = t.delivery - min(trips, t.delivery)
            delivery = t.materials > 0.5 && percentPart > 0.5 ? Self.snap(percentPart / t.materials, (percentPart / t.materials * 1000).rounded() / 1000) : 0
            let parts = t.works + t.materials + t.machines + t.delivery
            contingency = parts > 0.5 && t.contingency > 0.005 ? Self.snap(t.contingency / parts, (t.contingency / parts * 1000).rounded() / 1000) : 0
        }

        /// Ставка «как в настройках», если расчётная от неё почти не отличается (копейки округления).
        private static func snap(_ value: Double, _ nominal: Double) -> Double { abs(value - nominal) < 1e-6 ? nominal : value }
    }

    // MARK: Лист «Смета»

    private struct Estimate {
        var sheet: XLSXSheet
        /// Строки итогов разделов и их суммы.
        var subtotals: [(row: Int, works: Double, materials: Double, machines: Double)]
    }

    private static func estimateSheet(_ input: WorkbookInput, _ rates: Rates) -> Estimate {
        var sheet = XLSXSheet(name: estimateName, columns: [7, 52, 8, 11, 13, 15, 15, 15, 16, 16, 34])
        sheet.add([.text("ЛОКАЛЬНАЯ СМЕТА: " + input.title, .title)])
        sheet.merges.append("A1:K1")
        sheet.add([.text(subtitle(input) + " Синим — количество и цены (можно менять), чёрным — формулы.", .plainNote)])
        sheet.merges.append("A2:K2")
        sheet.add([])
        let materialsTitle = rates.net > 0 ? "Материалы по рознице (с НДС), ₽" : "Материалы, ₽"
        sheet.add(["№", "Наименование работ и материалов", "Ед.", "Кол-во", "Цена за ед., ₽", "Работы, ₽", materialsTitle, "Техника и доставка, ₽",
                   "Всего без НДС, ₽", "Всего с НДС, ₽", "Основание"].map { .text($0, .header) }, height: 40)
        sheet.freezeRows = 4

        var subtotals: [(row: Int, works: Double, materials: Double, machines: Double)] = []
        for (index, section) in input.sections.filter({ !$0.items.isEmpty }).enumerated() {
            sheet.add([.text(String(index + 1), .section), .text(section.title, .section)] + Array(repeating: XLSXCell.empty(.section), count: 9))
            let first = sheet.rows.count + 1
            var works = 0.0, materials = 0.0, machines = 0.0
            for item in section.items {
                // Работа; аренда и рейс — в графе техники.
                let column = item.kind == .work ? 5 : 7
                sheet.add(line(number: item.number, name: item.name, unit: item.unit, quantity: item.quantity, price: item.price, sum: item.labor,
                               column: column, note: item.note, bold: true, row: sheet.rows.count + 1, rates))
                if item.kind == .work { works += item.labor } else { machines += item.labor }
                for m in item.materials {
                    sheet.add(line(number: "", name: "    " + m.name, unit: m.unit, quantity: m.quantity, price: m.price, sum: m.sum, column: 6,
                                   note: m.note, bold: false, row: sheet.rows.count + 1, rates))
                    materials += m.sum
                }
                for m in item.machines {
                    sheet.add(line(number: "", name: "    Техника: " + m.name, unit: m.unit, quantity: m.quantity, price: m.price, sum: m.sum, column: 7,
                                   note: m.note, bold: false, row: sheet.rows.count + 1, rates))
                    machines += m.sum
                }
            }
            let last = sheet.rows.count
            let row = last + 1
            func sum(_ c: Int, _ value: Double) -> XLSXCell { .formula("SUM(\(XLSXWriter.ref(c, first)):\(XLSXWriter.ref(c, last)))", value, .subtotalMoney) }
            let base = works + materials / (1 + rates.net) + machines
            sheet.add([.empty(.subtotal), .text("Итого по разделу \(index + 1)", .subtotal), .empty(.subtotal), .empty(.subtotal), .empty(.subtotal),
                       sum(5, works), sum(6, materials), sum(7, machines), sum(8, netOf(base, rates)), sum(9, grossOf(base, rates)), .empty(.subtotal)])
            subtotals.append((row, works, materials, machines))
        }

        // Прямые затраты: сумма итогов разделов.
        func total(_ c: Int, _ value: Double) -> XLSXCell {
            let formula = subtotals.isEmpty ? "0" : subtotals.map { XLSXWriter.ref(c, $0.row) }.joined(separator: "+")
            return .formula(formula, value, .totalMoney)
        }
        let works = subtotals.reduce(0) { $0 + $1.works }, materials = subtotals.reduce(0) { $0 + $1.materials }, machines = subtotals.reduce(0) { $0 + $1.machines }
        let base = works + materials / (1 + rates.net) + machines
        sheet.add([.empty(.total), .text("ИТОГО ПРЯМЫЕ ЗАТРАТЫ", .total), .empty(.total), .empty(.total), .empty(.total),
                   total(5, works), total(6, materials), total(7, machines), total(8, netOf(base, rates)), total(9, grossOf(base, rates)), .empty(.total)])
        sheet.add([])
        sheet.add([.blank, .text("Доставка процентом, непредвиденные расходы и итог по смете — на листе «\(summaryName)».", .plainNote)])
        sheet.merges.append("B\(sheet.rows.count):K\(sheet.rows.count)")
        fitHeights(&sheet, from: 5)
        return Estimate(sheet: sheet, subtotals: subtotals)
    }

    /// Строка сметы: количество × цена в графе `column` (5 — работы, 6 — материалы, 7 — техника), дальше — без НДС и с НДС.
    private static func line(number: String, name: String, unit: String, quantity: Double, price: Double, sum: Double, column: Int,
                             note: String, bold: Bool, row: Int, _ rates: Rates) -> [XLSXCell] {
        var cells: [XLSXCell] = [.text(number, .center), .text(name, bold ? .bold : .text), .text(unit, .center)]
        // Сумма сходится с «количество × цена» — формула; иначе число как в приложении (цена — справочно).
        let product = quantity * price
        let exact = quantity > 0 && price > 0 && abs(product - sum) <= max(0.01, abs(sum) * 1e-6)
        cells.append(quantity > 0 ? .number(quantity, .input) : .empty(.text))
        cells.append(price > 0 ? .number(price, exact ? .input : .number) : .text(sum > 0.005 ? "" : "нет цены", .center))
        for c in 5...7 {
            if c != column { cells.append(.empty(.text)) }
            else if exact { cells.append(.formula("\(XLSXWriter.ref(3, row))*\(XLSXWriter.ref(4, row))", product, .money)) }
            else { cells.append(.number(sum, .money)) }
        }
        // Материалы по рознице уже с НДС: при НДС сверху в цену без НДС они идут за вычетом.
        let own = XLSXWriter.ref(column, row)
        let baseFormula = column == 6 ? "\(own)/(1+\(netRef))" : own
        let base = column == 6 ? (exact ? product : sum) / (1 + rates.net) : (exact ? product : sum)
        if rates.gross {
            cells.append(.formula("\(XLSXWriter.ref(9, row))/(1+\(vatRef))", netOf(base, rates), .money))
            cells.append(.formula(baseFormula, base, .money))
        } else {
            cells.append(.formula(baseFormula, base, .money))
            cells.append(.formula("\(XLSXWriter.ref(8, row))*(1+\(vatRef))", grossOf(base, rates), .money))
        }
        cells.append(.text(note, .note))
        return cells
    }

    /// Цена без НДС и с НДС по базовой сумме: при «в том числе» база уже с НДС, иначе — без.
    private static func netOf(_ base: Double, _ rates: Rates) -> Double { rates.gross ? base / (1 + rates.vat) : base }
    private static func grossOf(_ base: Double, _ rates: Rates) -> Double { rates.gross ? base : base * (1 + rates.vat) }

    // MARK: Лист «Сводка»

    private static func summarySheet(_ input: WorkbookInput, _ rates: Rates, _ estimate: Estimate,
                                     _ options: (sheet: XLSXSheet, totalRow: Int, net: Double, gross: Double)?) -> XLSXSheet {
        var sheet = XLSXSheet(name: summaryName, columns: [6, 46, 17, 17, 17, 18, 18, 10])
        func info(_ label: String, _ value: XLSXCell, note: String? = nil) {
            let row = sheet.rows.count + 1
            if let note {
                sheet.add([.text(label, .bold), .empty(.bold), value, .text(note, .note), .empty(.note), .empty(.note), .empty(.note), .empty(.note)])
                sheet.merges += ["A\(row):B\(row)", "D\(row):H\(row)"]
            } else {
                sheet.add([.text(label, .bold), .empty(.bold), value] + Array(repeating: XLSXCell.empty(.text), count: 5))
                sheet.merges += ["A\(row):B\(row)", "C\(row):H\(row)"]
            }
        }
        sheet.add([.text("СВОДНЫЙ СМЕТНЫЙ РАСЧЁТ", .title)])
        sheet.merges.append("A1:H1")
        sheet.add([.text(subtitle(input), .plainNote)])
        sheet.merges.append("A2:H2")
        sheet.add([])
        info("Объект", .text(input.title + (input.objectType.isEmpty ? "" : " — " + input.objectType)))
        info("Уровень цен", .text(input.city.isEmpty ? "—" : "г. " + input.city + (input.priceNote.isEmpty ? "" : ". " + input.priceNote)))
        info("Площадь, м²", (input.area ?? 0) > 0 ? .number(input.area ?? 0, .input) : .text("—", .text), note: "Для стоимости на 1 м²")
        info("Дата расчёта", .text(input.date.isEmpty ? "—" : input.date))
        info("Налоги", .text(input.taxTitle.isEmpty ? "—" : input.taxTitle))
        info("Ставка НДС", .number(rates.vat, .inputPercent),
             note: rates.gross ? "Цены в смете уже с НДС: цена без НДС выделяется из них"
                 : "Жёлтая ячейка — можно изменить: 22 % — общая система, 5 % или 7 % — упрощённая, 0 % — без НДС")
        info("НДС в рознице материалов", .number(rates.net, .inputPercent),
             note: "Материалы в смете — по розничной цене. При НДС 22 % сверху НДС розницы вычитается, чтобы не начислять его дважды; иначе — 0 %")
        sheet.add([])
        sheet.add(["№", "Раздел", "Работы, ₽", "Материалы, ₽", "Техника и доставка, ₽", "Всего без НДС, ₽", "Всего с НДС, ₽", "Доля"].map { .text($0, .header) }, height: 30)

        let source = XLSXWriter.sheetRef(estimateName)
        let first = sheet.rows.count + 1
        let directRow = first + estimate.subtotals.count
        var works = 0.0, materials = 0.0, machines = 0.0
        let directBase = estimate.subtotals.reduce(0) { $0 + $1.works + $1.materials / (1 + rates.net) + $1.machines }
        let sections = input.sections.filter { !$0.items.isEmpty }
        for (index, sub) in estimate.subtotals.enumerated() {
            let row = sheet.rows.count + 1
            let net = sub.materials / (1 + rates.net)
            let base = sub.works + net + sub.machines
            let sumFormula = "C\(row)+D\(row)+E\(row)"
            var cells: [XLSXCell] = [.text(String(index + 1), .center), .text(index < sections.count ? sections[index].title : "", .text),
                                     .formula("\(source)F\(sub.row)", sub.works), .formula("\(source)G\(sub.row)/(1+$C$\(netRow))", net), .formula("\(source)H\(sub.row)", sub.machines)]
            if rates.gross {
                cells += [.formula("G\(row)/(1+$C$\(vatRow))", netOf(base, rates)), .formula(sumFormula, base)]
            } else {
                cells += [.formula(sumFormula, base), .formula("F\(row)*(1+$C$\(vatRow))", grossOf(base, rates))]
            }
            cells.append(.formula("IF(F\(directRow)=0,0,F\(row)/F\(directRow))", directBase > 0 ? base / directBase : 0, .percent))
            sheet.add(cells)
            works += sub.works; materials += net; machines += sub.machines
        }
        let last = sheet.rows.count
        func sum(_ c: Int, _ value: Double) -> XLSXCell {
            estimate.subtotals.isEmpty ? .number(0, .subtotalMoney) : .formula("SUM(\(XLSXWriter.ref(c, first)):\(XLSXWriter.ref(c, last)))", value, .subtotalMoney)
        }
        sheet.add([.empty(.subtotal), .text("Итого прямые затраты", .subtotal), sum(2, works), sum(3, materials), sum(4, machines),
                   sum(5, netOf(directBase, rates)), sum(6, grossOf(directBase, rates)), .empty(.subtotal)])

        // Начисления: доставка процентом от материалов и непредвиденные — ставки в жёлтых ячейках.
        let baseColumn = rates.gross ? "G" : "F"
        var parts = ["\(baseColumn)\(directRow)"]
        var totalBase = directBase
        func charge(_ label: String, rate: Double, formula: (Int) -> String, value: Double) {
            let row = sheet.rows.count + 1
            var cells: [XLSXCell] = [.empty(.text), .text(label, .text), .empty(.text), .empty(.text), .number(rate, .inputPercent)]
            if rates.gross {
                cells += [.formula("G\(row)/(1+$C$\(vatRow))", netOf(value, rates)), .formula(formula(row), value)]
            } else {
                cells += [.formula(formula(row), value), .formula("F\(row)*(1+$C$\(vatRow))", grossOf(value, rates))]
            }
            cells.append(.empty(.text))
            sheet.add(cells)
            parts.append("\(baseColumn)\(row)")
            totalBase += value
        }
        if rates.delivery > 0 {
            charge("Доставка и разгрузка материалов, % от материалов", rate: rates.delivery, formula: { "D\(directRow)*E\($0)" }, value: materials * rates.delivery)
        }
        if rates.contingency > 0 {
            let before = parts.joined(separator: "+")
            charge("Непредвиденные расходы, % от затрат", rate: rates.contingency, formula: { "(\(before))*E\($0)" }, value: totalBase * rates.contingency)
        }
        // Суммы позиций не сошлись с итогом приложения (смета не разложена по позициям) — строка корректировки, итог тот же.
        let appBase = rates.gross ? input.totals.total : (input.tax.onTop ? input.totals.subtotal : input.totals.total)
        if abs(appBase - totalBase) > 1 {
            let row = sheet.rows.count + 1
            let delta = appBase - totalBase
            var cells: [XLSXCell] = [.empty(.text), .text("Корректировка до итога сметы (суммы позиций округлены)", .text), .empty(.text), .empty(.text), .empty(.text)]
            if rates.gross { cells += [.formula("G\(row)/(1+$C$\(vatRow))", netOf(delta, rates)), .number(delta)] }
            else { cells += [.number(delta), .formula("F\(row)*(1+$C$\(vatRow))", grossOf(delta, rates))] }
            cells.append(.empty(.text))
            sheet.add(cells)
            parts.append("\(baseColumn)\(row)")
            totalBase += delta
        }
        let totalRow = sheet.rows.count + 1
        let totalFormula = parts.joined(separator: "+")
        var totalCells: [XLSXCell] = [.empty(.total), .text("ИТОГО ПО СМЕТЕ", .total), .empty(.total), .empty(.total), .empty(.total)]
        if rates.gross {
            totalCells += [.formula("G\(totalRow)/(1+$C$\(vatRow))", netOf(totalBase, rates), .totalMoney), .formula(totalFormula, totalBase, .totalMoney)]
        } else {
            totalCells += [.formula(totalFormula, totalBase, .totalMoney), .formula("F\(totalRow)*(1+$C$\(vatRow))", grossOf(totalBase, rates), .totalMoney)]
        }
        totalCells.append(.empty(.total))
        sheet.add(totalCells)
        let net = netOf(totalBase, rates), gross = grossOf(totalBase, rates)
        sheet.add([.empty(.text), .text("в том числе НДС", .text), .empty(.text), .empty(.text), .formula("$C$\(vatRow)", rates.vat, .percent),
                   .empty(.text), .formula("G\(totalRow)-F\(totalRow)", gross - net), .empty(.text)])

        sheet.add([])
        sheet.add(["Показатели", "", "", "", "", "Без НДС, ₽", "С НДС, ₽", ""].map { .text($0, .header) })
        sheet.merges.append("A\(sheet.rows.count):E\(sheet.rows.count)")
        func indicator(_ label: String, _ f: String, _ fValue: Double, _ g: String, _ gValue: Double, bold: Bool = false) {
            let row = sheet.rows.count + 1
            sheet.add([.text(label, bold ? .bold : .text), .empty(.text), .empty(.text), .empty(.text), .empty(.text),
                       .formula(f, fValue, bold ? .subtotalMoney : .money), .formula(g, gValue, bold ? .subtotalMoney : .money), .empty(.text)])
            sheet.merges.append("A\(row):E\(row)")
        }
        if let area = input.area, area > 0 {
            indicator("Стоимость на 1 м² общей площади", "IF($C$\(areaRow)>0,F\(totalRow)/$C$\(areaRow),0)", net / area, "IF($C$\(areaRow)>0,G\(totalRow)/$C$\(areaRow),0)", gross / area)
        }
        if let options {
            let ref = XLSXWriter.sheetRef(optionsName)
            let row = sheet.rows.count + 1
            indicator("Опции — по желанию заказчика, в итог не входят (лист «\(optionsName)»)", "\(ref)I\(options.totalRow)", options.net, "\(ref)J\(options.totalRow)", options.gross)
            indicator("Итого с опциями", "F\(totalRow)+F\(row)", net + options.net, "G\(totalRow)+G\(row)", gross + options.gross, bold: true)
        }
        sheet.add([])
        var notes: [String] = []
        if input.marketHigh - input.marketLow > 1 {
            notes.append("Рынок по этой смете: от \(rub(input.marketLow)) до \(rub(input.marketHigh)) ₽ — по дешёвым и дорогим предложениям; в смете — обычная цена.")
        }
        if !input.excluded.isEmpty { notes.append("Не входит в смету: позиций — \(input.excluded.count), список на листе «\(notesName)».") }
        notes.append("Синим — вводимые значения, чёрным — формулы. Жёлтые ячейки можно менять: итоги пересчитаются.")
        if !input.brand.isEmpty { notes.append("Смета составлена в приложении «\(input.brand)». Не заменяет проектно‑сметную документацию по ГрК РФ.") }
        for note in notes {
            sheet.add([.text(note, .plainNote)])
            sheet.merges.append("A\(sheet.rows.count):H\(sheet.rows.count)")
        }
        fitHeights(&sheet, from: 4)
        return sheet
    }

    // MARK: Лист «Опции»

    private static func optionsSheet(_ input: WorkbookInput, _ rates: Rates) -> (sheet: XLSXSheet, totalRow: Int, net: Double, gross: Double) {
        var sheet = XLSXSheet(name: optionsName, columns: [7, 48, 26, 8, 11, 15, 15, 15, 18, 18])
        sheet.add([.text("ОПЦИИ — ПО ЖЕЛАНИЮ ЗАКАЗЧИКА", .title)])
        sheet.merges.append("A1:J1")
        sheet.add([.text("В итог сметы не входят. «Добавит к итогу» — на сколько вырастет смета, если опцию включить: с её долей доставки и непредвиденных.", .plainNote)])
        sheet.merges.append("A2:J2")
        sheet.add([])
        let materialsTitle = rates.net > 0 ? "Материалы по рознице (с НДС), ₽" : "Материалы, ₽"
        sheet.add(["№", "Наименование", "Раздел", "Ед.", "Кол-во", "Работы, ₽", materialsTitle, "Техника и доставка, ₽", "Добавит к итогу без НДС, ₽", "Добавит к итогу с НДС, ₽"]
            .map { .text($0, .header) }, height: 40)
        sheet.freezeRows = 4
        let first = sheet.rows.count + 1
        var works = 0.0, materials = 0.0, machines = 0.0, net = 0.0, gross = 0.0
        for option in input.options {
            let item = option.item
            let row = sheet.rows.count + 1
            // Без НДС в смете: «с НДС» — по ставке из жёлтой ячейки (0 % — то же число).
            let without = option.add.withoutVAT
            let with = rates.gross || input.tax.onTop ? option.add.total : without * (1 + rates.vat)
            var cells: [XLSXCell] = [.text(item.number, .center), .text(item.name, .text), .text(item.section, .note), .text(item.unit, .center),
                                     item.quantity > 0 ? .number(item.quantity, .number) : .empty(.text),
                                     .number(item.worksSum), .number(item.materialsSum), .number(item.machinesSum)]
            if rates.gross { cells += [.formula("J\(row)/(1+\(vatRef))", without), .number(with)] }
            else { cells += [.number(without), .formula("I\(row)*(1+\(vatRef))", with)] }
            sheet.add(cells)
            works += item.worksSum; materials += item.materialsSum; machines += item.machinesSum; net += without; gross += with
        }
        let last = sheet.rows.count
        func sum(_ c: Int, _ value: Double) -> XLSXCell { .formula("SUM(\(XLSXWriter.ref(c, first)):\(XLSXWriter.ref(c, last)))", value, .totalMoney) }
        let totalRow = sheet.add([.empty(.total), .text("ИТОГО ОПЦИИ", .total), .empty(.total), .empty(.total), .empty(.total),
                                  sum(5, works), sum(6, materials), sum(7, machines), sum(8, net), sum(9, gross)])
        fitHeights(&sheet, from: 5)
        return (sheet, totalRow, net, gross)
    }

    // MARK: Лист «Примечания»

    private static func notesSheet(_ input: WorkbookInput) -> XLSXSheet {
        var sheet = XLSXSheet(name: notesName, columns: [4, 120])
        sheet.add([.text("ПРИМЕЧАНИЯ К СМЕТЕ", .title)])
        func block(_ title: String, _ lines: [String]) {
            guard !lines.isEmpty else { return }
            sheet.add([])
            sheet.add([.text(title, .heading)])
            for line in lines { sheet.add([.text("•", .plain), .text(line, .plain)]) }
        }
        block("НЕ ВХОДИТ В СМЕТУ", input.excluded.map { item in
            var text = item.name
            if item.quantity > 0 { text += " — \(quantity(item.quantity)) \(item.unit)" }
            return item.section.isEmpty ? text : text + " (\(item.section))"
        })
        block("ДОПУЩЕНИЯ", input.assumptions)
        block("ДОКУМЕНТЫ", input.sources)
        block("ЗАКЛЮЧЕНИЕ ПРОВЕРКИ", input.review)
        block("КАК УСТРОЕНА КНИГА", [
            "«\(summaryName)» — итог по разделам, доставка, непредвиденные и НДС; ставки — в жёлтых ячейках.",
            "«\(estimateName)» — позиции: работа и её материалы, количество × цена. Цена без НДС и с НДС — в каждой строке.",
            input.options.isEmpty ? "" : "«\(optionsName)» — работы по желанию заказчика: в итог не входят, цена каждой — отдельно.",
            input.priceNote,
        ].filter { !$0.isEmpty })
        fitHeights(&sheet, from: 2)
        return sheet
    }

    // MARK: Мелочи

    private static func subtitle(_ input: WorkbookInput) -> String {
        var parts: [String] = []
        if !input.city.isEmpty { parts.append("г. \(input.city)") }
        if let area = input.area, area > 0 { parts.append("\(quantity(area)) м²") }
        if !input.date.isEmpty { parts.append("расчёт от \(input.date)") }
        if !input.taxTitle.isEmpty { parts.append(input.taxTitle) }
        return parts.isEmpty ? "" : parts.joined(separator: " · ") + "."
    }

    /// «1 234 567» — целые рубли с пробелами.
    static func rub(_ value: Double) -> String {
        let digits = String(Int64(abs(value).rounded()))
        var out = ""
        for (index, ch) in digits.reversed().enumerated() {
            if index > 0 && index % 3 == 0 { out.append(" ") }
            out.append(ch)
        }
        return (value < -0.5 ? "−" : "") + String(out.reversed())
    }

    /// Количество текстом: «415,1», «12».
    static func quantity(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return rub(rounded) }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text.replacingOccurrences(of: ".", with: ",")
    }

    /// Высота строк с длинным текстом: Excel сам строки под перенос не раздвигает.
    private static func fitHeights(_ sheet: inout XLSXSheet, from firstRow: Int) {
        // Ширина объединённых ячеек — сумма граф.
        var spans: [String: Double] = [:]
        for merge in sheet.merges {
            let ends = merge.components(separatedBy: ":")
            guard ends.count == 2, let a = cell(ends[0]), let b = cell(ends[1]), a.row == b.row else { continue }
            spans[ends[0]] = (a.column...max(a.column, b.column)).reduce(0) { $0 + ($1 < sheet.columns.count ? sheet.columns[$1] : 10) }
        }
        for r in sheet.rows.indices where r + 1 >= firstRow && sheet.rows[r].height == nil {
            var lines = 1
            for (c, cell) in sheet.rows[r].cells.enumerated() {
                guard case .text(let text) = cell.value, !text.isEmpty else { continue }
                let width = spans[XLSXWriter.ref(c, r + 1)] ?? (c < sheet.columns.count ? sheet.columns[c] : 10)
                let perLine = max(width * (cell.style == .note || cell.style == .plainNote ? 1.15 : 1.0), 4)
                lines = max(lines, Int((Double(text.count) / perLine).rounded(.up)))
            }
            if lines > 1 { sheet.rows[r].height = Double(min(lines, 12)) * 12.5 + 3 }
        }
    }

    /// «C12» → графа 2, строка 12.
    private static func cell(_ address: String) -> (column: Int, row: Int)? {
        let letters = address.prefix { $0.isLetter }
        guard !letters.isEmpty, let row = Int(address.dropFirst(letters.count)) else { return nil }
        var column = 0
        for scalar in letters.uppercased().unicodeScalars { column = column * 26 + Int(scalar.value) - 64 }
        return (column - 1, row)
    }
}

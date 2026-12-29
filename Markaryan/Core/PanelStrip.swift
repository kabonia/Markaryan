import Foundation

// MARK: - Щиток как в жизни: что в каком порядке стоит на рейке и подписи к автоматам

/// Ряд аппаратов щитка: вводной, реле напряжения, УЗО со своими линиями, линии с дифавтоматом. Ширина — в модулях DIN.
enum PanelStrip {
    enum Kind: Hashable {
        case main
        case relay
        case rcd(Int)
        case circuit(Int)
    }

    struct Item: Hashable, Identifiable {
        let kind: Kind
        /// Сколько модулей занимает на рейке (в США — мест в щите).
        let modules: Int
        var id: Kind { kind }
        /// Номер линии — у автоматов линий.
        var circuit: Int? { if case .circuit(let number) = kind { return number }; return nil }
    }

    /// Слева направо — так же, как на схеме: УЗО, сразу за ним его линии, потом линии со своей защитой.
    static func items(_ panel: EngPanel) -> [Item] {
        var out = [Item(kind: .main, modules: panel.mainPoles)]
        if panel.voltageRelay { out.append(Item(kind: .relay, modules: panel.phases == 3 ? 4 : 2)) }
        var used = Set<Int>()
        for circuit in panel.circuits where !used.contains(circuit.number) {
            if case .rcd(let number) = circuit.protection, let rcd = panel.rcds.first(where: { $0.number == number }) {
                out.append(Item(kind: .rcd(number), modules: rcd.modules))
                for member in panel.circuits where rcd.circuits.contains(member.number) && !used.contains(member.number) {
                    used.insert(member.number)
                    out.append(Item(kind: .circuit(member.number), modules: member.modules))
                }
            } else {
                used.insert(circuit.number)
                out.append(Item(kind: .circuit(circuit.number), modules: circuit.modules))
            }
        }
        return out
    }

    /// Автоматы, у которых на корпусе написан номинал («C16»): ввод и линии. На реле напряжения и УЗО такой надписи нет.
    static func breakers(_ panel: EngPanel) -> [Item] { items(panel).filter { $0.kind == .main || $0.circuit != nil } }

    /// По рейкам: на рейке не больше `perRow` модулей, аппарат пополам не делится.
    static func rows(_ items: [Item], perRow: Int = 12) -> [[Item]] {
        var rows: [[Item]] = []
        var room = 0
        for item in items {
            if rows.isEmpty || item.modules > room {
                rows.append([])
                room = max(perRow, item.modules)
            }
            rows[rows.count - 1].append(item)
            room -= item.modules
        }
        return rows
    }

    /// Какие линии погаснут, если выключить этот аппарат.
    static func off(_ item: Item, _ panel: EngPanel) -> [EngCircuit] {
        switch item.kind {
        case .main, .relay: return panel.circuits
        case .rcd(let number):
            let members = Set(panel.rcds.first { $0.number == number }?.circuits ?? [])
            return panel.circuits.filter { members.contains($0.number) }
        case .circuit(let number): return panel.circuits.filter { $0.number == number }
        }
    }

    /// Комнаты, где погаснет: по комнатам линий, без повторов.
    static func rooms(_ item: Item, _ panel: EngPanel) -> Set<UUID> {
        Set(off(item, panel).flatMap(\.rooms))
    }
}

// MARK: - Наклейки на щиток: лист A4, полоски в настоящий размер

/// Раскладка наклеек по листу, мм. Полоска одной рейки — цельная: её вырезают и клеят под автоматы.
struct PanelStickers: Hashable {
    struct Cell: Hashable {
        let item: PanelStrip.Item
        let x: Double
        let width: Double
    }

    struct Strip: Hashable {
        let page: Int
        let x: Double
        let y: Double
        let width: Double
        let cells: [Cell]
    }

    /// Лист A4 лёжа.
    static let sheet = (width: 297.0, height: 210.0)
    static let margin = 12.0
    /// Модуль DIN — 17,5 мм.
    static let module = 17.5
    static let stripHeight = 30.0
    /// Место под заголовок листа.
    static let head = 24.0
    static let gap = 10.0

    let strips: [Strip]
    var pages: Int { (strips.map(\.page).max() ?? 0) + 1 }

    init(_ panel: EngPanel, perRow: Int = 12) {
        var strips: [Strip] = []
        var page = 0
        var y = Self.margin + Self.head
        for row in PanelStrip.rows(PanelStrip.items(panel), perRow: perRow) {
            if y + Self.stripHeight > Self.sheet.height - Self.margin {
                page += 1
                y = Self.margin + Self.head
            }
            var x = 0.0
            var cells: [Cell] = []
            for item in row {
                let width = Double(item.modules) * Self.module
                cells.append(Cell(item: item, x: x, width: width))
                x += width
            }
            strips.append(Strip(page: page, x: Self.margin, y: y, width: x, cells: cells))
            y += Self.stripHeight + Self.gap
        }
        self.strips = strips
    }
}

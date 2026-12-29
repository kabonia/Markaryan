import Foundation

// MARK: - Приёмка комнаты: «1. Проверьте» → «2. Подпишите акт» на одних данных
//
// Раньше проверки (замеры, дефекты по фото) лежали отдельно, на этом iPhone, и акт их не видел: писал «Принято без
// замечаний» про комнату, где только что нашли пять трещин. Теперь проверка — запись объекта (`ObjectWorks.checks`),
// найденная проблема сразу становится замечанием этой комнаты с фото, а акт считает по тем же записям. Пока проверок
// нет, итог так и говорит: «Комнату ещё не проверяли».
// Только Foundation: проверяется тестами (Tests/Works). Фото и сохранение — AppStore+Works.swift.

// MARK: Что принимаем

/// Комната объекта или объект целиком (`roomID == nil`): акт можно подписать и там, где комнаты не снимали.
struct AcceptancePlace: Hashable, Identifiable {
    /// От вида места зависит чек‑лист: в санузле — вода, слив и гидроизоляция, в комнате — окна и батареи.
    enum Kind: String, Hashable, CaseIterable { case room, wet, kitchen, whole }

    var roomID: UUID?
    /// Название, как его видит человек.
    var name: String
    var kind: Kind = .room
    /// Без окна (прихожая, кладовая) пункты «Окна» и «Батареи» не спрашиваем.
    var windows = true
    /// Комнаты внутри — у объекта целиком: он осмотрен, когда осмотрена каждая, а не когда поставили галочку в одной.
    var rooms: [AcceptancePlace] = []

    var id: String { roomID?.uuidString ?? "whole" }
}

/// Пункт чек‑листа приёмки: что проверить и как — словами хозяина, без номеров норм.
struct AcceptancePoint: Hashable, Identifiable {
    let id: String
    /// Русские ключи каталога.
    let title: String
    let how: String
    /// Замеры, которые отвечают на этот же вопрос: померили ровность пола — пункт «Пол» проверен.
    var measures: [AcceptanceMeasureKind] = []

    static func list(for place: AcceptancePlace) -> [AcceptancePoint] {
        let ids: [String]
        switch place.kind {
        case .wet: ids = ["tile", "floor", "ceiling", "doors", "light", "water", "drain", "vent", "waterproof"]
        case .kitchen: ids = ["walls", "floor", "ceiling", "windows", "light", "sockets", "water", "drain", "vent"]
        case .whole: ids = ["walls", "floor", "ceiling", "doors", "windows", "light", "sockets", "water", "papers"]
        case .room: ids = ["walls", "floor", "ceiling", "skirting", "doors", "windows", "light", "sockets", "heating"]
        }
        let skip: Set<String> = place.windows || place.kind == .whole ? [] : ["windows", "heating"]
        return ids.filter { !skip.contains($0) }.compactMap { point($0) }
    }

    static func point(_ id: String) -> AcceptancePoint? { all.first { $0.id == id } }

    static let all: [AcceptancePoint] = [
        AcceptancePoint(id: "walls", title: "Стены", how: "Ровные, без трещин и пятен. Щель под ровной рейкой 2 м — не больше 2 мм.",
                        measures: [.flatnessWallPaint, .verticalWall]),
        AcceptancePoint(id: "tile", title: "Плитка", how: "Постучите: звук везде одинаковый. Швы одной ширины, края плиток вровень.",
                        measures: [.flatnessWallTile, .tileJoint, .tileLippage, .verticalWall]),
        AcceptancePoint(id: "floor", title: "Пол", how: "Не скрипит и не пружинит, у стен нет щелей.",
                        measures: [.flatnessFloorLaminate, .flatnessFloorTile, .slopeFloor]),
        AcceptancePoint(id: "ceiling", title: "Потолок", how: "Ровный, без трещин и подтёков.", measures: [.flatnessCeiling, .horizontalCeiling]),
        AcceptancePoint(id: "skirting", title: "Плинтусы и углы", how: "Прижаты к стене, стыки без щелей."),
        AcceptancePoint(id: "doors", title: "Двери", how: "Закрываются легко, не трутся, замок работает."),
        AcceptancePoint(id: "windows", title: "Окна", how: "Закрываются плотно, не дует, на стёклах нет царапин."),
        AcceptancePoint(id: "light", title: "Свет", how: "Включите все лампы и выключатели: ничего не мигает."),
        AcceptancePoint(id: "sockets", title: "Розетки", how: "Проверьте каждую зарядкой телефона. Не шатаются."),
        AcceptancePoint(id: "heating", title: "Батареи", how: "Тёплые сверху донизу, краны не текут."),
        AcceptancePoint(id: "water", title: "Вода", how: "Откройте краны на 5 минут: напор есть, под раковиной сухо."),
        AcceptancePoint(id: "drain", title: "Слив", how: "Вода уходит быстро, вокруг слива сухо."),
        AcceptancePoint(id: "vent", title: "Вытяжка", how: "Лист бумаги держится у решётки сам."),
        AcceptancePoint(id: "waterproof", title: "Гидроизоляция", how: "Есть фото до плитки. Пол заливали водой на сутки — внизу сухо."),
        AcceptancePoint(id: "papers", title: "Документы", how: "Схемы проводки и труб, чеки и гарантия у вас.")
    ]
}

extension AcceptancePoint {
    /// Одно действие — крупно, как скажет человек рядом. Русский ключ.
    var ask: String {
        switch id {
        case "walls": return "Проведите ладонью по стенам"
        case "tile": return "Постучите по плитке"
        case "floor": return "Пройдитесь по всему полу"
        case "ceiling": return "Посмотрите на потолок"
        case "skirting": return "Осмотрите плинтусы и углы"
        case "doors": return "Откройте и закройте двери"
        case "windows": return "Откройте и закройте окна"
        case "light": return "Включите весь свет"
        case "sockets": return "Вставьте зарядку в розетки"
        case "heating": return "Потрогайте батареи"
        case "water": return "Откройте воду"
        case "drain": return "Слейте полную раковину"
        case "vent": return "Приложите лист к вытяжке"
        case "waterproof": return "Попросите фото гидроизоляции"
        case "papers": return "Соберите документы"
        default: return title
        }
    }

    /// Сколько ждать, с: вода течёт, а мы засекаем.
    var seconds: Int? { id == "water" ? 300 : nil }

    /// Ролик `shelf-<имя>` — что проверяем; своего нет — значок.
    var clip: String? {
        switch id {
        case "walls": return "plaster"
        case "tile": return "tiles"
        case "floor": return "screed"
        case "papers": return "docs"
        case "skirting": return "ruler"
        default: return nil
        }
    }

    var symbol: String {
        switch id {
        case "walls": return "hand.raised"
        case "tile": return "square.grid.2x2"
        case "floor": return "shoeprints.fill"
        case "ceiling": return "arrow.up"
        case "skirting": return "square.bottomhalf.filled"
        case "doors": return "door.left.hand.open"
        case "windows": return "window.vertical.open"
        case "light": return "lightbulb"
        case "sockets": return "powerplug"
        case "heating": return "thermometer.medium"
        case "water": return "spigot"
        case "drain": return "drop"
        case "vent": return "wind"
        case "waterproof": return "photo.on.rectangle"
        case "papers": return "doc.text"
        default: return "checkmark"
        }
    }
}

extension RoomAcceptance {
    /// Какую проверку показать после этой: сначала следующие по списку, потом пропущенные раньше. nil — список пройден.
    func next(after id: String?) -> Point? {
        let at = id.flatMap { id in points.firstIndex { $0.id == id } } ?? -1
        return points.dropFirst(at + 1).first { $0.state == .empty } ?? points.prefix(max(0, at)).first { $0.state == .empty }
    }
}

/// Сколько удержать до исправления: доля платежа за каждое замечание. Это предложение приложения — договариваются люди.
enum ActHold {
    /// Мелочь — 1 %, исправить — 5 %, «не принимать» — весь платёж; остальное вместе — не больше трети.
    static func suggested(_ remarks: [Remark], payment: Double) -> Double? {
        let open = remarks.filter { !$0.isClosed }
        guard payment > 0, !open.isEmpty else { return nil }
        if open.contains(where: { $0.severity == .reject }) { return payment.rounded() }
        let share = min(0.3, open.reduce(0) { $0 + ($1.severity == .minor ? 0.01 : 0.05) })
        let step: Double = payment >= 100_000 ? 500 : 100
        return min(payment, max(step, (payment * share / step).rounded() * step))
    }
}

// MARK: Проверка

/// Мм или дюймы — по переключателю «м / ft» (Units.imperial), числа — как у Units.length.
enum AcceptanceUnits {
    static var locale: Locale { AppLanguage.isRussian ? Locale(identifier: "ru_RU") : .current }
    static func text(_ mm: Double, perMeter: Bool = false) -> String {
        AcceptanceMeasure.format(mm: mm, perMeter: perMeter, imperial: Units.imperial, locale: locale, mmLabel: "мм".tr, perMeterLabel: "мм/м".tr)
    }
    static func unit(perMeter: Bool) -> String { Units.imperial ? (perMeter ? "″/ft" : "″") : (perMeter ? "мм/м".tr : "мм".tr) }
}

/// Одна проверка комнаты: замер, дефект на фото, пункт чек‑листа, сравнение с планом или «осмотрел сам».
struct AcceptanceCheck: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        /// Замер числом: ровность, вертикаль, шов.
        case flatness
        /// Фото, по которому искали дефекты.
        case defect
        /// Пункт чек‑листа (`point`).
        case point
        /// Сравнение скана готовой комнаты с планом.
        case plan
        /// «Осмотрел сам, замечаний нет».
        case look

        /// Вид из новой версии — просто осмотр: проверка не теряется.
        init(from decoder: Decoder) throws {
            self = Kind(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .look
        }
    }

    var id = UUID()
    var kind: Kind
    /// Название комнаты текстом (у проверок прошлых версий есть только оно).
    var room: String
    var title: String
    var detail: String
    var norm: String
    var ok: Bool
    /// Снимок прошлых версий в папке Acceptance; новые проверки ссылаются на фото объекта (`photoID`).
    var imageFile: String?
    var date = Date()
    /// Проблему исправили. У проверки с замечанием — то же, что «закрыто» у замечания (`ObjectWorks.tidy`).
    var fixed = false
    /// Замер в мм: вид проверки (`AcceptanceMeasureKind.rawValue`), отклонение и допуск. У старых записей и фото-дефектов — nil.
    var measure: String? = nil
    var deviationMm: Double? = nil
    var toleranceMm: Double? = nil
    /// Замер лидаром iPhone (точность ±2 мм); ручные замеры рейкой, уровнем, щупом — nil.
    var lidar: Bool? = nil
    /// Комната объекта; nil — объект целиком или комнату по названию не нашли.
    var roomID: UUID? = nil
    /// Фото объекта (ProjectPhoto): уходит в резервную копию вместе с объектом.
    var photoID: UUID? = nil
    /// Замечание, которое появилось из этой проверки.
    var remarkID: UUID? = nil
    /// Пункт чек‑листа (`AcceptancePoint.id`).
    var point: String? = nil
}

extension AcceptanceCheck {
    // Поле за полем: проверки прошлых версий и соавторов читаются все.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .look
        room = (try? c.decodeIfPresent(String.self, forKey: .room)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        detail = (try? c.decodeIfPresent(String.self, forKey: .detail)) ?? ""
        norm = (try? c.decodeIfPresent(String.self, forKey: .norm)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? true
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        imageFile = (try? c.decodeIfPresent(String.self, forKey: .imageFile)) ?? nil
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? Date()
        fixed = (try? c.decodeIfPresent(Bool.self, forKey: .fixed)) ?? false
        measure = (try? c.decodeIfPresent(String.self, forKey: .measure)) ?? nil
        deviationMm = (try? c.decodeIfPresent(Double.self, forKey: .deviationMm)) ?? nil
        toleranceMm = (try? c.decodeIfPresent(Double.self, forKey: .toleranceMm)) ?? nil
        lidar = (try? c.decodeIfPresent(Bool.self, forKey: .lidar)) ?? nil
        roomID = (try? c.decodeIfPresent(UUID.self, forKey: .roomID)) ?? nil
        photoID = (try? c.decodeIfPresent(UUID.self, forKey: .photoID)) ?? nil
        remarkID = (try? c.decodeIfPresent(UUID.self, forKey: .remarkID)) ?? nil
        point = (try? c.decodeIfPresent(String.self, forKey: .point)) ?? nil
    }

    var measureKind: AcceptanceMeasureKind? { measure.flatMap(AcceptanceMeasureKind.init(rawValue:)) }

    /// Проблема, которую ещё не исправили.
    var isOpen: Bool { !ok && !fixed }

    /// Пункт для рейтинга подрядчика: замер числами или неисправленное замечание по фото. Исправленное не отправляется
    /// (так и написано в «Что уйдёт»), остальное тоже.
    var item: AcceptanceItem? {
        guard !fixed else { return nil }
        if let measure, let deviationMm, let toleranceMm { return AcceptanceItem(kind: measure, deviationMm: deviationMm, toleranceMm: toleranceMm) }
        if kind == .defect && !ok { return AcceptanceItem(kind: AcceptanceItem.defectKind) }
        return nil
    }

    /// «Отклонение 3,5 мм, по норме до 2 мм» в мм или дюймах — как выбрано в «м / ft».
    var measureText: String? {
        guard let deviationMm, let toleranceMm else { return nil }
        let per = measureKind?.perMeter ?? false
        return String(format: "Отклонение %@, по норме до %@".tr, AcceptanceUnits.text(deviationMm, perMeter: per), AcceptanceUnits.text(toleranceMm, perMeter: per))
    }

    /// Замер в акт: вид проверки, комната, отклонение против допуска.
    static func measured(_ kind: AcceptanceMeasureKind, room: String, deviationMm: Double, detail: String? = nil, lidar: Bool = false) -> AcceptanceCheck {
        let ok = AcceptanceMeasure.ok(deviationMm: deviationMm, toleranceMm: kind.toleranceMm)
        return AcceptanceCheck(kind: .flatness, room: room, title: "\(kind.title.tr): \(ok ? "в норме".tr : "отклонение".tr)",
                               detail: detail ?? String(format: "Замер: %@".tr, kind.tool.tr), norm: kind.norm, ok: ok,
                               measure: kind.rawValue, deviationMm: deviationMm, toleranceMm: kind.toleranceMm, lidar: lidar ? true : nil)
    }

    /// Пункт чек‑листа с галочкой или с проблемой.
    static func pointCheck(_ point: AcceptancePoint, room: String, ok: Bool) -> AcceptanceCheck {
        AcceptanceCheck(kind: .point, room: room, title: point.title, detail: point.how, norm: "", ok: ok, point: point.id)
    }

    /// «Осмотрел сам, замечаний нет» — вместо замеров и чек‑листа.
    static func looked(room: String) -> AcceptanceCheck {
        AcceptanceCheck(kind: .look, room: room, title: "Осмотрел сам, замечаний нет", detail: "", norm: "Визуальный осмотр", ok: true)
    }

    /// Показание уровня — одна точка одной стены, а не осмотр: чек‑лист комнаты оно не закрывает.
    static func reading(room: String, title: String, detail: String) -> AcceptanceCheck {
        AcceptanceCheck(kind: .look, room: room, title: title, detail: detail, norm: "", ok: true)
    }

    /// Хозяин осмотрел место сам. Записи с подробностями (показание уровня, вид из новой версии) — просто проверки.
    var isWholeLook: Bool { kind == .look && detail.isEmpty }

    /// Старые замеры лидаром хранили норму с номером таблицы СП — номера таблиц не пишем: такие подписи заменяем
    /// ориентиром того же вида проверки (он переведён), остальные тексты не трогаем.
    static func plainNorm(_ norm: String) -> String {
        let old: [String: AcceptanceMeasureKind] = [
            "СП 71.13330.2017, табл. 7.5 — высококачественная штукатурка: неровности до 2 мм, вертикаль до 1 мм на 1 м": .flatnessWallPaint,
            "СП 71.13330.2017, табл. 7.4/7.5 — основание под плитку: неровности до 3 мм на 2 м": .flatnessWallTile,
            "СП 71.13330.2017, табл. 8.5 — просвет под 2‑метровой рейкой до 2 мм (ламинат, паркет, линолеум)": .flatnessFloorLaminate,
            "СП 71.13330.2017, табл. 8.5 — просвет под 2‑метровой рейкой до 4 мм (плитка)": .flatnessFloorTile,
            "СП 71.13330.2017, табл. 7.5 — неровности до 2 мм, горизонталь до 1 мм на 1 м": .flatnessCeiling,
        ]
        if let kind = old[norm] { return kind.norm }
        guard norm.hasPrefix("СП 71.13330.2017, табл."), let dash = norm.range(of: " — ") else { return norm }
        return "ориентир по СП 71.13330.2017: " + norm[dash.upperBound...]
    }
}

/// Ответ поиска дефектов по фото.
struct DefectReading: Codable {
    struct Defect: Codable, Hashable { var title: String; var severity: String; var norm: String?; var fix: String?; var x: Double?; var y: Double?
        /// Рамка вокруг дефекта: ширина и высота, тоже от 0 до 1000; старый ответ — без неё.
        var w: Double? = nil
        var h: Double? = nil
        /// Номер снимка с 0, когда искали сразу на нескольких.
        var photo: Int? = nil }
    var defects: [Defect]
    var summary: String?

    /// Найденное — по своим снимкам. Снимки посчитали с единицы или назвали номер, которого нет, — найденное всё равно не теряем.
    func split(_ count: Int) -> [DefectReading] {
        let numbers = defects.map { $0.photo ?? 0 }, first = numbers.contains(count) && !numbers.contains(0) ? 1 : 0
        return (0..<count).map { index in DefectReading(defects: defects.filter { min(max(($0.photo ?? 0) - first, 0), count - 1) == index }, summary: summary) }
    }
}

extension Remark.Severity {
    /// Серьёзность из ответа ИИ.
    init(defect: String) {
        switch defect {
        case "критично": self = .reject
        case "косметика": self = .minor
        default: self = .fix
        }
    }
}

// MARK: Состояние комнаты

/// Где комната на пути приёмки. Одна функция на строку комнаты, чек‑лист, акт, плитку «Приёмка» и этап объекта.
struct RoomAcceptance: Equatable {
    enum State: Equatable {
        /// Комнату ещё не проверяли: итог в акт не подставляем.
        case notChecked
        /// Проверили, есть открытые замечания.
        case remarks
        /// Проверили, замечаний нет — можно подписывать.
        case clean
        /// Подписал хозяин, ждём мастера.
        case waitsExecutor
        /// Подписал мастер, ждём хозяина.
        case waitsOwner
        /// Две подписи.
        case accepted
    }

    enum PointState: String, Equatable { case empty, ok, problem }

    struct Point: Equatable, Identifiable {
        var point: AcceptancePoint
        var state: PointState
        /// Замечание этого пункта (открыть с чек‑листа): открытое, а если всё исправлено — последнее закрытое.
        var remarkID: UUID?
        /// Стоит отметка «В порядке», и её можно снять. Пункт бывает готов и без неё — по замеру или закрытому замечанию.
        var marked = false
        var id: String { point.id }
    }

    var place: AcceptancePlace
    var state: State
    var points: [Point]
    /// Последняя проверка; nil — не проверяли.
    var checkedAt: Date?
    /// Для акта: сколько проверено и сколько из этого в порядке.
    var checked: Int
    var passed: Int
    /// «Осмотрел сам, замечаний нет»: по списку уже не идём.
    var looked = false
    /// Замечания места по номерам: открытые у мастера и исправленные, которые ждут хозяина.
    var open: [Remark]
    var toCheck: [Remark]
    var closed: [Remark]
    /// Проблемы проверок без своего замечания (так бывает у проверок, пришедших от соавтора): в итог они тоже входят.
    var problems: [String] = []
    /// Акт с подписью или правкой человека; пустой черновик сюда не попадает.
    var act: RoomAcceptanceAct?

    /// «9 проверок. Готово 6.»
    var pointsDone: Int { points.filter { $0.state != .empty }.count }
    var isChecked: Bool { checkedAt != nil }
    /// Список пройден весь — или человек осмотрел сам.
    var isListDone: Bool { looked || pointsDone >= points.count }
    /// Незакрытые: и у мастера, и ждущие проверки.
    var unresolved: [Remark] { (toCheck + open).sorted { $0.number < $1.number } }
    /// «Не принимать»: пока такое не исправлено, итог — «Не принято».
    var rejects: [Remark] { unresolved.filter { $0.severity == .reject } }

    /// Почему сейчас нельзя просто подписать; nil — можно.
    enum SignQuestion: Equatable {
        /// Спросить: «Проверить комнату» или «Осмотрел сам, замечаний нет».
        case notChecked
        /// Есть замечания «Не принимать» — переспросить перед подписью.
        case rejects(Int)
        /// Список пройден не весь: «Продолжить проверку» или подписать так.
        case unfinished(done: Int, total: Int)
    }
    var signQuestion: SignQuestion? {
        if !isChecked { return .notChecked }
        if !rejects.isEmpty { return .rejects(rejects.count) }
        return isListDone ? nil : .unfinished(done: pointsDone, total: points.count)
    }

    /// Итог словами — то, что приложение подставляет в акт.
    func verdict(day: (Date) -> String = RoomAcceptance.day) -> String {
        guard isChecked else { return (place.roomID == nil ? "Объект ещё не проверяли" : "Комнату ещё не проверяли").tr }
        func list(_ remarks: [Remark]) -> String {
            remarks.map { remark in
                remark.title + (remark.due.map { " (" + String(format: "срок %@".tr, day($0)) + ")" } ?? "")
            }.joined(separator: "; ")
        }
        if !rejects.isEmpty { return String(format: "Не принято. Сначала исправить: %@".tr, list(rejects)) }
        if !unresolved.isEmpty || !problems.isEmpty {
            let all = [unresolved.isEmpty ? nil : list(unresolved), problems.isEmpty ? nil : problems.joined(separator: "; ")]
            return String(format: "Принято с замечаниями: %@".tr, all.compactMap { $0 }.joined(separator: "; "))
        }
        return "Принято без замечаний".tr
    }

    /// Пришли за актом (из «Документов»): проверка начата или кто‑то уже подписал — открыть сразу «2. Подпишите акт».
    var opensAtSign: Bool { isChecked || act != nil }

    /// Какое место открыть первым: ждёт нашей подписи или проверки исправленного → приёмка по графику сегодня → начали и
    /// не закончили → ещё не проверяли → ждём мастера → уже принято. `planned` — `AcceptancePlace.id` приёмок на сегодня.
    static func first(_ list: [RoomAcceptance], planned: Set<String> = []) -> AcceptancePlace? {
        func rank(_ item: RoomAcceptance) -> Int {
            switch item.state {
            case .waitsOwner: return 0
            case .waitsExecutor: return 4
            case .accepted: return 5
            case .notChecked, .remarks, .clean:
                if !item.toCheck.isEmpty { return 0 }
                return planned.contains(item.place.id) ? 1 : (item.state == .notChecked ? 3 : 2)
            }
        }
        return list.enumerated().min { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }?.element.place
    }

    /// Где место на пути приёмки — одной строкой: список комнат, страница комнаты, карточка «2. Подпишите акт».
    func line(day: (Date) -> String = RoomAcceptance.day) -> String {
        switch state {
        case .notChecked, .remarks:
            // Мастер исправил и ждёт нас — это важнее, чем «ещё не проверяли» остальное.
            if !toCheck.isEmpty { return String(format: "исправлено, проверьте: %lld".tr, toCheck.count) }
            return state == .notChecked ? "ещё не проверяли".tr : String(format: "замечаний: %lld".tr, unresolved.count + problems.count)
        case .clean: return "замечаний нет — можно подписать".tr
        case .waitsExecutor: return "ждём подпись мастера".tr
        case .waitsOwner: return "ждёт вашей подписи".tr
        case .accepted: return act?.signedAt.map { String(format: "принято %@".tr, day($0)) } ?? "принято".tr
        }
    }

    /// Что сейчас главное — жёлтая кнопка внизу приёмки.
    enum Action: Equatable {
        /// Начать или продолжить проверку по списку.
        case check(done: Int, total: Int)
        /// Мастер исправил — проверить.
        case verify(Int)
        case sendRemarks(Int)
        case sign
        /// Хозяин подписал — дать телефон мастеру.
        case askSign
        case sendAct

        /// Уже переведено.
        var title: String {
            switch self {
            case .check(let done, let total):
                return done == 0 ? "Начать проверку".tr : String(format: "Продолжить проверку · %lld из %lld".tr, done, total)
            case .verify(let count): return String(format: "Проверить исправленное: %lld".tr, count)
            case .sendRemarks(let count): return String(format: "Отправить мастеру: %lld".tr, count)
            case .sign: return "Подписать акт".tr
            case .askSign: return "Дать подписать мастеру".tr
            case .sendAct: return "Отправить акт".tr
            }
        }
    }

    var action: Action {
        switch state {
        case .waitsOwner: return .sign
        case .waitsExecutor: return .askSign
        case .accepted: return .sendAct
        case .notChecked, .remarks, .clean: break
        }
        // Мастер ждёт нашей проверки — раньше списка; найденное отправляем, когда список пройден, одним сообщением.
        if !toCheck.isEmpty { return .verify(toCheck.count) }
        if !isListDone { return .check(done: pointsDone, total: points.count) }
        let unsent = open.filter(\.needsSending).count
        return unsent > 0 ? .sendRemarks(unsent) : .sign
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
}

extension ObjectWorks {
    /// Проверки места; у объекта целиком — все.
    func checks(in place: AcceptancePlace) -> [AcceptanceCheck] {
        guard let id = place.roomID else { return checks }
        return checks.filter { $0.roomID == id }
    }

    /// Замечания места по номерам; у объекта целиком — все: один акт на квартиру должен видеть каждое.
    func remarks(in place: AcceptancePlace) -> [Remark] {
        let list = place.roomID == nil ? remarks : remarks.filter { $0.roomID == place.roomID }
        return list.sorted { $0.number < $1.number }
    }

    /// Акты места, новые первыми.
    func acts(of place: AcceptancePlace) -> [RoomAcceptanceAct] {
        acts.filter { $0.roomID == place.roomID }.sorted { ($0.signedAt ?? $0.date) > ($1.signedAt ?? $1.date) }
    }

    /// С актом закончили: подписали оба или то, из‑за чего не приняли, уже исправлено — тогда нужен новый акт.
    func isSettled(_ act: RoomAcceptanceAct) -> Bool {
        if act.signedByBoth { return true }
        guard act.refused else { return false }
        let ids = Set(act.remarkIDs)
        return !remarks.contains { ids.contains($0.id) && $0.severity == .reject && !$0.isClosed }
    }

    /// Акт, с которым сейчас работают: ещё не подписанный обоими, а если такого нет — последний подписанный.
    /// Черновик, в котором человек ничего не сделал, актом не считаем.
    func currentAct(of place: AcceptancePlace) -> RoomAcceptanceAct? {
        let list = acts(of: place).filter { !$0.isDraft }
        if let active = list.first(where: { !isSettled($0) }) { return active }
        // Последний акт — «Не принято»: он остаётся в списке актов, а приёмка комнаты продолжается.
        return list.first.flatMap { $0.refused ? nil : $0 }
    }

    /// Когда закончилась прошлая приёмка места (две подписи под прежним актом): новые проверки считаем с этого дня.
    /// «Не принято» приёмку не заканчивает — проверки до него остаются в счёте.
    func acceptedBefore(_ place: AcceptancePlace, except act: UUID?) -> Date? {
        acts(of: place).filter { $0.signedByBoth && !$0.refused && $0.id != act }.compactMap(\.signedAt).max()
    }

    /// Состояние приёмки места. `renewed` — человек начал новый акт после подписанного: прежние проверки не в счёт.
    func acceptance(of place: AcceptancePlace, renewed: Bool = false) -> RoomAcceptance {
        let act = renewed ? nil : currentAct(of: place)
        let since: Date? = act?.signedByBoth == true ? nil : acceptedBefore(place, except: act?.id)
        let checks = checks(in: place).filter { check in since.map { check.date > $0 } ?? true }
        let remarks = remarks(in: place).filter { remark in
            guard let since else { return true }
            return !remark.isClosed || (remark.closedAt ?? remark.createdAt) > since
        }

        // Замечание закрыли, а потом вернули в работу — его проверка снова с проблемой, даже если отмечена «исправлено».
        let open = Set(remarks.filter { !$0.isClosed }.map(\.id))
        func hasOpenRemark(_ check: AcceptanceCheck) -> Bool { check.remarkID.map(open.contains) ?? false }
        func isProblem(_ check: AcceptanceCheck) -> Bool { check.isOpen || hasOpenRemark(check) }

        let points = AcceptancePoint.list(for: place).map { point -> RoomAcceptance.Point in
            // Пункт отвечен галочкой или замером того же самого. Объект целиком проверяют отдельно: галочка в одной комнате
            // на вопрос «Стены во всей квартире» не отвечает, а вот открытая проблема любой комнаты — отвечает.
            let own = checks.filter { check in
                guard place.roomID != nil || check.roomID == nil || isProblem(check) else { return false }
                return check.point == point.id || (check.measureKind.map { point.measures.contains($0) } ?? false)
            }
            guard !own.isEmpty else { return RoomAcceptance.Point(point: point, state: .empty) }
            let problem = own.filter(isProblem).max { $0.date < $1.date }
            let shown = problem ?? own.filter { $0.remarkID != nil }.max { $0.date < $1.date }
            return RoomAcceptance.Point(point: point, state: problem == nil ? .ok : .problem, remarkID: shown?.remarkID,
                                        marked: own.contains { $0.ok && $0.point == point.id })
        }

        // «Проверено пунктов»: пункт чек‑листа — один, сколько бы проблем в нём ни нашли; замер, фото и замечание, записанное
        // руками, — каждое само по себе. «В порядке» — без открытой проблемы.
        let marks = Dictionary(grouping: checks.filter { $0.kind == .point }) { ($0.roomID?.uuidString ?? "") + "|" + ($0.point ?? "") }
        let others = checks.filter { $0.kind != .point }
        let manual = remarks.filter { remark in !checks.contains { $0.remarkID == remark.id } }
        let checked = marks.count + others.count + manual.count
        let failed = marks.values.filter { $0.contains(where: isProblem) }.count + others.filter(isProblem).count
            + manual.filter { !$0.isClosed }.count

        // Осмотрено ли место. Комната — любой проверкой; объект целиком — своей или когда осмотрена каждая комната: одна
        // галочка на кухне не повод писать «Принято без замечаний» про всю квартиру.
        let inside = place.roomID == nil ? place.rooms.map { acceptance(of: $0) } : []
        /// Когда комнату осмотрели: хозяин принял её актом или её проверяли (`fully` — прошли весь её список).
        func seen(_ room: RoomAcceptance, fully: Bool) -> Date? {
            let signed = room.act.flatMap { $0.acceptsRoom ? $0.ownerSignedAt ?? $0.signedAt : nil }
            let looked = fully && !room.isListDone ? nil : room.checkedAt
            return [signed, looked].compactMap { $0 }.filter { date in since.map { date > $0 } ?? true }.max()
        }
        let visits = inside.map { seen($0, fully: false) }
        let inspected = place.roomID != nil ? !checks.isEmpty
            : checks.contains { $0.roomID == nil } || (!visits.isEmpty && visits.allSatisfy { $0 != nil })
        let looked = checks.contains { $0.isWholeLook && $0.roomID == place.roomID }
            || (!inside.isEmpty && inside.allSatisfy { seen($0, fully: true) != nil })

        let state: RoomAcceptance.State
        if let act, act.signedByBoth { state = .accepted }
        else if act?.ownerSignature != nil { state = .waitsExecutor }
        else if act?.executorSignature != nil { state = .waitsOwner }
        else if !inspected { state = .notChecked }
        else { state = failed > 0 ? .remarks : .clean }

        return RoomAcceptance(place: place, state: state, points: points, checkedAt: inspected ? (checks.map(\.date) + visits.compactMap { $0 }).max() : nil,
                              checked: checked, passed: max(0, checked - failed), looked: looked,
                              open: remarks.filter { !$0.isClosed && !$0.awaitsCheck }, toCheck: remarks.filter(\.awaitsCheck),
                              closed: remarks.filter(\.isClosed),
                              problems: checks.filter { $0.isOpen && !hasOpenRemark($0) }.map { RemarkDraft(check: $0).title }, act: act)
    }

    /// Последнее слово хозяина о месте (nil — объект целиком): подписал «Принято» — принято, подписал после этого «Не
    /// принято» — снова нет.
    func isAccepted(_ room: UUID?) -> Bool {
        acts.filter { $0.roomID == room && $0.ownerSignature != nil }
            .max { ($0.ownerSignedAt ?? $0.date) < ($1.ownerSignedAt ?? $1.date) }?.acceptsRoom ?? false
    }

    /// Хозяин принял каждую комнату или весь объект одним актом — этап «Приёмка» пройден.
    func allAccepted(rooms: [UUID]) -> Bool {
        isAccepted(nil) || (!rooms.isEmpty && rooms.allSatisfy { isAccepted($0) })
    }

    /// Когда приняли объект: день, когда хозяин подписал акт на всё или последнюю комнату. С него идёт гарантия.
    func acceptedAt(rooms: [UUID]) -> Date? {
        func first(_ room: UUID?) -> Date? { acts.filter { $0.roomID == room && $0.acceptsRoom }.compactMap { $0.ownerSignedAt ?? $0.signedAt }.min() }
        if isAccepted(nil) { return first(nil) }
        return allAccepted(rooms: rooms) ? rooms.compactMap(first).max() : nil
    }

    /// Гарантия по подписанным договорам, месяцев; nil — подписанных нет.
    var signedWarranty: Int? { contracts.filter(\.isSigned).map(\.warrantyMonths).filter { $0 > 0 }.max() }
}

// MARK: Запись проверки

/// Кто исправляет замечание.
struct RemarkWorker: Equatable {
    var id: UUID?
    var name: String
}

extension ObjectWorks {
    /// Записать проверку места. Проблема сразу становится замечанием этой комнаты с тем же фото; возвращается замечание
    /// (новое или прежнее по этому пункту), у проверки без проблем — nil.
    @discardableResult
    mutating func record(_ check: AcceptanceCheck, in place: AcceptancePlace, photo: UUID? = nil, draft: RemarkDraft? = nil,
                         worker: RemarkWorker? = nil, due: Date? = nil) -> Remark? {
        defer { tidy() }
        var check = check
        check.roomID = place.roomID
        if place.roomID != nil || check.room.isEmpty { check.room = place.name }
        if let photo { check.photoID = photo }

        if let point = check.point {
            let since = acceptedBefore(place, except: nil) ?? .distantPast
            let old = checks.filter { $0.point == point && $0.roomID == check.roomID && $0.date > since }
            if check.ok {
                settle(old, by: check)
                return nil
            }
            // Слова сравнения с планом составляет приложение: каждый новый скан — о той же проблеме.
            let words = check.kind == .plan ? nil : draft
            if let id = sameProblem(old, draft: words, photo: check.photoID ?? draft?.photo) {
                // Та же проблема, что уже записана: второе замечание не заводим; закрытое возвращаем в работу.
                checks.removeAll { item in (item.ok || item.remarkID == id) && old.contains { $0.id == item.id } }
                check.remarkID = id
                checks.insert(check, at: 0)
                change(id) { remark in
                    remark.checkID = check.id
                    if remark.isClosed { remark.giveBack(note: draft?.detail ?? "", photo: photo ?? draft?.photo, at: check.date) }
                }
                if let words { enrich(id, with: words, at: check.date) }
                return remark(id)
            }
            // Была галочка «в порядке», теперь — новая проблема; другие проблемы этого пункта остаются.
            checks.removeAll { item in item.ok && old.contains { $0.id == item.id } }
        }
        guard !check.ok, !check.fixed else {
            checks.insert(check, at: 0)
            return nil
        }
        var next = draft ?? RemarkDraft(check: check)
        next.roomID = place.roomID
        next.room = place.roomID == nil ? next.room : place.name
        if next.photo == nil { next.photo = check.photoID }
        if next.assigneeID == nil, next.assignee.isEmpty, let worker {
            next.assigneeID = worker.id
            next.assignee = worker.name
        }
        if next.due == nil { next.due = due }
        let remark = add(next, checkID: check.id, at: check.date)
        check.remarkID = remark.id
        checks.insert(check, at: 0)
        return remark
    }

    /// «В порядке»: пункт чек‑листа один, и отметка у него одна; открытые замечания пункта она закрывает. Проверки с
    /// проблемой остаются историей: снимут отметку — вернутся вместе с замечанием. `old` — прежние проверки пункта.
    private mutating func settle(_ old: [AcceptanceCheck], by mark: AcceptanceCheck) {
        var mark = mark
        let ids = Set(old.map(\.id))
        // Проблема без своего замечания (пришла от соавтора) получает его здесь: закроется с остальными и так же вернётся.
        for index in checks.indices where ids.contains(checks[index].id) && checks[index].isOpen && checks[index].remarkID == nil {
            checks[index].remarkID = add(RemarkDraft(check: checks[index]), checkID: checks[index].id, at: checks[index].date).id
        }
        let linked = checks.filter { ids.contains($0.id) }.compactMap(\.remarkID)
        let open = remarks.indices.filter { linked.contains(remarks[$0].id) && !remarks[$0].isClosed }
        // Отметка уже стоит, и с тех пор ничего не нашли: она помнит, какие замечания закрыла, — вторая не нужна.
        if mark.kind == .point, open.isEmpty, old.contains(where: \.ok) { return }
        for at in open { remarks[at].accept(at: mark.date) }
        if mark.kind == .plan {
            // Новый скан заменяет прежний, а замечание остаётся при нём: вернут в работу — снова «не по плану».
            mark.remarkID = linked.first
            checks.removeAll { ids.contains($0.id) }
        } else {
            checks.removeAll { $0.ok && ids.contains($0.id) }
        }
        checks.insert(mark, at: 0)
    }

    /// Замечание о той же проблеме среди прежних отметок пункта. Без своих слов — последнее, открытое первым; со словами —
    /// с тем же названием и местом. Второй «Скол» с другим снимком — другая проблема, если первый ещё не исправили.
    private func sameProblem(_ old: [AcceptanceCheck], draft: RemarkDraft?, photo: UUID?) -> UUID? {
        func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let known = old.sorted { a, b in (a.isOpen ? 1 : 0, a.date) > (b.isOpen ? 1 : 0, b.date) }
            .compactMap { check in check.remarkID.flatMap { remark($0) } }
        guard let draft else { return known.first?.id }
        return known.first { remark in
            plain(remark.title) == plain(draft.title) && plain(remark.place) == plain(draft.place)
                && (remark.isClosed || photo == nil || remark.beforePhoto == nil || remark.beforePhoto == photo)
        }?.id
    }

    /// Ту же проблему отметили ещё раз и вписали новое — подробности, срок, фото, мастера: оно не теряется. Важность —
    /// большая из двух: «Не принимать» случайно не станет обычным замечанием.
    private mutating func enrich(_ id: UUID, with draft: RemarkDraft, at date: Date) {
        guard let remark = remark(id) else { return }
        var next = RemarkDraft(remark)
        if !draft.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { next.detail = draft.detail }
        if next.photo == nil { next.photo = draft.photo }
        if draft.due != nil { next.due = draft.due }
        if draft.assigneeID != nil || !draft.assignee.isEmpty { (next.assigneeID, next.assignee) = (draft.assigneeID, draft.assignee) }
        let weight = Remark.Severity.allCases
        if (weight.firstIndex(of: draft.severity) ?? 0) > (weight.firstIndex(of: next.severity) ?? 0) { next.severity = draft.severity }
        edit(id, with: next, at: date)
    }

    /// Снять ошибочную отметку «В порядке»: всё как до неё. Замечания, которые закрыла она, снова там, где были; закрытые
    /// раньше остаются закрытыми.
    mutating func uncheck(_ point: AcceptancePoint, in place: AcceptancePlace) {
        let since = acceptedBefore(place, except: nil) ?? .distantPast
        let marked = checks.filter { $0.ok && $0.point == point.id && $0.roomID == place.roomID && $0.date > since }
        checks.removeAll { check in marked.contains { $0.id == check.id } }
        for mark in marked {
            // Отметка закрывает замечания своим временем — по нему их и узнаём.
            for at in remarks.indices where remarks[at].closedAt == mark.date && remarks[at].roomID == mark.roomID { remarks[at].undoAccept() }
        }
        tidy()
    }

    /// Ответ поиска дефектов: каждый дефект — проверка и замечание с этим фото; дефектов нет — проверка «в порядке».
    @discardableResult
    mutating func record(_ reading: DefectReading, in place: AcceptancePlace, photo: UUID?, worker: RemarkWorker? = nil, due: Date? = nil,
                         date: Date = Date()) -> [Remark] {
        guard !reading.defects.isEmpty else {
            var clean = AcceptanceCheck(kind: .defect, room: place.name, title: "Дефектов не видно", detail: reading.summary ?? "По фото замечаний нет",
                                        norm: "Визуальный осмотр", ok: true)
            clean.date = date
            record(clean, in: place, photo: photo)
            return []
        }
        var added: [Remark] = []
        for (index, defect) in reading.defects.enumerated() {
            var check = AcceptanceCheck(kind: .defect, room: place.name, title: "\(index + 1). \(defect.title)",
                                        detail: defect.severity.tr + (defect.fix.map { " · " + String(format: "исправить: %@".tr, $0) } ?? ""),
                                        norm: defect.norm ?? "Визуальный осмотр", ok: false)
            check.date = date
            var draft = RemarkDraft(check: check)
            draft.title = defect.title
            draft.severity = Remark.Severity(defect: defect.severity)
            // Номер кружка на фото: на одном снимке бывает несколько дефектов.
            if reading.defects.count > 1 { draft.place = String(format: "точка %lld на фото".tr, index + 1) }
            draft.detail = [defect.fix.map { String(format: "Как исправить: %@".tr, $0) }, defect.norm].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: "\n")
            if let remark = record(check, in: place, photo: photo, draft: draft, worker: worker, due: due) { added.append(remark) }
        }
        return added
    }

    /// Сравнение скана готовой комнаты с планом — одна проверка приёмки. Что не по плану — одно замечание со списком, а не
    /// десять отдельных: стены и проёмы мастер правит вместе. Новый скан заменяет прежний: сошлось — замечание закрыто.
    @discardableResult
    mutating func recordPlan(_ differences: [String], compared: Int, in place: AcceptancePlace, photo: UUID? = nil, worker: RemarkWorker? = nil,
                             date: Date = Date()) -> Remark? {
        var check = AcceptanceCheck(kind: .plan, room: place.name, title: differences.isEmpty ? "Размеры по плану" : "Размеры не по плану",
                                    detail: String(format: "Сравнили размеров: %lld".tr, compared), norm: "", ok: differences.isEmpty)
        check.date = date
        check.point = "plan"
        guard !differences.isEmpty else {
            record(check, in: place, photo: photo)
            return nil
        }
        var draft = RemarkDraft(title: "Размеры не по плану".tr)
        draft.detail = differences.joined(separator: "\n")
        guard let remark = record(check, in: place, photo: photo, draft: draft, worker: worker) else { return nil }
        if remark.detail != draft.detail {
            change(remark.id) { next in
                next.detail = draft.detail
                if let photo { next.beforePhoto = photo }
                if next.sentAt != nil { next.editedAt = date }
            }
        }
        return self.remark(remark.id)
    }

    /// «Исправлено» / «Не исправлено» у проверки — вместе с её замечанием.
    mutating func setFixed(check id: UUID, _ fixed: Bool, at date: Date = Date()) {
        guard let index = checks.firstIndex(where: { $0.id == id }) else { return }
        checks[index].fixed = fixed
        guard let remarkID = checks[index].remarkID, let at = remarks.firstIndex(where: { $0.id == remarkID }) else { return }
        if fixed, !remarks[at].isClosed { remarks[at].accept(at: date) }
        if !fixed, remarks[at].isClosed { remarks[at].giveBack(at: date) }
    }

    /// Убрать проверку. Замечание, которое ещё никому не отправляли, уходит вместе с ней; отправленное остаётся:
    /// мастер его уже видел. Возвращает, что вернёт «Отменить».
    @discardableResult
    mutating func removeCheck(_ id: UUID) -> RemovedCheck? {
        guard let index = checks.firstIndex(where: { $0.id == id }) else { return nil }
        var removed = RemovedCheck(check: checks.remove(at: index), index: index)
        guard let remarkID = removed.check.remarkID, let at = remarks.firstIndex(where: { $0.id == remarkID }) else { return removed }
        if remarks[at].status == .open, remarks[at].sentAt == nil {
            removed.remark = remarks.remove(at: at)
            removed.remarkIndex = at
        } else {
            remarks[at].checkID = nil
        }
        return removed
    }

    /// «Отменить» удаление проверки: она снова на своём месте, и её замечание тоже.
    mutating func restore(_ removed: RemovedCheck) {
        guard !checks.contains(where: { $0.id == removed.check.id }) else { return }
        checks.insert(removed.check, at: min(removed.index, checks.count))
        if let remark = removed.remark, !remarks.contains(where: { $0.id == remark.id }) {
            remarks.insert(remark, at: min(removed.remarkIndex, remarks.count))
        } else if let at = remarks.firstIndex(where: { $0.id == removed.check.remarkID }) {
            remarks[at].checkID = removed.check.id
        }
        tidy()
    }
}

/// Удалённая проверка и замечание, которое ушло вместе с ней.
struct RemovedCheck: Equatable {
    var check: AcceptanceCheck
    var index: Int
    var remark: Remark?
    var remarkIndex = 0
}

// MARK: Акт

/// Из чего приложение собирает «Работы» и «Исполнителя» в акте: работы графика и задачи этой комнаты.
struct ActSources: Equatable {
    var works: [String] = []
    var executor: String = ""
    var executorID: UUID?

    var worksLine: String {
        var seen = Set<String>()
        return works.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(6).joined(separator: ", ")
    }
}

extension RoomAcceptanceAct {
    /// Человек в этом акте ещё ничего не сделал: ни подписи, ни своих слов. Такой не храним и в «Ждёт вас» не ставим.
    var isDraft: Bool {
        guard !isSigned else { return false }
        return hold == nil && verdictIsAuto && (autoWorks.map { $0 == works } ?? true) && (autoExecutor.map { $0 == executor } ?? true)
    }

    /// Пустой черновик: его создала прошлая версия одним касанием комнаты. У её актов не записано, чьи в них слова, — со
    /// словами оставляем.
    var isUntouched: Bool { isDraft && (autoWorks != nil || works.isEmpty) && (autoExecutor != nil || executor.isEmpty) }

    /// Итог составило приложение. До `autoVerdict` приложение само писало только «Принято без замечаний».
    var verdictIsAuto: Bool { verdict.isEmpty || verdict == (autoVerdict ?? "Принято без замечаний".tr) }

    /// Состав и итог по нынешним проверкам и замечаниям. Подписанный акт не меняется, слова человека тоже.
    mutating func refresh(_ acceptance: RoomAcceptance, sources: ActSources, day: (Date) -> String = RoomAcceptance.day) {
        guard !isSigned else { return }
        room = acceptance.place.name.isEmpty ? room : acceptance.place.name
        remarkIDs = (acceptance.unresolved + acceptance.closed).sorted { $0.number < $1.number }.map(\.id)
        checked = acceptance.checked
        passed = acceptance.passed
        let verdict = acceptance.verdict(day: day)
        if verdictIsAuto { self.verdict = verdict }
        autoVerdict = verdict
        let line = sources.worksLine
        if autoWorks.map({ $0 == works }) ?? works.isEmpty {
            works = line
            autoWorks = line
        }
        if autoExecutor.map({ $0 == executor }) ?? executor.isEmpty {
            executor = sources.executor
            executorID = sources.executorID
            autoExecutor = sources.executor
        }
    }
}

extension ObjectWorks {
    /// Акт места для экрана: сохранённый (и обновлённый) или черновик. Открыть его — ещё не значит сохранить: запись
    /// появится, когда человек поправит слова или подпишет (`keep`, `sign`). `renewed` — новый акт после подписанного.
    func act(for place: AcceptancePlace, sources: ActSources, renewed: Bool = false, day: (Date) -> String = RoomAcceptance.day) -> RoomAcceptanceAct {
        let state = acceptance(of: place, renewed: renewed)
        if !renewed, let act = state.act, act.isSigned { return act }
        // Черновик прошлой версии (создавался одним касанием) продолжаем, а не заводим второй.
        let stored = renewed ? nil : state.act ?? acts(of: place).first { !$0.isSigned }
        var act = stored ?? RoomAcceptanceAct(roomID: place.roomID, room: place.name)
        act.refresh(state, sources: sources, day: day)
        return act
    }

    /// Обновить сохранённый неподписанный акт — при любом входе: из «Ждёт вас», из платежа, из списка комнат.
    mutating func refreshAct(_ id: UUID, place: AcceptancePlace, sources: ActSources, day: (Date) -> String = RoomAcceptance.day) {
        guard let index = acts.firstIndex(where: { $0.id == id }), !acts[index].isSigned else { return }
        var act = acts[index]
        act.refresh(acceptance(of: place, renewed: acceptedBefore(place, except: id) != nil), sources: sources, day: day)
        if act != acts[index] { acts[index] = act }
    }

    /// Сохранить акт со словами человека. Новый нетронутый черновик не храним — он соберётся заново при следующем входе.
    mutating func keep(_ act: RoomAcceptanceAct) {
        if let index = acts.firstIndex(where: { $0.id == act.id }) {
            // Подписанное не переписываем: пока экран был открыт, акт мог подписать другой участник.
            if !acts[index].isSigned, acts[index] != act { acts[index] = act }
        } else if !act.isDraft {
            acts.append(act)
        }
    }

    /// Содержимое акта застывает: замечания — какими они сегодня, и осталось ли неисправленное «Не принимать».
    func sealed(_ act: RoomAcceptanceAct, refusable: Bool = true) -> RoomAcceptanceAct {
        var act = act
        let ids = Set(act.remarkIDs)
        let listed = remarks.filter { ids.contains($0.id) }.sorted { $0.number < $1.number }
        act.lines = listed.map(ActLine.init)
        act.refused = refusable && listed.contains { !$0.isClosed && $0.severity == .reject }
        return act
    }

    /// Подпись под актом. С первой подписью акт застывает: день, числа и замечания — какими были сегодня.
    @discardableResult
    mutating func sign(_ act: RoomAcceptanceAct, by signer: ActSigner, png: Data, at date: Date = Date()) -> RoomAcceptanceAct {
        var signed = acts.first { $0.id == act.id && $0.isSigned } ?? act
        if !signed.isSigned { signed = sealed(signed) }
        switch signer {
        case .owner:
            signed.ownerSignature = png
            signed.ownerSignedAt = date
        case .executor:
            signed.executorSignature = png
            signed.executorSignedAt = date
        }
        signed.date = date
        if let index = acts.firstIndex(where: { $0.id == signed.id }) { acts[index] = signed } else { acts.append(signed) }
        return signed
    }

    /// Замечания акта: у подписанного — какими были в день подписи, у остальных — как сейчас.
    func lines(of act: RoomAcceptanceAct) -> [ActLine] {
        if let lines = act.lines { return lines }
        let ids = Set(act.remarkIDs)
        return remarks.filter { ids.contains($0.id) }.sorted { $0.number < $1.number }.map(ActLine.init)
    }
}

extension RoomAcceptanceAct {
    /// Состояние акта словами (русский ключ): список актов и «Документы».
    var stateTitle: String {
        if refused { return "не принято" }
        if signedByBoth { return "подписан" }
        if ownerSignature != nil { return "ждём подпись мастера" }
        return executorSignature != nil ? "ждёт вашей подписи" : "не подписан"
    }
}

// MARK: Перенос из прошлых версий

/// Задача «Устранить: скол на плитке (Кухня)»: прошлая версия заводила её по проблеме из приёмки, потому что замечаний
/// проверка не писала.
struct OldDefectTask: Equatable {
    var worker: RemarkWorker?
    var due: Date?
    /// Что человек дописал в задачу сам.
    var words = ""
    /// «В работе» — мастер о проблеме уже знает.
    var started = false
    /// «Готово» — проблему исправили.
    var done = false
    var date = Date()
}

extension ObjectWorks {
    /// Проверки, которые раньше лежали только на этом iPhone. Комнату находим по названию, неисправленная проблема
    /// становится замечанием — как у новых проверок. `photos` — снимок проверки → фото объекта. Повторный перенос ничего
    /// не задваивает. `tasks` — задачи по этим проверкам: замечание берёт их мастера и срок, а сами задачи вызывающий
    /// убирает, иначе одна проблема стояла бы и в задачах, и в замечаниях.
    mutating func adopt(_ old: [AcceptanceCheck], rooms: [UUID: String], photos: [UUID: UUID] = [:], tasks: [UUID: OldDefectTask] = [:]) {
        for check in old.sorted(by: { $0.date < $1.date }) where !checks.contains(where: { $0.id == check.id }) {
            var next = check
            next.norm = AcceptanceCheck.plainNorm(check.norm)
            if let photo = photos[check.id] {
                next.photoID = photo
                next.imageFile = nil
            }
            next.roomID = check.roomID ?? Self.room(named: check.room, in: rooms)
            let task = tasks[check.id]
            if task?.done == true { next.fixed = true }
            if next.isOpen, next.remarkID == nil {
                var draft = RemarkDraft(check: next)
                draft.room = next.roomID.flatMap { rooms[$0] } ?? next.room
                if let task {
                    draft.assigneeID = task.worker?.id
                    draft.assignee = task.worker?.name ?? ""
                    draft.due = task.due
                    draft.detail = [draft.detail, task.words].filter { !$0.isEmpty }.joined(separator: "\n")
                }
                let id = add(draft, checkID: next.id, at: next.date).id
                next.remarkID = id
                if let task, task.started, task.worker != nil { change(id) { $0.send(at: max(task.date, next.date)) } }
            }
            checks.insert(next, at: 0)
        }
        tidy()
    }

    /// Комната по названию, как его вписали: точное совпадение (регистр и пробелы не важны) и только если оно одно.
    /// «Комната» — слово, которое приложение подставляло само: если комната в объекте одна, это она.
    static func room(named text: String, in rooms: [UUID: String]) -> UUID? {
        func plain(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "ё", with: "е") }
        let name = plain(text)
        guard !name.isEmpty else { return nil }
        let found = rooms.filter { plain($0.value) == name }
        if found.isEmpty, rooms.count == 1, ["Комната", "Room", "Habitación", "房间"].map(plain).contains(name) { return rooms.first?.key }
        return found.count == 1 ? found.first?.key : nil
    }

    /// Записи одной комнаты — другой: лишняя комната «Приёмка: Гостиная» переезжает внутрь настоящей вместе со своими
    /// замечаниями, проверками и актами. В подписанном акте название остаётся прежним: его текст не меняем.
    mutating func reassign(room old: UUID, to new: UUID, name: String) {
        for index in remarks.indices where remarks[index].roomID == old { (remarks[index].roomID, remarks[index].room) = (new, name) }
        for index in checks.indices where checks[index].roomID == old { (checks[index].roomID, checks[index].room) = (new, name) }
        for index in scans.indices where scans[index].roomID == old { scans[index].roomID = new }
        for index in acts.indices where acts[index].roomID == old {
            acts[index].roomID = new
            if !acts[index].isSigned { acts[index].room = name }
        }
    }
}

// MARK: Комнату перенесли в другой объект

extension ObjectWorks {
    /// Вынуть записи комнаты: замечания, проверки, сканы после ремонта и акты переезжают вместе с ней. График и отчёты —
    /// про объект, они остаются.
    mutating func take(room id: UUID) -> ObjectWorks {
        var part = ObjectWorks()
        part.remarks = remarks.filter { $0.roomID == id }
        part.checks = checks.filter { $0.roomID == id }
        part.scans = scans.filter { $0.roomID == id }
        part.acts = acts.filter { $0.roomID == id }
        remarks.removeAll { $0.roomID == id }
        checks.removeAll { $0.roomID == id }
        scans.removeAll { $0.roomID == id }
        acts.removeAll { $0.roomID == id }
        return part
    }

    /// Принять записи приехавшей комнаты. Номера замечаний, которые здесь уже есть, не меняются: занятый номер получает
    /// приезжее.
    mutating func join(_ part: ObjectWorks) {
        var taken = Set(remarks.map(\.number))
        var next = max(nextRemarkNumber, (part.remarks.map(\.number).max() ?? 0) + 1)
        for var remark in part.remarks.sorted(by: { $0.number < $1.number }) where self.remark(remark.id) == nil {
            if !taken.insert(remark.number).inserted {
                remark.number = next
                next += 1
            }
            remarks.append(remark)
        }
        checks = part.checks.filter { check in !checks.contains { $0.id == check.id } } + checks
        scans = part.scans.filter { scan in !scans.contains { $0.id == scan.id } } + scans
        acts += part.acts.filter { act in !acts.contains { $0.id == act.id } }
        tidy()
    }

    /// Фото, на которые ссылаются замечания, проверки и акты: едут вместе с ними.
    var photoIDs: Set<UUID> {
        var ids: [UUID?] = checks.map(\.photoID)
        for remark in remarks { ids += [remark.beforePhoto, remark.afterPhoto] + remark.log.map(\.photo) }
        for line in acts.flatMap({ $0.lines ?? [] }) { ids += [line.before, line.after] }
        return Set(ids.compactMap { $0 })
    }

    /// Ключи записей для отметок совместного доступа (`ProjectWorkspace.touch`): вернулись в объект, где их уже «удалили».
    var syncKeys: [String] {
        remarks.map { WorksKey.remark + $0.id.uuidString } + checks.map { WorksKey.check + $0.id.uuidString }
            + scans.map { WorksKey.scan + $0.id.uuidString } + acts.map { WorksKey.act + $0.id.uuidString }
    }
}

extension RoomAfterScan {
    /// Как прошлые версии называли скан готовой комнаты, сохранённый отдельной комнатой.
    static let oldPrefixes = ["Приёмка: ", "Acceptance: ", "Recepción: ", "验收："]

    /// Лишние комнаты «Приёмка: Гостиная» и настоящие комнаты, внутрь которых они переезжают. Трогаем, только если
    /// комната с таким названием одна, а сам скан не превратили в рабочую комнату с дизайном.
    static func leftovers(in plans: [FloorPlan]) -> [(scan: FloorPlan, room: UUID)] {
        func original(_ plan: FloorPlan) -> String? {
            oldPrefixes.first { plan.name.hasPrefix($0) }.map { String(plan.name.dropFirst($0.count)) }
        }
        return plans.compactMap { plan in
            guard plan.source == .lidar, plan.proposals.isEmpty, let name = original(plan) else { return nil }
            let rooms = plans.filter { $0.id != plan.id && $0.name == name }
            return rooms.count == 1 ? (plan, rooms[0].id) : nil
        }
    }
}

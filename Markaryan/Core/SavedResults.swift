import Foundation

// MARK: - Готовое ИИ, которое раньше жило, пока открыт экран: проверка сметы мастера, счёт по фото, размеры по фото,
// цены материалов комнаты. Теперь каждый оплаченный ответ сразу ложится на диск (Application Support/SavedResults/
// <вид>/<id>/: result.json и снимки рядом) и открывается снова бесплатно. До ответа там же лежит черновик (draft.json и
// снимки): приложение закрылось посреди работы — снимать заново не нужно. Чей результат — в журнале DataLedger: вместе
// с объектом он уходит из списков, а оплаченное остаётся в «Оплаченных». Только Foundation (Tests/SavedResults).
//
// Кто что хранит: QuoteCheck.swift — проверка сметы, PhotoCount.swift — счёт, FoundPrices.swift — цены, здесь — размеры.
// Всё сохранённое одним списком, вместе с рендерами и прогулками, — FilesLibrary.swift.

/// Запись, которую хранит `SavedResults`: у каждой своя папка.
protocol SavedRecord: Codable, Identifiable {
    static var savedKind: SavedResultKind { get }
    var id: UUID { get }
    /// В каком объекте сделано; nil — без хозяина (цены комнаты живут с комнатой, даже если её перенесли в другой объект).
    var object: UUID? { get }
    /// Ответа ещё нет: снимки лежат, платить было не за что.
    var isDraft: Bool { get }
}

enum SavedResults {
    /// Что‑то сохранено или удалено: спискам — перечитать. `object` — вид (`SavedResultKind.rawValue`); nil — любой.
    static let changed = Notification.Name("SavedResultsChanged")
    /// Черновик: ответа ещё нет, в «Оплаченные» не попадает. Сам результат — `SavedResultKind.resultFile`.
    static let draftFile = "draft.json"

    /// Начало ключа платных запросов этой записи: «quote:<id>». Сервер пишет ключ в историю кредитов — по нему строка
    /// истории находит и саму запись (`owner(ofRequest:)`), и её архив (`PaidArchive.find`).
    /// ИИ ответил, но прочитать ничего не смог (`attempt`) — следующая попытка идёт с новым ключом: прежний вернул бы тот же
    /// пустой ответ.
    static func request(_ kind: SavedResultKind, _ id: UUID, attempt: Int = 0) -> String {
        kind.rawValue + ":" + id.uuidString + (attempt == 0 ? "" : ":r" + String(attempt))
    }

    /// Чей это платный запрос: «quote:<id>:1x2y» → проверка сметы <id>. nil — не наш.
    static func owner(ofRequest ref: String) -> (kind: SavedResultKind, id: UUID)? {
        let parts = ref.split(separator: ":")
        guard parts.count >= 2, let kind = SavedResultKind(rawValue: String(parts[0])), let id = UUID(uuidString: String(parts[1])) else { return nil }
        return (kind, id)
    }

    static func folder(_ kind: SavedResultKind, _ id: UUID) -> URL {
        UserDataPaths.base.appendingPathComponent("SavedResults/" + kind.key(id), isDirectory: true)
    }

    // MARK: Запись и чтение

    /// Сохранить запись; хозяин пишется в журнал один раз. false — не записалось (кончилось место): экран должен сказать
    /// об этом, результат пока только в памяти.
    @discardableResult
    static func save<Record: SavedRecord>(_ record: Record) -> Bool {
        let kind = Record.savedKind, dir = folder(kind, record.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? encoder().encode(record),
              (try? data.write(to: dir.appendingPathComponent(record.isDraft ? draftFile : SavedResultKind.resultFile), options: .atomic)) != nil else { return false }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(record.isDraft ? SavedResultKind.resultFile : draftFile))
        let owner = kind.key(record.id)
        if let object = record.object, DataLedger.project(of: .savedResult, key: owner) == nil {
            DataLedger.record(.savedResult, key: owner, project: object)
        }
        announce(kind)
        return true
    }

    /// Результат, а пока его нет — черновик.
    static func load<Record: SavedRecord>(_ type: Record.Type, _ id: UUID) -> Record? {
        for name in [SavedResultKind.resultFile, draftFile] {
            guard let data = try? Data(contentsOf: folder(type.savedKind, id).appendingPathComponent(name)) else { continue }
            if let record = try? decoder().decode(type, from: data) { return record }
        }
        return nil
    }

    /// Есть оплаченный результат.
    static func isSaved(_ kind: SavedResultKind, _ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: folder(kind, id).appendingPathComponent(SavedResultKind.resultFile).path)
    }

    /// Есть хоть что‑то — результат или черновик. Пока шёл ответ, запись могли удалить: такой ответ не дописывают.
    static func exists(_ kind: SavedResultKind, _ id: UUID) -> Bool {
        isSaved(kind, id) || FileManager.default.fileExists(atPath: folder(kind, id).appendingPathComponent(draftFile).path)
    }

    /// Все записи вида вместе с черновиками (порядок — за вызывающим). Испорченный файл не мешает остальным.
    static func list<Record: SavedRecord>(_ type: Record.Type) -> [Record] {
        let root = UserDataPaths.base.appendingPathComponent("SavedResults/" + type.savedKind.rawValue, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.compactMap { UUID(uuidString: $0) }.compactMap { load(type, $0) }
    }

    /// Снимок рядом с результатом («0.jpg»).
    @discardableResult
    static func write(_ data: Data, name: String, _ kind: SavedResultKind, _ id: UUID) -> Bool {
        let dir = folder(kind, id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try? data.write(to: dir.appendingPathComponent(name), options: .atomic)) != nil
    }

    static func file(_ name: String, _ kind: SavedResultKind, _ id: UUID) -> URL { folder(kind, id).appendingPathComponent(name) }

    static func deleteFile(_ name: String, _ kind: SavedResultKind, _ id: UUID) {
        try? FileManager.default.removeItem(at: file(name, kind, id))
    }

    // MARK: Удаление

    /// Удалить из списков: оплаченное уходит в «Оплаченные» вместе со снимками, черновик стирается. `title` — уже
    /// переведённая подпись там.
    @discardableResult
    static func remove(_ kind: SavedResultKind, _ id: UUID, title: String) -> DeletionReport {
        let report = DataDeletion.remove(.savedResult, key: kind.key(id), title: title)
        announce(kind)
        DispatchQueue.main.async { NotificationCenter.default.post(name: DataDeletion.changed, object: nil) }
        return report
    }

    /// Результат уже использован (по размерам создали комнату) или платить было не за что — стереть без архива.
    static func erase(_ kind: SavedResultKind, _ id: UUID) {
        guard FileManager.default.fileExists(atPath: folder(kind, id).path) else { return }
        try? FileManager.default.removeItem(at: folder(kind, id))
        DataLedger.forget(.savedResult, key: kind.key(id))
        announce(kind)
    }

    private static func announce(_ kind: SavedResultKind) {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: kind.rawValue) }
    }

    // MARK: Формат

    /// Бесконечность или «не число» в одной цифре не должны стоить всего оплаченного результата: пишем их словами.
    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }

    fileprivate static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }
}

// MARK: - Ответ без экрана

extension SavedResults {
    /// Ответ пришёл, когда экрана уже не было (приложение закрывали): дописать его в запись — без нового запроса и второй
    /// оплаты. `request` — ключ, с которым запрос ушёл; `body` — его тело: у поиска цен там позиции; `answer` — то, что
    /// просил экран. nil — ключ не наш, записи уже нет или ответ не читается. Тот же ответ второй раз ничего не меняет:
    /// правки человека важнее.
    static func deliver(_ answer: Data, request ref: String, body: [String: Any] = [:]) -> (kind: SavedResultKind, id: UUID)? {
        guard let target = owner(ofRequest: ref) else { return nil }
        func read<Answer: Decodable>(_ type: Answer.Type) -> Answer? { try? decoder().decode(type, from: answer) }
        /// Найденные цены вместе с тем, о чём спрашивали: строки ответа идут в порядке запроса.
        func market() -> (asks: [PriceAsk], found: MarketEstimate)? {
            let asks = (body["items"] as? [[String: Any]] ?? []).compactMap(PriceAsk.init(request:))
            guard !asks.isEmpty, let found = read(MarketEstimate.self) else { return nil }
            return (asks, found)
        }
        /// Пока ответ шёл, город сменили и цены нового уже нашли — прежним городом их не затираем.
        func late(_ asks: [PriceAsk], _ found: MarketEstimate, after known: FoundPrices?, of owner: String) -> Bool {
            guard let known, !known.entries.isEmpty, !known.isFor(found.city) else { return false }
            return FoundPrices.requestKey(owner, city: found.city, asks: asks, after: known) != ref
        }
        let saved: Bool
        switch target.kind {
        case .quote:
            guard var record = load(QuoteCheckRecord.self, target.id) else { return nil }
            if ref == record.readKey {
                guard record.isDraft else { return target }
                guard let reading = read(QuoteReading.self), !reading.lines.isEmpty else { return nil }
                record.reading = reading
            } else {
                guard let prices = market() else { return nil }
                guard !late(prices.asks, prices.found, after: record.prices, of: record.readKey) else { return target }
                record.merge(prices.asks, prices.found)
            }
            saved = save(record)
        case .count:
            guard var record = load(PhotoCountRecord.self, target.id),
                  let part = record.parts.first(where: { record.requestKey($0) == ref }) else { return nil }
            guard part.awaits else { return target }
            guard let answer = read(CountAnswer.self) else { return nil }
            record.apply(answer, to: part.id)
            saved = save(record)
        case .sizes:
            guard var record = load(RoomSizesRecord.self, target.id) else { return nil }
            guard record.isDraft else { return target }
            guard let answer = read(PhotoRoomReading.self) else { return nil }
            record.fill(answer)
            saved = save(record)
        case .prices:
            guard let prices = market() else { return nil }
            var record = load(MaterialPriceRecord.self, target.id) ?? MaterialPriceRecord(owner: target.id, city: prices.found.city)
            guard !late(prices.asks, prices.found, after: record.prices, of: request(.prices, target.id)) else { return target }
            record.prices.merge(prices.asks, prices.found.items, city: prices.found.city)
            saved = save(record)
        }
        return saved ? target : nil
    }
}

/// Сохранённый результат по его файлу — для «Оплаченных»: там известен только JSON.
enum SavedResult {
    case quote(QuoteCheckRecord)
    case count(PhotoCountRecord)
    case sizes(RoomSizesRecord)
    case prices(MaterialPriceRecord)
    /// «Смета по рынку» дизайна.
    case market(MarketEstimate)

    private struct Tag: Decodable { var kind: SavedResultKind }

    /// nil — это не сохранённый результат (смета по документам, чужой файл).
    static func read(_ data: Data) -> SavedResult? {
        let decoder = SavedResults.decoder()
        guard let kind = try? decoder.decode(Tag.self, from: data).kind else {
            return (try? decoder.decode(MarketEstimate.self, from: data)).map(SavedResult.market)
        }
        switch kind {
        case .quote: return (try? decoder.decode(QuoteCheckRecord.self, from: data)).map(SavedResult.quote)
        case .count: return (try? decoder.decode(PhotoCountRecord.self, from: data)).map(SavedResult.count)
        case .sizes: return (try? decoder.decode(RoomSizesRecord.self, from: data)).map(SavedResult.sizes)
        case .prices: return (try? decoder.decode(MaterialPriceRecord.self, from: data)).map(SavedResult.prices)
        }
    }

    /// Результат из «Оплаченных»: снимки лежат в той же папке архива (`PaidArchive.files`). Цены одной комнаты удаляли дважды
    /// — в папке оба файла, нужен последний.
    static func archived(_ item: PaidArchiveItem) -> SavedResult? {
        PaidArchive.files(item).last { $0.pathExtension.lowercased() == "json" }
            .flatMap { try? Data(contentsOf: $0) }.flatMap(read)
    }
}

/// Число из ответа ИИ: 1200, "1200", "1 200,50", "-15 000 ₽". За ответ уже заплачено — из‑за одной строки вместо числа
/// его не бросаем. Отрицательное — только там, где оно имеет смысл (строка «Скидка» в смете).
enum LooseNumber {
    /// Больше не бывает ни цен, ни количеств: дальше ошибка чтения, а не число.
    static let limit = 1e12

    static func read<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K, signed: Bool = false) -> Double? {
        let value: Double
        if let number = try? c.decode(Double.self, forKey: key) {
            value = number
        } else if let text = try? c.decode(String.self, forKey: key), let number = parse(text) {
            value = number
        } else {
            return nil
        }
        guard value.isFinite, abs(value) < limit, signed || value >= 0 else { return nil }
        return value
    }

    /// «1 200,50 ₽» → 1200.5, «1.234.567,8» → 1234567.8, «100–200» и «25 кг × 3» — первое число.
    static func parse(_ text: String) -> Double? {
        var clean = "", negative = false
        for character in text {
            if character.isASCII, character.isNumber {
                clean.append(character)
            } else if clean.isEmpty {
                // Минус — только прямо перед числом («Скидка −15 000»), а не дефис где‑то раньше.
                negative = "-−–".contains(character) || (negative && character.isWhitespace)
            } else if character == "." || character == "," {
                clean.append(character)
            } else if !" \u{00A0}\u{202F}'’".contains(character) {
                break
            }
        }
        while let last = clean.last, !last.isNumber { clean.removeLast() }
        // Повторяется или стоит раньше другого знака — разделитель тысяч; последний и единственный — дробный.
        for mark in [",", "."] where clean.components(separatedBy: mark).count > 2 { clean = clean.replacingOccurrences(of: mark, with: "") }
        if let comma = clean.lastIndex(of: ","), let dot = clean.lastIndex(of: ".") {
            clean = clean.replacingOccurrences(of: comma > dot ? "." : ",", with: "")
        }
        return Double(clean.replacingOccurrences(of: ",", with: ".")).map { negative ? -$0 : $0 }
    }
}

// MARK: - Размеры комнаты по фото

/// Окно, дверь или проём, как их увидел ИИ. Стены — от входа: как если стоять в дверях лицом в комнату.
struct SeenOpening: Codable, Hashable {
    enum Kind: String, Codable { case window, door, opening }
    enum Wall: String, Codable { case entrance, opposite, left, right }
    var kind: Kind
    var wall: Wall
    /// От левого угла стены, если стоять к ней лицом, м. Чего ИИ не назвал — nil.
    var offset: Double?
    var width: Double?
    var height: Double?
    /// Низ от пола: подоконник.
    var sill: Double?

    init(_ kind: Kind, _ wall: Wall, offset: Double? = nil, width: Double? = nil, height: Double? = nil, sill: Double? = nil) {
        self.kind = kind
        self.wall = wall
        self.offset = offset
        self.width = width
        self.height = height
        self.sill = sill
    }

    private enum CodingKeys: String, CodingKey { case kind, wall, offset, width, height, sill }

    /// Без вида проёма строка не годится; стену не назвал — окно напротив входа, остальное — у входа.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(Kind.self, forKey: .kind)
        func size(_ key: CodingKeys, _ range: ClosedRange<Double>) -> Double? { LooseNumber.read(c, key).flatMap { range.contains($0) ? $0 : nil } }
        self.init(kind, (try? c.decode(Wall.self, forKey: .wall)) ?? (kind == .window ? .opposite : .entrance), offset: size(.offset, 0...50),
                  width: size(.width, 0.2...12), height: size(.height, 0.2...6), sill: size(.sill, 0...4))
    }
}

/// Размер прямо на снимке: линия от края до края. Точки — доли ширины и высоты снимка.
struct SizeMark: Codable, Hashable {
    enum What: String, Codable { case length, width, height, window, door, other }
    var photo: Int
    var what: What
    var from: [Double]
    var to: [Double]
    var metres: Double

    init(photo: Int, what: What, from: [Double], to: [Double], metres: Double) {
        self.photo = photo
        self.what = what
        self.from = from
        self.to = to
        self.metres = metres
    }

    private enum CodingKeys: String, CodingKey { case photo, what, from, to, metres }

    /// Линия без концов или числа не нужна: её не нарисовать.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let from = try c.decode([Double].self, forKey: .from), to = try c.decode([Double].self, forKey: .to)
        let ends = from + to
        let inside = from.count == 2 && to.count == 2 && ends.allSatisfy { $0 >= -0.02 && $0 <= 1.02 }
        guard inside, let metres = LooseNumber.read(c, .metres), (0.05...50).contains(metres), abs(from[0] - to[0]) + abs(from[1] - to[1]) > 0.02 else {
            throw DecodingError.dataCorruptedError(forKey: .from, in: c, debugDescription: "no line")
        }
        let photo: Int = LooseNumber.read(c, .photo).map { Int(min($0, 100)) } ?? 0
        let what = (try? c.decode(What.self, forKey: .what)) ?? What.other
        self.init(photo: photo, what: what, from: from, to: to, metres: metres)
    }
}

/// Мерка: вещь на снимке, размер которой известен заранее.
struct SizeYard: Codable, Hashable {
    enum What: String, Codable { case door, socket, a4, tile, sill, `switch`, other }
    var what: What
    /// Её высота (у плитки и листа — длинная сторона), м.
    var metres: Double
    var photo: Int?
    /// Место на снимке: левый верхний угол, ширина, высота долями.
    var box: [Double]?

    init(what: What, metres: Double, photo: Int? = nil, box: [Double]? = nil) {
        self.what = what
        self.metres = metres
        self.photo = photo
        self.box = box
    }

    private enum CodingKeys: String, CodingKey { case what, metres, photo, box }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let metres = LooseNumber.read(c, .metres), (0.02...4).contains(metres) else {
            throw DecodingError.dataCorruptedError(forKey: .metres, in: c, debugDescription: "no size")
        }
        let what = (try? c.decode(What.self, forKey: .what)) ?? What.other
        let photo: Int? = LooseNumber.read(c, .photo).map { Int(min($0, 100)) }
        self.init(what: what, metres: metres, photo: photo, box: Self.frame(try? c.decode([Double].self, forKey: .box)))
    }

    /// Рамка из ответа ИИ: четыре доли, и не пустая.
    private static func frame(_ box: [Double]?) -> [Double]? {
        guard let box, box.count == 4 else { return nil }
        let inside = box.allSatisfy { $0 >= 0 && $0 <= 1 }
        return inside && box[2] > 0 && box[3] > 0 ? box : nil
    }
}

/// Что ИИ прочитал по фото комнаты.
struct PhotoRoomReading: Codable, Hashable {
    var room: String?
    var length: Double
    var width: Double
    var height: Double
    var windows: Int?
    var doors: Int?
    var confidence: String?
    var notes: String?
    /// Вход — на длинной стене; false — на короткой, nil — ИИ не сказал.
    var entranceOnLong: Bool?
    /// Каждый проём отдельно; nil — ответ прежней версии: только числа `windows` и `doors`.
    var openings: [SeenOpening]?
    /// Где размеры на снимках: линии с числами. nil — ответ прежней версии.
    var marks: [SizeMark]?
    /// Вещь известного размера, по которой мерили: дверь, розетка, лист А4.
    var yard: SizeYard?
    /// На сколько могли ошибиться, м: длина, ширина, высота.
    var spread: [Double]?

    init(room: String? = nil, length: Double, width: Double, height: Double, windows: Int? = nil, doors: Int? = nil,
         confidence: String? = nil, notes: String? = nil, entranceOnLong: Bool? = nil, openings: [SeenOpening]? = nil,
         marks: [SizeMark]? = nil, yard: SizeYard? = nil, spread: [Double]? = nil) {
        self.room = room
        self.length = length
        self.width = width
        self.height = height
        self.windows = windows
        self.doors = doors
        self.confidence = confidence
        self.notes = notes
        self.entranceOnLong = entranceOnLong
        self.openings = openings
        self.marks = marks
        self.yard = yard
        self.spread = spread
    }

    private enum CodingKeys: String, CodingKey { case room, length, width, height, windows, doors, confidence, notes, entranceOnLong, openings, marks, yard, spread }
    private struct Soft: Decodable {
        let opening: SeenOpening?
        init(from decoder: Decoder) throws { opening = try? SeenOpening(from: decoder) }
    }
    private struct SoftMark: Decodable {
        let mark: SizeMark?
        init(from decoder: Decoder) throws { mark = try? SizeMark(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let length = LooseNumber.read(c, .length), let width = LooseNumber.read(c, .width), length > 0, width > 0 else {
            throw DecodingError.dataCorruptedError(forKey: .length, in: c, debugDescription: "no room size")
        }
        let height = LooseNumber.read(c, .height).flatMap { $0 > 0 ? $0 : nil } ?? 2.7
        func whole(_ key: CodingKeys) -> Int? { LooseNumber.read(c, key).flatMap { $0 < 100 ? Int($0) : nil } }
        let openings = (try? c.decode([Soft].self, forKey: .openings))?.compactMap(\.opening)
        self.init(room: try? c.decode(String.self, forKey: .room), length: length, width: width, height: height,
                  windows: whole(.windows), doors: whole(.doors),
                  confidence: try? c.decode(String.self, forKey: .confidence), notes: try? c.decode(String.self, forKey: .notes),
                  entranceOnLong: try? c.decode(Bool.self, forKey: .entranceOnLong), openings: openings)
        marks = (try? c.decode([SoftMark].self, forKey: .marks))?.compactMap(\.mark)
        yard = try? c.decode(SizeYard.self, forKey: .yard)
        if let list = try? c.decode([Double].self, forKey: .spread), list.count == 3, list.allSatisfy({ $0 >= 0 && $0 <= 5 }) { spread = list }
    }

    // MARK: Запрос

    static let system = """
    Ты — замерщик. По фото комнаты оцени её размеры в метрах: длину (большая сторона), ширину и высоту потолка.
    Опоры масштаба: межкомнатная дверь 2,0–2,1 м высотой и 0,8 м шириной, розетка 0,3 м от пола, подоконник 0,8–0,9 м,
    плитка 60×60 или 30×30 см, ламинат — доска 19–20 см шириной, типовой потолок 2,5–2,8 м. Сосчитай окна и двери.
    openings — каждое окно, дверь и проём, которые видно: kind — window, door или opening (проём без двери); wall — на какой стене:
    entrance — где вход в комнату, opposite — напротив входа, left и right — слева и справа, если стоять в дверях лицом в комнату;
    offset — от левого угла этой стены, если стоять к ней лицом, до проёма; width, height; sill — низ окна от пола. Всё в метрах,
    чего не видно — не пиши. Вход часто за спиной у того, кто снимал. entranceOnLong — true, если вход на длинной стене.
    room — тип помещения по‑русски (кухня, санузел, спальня…). confidence — «высокая», «средняя» или «низкая». notes — что мешало, одним предложением.
    marks — до восьми размеров прямо на снимках: photo — номер снимка с 0; what — length, width, height, window, door или other; from и to — концы линии
    [x, y] долями ширины и высоты снимка от 0 до 1, на том, что меряем; metres — длина. Ставь только то, у чего видны оба конца. yard — вещь, размер
    которой известен и по которой ты мерил: what — door, socket, a4, tile, sill, switch или other; metres — её высота (у плитки и листа А4 — длинная
    сторона); photo и box [x, y, ширина, высота] долями — где она. Лист А4 (297 мм) в кадре — самая точная мерка, бери его первым. Мерки нет — yard не пиши.
    spread — на сколько метров ты мог ошибиться в длине, ширине и высоте: три числа, честно.
    """

    static var schema: [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{"room":{"type":"string"},"length":{"type":"number"},"width":{"type":"number"},"height":{"type":"number"},
          "windows":{"type":"integer"},"doors":{"type":"integer"},"entranceOnLong":{"type":"boolean"},
          "openings":{"type":"array","items":{"type":"object","properties":{"kind":{"type":"string","enum":["window","door","opening"]},
            "wall":{"type":"string","enum":["entrance","opposite","left","right"]},"offset":{"type":"number"},"width":{"type":"number"},
            "height":{"type":"number"},"sill":{"type":"number"}},"required":["kind","wall"]}},
          "confidence":{"type":"string"},"notes":{"type":"string"},
          "marks":{"type":"array","items":{"type":"object","properties":{"photo":{"type":"integer"},"what":{"type":"string","enum":["length","width","height","window","door","other"]},
            "from":{"type":"array","items":{"type":"number"}},"to":{"type":"array","items":{"type":"number"}},"metres":{"type":"number"}},"required":["photo","what","from","to","metres"]}},
          "yard":{"type":"object","properties":{"what":{"type":"string","enum":["door","socket","a4","tile","sill","switch","other"]},"metres":{"type":"number"},
            "photo":{"type":"integer"},"box":{"type":"array","items":{"type":"number"}}},"required":["what","metres"]},
          "spread":{"type":"array","items":{"type":"number"}}},
          "required":["length","width","height"]}
        """#.utf8))) as? [String: Any] ?? [:]
    }
}

/// Проём на стене комнаты, как его оставил человек. Стены — по кругу: 0 — «Стена А» (длина), 1 — «Стена Б» (ширина)…
struct PlacedOpening: Codable, Hashable {
    var id: UUID
    var kind: SeenOpening.Kind
    var wall: Int
    var offset: Double
    var width: Double
    var height: Double
    var sill: Double
}

/// Что человек уже выбрал в «Дизайне по фото» или в «Примерке отделки»: комната по размерам сразу получает этот вид и его смету.
struct RoomWish: Codable, Hashable {
    /// Название стиля (`DesignStyle.title`); пусто — без стиля, только отделка.
    var style = ""
    var wishes = ""
    /// Стены из примерки: название краски или плитки и цвет #RRGGBB.
    var wall = ""
    var wallColor = ""
    /// Пол из примерки: «Дуб натуральный».
    var floor = ""
    /// Потолок из примерки: название краски и цвет.
    var ceiling = ""
    var ceilingColor = ""
    /// Отделка стен и пола из каталога или своя (`DesignFinish.pattern`): по ней смета берёт цену. У краски пусто.
    var wallPattern = ""
    var floorPattern = ""

    /// Без стиля и отделки одни пожелания вид не задают.
    var isEmpty: Bool { style.isEmpty && wall.isEmpty && floor.isEmpty && ceiling.isEmpty }

    init(style: String = "", wishes: String = "", wall: String = "", wallColor: String = "", floor: String = "", ceiling: String = "", ceilingColor: String = "",
         wallPattern: String = "", floorPattern: String = "") {
        self.style = style
        self.wishes = wishes
        self.wall = wall
        self.wallColor = wallColor
        self.floor = floor
        self.ceiling = ceiling
        self.ceilingColor = ceilingColor
        self.wallPattern = wallPattern
        self.floorPattern = floorPattern
    }

    private enum CodingKeys: String, CodingKey { case style, wishes, wall, wallColor, floor, ceiling, ceilingColor, wallPattern, floorPattern }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decode(String.self, forKey: key)) ?? "" }
        self.init(style: text(.style), wishes: text(.wishes), wall: text(.wall), wallColor: text(.wallColor), floor: text(.floor), ceiling: text(.ceiling),
                  ceilingColor: text(.ceilingColor), wallPattern: text(.wallPattern), floorPattern: text(.floorPattern))
    }
}

/// Размеры по фото до «Создать комнату»: снимки, ответ ИИ и цифры, которые поправил человек. Создали комнату — запись
/// больше не нужна (`SavedResults.erase`). Стены, окна и двери комнаты — PhotoRoom.swift.
struct RoomSizesRecord: SavedRecord, Hashable {
    static let savedKind = SavedResultKind.sizes
    var kind = SavedResultKind.sizes
    var id: UUID
    var createdAt: Date
    var object: UUID?
    /// nil — снимки выбраны, ответа ещё нет.
    var reading: PhotoRoomReading?
    var name: String
    /// Как в полях ввода: «4,2».
    var length: String
    var width: String
    var height: String
    /// Снимки в папке записи.
    var photos: [String]
    /// Окна и двери, когда их поправил человек; nil — как увидел ИИ.
    var openings: [PlacedOpening]?
    /// Пришли из «Дизайна по фото» или «Примерки отделки» — с их стилем и отделкой.
    var wish: RoomWish?
    /// Картинка «после» оттуда же — в папке записи.
    var after: String?
    /// Который раз читаем: см. `SavedResults.request`.
    var attempt: Int
    /// Что человек измерил сам (`Side.rawValue`): эти размеры точные, под них подтянулись остальные.
    var checked: [String] = []
    /// Во сколько раз поправили масштаб снимка — по измеренной стороне или по мерке.
    var scale: Double = 1
    /// Настоящий размер мерки, когда человек его поправил, м.
    var yardSize: Double?
    /// Во сколько раз масштаб поправила рулетка: остальные размеры подтянулись вместе с измеренной стороной. nil — ещё не правила.
    var tape: Double?

    init(id: UUID = UUID(), createdAt: Date = Date(), object: UUID? = nil, reading: PhotoRoomReading? = nil, name: String = "",
         length: String = "", width: String = "", height: String = "", photos: [String] = [], openings: [PlacedOpening]? = nil,
         wish: RoomWish? = nil, after: String? = nil, attempt: Int = 0, checked: [String] = [], scale: Double = 1, yardSize: Double? = nil, tape: Double? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.object = object
        self.reading = reading
        self.name = name
        self.length = length
        self.width = width
        self.height = height
        self.photos = photos
        self.openings = openings
        self.wish = wish
        self.after = after
        self.attempt = attempt
        self.checked = checked
        self.scale = scale
        self.yardSize = yardSize
        self.tape = tape
    }

    private enum CodingKeys: String, CodingKey {
        case kind, id, createdAt, object, reading, name, length, width, height, photos, openings, wish, after, attempt, checked, scale, yardSize, tape
    }

    /// Обязателен только номер: запись прежней или будущей версии открывается с тем, что в ней есть.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decode(String.self, forKey: key)) ?? "" }
        self.init(id: try c.decode(UUID.self, forKey: .id), createdAt: (try? c.decode(Date.self, forKey: .createdAt)) ?? .distantPast,
                  object: try? c.decode(UUID.self, forKey: .object), reading: try? c.decode(PhotoRoomReading.self, forKey: .reading),
                  name: text(.name), length: text(.length), width: text(.width), height: text(.height),
                  photos: (try? c.decode([String].self, forKey: .photos)) ?? [], openings: try? c.decode([PlacedOpening].self, forKey: .openings),
                  wish: try? c.decode(RoomWish.self, forKey: .wish), after: try? c.decode(String.self, forKey: .after),
                  attempt: (try? c.decode(Int.self, forKey: .attempt)) ?? 0, checked: (try? c.decode([String].self, forKey: .checked)) ?? [],
                  scale: (try? c.decode(Double.self, forKey: .scale)).flatMap { $0 > 0.1 && $0 < 10 ? $0 : nil } ?? 1, yardSize: try? c.decode(Double.self, forKey: .yardSize))
        // У прежних записей этого числа нет: сторону измерили, и масштаб сдвинулся — значит, по ней.
        tape = (try? c.decode(Double.self, forKey: .tape)) ?? (checked.isEmpty || scale == 1 ? nil : scale)
    }

    var isDraft: Bool { reading == nil }
    /// Ключ платного запроса: повтор после обрыва связи сервер отдаёт без второй оплаты.
    var requestKey: String { SavedResults.request(.sizes, id, attempt: attempt) }

    /// Ответ ИИ — в поля: дальше их правит человек.
    mutating func fill(_ answer: PhotoRoomReading) {
        reading = answer
        length = CalculationEngine.format((answer.length * 10).rounded() / 10)
        width = CalculationEngine.format((answer.width * 10).rounded() / 10)
        height = CalculationEngine.format((answer.height * 100).rounded() / 100)
        if let room = answer.room, !room.isEmpty { name = room.prefix(1).uppercased() + room.dropFirst() }
    }

    /// Что посчитали: «4,2 × 3 м».
    func headline(_ text: ResultText) -> String {
        guard !isDraft else { return text.tr("Размеры ещё не оценили") }
        return [length, width].joined(separator: " × ") + " " + text.tr("м")
    }

    /// Все записи, свежие первыми.
    static func all() -> [RoomSizesRecord] { SavedResults.list(RoomSizesRecord.self).sorted { $0.createdAt > $1.createdAt } }
}

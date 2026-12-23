import Foundation

// MARK: - «Дом снаружи»: сканы дома на iPhone
//
// Макет дома считает сервер, но размеры, за которые заплачено, должны открываться и без связи: каждый ответ сервера
// ложится на диск (HouseScans/results/<номер>.json), экран показывает его сразу, а свежее подъезжает потом.
// Здесь только данные и правила — без сети и экранов (Tests/HouseScans). Сеть и ожидание — HouseScanCenter.

/// Скан дома, как его видит сервер: на обработке, готов (с размерами) или не получился.
struct HouseScanRemote: Codable, Identifiable, Equatable {
    let id: String
    /// uploading · queued · processing · ready · failed
    let status: String
    let parts: Int
    let partBytes: Int
    let received: [Int]
    let message: String?
    var progress: Double?
    var createdAt: String?
    var queuePosition: Int?
    var hasModel = false
    /// Макет (house.json обработчика); разбирается мягко — новые поля сервера не ломают старое приложение.
    var result: HouseResult?

    private enum CodingKeys: String, CodingKey { case id, status, parts, partBytes, received, message, progress, createdAt, queuePosition, hasModel, result }

    init(id: String, status: String, message: String? = nil, createdAt: String? = nil, hasModel: Bool = false, result: HouseResult? = nil) {
        self.id = id
        self.status = status
        parts = 0
        partBytes = 8 * 1_048_576
        received = []
        self.message = message
        self.createdAt = createdAt
        self.hasModel = hasModel
        self.result = result
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = try c.decode(String.self, forKey: .status)
        parts = (try? c.decode(Int.self, forKey: .parts)) ?? 0
        partBytes = (try? c.decode(Int.self, forKey: .partBytes)) ?? 8 * 1_048_576
        received = (try? c.decode([Int].self, forKey: .received)) ?? []
        message = try? c.decode(String.self, forKey: .message)
        progress = try? c.decode(Double.self, forKey: .progress)
        createdAt = try? c.decode(String.self, forKey: .createdAt)
        queuePosition = try? c.decode(Int.self, forKey: .queuePosition)
        hasModel = (try? c.decode(Bool.self, forKey: .hasModel)) ?? false
        result = try? c.decode(HouseResult.self, forKey: .result)
    }

    /// Обмер можно открыть: сервер закончил и прислал размеры.
    var isReady: Bool { status == "ready" && result != nil }
    /// Сервер ещё считает — результата стоит ждать.
    var isWorking: Bool { status == "queued" || status == "processing" }
    var isFailed: Bool { status == "failed" }

    /// Когда сняли: сервер пишет время и с долями секунды, и без.
    var date: Date? {
        guard let createdAt else { return nil }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return precise.date(from: createdAt) ?? ISO8601DateFormatter().date(from: createdAt)
    }
}

enum HouseScanBook {
    /// Ответ сервера и когда он пришёл: без связи пишем «данные от 14 декабря».
    struct Page: Codable, Equatable {
        var scan: HouseScanRemote
        var savedAt: Date
    }

    private static func file(_ id: String, in root: URL) -> URL? {
        // Номер приходит с сервера и становится именем файла: только буквы, цифры и дефис.
        let clean = id.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }
        guard clean, !id.isEmpty else { return nil }
        return root.appendingPathComponent("results", isDirectory: true).appendingPathComponent(id + ".json")
    }

    static func save(_ scan: HouseScanRemote, in root: URL, now: Date = Date()) {
        guard let file = file(scan.id, in: root), let data = try? JSONEncoder().encode(Page(scan: scan, savedAt: now)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    static func load(_ id: String, in root: URL) -> Page? {
        guard let file = file(id, in: root), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Page.self, from: data)
    }

    static func remove(_ id: String, in root: URL) {
        if let file = file(id, in: root) { try? FileManager.default.removeItem(at: file) }
    }

    /// Всё, что лежит на iPhone, новые сверху.
    static func all(in root: URL) -> [Page] {
        let folder = root.appendingPathComponent("results", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return sorted(names.filter { $0.hasSuffix(".json") }.compactMap { load(String($0.dropLast(5)), in: root) })
    }

    private static func sorted(_ pages: [Page]) -> [Page] {
        pages.sorted { ($0.scan.date ?? .distantPast, $0.scan.id) > ($1.scan.date ?? .distantPast, $1.scan.id) }
    }

    /// Список сервера поверх того, что на iPhone. Готовый макет, которого на сервере уже нет, остаётся: за него заплачено,
    /// и удаляет его только человек. Незаконченное и неудачное сервер забыл — забываем и мы.
    static func merged(_ local: [Page], with fresh: [HouseScanRemote], now: Date) -> [Page] {
        let known = Set(fresh.map(\.id))
        let kept = local.filter { !known.contains($0.scan.id) && $0.scan.isReady }
        return sorted(fresh.map { Page(scan: $0, savedAt: now) } + kept)
    }

    // MARK: Дослать самим

    /// Неотправленный скан досылаем сами, если обещали (обработка была выключена) или загрузка оборвалась посередине: он уже
    /// оплачен. Недогруженное сервер забывает на третий день и возвращает кредиты — после двух дней решает человек.
    static func goesByItself(status: String, promised: Bool, createdAt: Date, now: Date) -> Bool {
        promised || (status == "uploading" && now.timeIntervalSince(createdAt) < 2 * 86_400)
    }

    // MARK: Ожидание

    /// Чем кончился запрос «дождаться макета».
    enum Answer: Equatable {
        /// Есть состояние скана: готов, не вышло или ещё считается.
        case scan(HouseScanRemote)
        /// Такого скана на сервере нет (удалён) — ждать нечего.
        case gone
        /// Сервер прежней версии ждать не умеет: спрашивать самим раз в минуту.
        case noWaiting
        /// Обрыв, перегрузка, сбой — попробовать ещё раз.
        case trouble
    }

    /// Разбор ответа `/v1/ai/house/scans/<номер>/wait`: код 200 приходит сразу, поэтому настоящая ошибка — полем в теле
    /// (`httpStatus`). Прежний сервер отвечает на незнакомый адрес кодом 404 без слова о скане.
    static func answer(_ data: Data, status: Int) -> Answer {
        struct Refusal: Decodable { var error: String?; var httpStatus: Int? }
        if (200...299).contains(status), let scan = try? JSONDecoder().decode(HouseScanRemote.self, from: data) { return .scan(scan) }
        let refusal = try? JSONDecoder().decode(Refusal.self, from: data)
        switch refusal?.httpStatus ?? status {
        case 404 where refusal?.error == "Не найдено", 405: return .noWaiting
        case 404, 410: return .gone
        default: return .trouble
        }
    }

    /// Пауза перед следующей попыткой: 5 с, 10, 20, 40, дальше раз в минуту.
    static func pause(afterFailures count: Int) -> Double { min(60, 5 * pow(2, Double(max(0, min(count, 8) - 1)))) }
}

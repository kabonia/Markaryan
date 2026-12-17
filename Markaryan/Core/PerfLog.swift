import Foundation

// MARK: - Журнал скорости: сколько идут рендеры, чертежи и ответ голоса — на этом iPhone, без отправки куда‑либо.
//
// Каждая задача пишет одну запись: вид, когда началась, через сколько пришёл первый кадр (грань, точка), сколько шла
// целиком, попыток, движок, итог и списанные кредиты. Хранятся последние 200 записей в Application Support/perf-log.json.
// Экран «Скорость рендеров» читает журнал при открытии (без таймеров). Голосовая Ника пишет сюда задержку
// «конец фразы → первый звук»: `PerfLog.record(kind: .voice, seconds: …)`. Чистая логика без UIKit — проверяется
// на Linux (Tests/Render).

/// Что мерили. Сырые значения хранятся в журнале — не переименовывать.
enum PerfKind: String, Codable, CaseIterable, Sendable {
    case room, roomEdit = "room-edit", design, photoDesign = "photo-design", finishTryOn = "finish-try-on", studio, materials
    case housePhotos = "house-photos", houseShot = "house-shot", live360, street360, house360, walk, window, aiShot = "ai-shot", scan
    case drawings, cad, voice

    /// Название вида (русское; на экране — через перевод).
    var title: String {
        switch self {
        case .room: return "Рендер комнаты"
        case .roomEdit: return "Правка рендера"
        case .design: return "Дизайн‑проект"
        case .photoDesign: return "Дизайн по фото"
        case .finishTryOn: return "Примерка отделки"
        case .studio: return "Рендер студии"
        case .materials: return "Комната с отделкой"
        case .housePhotos: return "Фото дома"
        case .houseShot: return "Кадр дома"
        case .live360: return "Точки 360°"
        case .street360: return "Улица 360°"
        case .house360: return "Дом 360°"
        case .walk: return "Прогулка и кино"
        case .window: return "Вид из окна"
        case .aiShot: return "Кадр ИИ"
        case .scan: return "Скан в образе"
        case .drawings: return "Чертежи PDF/DXF"
        case .cad: return "CAD (IFC/STEP)"
        case .voice: return "Голос"
        }
    }

    /// Вид кадра конвейера рендера по функции рецепта.
    init(feature: RenderFeature) {
        switch feature {
        case .room: self = .room
        case .roomEdit: self = .roomEdit
        case .design: self = .design
        case .house360: self = .house360
        case .housePhotos: self = .houseShot
        case .walk: self = .walk
        case .live360: self = .live360
        case .street360: self = .street360
        case .windowPlate: self = .window
        case .aiShot: self = .aiShot
        case .studio: self = .studio
        case .materials: self = .materials
        case .scan: self = .scan
        }
    }

    /// Вид задачи на плашке по её номеру (`LiveProgress.start`); `edit` — задача «Правка рендера». nil — не рендер.
    static func task(_ id: String, edit: Bool = false) -> PerfKind? {
        if id.hasPrefix("render-materials-") { return .materials }
        if id.hasPrefix("render-studio-") { return .studio }
        if id.hasPrefix("render-") { return edit ? .roomEdit : .room }
        if id.hasPrefix("design-") { return .design }
        if id.hasPrefix("housephotos-") { return .housePhotos }
        if id.hasPrefix("house360-") { return .house360 }
        if id.hasPrefix("live360-") { return .live360 }
        if id.hasPrefix("street360-") { return .street360 }
        if id.hasPrefix("walk-") { return .walk }
        return nil
    }

    /// Виды, у которых итог — набор точек или кадров («точек 9 · 11 мин 20 с»).
    var countsPoints: Bool { [.live360, .street360, .house360, .housePhotos, .walk].contains(self) }

    /// Набор — кадры, а не точки 360° («кадров 3 · 2 мин 34 с»): фото дома, прогулка и кино.
    var countsFrames: Bool { self == .housePhotos || self == .walk }
}

enum PerfOutcome: String, Codable, Sendable {
    /// Готово.
    case done
    /// Лучший вариант по сроку (геометрия не прошла строгую проверку или срок кадра вышел) / точный 3D‑кадр.
    case best
    case failed
    case stopped

    /// Для итога задачи из кадров: какой «хуже».
    var rank: Int {
        switch self {
        case .done: return 0
        case .best: return 1
        case .failed: return 2
        case .stopped: return 3
        }
    }

    var title: String {
        switch self {
        case .done: return "готово"
        case .best: return "лучший вариант"
        case .failed: return "ошибка"
        case .stopped: return "остановлено"
        }
    }
}

struct PerfEntry: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind: PerfKind
    var started: Date
    /// Секунд до первого кадра, грани или точки (у голоса — до первого звука); nil — не было.
    var firstFrame: Double?
    /// Секунд всего.
    var total: Double
    var attempts: Int = 1
    var engine: String?
    var outcome: PerfOutcome
    var credits: Int?
    /// Точек или кадров в итоге (360, улица, фото дома, прогулка).
    var points: Int?
}

/// Последний, средний и худший по виду (по задачам, что дали результат); ошибки и остановки — счётчиками.
struct PerfStats: Equatable, Sendable {
    let kind: PerfKind
    /// Всего задач этого вида в журнале.
    let count: Int
    /// Сколько дали результат (готово или лучший вариант) — по ним время.
    let timed: Int
    let last: Double
    let average: Double
    let worst: Double
    let failed: Int
    let stopped: Int
    /// Среднее время до первого кадра (грани, точки), если его мерили.
    let firstFrame: Double?
}

/// Кадры конвейера рендера внутри задачи на плашке: копятся до её конца и уходят в её запись.
struct PerfFrames: Equatable, Sendable {
    /// Когда пришёл первый ответ ИИ (кадр, грань, панорама).
    var firstAnswer: Date?
    var attempts = 0
    var engine: String?
    var credits: Int?
    /// Худший итог кадров: остановлено > ошибка > лучший вариант > готово.
    var outcome: PerfOutcome = .done
}

enum PerfLog {
    static let limit = 200
    private static let lock = NSLock()
    /// Файл пишется по очереди и не на главном потоке; журнал в памяти — сразу.
    private static let disk = DispatchQueue(label: "perf-log", qos: .utility)
    private static var storedFile: URL? = defaultFile()
    private static var cache: [PerfEntry]?

    private static func defaultFile() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("perf-log.json")
    }

    /// Файл журнала; тесты подменяют (журнал в памяти перечитывается из нового файла).
    static var file: URL? {
        get { lock.lock(); defer { lock.unlock() }; return storedFile }
        set { lock.lock(); storedFile = newValue; cache = nil; lock.unlock() }
    }
    private static var pending: [String: PerfFrames] = [:]

    // MARK: Запись

    /// Записать замер. Можно звать из любого потока.
    static func record(_ entry: PerfEntry) {
        lock.lock()
        var list = loadedLocked()
        list.append(entry)
        if list.count > limit { list.removeFirst(list.count - limit) }
        cache = list
        let target = storedFile
        lock.unlock()
        disk.async { write(list, to: target) }
    }

    /// Короткая запись: вид и секунды. Голос: `PerfLog.record(kind: .voice, seconds: задержка, firstFrame: задержка)` —
    /// от конца фразы до первого звука ответа.
    static func record(kind: PerfKind, seconds: Double, firstFrame: Double? = nil, outcome: PerfOutcome = .done,
                       engine: String? = nil, attempts: Int = 1, credits: Int? = nil, points: Int? = nil, started: Date? = nil) {
        record(PerfEntry(kind: kind, started: started ?? Date().addingTimeInterval(-max(0, seconds)), firstFrame: firstFrame,
                         total: max(0, seconds), attempts: attempts, engine: engine, outcome: outcome, credits: credits, points: points))
    }

    /// Кадр конвейера, который шёл внутри задачи `job` (часть ключа запроса): копится до её конца (`take`).
    static func accumulate(job: String, firstAnswer: Date?, attempts: Int, engine: String?, credits: Int?, outcome: PerfOutcome = .done) {
        lock.lock(); defer { lock.unlock() }
        var frames = pending[job] ?? PerfFrames()
        if let firstAnswer { frames.firstAnswer = min(frames.firstAnswer ?? firstAnswer, firstAnswer) }
        frames.attempts += max(0, attempts)
        if let engine, !engine.isEmpty { frames.engine = engine }
        if let credits { frames.credits = (frames.credits ?? 0) + max(0, credits) }
        if outcome.rank > frames.outcome.rank { frames.outcome = outcome }
        pending[job] = frames
    }

    /// Накопленное по кадрам задачи `job` (и забыть).
    static func take(job: String) -> PerfFrames? {
        lock.lock(); defer { lock.unlock() }
        return pending.removeValue(forKey: job)
    }

    /// Очистить журнал (тесты).
    static func clear() {
        lock.lock()
        pending = [:]
        cache = []
        let target = storedFile
        lock.unlock()
        disk.sync { write([], to: target) }
    }

    // MARK: Чтение

    static func entries() -> [PerfEntry] {
        lock.lock(); defer { lock.unlock() }
        return loadedLocked()
    }

    /// По каждому виду, что есть в журнале: последний, средний и худший (по общему времени удачных и лучших по сроку;
    /// ошибки и остановки — только счётчиком).
    static func stats(_ list: [PerfEntry]) -> [PerfStats] {
        PerfKind.allCases.compactMap { kind in
            let mine = list.filter { $0.kind == kind }
            guard !mine.isEmpty else { return nil }
            let good = mine.filter { $0.outcome == .done || $0.outcome == .best }
            let times = good.map(\.total)
            let firsts = good.compactMap(\.firstFrame)
            return PerfStats(kind: kind, count: mine.count, timed: times.count, last: times.last ?? 0,
                             average: times.isEmpty ? 0 : times.reduce(0, +) / Double(times.count), worst: times.max() ?? 0,
                             failed: mine.filter { $0.outcome == .failed }.count, stopped: mine.filter { $0.outcome == .stopped }.count,
                             firstFrame: firsts.isEmpty ? nil : firsts.reduce(0, +) / Double(firsts.count))
        }
    }

    /// Минуты и секунды для «11 мин 20 с»: (0, 42) — «42 с».
    static func parts(_ seconds: Double) -> (minutes: Int, seconds: Int) {
        let whole = max(0, Int(seconds.rounded()))
        return (whole / 60, whole % 60)
    }

    // MARK: Файл

    private static func loadedLocked() -> [PerfEntry] {
        if let cache { return cache }
        var list: [PerfEntry] = []
        if let file = storedFile, let data = try? Data(contentsOf: file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            list = (try? decoder.decode([PerfEntry].self, from: data)) ?? []
        }
        cache = list
        return list
    }

    private static func write(_ list: [PerfEntry], to file: URL?) {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(list) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// Дождаться записи файла (тесты).
    static func flush() { disk.sync {} }
}

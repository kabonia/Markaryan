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
}

enum PerfOutcome: String, Codable, Sendable {
    /// Готово.
    case done
    /// Лучший вариант по сроку (геометрия не прошла строгую проверку или срок кадра вышел) / точный 3D‑кадр.
    case best
    case failed
    case stopped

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

/// Последний, средний и худший по виду.
struct PerfStats: Equatable, Sendable {
    let kind: PerfKind
    let count: Int
    let last: Double
    let average: Double
    let worst: Double
    let failures: Int
}

enum PerfLog {
    static let limit = 200
    private static let lock = NSLock()
    /// Файл журнала; тесты подменяют.
    static var file: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("perf-log.json")
    /// Кадры конвейера внутри задачи на плашке: попытки, движок, кредиты, первый ответ — к записи задачи.
    private static var pending: [String: PerfEntry] = [:]

    // MARK: Запись

    /// Записать замер. Можно звать из любого потока.
    static func record(_ entry: PerfEntry) {
        lock.lock(); defer { lock.unlock() }
        var list = readLocked()
        list.append(entry)
        if list.count > limit { list.removeFirst(list.count - limit) }
        writeLocked(list)
    }

    /// Короткая запись: вид и секунды (голос, чертежи). `firstFrame` у голоса — то же время до первого звука.
    static func record(kind: PerfKind, seconds: Double, firstFrame: Double? = nil, outcome: PerfOutcome = .done,
                       engine: String? = nil, attempts: Int = 1, credits: Int? = nil, points: Int? = nil, started: Date? = nil) {
        record(PerfEntry(kind: kind, started: started ?? Date().addingTimeInterval(-seconds), firstFrame: firstFrame, total: max(0, seconds),
                         attempts: attempts, engine: engine, outcome: outcome, credits: credits, points: points))
    }

    /// Кадр конвейера, который идёт внутри задачи `job`: копится до её конца (`take`).
    /// `best` — кадр отдан лучшим вариантом (не прошёл строгую проверку или точный 3D‑кадр): итог задачи — «лучший вариант».
    static func accumulate(job: String, firstFrame: Double?, attempts: Int, engine: String?, credits: Int?, best: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        var entry = pending[job] ?? PerfEntry(kind: .room, started: Date(), total: 0, attempts: 0, outcome: .done)
        if best { entry.outcome = .best }
        if let firstFrame { entry.firstFrame = min(entry.firstFrame ?? firstFrame, firstFrame) }
        entry.attempts += attempts
        if let engine { entry.engine = engine }
        if let credits { entry.credits = (entry.credits ?? 0) + credits }
        pending[job] = entry
    }

    /// Накопленное по кадрам задачи `job` (и забыть).
    static func take(job: String) -> PerfEntry? {
        lock.lock(); defer { lock.unlock() }
        return pending.removeValue(forKey: job)
    }

    static func clear() {
        lock.lock(); defer { lock.unlock() }
        pending = [:]
        writeLocked([])
    }

    // MARK: Чтение

    static func entries() -> [PerfEntry] {
        lock.lock(); defer { lock.unlock() }
        return readLocked()
    }

    /// По каждому виду, что есть в журнале: последний, средний и худший (по общему времени удачных и лучших по сроку;
    /// ошибки и остановки — только счётчиком).
    static func stats(_ list: [PerfEntry]) -> [PerfStats] {
        PerfKind.allCases.compactMap { kind in
            let mine = list.filter { $0.kind == kind }
            let timed = mine.filter { $0.outcome == .done || $0.outcome == .best }.map(\.total)
            guard let last = timed.last else {
                return mine.isEmpty ? nil : PerfStats(kind: kind, count: mine.count, last: 0, average: 0, worst: 0, failures: mine.count)
            }
            return PerfStats(kind: kind, count: mine.count, last: last, average: timed.reduce(0, +) / Double(timed.count),
                             worst: timed.max() ?? last, failures: mine.count - timed.count)
        }
    }

    /// Минуты и секунды для «11 мин 20 с»: (0, 42) — «42 с».
    static func parts(_ seconds: Double) -> (minutes: Int, seconds: Int) {
        let whole = max(0, Int(seconds.rounded()))
        return (whole / 60, whole % 60)
    }

    // MARK: Файл

    private static func readLocked() -> [PerfEntry] {
        guard let file, let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([PerfEntry].self, from: data)) ?? []
    }

    private static func writeLocked(_ list: [PerfEntry]) {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(list) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

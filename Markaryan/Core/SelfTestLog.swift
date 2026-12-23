import Foundation

/// Итог самопроверки на симуляторе (Views/ScreenshotRoutes.swift, маршрут `nav-selftest`): каждый шаг сразу дописан в файл,
/// у шага есть номер и время, у всей проверки — предел. Зависла посередине — в файле видно, на каком шаге, и последняя
/// строка всё равно есть: `ГОТОВО · не прошло N`. Предел считает не главный поток — он как раз и может висеть.
final class SelfTestLog: @unchecked Sendable {
    struct State: Equatable, Sendable {
        var lines: [String] = []
        /// Сколько шагов закончено.
        var done = 0
        var failed = 0
        var finished = false
        /// Шаг, который идёт сейчас.
        var current: String?

        /// Заголовок итога — он же последняя строка файла, когда всё кончилось.
        var title: String {
            finished ? "ГОТОВО · не прошло \(failed)" : "ИДЁТ · шаг \(done + 1) · не прошло \(failed)"
        }
        /// Что показать на экране: что не прошло и последние строки.
        func shown(last count: Int) -> [String] {
            let tail = lines.suffix(count)
            return lines.dropLast(tail.count).filter { $0.hasPrefix("НЕТ") } + tail
        }
    }

    private let file: URL?
    private let limit: TimeInterval
    private let clock: () -> Date
    private let start: Date
    private let lock = NSLock()
    private var value = State()

    init(file: URL?, limit: TimeInterval, clock: @escaping () -> Date = { Date() }) {
        self.file = file
        self.limit = limit
        self.clock = clock
        start = clock()
        // Файл прошлого запуска — долой: по нему можно было бы принять старый итог за новый.
        if let file { try? Data().write(to: file) }
    }

    var state: State { locked { value } }

    /// Шаг начался.
    func begin(_ what: String) {
        locked { if !value.finished { value.current = what } }
    }

    /// Шаг кончился. `note` — подробность о непрошедшем.
    func end(_ passed: Bool, note: String = "") {
        locked {
            guard !value.finished, let what = value.current else { return }
            value.current = nil
            value.done += 1
            if !passed { value.failed += 1 }
            add(passed ? "+" : "НЕТ", number: value.done, what + (passed || note.isEmpty ? "" : " · " + note))
        }
    }

    /// Все шаги пройдены.
    func finish() {
        locked { if !value.finished { close() } }
    }

    /// Вышел предел. Шаг, который шёл, — не прошёл; между шагами — тоже: до конца проверка не дошла.
    @discardableResult func expire() -> Bool {
        locked {
            guard !value.finished else { return false }
            value.failed += 1
            add("НЕТ", number: value.done + 1, (value.current ?? "следующий шаг не начался") + " · не уложились в \(Int(limit)) с")
            close()
            return true
        }
    }

    /// Завести часы предела — на своей очереди. `then` зовётся там же, если предел вышел.
    func watch(then: @escaping @Sendable () -> Void = {}) {
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + limit) { [self] in
            if expire() { then() }
        }
    }

    // MARK: Под замком

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    private func close() {
        value.finished = true
        value.current = nil
        write(value.title)
    }

    private func add(_ mark: String, number: Int, _ text: String) {
        let seconds = String(format: "%.1f", clock().timeIntervalSince(start))
        let line = "\(mark) \(number < 10 ? "0" : "")\(number) · \(seconds) с · \(text)"
        value.lines.append(line)
        write(line)
    }

    private func write(_ line: String) {
        guard let file else { return }
        let data = Data((line + "\n").utf8)
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? data.write(to: file)
            return
        }
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    }
}

/// Снимки экранов не должны зависеть друг от друга: до запуска маршрута данные приложения в симуляторе стираются, и пустой
/// маршрут пуст, даже если до него снимали заполненный объект. Раньше объект примера оставался жить до конца съёмки.
enum RouteSandbox {
    /// Файлы итогов: их забирает Mac после запуска, следующий запуск их не трогает.
    static let kept: Set<String> = ["nav-selftest.txt", "launch-times.txt"]

    static func clean(_ folders: [URL], keeping kept: Set<String> = kept) {
        let manager = FileManager.default
        for folder in folders {
            let items = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for item in items where !kept.contains(item.lastPathComponent) { try? manager.removeItem(at: item) }
        }
    }
}

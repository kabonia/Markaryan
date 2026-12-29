import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Оплаченный кадр рендера, который не успели увидеть
//
// Готовый кадр сервер помнит по ключу три часа и отдаёт второй раз без оплаты. Но ключ жил только в памяти: приложение
// закрылось, пока рисовался кадр, — следующее нажатие шло с новым ключом, то есть за новую оплату. Теперь ключ лежит на
// диске, пока кадр не дошёл: тот же кадр (та же комната, отделка и вид) просит сервер прежним ключом. Дошёл — ключ забыт,
// и «Ещё вариант» снова новый кадр. У прогулки и 360° такая память своя (`Live360Pending`) — их ключи не трогаем.
// Только Foundation (Tests/PaidAnswers); зовёт GeometryLockedRender.

struct FrameKeyBook: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var key: String
        /// Какой это кадр: место в задаче и содержание (`FrameKeyBook.mark`).
        var mark: String
        var at: Date
    }

    /// Сервер держит кадр три часа после того, как он готов; запас — на часы и дорогу.
    static let window: TimeInterval = (2 * 60 + 50) * 60
    static let limit = 80
    /// Отдельный рендер, рендеры комнаты, картинки дома, дизайн по фото.
    private static let kinds = ["render:", "design:", "house:", "photodesign:"]
    /// Бесплатная перерисовка — ключ оплаченного кадра с этим хвостом.
    static let redraw = ":r1"

    private(set) var entries: [Entry] = []

    /// Ключ, с которым просить кадр: прежний, если за этот же кадр уже могли заплатить, иначе `key`.
    mutating func begin(_ key: String, mark: String, now: Date = Date()) -> String {
        guard Self.kinds.contains(where: key.hasPrefix) else { return key }
        entries.removeAll { now.timeIntervalSince($0.at) > Self.window }
        let mark = Self.place(key) + "|" + mark
        // «Повторить» в том же запуске идёт со своим прежним ключом.
        if let index = entries.firstIndex(where: { $0.key == key }) { entries[index].mark = mark; return key }
        if let same = entries.last(where: { $0.mark == mark }) { return same.key }
        entries.append(Entry(key: key, mark: mark, at: now))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        return key
    }

    /// Кадр дошёл: следующий такой же — новый.
    mutating func done(_ key: String) { entries.removeAll { $0.key == key } }

    /// Место кадра в задаче — без случайной метки запуска («-9F2A1C»): «house:дом:2-9F2A1C» → «house:дом:2». У отдельных
    /// рендеров («render:…») номер случайный целиком — их узнаём по содержанию.
    static func place(_ key: String) -> String {
        guard !key.hasPrefix("render:") else { return "render" }
        return key.replacingOccurrences(of: "-[0-9A-F]{6}(?=$|-|:)", with: "", options: .regularExpression)
    }

    /// Метка правки готовой картинки: слова человека (не перевод — он каждый раз чуть другой), отмеченное место (доли ширины и
    /// высоты), товар с фото и движок. Другое место — другая правка, даже если слова те же.
    static func edit(text: String, at place: CGPoint, goods: [String] = [], engine: String? = nil, pixels: [UInt8]) -> String {
        let spot = String(format: "%.2f:%.2f", Double(place.x), Double(place.y))
        return mark(words: ["edit", text.trimmingCharacters(in: .whitespacesAndNewlines), spot, engine ?? ""] + goods, pixels: pixels)
    }

    /// Метка содержания: слова запроса, товары и грубый отпечаток эскиза (`pixels` — серые клетки 0…255). Мелкая рябь
    /// картинки её не меняет, а если и изменит — кадр просто пойдёт с новым ключом, как раньше.
    static func mark(words: [String], pixels: [UInt8]) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        func add(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        for word in words {
            word.utf8.forEach(add)
            add(0xFF)
        }
        pixels.forEach { add($0 / 48) }
        return String(hash, radix: 36)
    }

    // MARK: Диск

    static func load(_ url: URL) -> FrameKeyBook {
        guard let data = try? Data(contentsOf: url), let book = try? JSONDecoder().decode(FrameKeyBook.self, from: data) else { return FrameKeyBook() }
        return book
    }

    func save(_ url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Книга ключей этого iPhone.
final class FrameKeys: @unchecked Sendable {
    static let shared = FrameKeys()
    private let url: URL
    private let lock = NSLock()
    private var book: FrameKeyBook?
    /// Кадры этого запуска, которые просили прежним ключом: новый → тот, с которым кадр оплачен.
    private var paid: [String: String] = [:]

    init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("frame-keys.json")
    }

    func begin(_ key: String, mark: String, now: Date = Date()) -> String {
        // Перерисовку сервер даёт от того ключа, с которым кадр оплачен; своей записи в книге у неё нет.
        if key.hasSuffix(FrameKeyBook.redraw) {
            let base = String(key.dropLast(FrameKeyBook.redraw.count))
            lock.lock(); defer { lock.unlock() }
            return (paid[base] ?? base) + FrameKeyBook.redraw
        }
        let used = edit { $0.begin(key, mark: mark, now: now) }
        if used != key { lock.lock(); paid[key] = used; lock.unlock() }
        return used
    }

    func done(_ key: String?) { if let key { edit { $0.done(key) } } }

    /// Кадр этой задачи уже просили, а он не дошёл: остановят и запустят снова — сервер отдаст его без второй оплаты.
    /// `fits` — ключ от этой задачи.
    func holds(now: Date = Date(), _ fits: (String) -> Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let entries = (book ?? FrameKeyBook.load(url)).entries.filter { now.timeIntervalSince($0.at) <= FrameKeyBook.window }.map(\.key)
        return entries.contains(where: fits) || paid.contains { fits($0.key) && entries.contains($0.value) }
    }

    private func edit<T>(_ change: (inout FrameKeyBook) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        let old = book ?? FrameKeyBook.load(url)
        var next = old
        let result = change(&next)
        book = next
        if next != old { next.save(url) }
        return result
    }
}

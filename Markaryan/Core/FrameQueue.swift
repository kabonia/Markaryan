import Foundation

// MARK: - Очередь кадров на сервере: чтобы прогулку и фото 360° можно было запустить и свернуть приложение
//
// Кадр рисуется так: iPhone снимает вид с 3D‑модели → сервер рисует → iPhone сверяет кадр с моделью. Снять вид и сверить без
// открытого приложения нельзя, а отправить и дождаться — можно: этим занимается сама iOS. Поэтому виды всех кадров снимаются
// заранее и лежат готовыми запросами («посылками»). Свернули приложение — все, что не успели, уходят фоновой загрузкой;
// вернулись — сервер отдаёт нарисованное по тому же ключу, второй раз не списывает, iPhone сверяет и собирает ролик.
// Здесь — только список и правила (Foundation, Tests/FrameQueue). Файлы и сеть — Core/FrameCourier.swift.

/// Один кадр, который можно отправить без приложения.
struct FrameParcel: Codable, Equatable {
    enum State: String, Codable {
        /// Вид снят, запрос лежит на диске; ждёт, свернут ли приложение.
        case ready
        /// Ушёл фоновой загрузкой.
        case sent
        /// Сервер нарисовал, ответ лежит на диске.
        case answered
        /// Сервер отказал или связь пропала: нарисуется обычным путём.
        case failed
    }

    /// Ключ запроса — тот же, что у обычного пути: «walk:<прогулка>:k3-AB12CD:a1».
    var key: String
    /// Общая часть ключей одной работы: «<прогулка>».
    var job: String
    /// Имя файла без расширения: «<имя>.json» — запрос, «<имя>.answer» — ответ.
    var file: String
    var state: State = .ready
    var at: Date
}

struct FrameQueue: Codable, Equatable {
    private(set) var parcels: [FrameParcel] = []

    /// Запрос и ответ старше не нужны: сервер помнит нарисованное три часа, а комнату за сутки могли и переделать.
    static let life: TimeInterval = 24 * 3600

    /// Новая посылка. Прежняя с тем же ключом: ответ уже есть — оставляем его (за него заплачено), иначе заменяем.
    /// Возвращает имя файла, которое стало лишним.
    @discardableResult
    mutating func add(_ parcel: FrameParcel) -> String? {
        guard let old = parcels.firstIndex(where: { $0.key == parcel.key }) else { parcels.append(parcel); return nil }
        if parcels[old].state == .answered { return parcel.file }
        let file = parcels[old].file
        parcels[old] = parcel
        return file == parcel.file ? nil : file
    }

    func parcel(_ key: String) -> FrameParcel? { parcels.first { $0.key == key } }

    /// Что отправлять, когда приложение свернули: снятые виды, по порядку кадров.
    var waiting: [FrameParcel] { parcels.filter { $0.state == .ready } }
    var sending: [FrameParcel] { parcels.filter { $0.state == .sent } }

    mutating func mark(_ key: String, _ state: FrameParcel.State, at: Date) {
        guard let index = parcels.firstIndex(where: { $0.key == key }) else { return }
        parcels[index].state = state
        parcels[index].at = at
    }

    /// Вернулись раньше, чем iOS начала отправку: посылка снова ждёт (кадр нарисует обычный путь).
    mutating func recall(_ key: String, at: Date) {
        guard parcel(key)?.state == .sent else { return }
        mark(key, .ready, at: at)
    }

    /// Кадр готов, посылка не нужна. Возвращает её файл — удалить.
    @discardableResult
    mutating func remove(_ key: String) -> String? {
        guard let index = parcels.firstIndex(where: { $0.key == key }) else { return nil }
        return parcels.remove(at: index).file
    }

    /// Работу остановили: неотправленное и отправленное забыть, а оплаченные ответы оставить — их заберёт следующий запуск.
    mutating func stop(_ job: String) -> [String] {
        let gone = parcels.filter { $0.job == job && $0.state != .answered }
        parcels.removeAll { $0.job == job && $0.state != .answered }
        return gone.map(\.file)
    }

    /// Устаревшее. Возвращает файлы, которые удалить.
    mutating func prune(now: Date) -> [String] {
        let gone = parcels.filter { now.timeIntervalSince($0.at) > Self.life }
        parcels.removeAll { now.timeIntervalSince($0.at) > Self.life }
        return gone.map(\.file)
    }

    /// Нарисованный без нас ответ на кадр, у ключа которого такое начало («walk:<прогулка>:k3-»).
    func isAnswered(prefix: String) -> Bool { parcels.contains { $0.state == .answered && $0.key.hasPrefix(prefix) } }

    /// Есть ли оплаченный ответ того запуска: пока он не забран, ключи кадров должны остаться прежними.
    func isAnswered(launch: String) -> Bool { !launch.isEmpty && parcels.contains { $0.state == .answered && $0.key.contains("-" + launch) } }

    /// Сколько кадров работы нарисовано без нас и сколько всего уходило.
    func progress(_ job: String) -> (done: Int, total: Int) {
        let mine = parcels.filter { $0.job == job && $0.state != .ready }
        return (mine.filter { $0.state == .answered }.count, mine.count)
    }

    /// Когда начинать отправку каждой посылки, секунды от сейчас: не чаще `pace` запросов в минуту — чаще сервер просит
    /// подождать, а повторить без приложения некому. Первые четыре — сразу, как при открытом приложении.
    static func starts(count: Int, pace: Int, atOnce: Int = 4) -> [TimeInterval] {
        guard count > 0 else { return [] }
        let step = max(8, 60 / Double(max(1, pace)))
        return (0..<count).map { $0 < atOnce ? 0 : Double($0 - atOnce + 1) * step }
    }

    /// «walk:<прогулка>:k3-AB12CD:a1» → «<прогулка>».
    static func job(ofKey key: String) -> String? {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }
}

// MARK: - Можно ли свернуть: одни и те же слова до оплаты и во время работы

/// Прогулка, фото 360°: что делается без открытого приложения, а что — нет.
enum FrameWait: Equatable {
    case film, photo360

    /// До оплаты: честно, чем занят iPhone сам. Русский ключ.
    var before: String {
        switch self {
        case .film:
            return "Первую минуту не сворачивайте: iPhone снимает виды с вашей 3D‑модели. Дальше кадры рисуются и без приложения. Ролик iPhone соберёт, когда вернётесь, — около минуты."
        case .photo360:
            return "Первые минуты не сворачивайте: iPhone снимает виды с вашей 3D‑модели. Дальше они рисуются и без приложения, а проверит и склеит их iPhone, когда вернётесь."
        }
    }

    /// Во время работы: сняты ли уже все виды. Русский ключ.
    func now(prepared: Bool) -> String {
        guard prepared else { return "Пока не сворачивайте приложение: iPhone снимает виды с вашей 3D‑модели." }
        switch self {
        case .film: return "Можно свернуть приложение: кадры дорисуются сами. Вернётесь — iPhone соберёт ролик."
        case .photo360: return "Можно свернуть приложение: фото дорисуются сами. Вернётесь — iPhone проверит их и склеит."
        }
    }
}

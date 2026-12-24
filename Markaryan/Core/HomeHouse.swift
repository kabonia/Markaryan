import Foundation

// MARK: - «Дом с окнами»: главный экран
// Снимок дома один на всех, окна размечены по нему. У новичка окно — возможность приложения, дальше окно — его комната: снята — в окне
// тусклый свет, работают или готово — горит, ждёт приёмки — мигает. Здесь же «Три дела на вечер», «Пока вас не было» и «Часто берёте».
// Чистый Foundation, проверяется тестами (Tests/HomeHouse); живые данные собирает HomeRoot.swift.

/// Где на снимке окна. Координаты — в долях исходника 1130 × 1200, из которого сделаны все пять картинок.
enum HomePanes {
    struct Point: Equatable, Sendable { let x: Double, y: Double }

    static let width = 1130.0
    static let height = 1200.0

    /// Девять окон и дверь — последней.
    static let panes: [[Point]] = [
        [(66.3, 459.8), (158.2, 448.5), (158.2, 587.8), (66.3, 595.4)],
        [(352.6, 468.1), (414.3, 462.0), (414.3, 573.5), (352.6, 576.5)],
        [(521.3, 401.8), (607.2, 389.7), (607.2, 561.5), (521.3, 564.5)],
        [(614.0, 389.0), (703.6, 380.7), (703.6, 557.0), (614.0, 560.7)],
        [(709.7, 379.9), (797.0, 370.9), (797.0, 549.4), (709.7, 556.2)],
        [(323.9, 621.7), (472.4, 618.0), (472.4, 763.4), (323.9, 761.1)],
        [(598.9, 615.7), (798.6, 608.9), (798.6, 776.2), (598.9, 773.9)],
        [(836.2, 606.7), (889.0, 605.2), (889.0, 783.7), (836.2, 783.7)],
        [(910.0, 606.7), (1011.0, 618.7), (1011.0, 766.4), (910.0, 773.9)],
        [(222.2, 627.8), (297.6, 625.5), (297.6, 757.3), (222.2, 757.3)],
    ].map { $0.map { Point(x: $0.0, y: $0.1) } }

    /// Узкие окна сбоку: горят, только когда дом готов.
    static let side: [[Point]] = [
        [(986.9, 448.5), (1024.6, 460.5), (1024.6, 549.4), (986.9, 540.4)],
        [(1044.1, 475.6), (1062.2, 481.6), (1062.2, 575.0), (1044.1, 570.5)],
        [(1039.6, 632.3), (1060.7, 633.8), (1060.7, 730.2), (1039.6, 733.2)],
    ].map { $0.map { Point(x: $0.0, y: $0.1) } }

    /// Окна новичка: по одному на возможность, дверь — не окно.
    static let windows = 9

    static func center(_ pane: Int) -> Point {
        let xs = panes[pane].map(\.x), ys = panes[pane].map(\.y)
        return Point(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
    }

    static func top(_ pane: Int) -> Double { panes[pane].map(\.y).min()! }
    static func bottom(_ pane: Int) -> Double { panes[pane].map(\.y).max()! }

    /// Какие окна чьи. До шести комнат — большие окна целиком, дальше они делятся; больше десяти на доме не видно — остальные
    /// в списке комнат ниже.
    static func groups(_ rooms: Int) -> [[Int]] {
        guard rooms > 0 else { return [] }
        var out = [[2, 3, 4], [6, 7, 8], [0], [5], [1], [9]]
        if rooms <= out.count { return Array(out.prefix(rooms)) }
        // Седьмая и дальше берут по одному стеклу у больших окон — прежние комнаты своих окон не меняют.
        for (from, pane) in [(1, 8), (0, 4), (1, 7), (0, 3)] where out.count < min(rooms, panes.count) {
            out[from].removeAll { $0 == pane }
            out.append([pane])
        }
        return out
    }

    /// Какого окна коснулись: ближайшее, но не дальше `reach`.
    static func pane(x: Double, y: Double, reach: Double = 120) -> Int? {
        let near = panes.indices.map { pane -> (pane: Int, far: Double) in
            let c = center(pane)
            return (pane, ((c.x - x) * (c.x - x) + (c.y - y) * (c.y - y)).squareRoot())
        }.min { $0.far < $1.far }
        return near.flatMap { $0.far <= reach ? $0.pane : nil }
    }
}

/// Что за каким окном сейчас: свои комнаты, а на свободных окнах — возможности приложения, в которые ещё не заглядывали.
/// Окно, на которое можно нажать, всегда отмечено точкой: ночью тёмное стекло на тёмном доме иначе не разглядеть.
struct HomeWindows: Equatable {
    /// Комнаты по порядку: какие окна чьи.
    let groups: [[Int]]
    /// Окно → возможность, которую ещё не смотрели.
    let fresh: [Int: Int]
    /// Окно без комнаты → возможность, которую уже смотрели: в нём горит свет.
    let known: [Int: Int]
    /// Сколько возможностей впереди.
    let left: Int

    init(rooms: Int, seen: Set<Int>, features: Int = HomePanes.windows) {
        groups = HomePanes.groups(rooms)
        let taken = Set(groups.flatMap { $0 })
        let all = Array(0..<features), unseen = all.filter { !seen.contains($0) }
        let free = all.filter { !taken.contains($0) }
        fresh = Self.placed(unseen, on: free)
        let dark = fresh
        known = Dictionary(uniqueKeysWithValues: free.filter { dark[$0] == nil }.map { ($0, $0) })
        left = unseen.count
    }

    /// Возможность стоит на своём месте, пока оно свободно; остальные занимают освободившиеся по порядку.
    static func placed(_ unseen: [Int], on free: [Int]) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for item in unseen where free.contains(item) { out[item] = item }
        var rest = unseen.filter { out[$0] == nil }
        for place in free where out[place] == nil && !rest.isEmpty { out[place] = rest.removeFirst() }
        return out
    }

    /// Окно комнаты, на котором стоит её точка, — среднее.
    func middle(_ room: Int) -> Int { groups[room][groups[room].count / 2] }

    enum Look: Equatable { case room(Int), feature(Int), empty }
    /// Что откроет касание окна.
    func look(_ pane: Int) -> Look {
        if let room = groups.firstIndex(where: { $0.contains(pane) }) { return .room(room) }
        return (fresh[pane] ?? known[pane]).map { .feature($0) } ?? .empty
    }
}

/// Точки на снимке комнаты — у квартиры вместо дома. Координаты на снимке шириной 390 и высотой 306.
enum HomeFlatSpots {
    static let points: [HomePanes.Point] = [(62, 205), (195, 236), (345, 160), (300, 226), (118, 150), (252, 158)].map { HomePanes.Point(x: $0.0, y: $0.1) }

    /// Место → возможность, которую ещё не смотрели.
    static func fresh(seen: Set<Int>, features: Int = HomePanes.windows) -> [Int: Int] {
        HomeWindows.placed((0..<features).filter { !seen.contains($0) }, on: Array(points.indices))
    }

    /// Какой точки коснулись.
    static func spot(x: Double, y: Double, reach: Double = 40) -> Int? {
        let near = points.indices.map { index -> (index: Int, far: Double) in
            let dx = points[index].x - x, dy = points[index].y - y
            return (index, (dx * dx + dy * dy).squareRoot())
        }.min { $0.far < $1.far }
        return near.flatMap { $0.far <= reach ? $0.index : nil }
    }
}

/// Свет в окне комнаты.
enum HouseLight: Equatable {
    case dark, dim, on
    /// Горит и мигает: работы сделаны, ждут приёмки.
    case waiting

    init(_ state: RoomWorkState) {
        switch state {
        case .notStarted: self = .dim
        case .inProgress, .accepted: self = .on
        case .done: self = .waiting
        }
    }

    /// Насколько видно окно со светом поверх тёмного.
    var strength: Double {
        switch self {
        case .dark: return 0
        case .dim: return 0.5
        case .on, .waiting: return 1
        }
    }
}

/// Время суток на снимке дома.
enum HouseTime: Equatable {
    case morning, day, evening

    init(hour: Int) {
        switch hour {
        case 5..<11: self = .morning
        case 11..<17: self = .day
        default: self = .evening
        }
    }

    /// Дом без света и он же со светом во всех окнах — картинки в `Assets.xcassets/HomeHouse`.
    var pictures: (plain: String, lit: String) {
        switch self {
        case .morning: return ("house-morning", "house-morning-lit")
        case .day: return ("house-day", "house-lit")
        case .evening: return ("house-evening", "house-lit")
        }
    }
}

// MARK: - Одна строка под домом

enum HomeSummary {
    /// «Готово комнат: 2 из 6 · в работе: 1»; работ ещё нет — «Снято комнат: 3 · 64,2 м²». nil — комнат нет.
    static func line(_ states: [RoomWorkState], area: String) -> String? {
        guard !states.isEmpty else { return nil }
        let ready = states.filter { $0 == .done || $0 == .accepted }.count
        let going = states.filter { $0 == .inProgress }.count
        guard ready + going > 0 else { return String(format: "Снято комнат: %1$lld · %2$@".tr, states.count, area) }
        let head = String(format: "Готово комнат: %1$lld из %2$lld".tr, ready, states.count)
        return going > 0 ? head + " · " + String(format: "в работе: %lld".tr, going) : head
    }
}

// MARK: - «Три дела на первый вечер»

/// Снять комнату → увидеть её в новом стиле → узнать цену. Показывается новичку на «Доме», пока не сделано всё три или он не закрыл.
struct FirstEvening: Equatable {
    enum Step: Int, CaseIterable, Identifiable {
        case room, style, price

        var id: Int { rawValue }

        /// Русские ключи.
        var title: String {
            switch self {
            case .room: return "Снять комнату"
            case .style: return "Увидеть новый стиль"
            case .price: return "Узнать цену ремонта"
            }
        }

        var clip: String {
            switch self {
            case .room: return "scan"
            case .style: return "render"
            case .price: return "smeta"
            }
        }

        /// Пояснение до дела и после.
        var note: String {
            switch self {
            case .room: return "2 минуты, бесплатно"
            case .style: return "минута, за кредиты"
            case .price: return "сразу, бесплатно"
            }
        }

        var done: String {
            switch self {
            case .room: return "план и размеры готовы"
            case .style: return "вариант сохранён в комнате"
            case .price: return "смета сохранена"
            }
        }

        var button: String {
            switch self {
            case .room: return "Снять комнату"
            case .style: return "Показать новый стиль"
            case .price: return "Узнать цену"
            }
        }
    }

    /// Сделано дел подряд с начала: 0…3.
    let done: Int

    /// Чья это подсказка: объект, с которого человек начинал. Другие объекты и бывалых она не трогает.
    static let objectKey = "home.firstEvening"

    var step: Step? { Step(rawValue: done) }
    var isOver: Bool { step == nil }

    /// nil — показывать незачем: человек уже закрыл, комнат больше двух или начались работы.
    init?(rooms: Int, styled: Bool, priced: Bool, working: Bool, mine: Bool) {
        guard mine, rooms <= 2, !working else { return nil }
        done = rooms == 0 ? 0 : (!styled ? 1 : (!priced ? 2 : 3))
    }

    /// Слова над делами. `flat` — квартира: дома с окнами у неё нет.
    func title(flat: Bool) -> String {
        switch done {
        case 0: return flat ? "Начнём с комнаты" : "Дом пока тёмный"
        case 1: return "Первая комната есть"
        case 2: return "Вот какой она станет"
        default: return "Вы освоились"
        }
    }

    /// `room` — «Гостиная, 18 м²», уже переведено.
    func note(flat: Bool, room: String?) -> String {
        switch done {
        case 0: return "Три дела на вечер, минут пять".tr
        case 1:
            guard let room else { return "План и размеры готовы".tr }
            return room + ". " + (flat ? "План и размеры готовы" : "В доме загорелось окно").tr
        case 2: return "Стиль сохранён, осталось узнать цену".tr
        default: return (flat ? "Всё нужное теперь на главном экране" : "Тёмные окна откроете, когда захочется").tr
        }
    }
}

// MARK: - «Пока вас не было»

/// Новое от мастеров с прошлого захода: сдал работу, прислал фото, написал.
struct HomeStory: Identifiable, Equatable {
    let id: String
    /// Подпись под кружком — уже переведена: «Штукатурка», «6 фото», «Сообщение».
    let label: String
    /// Крупно на весь экран.
    let title: String
    /// «Гостиная · вчера в 17:20» собирает экран: здесь кто и когда.
    let who: String
    let date: Date
    let photo: UUID?
    let clip: String
    /// Русский ключ.
    let button: String
    let open: AppSpot

    /// Больше пяти за раз не показываем: остальное — в «Работах».
    static let limit = 5

    static func list(_ works: ObjectWorks, tasks: [ProjectTask], since: Date) -> [HomeStory] {
        var out: [HomeStory] = []
        for item in works.handovers where item.status == .sent && item.at > since {
            let name = item.isTask ? tasks.first { $0.id == item.id }?.title : works.schedule.first { $0.id == item.id }?.title
            guard let name, !name.isEmpty else { continue }
            out.append(HomeStory(id: "hand-" + item.id.uuidString, label: name, title: String(format: "%@ — готово, посмотрите".tr, name), who: item.worker,
                                 date: item.at, photo: item.photos.first, clip: "crew", button: "Проверить и принять",
                                 open: item.isTask ? .task(item.id) : .work(item.id)))
        }
        for report in works.reports where report.crew != nil && report.createdAt > since {
            let text = report.needs.isEmpty ? report.lines.first?.title ?? "" : report.needs
            let many = String(format: "%lld фото".tr, report.photos.count)
            out.append(HomeStory(id: "report-" + report.id.uuidString, label: report.photos.isEmpty ? "Сообщение".tr : many,
                                 title: text.isEmpty ? (report.photos.isEmpty ? "Новый отчёт за день".tr : many) : text, who: report.author,
                                 date: report.createdAt, photo: report.photos.first, clip: "photo", button: "Открыть отчёт", open: .report(report.id)))
        }
        return Array(out.sorted { $0.date > $1.date }.prefix(limit))
    }
}

// MARK: - «Часто берёте»

/// Четыре функции под рукой: свои или, пока человек не выбрал, самые нужные на объекте.
enum HomePicks {
    static let key = "home.picks"
    static let count = 4
    /// Из чего выбирают — по порядку на листе.
    static let choices: [AppSpot] = [.scanReceipt, .files, .ruler, .spending, .tasks, .estimate, .shopping, .designPhoto, .team, .calculators, .schedule, .remarks]

    static func read(_ saved: String) -> [AppSpot] {
        let known = Dictionary(uniqueKeysWithValues: choices.map { ($0.key, $0) })
        var out: [AppSpot] = []
        for key in saved.split(separator: ",").map(String.init) {
            if let spot = known[key], !out.contains(spot) { out.append(spot) }
        }
        return out.count == count ? out : Array(choices.prefix(count))
    }

    static func write(_ spots: [AppSpot]) -> String { spots.map(\.key).joined(separator: ",") }

    /// Касание функции на листе: стоит — убрать, места нет — вытеснить первую.
    static func toggled(_ spot: AppSpot, in picked: [AppSpot]) -> [AppSpot] {
        if picked.contains(spot) { return picked.filter { $0 != spot } }
        return (picked.count < count ? picked : Array(picked.dropFirst())) + [spot]
    }
}

import Foundation

// MARK: - Дом с окнами на «Главной»
// Снимок дома один на всех, окна размечены по нему: за каждым — одна функция, у новичка и в разгар ремонта те же самые. Здесь же
// «Новости» мастеров для «Ждут вас». Чистый Foundation, проверяется тестами (Tests/HomeHouse); сам дом рисует HomeHouseScene.swift.

/// Где на снимке окна. Координаты — в долях исходника 1130 × 1200, из которого сделаны все пять картинок.
enum HomePanes {
    struct Point: Equatable, Sendable { let x: Double, y: Double }

    static let width = 1130.0
    static let height = 1200.0

    /// Девять окон: верхний этаж слева направо, потом нижний.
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
    ].map { $0.map { Point(x: $0.0, y: $0.1) } }

    /// В каком порядке вечером загорается свет: вразнобой, как в настоящем доме.
    static let lighting = [3, 7, 1, 5, 0, 6, 2, 4, 8]

    /// Обход огонька: через окно, чтобы он гулял по всему дому, а не полз по ряду.
    static let walk = [0, 2, 4, 6, 8, 1, 3, 5, 7]
    static func next(after pane: Int) -> Int { walk[((walk.firstIndex(of: pane) ?? -1) + 1) % walk.count] }

    static func center(_ pane: Int) -> Point {
        let xs = panes[pane].map(\.x), ys = panes[pane].map(\.y)
        return Point(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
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

    /// Больше пяти за раз не показываем: остальное — в «Мастерах».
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

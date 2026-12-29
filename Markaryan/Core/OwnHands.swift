import Foundation

// MARK: - «Что сделаю сам»: за какие работы человек берётся без опыта, сколько он сбережёт и сколько вечеров уйдёт
// Работа из суммы уходит, материалы остаются (`StudioEstimate.Line.ownHands`). Время — по выработке мастера из «Прайса работ»,
// но медленнее: новичок делает то же в полтора–два с половиной раза дольше. Чистый Foundation (Tests/RepairQuote).

enum OwnHands {
    struct Job: Identifiable, Equatable {
        /// Начало кода работ прайса: «finish.paint», «demo.». Его и помнит объект.
        let id: String
        /// Русский ключ.
        let title: String
        /// Во сколько раз дольше мастера.
        let slow: Double
        /// Сколько единиц за день у работ, которым прайс дней не считает (мешки мусора).
        var perDay: Double = 0
    }

    /// По ходу ремонта. Электрики, воды, гидроизоляции, стяжки, штукатурки и плитки здесь нет намеренно: ошибка там стоит
    /// дороже сбережённого.
    static let jobs: [Job] = [
        Job(id: "demo.", title: "Снять старую отделку", slow: 1.6),
        Job(id: "rough.primer", title: "Грунтовка", slow: 1.4),
        Job(id: "finish.putty", title: "Шпаклёвка стен", slow: 2.5),
        Job(id: "finish.ceiling.paint", title: "Шпаклёвка и покраска потолка", slow: 2.2),
        Job(id: "finish.paint", title: "Покраска стен", slow: 1.8),
        Job(id: "finish.wallpaper", title: "Поклейка обоев", slow: 2),
        Job(id: "finish.laminate", title: "Укладка ламината", slow: 2),
        Job(id: "finish.skirting", title: "Плинтус", slow: 1.8),
        Job(id: "log.bags", title: "Вынести мусор", slow: 1, perDay: 60),
        Job(id: "log.cleaning", title: "Уборка после ремонта", slow: 1.5),
    ]

    /// Вечер после работы, часов, и рабочий день мастера.
    static let evening = 3.0
    static let masterDay = 8.0

    /// Работа, за которую можно взяться самому: что она даёт и чего стоит.
    struct Offer: Identifiable, Equatable {
        let job: Job
        /// Сколько стоит работа мастера, ₽: столько уйдёт из суммы.
        let saves: Double
        let evenings: Int
        /// Человек уже взял её на себя.
        let mine: Bool
        var id: String { job.id }
    }

    /// Что из этой сметы можно сделать самому — по порядку ремонта. Чего в смете нет, того не предлагаем.
    static func offers(_ estimate: StudioEstimate) -> [Offer] {
        jobs.compactMap { job in
            let lines = estimate.lines.filter { line in line.code.map { StudioEstimate.Line.covers(job.id, $0) } == true && line.labor + line.ownHands > 0 }
            let saves = lines.reduce(0) { $0 + $1.labor + $1.ownHands }
            guard saves >= 500 else { return nil }
            return Offer(job: job, saves: saves, evenings: evenings(lines, job), mine: lines.contains { $0.ownHands > 0 })
        }
    }

    /// Вечеров на эти работы: выработка мастера × во сколько раз новичок медленнее; меньше одного вечера не бывает.
    static func evenings(_ lines: [StudioEstimate.Line], _ job: Job) -> Int {
        let days = lines.reduce(0.0) { sum, line in
            let rate = line.code.flatMap(WorksPriceBook.rate)
            let perDay = (rate?.perDay ?? 0) > 0 ? rate?.perDay ?? 0 : job.perDay
            return sum + (perDay > 0 ? line.quantity / perDay : 0)
        }
        return max(1, Int((days * masterDay * job.slow / evening - 0.001).rounded(.up)))
    }

    /// Сбережено и сколько вечеров — по отмеченным.
    static func sum(_ offers: [Offer]) -> (saves: Double, evenings: Int) {
        let mine = offers.filter(\.mine)
        return (mine.reduce(0) { $0 + $1.saves }, mine.reduce(0) { $0 + $1.evenings })
    }

    /// Отметить или снять: настройка объекта; пусто — nil, как у объекта, где об этом не спрашивали.
    static func toggled(_ id: String, in chosen: [String]?) -> [String]? {
        var list = chosen ?? []
        if let index = list.firstIndex(of: id) { list.remove(at: index) } else { list.append(id) }
        return list.isEmpty ? nil : list
    }
}

// MARK: - Ползунок «просто — дорого»

/// Где стоит ползунок между тремя ремонтами: какие две картинки видны и сколько стоит то, что под пальцем. На деление он встаёт
/// сам — сумма в покое всегда посчитана, а не взята между двумя.
struct TierScale: Equatable {
    let sums: [Double]
    /// 0 — первый ремонт, 1 — второй, 2 — третий.
    var position: Double

    private var at: Double { min(max(position, 0), Double(max(0, sums.count - 1))) }
    var low: Int { min(Int(at), max(0, sums.count - 1)) }
    var high: Int { min(low + 1, max(0, sums.count - 1)) }
    /// Насколько проступила вторая картинка, 0…1.
    var share: Double { at - Double(low) }
    var nearest: Int { min(Int(at.rounded()), max(0, sums.count - 1)) }
    var sum: Double { sums.isEmpty ? 0 : sums[low] + (sums[high] - sums[low]) * share }
}

extension RepairQuote {
    /// Что даёт этот ремонт против ремонта попроще: на сколько дороже и что другого в отделке. nil — сравнивать не с чем.
    func gain(over cheaper: RepairQuote) -> (more: Double, what: [String])? {
        let more = total.typical - cheaper.total.typical
        guard more > 0 else { return nil }
        let new = finish.filter { !cheaper.finish.contains($0) }
        return (more, new)
    }
}

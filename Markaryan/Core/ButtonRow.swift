import Foundation

// MARK: - Кнопки в ряд
// Поровну ряд не делится: «Открыть в 3D» длиннее «Прогулки», и при равных половинах первая ломалась на две строки, хотя у
// второй место оставалось. Ширина — по длине подписи; не хватает на всех — кнопки встают столбиком.

enum ButtonRow {
    /// До какой доли своей ширины кнопка сжимается без потерь: надпись 17 становится 15, значок остаётся.
    static let squeeze: CGFloat = 0.92
    /// Три кнопки и больше: столбик из них занял бы пол‑экрана, поэтому сжимаем сильнее — значок уходит, слово остаётся.
    static let squeezeMany: CGFloat = 0.74

    /// Ширины кнопок в ряду шириной `available`; nil — не помещаются, ставить столбиком.
    /// `ideal` — сколько каждой нужно, чтобы подпись встала одной строкой в полный размер.
    static func widths(ideal: [CGFloat], available: CGFloat, spacing: CGFloat) -> [CGFloat]? {
        guard !ideal.isEmpty else { return [] }
        let gaps = spacing * CGFloat(ideal.count - 1)
        let wanted = ideal.reduce(0, +)
        guard available.isFinite else { return ideal }
        let room = available - gaps
        guard wanted > 0, room > 0 else { return nil }
        let limit = ideal.count > 2 ? squeezeMany : squeeze
        let scale = room / wanted
        guard scale >= limit else { return nil }
        return ideal.map { $0 * scale }
    }
}

// MARK: - Название в шапке

enum HeaderRow {
    /// Место названия между кнопками шапки: по центру всей шапки, пока помещается; иначе — у более широкой кнопки, а потом сжатое.
    static func title(ideal: CGFloat, total: CGFloat, left: CGFloat, right: CGFloat, gap: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let from = left + gap
        let to = max(from, total - right - gap)
        let width = min(max(ideal, 0), to - from)
        let middle = (total - width) / 2
        return (min(max(middle, from), to - width), width)
    }
}

// MARK: - Сегменты во всю ширину

/// Как делить место между вкладками переключателя. Поровну — пока помещается самое длинное слово; иначе каждому по слову,
/// а лишнее раздаётся поровну: одно слово не выходит мельче остальных.
enum SegmentWidths {
    static func split(_ ideals: [CGFloat], total: CGFloat) -> [CGFloat] {
        guard !ideals.isEmpty else { return [] }
        let count = CGFloat(ideals.count)
        let room = max(0, total)
        let even = room / count
        guard let widest = ideals.max(), widest > even else { return ideals.map { _ in even } }
        let wanted = ideals.reduce(0, +)
        guard wanted > room else { return ideals.map { $0 + (room - wanted) / count } }
        // Не помещаются и так — ужимаются все одинаково.
        return ideals.map { $0 * room / max(wanted, 1) }
    }
}

// MARK: - Высота листа по содержимому

/// Лист снизу открывается ровно по содержимому. Мерить один раз, при появлении, нельзя: в первый проход у листа ещё нет своей
/// ширины, подписи стоят узким столбиком, и высота выходит в полтора раза больше.
enum SheetFit {
    /// Уже этого лист не бывает — такая ширина значит, что раскладка ещё не готова.
    static let readyWidth: CGFloat = 200
    /// Ниже этого лист не открываем: не за что взяться пальцем.
    static let least: CGFloat = 220

    /// Новая высота листа; nil — оставить прежнюю (раскладка не готова или почти не изменилась).
    static func height(content: CGSize, now: CGFloat?) -> CGFloat? {
        guard content.width >= readyWidth, content.height > 0 else { return nil }
        let value = max(content.height.rounded(.up), least)
        if let now, abs(now - value) < 1 { return nil }
        return value
    }

    /// Содержимое выше `share` экрана — лист во весь рост, дальше прокрутка.
    static func isFull(_ height: CGFloat, screen: CGFloat, share: CGFloat = 0.86) -> Bool {
        screen > 0 && height > screen * share
    }
}

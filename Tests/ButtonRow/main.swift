import Foundation

// Кнопки в ряд, название в шапке и высота листа по содержимому (Core/ButtonRow.swift).

var failed = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failed += 1; print("НЕ ПРОШЛО:", what) }
}
func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }

// MARK: Ряд кнопок

// «Открыть в 3D» и «Прогулка» на карточке экрана 375: при равных половинах по 147 первой не хватало, а вместе они помещаются.
let pair = ButtonRow.widths(ideal: [168, 133], available: 303, spacing: 8)
check(pair != nil, "пара «Открыть в 3D» и «Прогулка» стоит в ряд на экране 375")
if let pair {
    check(near(pair[0] + pair[1] + 8, 303), "ряд занимает всю ширину")
    check(pair[0] > pair[1], "длинной подписи — больше места")
    check(pair[0] >= 168 * ButtonRow.squeeze, "сжатие не сильнее допустимого")
}
let half: CGFloat = (303 - 8) / 2
check(half < 168 * ButtonRow.squeeze, "поровну не поместилось бы — это и была ошибка")

let wide = ButtonRow.widths(ideal: [100, 50], available: 308, spacing: 8) ?? []
check(wide.count == 2 && near(wide[0], 200) && near(wide[1], 100), "лишнее место делится по длине подписи")

check(ButtonRow.widths(ideal: [204, 190], available: 303, spacing: 8) == nil, "«Сохранить копию» и «Открыть копию» — столбиком")
check(ButtonRow.widths(ideal: [168 * 1.6, 133 * 1.6], available: 303, spacing: 8) == nil, "крупный шрифт — столбиком")
check(ButtonRow.widths(ideal: [168, 133], available: 248, spacing: 8) == nil, "увеличенный экран 320 — столбиком")
check(ButtonRow.widths(ideal: [81, 142, 130], available: 303, spacing: 8) != nil, "три короткие — в ряд")
check(ButtonRow.widths(ideal: [160, 160, 160], available: 303, spacing: 8) == nil, "три длинные — столбиком")

check(ButtonRow.widths(ideal: [168], available: 303, spacing: 8).map { near($0[0], 303) } ?? false, "одна кнопка — во всю ширину")
check(ButtonRow.widths(ideal: [], available: 303, spacing: 8)?.isEmpty == true, "пустой ряд")
check(ButtonRow.widths(ideal: [168, 133], available: .infinity, spacing: 8).map { near($0[0], 168) && near($0[1], 133) } ?? false, "ширина не ограничена — свой размер")
check(ButtonRow.widths(ideal: [168, 133], available: 0, spacing: 8) == nil, "ширины ещё нет — без деления на ноль и отрицательных размеров")

// MARK: Название в шапке

let centered = HeaderRow.title(ideal: 150, total: 335, left: 44, right: 62, gap: 8)
check(near(centered.x + centered.width / 2, 335 / 2), "короткое название — ровно по центру экрана")
check(near(centered.width, 150), "короткое название не сжато")

let shifted = HeaderRow.title(ideal: 205, total: 335, left: 44, right: 62, gap: 8)
check(near(shifted.width, 205), "длинное название помещается целиком")
check(shifted.x >= 52 && shifted.x + shifted.width <= 335 - 70 + 0.01, "и не заходит на кнопки")

let squeezed = HeaderRow.title(ideal: 400, total: 335, left: 44, right: 62, gap: 8)
check(near(squeezed.x, 52) && near(squeezed.width, 335 - 52 - 70), "очень длинное — между кнопками")

let none = HeaderRow.title(ideal: 200, total: 80, left: 44, right: 62, gap: 8)
check(none.width >= 0, "тесно — без отрицательной ширины")

// MARK: Сегменты

let tabs: [CGFloat] = [74, 65, 60, 65, 48] // «Размеры · Дизайн · Смета · Работы · Фото» при 15
let shared = SegmentWidths.split(tabs, total: 344)
check(zip(shared, tabs).allSatisfy { $0 >= $1 }, "пять вкладок: каждое слово помещается целиком")
check(abs(shared.reduce(0, +) - 344) < 0.01, "вся ширина занята")
check(SegmentWidths.split([80, 30], total: 300) == [150, 150], "два слова — поровну")
check(abs(SegmentWidths.split(tabs, total: 200).reduce(0, +) - 200) < 0.01, "не помещаются — не вылезают")
check(SegmentWidths.split([], total: 100).isEmpty, "пусто — пусто")

// MARK: Высота листа

check(SheetFit.height(content: CGSize(width: 0, height: 900), now: nil) == nil, "ширины ещё нет — не верим высоте")
check(SheetFit.height(content: CGSize(width: 90, height: 1400), now: nil) == nil, "узкий первый проход — не верим")
check(SheetFit.height(content: CGSize(width: 386, height: 533.4), now: nil) == 534, "готовая раскладка — ровно по содержимому")
check(SheetFit.height(content: CGSize(width: 386, height: 534.2), now: 535) == nil, "доля точки — лист не дёргается")
check(SheetFit.height(content: CGSize(width: 386, height: 760), now: 534) == 760, "раскрыли «Ещё способы» — подрос")
check(SheetFit.height(content: CGSize(width: 386, height: 40), now: nil) == SheetFit.least, "не ниже наименьшего")
check(!SheetFit.isFull(534, screen: 874), "четыре способа — не во весь рост")
check(SheetFit.isFull(860, screen: 874), "выше экрана — во весь рост с прокруткой")
check(SheetFit.isFull(620, screen: 667), "на iPhone SE — раньше")
check(!SheetFit.isFull(900, screen: 0), "экран неизвестен — по содержимому")

print(failed == 0 ? "ButtonRow: всё прошло" : "ButtonRow: не прошло \(failed)")
exit(failed == 0 ? 0 : 1)

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Где стоит плашка, панель и переписка Ники
// Одно правило на все экраны: плашка не лежит ни на вкладках, ни на закреплённой кнопке, ни на панелях студии. Экран отмечает своё:
// закреплённый низ — `.nikaOrbAvoids()`, свободное место — `NikaRoom()` (студия, прогулка: там она встаёт в ряд, и экран сам
// раздвигается). Чистая геометрия, координаты окна; рядом — `OrbPlacement` (шар и «Отменить»). Проверка — Tests/NikaStage.

enum NikaPlacement {
    /// Экран под Никой.
    struct Field: Equatable, Sendable {
        var size: CGSize
        /// Строка состояния и полоска «домой».
        var top: CGFloat
        var bottom: CGFloat
        /// Верх панели вкладок; nil — вкладок на экране нет.
        var tabs: CGFloat? = nil
        /// Закреплённые внизу кнопки.
        var pinned: [CGRect] = []
        /// Место, которое оставил экран.
        var room: CGRect? = nil
        /// Поверх экрана лист не во весь рост: низ занят, верх затемнён — плашка вверху.
        var lowSheet = false
        /// iPad и широкое окно: Ника у того края, где её шар.
        var wide = false
    }

    static let gap: CGFloat = 8
    /// Плашка: одна строка; со вторым рядом кнопок — выше на `row`. Крупный шрифт растит обе.
    static let pill: CGFloat = 64
    static let row: CGFloat = 60
    /// Поле по бокам: на узком экране меньше, чтобы подпись помещалась.
    static func pillMargin(_ width: CGFloat) -> CGFloat { width < 380 ? 12 : 18 }
    static let pillWidest: CGFloat = 404
    static let panelMargin: CGFloat = 10
    static let panelWidest: CGFloat = 420
    /// Переписка — не выше этой доли экрана: верх экрана живой.
    static let chatShare: CGFloat = 0.7
    /// Выше плашку не утащить: там «Назад» и имя экрана.
    static let navigation: CGFloat = 60

    /// Плашка высотой `height`, но не выше экрана: список дел крупным шрифтом прокручивается. `y` — куда её или шар поставил человек:
    /// середина, доля высоты 0…1; меньше нуля — не двигали.
    static func pill(height wanted: CGFloat = pill, y stored: Double = -1, onLeft: Bool = false, in field: Field) -> CGRect {
        let height = min(wanted, max(pill, field.size.height - field.top - field.bottom - gap * 2))
        if let room = field.room {
            return CGRect(x: room.minX, y: room.minY, width: min(room.width, pillWidest), height: height)
        }
        let margin = pillMargin(field.size.width), width = min(field.size.width - margin * 2, pillWidest)
        let x = field.wide ? (onLeft ? margin : field.size.width - margin - width) : (field.size.width - width) / 2
        if field.lowSheet { return CGRect(x: x, y: field.top + gap, width: width, height: height) }
        let lowest = (field.tabs.map { $0 - gap } ?? field.size.height - field.bottom - 16) - height
        let highest = field.top + navigation
        var y = stored < 0 ? lowest : min(max(CGFloat(stored) * field.size.height - height / 2, highest), lowest)
        // Снизу вверх: поднялись над одной кнопкой — не встали ли на следующую.
        for button in field.pinned.sorted(by: { $0.maxY > $1.maxY })
        where CGRect(x: x, y: y - gap + 1, width: width, height: height + gap * 2 - 2).intersects(button) {
            y = button.minY - gap - height
        }
        return CGRect(x: x, y: max(y, field.top + gap), width: width, height: height)
    }

    /// Плашка внизу лежит на последних строках страницы: столько места экран оставляет под ней, от обычного её места до верха.
    /// nil — подняли выше, стоит вверху или на своём месте в студии: ничего не закрывает.
    static func covers(_ pill: CGRect, in field: Field) -> CGFloat? {
        guard field.room == nil, !field.lowSheet else { return nil }
        let rest = Self.pill(height: pill.height, in: field)
        guard pill.maxY > rest.minY else { return nil }
        return rest.maxY - min(pill.minY, rest.minY) + gap
    }

    /// Панель звонка — внизу, поверх вкладок: ненадолго, пока говорят. На широком экране встаёт над закреплённой кнопкой, если есть куда.
    static func panel(height: CGFloat, onLeft: Bool = false, in field: Field) -> CGRect {
        let width = min(field.size.width - panelMargin * 2, panelWidest)
        let x = field.wide ? (onLeft ? panelMargin * 2 : field.size.width - panelMargin * 2 - width) : (field.size.width - width) / 2
        let tall = min(height, field.size.height - field.top - field.bottom - 120)
        let box = CGRect(x: x, y: field.size.height - panelMargin - tall, width: width, height: tall)
        guard field.wide, let button = field.pinned.filter({ box.intersects($0) }).map(\.minY).min(), button - gap - tall >= field.top + navigation else { return box }
        return CGRect(x: x, y: button - gap - tall, width: width, height: tall)
    }

    /// Переписка: по содержимому, до 70 % экрана; с клавиатурой — над ней.
    static func chat(height: CGFloat, keyboard: CGFloat = 0, onLeft: Bool = false, in field: Field) -> CGRect {
        var box = panel(height: field.size.height, onLeft: onLeft, in: field)
        let floor = keyboard > 0 ? field.size.height - keyboard - gap : field.size.height - panelMargin
        let tall = min(height, field.size.height * chatShare, floor - field.top - gap)
        box.origin.y = floor - tall
        box.size.height = tall
        return box
    }

    /// Жест «вниз» берёт панель с запасом: палец начинает на 24 точки выше её полоски — это 16 над краем. Больше нельзя: кнопка
    /// экрана над панелью должна нажиматься серединой.
    static let grip: CGFloat = 16
    static func touchable(_ panel: CGRect) -> CGRect {
        CGRect(x: panel.minX, y: panel.minY - grip, width: panel.width, height: panel.height + grip)
    }
}

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Место шара Ники и плашек: никто не стоит на чужой кнопке
//
// Шар висит поверх всего приложения. Закреплённая внизу кнопка («Отправить», «Оплатил», «Купить») отмечает себя
// `.nikaOrbAvoids()` — и шар встаёт над ней, даже если его туда перетащили; кнопки не стало — возвращается, куда ставили.
// Плашка «Удалено · Отменить» стоит над вкладками и над шаром: её кнопка справа — как раз там, где он.
// Чистая геометрия (Tests/OrbPlacement); рисуют NikaFloatingOrb и AssistantOverlay.

enum OrbPlacement {
    /// Зона нажатия шара — его графитовая подложка.
    static let touch: CGFloat = 64
    /// Отступ от края экрана.
    static let edge: CGFloat = 12
    /// Просвет между шаром и тем, над чем он встал.
    static let gap: CGFloat = 8

    /// Где стоит шар (середина) на экране без системных полей, размером `size`. `storedY` — доля высоты, куда его
    /// перетащили; меньше нуля — не двигали, тогда `defaultBottom` от низа. Ниже своего места шар не опускается: иначе лёг бы на
    /// панель вкладок. `buttons` — закреплённые кнопки в тех же координатах,
    /// `slot` — место, которое экран сам оставил шару в их ряду (`NikaOrbSlot`): отметили весь ряд — шар всё равно стоит на нём.
    /// Перетащили — место уже не его, и он встаёт над рядом.
    static func rest(in size: CGSize, onLeft: Bool, storedY: Double, defaultBottom: CGFloat, buttons: [CGRect] = [], slot: CGRect? = nil) -> CGPoint {
        let own = storedY < 0 ? slot.map { CGPoint(x: $0.midX, y: $0.midY) } : nil
        let busy = buttons.filter { button in !(own.map(button.contains) ?? false) }
        // Своё место в ряду кнопок — ровно оно, хоть и у самого края экрана; чужая кнопка поверх него важнее.
        if let own, let slot, !busy.contains(where: { $0.intersects(slot) }) { return own }
        let half = touch / 2
        let x = onLeft ? edge + half : size.width - edge - half
        let lowest = size.height - defaultBottom - half
        let wanted = storedY < 0 ? lowest : min(CGFloat(storedY) * size.height, lowest)
        var point = clamped(CGPoint(x: x, y: wanted), in: size, edge: edge)
        // Снизу вверх: поднялись над одной — смотрим, не встали ли на следующую.
        for button in busy.sorted(by: { $0.maxY > $1.maxY }) where frame(point).insetBy(dx: 0, dy: -gap + 1).intersects(button) {
            point.y = button.minY - gap - half
        }
        return clamped(point, in: size, edge: edge)
    }

    /// Место в ряду меньше шара — шар уменьшается под него: в студии рядом с ним кнопки по 48.
    static func scale(storedY: Double, slot: CGRect?) -> CGFloat {
        guard storedY < 0, let slot else { return 1 }
        return min(1, max(min(slot.width, slot.height), 44) / touch)
    }

    static func frame(_ point: CGPoint) -> CGRect { CGRect(x: point.x - touch / 2, y: point.y - touch / 2, width: touch, height: touch) }

    /// Шар не выходит за безопасную зону: не под строку состояния и не под полоску «домой».
    static func clamped(_ point: CGPoint, in size: CGSize, edge: CGFloat) -> CGPoint {
        let half = touch / 2
        let minX = half + edge
        let maxX = max(minX, size.width - half - edge)
        let minY = half + 8
        let maxY = max(minY, size.height - half - 8)
        return CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY))
    }

    /// Какие из отмеченных кнопок и правда закреплены внизу, а не проезжают мимо в прокрутке: в нижней части экрана и не
    /// выше 140 над безопасной зоной.
    static func pinned(_ marks: [CGRect], window: CGRect, bottomInset: CGFloat) -> [CGRect] {
        let bottom = window.maxY - bottomInset
        return marks.filter { $0.maxY > bottom - 140 && $0.minY > window.minY + window.height * 0.4 }
    }

    /// Низ плашки над тем, что закреплено внизу экрана: вкладки (`base`), кнопки, другая плашка. `tops` — их верхние края в
    /// координатах окна, `inset` — верхнее системное поле: плашка считает без него.
    static func bottom(base: CGFloat, over tops: [CGFloat], inset: CGFloat, height: CGFloat) -> CGFloat {
        let raised = tops.map { height + inset - $0 + gap }
        // Кнопка уехала под верх экрана (лист закрывается) — это уже не низ.
        return max(base, raised.filter { $0 < height * 0.6 }.max() ?? 0)
    }

    /// Отступ плашки от низа безопасной зоны. `base` — над вкладками или закреплённой кнопкой; `orb` — рамка шара в тех же
    /// координатах (nil — шара нет). Шар рядом — плашка поднимается над ним целиком.
    static func toastBottom(base: CGFloat, height: CGFloat, orb: CGRect?, in size: CGSize) -> CGFloat {
        guard let orb else { return base }
        let top = size.height - base - height
        guard orb.maxY > top - gap, orb.minY < size.height - base + gap else { return base }
        let above = size.height - orb.minY + gap
        // Шар подняли под самый верх — плашка туда не полезет.
        return above + height + gap < size.height ? above : base
    }
}

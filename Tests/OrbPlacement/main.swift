import Foundation

// Шар Ники не стоит на закреплённых кнопках — ни на своём месте, ни там, куда его перетащили; плашка «Отменить» — над ним.
var failures = 0, passed = 0
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failures += 1; print("FAIL:", m) } }

// iPhone 390×844: без строки состояния и полоски «домой» — 390×763.
let size = CGSize(width: 390, height: 763)
func rest(_ buttons: [CGRect] = [], left: Bool = false, y: Double = -1, bottom: CGFloat = 70, in s: CGSize = size) -> CGPoint {
    OrbPlacement.rest(in: s, onLeft: left, storedY: y, defaultBottom: bottom, buttons: buttons)
}
/// Половина шара и крайние места: 12 от края сбоку, 8 сверху и снизу.
let r = OrbPlacement.touch / 2, leftX = 12 + r, topY = 8 + r
func covers(_ point: CGPoint, _ buttons: [CGRect]) -> Bool { buttons.contains { OrbPlacement.frame(point).intersects($0) } }

// Без кнопок — как раньше.
check(rest() == CGPoint(x: 390 - 12 - r, y: 763 - 70 - r), "default place")
check(rest(left: true).x == leftX && rest(y: 0.5).y == 381.5, "other side and dragged")
check(rest(y: 2, bottom: 0).y == 763 - topY && rest(y: 0).y == topY, "never off the screen")
check(rest(y: 0.97) == rest(), "dragged onto the tabs — not lower than its own place")

// Закреплённая кнопка во всю ширину.
let send = CGRect(x: 20, y: 763 - 66, width: 350, height: 56)
let over = rest([send], bottom: 16)
check(!covers(over, [send]) && over.y == send.minY - 8 - r, "above the pinned button")
check(rest([send], bottom: 120) == rest(bottom: 120), "already above — does not move")
// Перетащили прямо на кнопку — тоже поднимается, а без неё возвращается.
let dragged = Double((send.midY) / size.height)
check(!covers(rest([send], y: dragged, bottom: 8), [send]), "a dragged orb leaves the button too")
check(rest(y: dragged, bottom: 8).y == min(send.midY, 763 - topY), "and comes back when the button is gone")
check(rest([send], left: true, y: dragged, bottom: 8).x == leftX && !covers(rest([send], left: true, y: dragged, bottom: 8), [send]), "on the left as well")

// Две кнопки друг над другом: «Оплатил» и под ней «Отменить».
let paid = CGRect(x: 20, y: send.minY - 64, width: 350, height: 56)
check(!covers(rest([send, paid], bottom: 16), [send, paid]) && rest([send, paid], bottom: 16).y == paid.minY - topY, "above both")
check(rest([paid, send], bottom: 16) == rest([send, paid], bottom: 16), "order does not matter")
// Кнопка только слева: шар справа ей не мешает.
let half = CGRect(x: 20, y: 763 - 66, width: 170, height: 56)
check(rest([half], bottom: 16) == rest(bottom: 16), "a button on the other side")
check(!covers(rest([half], left: true, bottom: 16), [half]), "but on its own side it is avoided")
// Экран оставил шару место в ряду кнопок, а отметил весь ряд: шар стоит на своём месте, пока его не перетащили.
let row = CGRect(x: 0, y: 763 - 80, width: 390, height: 80), slot = CGRect(x: 314, y: 763 - 74, width: 64, height: 64)
let inSlot = OrbPlacement.rest(in: size, onLeft: false, storedY: -1, defaultBottom: 10, buttons: [row], slot: slot)
check(OrbPlacement.frame(inSlot) == slot, "its own place in the row (\(inSlot))")
check(OrbPlacement.rest(in: size, onLeft: false, storedY: -1, defaultBottom: 10, buttons: [row]).y == row.minY - topY, "without the place — above the row")
let moved = OrbPlacement.rest(in: size, onLeft: true, storedY: 0.95, defaultBottom: 10, buttons: [row], slot: slot)
check(!covers(moved, [row]) && moved.x == leftX, "dragged onto the row — above it")
let two2 = OrbPlacement.rest(in: size, onLeft: false, storedY: -1, defaultBottom: 10, buttons: [row, CGRect(x: 300, y: 763 - 74, width: 80, height: 30)], slot: slot)
check(two2.y < slot.minY, "another button over its place still wins")
// Студия: место в верхнем ряду, 48 — шар стоит ровно на нём и уменьшается; перетащили — снова обычный.
let small = CGRect(x: 330, y: 4, width: 48, height: 48)
let studio = OrbPlacement.rest(in: size, onLeft: true, storedY: -1, defaultBottom: 700, buttons: [], slot: small)
check(studio == CGPoint(x: 354, y: 28), "exactly on its place at the top edge (\(studio))")
check(OrbPlacement.scale(storedY: -1, slot: small) == 0.75 && OrbPlacement.scale(storedY: 0.5, slot: small) == 1, "smaller only on its place")
check(OrbPlacement.scale(storedY: -1, slot: nil) == 1 && OrbPlacement.scale(storedY: -1, slot: slot) == 1, "full size elsewhere")
check(OrbPlacement.scale(storedY: -1, slot: CGRect(x: 0, y: 0, width: 20, height: 20)) * OrbPlacement.touch == 44, "never smaller than a finger")

// Места нет совсем: шар остаётся на экране.
let wall = CGRect(x: 0, y: 0, width: 390, height: 763)
check(rest([wall]).y == topY, "nowhere to go — at the top, still on the screen")
let tiny = CGSize(width: 50, height: 40)
check(rest(in: tiny).x.isFinite && rest(in: tiny).y.isFinite, "a tiny window")

// Что считать закреплённой кнопкой (координаты окна).
let window = CGRect(x: 0, y: 0, width: 390, height: 844)
let low = CGRect(x: 20, y: 740, width: 350, height: 56), middle = CGRect(x: 20, y: 400, width: 350, height: 56), top = CGRect(x: 20, y: 90, width: 350, height: 56)
check(OrbPlacement.pinned([top, middle, low], window: window, bottomInset: 34) == [low], "only the ones at the bottom")

// Плашка задачи и «Отменить» — над вкладками, закреплённой кнопкой и друг над другом (окно 844, системное поле сверху 47, экран 763).
check(OrbPlacement.bottom(base: 12, over: [], inset: 47, height: 763) == 12, "nothing below — near the edge")
check(OrbPlacement.bottom(base: 12, over: [740], inset: 47, height: 763) == 78, "above the pinned button")
check(OrbPlacement.bottom(base: 90, over: [790], inset: 47, height: 763) == 90, "already above it")
check(OrbPlacement.bottom(base: 12, over: [740, 660], inset: 47, height: 763) == 158, "above the highest one")
check(OrbPlacement.bottom(base: 12, over: [90], inset: 47, height: 763) == 12, "a button sliding away at the top is not the bottom")

// Плашка «Удалено · Отменить».
let orb = OrbPlacement.frame(rest())
let base: CGFloat = 66
let lifted = OrbPlacement.toastBottom(base: base, height: 52, orb: orb, in: size)
let toast = CGRect(x: 16, y: size.height - lifted - 52, width: 358, height: 52)
check(!toast.intersects(orb) && lifted == size.height - orb.minY + 8, "the toast stands above the orb (\(lifted))")
check(OrbPlacement.toastBottom(base: base, height: 52, orb: nil, in: size) == base, "no orb")
check(OrbPlacement.toastBottom(base: base, height: 52, orb: OrbPlacement.frame(rest(y: 0.3)), in: size) == base, "the orb is far away")
let short = CGSize(width: 390, height: 130)
check(OrbPlacement.toastBottom(base: 10, height: 52, orb: CGRect(x: 318, y: 50, width: 60, height: 60), in: short) == 10, "no room above — stays")

print("OrbPlacement: \(passed) checks passed" + (failures > 0 ? ", \(failures) failed" : ""))
exit(failures == 0 ? 0 : 1)

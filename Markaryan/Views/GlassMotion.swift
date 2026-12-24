import SwiftUI
import UIKit

// MARK: - Постоянное движение силами Core Animation
//
// Анимации SwiftUI (`repeatForever`, `phaseAnimator`) считаются в самом приложении на каждом кадре. Здесь та же петля
// отдана Core Animation: кадры считает система, приложение в покое не работает. Плывущих пятен и бликов прежнего
// «Стекла» больше нет — петлю берёт наезд камеры на большой картинке (`PinesHeroVisual`).

/// Бесконечная петля одного свойства слоя: туда за `duration` и (если `autoreverses`) обратно.
struct GlassLoop {
    let keyPath: String
    let from: Any
    let to: Any
    let duration: CFTimeInterval

    func animation(begin: CFTimeInterval) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.isRemovedOnCompletion = false
        a.beginTime = begin
        return a
    }
}

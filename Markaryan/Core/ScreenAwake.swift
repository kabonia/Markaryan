import UIKit

/// Не гасить экран: идёт съёмка или рисует ИИ. Экран гаснет, когда отпустили все, кто просил, — а не первый, кто закрылся.
@MainActor enum ScreenAwake {
    private static var holders: Set<String> = []

    static func hold(_ who: String, _ on: Bool = true) {
        if on { holders.insert(who) } else { holders.remove(who) }
        UIApplication.shared.isIdleTimerDisabled = !holders.isEmpty
    }

    static func release(_ who: String) { hold(who, false) }
}

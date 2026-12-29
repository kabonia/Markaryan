import SwiftUI

// MARK: - Снимок под часами и шапкой
// «Главная» — сцены во весь экран: у шапки над ними нет своего фона, а часы белые и на светлой теме.

/// Под шапкой какой вкладки сейчас снимок.
@MainActor final class HeaderPhoto: ObservableObject {
    static let shared = HeaderPhoto()
    @Published private(set) var tabs: Set<AppTab> = []

    func set(_ tab: AppTab, _ over: Bool) {
        guard tabs.contains(tab) != over else { return }
        if over { tabs.insert(tab) } else { tabs.remove(tab) }
        AssistantOverlay.shared.refreshStatusBar()
    }
}

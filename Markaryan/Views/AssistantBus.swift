import SwiftUI
import Combine

/// Шина между голосовым помощником и открытыми экранами: помощник шлёт команду — студия выполняет и отвечает.
@MainActor final class AssistantBus: ObservableObject {
    static let shared = AssistantBus()

    /// Открытая студия и её режим; nil — студия закрыта (помощник сначала откроет её через `studioRequest`).
    @Published var studioMode: AssistantStudioMode?
    /// Комнаты открытой студии и выбранная — для «поставь в гостиной», «здесь».
    @Published var studioRooms: [String] = []
    @Published var studioRoom: String?
    /// Студия сейчас показывает демо‑проект «Дом в соснах».
    @Published var studioIsDemo = false

    /// Команды для открытой студии.
    let studio = PassthroughSubject<StudioCommand, Never>()
    /// Ответ студии на команду — для карточки «Готово» в помощнике.
    let studioDone = PassthroughSubject<AssistantOutcome, Never>()

    /// Открыть студию поверх приложения (показывает RootView).
    @Published var studioRequest: StudioRequest?

    func openStudio(planID: UUID? = nil, apartmentID: UUID? = nil, demo: Bool = false, mode: AssistantStudioMode? = nil) {
        studioRequest = StudioRequest(planID: planID, apartmentID: apartmentID, demo: demo, mode: mode)
    }

    // MARK: Голосовой лист и шар

    /// Голосовой лист помощника открыт. Нажатие на шар ставит `true`, RootView показывает `VoiceAssistantSheet`.
    /// Пока открыта студия, лист в RootView ждёт её закрытия (внутри студии помощника показывает сама студия).
    @Published var assistantOpen = false
    /// Помощник слушает микрофон: шар показывает волны и пульсирующее кольцо.
    @Published var assistantListening = false
    /// Громкость микрофона 0…1 для волн шара. Обновляйте не чаще 15–20 раз в секунду.
    @Published var assistantLevel: Double = 0
    /// Текстовый чат ждёт, пока уйдёт голосовой лист (два листа сразу iOS не показывает). Читает RootView.
    var pendingTextChat = false

    /// Закрыть голосовой лист и открыть текстовый чат помощника, как только лист уйдёт с экрана.
    func switchToTextChat() {
        pendingTextChat = true
        assistantOpen = false
    }
}

/// Итог команды в студии: «Диван у окна в гостиной», «+54 900 ₽ в смете».
struct AssistantOutcome: Equatable {
    var title: String
    var detail: String?
    var ok: Bool
    /// Можно отменить кнопкой «Отменить» (студия выполнит `.undo`).
    var undoable: Bool
}

/// Что открыть в студии.
struct StudioRequest: Identifiable, Equatable {
    let id = UUID()
    var planID: UUID?
    var apartmentID: UUID?
    /// Демо‑проект «Дом в соснах».
    var demo: Bool
    var mode: AssistantStudioMode?
}

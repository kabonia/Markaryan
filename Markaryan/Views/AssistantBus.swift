import SwiftUI
import UIKit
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

    // MARK: Голосовой помощник: панель разговора и шар

    /// Панель разговора открыта (компактная карточка внизу поверх любого экрана — AssistantOverlay).
    /// `true` из любого места открывает панель и сразу включает микрофон; `false` — закрывает панель и заканчивает разговор.
    @Published var assistantOpen = false
    /// Человек пишет Нике, а не говорит (копия `VoiceAssistantModel.typing`): окно помощника следит за этим, не создавая
    /// модель помощника (звук, история разговоров) на первом кадре приложения.
    @Published var assistantTyping = false
    /// Помощник слушает микрофон: шар показывает волны и пульсирующее кольцо.
    @Published var assistantListening = false
    /// Громкость микрофона 0…1 для волн шара. Обновляйте не чаще 15–20 раз в секунду.
    @Published var assistantLevel: Double = 0
    /// Экран камеры или скана просит спрятать плавающий шар помощника, пока он открыт (`.onAppear` → true, `.onDisappear` → false).
    @Published var hideFloatingOrb = false
    /// Сколько экранов камеры сейчас прячут шар (см. `hidesAssistantOrb()`).
    var orbHiders = 0
    /// Голосовой режим — звонок (копия `VoiceAssistantModel.voiceScreen`): панель Ники внизу без затемнения, всё, что Ника
    /// открывает, видно над ней. Окно помощника следит за этим, не создавая модель помощника на первом кадре.
    @Published var assistantCall = false

    /// Одно касание шара: открыть панель поверх текущего экрана и сразу слушать (если уже говорит — перебить и слушать).
    func listen() {
        VoiceAssistantModel.shared.listen()
    }

    /// Закрыть панель и закончить разговор (микрофон и речь — стоп).
    func closeAssistant() {
        VoiceAssistantModel.shared.endConversation()
    }

    /// Листы, которые показал помощник (связь, магазины, калькулятор), — чтобы убрать их перед переходом в другой раздел.
    private var presentedSheets: [PresentedSheetHolder] = []

    /// «Да» на платное в панели помощника: что и по какой цене. Только в памяти, живёт 10 с, срабатывает один раз.
    private var paidConsent: (paid: AssistantPaid, credits: Int, at: Date)?
}

/// Платное действие, о котором помощник спрашивает с ценой.
enum AssistantPaid: Sendable {
    case render, cineTour
}

// MARK: - Платное голосом: цена и «да» — в панели помощника

extension AssistantBus {
    /// Панель: человек ответил «да» на «Рендер HD — 4 кредита. Делаем?» (credits — названная цена, 0 — из пакета).
    /// Вызывается прямо перед отправкой команды в студию.
    func confirmPaid(_ paid: AssistantPaid, credits: Int) {
        paidConsent = (paid, credits, Date())
    }

    /// Студия перед платным: «да» на эту команду по этой же цене было в панели не раньше 10 с назад — запускать без
    /// второго вопроса. Проверка снимает согласие. Цена другая или неизвестна (nil) — false: студия спросит сама.
    func takeConfirmed(_ paid: AssistantPaid, credits: Int?) -> Bool {
        guard let consent = paidConsent, consent.paid == paid else { return false }
        paidConsent = nil
        return credits == consent.credits && Date().timeIntervalSince(consent.at) <= 10
    }

    /// Экран платного, открытый голосом (кино‑прогулка): цену спрашивает панель помощника («Кино‑прогулка — 24 кредита.
    /// Снимаем?»), «да» — `start`. false — спрашивает сам экран (открыли касанием, панель закрыта, цена неизвестна).
    func askPaid(_ paid: AssistantPaid, credits: Int?, start: @escaping () -> Void) -> Bool {
        VoiceAssistantModel.shared.askPaid(paid, credits: credits, start: start)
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

// MARK: - Связь голосом: «позвони прорабу», «найди магазин плитки рядом»

extension AssistantBus {
    /// Команды связи помощника. VoiceAssistant вызывает это: «позвони прорабу» — карточка подтверждения,
    /// выбор из нескольких или «Найти мастера» (сам помощник никогда не звонит); «магазин плитки рядом» — магазины на карте
    /// и поиск на сайтах сетей. true — команда выполнена здесь.
    @discardableResult
    func perform(_ command: AssistantCommand) -> Bool {
        switch command {
        case .contact(let role, let trade, let message):
            present { close in VoiceContactSheet(role: role, trade: trade, message: message, close: close) }
            return true
        case .stores(let query):
            present { close in VoiceStoresSheet(query: query, close: close) }
            return true
        default:
            return false
        }
    }

    /// Калькулятор с подставленными величинами — листом поверх текущего экрана (помощник продолжает работать в нём).
    func presentCalculator(_ kind: CalculationKind, values: [String: String]) {
        present(detents: [.large()]) { close in
            NavigationStack {
                CalculatorView(kind: kind, initialValues: values)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { close() } } }
            }
        }
    }

    /// Убрать листы, которые показал помощник (связь, магазины, калькулятор). true — что‑то закрыли.
    @discardableResult
    func dismissAssistantSheets() -> Bool {
        let shown = presentedSheets.compactMap(\.controller).filter { $0.presentingViewController != nil && !$0.isBeingDismissed }
        presentedSheets.removeAll()
        guard let first = shown.first else { return false }
        first.presentingViewController?.dismiss(animated: true)
        return true
    }

    /// Лист поверх верхнего экрана (панель помощника — в своём окне и не мешает; студия может быть открыта).
    /// AppStore — адрес и команда объекта.
    private func present<Content: View>(detents: [UISheetPresentationController.Detent] = [.medium(), .large()],
                                        _ make: (@escaping () -> Void) -> Content) {
        guard let store = HelperCenter.shared.store, let top = Self.topController() else { return }
        let holder = PresentedSheetHolder()
        let close: () -> Void = { holder.controller?.dismiss(animated: true) }
        let host = UIHostingController(rootView: make(close).environmentObject(store))
        holder.controller = host
        if let sheet = host.sheetPresentationController {
            sheet.detents = detents
            sheet.prefersGrabberVisible = true
        }
        presentedSheets.removeAll { $0.controller == nil }
        presentedSheets.append(holder)
        top.present(host, animated: true)
    }

    /// Верхний показанный экран приложения (окно помощника не бывает ключевым — его тут нет).
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows).filter { !($0 is AssistantPassthroughWindow) }
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

/// Показанный лист — чтобы его кнопка «Закрыть» могла его убрать (слабая ссылка: без цикла удержания).
final class PresentedSheetHolder {
    weak var controller: UIViewController?
}

// MARK: - Камера и скан: плавающий шар помощника не закрывает вид

private struct HidesAssistantOrb: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear { AssistantBus.shared.orbHidden(true) }
            .onDisappear { AssistantBus.shared.orbHidden(false) }
    }
}

extension View {
    /// Экран камеры, AR или скана: пока он на экране, плавающего шара помощника нет (вложенные экраны считаются).
    func hidesAssistantOrb() -> some View { modifier(HidesAssistantOrb()) }
}

extension AssistantBus {
    /// Счётчик экранов, попросивших спрятать шар: шар вернётся, когда уйдёт последний.
    func orbHidden(_ on: Bool) {
        orbHiders = max(0, orbHiders + (on ? 1 : -1))
        hideFloatingOrb = orbHiders > 0
    }
}

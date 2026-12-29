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

    /// Студия закрыта совсем, а не скрыта своей прогулкой: команд ей больше не шлём.
    func studioClosed() {
        if studioMode != nil { studioMode = nil }
        if !studioRooms.isEmpty { studioRooms = [] }
        if studioRoom != nil { studioRoom = nil }
        if studioIsDemo { studioIsDemo = false }
    }

    func openStudio(planID: UUID? = nil, apartmentID: UUID? = nil, demo: Bool = false, mode: AssistantStudioMode? = nil, panel: StudioPanel? = nil, live: String? = nil) {
        studioRequest = StudioRequest(planID: planID, apartmentID: apartmentID, demo: demo, mode: mode, panel: panel, live: live)
    }

    // MARK: Ника: размер, место, громкость

    /// Размер Ники — копия `VoiceAssistantModel.stage.size`, только для чтения: окно Ники и экраны следят за ней, не создавая
    /// модель (звук, история разговоров) на первом кадре приложения. Меняет её сама модель.
    @Published var nika: NikaStage.Size = .orb
    /// Сколько места оставить плашке в студии и прогулке (`NikaRoom`): 0, пока Ника — шар.
    @Published var nikaRoom: CGFloat = 0
    /// Микрофон ждёт фразу или слышит её; громкость 0…1 — не чаще 20 раз в секунду. Ведёт слух (`NikaEar`).
    @Published var assistantListening = false
    @Published var assistantLevel: Double = 0
    /// Кто сейчас прячет Нику: экраны камеры и скана — по одному, а не счётчиком: лишний или пропавший `onDisappear` его не собьёт.
    @Published private(set) var orbHiders: Set<UUID> = []
    var hideFloatingOrb: Bool { !orbHiders.isEmpty }

    /// «Спросить голосом», «Говорить», ссылка, виджет: панель поверх текущего экрана, микрофон включается.
    func listen() {
        VoiceAssistantModel.shared.listen()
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
    /// Какой лист открыть сразу: каталог мебели, отделка.
    var panel: StudioPanel? = nil
    /// Сразу дом на участке: "" — просто дом, "xray", "scan" или слова («зима», «баня из бревна»).
    var live: String? = nil
}

// MARK: - Связь голосом: «позвони прорабу», «найди магазин плитки рядом»

extension AssistantBus {
    /// Карточка человека: «позвони Сергею», «напиши прорабу, что плитка приехала». Ника сама никогда не звонит и не отправляет.
    @discardableResult func contact(_ reach: NikaReach) -> Bool {
        present { close in VoiceContactSheet(reach: reach, close: close) }
    }

    /// Команды связи помощника. VoiceAssistant вызывает это: «позвони прорабу» — карточка подтверждения,
    /// выбор из нескольких или «Найти мастера» (сам помощник никогда не звонит); «магазин плитки рядом» — магазины на карте
    /// и поиск на сайтах сетей. true — команда выполнена здесь.
    @discardableResult
    func perform(_ command: AssistantCommand) -> Bool {
        switch command {
        case .contact(let role, let trade, let message):
            return contact(NikaReach(name: nil, role: role, trade: trade, message: message, text: nil))
        case .stores(let query):
            return present { close in VoiceStoresSheet(query: query, close: close) }
        default:
            return false
        }
    }

    /// Калькулятор с подставленными величинами — листом поверх текущего экрана (помощник продолжает работать в нём).
    func presentCalculator(_ kind: CalculationKind, values: [String: String]) {
        let note = Self.taken(kind, values)
        present(detents: [.large()]) { close in
            NavigationStack {
                CalculatorView(kind: kind, initialValues: values, measurementNote: note)
                    .windowBar { close() }
            }
        }
    }

    /// «Подставили: длина 5 м, ширина 4 м» — видно, что подставлено, а что пример.
    private static func taken(_ kind: CalculationKind, _ values: [String: String]) -> String {
        let named = kind.fields.compactMap { field in
            values[field.id].map { VoiceAssistantModel.lowerFirst(field.title.tr) + " " + $0 + " " + field.unit.tr }
        }
        guard !named.isEmpty else { return "Это пример — впишите свои размеры.".tr }
        return String(format: "Подставили: %@.".tr, named.joined(separator: ", "))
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
    @discardableResult private func present<Content: View>(detents: [UISheetPresentationController.Detent] = [.medium(), .large()],
                                                           _ make: (@escaping () -> Void) -> Content) -> Bool {
        guard let store = HelperCenter.shared.store, let top = Self.topController() else { return false }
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
        return true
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
    @StateObject private var hider = OrbHider()

    func body(content: Content) -> some View {
        content
            .onAppear { hider.set(true) }
            .onDisappear { hider.set(false) }
    }
}

/// Просьба живёт вместе с экраном: камеру убрали без `onDisappear` — просьба снимается сама, Ника возвращается.
@MainActor private final class OrbHider: ObservableObject {
    private let id = UUID()
    func set(_ on: Bool) { AssistantBus.shared.orbHidden(id, on) }
    deinit { let id = id; Task { @MainActor in AssistantBus.shared.orbHidden(id, false) } }
}

extension View {
    /// Экран камеры, AR или скана: пока он на экране, Ники нет ни шаром, ни плашкой, а микрофон выключен.
    func hidesAssistantOrb() -> some View { modifier(HidesAssistantOrb()) }
}

extension AssistantBus {
    func orbHidden(_ id: UUID, _ on: Bool) {
        guard orbHiders.contains(id) != on else { return }
        if on { orbHiders.insert(id) } else { orbHiders.remove(id) }
    }
}

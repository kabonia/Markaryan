import SwiftUI
import UIKit

// MARK: - Дверь Ники: единственное место, откуда она меняет экран
// Сюда приходят только просьба открыть, «назад» и «закрой смету». Свернуть и закрыть саму Нику — не здесь (Core/NikaStage.swift):
// та часть об экранах не знает и увести не может. Экран ложится поверх того, где просили, поэтому стрелка, жест и слово
// «назад» возвращают туда же. Начатый переход доводится до конца; отложенных не бывает: не вышло сразу — говорим об этом.

@MainActor final class NikaDoor {
    static let shared = NikaDoor()

    enum Opened: Equatable {
        case shown
        /// Вместо камеры — страница «Нужен доступ к камере».
        case needsCamera
        /// Идёт скан, подпись, в форме что‑то введено: не трогаем и не откладываем — экран не сменится сам через минуту.
        case busy
        /// Не показался: запрос снят.
        case failed
    }
    enum Left: Equatable { case done, busy, nowhere }

    /// Откуда просили, если стрелка туда не ведёт: другая вкладка, окно (профиль, «Мои объекты») или страница этой же вкладки.
    private struct Step { let key: String; let tab: AppTab; let window: AppPlace?; let page: AppPlace? }
    private var steps: [Step] = []

    private var nav: AppNavigator { .shared }
    private var bus: AssistantBus { .shared }
    private var store: AppStore? { HelperCenter.shared.store }
    private var rail: PlaceRail { nav.rail(nav.page) }
    private var host: UIViewController? { rail.hostWindow?.rootViewController }
    private var covered: Bool { host?.presentedViewController != nil }

    /// Верхний экран: Нике и серверу — где человек. nil — чужой лист или экран, открытый по‑старому.
    var here: AppPlace? {
        if nav.walk != nil { return .walk }
        if bus.studioMode != nil { return .studio }
        if store?.showRoomScan == true { return .scanRoom }
        if store?.showHouseScan == true { return .houseOutside }
        if store?.showAR == true { return .ruler }
        if let window = nav.window { return nav.windowRail.root.top.place ?? window }
        guard !covered, rail.depth == rail.root.count else { return nil }
        return rail.root.top.place ?? (nav.page == .profile ? .profile : .tab(nav.page))
    }

    // MARK: Открыть

    /// Нет ни одной комнаты, а просят её дизайн, 3D или прогулку: спросить про «Добавить комнату», чужой пример не показывать.
    func needsRoom(_ place: AppPlace) -> Bool {
        nav.latestRoom == nil && ([.studio, .walk, .liveHouse, .yardScan, .buildWords, .xray].contains(place) || nav.named(place) == .addRoom && place != .addRoom)
    }

    func open(_ wanted: AppPlace) async -> Opened {
        guard !nav.busy else { return .busy }
        NikaDiary.shared.door()
        let place = nav.named(wanted)
        // В студии «открой студию» и «прогулка» — о ней самой: та же комната, а не последняя по списку.
        if bus.studioMode != nil, place == .studio { return .shown }
        if bus.studioMode != nil, place == .walk { bus.studio.send(.walk); return .shown }
        let from = Step(key: place.key, tab: nav.page, window: nav.window, page: covered ? nil : rail.root.top.place)
        // Шаг открытого окна («Кредиты» в «Профиле») ложится внутрь него; для остального всё, что поверх, закрывается. Не
        // закрылось чужое окно (выбор файла, «Поделиться») — под ним ничего не открываем: экран не должен всплыть потом сам.
        if nav.window.map(place.stays(in:)) != true {
            guard await nav.closeWindows() else { return nav.busy ? .busy : .failed }
        }
        // Вкладка — с начала; всё остальное — поверх: `go` начал бы родную вкладку заново, и вернуться было бы некуда.
        if place.shape == .tab { nav.go(place) } else { nav.open(place) }
        guard await appeared(place) else { withdraw(); return .failed }
        if place.shape == .tab || from.window != nil && nav.window != from.window { steps = steps.suffix(9) + [from] }
        return here == .cameraAccess && place != .cameraAccess ? .needsCamera : .shown
    }

    /// Дождаться экрана: полторы секунды, 3D‑студии — восемь (строится сцена).
    private func appeared(_ place: AppPlace) async -> Bool {
        var studio = place == .studio
        if case .studioRoom = place { studio = true }
        let wait: TimeInterval = studio ? 8 : 1.5
        let end = Date().addingTimeInterval(wait)
        while Date() < end {
            try? await Task.sleep(for: .milliseconds(40))
            if rail.moving || host?.presentedViewController?.transitionCoordinator != nil { continue }
            if studio {
                if bus.studioMode != nil { return true }
            } else if seen(place) {
                return true
            }
        }
        return false
    }

    /// Во весь экран (камера, прогулка) — что‑то легло поверх или вместо неё страница «Нужен доступ»; остальное — само место сверху.
    private func seen(_ place: AppPlace) -> Bool {
        let top = here
        if place.shape == .cover { return covered || top == .cameraAccess }
        return top?.key == place.key
    }

    /// Не показалось — взведённых запросов не остаётся.
    private func withdraw() {
        guard !covered else { return }
        nav.window = nil
        nav.walk = nil
        bus.studioRequest = nil
        store?.showRoomScan = false
        store?.showHouseScan = false
        store?.showAR = false
    }

    // MARK: Назад

    /// То же, что стрелка или «×» этого экрана, со всеми его вопросами; экран открыла Ника — туда, где просили.
    func back() -> Left {
        if nav.walk == nil, bus.studioMode != nil { return studio("back") }
        guard !nav.busy else { return .busy }
        NikaDiary.shared.door()
        let left = here?.key, moved = up()
        guard let step = steps.last, step.key == left else {
            if !moved { steps = [] }
            return moved ? .done : .nowhere
        }
        steps.removeLast()
        if nav.page != step.tab { nav.tap(step.tab) } else if !moved, let page = step.page { nav.open(page) }
        if let window = step.window { nav.open(window) }
        return .done
    }

    /// «Закрой смету»: закрыть, только если открыто именно это. `nowhere` — «и так закрыто».
    func close(_ wanted: AppPlace) -> Left {
        let place = nav.named(wanted)
        if place == .studio, bus.studioMode != nil { return studio("leave") }
        guard !nav.busy else { return .busy }
        NikaDiary.shared.door()
        if here?.key == place.key { return back() }
        guard !covered, rail.root.next?.has(place) == true else { return .nowhere }
        rail.root.close { $0.key == place.key }
        return .done
    }

    /// Студия закрывается сама, как «×»: сначала своё поверх неё, потом она; пример с правками спросит «Выйти без сохранения?».
    private func studio(_ request: String) -> Left {
        let over = overStudio
        // Поверх неё форма, где что‑то введено.
        if over != nil, nav.busy { return .busy }
        NikaDiary.shared.door()
        guard let over, over.modalPresentationStyle != .fullScreen else { bus.studio.send(.open(request)); return .done }
        // Лист: его флаг знает только сама студия — снимаем через UIKit.
        over.dismiss(animated: true)
        if request == "leave" {
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                bus.studio.send(.open(request))
            }
        }
        return .done
    }

    /// Окно поверх открытой студии: её прогулка, чертежи, лист. nil — сверху она сама.
    private var overStudio: UIViewController? {
        guard var top = host?.presentedViewController?.presentedViewController, !top.isBeingDismissed else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    /// На шаг выше. false — уже начало вкладки.
    private func up() -> Bool {
        if nav.walk != nil { nav.walk = nil; return true }
        if nav.window != nil {
            let top = nav.windowRail.root.top
            if pop(host?.presentedViewController, over: nav.windowRail.root.count) { return true }
            if let below = top.below { below.next = nil } else { nav.window = nil }
            return true
        }
        // Лист самого экрана («Отправить», калькулятор, выбор): шаг внутри него или он сам.
        if var sheet = host?.presentedViewController {
            while let next = sheet.presentedViewController, !next.isBeingDismissed { sheet = next }
            if !pop(sheet, over: 1) { sheet.dismiss(animated: true) }
            return true
        }
        if rail.depth > rail.root.count {
            rail.probe?.navigationController?.popViewController(animated: true)
            return true
        }
        guard let below = rail.root.top.below else { return false }
        below.next = nil
        return true
    }

    /// Экран, открытый по‑старому: его флаг знает только он сам — снимаем, как жестом от края.
    private func pop(_ controller: UIViewController?, over count: Int) -> Bool {
        func stack(_ c: UIViewController) -> UINavigationController? { c as? UINavigationController ?? c.children.lazy.compactMap(stack).first }
        guard let stack = controller.flatMap(stack), stack.viewControllers.count > count else { return false }
        stack.popViewController(animated: true)
        return true
    }

    /// VoiceOver: договорила — читать с заголовка открытого экрана.
    func readScreen() { UIAccessibility.post(notification: .screenChanged, argument: nil) }
}

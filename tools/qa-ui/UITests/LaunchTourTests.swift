import XCTest

/// Прогон «как у пользователя»: первый запуск → знакомство до конца → пример «Дом в соснах» → вкладки Дом/Работы/Деньги →
/// профиль → поиск → экран объекта → Ника → повторный запуск. На каждом шаге: состояние процесса (вылет / ушло в фон),
/// снимок экрана и отметка времени в steps.tsv — по ней workflow сопоставляет загрузку CPU и отчёты о вылетах.
/// Шаги не обрывают прогон: не найденная кнопка пишется как MISS, вылет — как CRASH, затем приложение запускается снова.
final class LaunchTourTests: XCTestCase {
    private var app: XCUIApplication!
    private let out = ProcessInfo.processInfo.environment["QA_OUT"] ?? NSTemporaryDirectory()
    private let bundleID = ProcessInfo.processInfo.environment["QA_BID"] ?? "ru.smetapro.app"

    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 40 * 60
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        app = XCUIApplication(bundleIdentifier: bundleID)
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
    }

    func testUserTour() {
        mark("00-launch-start")
        app.launch()
        sleep(4)
        check("01-launch", tree: true)

        // Знакомство: 7 раз «Дальше», затем последняя страница — «Дом в соснах» (пример с данными для экрана объекта).
        for i in 1...7 {
            if !tap(["Дальше"], step: "02-onboarding-\(i)", timeout: 8) { break }
            sleep(1)
            shot("02-onboarding-\(i)")
        }
        check("02-onboarding-last", tree: true)
        if !tap(["Дом в соснах"], step: "03-demo", timeout: 5) {
            _ = tap(["Пропустить"], step: "03-skip", timeout: 3)
        }
        sleep(5)
        check("03-after-onboarding", tree: true)
        // Предложение экскурсии поверх примера.
        _ = tap(["Не сейчас"], step: "03-tour-offer", timeout: 4)
        sleep(2)
        check("03-demo-object", tree: true)

        // Ника над экраном объекта (шар «Спросить Нику»).
        openNika("04-nika-object")

        // Выйти из примера — на главную с панелью вкладок.
        _ = tap(["Выйти"], step: "05-demo-exit", timeout: 4)
        sleep(3)
        check("05-demo-exit", tree: true)

        for name in ["Работы", "Деньги", "Дом"] {
            ensureTabBar()
            if tap([name], step: "06-tab-\(name)") {
                sleep(2)
                check("06-tab-\(name)", tree: true)
                app.swipeUp(); sleep(1); app.swipeUp()
                check("06-tab-\(name)-scrolled")
                app.swipeDown(); app.swipeDown()
            }
        }

        ensureTabBar()
        if tap(["Профиль"], step: "07-profile") {
            sleep(2)
            check("07-profile", tree: true)
            app.swipeUp(); app.swipeUp()
            check("07-profile-scrolled")
            closeSheet()
            check("07-profile-closed")
        }

        ensureTabBar()
        if tap(["Поиск"], step: "08-search") {
            sleep(2)
            check("08-search", tree: true)
            if app.keyboards.count == 0 { _ = tapAny(app.searchFields.firstMatch, timeout: 2) || tapAny(app.textFields.firstMatch, timeout: 2) }
            if app.keyboards.count > 0 {
                app.typeText("смета")
                sleep(2)
                check("08-search-typed", tree: true)
            } else {
                mark("08-search-typed", "MISS keyboard")
            }
            closeSheet()
            check("08-search-closed")
            // «Закрыть» поиска возвращает на страницу каталога «Поиск» — назад на главную.
            if app.navigationBars["Поиск"].exists || app.staticTexts["Что умеет приложение"].exists { goBack(); sleep(1) }
        }

        // Экран объекта с главной: карточка примера.
        ensureTabBar()
        _ = tap(["Дом"], step: "09-home")
        app.swipeDown(); sleep(1)
        let object = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Дом в соснах")).firstMatch
        if tap(["Открыть пример"], step: "09-object-open", timeout: 2) || tapAny(object, timeout: 4) {
            sleep(4)
            _ = tap(["Не сейчас"], step: "09-tour-offer", timeout: 2)
            check("09-object", tree: true)
            _ = tap(["Смета"], step: "09-object-estimate", timeout: 3)
            sleep(3)
            check("09-object-estimate", tree: true)
            goBack()
            check("09-object-back")
            _ = tap(["Выйти"], step: "09-demo-exit", timeout: 4)
            sleep(2)
        } else {
            mark("09-object", "MISS card «Дом в соснах»")
        }

        // Ника с главной.
        ensureTabBar()
        openNika("10-nika-home")

        // Второй запуск — знакомство уже пройдено, сразу главная (тот путь, где зависала сборка 274).
        mark("11-relaunch-start")
        app.terminate()
        app.launch()
        for t in [2, 5, 10] { sleep(UInt32(t == 2 ? 2 : (t == 5 ? 3 : 5))); check("11-relaunch-\(t)s") }
        sleep(10)
        check("12-idle-20s", tree: true)
        mark("END")
    }

    // MARK: Помощники

    /// Отметка шага: время (с), шаг, состояние процесса (4 — на экране), примечание.
    private func mark(_ step: String, _ note: String = "") {
        let line = "\(Date().timeIntervalSince1970)\t\(step)\t\(app.state.rawValue)\t\(note)\n"
        NSLog("QA-STEP %@", line)
        let path = out + "/steps.tsv"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: Data(line.utf8))
        }
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        FileManager.default.createFile(atPath: out + "/\(name).png", contents: png)
    }

    /// Состояние после шага; вылет или уход в фон — пометить и запустить снова, чтобы продолжить прогон.
    private func check(_ step: String, tree: Bool = false) {
        allowSystemAlerts()
        let state = app.state
        mark(step, state == .runningForeground ? "ok" : "NOT_FOREGROUND")
        shot(step)
        if tree {
            FileManager.default.createFile(atPath: out + "/tree-\(step).txt", contents: Data(app.debugDescription.utf8))
        }
        if state != .runningForeground {
            mark(step, "CRASH_OR_BACKGROUND state=\(state.rawValue)")
            XCTFail("Приложение не на экране после шага \(step) (state \(state.rawValue))")
            app.activate()
            sleep(3)
            if app.state != .runningForeground { app.launch(); sleep(4) }
        }
    }

    @discardableResult
    private func tap(_ labels: [String], step: String, timeout: TimeInterval = 6) -> Bool {
        for (i, label) in labels.enumerated() {
            let wait = i == 0 ? timeout : 1
            if tapAny(app.buttons[label].firstMatch, timeout: wait) { return true }
            let any = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
            if tapAny(any, timeout: 0.5) { return true }
        }
        mark(step, "MISS " + labels.joined(separator: "|"))
        shot(step + "-MISS")
        FileManager.default.createFile(atPath: out + "/tree-\(step)-MISS.txt", contents: Data(app.debugDescription.utf8))
        return false
    }

    /// Касание только видимого элемента: за краем экрана (спрятанная панель вкладок) — не касание, а MISS.
    private func tapAny(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        if element.isHittable { element.tap(); return true }
        let screen = app.windows.firstMatch.frame
        let mid = CGPoint(x: element.frame.midX, y: element.frame.midY)
        guard screen.contains(mid) else { return false }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    /// Открыть Нику шаром (или кнопкой «Помощник»), подождать, закрыть.
    private func openNika(_ step: String) {
        guard tap(["Спросить Нику", "Помощник"], step: step, timeout: 6) else { return }
        sleep(3)
        allowSystemAlerts()
        check(step, tree: true)
        sleep(5)
        check(step + "-5s")
        if !tap(["Закрыть", "Свернуть", "Готово"], step: step + "-close", timeout: 3) { closeSheet() }
        sleep(2)
        check(step + "-closed")
    }

    /// Панель вкладок скрыта листом или полноэкранным окном — закрыть их (до трёх попыток).
    private func ensureTabBar() {
        for _ in 0..<3 {
            if app.buttons["Работы"].exists && app.buttons["Работы"].isHittable { return }
            if tap(["Выйти"], step: "ensureTabBar-exit-demo", timeout: 1) { sleep(2); continue }
            closeSheet()
            sleep(1)
        }
        mark("ensureTabBar", "MISS tab bar")
    }

    private func closeSheet() {
        for label in ["Закрыть", "Готово", "Отмена", "Не сейчас", "Позже"] {
            let b = app.buttons[label].firstMatch
            if b.exists && b.isHittable { b.tap(); sleep(1); return }
        }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        sleep(1)
    }

    private func goBack() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists && back.isHittable { back.tap(); sleep(1); return }
        if !tap(["Назад", "Закрыть", "Готово"], step: "back", timeout: 2) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        }
        sleep(1)
    }

    /// Системные запросы (микрофон, распознавание речи, уведомления) — разрешить.
    private func allowSystemAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let alert = springboard.alerts.firstMatch
            guard alert.exists else { return }
            mark("system-alert", alert.label)
            var tapped = false
            for label in ["Разрешить", "OK", "ОК", "Allow", "Разрешить при использовании приложения"] where alert.buttons[label].exists {
                alert.buttons[label].tap(); tapped = true; break
            }
            if !tapped { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
            sleep(1)
        }
    }
}

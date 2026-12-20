import XCTest

/// Прогон «как у пользователя» с замерами скорости. Тест 1 — первый запуск → знакомство → пример «Дом в соснах» →
/// вкладки → профиль → поиск → объект → Ника → повторный запуск. Тест 2 — рывки прокрутки главной (XCTOSSignpostMetric).
/// На каждом шаге: состояние процесса (вылет / ушло в фон), снимок, отметка времени в steps.tsv; замеры — в timings.tsv
/// (начало, конец, шаг, секунды, ok/timeout). Время — от касания до появления элемента нового экрана (с ожиданием
/// анимаций XCUITest); «00-baseline» — то же для касания, после которого ничего не меняется (накладные расходы теста).
final class LaunchTourTests: XCTestCase {
    private var app: XCUIApplication!
    private let out = ProcessInfo.processInfo.environment["QA_OUT"] ?? NSTemporaryDirectory()
    private let bundleID = ProcessInfo.processInfo.environment["QA_BID"] ?? "com.sochiart.markaryan"

    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 40 * 60
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        app = XCUIApplication(bundleIdentifier: bundleID)
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-qaPerf", "YES"]
    }

    func test1FirstLaunch() {
        // Холодный запуск (первый после установки) — до первого экрана знакомства.
        mark("00-launch-start")
        timed("01-cold-launch-first-screen", until: { self.app.buttons["Дальше"].firstMatch }, timeout: 30) { self.app.launch() }
        check("01-launch", tree: true)

        for i in 1...7 {
            if !tap(["Дальше"], step: "02-onboarding-\(i)", timeout: 8) { break }
            sleep(1)
            shot("02-onboarding-\(i)")
        }
        check("02-onboarding-last", tree: true)
        // Знакомство → пример «Дом в соснах» (экран объекта).
        timed("03-onboarding-to-demo-object", until: { self.text(contains: "изменения не сохранятся") }, timeout: 20) {
            if !self.tap(["Дом в соснах"], step: "03-demo", timeout: 5) { _ = self.tap(["Пропустить"], step: "03-skip", timeout: 3) }
        }
        _ = tap(["Не сейчас"], step: "03-tour-offer", timeout: 4)
        sleep(1)
        check("03-demo-object", tree: true)

        // Ника над экраном объекта.
        openNika("04-nika-object")

        // Выйти из примера — на главную.
        // После примера — лист «Добро пожаловать в СтройПлан 3D» («Понятно, начнём») или сразу главная.
        timed("05-demo-exit", until: { self.firstHittable([self.app.buttons["Понятно, начнём"].firstMatch, self.app.buttons["Работы"].firstMatch]) }, timeout: 15) {
            _ = self.tap(["Выйти"], step: "05-demo-exit", timeout: 4)
        }
        _ = tap(["Понятно, начнём"], step: "05-welcome", timeout: 3)
        sleep(1)
        dismissTourOffer(wait: 3)
        check("05-demo-exit", tree: true)
    }

    /// Вкладки и «Объекты» → свой объект. Запуск — уже со знакомством (данные приложения остаются между тестами).
    func test2Tabs() {
        startWarm("tabs")

        // Накладные расходы замера: касание уже выбранной вкладки «Дом».
        ensureTabBar()
        timed("00-baseline-tap", until: { self.app.buttons["Работы"].firstMatch }) { _ = self.tap(["Дом"], step: "00-baseline") }

        // Вкладки: заголовок вкладки вверху экрана.
        for (name, heading) in [("Работы", "Работы"), ("Деньги", "Деньги"), ("Объекты", "Объекты"), ("Дом", "Добро пожаловать")] {
            let homeHeadings = ["Мои объекты", "Мой объект"]
            ensureTabBar()
            // Стек на самом переходе (до порога зависания в 2 с он не дотягивает, а «Работы» и «Деньги» — главные
            // подозреваемые): в круге со стеками sample на 5 с, в чистом круге запрос пропускается — пауза та же.
            if name == "Работы" || name == "Деньги" { requestSample("tab-\(name)"); sleep(2) }
            let ok = timed("06-tab-\(name)", until: { self.heading(heading, orAnyOf: name == "Дом" ? homeHeadings : []) }) {
                _ = self.tap([name], step: "06-tab-\(name)")
            }
            if ok {
                check("06-tab-\(name)", tree: true)
                app.swipeUp(); sleep(1); app.swipeUp()
                check("06-tab-\(name)-scrolled")
                app.swipeDown(); app.swipeDown()
            }
        }

        // «Объекты» → карточка текущего объекта → главная.
        ensureTabBar()
        if tap(["Объекты"], step: "07-objects") {
            sleep(2)
            let card = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Мой объект")).firstMatch
            // Главная открылась: заголовка «Объекты» больше нет, панель вкладок доступна (заголовок главной бывает
            // прикрыт плавающей шапкой — для XCUITest он тогда «недоступен», хотя виден).
            timed("07-objects-open-object", until: { self.heading("Объекты") == nil ? self.app.buttons["Работы"].firstMatch : nil }) {
                if !self.tapAny(card, timeout: 4) { self.mark("07-objects-open-object", "MISS card «Мой объект»") }
            }
            check("07-objects-open-object", tree: true)
        }

    }

    /// Профиль и поиск.
    func test3ProfileSearch() {
        startWarm("profile")
        // Профиль (лист).
        ensureTabBar()
        timed("08-profile", until: { self.heading("Профиль") }) { _ = self.tap(["Профиль"], step: "08-profile") }
        check("08-profile", tree: true)
        app.swipeUp(); app.swipeUp()
        check("08-profile-scrolled")
        closeSheet()
        check("08-profile-closed")

        // Поиск: открытие и выдача по запросу.
        ensureTabBar()
        timed("09-search-open", until: { self.searchField() }) { _ = self.tap(["Поиск"], step: "09-search") }
        check("09-search", tree: true)
        if app.keyboards.count == 0, let field = searchField() { _ = tapAny(field, timeout: 2) }
        if app.keyboards.count > 0 {
            // Проба без XCUITest: приложение само ставит «с», «см», пусто по Darwin‑уведомлению, тест в это время спит —
            // в стеке (20 с, подключён заранее) и в замерах «search-probe» только работа приложения.
            requestSample("search-probe"); sleep(6)
            for _ in 0..<3 { searchProbe(); sleep(3) }
            // Для сравнения — те же нажатия через XCUITest (со снимками дерева доступности) и стек обычного нажатия.
            app.typeText("с")
            sleep(4)
            app.typeText("мет")
            sleep(2)
            requestSample("search-key"); sleep(2)
            timed("09-search-results", until: { self.text(beginsWith: "Смета") }) { self.app.typeText("а") }
            check("09-search-typed", tree: true)
        } else {
            mark("09-search-typed", "MISS keyboard")
        }
        closeSheet()
        // «Закрыть» поиска оставляет страницу «Поиск» в стеке главной — назад.
        for _ in 0..<2 where heading("Поиск") != nil || app.staticTexts["Что умеет приложение"].exists { goBack() }
        check("09-search-closed")

    }

    /// Пример с главной и Ника с главной.
    func test4ExampleNika() {
        startWarm("example")
        // Пример с главной: секция «Попробуйте на примере» внизу — прокрутить, пока «Открыть пример» не станет
        // доступна для касания (касание только видимой кнопки: раньше касание по координатам попадало в шар Ники).
        ensureTabBar()
        _ = tap(["Дом"], step: "10-home")
        sleep(1)
        let openDemo = app.buttons["Открыть пример"].firstMatch
        for _ in 0..<8 where !(openDemo.exists && openDemo.isHittable && openDemo.frame.maxY < app.windows.firstMatch.frame.maxY - 150) {
            app.swipeUp(velocity: .slow); sleep(1)
        }
        if openDemo.exists && openDemo.isHittable {
            let opened = timed("10-object-open", until: { self.text(contains: "изменения не сохранятся") }, timeout: 15) { openDemo.tap() }
            if opened {
                _ = tap(["Не сейчас"], step: "10-tour-offer", timeout: 2)
                check("10-object", tree: true)
                timed("10-object-estimate", until: { self.text(contains: "Смета под ключ") }) { _ = self.tap(["Смета"], step: "10-object-estimate", timeout: 3) }
                check("10-object-estimate", tree: true)
                closeSheet()
                _ = tap(["Выйти"], step: "10-demo-exit", timeout: 4)
                _ = tap(["Понятно, начнём"], step: "10-welcome", timeout: 2)
                sleep(2)
            }
        } else {
            mark("10-object-open", "MISS «Открыть пример» не видна после прокрутки")
            shot("10-object-open-MISS")
        }
        app.swipeDown(); app.swipeDown(); app.swipeDown()

        // Ника с главной.
        ensureTabBar()
        openNika("11-nika-home")

    }

    /// Повторный запуск и простой на главной.
    func test5RelaunchIdle() {
        // Повторный запуск — знакомство пройдено, сразу главная.
        mark("12-relaunch-start")
        app.terminate()
        sleep(2)
        timed("12-relaunch-to-home", until: { self.app.buttons["Работы"].firstMatch }, timeout: 30) { self.app.launch() }
        for t in [2, 5, 10] { sleep(UInt32(t == 2 ? 2 : (t == 5 ? 3 : 5))); check("12-relaunch-\(t)s") }
        // Простой на главной: через 40 с после запуска (после запуска SwiftUI ещё разбирает типы экранов в фоне),
        // 20 с без касаний; в середине — снимок стека (что держит процессор).
        sleep(30)
        mark("13-idle-start")
        sleep(5)
        requestSample("home-idle")
        sleep(15)
        check("13-idle-20s", tree: true)
        mark("END")
    }

    /// Рывки при прокрутке главной: доля времени рывков (Hitch Time Ratio) и длительность — в журнале xcodebuild.
    func test6HomeScroll() {
        app.launch()
        _ = app.buttons["Работы"].firstMatch.waitForExistence(timeout: 20)
        _ = tap(["Дом"], step: "20-scroll-home", timeout: 5)
        sleep(2)
        mark("20-scroll-start")
        let options = XCTMeasureOptions(); options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
        mark("20-scroll-end")
    }

    /// Тёплый запуск (знакомство уже пройдено): до панели вкладок; лист «Добро пожаловать» — закрыть.
    private func startWarm(_ name: String) {
        mark("start-" + name)
        app.launch()
        _ = app.buttons["Работы"].firstMatch.waitForExistence(timeout: 30)
        // Первый тест оборвался посреди знакомства — пропустить его, чтобы дойти до главной.
        if app.buttons["Пропустить"].exists { app.buttons["Пропустить"].tap(); sleep(3) }
        sleep(2)
        // Предложение экскурсии выплывает через пару секунд после первой главной — дождаться и закрыть до замеров.
        dismissTourOffer(wait: 3)
        ensureTabBar()
        check("start-" + name)
    }

    // MARK: Замер

    /// Действие → ждать элемент (существует и доступен для касания). Пишет строку в timings.tsv. true — дождались.
    @discardableResult
    private func timed(_ step: String, until expected: @escaping () -> XCUIElement?, timeout: TimeInterval = 10, _ action: () -> Void) -> Bool {
        let start = Date()
        action()
        var ok = false
        while Date().timeIntervalSince(start) < timeout {
            if let e = expected(), e.exists, e.isHittable { ok = true; break }
            usleep(50_000)
        }
        let end = Date()
        let seconds = end.timeIntervalSince(start)
        let line = String(format: "%.3f\t%.3f\t%@\t%.2f\t%@\n", start.timeIntervalSince1970, end.timeIntervalSince1970, step, seconds, ok ? "ok" : "timeout")
        append("timings.tsv", line)
        mark(step, String(format: "%.2f s %@", seconds, ok ? "" : "TIMEOUT"))
        if !ok { shot(step + "-TIMEOUT") }
        return ok
    }

    private func text(contains part: String) -> XCUIElement? {
        let e = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch
        return e.exists ? e : nil
    }

    private func text(beginsWith part: String) -> XCUIElement? {
        let e = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", part)).firstMatch
        return e.exists ? e : nil
    }

    /// Заголовок экрана: текст вверху (до 320 pt) — не подпись вкладки внизу.
    private func heading(_ label: String, orAnyOf others: [String] = []) -> XCUIElement? {
        for l in [label] + others {
            let all = app.staticTexts.matching(NSPredicate(format: "label == %@", l)).allElementsBoundByIndex
            if let top = all.first(where: { $0.frame.minY < 320 && $0.frame.minY >= 0 }) { return top }
        }
        return nil
    }

    private func firstHittable(_ elements: [XCUIElement]) -> XCUIElement? {
        elements.first { $0.exists && $0.isHittable }
    }

    private func searchField() -> XCUIElement? {
        if app.searchFields.firstMatch.exists { return app.searchFields.firstMatch }
        if app.textFields.firstMatch.exists { return app.textFields.firstMatch }
        return nil
    }

    // MARK: Помощники

    private func append(_ file: String, _ line: String) {
        let path = out + "/" + file
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: Data(line.utf8))
        }
    }

    /// Отметка шага: время (с), шаг, состояние процесса (4 — на экране), примечание.
    private func mark(_ step: String, _ note: String = "") {
        let line = "\(Date().timeIntervalSince1970)\t\(step)\t\(app.state.rawValue)\t\(note)\n"
        NSLog("QA-STEP %@", line)
        append("steps.tsv", line)
    }

    /// Попросить workflow снять стек приложения (sample, 5 с): файл-запрос в папке итогов, его подбирает цикл замера CPU.
    /// Проба поиска: Darwin‑уведомление приложению (`QAPerf.searchProbe`), без обращения к дереву доступности.
    private func searchProbe() {
        mark("search-probe")
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.sochiart.markaryan.qa.search-probe" as CFString), nil, nil, true)
    }

    /// Просит стек у tour.sh и ждёт, пока профилировщик запущен (до 20 с), плюс 2 с на подключение.
    private func requestSample(_ name: String) {
        mark("sample-" + name)
        let ack = out + "/sample-ack-\(name)"
        FileManager.default.createFile(atPath: out + "/sample-request-\(name)", contents: Data())
        let deadline = Date().addingTimeInterval(20)
        while !FileManager.default.fileExists(atPath: ack) && Date() < deadline { usleep(200_000) }
        try? FileManager.default.removeItem(atPath: ack)
        sleep(2)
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
            if let e = onScreen(label, timeout: wait) {
                if e.isHittable { e.tap() } else { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
                return true
            }
        }
        mark(step, "MISS " + labels.joined(separator: "|"))
        shot(step + "-MISS")
        FileManager.default.createFile(atPath: out + "/tree-\(step)-MISS.txt", contents: Data(app.debugDescription.utf8))
        return false
    }

    /// Элемент с такой подписью на экране (кнопка — в первую очередь, доступный для касания — раньше прочих).
    /// Первое совпадение по подписи бывает за краем экрана: на последней странице знакомства в 280 есть и карточка
    /// «Дом в соснах» на экране, и такой же текст в каталоге ниже — касание первого совпадения не открывало пример.
    private func onScreen(_ label: String, timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let screen = app.windows.firstMatch.frame
            func visible(_ e: XCUIElement) -> Bool { screen.contains(CGPoint(x: e.frame.midX, y: e.frame.midY)) }
            // Быстрый путь — как раньше (первая кнопка с этой подписью), чтобы не удлинять замеры шагов.
            let first = app.buttons[label].firstMatch
            if first.exists, first.isHittable, visible(first) { return first }
            let buttons = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", label, label)).allElementsBoundByIndex
            let others = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
            let candidates = (buttons + others).filter { $0.exists && visible($0) }
            if let e = candidates.first(where: { $0.isHittable }) ?? candidates.first { return e }
            usleep(200_000)
        } while Date() < deadline
        return nil
    }

    /// Предложение экскурсии «Показать, что где?» поверх главной: пока оно открыто, касания по вкладкам не доходят.
    private func dismissTourOffer(wait: TimeInterval = 0) {
        let offer = app.staticTexts["Показать, что где?"].firstMatch
        guard offer.waitForExistence(timeout: wait) else { return }
        if let later = onScreen("Не сейчас", timeout: 2) {
            if later.isHittable { later.tap() } else { later.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            mark("tour-offer", "закрыто «Не сейчас»"); sleep(1)
        }
    }

    /// Касание только видимого элемента: за краем экрана (спрятанная панель вкладок) — не касание.
    private func tapAny(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        if element.isHittable { element.tap(); return true }
        let screen = app.windows.firstMatch.frame
        let mid = CGPoint(x: element.frame.midX, y: element.frame.midY)
        guard screen.contains(mid) else { return false }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    /// Открыть Нику шаром, замерить до «Чем помочь?», закрыть.
    private func openNika(_ step: String) {
        let ok = timed(step + "-open", until: { self.text(contains: "Чем помочь") ?? self.text(contains: "Спросите ещё") }) {
            _ = self.tap(["Спросить Нику", "Помощник"], step: step, timeout: 6)
        }
        guard ok else { return }
        allowSystemAlerts()
        check(step, tree: true)
        sleep(3)
        check(step + "-3s")
        if !tap(["Закрыть", "Свернуть", "Готово"], step: step + "-close", timeout: 3) { closeSheet() }
        sleep(2)
        check(step + "-closed")
    }

    /// Панель вкладок скрыта листом, примером или полноэкранным окном — закрыть их (до трёх попыток).
    private func ensureTabBar() {
        for _ in 0..<3 {
            dismissTourOffer()
            let tab = app.buttons["Работы"].firstMatch
            if tab.exists && tab.isHittable { return }
            for label in ["Выйти", "Понятно, начнём"] {
                let b = app.buttons[label].firstMatch
                if b.exists && b.isHittable { b.tap(); sleep(2) }
            }
            if tab.exists && tab.isHittable { return }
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
        for label in ["Назад", "Back"] {
            let b = app.buttons[label].firstMatch
            if b.exists && b.isHittable { b.tap(); sleep(1); return }
        }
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

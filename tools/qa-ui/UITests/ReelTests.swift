import XCTest
import UIKit

/// Съёмка роликов: настоящее приложение, настоящие касания. Каждый тест — один дубль; запись экрана ведёт reels.sh.
/// Время каждого касания и точка на экране — в taps.tsv: монтаж рисует по ним палец и наезд.
final class ReelTests: XCTestCase {
    private var app: XCUIApplication!
    private let out = ProcessInfo.processInfo.environment["QA_OUT"] ?? NSTemporaryDirectory()
    private let bundleID = ProcessInfo.processInfo.environment["QA_BID"] ?? "com.sochiart.markaryan"
    private var take = ""

    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 8 * 60
        app = XCUIApplication(bundleIdentifier: bundleID)
    }

    // MARK: Скан

    func testScanHome() {
        open("scan-home", route: "evening:look-story-1")
        pause(12)
    }

    func testScanReview() {
        open("scan-review", route: "evening:scan-review", settle: 0.2)
        pause(4)
        drag(0.5, 0.72, 0.5, 0.40, 0.9)
        pause(2.5)
        tap("Сверить с рулеткой")
        pause(1.6)
        tree("scan-review")
        if let f = field() { point(f); f.tap(); pause(1); f.typeText("5,25"); pause(1.2) }
        tree("scan-review-typed")
        tap("Готово")
        pause(1.5)
        reveal("Подогнать план", 0.25, 0.74)
        pause(0.5)
        tap("Подогнать план")
        pause(3)
        tree("scan-review-fit")
        drag(0.5, 0.36, 0.5, 0.72, 0.9)
        pause(0.6)
        drag(0.5, 0.36, 0.5, 0.72, 0.9)
        pause(3)
    }

    func testScanRoom() {
        open("scan-room", route: "evening:example-scanRoom", settle: 9)
        drag(0.72, 0.36, 0.28, 0.36, 1.6)
        pause(0.8)
        drag(0.30, 0.36, 0.74, 0.36, 1.8)
        pause(1)
        drag(0.5, 0.78, 0.5, 0.40, 0.8)
        pause(2)
        tree("scan-room")
        tap("Ещё")
        pause(1.5)
        tree("scan-room-more")
        tap("Вся комната")
        pause(3)
        tree("scan-room-all")
        tap("Смета")
        pause(5)
        tree("scan-room-smeta")
        _ = tapPart("Пол", timeout: 2)
        pause(3)
    }

    func testScanSmeta() {
        open("scan-smeta", route: "evening:maket-a2-room-smeta", settle: 6)
        tree("scan-smeta")
        pause(2)
        _ = tapPart("Пол", timeout: 2)
        pause(3)
    }

    func testScanDrawing() {
        open("scan-drawing", route: "evening:example-drawings", settle: 5)
        tree("scan-drawing")
        app.pinch(withScale: 2.2, velocity: 1.2)
        pause(2)
    }

    // MARK: Дизайн по фото

    func testDesignHome() {
        open("design-home", route: "evening:look-story-2", settle: 4)
        tree("design-home")
        for name in ["Как сейчас", "Скандинавский", "Лофт", "Ар‑деко", "Минимализм"] { tap(name); pause(1.8) }
    }

    func testDesignStart() {
        open("design-start", route: "evening:photodesign", settle: 3)
        pause(2)
        tapFirst(["Выбрать фото из галереи", "Из галереи"])
        pause(9)
        tree("design-picker")
        // Системный выбор фото — отдельный процесс: первая картинка сетки.
        let cell = app.coordinate(withNormalizedOffset: CGVector(dx: 0.165, dy: 0.455))
        log("tap", cell.screenPoint, "фото")
        cell.tap()
        pause(5)
        tree("design-photo")
        tap("Гостиная")
        pause(1.2)
        drag(0.5, 0.72, 0.5, 0.45, 0.8)
        pause(1)
        tap("Пять сразу")
        pause(3)
        tree("design-five")
    }

    /// Экран открывается лентой: стиль и цена на картинке. Дальше — шторка, «Поменять одно» и перекраска.
    func testDesignResult() {
        open("design-result", route: "evening:dz-reel", settle: 7)
        tap("Шторка")
        pause(2)
        drag(0.50, 0.30, 0.08, 0.30, 1.4)
        pause(0.6)
        drag(0.08, 0.30, 0.92, 0.30, 2.2)
        pause(1.5)
        drag(0.92, 0.30, 0.06, 0.30, 1.8)
        pause(1.5)
        reveal("выберет", 0.35, 0.78)
        pause(0.5)
        if let f = field() { point(f); f.tap(); pause(1.2); app.typeText("стены зелёные"); pause(1.2) }
        // Клавиатуру — вниз, иначе кнопка под нею.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        pause(1.5)
        reveal("Перекрасить", 0.22, 0.72)
        pause(0.5)
        _ = tapPart("Перекрасить", timeout: 3)
        pause(16)
        tree("design-painted")
        drag(0.92, 0.30, 0.10, 0.30, 1.6)
        pause(1)
        drag(0.10, 0.30, 0.92, 0.30, 1.6)
        pause(3)
    }

    /// Перекраска: зелёные стены, потом синие — проверка края и цвета.
    func testDesignPaint() {
        open("design-paint", route: "evening:dz-reel", settle: 6)
        for (i, words) in ["стены зелёные", "стены терракотовые"].enumerated() {
            reveal("выберет", 0.35, 0.78)
            if let f = field() { point(f); f.tap(); pause(1.2); app.typeText(words); pause(1) }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            pause(1.5)
            reveal("Перекрасить", 0.22, 0.72)
            _ = tapPart("Перекрасить", timeout: 3)
            for _ in 0..<40 { if !app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "рисует")).firstMatch.exists { break }; pause(1) }
            pause(4)
            tree("design-paint-\(i)")
        }
        pause(2)
    }

    func testDesignFamily() {
        open("design-family", route: "evening:dz-reel", settle: 5)
        reveal("выберет", 0.25, 0.74)
        pause(1)
        _ = tapPart("выберет", timeout: 3)
        pause(5)
        tree("design-family")
    }

    // MARK: Смета мастера

    func testQuoteStart() {
        open("quote-start", route: "evening:quote-check", settle: 2)
        tree("quote-start")
        pause(5)
    }

    func testQuoteResult() {
        open("quote-result", route: "evening:quote-result", settle: 0.2)
        // Список сам сменяется снимком сметы с красными строками.
        _ = element("Снимок").waitForExistence(timeout: 30)
        pause(5)
        tree("quote-result")
        let row = app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.355))
        log("tap", row.screenPoint, "красная строка")
        row.tap()
        pause(4)
        tree("quote-reason")
        reveal("По городу", 0.40, 0.66)
        pause(4)
    }

    // MARK: Внутри стены

    func testWall() {
        open("wall", route: "evening:example-ruler", settle: 6)
        tree("wall")
        pause(1.5)
        tap("Внутри стены")
        pause(6)
        tree("wall-inside")
        let wall = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Стена А")).firstMatch
        if wall.waitForExistence(timeout: 4) {
            let spot = wall.coordinate(withNormalizedOffset: CGVector(dx: 0.411, dy: 0.452))
            log("tap", spot.screenPoint, "стена")
            spot.tap()
        }
        pause(4)
        tree("wall-touch")
        reveal("Заглянуть", 0.30, 0.76)
        pause(0.8)
        _ = tapPart("Заглянуть", timeout: 3)
        pause(4)
        tree("wall-lens")
        lens()
        pause(3)
    }

    func testWallTouch() {
        open("wall-touch", route: "evening:example-ruler", settle: 6)
        tap("Внутри стены")
        pause(4)
        let spot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.435, dy: 0.328))
        log("tap", spot.screenPoint, "место под полку")
        spot.tap()
        pause(5)
        tree("wall-touched")
        drag(0.5, 0.70, 0.5, 0.58, 0.8)
        pause(3)
        tree("wall-touched-low")
    }

    func testWallLens() {
        open("wall-lens-big", route: "evening:example-wallLens", settle: 4)
        tree("wall-lens-big")
        lens()
        pause(2)
    }

    func testXray() {
        open("xray", route: "evening:example-xray", settle: 9)
        tree("xray")
        drag(0.7, 0.4, 0.3, 0.4, 1.6)
        pause(1)
        tap("Электрика")
        pause(3)
        drag(0.3, 0.4, 0.7, 0.4, 1.8)
        pause(2)
    }

    private func lens() {
        let glass = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Лупа")).firstMatch
        guard glass.waitForExistence(timeout: 4) else { log("miss", .zero, "лупа"); return }
        let path: [(CGFloat, CGFloat, Double)] = [(0.36, 0.42, 0), (0.20, 0.56, 260), (0.20, 0.66, 160), (0.52, 0.46, 260), (0.24, 0.58, 220)]
        for i in 1..<path.count {
            let a = glass.coordinate(withNormalizedOffset: CGVector(dx: path[i - 1].0, dy: path[i - 1].1))
            let b = glass.coordinate(withNormalizedOffset: CGVector(dx: path[i].0, dy: path[i].1))
            log("drag", a.screenPoint, "лупа", to: b.screenPoint)
            a.press(forDuration: 0.12, thenDragTo: b, withVelocity: XCUIGestureVelocity(CGFloat(path[i].2)), thenHoldForDuration: 1.0)
        }
    }

    // MARK: Ника

    func testNika() {
        open("nika", route: nil, settle: 6)
        calm()
        tree("nika-home")
        let orb = element("Чем помочь?")
        let ball = orb.waitForExistence(timeout: 6) ? orb : app.buttons["Спросить Нику"].firstMatch
        if ball.exists { log("press", center(ball), "шар"); ball.press(forDuration: 0.7) }
        pause(2)
        calm()
        tree("nika-open")
        _ = tapPart("Не сейчас", timeout: 2)
        pause(3)
        calm()
        tree("nika-talk")
        _ = tapPart("Напомни завтра", timeout: 4)
        pause(4)
        calm()
        tree("nika-remind")
        _ = tapPart("Показать", timeout: 3)
        pause(4)
        tree("nika-tasks")
    }

    func testNikaChat() {
        open("nika-chat", route: nil, settle: 5)
        calm()
        let ball = element("Чем помочь?")
        if ball.waitForExistence(timeout: 6) { ball.tap() }
        pause(2)
        calm()
        _ = tapPart("Не сейчас", timeout: 2)
        pause(1)
        tap("Чат")
        pause(1.5)
        tree("nika-chat")
        say("Добавь в закупку два мешка клея")
        pause(4)
        tree("nika-cart")
        _ = tapPart("Показать", timeout: 3)
        pause(4)
        tree("nika-cart-list")
    }

    func testNikaPlaster() {
        open("nika-plaster", route: nil, settle: 5)
        calm()
        let ball = element("Чем помочь?")
        if ball.waitForExistence(timeout: 6) { ball.tap() }
        pause(2)
        calm()
        _ = tapPart("Не сейчас", timeout: 2)
        pause(1)
        tap("Чат")
        pause(1.5)
        say("Сколько мешков штукатурки на 50 квадратов, слой 15")
        pause(6)
        tree("nika-plaster")
        drag(0.5, 0.72, 0.5, 0.48, 0.8)
        pause(3)
    }

    /// Настоящий путь: главная → шар → «Чем помочь?» → фраза → «Спросить Нику» → ответ в переписке.
    func testNikaReal() {
        open("nika-real", route: nil, settle: 6)
        calm()
        let ball = element("Чем помочь?")
        if ball.waitForExistence(timeout: 6) { point(ball); ball.tap() }
        pause(2)
        calm()
        guard let f = field() else { log("miss", .zero, "поиск"); return }
        point(f); f.tap(); pause(0.8); f.typeText("Напомни завтра в 9 позвонить плиточнику"); pause(1)
        tree("nika-real-asked")
        _ = tapPart("Спросить Нику", timeout: 4)
        pause(5)
        calm()
        tree("nika-real-1")
        pause(2)
        line("Сколько мешков штукатурки на 50 квадратов, слой 15")
        pause(6)
        tree("nika-real-2")
        pause(2)
        line("Добавь в закупку два мешка клея")
        pause(6)
        tree("nika-real-3")
        pause(2)
    }

    /// Разговор: согласие, шар, «Чат» — и просьбы словами, которые Ника делает сама, без сервера.
    func testNikaDeeds() {
        open("nika-deeds", route: nil, settle: 6)
        calm()
        let ball = element("Чем помочь?")
        if ball.waitForExistence(timeout: 6) { point(ball); ball.tap() }
        pause(2)
        calm()
        _ = tapPart("Поговорить", timeout: 4)
        pause(3)
        _ = tapPart("Разрешить", timeout: 4)
        pause(3)
        calm()
        pause(1)
        calm()
        tree("nika-deeds-call")
        tap("Чат")
        pause(2)
        calm()
        line("Напомни завтра в 9 позвонить плиточнику")
        pause(5)
        calm()
        pause(3)
        tree("nika-deeds-1")
        line("Добавь в закупку два мешка клея")
        pause(8)
        tree("nika-deeds-2")
        _ = tapPart("Показать", timeout: 2)
        pause(4)
        tree("nika-deeds-3")
    }

    /// Переписка с Никой: просьбы, которые она делает сама, без сервера. Дорога — «Чем помочь?» → «Спросить Нику».
    func testNikaDone() {
        open("nika-done", route: nil, settle: 6)
        calm()
        let ball = element("Чем помочь?")
        if ball.waitForExistence(timeout: 6) { point(ball); ball.tap() }
        pause(2)
        calm()
        guard let f = field() else { log("miss", .zero, "поиск"); return }
        f.tap(); pause(0.8); f.typeText("Напомни завтра в 9 позвонить плиточнику"); pause(1)
        _ = tapPart("Спросить Нику", timeout: 4)
        pause(5)
        calm()
        tree("nika-done-0")
        // Чистая переписка: разговор начинается с самой просьбы.
        let more = app.buttons.matching(NSPredicate(format: "label == %@", "Ещё"))
        if more.count > 0 { let e = more.element(boundBy: more.count - 1); point(e); e.tap(); pause(1.5); _ = tapPart("Новый", timeout: 3); pause(2) }
        tree("nika-done-new")
        line("Напомни завтра в 9 позвонить плиточнику")
        pause(4)
        tree("nika-done-1")
        calm()
        pause(3)
        tree("nika-done-1b")
        line("Добавь в закупку два мешка клея")
        pause(4)
        tree("nika-done-2")
        pause(3)
        tree("nika-done-2b")
        _ = tapPart("Показать", timeout: 2)
        pause(5)
        tree("nika-done-3")
    }

    /// Поле переписки ловит первое касание само — печатаем, когда клавиатура уже есть.
    private func line(_ words: String) {
        let f = app.textFields["Напишите Нике…"].exists ? app.textFields["Напишите Нике…"] : (app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch)
        guard f.waitForExistence(timeout: 4) else { log("miss", .zero, "поле Ники"); tree(take + "-нет-поля"); return }
        log("tap", center(f), "поле Ники")
        f.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap()
        pause(1.2)
        app.typeText(words)
        pause(1)
        tap("Отправить")
    }

    func testHands() {
        open("hands", route: "evening:maket-a2-hands", settle: 5)
        tree("hands")
        pause(1.5)
        _ = tapPart("Положить плитку", timeout: 3)
        pause(4)
    }

    func testHandsStep() {
        open("hands-step", route: "evening:maket-a2-hands-step", settle: 5)
        tree("hands-step")
        pause(1)
        tap("Засечь время")
        pause(4)
        tap("Дальше")
        pause(4)
    }

    func testVoice() {
        open("voice", route: "evening:maket-voice", settle: 4)
        pause(6)
    }

    func testExampleNika() {
        open("nika-example", route: "evening:example-nika", settle: 4)
        pause(9)
    }

    // MARK: Минутный ролик

    func testReelShops() {
        open("reel-shops", route: "evening:shops", settle: 6)
        tree("reel-shops-0")
        pause(2)
        drag(0.5, 0.74, 0.5, 0.40, 1.2)
        pause(2)
        tree("reel-shops-1")
        drag(0.5, 0.74, 0.5, 0.36, 1.2)
        pause(2)
        tree("reel-shops-2")
        drag(0.5, 0.74, 0.5, 0.40, 1.2)
        pause(2)
        tree("reel-shops-3")
        _ = tapPart("Разложить", timeout: 3)
        pause(3)
        tree("reel-shops-4")
    }

    func testReelShopItem() {
        open("reel-shop-item", route: "evening:shops-item", settle: 6)
        tree("reel-shop-item")
        pause(3)
    }

    func testReelNear() {
        open("reel-near", route: "evening:reel-near", settle: 20)
        calm()
        tree("reel-near-0")
        pause(4)
        drag(0.5, 0.74, 0.5, 0.42, 1.2)
        pause(3)
        tree("reel-near-1")
    }

    func testReelNearDemo() {
        open("reel-near-demo", route: "evening:maket-a2-near", settle: 14)
        tree("reel-near-demo-0")
        pause(3)
        drag(0.5, 0.74, 0.5, 0.42, 1.2)
        pause(3)
        tree("reel-near-demo-1")
    }

    func testReelBuy() {
        open("reel-buy", route: "evening:reel-buy", settle: 5)
        tree("reel-buy-0")
        pause(2)
        drag(0.5, 0.70, 0.5, 0.48, 1.0)
        pause(2)
        tree("reel-buy-1")
        _ = tapPart("Ozon", timeout: 2, press: false)
    }

    func testReelList() {
        open("reel-list", route: "evening:shopping", settle: 6)
        tree("reel-list-0")
        pause(2)
        drag(0.5, 0.74, 0.5, 0.42, 1.2)
        pause(2)
        tree("reel-list-1")
        drag(0.5, 0.74, 0.5, 0.42, 1.2)
        pause(2)
        tree("reel-list-2")
    }

    func testReelOwn() {
        open("reel-own", route: "evening:own-size-laminate", settle: 6)
        tree("reel-own-0")
        pause(1.5)
        tap("Доска 14×90")
        pause(2)
        tree("reel-own-1")
        tap("Доска 19×128")
        pause(2.5)
        drag(0.5, 0.74, 0.5, 0.50, 1.0)
        pause(2)
        tree("reel-own-2")
    }

    func testReelPlan() {
        open("reel-plan", route: "evening:maket-a2-plan", settle: 6)
        tree("reel-plan-0")
        pause(2)
        drag(0.5, 0.70, 0.5, 0.52, 1.0)
        pause(2)
        tree("reel-plan-1")
    }

    func testReelGuide() {
        open("reel-guide", route: "evening:maket-a2-guide", settle: 6)
        tree("reel-guide-0")
        pause(1)
        for k in 1...4 { tap("Хорошо"); pause(2); tree("reel-guide-\(k)") }
    }

    func testReelAct() {
        open("reel-act", route: "evening:maket-a2-act", settle: 6)
        tree("reel-act-0")
        pause(1)
        tap("Подписать")
        pause(2.5)
        _ = tapPart("Осмотрел сам", timeout: 4)
        pause(3)
        tree("reel-act-1")
        let top = app.buttons["Готово"].firstMatch
        let y0 = top.exists ? top.frame.maxY / app.frame.height : 0.52
        let q: [(CGFloat, CGFloat, CGFloat, CGFloat, Double)] = [(0.20, 0.17, 0.34, 0.06, 0.30), (0.34, 0.06, 0.38, 0.19, 0.25), (0.38, 0.13, 0.56, 0.09, 0.30), (0.56, 0.09, 0.80, 0.15, 0.35)]
        for (k, p) in q.enumerated() { drag(p.0, y0 + p.1, p.2, y0 + p.3, p.4); shot("reel-act-sign-\(k)") }
        pause(0.5)
        tree("reel-act-2")
        tap("Готово")
        pause(3)
        tree("reel-act-3")
    }

    func testReelPay() {
        open("reel-pay", route: "evening:maket-a2-payments", settle: 6)
        tree("reel-pay-0")
        pause(2)
        drag(0.5, 0.74, 0.5, 0.50, 1.0)
        pause(2)
        tree("reel-pay-1")
    }

    func testReelDraw() {
        open("reel-draw", route: "evening:maket-a2-drawings", settle: 12)
        tree("reel-draw-0")
        pause(2)
        for k in 1...6 { drag(0.84, 0.32, 0.16, 0.32, 0.5); pause(2.5); shot("reel-draw-\(k)") }
        for k in 1...12 { drag(0.84, 0.32, 0.16, 0.32, 0.3); pause(0.4); if k == 12 { shot("reel-draw-fast") } }
        drag(0.16, 0.32, 0.84, 0.32, 0.4); pause(1.5); shot("reel-draw-back")
        let spot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.30))
        spot.doubleTap(); pause(2.5); shot("reel-draw-double")
        drag(0.6, 0.32, 0.3, 0.30, 0.5); pause(1.5); shot("reel-draw-moved")
        spot.doubleTap(); pause(2); shot("reel-draw-fit")
        tap("На весь экран"); pause(5); tree("reel-draw-full")
        drag(0.5, 0.62, 0.5, 0.25, 0.4); pause(2.5); shot("reel-draw-full-next")
        app.pinch(withScale: 5, velocity: 3); pause(3); shot("reel-draw-full-pinch")
    }

    func testReelRuler() {
        open("reel-ruler", route: "evening:maket-a2-drawings", settle: 14)
        tap("На весь экран"); pause(5); tree("reel-ruler-0")
        _ = tapPart("Размер", timeout: 4); pause(1.5)
        drag(0.52, 0.30, 0.52, 0.50, 1.0); pause(1); tree("reel-ruler-1")
        drag(0.62, 0.36, 0.40, 0.36, 1.0); pause(1); shot("reel-ruler-2")
        _ = tapPart("Размер", timeout: 4); pause(1)
        for k in 1...4 { drag(0.5, 0.62, 0.5, 0.25, 0.4); pause(1.5); shot("reel-ruler-next-\(k)") }
        tap("Закрыть"); pause(2); shot("reel-ruler-closed")
    }

    func testReelDoc() {
        open("reel-doc", route: "evening:reel-doc", settle: 6)
        tree("reel-doc-0")
        tapPartLog("3 из 8"); pause(2); shot("reel-doc-3")
        for k in 1...3 { drag(0.84, 0.40, 0.16, 0.40, 0.5); pause(1.5); shot("reel-doc-swipe-\(k)") }
        app.pinch(withScale: 3, velocity: 2); pause(2); shot("reel-doc-pinch")
        XCUIDevice.shared.orientation = .landscapeLeft; pause(3); shot("reel-doc-side")
        XCUIDevice.shared.orientation = .portrait; pause(3); shot("reel-doc-back")
    }

    private func tapPartLog(_ part: String) { _ = tapPart(part, timeout: 4) }

    func testReelDrawZoom() {
        open("reel-draw-zoom", route: "evening:drw-plan-zoom", settle: 12)
        tree("reel-draw-zoom")
        open("reel-draw-viewer", route: "evening:drw-viewer", settle: 12)
        tree("reel-draw-viewer")
    }

    // MARK: Помощники

    private func open(_ name: String, route: String?, settle: Double = 3) {
        take = name
        var args = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-onboardingCompleted", "YES"]
        if let route { args += ["-screenshotRoute", route] }
        app.launchArguments = args
        log("open", .zero, route ?? "обычный запуск")
        app.launch()
        log("shown", .zero, "")
        pause(settle)
        log("ready", .zero, "")
    }

    private func pause(_ seconds: Double) { usleep(useconds_t(seconds * 1_000_000)) }

    private func log(_ kind: String, _ p: CGPoint, _ note: String, to q: CGPoint? = nil) {
        let size = app.state == .runningForeground ? app.frame.size : CGSize(width: 402, height: 874)
        let line = String(format: "%.3f\t%@\t%@\t%.4f\t%.4f\t%.4f\t%.4f\t%@\n", Date().timeIntervalSince1970, take, kind,
                          p.x / size.width, p.y / size.height, (q?.x ?? p.x) / size.width, (q?.y ?? p.y) / size.height, note)
        let path = out + "/taps.tsv"
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { FileManager.default.createFile(atPath: path, contents: Data(line.utf8)) }
    }

    private func center(_ e: XCUIElement) -> CGPoint { CGPoint(x: e.frame.midX, y: e.frame.midY) }
    private func point(_ e: XCUIElement) { log("tap", center(e), e.label) }

    private func element(_ label: String) -> XCUIElement {
        let button = app.buttons[label].firstMatch
        return button.exists ? button : app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func press(_ e: XCUIElement) {
        point(e)
        if e.isHittable { e.tap() } else { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    private func tap(_ label: String) {
        let e = element(label)
        guard e.waitForExistence(timeout: 5) else { log("miss", .zero, label); tree(take + "-нет-" + label); return }
        press(e)
    }

    private func tapFirst(_ labels: [String]) {
        for l in labels where element(l).waitForExistence(timeout: 1.5) { tap(l); return }
        log("miss", .zero, labels.joined(separator: "|"))
    }

    private func tapPart(_ part: String, timeout: Double, press go: Bool = true) -> Bool {
        var e = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
        if !e.waitForExistence(timeout: timeout) { e = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
        guard e.exists else { log("miss", .zero, part); return false }
        if go { press(e) } else { log("see", center(e), e.label) }
        return true
    }

    /// Прокрутить так, чтобы строка встала между долями экрана from и to.
    private func reveal(_ part: String, _ from: CGFloat, _ to: CGFloat) {
        for _ in 0..<9 {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
            guard row.waitForExistence(timeout: 3) else { log("miss", .zero, part); return }
            let y = row.frame.midY / app.frame.height
            if y >= from, y <= to { return }
            let step = min(0.34, max(0.08, abs(y - (from + to) / 2)))
            if y > to { drag(0.5, 0.70, 0.5, 0.70 - step, 0.7) } else { drag(0.5, 0.40, 0.5, 0.40 + step, 0.7) }
            pause(0.5)
        }
    }

    private func field() -> XCUIElement? {
        for q in [app.textFields, app.textViews, app.searchFields] { let f = q.firstMatch; if f.exists && f.isHittable { return f } }
        return nil
    }

    private func say(_ words: String) {
        guard let f = field() else { log("miss", .zero, "поле"); tree(take + "-нет-поля"); return }
        point(f); f.tap(); pause(0.6); f.typeText(words); pause(0.6)
        tapFirst(["Отправить", "Спросить"])
    }

    private func drag(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ seconds: Double) {
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0)), b = app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1))
        let length = hypot(b.screenPoint.x - a.screenPoint.x, b.screenPoint.y - a.screenPoint.y)
        log("drag", a.screenPoint, String(format: "%.1f", seconds), to: b.screenPoint)
        a.press(forDuration: 0.05, thenDragTo: b, withVelocity: XCUIGestureVelocity(length / seconds), thenHoldForDuration: 0.1)
    }

    /// Системные вопросы: микрофон, речь, уведомления — разрешить.
    private func calm() {
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<4 {
            let alert = board.alerts.firstMatch
            guard alert.waitForExistence(timeout: 1) else { return }
            let label = alert.label
            if let yes = ["Разрешить", "OK", "ОК", "Allow", "Разрешить при использовании приложения"].first(where: { alert.buttons[$0].exists }) { alert.buttons[yes].tap() }
            else { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
            log("alert", .zero, label)
            pause(1)
        }
    }

    private func tree(_ name: String) {
        FileManager.default.createFile(atPath: out + "/tree-\(name).txt", contents: Data(app.debugDescription.utf8))
        shot(name)
    }

    /// Снимок экрана в полном качестве: запись на слабой машине теряет кадры, снимок — нет.
    private func shot(_ name: String) {
        guard let data = XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.93) else { return }
        FileManager.default.createFile(atPath: out + "/shot-\(name).jpg", contents: data)
        log("shot", .zero, name)
    }
}

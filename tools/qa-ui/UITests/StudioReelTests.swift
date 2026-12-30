import XCTest
import UIKit

/// Съёмка шестого ролика — студия со всеми функциями. Каждый тест — один дубль: настоящее приложение, настоящие касания.
/// Время каждого касания и точка на экране — в taps.tsv; строка «mark» — отсюда начинается чистый дубль, раньше — прогрев.
/// Проёмы и подписи сверены с кодом up/ui e8ad0cc7; файл:строка — у каждого теста.
final class StudioReelTests: XCTestCase {
    private var app: XCUIApplication!
    private let out = ProcessInfo.processInfo.environment["QA_OUT"] ?? NSTemporaryDirectory()
    private let bundleID = ProcessInfo.processInfo.environment["QA_BID"] ?? "com.sochiart.markaryan"
    private var take = ""

    override func setUp() {
        continueAfterFailure = true
        executionTimeAllowance = 10 * 60
        app = XCUIApplication(bundleIdentifier: bundleID)
    }

    // MARK: 1. Пустая комната → «Дизайн»

    /// Маршрут studio-empty — вставка из studio-routes.md; без неё снимаем то же на обставленном примере.
    /// Карточка «Комната пустая…» ProStudio.swift:1547; режимы :1081; «Простой вариант» DesignRequestSheet.swift:235; ответ :1521.
    func testStudioEmpty() {
        open("studio-empty", route: "evening:studio-empty", settle: 3)
        if !ready(rest: 4) {
            log("miss", .zero, "маршрут studio-empty")
            open("studio-empty", route: "evening:studio-3d", settle: 3)
            _ = ready(rest: 4)
        }
        tree("studio-empty")
        tap("Закрыть", timeout: 3)
        pause(1.5)
        drag(0.76, 0.35, 0.34, 0.35, 2.8)
        pause(2)
        // Прогрев: первый взгляд изнутри собирает комнату, потом тот же полёт уже плавный.
        tap("Как будто вы в комнате")
        pause(14)
        tap("Показать в 3D")
        pause(4)
        log("mark", .zero, "внутри")
        tap("Как будто вы в комнате")
        pause(5)
        drag(0.74, 0.36, 0.34, 0.36, 3.0)
        pause(2.5)
        tap("Показать в 3D")
        pause(4)
        log("mark", .zero, "дизайн")
        tap("ИИ‑дизайн комнаты")
        pause(3)
        tree("studio-design")
        tap("Скандинавский", .start)
        pause(2)
        tap("Простой вариант · бесплатно")
        pause(9)
        tree("studio-design-done")
        tap("Оставить этот")
        pause(2.5)
        drag(0.70, 0.35, 0.42, 0.35, 2.4)
        pause(2)
        tap("Как будто вы в комнате")
        pause(8)
        drag(0.72, 0.36, 0.40, 0.36, 3.0)
        pause(2.5)
    }

    // MARK: 2. План: окно, стена и полёт в 3D

    /// Карточка проёмов StudioPlanCanvas.swift:927 и :970; «Добавить стену» StudioSheetTabs.swift:1705; чипы плана ProStudio.swift:1818.
    /// Окно в северной стене гостевой спальни (16,6 м) и перегородка в 17,75 м проверены на PlanEditor.
    func testStudioPlan() {
        open("studio-plan", route: "evening:studio-2d-openings", settle: 8)
        // Прогрев 3D: шейдеры и ракурс на гостевую спальню — обратно камера прилетит сюда же.
        tap("Показать в 3D")
        _ = ready(rest: 5)
        place("Гостевая спальня")
        pause(5)
        tap("2D‑план")
        pause(3)
        if find("Коснитесь стены", .part, timeout: 2) == nil { openWalls(); tap("Окна, двери", .start); pause(2) }
        place("Гостиная")
        pause(2)
        log("mark", .zero, "план")
        place("Гостевая спальня")
        pause(2.5)
        tree("studio-plan")
        // Комната вписана на 70 % ширины: 1 м = 0,095 ширины экрана, север — на 0,4245 высоты.
        touch(0.253, 0.4245, "стена: ставим окно")
        pause(2.5)
        tree("studio-window")
        for _ in 0..<3 { tap("Больше"); pause(0.6) }
        pause(1.5)
        tap("Готово")
        pause(1.5)
        openWalls()
        pause(2.5)
        tree("studio-walls")
        tap("Добавить стену")
        pause(3)
        log("mark", .zero, "план в 3D")
        tap("Показать в 3D")
        pause(4)
        drag(0.70, 0.36, 0.36, 0.36, 3.0)
        pause(2)
        tap("2D‑план")
        pause(3)
        tap("Показать в 3D")
        pause(3.5)
        tree("studio-plan-3d")
    }

    // MARK: 3. Мебель: размер, обивка, проход, каталог

    /// Лист предмета StudioSelectionUI.swift:340, :745, :841, :1073; подсказка прохода ProStudioScene.swift:1946; каталог StudioSheetTabs.swift:88, :927.
    func testStudioSofa() {
        open("studio-sofa", route: "evening:studio-inspector", settle: 3)
        _ = ready(rest: 6)
        tree("studio-sofa")
        log("mark", .zero, "размер")
        hold("Уменьшить: Ширина", 1.6)
        pause(2.2)
        tap("Вид и материал")
        pause(2)
        tree("studio-look")
        log("mark", .zero, "обивка")
        for name in ["Синий", "Терракота", "Шалфей"] { tap(name); pause(2.4) }
        tap("Закрыть")
        pause(2.5)
        log("mark", .zero, "двигаем")
        pull(-66, 24)
        pause(2)
        pull(40, -52)
        pause(2)
        tree("studio-moved")
        tap("Готово")
        pause(2)
        log("mark", .zero, "каталог")
        tap("Мебель")
        pause(6)
        tree("studio-catalog")
        // «Недавние» — первая строка листа: разделы не трогаем, они прокручивают список мимо неё.
        tap("Кресло")
        pause(4)
        tree("studio-added")
        tap("Готово")
        pause(2)
        drag(0.70, 0.35, 0.40, 0.35, 2.6)
        pause(2)
    }

    // MARK: 4. Отделка, цена на ходу, «Уложиться в сумму»

    /// «Отделка» StudioPanels.swift:504, :540, :594; цена ProStudio.swift:1782; смета StudioPanels.swift:918; ползунок StudioBudget.swift:33.
    func testStudioFinish() {
        open("studio-finish", route: "evening:studio-finish", settle: 3)
        _ = ready(rest: 6)
        tree("studio-finish")
        slide("Все комнаты", y: 0.571)
        pause(1.5)
        log("mark", .zero, "отделка")
        swatch("Орех")
        pause(4.5)
        tap("Стены")
        pause(2)
        swatch("Шалфей")
        pause(4.5)
        drag(0.70, 0.31, 0.36, 0.31, 2.6)
        pause(2)
        tree("studio-finish-done")
        log("mark", .zero, "смета")
        tap("Смета")
        pause(3.5)
        tap("Этапы")
        pause(2)
        tap("Закупка")
        pause(2)
        tap("Комнаты")
        pause(1)
        tree("studio-estimate")
        reveal("Уложиться", 0.56, 0.84)
        tap("Уложиться", .part)
        pause(2)
        let sum = app.sliders.firstMatch
        guard sum.waitForExistence(timeout: 60) else { log("miss", .zero, "ползунок суммы"); tree("studio-budget-нет"); return }
        for _ in 0..<4 where sum.frame.midY > app.frame.height * 0.82 { drag(0.5, 0.78, 0.5, 0.62, 0.7); pause(0.6) }
        pause(1)
        tree("studio-budget")
        log("mark", .zero, "сумма")
        lead(sum, to: 0.06)
        pause(5)
        lead(sum, to: 0.94)
        pause(5)
        tree("studio-budget-done")
    }

    // MARK: 5. Внутри: пол касанием, утро и вечер, картинка для семьи

    /// Касание пола ProStudioScene.swift:1791, полоса StudioPanels.swift:637; «Свет» StudioViewSettings.swift:184; «Фото» ProStudio.swift:2008, карточка
    /// StudioRenderSheet.swift:233, готовый кадр :571. «Рендер» здесь не трогаем: в симуляторе у него неверная цена «бесплатно».
    func testStudioLight() {
        open("studio-light", route: "evening:studio-3d-eye", settle: 4)
        _ = ready(rest: 15)
        tree("studio-eye")
        log("mark", .zero, "пол")
        touch(0.08, 0.765, "пол")
        pause(2.5)
        if find("Орех", .start, timeout: 2) == nil, find("Готово", timeout: 1) == nil { touch(0.12, 0.79, "пол"); pause(2.5) }
        tree("studio-floor")
        slide("Орех", .start, y: 0.86)
        pause(4)
        tap("Готово")
        pause(2.5)
        tap("Свет")
        pause(2.5)
        tree("studio-light")
        // Прогрев вечера: первое включение ламп замирает до 14 секунд.
        tap("Вечер")
        pause(15)
        tap("Утро")
        pause(5)
        log("mark", .zero, "свет")
        for name in ["День", "Закат", "Вечер"] { tap(name); pause(2.8) }
        tap("Готово")
        pause(3.5)
        drag(0.32, 0.36, 0.66, 0.36, 3.2)
        pause(2.5)
        log("mark", .zero, "фото")
        tap("Рендер")
        pause(3)
        tap("9:16")
        pause(2.5)
        tap("Картинка 3D", .start)
        pause(1.8)
        tap("Сделать · ", .part)
        pause(6)
        tree("studio-photo")
        pause(1.5)
    }

    // MARK: 6. Рулетка, рентген, отправить

    /// «Ещё» StudioMoreSheet.swift:56; рулетка StudioPanels.swift:212; «Рентген» ProStudio.swift:1761, слои StudioNetworks.swift:280; «Что отправить» ProStudio.swift:3034.
    func testStudioTools() {
        open("studio-tools", route: "evening:studio-3d", settle: 1)
        _ = ready(rest: 5)
        tree("studio-tools")
        tap("Ещё")
        pause(2.5)
        tree("studio-more")
        tap("Рулетка", .start)
        pause(2.5)
        log("mark", .zero, "рулетка")
        // Точки — на полу гостиной, пока камеру не крутили.
        tap("Площадь")
        pause(1.5)
        touch(0.62, 0.575, "пол гостиной")
        pause(2.6)
        tap("Длина")
        pause(1.5)
        touch(0.655, 0.545, "первая точка")
        pause(1.6)
        touch(0.845, 0.605, "вторая точка")
        pause(3)
        tree("studio-ruler")
        tap("Готово")
        pause(1.5)
        tap("Электрика и трубы")
        gone("считаем", limit: 40)
        pause(5)
        tree("studio-xray")
        log("mark", .zero, "рентген")
        drag(0.66, 0.66, 0.28, 0.66, 3.2)
        pause(2)
        tap("Освещение")
        pause(1.8)
        tap("Освещение")
        pause(1.8)
        drag(0.30, 0.66, 0.60, 0.66, 3.0)
        pause(2)
        tap("Электрика и трубы")
        pause(2)
        log("mark", .zero, "отправить")
        tap("Ещё")
        pause(2.5)
        tap("Отправить", .start)
        pause(4)
        tree("studio-send")
        if let no = find("Отмена", timeout: 2) { press(no) } else { touch(0.5, 0.29, "мимо списка") }
        pause(2)
    }

    // MARK: 7. Дом снаружи: погода, фасад, этажи, рентген

    /// Живая сцена — страница внутри приложения: tools/live-studio/src/main.js:166 (этажи), :197 (фасад), :337 (подсказки), words.js:49; маршрут LiveHouseView.swift:719.
    func testStudioHouse() {
        open("studio-house", route: "evening:live", settle: 4)
        liveReady()
        tree("studio-house")
        web("Дом")
        pause(2.5)
        log("mark", .zero, "двор")
        drag(0.74, 0.60, 0.32, 0.60, 3.0)
        pause(1.2)
        drag(0.32, 0.60, 0.72, 0.60, 3.0)
        pause(1.5)
        web("Дом")
        pause(2)
        log("mark", .zero, "погода")
        chip("Осень")
        pause(3.2)
        chip("Зима")
        pause(3.5)
        chip("Лето")
        pause(3)
        log("mark", .zero, "фасад")
        chip("Фасад из дерева")
        pause(3)
        tree("studio-facade")
        web("Кирпич")
        pause(2.6)
        web("Закрыть")
        pause(3)
        log("mark", .zero, "этажи")
        web("2 этаж")
        pause(3)
        web("1 этаж")
        pause(3.5)
        drag(0.68, 0.56, 0.38, 0.56, 2.8)
        pause(1.5)
        web("Дом")
        pause(3)
        log("mark", .zero, "рентген дома")
        web("Рентген")
        pause(5)
        web("Электрика")
        pause(3)
        web("Вода")
        pause(3)
        tree("studio-house-xray")
    }

    // MARK: 8. Двор: золотая волна, баня словами, сумма

    /// Волна main.js:307, карточка двора :309, список построек :330, слова :262 и words.js:27, сумма :258. Камеры в симуляторе нет — это пример съёмки.
    func testStudioYard() {
        open("studio-yard", route: "evening:live-yard", settle: 4)
        liveReady(rest: 0)
        guard let here = find("Построить здесь", in: page, timeout: 90) else { log("miss", .zero, "Построить здесь"); tree("studio-yard-нет"); return }
        log("see", center(here), here.label)
        pause(3)
        tree("studio-yard")
        press(here)
        pause(2.5)
        drag(0.5, 0.84, 0.5, 0.70, 0.9)
        pause(1.8)
        web("Закрыть")
        pause(1.5)
        log("mark", .zero, "слова")
        let words = page.textFields.firstMatch
        if words.waitForExistence(timeout: 8) {
            point(words)
            words.tap()
            pause(1.2)
            words.typeText("баня из кирпича 6 на 4\n")
        } else { log("miss", .zero, "поле слов") }
        pause(6)
        tree("studio-bath")
        web("Закрыть")
        pause(3)
        drag(0.66, 0.60, 0.36, 0.60, 3.0)
        pause(2)
        log("mark", .zero, "бассейн")
        chip("Бассейн 8 на 4")
        pause(5)
        web("Закрыть")
        pause(3)
        log("mark", .zero, "сумма двора")
        web("₽", .part)
        pause(3)
        tree("studio-yard-sum")
    }

    // MARK: 9. Прогулка вечером

    /// Остановки WalkGuide.swift:42, :207; «Сейчас / С дизайном» WalkthroughView.swift:3482; джойстик :2683; вечер — ScreenshotRoutes.swift:218.
    /// Меню «Прогулка», «Виды прогулки» и «Фото и видео» не открываем: там есть «Фото 360°».
    func testStudioWalk() {
        open("studio-walk", route: "evening:walk-house-garden-evening", settle: 20)
        gone("Строим 3D", limit: 150)
        pause(8)
        tree("studio-walk")
        log("mark", .zero, "сад вечером")
        drag(0.68, 0.36, 0.38, 0.36, 3.4)
        pause(2.5)
        drag(0.38, 0.36, 0.60, 0.36, 3.0)
        pause(2.5)
        tap("К двери")
        pause(6)
        tap("В дом")
        pause(9)
        tree("studio-walk-inside")
        log("mark", .zero, "внутри дома")
        drag(0.70, 0.36, 0.34, 0.36, 3.4)
        pause(3)
        tap("Сейчас")
        pause(4)
        tap("С дизайном")
        pause(4)
        stick(3)
        pause(2.5)
        slide("Двор", y: 0.925)
        pause(9)
        log("mark", .zero, "двор вечером")
        drag(0.62, 0.36, 0.42, 0.36, 3.4)
        pause(3)
    }

    // MARK: Шаги студии

    /// Плашка с названием комнаты вверху → комната из списка (ProStudio.swift:1423, :1496).
    private func place(_ room: String) {
        guard let pill = find("Пример · ", .start, timeout: 6) else { log("miss", .zero, "плашка комнаты"); return }
        press(pill)
        pause(1.6)
        tap(room)
    }

    /// Чип плана «Стены, окна и двери»: лента чипов короче экрана — справа место Ники.
    private func openWalls() { slide("Стены, окна и двери", y: 0.843, reach: 0.68) }

    /// Образец в сетке «Отделки»: прокрутить внутри листа и нажать.
    private func swatch(_ name: String) {
        for _ in 0..<8 {
            guard let e = find(name, .start, timeout: 1) else { drag(0.5, 0.86, 0.5, 0.74, 0.6); pause(0.5); continue }
            let y = e.frame.midY / app.frame.height
            if y < 0.72 { drag(0.5, 0.74, 0.5, 0.82, 0.6) } else if y > 0.89 { drag(0.5, 0.86, 0.5, 0.76, 0.6) } else { press(e); return }
            pause(0.5)
        }
        log("miss", .zero, name)
        tree(take + "-нет-" + name)
    }

    /// Выбранный предмет — пальцем по полу: он стоит чуть выше своей подписи «340 × 105 см».
    private func pull(_ dx: CGFloat, _ dy: CGFloat) {
        let size = app.frame.size
        let tag = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+[ \u{00A0}]×[ \u{00A0}][0-9]+[ \u{00A0}]см")).firstMatch
        let at = tag.waitForExistence(timeout: 4) ? CGPoint(x: tag.frame.midX, y: tag.frame.minY - 30) : CGPoint(x: size.width * 0.52, y: size.height * 0.46)
        let end = CGPoint(x: at.x + dx, y: at.y + dy), speed: CGFloat = 40
        log("drag", at, String(format: "%.1f", 0.5 + Double(hypot(dx, dy) / speed)), to: end)
        spot(at).press(forDuration: 0.5, thenDragTo: spot(end), withVelocity: XCUIGestureVelocity(speed), thenHoldForDuration: 1.6)
    }

    /// Ползунок «Сумма»: от ручки до нужной доли, не спеша — отделка меняется, когда палец отпустили.
    private func lead(_ slider: XCUIElement, to part: CGFloat) {
        let box = slider.frame, inset: CGFloat = 14
        func at(_ k: CGFloat) -> CGPoint { CGPoint(x: box.minX + inset + (box.width - inset * 2) * k, y: box.midY) }
        let a = at(slider.normalizedSliderPosition), b = at(part), speed: CGFloat = 130
        log("drag", a, String(format: "%.1f", Double(abs(b.x - a.x) / speed)), to: b)
        spot(a).press(forDuration: 0.1, thenDragTo: spot(b), withVelocity: XCUIGestureVelocity(speed), thenHoldForDuration: 0.4)
    }

    /// Джойстик прогулки: потянуть вперёд и держать.
    private func stick(_ seconds: Double) {
        guard let e = find("Идти: потяните в нужную сторону", timeout: 4) else { log("miss", .zero, "джойстик"); return }
        let a = center(e), b = CGPoint(x: a.x, y: a.y - 46)
        log("drag", a, String(format: "%.1f", seconds), to: b)
        spot(a).press(forDuration: 0.1, thenDragTo: spot(b), withVelocity: XCUIGestureVelocity(90), thenHoldForDuration: seconds)
    }

    // MARK: Готовность сцены

    /// Студия на экране и заставки «Строим 3D…» нет; rest — дать шейдерам и камере встать.
    private func ready(rest: Double, limit: Double = 120) -> Bool {
        let end = Date().addingTimeInterval(limit), early = Date().addingTimeInterval(35)
        var seen = false
        while Date() < end {
            if !seen { seen = find("Показать в 3D", timeout: 0.1) != nil }
            if seen, !sees("Строим 3D"), !sees("Собираем весь дом") { break }
            if !seen, Date() > early { break }
            pause(1)
        }
        pause(rest)
        log("ready", .zero, seen ? "" : "студии нет")
        return seen
    }

    /// Живой дом: кнопки страницы есть сразу, а заставка «Строю ваш дом» чёрная — ждём, пока картинка посветлеет.
    private func liveReady(rest: Double = 6) {
        if find("Дом", in: page, timeout: 60) == nil { log("miss", .zero, "страница дома") }
        let end = Date().addingTimeInterval(110)
        while Date() < end, light() < 0.14 { pause(1.5) }
        pause(rest)
        log("ready", .zero, String(format: "свет %.2f", light()))
    }

    private func sees(_ part: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch.exists
    }

    private func gone(_ part: String, limit: Double) {
        pause(1)
        let end = Date().addingTimeInterval(limit)
        while Date() < end, sees(part) { pause(1) }
        log("ready", .zero, part)
    }

    /// Средняя яркость середины экрана, 0…1.
    private func light() -> Double {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return 0 }
        let w = 20, h = 44
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return 0 }
        var sum = 0.0, count = 0.0
        for y in 14..<30 {
            for x in 0..<w {
                let i = (y * w + x) * 4
                sum += (Double(bytes[i]) + Double(bytes[i + 1]) + Double(bytes[i + 2])) / 765
                count += 1
            }
        }
        return sum / count
    }

    // MARK: Живой дом: только кнопки страницы

    private var page: XCUIElement { app.webViews.firstMatch }

    private func web(_ text: String, _ kind: Match = .same) { tap(text, kind, in: page, timeout: 8) }
    private func chip(_ text: String) { slide(text, in: page, y: 0.848) }

    // MARK: Помощники

    private enum Match { case same, start, part }

    private func open(_ name: String, route: String?, settle: Double = 3) {
        take = name
        var args = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-onboardingCompleted", "YES"]
        if let route { args += ["-screenshotRoute", route] }
        app.launchArguments = args
        log("open", .zero, route ?? "обычный запуск")
        app.launch()
        log("shown", .zero, "")
        pause(settle)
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
    private func spot(_ p: CGPoint) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y)) }

    /// Пробел и дефис в подписях бывают неразрывными — ищем и те, и другие.
    private func pattern(_ text: String) -> String {
        text.map { c -> String in
            switch c {
            case " ", "\u{00A0}": return "[ \u{00A0}\u{202F}]"
            case "-", "\u{2010}", "\u{2011}": return "[-\u{2010}\u{2011}]"
            default: return NSRegularExpression.escapedPattern(for: String(c))
            }
        }.joined()
    }

    /// Кнопка (потом — что угодно) с этой подписью. Точная подпись важнее «значок, подпись» и «подпись, пояснение».
    private func find(_ text: String, _ kind: Match = .same, in scope: XCUIElement? = nil, timeout: Double = 5) -> XCUIElement? {
        let root: XCUIElement
        if let scope { root = scope } else { root = app }
        let core = pattern(text)
        let forms: [String]
        switch kind {
        case .same: forms = [core, "(?s)(.*, )?" + core + "(, .*)?"]
        case .start: forms = ["(?s)" + core + ".*"]
        case .part: forms = ["(?s).*" + core + ".*"]
        }
        let types: [XCUIElement.ElementType] = [.button, .any]
        let end = Date().addingTimeInterval(timeout)
        repeat {
            for form in forms {
                let rule = NSPredicate(format: "label MATCHES %@", form)
                for type in types {
                    let e = root.descendants(matching: type).matching(rule).firstMatch
                    if e.exists { return e }
                }
            }
            pause(0.25)
        } while Date() < end
        return nil
    }

    private func press(_ e: XCUIElement) {
        point(e)
        if e.isHittable { e.tap() } else { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    private func tap(_ text: String, _ kind: Match = .same, in scope: XCUIElement? = nil, timeout: Double = 6) {
        guard let e = find(text, kind, in: scope, timeout: timeout) else { log("miss", .zero, text); tree(take + "-нет-" + text); return }
        press(e)
    }

    private func hold(_ text: String, _ seconds: Double) {
        guard let e = find(text) else { log("miss", .zero, text); return }
        log("press", center(e), e.label)
        e.press(forDuration: seconds)
    }

    /// Касание точки сцены: доли ширины и высоты экрана.
    private func touch(_ x: CGFloat, _ y: CGFloat, _ note: String) {
        let c = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        log("tap", c.screenPoint, note)
        c.tap()
    }

    /// Кнопка в ленте вбок: подвинуть ленту, пока кнопка не на экране, и нажать. y — где лента, если кнопки ещё нет в дереве.
    private func slide(_ text: String, _ kind: Match = .same, in scope: XCUIElement? = nil, y: CGFloat, reach: CGFloat = 0.93) {
        for _ in 0..<9 {
            let e = find(text, kind, in: scope, timeout: 0.8)
            if let e {
                let x = e.frame.midX / app.frame.width
                if x > 0.06, x < reach { press(e); return }
                let row = e.frame.midY / app.frame.height
                if x >= reach { drag(reach - 0.10, row, 0.16, row, 0.7) } else { drag(0.20, row, reach - 0.10, row, 0.7) }
            } else { drag(reach - 0.10, y, 0.16, y, 0.7) }
            pause(0.7)
        }
        log("miss", .zero, text)
        tree(take + "-нет-" + text)
    }

    /// Прокрутить так, чтобы строка встала между долями экрана from и to.
    private func reveal(_ part: String, _ from: CGFloat, _ to: CGFloat) {
        for _ in 0..<12 {
            let e = find(part, .part, timeout: 1)
            let y = e.map { $0.frame.midY / app.frame.height } ?? 1.2
            if y >= from, y <= to { return }
            let step = min(0.22, max(0.08, abs(y - (from + to) / 2)))
            if y > to { drag(0.5, 0.84, 0.5, 0.84 - step, 0.7) } else { drag(0.5, 0.60, 0.5, 0.60 + step, 0.7) }
            pause(0.6)
        }
        log("miss", .zero, part)
    }

    private func drag(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ seconds: Double) {
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0)), b = app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1))
        let length = hypot(b.screenPoint.x - a.screenPoint.x, b.screenPoint.y - a.screenPoint.y)
        log("drag", a.screenPoint, String(format: "%.1f", seconds), to: b.screenPoint)
        a.press(forDuration: 0.05, thenDragTo: b, withVelocity: XCUIGestureVelocity(length / seconds), thenHoldForDuration: 0.1)
    }

    private func tree(_ name: String) {
        FileManager.default.createFile(atPath: out + "/tree-\(name.replacingOccurrences(of: "/", with: "-")).txt", contents: Data(app.debugDescription.utf8))
        shot(name)
    }

    /// Снимок экрана в полном качестве: запись на слабой машине теряет кадры, снимок — нет.
    private func shot(_ name: String) {
        guard let data = XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.93) else { return }
        FileManager.default.createFile(atPath: out + "/shot-\(name).jpg", contents: data)
        log("shot", .zero, name)
    }
}

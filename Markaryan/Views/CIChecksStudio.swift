import SwiftUI
import Combine

#if DEBUG
/// frames:studio — самопроверка студии на CI. Пример «Дом в соснах» в 3D, и по очереди команды студии — те же, что
/// выполняют голос и кнопки (`AssistantBus.shared.studio`). На каждом шаге: ответ студии (`studioDone`), проверка того,
/// что действительно поменялось (предметы, выбор, режим, этаж, стены, настройки), и кадр экрана.
/// Итог — studio-report.txt (✓/✗ по шагам, сверху — сводка) и кадры studio-NN-шаг.jpg в Documents/demo-frames.
struct CIStudioCheck: View {
    var body: some View {
        let demo = StudioDemo.project()
        ProStudioView(plans: demo.plans, focus: demo.plans.first.map { ($0.id, nil) }, title: demo.title, house: demo.house,
                      startOutside: false, persist: false, startMode: .inside, isDemo: true) { studio in
            StudioSelfTest.start(studio)
        }
    }
}

/// Шаги самопроверки: команда → ответ студии → проверка состояния → кадр. Только для CI (DEBUG).
@MainActor final class StudioSelfTest {
    private static var running: StudioSelfTest?

    static func start(_ studio: ProStudioController) {
        guard running == nil else { return }
        let test = StudioSelfTest(studio)
        running = test
        Task { @MainActor in await test.run() }
    }

    private let studio: ProStudioController
    private var answer: AssistantOutcome?
    private var listener: AnyCancellable?
    private var lines: [String] = []
    private var failures: [String] = []
    private var count = 0
    /// Время: с начала проверки, начало шага, когда пришёл ответ студии — в отчёт (CI‑симулятор без GPU медленный,
    /// по секундам видно, что именно тормозит: ответ студии, сцена или кадр).
    private let began = Date()
    private var stepStart = Date()
    private var answeredAfter: Double?

    private init(_ studio: ProStudioController) {
        self.studio = studio
    }

    // MARK: Состояние студии

    private var total: Int { studio.rooms.reduce(0) { $0 + $1.furniture.count } }
    private var room: StudioRoom? { studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus] : nil }
    private var item: DesignFurniture? { studio.selectedItem }
    private var prefs: StudioPrefs { StudioPrefs.shared }

    private func roomIndex(_ part: String) -> Int? {
        studio.rooms.firstIndex { $0.plan.name.lowercased().contains(part) }
    }

    /// Угол в пределах −180…180°.
    private static func turn(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value <= -180 { value += 360 }
        return value
    }

    private static func near(_ a: Double?, _ b: Double, _ tolerance: Double = 0.02) -> Bool {
        guard let a else { return false }
        return abs(a - b) <= tolerance
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    // MARK: Ход

    private func run() async {
        listener = AssistantBus.shared.studioDone.sink { [weak self] outcome in self?.answer = outcome }
        // Сцена строится, камера примеряется, заставка уходит.
        await pause(2.5)
        lines.append("Старт: комнат \(studio.rooms.count), предметов \(total), этажей \(studio.levels.count), режим \(studio.mode.rawValue)"
                     + String(format: " (через %.1f с)", Date().timeIntervalSince(began)))
        frame("старт", scene: true)
        await modes()
        await items()
        await finishes()
        await lightAndCamera()
        await planEdits()
        await settings()
        await screens()
        finish()
    }

    /// Одна команда: отправить, дождаться ответа студии (до 4 с), дать экрану обновиться, проверить, снять кадр.
    /// `ok` — какой ответ ждём (false — студия должна понятно отказать); `check` — nil, если всё как надо, иначе что не так.
    private func step(_ name: String, _ command: StudioCommand, ok expected: Bool = true, settle: Double = 0.7, scene: Bool = false,
                      check: (() -> String?)? = nil) async {
        answer = nil
        answeredAfter = nil
        stepStart = Date()
        AssistantBus.shared.studio.send(command)
        // Ждём ответ до 4 с по часам, а не по числу пауз: занятый главный поток растягивает каждую паузу.
        while answer == nil, Date().timeIntervalSince(stepStart) < 4 {
            await pause(0.1)
        }
        if answer != nil { answeredAfter = Date().timeIntervalSince(stepStart) }
        await pause(settle)
        var problem: String?
        if let answer {
            if answer.ok != expected {
                problem = (answer.ok ? "согласилась, а ждали отказ" : "отказ")
            } else {
                problem = check?()
            }
        } else {
            problem = "студия не ответила"
        }
        record(name, problem: problem, scene: scene)
    }

    /// Действие без ответа студии (запросы экрана `openRequest`): выполнить, подождать, проверить, снять кадр.
    private func action(_ name: String, settle: Double = 0.9, scene: Bool = false, _ perform: () -> Void,
                        check: (() -> String?)? = nil) async {
        answer = nil
        answeredAfter = nil
        stepStart = Date()
        perform()
        await pause(settle)
        record(name, problem: check?(), scene: scene)
    }

    private func record(_ name: String, problem: String?, scene: Bool) {
        count += 1
        // Ответ студии в отчёт: «Добавлено: диван» (подробность). По шагам — длинная цепочка «+» с опционалами
        // не укладывалась в лимит времени проверки типов компилятора.
        var said = ""
        if let answer {
            said = "«\(answer.title)»"
            if let detail = answer.detail { said += " (\(detail))" }
        }
        let shotStart = Date()
        frame(name, scene: scene)
        let spent: Double = Date().timeIntervalSince(stepStart)
        let shot: Double = Date().timeIntervalSince(shotStart)
        let elapsed: Double = Date().timeIntervalSince(began)
        var answered = "—"
        if let answeredAfter { answered = String(format: "%.1f", answeredAfter) }
        var timing = String(format: "[%.1f с: ответ %@, кадр %.1f; с начала %.0f с]", spent, answered, shot, elapsed)
        if spent > 8 { timing = "⏱ " + timing }
        if let problem {
            failures.append(name)
            lines.append(String(format: "%02ld ✗ %@ — %@ %@ %@", count, name, problem, said, timing))
        } else {
            lines.append(String(format: "%02ld ✓ %@ %@ %@", count, name, said, timing))
        }
        // Отчёт — после каждого шага: если CI перестанет ждать, пройденные шаги и их время всё равно видны.
        try? (["Идёт: шаг \(count)", ""] + lines).joined(separator: "\n")
            .write(to: CICheck.folder.appendingPathComponent("studio-report.txt"), atomically: true, encoding: .utf8)
    }

    /// Кадр окна (интерфейс студии); `scene` — ещё и кадр самого 3D (слой Metal снимком окна может не попасть).
    private func frame(_ name: String, scene: Bool = false) {
        let file = String(format: "studio-%02ld-%@", count, name.replacingOccurrences(of: " ", with: "-"))
        if let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                // После обновления экрана: иначе кадр — состояние до команды (главный поток ещё перестраивал сцену).
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.jpegData(compressionQuality: 0.6)?.write(to: CICheck.folder.appendingPathComponent(file + ".jpg"))
        }
        if scene, studio.mode != .plan, let shot = studio.snapshot() {
            try? shot.jpegData(compressionQuality: 0.6)?.write(to: CICheck.folder.appendingPathComponent(file + "-3d.jpg"))
        }
    }

    private func finish() {
        // Настройки вида — как были до проверки (они общие для всех студий).
        prefs.snapGrid = false
        prefs.units = .cm
        if prefs.hideFurniture { prefs.setHideFurniture(false, studio: studio) }
        listener = nil
        var summary = failures.isEmpty
            ? "Итог: все \(count) шагов прошли"
            : "Итог: прошли \(count - failures.count) из \(count); не прошли: " + failures.joined(separator: ", ")
        summary += String(format: " (за %.0f с)", Date().timeIntervalSince(began))
        CICheck.finish("studio", report: ([summary, ""] + lines).joined(separator: "\n"))
        // Проверка кончается в прогулке: SceneKit рисует без остановки и в программном рендере симулятора забирает
        // процессор у следующих шагов CI (тесты шли втрое дольше и упирались в лимит задания). Отчёт и кадры уже на диске,
        // снимок экрана CI снимает в первые секунды после done-studio — потом приложение закрывается.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(0) }
    }

    // MARK: Режимы

    private func modes() async {
        await step("2D", .mode(.plan)) { [self] in studio.mode == .plan ? nil : "режим \(studio.mode.rawValue)" }
        await step("3D", .mode(.inside), scene: true) { [self] in studio.mode == .inside ? nil : "режим \(studio.mode.rawValue)" }
        let house = studio.twin != nil
        await step("снаружи", .mode(.outside), ok: house, settle: 1.2, scene: true) { [self] in
            !house || studio.mode == .outside ? nil : "режим \(studio.mode.rawValue)"
        }
        await step("снова 3D", .mode(.inside)) { [self] in studio.mode == .inside ? nil : "режим \(studio.mode.rawValue)" }
    }

    // MARK: Предметы

    private func items() async {
        // Гостиная: диван, кресло, стол — есть что выбрать, подвинуть и заменить.
        if let living = roomIndex("гостин") { studio.focus = living }
        let start = total
        await step("добавить диван", .add(kind: "sofa", room: "гостин", near: nil), scene: true) { [self] in
            if total != start + 1 { return "предметов \(total), ждали \(start + 1)" }
            return item == nil ? "новый предмет не выбран" : nil
        }
        let before = item?.rotation
        await step("повернуть выбранное на 90°", .rotateSelected(degrees: 90)) { [self] in
            guard let before, let now = item?.rotation else { return "нет выбранного предмета" }
            return abs(Self.turn(now - before)) > 1 ? nil : "угол не изменился (\(Int(now))°)"
        }
        await step("копия", .duplicateSelected) { [self] in total == start + 2 ? nil : "предметов \(total), ждали \(start + 2)" }
        await step("отменить", .undo) { [self] in total == start + 1 ? nil : "предметов \(total), ждали \(start + 1)" }
        await step("вернуть", .redo) { [self] in total == start + 2 ? nil : "предметов \(total), ждали \(start + 2)" }
        await step("выбрать кресло", .selectItem(name: "кресло", room: nil)) { [self] in
            guard let item else { return "ничего не выбрано" }
            return item.name.lowercased().contains("кресл") ? nil : "выбрано «\(item.name)»"
        }
        let place = item.map { PlanPoint(x: $0.x, y: $0.y) }
        await step("подвинуть в середину", .moveItem(name: nil, direction: "center", meters: nil, toward: nil)) { [self] in
            guard let place, let item else { return "нет выбранного предмета" }
            return hypot(item.x - place.x, item.y - place.y) > 0.05 ? nil : "предмет не сдвинулся"
        }
        let angle = item?.rotation
        await step("повернуть кресло на 45°", .rotateItem(name: nil, degrees: 45)) { [self] in
            guard let angle, let now = item?.rotation else { return "нет выбранного предмета" }
            return abs(Self.turn(now - angle)) > 1 ? nil : "угол не изменился"
        }
        await step("ширина 1 м", .resizeItem(name: nil, width: 1.0, depth: nil, height: nil)) { [self] in
            Self.near(item?.width, 1.0) ? nil : "ширина \(item?.width ?? 0)"
        }
        await step("цвет", .recolorItem(name: nil, color: "#336699")) { [self] in
            item?.color?.uppercased() == "#336699" ? nil : "цвет \(item?.color ?? "нет")"
        }
        // Тот же цвет ещё раз: правки нет — ни пустого шага «Отменить», ни кнопки «Отменить» у ответа (она отменила бы
        // прошлую, чужую правку).
        let editsBefore = studio.editCount
        await step("тот же цвет", .recolorItem(name: nil, color: "#336699")) { [self] in
            if studio.editCount != editsBefore { return "записан пустой шаг «Отменить»" }
            return answer?.undoable == true ? "у ответа «Отменить», а правки не было" : nil
        }
        await step("отразить", .mirrorItem(name: nil)) { [self] in item?.mirrored == true ? nil : "не отражено" }
        await step("поднять на 20 см", .elevateItem(name: nil, meters: 0.2)) { [self] in
            Self.near(item?.elevation, 0.2) ? nil : "над полом \(item?.elevation ?? 0)"
        }
        await step("на пол", .elevateItem(name: nil, meters: 0)) { [self] in
            (item?.elevation ?? 0) < 0.001 ? nil : "над полом \(item?.elevation ?? 0)"
        }
        let kept = total
        await step("заменить кресло", .replaceItem(name: "кресло", kind: "chair")) { [self] in
            total == kept ? nil : "предметов \(total), ждали \(kept)"
        }
        await step("убрать диван", .removeItem(name: "диван", room: nil)) { [self] in
            total == kept - 1 ? nil : "предметов \(total), ждали \(kept - 1)"
        }
        await step("нет такого предмета", .selectItem(name: "рояль", room: nil), ok: false)
        await step("что в комнате", .listItems(room: nil))
        await step("детали комнаты", .listDetails(room: nil))
    }

    // MARK: Отделка

    private func finishes() async {
        await step("пол — дуб", .finish(surface: .floor, query: "дуб", room: nil), scene: true)
        await step("стены — серые", .finish(surface: .walls, query: "серый", room: nil))
        await step("потолок — белый", .finish(surface: .ceiling, query: "белый", room: nil))
        await step("плинтус — белый", .finish(surface: .skirting, query: "белый", room: nil))
        await step("нет такого материала", .finish(surface: .floor, query: "абракадабра", room: nil), ok: false)
    }

    // MARK: Свет, камера, этажи, рулетка

    private func lightAndCamera() async {
        await step("вечер", .daylight(hour: 19), scene: true) { [self] in Self.near(studio.daylightHour, 19, 0.01) ? nil : "час \(studio.daylightHour)" }
        await step("день", .daylight(hour: 13)) { [self] in Self.near(studio.daylightHour, 13, 0.01) ? nil : "час \(studio.daylightHour)" }
        await step("камера сверху", .camera(.top), settle: 1.0, scene: true) { [self] in studio.mode == .inside ? nil : "режим \(studio.mode.rawValue)" }
        await step("камера из угла", .camera(.corner), settle: 1.0, scene: true)
        await step("камера от двери", .camera(.door), settle: 1.0, scene: true)
        let levels = studio.levels
        if levels.count > 1 {
            await step("этаж 2", .level(2), settle: 1.2, scene: true) { [self] in studio.level == levels[1] ? nil : "этаж \(studio.level)" }
            await step("этаж 1", .level(1), settle: 1.2) { [self] in studio.level == levels[0] ? nil : "этаж \(studio.level)" }
        }
        await step("нет такого этажа", .level(9), ok: false)
        await step("рулетка в 3D", .measure, scene: true) { [self] in studio.measureText == nil ? "нет размера на экране" : nil }
    }

    // MARK: План: стены, потолок, проёмы, комнаты

    private func planEdits() async {
        // Прямоугольная комната: длина стены меняется без оговорок про углы.
        if let bedroom = roomIndex("гостевая") ?? roomIndex("гостин") { studio.focus = bedroom }
        await step("2D для правок", .mode(.plan)) { [self] in studio.mode == .plan ? nil : "режим \(studio.mode.rawValue)" }
        await step("рулетка на плане", .measure) { [self] in studio.planTool == .measure ? nil : "инструмент \(studio.planTool.rawValue)" }
        studio.planTool = .select
        let walls = room?.plan.walls.count ?? 0
        await step("перегородка", .addWall(room: nil, axis: nil, at: nil)) { [self] in
            (room?.plan.walls.count ?? 0) > walls ? nil : "стен \(room?.plan.walls.count ?? 0), было \(walls)"
        }
        await step("отменить перегородку", .undo) { [self] in
            room?.plan.walls.count == walls ? nil : "стен \(room?.plan.walls.count ?? 0), ждали \(walls)"
        }
        if let plan = room?.plan, let first = PlanWalls.numbered(plan).first(where: { $0.number == 1 }) {
            let length = (first.segment.length * 100).rounded() / 100 + 0.2
            await step("длина стены 1", .setWallLength(room: nil, number: 1, meters: length)) { [self] in
                guard let plan = room?.plan, let wall = PlanWalls.numbered(plan).first(where: { $0.number == 1 }) else { return "стены 1 нет" }
                return Self.near(wall.segment.length, length, 0.03) ? nil : "длина \(wall.segment.length), ждали \(length)"
            }
            await step("отменить длину", .undo)
        }
        let ceiling = room?.plan.ceilingHeight ?? 0
        await step("потолок 3,1 м", .setCeilingHeight(room: nil, meters: 3.1)) { [self] in
            Self.near(room?.plan.ceilingHeight, 3.1) ? nil : "потолок \(room?.plan.ceilingHeight ?? 0)"
        }
        await step("отменить потолок", .undo) { [self] in Self.near(room?.plan.ceilingHeight, ceiling) ? nil : "потолок \(room?.plan.ceilingHeight ?? 0)" }
        let windows = room?.plan.segments.filter { $0.kind == .window }.count ?? 0
        await step("окно", .addOpening(kind: "window", room: nil, wall: nil, width: 1.0)) { [self] in
            let now = room?.plan.segments.filter { $0.kind == .window }.count ?? 0
            return now == windows + 1 ? nil : "окон \(now), ждали \(windows + 1)"
        }
        await step("отменить окно", .undo) { [self] in
            let now = room?.plan.segments.filter { $0.kind == .window }.count ?? 0
            return now == windows ? nil : "окон \(now), ждали \(windows)"
        }
        let name = room?.plan.name ?? ""
        await step("переименовать комнату", .renameRoom(room: nil, name: "Тестовая")) { [self] in
            room?.plan.name == "Тестовая" ? nil : "название «\(room?.plan.name ?? "")»"
        }
        await step("отменить название", .undo) { [self] in room?.plan.name == name ? nil : "название «\(room?.plan.name ?? "")», ждали «\(name)»" }
        let rooms = studio.rooms.count
        // Название, которого нет в примере: «кладовка» нашла бы «Кладовую» (поиск по основе слова).
        await step("новая комната", .addRoom(name: "Мастерская", width: 2, depth: 1.5), settle: 1.0) { [self] in
            studio.rooms.count == rooms + 1 ? nil : "комнат \(studio.rooms.count), ждали \(rooms + 1)"
        }
        await step("удалить комнату", .deleteRoom(room: "мастерская"), settle: 1.0) { [self] in
            studio.rooms.count == rooms ? nil : "комнат \(studio.rooms.count), ждали \(rooms)"
        }
        await step("вернуть комнату", .undo, settle: 1.0) { [self] in
            studio.rooms.count == rooms + 1 ? nil : "комнат \(studio.rooms.count), ждали \(rooms + 1)"
        }
        await step("убрать снова", .redo, settle: 1.0) { [self] in
            studio.rooms.count == rooms ? nil : "комнат \(studio.rooms.count), ждали \(rooms)"
        }
        await step("снова 3D после плана", .mode(.inside)) { [self] in studio.mode == .inside ? nil : "режим \(studio.mode.rawValue)" }
    }

    // MARK: Вид, привязки, единицы, кадр

    private func settings() async {
        await step("сетка вкл", .viewPref("snapGrid", true)) { [self] in prefs.snapGrid ? nil : "сетка выключена" }
        await step("сетка выкл", .viewPref("snapGrid", false)) { [self] in prefs.snapGrid ? "сетка включена" : nil }
        await step("скрыть мебель", .viewPref("hideFurniture", true), scene: true) { [self] in prefs.hideFurniture ? nil : "мебель не скрыта" }
        await step("показать мебель", .viewPref("hideFurniture", false), scene: true) { [self] in prefs.hideFurniture ? "мебель скрыта" : nil }
        await step("нет такой настройки", .viewPref("abc", true), ok: false)
        await step("миллиметры", .units("mm")) { [self] in prefs.units == .mm ? nil : "единицы \(prefs.units.rawValue)" }
        await step("сантиметры", .units("cm")) { [self] in prefs.units == .cm ? nil : "единицы \(prefs.units.rawValue)" }
        await step("кадр 16:9", .aspect("16:9"))
        await step("кадр 4:3", .aspect("4:3"))
        await step("нет такого кадра", .aspect("2:1"), ok: false)
    }

    // MARK: Листы, панели, снимок, рендер, прогулка

    private func screens() async {
        await step("каталог: диван", .searchCatalog("диван"), settle: 1.2)
        for request in ["sheet-rooms", "sheet-walls", "sheet-finish", "sheet-furniture", "sheet-full", "sheet-close"] {
            await step("открыть " + request, .open(request), settle: 1.0)
        }
        // «Смета» — раздел нижнего листа, а не отдельная панель.
        await step("смета", .open("estimate"), settle: 1.0) { [self] in studio.panel == nil ? nil : "смета осталась панелью" }
        await step("закрыть смету", .open("sheet-close"), settle: 0.6)
        await step("вписать в экран", .open("fit"), settle: 1.0, scene: true)
        await step("камера на уровне глаз", .open("camera-eye"), settle: 1.2, scene: true)
        await step("камера сверху (лист)", .open("camera-top"), settle: 1.2, scene: true)
        if let living = roomIndex("гостин") { studio.focus = living }
        await step("выбрать диван", .selectItem(name: "диван", room: nil)) { [self] in item == nil ? "ничего не выбрано" : nil }
        await step("размер предмета", .open("object-size"), settle: 1.0)
        await step("вид и материал", .open("object-look"), settle: 1.0)
        await action("закрыть лист предмета", { StudioObjectBus.shared.sheetOpen = false })
        await step("снимок вида", .open("draft"), settle: 2.0)
        await step("рендер", .render, settle: 2.0)
        await step("прогулка", .walk, settle: 3.0)
    }
}
#endif

import SwiftUI

// MARK: - Помощник внутри каждой функции
// Экран, который умеет что-то делать голосом, регистрирует свои инструменты модификатором `.assistantScreen(...)`.
// Голосовой помощник (VoiceAssistant.swift) берёт верхний зарегистрированный экран: его описание уходит на сервер
// как контекст, его инструменты — в каталог, а действия с этими именами выполняет `handle` экрана.
// Экраны без своих инструментов всё равно дают контекст через `.helperScreen(title, details:)`.

@MainActor final class AssistantScreens: ObservableObject {
    static let shared = AssistantScreens()

    struct Entry {
        /// Короткий id экрана: studio, planEditor, calculator, shopping, object…
        let id: String
        let title: String
        /// Что сейчас на экране — живым текстом для модели (комнаты, предметы, стены, поля калькулятора…).
        let details: @MainActor () -> String
        /// Инструменты экрана; имена с префиксом id экрана («calc.set», «shop.add»).
        let tools: [AssistantTool]
        /// Выполнить действие; nil — экран не понял действие.
        let handle: @MainActor (AssistantAction) async -> AssistantOutcome?
        /// Свой снимок данных экрана для «Вернуть» (данные не в AppStore — список покупок); nil — снимок объекта.
        var snapshot: (@MainActor () -> Data?)?
        /// Положить снимок обратно; false — не вышло.
        var restore: (@MainActor (Data) -> Bool)?
        fileprivate let token: UUID
    }

    @Published private(set) var stack: [Entry] = []

    /// Верхний экран с инструментами (последний появившийся и ещё не ушедший).
    var top: Entry? { stack.last }

    /// Инструмент с таким именем есть у верхнего экрана.
    func handles(_ name: String) -> Bool { AITaskDesk.shared.handles(name) || top?.tools.contains { $0.name == name } ?? false }

    /// Выполнить действие верхним экраном.
    func perform(_ action: AssistantAction) async -> AssistantOutcome? {
        // Задание и запуск функции с кнопкой ИИ — они есть на любом экране, где такая кнопка.
        if AITaskDesk.shared.handles(action.name) { return AITaskDesk.shared.perform(action) }
        guard let top, top.tools.contains(where: { $0.name == action.name }) else { return nil }
        return await top.handle(action)
    }

    fileprivate func push(_ entry: Entry) {
        // Повторная регистрация того же экрана (новые инструменты) — на прежнее место, а не наверх.
        if let index = stack.firstIndex(where: { $0.token == entry.token }) {
            stack[index] = entry
        } else {
            stack.append(entry)
        }
    }

    fileprivate func contains(_ token: UUID) -> Bool { stack.contains { $0.token == token } }

    /// Экран ещё открыт (для «Вернуть» по его снимку).
    func isShown(_ entry: Entry) -> Bool { contains(entry.token) }

    fileprivate func pop(_ token: UUID) {
        stack.removeAll { $0.token == token }
    }
}

private struct AssistantScreenModifier: ViewModifier {
    let id: String
    let title: String
    let tools: [AssistantTool]
    let details: @MainActor () -> String
    let handle: @MainActor (AssistantAction) async -> AssistantOutcome?
    var snapshot: (@MainActor () -> Data?)?
    var restore: (@MainActor (Data) -> Bool)?
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { register() }
            .onDisappear { AssistantScreens.shared.pop(token) }
            // Другой калькулятор, другой режим студии — свежий набор инструментов (место в стопке то же).
            .onChange(of: tools) { _, _ in if AssistantScreens.shared.contains(token) { register() } }
            .onChange(of: title) { _, _ in if AssistantScreens.shared.contains(token) { register() } }
    }

    private func register() {
        AssistantScreens.shared.push(.init(id: id, title: title, details: details, tools: tools, handle: handle,
                                           snapshot: snapshot, restore: restore, token: token))
    }
}

extension View {
    /// Подключить голосового помощника к экрану: контекст `details` и инструменты `tools`, которые выполняет `handle`.
    func assistantScreen(_ id: String, title: String, tools: [AssistantTool],
                         details: @escaping @MainActor () -> String = { "" },
                         handle: @escaping @MainActor (AssistantAction) async -> AssistantOutcome?) -> some View {
        modifier(AssistantScreenModifier(id: id, title: title, tools: tools, details: details, handle: handle))
    }

    /// То же, со своим снимком данных для «Вернуть» после действия помощника (данные экрана не в AppStore).
    func assistantScreen(_ id: String, title: String, tools: [AssistantTool],
                         details: @escaping @MainActor () -> String = { "" },
                         snapshot: @escaping @MainActor () -> Data?,
                         restore: @escaping @MainActor (Data) -> Bool,
                         handle: @escaping @MainActor (AssistantAction) async -> AssistantOutcome?) -> some View {
        modifier(AssistantScreenModifier(id: id, title: title, tools: tools, details: details, handle: handle,
                                         snapshot: snapshot, restore: restore))
    }
}

// MARK: - Общее для экранов: текст контекста и поиск по названию

enum AssistantScreenText {
    /// Контекст экрана не длиннее `limit` символов (сервер принимает до 4000).
    static func clip(_ text: String, limit: Int = 3500) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    /// Размер для ответа голосом: «1,2 м», «1.2 m» или «3′ 11 ½″» — как выбрано в профиле; без лишних нулей.
    /// Контекст для сервера остаётся в метрах (аргументы действий — метры).
    static func length(_ meters: Double) -> String {
        let cm = (meters * 100).rounded()
        let digits = cm.truncatingRemainder(dividingBy: 100) == 0 ? 0 : (cm.truncatingRemainder(dividingBy: 10) == 0 ? 1 : 2)
        return Units.length(meters, digits: digits)
    }

    /// Нижний регистр, ё → е, без лишних пробелов и знаков.
    static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Лучшее совпадение названия: точное, затем «содержит», затем по основам слов («клея» → «Клей плиточный»).
    static func match(_ query: String, in names: [String]) -> Int? {
        let q = normalized(query)
        guard !q.isEmpty else { return nil }
        let list = names.map(normalized)
        if let exact = list.firstIndex(of: q) { return exact }
        if let hit = list.firstIndex(where: { $0.contains(q) }) { return hit }
        if let hit = list.firstIndex(where: { !$0.isEmpty && q.contains($0) }) { return hit }
        func stem(_ word: String) -> String { word.count > 4 ? String(word.prefix(max(3, word.count - 2))) : word }
        let words = q.split(separator: " ").map(String.init).filter { $0.count >= 3 }.map(stem)
        guard !words.isEmpty else { return nil }
        let scored = list.enumerated().map { index, name -> (Int, Int) in
            let parts = name.split(separator: " ").map(String.init)
            return (index, words.filter { w in parts.contains { $0.hasPrefix(w) } }.count)
        }
        // Совпасть должно большинство слов: «купить клей» — не «Купить плитку», иначе отметили бы чужую задачу.
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 * 3 >= words.count * 2 else { return nil }
        return best.0
    }

    static func done(_ title: String, detail: String? = nil, undoable: Bool = false) -> AssistantOutcome {
        AssistantOutcome(title: title, detail: detail, ok: true, undoable: undoable)
    }

    static func failed(_ title: String, detail: String? = nil) -> AssistantOutcome {
        AssistantOutcome(title: title, detail: detail, ok: false, undoable: false)
    }
}

// MARK: - План голосом: проёмы и описание стен (студия и «Правка плана» говорят одинаково)

enum AssistantPlanVoice {
    struct NewOpening {
        var spec: PlanEditor.OpeningSpec
        /// Арка — проём без двери со скруглённым верхом (отмечается деталью «арка» на стене).
        var arch: Bool
        var side: WallSide
        /// «Окно», «Дверь», «Арка», «Проём» — ключ для `.tr`.
        var name: String
    }

    typealias Placed = (side: WallSide, opening: WallSide.Opening)

    /// Вид проёма из слова: окно, дверь, арка или проём без двери.
    static func openingKind(_ word: String) -> (kind: PlanSegment.Kind, arch: Bool) {
        let w = word.lowercased()
        if w.contains("window") || w.contains("окн") { return (.window, false) }
        if w.contains("arch") || w.contains("арк") { return (.opening, true) }
        if w.contains("door") || w.contains("двер") { return (.door, false) }
        return (.opening, false)
    }

    /// Свободное место для проёма шириной `width` на стене: по центру, иначе ближайшее к центру без наложения на другие проёмы.
    static func freeSpot(on wall: WallSide, width: Double) -> Double? {
        guard width <= wall.length - 0.1 else { return nil }
        let taken = (wall.doors + wall.windows).map { (from: $0.from - 0.1, to: $0.to + 0.1) }
        func free(_ from: Double) -> Bool { !taken.contains { min(from + width, $0.to) - max(from, $0.from) > 0 } }
        let center = (wall.length - width) / 2
        var best: Double?
        var from = 0.05
        while from + width <= wall.length - 0.05 + 1e-9 {
            if free(from), abs(from - center) < abs((best ?? .infinity) - center) { best = from }
            from += 0.05
        }
        return best.map { ($0 * 1000).rounded() / 1000 }
    }

    /// Новый проём по фразе: вид, стена (названная, иначе самая длинная без проёмов, иначе любая со свободным местом), ширина в метрах
    /// (больше 10 — сантиметры). Ошибка — понятный текст (ключ `.tr` уже применён).
    static func newOpening(kind: String, in plan: FloorPlan, wall: Int?, width: Double?) -> Result<NewOpening, PlanEditor.EditError> {
        let walls = PlanWalls.numbered(plan)
        let (segmentKind, arch) = openingKind(kind)
        var spec: PlanEditor.OpeningSpec = segmentKind == .window ? .window(wall: 0, from: 0) : .door(wall: 0, from: 0)
        spec.kind = segmentKind
        if segmentKind == .opening { spec.width = arch ? 1.0 : 0.9; spec.height = 2.1 }
        if let width, width.isFinite, width > 0 { spec.width = min(6, max(0.3, width > 10 ? width / 100 : width)) }
        if segmentKind == .window { spec.height = max(0.3, min(spec.height, plan.ceilingHeight - 0.05 - spec.sill)) }
        else { spec.height = max(0.3, min(spec.height, plan.ceilingHeight - 0.05)) }
        let side: WallSide?
        if let wall, wall > 0 {
            guard let named = walls.first(where: { $0.number == wall }) else {
                return .failure(.value(String(format: "Стены %lld нет — их %lld".tr, wall, walls.count)))
            }
            side = named
        } else {
            let fits = walls.filter { freeSpot(on: $0, width: spec.width) != nil }
            side = fits.filter { $0.doors.isEmpty && $0.windows.isEmpty }.max { $0.length < $1.length } ?? fits.max { $0.length < $1.length }
        }
        guard let side, let from = freeSpot(on: side, width: spec.width) else {
            return .failure(.value(String(format: "Нет места для проёма шириной %@".tr, AssistantScreenText.length(spec.width))))
        }
        spec.wall = side.number
        spec.from = from
        let name = arch ? "Арка" : (segmentKind == .window ? "Окно" : (segmentKind == .door ? "Дверь" : "Проём"))
        return .success(NewOpening(spec: spec, arch: arch, side: side, name: name))
    }

    /// План с новым проёмом (у арки — ещё и деталь «арка» на этой стене).
    static func adding(_ opening: NewOpening, to plan: FloorPlan) throws -> FloorPlan {
        var result = try PlanEditor.addOpening(plan, opening.spec)
        if opening.arch {
            let spec = opening.spec
            // Как у скана: height — подъём арки (полукруг — половина ширины), bottom — пята арки, поворот — по стене.
            let rise = min(spec.width / 2, spec.height * 0.45)
            let normal = opening.side.normal
            result.plan.features.append(PlanFeature(kind: .arch, wall: opening.side.number, center: opening.side.point(spec.from + spec.width / 2),
                                                    rotation: atan2(-normal.x, normal.y), width: spec.width, height: rise,
                                                    bottom: max(0, spec.height - rise), source: .manual, confirmed: true,
                                                    opening: result.id))
        }
        return result.plan
    }

    /// Проёмы, подходящие под фразу: вид (дверь — и проём без двери, если дверей нет) и стена.
    static func openings(kind: String?, in plan: FloorPlan, wall: Int?) -> [Placed] {
        let all: [Placed] = PlanWalls.numbered(plan).flatMap { side in (side.doors + side.windows).map { (side: side, opening: $0) } }
        var found = all
        if let kind, !kind.trimmingCharacters(in: .whitespaces).isEmpty {
            let (wanted, _) = openingKind(kind)
            found = all.filter { $0.opening.segment.kind == wanted }
            if found.isEmpty, wanted == .door { found = all.filter { $0.opening.segment.kind == .opening } }
        }
        if let wall, wall > 0 { found = found.filter { $0.side.number == wall } }
        return found
    }

    /// План без проёма; у проёма без двери уходит и отметка «арка» над ним.
    static func removing(_ placed: Placed, from plan: FloorPlan) -> FloorPlan {
        let segment = placed.opening.segment
        var edited = PlanEditor.removeOpening(plan, id: segment.id)
        if segment.kind == .opening {
            edited.features.removeAll { feature in
                guard feature.kind == .arch, feature.wall == nil || feature.wall == placed.side.number else { return false }
                guard let center = feature.center else { return feature.wall == placed.side.number }
                let along = placed.side.project(center).along
                return along >= placed.opening.from - 0.2 && along <= placed.opening.to + 0.2
            }
        }
        return edited
    }

    /// «Окно удалено.» / «Дверь удалена.» / «Проём удалён.» — ключ для `.tr`.
    static func removedTitle(_ kind: PlanSegment.Kind) -> String {
        kind == .window ? "Окно удалено." : (kind == .door ? "Дверь удалена." : "Проём удалён.")
    }

    /// «1 — 4,20 м (дверь 0,80 м)» для каждой стены.
    static func wallLines(_ plan: FloorPlan) -> [String] {
        let names = WallNames(plan)
        return PlanWalls.numbered(plan).map { side in
            // Человек видит букву («Стена Б»), инструменты принимают номер.
            var text = "\(side.number) («\(names.name(side.number))») — \(PlanEditor.meters(side.length)) м"
            let doors = side.doors.map { ($0.segment.kind == .door ? "дверь " : "проём без двери ") + PlanEditor.meters($0.to - $0.from) + " м" }
            let windows = side.windows.map { "окно " + PlanEditor.meters($0.to - $0.from) + " м" }
            if !(doors + windows).isEmpty { text += " (" + (doors + windows).joined(separator: ", ") + ")" }
            return text
        }
    }

    /// Колонны и детали помещения со скана одной строкой каждая.
    static func columnsAndFeatures(_ plan: FloorPlan) -> [String] {
        func m(_ value: Double) -> String { PlanEditor.meters(value) }
        var lines: [String] = []
        if !plan.columns.isEmpty {
            let columns = plan.columns.map { column in
                (column.attached ? "пилон " : "колонна ") + (column.shape == .round ? "⌀\(m(column.width))" : "\(m(column.width))×\(m(column.depth))") + " м"
            }
            lines.append("Колонны: " + columns.joined(separator: "; ") + ".")
        }
        if !plan.features.isEmpty {
            let features = plan.features.prefix(30).map { feature -> String in
                var text = feature.displayTitle
                if feature.count > 1 { text += " ×\(feature.count)" }
                if let wall = feature.wall { text += " у стены \(wall)" }
                let dims = [feature.width, feature.depth, feature.height, feature.length].compactMap { $0 }.map(m)
                if !dims.isEmpty { text += " " + dims.joined(separator: "×") + " м" }
                if feature.needsCheck && !feature.confirmed { text += " (проверить)" }
                return text
            }
            lines.append("Детали помещения со скана: " + features.joined(separator: "; ") + ".")
        }
        return lines
    }
}

// MARK: - Мебель голосом: куда сдвинуть («влево на полметра», «к окну», «к дивану», «в угол»)

extension AssistantPlanVoice {
    /// Направление из слова при взгляде `forward` (единичный вектор «вперёд» в тех же координатах).
    static func direction(_ word: String, forward: PlanPoint) -> PlanPoint? {
        let w = word.lowercased()
        func has(_ parts: [String]) -> Bool { parts.contains { w.contains($0) } }
        let right = PlanPoint(x: -forward.y, y: forward.x)
        if has(["left", "лев", "налево"]) { return right * -1 }
        if has(["right", "прав", "направо"]) { return right }
        if has(["forward", "вперед", "вперёд", "дальше", "от себя", "up", "вверх"]) { return forward }
        if has(["back", "назад", "ближе", "к себе", "down", "вниз"]) { return forward * -1 }
        return nil
    }

    /// Новое место центра предмета `index` (координаты комнаты): к ориентиру (`toward`, или direction = center/wall) — не дальше
    /// него на `meters`, иначе по направлению `unit(direction)` на `meters` (по умолчанию 0,5 м). nil — не понятно куда.
    static func target(_ index: Int, items: [DesignFurniture], plan: FloorPlan, direction: String?, meters: Double?, toward: String?,
                       unit: (String) -> PlanPoint?) -> PlanPoint? {
        guard items.indices.contains(index) else { return nil }
        let item = items[index]
        let here = PlanPoint(x: item.x, y: item.y)
        let step = meters.flatMap { $0.isFinite && abs($0) > 0.001 ? min(10, abs($0)) : nil }
        let dir = (direction ?? "").lowercased()
        let anchorWord = toward ?? (["center", "wall", "центр", "в центр", "стена", "к стене"].contains(dir) ? dir : nil)
        if let anchorWord, !anchorWord.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let point = anchor(anchorWord, item: index, items: items, plan: plan) else { return nil }
            guard let step else { return point }
            let delta = point - here, length = delta.length
            guard length > 0.01 else { return point }
            return length <= step ? point : here + delta * (step / length)
        }
        guard let vector = unit(dir) else { return nil }
        let sign: Double = (meters ?? 1) < 0 ? -1 : 1
        return here + vector * (sign * (step ?? 0.5))
    }

    /// Точка у ориентира, куда встанет центр предмета: у окна, у двери (не в проходе), у ближней стены, в углу, по центру,
    /// рядом с другим предметом (по названию).
    static func anchor(_ word: String, item index: Int, items: [DesignFurniture], plan: FloorPlan) -> PlanPoint? {
        let walls = PlanWalls.numbered(plan)
        let item = items[index]
        let here = PlanPoint(x: item.x, y: item.y)
        let w = word.lowercased()
        func has(_ parts: [String]) -> Bool { parts.contains { w.contains($0) } }
        let b = plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        let half = item.depth / 2 + LayoutRules.wallGap
        func nearest(_ list: [(WallSide, WallSide.Opening)]) -> (WallSide, WallSide.Opening)? {
            list.min { $0.0.point($0.1.middle).distance(to: here) < $1.0.point($1.1.middle).distance(to: here) }
        }
        if has(["окн", "window"]) {
            guard let (side, window) = nearest(walls.flatMap { side in side.windows.map { (side, $0) } }) else { return nil }
            return side.point(window.middle, offset: half + 0.05)
        }
        if has(["двер", "door", "вход", "проем", "проём"]) {
            guard let (side, door) = nearest(walls.flatMap { side in side.doors.map { (side, $0) } }) else { return nil }
            let after = door.to + item.width / 2 + 0.15, before = door.from - item.width / 2 - 0.15
            let along = after + item.width / 2 <= side.length ? after : max(item.width / 2, before)
            return side.point(min(side.length - item.width / 2, along), offset: half + 0.05)
        }
        if has(["стен", "wall"]) {
            guard let side = walls.min(by: { abs($0.project(here).offset) < abs($1.project(here).offset) }) else { return nil }
            let along = min(max(side.project(here).along, item.width / 2), max(item.width / 2, side.length - item.width / 2))
            return side.point(along, offset: half)
        }
        if has(["угол", "угл", "corner"]) {
            guard let corner = plan.floorPolygon.min(by: { $0.distance(to: here) < $1.distance(to: here) }) else { return nil }
            let inward = middle - corner
            guard inward.length > 0.01 else { return middle }
            let reach = hypot(item.width, item.depth) / 2 + 0.05
            return corner + inward * (min(reach, inward.length) / inward.length)
        }
        if has(["центр", "середин", "center", "middle"]) { return middle }
        var others = items
        others.remove(at: index)
        guard let found = FurnitureEditor.match(word, in: others) else { return nil }
        let other = others[found]
        let there = PlanPoint(x: other.x, y: other.y)
        var away = here - there
        if away.length < 0.01 { away = middle - there }
        if away.length < 0.01 { away = PlanPoint(x: 1, y: 0) }
        let gap = max(other.width, other.depth) / 2 + max(item.width, item.depth) / 2 + 0.1
        return there + away * (gap / away.length)
    }

    /// Предмет на новом месте: у стены прилипает к ней (как пальцем); за контур комнаты не уходит — шаг укорачивается; nil — некуда.
    static func moved(_ item: DesignFurniture, to target: PlanPoint, plan: FloorPlan, snap: Bool) -> DesignFurniture? {
        let walls = PlanWalls.numbered(plan)
        let here = PlanPoint(x: item.x, y: item.y)
        for fraction in [1.0, 0.75, 0.5, 0.25] {
            let moved = FurnitureEditor.move(item, to: here + (target - here) * fraction, walls: walls, snap: snap)
            if plan.contains(PlanPoint(x: moved.x, y: moved.y)) { return moved }
        }
        return nil
    }
}

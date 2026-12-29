import Foundation

// MARK: - Комната по фото: размеры, окна и двери, которые назвал ИИ и проверил человек, становятся планом со стенами и
// проёмами — краска, обои и смета считаются уже без окон. Пришли из «Дизайна по фото» или «Примерки отделки» — у комнаты
// сразу есть вариант в том же виде, и его смета. Хранение и запрос — SavedResults.swift, SavedResults+App.swift.
// Расчёт без экрана — Tests/PhotoRoom.

extension RoomSizesRecord {
    private func metres(_ text: String) -> Double { CalculationEngine.parse(text) ?? 0 }

    /// Длины стен по кругу: А и В — длина комнаты, Б и Г — ширина.
    private var sides: [Double] {
        let a = metres(length), b = metres(width)
        return [a, b, a, b]
    }

    /// Цифры складываются в комнату; нет — у кнопки причина: «Проверьте цифры: …».
    var isRoom: Bool {
        let high = metres(height)
        return high >= 1.8 && high <= 8 && MaketRoomShape.rect.polygon([metres(length), metres(width)]) != nil
    }

    /// Окна и двери для чертежа и редактора (`MaketOpeningEditor`): как увидел ИИ, а поправил человек — как поправил.
    var drafts: [MaketOpeningDraft] {
        get {
            guard let openings else { return reading.map(seen) ?? [] }
            return openings.map {
                MaketOpeningDraft(id: $0.id, kind: PlanSegment.Kind(rawValue: $0.kind.rawValue) ?? .opening, wall: $0.wall, offset: $0.offset,
                                  width: $0.width, height: $0.height, sill: $0.sill)
            }
        }
        set {
            openings = newValue.map {
                PlacedOpening(id: $0.id, kind: SeenOpening.Kind(rawValue: $0.kind.rawValue) ?? .opening, wall: $0.wall, offset: $0.offset,
                              width: $0.width, height: $0.height, sill: $0.sill)
            }
        }
    }

    /// Комната со стенами, окнами и дверями; nil — `isRoom` скажет, что не так.
    func plan() -> FloorPlan? {
        guard isRoom else { return nil }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return MaketPlanBuilder.build(name: title.isEmpty ? "Комната" : title, shape: .rect, values: [metres(length), metres(width)],
                                      ceiling: metres(height), openings: drafts)
    }

    /// Бесплатный вариант дизайна в том виде, который человек уже выбрал: по нему сразу есть сумма. nil — вида не выбирали.
    func proposal(for plan: FloorPlan) -> DesignProposal? {
        guard let wish, !wish.isEmpty else { return nil }
        return wish.design(for: plan, purpose: name)
    }

    // MARK: Насколько верить размерам

    enum Side: String, CaseIterable, Identifiable {
        case length, width, height
        var id: String { rawValue }
        /// Русский ключ.
        var title: String { self == .length ? "Длина" : self == .width ? "Ширина" : "Высота" }
        /// Какой бывает у комнаты, м.
        var range: ClosedRange<Double> { self == .height ? 1.8...8 : 0.8...50 }
    }

    func text(_ side: Side) -> String { side == .length ? length : side == .width ? width : height }
    func metres(_ side: Side) -> Double { metres(text(side)) }

    private mutating func set(_ side: Side, _ value: Double) {
        let text = CalculationEngine.inputText((value * 100).rounded() / 100)
        switch side {
        case .length: length = text
        case .width: width = text
        case .height: height = text
        }
    }

    func isChecked(_ side: Side) -> Bool { checked.contains(side.rawValue) }

    /// На сколько мог ошибиться снимок, м: что честно сказал ИИ, а промолчал — по его уверенности. Масштаб поправили по измеренной
    /// стороне или по мерке — остальные стали вдвое точнее. Измеренное самим человеком не ошибается.
    func spread(_ side: Side) -> Double {
        guard !isChecked(side) else { return 0 }
        let value = metres(side)
        let index = side == .length ? 0 : side == .width ? 1 : 2
        let word = (reading?.confidence ?? "").lowercased()
        let share = word.hasPrefix("выс") ? 0.05 : word.hasPrefix("низ") ? 0.12 : 0.08
        var out = reading?.spread?[index] ?? value * share
        // Ноль и доли сантиметра по фото не бывают, что бы ИИ ни ответил.
        out = max(out, value * 0.015)
        if tape != nil || yardSize != nil { out /= 2 }
        return out
    }

    /// Точнее 3 % — можно строить план; грубее — проверить рулеткой.
    func isSure(_ side: Side) -> Bool { metres(side) > 0 && spread(side) <= metres(side) * 0.03 + 1e-9 }

    /// Что измерить в первую очередь: самый ненадёжный размер. nil — всё достаточно точно.
    var weakest: Side? {
        Side.allCases.filter { metres($0) > 0 && !isSure($0) }.max { spread($0) / metres($0) < spread($1) / metres($1) }
    }

    /// Измерили рулеткой. Снимок ошибается масштабом — сразу во всём, поэтому первая измеренная сторона поправляет и остальные (пока она
    /// одна, исправленная опечатка поправит их заново); дальше каждая — только себя. Разошлось больше чем на треть — это ошибка не
    /// масштаба: меняем одну сторону, масштаб ждёт следующей. false — такого размера у комнаты не бывает.
    @discardableResult mutating func measured(_ side: Side, _ value: Double) -> Bool {
        guard side.range.contains(value) else { return false }
        if tape == nil || checked == [side.rawValue] {
            // Сторона по снимку — такой она была бы без рулетки.
            let seen = (side == .length ? reading?.length : side == .width ? reading?.width : reading?.height) ?? 0
            let shot = (isChecked(side) ? seen * scale : metres(side)) / (tape ?? 1), want = shot > 0 ? value / shot : 0
            let next = (0.7...1.4).contains(want) ? want : nil
            if next != nil || tape != nil { rescale((next ?? 1) / (tape ?? 1), except: side) }
            tape = next
        }
        set(side, value)
        if !isChecked(side) { checked.append(side.rawValue) }
        return true
    }

    /// «У меня дверь 2,10»: мерка другого размера — всё, что по ней мерили, меняется вместе с ней. Масштаб уже поправила рулетка —
    /// второй раз его не трогаем. false — такой мерки не бывает.
    @discardableResult mutating func measuredYard(_ value: Double) -> Bool {
        guard let yard = reading?.yard, (0.05...4).contains(value) else { return false }
        if tape == nil {
            let factor = value / (yardSize ?? yard.metres)
            guard (0.2...5).contains(factor) else { return false }
            rescale(factor, except: nil)
        }
        yardSize = value
        return true
    }

    private mutating func rescale(_ factor: Double, except own: Side?) {
        for side in Side.allCases where side != own && !isChecked(side) && metres(side) > 0 { set(side, metres(side) * factor) }
        if let placed = openings {
            openings = placed.map { item in
                var out = item
                (out.offset, out.width, out.height, out.sill) = (item.offset * factor, item.width * factor, item.height * factor, item.sill * factor)
                return out
            }
        } else {
            let seen = reading?.openings
            reading?.openings = seen?.map { item in
                var out = item
                (out.offset, out.width, out.height, out.sill) = (item.offset.map { $0 * factor }, item.width.map { $0 * factor }, item.height.map { $0 * factor }, item.sill.map { $0 * factor })
                return out
            }
        }
        scale *= factor
    }

    // MARK: Размеры на снимке

    /// Число у линии снимка: стороны — какие сейчас в полях, остальное — с поправкой масштаба.
    func value(_ mark: SizeMark) -> Double {
        switch mark.what {
        case .length: return metres(.length)
        case .width: return metres(.width)
        case .height: return metres(.height)
        case .window, .door, .other: return mark.metres * scale
        }
    }

    /// Сторона, которой верить так же, как этой линии; окну и двери — как самой ненадёжной стороне.
    func isSure(_ mark: SizeMark) -> Bool {
        switch mark.what {
        case .length: return isSure(.length)
        case .width: return isSure(.width)
        case .height: return isSure(.height)
        case .window, .door, .other: return weakest == nil
        }
    }

    /// Линии этого снимка; длину и ширину без числа не показываем.
    func marks(photo: Int) -> [SizeMark] { (reading?.marks ?? []).prefix(8).filter { $0.photo == photo && value($0) > 0.05 } }

    // MARK: Проёмы, которые увидел ИИ

    /// Стена комнаты: вход на короткой стене — это Г, на длинной — В; дальше — как стоят в дверях лицом в комнату.
    private static func wall(_ wall: SeenOpening.Wall, long: Bool) -> Int {
        switch wall {
        case .entrance: return long ? 2 : 3
        case .opposite: return long ? 0 : 1
        case .left: return long ? 3 : 0
        case .right: return long ? 1 : 2
        }
    }

    private func seen(_ reading: PhotoRoomReading) -> [MaketOpeningDraft] {
        let long = reading.entranceOnLong ?? false, sides = sides
        var walls: [[SeenOpening]] = [[], [], [], []]
        for item in reading.openings ?? [] { walls[Self.wall(item.wall, long: long)].append(item) }
        /// Сосчитал, а где стоит — не сказал: по очереди на стены, где ещё есть место.
        func add(_ item: SeenOpening, _ count: Int, _ order: [SeenOpening.Wall], room: Double) {
            let places = order.map { Self.wall($0, long: long) }
            for _ in 0..<max(0, count) {
                let free = places.first { place -> Bool in
                    let needed: Double = Double(walls[place].count + 1) * room + 0.1
                    return needed <= sides[place]
                }
                walls[free ?? places[0]].append(item)
            }
        }
        let windows = walls.joined().filter { $0.kind == .window }.count, doors = walls.joined().count - windows
        // Комнаты без входа не бывает: дверь осталась за спиной у того, кто снимал.
        add(SeenOpening(.door, .entrance), min(6, max(1, reading.doors ?? 1)) - doors, [.entrance, .left, .right, .opposite], room: 0.9)
        add(SeenOpening(.window, .opposite), min(12, reading.windows ?? 0) - windows, [.opposite, .left, .right], room: 0.7)
        var out: [MaketOpeningDraft] = []
        for (index, items) in walls.enumerated() {
            for var draft in Self.place(items, wall: index, length: sides[index]) {
                draft.id = Self.number(id, out.count)
                out.append(draft)
            }
        }
        return out
    }

    /// Проёмы одной стены: где сказал ИИ; не сказал или не сходится — ровно по стене, слева направо.
    private static func place(_ items: [SeenOpening], wall: Int, length: Double) -> [MaketOpeningDraft] {
        guard length >= 0.6 else { return [] }
        var drafts = items.sorted { ($0.offset ?? length) < ($1.offset ?? length) }.map { item -> MaketOpeningDraft in
            var draft: MaketOpeningDraft = item.kind == .window ? .window(wall: wall, length: length) : .door(wall: wall, length: length)
            if item.kind == .opening { draft.kind = .opening }
            draft.width = min(item.width ?? draft.width, length - 0.1)
            draft.height = item.height ?? draft.height
            if item.kind == .window { draft.sill = item.sill ?? draft.sill }
            draft.offset = min(max(0.05, item.offset ?? draft.offset), length - draft.width - 0.05)
            return draft
        }
        let ends = zip(drafts, drafts.dropFirst()).allSatisfy { $0.offset + $0.width <= $1.offset }
        guard drafts.count > 1, !ends || items.contains(where: { $0.offset == nil }) else { return drafts }
        let count = Double(drafts.count + 1), wide: Double = drafts.reduce(0) { $0 + $1.width }
        let scale: Double = min(1, (length - 0.1 * count) / wide)
        let gap: Double = (length - wide * scale) / count
        var place = gap
        for index in drafts.indices {
            drafts[index].width *= scale
            drafts[index].offset = place
            place += drafts[index].width + gap
        }
        return drafts
    }

    /// Номер проёма не меняется от показа к показу: по нему его и правят.
    private static func number(_ record: UUID, _ index: Int) -> UUID {
        var bytes = record.uuid
        bytes.15 = bytes.15 &+ UInt8(truncatingIfNeeded: index + 1)
        return UUID(uuid: bytes)
    }
}

// MARK: - Выбранный вид — в комнату

extension RoomWish {
    /// Комната в этом виде: отделка из примерки ложится в выбранный вариант, стиль — новым вариантом. nil — комната уже такая.
    func wear(_ plan: FloorPlan) -> FloorPlan? {
        guard !isEmpty else { return nil }
        var room = plan
        if style.isEmpty, var chosen = room.chosenProposal {
            dress(&chosen)
            chosen.editedAt = Date()
            room.proposals[room.proposals.count - 1] = chosen
        } else if let made = design(for: plan) {
            room.proposals.append(made)
        }
        func look(_ design: DesignProposal?) -> [String] {
            design.map { [style.isEmpty ? "" : $0.style, $0.walls.material, $0.walls.color, $0.walls.pattern, $0.floor.material, $0.floor.pattern, $0.ceiling.color] } ?? []
        }
        return look(room.chosenProposal) == look(plan.chosenProposal) ? nil : room
    }

    /// Бесплатный вариант встроенного дизайнера в этом виде.
    func design(for plan: FloorPlan, purpose: String = "") -> DesignProposal? {
        guard var made = OfflineDesigner.propose(plan: plan, style: style.isEmpty ? "Современный" : style, purpose: purpose, wishes: wishes) else { return nil }
        if let known = DesignStyle.all.first(where: { $0.title == style }) {
            made.palette = known.palette
            if let wall = known.palette.first { made.walls.color = wall }
            if known.palette.count > 1 { made.floor.color = known.palette[1] }
            made.renderPromptEnglish = known.english
        }
        dress(&made)
        return made
    }

    /// Стены, пол и потолок варианта — такие: название, цвет, рисунок для сметы и 3D, описание для картинок ИИ.
    private func dress(_ design: inout DesignProposal) {
        // Чего человек не назвал — из каталога, а нет и там — как было.
        func put(_ path: WritableKeyPath<DesignProposal, DesignFinish>, _ place: String, _ name: String, _ color: String = "", pattern: String = "", english: String? = nil) {
            let old = design[keyPath: path], known = pattern.isEmpty ? nil : Self.known(pattern, floor: place == "Пол")
            var finish = DesignFinish()
            finish.material = name.isEmpty ? known?.name ?? old.material : name
            finish.color = color.isEmpty ? known?.hex ?? old.color : color
            finish.english = english ?? known?.english ?? old.english
            finish.pattern = pattern
            design[keyPath: path] = finish
            for index in design.materials.indices where design.materials[index].where == place { design.materials[index].name = finish.material }
        }
        if !wallPattern.isEmpty {
            put(\.walls, "Стены", wall, wallColor, pattern: wallPattern)
        } else if !wall.isEmpty {
            put(\.walls, "Стены", "Краска: " + wall.lowercased(), wallColor, english: "smooth matte painted walls, colour " + wallColor)
        }
        if !floor.isEmpty || !floorPattern.isEmpty { put(\.floor, "Пол", floor, pattern: floorPattern) }
        if !ceiling.isEmpty { put(\.ceiling, "Потолок", "Потолок: " + ceiling, ceilingColor, english: "smooth matte ceiling in \(ceilingColor) colour") }
    }

    /// Отделка из каталога или из «Моих материалов».
    private static func known(_ pattern: String, floor: Bool) -> (name: String, hex: String, english: String)? {
        #if canImport(UIKit)
        guard floor else { return WallFinishCatalog.finish(pattern).map { ($0.name, $0.hex, $0.english) } }
        if let own = UserMaterialFiles.material(pattern) { return (own.name, UserMaterialFiles.averageHex(pattern), "custom floor finish from a product photo (\(own.sizeText))") }
        guard let item = FinishCatalog.floors.first(where: { $0.id == pattern }), let look = FinishNames.floors[pattern] else { return nil }
        return (item.name, look.hex, look.english)
        #else
        return nil
        #endif
    }
}

#if canImport(UIKit)
extension PhotoSizes {
    /// «Создать комнату»: план с окнами и дверями — в открытый объект, картинка «после» и вариант дизайна — к нему; запись
    /// размеров своё отработала. Дальше — `.room(id, .estimate)`, а вида не выбирали — `.room(id)`. nil — цифры не складываются
    /// в комнату.
    @discardableResult
    func makeRoom(_ id: UUID, store: AppStore) -> FloorPlan? {
        guard let record = record(id), var plan = record.plan() else { return nil }
        if let made = record.proposal(for: plan) { plan.proposals = [made] }
        if let after = record.after.flatMap({ SavedResults.image($0, .sizes, id) }) {
            RoomLookStore.save(after, for: plan.id)
            if let before = record.photos.first.flatMap({ SavedResults.image($0, .sizes, id) }) { RoomLookStore.saveBase(before, for: plan.id) }
        }
        // Размеры — оценка по фото: комната ждёт проверки рулеткой.
        plan = plan.measured(.photo)
        // Длину или ширину человек измерил сам: эти стены уже сверены.
        for (side, wall) in [(RoomSizesRecord.Side.length, 0), (.width, 1)] where record.isChecked(side) {
            plan.measure?.checks.append(RoomMeasure.Check(wall: wall, length: record.metres(side), date: Date()))
        }
        store.floorPlans.append(plan)
        store.track("photo_room_created")
        finish(id)
        Haptics.success()
        return plan
    }
}
#endif

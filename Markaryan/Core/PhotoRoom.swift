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
        let style = DesignStyle.all.first { $0.title == wish.style }
        let named = wish.style.isEmpty ? "Современный" : wish.style
        guard var made = OfflineDesigner.propose(plan: plan, style: named, purpose: name, wishes: wish.wishes) else { return nil }
        if let style {
            made.palette = style.palette
            if let wall = style.palette.first { made.walls.color = wall }
            if style.palette.count > 1 { made.floor.color = style.palette[1] }
            made.renderPromptEnglish = style.english
        }
        func rename(_ place: String, _ title: String) {
            for index in made.materials.indices where made.materials[index].where == place { made.materials[index].name = title }
        }
        if !wish.wall.isEmpty {
            let paint = "Краска: " + wish.wall.lowercased()
            made.walls = DesignFinish()
            made.walls.material = paint
            made.walls.color = wish.wallColor
            made.walls.english = "smooth matte painted walls, colour " + wish.wallColor
            rename("Стены", paint)
        }
        if !wish.floor.isEmpty {
            made.floor.material = wish.floor
            made.floor.details = ""
            rename("Пол", wish.floor)
        }
        return made
    }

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

#if canImport(UIKit)
extension PhotoSizes {
    /// «Создать комнату»: план с окнами и дверями — в открытый объект, картинка «после» и вариант дизайна — к нему; запись
    /// размеров своё отработала. Дальше — `.room(id, .estimate)`, а вида не выбирали — `.room(id)`. nil — цифры не складываются
    /// в комнату.
    @discardableResult
    func makeRoom(_ id: UUID, store: AppStore) -> FloorPlan? {
        guard let record = record(id), var plan = record.plan() else { return nil }
        if let made = record.proposal(for: plan) { plan.proposals = [made] }
        // Размеры — оценка по фото: в «Обмере» комната ждёт проверки рулеткой.
        MaketMeasureLog.set(.photo, for: plan.id)
        if let after = record.after.flatMap({ SavedResults.image($0, .sizes, id) }) {
            RoomLookStore.save(after, for: plan.id)
            if let before = record.photos.first.flatMap({ SavedResults.image($0, .sizes, id) }) { RoomLookStore.saveBase(before, for: plan.id) }
        }
        store.floorPlans.append(plan)
        store.track("photo_room_created")
        finish(id)
        Haptics.success()
        return plan
    }
}
#endif

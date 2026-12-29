import SwiftUI

// MARK: - После обмера: проверка комнаты и «Переснять»
// Комната обмерена (углами пола, сканом, рисунком) — до её страницы один короткий шаг: что за комната, длины стен, окна и двери.
// «Сохранить комнату» — единственная жёлтая кнопка; дальше каркас открывает страницу комнаты, а там уже следующий шаг.

/// «Переснять»: какую комнату снимаем заново. Страница комнаты зовёт `RoomRetaking.shared.start(id)`, съёмка забирает номер
/// и в конце спрашивает, заменить размеры или это новая комната.
@MainActor final class RoomRetaking {
    static let shared = RoomRetaking()
    private static let key = "room.retaking"
    /// На диске: за доступом к камере уходят в «Настройки», и iOS закрывает приложение — просьба не должна забыться.
    private var asked: (room: UUID, at: Date, model: Bool)? {
        get {
            guard let saved = UserDefaults.standard.dictionary(forKey: Self.key), let room = (saved["room"] as? String).flatMap(UUID.init(uuidString:)),
                  let time = saved["time"] as? Double else { return nil }
            return (room, Date(timeIntervalSince1970: time), saved["model"] as? Bool ?? false)
        }
        set {
            guard let newValue else { UserDefaults.standard.removeObject(forKey: Self.key); return }
            let saved: [String: Any] = ["room": newValue.room.uuidString, "time": newValue.at.timeIntervalSince1970, "model": newValue.model]
            UserDefaults.standard.set(saved, forKey: Self.key)
        }
    }

    /// Открыть съёмку этой комнаты. `model` — сразу «План + 3D как есть» (3D‑модель не сохранилась).
    func start(_ room: UUID, model: Bool = false) {
        asked = (room, Date(), model)
        AppNavigator.shared.open(.scanRoom)
    }

    /// Просьба живёт 15 минут: столько же ждём возврата из «Настроек» с доступом к камере.
    func take() -> UUID? {
        guard let asked, Date().timeIntervalSince(asked.at) < ReturnPlace.lifetime else { return nil }
        return asked.room
    }

    /// Съёмку закрыли или выбрали другой способ — следующая комната новая.
    func stop() { asked = nil }

    /// Размеры прежней комнаты — по новой съёмке. Имя, дизайн, фото и записи остаются; «Отменить» возвращает прежние размеры.
    static func replace(_ room: UUID, with scan: FloorPlan, in store: AppStore) -> Bool {
        guard let before = store.floorPlans.first(where: { $0.id == room }) else { return false }
        store.savePlan(scan)
        guard store.retakeRoom(room, with: scan.id) else { return false }
        UndoCenter.shared.offer(String(format: "Размеры «%@» обновлены".tr, before.name.tr)) { [weak store] in
            store?.undoRetake(room)
        }
        store.track("room_retaken")
        return true
    }
}

extension AppStore {
    /// Способ обмера из настроек телефона (прежние версии) — в сами планы: так он уходит в копию и ко второму участнику.
    func adoptMeasureMethods() {
        let waiting = floorPlans.filter { $0.measure == nil && MaketMeasureLog.saved($0.id) != nil }
        guard !waiting.isEmpty else { return }
        let ids = Set(waiting.map(\.id))
        floorPlans = floorPlans.map { plan in
            guard ids.contains(plan.id), let method = MaketMeasureLog.saved(plan.id) else { return plan }
            return plan.measured(method)
        }
    }
}

/// Вопрос в конце пересъёмки: заменить размеры прежней комнаты или это новая.
struct RetakeQuestion: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var scan: FloorPlan?
    let room: UUID?
    let replace: (FloorPlan) -> Void
    let keep: (FloorPlan) -> Void

    private var old: FloorPlan? { store.floorPlans.first { $0.id == room } }

    func body(content: Content) -> some View {
        content.confirmationDialog(String(format: "Заменить размеры «%@»?".tr, old?.name.tr ?? ""),
                                   isPresented: Binding(get: { scan != nil }, set: { if !$0 { scan = nil } }), titleVisibility: .visible, presenting: scan) { plan in
            Button("Заменить размеры") { replace(plan) }
            Button("Это новая комната") { keep(plan) }
            Button("Вернуться", role: .cancel) {}
        } message: { plan in
            Text(String(format: "Было %@, стало %@. Дизайн, фото, задачи и замечания останутся.".tr, Units.area(old?.area ?? 0), Units.area(plan.area)))
        }
    }
}

/// Проверка комнаты перед сохранением. `back` возвращает к съёмке, `done` получает номер готовой комнаты.
struct RoomFinishView: View {
    @EnvironmentObject private var store: AppStore
    @State private var plan: FloorPlan
    let retaking: UUID?
    let back: () -> Void
    /// Открыли или свернули приложение: комната с правками — в черновик.
    let keepDraft: (FloorPlan) -> Void
    let done: (UUID) -> Void
    @Environment(\.scenePhase) private var phase

    @State private var name: String
    @State private var editing: MaketOpeningDraft?
    @State private var askDoor = false
    @State private var asked: FloorPlan?
    @State private var note: String?
    /// Комната уже сохранена, экран закрывается: второе касание кнопки второй комнаты не заведёт.
    @State private var saved = false

    init(plan: FloorPlan, retaking: UUID?, back: @escaping () -> Void, keepDraft: @escaping (FloorPlan) -> Void = { _ in }, done: @escaping (UUID) -> Void) {
        _plan = State(initialValue: plan)
        _name = State(initialValue: plan.name)
        self.retaking = retaking
        self.back = back
        self.keepDraft = keepDraft
        self.done = done
    }

    private var old: FloorPlan? { retaking.flatMap { id in store.floorPlans.first { $0.id == id } } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if old == nil {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader("Что за комната?")
                        RoomNamePicker(name: $name, kind: store.objectKind)
                    }
                }
                RoomSizesCard(plan: $plan, note: $note)
                RoomOpeningsCard(plan: $plan)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Проверьте комнату".tr, subtitle: old.map { String(format: "снимаем заново: %@".tr, $0.name.tr) } ?? "остался один шаг".tr,
                        trailingCaption: "Углы", trailingAction: back, back: back) { EmptyView() }
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { PrimaryButton(title: old == nil ? "Сохранить комнату" : "Обновить размеры", icon: "checkmark") { save() } }
        .hidesAssistantOrb()
        .onAppear { draft() }
        .onChange(of: phase) { _, now in if now == .background { draft() } }
        .confirmationDialog("В комнате нет двери. Добавить?", isPresented: $askDoor, titleVisibility: .visible) {
            Button("Добавить дверь") { addDoor() }
            Button("Сохранить без двери") { commit() }
            Button("Вернуться", role: .cancel) {}
        } message: {
            Text("Без двери не посчитать плинтус и не построить прогулку. Добавить можно и потом.")
        }
        .modifier(RetakeQuestion(scan: $asked, room: retaking, replace: replace, keep: keep))
        .sheet(item: $editing) { draft in
            MaketOpeningEditor(draft: draft, sides: MaketPlanBuilder.sides(plan), ceiling: plan.ceilingHeight, isNew: true,
                               save: { added in plan = MaketPlanBuilder.replacingOpenings(plan, with: MaketPlanBuilder.drafts(plan) + [added]) }, delete: { _ in })
        }
    }

    private func draft() {
        guard !saved else { return }
        var now = plan
        now.name = name
        keepDraft(now)
    }

    private func save() {
        guard !saved else { return }
        if plan.doors.isEmpty { askDoor = true } else { commit() }
    }

    private func commit() {
        var ready = plan
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        ready.name = MeasuredRoomNames.unique(clean.isEmpty ? "Комната".tr : clean, among: store.floorPlans.map(\.name))
        plan = ready
        if old != nil {
            // Вопрос — после того как закроется предыдущий.
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(300)); asked = ready }
        } else {
            keep(ready)
        }
    }

    private func replace(_ ready: FloorPlan) {
        guard let retaking, RoomRetaking.replace(retaking, with: ready, in: store) else { keep(ready); return }
        saved = true
        Haptics.success()
        done(retaking)
    }

    private func keep(_ ready: FloorPlan) {
        guard !saved else { return }
        saved = true
        store.savePlan(ready)
        Haptics.success()
        done(ready.id)
    }

    private func addDoor() {
        let sides = MaketPlanBuilder.sides(plan)
        guard let last = sides.last else { return }
        let draft = MaketOpeningDraft.door(wall: sides.count - 1, length: last.a.distance(to: last.b))
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(300)); editing = draft }
    }
}

// MARK: - Размеры и сверка рулеткой

/// Чертёж с длинами стен, площадь, потолок и сверка рулеткой. Касание стены — вписать её длину. Готовая деталь: проверка
/// после обмера и страница комнаты.
struct RoomSizesCard: View {
    @Binding var plan: FloorPlan
    /// Что получилось после сверки, уже переведено.
    @Binding var note: String?
    private struct Wall: Identifiable { let id: Int }
    @State private var wall: Wall?
    @State private var ceiling = false

    var body: some View {
        let report = MeasureReport(plan)
        VStack(alignment: .leading, spacing: 12) {
            MaketPlanDrawing(polygon: plan.outline, openings: plan.segments.filter { $0.kind != .wall }, highlight: wall?.id,
                             partitions: plan.partitions, columns: plan.columns, checked: report.checked,
                             title: Units.area(plan.area, digits: 1)) { wall = Wall(id: $0) }
                .frame(height: 300)
                .softCard()
            Text("Нажмите на стену, чтобы исправить длину").captionStyle()
            HStack(spacing: 10) {
                fact(Units.area(plan.area, digits: 1), "площадь")
                Button { Haptics.tap(); ceiling = true } label: {
                    fact((plan.measure?.ceilingGuessed == true ? "≈ " : "") + Units.length(plan.ceilingHeight), plan.measure?.ceilingGuessed == true ? "потолок, не меряли" : "потолок", pencil: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityHint(Text("Вписать высоту"))
            }
            RoomTapeRow(report: report, note: note) { wall = Wall(id: $0) }
        }
        .sheet(item: $wall) { item in
            MaketNumberSheet(title: MaketWalls.title(item.id), hint: "длина по рулетке, от угла до угла", initial: length(item.id)) { check(item.id, $0) }
        }
        .sheet(isPresented: $ceiling) {
            MaketNumberSheet(title: "Потолок".tr, hint: "от пола до потолка", initial: plan.ceilingHeight) { value in
                guard let updated = MaketWallEdit.setCeiling(plan, to: value) else { return false }
                plan = updated
                return true
            }
        }
    }

    private func length(_ index: Int) -> Double {
        let sides = MaketPlanBuilder.sides(plan)
        return sides.indices.contains(index) ? sides[index].a.distance(to: sides[index].b) : 0
    }

    private func check(_ index: Int, _ value: Double) -> Bool {
        guard let result = MaketTape.check(plan, wall: index, length: value) else { return false }
        plan = result.plan
        note = MeasureWords.outcome(result.outcome, wall: index)
        UIAccessibility.post(notification: .announcement, argument: note)
        return true
    }

    private func fact(_ value: String, _ caption: String, pencil: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).maketFont(23, .semibold, relativeTo: .title2, digits: true).tracking(-0.6).foregroundStyle(Theme.ink)
                Text(caption.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.65)
            Spacer(minLength: 0)
            if pencil { Image(systemName: "pencil").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityHidden(true) }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .softCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Точность обмера одной строкой и что сверить дальше.
struct RoomTapeRow: View {
    let report: MeasureReport
    var note: String? = nil
    let check: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Способ неизвестен и ничего не сверяли — просьба уже стоит первой строкой, второй раз её не пишем.
    private var hint: String? {
        let asked = note == nil && report.method == nil && report.checked.isEmpty
        return asked ? nil : MeasureWords.hint(report)
    }

    var body: some View {
        // С крупным шрифтом «Сверить» — под словами: рядом им оставалась узкая колонка.
        let large = typeSize > .xLarge
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                Image(systemName: report.isVerified ? "checkmark.seal.fill" : "ruler").font(.title3.weight(.semibold))
                    .foregroundStyle(report.isVerified ? Theme.success : Theme.accentDeep)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note ?? MeasureWords.lead(report)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if let hint { Text(hint).font(.subheadline).foregroundStyle(Theme.inkSecondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let next = report.next, MeasureWords.hint(report) != nil {
                Button("Сверить") { check(next) }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet).fixedSize()
                    .padding(.leading, large ? 34 : 0)
            }
        }
        .padding(14)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

/// Слова об обмере — одни на экранах, в списках и на листах мастеру. Всё уже переведено.
enum MeasureWords {
    /// «Скан, ±2–3 см», «Сверено рулеткой: стена А ✓».
    static func title(_ report: MeasureReport) -> String {
        if report.isVerified { return String(format: "Сверено рулеткой: %@".tr, report.checked.map(MaketWalls.title).joined(separator: ", ")) }
        guard let method = report.method else { return "Рулеткой ещё не сверяли".tr }
        let word = method.title.tr
        guard method != .manual else { return "Размеры — по рулетке".tr }
        return String(format: "Обмер: %@, %@".tr, word, method.tolerance.tr)
    }

    /// Первая строка у комнаты: как мерили, а способ не записан — сразу что сделать.
    static func lead(_ report: MeasureReport) -> String {
        guard report.method == nil, report.checked.isEmpty else { return title(report) }
        return hint(report) ?? title(report)
    }

    /// Что сделать; nil — делать нечего.
    static func hint(_ report: MeasureReport) -> String? {
        guard let next = report.next, report.method != .manual else { return nil }
        let wall = MaketWalls.letter(next)
        if !report.checked.isEmpty { return String(format: "Сверьте ещё стену %@".tr, wall) }
        return String(format: (report.method?.approximate == true ? "Измерьте рулеткой стену %@ — подгоним весь план" : "Измерьте рулеткой стену %@ — поправим план").tr, wall)
    }

    static func outcome(_ outcome: MaketTape.Outcome, wall: Int) -> String {
        let name = MaketWalls.title(wall)
        switch outcome {
        case .matched: return String(format: "%@ совпала с рулеткой".tr, name)
        case .wall: return String(format: "%@ сверена, размер исправлен".tr, name)
        case .whole: return String(format: "%@ сверена, план подогнан целиком".tr, name)
        }
    }

    /// Строка для списка комнат и чертежа: «скан, ±2–3 см», «по рулетке», «сверено рулеткой».
    static func short(_ plan: FloorPlan) -> String {
        let report = MeasureReport(plan)
        if report.isVerified { return "сверено рулеткой".tr }
        guard let method = report.method else { return "не сверено рулеткой".tr }
        return method == .manual ? method.title.tr : method.title.tr + ", " + method.tolerance.tr
    }

    /// Перед заказом окон и дверей: точности обмера не хватает ни у одного способа.
    static let orderNote = "Перед заказом окон и дверей нужен замер мастера."
}

// MARK: - Окна и двери

/// Окна и двери комнаты: список, правка касанием, «Окно», «Дверь», «Проём».
struct RoomOpeningsCard: View {
    @Binding var plan: FloorPlan
    @State private var editing: MaketOpeningDraft?
    @State private var isNew = false

    var body: some View {
        let drafts = MaketPlanBuilder.drafts(plan)
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Окна и двери")
            if drafts.isEmpty {
                Text(MaketMeasureLog.recorded(plan) == .camera ? "Камера отметила только пол. Добавьте дверь и окна — от них зависят дизайн и материалы."
                                                                : "Добавьте дверь и окна — от них зависят дизайн и материалы.").captionStyle()
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(drafts) { draft in
                Button { isNew = false; editing = draft } label: { MaketOpeningRow(draft: draft) }
                    .buttonStyle(PremiumPressStyle())
            }
            OpeningAddRow { kind in add(kind) }
            if !drafts.isEmpty { Text(MeasureWords.orderNote.tr).captionStyle().fixedSize(horizontal: false, vertical: true) }
        }
        .sheet(item: $editing) { draft in
            MaketOpeningEditor(draft: draft, sides: MaketPlanBuilder.sides(plan), ceiling: plan.ceilingHeight, isNew: isNew,
                               save: { updated in change { list in
                                   if let index = list.firstIndex(where: { $0.id == updated.id }) { list[index] = updated } else { list.append(updated) }
                               } },
                               delete: { id in change { list in list.removeAll { $0.id == id } } })
        }
    }

    private func add(_ kind: PlanSegment.Kind) {
        let sides = MaketPlanBuilder.sides(plan)
        guard !sides.isEmpty else { return }
        // Свободная стена, самая длинная: окно не должно встать на дверь.
        let taken = Set(MaketPlanBuilder.drafts(plan).map(\.wall))
        let length = { (index: Int) -> Double in sides[index].a.distance(to: sides[index].b) }
        let free = sides.indices.filter { !taken.contains($0) }
        guard let wall = (free.isEmpty ? Array(sides.indices) : free).max(by: { length($0) < length($1) }) else { return }
        var draft = kind == .window ? MaketOpeningDraft.window(wall: wall, length: length(wall)) : .door(wall: wall, length: length(wall))
        draft.kind = kind
        isNew = true
        editing = draft
    }

    private func change(_ edit: (inout [MaketOpeningDraft]) -> Void) {
        var list = MaketPlanBuilder.drafts(plan)
        edit(&list)
        plan = MaketPlanBuilder.replacingOpenings(plan, with: list)
        Haptics.success()
    }
}

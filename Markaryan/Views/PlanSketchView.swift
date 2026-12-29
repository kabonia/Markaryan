import SwiftUI
import PhotosUI
import UIKit

// MARK: - «Нарисовать комнату»: комната, квартира или дом — как на бумаге
// Обводите комнату пальцем — стены выпрямляются сами, углы встают ровно; нажимаете на стену — вписываете точный
// размер. Соседние комнаты пристраиваются и примагничиваются через толщину стены, двери между ними ставятся сразу
// в обе. «Готово» — обычные планы (квартира или дом по этажам): правка, дизайн, 3D, прогулка, смета, инженерные сети.
// Логика — Core/PlanSketch.swift; панели и листы — PlanSketchPanels.swift.

enum SketchTool: String, CaseIterable, Identifiable {
    case draw, points, rectangle, openings, move
    var id: String { rawValue }

    var title: String {
        switch self {
        case .draw: return "Пальцем"
        case .points: return "По точкам"
        case .rectangle: return "Прямоугольник"
        case .openings: return "Двери и окна"
        case .move: return "Двигать"
        }
    }

    var icon: String {
        switch self {
        case .draw: return "scribble.variable"
        case .points: return "point.topleft.down.to.point.bottomright.curvepath"
        case .rectangle: return "rectangle.dashed"
        case .openings: return "door.left.hand.open"
        case .move: return "hand.draw"
        }
    }

    /// Три способа рисовать стены — выбор внутри «Стен».
    static let walls: [SketchTool] = [.draw, .points, .rectangle]
    var drawsWalls: Bool { Self.walls.contains(self) }

    var hint: String {
        switch self {
        case .draw: return "Обведите комнату пальцем — стены выпрямятся сами. Линия поперёк комнаты разделит её стеной."
        case .points: return "Ставьте углы по очереди — магнит держит прямые углы. Нажмите на первую точку, чтобы замкнуть."
        case .rectangle: return "Протяните пальцем от угла до угла."
        case .openings: return "Нажмите на стену — там встанет дверь или окно. Между комнатами дверь появится в обеих."
        case .move: return "Перетащите комнату — она примагнитится к соседней через толщину стены."
        }
    }
}

/// Что выбрано на рисунке.
enum SketchSelection: Equatable {
    case room(UUID)
    case wall(room: UUID, segment: UUID)
    case opening(room: UUID, segment: UUID)

    var roomID: UUID {
        switch self {
        case .room(let id): return id
        case .wall(let id, _): return id
        case .opening(let id, _): return id
        }
    }

    var isOpening: Bool {
        if case .opening = self { return true }
        return false
    }

    /// Для панели: новая выбранная стена или дверь — свежие поля.
    var key: String {
        switch self {
        case .room(let id): return "room-\(id)"
        case .wall(let id, let segment): return "wall-\(id)-\(segment)"
        case .opening(let id, let segment): return "opening-\(id)-\(segment)"
        }
    }
}

struct PlanSketchView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("sketch.coachSeen") private var coachSeen = false

    // Черновик читается при появлении экрана, а не в init: ссылка строит экран заранее, и старая копия затёрла бы рисунок.
    @State private var sketch = PlanSketch(name: "Моя квартира".tr, ceilingHeight: PlanSketchView.lastCeiling())
    @State private var loaded = false
    /// Объект, в котором начали рисовать: черновик — его.
    @State private var object = AppStore.looseWorkID
    /// Незамкнутые контуры других этажей (открытого — в `points`).
    @State private var parked: [Int: [PlanPoint]] = [:]
    @State private var confirmContour = false
    @State private var history: [PlanSketch] = []
    @State private var future: [PlanSketch] = []
    /// Правки подряд с одним ключом (набор названия, ползунок) — один шаг отмены.
    @State private var coalesceKey: String?
    @State private var revision = 0
    @State private var saveToken = 0
    @State private var tool: SketchTool = .draw
    @State private var openingKind: PlanSegment.Kind = .door
    @State private var level = 0
    @State private var selection: SketchSelection?

    // Вид: точек экрана на метр и где на экране начало координат.
    @State private var scale: CGFloat = 45
    @State private var offset: CGSize = CGSize(width: 40, height: 160)
    @State private var canvasSize: CGSize = .zero
    @State private var placed = false

    // Ввод пальцем.
    @State private var stroke: [PlanPoint] = []
    @State private var points: [PlanPoint] = []
    /// Сброшенный контур: «Отменить» вернёт его.
    @State private var dropped: [PlanPoint] = []
    @State private var hover: SketchSnap?
    @State private var rectStart: PlanPoint?
    @State private var dragRoom: UUID?
    @State private var dragStart: PlanPoint?
    @State private var dragOriginal: FloorPlan?
    @State private var dragBase: PlanSketch?
    @State private var guides: [SketchGuide] = []
    @State private var calibrating = false
    @State private var calibrationLine: (PlanPoint, PlanPoint)?
    @State private var magnetOn = false

    // Листы и подсказки.
    @State private var toast: String?
    @State private var toastToken = 0
    @State private var showDimensions = false
    @State private var showSettings = false
    /// «Обвести план с фото» прямо с пустого листа.
    @State private var photo: PhotosPickerItem?
    @State private var showGallery = false
    @State private var showCamera = false
    @State private var shot: UIImage?
    @State private var underlayImage: UIImage?
    /// Чья картинка сейчас в `underlayImage` (файл подложки).
    @State private var underlayFile: String?
    @State private var calibrationText = ""
    @State private var askCalibration = false
    @State private var confirmSave = false
    /// Комнаты этажа для живого макета в углу: пересчитываются, только когда рисунок изменился.
    @State private var three: [FloorPlan] = []
    @State private var rise = 1.0
    @State private var showThree = false
    /// «Готово» в 3D: вопрос перед сохранением — когда его окно уже ушло.
    @State private var doneFromThree = false
    /// Кривая линия пальца тает поверх комнаты, которая из неё выпрямилась.
    @State private var ghost: [PlanPoint] = []
    @State private var ghostFades = false
    /// «Комната четыре на пять, окно напротив двери».
    @StateObject private var phrase = PhraseListener()
    @Environment(\.accessibilityReduceMotion) private var still
    /// Сохранено в планы — черновик больше не пишем (иначе уход с экрана вернул бы его).
    @State private var finished = false

    /// Высота потолка, которую вписывали в прошлый раз (как у «Комнаты по размерам»).
    private static func lastCeiling() -> Double {
        let height = UserDefaults.standard.string(forKey: "manualRoom.height").flatMap { CalculationEngine.parse($0) } ?? 2.7
        return (1.8...8).contains(height) ? height : 2.7
    }

    private var roomsOnLevel: [SketchRoom] { sketch.rooms(on: level) }
    private var tolerance: Double { 10 / Double(scale) }
    private var magnet: Double { 18 / Double(scale) }

    var body: some View {
        ZStack {
            canvas
            VStack(spacing: 10) {
                topBar
                if !three.isEmpty, points.isEmpty, stroke.isEmpty { HStack { Spacer(minLength: 0); threeCard } }
                Spacer(minLength: 0)
                bottomArea
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            if phrase.listening {
                listening
            } else if coachSeen, sketch.rooms.isEmpty, sketch.underlay == nil, points.isEmpty, stroke.isEmpty {
                VStack(spacing: 10) { voiceOffer; photoOffer }
            }
            if !coachSeen { SketchCoach { withAnimation(.snappy) { coachSeen = true } }.transition(.opacity) }
        }
        .background { MeshBackground() }
        .pageTitle("Нарисовать комнату")
        .helperScreen("Нарисовать комнату")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { saveDraftNow(); dismiss() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)) }
                    .accessibilityLabel(Text("Закрыть"))
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(history.isEmpty && points.isEmpty && dropped.isEmpty).accessibilityLabel(Text("Отменить"))
                Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(future.isEmpty).accessibilityLabel(Text("Вернуть"))
                Button { finish() } label: { Text("Готово").fontWeight(.bold) }
                    .disabled(sketch.rooms.isEmpty && !openContours.values.contains { $0.count >= 3 })
            }
        }
        .hidesFloatingTabBar()
        .onChange(of: revision) { _, _ in scheduleDraftSave(); refreshThree() }
        .onChange(of: level) { _, _ in refreshThree() }
        .onDisappear { phrase.cancel() }
        .sheet(isPresented: $showThree, onDismiss: { if doneFromThree { doneFromThree = false; finish() } }) {
            SketchThreeSheet(rooms: three) { doneFromThree = true; showThree = false }
        }
        .onChange(of: points) { _, now in
            if !now.isEmpty { dropped = [] }
            scheduleDraftSave()
        }
        .onChange(of: underlayKey) { _, _ in
            loadUnderlayImage()
            if sketch.underlay == nil { calibrating = false; calibrationLine = nil }
        }
        .onDisappear { saveDraftNow() }
        .onAppear { prepare() }
        .photosPicker(isPresented: $showGallery, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { if let data = await item.seenByNika(), let image = UIImage(data: data) { putUnderlay(image) } }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: { if let shot { self.shot = nil; putUnderlay(shot) } }) {
            CameraCaptureView(image: $shot).ignoresSafeArea()
        }
        .sheet(isPresented: $showDimensions) {
            SketchDimensionsSheet(names: SketchRoomNames.all, imperial: Units.imperial) { corners, name in
                addRoom(corners, name: name, place: true)
            }
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showSettings) {
            SketchSettingsSheet(sketch: sketch, object: object,
                                edit: { key, change in edit(coalesce: key, change) },
                                onCalibrate: { showSettings = false; calibrating = true; selection = nil },
                                onRestart: { restart() })
            .presentationDetents([.medium, .large])
        }
        .alert("Сколько это на самом деле?", isPresented: $askCalibration) {
            TextField((Units.imperial ? "например, 12 ft" : "например, 3,5 м").tr, text: $calibrationText).keyboardType(.numbersAndPunctuation)
            Button("Задать масштаб") { applyCalibration() }
            Button("Отмена", role: .cancel) { calibrationLine = nil; calibrating = false }
        } message: {
            Text("Впишите настоящую длину линии, которую вы провели по фото, — рисунок встанет в масштаб.")
        }
        .confirmationDialog("Контур комнаты не замкнут — в план она не попадёт.", isPresented: $confirmContour, titleVisibility: .visible) {
            Button("Вернуться и замкнуть") { showOpenContour() }
            if !sketch.rooms.isEmpty {
                Button("Сохранить без него", role: .destructive) {
                    dropContours()
                    // Следующий вопрос («без двери») — когда закроется этот.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { proceed() }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog(saveQuestion, isPresented: $confirmSave, titleVisibility: .visible) {
            Button("Сохранить как есть") { save() }
            Button("Вернуться к рисунку", role: .cancel) {}
        }
    }

    /// Пустой лист: можно не рисовать с нуля, а положить под рисунок фото готового плана.
    private var photoOffer: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { showCamera = true } label: { Label("Снять план", systemImage: "camera") }
            }
            Button { showGallery = true } label: { Label("Выбрать из Фото", systemImage: "photo") }
        } label: {
            Label("Обвести план с фото", systemImage: "doc.viewfinder").font(.headline).foregroundStyle(Theme.ink)
                .padding(.horizontal, 18).frame(minHeight: 52)
                .glassPanel(in: MaketPlate(), chip: true)
        }
        .transition(.opacity)
    }

    // MARK: Голосом

    private var voiceOffer: some View {
        Button { Haptics.tap(); listen() } label: {
            Label("Сказать размеры", systemImage: "mic.fill").font(.headline).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 18).frame(minHeight: 52).background(Theme.fill, in: MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .transition(.opacity)
    }

    /// Слушаем: что сказать и что уже услышали.
    private var listening: some View {
        VStack(spacing: 12) {
            Text(verbatim: phrase.text.isEmpty ? "Комната четыре на пять, окно напротив двери".tr : phrase.text)
                .font(.title3.weight(.semibold)).foregroundStyle(phrase.text.isEmpty ? Theme.muted : Theme.ink).multilineTextAlignment(.center)
            Button { Haptics.tap(); phrase.finish() } label: { MaketButtonFace(title: "Готово", icon: "checkmark").fixedSize() }
                .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        .padding(20).frame(maxWidth: 330)
        .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .transition(.opacity)
    }

    private func listen() {
        selection = nil
        phrase.listen({ hear($0) }, problem: { show($0) })
    }

    /// Сказанное — комнатой на лист: рядом с нарисованным, с окнами и дверью.
    private func hear(_ text: String) {
        guard let spoken = RoomSpeech.parse(text, imperial: Units.imperial), Sketch.validRoom([PlanPoint(x: 0, y: 0), PlanPoint(x: spoken.width, y: 0), PlanPoint(x: spoken.width, y: spoken.depth), PlanPoint(x: 0, y: spoken.depth)]) else {
            Haptics.warning()
            show(String(format: "Услышали: «%@». Назовите размеры: «комната четыре на пять».".tr, text))
            return
        }
        let existing = roomsOnLevel.flatMap(\.plan.floorPolygon)
        let free = existing.isEmpty ? world(CGPoint(x: canvasSize.width / 2 - 60, y: canvasSize.height / 2 - 120))
            : PlanPoint(x: (existing.map(\.x).max() ?? 0) + 1, y: existing.map(\.y).min() ?? 0)
        let origin = PlanPoint(x: (free.x / Sketch.grid).rounded() * Sketch.grid, y: (free.y / Sketch.grid).rounded() * Sketch.grid)
        let title = spoken.name.map { MeasuredRoomNames.unique($0.tr, among: sketch.rooms.map(\.plan.name)) } ?? nextName()
        var made: (id: UUID, skipped: Int)?
        guard edit({ s in made = s.addSpoken(spoken, name: title, level: level, origin: origin) }), let made else { return }
        selection = nil
        Haptics.success()
        store.track("sketch_voice_room")
        withAnimation(.snappy) { fit() }
        play()
        let size = Units.area(spoken.width * spoken.depth)
        if spoken.fromArea {
            show(String(format: "«%@» — %@. Стороны прикинули сами: нажмите на стену и впишите длину.".tr, title, size))
        } else if made.skipped > 0 {
            show(String(format: "«%@» — %@. Не всё поместилось на стене — проверьте окна и дверь.".tr, title, size))
        } else {
            show(String(format: "Готово: «%@», %@.".tr, title, size))
        }
    }

    // MARK: Макет в углу

    /// Нарисовали — рядом уже стоит в 3D; касание открывает крупно.
    private var threeCard: some View {
        Button { Haptics.tap(); showThree = true } label: {
            MaketModelView(layout: MaketLayout.cached(three, level: nil), selected: .constant(nil), showChips: false, interactive: false,
                           insets: EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4), rise: rise)
                .frame(width: 132, height: 104)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.bold)).foregroundStyle(Theme.ink).padding(8)
                }
                .glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .transition(.scale(scale: 0.7, anchor: .topTrailing).combined(with: .opacity))
        .accessibilityLabel(Text("Открыть рисунок в 3D"))
    }

    private func refreshThree() {
        // Макет ставит комнаты по местам, только если они — одна квартира.
        let rooms = roomsOnLevel.map { room -> FloorPlan in
            var plan = room.plan
            plan.apartmentID = object
            plan.placement = .identity
            plan.level = nil
            // Макет запоминает готовую сцену по времени правки: у каждой правки рисунка — своё.
            plan.editedAt = Date(timeIntervalSince1970: Double(revision + 1))
            return plan
        }
        withAnimation(.snappy) { three = rooms }
    }

    /// Стены поднимаются заново: новая комната встаёт в 3D на глазах.
    private func play() {
        guard !still else { return }
        rise = 0
        withAnimation(.easeOut(duration: 1).delay(0.35)) { rise = 1 }
    }

    private func melt(_ drawn: [PlanPoint]) {
        guard !still else { return }
        ghost = drawn
        ghostFades = false
        withAnimation(.easeOut(duration: 0.9)) { ghostFades = true }
    }

    private func putUnderlay(_ image: UIImage) {
        guard let underlay = SketchUnderlayPhoto.save(image, object: object) else { show("Фото не сохранилось — проверьте, есть ли место на iPhone."); return }
        guard edit({ s in s.underlay = underlay }) else { return }
        calibrating = true
        selection = nil
        Haptics.success()
        show("Проведите по стене на фото, длину которой знаете, — рисунок встанет в масштаб.")
    }

    // MARK: Холст

    private var canvas: some View {
        GeometryReader { geo in
            ZStack {
                SketchCanvas(sketch: sketch, level: level, scale: scale, offset: offset, selection: selection,
                             overlapping: Sketch.overlapping(sketch.rooms), stroke: stroke, points: points, hover: hover,
                             rectStart: rectStart, guides: guides, underlay: sketch.underlay, image: underlayImage,
                             calibrationLine: calibrationLine, closeRadius: 30)
                SketchGhost(points: ghost, scale: scale, offset: offset).opacity(ghostFades ? 0 : 0.8)
                SketchTouchSurface(
                    began: { began(world($0)) },
                    moved: { batch in moved(batch.map(world)) },
                    ended: { point, tap in ended(world(point), tap: tap) },
                    cancelled: { cancelInput() },
                    pan: { delta in offset.width += delta.width; offset.height += delta.height },
                    pinch: { k, anchor in zoom(by: k, at: anchor) })
                    .accessibilityLabel(Text("Холст рисунка"))
                    .accessibilityHint(Text("Обведите комнату пальцем. Двумя пальцами — сдвиг и масштаб."))
            }
            .onAppear { canvasSize = geo.size; prepare(); placeInitially() }
            .onChange(of: geo.size) { _, size in canvasSize = size }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private func world(_ p: CGPoint) -> PlanPoint {
        PlanPoint(x: Double((p.x - offset.width) / scale), y: Double((p.y - offset.height) / scale))
    }

    private func zoom(by k: CGFloat, at anchor: CGPoint) {
        let next = min(600, max(12, scale * k))
        let ratio = next / scale
        offset.width = anchor.x - (anchor.x - offset.width) * ratio
        offset.height = anchor.y - (anchor.y - offset.height) * ratio
        scale = next
    }

    /// Один раз при появлении: черновик, картинка подложки, вид.
    private func prepare() {
        guard !loaded else { return }
        loaded = true
        object = store.activeProjectID ?? AppStore.looseWorkID
        if let draft = SketchDraft.load(object) {
            sketch = draft
            if !draft.rooms.isEmpty { show("Продолжаем ваш рисунок — он сохраняется сам.") }
        }
        // Истории отмен ещё нет — старые картинки подложки больше не понадобятся.
        SketchDraft.removeUnderlays(except: sketch.underlay, object: object)
        loadUnderlayImage()
        placeInitially()
        refreshThree()
        parked = SketchDraft.contours(object)
        if let started = parked.keys.sorted().first {
            // Контур не замкнули в прошлый раз — продолжаем с него.
            level = started
            points = parked.removeValue(forKey: started) ?? []
            tool = .points
            show("Вернули незамкнутый контур: поставьте остальные углы и замкните его.")
        }
    }

    private var underlayKey: String? { sketch.underlay.map { $0.file ?? "underlay.jpg" } }

    /// Картинка подложки — из её файла (после отмены или нового фото — другого).
    private func loadUnderlayImage() {
        guard underlayKey != underlayFile || (underlayKey != nil && underlayImage == nil) else { return }
        underlayFile = underlayKey
        guard let underlay = sketch.underlay, let url = SketchDraft.underlayURL(underlay, object: object), let data = try? Data(contentsOf: url) else {
            underlayImage = nil; return
        }
        underlayImage = UIImage(data: data)
    }

    private func saveDraftNow() {
        guard loaded, !finished else { return }
        SketchDraft.save(sketch, object: object)
        SketchDraft.save(contours: openContours, object: object)
    }

    /// Черновик — на диск чуть позже последней правки (ползунок и набор названия не пишут файл на каждое движение).
    private func scheduleDraftSave() {
        saveToken += 1
        let token = saveToken
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if token == saveToken { saveDraftNow() }
        }
    }

    private func placeInitially() {
        guard loaded, !placed, canvasSize.width > 0 else { return }
        placed = true
        if sketch.rooms.isEmpty {
            // Пустой лист: 1 м ≈ 45 точек, начало — левее и выше середины, чтобы первая комната легла по центру.
            scale = 45
            offset = CGSize(width: canvasSize.width / 2 - 2 * scale, height: canvasSize.height / 2 - 2 * scale)
        } else {
            // Возвращённый контур уже выбрал свой этаж.
            if points.isEmpty { level = sketch.levels.first ?? 0 }
            fit()
        }
    }

    /// Весь рисунок этажа — на экран.
    private func fit() {
        let polygons = (roomsOnLevel.isEmpty ? sketch.rooms : roomsOnLevel).flatMap(\.plan.floorPolygon)
        guard let first = polygons.first, canvasSize.width > 0 else { return }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in polygons { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        let usable = CGSize(width: canvasSize.width - 60, height: max(200, canvasSize.height - 330))
        let next = min(400, max(12, min(usable.width / CGFloat(maxX - minX + 1), usable.height / CGFloat(maxY - minY + 1))))
        scale = next
        offset = CGSize(width: canvasSize.width / 2 - CGFloat(minX + maxX) / 2 * next,
                        height: 110 + usable.height / 2 - CGFloat(minY + maxY) / 2 * next)
    }

    // MARK: Палец

    private func began(_ p: PlanPoint) {
        guides = []
        if calibrating { calibrationLine = (p, p); return }
        switch tool {
        case .draw:
            stroke = [p]
        case .points:
            hover = snapped(p, previous: points.last, start: points.first)
        case .rectangle:
            let s = snapped(p, previous: nil, start: nil)
            rectStart = s.point
            hover = s
        case .openings:
            break
        case .move:
            // На комнате — тащим комнату, мимо — двигаем лист одним пальцем.
            dragStart = p
            magnetOn = false
            if let room = Sketch.room(at: p, in: sketch.rooms, level: level) {
                dragRoom = room.id
                dragOriginal = room.plan
                dragBase = sketch
                selection = .room(room.id)
            }
        }
    }

    private func moved(_ batch: [PlanPoint]) {
        guard let p = batch.last else { return }
        if calibrating, let line = calibrationLine { calibrationLine = (line.0, p); return }
        switch tool {
        case .draw:
            stroke.append(contentsOf: batch)
        case .points:
            let s = snapped(p, previous: points.last, start: points.first)
            if s.target != hover?.target, s.target == .corner || s.target == .close { Haptics.selection() }
            hover = s
        case .rectangle:
            let s = snapped(p, previous: nil, start: nil)
            if s.target != hover?.target, s.target == .corner { Haptics.selection() }
            hover = s
        case .openings:
            break
        case .move:
            guard let start = dragStart else { return }
            guard let id = dragRoom, let original = dragOriginal, let index = sketch.index(of: id) else {
                // Мимо комнаты: лист едет за пальцем (точка под пальцем остаётся под ним).
                offset.width += CGFloat(p.x - start.x) * scale
                offset.height += CGFloat(p.y - start.y) * scale
                return
            }
            let delta = p - start
            let others = roomsOnLevel.filter { $0.id != id }.map(\.plan.floorPolygon)
            let moving = original.floorPolygon.map { $0 + delta }
            let m = Sketch.magnet(moving, others: others, thickness: sketch.wallThickness, tolerance: magnet)
            let engaged = m.shift.length > 1e-9
            if engaged, !magnetOn { Haptics.selection() }
            magnetOn = engaged
            guides = m.guides
            sketch.rooms[index].plan = Sketch.moved(original, shift: delta + m.shift)
        }
    }

    private func ended(_ p: PlanPoint, tap: Bool) {
        defer { guides = [] }
        if calibrating {
            if let line = calibrationLine, line.0.distance(to: p) > 12 / Double(scale) {
                calibrationLine = (line.0, p)
                calibrationText = ""
                askCalibration = true
            } else { calibrationLine = nil }
            return
        }
        switch tool {
        case .draw:
            let drawn = stroke
            stroke = []
            if tap || drawn.count < 4 { select(at: p); return }
            recognize(drawn)
        case .points:
            let s = snapped(p, previous: points.last, start: points.first)
            hover = nil
            if s.target == .close, points.count >= 3 { closePoints(); return }
            if let last = points.last, last.distance(to: s.point) < 0.05 { return }
            points.append(s.point)
            Haptics.tap()
        case .rectangle:
            defer { rectStart = nil; hover = nil }
            if tap { select(at: p); return }
            guard let start = rectStart, let end = hover?.point, let corners = Sketch.rectangle(start, end) else {
                show("Прямоугольник маловат — от 0,5 м по стороне."); return
            }
            addRoom(corners, name: nil, place: false)
        case .openings:
            placeOpening(at: p)
        case .move:
            if let base = dragBase, let id = dragRoom, let original = dragOriginal,
               let now = sketch.rooms.first(where: { $0.id == id }), now.plan.floorPolygon != original.floorPolygon {
                pushHistory(base)
                revision += 1
                warnOverlap(id)
            } else if tap {
                select(at: p)
            }
            dragRoom = nil; dragStart = nil; dragOriginal = nil; dragBase = nil
        }
    }

    private func cancelInput() {
        stroke = []
        hover = nil
        rectStart = nil
        guides = []
        if let base = dragBase { sketch = base }
        dragRoom = nil; dragStart = nil; dragOriginal = nil; dragBase = nil
        if calibrating { calibrationLine = nil }
    }

    private func snapped(_ raw: PlanPoint, previous: PlanPoint?, start: PlanPoint?) -> SketchSnap {
        let polygons = roomsOnLevel.map(\.plan.floorPolygon)
        let corners = polygons.flatMap { $0 } + points
        let walls = polygons.flatMap { polygon in polygon.indices.map { (polygon[$0], polygon[($0 + 1) % polygon.count]) } }
        return Sketch.snap(raw, previous: previous, start: start, corners: corners, walls: walls, tolerance: magnet)
    }

    // MARK: Распознать линию

    private func recognize(_ drawn: [PlanPoint]) {
        if var corners = Sketch.corners(fromStroke: drawn, tolerance: tolerance) {
            // Рядом с соседней комнатой — встать через толщину стены, углы вровень.
            let others = roomsOnLevel.map(\.plan.floorPolygon)
            let m = Sketch.magnet(corners, others: others, thickness: sketch.wallThickness, tolerance: magnet * 1.5)
            corners = corners.map { $0 + m.shift }
            melt(drawn)
            addRoom(corners, name: nil, place: false)
            return
        }
        if let cut = Sketch.cut(drawn, rooms: sketch.rooms, level: level, tolerance: tolerance),
           let room = sketch.rooms.first(where: { $0.id == cut.room }) {
            let ok = edit { s in _ = try s.split(cut.room, from: cut.from, to: cut.to, names: (room.plan.name, nextName())) }
            if ok { Haptics.success(); show("Комната разделена стеной. Нажмите на часть, чтобы назвать её.") }
            return
        }
        Haptics.warning()
        show("Не похоже на комнату — обведите её целиком, чтобы конец линии пришёл к началу.")
    }

    private func closePoints() {
        let corners = points
        guard Sketch.validRoom(corners) else {
            Haptics.warning()
            show((PlanMath.isSimple(corners) ? SketchError.tooSmall : .crossing).errorDescription ?? "")
            return
        }
        points = []
        hover = nil
        addRoom(Sketch.oriented(corners), name: nil, place: false)
    }

    /// Новая комната: на этаже, с именем по порядку; `place` — поставить справа от нарисованного (из «По размерам»).
    private func addRoom(_ corners: [PlanPoint], name: String?, place: Bool) {
        var corners = corners
        if place {
            let existing = roomsOnLevel.flatMap(\.plan.floorPolygon)
            let minX = corners.map(\.x).min() ?? 0, minY = corners.map(\.y).min() ?? 0
            let target = existing.isEmpty
                ? world(CGPoint(x: canvasSize.width / 2 - 60, y: canvasSize.height / 2 - 120))
                : PlanPoint(x: (existing.map(\.x).max() ?? 0) + 1, y: existing.map(\.y).min() ?? 0)
            let shift = PlanPoint(x: (target.x / Sketch.grid).rounded() * Sketch.grid - minX, y: (target.y / Sketch.grid).rounded() * Sketch.grid - minY)
            corners = corners.map { $0 + shift }
        }
        var id: UUID?
        let roomName = name ?? nextName()
        guard edit({ s in id = s.addRoom(corners, name: roomName, level: level) }), let id else { return }
        selection = .room(id)
        Haptics.success()
        play()
        let area = abs(PlanMath.signedArea2(corners)) / 2
        if !warnOverlap(id) {
            show(String(format: "«%@» — %@. Нажмите на стену, чтобы вписать точную длину.".tr, roomName, Units.area(area)))
        }
        if place { withAnimation(.snappy) { fit() } }
    }

    /// Комната наложилась на соседнюю — сказать. true — сказали.
    @discardableResult
    private func warnOverlap(_ id: UUID) -> Bool {
        guard Sketch.overlapping(sketch.rooms).contains(id) else { return false }
        Haptics.warning()
        show("Комната наложилась на соседнюю — передвиньте её инструментом «Двигать».")
        return true
    }

    /// «Комната 3» — первый номер, которого нет ни на рисунке, ни в объекте.
    private func nextName() -> String {
        let taken = Set(sketch.rooms.map(\.plan.name) + store.floorPlans.map(\.name))
        var number = sketch.rooms.count + 1
        while taken.contains(String(format: "Комната %d".tr, number)) { number += 1 }
        return String(format: "Комната %d".tr, number)
    }

    // MARK: Выбор и проёмы

    private func select(at p: PlanPoint) {
        let reach = 16 / Double(scale)
        for room in roomsOnLevel.reversed() {
            if let opening = Sketch.opening(at: p, in: room.plan, tolerance: reach) {
                selection = .opening(room: room.id, segment: opening.id); Haptics.selection(); return
            }
        }
        for room in roomsOnLevel.reversed() {
            if let wall = Sketch.wall(at: p, in: room.plan, tolerance: reach) {
                selection = .wall(room: room.id, segment: wall.segment.id); Haptics.selection(); return
            }
        }
        if let room = Sketch.room(at: p, in: sketch.rooms, level: level) {
            selection = .room(room.id); Haptics.selection(); return
        }
        selection = nil
    }

    private func placeOpening(at p: PlanPoint) {
        let reach = 22 / Double(scale)
        for room in roomsOnLevel.reversed() {
            if let opening = Sketch.opening(at: p, in: room.plan, tolerance: 12 / Double(scale)) {
                selection = .opening(room: room.id, segment: opening.id); Haptics.selection(); return
            }
        }
        let candidates = roomsOnLevel.compactMap { room -> (SketchRoom, Double)? in
            guard let wall = Sketch.wall(at: p, in: room.plan, tolerance: reach) else { return nil }
            return (room, PlanMath.distance(p, toSegment: wall.start, wall.end))
        }
        guard let room = candidates.min(by: { $0.1 < $1.1 })?.0 else {
            selection = nil
            show("Нажмите прямо на стену — туда встанет проём."); return
        }
        var id: UUID?
        let kind = openingKind
        guard edit({ s in id = try s.addOpening(kind, room: room.id, at: p) }), let id else { return }
        selection = .opening(room: room.id, segment: id)
        Haptics.success()
        let twin = Sketch.twin(of: id, in: room.id, rooms: sketch.rooms, maxGap: sketch.twinGap) != nil
        if twin { show("Дверь между комнатами — она в обеих, в смете одна.") }
    }

    // MARK: Правки с отменой

    /// Изменить рисунок: удачная правка — в историю (отмена), ошибка — подсказкой. Правка, которая ничего
    /// не поменяла, в историю не попадает; правки подряд с одним `coalesce` (набор названия) — один шаг отмены.
    @discardableResult
    private func edit(coalesce key: String? = nil, _ change: (inout PlanSketch) throws -> Void) -> Bool {
        var copy = sketch
        do { try change(&copy) } catch {
            Haptics.warning()
            show(((error as? LocalizedError)?.errorDescription ?? error.localizedDescription).tr)
            return false
        }
        guard !copy.isSame(as: sketch) else { return true }
        if key == nil || key != coalesceKey || history.isEmpty {
            pushHistory(sketch)
        } else {
            future.removeAll()
        }
        coalesceKey = key
        sketch = copy
        revision += 1
        validateSelection()
        return true
    }

    private func pushHistory(_ base: PlanSketch) {
        history.append(base)
        if history.count > 80 { history.removeFirst(history.count - 80) }
        future.removeAll()
        coalesceKey = nil
        dropped = []
    }

    private func undo() {
        // Контур ещё не замкнут — стрелка убирает последний угол, а не прошлую комнату.
        if tool == .points, !points.isEmpty {
            points.removeLast()
            hover = nil
            Haptics.tap()
            return
        }
        if points.isEmpty, !dropped.isEmpty {
            (points, dropped, tool) = (dropped, [], .points)
            Haptics.tap()
            return
        }
        guard let previous = history.popLast() else { return }
        coalesceKey = nil
        future.append(sketch)
        sketch = previous
        revision += 1
        validateSelection()
        Haptics.tap()
    }

    private func redo() {
        guard let next = future.popLast() else { return }
        coalesceKey = nil
        history.append(sketch)
        sketch = next
        revision += 1
        validateSelection()
        Haptics.tap()
    }

    private func validateSelection() {
        guard let selection else { return }
        guard let room = sketch.rooms.first(where: { $0.id == selection.roomID }) else { self.selection = nil; return }
        switch selection {
        case .room: break
        case .wall(_, let segment), .opening(_, let segment):
            if !room.plan.segments.contains(where: { $0.id == segment }) { self.selection = .room(room.id) }
        }
    }

    /// Название комнаты — сразу, пока набирают (одна отмена на всё набранное).
    private func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = sketch.index(of: id), sketch.rooms[index].plan.name != trimmed else { return }
        var plan = sketch.rooms[index].plan
        plan.name = trimmed
        edit(coalesce: "name-\(id)") { s in s.update(plan) }
    }

    private func show(_ text: String) {
        toastToken += 1
        let token = toastToken
        withAnimation(.snappy) { toast = text.tr }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4.5))
            if toastToken == token { withAnimation(.easeOut) { toast = nil } }
        }
    }

    /// Стереть всё (отменяется стрелкой — поэтому картинку подложки не удаляем: отмена вернёт и её).
    private func restart() {
        pushHistory(sketch)
        sketch = PlanSketch(name: "Моя квартира".tr, ceilingHeight: sketch.ceilingHeight)
        selection = nil
        level = 0
        points = []
        parked = [:]
        calibrating = false
        calibrationLine = nil
        revision += 1
        placed = false
        placeInitially()
    }

    private func applyCalibration() {
        defer { calibrationLine = nil; calibrating = false }
        guard let line = calibrationLine, let meters = Sketch.parseLength(calibrationText, imperial: Units.imperial),
              let underlay = sketch.underlay, let calibrated = underlay.calibrated(line.0, line.1, meters: meters) else {
            show("Не получилось задать масштаб — впишите длину числом."); return
        }
        edit { s in s.underlay = calibrated }
        Haptics.success()
        show("Масштаб фото задан. Обводите комнаты поверх него.")
    }

    // MARK: Сохранить

    private var saveQuestion: String {
        let warnings = sketch.warnings()
        let overlaps = Set(warnings.filter { $0.kind == .overlap }.map(\.room)).count
        let noDoor = warnings.filter { $0.kind == .noDoor }.count
        var parts: [String] = []
        if overlaps > 0 { parts.append("Есть комнаты, наложенные друг на друга.".tr) }
        if noDoor > 0 { parts.append(String(format: "Без двери: %d — дизайну и прогулке нужен вход.".tr, noDoor)) }
        return parts.joined(separator: " ")
    }

    private func finish() {
        if !openContours.isEmpty { confirmContour = true; return }
        proceed()
    }

    /// Все незамкнутые контуры: открытого этажа и остальных.
    private var openContours: [Int: [PlanPoint]] {
        var all = parked
        all[level] = points
        return all.filter { !$0.value.isEmpty }
    }

    /// Другой этаж: начатый контур остаётся на своём и ждёт возвращения.
    private func switchLevel(_ next: Int) {
        guard next != level else { return }
        parked[level] = points.isEmpty ? nil : points
        points = parked.removeValue(forKey: next) ?? []
        dropped = []
        hover = nil
        selection = nil
        level = next
    }

    /// «Готово» с незамкнутым контуром: показать его на его этаже и вернуть к углам.
    private func showOpenContour() {
        if points.isEmpty, let other = openContours.keys.sorted().first { switchLevel(other) }
        tool = .points
    }

    private func dropContours() {
        points = []
        parked = [:]
        hover = nil
    }

    private func proceed() {
        guard !sketch.rooms.isEmpty else { return }
        if sketch.warnings().isEmpty { save() } else { confirmSave = true }
    }

    private func save() {
        var named = sketch
        let name = named.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Название здесь не спрашиваем: ставим по типу объекта — «Моя квартира», «Мой дом».
        named.name = name.isEmpty || name == "Моя квартира".tr ? store.objectKind.ownTitle.tr : name
        var taken = store.floorPlans.map(\.name)
        let plans = Sketch.plans(named).map { plan -> FloorPlan in
            var plan = plan
            plan.name = MeasuredRoomNames.unique(plan.name, among: taken)
            taken.append(plan.name)
            return plan
        }
        // Второе касание «Готово», пока экран закрывается, вторую квартиру не заведёт.
        guard !plans.isEmpty, !finished else { return }
        // Нарисовано от руки: комнаты ждут проверки рулеткой.
        store.floorPlans.append(contentsOf: plans.map { $0.measured(.sketch) })
        UserDefaults.standard.set(PlanEditor.meters(sketch.ceilingHeight), forKey: "manualRoom.height")
        store.track(plans.count > 1 ? "sketch_apartment_created" : "sketch_room_created")
        Haptics.success()
        finished = true
        SketchDraft.clear(object)
        let apartment = plans.first?.apartmentID
        let room = plans.first?.id
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if let apartment { store.apartmentToOpen = apartment } else if let room { store.planToOpen = room }
        }
    }

    // MARK: Верх и низ экрана

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                summaryPill.frame(maxWidth: .infinity, alignment: .leading)
                levelMenu
                iconButton(phrase.listening ? "stop.fill" : "mic.fill", label: "Сказать размеры") { listen() }
                iconButton("arrow.up.left.and.arrow.down.right", label: "Весь рисунок") { withAnimation(.snappy) { fit() } }
                iconButton("gearshape", label: "Настройки") { showSettings = true }
            }
            if let toast {
                Text(toast)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { withAnimation(.snappy) { self.toast = nil } }
            } else if calibrating {
                HStack(spacing: 8) {
                    hintLabel("Проведите пальцем по стене на фото, длину которой знаете.", icon: "ruler")
                    Button { calibrating = false; calibrationLine = nil } label: {
                        Text("Отмена").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .glassSurface(in: MaketPlate())
                    }
                    .buttonStyle(PremiumPressStyle())
                }
            } else if selection == nil, points.isEmpty {
                hintLabel(tool.hint, icon: tool.icon)
            }
        }
        .padding(.top, 6)
    }

    private func hintLabel(_ text: String, icon: String) -> some View {
        Label(text.tr, systemImage: icon)
            .font(.subheadline).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Рядом четыре кнопки: не помещается всё — остаётся площадь.
    private var summaryPill: some View {
        let s = Sketch.summary(roomsOnLevel)
        return ViewThatFits(in: .horizontal) {
            pill(rooms: s.rooms, area: s.area)
            if s.area > 0 { pill(rooms: nil, area: s.area) }
        }
        .animation(.snappy, value: s.area)
    }

    private func pill(rooms: Int?, area: Double) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "square.on.square.dashed").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
            if let rooms { Text(String(format: "Комнат: %d".tr, rooms)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink) }
            if area > 0 {
                Text(Units.area(area)).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(rooms == nil ? Theme.ink : Theme.muted)
                    .contentTransition(.numericText(value: area))
            }
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 12).frame(minHeight: 44)
        .glassSurface(in: MaketPlate())
    }

    @ViewBuilder private var levelMenu: some View {
        let levels = Array(Set(sketch.levels + [level])).sorted()
        Menu {
            ForEach(levels, id: \.self) { l in
                Button { switchLevel(l) } label: {
                    if l == level { Label(levelTitle(l), systemImage: "checkmark") } else { Text(levelTitle(l)) }
                }
            }
            Button { switchLevel((levels.max() ?? 0) + 1); show("Новый этаж: обводите комнаты поверх нижнего — он виден пунктиром.") } label: {
                Label("Добавить этаж", systemImage: "plus")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.3.layers.3d").font(.caption.weight(.semibold))
                Text(levelTitle(level)).font(.footnote.weight(.semibold))
            }
            .lineLimit(1).fixedSize()
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 11).frame(minHeight: 44)
            .glassSurface(in: MaketPlate())
        }
        .accessibilityLabel(Text("Этаж"))
    }

    private func levelTitle(_ l: Int) -> String { String(format: "Этаж %d".tr, l + 1) }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .glassSurface(in: MaketPlate())
        }
        .buttonStyle(PremiumPressStyle())
        .accessibilityLabel(Text(label.tr))
    }

    @ViewBuilder private var bottomArea: some View {
        VStack(spacing: 10) {
            if tool == .points, !points.isEmpty {
                SketchPointsPanel(points: $points, imperial: Units.imperial,
                                  onClose: { closePoints() }, onReset: { (dropped, points, hover) = (points, [], nil) }, onError: { show($0) })
            } else {
                if let selection, let room = sketch.rooms.first(where: { $0.id == selection.roomID }) {
                    SketchSelectionPanel(selection: selection, room: room, sketch: sketch,
                                         edit: { change in edit(change) },
                                         rename: { id, name in rename(id, to: name) },
                                         select: { self.selection = $0 },
                                         message: { show($0) },
                                         attach: { corners, name in addRoom(corners, name: name, place: false) })
                        .id(selection.key)
                }
                // Что ставить нажатием на стену — видно всегда, пока выбран этот инструмент.
                if tool == .openings {
                    PillSegmented(selection: $openingKind, segments: [
                        PillSegment("Дверь", value: PlanSegment.Kind.door, icon: "door.left.hand.open"),
                        PillSegment("Проём", value: PlanSegment.Kind.opening, icon: "rectangle.portrait"),
                        PillSegment("Окно", value: PlanSegment.Kind.window, icon: "window.vertical.closed"),
                    ], style: .neutral)
                    .padding(6)
                    .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
            }
            toolBar
        }
        .animation(.snappy, value: selection)
    }

    /// Четыре инструмента крупно; чем рисовать стены — рядом над ними, пока выбраны «Стены».
    private var toolBar: some View {
        VStack(spacing: 8) {
            if tool.drawsWalls, selection == nil, points.isEmpty {
                MaketSegments(selection: $tool, items: SketchTool.walls.map { ($0, $0.title, nil) }, fill: true)
            }
            HStack(spacing: 2) {
                toolButton("Стены", icon: "square.dashed", on: tool.drawsWalls) { choose(tool.drawsWalls ? tool : .draw) }
                toolButton(SketchTool.openings.title, icon: SketchTool.openings.icon, on: tool == .openings) { choose(.openings) }
                toolButton(SketchTool.move.title, icon: SketchTool.move.icon, on: tool == .move) { choose(.move) }
                toolButton("По размерам", icon: "ruler", on: false) { showDimensions = true }
            }
            .padding(5)
            .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func choose(_ item: SketchTool) {
        if calibrating { calibrating = false; calibrationLine = nil }
        if item != .openings || selection?.isOpening != true { selection = nil }
        tool = item
    }

    private func toolButton(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold)).frame(height: 22)
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PremiumPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Кривая линия, какой её провели: тает поверх ровной комнаты.
private struct SketchGhost: View {
    let points: [PlanPoint]
    let scale: CGFloat
    let offset: CGSize

    var body: some View {
        Canvas { context, _ in
            guard points.count > 1 else { return }
            var path = Path()
            path.addLines(points.map { CGPoint(x: CGFloat($0.x) * scale + offset.width, y: CGFloat($0.y) * scale + offset.height) })
            context.stroke(path, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Рисунок в 3D на весь лист: покрутить и сразу сохранить.
private struct SketchThreeSheet: View {
    let rooms: [FloorPlan]
    let done: () -> Void
    @State private var selected: UUID?
    @State private var rise = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WindowHeader(title: rooms.count == 1 ? "Ваша комната в 3D" : "Ваш рисунок в 3D").padding(.horizontal, 20)
            MaketModelView(layout: MaketLayout.cached(rooms, level: nil), selected: $selected, compactChips: true, insets: EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 12), rise: rise)
            PrimaryButton(title: "Готово", icon: "checkmark") { done() }.padding(.horizontal, 20).padding(.bottom, 12)
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { withAnimation(.easeOut(duration: 1).delay(0.2)) { rise = 1 } }
    }
}

// MARK: - Рисунок

/// Холст: сетка, фото‑подложка, этажи ниже пунктиром, комнаты со стенами, дверями и окнами, размеры стен,
/// линия пальца, точки, направляющие магнита.
struct SketchCanvas: View {
    let sketch: PlanSketch
    let level: Int
    let scale: CGFloat
    let offset: CGSize
    let selection: SketchSelection?
    let overlapping: Set<UUID>
    let stroke: [PlanPoint]
    let points: [PlanPoint]
    let hover: SketchSnap?
    let rectStart: PlanPoint?
    let guides: [SketchGuide]
    let underlay: SketchUnderlay?
    let image: UIImage?
    let calibrationLine: (PlanPoint, PlanPoint)?
    let closeRadius: CGFloat

    private func screen(_ p: PlanPoint) -> CGPoint {
        CGPoint(x: CGFloat(p.x) * scale + offset.width, y: CGFloat(p.y) * scale + offset.height)
    }

    var body: some View {
        Canvas { context, size in
            drawGrid(&context, size)
            if let underlay, let image { drawUnderlay(&context, underlay, image) }
            for room in sketch.rooms where room.level != level && abs(room.level - level) == 1 { drawGhost(&context, room) }
            let rooms = sketch.rooms(on: level)
            for room in rooms { drawRoom(&context, room) }
            for room in rooms { drawLabels(&context, room) }
            drawGuides(&context)
            drawInput(&context)
        }
        .accessibilityHidden(true)
    }

    private func drawGrid(_ context: inout GraphicsContext, _ size: CGSize) {
        let minor: Double = scale >= 160 ? 0.1 : (scale >= 40 ? 0.5 : 1)
        let major: Double = scale >= 160 ? 1 : (scale >= 40 ? 1 : 5)
        let x0 = Double(-offset.width / scale), x1 = Double((size.width - offset.width) / scale)
        let y0 = Double(-offset.height / scale), y1 = Double((size.height - offset.height) / scale)
        var minorPath = Path(), majorPath = Path()
        var x = (x0 / minor).rounded(.down) * minor
        while x <= x1 {
            let isMajor = abs((x / major).rounded() * major - x) < minor / 10
            let sx = CGFloat(x) * scale + offset.width
            if isMajor { majorPath.move(to: CGPoint(x: sx, y: 0)); majorPath.addLine(to: CGPoint(x: sx, y: size.height)) }
            else { minorPath.move(to: CGPoint(x: sx, y: 0)); minorPath.addLine(to: CGPoint(x: sx, y: size.height)) }
            x += minor
        }
        var y = (y0 / minor).rounded(.down) * minor
        while y <= y1 {
            let isMajor = abs((y / major).rounded() * major - y) < minor / 10
            let sy = CGFloat(y) * scale + offset.height
            if isMajor { majorPath.move(to: CGPoint(x: 0, y: sy)); majorPath.addLine(to: CGPoint(x: size.width, y: sy)) }
            else { minorPath.move(to: CGPoint(x: 0, y: sy)); minorPath.addLine(to: CGPoint(x: size.width, y: sy)) }
            y += minor
        }
        context.stroke(minorPath, with: .color(Theme.hairline), lineWidth: 0.5)
        context.stroke(majorPath, with: .color(Theme.stroke), lineWidth: 0.8)
    }

    private func drawUnderlay(_ context: inout GraphicsContext, _ underlay: SketchUnderlay, _ image: UIImage) {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let origin = screen(underlay.origin)
        let k = CGFloat(underlay.metersPerPixel) * scale
        var layer = context
        layer.opacity = underlay.opacity
        layer.draw(Image(uiImage: image), in: CGRect(x: origin.x, y: origin.y, width: pixels.width * k, height: pixels.height * k))
    }

    private func polygonPath(_ polygon: [PlanPoint]) -> Path {
        var path = Path()
        guard let first = polygon.first else { return path }
        path.move(to: screen(first))
        for p in polygon.dropFirst() { path.addLine(to: screen(p)) }
        path.closeSubpath()
        return path
    }

    private func drawGhost(_ context: inout GraphicsContext, _ room: SketchRoom) {
        context.stroke(polygonPath(room.plan.floorPolygon), with: .color(Theme.faint.opacity(0.7)),
                       style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
    }

    private func drawRoom(_ context: inout GraphicsContext, _ room: SketchRoom) {
        let polygon = room.plan.floorPolygon
        let path = polygonPath(polygon)
        let selected = selection?.roomID == room.id
        let overlap = overlapping.contains(room.id)
        context.fill(path, with: .color(overlap ? Theme.danger.opacity(0.16) : (selected ? Theme.accentTint : Theme.panel)))
        let wallWidth = min(12, max(3, CGFloat(sketch.wallThickness) * scale * 0.8))
        context.stroke(path, with: .color(overlap ? Theme.danger : Theme.ink), style: StrokeStyle(lineWidth: wallWidth, lineJoin: .miter))
        if selected, case .wall(_, let segment) = selection, let wall = room.plan.segments.first(where: { $0.id == segment }) {
            var line = Path(); line.move(to: screen(wall.start)); line.addLine(to: screen(wall.end))
            context.stroke(line, with: .color(Theme.fill), style: StrokeStyle(lineWidth: wallWidth + 3, lineCap: .round))
        }
        for segment in room.plan.segments where segment.kind != .wall { drawOpening(&context, segment, polygon: polygon, wallWidth: wallWidth, roomID: room.id) }
    }

    private func drawOpening(_ context: inout GraphicsContext, _ segment: PlanSegment, polygon: [PlanPoint], wallWidth: CGFloat, roomID: UUID) {
        let a = screen(segment.start), b = screen(segment.end)
        let d = segment.end - segment.start
        guard d.length > 1e-6 else { return }
        let u = d * (1 / d.length)
        var n = PlanPoint(x: -u.y, y: u.x)
        let middle = (segment.start + segment.end) * 0.5
        if !PlanMath.contains(polygon, middle + n * 0.05) { n = n * -1 }
        var gap = Path(); gap.move(to: a); gap.addLine(to: b)
        context.stroke(gap, with: .color(Theme.background), style: StrokeStyle(lineWidth: wallWidth + 1.5))
        let selected: Bool = { if case .opening(_, let id) = selection { return id == segment.id } else { return false } }()
        let tint = selected ? Theme.accent : Theme.inkSecondary
        switch segment.kind {
        case .window:
            let shift = CGFloat(max(1.5, Double(wallWidth) / 3))
            let off = CGPoint(x: CGFloat(n.x) * shift, y: CGFloat(n.y) * shift)
            for k in [-1.0, 1.0] as [CGFloat] {
                var line = Path()
                line.move(to: CGPoint(x: a.x + off.x * k, y: a.y + off.y * k))
                line.addLine(to: CGPoint(x: b.x + off.x * k, y: b.y + off.y * k))
                context.stroke(line, with: .color(selected ? Theme.pick : Theme.sky), lineWidth: 1.6)
            }
        case .door:
            let width = d.length
            let leafEnd = screen(segment.start + n * width)
            var leaf = Path(); leaf.move(to: a); leaf.addLine(to: leafEnd)
            context.stroke(leaf, with: .color(tint), lineWidth: 1.8)
            let start = atan2(Double(leafEnd.y - a.y), Double(leafEnd.x - a.x))
            let end = atan2(Double(b.y - a.y), Double(b.x - a.x))
            var delta = end - start
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            var arc = Path()
            arc.addArc(center: a, radius: CGFloat(width) * scale, startAngle: .radians(start), endAngle: .radians(start + delta), clockwise: delta < 0)
            context.stroke(arc, with: .color(tint.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        default:
            for p in [a, b] {
                var tick = Path()
                let half = wallWidth / 2 + 2
                tick.move(to: CGPoint(x: p.x - CGFloat(n.x) * half, y: p.y - CGFloat(n.y) * half))
                tick.addLine(to: CGPoint(x: p.x + CGFloat(n.x) * half, y: p.y + CGFloat(n.y) * half))
                context.stroke(tick, with: .color(tint), lineWidth: 1.6)
            }
        }
    }

    private func drawLabels(_ context: inout GraphicsContext, _ room: SketchRoom) {
        let polygon = room.plan.floorPolygon
        let selected = selection?.roomID == room.id
        // Название и площадь.
        let center = screen(Sketch.labelPoint(polygon))
        let area = abs(PlanMath.signedArea2(polygon)) / 2
        let name = context.resolve(Text(room.plan.name.tr).font(.footnote.weight(.semibold)).foregroundColor(Theme.ink))
        let areaText = context.resolve(Text(Units.area(area)).font(.footnote.weight(.semibold)).foregroundColor(Theme.muted))
        let nameSize = name.measure(in: CGSize(width: 200, height: 40))
        let roomScreenSize = polygon.count > 2 ? CGFloat(sqrt(area)) * scale : 0
        if roomScreenSize > 44 {
            context.draw(name, at: CGPoint(x: center.x, y: center.y - nameSize.height / 2 - 1), anchor: .center)
            context.draw(areaText, at: CGPoint(x: center.x, y: center.y + nameSize.height / 2 + 1), anchor: .center)
        }
        // Длины стен — снаружи, у середины стены.
        let wallWidth = min(12, max(3, CGFloat(sketch.wallThickness) * scale * 0.8))
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            let d = b - a
            let length = d.length
            let screenLength = CGFloat(length) * scale
            guard screenLength > (selected ? 40 : 66) else { continue }
            let u = d * (1 / length)
            var n = PlanPoint(x: -u.y, y: u.x)
            if PlanMath.contains(polygon, (a + b) * 0.5 + n * 0.05) { n = n * -1 }
            let gap = Double((wallWidth / 2 + 11) / scale)
            let at = screen((a + b) * 0.5 + n * gap)
            let text = context.resolve(Text(Units.length(length)).font(.footnote.weight(.semibold)).monospacedDigit()
                .foregroundColor(selected ? Theme.accent : Theme.inkSecondary))
            let size = text.measure(in: CGSize(width: 160, height: 30))
            let box = CGRect(x: at.x - size.width / 2 - 5, y: at.y - size.height / 2 - 2, width: size.width + 10, height: size.height + 4)
            context.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(Theme.panel.opacity(0.92)))
            context.draw(text, at: at, anchor: .center)
        }
    }

    private func drawGuides(_ context: inout GraphicsContext) {
        let all = guides + (hover?.guides ?? [])
        for g in all {
            var line = Path(); line.move(to: screen(g.from)); line.addLine(to: screen(g.to))
            context.stroke(line, with: .color(Theme.sky.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
    }

    private func drawInput(_ context: inout GraphicsContext) {
        let accent = Theme.pick
        // Линия пальца; конец рядом с началом — кружок «замкнётся».
        if stroke.count > 1 {
            var path = Path()
            path.move(to: screen(stroke[0]))
            for p in stroke.dropFirst() { path.addLine(to: screen(p)) }
            context.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            let s = screen(stroke[0]), e = screen(stroke[stroke.count - 1])
            if stroke.count > 20, hypot(s.x - e.x, s.y - e.y) < closeRadius * 1.6 {
                let r: CGFloat = 9
                context.stroke(Path(ellipseIn: CGRect(x: s.x - r, y: s.y - r, width: r * 2, height: r * 2)), with: .color(accent), lineWidth: 2)
            }
        }
        // По точкам: углы, резинка до пальца и её длина.
        if !points.isEmpty {
            var path = Path()
            path.move(to: screen(points[0]))
            for p in points.dropFirst() { path.addLine(to: screen(p)) }
            if let hover { path.addLine(to: screen(hover.point)) }
            context.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            for (i, p) in points.enumerated() {
                let c = screen(p), r: CGFloat = i == 0 ? 8 : 5
                context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(i == 0 ? Theme.panel : accent))
                context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(accent), lineWidth: 2)
            }
            if let hover, let last = points.last { bubble(&context, Units.length(last.distance(to: hover.point)), at: screen((last + hover.point) * 0.5)) }
        } else if let hover, rectStart == nil {
            let c = screen(hover.point)
            context.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(accent), lineWidth: 2)
        }
        // Прямоугольник: рамка и размеры.
        if let start = rectStart, let end = hover?.point {
            let a = screen(start), b = screen(end)
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            context.fill(Path(rect), with: .color(accent.opacity(0.12)))
            context.stroke(Path(rect), with: .color(accent), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
            let w = abs(end.x - start.x), h = abs(end.y - start.y)
            bubble(&context, "\(Units.length(w)) × \(Units.length(h))", at: CGPoint(x: rect.midX, y: rect.midY))
        }
        // Калибровка подложки.
        if let line = calibrationLine {
            var path = Path(); path.move(to: screen(line.0)); path.addLine(to: screen(line.1))
            context.stroke(path, with: .color(Theme.warning), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }

    private func bubble(_ context: inout GraphicsContext, _ text: String, at point: CGPoint) {
        let resolved = context.resolve(Text(text).font(.footnote.weight(.semibold)).monospacedDigit().foregroundColor(Theme.onAccent))
        let size = resolved.measure(in: CGSize(width: 240, height: 40))
        let box = CGRect(x: point.x - size.width / 2 - 8, y: point.y - size.height / 2 - 4, width: size.width + 16, height: size.height + 8)
        context.fill(Path(roundedRect: box, cornerRadius: box.height * 0.3), with: .color(Theme.fill))
        context.draw(resolved, at: point, anchor: .center)
    }
}

// MARK: - Касания: один палец рисует, два — двигают и масштабируют

struct SketchTouchSurface: UIViewRepresentable {
    var began: (CGPoint) -> Void
    var moved: ([CGPoint]) -> Void
    var ended: (CGPoint, Bool) -> Void
    var cancelled: () -> Void
    var pan: (CGSize) -> Void
    var pinch: (CGFloat, CGPoint) -> Void

    func makeUIView(context: Context) -> SketchTouchView { SketchTouchView() }

    func updateUIView(_ view: SketchTouchView, context: Context) {
        view.began = began
        view.moved = moved
        view.ended = ended
        view.cancelled = cancelled
        view.pan = pan
        view.pinch = pinch
    }
}

/// Прозрачный слой касаний: линия пальца (со всеми промежуточными точками — так линия гладкая), нажатие,
/// второй палец отменяет линию и становится жестом сдвига и масштаба. Колёсико и трекпад — тоже сдвиг.
final class SketchTouchView: UIView, UIGestureRecognizerDelegate {
    var began: (CGPoint) -> Void = { _ in }
    var moved: ([CGPoint]) -> Void = { _ in }
    var ended: (CGPoint, Bool) -> Void = { _, _ in }
    var cancelled: () -> Void = {}
    var pan: (CGSize) -> Void = { _ in }
    var pinch: (CGFloat, CGPoint) -> Void = { _, _ in }

    private weak var finger: UITouch?
    private var startPoint: CGPoint = .zero
    private var startTime: TimeInterval = 0
    private var farthest: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        let pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        let panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panRecognizer.minimumNumberOfTouches = 2
        panRecognizer.maximumNumberOfTouches = 2
        panRecognizer.allowedScrollTypesMask = .all
        for recognizer in [pinchRecognizer, panRecognizer] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    private func stopFinger() {
        guard finger != nil else { return }
        finger = nil
        cancelled()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if finger != nil || (event?.allTouches?.count ?? 1) > 1 { stopFinger(); return }
        guard let touch = touches.first else { return }
        finger = touch
        startPoint = touch.location(in: self)
        startTime = touch.timestamp
        farthest = 0
        began(startPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = finger, touches.contains(touch) else { return }
        let samples = event?.coalescedTouches(for: touch) ?? [touch]
        let locations = samples.map { $0.location(in: self) }
        for p in locations { farthest = max(farthest, hypot(p.x - startPoint.x, p.y - startPoint.y)) }
        moved(locations)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = finger, touches.contains(touch) else { return }
        finger = nil
        ended(touch.location(in: self), farthest < 10 && touch.timestamp - startTime < 0.45)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = finger, touches.contains(touch) else { return }
        stopFinger()
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        stopFinger()
        pinch(recognizer.scale, recognizer.location(in: self))
        recognizer.scale = 1
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        stopFinger()
        let t = recognizer.translation(in: self)
        pan(CGSize(width: t.x, height: t.y))
        recognizer.setTranslation(.zero, in: self)
    }
}

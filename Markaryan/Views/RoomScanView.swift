import SwiftUI
#if canImport(RoomPlan)
import RoomPlan
import ARKit
#endif

/// What the scan should do next; a new `token` makes the capture view act once.
struct ScanCommand: Equatable {
    enum Action: Equatable {
        case run
        /// `keepSession`: the AR session goes on, so the next room is scanned in the same coordinates.
        case stop(keepSession: Bool)
    }
    var action: Action
    var token: Int
}

/// Что RoomPlan уже нашёл в комнате — для чипов HUD.
struct RoomScanCounts: Equatable {
    var walls = 0
    var doors = 0
    var windows = 0
}

/// LiDAR room scan (Apple RoomPlan): walls, doors, windows and furniture → 2D plan + 3D model.
/// Several rooms in one go make an apartment: the AR session keeps running between rooms, so they share the
/// scan's coordinates and stand in their places on the apartment plan. iPhones without LiDAR get the AR contour.
/// After each room: a short review — straightened corners, found columns and pilasters, the tape check (all optional).
struct RoomScanView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .intro
    @State private var showHelp = false
    @State private var command = ScanCommand(action: .run, token: 0)
    @State private var error: String?
    /// Set when the user goes on to a next room: every room of this scan shares it.
    @State private var apartmentID: UUID?
    @State private var apartmentName = ""
    /// Rooms saved in this scan, in order.
    @State private var saved: [FloorPlan.ID] = []
    /// The room being processed is followed by another one.
    @State private var continuing = false
    @StateObject private var voice = HouseScanVoice()
    /// Где человек сейчас (координаты скана x/z) и куда смотрит — для мини‑карты квартиры.
    @State private var here: (position: SIMD2<Float>, heading: Float)?
    /// Инструкция перед первым сканом — полная; потом — сокращённая.
    @AppStorage("scanGuideSeen") private var guideSeen = false
    @State private var counts = RoomScanCounts()
    @State private var coach: String?
    @State private var scanStarted = Date()
    /// Колонны, отмеченные во время скана: точка в 1,2 м перед телефоном (координаты скана x/z).
    @State private var columnMarks: [SIMD2<Float>] = []
    @State private var review: ScanReviewModel?
    #if canImport(RoomPlan)
    @State private var mesh = RoomScanMeshSink()
    #endif

    enum Phase { case intro, scanning, processing, review, between }

    /// Есть ли LiDAR для RoomPlan — для гида по съёмке в «Помощи».
    static var lidarAvailable: Bool {
        #if canImport(RoomPlan)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }

    private var isSupported: Bool {
        #if canImport(RoomPlan)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }

    var body: some View {
        scanBody
            .sheet(isPresented: $showHelp) { ScanGuideHelpSheet(kind: .room, hasLiDAR: isSupported) }
    }

    @ViewBuilder private var scanBody: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            #if canImport(RoomPlan)
            if phase != .intro && isSupported {
                RoomCaptureRepresentable(command: command, voice: voice, sink: mesh, onPosition: { here = $0 },
                                         onInstruction: { text in withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { coach = text } },
                                         onUpdate: { counts = $0 }) { room, captureError in
                    handle(room: room, error: captureError)
                }
                .ignoresSafeArea()
            }
            #endif
            switch phase {
            case .intro: intro.transition(.opacity)
            case .scanning: scanningHUD.transition(.opacity)
            case .processing: processing.transition(.opacity)
            case .review:
                if let review {
                    ScanReviewView(model: review, onSave: { commit($0) }, onRescan: { rescanCurrent() })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            case .between: between.transition(.opacity)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.88), value: phase)
    }

    // MARK: Инструкция

    private var intro: some View {
        ScanGuideView(kind: .room, compact: guideSeen, hasLiDAR: isSupported,
                      startTitle: isSupported ? "Начать скан" : "Открыть контур в AR",
                      onClose: { close() },
                      onStart: { isSupported ? start() : openARContour() },
                      onManual: isSupported ? { openARContour() } : nil) {
            introExtras
        }
    }

    private var introExtras: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("iPhone Pro сканирует комнату: стены, окна, двери и мебель. Получите точный план сверху с размерами, 3D‑модель и дизайн‑проект от ИИ прямо по этой планировке.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile("square.split.2x2", palette: .teal, size: 44)
                Text("Квартира целиком: после комнаты нажмите «Следующая комната» и идите дальше")
                    .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
            FeatureGuideCard(.roomScan)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    hardCase("Кухня‑гостиная — снимайте как одну комнату: так план и материалы будут цельными.", "rectangle.split.2x1")
                    hardCase("Арка или проём без двери — закончите комнату у проёма и нажмите «Следующая комната».", "door.left.hand.open")
                    hardCase("Коридор и холл — отдельной комнатой: в расчёте материалов у них свой набор работ.", "arrow.left.and.right")
                    hardCase("Г‑образная комната и ниши — обойдите все углы, iPhone сам соберёт сложный контур.", "square.on.square.dashed")
                    hardCase("Мебель вплотную к стене — по возможности отодвиньте: иначе стена за ней будет короче.", "sofa")
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 12) {
                    GradientIconTile("questionmark", palette: .violet, size: 36)
                    Text("Сложные случаи").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                }
            }
            .tint(Theme.accent)
            .padding(14).softCard(radius: 22)
            ForEach(HouseScanPrecheck.issues(), id: \.self) { issue in
                Label(issue.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 1, green: 0.95, blue: 0.85), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if !isSupported {
                InfoNote(text: "Для скана нужен iPhone Pro (начиная с iPhone 12 Pro). На этом iPhone постройте план по углам пола: AR‑студия → «Площадь» → обойдите углы → «Сохранить как план».")
            }
            if let error { errorLabel(error) }
        }
    }

    private func hardCase(_ text: String, _ icon: String) -> some View {
        Label(text.tr, systemImage: icon).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func errorLabel(_ text: String) -> some View {
        Label(text.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.danger)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(radius: 16)
    }

    private func start() {
        error = nil
        guideSeen = true
        command = ScanCommand(action: .run, token: command.token + 1)
        resetLive()
        phase = .scanning
        store.track("room_scan_start")
    }

    private func openARContour() {
        dismiss()
        Task { try? await Task.sleep(for: .milliseconds(500)); store.showAR = true }
    }

    /// Closing after some rooms keeps them and opens what was scanned.
    private func close() {
        if saved.isEmpty { dismiss() } else { finish() }
    }

    private func resetLive() {
        counts = RoomScanCounts()
        coach = nil
        columnMarks = []
        scanStarted = Date()
    }

    // MARK: HUD скана

    private var roomTitle: String {
        apartmentID == nil ? "Комната · скан".tr : String(format: "Комната %lld · скан".tr, saved.count + 1)
    }

    private func progress(_ elapsed: TimeInterval) -> Double {
        let found = Double(counts.walls) * 0.17 + (counts.doors + counts.windows > 0 ? 0.1 : 0)
        return min(0.96, found + min(0.18, elapsed / 400))
    }

    private var scanningHUD: some View {
        VStack(spacing: 12) {
            TimelineView(.periodic(from: scanStarted, by: 1)) { context in
                let elapsed = max(0, context.date.timeIntervalSince(scanStarted))
                let seconds = Int(elapsed)
                ScanHUDTopBar(title: roomTitle,
                              subtitle: String(format: "%02lld:%02lld · стен %lld".tr, seconds / 60, seconds % 60, counts.walls),
                              progress: progress(elapsed), onClose: { close() }) {
                    VStack(spacing: 8) {
                        CircleGlassButton("questionmark", label: "Как пользоваться", size: 48, tone: .dark) { showHelp = true }
                    }
                }
            }
            HStack {
                Spacer()
                TorchButton()
            }
            ScanCoachPill(text: coach ?? "Медленно обходите помещение, наводя камеру на стены, углы, окна и двери.",
                          icon: coach == nil ? "arrow.right" : "exclamationmark",
                          warning: coach != nil)
                .padding(.horizontal, 6)
            Spacer()
            chips
            HStack(alignment: .bottom, spacing: 12) {
                if !savedRooms.isEmpty || here != nil {
                    ScanMapCard { RoomScanMiniMap(rooms: savedRooms, here: here).frame(width: 128, height: 104) }
                }
                Spacer()
                ScanShutterButton(title: "Готово") { finishRoom(next: false) }
            }
            HStack(spacing: 10) {
                ScanHUDButton(title: "Следующая комната", icon: "arrow.right") { finishRoom(next: true) }
                ScanHUDButton(title: "Отметить колонну", icon: "rectangle.portrait") { markColumn() }
                    .disabled(here == nil)
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ScanDetectedChip(title: "Стены", count: counts.walls, icon: "square.grid.3x3.fill")
                ScanDetectedChip(title: "Двери", count: counts.doors, icon: "door.left.hand.closed")
                ScanDetectedChip(title: "Окна", count: counts.windows, icon: "window.vertical.closed")
                ScanDetectedChip(title: "Колонны", count: columnMarks.count, icon: "rectangle.portrait.fill")
                if !columnMarks.isEmpty {
                    Button {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { _ = columnMarks.popLast() }
                    } label: {
                        Label("Шаг назад", systemImage: "arrow.uturn.backward").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(minHeight: 38)
                            .glassSurface(in: Capsule(), tone: .dark)
                    }
                    .buttonStyle(.pressScale)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 2)
        }
    }

    /// Отметка колонны: точка в 1,2 м перед телефоном. На проверке скана она станет колонной «?», если скан её не нашёл.
    private func markColumn() {
        guard let here else { return }
        let ahead = SIMD2<Float>(sin(here.heading), -cos(here.heading)) * 1.2
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { columnMarks.append(here.position + ahead) }
        Haptics.success()
        store.track("room_scan_column_mark")
    }

    private var processing: some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                ProgressView().tint(Theme.accent)
                Text("Собираем стены, проёмы и мебель…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .glassSurface(in: Capsule())
            if let error { errorLabel(error).padding(.horizontal, 20) }
            Spacer().frame(height: 60)
        }
    }

    // MARK: Между комнатами

    private var between: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: apartmentName, subtitle: String(format: "Комнат: %lld".tr, saved.count), recording: false, onClose: { close() }) {
                CircleGlassButton("questionmark", label: "Как пользоваться", size: 48, tone: .dark) { showHelp = true }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                ScanMapCard { RoomScanMiniMap(rooms: savedRooms, here: nil).frame(maxWidth: .infinity).frame(height: 150) }
                roomTypePicker
                savedList
                Text("Комната \(saved.count) сохранена. Перейдите в следующую комнату, не закрывая скан, — комнаты встанут на свои места на общем плане.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: "Сканировать комнату \(saved.count + 1)", icon: "viewfinder") { nextRoom() }
                HStack(spacing: 10) {
                    Button { rescanLast() } label: { SecondaryActionLabel(title: "Переснять", icon: "arrow.counterclockwise") }
                    Button { finish() } label: { SecondaryActionLabel(title: "Закончить", icon: "checkmark") }
                }
                .buttonStyle(PremiumPressStyle())
                if let error { errorLabel(error) }
            }
            .padding(18)
            .glassCard(radius: 28)
            .readableWidth(560)
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
    }

    /// Снятые в этом скане комнаты — контуры в общих координатах скана и номер.
    private var savedRooms: [RoomScanMiniMap.Room] {
        saved.enumerated().compactMap { index, id in
            guard let plan = store.floorPlans.first(where: { $0.id == id }) else { return nil }
            let placement = plan.placement ?? .identity
            let points = plan.outline.map { placement.apply($0) }.map { SIMD2(Float($0.x), Float($0.y)) }
            return RoomScanMiniMap.Room(id: id, number: index + 1, outline: points)
        }
    }

    private static let roomTypes: [(String, String, IconPalette)] = [
        ("Комната", "square", .slate), ("Кухня", "fork.knife", .orange), ("Санузел", "drop", .teal), ("Спальня", "bed.double", .violet),
        ("Гостиная", "sofa", .green), ("Детская", "teddybear", .pink), ("Коридор", "arrow.left.and.right", .amber), ("Кабинет", "desktopcomputer", .blue)
    ]

    /// Тип последней комнаты одним касанием: от него зависят дизайн и набор работ в расчёте материалов.
    private var roomTypePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Что это за комната?").font(.captionMedium).foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.roomTypes.indices, id: \.self) { index in
                        let type = Self.roomTypes[index]
                        let current = lastPlan?.name.hasPrefix(type.0.tr) == true
                        GlassChip(type.0, icon: type.1, palette: current ? nil : type.2, selected: current) { rename(lastTo: type.0) }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var lastPlan: FloorPlan? { saved.last.flatMap { id in store.floorPlans.first { $0.id == id } } }

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(saved.enumerated()), id: \.element) { index, id in
                if let plan = store.floorPlans.first(where: { $0.id == id }) {
                    HStack(spacing: 10) {
                        Text("\(index + 1)").font(.caption.weight(.heavy)).foregroundStyle(.white)
                            .frame(width: 22, height: 22).background(Theme.accentGradient, in: Circle())
                        Text(plan.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(Units.area(plan.area)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }

    private func rename(lastTo type: String) {
        guard var plan = lastPlan else { return }
        let sameType = store.floorPlans.filter { $0.apartmentID == plan.apartmentID && $0.id != plan.id && $0.name.hasPrefix(type) }.count
        plan.name = sameType > 0 ? "\(type.tr) \(sameType + 1)" : type.tr
        store.savePlan(plan)
        Haptics.tap()
    }

    /// «Переснять»: последняя комната удаляется и снимается заново в тех же координатах скана.
    private func rescanLast() {
        guard let plan = lastPlan else { return }
        store.deletePlan(plan)
        saved.removeLast()
        nextRoom()
    }

    /// Stops the scan of this room; `next` keeps the AR session for the next room of the apartment.
    private func finishRoom(next: Bool) {
        if next && apartmentID == nil {
            apartmentID = UUID()
            // «Квартира 2» / «Помещение 1» / у дома — «Дом», следующий скан — «Этаж 2».
            let number = store.apartments.count + 1
            apartmentName = store.objectKind.groupName(number, levels: number)
        }
        continuing = next
        command = ScanCommand(action: .stop(keepSession: next), token: command.token + 1)
        phase = .processing
        Haptics.success()
    }

    private func nextRoom() {
        error = nil
        command = ScanCommand(action: .run, token: command.token + 1)
        resetLive()
        phase = .scanning
        store.track("room_scan_next")
    }

    /// С проверки скана: «Переснять» — эта комната не сохраняется и снимается заново в тех же координатах.
    private func rescanCurrent() {
        review = nil
        nextRoom()
    }

    /// Opens what was scanned: the apartment, or the room when there is only one.
    private func finish() {
        if let apartmentID, saved.count < 2 { store.ungroupApartment(apartmentID) }
        let apartment = saved.count >= 2 ? apartmentID : nil
        let room = saved.first
        Haptics.success()
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if let apartment { store.apartmentToOpen = apartment } else if let room { store.planToOpen = room }
        }
    }

    /// Сохранить комнату после проверки (выровненную или как есть) и идти дальше, как раньше.
    private func commit(_ plan: FloorPlan) {
        store.savePlan(plan)
        saved.append(plan.id)
        store.track(apartmentID == nil ? "room_scan_saved" : "apartment_room_saved")
        if !plan.columns.isEmpty { store.track("room_scan_columns") }
        review = nil
        Haptics.success()
        if continuing { phase = .between } else { finish() }
    }

    #if canImport(RoomPlan)
    private func handle(room: CapturedRoom?, error captureError: Error?) {
        guard let room, captureError == nil else {
            error = "Скан не удался: \(captureError?.localizedDescription ?? "нет данных"). Попробуйте ещё раз при лучшем освещении."
            failed()
            return
        }
        let id = UUID()
        var modelName: String? = "room-\(id.uuidString).usdz"
        do {
            let url = try AppStore.planModelFolder().appendingPathComponent(modelName ?? "room.usdz")
            try room.export(to: url, exportOptions: .parametric)
        } catch { modelName = nil }
        let number = apartmentID == nil ? store.floorPlans.count + 1 : saved.count + 1
        var plan = FloorPlanBuilder.fromRoom(room, name: "Комната \(number)", modelFilename: modelName)
        plan.id = id
        plan.apartmentID = apartmentID
        plan.apartmentName = apartmentID == nil ? nil : apartmentName
        guard !plan.walls.isEmpty else {
            error = "Не удалось распознать стены. Обойдите комнату медленнее, захватывая углы."
            failed()
            return
        }
        // Проверка скана: чистка углов и стен, поиск колонн по сетке лидара (в фоне), отметки колонн со скана.
        let anchors = mesh.take()
        review = ScanReviewModel(raw: plan, title: plan.name, floorY: FloorPlanBuilder.floorLevel(of: room), marks: columnMarks) {
            anchors.map(LidarScanModel.chunk)
        }
        phase = .review
        Haptics.success()
    }

    /// A room that did not work: scan it again in the same session, or start over when nothing is saved yet.
    private func failed() {
        if saved.isEmpty { phase = .intro }
        else if continuing { phase = .between }
        else { finish() }
    }
    #endif
}

#if canImport(RoomPlan)
/// Куски сетки лидара из AR‑сессии RoomPlan, взятые перед остановкой скана комнаты: по ним ищутся колонны и пилоны.
final class RoomScanMeshSink {
    private var anchors: [ARMeshAnchor] = []
    func keep(_ anchors: [ARMeshAnchor]) { self.anchors = anchors }
    func take() -> [ARMeshAnchor] {
        defer { anchors = [] }
        return anchors
    }
}

/// Wraps Apple's RoomCaptureView (live scan UI with the growing 3D model).
struct RoomCaptureRepresentable: UIViewRepresentable {
    let command: ScanCommand
    let voice: HouseScanVoice
    var sink: RoomScanMeshSink? = nil
    var onPosition: ((position: SIMD2<Float>, heading: Float)) -> Void = { _ in }
    /// Подсказка RoomPlan простыми словами; nil — всё хорошо.
    var onInstruction: (String?) -> Void = { _ in }
    /// Сколько стен, дверей и окон уже найдено.
    var onUpdate: (RoomScanCounts) -> Void = { _ in }
    let onResult: (CapturedRoom?, Error?) -> Void

    func makeCoordinator() -> RoomScanCoordinator { RoomScanCoordinator() }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        context.coordinator.onResult = onResult
        context.coordinator.onInstruction = onInstruction
        context.coordinator.onUpdate = onUpdate
        context.coordinator.voice = voice
        voice.prepare()
        view.delegate = context.coordinator
        view.captureSession.delegate = context.coordinator
        // Положение для мини‑карты — 4 раза в секунду из AR‑сессии RoomPlan (те же координаты, что у комнат).
        let session = view.captureSession.arSession
        let report = onPosition
        context.coordinator.positionTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard let transform = session.currentFrame?.camera.transform else { return }
            let p = transform.columns.3
            let forward = -transform.columns.2
            report((SIMD2(p.x, p.z), atan2(forward.x, -forward.z)))
        }
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        context.coordinator.token = command.token
        context.coordinator.stopped = false
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {
        context.coordinator.onResult = onResult
        context.coordinator.onInstruction = onInstruction
        context.coordinator.onUpdate = onUpdate
        guard command.token != context.coordinator.token else { return }
        context.coordinator.token = command.token
        switch command.action {
        case .run:
            context.coordinator.stopped = false
            view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        case .stop(let keepSession):
            guard !context.coordinator.stopped else { return }
            context.coordinator.stopped = true
            // Сетка лидара до остановки — для поиска колонн (если сессия RoomPlan её строит; нет — колонны ищутся по стенам).
            sink?.keep(view.captureSession.arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? [])
            // Keeping the AR session puts the next room in the same coordinates (RoomPlan, iOS 17).
            view.captureSession.stop(pauseARSession: !keepSession)
        }
    }

    static func dismantleUIView(_ view: RoomCaptureView, coordinator: RoomScanCoordinator) {
        if !coordinator.stopped { view.captureSession.stop() }
        coordinator.positionTimer?.invalidate()
        Task { @MainActor in coordinator.voice?.stop() }
    }
}

final class RoomScanCoordinator: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    var onResult: ((CapturedRoom?, Error?) -> Void)?
    var onInstruction: ((String?) -> Void)?
    var onUpdate: ((RoomScanCounts) -> Void)?
    /// Голос: подсказки RoomPlan проговариваются — смотрите на комнату, а не в экран.
    var voice: HouseScanVoice?
    var positionTimer: Timer?
    private var lastPhrase: String?
    private var lastCounts = RoomScanCounts()

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        let phrase: String?
        switch instruction {
        case .moveCloseToWall: phrase = "Подойдите ближе к стене"
        case .moveAwayFromWall: phrase = "Отойдите от стены"
        case .slowDown: phrase = "Медленнее"
        case .turnOnLight: phrase = "Включите свет — темно"
        case .lowTexture: phrase = "Мало деталей — наведите камеру на стену с предметами"
        case .normal: phrase = nil
        @unknown default: phrase = nil
        }
        if phrase != lastPhrase {
            lastPhrase = phrase
            let callback = onInstruction
            DispatchQueue.main.async { callback?(phrase) }
        }
        guard let phrase else { return }
        let voice = voice
        Task { @MainActor in voice?.speak(phrase) }
    }

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let counts = RoomScanCounts(walls: room.walls.count, doors: room.doors.count, windows: room.windows.count)
        guard counts != lastCounts else { return }
        lastCounts = counts
        let callback = onUpdate
        DispatchQueue.main.async { callback?(counts) }
    }

    var stopped = false
    /// The last command acted on.
    var token = 0

    override init() { super.init() }
    required init?(coder: NSCoder) { super.init() }
    func encode(with coder: NSCoder) {}

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool { true }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        let callback = onResult
        DispatchQueue.main.async { callback?(processedResult, error) }
    }
}
#endif

// MARK: - Проверка скана: выровненный контур, колонны и пилоны, сверка с рулеткой

/// Проверка комнаты после скана. Всё необязательно: «Сохранить как есть» сохраняет план без чистки.
@MainActor final class ScanReviewModel: ObservableObject {
    enum Stage: Equatable { case cleaning, columns, ready }

    /// План сразу после скана (normalize), без чистки.
    let raw: FloorPlan
    let title: String
    @Published var plan: FloorPlan
    @Published var report = PlanCleanup.Report()
    @Published var stage: Stage = .cleaning
    @Published var selected: UUID?
    /// Ошибка правки колонны или сверки (текст из Core).
    @Published var message: String?
    /// Итог сверки с рулеткой: на сколько процентов поправлен масштаб.
    @Published var calibrationNote: String?
    @Published var foundColumns = 0

    init(raw: FloorPlan, title: String, floorY: Float = 0, marks: [SIMD2<Float>] = [], chunks: @escaping () -> [LidarChunk] = { [] }) {
        self.raw = raw
        self.title = title
        self.plan = raw
        run(floorY: floorY, marks: marks, chunks: chunks)
    }

    /// Чистка и поиск колонн — не на главном потоке: сначала выровненный контур, затем колонны.
    private func run(floorY: Float, marks: [SIMD2<Float>], chunks: @escaping () -> [LidarChunk]) {
        let raw = raw
        Task.detached(priority: .userInitiated) { [weak self] in
            let cleaned = PlanCleanup.clean(raw)
            await MainActor.run { [weak self] in
                guard let self else { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
                    self.plan = cleaned.plan
                    self.report = cleaned.report
                    self.stage = .columns
                }
            }
            let points = ColumnFinder.surfacePoints(chunks())
            let found = ColumnFinder.find(in: points, plan: cleaned.plan, floorY: floorY)
            await MainActor.run { [weak self] in
                self?.finishColumns(found, marks: marks)
            }
        }
    }

    private func finishColumns(_ found: [PlanColumn], marks: [SIMD2<Float>]) {
        var edited = plan
        var added = 0
        for column in found {
            if let next = try? PlanEditor.addColumn(edited, column) { edited = next; added += 1 }
        }
        // Отметки со скана, которых сетка не подтвердила, — колонны 40 × 40 с «?»: размер стоит сверить.
        for mark in marks {
            let scanPoint = PlanPoint(x: Double(mark.x), y: Double(mark.y))
            let point = edited.placement?.unapply(scanPoint) ?? scanPoint
            let near = edited.columns.contains { ($0.center - point).dot($0.center - point) < 0.7 * 0.7 }
            guard !near else { continue }
            let column = PlanColumn(center: point, width: 0.4, depth: 0.4, source: .manual, needsCheck: true)
            if let next = try? PlanEditor.addColumn(edited, column) { edited = next; added += 1 }
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            plan = edited
            foundColumns = added
            stage = .ready
        }
        if added > 0 { Haptics.success() }
    }

    var columnsInPlan: [PlanColumn] { plan.columns }
    var needsCheckCount: Int { plan.columns.filter(\.needsCheck).count }

    func select(_ id: UUID?) {
        Haptics.selection()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selected = selected == id ? nil : id }
    }

    func confirm(_ id: UUID) {
        guard var column = plan.columns.first(where: { $0.id == id }) else { return }
        column.needsCheck = false
        update(column)
        Haptics.success()
    }

    func resize(_ id: UUID, width: Double? = nil, depth: Double? = nil) {
        guard var column = plan.columns.first(where: { $0.id == id }) else { return }
        if let width { column.width = width }
        if let depth { column.depth = column.shape == .round ? column.width : depth }
        column.needsCheck = false
        update(column)
    }

    private func update(_ column: PlanColumn) {
        do {
            let next = try PlanEditor.updateColumn(plan, column)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { plan = next }
            message = nil
        } catch {
            message = error.localizedDescription
            Haptics.warning()
        }
    }

    func delete(_ id: UUID) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            plan = PlanEditor.removeColumn(plan, id: id)
            if selected == id { selected = nil }
        }
        Haptics.tap()
    }

    /// «+ Колонна» — 40 × 40 в середине комнаты; «+ Пилон» — 40 × 20 у ближайшей стены.
    func add(pilaster: Bool) {
        let b = plan.bounds
        let shift = Double(plan.columns.count % 4) * 0.35
        var column = PlanColumn(center: PlanPoint(x: (b.minX + b.maxX) / 2 + shift, y: (b.minY + b.maxY) / 2 + shift),
                                width: 0.4, depth: pilaster ? 0.2 : 0.4, attached: pilaster, source: .manual)
        if pilaster { column = PlanEditor.snapToWall(column, in: plan) }
        do {
            let next = try PlanEditor.addColumn(plan, column)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                plan = next
                selected = next.columns.last?.id
            }
            message = nil
            Haptics.success()
        } catch {
            message = error.localizedDescription
            Haptics.warning()
        }
    }

    var walls: [WallSide] { PlanWalls.numbered(plan) }

    /// Сверка с рулеткой: стена `number` на самом деле `measured` м. Больше 5 % — текст предупреждения из Core.
    func calibrate(wall number: Int, measured: Double) {
        do {
            let result = try PlanEditor.calibrated(plan, wall: number, measured: measured)
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { plan = result.plan }
            let percent = (result.factor - 1) * 100
            calibrationNote = abs(percent) < 0.05
                ? "Скан совпал с рулеткой — план и так точный.".tr
                : String(format: "Масштаб плана поправлен на %@ %%".tr, String(format: "%+.1f", percent))
            message = nil
            Haptics.success()
        } catch {
            calibrationNote = nil
            message = error.localizedDescription
            Haptics.warning()
        }
    }

    static func columnName(_ column: PlanColumn) -> String {
        let size = column.shape == .round
            ? String(format: "⌀ %lld см".tr, Int((column.width * 100).rounded()))
            : String(format: "%lld × %lld см".tr, Int((column.width * 100).rounded()), Int((column.depth * 100).rounded()))
        return (column.attached ? "Пилон".tr : "Колонна".tr) + " " + size
    }
}

/// Экран «Проверка скана» (макет out-v2-review): контур скана пунктиром и выровненный план, колонны с «?», инструменты
/// «+ Колонна / + Пилон», «Сверить с рулеткой». «Всё верно — сохранить план» или «Сохранить как есть».
struct ScanReviewView: View {
    @ObservedObject var model: ScanReviewModel
    let onSave: (FloorPlan) -> Void
    var onRescan: (() -> Void)? = nil
    @State private var showTape = false
    @State private var tapeWall = 1
    @State private var tapeText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                planCard.appearStagger(index: 1)
                fixesRow.appearStagger(index: 2)
                columnsCard.appearStagger(index: 3)
                tapeCard.appearStagger(index: 4)
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.danger)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
            .readableWidth(680)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .screenBackground()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.message)
    }

    // MARK: Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let onRescan {
                    Button { Haptics.tap(); onRescan() } label: {
                        Label("Переснять", systemImage: "chevron.left").font(.headline).foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.pressScale)
                }
                Spacer()
                KickerLabel(model.title, icon: "viewfinder")
            }
            Text("Проверка скана").screenTitleStyle()
            Text(summary).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
    }

    private var summary: String {
        switch model.stage {
        case .cleaning: return "Выпрямляем углы и сшиваем стены…".tr
        case .columns: return "Углы выровнены. Ищем колонны и пилоны по сетке лидара…".tr
        case .ready:
            let base = model.report.isEmpty ? "Скан ровный — править нечего.".tr : "Выпрямили углы и сшили стены.".tr
            let count = model.columnsInPlan.count
            if count == 0 { return base + " " + "Колонн не нашли — добавьте их, если они есть.".tr }
            return base + " " + String(format: "Колонн и пилонов: %lld — проверьте, всё ли верно.".tr, count)
        }
    }

    // MARK: План

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScanReviewPlan(plan: model.plan, rawOutline: model.report.rawOutline, selected: model.selected,
                           highlightWall: showTape ? tapeWall : nil) { id in model.select(id) }
                .frame(height: 320)
                // Стены рисуются и выпрямляются, на углах — галочки, колонны «выпрыгивают» (≤ 0,9 с).
                .overlay { WowScanReveal(plan: model.plan, rawOutline: model.report.rawOutline, ready: model.stage != .cleaning) }
                .overlay(alignment: .topTrailing) {
                    if model.stage != .ready {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(Theme.accent)
                            Text(model.stage == .cleaning ? "Выравниваем…" : "Ищем колонны…").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .glassSurface(in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                    }
                }
            HStack(spacing: 16) {
                legend(dashed: true, title: "как снял iPhone")
                legend(dashed: false, title: "после выравнивания")
                Spacer(minLength: 0)
                Text(String(format: "%@ · без колонн %@".tr, Units.area(model.plan.area), Units.area(model.plan.netFloorArea)))
                    .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(16)
        .softCard(radius: 30, raised: true)
    }

    private func legend(dashed: Bool, title: String) -> some View {
        HStack(spacing: 6) {
            Path { p in p.move(to: CGPoint(x: 0, y: 2)); p.addLine(to: CGPoint(x: 18, y: 2)) }
                .stroke(dashed ? ScanReviewPlan.rawColor : Theme.ink, style: StrokeStyle(lineWidth: dashed ? 2 : 4, dash: dashed ? [4, 3] : []))
                .frame(width: 18, height: 4)
            Text(title.tr).font(.caption.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }

    private var fixesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                fix(String(format: "Углы 90°: %lld".tr, model.report.squaredCorners))
                fix(String(format: "Стыки сшиты: %lld".tr, model.report.joinedCorners))
                fix(String(format: "Изломы убраны: %lld".tr, model.report.removedJitter))
                if model.report.columnsFromWalls > 0 { fix(String(format: "Колонны из стен: %lld".tr, model.report.columnsFromWalls)) }
            }
            .padding(.vertical, 4)
        }
        .opacity(model.stage == .cleaning ? 0.4 : 1)
    }

    private func fix(_ title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Theme.accentGradient, in: Circle())
            Text(title).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
        }
        .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
        .softCard(radius: 20)
    }

    // MARK: Колонны

    private var columnsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Колонны и пилоны").font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                if model.needsCheckCount > 0 {
                    StatusTag(String(format: "Сверить: %lld".tr, model.needsCheckCount), kind: .warning, icon: "questionmark")
                }
            }
            .padding(16)
            ForEach(Array(model.columnsInPlan.enumerated()), id: \.element.id) { index, column in
                Divider().overlay(Theme.hairline).padding(.leading, 82)
                columnRow(column).appearStagger(index: index)
            }
            if model.stage != .ready {
                Divider().overlay(Theme.hairline)
                HStack(spacing: 14) {
                    SkeletonBlock(height: 44, width: 44, radius: 14)
                    VStack(alignment: .leading, spacing: 6) { SkeletonBlock(height: 14, width: 160); SkeletonBlock(height: 10, width: 110) }
                }
                .padding(16)
            }
            Divider().overlay(Theme.hairline)
            HStack(spacing: 10) {
                GlassChip("Колонна", icon: "plus") { model.add(pilaster: false) }
                GlassChip("Пилон", icon: "plus") { model.add(pilaster: true) }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .softCard(radius: 26)
    }

    private func columnRow(_ column: PlanColumn) -> some View {
        let isSelected = model.selected == column.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Button { model.select(column.id) } label: {
                    HStack(spacing: 14) {
                        GradientIconTile(column.attached ? "rectangle.leadinghalf.filled" : "rectangle.portrait.fill",
                                         palette: column.needsCheck ? .amber : .slate, size: 46, selected: isSelected)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ScanReviewModel.columnName(column)).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                                .contentTransition(.numericText())
                            Text(columnSubtitle(column)).font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if column.needsCheck {
                    Button { model.confirm(column.id) } label: {
                        Text("Верно").font(.caption.weight(.bold)).foregroundStyle(Color(red: 0.6, green: 0.38, blue: 0))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color(red: 1, green: 0.93, blue: 0.78), in: Capsule())
                    }
                    .buttonStyle(.pressScale)
                } else {
                    Image(systemName: "checkmark").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accent)
                        .frame(width: 34, height: 34).background(Theme.accentTint, in: Circle())
                        .transition(.scale.combined(with: .opacity))
                }
            }
            if isSelected { columnEditor(column).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(isSelected ? Theme.accentTint.opacity(0.5) : Color.clear)
    }

    private func columnSubtitle(_ column: PlanColumn) -> String {
        let source = column.source == .scan ? "нашёл скан".tr : "добавлено вручную".tr
        return column.needsCheck ? source + " · " + "сверьте размер рулеткой".tr : source
    }

    private func columnEditor(_ column: PlanColumn) -> some View {
        VStack(spacing: 10) {
            sizeStepper(column.attached ? "Вдоль стены" : "Ширина", value: column.width) { model.resize(column.id, width: $0) }
            if column.shape != .round {
                sizeStepper(column.attached ? "От стены" : "Глубина", value: column.depth) { model.resize(column.id, depth: $0) }
            }
            Button(role: .destructive) { model.delete(column.id) } label: {
                Label("Удалить", systemImage: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.pressScale)
        }
        .padding(.leading, 60)
    }

    private func sizeStepper(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        let cm = Int((value * 100).rounded())
        return HStack {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink)
            Spacer()
            Text(String(format: "%lld см".tr, cm)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: Double(cm)))
            Stepper("", value: Binding(get: { cm }, set: { set(Double($0) / 100) }), in: 5...200, step: 5).labelsHidden()
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .fieldSurface(14)
    }

    // MARK: Рулетка

    private var tapeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.selection()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showTape.toggle() }
                if let first = model.walls.first, !model.walls.contains(where: { $0.number == tapeWall }) { tapeWall = first.number }
            } label: {
                HStack(spacing: 14) {
                    GradientIconTile("ruler", palette: .blue, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Сверить с рулеткой").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                        Text(model.calibrationNote ?? "Измерьте одну стену — план подгонится по ней".tr)
                            .font(.caption).foregroundStyle(model.calibrationNote == nil ? Theme.muted : Theme.success)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(showTape ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showTape { tapeForm.transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .padding(16)
        .softCard(radius: 26)
    }

    private var measured: Double? {
        Double(tapeText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    private var tapeForm: some View {
        let walls = model.walls
        let side = walls.first { $0.number == tapeWall }
        return VStack(alignment: .leading, spacing: 10) {
            Menu {
                ForEach(walls, id: \.number) { wall in
                    Button(String(format: "Стена %lld · %@".tr, wall.number, Units.length(wall.length))) { tapeWall = wall.number }
                }
            } label: {
                HStack {
                    Text(side.map { String(format: "Стена %lld · %@".tr, $0.number, Units.length($0.length)) } ?? "Выберите стену".tr)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .padding(14).fieldSurface(14)
            }
            TextField("По рулетке, м — например, 4,82", text: $tapeText)
                .keyboardType(.decimalPad)
                .font(.body.monospacedDigit())
                .padding(14).fieldSurface(14, focused: !tapeText.isEmpty)
            if let side, let measured, measured > 0 {
                let percent = (measured / max(0.01, side.length) - 1) * 100
                Label(String(format: "Разница со сканом: %@ %%".tr, String(format: "%+.1f", percent)),
                      systemImage: abs(percent) <= 5 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(abs(percent) <= 5 ? Theme.success : Theme.danger)
                    .contentTransition(.numericText(value: percent))
            }
            Button {
                guard let measured else { return }
                model.calibrate(wall: tapeWall, measured: measured)
            } label: {
                SecondaryActionLabel(title: "Подогнать план", icon: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(measured == nil || side == nil)
            .opacity(measured == nil || side == nil ? 0.5 : 1)
        }
    }

    // MARK: Низ

    private var bottomBar: some View {
        VStack(spacing: 6) {
            PrimaryButton(title: "Всё верно — сохранить план", icon: "checkmark") { onSave(model.plan) }
                .disabled(model.stage == .cleaning)
            Button { Haptics.tap(); onSave(model.raw) } label: {
                Text("Сохранить как есть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .tapArea(4, .vertical)
            }
            .buttonStyle(.pressScale)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 6)
        .readableWidth(680)
        .background {
            LinearGradient(colors: [Theme.meshBase.opacity(0), Theme.meshBase.opacity(0.94), Theme.meshBase], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}

/// Рисунок плана для проверки: пол «паркетом», выровненные стены, пунктир скана, проёмы, колонны с «?», номера стен.
struct ScanReviewPlan: View {
    let plan: FloorPlan
    let rawOutline: [PlanPoint]
    var selected: UUID? = nil
    var highlightWall: Int? = nil
    var onTap: (UUID) -> Void = { _ in }

    static let rawColor = Color(red: 0.95, green: 0.55, blue: 0.16)
    private static let floor = Color(red: 0.925, green: 0.835, blue: 0.69)
    private static let plank = Color(red: 0.85, green: 0.74, blue: 0.58)

    /// Вписывание плана в рисунок (метры → точки), общее для Canvas и кнопок колонн.
    struct Fit {
        let k: Double
        let minX: Double
        let minY: Double
        let dx: Double
        let dy: Double
        init(points: [PlanPoint], size: CGSize, pad: Double = 34) {
            let xs = points.map(\.x), ys = points.map(\.y)
            let minX = xs.min() ?? 0, maxX = xs.max() ?? 1, minY = ys.min() ?? 0, maxY = ys.max() ?? 1
            let w = max(0.5, maxX - minX), h = max(0.5, maxY - minY)
            let k = min((Double(size.width) - pad * 2) / w, (Double(size.height) - pad * 2) / h)
            self.k = max(1, k)
            self.minX = minX
            self.minY = minY
            dx = (Double(size.width) - w * self.k) / 2
            dy = (Double(size.height) - h * self.k) / 2
        }
        func callAsFunction(_ p: PlanPoint) -> CGPoint { CGPoint(x: dx + (p.x - minX) * k, y: dy + (p.y - minY) * k) }
        func path(_ points: [PlanPoint], closed: Bool = true) -> Path {
            var path = Path()
            guard let first = points.first else { return path }
            path.move(to: self(first))
            for p in points.dropFirst() { path.addLine(to: self(p)) }
            if closed { path.closeSubpath() }
            return path
        }
    }

    var body: some View {
        GeometryReader { geo in
            let outline = plan.outline
            let fit = Fit(points: outline + rawOutline + plan.columns.flatMap(\.footprint), size: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(&context, fit: fit, outline: outline) }
                ForEach(plan.columns) { column in
                    let c = fit(column.center)
                    Button { onTap(column.id) } label: {
                        ZStack {
                            Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                            if column.needsCheck {
                                Text("?").font(.caption.weight(.heavy)).foregroundStyle(Theme.ink)
                                    .frame(width: 22, height: 22)
                                    .background(Color(red: 1, green: 0.78, blue: 0.2), in: Circle())
                                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                                    .offset(x: 16, y: -16)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .position(c)
                    .accessibilityLabel(Text(ScanReviewModel.columnName(column)))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func draw(_ context: inout GraphicsContext, fit: Fit, outline: [PlanPoint]) {
        guard outline.count >= 3 else { return }
        let floorPath = fit.path(outline)
        context.fill(floorPath, with: .color(Self.floor))
        var planks = context
        planks.clip(to: floorPath)
        let rect = floorPath.boundingRect
        var lines = Path()
        var y = rect.minY + 11
        while y < rect.maxY { lines.move(to: CGPoint(x: rect.minX, y: y)); lines.addLine(to: CGPoint(x: rect.maxX, y: y)); y += 11 }
        planks.stroke(lines, with: .color(Self.plank.opacity(0.6)), lineWidth: 0.7)
        // Пунктир скана до чистки.
        if rawOutline.count >= 3 {
            context.stroke(fit.path(rawOutline), with: .color(Self.rawColor), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: [6, 4]))
        }
        // Выровненные стены.
        context.stroke(floorPath, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 7, lineJoin: .miter))
        // Окна и двери поверх стен.
        for segment in plan.segments where segment.kind != .wall {
            var path = Path(); path.move(to: fit(segment.start)); path.addLine(to: fit(segment.end))
            switch segment.kind {
            case .window:
                context.stroke(path, with: .color(.white), lineWidth: 7)
                context.stroke(path, with: .color(Theme.sky.opacity(0.75)), lineWidth: 3)
            case .door, .opening:
                context.stroke(path, with: .color(Self.floor), lineWidth: 8)
                context.stroke(path, with: .color(Theme.muted), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            case .wall: break
            }
        }
        // Колонны и пилоны.
        for column in plan.columns {
            let path = fit.path(column.footprint)
            context.fill(path, with: .color(Theme.ink))
            if column.id == selected {
                context.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
                context.stroke(path, with: .color(.white), lineWidth: 1.5)
            }
            let label = String(format: "%lld×%lld", Int((column.width * 100).rounded()), Int((column.depth * 100).rounded()))
            context.draw(Text(label).font(.system(size: 10, weight: .bold)).foregroundColor(Theme.ink),
                         at: CGPoint(x: fit(column.center).x, y: path.boundingRect.maxY + 9))
        }
        // Номера и длины стен.
        for wall in PlanWalls.numbered(plan) {
            let mid = fit(wall.point(wall.length / 2, offset: 0.28))
            let on = wall.number == highlightWall
            if on {
                var path = Path(); path.move(to: fit(wall.start)); path.addLine(to: fit(wall.end))
                context.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            }
            let r: CGFloat = 9
            context.fill(Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2)), with: .color(on ? Theme.accent : .white))
            context.draw(Text("\(wall.number)").font(.system(size: 10, weight: .heavy)).foregroundColor(on ? .white : Theme.ink), at: mid)
        }
        let b = plan.bounds
        context.draw(Text(Units.length(b.maxX - b.minX)).font(.system(size: 12, weight: .bold)).foregroundColor(Theme.ink),
                     at: CGPoint(x: (fit(PlanPoint(x: b.minX, y: b.maxY)).x + fit(PlanPoint(x: b.maxX, y: b.maxY)).x) / 2,
                                 y: fit(PlanPoint(x: b.minX, y: b.maxY)).y + 18))
    }
}

extension ScanReviewModel {
    /// Пример для снимков экрана: гостиная 6,2 × 5,2 м со слегка кривым сканом, два окна, дверь, колонна и пилон с «?».
    static func sample() -> ScanReviewModel {
        let corners = [PlanPoint(x: 0, y: 0.02), PlanPoint(x: 6.21, y: -0.03), PlanPoint(x: 6.18, y: 5.2), PlanPoint(x: 0.03, y: 5.22)]
        var segments: [PlanSegment] = corners.indices.map { i in
            PlanSegment(kind: .wall, start: corners[i], end: corners[(i + 1) % corners.count], height: 2.7)
        }
        segments.append(PlanSegment(kind: .window, start: PlanPoint(x: 1.2, y: 0.01), end: PlanPoint(x: 2.6, y: -0.01), height: 1.5))
        segments.append(PlanSegment(kind: .window, start: PlanPoint(x: 3.6, y: -0.01), end: PlanPoint(x: 5.0, y: -0.02), height: 1.5))
        segments.append(PlanSegment(kind: .door, start: PlanPoint(x: 6.19, y: 3.6), end: PlanPoint(x: 6.18, y: 4.5), height: 2.1))
        var plan = FloorPlan(name: "Гостиная", source: .lidar, segments: segments, objects: [], floorPolygon: corners, ceilingHeight: 2.7, modelFilename: nil)
        plan.columns = [
            PlanColumn(center: PlanPoint(x: 3.9, y: 2.6), width: 0.4, depth: 0.4, source: .scan),
            PlanColumn(center: PlanPoint(x: 0.1, y: 3.9), width: 0.3, depth: 0.15, rotation: .pi / 2, attached: true, source: .scan, needsCheck: true)
        ]
        return ScanReviewModel(raw: FloorPlanBuilder.normalize(plan), title: "Гостиная")
    }
}

/// Проверка скана на примере — для снимков экрана и показа без лидара.
struct ScanReviewDemoView: View {
    @StateObject private var model = ScanReviewModel.sample()
    var body: some View {
        ScanReviewView(model: model, onSave: { _ in }, onRescan: {})
    }
}

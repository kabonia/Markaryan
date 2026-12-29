import SwiftUI
import PhotosUI

// MARK: - «Стена А» — место `.wall(комната, номер)`
// Стена как её видно из комнаты: длина, окна и двери, материал, что внутри по схеме объекта и фото до закрытия. Геометрия —
// Core (`RoomWalls`, `WallGuide`, `WallTiling`), схема — та же, что в «Электрика и трубы».

struct RoomWallPage: View {
    let planID: UUID
    let wall: Int

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var side = Side.wall
    @State private var guide: WallGuide?
    @State private var traces: [RoomWallTrace] = []
    @State private var fixing = false
    @State private var camera = false
    @State private var shot: UIImage?
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var tagging: PhotoSheetItem?
    @State private var viewing: ProjectPhoto?
    @State private var file: SharedFile?
    @State private var lens = false
    @State private var live = false
    /// Что спросили на развёртке: точка и ответ.
    @State private var asked: WallGuide.Point?
    @State private var probe: WallProbe?

    enum Side: Hashable { case wall, inside }

    var body: some View {
        Group {
            if let plan = store.floorPlans.first(where: { $0.id == planID }), let shown = RoomWalls.list(plan).first(where: { $0.index == wall }) {
                page(plan, shown)
            } else {
                MaketEmptyState(symbol: "square.split.bottomrightquarter", title: "Этой стены больше нет", text: "Комнату пересняли или удалили.",
                                button: "Назад", icon: "arrow.left", page: true) { dismiss() }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Стена")
    }

    private func page(_ plan: FloorPlan, _ shown: RoomWall) -> some View {
        let photos = store.projectPhotos.filter { $0.roomID == planID && $0.wall == wall }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                drawing(plan, shown)
                MaketSegments(selection: $side, items: [(.wall, "Стена", nil), (.inside, "Внутри стены", nil)], fill: true)
                if side == .wall { outside(plan, shown) } else { inside(shown) }
                photoBlock(photos)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: MaketWalls.title(wall, length: shown.length), subtitle: plan.name.tr + " · " + shown.mark.title.tr, back: { dismiss() }) {
                Button { send(plan, shown) } label: { Label("Отправить схему", systemImage: "paperplane") }
                Button { open(.room(planID)) } label: { Label("Открыть комнату", systemImage: "square.split.bottomrightquarter") }
                Button { open(.networksRoom(planID)) } label: { Label("Электрика и трубы", systemImage: "bolt.horizontal") }
            }
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            if side == .wall {
                PrimaryButton(title: "Исправить размер", icon: "ruler") { fixing = true }
            } else {
                PrimaryButton(title: "Снять стену до закрытия", icon: "camera") { takePhoto() }
            }
        }
        .task(id: "\(wall)|\(plan.lookStamp)") { await look(plan, shown) }
        .sheet(isPresented: $fixing) { ruler(plan, shown) }
        .sheet(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .onChange(of: shot) { _, image in if let image { shot = nil; tag(image) } }
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in Task { await take(item) } }
        .sheet(item: $tagging) { MaketPhotoTagSheet(image: $0.image, room: planID, wall: wall, hidden: side == .inside).presentationDetents([.medium, .large]) }
        .fullScreenCover(item: $viewing) { MaketPhotoViewer(photoID: $0.id, among: photos.map(\.id)) }
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
        .fullScreenCover(isPresented: $lens) {
            if let pair = store.wallLens(planID, wall: wall) { RoomWallLens(room: plan.name.tr, opened: pair.open, now: pair.now) }
        }
        .fullScreenCover(isPresented: $live) { WallLensLive(photos: store.openWallPhotos(planID, wall: wall)) }
    }

    // MARK: Развёртка

    private func drawing(_ plan: FloorPlan, _ shown: RoomWall) -> some View {
        let count = RoomWalls.list(plan).count
        return ZStack {
            canvas(plan, shown)
                .overlay {
                    if side == .inside, let guide, !guide.isEmpty {
                        GeometryReader { box in
                            Color.clear.contentShape(Rectangle()).onTapGesture { place in
                                asked = RoomWallDrawing.place(shown, at: place, in: box.size)
                                probe = asked.map { WallProbe(at: $0, lines: guide.lines, length: shown.length, height: shown.height) }
                                if probe?.isClose == true { Haptics.warning() } else { Haptics.selection() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 34)
            HStack {
                CircleGlassButton("chevron.left", label: "Стена слева") { step(-1, count) }
                Spacer(minLength: 0)
                CircleGlassButton("chevron.right", label: "Стена справа") { step(1, count) }
            }
        }
        .frame(height: 250)
        .animation(.snappy, value: wall)
    }

    private func canvas(_ plan: FloorPlan, _ shown: RoomWall) -> RoomWallDrawing {
        let within = side == .inside
        return RoomWallDrawing(wall: shown, tiling: within ? nil : WallTiling.of(plan, works: store.roomWorks(for: planID)),
                               traces: within ? traces : [], guide: within ? guide : nil, asked: within ? asked : nil, probe: within ? probe : nil)
    }

    private func step(_ by: Int, _ count: Int) {
        guard count > 0 else { return }
        Haptics.selection()
        guide = nil
        traces = []
        (asked, probe) = (nil, nil)
        // Соседняя стена — на этой же странице: «Назад» ведёт в комнату.
        open(.wall(planID, (wall + by + count) % count))
    }

    // MARK: «Стена»

    @ViewBuilder private func outside(_ plan: FloorPlan, _ shown: RoomWall) -> some View {
        measure(plan)
        if !shown.openings.isEmpty {
            DesignBlock(title: "Окна и двери") {
                ForEach(shown.openings) { opening in
                    HStack(alignment: .firstTextBaseline) {
                        Text(RoomWallText.title(opening.kind).tr).font(.headline).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(verbatim: Units.length(opening.width) + " × " + Units.length(opening.height)).font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
                            Text(verbatim: String(format: "от левого угла %@".tr, Units.length(shown.fromLeft(opening).from))).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        MaketActionGroup {
            NavigationLink { PlaceStep { WallMaterialView(planID: planID, wall: wall) } } label: {
                MaketActionRowLabel(symbol: "square.grid.3x3", title: "Материал", detail: "плитка, обои или краска: сколько купить и цена", separator: true, clip: "tiles")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            MaketActionRow(symbol: "paperplane", title: "Отправить схему", detail: "стена с размерами — картинкой", clip: "send") { send(plan, shown) }
        }
    }

    /// Сверена ли эта стена рулеткой; нет — чем её мерили.
    private func measure(_ plan: FloorPlan) -> some View {
        let check = MeasureReport(plan).checked.contains(wall) ? plan.measure?.checks.last { $0.wall == wall } : nil
        let text = check.map { String(format: "Сверено рулеткой %@".tr, $0.date.formatted(.dateTime.day().month(.wide))) } ?? MeasureWords.title(MeasureReport(plan))
        return HStack(spacing: 10) {
            Image(systemName: check == nil ? "ruler" : "checkmark.seal.fill").font(.headline).foregroundStyle(check == nil ? Theme.muted : Theme.success).accessibilityHidden(true)
            Text(verbatim: text).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func ruler(_ plan: FloorPlan, _ shown: RoomWall) -> some View {
        MaketNumberSheet(title: String(format: "%@: длина".tr, MaketWalls.title(wall)), hint: "от угла до угла по рулетке", initial: shown.length) { value in
            guard let done = MaketTape.check(plan, wall: wall, length: value) else { return false }
            store.savePlan(done.plan)
            UndoCenter.shared.offer(MeasureWords.outcome(done.outcome, wall: wall)) { [weak store] in store?.savePlan(plan) }
            return true
        }
    }

    // MARK: «Внутри стены»

    @ViewBuilder private func inside(_ shown: RoomWall) -> some View {
        let opened = store.openWallPhotos(planID, wall: wall)
        if let probe { answer(probe) }
        if CameraStage.isSupported, !opened.isEmpty {
            MaketActionGroup {
                MaketActionRow(symbol: "viewfinder", title: "Лупа на стене", detail: "наведите iPhone — в круге ваше фото до отделки") { live = true }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if guide == nil { ProgressView() }
                Text(verbatim: WallGuide.title(guide)).font(.title3.weight(.semibold)).foregroundStyle(guide?.isEmpty == true ? Theme.muted : Theme.ink)
            }
            if let drops = guide?.dropsText { Text(verbatim: drops).font(.headline).foregroundStyle(Theme.ink) }
            if !legend.isEmpty { colors }
            if guide?.isEmpty == false, probe == nil { Text("Коснитесь места на рисунке — скажем, что рядом и куда отступить.").font(.subheadline).foregroundStyle(Theme.muted) }
            // Крупно и всегда: это расчёт, а не разрешение сверлить.
            Label(WallGuide.note.tr, systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(Theme.warning)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        if store.wallLens(planID, wall: wall) != nil {
            MaketActionGroup {
                MaketActionRow(symbol: "magnifyingglass", title: "Заглянуть в стену", detail: "лупой по вашему фото до отделки") { lens = true }
            }
        }
    }

    /// «Труба в 12 см. Отступите вправо на 5 см» — по схеме, поэтому с тем же предупреждением.
    private func answer(_ probe: WallProbe) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: probe.isClose ? "exclamationmark" : "scope").font(.headline).foregroundStyle(probe.isClose ? Theme.danger : Theme.onAccent)
                .frame(width: 40, height: 40).background(probe.isClose ? Theme.dangerTint : Theme.fill, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: probe.title).font(.headline.weight(.semibold)).foregroundStyle(probe.isClose ? Theme.danger : Theme.ink)
                Text(verbatim: probe.advice).font(.subheadline).foregroundStyle(Theme.ink)
                Text(WallGuide.note.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16).softCard()
        .accessibilityElement(children: .combine)
    }

    /// Что каким цветом: только то, что есть на этой стене.
    private var legend: [RoomWallTrace] {
        var known = Set<String>()
        return traces.filter { known.insert($0.name).inserted }
    }

    private var colors: some View {
        FlowLayout(spacing: 14) {
            ForEach(legend) { trace in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(trace.color).frame(width: 24, height: trace.cable ? 3 : 7)
                    Text(trace.name.tr).font(.subheadline).foregroundStyle(Theme.ink)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Схема объекта — в стороне от экрана: у большой квартиры она считается пару секунд.
    private func look(_ plan: FloorPlan, _ shown: RoomWall) async {
        guard let scheme = await RoomNetworks.scheme(store) else { return }
        guard !Task.isCancelled else { return }
        guard let room = scheme.room(planID) else {
            guide = WallGuide(length: shown.length, height: shown.height, lines: [])
            traces = []
            return
        }
        withAnimation(.snappy) {
            guide = WallGuide(scheme, room: room, side: wall)
            traces = RoomWallTrace.list(scheme, room: room, side: wall)
        }
    }

    // MARK: Фото этой стены

    @ViewBuilder private func photoBlock(_ photos: [ProjectPhoto]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Фото стены", note: photos.isEmpty ? nil : "\(photos.count)")
            if photos.isEmpty {
                Text("Снимите стену до плитки и обоев — потом будет видно, где трубы и провода.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(photos) { photo in
                        Button { Haptics.tap(); viewing = photo } label: {
                            LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 400).frame(width: 108, height: 108)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(alignment: .bottomLeading) { MaketTag(photo.dateText, kind: .photo).padding(6) }
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityLabel(Text(verbatim: photo.caption.isEmpty ? photo.dateText : photo.caption))
                    }
                    tile("camera", "Снять") { takePhoto() }
                    tile("photo.on.rectangle", "Из галереи") { picking = true }
                }
            }
        }
    }

    private func tile(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .frame(width: 108, height: 108)
            .quietPlate(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    private func takePhoto() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { picking = true; return }
        guard !MaketCamera.blocked else { open(.cameraAccess); return }
        camera = true
    }

    private func take(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        let data = await item.seenByNika()
        picked = nil
        if let data, let image = UIImage(data: data) { tag(image) }
    }

    /// Окно подписи — когда закроется камера или галерея.
    private func tag(_ image: UIImage) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            tagging = PhotoSheetItem(image: image)
        }
    }

    // MARK: «Отправить схему»

    private func send(_ plan: FloorPlan, _ shown: RoomWall) {
        let title = plan.name.tr + ", " + MaketWalls.title(wall, length: shown.length)
        let sheet = VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: title).font(.system(size: 34, weight: .semibold))
            canvas(plan, shown).frame(width: 940, height: 640)
            if side == .inside {
                Text(verbatim: WallGuide.title(guide)).font(.system(size: 26, weight: .semibold))
                Text(verbatim: WallGuide.note.tr).font(.system(size: 22))
            }
        }
        .padding(30).foregroundStyle(Color.black).background(Color.white)
        let renderer = ImageRenderer(content: sheet.environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let image = renderer.uiImage else { return }
        Task {
            if let url = await PictureActions.file(image, name: title) { file = SharedFile(url: url) }
        }
    }
}

// MARK: - Схема объекта

/// Трубы и провода объекта — тот же расчёт, что в «Электрика и трубы»: те же правки, настройки и нормы. Последний держим:
/// со стены на стену переходят касанием.
@MainActor enum RoomNetworks {
    private static var last: (key: String, scheme: EngineeringPlan)?

    static func scheme(_ store: AppStore) async -> EngineeringPlan? {
        let plans = store.floorPlans, kind = store.objectKind
        let saved = EngineeringSettings.load(store.activeProjectID)
        let standard = saved.options.standard ?? automatic(store)
        let key = (store.activeProjectID?.uuidString ?? "loose") + "#" + standard.rawValue + "#" + EngineeringCache.key(plans: plans, kind: kind, saved: saved)
        if let last, last.key == key { return last.scheme }
        let input = EngineeringInput(plans: plans, kind: kind, options: saved.options, edits: saved.edits, standard: standard)
        let made = await Task.detached(priority: .userInitiated) { Engineering.plan(input) }.value
        last = (key, made)
        return made
    }

    /// Город объекта из списка городов России — российские нормы, иначе по стране телефона.
    private static func automatic(_ store: AppStore) -> EngStandard {
        if let region = store.userRegion, UserRegion.cities.contains(where: { $0.city == region.city }) { return .ru }
        return EngStandard.detect(region: Locale.current.region?.identifier, language: AppLanguage.code)
    }
}

/// Кусок трассы на развёртке: что это, каким цветом и где идёт.
struct RoomWallTrace: Identifiable {
    let id: String
    /// Русский ключ: «Холодная вода», «Розетки».
    let name: String
    let color: Color
    let cable: Bool
    /// От левого угла и от пола, м.
    let points: [WallGuide.Point]

    @MainActor static func list(_ scheme: EngineeringPlan, room: EngRoom, side: Int) -> [RoomWallTrace] {
        let outline = room.outline
        guard outline.count >= 3, outline.indices.contains(side) else { return [] }
        // Левый угол — как видно из комнаты: по часовой стрелке стена идёт слева направо.
        let clockwise = PlanMath.signedArea2(outline) >= 0
        let p = outline[side], q = outline[(side + 1) % outline.count]
        let a = clockwise ? p : q, b = clockwise ? q : p
        return scheme.runs.filter { $0.level == room.level }.flatMap { run -> [RoomWallTrace] in
            let cable = run.layer.isElectric || run.layer == .lowVoltage
            let lines = WallGuide.pieces(run.nodes, cable: cable, from: a, to: b, height: room.ceiling)
            return lines.enumerated().map { index, line in
                RoomWallTrace(id: "\(run.id)-\(index)", name: run.layer.chip, color: EngPalette.color(run.layer), cable: cable, points: line.points)
            }
        }
    }
}

// MARK: - Рисунок стены

/// Развёртка: стена от левого угла, окна и двери с отступами, плитка — только если она есть; внутри — трассы и полосы,
/// где они идут. Без касаний: его же отправляют картинкой.
struct RoomWallDrawing: View {
    let wall: RoomWall
    var tiling: WallTiling? = nil
    var traces: [RoomWallTrace] = []
    var guide: WallGuide? = nil
    /// Место, про которое спросили, и куда от него отойти.
    var asked: WallGuide.Point? = nil
    var probe: WallProbe? = nil

    /// Касание → место на стене; мимо стены — nil.
    static func place(_ wall: RoomWall, at point: CGPoint, in size: CGSize) -> WallGuide.Point? {
        guard let frame = Frame(wall, size), frame.rect.insetBy(dx: -8, dy: -8).contains(point) else { return nil }
        let along = Double((point.x - frame.rect.minX) / frame.scale), up = Double((frame.rect.maxY - point.y) / frame.scale)
        return WallGuide.Point(along: min(max(along, 0), wall.length), up: min(max(up, 0), wall.height))
    }

    var body: some View {
        Canvas { context, size in
            guard let frame = Frame(wall, size) else { return }
            surface(context, frame)
            if let guide { bands(context, frame, guide) }
            openings(context, frame)
            for trace in traces { line(context, frame, trace) }
            sizes(context, frame)
            if let asked { mark(context, frame, asked) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: RoomWallText.spoken(wall)))
        .accessibilityValue(Text(verbatim: RoomWallText.openings(wall)))
    }

    /// Стена в точках экрана: внизу и слева — место под размеры.
    private struct Frame {
        let rect: CGRect
        let scale: CGFloat

        init?(_ wall: RoomWall, _ size: CGSize) {
            let length = CGFloat(max(0.3, wall.length)), height = CGFloat(max(0.5, wall.height))
            let left: CGFloat = 26, bottom: CGFloat = 30, top: CGFloat = 6
            guard size.width > left + 40, size.height > bottom + top + 40 else { return nil }
            scale = min((size.width - left - 6) / length, (size.height - bottom - top) / height)
            let box = CGSize(width: length * scale, height: height * scale)
            rect = CGRect(x: left + (size.width - left - 6 - box.width) / 2, y: top + (size.height - bottom - top - box.height) / 2, width: box.width, height: box.height)
        }

        func x(_ along: Double) -> CGFloat { rect.minX + CGFloat(along) * scale }
        func y(_ up: Double) -> CGFloat { rect.maxY - CGFloat(up) * scale }
        func box(_ from: Double, _ to: Double, _ bottom: Double, _ top: Double) -> CGRect {
            CGRect(x: x(from), y: y(top), width: CGFloat(to - from) * scale, height: CGFloat(top - bottom) * scale)
        }
    }

    private func mark(_ context: GraphicsContext, _ frame: Frame, _ asked: WallGuide.Point) {
        let at = CGPoint(x: frame.x(asked.along), y: frame.y(asked.up)), tone = probe?.isClose == true ? Theme.danger : Theme.ink
        if let move = probe?.move {
            var to = at
            let by = CGFloat(move.by) * frame.scale
            switch move.side {
            case .left: to.x -= by
            case .right: to.x += by
            case .up: to.y -= by
            case .down: to.y += by
            }
            var way = Path()
            way.move(to: at); way.addLine(to: to)
            context.stroke(way, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 5]))
            context.stroke(Path(ellipseIn: CGRect(x: to.x - 7, y: to.y - 7, width: 14, height: 14)), with: .color(Theme.ink), lineWidth: 2.5)
        }
        context.fill(Path(ellipseIn: CGRect(x: at.x - 7, y: at.y - 7, width: 14, height: 14)), with: .color(tone))
        context.stroke(Path(ellipseIn: CGRect(x: at.x - 9, y: at.y - 9, width: 18, height: 18)), with: .color(Theme.panel), lineWidth: 2)
    }

    private func surface(_ context: GraphicsContext, _ frame: Frame) {
        let shape = Path(roundedRect: frame.rect, cornerRadius: 5)
        context.fill(shape, with: .color(Theme.Model.tileFill))
        if let tiling { tiles(context, frame, tiling) }
        context.stroke(shape, with: .color(Theme.Model.edge), lineWidth: 1.5)
    }

    private func tiles(_ context: GraphicsContext, _ frame: Frame, _ tiling: WallTiling) {
        let top = min(tiling.upTo, wall.height)
        // Мелкая плитка на длинной стене слилась бы в серое пятно.
        guard CGFloat(min(tiling.width, tiling.height)) * frame.scale > 4 else { return }
        var grid = Path()
        var along = tiling.width
        while along < wall.length - 0.01 {
            grid.move(to: CGPoint(x: frame.x(along), y: frame.y(0)))
            grid.addLine(to: CGPoint(x: frame.x(along), y: frame.y(top)))
            along += tiling.width
        }
        var up = tiling.height
        while up < top + 0.01 {
            grid.move(to: CGPoint(x: frame.x(0), y: frame.y(min(up, top))))
            grid.addLine(to: CGPoint(x: frame.x(wall.length), y: frame.y(min(up, top))))
            up += tiling.height
        }
        context.stroke(grid, with: .color(Theme.Model.tileLine), lineWidth: 1)
    }

    /// Полосы, где по схеме идут трассы, — с запасом.
    private func bands(_ context: GraphicsContext, _ frame: Frame, _ guide: WallGuide) {
        for band in guide.bands { context.fill(Path(frame.box(0, wall.length, band.from, band.to)), with: .color(Theme.Model.noDrill)) }
        for drop in guide.drops {
            let from = max(0, drop.along - WallGuide.margin), to = min(wall.length, drop.along + WallGuide.margin)
            context.fill(Path(frame.box(from, to, drop.from, drop.to)), with: .color(Theme.Model.noDrill))
        }
    }

    private func openings(_ context: GraphicsContext, _ frame: Frame) {
        for opening in wall.openings {
            let at = wall.fromLeft(opening)
            let box = frame.box(at.from, at.to, opening.bottom, opening.top)
            let window = opening.kind == .window
            context.fill(Path(box), with: .color(window ? Theme.Model.wallTop : Theme.Model.floor))
            context.stroke(Path(box), with: .color(window ? Theme.Model.drain : Theme.fill), lineWidth: 2.5)
            if window {
                var cross = Path()
                cross.move(to: CGPoint(x: box.midX, y: box.minY)); cross.addLine(to: CGPoint(x: box.midX, y: box.maxY))
                context.stroke(cross, with: .color(Theme.Model.drain), lineWidth: 1.5)
            }
            let text = label(Units.length(opening.width), size: 13)
            if box.width > 40, box.height > 22 {
                let drawn = context.resolve(text)
                let middle = CGPoint(x: box.midX, y: box.midY), size = drawn.measure(in: box.size)
                // Переплёт под числом прерывается: линия окна перечёркивала «0,70 м».
                let gap = CGRect(x: middle.x - size.width / 2 - 1, y: middle.y - size.height / 2 - 3, width: size.width + 2, height: size.height + 6)
                if window { context.fill(Path(gap.intersection(box.insetBy(dx: 2, dy: 2))), with: .color(Theme.Model.wallTop)) }
                context.draw(drawn, at: middle)
            }
        }
    }

    private func line(_ context: GraphicsContext, _ frame: Frame, _ trace: RoomWallTrace) {
        var path = Path()
        path.addLines(trace.points.map { CGPoint(x: frame.x($0.along), y: frame.y($0.up)) })
        let style = StrokeStyle(lineWidth: trace.cable ? 2.5 : 5, lineCap: .round, lineJoin: .round, dash: trace.cable ? [7, 5] : [])
        context.stroke(path, with: .color(trace.color), style: style)
    }

    private func label(_ text: String, size: CGFloat) -> Text { Text(verbatim: text).font(.system(size: size, weight: .semibold)).foregroundColor(Theme.Day.ink) }

    /// Внизу — отступы между проёмами или вся длина, слева — высота.
    private func sizes(_ context: GraphicsContext, _ frame: Frame) {
        let bottom = frame.rect.maxY + 12, side = frame.rect.minX - 12
        let marks = wall.openings.flatMap { [wall.fromLeft($0).from, wall.fromLeft($0).to] }.sorted()
        let points = [0] + marks + [wall.length]
        var ruler = Path()
        ruler.move(to: CGPoint(x: frame.x(0), y: bottom)); ruler.addLine(to: CGPoint(x: frame.x(wall.length), y: bottom))
        for mark in points { ruler.move(to: CGPoint(x: frame.x(mark), y: bottom - 5)); ruler.addLine(to: CGPoint(x: frame.x(mark), y: bottom + 5)) }
        ruler.move(to: CGPoint(x: side, y: frame.y(0))); ruler.addLine(to: CGPoint(x: side, y: frame.y(wall.height)))
        context.stroke(ruler, with: .color(Theme.muted), lineWidth: 1)
        for (from, to) in zip(points, points.dropFirst()) where CGFloat(to - from) * frame.scale > 44 {
            let text = Text(verbatim: Units.length(to - from)).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.muted)
            context.draw(text, at: CGPoint(x: (frame.x(from) + frame.x(to)) / 2, y: bottom + 11))
        }
        var turned = context
        turned.translateBy(x: side - 8, y: frame.rect.midY)
        turned.rotate(by: .degrees(-90))
        turned.draw(Text(verbatim: Units.length(wall.height)).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.muted), at: .zero)
    }
}

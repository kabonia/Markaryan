import SwiftUI
import PhotosUI
import Photos

// MARK: - «Примерка отделки»: фото своей комнаты → новый цвет стен, пол и потолок.
// Нейросеть на iPhone находит стены, пол и потолок; свет, тени и мебель остаются как на фото; пол — в перспективе.

struct FinishSwatch: Identifiable, Hashable {
    let id: String
    let name: String
    let hex: String
    var color: Color {
        let v = UInt64(hex.dropFirst(), radix: 16) ?? 0
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

struct FinishFloor: Identifiable, Hashable {
    let id: String
    let name: String
    var image: UIImage? { UserMaterialFiles.image(id) ?? Bundle.main.url(forResource: "floor-\(id)", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path) } }
}

enum FinishCatalog {
    static let walls: [FinishSwatch] = [
        .init(id: "warm-white", name: "Тёплый белый", hex: "#F2EEE6"), .init(id: "ivory", name: "Слоновая кость", hex: "#EDE3D1"),
        .init(id: "linen", name: "Бежевый лён", hex: "#DDD0BC"), .init(id: "greige", name: "Грейдж", hex: "#C9BFB2"),
        .init(id: "silk", name: "Серый шёлк", hex: "#C3C6C6"), .init(id: "sage", name: "Шалфей", hex: "#AEB9A0"),
        .init(id: "mist", name: "Голубой туман", hex: "#B9C9D2"), .init(id: "rose", name: "Пыльная роза", hex: "#D8B7AD"),
        .init(id: "terracotta", name: "Терракота", hex: "#C0765A"), .init(id: "forest", name: "Тёмно‑зелёный", hex: "#3E5246"),
        .init(id: "navy", name: "Глубокий синий", hex: "#3E5468"), .init(id: "graphite", name: "Графит", hex: "#4A4C4F"),
    ]
    static let ceilings: [FinishSwatch] = [
        .init(id: "white", name: "Белый", hex: "#F6F5F2"), .init(id: "warm", name: "Тёплый белый", hex: "#F2EEE6"),
        .init(id: "graphite", name: "Графит", hex: "#4A4C4F"),
    ]
    static let floors: [FinishFloor] = [
        .init(id: "oak-light", name: "Дуб светлый"), .init(id: "oak", name: "Дуб натуральный"), .init(id: "walnut", name: "Орех"),
        .init(id: "aged", name: "Состаренная доска"), .init(id: "loft", name: "Массив лофт"), .init(id: "marble", name: "Мрамор"),
        .init(id: "microcement", name: "Микроцемент"), .init(id: "concrete", name: "Бетон"), .init(id: "tile-white", name: "Белая плитка"),
        .init(id: "tile-checker", name: "Шахматка"), .init(id: "tile-azulejo", name: "Азулежу"),
    ]
}

/// «Примерить отделку»: на фото комнаты или на стене своего макета.
struct TryFinishPage: View {
    /// Комната, со страницы которой пришли: стены — её, фото ляжет к ней, а смета возьмёт её размеры, без платной оценки по фото.
    var planID: UUID? = nil
    @State private var onWall = false

    var body: some View {
        // Снимок и выбранная отделка ждут под второй вкладкой: вернулись — всё на месте.
        ZStack {
            FinishTryOnView(planID: planID, paused: onWall).opacity(onWall ? 0 : 1).allowsHitTesting(!onWall).accessibilityHidden(onWall)
            if onWall { MaketMaterialEntry(embedded: true, room: planID) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            MaketSegments(selection: $onWall, items: [(false, "На фото", "photo"), (true, "На моей стене", "square.split.bottomrightquarter")], fill: true)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(Theme.background)
        }
        .pageTitle("Примерить отделку")
    }
}

/// На фото: снимок → нажали образец — стена, пол или потолок сразу другие. Считает сам iPhone, бесплатно.
struct FinishTryOnView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Комната, из которой пришли: фото и смета — её.
    var planID: UUID? = nil
    /// Экран сейчас под другой вкладкой.
    var paused = false
    /// Фото, открытое сразу (проверки и скриншоты).
    var initialSource: UIImage? = nil
    var autoTryOn = false
    @State private var source: UIImage?
    /// Что нейросети увидели на этом фото: считается один раз, дальше образцы ложатся сразу.
    @State private var seen: FinishEngine.Seen?
    @State private var looking: Task<FinishEngine.Seen, Error>?
    @State private var chosen = Choice()
    @State private var surface = Surface.walls
    @ObservedObject private var materials = UserMaterialStore.shared
    @AppStorage(OwnPaints.key) private var ownPaints = ""
    @State private var adding: AddOwnSheet.Start?
    @State private var result: UIImage?
    /// Только что готово в первый раз: шторка один раз открывается сама.
    @State private var fresh = false
    @State private var working = false
    @State private var job: Task<Void, Never>?
    /// Ушли, не дождавшись чистовой картинки: вернутся — досчитаем.
    @State private var stopped = false
    @State private var error: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showGallery = false
    @State private var captured: UIImage?
    @State private var share: SharedFile?
    @State private var sending = false
    @State private var viewing: PhotoSheetItem?
    @State private var alive: AlivePicture?
    @State private var savedToPhotos = false
    @State private var savedToFiles = false
    /// Проверка фото до примерки: тёмное, пересвеченное, смазанное, маленькое (PhotoQuality).
    @State private var quality: PhotoQuality.Report?
    @State private var checkingQuality = false
    @State private var qualityAccepted = false
    @State private var qualityNudge = 0
    /// Отделка, которая правда на картинке, и сколько метров стен на ней видно.
    @State private var applied: Choice?
    @State private var visibleWall: Double?

    enum Surface: Hashable { case walls, floor, ceiling }

    struct Choice: Equatable {
        var wall: FinishSwatch?
        /// Плитка, камень или обои на стены — вместо краски.
        var tile: WallMaterial?
        var floor: FinishFloor?
        var ceiling: FinishSwatch?
        var isEmpty: Bool { wall == nil && tile == nil && floor == nil && ceiling == nil }

        /// Та же отделка — в комнату и её смету.
        var wish: RoomWish {
            RoomWish(wall: wall?.name ?? tile?.name ?? "", wallColor: wall?.hex ?? tile?.hex ?? "", floor: floor?.name ?? "", ceiling: ceiling?.name ?? "",
                     ceilingColor: ceiling?.hex ?? "", wallPattern: tile?.pattern ?? "", floorPattern: floor?.id ?? "")
        }

        /// «Стены: Шалфей · Пол: Орех».
        var summary: String {
            let walls = tile.map { $0.custom ? $0.name : $0.name.tr } ?? wall?.name.tr
            return [walls.map { "Стены".tr + ": " + $0 }, floor.map { "Пол".tr + ": " + $0.name.tr }, ceiling.map { "Потолок".tr + ": " + $0.name.tr }]
                .compactMap { $0 }.joined(separator: " · ")
        }

        var engine: FinishChoice {
            var choice = FinishChoice()
            choice.wall = wall.flatMap { FinishChoice.linear(hex: $0.hex) }
            choice.ceiling = ceiling.flatMap { FinishChoice.linear(hex: $0.hex) }
            choice.floor = floor?.id
            if let tile {
                let one = tile.custom && tile.kind == .tile ? SIMD2(Double(tile.span.width), Double(tile.span.height)) : nil
                choice.wallTexture = FinishChoice.WallTexture(id: tile.custom ? tile.id : (tile.texture ?? "").replacingOccurrences(of: "texture-", with: ""),
                                                              span: Double(max(tile.span.width, tile.span.height)), tile: one)
            }
            return choice
        }
    }

    private static let top = "now"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let source { work(source) } else { start }
                }
                .padding(20)
                .readableWidth()
            }
            .onChange(of: error) { _, now in if now != nil { toTop(proxy) } }
            .onChange(of: chosen) { _, _ in toTop(proxy) }
        }
        .screenBackground()
        .maketPinned { bar }
        .pageTitle("Примерить отделку")
        .helperScreen("Примерить отделку")
        .onChange(of: pickerItem) { _, item in Task { await load(item) } }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $captured).ignoresSafeArea() }
        .photosPicker(isPresented: $showGallery, selection: $pickerItem, matching: .images)
        .onChange(of: captured) { _, image in
            guard let image else { return }
            captured = nil
            take(image)
        }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(item: $alive) { PhotoAliveSheet(image: $0.image, title: $0.title) }
        .sheet(item: $adding) { start in AddOwnSheet(start: start, placesThings: false) { added($0) } }
        .fullScreenCover(item: $viewing) { item in RenderResultView(image: item.image, title: applied?.summary ?? "Примерить отделку", origin: .photo) }
        .task {
            guard let initialSource, source == nil else { return }
            take(initialSource)
            qualityAccepted = true
            if autoTryOn {
                chosen.wall = FinishCatalog.walls[3]
                chosen.floor = FinishCatalog.floors[0]
                tryOn()
            }
        }
        .onAppear { if stopped { stopped = false; tryOn() } }
        .onDisappear { stopped = working; job?.cancel(); working = false }
    }

    private func toTop(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.top, anchor: .top) } }
    }

    // MARK: Фото ещё нет

    @ViewBuilder private var start: some View {
        BeforeAfterWipe(paused: paused || reduceMotion)
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(alignment: .topLeading) { MaketTag("Было и стало", kind: .photo).padding(12) }
            .accessibilityHidden(true)
        Text("Краска, плитка и пол в вашей комнате").screenTitleStyle()
        Text("Снимите комнату с порога, чтобы были видны стены и пол. Свет, тени и мебель останутся как на фото.")
            .captionStyle().fixedSize(horizontal: false, vertical: true)
        if let error { DesignFailureCard(text: error) }
    }

    // MARK: Фото есть

    @ViewBuilder private func work(_ source: UIImage) -> some View {
        Group {
            if let result { resultCard(before: source, after: result) } else {
                SourcePhotoCard(image: source, camera: { showCamera = true }, gallery: { showGallery = true })
            }
        }
        .overlay(alignment: .top) { if working { busy } }
        .id(Self.top)
        if let error { DesignFailureCard(text: error) }
        if result == nil { qualityBanner }
        if let result, let applied {
            FinishNeedsCard(choice: applied, plan: planID.flatMap { id in store.floorPlans.first { $0.id == id } }, visibleWall: visibleWall)
            next(before: source, after: result)
        }
    }

    private var busy: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(Theme.onScene)
            Text((seen == nil ? "Находим стены и пол…" : "Меняем…").tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
        }
        .padding(.horizontal, 14).frame(minHeight: 40).background(Theme.photoTag, in: MaketPlate()).padding(.top, 14)
        .transition(.opacity)
    }

    // MARK: Образцы — внизу, под рукой: снимок над ними виден целиком

    @ViewBuilder private var bar: some View {
        if source == nil {
            PhotoStartBar(title: "Сфотографировать комнату", note: "Бесплатно. Фото остаётся на iPhone.".tr, camera: { showCamera = true }, gallery: { showGallery = true })
        } else {
            MaketSegments(selection: $surface, items: [(.walls, "Стены", nil), (.floor, "Пол", nil), (.ceiling, "Потолок", nil)], fill: true)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) { samples }.padding(.horizontal, 20)
            }
            .frame(height: 112)
            .padding(.horizontal, -20)
            .id(surface)
        }
    }

    @ViewBuilder private var samples: some View {
        switch surface {
        case .walls:
            shot("Снять плитку") { adding = .wall }
            keep(on: chosen.wall == nil && chosen.tile == nil) { chosen.wall = nil; chosen.tile = nil }
            ForEach(materials.items(for: .wall)) { own in tileSwatch(WallMaterial(own)) }
            ForEach(OwnPaints.read(ownPaints).map { FinishSwatch(id: "own-" + $0.hex, name: $0.name, hex: $0.hex) } + FinishCatalog.walls) { item in
                swatch(item.name, on: chosen.wall == item) { item.color } pick: { chosen.wall = item; chosen.tile = nil }
            }
            ForEach(WallMaterialCatalog.all.filter { $0.texture != nil }) { item in tileSwatch(item) }
        case .floor:
            shot("Снять свой") { adding = .floor }
            keep(on: chosen.floor == nil) { chosen.floor = nil }
            ForEach(materials.items(for: .floor)) { material in floorSwatch(FinishFloor(id: material.key, name: material.name)) }
            ForEach(FinishCatalog.floors) { item in floorSwatch(item) }
        case .ceiling:
            keep(on: chosen.ceiling == nil) { chosen.ceiling = nil }
            ForEach(FinishCatalog.ceilings) { item in swatch(item.name, on: chosen.ceiling == item) { item.color } pick: { chosen.ceiling = item } }
        }
    }

    private static let side: CGFloat = 64

    private func tileSwatch(_ item: WallMaterial) -> some View {
        swatch(item.custom ? item.name : item.name.tr, on: chosen.tile == item) { picture(item.image, item.color) } pick: { chosen.tile = item; chosen.wall = nil }
    }

    private func floorSwatch(_ item: FinishFloor) -> some View {
        swatch(item.name, on: chosen.floor == item) { picture(item.image, nil) } pick: { chosen.floor = item }
    }

    @ViewBuilder private func picture(_ image: UIImage?, _ color: Color?) -> some View {
        if let image { Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped() } else { color ?? Theme.panelRaised }
    }

    /// Образец с подписью: название видно всегда, а не после нажатия. Нажали — комната на снимке уже другая.
    private func swatch<Face: View>(_ name: String, on: Bool, @ViewBuilder face: () -> Face, pick: @escaping () -> Void) -> some View {
        let picture = face()
        return Button { Haptics.selection(); pick(); tryOn() } label: { labelled(name, on: on) { picture } }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .accessibilityLabel(Text(name.tr))
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func labelled<Face: View>(_ name: String, on: Bool, @ViewBuilder face: () -> Face) -> some View {
        VStack(spacing: 5) {
            face().frame(width: Self.side, height: Self.side).modifier(StyleTileFrame(on: on))
            Text(name.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                .frame(width: Self.side + 14)
        }
    }

    private func shot(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            labelled(title, on: false) { ZStack { Theme.accentTint; Image(systemName: "camera.fill").font(.title3).foregroundStyle(Theme.accentDeep) } }
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(Text(title.tr))
    }

    private func keep(on: Bool, _ pick: @escaping () -> Void) -> some View {
        swatch("Как сейчас", on: on) {
            ZStack { Theme.panelRaised; Image(systemName: "photo").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink) }
        } pick: { pick() }
    }

    /// Плитка, обои или краска, только что снятые, — сразу на стене или на полу.
    private func added(_ value: OwnResult) {
        switch value {
        case .material(let material, _):
            if surface == .floor, material.uses.contains(.floor) {
                chosen.floor = FinishFloor(id: material.key, name: material.name)
            } else {
                surface = .walls
                chosen.tile = WallMaterial(material); chosen.wall = nil
            }
        case .paint(let paint):
            chosen.wall = FinishSwatch(id: "own-" + paint.hex, name: paint.name, hex: paint.hex); chosen.tile = nil
        case .piece, .photo, .file: return
        }
        tryOn()
    }

    private var qualityBanner: some View {
        let retake: (() -> Void)? = UIImagePickerController.isSourceTypeAvailable(.camera) ? { showCamera = true } : nil
        return PhotoQualityBanner(report: qualityAccepted ? nil : quality, checking: checkingQuality, nudge: qualityNudge,
                                  onRetake: retake, onBrighten: { brighten() },
                                  onContinue: { withAnimation(.snappy) { qualityAccepted = true }; tryOn() })
    }

    // MARK: Результат

    private func resultCard(before: UIImage, after: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BeforeAfterSlider(before: before, after: after, madeByAI: false, opensItself: fresh) { viewing = PhotoSheetItem(image: after) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            HStack(spacing: 10) {
                Text(verbatim: applied?.summary ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                AnotherPhotoMenu(onCard: true, camera: { showCamera = true }, gallery: { showGallery = true })
            }
        }
        .padding(12).softCard()
    }

    private func next(before: UIImage, after: UIImage) -> some View {
        MaketActionGroup {
            MaketActionRow(symbol: "paperplane", title: "Отправить", detail: "близким или мастеру", separator: true) { send() }
            EstimateLookRow(before: before, after: after, wish: applied?.wish ?? RoomWish(), planID: planID)
            MaketActionRow(symbol: savedToPhotos ? "checkmark" : "square.and.arrow.down", title: savedToPhotos ? "Сохранено в «Фото»" : "Сохранить в «Фото»",
                           detail: "в полном качестве", separator: true) { toPhotos(after) }
            MaketActionRow(symbol: "livephoto", title: "Оживить", detail: "ролик на 5 секунд, бесплатно", separator: true) { alive = AlivePicture(image: after, title: "Примерка отделки") }
            MaketActionRow(symbol: savedToFiles ? "checkmark" : "folder", title: savedToFiles ? "Сохранено в «Фото и файлы»" : "В «Фото и файлы»",
                           detail: savedToFiles ? "открыть" : "к фото этого объекта") { savedToFiles ? open(.files) : toFiles(after) }
        }
    }

    // MARK: Действия

    private func take(_ image: UIImage) {
        job?.cancel()
        source = image
        seen = nil
        looking = nil
        result = nil
        applied = nil
        visibleWall = nil
        error = nil
        fresh = false
        clearSaved()
        qualityAccepted = false
        check(image)
        // Пока человек выбирает образец, нейросети уже смотрят на фото: первый цвет ляжет быстрее.
        Task { _ = try? await sight(of: image) }
        // Другая комната — тот же выбор: сравнивают один цвет в разных комнатах.
        if !chosen.isEmpty { tryOn() }
    }

    /// Разбор снимка — один на всех: первый цвет ждёт начатый, а не запускает второй такой же.
    private func sight(of image: UIImage) async throws -> FinishEngine.Seen {
        if let seen { return seen }
        let task = looking ?? Task { try await FinishEngine.look(image) }
        looking = task
        do {
            let found = try await task.value
            if source === image { seen = found }
            return found
        } catch {
            if source === image { looking = nil }
            throw error
        }
    }

    private func clearSaved() { savedToPhotos = false; savedToFiles = false }

    private func check(_ image: UIImage) {
        quality = nil
        checkingQuality = true
        Task {
            let report = await PhotoQuality.assess(image)
            guard source === image else { return }
            withAnimation(.snappy) { quality = report; checkingQuality = false }
        }
    }

    /// «Осветлить»: автокоррекция на iPhone, затем новая проверка.
    private func brighten() {
        guard let image = source, !checkingQuality else { return }
        Haptics.tap()
        checkingQuality = true
        Task {
            let lighter = await PhotoQuality.brightened(image)
            guard source === image else { return }
            take(lighter)
        }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        pickerItem = nil
        guard let data = await item.seenByNika(), let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
            error = "Это фото не открылось. Выберите другое."
            return
        }
        take(image)
    }

    /// Выбор поменяли — картинка меняется сама: сначала быстрый черновик, следом чистовая. Прежний расчёт бросаем.
    private func tryOn() {
        guard let source else { return }
        // Фото с замечанием: сначала ответ на предупреждение.
        if quality?.hasIssues == true, !qualityAccepted, result == nil {
            qualityNudge += 1
            Haptics.warning()
            return
        }
        job?.cancel()
        error = nil
        clearSaved()
        let asked = chosen
        guard !asked.isEmpty else {
            withAnimation(.snappy) { result = nil; applied = nil; working = false }
            return
        }
        withAnimation(.easeOut(duration: 0.15)) { working = true }
        let first = result == nil, started = Date()
        job = Task {
            defer { if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { working = false } } }
            do {
                let look = try await sight(of: source)
                guard !Task.isCancelled, self.source === source else { return }
                for side in [CGFloat(760), 1400] {
                    let output = try await FinishEngine.apply(source, choice: asked.engine, seen: look, maxSide: side)
                    guard !Task.isCancelled, self.source === source else { return }
                    if side < 1000 {
                        let seconds = Date().timeIntervalSince(started)
                        PerfLog.record(kind: .finishTryOn, seconds: seconds, firstFrame: seconds, started: started)
                        fresh = first
                        Haptics.success()
                        store.registerMeaningfulAction()
                    }
                    applied = asked
                    visibleWall = output.found.wallLength
                    result = output.image
                    error = Self.missing(asked, output.found)
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                PerfLog.record(kind: .finishTryOn, seconds: Date().timeIntervalSince(started), outcome: .failed, started: started)
                self.error = error.localizedDescription
            }
        }
    }

    private static func missing(_ choice: Choice, _ found: FinishEngine.Found) -> String? {
        var list: [String] = []
        if choice.wall != nil || choice.tile != nil, !found.walls { list.append("стены".tr) }
        if choice.floor != nil, !found.floor { list.append("пол".tr) }
        if choice.ceiling != nil, !found.ceiling { list.append("потолок".tr) }
        if !list.isEmpty { return String(format: "На этом фото не видно: %@. Снимите с порога, чтобы они попали в кадр.".tr, list.joined(separator: ", ")) }
        return choice.tile != nil && found.wallLength == nil ? "Пола на фото не видно, поэтому размер плитки примерный. Снимите с порога — ляжет точнее." : nil
    }

    private func toPhotos(_ image: UIImage) {
        Task {
            if await PictureActions.toPhotos(image) { savedToPhotos = true; error = nil; Haptics.success() } else { error = PictureActions.noAccess }
        }
    }

    private func toFiles(_ image: UIImage) {
        do {
            _ = try store.addProjectPhoto(image, caption: "Примерка отделки".tr + ": " + (applied?.summary ?? ""), roomID: planID, wall: nil, hidden: nil)
            savedToFiles = true
            Haptics.success()
        } catch { self.error = error.localizedDescription }
    }

    private func send() {
        guard !sending, let result else { return }
        sending = true
        Task {
            let url = await PictureActions.file(result, name: "Примерка отделки".tr)
            sending = false
            if let url { share = SharedFile(url: url) }
        }
    }
}

// MARK: - Сколько купить

/// Понравилось — и сразу число: плитка штуками, клей мешками, краска банками. Площадь — из комнаты или с фото, её можно поправить.
struct FinishNeedsCard: View {
    let choice: FinishTryOnView.Choice
    let plan: FloorPlan?
    /// Сколько метров стен видно на фото (плитка легла в настоящем размере).
    let visibleWall: Double?
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var walls: Double?
    @State private var floor: Double?
    @State private var ceiling: Double?
    @State private var asking: Ask?
    /// Прежний список закупки — вернуть по «Отменить».
    @State private var added: ShoppingList??

    private enum Ask: String, Identifiable {
        case walls, floor, ceiling
        var id: String { rawValue }
        /// Русский ключ.
        var title: String { self == .walls ? "Площадь стен" : self == .floor ? "Площадь пола" : "Площадь потолка" }
    }

    private var hasWalls: Bool { choice.wall != nil || choice.tile != nil }
    /// Из комнаты — точно; с фото — только то, что видно, и об этом сказано.
    private var guess: Double? { visibleWall.map { (($0 * (plan?.ceilingHeight ?? 2.7)) * 2).rounded() / 2 } }
    private var wallArea: Double? {
        walls ?? plan.map { RoomMaterials.surfaces($0).wallsNet } ?? (choice.tile == nil ? nil : guess)
    }
    private var floorArea: Double? { floor ?? plan.map { RoomMaterials.surfaces($0).floor } }
    private var ceilingArea: Double? { ceiling ?? plan.map { RoomMaterials.surfaces($0).ceiling } ?? floor }
    private var approximate: Bool { walls == nil && plan == nil && choice.tile != nil && guess != nil }

    private var needs: FinishNeeds {
        var out = FinishNeeds(lines: [], cost: nil)
        if let area = wallArea {
            if let tile = choice.tile {
                if tile.kind == .tile, let size = piece(tile) {
                    out = out + .tile(area: area, width: size.width, height: size.height, pricePerM2: tile.packCoverage > 0 && tile.packPrice > 0 ? tile.packPrice / tile.packCoverage : nil)
                } else {
                    // Сколько в упаковке, у своего материала известно, только если вписали.
                    let packs = tile.custom && UserMaterialFiles.material(tile.id)?.packM2 == nil ? nil : tile.packs(for: area)
                    out = out + FinishNeeds(lines: [.init(name: tile.name, amount: (area * (1 + tile.reserve) * 10).rounded(.up) / 10, unit: "м²", packs: packs, pack: tile.packTitle)],
                                            cost: tile.packPrice > 0 ? (Double(tile.packs(for: area)) * tile.packPrice).rounded() : nil)
                }
            } else if choice.wall != nil {
                out = out + .paint(area: area, cover: 18, litres: 2.7, can: "банка 2,7 л", price: 3450)
            }
        }
        if let laid = choice.floor, let area = floorArea {
            // Свой пол — только по своей цене: чужая здесь ни о чём не говорит.
            out = out + .floor(area: area, pricePerM2: laid.id.hasPrefix("user-") ? UserMaterialFiles.material(laid.id)?.pricePerM2 : StudioPriceBook.floor(laid.id).material)
        }
        if choice.ceiling != nil, let area = ceilingArea { out = out + .paint(area: area, cover: 18, litres: 2.7, can: "банка 2,7 л", price: 3450, name: "Краска для потолка") }
        return out
    }

    /// Размер одной плитки, м: своей — с фото, из каталога — из названия.
    private func piece(_ tile: WallMaterial) -> (width: Double, height: Double)? {
        if tile.custom { return (Double(tile.span.width), Double(tile.span.height)) }
        return TileSize.parse(tile.name).map { ($0.width, $0.length) }
    }

    var body: some View {
        let needs = needs
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Сколько купить").font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let cost = needs.cost { Text(verbatim: "≈ " + CalculationEngine.money(cost)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink) }
            }
            if hasWalls { area("Стены", wallArea, .walls) }
            if choice.floor != nil { area("Пол", floorArea, .floor) }
            if choice.ceiling != nil { area("Потолок", ceilingArea, .ceiling) }
            ForEach(needs.lines, id: \.name) { line in row(line) }
            if !needs.lines.isEmpty {
                Text(approximate ? "Стены посчитаны по фото, примерно — поправьте площадь. Запас 10 % уже внутри." : "Запас на подрезку уже внутри. Цена примерная.").captionStyle()
                    .fixedSize(horizontal: false, vertical: true)
                if added == nil {
                    MaketButton(title: "В закупку", icon: "cart.badge.plus", primary: true, fill: true) { buy(needs) }
                } else {
                    SavedLine(text: "Добавлено в закупку") { open(.shopping) }
                    Button("Отменить") { undo() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
        }
        .padding(16).softCard()
        .sheet(item: $asking) { ask in
            MaketNumberSheet(title: ask.title.tr, hint: "сколько закрыть материалом",
                             initial: (ask == .walls ? wallArea : ask == .floor ? floorArea : ceilingArea) ?? 10, unit: "м²") { value in
                guard value > 0, value < 1000 else { return false }
                switch ask {
                case .walls: walls = value
                case .floor: floor = value
                case .ceiling: ceiling = value
                }
                added = nil
                return true
            }
        }
        .onChange(of: choice) { _, _ in added = nil }
    }

    private func area(_ title: String, _ value: Double?, _ ask: Ask) -> some View {
        Button { Haptics.tap(); asking = ask } label: {
            HStack {
                Text(title.tr).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(verbatim: value.map { ((ask == .walls && approximate) ? "≈ " : "") + Units.area($0, digits: 1) } ?? "Укажите площадь".tr).fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.ink)
                Image(systemName: "pencil").font(.footnote).foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ line: FinishNeeds.Line) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(line.name.tr).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text(verbatim: amount(line)).fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.ink).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    /// «32 кг, мешок 25 кг × 2».
    private func amount(_ line: FinishNeeds.Line) -> String {
        let text = CalculationEngine.format(line.amount) + " " + line.unit.tr
        guard let packs = line.packs, let pack = line.pack else { return text }
        return text + ", " + pack.tr + " × \(packs)"
    }

    private var source: ShoppingImportSource {
        ShoppingImportSource(key: "tryon-" + (plan?.id.uuidString ?? "photo"), title: "Примерка отделки".tr + (plan.map { " · " + $0.name.tr } ?? ""))
    }

    private func buy(_ needs: FinishNeeds) {
        let io = ShoppingListStore(), key = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let before = io.load(key)
        var list = before ?? ShoppingList(projectKey: key, title: store.projectDisplayName, reservePercent: 0)
        // «Плитка» — своим именем: в магазине ищут её, а не слово.
        let names = ["Плитка": choice.tile.map { $0.custom ? $0.name : $0.name.tr }, "Краска": choice.wall.map { "Краска".tr + ", " + $0.name.tr }, "Напольное покрытие": choice.floor?.name.tr,
                     "Краска для потолка": choice.ceiling.map { "Краска для потолка".tr + ", " + $0.name.tr }]
        list.merge(needs.lines.map { line in
            ShoppingSourceLine(name: (names[line.name] ?? nil) ?? line.name.tr, quantity: line.amount, unit: line.unit.tr, packs: line.packs, pack: line.pack?.tr, reserveIncluded: true)
        }, from: source)
        guard (try? io.save(list)) != nil else { Haptics.warning(); return }
        store.track("tryon_to_shopping")
        Haptics.success()
        withAnimation(.snappy) { added = .some(before) }
    }

    private func undo() {
        guard case .some(let before) = added else { return }
        let io = ShoppingListStore(), key = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        if let before { try? io.save(before) } else if var list = io.load(key) { list.merge([], from: source); try? io.save(list) }
        withAnimation(.snappy) { added = nil }
    }
}

/// «Было → стало» на примере спальни: ползунок ходит сам (витрина примерки отделки).
struct BeforeAfterWipe: View {
    var paused = false
    private static let before = UIImage(named: "room-before")
    private static let after = UIImage(named: "room-after")
    static var available: Bool { before != nil && after != nil }

    var body: some View {
        if let before = Self.before, let after = Self.after {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { context in
                let split = 0.5 + 0.32 * sin(context.date.timeIntervalSinceReferenceDate * 0.9)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Image(uiImage: after).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                        Image(uiImage: before).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                            .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * split) }
                        Rectangle().fill(.white).frame(width: 2).offset(x: geo.size.width * split - 1)
                    }
                }
            }
            .accessibilityHidden(true)
        } else {
            FeatureScene(kind: .design, paused: paused, fps: 15)
        }
    }
}

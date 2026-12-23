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
        Group {
            if onWall { MaketMaterialEntry(embedded: true, room: planID) } else { FinishTryOnView(planID: planID) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            MaketSegments(selection: $onWall, items: [(false, "На фото", "photo"), (true, "На моей стене", "square.split.bottomrightquarter")], fill: true)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(Theme.background)
        }
        .navigationTitle("Примерить отделку").navigationBarTitleDisplayMode(.inline)
    }
}

/// На фото: снимок → краска, пол и потолок → результат. Считает сам iPhone, бесплатно.
struct FinishTryOnView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    /// Комната, из которой пришли: фото и смета — её.
    var planID: UUID? = nil
    /// Фото, открытое сразу (проверки и скриншоты).
    var initialSource: UIImage? = nil
    var autoTryOn = false
    @State private var source: UIImage?
    @State private var wall: FinishSwatch?
    @State private var floor: FinishFloor?
    @State private var ceiling: FinishSwatch?
    @ObservedObject private var materials = UserMaterialStore.shared
    @State private var addingMaterial = false
    @State private var result: UIImage?
    /// Только что готово: шторка один раз открывается сама.
    @State private var fresh = false
    @State private var working: Date?
    @State private var stage = ""
    @State private var error: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showGallery = false
    @State private var captured: UIImage?
    @State private var share: SharedFile?
    @State private var viewing: PhotoSheetItem?
    @State private var savedToPhotos = false
    @State private var savedToFiles = false
    /// Проверка фото до примерки: тёмное, пересвеченное, смазанное, маленькое (PhotoQuality).
    @State private var quality: PhotoQuality.Report?
    @State private var checkingQuality = false
    @State private var qualityAccepted = false
    @State private var qualityNudge = 0
    /// Отделка, которая правда на картинке (образцы могли сменить уже после «Примерить»).
    @State private var applied: Applied?

    private struct Applied: Equatable {
        var wall: FinishSwatch?
        var floor: FinishFloor?
        var ceiling: FinishSwatch?
        var isEmpty: Bool { wall == nil && floor == nil && ceiling == nil }

        /// Краска и пол — в смету новой комнаты. Имена русские: по ним каталог находит цену.
        var wish: RoomWish { RoomWish(wall: wall?.name ?? "", wallColor: wall?.hex ?? "", floor: floor?.name ?? "") }

        /// «Стены: Шалфей · Пол: Орех».
        var summary: String {
            [wall.map { "Стены".tr + ": " + $0.name.tr }, floor.map { "Пол".tr + ": " + $0.name.tr }, ceiling.map { "Потолок".tr + ": " + $0.name.tr }]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    private static let top = "now"
    private var chosen: Applied { Applied(wall: wall, floor: floor, ceiling: ceiling) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let source { work(source) } else { start }
                }
                .padding(20)
                .readableWidth()
            }
            .onChange(of: working == nil) { _, _ in toTop(proxy) }
            .onChange(of: error) { _, now in if now != nil { toTop(proxy) } }
        }
        .screenBackground()
        .maketPinned { bar }
        .navigationTitle("Примерить отделку").navigationBarTitleDisplayMode(.inline)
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
        .sheet(isPresented: $addingMaterial) {
            UserMaterialEditor(use: .floor) { material in floor = FinishFloor(id: material.key, name: material.name) }
        }
        .fullScreenCover(item: $viewing) { item in RenderResultView(image: item.image, title: applied?.summary ?? "Примерить отделку", origin: .photo) }
        .task {
            guard let initialSource, source == nil else { return }
            take(initialSource)
            wall = FinishCatalog.walls[3]
            floor = FinishCatalog.floors[0]
            if autoTryOn { await tryOn() }
        }
    }

    private func toTop(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.top, anchor: .top) } }
    }

    // MARK: Фото ещё нет

    @ViewBuilder private var start: some View {
        BeforeAfterWipe()
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(alignment: .topLeading) { MaketTag("Было и стало", kind: .photo).padding(12) }
            .accessibilityHidden(true)
        Text("Краска и пол в вашей комнате").screenTitleStyle()
        Text("Снимите комнату с порога, чтобы были видны стены и пол. Свет, тени и мебель останутся как на фото.")
            .captionStyle().fixedSize(horizontal: false, vertical: true)
        if let error { DesignFailureCard(text: error) }
    }

    // MARK: Фото есть

    @ViewBuilder private func work(_ source: UIImage) -> some View {
        Group {
            if let working {
                WaitCard(title: stage.isEmpty ? "Примеряем" : stage, picture: source, startedAt: working, expected: 6,
                         lines: [.init("iphone", "Обычно несколько секунд. Считает сам iPhone.")])
            } else if let result {
                resultCard(before: source, after: result)
            } else {
                SourcePhotoCard(image: source, camera: { showCamera = true }, gallery: { showGallery = true })
            }
        }
        .id(Self.top)
        if let error { DesignFailureCard(text: error) }
        if result == nil { qualityBanner }
        if let result, working == nil { next(before: source, after: result) }
        samples
    }

    @ViewBuilder private var samples: some View {
        row("Стены", value: wall?.name) {
            keep(on: wall == nil) { wall = nil }
            ForEach(FinishCatalog.walls) { item in swatch(item.name, on: wall == item) { item.color } pick: { wall = item } }
        }
        row("Пол", value: floor?.name) {
            keep(on: floor == nil) { floor = nil }
            Button { Haptics.tap(); addingMaterial = true } label: { AddUserMaterialTile(size: Self.side) }.buttonStyle(PressScaleStyle(scale: 0.96))
            ForEach(materials.items(for: .floor)) { material in
                floorSwatch(FinishFloor(id: material.key, name: material.name))
            }
            ForEach(FinishCatalog.floors) { item in floorSwatch(item) }
        }
        row("Потолок", value: ceiling?.name) {
            keep(on: ceiling == nil) { ceiling = nil }
            ForEach(FinishCatalog.ceilings) { item in swatch(item.name, on: ceiling == item) { item.color } pick: { ceiling = item } }
        }
    }

    private static let side: CGFloat = 72

    private func row<Content: View>(_ title: String, value: String?, @ViewBuilder content: () -> Content) -> some View {
        let items = content()
        return DesignBlock(title: title, value: value ?? "как сейчас") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) { items }.padding(.vertical, 4)
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .padding(.horizontal, -16)
        }
    }

    private func floorSwatch(_ item: FinishFloor) -> some View {
        swatch(item.name, on: floor == item) {
            if let image = item.image { Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped() } else { Theme.panelRaised }
        } pick: { floor = item }
    }

    /// Образец с подписью: название видно всегда, а не после нажатия.
    private func swatch<Face: View>(_ name: String, on: Bool, @ViewBuilder face: () -> Face, pick: @escaping () -> Void) -> some View {
        let picture = face()
        return Button { Haptics.selection(); pick() } label: {
            VStack(spacing: 6) {
                picture.frame(width: Self.side, height: Self.side).modifier(StyleTileFrame(on: on))
                Text(name.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: Self.side + 12)
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(Text(name.tr))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func keep(on: Bool, _ pick: @escaping () -> Void) -> some View {
        swatch("Как сейчас", on: on) {
            ZStack { Theme.panelRaised; Image(systemName: "photo").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink) }
        } pick: { pick() }
    }

    private var qualityBanner: some View {
        let retake: (() -> Void)? = UIImagePickerController.isSourceTypeAvailable(.camera) ? { showCamera = true } : nil
        return PhotoQualityBanner(report: qualityAccepted ? nil : quality, checking: checkingQuality, nudge: qualityNudge,
                                  onRetake: retake, onBrighten: { brighten() },
                                  onContinue: { withAnimation(.snappy) { qualityAccepted = true } })
    }

    // MARK: Результат

    private func resultCard(before: UIImage, after: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BeforeAfterSlider(before: before, after: after, opensItself: fresh) { viewing = PhotoSheetItem(image: after) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .id(ObjectIdentifier(after))
            Text(verbatim: applied?.summary ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            AnotherPhotoMenu(onCard: true, camera: { showCamera = true }, gallery: { showGallery = true })
        }
        .padding(12).softCard()
    }

    /// Пол из плитки считает калькулятор плитки; остальные полы — по размерам комнаты.
    private var tiled: Bool { applied?.floor?.id.hasPrefix("tile") ?? false }

    private func next(before: UIImage, after: UIImage) -> some View {
        MaketActionGroup {
            if applied?.wall != nil {
                PlaceRow(.calculator(CalculationKind.paint.rawValue), "paintbrush.fill", "Посчитать краску", "сколько банок на стены", clip: "roller")
            }
            if tiled { PlaceRow(.calculator(CalculationKind.tiles.rawValue), "square.grid.3x3.fill", "Посчитать плитку", "сколько пачек на пол", clip: "tiles") }
            NavigationLink { DesignEstimate.screen(before: before, after: after, wish: applied?.wish ?? RoomWish(), planID: planID) } label: {
                MaketActionRowLabel(symbol: "list.bullet.rectangle", title: "Посчитать смету", detail: "сколько стоит такой ремонт",
                                    priceKind: planID == nil ? "vision" : nil, separator: true, clip: "smeta")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            MaketActionRow(symbol: savedToPhotos ? "checkmark" : "square.and.arrow.down", title: savedToPhotos ? "Сохранено в «Фото»" : "Сохранить в «Фото»",
                           detail: "в полном качестве", separator: true) { toPhotos(after) }
            MaketActionRow(symbol: savedToFiles ? "checkmark" : "folder", title: savedToFiles ? "Сохранено в «Фото и файлы»" : "В «Фото и файлы»",
                           detail: savedToFiles ? "открыть" : "к фото этого объекта") { savedToFiles ? open(.files) : toFiles(after) }
        }
    }

    // MARK: Закреплённый низ

    @ViewBuilder private var bar: some View {
        if source == nil {
            PhotoStartBar(title: "Сфотографировать комнату", note: "Бесплатно. Фото остаётся на iPhone.".tr, camera: { showCamera = true }, gallery: { showGallery = true })
        } else if result != nil, applied == chosen {
            PrimaryButton(title: "Отправить", icon: "paperplane") { send() }
            Text("Выберите другой образец ниже — примерим ещё раз.").captionStyle()
        } else {
            PrimaryButton(title: working == nil ? "Примерить · бесплатно" : "Примеряем…", icon: "paintbrush.pointed") { Task { await tryOn() } }
                .maketDisabled(chosen.isEmpty ? "Выберите краску, пол или потолок." : nil, dims: false)
                .disabled(working != nil)
        }
    }

    // MARK: Действия

    private func take(_ image: UIImage) {
        source = image
        result = nil
        applied = nil
        error = nil
        fresh = false
        clearSaved()
        qualityAccepted = false
        check(image)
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
            source = lighter
            check(lighter)
        }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        pickerItem = nil
        guard let data = try? await item.loadTransferable(type: Data.self), let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
            error = "Это фото не открылось. Выберите другое."
            return
        }
        take(image)
    }

    private func tryOn() async {
        guard let source, working == nil, !chosen.isEmpty else { return }
        // Фото с замечанием: сначала ответ на предупреждение.
        if quality?.hasIssues == true, !qualityAccepted, result == nil {
            qualityNudge += 1
            Haptics.warning()
            return
        }
        error = nil
        clearSaved()
        stage = ""
        let started = Date(), asked = chosen
        working = started
        UIApplication.shared.isIdleTimerDisabled = true
        defer { working = nil; UIApplication.shared.isIdleTimerDisabled = false }
        var choice = FinishChoice()
        choice.wall = asked.wall.flatMap { FinishChoice.linear(hex: $0.hex) }
        choice.ceiling = asked.ceiling.flatMap { FinishChoice.linear(hex: $0.hex) }
        choice.floor = asked.floor?.id
        do {
            let output = try await FinishEngine.apply(source, choice: choice) { _, text in stage = text }
            // Пока примеряли, выбрали другое фото — прежний результат к нему не прикладываем.
            guard self.source === source else { return }
            let seconds = Date().timeIntervalSince(started)
            PerfLog.record(kind: .finishTryOn, seconds: seconds, firstFrame: seconds, started: started)
            applied = asked
            fresh = true
            result = output.image
            var missing: [String] = []
            if choice.wall != nil && !output.found.walls { missing.append("стены".tr) }
            if choice.floor != nil && !output.found.floor { missing.append("пол".tr) }
            if choice.ceiling != nil && !output.found.ceiling { missing.append("потолок".tr) }
            if !missing.isEmpty { error = String(format: "На этом фото не видно: %@. Снимите с порога, чтобы они попали в кадр.".tr, missing.joined(separator: ", ")) }
            Haptics.success()
            store.registerMeaningfulAction()
        } catch {
            PerfLog.record(kind: .finishTryOn, seconds: Date().timeIntervalSince(started), outcome: .failed, started: started)
            self.error = error.localizedDescription
        }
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
        guard let result, let url = PictureActions.file(result, name: "Примерка отделки".tr) else { return }
        share = SharedFile(url: url)
    }
}

/// Витрина «Примерки отделки»: было → стало на примере спальни (ползунок двигается сам).
struct FinishTryOnPromo: View {
    var compact = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if BeforeAfterWipe.available {
                BeforeAfterWipe()
                    .frame(height: compact ? 170 : 240)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        MaketTag("Было и стало", kind: .photo).padding(10)
                    }
                    .accessibilityHidden(true)
            }
            if compact {
                HStack(alignment: .top, spacing: 12) {
                    GradientIconTile("paintbrush.pointed.fill", palette: .pink, size: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Примерка отделки").font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                        Text("Краска, пол и потолок — на фото вашей комнаты, со светом и тенями как в жизни").font(.footnote).foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                    StatusTag("Новое", kind: .accent)
                }
            }
        }
        .padding(compact ? 14 : 0)
        .background {
            if compact {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.panel)
                    .shadow(color: Theme.cardShadowTight, radius: 1, y: 1)
                    .shadow(color: Theme.cardShadow, radius: 12, y: 8)
            }
        }
    }
}

/// «Было → стало» на примере спальни: ползунок ходит сам (витрина примерки отделки).
struct BeforeAfterWipe: View {
    var paused = false
    private static let before = Bundle.main.url(forResource: "finish-demo-before", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path) }
    private static let after = Bundle.main.url(forResource: "finish-demo-after", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path) }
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

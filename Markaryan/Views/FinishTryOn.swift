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

struct FinishTryOnView: View {
    @EnvironmentObject private var store: AppStore
    var title = "Примерка отделки"
    /// Фото, открытое сразу (проверки и скриншоты).
    var initialSource: UIImage? = nil
    var autoTryOn = false
    @State private var source: UIImage?
    @State private var wall: FinishSwatch? = FinishCatalog.walls[3]
    @State private var floor: FinishFloor? = FinishCatalog.floors[0]
    @ObservedObject private var materials = UserMaterialStore.shared
    @State private var addingMaterial = false
    @State private var ceiling: FinishSwatch?
    @State private var result: UIImage?
    /// «Готово за 3,4 с» под результатом примерки.
    @State private var resultTime: String?
    @State private var progress: Double?
    @State private var stage = ""
    @State private var error: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var captured: UIImage?
    @State private var share: SharedFile?
    @State private var saved = false
    @State private var addedToProject = false
    /// Проверка фото до примерки: тёмное, пересвеченное, смазанное, маленькое (PhotoQuality).
    @State private var quality: PhotoQuality.Report?
    @State private var checkingQuality = false
    @State private var qualityAccepted = false
    @State private var qualityNudge = 0

    private var nothingChosen: Bool { wall == nil && floor == nil && ceiling == nil }

    /// Отделка, которая правда на картинке (плитки могли сменить уже после «Примерить»).
    @State private var appliedSummary = ""

    private var chosenSummary: String {
        var parts: [String] = []
        if let wall { parts.append("Стены".tr + ": " + wall.name.tr) }
        if let floor { parts.append("Пол".tr + ": " + floor.name.tr) }
        if let ceiling { parts.append("Потолок".tr + ": " + ceiling.name.tr) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                StepsBar(steps: ["Фото", "Отделка", "Результат"], current: source == nil ? 0 : (result == nil ? 1 : 2),
                         hint: source == nil ? "сфотографируйте комнату с порога" : (result == nil ? "выберите стены, пол и потолок — затем «Примерить»" : "сравните «до» и «после», сохраните фото"))
                photoCard
                if source != nil {
                    choices
                    qualityBanner
                    PrimaryButton(title: result == nil ? "Примерить" : "Примерить этот вариант", icon: "paintbrush.pointed.fill") { Task { await tryOn() } }
                        .disabled(progress != nil || nothingChosen)
                        .opacity(nothingChosen ? 0.5 : 1)
                    if let cost { Text(cost).font(.footnote).foregroundStyle(Theme.muted) }
                }
                if let progress { progressCard(progress) }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                if let source, let result { resultCard(before: source, after: result) }
                if source == nil { FinishTryOnPromo(compact: false) }
            }
            .padding(20)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: result != nil)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: source != nil)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle(title.tr).navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickerItem) { _, item in Task { await load(item) } }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $captured).ignoresSafeArea() }
        .onChange(of: captured) { _, image in
            guard let image else { return }
            captured = nil
            start(with: image)
        }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .task {
            guard let initialSource, source == nil else { return }
            start(with: initialSource)
            if autoTryOn { await tryOn() }
        }
    }

    /// Примерка считается на iPhone — бесплатно и без интернета.
    private var cost: String? { "Бесплатно: считает сам iPhone, фото никуда не отправляется.".tr }

    // MARK: Части экрана

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            KickerLabel("Фото комнаты → новая отделка", icon: "paintbrush.pointed.fill")
            Text("Примерьте краску и пол\nв своей комнате").font(.system(.title, design: .default, weight: .heavy)).tracking(-0.8)
                .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text("Снимите комнату — выберите цвет стен, пол и потолок. Нейросеть сама найдёт стены, пол и потолок, а свет, тени и мебель оставит как на фото.")
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private var photoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let source {
                Image(uiImage: source).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 260).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Text("Ваше фото").font(.footnote.weight(.bold)).padding(.horizontal, 9).padding(.vertical, 5)
                            .foregroundStyle(.white).glassSurface(in: MaketPlate(), tone: .dark).padding(10)
                    }
                    .transition(.scale(scale: 0.97).combined(with: .opacity))
            }
            HStack(spacing: 10) {
                Button { showCamera = true } label: {
                    Label(source == nil ? "Снять комнату" : "Другое фото", systemImage: "camera.fill").font(.buttonLabel)
                        .frame(maxWidth: .infinity).frame(minHeight: 52).foregroundStyle(Theme.onAccent)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                }
                .buttonStyle(PremiumPressStyle())
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Из галереи", systemImage: "photo.on.rectangle").font(.buttonLabel)
                        .frame(maxWidth: .infinity).frame(minHeight: 52).foregroundStyle(Theme.accent)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            if source == nil {
                Label("Лучше снимать с порога, держа телефон ровно: видно стены и пол.", systemImage: "lightbulb")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .softCard()
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 18) {
            row(title: "Стены", icon: "paintbrush.fill", palette: .pink, value: wall?.name) {
                keepChip(selected: wall == nil) { wall = nil }
                ForEach(FinishCatalog.walls) { item in colorChip(item, selected: wall == item) { wall = item } }
            }
            row(title: "Пол", icon: "square.grid.3x3.fill", palette: .amber, value: floor?.name) {
                keepChip(selected: floor == nil) { floor = nil }
                ForEach(FinishCatalog.floors) { item in floorChip(item, selected: floor == item) { floor = item } }
                ForEach(materials.items(for: .floor)) { material in
                    let item = FinishFloor(id: material.key, name: material.name)
                    floorChip(item, selected: floor == item) { floor = item }
                }
                Button { addingMaterial = true } label: { AddUserMaterialTile(size: 46) }.buttonStyle(.plain)
            }
            row(title: "Потолок", icon: "light.recessed", palette: .blue, value: ceiling?.name) {
                keepChip(selected: ceiling == nil) { ceiling = nil }
                ForEach(FinishCatalog.ceilings) { item in colorChip(item, selected: ceiling == item) { ceiling = item } }
            }
        }
        .padding(16)
        .softCard()
        .sheet(isPresented: $addingMaterial) {
            UserMaterialEditor(use: .floor) { material in floor = FinishFloor(id: material.key, name: material.name) }
        }
    }

    private func row<Content: View>(title: String, icon: String, palette: IconPalette, value: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                GradientIconTile(icon, palette: palette, size: 30)
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                Text((value ?? "Как есть").tr).font(.subheadline).foregroundStyle(Theme.muted)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: value)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) { content() }.padding(.vertical, 4).padding(.horizontal, 2)
            }
        }
    }

    private func keepChip(selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: "nosign").font(.title3).foregroundStyle(Theme.muted)
                .frame(width: 46, height: 46).background(Theme.panelRaised, in: Circle())
                .overlay(Circle().strokeBorder(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 3 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Оставить как есть")
    }

    private func colorChip(_ item: FinishSwatch, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Circle().fill(item.color).frame(width: 46, height: 46)
                .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
                .overlay(Circle().strokeBorder(selected ? Theme.accent : .clear, lineWidth: 3).padding(-4))
                .scaleEffect(selected ? 1.06 : 1)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name.tr)
    }

    private func floorChip(_ item: FinishFloor, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Group {
                if let image = item.image { Image(uiImage: image).resizable().scaledToFill() } else { Theme.panelRaised }
            }
            .frame(width: 46, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 3).padding(-4))
            .scaleEffect(selected ? 1.06 : 1)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name.tr)
    }

    private func progressCard(_ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                GradientIconTile("wand.and.stars", palette: .violet, size: 34)
                    .symbolEffect(.pulse, isActive: true)
                Text(stage.isEmpty ? "Нейросеть работает".tr : stage).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            ProgressView(value: value)
            Text("Обычно несколько секунд.").font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(16)
        .softCard(radius: 18)
    }

    private func resultCard(before: UIImage, after: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            BeforeAfterSlider(before: before, after: after)
                .aspectRatio(after.size.width / max(1, after.size.height), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            Text(appliedSummary).font(.footnote).foregroundStyle(Theme.muted)
            if let resultTime { PerfDoneLabel(text: resultTime) }
            HStack(spacing: 10) {
                Button { save(after) } label: {
                    Label(saved ? "Сохранено" : "В Фото", systemImage: saved ? "checkmark" : "square.and.arrow.down").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(14).foregroundStyle(Theme.accent)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                Button { shareImage(after) } label: {
                    Label("Поделиться", systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(14).foregroundStyle(Theme.accent)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            nextSteps(before: before, after: after)
        }
        .padding(16)
        .softCard()
    }

    /// Пол из плитки считает калькулятор плитки; остальные полы — по размерам комнаты.
    private var tileFloorChosen: Bool { floor?.id.hasPrefix("tile") ?? false }

    /// Что дальше после примерки: посчитать материал для выбранной отделки и положить фото в проект.
    private func nextSteps(before: UIImage, after: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            KickerLabel("Что дальше", icon: "arrow.right.circle.fill")
            if wall != nil {
                NavigationLink { CalculatorView(kind: .paint) } label: {
                    SecondaryActionLabel(title: "Посчитать краску для стен", icon: "paintbrush.fill")
                }
                .buttonStyle(PremiumPressStyle())
            }
            if tileFloorChosen {
                NavigationLink { CalculatorView(kind: .tiles) } label: {
                    SecondaryActionLabel(title: "Посчитать плитку для пола", icon: "square.grid.3x3.fill")
                }
                .buttonStyle(PremiumPressStyle())
            }
            if wall == nil && !tileFloorChosen {
                NavigationLink { PhotoRoomView(initialPhotos: [before]) } label: {
                    SecondaryActionLabel(title: "Размеры и материалы по этому фото", icon: "ruler")
                }
                .buttonStyle(PremiumPressStyle())
            }
            Button { addToProject(after) } label: {
                SecondaryActionLabel(title: addedToProject ? "В проекте" : "В проект", icon: addedToProject ? "checkmark" : "folder.badge.plus")
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(addedToProject)
        }
        .padding(.top, 4)
    }

    /// Предупреждение о качестве фото — над кнопкой «Примерить».
    private var qualityBanner: some View {
        let retake: (() -> Void)? = UIImagePickerController.isSourceTypeAvailable(.camera) ? { showCamera = true } : nil
        return PhotoQualityBanner(report: qualityAccepted ? nil : quality, checking: checkingQuality, nudge: qualityNudge,
                                  onRetake: retake, onBrighten: { brighten() },
                                  onContinue: { withAnimation(.snappy) { qualityAccepted = true } })
    }

    // MARK: Действия

    private func start(with image: UIImage) {
        source = image
        result = nil
        error = nil
        saved = false
        addedToProject = false
        quality = nil
        qualityAccepted = false
        checkingQuality = true
        Task {
            let report = await PhotoQuality.assess(image)
            guard source === image else { return }
            withAnimation(.snappy) {
                quality = report
                checkingQuality = false
            }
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
            start(with: lighter)
        }
    }

    private func addToProject(_ image: UIImage) {
        do {
            try store.addProjectPhoto(image, caption: "Примерка отделки".tr + ": " + appliedSummary)
            addedToProject = true
            Haptics.success()
        } catch { self.error = error.localizedDescription }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        defer { pickerItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
                error = "Не удалось открыть фото.".tr
                return
            }
            start(with: image)
        } catch { self.error = error.localizedDescription }
    }

    private func tryOn() async {
        guard let source, progress == nil else { return }
        // Фото с замечанием: сначала ответ на предупреждение над кнопкой.
        if quality?.hasIssues == true && !qualityAccepted {
            qualityNudge += 1
            Haptics.warning()
            return
        }
        error = nil
        saved = false
        addedToProject = false
        progress = 0.02
        stage = "Нейросеть находит стены, пол и потолок".tr
        UIApplication.shared.isIdleTimerDisabled = true
        defer { progress = nil; UIApplication.shared.isIdleTimerDisabled = false }
        let started = Date()
        resultTime = nil
        let asked = chosenSummary
        var choice = FinishChoice()
        choice.wall = wall.flatMap { FinishChoice.linear(hex: $0.hex) }
        choice.ceiling = ceiling.flatMap { FinishChoice.linear(hex: $0.hex) }
        choice.floor = floor?.id
        do {
            let output = try await FinishEngine.apply(source, choice: choice) { value, text in
                progress = value
                stage = text
            }
            // Во время примерки выбрали другое фото — результат прежнего к нему не прикладываем.
            guard self.source === source else { return }
            let seconds = Date().timeIntervalSince(started)
            PerfLog.record(kind: .finishTryOn, seconds: seconds, firstFrame: seconds, started: started)
            resultTime = PerfText.done(seconds)
            appliedSummary = asked
            withAnimation(.snappy) { result = output.image }
            var missing: [String] = []
            if choice.wall != nil && !output.found.walls { missing.append("стены".tr) }
            if choice.floor != nil && !output.found.floor { missing.append("пол".tr) }
            if choice.ceiling != nil && !output.found.ceiling { missing.append("потолок".tr) }
            if !missing.isEmpty { error = "На этом фото не видно: ".tr + missing.joined(separator: ", ") + "." }
            Haptics.success()
            store.registerMeaningfulAction()
        } catch {
            PerfLog.record(kind: .finishTryOn, seconds: Date().timeIntervalSince(started), outcome: .failed, started: started)
            self.error = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Примерка отделки")
        }
    }

    private func save(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { error = "Разрешите приложению сохранять изображения в Фото.".tr }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, saveError in
                DispatchQueue.main.async {
                    if success { saved = true; Haptics.success() } else { error = saveError?.localizedDescription ?? "Не удалось сохранить изображение.".tr }
                }
            }
        }
    }

    private func shareImage(_ image: UIImage) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\("Примерка отделки".tr).jpg")
        guard let data = image.jpegData(compressionQuality: 0.92), (try? data.write(to: url)) != nil else { return }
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
                        Text("Было → стало").font(.footnote.weight(.heavy)).padding(.horizontal, 9).padding(.vertical, 5)
                            .foregroundStyle(.white).glassSurface(in: MaketPlate(), tone: .dark).padding(10)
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

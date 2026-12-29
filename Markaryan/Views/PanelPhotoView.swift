import PhotosUI
import SwiftUI
import Vision

// MARK: - «Щиток на фото»: каждый автомат подписан, а пропал свет — видно, какой поднять
//
// Снимок лежит в фото объекта, места автоматов и подписи — рядом с ним на этом iPhone. Надписи «C16» читает сам телефон, без сети и
// бесплатно (Core/PanelPhoto). Чья линия — на корпусе не написано: приложение подсказывает, а подтверждает человек.

/// Щиток объекта: фото и подписи.
@MainActor enum PanelShotBook {
    static func key(_ object: UUID?) -> String { "panelShot." + (object ?? AppStore.looseWorkID).uuidString }

    static func load(_ object: UUID?) -> PanelShot? {
        UserDefaults.standard.data(forKey: key(object)).flatMap { try? JSONDecoder().decode(PanelShot.self, from: $0) }
    }

    static func save(_ shot: PanelShot?, object: UUID?) {
        guard let shot, let data = try? JSONEncoder().encode(shot) else { return UserDefaults.standard.removeObject(forKey: key(object)) }
        UserDefaults.standard.set(data, forKey: key(object))
    }
}

struct PanelPhotoView: View {
    /// Щиток схемы — подсказывает имена линий; nil — комнат нет.
    let panel: EngPanel?
    #if DEBUG
    /// Для снимков экрана: готовый щиток без камеры.
    var demo: (UIImage, PanelShot)?
    #endif
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var shot: PanelShot?
    @State private var picture: UIImage?
    @State private var reading = false
    @State private var picked: UUID?
    /// Подписывают этот автомат.
    @State private var naming: PanelShot.Mark?
    /// Ищем, какой поднять.
    @State private var lost: UUID?
    @State private var problem: String?
    @State private var showCamera = false
    @State private var showGallery = false
    @State private var captured: UIImage?
    @State private var item: PhotosPickerItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: "Щиток на фото", note: shot == nil ? "Снимите один раз — подпишем каждый автомат." : "")
                if let picture, let shot { board(picture, shot) } else { begin }
                if let problem { MaketDisabledReason(problem, symbol: "exclamationmark.triangle") }
                if shot != nil, picture != nil { below }
            }
            .padding(.horizontal, 20).padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { bar }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear(perform: open)
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $captured).ignoresSafeArea() }
        .photosPicker(isPresented: $showGallery, selection: $item, matching: .images)
        .onChange(of: captured) { _, image in if let image { captured = nil; take(image) } }
        .onChange(of: item) { _, chosen in Task { await load(chosen) } }
        .sheet(item: $naming) { mark in PanelNameSheet(mark: mark, names: names, onName: { rename(mark.id, $0) }, onRemove: { remove(mark.id) }) }
    }

    // MARK: Начало

    private var begin: some View {
        VStack(alignment: .leading, spacing: 14) {
            MaketEmptyState(symbol: "bolt.square", title: "Пропадёт свет — покажем, какой поднять", text: "Откройте дверцу и снимите щиток прямо, чтобы читались надписи «C16». Внутрь руками не лезьте.", plain: true)
        }
    }

    @ViewBuilder private var bar: some View {
        if reading {
            PrimaryButton(title: "Читаем надписи…", icon: "text.viewfinder") {}.disabled(true)
        } else if shot == nil || picture == nil {
            PhotoStartBar(title: "Сфотографировать щиток", note: "Бесплатно и без интернета".tr, camera: { showCamera = true }, gallery: { showGallery = true })
        } else if lost != nil {
            PrimaryButton(title: "Свет вернулся", icon: "checkmark") { withAnimation(.snappy) { lost = nil }; Haptics.success() }
        } else if let next = shot?.marks.first(where: { $0.name.isEmpty || $0.guessed }) {
            PrimaryButton(title: "Подписать следующий", icon: "tag") { naming = next }
        }
    }

    // MARK: Фото с подписями

    private func board(_ picture: UIImage, _ shot: PanelShot) -> some View {
        let ratio = picture.size.width / max(picture.size.height, 1)
        return VStack(alignment: .leading, spacing: 10) {
            Image(uiImage: picture).resizable().aspectRatio(ratio, contentMode: .fit)
                .overlay {
                    GeometryReader { box in
                        ZStack(alignment: .topLeading) {
                            if lost != nil { Color.black.opacity(0.45) }
                            ForEach(shot.marks) { mark in frame(mark, box.size) }
                        }
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { touch($0.location, box.size) })
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let lost, let mark = shot.marks.first(where: { $0.id == lost }) { rescue(mark, shot) } else if !reading {
                Text(shot.marks.isEmpty ? "Надписи не прочитались. Коснитесь автомата на фото — отметим его." : "Коснитесь автомата, чтобы подписать. Нет рамки — коснитесь его, добавим.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func frame(_ mark: PanelShot.Mark, _ size: CGSize) -> some View {
        let found = mark.id == lost, dim = lost != nil && !found
        let color: Color = found ? Theme.sceneAccent : mark.name.isEmpty ? Theme.onScene : mark.guessed ? Theme.sceneAccent.opacity(0.8) : Theme.sceneAccent
        let width = mark.width * size.width, height = mark.height * size.height
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(color, style: StrokeStyle(lineWidth: found ? 4 : 2, dash: mark.guessed ? [5, 4] : []))
                .background(found ? Theme.sceneAccent.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            if !mark.name.isEmpty || mark.rating != nil {
                Text(verbatim: mark.name.isEmpty ? "\(mark.rating ?? 0) A" : mark.name).font(.system(size: 11, weight: .bold)).lineLimit(3).minimumScaleFactor(0.6)
                    .multilineTextAlignment(.center).foregroundStyle(Theme.onScene).padding(3)
                    .background(Theme.photoTag.opacity(0.86), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .rotationEffect(.degrees(width < 34 && mark.name.count > 4 ? -90 : 0))
                    .frame(width: width < 34 && mark.name.count > 4 ? height : width)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: width, height: height)
        .opacity(dim ? 0.35 : 1)
        .position(x: mark.x * size.width, y: mark.y * size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: mark.name.isEmpty ? "Автомат без подписи".tr : mark.name))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { naming = mark }
    }

    /// «Поднимите вот этот»: который слева и в каком ряду.
    private func rescue(_ mark: PanelShot.Mark, _ shot: PanelShot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Поднимите вот этот").maketFont(26, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.onHero)
            if let spot = shot.spot(mark.id) { Text(verbatim: Self.words(spot)).font(.headline).foregroundStyle(Theme.sceneAccent) }
            Text("Рычажок — вниз и снова вверх до щелчка. Сразу выбило опять — не включайте больше: вынимайте вилки из розеток этой линии и зовите электрика.")
                .font(.subheadline).foregroundStyle(Theme.onHeroMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
    }

    private static let ordinals = ["Первый", "Второй", "Третий", "Четвёртый", "Пятый", "Шестой", "Седьмой", "Восьмой", "Девятый", "Десятый", "Одиннадцатый", "Двенадцатый"]

    /// «Третий слева в верхнем ряду».
    static func words(_ spot: PanelShot.Spot) -> String {
        let place = String(format: "%@ слева".tr, ordinals.indices.contains(spot.place - 1) ? ordinals[spot.place - 1].tr : "№ \(spot.place)")
        guard spot.rows > 1 else { return place }
        if spot.row == 1 { return place + ", " + "верхний ряд".tr }
        if spot.row == spot.rows { return place + ", " + "нижний ряд".tr }
        return place + ", " + String(format: "ряд %lld сверху".tr, spot.row)
    }

    // MARK: Что не работает

    @ViewBuilder private var below: some View {
        let list = shot?.named ?? []
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Что пропало?")
                FlowLayout(spacing: 8) {
                    ForEach(list) { mark in
                        Button { Haptics.selection(); withAnimation(.snappy) { lost = lost == mark.id ? nil : mark.id } } label: {
                            Text(verbatim: mark.name).font(.subheadline.weight(.bold)).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(lost == mark.id)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityAddTraits(lost == mark.id ? .isSelected : [])
                    }
                }
            }
        }
        if shot?.marks.contains(where: \.guessed) == true {
            MWNote(text: "Имена с пунктиром приложение предположило по схеме. Проверьте: выключите автомат и посмотрите, что погасло.".tr)
        }
        MaketActionGroup {
            MaketActionRow(symbol: "camera", title: "Снять заново", detail: "если щиток переделали") {
                if UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true } else { showGallery = true }
            }
        }
    }

    /// Имена, из которых выбирают: линии схемы, а без неё — обычные.
    private var names: [String] {
        if let panel { return ["Всё сразу".tr] + panel.circuits.map(EngText.circuit) }
        return ["Всё сразу", "Кухня", "Свет", "Розетки", "Ванная", "Спальня", "Гостиная", "Детская", "Прихожая", "Плита", "Духовка", "Стиралка", "Водонагреватель", "Кондиционер"].map(\.tr)
    }

    // MARK: Действия

    private func open() {
        guard shot == nil else { return }
        #if DEBUG
        if let demo { picture = demo.0; shot = demo.1; lost = demo.1.named.dropFirst().first?.id; return }
        #endif
        guard let saved = PanelShotBook.load(store.activeProjectID) else { return }
        shot = saved
        if let id = UUID(uuidString: saved.picture), let photo = store.projectPhotos.first(where: { $0.id == id }), let url = store.projectPhotoURL(photo) {
            picture = PhotoQuality.downsample((try? Data(contentsOf: url)) ?? Data(), maxPixel: 1800)
        }
        // Снимок удалили из фото объекта: места автоматов без него ничего не значат.
        if picture == nil { shot = nil }
    }

    private func load(_ chosen: PhotosPickerItem?) async {
        guard let chosen else { return }
        item = nil
        guard let data = try? await chosen.loadTransferable(type: Data.self), let image = PhotoQuality.downsample(data, maxPixel: 2400) ?? UIImage(data: data) else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        take(image)
    }

    private func take(_ image: UIImage) {
        let before = shot.flatMap { old in picture.map { (shot: old, picture: $0) } }, object = store.activeProjectID
        problem = nil
        lost = nil
        reading = true
        picture = image
        shot = PanelShot(picture: "")
        let box = HouseBuildBox(value: image)
        let scheme: [(rating: Int, name: String)] = panel.map { panel in
            PanelStrip.breakers(panel).map { (Int(PanelWords.rating($0, panel)) ?? 0, $0.kind == .main ? "Всё сразу".tr : PanelWords.name($0, panel)) }
        } ?? []
        Task {
            let words = await Task.detached(priority: .userInitiated) { Self.read(box.value) }.value
            var marks = PanelShot.marks(words)
            let stickers = PanelShot.captions(words, for: marks), guesses = PanelShot.names(marks, ratings: scheme)
            for index in marks.indices {
                if let own = stickers[marks[index].id] { marks[index].name = own } else if let guess = guesses[marks[index].id] { marks[index].name = guess; marks[index].guessed = true }
            }
            reading = false
            if let before {
                // Смазанный кадр: прежний снимок с подписями важнее.
                guard !marks.isEmpty else {
                    (shot, picture) = (before.shot, before.picture)
                    problem = "Автоматы не прочитались. Снимите ближе и прямо."
                    Haptics.warning()
                    return
                }
                marks = PanelShot.named(marks, like: before.shot.marks)
            }
            do {
                let id = try store.addProjectPhoto(image, caption: "Щиток".tr, roomID: nil, wall: nil, hidden: nil, takenAt: Date())
                keep(PanelShot(picture: id.uuidString, marks: marks))
                if let before {
                    UndoCenter.shared.offer("Снимок щитка заменён") {
                        (shot, picture) = (before.shot, before.picture)
                        PanelShotBook.save(before.shot, object: object)
                    }
                }
                if marks.isEmpty { Haptics.warning() } else { Haptics.success() }
            } catch {
                shot = PanelShot(picture: "", marks: marks)
                problem = error.localizedDescription
            }
        }
    }

    /// Надписи на щитке с рамками; y — вниз, как на экране.
    nonisolated private static func read(_ image: UIImage) -> [PanelShot.Word] {
        guard let picture = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.006
        let handler = VNImageRequestHandler(cgImage: picture, orientation: CGImagePropertyOrientation(image.imageOrientation), options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { item in
            guard let best = item.topCandidates(1).first, best.confidence > 0.25 else { return nil }
            let b = item.boundingBox
            return PanelShot.Word(text: best.string, x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
        }
    }

    private func keep(_ next: PanelShot) {
        shot = next
        if !next.picture.isEmpty { PanelShotBook.save(next, object: store.activeProjectID) }
    }

    /// Касание: на автомате — подписать, на пустом месте — добавить его.
    private func touch(_ point: CGPoint, _ size: CGSize) {
        guard var next = shot, !reading, size.width > 1, size.height > 1 else { return }
        let x = point.x / size.width, y = point.y / size.height
        if let hit = next.marks.filter({ abs($0.x - x) <= $0.width / 2 && abs($0.y - y) <= $0.height / 2 }).min(by: { abs($0.x - x) < abs($1.x - x) }) {
            Haptics.selection()
            if lost != nil { withAnimation(.snappy) { lost = nil } } else { naming = hit }
            return
        }
        guard lost == nil else { withAnimation(.snappy) { lost = nil }; return }
        let like = next.marks.min { abs($0.x - x) < abs($1.x - x) }
        let mark = PanelShot.Mark(x: x, y: y, width: like?.width ?? 0.08, height: like?.height ?? 0.2)
        next.marks.append(mark)
        keep(next)
        Haptics.tap()
        naming = mark
    }

    private func rename(_ id: UUID, _ name: String) {
        guard var next = shot, let index = next.marks.firstIndex(where: { $0.id == id }) else { return }
        next.marks[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        next.marks[index].guessed = false
        keep(next)
        Haptics.success()
    }

    private func remove(_ id: UUID) {
        guard var next = shot else { return }
        next.marks.removeAll { $0.id == id }
        keep(next)
    }
}

/// «Что он выключает?» — из линий схемы или своими словами.
private struct PanelNameSheet: View {
    let mark: PanelShot.Mark
    let names: [String]
    let onName: (String) -> Void
    let onRemove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: "Что он выключает?", note: mark.rating.map { String(format: "Автомат %lld А. Не знаете — выключите его и посмотрите, что погасло.".tr, $0) } ?? "Не знаете — выключите его и посмотрите, что погасло.")
                FlowLayout(spacing: 8) {
                    ForEach(names, id: \.self) { name in
                        Button { onName(name); dismiss() } label: {
                            Text(verbatim: name).font(.subheadline.weight(.bold)).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(mark.name == name)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                }
                TextField("Или своими словами", text: $text).padding(14).fieldSurface(14, focused: !text.isEmpty).submitLabel(.done).onSubmit(save)
                PrimaryButton(title: "Готово", icon: "checkmark", action: save).maketDisabled(text.trimmingCharacters(in: .whitespaces).isEmpty ? "Выберите линию или напишите свою" : nil, dims: false)
                MaketLink("Это не автомат — убрать рамку") { onRemove(); dismiss() }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .screenBackground()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { if !names.contains(mark.name) { text = mark.name } }
    }

    private func save() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        onName(text)
        dismiss()
    }
}

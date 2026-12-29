import SwiftUI
import ImageIO
import UIKit

// MARK: - Снимок во весь экран — один просмотр на всё приложение
// Фото объекта: `MaketPhotoViewer(photoID: id, among: [id…])` — в «Фото и файлах», «Работах», комнате и актах; рендеры и файлы ИИ
// открывает «Фото и файлы» (FileViewer.swift) тем же листом `PicturePager`. Показывать во весь экран: `.fullScreenCover`.

/// Фото объекта: снимок целиком, щипок и двойное касание, листание набора. Подпись, «Когда снято» и «Где снято» правятся здесь же —
/// стена уже закрыта, второй раз не снять. Касание снимка прячет кнопки.
struct MaketPhotoViewer: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Набор, который листают, — по порядку списка, откуда пришли.
    private let among: [UUID]
    @State private var shown: String
    @State private var bare = false
    @State private var caption = ""
    @State private var askDate = false
    @State private var askPlace = false
    @State private var note: ViewerNote?
    @FocusState private var writing: Bool

    init(photoID: UUID, among: [UUID] = []) {
        self.among = among.contains(photoID) ? among : [photoID]
        _shown = State(initialValue: photoID.uuidString)
    }

    init(photo: ProjectPhoto) { self.init(photoID: photo.id) }

    /// Удалённых в наборе нет, «Отменить» возвращает снимок на его место.
    private var found: [AppStore.FoundPhoto] {
        let all = Dictionary(store.photosEverywhere.map { ($0.photo.id, $0) }, uniquingKeysWith: { first, _ in first })
        return among.compactMap { all[$0] }
    }

    var body: some View {
        let list = found
        let index = list.firstIndex { $0.photo.id.uuidString == shown } ?? 0
        ZStack {
            Theme.scene.ignoresSafeArea()
            PicturePager(pages: list.indices.map { page(list[$0], $0, of: list.count) }, shown: $shown) { tapped() }
            if !bare, list.indices.contains(index) {
                VStack(spacing: 0) {
                    if !writing { top(list[index], index, of: list.count) }
                    Spacer(minLength: 0)
                    bottom(list[index], in: list)
                }
                .transition(.opacity)
            } else if list.isEmpty {
                // Снимка на этом iPhone нет.
                VStack(alignment: .leading, spacing: 0) {
                    CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
                    Spacer(minLength: 0)
                    MissingPhotoView().frame(height: 260)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.top, 8)
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(bare)
        .helperScreen("Фото")
        .onAppear { caption = list.first { $0.photo.id.uuidString == shown }?.photo.caption ?? "" }
        .onChange(of: shown) { old, now in
            keepCaption(old)
            writing = false
            note = nil
            caption = list.first { $0.photo.id.uuidString == now }?.photo.caption ?? ""
        }
        .onChange(of: writing) { _, on in if !on { keepCaption(shown) } }
        // Удалили последний снимок набора — смотреть нечего.
        .onChange(of: list.count) { _, count in if count == 0 { dismiss() } }
        .onDisappear { keepCaption(shown) }
        .sheet(isPresented: $askDate) { if list.indices.contains(index) { PhotoDateSheet(photo: list[index].photo) } }
        .sheet(isPresented: $askPlace) { if list.indices.contains(index) { PhotoPlaceSheet(photo: list[index].photo) } }
    }

    private func page(_ item: AppStore.FoundPhoto, _ index: Int, of count: Int) -> PicturePager.Page {
        let number = count > 1 ? String(format: "Фото %lld из %lld".tr, index + 1, count) : "Фото".tr
        let label = item.photo.caption.isEmpty ? number : number + ", " + item.photo.caption
        return PicturePager.Page(id: item.photo.id.uuidString, url: store.projectPhotoURL(item.photo), label: label, about: item.photo.caption)
    }

    /// Касание снимка: пишут подпись — убрать клавиатуру, иначе — спрятать или вернуть кнопки.
    private func tapped() {
        if writing { writing = false; return }
        withAnimation(.easeInOut(duration: 0.2)) { bare.toggle() }
    }

    private func keepCaption(_ id: String) {
        guard let photo = found.first(where: { $0.photo.id.uuidString == id })?.photo else { return }
        let clean = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean != photo.caption else { return }
        store.changeProjectPhoto(photo.id) { $0.caption = clean }
    }

    // MARK: Верх

    private func top(_ item: AppStore.FoundPhoto, _ index: Int, of count: Int) -> some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            Spacer(minLength: 0)
            if count > 1 { ViewerCounter(index: index, count: count) }
            Spacer(minLength: 0)
            Menu { more(item) } label: { ViewerMoreFace() }
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    @ViewBuilder private func more(_ item: AppStore.FoundPhoto) -> some View {
        let photo = item.photo
        if store.projectPhotoURL(photo) != nil {
            Button { toPhotos(photo) } label: { Label("В «Фото»", systemImage: "square.and.arrow.down") }
        }
        if mine(item) {
            let hidden = photo.hidden == true
            Button { store.changeProjectPhoto(photo.id) { $0.hidden = hidden ? nil : true }; Haptics.selection() } label: {
                Label(hidden ? "Убрать из скрытых" : "В скрытые работы", systemImage: hidden ? "minus.circle" : "square.3.layers.3d")
            }
            if let room = photo.roomID, store.floorPlans.contains(where: { $0.id == room }) {
                if let wall = photo.wall {
                    Button { AppNavigator.shared.open(.wall(room, wall)) } label: {
                        Label(String(format: "%@: где трубы и где сверлить".tr, MaketWalls.title(wall)), systemImage: "square.split.bottomrightquarter")
                    }
                }
                Button { AppNavigator.shared.open(.room(room, .photos)) } label: { Label("Открыть комнату", systemImage: "square.split.bottomrightquarter") }
            }
        }
        Button(role: .destructive) { remove(photo) } label: { Label("Удалить", systemImage: "trash") }
    }

    // MARK: Низ

    private func bottom(_ item: AppStore.FoundPhoto, in list: [AppStore.FoundPhoto]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note { ViewerNoteLine(note: note) }
            HStack(spacing: 8) {
                TextField("Подпись к фото".tr, text: $caption, axis: .vertical).lineLimit(1...3)
                    .font(.headline).foregroundStyle(Theme.onScene).tint(Theme.sceneAccent)
                    .focused($writing).submitLabel(.done)
                    .onChange(of: caption) { _, text in if text.contains("\n") { caption = text.replacingOccurrences(of: "\n", with: " "); writing = false } }
                if writing {
                    Button("Готово") { writing = false }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sceneAccent)
                        .frame(minHeight: 44).contentShape(Rectangle()).buttonStyle(.plain)
                } else {
                    Image(systemName: "pencil").font(.headline).foregroundStyle(Theme.onScene.opacity(0.8)).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { writing = true }
            if !writing {
                FlowLayout(spacing: 8) {
                    chip(item.photo.dateText, "calendar", hint: "Когда снято") { askDate = true }
                    if mine(item) {
                        chip(place(item.photo), "mappin.and.ellipse", hint: "Где снято") { askPlace = true }
                    } else {
                        chip(String(format: "Объект «%@»: открыть".tr, item.name), "house", hint: "Открыть объект") { openObject(item) }
                    }
                }
                if let url = store.projectPhotoURL(item.photo) {
                    ShareLink(item: url) { MaketButtonFace(title: "Отправить", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
        }
        .modifier(ViewerBottom())
    }

    private func chip(_ title: String, _ symbol: String, hint: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(2).multilineTextAlignment(.leading)
                .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 44)
                .background(Theme.darkGlass, in: MaketPlate())
                .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityHint(Text(hint.tr))
    }

    /// Комнаты и стены знаем только у открытого объекта.
    private func mine(_ item: AppStore.FoundPhoto) -> Bool { item.object == nil || item.object == store.activeProjectID }

    private func place(_ photo: ProjectPhoto) -> String {
        guard let plan = photo.roomID.flatMap({ id in store.floorPlans.first { $0.id == id } }) else { return store.wholeTitle.tr }
        return photo.wall.map { plan.name.tr + " · " + MaketWalls.title($0) } ?? plan.name.tr
    }

    // MARK: Дела

    private func remove(_ photo: ProjectPhoto) {
        let list = found
        if let index = list.firstIndex(where: { $0.photo.id == photo.id }), list.count > 1 {
            shown = list[index + 1 < list.count ? index + 1 : index - 1].photo.id.uuidString
        }
        store.deletePhoto(photo.id)
    }

    private func openObject(_ item: AppStore.FoundPhoto) {
        guard let object = item.object else { return }
        dismiss()
        store.selectProject(object)
        AppNavigator.shared.open(.files)
    }

    private func toPhotos(_ photo: ProjectPhoto) {
        guard let url = store.projectPhotoURL(photo) else { return }
        Task { note = await ViewerNote.toPhotos(url, video: false) }
    }
}

// MARK: - «Когда снято» и «Где снято»

/// Дату знает сам снимок; мессенджеры её стирают — тогда скажет человек.
private struct PhotoDateSheet: View {
    let photo: ProjectPhoto
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Когда снято", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden().tint(Theme.accent)
                    .padding(.horizontal, 16)
            }
            .screenBackground()
            .maketPinned {
                PrimaryButton(title: "Готово", icon: "checkmark") { store.changeProjectPhoto(photo.id) { $0.takenAt = date }; dismiss() }
                if photo.takenAt != nil {
                    Button { store.changeProjectPhoto(photo.id) { $0.takenAt = nil }; dismiss() } label: { SecondaryActionLabel(title: "Дата неизвестна", icon: "questionmark") }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .pageTitle("Когда снято")
            .windowBar("Отмена") { dismiss() }
        }
        .presentationDetents([.large])
        .onAppear { date = photo.date }
    }
}

private struct PhotoPlaceSheet: View {
    let photo: ProjectPhoto
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var room: UUID?
    @State private var wall: Int?
    @State private var hidden = false

    var body: some View {
        NavigationStack {
            MaketForm { Section { PhotoPlaceFields(room: $room, wall: $wall, hidden: $hidden) } }
                .maketPinned {
                    PrimaryButton(title: "Готово", icon: "checkmark") {
                        store.updateProjectPhoto(photo.id, roomID: room, wall: room == nil ? nil : wall, hidden: hidden ? true : nil)
                        dismiss()
                    }
                }
                .pageTitle("Где снято")
                .windowBar("Отмена") { dismiss() }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            room = photo.roomID.flatMap { id in store.floorPlans.contains { $0.id == id } ? id : nil }
            wall = room == nil ? nil : photo.wall
            hidden = photo.hidden == true
        }
    }
}

/// Комната, стена и «скрытые работы» — одни и те же строки у нового снимка и у старого.
struct PhotoPlaceFields: View {
    @EnvironmentObject private var store: AppStore
    @Binding var room: UUID?
    @Binding var wall: Int?
    @Binding var hidden: Bool

    var body: some View {
        // Стена — номер в своей комнате: сменили комнату — стену выбирают заново.
        Picker("Комната", selection: Binding(get: { room }, set: { if $0 != room { wall = nil }; room = $0 })) {
            Text(store.wholeTitle.tr).tag(UUID?.none)
            ForEach(store.floorPlans) { plan in Text(plan.name.tr).tag(Optional(plan.id)) }
        }
        if let plan = room.flatMap({ id in store.floorPlans.first { $0.id == id } }) {
            let sides = MaketWalls.sides(plan)
            Picker("Стена", selection: $wall) {
                Text("Комната целиком").tag(Int?.none)
                ForEach(sides.indices, id: \.self) { index in Text(MaketWalls.title(index, length: sides[index].length)).tag(Optional(index)) }
                // Стены с таким номером у комнаты уже нет (переснята): выбор не пропадает молча.
                if let wall, !sides.indices.contains(wall) { Text(MaketWalls.title(wall)).tag(Optional(wall)) }
            }
        }
        Toggle("Скрытые работы — снято до закрытия стен", isOn: $hidden)
    }
}

// MARK: - Детали просмотра

/// Короткий ответ внизу просмотра: «Сохранено в «Фото»» или почему не вышло.
struct ViewerNote: Equatable {
    /// Русский ключ.
    var text: String
    var bad = false

    @MainActor static func toPhotos(_ url: URL, video: Bool) async -> ViewerNote {
        let ok = video ? await MediaSaver.save(videos: [url]) : await MediaSaver.save(images: UIImage(contentsOfFile: url.path).map { [$0] } ?? [])
        if ok { Haptics.success() } else { Haptics.warning() }
        return ok ? ViewerNote(text: "Сохранено в «Фото»") : ViewerNote(text: "Нет доступа к «Фото» — разрешите в Настройках или отправьте файл себе.", bad: true)
    }
}

struct ViewerNoteLine: View {
    let note: ViewerNote

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: note.bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(note.bad ? Theme.sceneDanger : Theme.sceneAccent).accessibilityHidden(true)
            Text(note.text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        .onAppear { UIAccessibility.post(notification: .announcement, argument: note.text.tr) }
    }
}

/// «2 из 5».
struct ViewerCounter: View {
    let index: Int
    let count: Int

    var body: some View {
        Text(verbatim: String(format: "%lld из %lld".tr, index + 1, count)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.onScene)
            .padding(.horizontal, 14).frame(minHeight: 40).background(Theme.darkGlass, in: MaketPlate())
            .accessibilityHidden(true) // номер уже в имени снимка
    }
}

/// «Ещё» на тёмном.
struct ViewerMoreFace: View {
    var body: some View {
        Text("Ещё").font(.callout.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(1)
            .padding(.horizontal, 14).frame(minWidth: 48, minHeight: 48)
            .background(Theme.darkGlass, in: MaketPlate()).contentShape(MaketPlate())
    }
}

/// Кнопки внизу лежат на тени: видны и на белом снимке.
struct ViewerBottom: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 12)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, Theme.scene.opacity(0.8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
            }
    }
}

/// Лист картинок: листать пальцем, приближать щипком. Файлы читаются по одному, с диска и не на главном потоке.
struct PicturePager: View {
    struct Page: Identifiable, Equatable {
        let id: String
        /// nil — файла на этом iPhone нет.
        let url: URL?
        /// Что скажет VoiceOver.
        let label: String
        /// О чём снимок — для «Попросить прислать».
        var about = ""
    }

    let pages: [Page]
    @Binding var shown: String
    /// Касание снимка.
    let onTap: () -> Void

    var body: some View {
        TabView(selection: $shown) {
            ForEach(pages) { page in
                PictureStage(page: page, onTap: onTap)
                    .accessibilityAdjustableAction { turn($0) }
                    .tag(page.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
    }

    /// VoiceOver: смахнуть вверх или вниз — следующий или предыдущий снимок.
    private func turn(_ way: AccessibilityAdjustmentDirection) {
        guard let index = pages.firstIndex(where: { $0.id == shown }) else { return }
        let next = way == .increment ? index + 1 : index - 1
        if pages.indices.contains(next) { shown = pages[next].id }
    }
}

private struct PictureStage: View {
    let page: PicturePager.Page
    let onTap: () -> Void
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                ZoomPicture(image: image, onTap: { _ in onTap() }).accessibilityLabel(Text(verbatim: page.label))
            } else if failed {
                MissingPhotoView(about: page.about).frame(height: 260).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)).padding(24)
            } else {
                ProgressView().tint(Theme.onScene)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // Мимо снимка — то же, что по снимку.
        .onTapGesture { onTap() }
        .task(id: page.url) {
            guard let url = page.url else { failed = true; return }
            let loaded = await Task.detached(priority: .userInitiated) { Self.read(url) }.value
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) { image = loaded; failed = loaded == nil }
        }
        // Ушли на соседний снимок — большой в памяти не держим.
        .onDisappear { image = nil }
    }

    /// 2 560 px хватает, чтобы приблизить впятеро; в общий кэш миниатюр такие большие не кладём.
    nonisolated private static func read(_ url: URL) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2560
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: picture)
    }
}

// MARK: Приблизить пальцами

/// Картинка, которую можно приблизить щипком и двигать; двойное касание — ближе и обратно.
struct ZoomPicture: UIViewRepresentable {
    let image: UIImage
    /// Касание по картинке, доли ширины и высоты: отметить место. nil — касание ничего не делает.
    var onTap: ((CGPoint) -> Void)? = nil
    var mark: CGPoint? = nil

    final class Host: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()
        let ring = CAShapeLayer()
        var onTap: ((CGPoint) -> Void)?
        var mark: CGPoint? { didSet { if mark != oldValue { drawRing() } } }
        private var laidOut: CGSize = .zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            minimumZoomScale = 1
            maximumZoomScale = 5
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
            picture.isUserInteractionEnabled = true
            addSubview(picture)
            ring.fillColor = nil
            ring.strokeColor = UIColor(Theme.fill).cgColor
            ring.lineWidth = 4
            picture.layer.addSublayer(ring)
            let twice = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            twice.numberOfTapsRequired = 2
            let once = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            once.require(toFail: twice)
            addGestureRecognizer(twice)
            addGestureRecognizer(once)
        }
        required init?(coder: NSCoder) { nil }

        func show(_ image: UIImage) {
            guard picture.image !== image else { return }
            picture.image = image
            laidOut = .zero
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != laidOut, let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0 else { return center() }
            laidOut = bounds.size
            zoomScale = 1
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            picture.frame = CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
            contentSize = picture.frame.size
            center()
            drawRing()
        }

        /// Меньше экрана — посередине.
        private func center() {
            contentInset = UIEdgeInsets(top: max(0, (bounds.height - picture.frame.height) / 2), left: max(0, (bounds.width - picture.frame.width) / 2), bottom: 0, right: 0)
        }

        private func drawRing() {
            guard let mark, picture.bounds.width > 0 else { ring.path = nil; return }
            let r = picture.bounds.width * 0.09
            ring.path = UIBezierPath(ovalIn: CGRect(x: mark.x * picture.bounds.width - r, y: mark.y * picture.bounds.height - r, width: r * 2, height: r * 2)).cgPath
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

        @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
            if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
            let at = gesture.location(in: picture), side = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: at.x - side.width / 2, y: at.y - side.height / 2, width: side.width, height: side.height), animated: true)
        }

        @objc private func tap(_ gesture: UITapGestureRecognizer) {
            let at = gesture.location(in: picture), box = picture.bounds
            guard box.width > 0, box.contains(at) else { return }
            onTap?(CGPoint(x: at.x / box.width, y: at.y / box.height))
        }
    }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.backgroundColor = .clear
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        host.show(image)
        host.onTap = onTap
        host.mark = mark
        host.isAccessibilityElement = true
        host.accessibilityTraits = .image
    }
}

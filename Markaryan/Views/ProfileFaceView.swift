import SwiftUI
import Vision

// MARK: - Картинка профиля
// Готовая, буква имени или своё фото: в шапке вкладок, в «Профиле» и в «Аккаунте» — одна и та же. Правила и кадр — Core/ProfileFace.swift.
// Фото никуда не уходит: лицо на нём ищет сам iPhone, хранится оно рядом с данными приложения и стирается вместе с ними.

@MainActor final class ProfileFaceStore: ObservableObject {
    static let shared = ProfileFaceStore()

    @Published private(set) var face: ProfileFace
    /// Своё фото. Выбрали готовую картинку — оно остаётся в ряду, пока человек сам не уберёт.
    @Published private(set) var photo: UIImage?

    /// Сторона готового кадра в точках.
    static let side = 480.0
    private static var file: URL? { StoreFiles.base?.appendingPathComponent("Profile", isDirectory: true).appendingPathComponent("face.jpg") }

    private init() {
        let own = Self.file.flatMap { try? Data(contentsOf: $0) }.flatMap { UIImage(data: $0) }
        let kept = ProfileFace(UserDefaults.standard.string(forKey: ProfileFace.key))
        photo = own
        face = kept == .photo && own == nil ? .start : kept
    }

    func pick(_ wanted: ProfileFace) {
        guard wanted != .photo || photo != nil else { return }
        face = wanted
        UserDefaults.standard.set(wanted.stored, forKey: ProfileFace.key)
    }

    /// Поставить своё фото. false — не записалось: на iPhone нет места.
    func keep(_ image: UIImage) -> Bool {
        guard let file = Self.file, let data = image.jpegData(compressionQuality: 0.86) else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: StoreFiles.writing)) != nil else { return false }
        photo = image
        pick(.photo)
        return true
    }

    func removePhoto() {
        if let file = Self.file { try? FileManager.default.removeItem(at: file) }
        photo = nil
        if face == .photo { pick(.start) }
    }
}

/// Картинка профиля в жёлтом кольце.
struct ProfileFaceTile: View {
    /// Что показать; nil — выбранное.
    var face: ProfileFace? = nil
    /// Буква имени; имени ещё нет — на её месте значок человека.
    let letter: String
    var size: CGFloat = 44
    var ring = true
    @ObservedObject private var faces = ProfileFaceStore.shared

    var body: some View {
        picture
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay { if ring { Circle().strokeBorder(Theme.fill, lineWidth: max(2, size * 0.028)) } }
    }

    @ViewBuilder private var picture: some View {
        switch face ?? faces.face {
        case .ready(let name):
            Image("face-\(name)").resizable().interpolation(.high).scaledToFill()
        case .photo:
            if let photo = faces.photo { Image(uiImage: photo).resizable().interpolation(.high).scaledToFill() } else { initial }
        case .letter:
            initial
        }
    }

    private var initial: some View {
        ZStack {
            Theme.fill
            Group { if letter.isEmpty { Image(systemName: "person.fill") } else { Text(verbatim: letter) } }
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
        }
    }
}

// MARK: - «Ваше фото»

struct ProfileFaceView: View {
    @ObservedObject private var faces = ProfileFaceStore.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @AppStorage(MaketUserName.key) private var ownName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var source: PhotoSource?
    /// Снимок, который ставят в круг: пока он есть, на экране только круг, «ближе — дальше» и «Готово».
    @State private var shot: Shot?
    @State private var looking = false
    /// Сколько нынешнего движения уже в кадре и откуда оно началось: палец и щипок идут вместе, поэтому каждый добавляет только новое.
    @State private var moved = (from: CGPoint.zero, by: CGSize.zero)
    @State private var grown = (from: CGPoint.zero, by: CGFloat(1))

    private struct Shot { let image: UIImage; var crop: FaceCrop }
    private static let circle: CGFloat = 232

    private var letter: String { UserName.letter(own: ownName, signer: company.profile.signerName) ?? "" }

    var body: some View {
        Group {
            if shot == nil { page } else { page.maketPinned { done } }
        }
        .screenBackground()
        .pageTitle(Text("Ваше фото"))
        .helperScreen("Ваше фото")
        .photoSource($source) { picked in if let image = picked.first?.image { place(image) } }
        .holdsScreen(shot != nil || looking)
        .interactiveDismissDisabled(shot != nil)
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 22) {
                big.padding(.top, 14)
                if shot == nil { ways; ready } else { closer }
            }
            .padding(.horizontal, 20).padding(.bottom, 28)
            .readableWidth(600)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(shot != nil)
    }

    // MARK: Круг

    private var big: some View {
        ZStack {
            if let shot {
                let box = shot.crop.frame(Self.circle)
                Image(uiImage: shot.image).resizable()
                    .frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                    .accessibilityLabel(Text("Ваше фото"))
                    .accessibilityHint(Text("Проведите вверх или вниз, чтобы приблизить или отдалить"))
                    .accessibilityAdjustableAction { way in self.shot?.crop.zoom(to: shot.crop.zoom + (way == .increment ? 0.25 : -0.25)) }
            } else {
                ProfileFaceTile(letter: letter, size: Self.circle, ring: false).id(faces.face)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.86).combined(with: .opacity))
                    .accessibilityElement().accessibilityLabel(Text(faces.face.title.tr))
            }
            if looking { ProgressView().controlSize(.large).padding(20).background(Theme.photoTag.opacity(0.7), in: Circle()).environment(\.colorScheme, .dark) }
        }
        .frame(width: Self.circle, height: Self.circle)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(Theme.fill, lineWidth: 5) }
        .shadow(color: Theme.fill.opacity(0.28), radius: 34)
        .contentShape(Circle())
        .gesture(drag.simultaneously(with: pinch), including: shot == nil ? .none : .all)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.72), value: faces.face)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                // Прерванное системой движение конца не присылает — новое узнаём по его началу.
                if moved.from != value.startLocation { moved = (value.startLocation, .zero) }
                shot?.crop.move((value.translation.width - moved.by.width) / Self.circle, (value.translation.height - moved.by.height) / Self.circle)
                moved.by = value.translation
            }
            .onEnded { _ in moved.by = .zero }
    }

    private var pinch: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                guard let zoom = shot?.crop.zoom else { return }
                if grown.from != value.startLocation { grown = (value.startLocation, 1) }
                shot?.crop.zoom(to: zoom * value.magnification / grown.by, atX: value.startAnchor.x - 0.5, atY: value.startAnchor.y - 0.5)
                grown.by = value.magnification
            }
            .onEnded { _ in grown.by = 1 }
    }

    // MARK: Откуда взять

    private var ways: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button { Haptics.tap(); source = .gallery } label: { MaketButtonFace(title: "Из галереи", icon: "photo") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                if PhotoSource.hasCamera {
                    Button { Haptics.tap(); source = .camera } label: { MaketButtonFace(title: "Снять", icon: "camera", kind: .second) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            if faces.face == .photo {
                MaketLink("Убрать фото", chevron: false) { remove() }
            } else {
                Text("Фото остаётся только на этом iPhone").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
        }
        .disabled(looking)
    }

    private func remove() {
        let old = faces.photo
        withAnimation(.snappy) { faces.removePhoto() }
        if let old { UndoCenter.shared.offer("Фото убрано") { _ = faces.keep(old) } }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Или готовая картинка").sectionTitleStyle().accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68, maximum: 96), spacing: 14)], spacing: 14) {
                if faces.photo != nil { cell(.photo) }
                ForEach(ProfileFace.ready, id: \.self) { cell(.ready($0)) }
                cell(.letter)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ face: ProfileFace) -> some View {
        let picked = faces.face == face
        return Button {
            Haptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.72)) { faces.pick(face) }
        } label: {
            GeometryReader { box in ProfileFaceTile(face: face, letter: letter, size: box.size.width, ring: false) }
                .aspectRatio(1, contentMode: .fit)
                .padding(5)
                .overlay { Circle().strokeBorder(picked ? Theme.fill : Color.clear, lineWidth: 3) }
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.93))
        .accessibilityLabel(Text(face.title.tr))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    // MARK: Поставить в круг

    private var closer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "person").font(.footnote.weight(.semibold))
                Slider(value: Binding(get: { shot?.crop.zoom ?? 1 }, set: { shot?.crop.zoom(to: $0) }), in: 1...FaceCrop.closest).tint(Theme.fill)
                    .accessibilityLabel(Text("Ближе или дальше"))
                Image(systemName: "person").font(.title3.weight(.semibold))
            }
            .foregroundStyle(Theme.muted)
            Text("Подвиньте фото пальцем").font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder private var done: some View {
        PrimaryButton(title: "Готово", icon: "checkmark") { save() }
        MaketLink("Отмена", chevron: false) { withAnimation(.snappy) { shot = nil } }
    }

    private func place(_ image: UIImage) {
        looking = true
        let input = HouseBuildBox(value: image)
        Task {
            let made = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<(UIImage, CGRect?)> in
                let flat = Self.upright(input.value)
                return HouseBuildBox(value: (flat, Self.face(in: flat)))
            }.value
            let (flat, face) = made.value
            let w = Double(flat.size.width), h = Double(flat.size.height)
            looking = false
            withAnimation(.snappy) { shot = Shot(image: flat, crop: face.map { FaceCrop(width: w, height: h, face: $0) } ?? FaceCrop(width: w, height: h)) }
        }
    }

    private func save() {
        guard let shot else { return }
        let side = ProfileFaceStore.side, format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in shot.image.draw(in: shot.crop.frame(side)) }
        guard faces.keep(image) else {
            HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "profile-face", title: "Фото не сохранилось".tr,
                                               text: "На iPhone нет места. Освободите его и попробуйте ещё раз.".tr, buttons: [], at: Date()))
            return
        }
        HelperCenter.shared.worked("profile-face")
        Haptics.success()
        withAnimation(.snappy) { self.shot = nil }
    }

    /// Снимок стоит прямо и не больше, чем нужно кругу: дальше его можно двигать пальцем без рывков.
    nonisolated private static func upright(_ image: UIImage) -> UIImage {
        let scale = min(1, 1600 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale)), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Где на снимке лицо: доли, начало слева сверху. Лиц несколько — самое крупное. Ищет сам iPhone.
    nonisolated private static func face(in image: UIImage) -> CGRect? {
        guard let picture = image.cgImage else { return nil }
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: picture).perform([request])
        let boxes: [CGRect] = (request.results ?? []).map(\.boundingBox)
        guard let box = boxes.max(by: { (a: CGRect, b: CGRect) -> Bool in a.width * a.height < b.width * b.height }) else { return nil }
        // У Vision начало снизу.
        return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}

import SwiftUI
import Photos

// MARK: - Общие детали «Дизайна по фото», «Примерить отделку», «Фасада дома» и «Идей»
// Порядок внутри один: фото → стиль → результат. Главная кнопка закреплена внизу, рядом цена словами и срок; после нажатия
// экран сам едет к ожиданию, потом к картинке или к ошибке.

// MARK: Стили — фотографиями

/// Одна и та же комната в десяти стилях: DemoRenders/style-<номер>.jpg (tools/look/styles.py).
struct StylePicture: View {
    let style: DesignStyle
    private static var cache: [String: UIImage] = [:]

    @MainActor static func image(_ id: String) -> UIImage? {
        if let ready = cache[id] { return ready }
        let image = DemoRenders.image("style-" + id)
        cache[id] = image
        return image
    }

    var body: some View {
        if let image = Self.image(style.id) {
            Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().accessibilityHidden(true)
        } else {
            StyleRoomIllustration(palette: style.palette)
        }
    }
}

/// Стили лентой вбок, под ней — что входит в выбранный. `none` — подпись плитки «без стиля» (доработка своего ремонта).
struct StyleStrip: View {
    @Binding var selection: DesignStyle?
    var none: String? = nil
    /// Своя картинка вместо примера: комната уже нарисована в этом стиле.
    var previews: [String: UIImage] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        if let none { noneTile(none) }
                        ForEach(DesignStyle.all) { style in tile(style).id(style.id) }
                    }
                    .padding(.vertical, 4)
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .padding(.horizontal, -16)
                .onAppear { if let id = selection?.id { proxy.scrollTo(id, anchor: .center) } }
            }
            if let selection {
                Text(selection.summary.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    private func pick(_ style: DesignStyle?) {
        Haptics.selection()
        if reduceMotion { selection = style } else { withAnimation(.snappy) { selection = style } }
    }

    private func tile(_ style: DesignStyle) -> some View {
        let on = selection?.id == style.id
        return Button { pick(style) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let own = previews[style.id] { Color.clear.overlay { Image(uiImage: own).resizable().scaledToFill() }.clipped() }
                    else { StylePicture(style: style) }
                }
                .frame(width: 118, height: 142)
                .modifier(StyleTileFrame(on: on))
                Text(style.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Theme.ink : Theme.inkSecondary).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: 118)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel(Text(verbatim: style.title.tr + ". " + style.tagline.tr))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func noneTile(_ title: String) -> some View {
        Button { pick(nil) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "photo").font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 118, height: 142).background(Theme.panelRaised)
                    .modifier(StyleTileFrame(on: selection == nil))
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: 118)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityAddTraits(selection == nil ? .isSelected : [])
    }
}

/// Рамка выбранной картинки: жёлтая с тёмной кромкой (видна и на светлом фото) и галочка.
struct StyleTileFrame: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.fill, lineWidth: 3) } }
            .overlay(alignment: .topTrailing) {
                if on {
                    Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 28, height: 28).background(Theme.fill, in: Circle()).padding(9)
                }
            }
    }
}

// MARK: Было и стало

/// Два снимка одной точки и ползунок между ними. `bleeds` — во всю ширину под часы: низ растворяется в странице.
struct BeforeAfterHero: View {
    let before: Image
    let after: Image
    var beforeTitle = "Сейчас"
    var afterTitle = "После"
    /// Высота к ширине 390.
    var tall: CGFloat = 430
    @State private var split = 0.5
    /// Палец уже вёл — сам ползунок больше не ходит.
    @State private var touched = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear.aspectRatio(390 / tall, contentMode: .fit)
            .overlay {
                GeometryReader { box in
                    let x = box.size.width * split
                    ZStack(alignment: .topLeading) {
                        picture(after, box.size)
                        picture(before, box.size).mask(alignment: .leading) { Rectangle().frame(width: x) }
                        Rectangle().fill(Theme.onScene).frame(width: 2.5, height: box.size.height).offset(x: x - 1.25)
                        Circle().fill(Theme.onScene).frame(width: 46, height: 46).shadow(color: Color.black.opacity(0.35), radius: 8, y: 2)
                            .overlay {
                                HStack(spacing: 5) { Image(systemName: "chevron.left"); Image(systemName: "chevron.right") }.font(.caption.weight(.bold)).foregroundStyle(Theme.photoTag)
                            }
                            .position(x: x, y: box.size.height * 0.46)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 6).onChanged { drag in
                        guard touched || abs(drag.translation.width) > abs(drag.translation.height) else { return }
                        touched = true
                        split = min(max(drag.location.x / max(box.size.width, 1), 0.04), 0.96)
                    })
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: beforeTitle.tr + " · " + afterTitle.tr))
            .accessibilityAdjustableAction { split = min(max(split + ($0 == .increment ? 0.1 : -0.1), 0.04), 0.96) }
            // Показать, что ползунок живой.
            .task {
                guard !reduceMotion, !touched else { return }
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, !touched else { return }
                withAnimation(.easeInOut(duration: 1.1)) { split = 0.72 }
                try? await Task.sleep(for: .milliseconds(1_200))
                guard !Task.isCancelled, !touched else { return }
                withAnimation(.easeInOut(duration: 1.1)) { split = 0.5 }
            }
    }

    private func picture(_ image: Image, _ size: CGSize) -> some View {
        image.resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
    }
}

// MARK: Фото: снять или взять

/// Закреплённый низ, пока фото нет: жёлтая — снять, белая — из галереи. Нет камеры — галерея становится жёлтой.
struct PhotoStartBar: View {
    /// Русский ключ: «Сфотографировать комнату».
    let title: String
    /// Цена и срок одной строкой, уже переведено.
    var note: String? = nil
    let camera: () -> Void
    let gallery: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                PrimaryButton(title: title, icon: "camera") { camera() }
                Button { Haptics.tap(); gallery() } label: { SecondaryActionLabel(title: "Из галереи", icon: "photo") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            } else {
                PrimaryButton(title: "Выбрать фото из галереи", icon: "photo") { gallery() }
            }
            if let note { Text(verbatim: note).captionStyle().multilineTextAlignment(.center).frame(maxWidth: .infinity) }
        }
    }
}

/// Снятое фото с меткой и «Другое фото».
struct SourcePhotoCard: View {
    let image: UIImage
    var tag: String = "Ваше фото"
    let camera: () -> Void
    let gallery: () -> Void

    var body: some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(maxWidth: .infinity).frame(height: 230).clipped()
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(alignment: .topLeading) { MaketTag(tag, kind: .photo).padding(12) }
            .overlay(alignment: .bottomTrailing) { AnotherPhotoMenu(camera: camera, gallery: gallery).padding(12) }
            .accessibilityElement(children: .contain)
    }
}

/// «Другое фото»: снять новое или взять из галереи. На картинке — тёмной плашкой, под картинкой (`onCard`) — тихой кнопкой.
struct AnotherPhotoMenu: View {
    var onCard = false
    let camera: () -> Void
    let gallery: () -> Void

    var body: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { camera() } label: { Label("Снять новое", systemImage: "camera") } }
            Button { gallery() } label: { Label("Из галереи", systemImage: "photo") }
        } label: {
            if onCard { face.foregroundStyle(Theme.ink).quietPlate() } else { face.foregroundStyle(Theme.onScene).background(Theme.darkGlass, in: MaketPlate()) }
        }
    }

    private var face: some View {
        Label("Другое фото", systemImage: "arrow.triangle.2.circlepath").font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).frame(minHeight: 44).contentShape(MaketPlate())
    }
}

// MARK: Не получилось

/// Ошибка на месте картинки: что случилось и «Повторить». Текст уже переведён.
struct DesignFailureCard: View {
    let text: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(Theme.danger).accessibilityHidden(true)
                Text(text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            if let retry {
                Button { Haptics.tap(); retry() } label: { MaketButtonFace(title: "Повторить", icon: "arrow.clockwise", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// MARK: Раздел экрана

/// Заголовок шага и его содержимое на белой карточке.
struct DesignBlock<Content: View>: View {
    let title: String
    var value: String? = nil
    /// Здесь ещё нужно выбрать.
    var asks = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let value { Text(value.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1) }
                else if asks { MaketTag("Выберите", kind: .action) }
            }
            content()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

/// Картинка, которую открывают окном или во весь экран.
struct PhotoSheetItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

// MARK: Дела с готовой картинкой

/// Сохранить в «Фото», положить в объект, отправить: одинаково у всех картинок.
@MainActor enum PictureActions {
    /// Спросит доступ «только добавлять» при первом сохранении.
    static func toPhotos(_ image: UIImage) async -> Bool { await MediaSaver.save(images: [image]) }

    /// Файл для «Отправить» с подписью приложения; nil — не вышло записать.
    static func file(_ image: UIImage, name: String) async -> URL? {
        let box = HouseBuildBox(value: image)
        return await Task.detached(priority: .userInitiated) { write(box.value, name: name) }.value
    }

    /// То же для сохранённых картинок, в прежнем порядке: чтение с диска — тоже в фоне.
    static func files(_ pictures: [(url: URL, name: String)]) async -> [URL] {
        await Task.detached(priority: .userInitiated) {
            pictures.compactMap { picture in
                autoreleasepool { UIImage(contentsOfFile: picture.url.path).flatMap { write($0, name: picture.name) } }
            }
        }.value
    }

    nonisolated private static func write(_ image: UIImage, name: String) -> URL? {
        guard let data = BrandGraphics.watermarked(image).jpegData(compressionQuality: 0.92) else { return nil }
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) \(Int(Date().timeIntervalSince1970)).jpg")
        return (try? data.write(to: url, options: .atomic)) == nil ? nil : url
    }

    static let noAccess = "Нет доступа к «Фото». Разрешите в Настройках iPhone или отправьте картинку себе."
}

/// «Сохранено · Открыть» под картинкой.
struct SavedLine: View {
    /// Русский ключ.
    let text: String
    var open: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success).accessibilityHidden(true)
            Text(text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if let open { Button("Открыть") { Haptics.tap(); open() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet) }
        }
        .padding(.vertical, 4)
    }
}

// MARK: Приблизить пальцами

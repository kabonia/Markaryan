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
                .frame(width: 152, height: 104)
                .modifier(StyleTileFrame(on: on))
                Text(style.title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(width: 152, alignment: .leading)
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
                    .frame(width: 104, height: 104).background(Theme.panelRaised)
                    .modifier(StyleTileFrame(on: selection == nil))
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(width: 104, alignment: .leading)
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
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(on ? Theme.fill : Theme.hairline, lineWidth: on ? 4 : 1))
            .overlay(alignment: .topTrailing) {
                if on {
                    Image(systemName: "checkmark").font(.footnote.weight(.black)).foregroundStyle(Theme.onAccent)
                        .frame(width: 28, height: 28).background(Theme.fill, in: MaketPlate()).padding(8)
                }
            }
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
        Label("Другое фото", systemImage: "arrow.triangle.2.circlepath").font(.subheadline.weight(.bold))
            .padding(.horizontal, 14).frame(minHeight: 44).contentShape(MaketPlate())
    }
}

// MARK: Пока ИИ рисует

/// Приглушённое фото, по которому идёт жёлтая линия, и сколько уже рисуем. Вместо серого мерцающего прямоугольника.
struct DrawingCard: View {
    let image: UIImage?
    /// Русский ключ: «Рисуем».
    var title = "Рисуем"
    let since: Date
    /// Сколько обычно, секунд: по ним идёт линейка (до конца не доходит, пока картинки нет).
    var usual: TimeInterval = 40
    /// Что можно делать, пока ждём; русские ключи.
    var notes: [String]
    var height: CGFloat = 230
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                ZStack {
                    if let image {
                        Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().saturation(0.25).overlay(Theme.scene.opacity(0.45))
                    } else { Theme.panelRaised }
                    if !reduceMotion { sweep(context.date) }
                }
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .accessibilityHidden(true)
            TimelineView(.periodic(from: since, by: 1)) { context in
                let spent = max(0, context.date.timeIntervalSince(since))
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: title.tr + " · " + Self.clock(spent)).font(.cardTitle).foregroundStyle(Theme.ink).monospacedDigit()
                    MaketRuler(progress: 1 - exp(-1.6 * spent / max(1, usual)))
                }
            }
            ForEach(notes, id: \.self) { note in Text(note.tr).captionStyle().fixedSize(horizontal: false, vertical: true) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .accessibilityElement(children: .combine)
    }

    private func sweep(_ date: Date) -> some View {
        GeometryReader { geo in
            let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.8) / 2.8
            let x = CGFloat(phase < 0.5 ? phase * 2 : 2 - phase * 2) * geo.size.width
            Rectangle().fill(Theme.fill).frame(width: 3).shadow(color: Theme.fill.opacity(0.8), radius: 10).offset(x: x - 1.5)
        }
    }

    /// «0:24».
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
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

// MARK: Дела с готовой картинкой

/// Сохранить в «Фото», положить в объект, отправить: одинаково у всех картинок.
@MainActor enum PictureActions {
    /// Спросит доступ «только добавлять» при первом сохранении.
    static func toPhotos(_ image: UIImage) async -> Bool { await MediaSaver.save(images: [image]) }

    /// Файл для «Отправить» с подписью приложения; nil — не вышло записать.
    static func file(_ image: UIImage, name: String) -> URL? {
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

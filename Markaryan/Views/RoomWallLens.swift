import SwiftUI
import Vision
import CoreImage

// MARK: - «Заглянуть в стену»
// Два своих снимка одного места: до закрытия стены и свежий. Лупа ведётся пальцем и показывает, что было под отделкой. Телефон
// складывает снимки сам (Vision, на устройстве); не сошлось — «Совместить» пальцами. Это фото, а не расчёт: так и написано.

struct RoomWallLens: View {
    let room: String
    let opened: ProjectPhoto
    let now: ProjectPhoto
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var pictures: LensPictures?
    @State private var failed = false
    /// Середина лупы — в долях кадра.
    @State private var spot = CGPoint(x: 0.36, y: 0.42)
    @State private var fit = WallLens.Fit()
    @State private var adjusting = false
    @State private var sharing: LensShare?
    @GestureState private var pull = CGSize.zero
    @GestureState private var pinch = 1.0
    @AppStorage("room.lens.fits") private var kept = Data()

    private var key: String { opened.id.uuidString + now.id.uuidString }

    var body: some View {
        MaketOverPicture {
            GeometryReader { box in
                Group {
                    if let pictures { stage(pictures, box.size) } else if failed { missing } else { ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .frame(width: box.size.width, height: box.size.height).clipped()
            }
            .ignoresSafeArea(edges: .top)
        } card: {
            card
        }
        .overlay(alignment: .top) { top }
        .background { Theme.background.ignoresSafeArea() }
        .helperScreen("Заглянуть в стену")
        .task { await load() }
        .sheet(item: $sharing) { ActivityShareSheet(items: [$0.image]) }
    }

    private var top: some View {
        HStack {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            Spacer()
            Text(verbatim: String(format: "фото %@".tr, NextStep.day(opened.date))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                .padding(.horizontal, 14).frame(minHeight: 40).background(Theme.photoTag.opacity(0.75), in: Capsule())
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    private var missing: some View {
        MaketEmptyState(symbol: "photo", title: "Снимок не открылся", text: "Его могло не быть на этом iPhone.", page: true)
    }

    // MARK: Снимки

    @ViewBuilder private func stage(_ pictures: LensPictures, _ size: CGSize) -> some View {
        let side = min(size.width, size.height) * 0.46
        let place = CGPoint(x: spot.x * size.width, y: spot.y * size.height)
        ZStack {
            Image(uiImage: pictures.now).resizable().scaledToFill().frame(width: size.width, height: size.height)
            if adjusting {
                old(pictures, size).opacity(0.55)
            } else {
                old(pictures, size)
                    .mask { Circle().frame(width: side, height: side).position(place) }
                Circle().strokeBorder(Theme.sceneAccent, lineWidth: 4).frame(width: side + 8, height: side + 8)
                    .shadow(color: Color.black.opacity(0.35), radius: 10)
                    .position(place)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            spot = CGPoint(x: min(max(drag.location.x / size.width, 0), 1), y: min(max(drag.location.y / size.height, 0), 1))
        }, including: adjusting ? .none : .all)
        .simultaneousGesture(moving(size), including: adjusting ? .all : .none)
        .accessibilityElement()
        .accessibilityLabel(Text(adjusting ? "Совместите снимки" : "Лупа по стене"))
        .accessibilityHint(Text(adjusting ? "Двигайте и растягивайте старый снимок" : "Ведите пальцем: в круге видно, что внутри"))
    }

    /// Старый снимок в кадре нового: совмещён телефоном и поправлен рукой.
    private func old(_ pictures: LensPictures, _ size: CGSize) -> some View {
        let live = current(size)
        return Image(uiImage: pictures.opened).resizable().scaledToFill().frame(width: size.width, height: size.height)
            .scaleEffect(live.scale)
            .offset(x: live.x * size.width, y: live.y * size.height)
    }

    private func current(_ size: CGSize) -> WallLens.Fit {
        guard adjusting, size.width > 0, size.height > 0 else { return fit }
        return WallLens.Fit(scale: fit.scale * pinch, x: fit.x + pull.width / size.width, y: fit.y + pull.height / size.height).clamped()
    }

    private func moving(_ size: CGSize) -> some Gesture {
        DragGesture()
            .updating($pull) { value, state, _ in state = value.translation }
            .onEnded { value in
                fit = WallLens.Fit(scale: fit.scale, x: fit.x + value.translation.width / size.width, y: fit.y + value.translation.height / size.height).clamped()
            }
            .simultaneously(with: MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in fit = WallLens.Fit(scale: fit.scale * value.magnification, x: fit.x, y: fit.y).clamped() })
    }

    // MARK: Карточка

    private var card: some View {
        MaketFloor {
            VStack(alignment: .leading, spacing: 3) {
                Text(adjusting ? "Совместите снимки" : "Что в стене").maketFont(24, .semibold, relativeTo: .title2).tracking(-0.7).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(line).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if adjusting {
                MaketButtonRow {
                    MaketButton(title: "Готово", icon: "checkmark", fill: true) { finish() }
                    MaketButton(title: "Сбросить", icon: "arrow.counterclockwise", primary: false, fill: true) { withAnimation(.snappy) { fit = WallLens.Fit() } }
                }
            } else {
                MaketButtonRow {
                    MaketButton(title: "Мастеру", icon: "paperplane", fill: true) { share() }.disabled(pictures == nil)
                    MaketButton(title: "Совместить", icon: "arrow.up.and.down.and.arrow.left.and.right", primary: false, fill: true) { withAnimation(.snappy) { adjusting = true } }
                        .disabled(pictures == nil)
                }
                Text("Это ваше фото, а не расчёт. Перед сверлением проверьте детектором.").font(.footnote).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
            }
        }
        .padding(.top, -26)
    }

    private var line: LocalizedStringKey {
        if adjusting { return "Двигайте старый снимок одним пальцем, растягивайте двумя: окно должно лечь на окно." }
        guard let pictures else { return "Складываем два снимка…" }
        if pictures.matched || !fit.isPlain { return "Ведите лупу по стене: внутри круга — как было до отделки." }
        return "Снимки сделаны с разных точек. Нажмите «Совместить», чтобы сложить их точнее."
    }

    private func finish() {
        Haptics.success()
        withAnimation(.snappy) { adjusting = false }
        let list = (try? JSONDecoder().decode([WallLens.Kept].self, from: kept)) ?? []
        kept = (try? JSONEncoder().encode(WallLens.remember(fit, for: key, in: list))) ?? Data()
    }

    /// Картинка с лупой — как на экране.
    private func share() {
        guard let pictures else { return }
        Haptics.tap()
        let ratio = pictures.now.size.height / max(pictures.now.size.width, 1)
        let size = CGSize(width: 900, height: 900 * min(max(ratio, 0.5), 1.8))
        let renderer = ImageRenderer(content: stage(pictures, size).environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.uiImage else { Haptics.warning(); return }
        sharing = LensShare(image: BrandGraphics.watermarked(image))
    }

    private func load() async {
        guard pictures == nil else { return }
        let list = (try? JSONDecoder().decode([WallLens.Kept].self, from: kept)) ?? []
        if let mine = list.first(where: { $0.key == key }) { fit = mine.fit }
        guard let old = store.projectPhotoURL(opened), let fresh = store.projectPhotoURL(now) else { failed = true; return }
        let made = await Task.detached(priority: .userInitiated) { LensPictures.make(opened: old, now: fresh) }.value
        withAnimation(.easeOut(duration: 0.25)) { if let made { pictures = made } else { failed = true } }
    }
}

private struct LensShare: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// Два снимка в одном кадре. `matched` — старый снимок телефон положил на новый сам.
private struct LensPictures: @unchecked Sendable {
    let opened: UIImage
    let now: UIImage
    let matched: Bool

    static func make(opened: URL, now: URL) -> LensPictures? {
        guard let old = ReelImages.downsample(opened, maxPixel: 1600), let fresh = ReelImages.downsample(now, maxPixel: 1600) else { return nil }
        let size = CGSize(width: fresh.width, height: fresh.height)
        guard let framed = fill(old, size) else { return nil }
        if let laid = align(framed, onto: fresh) { return LensPictures(opened: UIImage(cgImage: laid), now: UIImage(cgImage: fresh), matched: true) }
        return LensPictures(opened: UIImage(cgImage: framed), now: UIImage(cgImage: fresh), matched: false)
    }

    /// Старый снимок — в размер нового, без искажений: лишнее по краям срезается.
    private static func fill(_ image: CGImage, _ size: CGSize) -> CGImage? {
        let scale = max(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
        let wide = CGFloat(image.width) * scale, tall = CGFloat(image.height) * scale
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(x: (size.width - wide) / 2, y: (size.height - tall) / 2, width: wide, height: tall))
        }.cgImage
    }

    /// Положить старый снимок на новый по общим линиям — окну, углам, потолку. Сошлось плохо — nil.
    private static func align(_ old: CGImage, onto fresh: CGImage) -> CGImage? {
        let request = VNHomographicImageRegistrationRequest(targetedCGImage: old, options: [:])
        guard (try? VNImageRequestHandler(cgImage: fresh, options: [:]).perform([request])) != nil,
              let warp = request.results?.first?.warpTransform else { return nil }
        let width = CGFloat(old.width), height = CGFloat(old.height)
        // У Vision начало координат — снизу слева.
        func move(_ x: CGFloat, _ y: CGFloat) -> CGPoint? {
            let point = warp * SIMD3<Float>(Float(x), Float(y), 1)
            guard abs(point.z) > 1e-6 else { return nil }
            return CGPoint(x: CGFloat(point.x / point.z), y: CGFloat(point.y / point.z))
        }
        guard let topLeft = move(0, height), let topRight = move(width, height), let bottomRight = move(width, 0), let bottomLeft = move(0, 0) else { return nil }
        let corners = [topLeft, topRight, bottomRight, bottomLeft].map { CGPoint(x: $0.x / width, y: 1 - $0.y / height) }
        guard WallLens.isSane(corners) else { return nil }
        let laid = CIImage(cgImage: old).applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: topLeft), "inputTopRight": CIVector(cgPoint: topRight),
            "inputBottomRight": CIVector(cgPoint: bottomRight), "inputBottomLeft": CIVector(cgPoint: bottomLeft),
        ])
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        // Где старого снимка не хватило, остаётся он же без поворота: дыр по краям нет.
        return CIContext(options: nil).createCGImage(laid.composited(over: CIImage(cgImage: old)).cropped(to: frame), from: frame)
    }
}

extension AppStore {
    /// Снимки комнаты (или одной её стены) для «Заглянуть в стену»; nil — нет фото открытой стены или свежего после него.
    func wallLens(_ room: UUID, wall: Int? = nil) -> (open: ProjectPhoto, now: ProjectPhoto)? {
        let photos = roomPhotos(room).filter { wall == nil || $0.wall == nil || $0.wall == wall }
        let shots = photos.map { WallLens.Shot(id: $0.id, date: $0.date, wall: $0.wall, hidden: $0.hidden == true) }
        guard let pair = WallLens.pair(shots), let open = photos.first(where: { $0.id == pair.open }), let now = photos.first(where: { $0.id == pair.now }) else { return nil }
        return (open, now)
    }
}

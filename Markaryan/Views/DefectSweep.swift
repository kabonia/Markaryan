import AVFoundation
import SwiftUI
import UIKit

// MARK: - «Провести камерой»: приложение само выбирает резкие кадры стены
// Ведут телефоном вдоль стены — берём до четырёх резких и разных кадров, остальное не хранится. Потом один запрос: сколы, трещины и
// кривые швы обводятся на этих кадрах. Пустоту под плиткой камера не видит — для неё в списке приёмки «Постучите по плитке».

/// Резкость и «насколько сдвинулись» — по маленькой серой копии кадра.
struct SweepFrame {
    static let side = 32
    let cells: [UInt8]

    /// Средняя разница с другим кадром, 0…255: мало — камера стоит на месте.
    func distance(_ other: SweepFrame) -> Double {
        guard cells.count == other.cells.count, !cells.isEmpty else { return 255 }
        return zip(cells, other.cells).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(cells.count)
    }
}

final class SweepCamera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let goal = 4
    let session = AVCaptureSession()
    @Published private(set) var shots: [UIImage] = []
    @Published private(set) var shaky = false
    @Published private(set) var failed = false
    private let queue = DispatchQueue(label: "defect.sweep")
    private let context = CIContext()
    // Дальше — только с очереди камеры.
    private var last: SweepFrame?
    private var before: SweepFrame?
    private var takenAt = 0.0
    private var count = 0
    private var ready = false

    func start() {
        queue.async { [self] in
            guard !ready else { if !session.isRunning { session.startRunning() }; return }
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: device) else { fail(); return }
            session.beginConfiguration()
            session.sessionPreset = .hd1920x1080
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else { session.commitConfiguration(); fail(); return }
            session.addInput(input)
            session.addOutput(output)
            session.commitConfiguration()
            ready = true
            session.startRunning()
        }
    }

    func stop() { queue.async { [self] in if session.isRunning { session.stopRunning() } } }
    private func fail() { DispatchQueue.main.async { self.failed = true } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard count < Self.goal, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
        guard let frame = Self.small(buffer) else { return }
        let moved = before.map { frame.distance($0) } ?? 0
        before = frame
        // Кадр к кадру почти не меняется — рука не дёргается, снимок будет резким.
        let still = moved < 7
        DispatchQueue.main.async { if self.shaky == still { self.shaky = !still } }
        // И это уже другое место стены, а не то же самое.
        guard still, time - takenAt > 0.9, last.map({ frame.distance($0) > 9 }) ?? true else { return }
        guard let image = picture(buffer) else { return }
        last = frame
        takenAt = time
        count += 1
        DispatchQueue.main.async { self.shots.append(image); Haptics.tap() }
    }

    /// Серая копия 32×32 — из яркости кадра.
    private static func small(_ buffer: CVPixelBuffer) -> SweepFrame? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0), row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var cells: [UInt8] = []
        cells.reserveCapacity(SweepFrame.side * SweepFrame.side)
        for y in 0..<SweepFrame.side { for x in 0..<SweepFrame.side { cells.append(bytes[(y * height / SweepFrame.side) * row + x * width / SweepFrame.side]) } }
        return SweepFrame(cells: cells)
    }

    /// Кадр в прямом положении телефона.
    private func picture(_ buffer: CVPixelBuffer) -> UIImage? {
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        guard let cg = context.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct SweepPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.preview?.session = session
        view.preview?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {}
}

/// Съёмка: одна стена, до четырёх кадров; кадры выбирает приложение, поиск запускает человек — с ценой на кнопке.
struct DefectSweepView: View {
    /// Уже переведённая подпись кнопки с ценой: «Найти дефекты · 2 кредита».
    let price: String
    let done: ([UIImage]) -> Void
    @StateObject private var camera = SweepCamera()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            SweepPreview(session: camera.session).ignoresSafeArea()
            LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.6), .init(color: .black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 14) {
                CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
                Spacer(minLength: 0)
                Text(verbatim: words).maketFont(26, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.onScene).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(0..<SweepCamera.goal, id: \.self) { index in
                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                        ZStack {
                            shape.fill(Theme.onScene.opacity(0.18))
                            if camera.shots.indices.contains(index) { Image(uiImage: camera.shots[index]).resizable().scaledToFill() }
                        }
                        .frame(maxWidth: .infinity).frame(height: 72).clipShape(shape).overlay { shape.strokeBorder(Theme.onScene.opacity(0.5), lineWidth: 1) }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: String(format: "Кадров: %1$lld из %2$lld".tr, camera.shots.count, SweepCamera.goal)))
                PrimaryButton(title: price, icon: "viewfinder") { let shots = camera.shots; dismiss(); done(shots) }.disabled(camera.shots.isEmpty)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .environment(\.colorScheme, .dark)
        .onAppear { camera.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { camera.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        .helperScreen("Провести камерой")
    }

    private var words: String {
        if camera.failed { return "Камера занята. Закройте другие приложения с камерой.".tr }
        if camera.shots.count >= SweepCamera.goal { return "Стена снята. Можно искать.".tr }
        if camera.shaky { return "Медленнее: кадр смазан".tr }
        return (camera.shots.isEmpty ? "Ведите камерой вдоль стены, в шаге от неё" : "Хорошо. Ведите дальше").tr
    }
}

// MARK: - «Нашлось 2 места. Согласны?»

/// Каждый кадр с рамками: согласны — остаётся замечанием, «Не брак» — убираем. Записано уже сразу: закрыли — ничего не пропало.
struct DefectReviewSheet: View {
    let remarks: [UUID]
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var agreed = Set<UUID>()

    private var shown: [Remark] { remarks.compactMap { store.objectWorks.remark($0) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("ИИ может ошибиться: посмотрите рамки и уберите лишнее.").captionStyle()
                    ForEach(photos, id: \.self) { photo in card(photo) }
                    if shown.isEmpty { MaketEmptyState(clip: "shield", title: "Всё убрали", text: "Замечаний с этих фото не осталось.") }
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
                .readableWidth()
            }
            .screenBackground()
            .maketPinned { PrimaryButton(title: "Согласен со всеми", icon: "checkmark") { Haptics.success(); dismiss() } }
            .pageTitle(String(format: "Нашлось мест: %lld".tr, shown.count))
            .windowBar { dismiss() }
        }
    }

    private var photos: [UUID] {
        var seen = Set<UUID>()
        return shown.compactMap(\.beforePhoto).filter { seen.insert($0).inserted }
    }

    private func card(_ photo: UUID) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ProjectPhotoByID(id: photo, maxPixel: 1400).frame(maxWidth: .infinity).frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            ForEach(shown.filter { $0.beforePhoto == photo }) { remark in
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: remark.title).font(.headline).foregroundStyle(Theme.ink)
                    if !remark.place.isEmpty { Text(verbatim: remark.place).font(.subheadline).foregroundStyle(Theme.muted) }
                    if agreed.contains(remark.id) {
                        Label("В замечаниях", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success).frame(minHeight: 44)
                    } else {
                        MaketButtonRow {
                            MaketButton(title: "Да, исправить", icon: "checkmark") { Haptics.selection(); withAnimation(.snappy) { _ = agreed.insert(remark.id) } }
                            MaketButton(title: "Не брак", primary: false) { withAnimation(.snappy) { store.deleteRemark(remark.id) } }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).softCard()
    }
}

import AVFoundation
import SwiftUI
import UIKit

// MARK: - «Провести камерой»: приложение само выбирает резкие кадры стены
// Ведут телефоном вдоль стены — берём до четырёх резких и разных кадров, остальное не хранится. Потом один запрос: сколы, трещины и
// кривые швы обводятся на этих кадрах. Пустоту под плиткой камера не видит — для неё в списке приёмки «Постучите по плитке».

/// Резкость, свет и «насколько сдвинулись» — по маленькой серой копии кадра.
struct SweepFrame {
    static let side = 32
    let cells: [UInt8]

    /// Темно: на таком снимке ничего не найти.
    var isDark: Bool { cells.reduce(0) { $0 + Int($1) } < cells.count * 25 }

    /// Средняя разница с другим кадром, 0…255: мало — камера стоит на месте.
    func distance(_ other: SweepFrame) -> Double {
        guard cells.count == other.cells.count, !cells.isEmpty else { return 255 }
        return zip(cells, other.cells).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(cells.count)
    }
}

final class SweepCamera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let goal = 4
    let session = AVCaptureSession()
    enum Trouble { case shaky, dark, busy, denied }

    @Published private(set) var shots: [UIImage] = []
    @Published private(set) var trouble: Trouble?
    private let queue = DispatchQueue(label: "defect.sweep")
    private let context = CIContext()
    // Дальше — только с очереди камеры.
    private var last: SweepFrame?
    private var before: SweepFrame?
    private var takenAt = 0.0
    private var count = 0
    private var ready = false

    @MainActor func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else { trouble = .denied; return }
        // Пока отвечали на вопрос о камере, экран закрыли.
        guard !Task.isCancelled else { return }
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
    private func fail() { DispatchQueue.main.async { self.trouble = .busy } }

    /// Лишний кадр убрали — вместо него снимется другой; `nil` — снять всё заново.
    @MainActor func drop(_ index: Int?) {
        if let index, !shots.indices.contains(index) { return }
        let newest = index == nil || index == shots.count - 1
        if let index { shots.remove(at: index) } else { shots = [] }
        queue.async { [self] in
            count = index == nil ? 0 : count - 1
            if newest { last = nil }
            before = nil
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard count < Self.goal, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
        guard let frame = Self.small(buffer) else { return }
        // Камера только открылась: телефон ещё поднимают, свет и резкость не настроены.
        guard let old = before else { before = frame; takenAt = time; return }
        before = frame
        // Кадр к кадру почти не меняется — рука не дёргается, снимок будет резким.
        let trouble: Trouble? = frame.isDark ? .dark : frame.distance(old) < 7 ? nil : .shaky
        DispatchQueue.main.async { if self.trouble != trouble { self.trouble = trouble } }
        // И это уже другое место стены, а не то же самое.
        guard trouble == nil, time - takenAt > 0.9, last.map({ frame.distance($0) > 9 }) ?? true else { return }
        let whole = CIImage(cvPixelBuffer: buffer)
        guard let picture = context.createCGImage(whole, from: whole.extent) else { return }
        last = frame
        takenAt = time
        count += 1
        DispatchQueue.main.async {
            // Снимок — так же, как видно на экране: iPad держат и боком.
            self.shots.append(UIImage(cgImage: picture, scale: 1, orientation: CameraOrientation.image(CameraOrientation.interface)))
            Haptics.tap()
        }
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
            CameraPreview(session: camera.session).ignoresSafeArea()
            LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.6), .init(color: .black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
                    Spacer(minLength: 0)
                    if !camera.shots.isEmpty { CircleGlassButton("arrow.counterclockwise", label: "Снять заново", tone: .dark) { camera.drop(nil) } }
                }
                Spacer(minLength: 0)
                Text(verbatim: words).maketFont(26, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.onScene).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(0..<SweepCamera.goal, id: \.self) { index in
                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                        let shot = camera.shots.indices.contains(index) ? camera.shots[index] : nil
                        // Лишний кадр убирают касанием: платят за снимки стены, а не пола.
                        Button { Haptics.tap(); camera.drop(index) } label: {
                            shape.fill(Theme.onScene.opacity(0.18))
                                .overlay { if let shot { Image(uiImage: shot).resizable().scaledToFill() } }
                                .frame(maxWidth: .infinity).frame(height: 72).clipShape(shape).overlay { shape.strokeBorder(Theme.onScene.opacity(0.5), lineWidth: 1) }
                                .overlay(alignment: .topTrailing) {
                                    if shot != nil { Image(systemName: "xmark.circle.fill").font(.headline).foregroundStyle(Theme.onScene, Theme.photoTag).padding(4) }
                                }
                                .contentShape(shape)
                        }
                        .buttonStyle(.plain).disabled(shot == nil)
                        .accessibilityLabel(Text("Убрать фото")).accessibilityValue(Text(verbatim: "\(index + 1)")).accessibilityHidden(shot == nil)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(verbatim: String(format: "Кадров: %1$lld из %2$lld".tr, camera.shots.count, SweepCamera.goal)))
                if camera.trouble == .denied {
                    PrimaryButton(title: "Открыть настройки", icon: "gear") { PhoneSettings.app() }
                } else {
                    PrimaryButton(title: price, icon: "viewfinder") { let shots = camera.shots; dismiss(); done(shots) }.disabled(camera.shots.isEmpty)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .environment(\.colorScheme, .dark)
        .task { await camera.start() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { camera.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        .helperScreen("Провести камерой")
    }

    private var words: String {
        if camera.trouble == .denied { return "Нет доступа к камере".tr }
        if camera.trouble == .busy { return "Камера занята. Закройте другие приложения с камерой.".tr }
        if camera.shots.count >= SweepCamera.goal { return "Стена снята. Можно искать.".tr }
        switch camera.trouble {
        case .dark?: return "Слишком темно — включите свет".tr
        case .shaky?: return "Медленнее: кадр смазан".tr
        default: return (camera.shots.isEmpty ? "Ведите камерой вдоль стены, в шаге от неё" : "Хорошо. Ведите дальше").tr
        }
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
            .maketPinned { PrimaryButton(title: shown.isEmpty ? "Готово" : "Согласен со всеми", icon: "checkmark") { Haptics.success(); dismiss() } }
            .pageTitle(shown.isEmpty ? "Готово".tr : String(format: "Нашлось мест: %lld".tr, shown.count))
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

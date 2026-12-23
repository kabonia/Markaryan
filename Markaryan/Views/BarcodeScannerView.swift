import SwiftUI
import AVFoundation
import VisionKit
import UIKit

// MARK: - Сканер штрихкодов для закупки
//
// VisionKit `DataScannerViewController`, где он есть (A12+ и iOS 16+), иначе — AVCaptureSession с
// AVCaptureMetadataOutput (EAN‑8, EAN‑13, UPC‑E, Code 128, QR, DataMatrix). Светлое стекло поверх камеры,
// подсказка, фонарик, ручной ввод кода, обработка запрета камеры. Возвращает один код и закрывается.

struct BarcodeScannerView: View {
    /// Подсказка над кнопками («Наведите на штрихкод товара»).
    var hint: String = "Наведите камеру на штрихкод товара"
    let onCode: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var torch = Torch()
    @State private var permission = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var delivered = false
    @State private var manualEntry = false
    @State private var typed = ""
    @State private var flash = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            camera.ignoresSafeArea()
            if permission == .authorized { BarcodeScanFrame(success: flash).allowsHitTesting(false) }
            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomPanel
            }
            .padding(16)
        }
        .statusBarHidden(false)
        .task { await requestAccessIfNeeded() }
        .onDisappear { torch.set(false) }
        .alert("Код товара", isPresented: $manualEntry) {
            TextField("Цифры под штрихкодом", text: $typed).keyboardType(.numberPad)
            Button("Готово") { deliver(typed) }
            Button("Отмена", role: .cancel) { typed = "" }
        } message: {
            Text("Введите цифры, напечатанные под штрихкодом.")
        }
    }

    // MARK: Камера

    @ViewBuilder private var camera: some View {
        switch permission {
        case .authorized:
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                BarcodeDataScanner { deliver($0) }.hidesAssistantOrb()
            } else {
                BarcodeCaptureScanner { deliver($0) }.hidesAssistantOrb()
            }
        case .notDetermined:
            ProgressView().tint(.white)
        default:
            deniedCard
        }
    }

    private var deniedCard: some View {
        VStack(spacing: 14) {
            GradientIconTile("camera.fill", palette: .slate, size: 64)
            Text("Нет доступа к камере").font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Разрешите камеру в Настройках, чтобы сканировать штрихкоды. Код можно ввести и вручную.")
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                SecondaryActionLabel(title: "Открыть Настройки", icon: "gearshape")
            }
            .buttonStyle(PremiumPressStyle())
        }
        .padding(22)
        .softCard(radius: 26)
        .padding(.horizontal, 28)
    }

    // MARK: Стекло поверх камеры

    private var topBar: some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
            Spacer()
            Label("Сканер штрихкода", systemImage: "barcode.viewfinder")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(height: 44)
                .glassSurface(in: MaketPlate())
            Spacer()
            if Torch.isAvailable && permission == .authorized {
                CircleGlassButton(torch.isOn ? "flashlight.on.fill" : "flashlight.off.fill",
                                  label: torch.isOn ? "Выключить фонарик" : "Включить фонарик") {
                    torch.toggle()
                    Haptics.tap()
                }
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: 12) {
            if permission == .authorized {
                HStack(spacing: 10) {
                    Image(systemName: "barcode").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(hint.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            Button { typed = ""; manualEntry = true } label: {
                Label("Ввести код вручную", systemImage: "keyboard")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
        }
        .padding(16)
        .glassCard(radius: 24)
    }

    // MARK: Действия

    private func requestAccessIfNeeded() async {
        guard permission == .notDetermined else { return }
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        permission = granted ? .authorized : .denied
    }

    private func deliver(_ raw: String) {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !delivered, !code.isEmpty else { return }
        delivered = true
        Haptics.success()
        withAnimation(.easeOut(duration: 0.2)) { flash = true }
        torch.set(false)
        // Короткая вспышка рамки — видно, что код пойман.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            onCode(code)
            dismiss()
        }
    }
}

/// Рамка видоискателя: белые уголки; зелёная, когда код пойман.
private struct BarcodeScanFrame: View {
    var success: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width - 64, 340)
            let rect = CGRect(x: (proxy.size.width - width) / 2, y: proxy.size.height * 0.36 - width * 0.3, width: width, height: width * 0.6)
            ZStack {
                BarcodeCorners(length: 28)
                    .stroke(success ? Theme.mint : Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .shadow(color: .black.opacity(0.25), radius: 6)
                    .scaleEffect(success ? 0.96 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: success)
            }
        }
        .ignoresSafeArea()
    }
}

private struct BarcodeCorners: Shape {
    var length: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let l = min(length, rect.width / 3, rect.height / 3)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l)); p.addLine(to: CGPoint(x: rect.minX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

// MARK: - VisionKit

private struct BarcodeDataScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .balanced,
                                                recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false,
                                                isPinchToZoomEnabled: true, isGuidanceEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            handle(addedItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            handle([item])
        }

        private func handle(_ items: [RecognizedItem]) {
            for item in items {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue, !value.isEmpty {
                    onCode(value)
                    return
                }
            }
        }
    }
}

// MARK: - AVFoundation (старые iPhone и где DataScanner недоступен)

private struct BarcodeCaptureScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> BarcodeCaptureController {
        let controller = BarcodeCaptureController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ controller: BarcodeCaptureController, context: Context) {
        controller.onCode = onCode
    }
}

private final class BarcodeCaptureController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "shopping.barcode.session")
    private var preview: AVCaptureVideoPreviewLayer?
    private var configured = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard configured else { return }
        let session = self.session
        sessionQueue.async { if !session.isRunning { session.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.beginConfiguration()
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { session.commitConfiguration(); return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        let wanted: [AVMetadataObject.ObjectType] = [.ean8, .ean13, .upce, .code128, .qr, .dataMatrix]
        output.metadataObjectTypes = wanted.filter { output.availableMetadataObjectTypes.contains($0) }
        session.commitConfiguration()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        configured = true
        let captureSession = session
        sessionQueue.async { captureSession.startRunning() }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let value = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }.first { !$0.isEmpty }
        guard let value else { return }
        MainActor.assumeIsolated {
            guard let onCode else { return }
            self.onCode = nil
            onCode(value)
        }
    }
}

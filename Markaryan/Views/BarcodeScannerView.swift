import SwiftUI
import AVFoundation
import VisionKit
import UIKit

// MARK: - Сканер штрихкодов для закупки
// Камера не закрывается после каждого товара: наводят на следующий, внизу — что легло в корзину. Незнакомый код связывают тут же:
// товар списка, «Новый товар» или «Пропустить». Ход захода — Core/BarcodeSession.swift, список — у «Закупки».
//
// VisionKit `DataScannerViewController`, где он есть, иначе — AVCaptureSession (EAN‑8, EAN‑13, UPC‑E, Code 128, QR, DataMatrix).

/// Заход со сканером. Класс, а не значение: код в кадре приходит много раз в секунду, и экран перерисовываем, только когда
/// меняется то, что видно.
@MainActor final class BarcodeRun: ObservableObject {
    @Published private(set) var asking: String?
    @Published private(set) var line: String
    @Published private(set) var count = 0
    /// Код пойман — рамка мигает.
    @Published private(set) var flash = false
    private var session = BarcodeSession()

    init() { line = BarcodeSession().line }

    func accept(_ code: String) -> String? { session.accept(code) }

    /// Товар в корзине. `text` — свои слова вместо «В корзине: …» (уже куплен).
    func mark(_ name: String, text: String? = nil) {
        session.mark(name)
        if text == nil { count += 1 }
        show(text ?? session.line)
        Haptics.success()
        flash = true
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            flash = false
        }
    }

    func ask(_ code: String) {
        session.ask(code)
        show(session.line)
        Haptics.warning()
    }

    /// Сказать своё: код не похож на товарный.
    func tell(_ text: String) { show(text) }

    func skip() {
        session.skip()
        show(session.line)
    }

    private func show(_ text: String) {
        withAnimation(.snappy) {
            asking = session.asking
            line = text
        }
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}

struct BarcodeScannerView: View {
    /// Что ещё не куплено — для незнакомого кода.
    let items: [BarcodeSession.Item]
    /// Код товара: связать, отметить или спросить — `run.mark`, `run.ask`.
    let onCode: (String, BarcodeRun) -> Void
    /// Незнакомый код — это товар списка.
    let onLink: (String, UUID, BarcodeRun) -> Void
    /// Незнакомый код — новый товар: название, единица, сколько, цена, этап.
    let onNew: (String, ShoppingNewItem, BarcodeRun) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var torch = Torch()
    @StateObject private var run = BarcodeRun()
    @State private var permission = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var manualEntry = false
    @State private var typed = ""
    @State private var query = ""
    @State private var naming: NewCode?

    private struct NewCode: Identifiable {
        let code: String
        var id: String { code }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            camera.ignoresSafeArea()
            if permission == .authorized, run.asking == nil { BarcodeScanFrame(success: run.flash).allowsHitTesting(false) }
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 12)
                bottomPanel
            }
            .padding(16)
        }
        .statusBarHidden(false)
        .task { await requestAccessIfNeeded() }
        .onDisappear { torch.set(false) }
        .alert("Код товара", isPresented: $manualEntry) {
            TextField("Цифры под штрихкодом", text: $typed).keyboardType(.numberPad)
            Button("Готово") { scanned(typed) }
            Button("Отмена", role: .cancel) { typed = "" }
        } message: {
            Text("Введите цифры, напечатанные под штрихкодом.")
        }
        .sheet(item: $naming) { new in
            ShoppingAddSheet(code: new.code) { onNew(new.code, $0, run) }
        }
    }

    // MARK: Камера

    @ViewBuilder private var camera: some View {
        switch permission {
        case .authorized:
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                BarcodeDataScanner { scanned($0) }.hidesAssistantOrb()
            } else {
                BarcodeCaptureScanner { scanned($0) }.hidesAssistantOrb()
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
                .captionStyle().multilineTextAlignment(.center)
            PrimaryButton(title: "Открыть Настройки", icon: "gearshape") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
        .padding(20)
        .softCard()
        .padding(.horizontal, 24)
    }

    // MARK: Поверх камеры

    private var topBar: some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
            Spacer(minLength: 8)
            if Torch.isAvailable && permission == .authorized {
                CircleGlassButton(torch.isOn ? "flashlight.on.fill" : "flashlight.off.fill",
                                  label: torch.isOn ? "Выключить фонарик" : "Включить фонарик") {
                    torch.toggle()
                    Haptics.tap()
                }
            }
        }
    }

    private var bottomPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if permission == .authorized || run.count > 0 {
                Text(verbatim: run.line).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            if let code = run.asking {
                unknown(code)
            } else {
                if run.count > 0 { PrimaryButton(title: "Готово", icon: "checkmark") { dismiss() } }
                Button { typed = ""; manualEntry = true } label: { SecondaryActionLabel(title: "Ввести код вручную", icon: "keyboard") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    // MARK: Незнакомый код

    @ViewBuilder private func unknown(_ code: String) -> some View {
        let found = BarcodeSession.suggestions(items, query: query)
        if items.count > 6 {
            TextField("Найти в списке", text: $query).font(.body).autocorrectionDisabled().submitLabel(.search)
                .padding(.horizontal, 14).frame(minHeight: 48).fieldSurface(14)
        }
        if !found.isEmpty {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(found) { item in
                        Button { query = ""; onLink(code, item.id, run) } label: {
                            Text(verbatim: item.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
            }
            .frame(maxHeight: min(CGFloat(found.count) * 51, 220))
        }
        MaketButtonRow {
            MaketButton(title: "Новый товар", icon: "plus") { naming = NewCode(code: code) }
            MaketButton(title: "Пропустить", primary: false) { query = ""; run.skip() }
        }
    }

    // MARK: Действия

    private func requestAccessIfNeeded() async {
        guard permission == .notDetermined else { return }
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        permission = granted ? .authorized : .denied
    }

    private func scanned(_ raw: String) {
        guard naming == nil, let code = run.accept(raw) else { return }
        onCode(code, run)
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
                    .stroke(success ? Theme.sceneAccent : Theme.onScene, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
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
            // Один и тот же код в кадре отсекает `BarcodeSession`.
            onCode?(value)
        }
    }
}

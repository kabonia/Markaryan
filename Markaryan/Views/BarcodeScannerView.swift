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
    /// Ответ о товаре: ваш или нет, сколько взять, цена.
    @Published private(set) var answer: BarcodeAnswer?
    /// Что камера читает на упаковке и ценнике сейчас.
    private(set) var texts: [String] = []
    private var said = Date.distantPast
    /// Надпись на нужном товаре — подсветить «вот этот»; nil — искать нечего.
    var isRight: ((String) -> Bool)?
    private var session = BarcodeSession()

    init() { line = BarcodeSession().line }

    func accept(_ code: String) -> String? { session.accept(code) }

    /// Ценник обычно читается чуть позже кода: цена дописывается в ответ, пока телефон ещё у этого товара.
    func read(_ texts: [String]) {
        self.texts = texts
        guard let price = answer?.price, price.here == nil, Date().timeIntervalSince(said) < 4, let tag = BarcodeAnswer.tag(texts) else { return }
        self.price(tag)
    }

    /// Показать ответ. `counts` — товар лёг в корзину.
    func say(_ next: BarcodeAnswer, counts: Bool) {
        if counts { mark(next.name.tr) } else { session.skip() }
        said = Date()
        withAnimation(.snappy) { answer = next; asking = nil }
        if case .wrong(let reason, _) = next.kind {
            Haptics.warning()
            UIAccessibility.post(notification: .announcement, argument: reason.tr)
        }
    }

    /// Цена здесь: с ценника или вписали.
    func price(_ value: Double) { withAnimation(.snappy) { answer?.price?.here = value } }

    func clear() { withAnimation(.snappy) { answer = nil }; isRight = nil }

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
        answer = nil
        session.ask(code)
        show(session.line)
        Haptics.warning()
    }

    /// Сказать своё: код не похож на товарный, товар уже взял второй.
    func tell(_ text: String) {
        answer = nil
        show(text)
    }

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
    /// «Всё равно взять» — товар не из списка или не подойдёт.
    var onTake: (BarcodeRun) -> Void = { _ in }
    /// Незнакомый код: какая это позиция, если судить по надписям на упаковке.
    var guess: ([String]) -> UUID? = { _ in nil }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var torch = Torch()
    @StateObject private var run = BarcodeRun()
    @State private var permission = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var manualEntry = false
    @State private var typed = ""
    @State private var query = ""
    @State private var naming: NewCode?
    @State private var asksPrice = false
    @State private var typedPrice = ""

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
            Button("Готово") { _ = scanned(typed) }
            Button("Отмена", role: .cancel) { typed = "" }
        } message: {
            Text("Введите цифры, напечатанные под штрихкодом.")
        }
        .alert("Сколько здесь стоит?", isPresented: $asksPrice) {
            TextField("Цена на ценнике", text: $typedPrice).keyboardType(.decimalPad)
            Button("Готово") { if let value = MoneyText.input(typedPrice), value > 0 { run.price(value) } }
            Button("Отмена", role: .cancel) {}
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
                BarcodeDataScanner(run: run) { scanned($0) }.hidesAssistantOrb()
            } else {
                BarcodeCaptureScanner { _ = scanned($0) }.hidesAssistantOrb()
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
                MaketCamera.openSettings(from: .barcode)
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
            if let answer = run.answer {
                BarcodeAnswerCard(answer: answer, askPrice: { typedPrice = ""; asksPrice = true }, take: { onTake(run) }, close: { run.clear() })
            } else if permission == .authorized || run.count > 0 {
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
        // На упаковке написано, что это, — такой товар первым.
        let likely = query.isEmpty ? guess(run.texts) : nil
        let found = BarcodeSession.suggestions(items, query: query).enumerated().sorted { ($0.element.id == likely ? 0 : 1, $0.offset) < ($1.element.id == likely ? 0 : 1, $1.offset) }.map(\.element)
        if items.count > 6 {
            TextField("Найти в списке", text: $query).font(.body).autocorrectionDisabled().submitLabel(.search)
                .padding(.horizontal, 14).frame(minHeight: 48).fieldSurface(14)
        }
        if !found.isEmpty {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(found) { item in
                        Button { query = ""; onLink(code, item.id, run) } label: {
                            Text(verbatim: (item.id == likely ? "Похоже, это: ".tr : "") + item.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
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

    /// false — на экране вопрос, сейчас не до этого кода: ответят — возьмём его из кадра.
    private func scanned(_ raw: String) -> Bool {
        guard naming == nil, !asksPrice, run.asking == nil else { return false }
        if let code = run.accept(raw) { onCode(code, run) }
        return true
    }
}

/// Рамка видоискателя: белые уголки; зелёная, когда код пойман.
private struct BarcodeScanFrame: View {
    var success: Bool

    static func rect(in size: CGSize) -> CGRect {
        let width = min(size.width - 64, 340)
        return CGRect(x: (size.width - width) / 2, y: size.height * 0.36 - width * 0.3, width: width, height: width * 0.6)
    }

    var body: some View {
        GeometryReader { proxy in
            let rect = Self.rect(in: proxy.size)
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
    let run: BarcodeRun
    /// false — код не взяли, он ждёт в кадре.
    let onCode: (String) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(run: run, onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(), .text(languages: ["ru", "en"])], qualityLevel: .balanced,
                                                recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false,
                                                isPinchToZoomEnabled: true, isGuidanceEnabled: false, isHighlightingEnabled: false)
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
        let run: BarcodeRun
        let onCode: (String) -> Bool
        private let pointer = ShelfPointer()
        /// Коды, о которых уже ответили, пока они в кадре.
        private var handled: Set<RecognizedItem.ID> = []

        init(run: BarcodeRun, onCode: @escaping (String) -> Bool) {
            self.run = run
            self.onCode = onCode
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            look(allItems, dataScanner)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) { look(allItems, dataScanner) }

        func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            handled.subtract(removedItems.map(\.id))
            look(allItems, dataScanner)
        }

        /// На полке в кадре много товаров: код берём только тот, что в рамке, а надписи — рядом с ней. Нужный товар на полке — с
        /// меткой «вот этот», где бы он ни был.
        private func look(_ items: [RecognizedItem], _ scanner: DataScannerViewController) {
            let frame = BarcodeScanFrame.rect(in: scanner.view.bounds.size), near = frame.insetBy(dx: -40, dy: -frame.height * 0.6)
            var texts: [String] = [], right: CGRect?, code: (item: RecognizedItem, far: CGFloat)?
            for item in items {
                let box = Self.box(item.bounds), middle = CGPoint(x: box.midX, y: box.midY)
                switch item {
                case .text(let text):
                    if near.contains(middle) { texts.append(text.transcript) }
                    if right == nil, run.isRight?(text.transcript) == true { right = box }
                case .barcode:
                    let far = hypot(middle.x - frame.midX, middle.y - frame.midY)
                    if frame.contains(middle), far < code?.far ?? .infinity { code = (item, far) }
                @unknown default: continue
                }
            }
            run.read(texts)
            pointer.show(right, in: scanner.overlayContainerView)
            if let item = code?.item, !handled.contains(item.id), handle(item) { handled.insert(item.id) }
        }

        private static func box(_ bounds: RecognizedItem.Bounds) -> CGRect {
            let xs = [bounds.topLeft.x, bounds.topRight.x, bounds.bottomLeft.x, bounds.bottomRight.x], ys = [bounds.topLeft.y, bounds.topRight.y, bounds.bottomLeft.y, bounds.bottomRight.y]
            let left = xs.min() ?? 0, top = ys.min() ?? 0
            return CGRect(x: left, y: top, width: (xs.max() ?? 0) - left, height: (ys.max() ?? 0) - top)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) { _ = handle(item) }

        private func handle(_ item: RecognizedItem) -> Bool {
            guard case .barcode(let barcode) = item, let value = barcode.payloadStringValue, !value.isEmpty else { return false }
            return onCode(value)
        }
    }
}

/// «Вот этот»: рамка и слово у нужного товара поверх камеры.
@MainActor private final class ShelfPointer {
    private let frame = UIView(), label = UILabel()

    init() {
        frame.isUserInteractionEnabled = false
        frame.layer.borderWidth = 3
        frame.layer.cornerRadius = 10
        frame.layer.borderColor = UIColor(Theme.sceneAccent).cgColor
        label.font = .systemFont(ofSize: 16, weight: .bold)
        label.textColor = UIColor(Theme.onAccent)
        label.backgroundColor = UIColor(Theme.fill)
        label.textAlignment = .center
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
    }

    func show(_ box: CGRect?, in view: UIView) {
        guard let box, box.width > 1 else { frame.removeFromSuperview(); label.removeFromSuperview(); return }
        if frame.superview == nil { view.addSubview(frame); view.addSubview(label) }
        label.text = "вот этот".tr
        let size = label.intrinsicContentSize
        frame.frame = box.insetBy(dx: -10, dy: -10)
        label.frame = CGRect(x: box.midX - size.width / 2 - 10, y: box.minY - size.height - 26, width: size.width + 20, height: size.height + 10)
    }
}

// MARK: - Ответ о товаре

/// «Это ваш клей · взять ещё 5 мешков · цена на 90 ₽ выше» — или «не для ванной» и что искать.
private struct BarcodeAnswerCard: View {
    let answer: BarcodeAnswer
    let askPrice: () -> Void
    let take: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(isWrong ? Theme.danger : Theme.ink)
                    Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            if !answer.need.isEmpty, answer.kind == .yours { row("Нужно", answer.need) }
            if let price = answer.price, !isWrong { priceRow(price) }
            if answer.kind == .bought {
                MaketButton(title: "Понятно", primary: false, fill: true) { close() }
            } else if answer.kind != .yours {
                MaketButtonRow {
                    MaketButton(title: "Не брать", icon: "xmark") { close() }
                    MaketButton(title: "Всё равно взять", primary: false) { take() }
                }
            }
        }
    }

    private var isWrong: Bool { if case .wrong = answer.kind { return true } else { return false } }

    private var icon: String {
        switch answer.kind {
        case .yours: return "checkmark.circle.fill"
        case .bought: return "checkmark.circle"
        case .notYours: return "questionmark.circle"
        case .wrong: return "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch answer.kind {
        case .yours: return Theme.success
        case .bought, .notYours: return Theme.muted
        case .wrong: return Theme.danger
        }
    }

    private var title: String {
        switch answer.kind {
        case .yours: return "Это ваше — в корзине".tr
        case .bought: return "Это вы уже купили".tr
        case .notYours: return "Не из вашего списка".tr
        case .wrong: return "Не подойдёт".tr
        }
    }

    private var note: String {
        switch answer.kind {
        case .wrong(let reason, let look): return reason.tr + ". " + look.tr + "."
        default: return answer.name.tr
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(title.tr).font(.body).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(verbatim: value).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
    }

    /// Цена здесь против лучшей известной; ценник не прочитался — вписать.
    @ViewBuilder private func priceRow(_ price: BarcodeAnswer.Price) -> some View {
        let best = CalculationEngine.money(price.best) + (price.shop.isEmpty ? "" : " · " + price.shop)
        row(price.shop.isEmpty ? "По смете" : "Дешевле всего", best)
        if let here = price.here, let difference = price.difference {
            let isSame = abs(difference) < max(1, price.best * 0.01)
            let words = isSame ? "такая же".tr : String(format: (difference > 0 ? "на %@ выше" : "на %@ ниже").tr, CalculationEngine.money(abs(difference)))
            row("Цена здесь", CalculationEngine.money(here) + ", " + words)
        } else {
            Button { askPrice() } label: { Text("Сравнить цену с ценника").font(.body.weight(.semibold)).maketWordLink().frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle()) }
                .buttonStyle(.plain)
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

#if DEBUG
extension BarcodeScannerView {
    /// Ответы сканера для снимков: `yes` — ваше, `no` — не из списка, `wrong` — не подойдёт.
    init(demo: String) {
        self.init(items: []) { _, _ in } onLink: { _, _, _ in } onNew: { _, _, _ in }
        let run = BarcodeRun()
        var answer = BarcodeAnswer(kind: .yours, name: "Плиточный клей", need: "5 мешков по 25 кг", price: .init(here: 700, best: 610, shop: "База"))
        if demo == "no" { answer = BarcodeAnswer(kind: .notYours, name: "Клей для обоев") }
        if demo == "wrong" { answer.kind = .wrong(reason: "Гипсовый клей боится воды", look: "Ищите цементный клей класса C2") }
        run.say(answer, counts: demo == "yes")
        _run = StateObject(wrappedValue: run)
    }
}
#endif

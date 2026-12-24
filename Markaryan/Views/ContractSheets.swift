import PDFKit
import SwiftUI
import UIKit

// MARK: - Листы договора на экране
//
// Страницы рисуем сами картинками: лист виден сразу после открытия, при любом размере экрана и в любой версии iOS. Пока
// страница рисуется — белый лист с ожиданием, файл не открылся — слова, а не пустой экран.

/// Файл PDF листами друг под другом: пролистать, увеличить двумя пальцами или двойным касанием.
struct ContractPDFView: View {
    let url: URL
    @State private var pages: [ContractSheetPage]?

    var body: some View {
        ZStack {
            if let pages {
                if pages.isEmpty {
                    ContractNotice(symbol: "exclamationmark.triangle", text: "Лист не открылся. Вернитесь назад и откройте его ещё раз.".tr, kind: .danger).padding(16)
                } else {
                    ContractSheetsScroll(url: url, pages: pages)
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) { pages = ContractSheetPage.read(url) }
    }
}

/// Одна страница файла: соотношение сторон и слова для VoiceOver.
struct ContractSheetPage: Equatable {
    /// Высота на единицу ширины.
    let ratio: CGFloat
    let words: String

    /// Не открылся по месту — читаем сам файл.
    private static func open(_ url: URL) -> PDFDocument? {
        PDFDocument(url: url) ?? (try? Data(contentsOf: url)).flatMap { PDFDocument(data: $0) }
    }

    static func read(_ url: URL) -> [ContractSheetPage] {
        guard let document = open(url), !document.isLocked else { return [] }
        return (0..<document.pageCount).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            let size = page.bounds(for: .mediaBox).size
            guard size.width > 1, size.height > 1 else { return nil }
            let isTurned = page.rotation % 180 != 0
            return ContractSheetPage(ratio: isTurned ? size.width / size.height : size.height / size.width, words: page.string ?? "")
        }
    }

    /// Картинка страницы шириной `width` точек экрана. Файл открываем заново: рисуем не на главном потоке.
    static func image(_ url: URL, index: Int, width: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                guard let page = open(url)?.page(at: index) else { return nil }
                let size = page.bounds(for: .mediaBox).size
                let isTurned = page.rotation % 180 != 0
                let ratio = isTurned ? size.width / max(size.height, 1) : size.height / max(size.width, 1)
                return page.thumbnail(of: CGSize(width: width, height: width * ratio), for: .mediaBox)
            }
        }.value
    }
}

private struct ContractSheetsScroll: UIViewRepresentable {
    let url: URL
    let pages: [ContractSheetPage]

    func makeUIView(context: Context) -> ContractSheetsView {
        let view = ContractSheetsView()
        view.show(url, pages)
        return view
    }

    func updateUIView(_ view: ContractSheetsView, context: Context) { view.show(url, pages) }
}

final class ContractSheetsView: UIScrollView, UIScrollViewDelegate {
    private let content = UIView()
    private var url: URL?
    private var pages: [ContractSheetPage] = []
    private var sheets: [UIImageView] = []
    private var drawing: [Int: Task<Void, Never>] = [:]
    /// Для какой ширины разложены листы.
    private var laidWidth: CGFloat = 0
    private let gap: CGFloat = 12, side: CGFloat = 16

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        backgroundColor = .clear
        addSubview(content)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ url: URL, _ pages: [ContractSheetPage]) {
        guard url != self.url || pages != self.pages else { return }
        self.url = url
        self.pages = pages
        stop()
        sheets.forEach { $0.removeFromSuperview() }
        sheets = pages.map { page in
            let sheet = UIImageView()
            sheet.backgroundColor = .white
            sheet.contentMode = .scaleAspectFit
            sheet.isAccessibilityElement = true
            sheet.accessibilityLabel = page.words
            content.addSubview(sheet)
            return sheet
        }
        laidWidth = 0
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1 else { return }
        if abs(bounds.width - laidWidth) > 0.5 { lay() }
        drawVisible()
    }

    private func lay() {
        laidWidth = bounds.width
        zoomScale = 1
        stop()
        let width = min(bounds.width - side * 2, 760), left = (bounds.width - width) / 2
        var top: CGFloat = 4
        for (index, sheet) in sheets.enumerated() {
            sheet.image = nil
            let height = width * pages[index].ratio
            sheet.frame = CGRect(x: left, y: top, width: width, height: height)
            top += height + gap
        }
        content.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
        contentSize = CGSize(width: bounds.width, height: top)
    }

    /// Рисуем то, что на экране, и по экрану сверху и снизу; ушедшее далеко — отпускаем: скан из двадцати страниц не займёт всю память.
    private func drawVisible() {
        guard let url else { return }
        let seen = convert(bounds, to: content)
        let near = seen.insetBy(dx: 0, dy: -seen.height)
        for (index, sheet) in sheets.enumerated() {
            guard near.intersects(sheet.frame) else {
                drawing[index]?.cancel()
                drawing[index] = nil
                sheet.image = nil
                continue
            }
            guard sheet.image == nil, drawing[index] == nil else { continue }
            wait(sheet, true)
            // Запас на увеличение: мелкие строки остаются чёткими.
            let width = min(2000, sheet.bounds.width * max(2, traitCollection.displayScale) * 1.7)
            drawing[index] = Task { [weak self, weak sheet] in
                let image = await ContractSheetPage.image(url, index: index, width: width)
                guard !Task.isCancelled, let self, let sheet else { return }
                sheet.image = image
                self.wait(sheet, false)
                self.drawing[index] = nil
            }
        }
    }

    private func wait(_ sheet: UIImageView, _ isWaiting: Bool) {
        sheet.subviews.forEach { $0.removeFromSuperview() }
        guard isWaiting else { return }
        let wheel = UIActivityIndicatorView(style: .medium)
        wheel.color = .darkGray
        wheel.center = CGPoint(x: sheet.bounds.midX, y: min(sheet.bounds.midY, 160))
        sheet.addSubview(wheel)
        wheel.startAnimating()
    }

    private func stop() {
        drawing.values.forEach { $0.cancel() }
        drawing = [:]
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
        guard zoomScale < 1.05 else { return setZoomScale(1, animated: true) }
        let point = gesture.location(in: content), scale: CGFloat = 2.2
        let width = bounds.width / scale, height = bounds.height / scale
        zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
    }
}

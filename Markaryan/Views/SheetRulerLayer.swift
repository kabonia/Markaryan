import PDFKit
import UIKit

// MARK: - Линейка поверх листа: палец ведёт от стены до стены — на листе встаёт размер
//
// Считает `DrawingRuler` по самому чертежу; здесь — жест и линия. Лист под линейкой двигают и увеличивают двумя пальцами.

@MainActor final class SheetRulerLayer: UIView {
    private weak var pdf: SheetPDFView?
    /// Чертёж открытого листа; nil — линейка выключена.
    private(set) var ruler: DrawingRuler?
    private var measured: ((DrawingRuler.Size?) -> Void)?
    private var size: DrawingRuler.Size?
    /// Страница, на которой меряли: перелистнули — линия остаётся на ней.
    private weak var sheet: PDFPage?
    /// Лист лежит на боку — подпись вместе с ним.
    private var sideways = false
    private let halo = CAShapeLayer()
    private let line = CAShapeLayer()
    private let label = UILabel()
    private var link: CADisplayLink?
    private let pan = UIPanGestureRecognizer()
    /// Касание вместе с жестами PDFKit: два пальца по‑прежнему двигают лист.
    private let together = SheetGestureDelegate()
    private var start = CGPoint.zero

    init(_ pdf: SheetPDFView) {
        self.pdf = pdf
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for (layer, color, width) in [(halo, UIColor.white, CGFloat(7)), (line, UIColor(Theme.Day.orange), CGFloat(3))] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
            self.layer.addSublayer(layer)
        }
        label.font = .monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
        label.textAlignment = .center
        label.textColor = UIColor(Theme.paperInk)
        label.backgroundColor = UIColor(Theme.paper)
        label.layer.cornerRadius = 12
        label.layer.masksToBounds = true
        label.isHidden = true
        addSubview(label)
        pan.addTarget(self, action: #selector(drag(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = together
        pan.isEnabled = false
        pdf.addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Включить на листе или выключить (nil).
    func use(_ ruler: DrawingRuler?, sideways: Bool, measured: ((DrawingRuler.Size?) -> Void)?) {
        self.measured = measured
        self.sideways = sideways
        let on = ruler != nil
        if on != (self.ruler != nil) {
            pan.isEnabled = on
            pdf?.dragsWithTwo(on)
        }
        self.ruler = ruler
        clock()
        if !on || (sheet != nil && sheet !== pdf?.currentPage) { clear() }
    }

    private func clear() {
        size = nil
        sheet = nil
        follow()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        clock()
    }

    /// Часы идут, только пока линейка включена и на экране: незаконченные держали бы её в памяти.
    private func clock() {
        let on = ruler != nil && window != nil
        guard on != (link != nil) else { return }
        link?.invalidate()
        link = nil
        guard on else { return }
        let next = CADisplayLink(target: self, selector: #selector(follow))
        next.add(to: .main, forMode: .common)
        link = next
    }

    /// Точка экрана → миллиметры листа от левого нижнего угла.
    private func paper(_ point: CGPoint, _ page: PDFPage) -> DPoint? {
        guard let pdf else { return nil }
        let p = pdf.convert(convert(point, to: pdf), to: page)
        return DPoint(Double(p.x) * 25.4 / 72, Double(p.y) * 25.4 / 72)
    }

    private func screen(_ p: DPoint, _ page: PDFPage) -> CGPoint? {
        guard let pdf else { return nil }
        return convert(pdf.convert(CGPoint(x: p.x * 72 / 25.4, y: p.y * 72 / 25.4), from: page), from: pdf)
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        let now = gesture.location(in: self)
        if gesture.state == .began {
            // Жест узнаётся не сразу: начало — там, где палец коснулся.
            let shift = gesture.translation(in: self)
            start = CGPoint(x: now.x - shift.x, y: now.y - shift.y)
            sheet = pdf?.currentPage
        }
        guard let sheet, let ruler, let a = paper(start, sheet), let b = paper(now, sheet) else { return }
        let next = ruler.measure(a, b)
        if next?.exact == true, size?.meters != next?.meters { Haptics.selection() }
        size = next
        follow()
        if gesture.state == .ended || gesture.state == .cancelled { measured?(size) }
    }

    /// Линия держится за лист: его двигают и увеличивают под ней.
    @objc private func follow() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let size, let sheet, sheet === pdf?.currentPage, let a = screen(size.from, sheet), let b = screen(size.to, sheet) else {
            line.path = nil
            halo.path = nil
            label.isHidden = true
            return
        }
        let path = UIBezierPath(), long = max(hypot(b.x - a.x, b.y - a.y), 1)
        // Засечки на концах — как у размера на чертеже.
        let nx = -(b.y - a.y) / long * 9, ny = (b.x - a.x) / long * 9
        path.move(to: a)
        path.addLine(to: b)
        for end in [a, b] {
            path.move(to: CGPoint(x: end.x - nx, y: end.y - ny))
            path.addLine(to: CGPoint(x: end.x + nx, y: end.y + ny))
        }
        line.path = path.cgPath
        halo.path = path.cgPath
        let text = SheetRulerWords.text(size)
        if label.text != text {
            label.transform = .identity
            label.text = text
            let fit = label.sizeThatFits(CGSize(width: 300, height: 60))
            label.bounds = CGRect(x: 0, y: 0, width: fit.width + 22, height: fit.height + 12)
        }
        label.isHidden = false
        label.transform = sideways ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        // Подпись — сбоку от линии, а не под пальцем и не на ней.
        let half = sideways ? label.bounds.height / 2 : label.bounds.width / 2, tall = sideways ? label.bounds.width / 2 : label.bounds.height / 2
        let steep = abs(b.y - a.y) > abs(b.x - a.x), middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        var at = steep ? CGPoint(x: middle.x + half + 16, y: middle.y) : CGPoint(x: middle.x, y: middle.y - tall - 16)
        if at.x + half > bounds.width - 6 { at.x = middle.x - half - 16 }
        if at.y - tall < 6 { at.y = middle.y + tall + 16 }
        label.center = at
    }
}

/// «3,42 м»; конец не на стене — «≈ 3,42 м».
enum SheetRulerWords {
    static func text(_ size: DrawingRuler.Size) -> String {
        let value = Units.length(size.meters)
        return size.exact ? value : "≈ " + value
    }
}

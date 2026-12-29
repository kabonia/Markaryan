import SwiftUI

/// Складной метр рисунком. Новое положение внутри `withAnimation` — звенья перекладываются сами.
struct RulerDrawing: View, Animatable {
    var pose: RulerPose
    /// Жёлтый метр для тёмных экранов; на жёлтых он графитовый, как на заставке.
    var light = false

    var animatableData: RulerNumbers {
        get { RulerNumbers(values: pose.numbers) }
        set { pose.numbers = newValue.values }
    }

    /// Какое звено поверх какого и чьи заклёпки видны: стены, скаты, пол — как у метра на заставке.
    private static let order: [(link: Int, rivets: [Int])] = [(0, [0]), (3, []), (2, [3]), (1, [2, 1]), (4, [4, 5])]

    var body: some View {
        Canvas { context, _ in
            let joints = pose.joints.map { CGPoint(x: $0.x, y: $0.y) }
            for item in Self.order {
                link(item.link, from: joints[item.link], in: context)
                for joint in item.rivets { rivet(joints[joint], in: context) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func link(_ index: Int, from start: CGPoint, in context: GraphicsContext) {
        let width = pose.width, length = pose.lengths[index]
        let turn = CGAffineTransform(translationX: start.x, y: start.y).rotated(by: -pose.angles[index] * .pi / 180)
        let body = Path(roundedRect: CGRect(x: -width / 2, y: -width / 2, width: length + width, height: width), cornerRadius: width / 2).applying(turn)
        var shaded = context
        shaded.addFilter(.shadow(color: light ? Color.black.opacity(0.5) : RulerInk.shade.opacity(0.4), radius: width * 0.1, x: width * 0.08, y: width * 0.17))
        shaded.fill(body, with: .linearGradient(Gradient(stops: light ? RulerInk.yellow : RulerInk.graphite),
                                                startPoint: CGPoint(x: 0, y: -width / 2).applying(turn), endPoint: CGPoint(x: 0, y: width / 2).applying(turn)))
        context.fill(ticks(length).applying(turn), with: .color(light ? RulerInk.dark : RulerInk.pale))
    }

    /// Деления по обоим краям от середины звена: каждое пятое длиннее, каждое десятое — самое длинное.
    private func ticks(_ length: Double) -> Path {
        let width = pose.width, step = max(width * 0.0976, 3.2), edge = width * 0.061
        let half = Int((length - width * 0.73) / 2 / step)
        var path = Path()
        guard half >= 0 else { return path }
        for index in -half...half {
            let main = index % 10 == 0
            let tall = width * (main ? 0.283 : index % 5 == 0 ? 0.195 : 0.117), thick = max(width * (main ? 0.03 : 0.0215), 0.7)
            let x = length / 2 + Double(index) * step - thick / 2
            path.addRect(CGRect(x: x, y: edge - width / 2, width: thick, height: tall))
            path.addRect(CGRect(x: x, y: width / 2 - edge - tall, width: thick, height: tall))
        }
        return path
    }

    /// Тёмная шайба, стальная шляпка с круговым бликом и ямка.
    private func rivet(_ centre: CGPoint, in context: GraphicsContext) {
        let radius = pose.width * 0.273
        func disc(_ share: Double) -> Path {
            Path(ellipseIn: CGRect(x: centre.x - radius * share, y: centre.y - radius * share, width: radius * share * 2, height: radius * share * 2))
        }
        context.fill(disc(1), with: .color(light ? RulerInk.dark : Color.black.opacity(0.75)))
        context.fill(disc(0.8), with: .conicGradient(Gradient(colors: RulerInk.steel), center: centre, angle: .degrees(-34)))
        context.fill(disc(0.3), with: .color(RulerInk.dark.opacity(0.28)))
    }
}

private enum RulerInk {
    static let dark = Color(red: 0.090, green: 0.094, blue: 0.102)
    static let pale = Color(red: 0.961, green: 0.961, blue: 0.941).opacity(0.92)
    static let shade = Color(red: 0.353, green: 0.216, blue: 0)
    static let graphite = stops([0x3A3C40, 0x2A2C2F, 0x212326, 0x17181A])
    static let yellow = stops([0xFFD24A, 0xFCC21A, 0xF2B300, 0xC99200])
    static let steel: [Color] = [0xF4F4F2, 0x9A9DA1, 0xD9DADB, 0x7D8084, 0xEDEDEC, 0x94979B, 0xCFD0D2, 0x76797D, 0xF4F4F2].map(color)

    private static func stops(_ tones: [UInt32]) -> [Gradient.Stop] {
        zip(tones, [0, 0.08, 0.9, 1]).map { Gradient.Stop(color: color($0), location: $1) }
    }
    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Числа положения метра для анимации; пустой ряд — ноль.
struct RulerNumbers: VectorArithmetic {
    var values: [Double]

    static var zero: RulerNumbers { RulerNumbers(values: []) }
    static func + (one: RulerNumbers, two: RulerNumbers) -> RulerNumbers { mixed(one, two, +) }
    static func - (one: RulerNumbers, two: RulerNumbers) -> RulerNumbers { mixed(one, two, -) }
    mutating func scale(by share: Double) { values = values.map { $0 * share } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    private static func mixed(_ one: RulerNumbers, _ two: RulerNumbers, _ act: (Double, Double) -> Double) -> RulerNumbers {
        let count = max(one.values.count, two.values.count)
        return RulerNumbers(values: (0..<count).map { act($0 < one.values.count ? one.values[$0] : 0, $0 < two.values.count ? two.values[$0] : 0) })
    }
}

import Foundation

// MARK: - «Сколько кубов в куче»: без скана, на любом iPhone
// Круглую кучу хватает обойти: сыпучее само ложится под своим углом, высота выходит из длины круга. Длинная — длина и ширина,
// кузов и яма — три размера. Дальше — тонны, машины и сверка с накладной. Точный счёт по скану — `MeshMeasure.heap`.

/// Что лежит в куче: насыпная плотность и угол, под которым материал ложится сам.
struct PileMaterial: Identifiable, Equatable {
    let id: String
    /// Русский ключ.
    let title: String
    /// т/м³.
    let density: Double
    /// Угол естественного откоса, градусы.
    let angle: Double
    /// Засыпать яму с утрамбовкой: насыпного нужно во столько раз больше.
    var packing = 1.15

    /// Порядок первых пяти не менять: выбранный номер хранится на телефоне (`photoScan.material`).
    static let all: [PileMaterial] = [
        PileMaterial(id: "sand", title: "Песок", density: 1.6, angle: 34),
        PileMaterial(id: "gravel", title: "Щебень", density: 1.5, angle: 38, packing: 1.3),
        PileMaterial(id: "soil", title: "Грунт", density: 1.7, angle: 37, packing: 1.2),
        PileMaterial(id: "debris", title: "Строительный мусор", density: 1.2, angle: 40),
        PileMaterial(id: "snow", title: "Снег", density: 0.4, angle: 38),
        PileMaterial(id: "mix", title: "Песчано‑гравийная смесь", density: 1.65, angle: 35, packing: 1.2),
        PileMaterial(id: "black", title: "Чернозём", density: 1.2, angle: 36),
    ]

    static func at(_ index: Int) -> PileMaterial { all[min(max(index, 0), all.count - 1)] }
}

struct PileCount: Equatable {
    enum Shape: String, CaseIterable, Identifiable {
        case round, long, truck, pit
        var id: String { rawValue }
        /// Кучу меряют на глаз и шагами, кузов и яму — рулеткой по прямым сторонам.
        var tolerance: Double { self == .round || self == .long ? 0.15 : 0.05 }
        var isPile: Bool { self == .round || self == .long }
    }

    var shape: Shape = .round
    /// Круглая куча: длина обхода по подошве, м.
    var around = 12.0
    /// Длинная куча, кузов, яма.
    var length = 5.0, width = 2.4
    /// Высота кучи, высота засыпки в кузове, глубина ямы. У кучи nil — считаем по откосу.
    var height: Double?
    /// Сняли камерой: столько кубов вышло на самом деле — размеры ниже уже не считаем.
    var scanned: Double?

    /// Обычный iPhone видит только землю: подошва — точками по кругу, а высоту даёт откос материала.
    var outline: [P2] = []

    var isShot: Bool { scanned != nil || outline.count >= 3 }

    /// Точность: камера видит саму поверхность, размеры — только подошву.
    var tolerance: Double { scanned == nil ? shape.tolerance : Self.cameraTolerance }
    static let cameraTolerance = 0.1

    /// С чего начать для каждой формы.
    static func start(_ shape: Shape) -> PileCount {
        switch shape {
        case .round: return PileCount(shape: .round)
        case .long: return PileCount(shape: .long, length: 6, width: 3)
        case .truck: return PileCount(shape: .truck, length: 4.5, width: 2.3, height: 1)
        case .pit: return PileCount(shape: .pit, length: 4, width: 3, height: 1.5)
        }
    }

    /// Куча по живой сетке или точкам: форма и размеры — для рисунка и письма, кубы — из самой съёмки.
    static func shot(toe: [P2], volume: Double?, height: Double?, pit: Bool) -> PileCount? {
        guard let box = PileOutline.bounds(toe) else { return nil }
        let long = max(box.width, box.depth), short = max(0.3, min(box.width, box.depth))
        var pile: PileCount
        if pit {
            // Прямоугольник той же площади: глубину обычный iPhone не видит — её впишут.
            let area = PileOutline.area(toe)
            pile = PileCount(shape: .pit, length: long, width: max(0.3, area / long), height: height ?? 1.5)
        } else if long > short * 1.35 {
            pile = PileCount(shape: .long, length: long, width: short, height: height)
        } else {
            pile = PileCount(shape: .round, around: (long + short) / 2 * .pi, height: height)
        }
        pile.scanned = volume
        if volume == nil, !pit { pile.outline = toe }
        return pile
    }

    /// Во всю ширину: у круглой — поперечник.
    var span: Double { shape == .round ? around / .pi : width }

    /// Высота, если материал лёг сам.
    func natural(_ material: PileMaterial) -> Double { (shape == .long ? min(width, length) : span) / 2 * tan(material.angle * .pi / 180) }

    func rise(_ material: PileMaterial) -> Double { height ?? (shape.isPile ? natural(material) : 1) }

    /// м³. Длинная куча — двускатный вал с округлыми концами: длиннее ширины — серединой, концы вместе — один конус.
    func volume(_ material: PileMaterial) -> Double {
        if let scanned { return max(0, scanned) }
        if shape.isPile, let shot = PileOutline.heap(outline, angle: material.angle) { return shot.volume }
        let h = max(0, rise(material))
        switch shape {
        case .round:
            let r = span / 2
            return .pi * r * r * h / 3
        case .long:
            let w = min(width, length), l = max(width, length), r = w / 2
            return w * h / 2 * (l - w) + .pi * r * r * h / 3
        case .truck, .pit:
            return length * width * h
        }
    }

    /// Сколько повезут: грунт из ямы в кузове рыхлее.
    func hauled(_ material: PileMaterial) -> Double { volume(material) * (shape == .pit ? MeshMeasure.swell : 1) }

    /// Сколько привезти, чтобы засыпать яму и утрамбовать.
    func fill(_ material: PileMaterial) -> Double { volume(material) * material.packing }

    func tons(_ material: PileMaterial) -> Double { volume(material) * material.density }

    /// Обычный шаг взрослого.
    static let step = 0.7
    static func steps(_ metres: Double) -> Int { Int((metres / step).rounded()) }
}

/// Сверка с накладной: сошлось, привезли меньше или больше.
enum PileDelivery: Equatable {
    case matches
    /// Не хватает столько кубов.
    case short(Double)
    case extra(Double)

    /// `tolerance` — точность способа: разницу меньше неё недовозом не называем.
    init(ordered: Double, counted: Double, tolerance: Double) {
        let gap = ordered - counted
        guard ordered > 0, abs(gap) > ordered * tolerance else { self = .matches; return }
        self = gap > 0 ? .short(gap) : .extra(-gap)
    }
}

/// Сколько не довезли — в кубах и в деньгах.
struct PileShortage: Equatable, Sendable {
    let cubes: Double
    /// nil — цену куба не знаем.
    let money: Double?

    init?(ordered: Double, counted: Double, tolerance: Double, cubePrice: Double?) {
        guard case .short(let gap) = PileDelivery(ordered: ordered, counted: counted, tolerance: tolerance) else { return nil }
        cubes = gap
        money = cubePrice.flatMap { $0 > 0 ? ($0 * gap).rounded() : nil }
    }
}

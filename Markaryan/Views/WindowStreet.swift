import SceneKit
import UIKit

// MARK: - Улица за окном: снимок сада, двора, парка, города или моря
// Снимок ложится не по граням короба за окном, а по направлению взгляда: улица одна на все окна и стоит вдали. Вокруг дома —
// квадрат таких снимков, каждый плоский, как сама фотография: прямые линии домов остаются прямыми. Улица одна и та же в студии,
// в прогулке и в эскизах для рендера.

/// Что видно из окон: у дома — сад, у квартиры — по этажу и городу.
enum WindowStreet: String, CaseIterable, Sendable {
    case garden, courtyard, park, city, skyline, sea

    init(_ setting: ObjectSetting) {
        self = setting.kind.inBuilding ? Self(setting.scenery) : .garden
    }

    init(_ view: BackdropPlan.Scenery) { self = Self(rawValue: view.rawValue) ?? .courtyard }

    /// Где на снимке горизонт: доля высоты от верхнего края.
    private var horizon: Float {
        switch self {
        case .garden: 0.545
        case .courtyard: 0.3
        case .park: 0.505
        case .city: 0.29
        case .skyline: 0.49
        case .sea: 0.272
        }
    }

    /// Сколько снимков встаёт по кругу, через один зеркально. Сад — мельче: деревья не заслоняют небо.
    private var faces: Int { self == .garden ? 8 : 4 }

    /// Ниже горизонта снимок понемногу растягивается: его хватает до самой стены дома, куда бы ни смотрели.
    private var stretch: Float {
        switch self {
        case .garden: 0.16
        case .courtyard: 0.84
        case .park: 0.345
        case .city: 0.87
        case .skyline: 0.365
        case .sea: 0.95
        }
    }

    // MARK: Снимок

    private static let kept: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 4
        return cache
    }()

    /// `soft` — улица чуть не в фокусе, как на снимке комнаты; резкая — для прогулки, где подходят к самому окну.
    func picture(evening: Bool, soft: Bool) -> UIImage? {
        let name = "view-\(rawValue)" + (evening ? "-evening" : ""), key = "\(name)-\(soft)" as NSString
        if let ready = Self.kept.object(forKey: key) { return ready }
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg"), let photo = UIImage(contentsOfFile: url.path) else { return nil }
        let picture = soft ? Self.draw(Self.draw(photo, 320), 960) : photo
        Self.kept.setObject(picture, forKey: key)
        return picture
    }

    private static func draw(_ image: UIImage, _ side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    // MARK: Материал

    private static let mark = "view-"

    /// Улица этого материала; nil — материал не про вид за окном.
    static func of(_ material: SCNMaterial) -> WindowStreet? {
        guard let name = material.name, name.hasPrefix(mark) else { return nil }
        return WindowStreet(rawValue: String(name.dropFirst(mark.count)))
    }

    func paint(_ material: SCNMaterial, evening: Bool = false, soft: Bool) {
        guard let picture = picture(evening: evening, soft: soft) else { return }
        material.name = Self.mark + rawValue
        material.lightingModel = .constant
        material.diffuse.contents = picture
        material.diffuse.contentsTransform = SCNMatrix4Identity
        material.diffuse.wrapS = .mirror
        material.diffuse.wrapT = .clamp
        material.diffuse.mipFilter = .linear
        material.diffuse.minificationFilter = .linear
        material.diffuse.magnificationFilter = .linear
        // Какой это снимок по кругу и где точка на нём. Номер снимка — ближний к середине щита: шва в 360° на щите не бывает.
        material.shaderModifiers = [.geometry: """
        float3 eye = scn_frame.inverseViewTransform[3].xyz;
        float3 to = (scn_node.modelTransform * _geometry.position).xyz - eye;
        float3 mid = scn_node.modelTransform[3].xyz - eye;
        float part = 6.2831853 / \(faces).0, span = 2.0 * tan(part * 0.5);
        float turn = atan2(to.z, to.x), face = round(turn / part), off = turn - face * part;
        float across = face + 0.5 + tan(off) / span;
        across -= \(faces).0 * round((across - 0.5 - atan2(mid.z, mid.x) / part) / \(faces).0);
        float rise = to.y / (max(0.05, length(to.xz)) * cos(off) * span);
        if (rise < 0.0) { rise = -\(stretch) * log(1.0 - rise / \(stretch)); }
        _geometry.texcoords[0] = float2(across, \(horizon) - rise);
        """]
    }

    // MARK: Щиты вокруг квартиры

    /// Улица вокруг всей квартиры: восемь щитов в 80 м. Её видят и окна, и балкон, и отражение в полу.
    func ring(around middle: PlanPoint) -> SCNNode {
        let ring = SCNNode(), far = 80.0
        // По имени эскиз для рендера понимает, что это мир снаружи.
        ring.name = "terrain"
        ring.castsShadow = false
        let paint = SCNMaterial()
        paint.isDoubleSided = true
        self.paint(paint, soft: false)
        for side in 0..<8 {
            let turn = Double(side) * .pi / 4
            let card = SCNPlane(width: CGFloat(far * 2 * tan(.pi / 8)), height: CGFloat(far * 4))
            card.widthSegmentCount = 24
            card.heightSegmentCount = 64
            card.materials = [paint]
            let node = SCNNode(geometry: card)
            node.position = SCNVector3(Float(middle.x + cos(turn) * far), 0, Float(middle.y + sin(turn) * far))
            node.eulerAngles.y = -Float(turn) - .pi / 2
            node.castsShadow = false
            ring.addChildNode(node)
        }
        return ring
    }
}

// MARK: - Тип объекта в прогулке, студии и промптах

extension ObjectSetting {
    /// Пример квартиры для снимков экрана: 12 этаж 17‑этажного дома в Казани (вид на город).
    static let sampleApartment = ObjectSetting(kind: .apartment, floor: 12, floors: 17, city: "Казань")
    /// Пример квартиры у моря: 9 этаж в Сочи (море и горы).
    static let sampleSeaside = ObjectSetting(kind: .apartment, floor: 9, floors: 18, city: "Сочи")

    /// Снимок для прогулки по этим комнатам: «Дом в соснах» (пример) — всегда дом, иначе — активный объект.
    static func forRooms(_ plans: [FloorPlan]) -> ObjectSetting {
        if plans.contains(where: { $0.apartmentID == DemoVilla.apartmentID }) { return .demoHouse }
        return .current
    }

    static func forMap(_ map: WalkMap) -> ObjectSetting { forRooms(map.rooms.map(\.plan)) }

    /// Вид с учётом моря у приморских городов (`BackdropPlan`).
    var scenery: BackdropPlan.Scenery { BackdropPlan.view(for: self, floor: floorNumber) }

    /// «7 этаж · вид на двор» на языке интерфейса.
    var windowViewLocalized: String {
        let level = floorNumber <= 0 ? "Цоколь".tr : String(format: "%lld этаж".tr, floorNumber)
        return level + " · " + scenery.phrase.tr
    }

    /// «Квартира · 7 этаж · вид на двор» (у дома — «Дом»).
    var subtitleLocalized: String {
        kind.inBuilding ? kind.title.tr + " · " + windowViewLocalized : kind.title.tr
    }

    /// Фраза для промптов интерьера: тип объекта, этаж и что за окном (у моря — море и горы).
    var interiorContextEnglish: String {
        guard kind.inBuilding, let sea = scenery.english else { return windowViewEnglish }
        let height = Int(eyeAboveGround.rounded())
        return "Context: " + promptContextEnglish.replacingOccurrences(of: "This is", with: "this is").replacingOccurrences(of: "These are", with: "these are")
            + " The view through the windows is \(sea), seen from about \(height) m above ground: keep exactly this view and this height as in the render."
            + " Never show a private garden, lawn, fence, terrace or countryside at ground level outside. Do not add a balcony unless it is in the render."
    }
}

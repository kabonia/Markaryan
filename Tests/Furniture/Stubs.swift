// Заглушки SceneKit, UIKit и simd для проверки моделей мебели без устройства (Linux и macOS): run.sh убирает из копий
// файлов их import. Узлы, трансформы и сетки настоящие, картинок и рисования нет.
import Foundation

// MARK: simd

struct simd_float4x4 {
    var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    init(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ c: SIMD4<Float>, _ d: SIMD4<Float>) { columns = (a, b, c, d) }
    static func * (m: simd_float4x4, v: SIMD4<Float>) -> SIMD4<Float> {
        let a = m.columns.0 * v.x, b = m.columns.1 * v.y, c = m.columns.2 * v.z, d = m.columns.3 * v.w
        return a + b + c + d
    }
    static func * (l: simd_float4x4, r: simd_float4x4) -> simd_float4x4 {
        simd_float4x4(l * r.columns.0, l * r.columns.1, l * r.columns.2, l * r.columns.3)
    }
}
let matrix_identity_float4x4 = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))

func simd_dot<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>, _ b: SIMD3<T>) -> T { a.x * b.x + a.y * b.y + a.z * b.z }
func simd_length_squared<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>) -> T { simd_dot(a, a) }
func simd_length<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>) -> T { simd_dot(a, a).squareRoot() }
func simd_distance<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>, _ b: SIMD3<T>) -> T { simd_length(a - b) }
func simd_normalize<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>) -> SIMD3<T> { a / simd_length(a) }
func simd_cross<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>, _ b: SIMD3<T>) -> SIMD3<T> {
    let x: T = a.y * b.z - a.z * b.y, y: T = a.z * b.x - a.x * b.z, z: T = a.x * b.y - a.y * b.x
    return SIMD3<T>(x, y, z)
}
func simd_min<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>, _ b: SIMD3<T>) -> SIMD3<T> { pointwiseMin(a, b) }
func simd_max<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>, _ b: SIMD3<T>) -> SIMD3<T> { pointwiseMax(a, b) }
func simd_abs(_ a: SIMD3<Float>) -> SIMD3<Float> { SIMD3(abs(a.x), abs(a.y), abs(a.z)) }
func simd_dot(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.x + a.y * b.y }
func simd_length(_ a: SIMD2<Float>) -> Float { simd_dot(a, a).squareRoot() }
func simd_distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { simd_length(a - b) }
func simd_normalize(_ a: SIMD2<Float>) -> SIMD2<Float> { a / simd_length(a) }

// MARK: UIKit и CoreGraphics

final class UIColor {
    let r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { r = red; g = green; b = blue; a = alpha }
    convenience init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }
    @discardableResult
    func getRed(_ red: UnsafeMutablePointer<CGFloat>?, green: UnsafeMutablePointer<CGFloat>?, blue: UnsafeMutablePointer<CGFloat>?,
                alpha: UnsafeMutablePointer<CGFloat>?) -> Bool {
        red?.pointee = r; green?.pointee = g; blue?.pointee = b; alpha?.pointee = a
        return true
    }
    @discardableResult
    func getWhite(_ white: UnsafeMutablePointer<CGFloat>?, alpha: UnsafeMutablePointer<CGFloat>?) -> Bool {
        white?.pointee = (r + g + b) / 3; alpha?.pointee = a
        return true
    }
}
/// Картинка: только средний цвет (для пробных снимков).
final class UIImage {
    var mean = SIMD3<Float>(repeating: 0.6)
    init() {}
    init(cgImage: CGImage) { mean = cgImage.mean }
}
typealias CFData = Data
final class CGDataProvider {
    let data: Data
    init?(data: Data) { self.data = data }
}
final class CGColorSpace {
    static let sRGB = "sRGB"
    init?(name: String) {}
    init() {}
}
func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { CGColorSpace() }
enum CGImageAlphaInfo: UInt32 { case noneSkipLast = 5 }
struct CGBitmapInfo { let rawValue: UInt32 }
enum CGColorRenderingIntent { case defaultIntent }
final class CGImage {
    var mean = SIMD3<Float>(repeating: 0)
    init?(width: Int, height: Int, bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: CGBitmapInfo,
          provider: CGDataProvider, decode: UnsafePointer<CGFloat>?, shouldInterpolate: Bool, intent: CGColorRenderingIntent) {
        var sum = SIMD3<Float>(repeating: 0)
        let count = width * height
        for i in 0..<count { sum += SIMD3(Float(provider.data[i * 4]), Float(provider.data[i * 4 + 1]), Float(provider.data[i * 4 + 2])) }
        mean = sum / Float(max(1, count) * 255)
    }
}

// MARK: SceneKit

struct SCNVector3 {
    var x: Float, y: Float, z: Float
    init() { x = 0; y = 0; z = 0 }
    init(_ x: Float, _ y: Float, _ z: Float) { self.x = x; self.y = y; self.z = z }
}
struct SCNVector4 {
    var x: Float, y: Float, z: Float, w: Float
    init(_ x: Float, _ y: Float, _ z: Float, _ w: Float) { self.x = x; self.y = y; self.z = z; self.w = w }
}
/// Матрица повтора картинки: проверкам не нужна.
struct SCNMatrix4 {}
func SCNMatrix4MakeScale(_ x: Float, _ y: Float, _ z: Float) -> SCNMatrix4 { SCNMatrix4() }
func SCNMatrix4MakeRotation(_ a: Float, _ x: Float, _ y: Float, _ z: Float) -> SCNMatrix4 { SCNMatrix4() }
func SCNMatrix4Mult(_ a: SCNMatrix4, _ b: SCNMatrix4) -> SCNMatrix4 { SCNMatrix4() }

enum SCNCullMode { case back, front }
enum SCNWrapMode { case clamp, `repeat` }
enum SCNFilterMode { case none, nearest, linear }
final class SCNMaterialProperty {
    var contents: Any?
    var intensity: CGFloat = 1
    var wrapS = SCNWrapMode.clamp, wrapT = SCNWrapMode.clamp
    var mipFilter = SCNFilterMode.none
    var contentsTransform = SCNMatrix4()
}
final class SCNMaterial {
    enum LightingModel { case physicallyBased, constant }
    var lightingModel = LightingModel.physicallyBased
    let diffuse = SCNMaterialProperty(), normal = SCNMaterialProperty(), roughness = SCNMaterialProperty()
    let metalness = SCNMaterialProperty(), emission = SCNMaterialProperty()
    var transparency: CGFloat = 1
    var isDoubleSided = false
    var cullMode = SCNCullMode.back
    func detachedCopy() -> SCNMaterial {
        let copy = SCNMaterial()
        copy.lightingModel = lightingModel
        copy.transparency = transparency
        copy.isDoubleSided = isDoubleSided
        copy.cullMode = cullMode
        for (from, to) in [(diffuse, copy.diffuse), (normal, copy.normal), (roughness, copy.roughness), (metalness, copy.metalness),
                           (emission, copy.emission)] {
            to.contents = from.contents; to.intensity = from.intensity
        }
        return copy
    }
}

final class SCNGeometrySource {
    enum Semantic { case vertex, normal, texcoord }
    let data: Data, semantic: Semantic, vectorCount: Int, usesFloatComponents: Bool
    let componentsPerVector: Int, bytesPerComponent: Int, dataOffset: Int, dataStride: Int
    init(data: Data, semantic: Semantic, vectorCount: Int, usesFloatComponents: Bool, componentsPerVector: Int, bytesPerComponent: Int,
         dataOffset: Int, dataStride: Int) {
        self.data = data; self.semantic = semantic; self.vectorCount = vectorCount; self.usesFloatComponents = usesFloatComponents
        self.componentsPerVector = componentsPerVector; self.bytesPerComponent = bytesPerComponent
        self.dataOffset = dataOffset; self.dataStride = dataStride
    }
    private convenience init(_ values: [Float], _ semantic: Semantic, _ components: Int) {
        self.init(data: values.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic, vectorCount: values.count / components,
                  usesFloatComponents: true, componentsPerVector: components, bytesPerComponent: 4, dataOffset: 0, dataStride: components * 4)
    }
    convenience init(vertices: [SCNVector3]) { self.init(vertices.flatMap { [$0.x, $0.y, $0.z] }, .vertex, 3) }
    convenience init(normals: [SCNVector3]) { self.init(normals.flatMap { [$0.x, $0.y, $0.z] }, .normal, 3) }
    convenience init(textureCoordinates: [CGPoint]) { self.init(textureCoordinates.flatMap { [Float($0.x), Float($0.y)] }, .texcoord, 2) }
}
enum SCNGeometryPrimitiveType { case triangles, triangleStrip }
final class SCNGeometryElement {
    let data: Data, primitiveType: SCNGeometryPrimitiveType, primitiveCount: Int, bytesPerIndex: Int
    init<T: FixedWidthInteger>(indices: [T], primitiveType: SCNGeometryPrimitiveType) {
        data = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        self.primitiveType = primitiveType
        primitiveCount = indices.count / 3
        bytesPerIndex = MemoryLayout<T>.size
    }
}
final class SCNGeometry {
    let all: [SCNGeometrySource]
    let elements: [SCNGeometryElement]
    var materials: [SCNMaterial] = []
    init(sources: [SCNGeometrySource] = [], elements: [SCNGeometryElement] = []) { all = sources; self.elements = elements }
    func sources(for semantic: SCNGeometrySource.Semantic) -> [SCNGeometrySource] { all.filter { $0.semantic == semantic } }
    func copy() -> Any {
        let made = SCNGeometry(sources: all, elements: elements)
        made.materials = materials
        return made
    }
}
final class SCNLight {
    enum LightType { case omni }
    var type = LightType.omni
    var intensity: CGFloat = 0, attenuationStartDistance: CGFloat = 0, attenuationEndDistance: CGFloat = 0
    var color: Any?
}
final class SCNNode {
    var name: String?
    var geometry: SCNGeometry?
    var light: SCNLight?
    var position = SCNVector3()
    var eulerAngles = SCNVector3()
    /// Ось и угол (радианы); не nil — вместо углов Эйлера.
    var turn: SCNVector4?
    var rotation: SCNVector4 { get { turn ?? SCNVector4(0, 0, 0, 0) } set { turn = newValue } }
    var castsShadow = true
    private(set) var childNodes: [SCNNode] = []
    init(geometry: SCNGeometry? = nil) { self.geometry = geometry }
    func addChildNode(_ child: SCNNode) { childNodes.append(child) }
    /// Поворот SceneKit: вокруг z, затем y, затем x — матрица Rz·Ry·Rx.
    var simdTransform: simd_float4x4 {
        let (sx, cx, sy, cy, sz, cz) = (sin(eulerAngles.x), cos(eulerAngles.x), sin(eulerAngles.y), cos(eulerAngles.y), sin(eulerAngles.z), cos(eulerAngles.z))
        let rx = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, cx, sx, 0), SIMD4(0, -sx, cx, 0), SIMD4(0, 0, 0, 1))
        let ry = simd_float4x4(SIMD4(cy, 0, -sy, 0), SIMD4(0, 1, 0, 0), SIMD4(sy, 0, cy, 0), SIMD4(0, 0, 0, 1))
        let rz = simd_float4x4(SIMD4(cz, sz, 0, 0), SIMD4(-sz, cz, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
        var m = rz * ry * rx
        if let t = turn {
            let c = cos(t.w), s = sin(t.w), k = 1 - c
            m = simd_float4x4(SIMD4(t.x * t.x * k + c, t.x * t.y * k + t.z * s, t.x * t.z * k - t.y * s, 0),
                              SIMD4(t.x * t.y * k - t.z * s, t.y * t.y * k + c, t.y * t.z * k + t.x * s, 0),
                              SIMD4(t.x * t.z * k + t.y * s, t.y * t.z * k - t.x * s, t.z * t.z * k + c, 0), SIMD4(0, 0, 0, 1))
        }
        m.columns.3 = SIMD4(position.x, position.y, position.z, 1)
        return m
    }
    func enumerateHierarchy(_ body: (SCNNode, UnsafeMutablePointer<Bool>) -> Void) {
        var stop = false
        body(self, &stop)
        for child in childNodes { child.enumerateHierarchy(body) }
    }
}

// MARK: Приложение

enum SurfaceArt { static func hex(_ color: UIColor) -> String { "\(color.r) \(color.g) \(color.b)" } }

enum ClearGlass {
    static let tint = UIColor(red: 0.32, green: 0.38, blue: 0.37, alpha: 1)
    static func material(opacity: CGFloat = 0.08, tint: UIColor = ClearGlass.tint, doubleSided: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = tint
        m.transparency = opacity
        m.isDoubleSided = doubleSided
        return m
    }
}
enum Room3DBuilder {
    static func normalMap(size: Int, strength: Double, height: (Int, Int) -> Double) -> UIImage { UIImage() }
    static func glowMaterial(_ intensity: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
        m.emission.contents = UIColor(red: 1, green: 0.88, blue: 0.72, alpha: 1)
        m.emission.intensity = intensity
        return m
    }
}

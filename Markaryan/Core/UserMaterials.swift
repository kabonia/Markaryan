import UIKit

// MARK: - Мои материалы: фото образца (плитка, обои, ламинат, ткань) + размер одного куска и цена.
// Один раз добавили — материал есть в «Отделке» (стены, пол), у мебели, в примерке на фото и в 3D/GLB.
// Ключ материала в концепции — «user-<id>» (DesignFinish.pattern, DesignFurniture.material).

struct UserMaterial: Codable, Identifiable, Hashable {
    enum Use: String, Codable, CaseIterable, Identifiable {
        case wall, floor, furniture
        var id: String { rawValue }
        var title: String {
            switch self {
            case .wall: return "Стены"
            case .floor: return "Пол"
            case .furniture: return "Мебель"
            }
        }
    }

    var id: UUID
    var name: String
    var uses: [Use]
    /// Один кусок (плитка, полоса обоев, доска) или повтор рисунка, см.
    var widthCM: Double
    var heightCM: Double
    /// Цена за м², если знаете (для расчёта сколько стоит).
    var pricePerM2: Double?
    var createdAt = Date()
    /// Краска, а не плитка: считается банками.
    var paint: Bool? = nil
    /// Сколько м² в упаковке и сколько она стоит, если знаете.
    var packM2: Double? = nil
    var packPrice: Double? = nil
    /// Отпечаток снимка: то же фото ещё раз ИИ не узнаёт заново.
    var source: String? = nil
    /// Сколько кусков рядом на картинке: доски сняты одной, а лежат рядами вразбежку. nil — один.
    var columns: Int? = nil
    /// Что выбрали в «Добавить своё» (`OwnKind`); nil — записано раньше: понятно по названию и размеру.
    var kind: String? = nil

    var key: String { "user-\(id.uuidString)" }
    /// Чем кладут и почём: от этого швы, клей и цена работы.
    var finish: OwnFinish { OwnFinish(name: name, widthCM: widthCM, heightCM: heightCM, price: pricePerM2, made: paint == true ? "paint" : kind) }
    /// Один повтор картинки, м.
    var sizeMeters: CGSize { CGSize(width: max(0.02, widthCM * Double(max(columns ?? 1, 1)) / 100), height: max(0.02, heightCM / 100)) }
    var sizeText: String { "\(Self.format(widthCM)) × \(Self.format(heightCM)) " + "см".tr }

    static func format(_ value: Double) -> String {
        // Слишком большое число (опечатка в размере) в Int не помещается — показываем как есть.
        value.isFinite && abs(value) < 1e9 && value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }
}

/// Файлы своих материалов в Application Support/UserMaterials: картинки и список. Читаются из любого потока
/// (3D собирается и в фоне), поэтому без привязки к главному потоку.
enum UserMaterialFiles {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("UserMaterials", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var listURL: URL { folder.appendingPathComponent("materials.json") }
    private static let cache = NSCache<NSString, UIImage>()

    private static let lock = NSLock()
    /// Разобранный список и время файла: спрашивают его на каждую поверхность каждой комнаты.
    nonisolated(unsafe) private static var kept: (changed: Date, list: [UserMaterial])?
    private static let tones = NSCache<NSString, NSString>()

    static func list() -> [UserMaterial] {
        let url = listURL
        guard let changed = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return [] }
        if let kept = lock.withLock({ kept }), kept.changed == changed { return kept.list }
        let list = StoreFiles.list(UserMaterial.self, at: url)
        // Не прочитался (iPhone заблокирован) — пустое не запоминаем.
        if !list.isEmpty { lock.withLock { kept = (changed, list) } }
        return list
    }

    static func save(_ list: [UserMaterial]) {
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: listURL, options: .atomic) }
    }

    static func imageURL(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).jpg") }

    /// «user-<id>» → id; другие ключи (дуб, плитка из каталога) — nil.
    static func uuid(_ key: String?) -> UUID? {
        guard let key, key.hasPrefix("user-") else { return nil }
        return UUID(uuidString: String(key.dropFirst(5)))
    }

    static func material(_ key: String?) -> UserMaterial? {
        guard let id = uuid(key) else { return nil }
        return list().first { $0.id == id }
    }

    static func image(_ key: String?) -> UIImage? {
        guard let key, let id = uuid(key) else { return nil }
        if let cached = cache.object(forKey: key as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: imageURL(id).path) else { return nil }
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    /// Картинку заменили: прежнюю из памяти убрать.
    static func forget(_ key: String) {
        cache.removeObject(forKey: key as NSString)
        tones.removeObject(forKey: key as NSString)
    }

    /// Метры на один повтор (для примерки пола на фото).
    static func span(_ key: String?) -> Float? {
        material(key).map { Float(max($0.sizeMeters.width, $0.sizeMeters.height)) }
    }

    /// Повтор, доложенный до квадрата: примерка на фото кладёт пол квадратами, и узкая доска в нём не растягивается.
    static func squared(_ key: String?) -> UIImage? {
        guard let image = image(key), let size = material(key)?.sizeMeters else { return nil }
        let side = max(size.width, size.height), across = max(1, (side / size.width).rounded()), down = max(1, (side / size.height).rounded())
        // Прежние свои материалы — квадратный снимок: их кладём как раньше.
        guard across > 1 || down > 1, abs(image.size.width / image.size.height - size.width / size.height) < 0.1 else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 1024), format: format).image { _ in
            let piece = CGSize(width: 1024 / across, height: 1024 / down)
            for x in 0..<Int(across) { for y in 0..<Int(down) { image.draw(in: CGRect(origin: CGPoint(x: Double(x) * piece.width, y: Double(y) * piece.height), size: piece)) } }
        }
    }

    /// Средний цвет образца (#RRGGBB): им пол и стены красятся там, где картинка не нужна (план, чертежи).
    static func averageHex(_ key: String?) -> String {
        guard let key else { return "#B8A890" }
        if let ready = tones.object(forKey: key as NSString) { return ready as String }
        guard let cg = image(key)?.cgImage else { return "#B8A890" }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixel.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return "#B8A890" }
        let hex = String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
        tones.setObject(hex as NSString, forKey: key as NSString)
        return hex
    }
}

/// Список для экранов: обновляется сразу после добавления или удаления.
@MainActor final class UserMaterialStore: ObservableObject {
    static let shared = UserMaterialStore()
    @Published private(set) var items: [UserMaterial] = UserMaterialFiles.list()

    func items(for use: UserMaterial.Use) -> [UserMaterial] { items.filter { $0.uses.contains(use) } }

    /// `whole` — картинка уже вырезана по размеру куска («Добавить своё»): второй раз не режем.
    @discardableResult
    func add(image: UIImage, name: String, uses: [UserMaterial.Use], width: Double, height: Double, price: Double?, whole: Bool = false) -> UserMaterial? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let material = UserMaterial(id: UUID(), name: clean.isEmpty ? "Мой материал".tr : clean, uses: uses.isEmpty ? [.wall, .floor] : uses,
                                    widthCM: min(10_000, max(1, width)), heightCM: min(10_000, max(1, height)), pricePerM2: price.flatMap { $0 > 0 ? min($0, 9_999_999) : nil })
        guard let data = (whole ? image : Self.prepare(image))?.jpegData(compressionQuality: 0.88),
              (try? data.write(to: UserMaterialFiles.imageURL(material.id), options: .atomic)) != nil else { return nil }
        items.insert(material, at: 0)
        UserMaterialFiles.save(items)
        return material
    }

    /// Исправить название, размер, цену; `image` — новое фото образца.
    func update(_ material: UserMaterial, image: UIImage? = nil, whole: Bool = false) {
        guard let index = items.firstIndex(where: { $0.id == material.id }) else { return }
        if let image, let data = (whole ? image : Self.prepare(image))?.jpegData(compressionQuality: 0.88) {
            try? data.write(to: UserMaterialFiles.imageURL(material.id), options: .atomic)
            UserMaterialFiles.forget(material.key)
        }
        items[index] = material
        UserMaterialFiles.save(items)
    }

    func found(_ source: String) -> UserMaterial? { items.first { $0.source == source } }

    /// Вернуть удалённое («Отменить»): запись и её картинку.
    func restore(_ material: UserMaterial, image: Data, at index: Int) {
        try? image.write(to: UserMaterialFiles.imageURL(material.id), options: .atomic)
        items.insert(material, at: min(max(0, index), items.count))
        UserMaterialFiles.save(items)
    }

    /// Фото стен из прежнего отдельного хранилища (WallMaterials): список там жил, пока открыт экран, а снимок остался.
    /// Переносим его сюда — человек впишет название и размер.
    func adoptWallPhotos() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WallMaterials", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil), !files.isEmpty else { return }
        for file in files where file.pathExtension == "jpg" {
            // Снимок не открылся или на новый нет места — прежний остаётся, перенесём в следующий раз.
            guard let image = UIImage(contentsOfFile: file.path),
                  add(image: image, name: "", uses: [.wall], width: 30, height: 30, price: nil) != nil else { continue }
            try? FileManager.default.removeItem(at: file)
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? FileManager.default.removeItem(at: folder) }
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: UserMaterialFiles.imageURL(id))
        items.removeAll { $0.id == id }
        UserMaterialFiles.save(items)
    }

    /// Квадрат из середины кадра, до 1024 точек, «как видно на экране» (поворот EXIF — в пикселях).
    static func prepare(_ image: UIImage) -> UIImage? {
        let side = min(image.size.width, image.size.height)
        guard side > 8 else { return nil }
        let out = min(1024, side * image.scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format).image { _ in
            let scale = out / side
            image.draw(in: CGRect(x: -(image.size.width - side) / 2 * scale, y: -(image.size.height - side) / 2 * scale,
                                  width: image.size.width * scale, height: image.size.height * scale))
        }
    }
}

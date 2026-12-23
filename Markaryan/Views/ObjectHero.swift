import SwiftUI
import SceneKit
import ImageIO

// Картинка объекта — только то, что человек реально сделал: рендер, иначе снимок 3D‑модели его плана.
// Пример «Дом в соснах» для своего объекта не показывается никогда.

@MainActor enum ObjectVisuals {
    /// Самый свежий рендер объекта: картинка, сохранённая в объект, → кадры готовых презентаций комнат →
    /// «вид комнаты» (примерка отделки). `object == nil` — только по комнатам.
    /// Файлы читаются и уменьшаются вне главного потока (ImageIO) и кэшируются по времени изменения файла.
    static func latestRender(object: UUID?, plans: [FloorPlan]) async -> UIImage? {
        let candidates = renderCandidates(object: object, plans: plans)
        guard !candidates.isEmpty else { return nil }
        return await Task.detached(priority: .userInitiated) { RenderThumbnails.first(of: candidates) }.value
    }

    /// Пути к кандидатам по порядку важности. Папки — те же, что у ObjectPictures и RoomLookStore.
    private static func renderCandidates(object: UUID?, plans: [FloorPlan]) -> [URL] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        var urls: [URL] = []
        if let object, let support {
            let pictures = support.appendingPathComponent("ObjectPictures", isDirectory: true)
            for link in ObjectLinks.shared.items(in: object, kind: .picture).reversed() {
                urls.append(pictures.appendingPathComponent("\(link.itemID).jpg"))
            }
        }
        let sorted = plans.sorted { ($0.editedAt ?? $0.createdAt) > ($1.editedAt ?? $1.createdAt) }
        // Готовые презентации: самая новая.
        let saved = sorted.flatMap { plan in plan.proposals.compactMap(\.presentation) }
            .sorted { $0.createdAt > $1.createdAt }
        if !saved.isEmpty, let folder = try? AppStore.presentationsFolder() {
            for record in saved {
                for picture in record.pictures {
                    urls.append(folder.appendingPathComponent(record.folder, isDirectory: true).appendingPathComponent(picture.file))
                }
            }
        }
        if let support {
            let looks = support.appendingPathComponent("RoomLooks", isDirectory: true)
            for plan in sorted { urls.append(looks.appendingPathComponent("\(plan.id.uuidString).jpg")) }
        }
        return urls
    }

    /// Чертёж плана для героя: план в верхней части листа, низ свободен под заголовок и цифры.
    static func planDrawing(_ plan: FloorPlan, size: CGSize = CGSize(width: 360, height: 340)) -> UIImage? {
        let paper = Theme.paper
        let content = ZStack {
            paper
            FloorPlanCanvas(plan: plan, proposal: plan.proposals.last, showDimensions: false, compact: true)
                .padding(.top, 58).padding(.bottom, 128).padding(.horizontal, 26)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.uiImage
    }
}

/// Уменьшенные копии рендеров для героя: ImageIO читает JPEG сразу в нужном размере (без полного декода),
/// NSCache держит готовые по «путь + время изменения» — пересохранённый рендер подхватится сам.
enum RenderThumbnails {
    /// Длинная сторона: хватает на героя во всю ширину экрана при 3×.
    static let maxPixel = 1400

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    /// Первая картинка, которая есть на диске и читается.
    static func first(of urls: [URL]) -> UIImage? {
        for url in urls {
            if let image = thumbnail(url) { return image }
        }
        return nil
    }

    static func thumbnail(_ url: URL) -> UIImage? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let stamp = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(stamp)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: key, cost: cg.width * cg.height * 4)
        return image
    }
}

/// 3D‑снимок модели комнаты для героя (SceneKit, вне экрана, 3/4 сверху на светлом фоне).
/// Кэш на диске по комнате и времени её правки — повторно не рисуется.
enum ObjectModelSnapshot {
    private static var folder: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let url = base.appendingPathComponent("ObjectHeroModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Ключ кэша — как комната выглядит сейчас: выбрали другой дизайн или переставили мебель — новый снимок.
    static func key(_ plan: FloorPlan) -> String { plan.lookStamp }

    private static func url(_ plan: FloorPlan) -> URL? { folder?.appendingPathComponent(key(plan) + ".jpg") }

    static func cached(_ plan: FloorPlan) -> UIImage? {
        guard let url = url(plan) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// Рисует и кладёт в кэш (старые снимки этой комнаты удаляются). Звать не с главного потока.
    static func make(_ plan: FloorPlan) -> UIImage? {
        if let hit = cached(plan) { return hit }
        guard plan.bounds.maxX - plan.bounds.minX > 0.3, plan.bounds.maxY - plan.bounds.minY > 0.3 else { return nil }
        guard let image = Room3DBuilder.snapshot(plan: plan, proposal: plan.chosenProposal, mode: .top,
                                                 size: CGSize(width: 1100, height: 1100)) else { return nil }
        if let folder, let url = url(plan), let data = image.jpegData(compressionQuality: 0.86) {
            let prefix = plan.id.uuidString
            let old = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in old where name.hasPrefix(prefix) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            try? data.write(to: url, options: .atomic)
        }
        return image
    }
}

import SwiftUI
import SceneKit
import ImageIO

// Герой объекта — только то, что человек реально сделал: рендер → 3D‑модель его плана → чертёж плана →
// пустое состояние с быстрым стартом. Пример «Дом в соснах» для своего объекта не показывается никогда.

/// Что сейчас на герое объекта.
enum ObjectHeroKind: Equatable {
    case render, model, plan, empty

    /// Метка на фото: по факту.
    var tag: String {
        switch self {
        case .render: return "Рендер"
        case .model: return "3D‑модель"
        case .plan: return "План"
        case .empty: return "Новый объект"
        }
    }
}

/// Картинка героя и что это.
struct ObjectHeroVisual {
    var image: UIImage?
    var kind: ObjectHeroKind
}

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
        let paper = Color(red: 0.984, green: 0.984, blue: 0.988)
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

    /// Ключ кэша: комната + время правки + число концепций и мебели последней (переставили мебель — новый снимок).
    static func key(_ plan: FloorPlan) -> String {
        let stamp = Int((plan.editedAt ?? plan.createdAt).timeIntervalSince1970)
        let furniture = plan.proposals.last?.furniture.count ?? 0
        return "\(plan.id.uuidString)-\(stamp)-\(plan.proposals.count)-\(furniture)"
    }

    private static func url(_ plan: FloorPlan) -> URL? { folder?.appendingPathComponent(key(plan) + ".jpg") }

    static func cached(_ plan: FloorPlan) -> UIImage? {
        guard let url = url(plan) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// Рисует и кладёт в кэш (старые снимки этой комнаты удаляются). Звать не с главного потока.
    static func make(_ plan: FloorPlan) -> UIImage? {
        if let hit = cached(plan) { return hit }
        guard plan.bounds.maxX - plan.bounds.minX > 0.3, plan.bounds.maxY - plan.bounds.minY > 0.3 else { return nil }
        guard let image = Room3DBuilder.snapshot(plan: plan, proposal: plan.proposals.last, mode: .top,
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

// MARK: - Пустой объект

/// Герой нового объекта: ещё нечего показать — светлая карточка с иллюстрацией и быстрым стартом.
struct ObjectHeroEmptyCard: View {
    @EnvironmentObject private var store: AppStore
    let title: String
    var subtitle: String? = nil
    var onScan: () -> Void
    var onDraw: () -> Void
    var onTemplate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            illustration
                .frame(height: 168)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topLeading) { StatusTag(ObjectHeroKind.empty.tag, kind: .accent, icon: "sparkles").padding(14) }
                .overlay(alignment: .topTrailing) { if store.inObject { ObjectKindBadge(kind: store.objectKind).padding(14) } }
            VStack(alignment: .leading, spacing: 6) {
                Text(title.tr).font(.title2.weight(.heavy)).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(2)
                if let subtitle { Text(subtitle.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.captionInk).lineLimit(1) }
                TileCaption(store.objectKind.inBuilding ? "здесь появится ваша 3D‑модель с видом из окна, а после рендера — фото будущего интерьера"
                                : "здесь появится ваша 3D‑модель, а после рендера — фото будущего интерьера",
                            lead: store.objectKind.hasExterior ? "Отсканируйте комнату, дом или нарисуйте план" : "Отсканируйте комнату или нарисуйте план",
                            tint: Theme.accent, style: .card, lines: 3)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 18).padding(.top, 14)
            HStack(spacing: 8) {
                quick("Скан", icon: "viewfinder", palette: .blue, action: onScan)
                quick("Нарисовать", icon: "pencil.and.ruler", palette: .orange, action: onDraw)
                quick("Шаблон", icon: "square.grid.2x2.fill", palette: .green, action: onTemplate)
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: Theme.Radius.hero, raised: true)
    }

    /// Светлая «чертёжная» сцена: сетка, контур комнаты пунктиром и объёмный куб будущей модели.
    private var illustration: some View {
        ZStack {
            LinearGradient(colors: [Theme.accentTint, Theme.panel], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                var grid = Path()
                var x: CGFloat = 0
                while x <= size.width { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)); x += 22 }
                var y: CGFloat = 0
                while y <= size.height { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)); y += 22 }
                context.stroke(grid, with: .color(Theme.accent.opacity(0.08)), lineWidth: 0.6)
                let room = CGRect(x: size.width / 2 - 92, y: size.height / 2 - 52, width: 184, height: 112)
                context.stroke(Path(roundedRect: room, cornerRadius: 6), with: .color(Theme.accent.opacity(0.45)),
                               style: StrokeStyle(lineWidth: 1.6, dash: [6, 5]))
            }
            HStack(spacing: 18) {
                GradientIconTile("viewfinder", palette: .blue, size: 38).rotationEffect(.degrees(-8)).offset(y: 18)
                GradientIconTile("cube.transparent.fill", palette: .green, size: 62)
                GradientIconTile("pencil.and.ruler", palette: .orange, size: 38).rotationEffect(.degrees(8)).offset(y: 18)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.hero, topTrailingRadius: Theme.Radius.hero, style: .continuous))
        .accessibilityHidden(true)
    }

    private func quick(_ title: String, icon: String, palette: IconPalette, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                GradientIconTile(icon, palette: palette, size: 34)
                Text(title.tr).font(.caption.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
    }
}

#if DEBUG
/// Кадры героя объекта: «model» — объект с планом без рендера, «empty» — новый пустой объект.
struct ProjectHeroDemoRoute: View {
    @EnvironmentObject private var store: AppStore
    let state: String
    @State private var ready = false

    var body: some View {
        Group { if ready { NavigationStack { ProjectsTabView() } } else { Color.clear } }
            .onAppear {
                guard !ready else { return }
                store.createProject(name: state == "empty" ? "Новый объект" : "Квартира на Лесной", address: "")
                if state != "empty", var room = DemoContent.apartment().rooms.first {
                    room.id = UUID()
                    room.proposals = room.proposals.map { proposal in
                        var copy = proposal
                        copy.presentation = nil
                        return copy
                    }
                    store.floorPlans.append(room)
                }
                ready = true
            }
    }
}
#endif

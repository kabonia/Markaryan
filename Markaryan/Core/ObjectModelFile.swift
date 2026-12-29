import ModelIO
import SceneKit
import SceneKit.ModelIO

/// 3D‑модель одним файлом: комната, этаж или весь объект с мебелью и отделкой — для iPhone (USDZ), программ (GLB, OBJ) и
/// 3D‑печати (STL). Вид — как в 3D‑студии: стены в разрезе, без потолка. Где стоит каждая комната — `ModelLayout`.
enum ObjectModelFile {
    enum Failure: LocalizedError {
        case empty, format(String)

        var errorDescription: String? {
            switch self {
            case .empty: return "Не удалось собрать 3D‑модель. Попробуйте ещё раз.".tr
            case .format(let name): return String(format: "Формат %@ на этом iPhone недоступен — отправьте USDZ.".tr, name)
            }
        }
    }

    /// Комнаты на своих местах; камеры и свет отдельных сцен в файл не идут.
    static func scene(_ plans: [FloorPlan]) -> SCNScene {
        let scene = SCNScene()
        for (index, piece) in ModelLayout.pieces(plans).enumerated() {
            let built = Room3DBuilder.scene(plan: piece.plan, proposal: piece.plan.proposals.last, mode: .top, body: piece.walls)
            let group = SCNNode()
            group.name = "room-\(index)"
            group.position = SCNVector3(0, Float(piece.bottom), 0)
            for child in built.rootNode.childNodes where child.camera == nil && child.light == nil {
                child.removeFromParentNode()
                group.addChildNode(child)
            }
            scene.rootNode.addChildNode(group)
        }
        return scene
    }

    /// Файл модели вне главного потока. `format` — `.model` (USDZ), `.glb`, `.obj` или `.stl`; закрыли лист — сборка
    /// останавливается между комнатой и записью.
    static func write(_ plans: [FloorPlan], name: String, format: SendFormat) async throws -> URL {
        let input = HouseBuildBox(value: plans)
        return try await SendRunner.background {
            guard !input.value.isEmpty else { throw Failure.empty }
            let model = scene(input.value)
            try Task.checkCancellation()
            return try file(model, name: name, format: format)
        }
    }

    static func file(_ model: SCNScene, name: String, format: SendFormat) throws -> URL {
        let ext = format == .model ? "usdz" : format.rawValue
        let url = ExportFiles.url(DrawingFileName.clean(name) + "." + ext)
        switch format {
        case .model:
            guard model.write(to: url, options: nil, delegate: nil, progressHandler: nil) else { throw Failure.empty }
        case .glb:
            try GLBExport.data(scene: model).write(to: url, options: .atomic)
        default:
            guard MDLAsset.canExportFileExtension(ext) else { throw Failure.format(ext.uppercased()) }
            try MDLAsset(scnScene: model).export(to: url)
        }
        return url
    }
}

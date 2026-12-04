import SwiftUI
import SceneKit

/// Выбранная 3D‑модель, ещё не в библиотеке: главный файл во временной папке.
struct ModelImportDraft: Identifiable {
    let id = UUID()
    let url: URL
}

/// Сцена предпросмотра: светлый пол, модель и человек 1,75 м рядом — сразу видно, верны ли единицы файла.
final class ModelImportStage {
    let scene = SCNScene()
    let camera = SCNNode()
    private let holder = SCNNode()
    private let person: SCNNode

    init() {
        scene.background.contents = UIColor(white: 0.93, alpha: 1)
        let floor = SCNFloor()
        floor.reflectivity = 0
        floor.firstMaterial?.diffuse.contents = UIColor(white: 0.86, alpha: 1)
        scene.rootNode.addChildNode(SCNNode(geometry: floor))
        let body = SCNCapsule(capRadius: 0.18, height: 1.75)
        body.firstMaterial?.diffuse.contents = UIColor(red: 0.86, green: 0.64, blue: 0.32, alpha: 1)
        body.firstMaterial?.transparency = 0.45
        person = SCNNode(geometry: body)
        person.position = SCNVector3(0.8, 0.875, 0)
        scene.rootNode.addChildNode(person)
        scene.rootNode.addChildNode(holder)
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 40
        camera.camera?.zNear = 0.01
        scene.rootNode.addChildNode(camera)
    }

    func show(_ model: SCNNode, size: SIMD3<Float>) {
        holder.childNodes.forEach { $0.removeFromParentNode() }
        holder.addChildNode(model)
        person.simdPosition = SIMD3<Float>(size.x / 2 + 0.45, 0.875, 0)
        let tall = max(size.y, 1.75)
        let radius = max(0.8, simd_length(SIMD3<Float>(size.x + 0.9, tall, size.z)) * 0.5)
        let target = SIMD3<Float>(0.22, tall / 2, 0)
        camera.simdPosition = target + simd_normalize(SIMD3<Float>(0.5, 0.32, 1)) * (radius / sinf(20 * .pi / 180))
        camera.simdLook(at: target)
        camera.camera?.zFar = Double(radius * 40)
    }
}

/// «Модель из файла»: модель крутится пальцем рядом с человеком, единицы файла, «Поставить ровно», «Передом ко мне»,
/// где стоит (пол, стена, потолок, ковёр) — и в комнату в реальном размере. Модель остаётся в «Моих 3D‑моделях».
struct ModelImportSheet: View {
    let url: URL
    var onPlace: (ImportedModels.Meta) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var source: SCNScene?
    @State private var failure: String?
    @State private var name: String
    @State private var unit = 1.0
    @State private var tilt = 0
    @State private var turn = 0
    @State private var mount: ImportedModels.Mount = .floor
    @State private var size = SIMD3<Float>(repeating: 0)
    @State private var current: SCNNode?
    @State private var stage = ModelImportStage()
    @State private var saving = false

    static let units: [(Double, String)] = [(1, "м"), (0.01, "см"), (0.001, "мм"), (0.0254, "дюймы")]

    init(url: URL, onPlace: @escaping (ImportedModels.Meta) -> Void) {
        self.url = url
        self.onPlace = onPlace
        _name = State(initialValue: url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " "))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    SceneView(scene: stage.scene, pointOfView: stage.camera, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                    if source == nil && failure == nil { ProgressView().controlSize(.large).tint(Theme.paperInk) }
                    if let failure {
                        Text(failure.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                            .padding(16).background(Theme.panel.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(20)
                    }
                }
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                if source != nil {
                    Text(dimensions).font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
                    Text("Рядом — человек 1,75 м. Модель крошечная или огромная — поменяйте единицы файла; лежит на боку — «Поставить ровно».")
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    TextField("Название", text: $name).textFieldStyle(.roundedBorder)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Единицы файла").font(.subheadline.weight(.semibold))
                        Picker("Единицы файла", selection: $unit) {
                            ForEach(Self.units, id: \.0) { Text($0.1.tr).tag($0.0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    HStack(spacing: 8) {
                        Button { tilt = (tilt + 1) % 4; rebuild() } label: { SecondaryActionLabel(title: "Поставить ровно", icon: "rotate.3d") }
                            .buttonStyle(PremiumPressStyle())
                        Button { turn = (turn + 1) % 4; rebuild() } label: { SecondaryActionLabel(title: "Передом ко мне", icon: "arrow.triangle.2.circlepath") }
                            .buttonStyle(PremiumPressStyle())
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Где стоит").font(.subheadline.weight(.semibold))
                        Picker("Где стоит", selection: $mount) {
                            ForEach(ImportedModels.Mount.allCases) { Text($0.title.tr).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    PrimaryButton(title: "Поставить в комнату", icon: "plus.circle") { save() }
                        .disabled(saving)
                    Text("Модель сохранится в «Моих 3D‑моделях» — её можно ставить в любую комнату. В 3D, на плане, в рендере и на прогулке — она сама, в реальном размере.")
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Модель из файла").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        .onChange(of: unit) { _, _ in rebuild() }
        .task { await load() }
    }

    private var dimensions: String {
        func metres(_ value: Float) -> String { String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") }
        return String(format: "Ш × Г × В: %@ × %@ × %@ м".tr, metres(size.x), metres(size.z), metres(size.y))
    }

    private func load() async {
        guard source == nil else { return }
        let file = url
        do {
            let scene = try await Task.detached(priority: .userInitiated) { try ImportedModels.load(file) }.value
            let guess = ImportedModels.guess(scene, ext: file.pathExtension.lowercased())
            source = scene
            tilt = guess.tilt
            unit = guess.unit
            rebuild()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func rebuild() {
        guard let source else { return }
        let made = ImportedModels.normalized(source, unit: unit, tilt: tilt, turn: turn)
        current = made.node
        size = made.size
        stage.show(made.node, size: made.size)
    }

    private func save() {
        guard let current, !saving else { return }
        saving = true
        defer { saving = false }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let meta = try ImportedModels.store(from: url, name: title.isEmpty ? "Модель".tr : title, unit: unit, tilt: tilt, turn: turn,
                                                mount: mount, preview: current, size: size)
            Haptics.success()
            onPlace(meta)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

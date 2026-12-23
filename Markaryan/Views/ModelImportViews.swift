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
        scene.background.contents = UIColor(Theme.background)
        let floor = SCNFloor()
        floor.reflectivity = 0
        floor.firstMaterial?.diffuse.contents = UIColor(Theme.panelRaised)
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
    /// Куда ставим: от этого — слова на кнопке.
    enum Use {
        case room, yard, library
        var button: String {
            switch self {
            case .room: return "Поставить в комнату"
            case .yard: return "Поставить на участок"
            case .library: return "Сохранить модель"
            }
        }
        var icon: String { self == .library ? "checkmark" : "plus" }
    }

    let url: URL
    var use = Use.room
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

    /// Где стоит модель — одной строкой (русский ключ).
    static func mountNote(_ mount: ImportedModels.Mount) -> String {
        switch mount {
        case .floor: return "Стоит на полу, как мебель"
        case .wall: return "Висит на стене: бра, полка, картина"
        case .ceiling: return "Висит под потолком, как люстра"
        case .flat: return "Лежит плоско на полу, мебель встаёт сверху"
        }
    }

    init(url: URL, use: Use = .room, onPlace: @escaping (ImportedModels.Meta) -> Void) {
        self.url = url
        self.use = use
        self.onPlace = onPlace
        _name = State(initialValue: url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " "))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    SceneView(scene: stage.scene, pointOfView: stage.camera, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                    if source == nil && failure == nil { ProgressView().controlSize(.large) }
                    if let failure {
                        VStack(spacing: 10) {
                            GradientIconTile("exclamationmark.triangle.fill", palette: .amber, size: 48)
                            Text(failure.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                        }
                        .padding(18).glassCard(radius: 22).padding(20)
                    }
                    if source != nil {
                        VStack {
                            Spacer()
                            HStack {
                                Label(dimensions, systemImage: "ruler").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                                    .contentTransition(.numericText())
                                    .padding(.horizontal, 12).padding(.vertical, 8).glassSurface(in: MaketPlate())
                                Spacer()
                            }
                        }
                        .padding(12).allowsHitTesting(false)
                    }
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 14)
                if source != nil {
                    Text("Рядом — человек 1,75 м. Модель крошечная или огромная — поменяйте «В чём размеры в файле»; лежит на боку — «Поставить ровно».")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Название").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        TextField("Название", text: $name).font(.body).foregroundStyle(Theme.ink).padding(14).fieldSurface(14)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("В чём размеры в файле").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                        PillSegmented(selection: $unit, segments: Self.units.map { PillSegment($0.1, value: $0.0) }, style: .neutral)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Button { tilt = (tilt + 1) % 4; rebuild() } label: { SecondaryActionLabel(title: "Поставить ровно", icon: "rotate.3d") }
                                .buttonStyle(PremiumPressStyle())
                            Button { turn = (turn + 1) % 4; rebuild() } label: { SecondaryActionLabel(title: "Передом ко мне", icon: "arrow.triangle.2.circlepath") }
                                .buttonStyle(PremiumPressStyle())
                        }
                        Text("Каждое нажатие поворачивает на четверть оборота").font(.subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Где стоит").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                        PillSegmented(selection: $mount, segments: ImportedModels.Mount.allCases.map { PillSegment($0.title, value: $0) }, style: .neutral)
                        // Чем места отличаются — меняется вместе с выбором.
                        Text(Self.mountNote(mount).tr).font(.subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .animation(nil, value: mount)
                    }
                    Text("Модель сохранится в «Моих 3D‑моделях» (экран «Предмет в 3D») — её можно ставить в любую комнату и на участок.")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .readableWidth(620)
        }
        .scrollIndicators(.hidden)
        .modifier(HousePinned(bar: source == nil ? nil : AnyView(PrimaryButton(title: use.button, icon: use.icon) { save() }.disabled(saving))))
        .screenBackground()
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
            let scene = try await Task.detached(priority: .userInitiated) { () throws -> SCNScene in
                let loaded = try ImportedModels.load(file)
                // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда модель уже рисуется.
                SCNTransaction.flush()
                return loaded
            }.value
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

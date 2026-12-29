import SwiftUI
import SceneKit

// MARK: - Просмотр снимков 360°: сфера изнутри, вращайте пальцем, щипок — ближе/дальше.

struct PanoramaSphereView: UIViewRepresentable {
    let image: UIImage

    final class Coordinator: NSObject {
        let camera = SCNNode()
        var yaw: Float = 0, pitch: Float = 0
        var startYaw: Float = 0, startPitch: Float = 0, startFov: CGFloat = 75

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            if g.state == .began { startYaw = yaw; startPitch = pitch }
            let t = g.translation(in: view)
            let fov = Float(camera.camera?.fieldOfView ?? 75) * .pi / 180
            yaw = startYaw + Float(t.x) / Float(view.bounds.height) * fov
            pitch = max(-1.45, min(1.45, startPitch + Float(t.y) / Float(view.bounds.height) * fov))
            camera.eulerAngles = SCNVector3(pitch, yaw, 0)
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            guard let cam = camera.camera else { return }
            if g.state == .began { startFov = cam.fieldOfView }
            cam.fieldOfView = max(35, min(100, startFov / g.scale))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = SCNScene()
        let sphere = SCNSphere(radius: 10)
        sphere.segmentCount = 96
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.diffuse.wrapS = .repeat
        // Изнутри сферы картинка зеркальна — разворачиваем по горизонтали.
        material.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(-1, 1, 1), SCNMatrix4MakeTranslation(1, 0, 0))
        material.cullMode = .front
        material.lightingModel = .constant
        sphere.firstMaterial = material
        scene.rootNode.addChildNode(SCNNode(geometry: sphere))
        let camera = SCNCamera()
        camera.fieldOfView = 75
        camera.zNear = 0.1
        camera.zFar = 50
        context.coordinator.camera.camera = camera
        scene.rootNode.addChildNode(context.coordinator.camera)
        view.scene = scene
        view.pointOfView = context.coordinator.camera
        view.backgroundColor = .black
        view.addGestureRecognizer(UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinch(_:))))
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}

/// Панорама, снятая в прежних версиях: посмотреть, отправить, удалить. Новых приложение не снимает.
struct PanoramaScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let item: PanoramaItem
    var onDelete: () -> Void = {}
    @State private var share: SharedFile?

    var body: some View {
        ZStack {
            Theme.scene.ignoresSafeArea()
            if let image = UIImage(contentsOfFile: PanoramaStore.image(item.id).path) {
                PanoramaSphereView(image: image).ignoresSafeArea()
            } else {
                Text("Файла панорамы нет на этом iPhone.").font(.headline).foregroundStyle(Theme.onScene)
            }
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Text(item.title.tr).font(.headline).foregroundStyle(Theme.onScene).lineLimit(1)
                        .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.darkGlass, in: MaketPlate())
                    Spacer(minLength: 0)
                    icon("trash", "Удалить") {
                        dismiss()
                        UndoCenter.shared.delete(.panorama(item.id), title: item.title.tr, store: store) { onDelete() }
                    }
                    icon("xmark", "Закрыть") { dismiss() }
                }
                .padding(.top, 8)
                Spacer()
                Text("Ведите пальцем — смотреть вокруг, щипок — ближе").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 10).background(Theme.darkGlass, in: MaketPlate())
                HStack(spacing: 10) {
                    Button { Haptics.tap(); share = SharedFile(url: named()) } label: { MaketButtonFace(title: "Отправить", icon: "square.and.arrow.up") }
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .padding(.bottom, 16)
            }
            .padding(.horizontal, 16)
        }
        .statusBarHidden()
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol).font(.headline).foregroundStyle(Theme.onScene).frame(width: 44, height: 44).background(Theme.darkGlass, in: MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text(label.tr))
    }

    /// Копия с понятным именем; в файле — пометка 360°, соцсети покажут её сферой.
    private func named() -> URL {
        let safe = item.title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) 360.jpg")
        try? FileManager.default.removeItem(at: url)
        return (try? FileManager.default.copyItem(at: PanoramaStore.image(item.id), to: url)).map { url } ?? PanoramaStore.image(item.id)
    }
}

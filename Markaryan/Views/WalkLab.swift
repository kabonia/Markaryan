#if DEBUG
import SceneKit
import SwiftUI

/// Пробы вида прогулки: дом и квартира, комнаты днём и вечером. Снимки — в Documents/lab, в конце — файл done.
/// PLACES: «3;3e;3p;w0;w0e;o» — комната, «e» вечер, «p» прежний ровный свет, «w» — у окна, «o» — на улице.
struct WalkLabRoute: View {
    let what: String

    var body: some View { Color.black.ignoresSafeArea().task { await Self.run(what) } }

    private static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("lab", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func tune(_ line: String) {
        for pair in line.split(separator: ",") {
            let parts = pair.split(separator: "=")
            guard parts.count == 2, let v = Double(parts[1]) else { continue }
            switch parts[0] {
            case "outdoors": StudioTune.outdoors = v
            case "sun": StudioTune.sun = v
            case "view": StudioTune.view = v
            case "exposure": StudioTune.exposure = v
            case "ambient": StudioTune.ambient = v
            case "shine": StudioTune.shine = v
            case "white": StudioTune.white = v
            case "bloom": StudioTune.bloom = v
            case "area": StudioTune.area = v
            case "beam": StudioTune.beam = v
            case "lamp": StudioTune.lamp = v
            case "ceiling": StudioTune.ceiling = v
            case "dusk": StudioTune.dusk = v
            case "duskSky": StudioTune.duskSky = v
            case "duskWhite": StudioTune.duskWhite = v
            case "porch": StudioTune.porch = v
            case "window": StudioTune.window = v
            case "ceilingEvening": StudioTune.ceilingEvening = v
            default: break
            }
        }
    }

    /// Что именно замедляет первый кадр: меняем по одному.
    @MainActor private static func trials(_ stage: WalkthroughStage, _ renderer: SCNRenderer) -> String {
        var log = ""
        func frames(_ name: String) {
            log += "  \(name):"
            for _ in 0..<3 {
                let one = CACurrentMediaTime()
                _ = renderer.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 390, height: 750), antialiasingMode: .multisampling4X)
                log += " \(Int((CACurrentMediaTime() - one) * 1000))"
            }
            log += "\n"
        }
        func shown(_ node: SCNNode) -> Bool { sequence(first: node, next: { $0.parent }).allSatisfy { !$0.isHidden } }
        let root = stage.scene.rootNode
        frames("после смены света")
        frames("без перемен")
        if let image = stage.scene.lightingEnvironment.contents as? UIImage, let cg = image.cgImage {
            stage.scene.lightingEnvironment.contents = UIImage(cgImage: cg)
            frames("другое окружение")
        }
        let spots = root.childNodes(passingTest: { node, _ in node.light?.type == .spot && node.light?.castsShadow == true }).filter(shown)
        for spot in spots { spot.position.x += 0.4 }
        frames("лампы с тенями сдвинуты (\(spots.count))")
        for spot in spots { spot.light = spot.light?.copy() as? SCNLight }
        frames("лампы с тенями новые")
        if let floor = root.childNodes(passingTest: { node, _ in node.geometry is SCNFloor }).first(where: shown), let parent = floor.parent {
            (floor.geometry as? SCNFloor)?.width += 0.2
            frames("пол шире")
            let twin = floor.clone()
            twin.geometry = floor.geometry?.copy() as? SCNGeometry
            floor.removeFromParentNode()
            parent.addChildNode(twin)
            frames("пол новый")
            twin.removeFromParentNode()
            frames("без пола")
            parent.addChildNode(twin)
            frames("пол вернулся")
        }
        let areas = root.childNodes(passingTest: { node, _ in node.light?.type == .area }).filter(shown)
        for area in areas { area.light = area.light?.copy() as? SCNLight }
        frames("окна новые (\(areas.count))")
        return log
    }

    @MainActor private static func run(_ what: String) async {
        let env = ProcessInfo.processInfo.environment
        let places = (env["PLACES"] ?? "3").components(separatedBy: ";"), looks = (env["LAB"] ?? "").components(separatedBy: ";")
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var log = "\(what)\n"
        let began = CACurrentMediaTime()
        let stage: WalkthroughStage, map: WalkMap
        if what == "house", let house = DemoContent.walkHouse(), let ground = house.floors.first {
            map = ground.map
            let input = HouseBuildBox(value: (map: map, bodies: ground.bodies, house: house, level: ground.level))
            let made = await Task.detached { HouseBuildBox(value: WalkthroughStage.prebuild(map: input.value.map, bodies: input.value.bodies, house: input.value.house, level: input.value.level, rich: true)) }.value
            stage = WalkthroughStage(map: map, bodies: ground.bodies, house: house, level: ground.level, setting: .demoHouse, prebuilt: made.value, look: .full)
        } else {
            let layout = DemoContent.apartment().layout
            map = WalkMap(layout: layout)
            let floors = ["courtyard": 2, "park": 5, "city": 9, "skyline": 22, "sea": 8]
            var setting = ObjectSetting(kind: .apartment, floor: floors[what] ?? 9, floors: 25, city: what == "sea" ? "Сочи" : "Казань")
            if what == "park" { setting.outlook = .park }
            let input = HouseBuildBox(value: (map: map, bodies: Optional(layout.wallBodies())))
            let made = await Task.detached { HouseBuildBox(value: WalkthroughStage.prebuild(map: input.value.map, bodies: input.value.bodies, house: nil, level: 0, rich: true)) }.value
            stage = WalkthroughStage(map: map, bodies: input.value.bodies, setting: setting, prebuilt: made.value, look: .full)
        }
        log += "сборка \(Int((CACurrentMediaTime() - began) * 1000)) мс\n"
        log += map.rooms.enumerated().map { "\($0.offset) \($0.element.name) \(Int($0.element.area)) м²" }.joined(separator: ", ") + "\n"
        let size = CGSize(width: 780, height: 1500)
        stage.fitLens(to: size)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera
        let poses = DemoContent.tourPoses(map), spots = WindowViews.spots(map: map)
        // Подготовка заранее: «prepare» — сцена целиком, «peek» — маленькие кадры в каждой комнате.
        let warm = env["UNITS"] ?? ""
        if warm.contains("dark") { StudioTune.window = 0 }
        if !warm.isEmpty, warm != "dark", let first = poses.first {
            let from = CACurrentMediaTime()
            stage.setOutside(false)
            stage.activate(room: first.room)
            if warm.contains("prepare") { _ = renderer.prepare(stage.scene, shouldAbortBlock: nil) }
            if warm.contains("rehearse") { await stage.rehearse(map.showing { _ in false }.map(\.from), limit: 60) }
            log += "подготовка \(Int((CACurrentMediaTime() - from) * 1000)) мс"
            if warm.contains("peek") {
                for item in poses {
                    let one = CACurrentMediaTime()
                    stage.place(item.pose)
                    for k in 0..<4 {
                        var pose = item.pose
                        pose.yaw += Double(k) * .pi / 2
                        stage.orient(pose)
                        _ = renderer.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 96, height: 180), antialiasingMode: .multisampling4X)
                    }
                    log += " \(Int((CACurrentMediaTime() - one) * 1000))"
                }
            }
            log += "\n"
        }
        for place in places {
            let evening = place.contains("e"), plain = place.contains("p"), number = Int(place.filter(\.isNumber)) ?? 0
            var room: Int?
            if place.hasPrefix("w"), spots.indices.contains(number) {
                stage.place(spots[number].pose)
                room = map.room(at: spots[number].pose.point)
            } else if place.hasPrefix("o"), let site = stage.site {
                stage.place(site.pose(number == 1 ? .yard : number == 2 ? .porch : number == 3 ? .terrace : .facade, map: map))
            } else if let item = poses.first(where: { $0.room == number }) {
                stage.place(item.pose)
                room = number
            } else { continue }
            // «d» — взгляд вниз, к самому дому.
            if place.contains("d") {
                var pose = stage.cameraPose
                pose.pitch = -0.6
                stage.orient(pose)
            }
            stage.setOutside(room == nil)
            stage.look = plain ? .plain : .full
            if stage.evening != evening { stage.setEvening(evening) }
            let start = CACurrentMediaTime()
            stage.activate(room: room)
            log += "\(place): свет комнаты \(Int((CACurrentMediaTime() - start) * 1000)) мс, первые кадры"
            for _ in 0..<4 {
                let one = CACurrentMediaTime()
                _ = renderer.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 390, height: 750), antialiasingMode: .multisampling4X)
                log += " \(Int((CACurrentMediaTime() - one) * 1000))"
            }
            log += " мс\n"
            for (k, line) in looks.enumerated() {
                tune(line)
                // Свет комнаты с новыми числами ставится заново.
                if k > 0 { stage.look = .light }
                stage.look = plain ? .plain : .full
                stage.setEvening(evening)
                // Первые кадры — без света окружения: он готовится в фоне.
                for _ in 0..<4 {
                    _ = renderer.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 200, height: 380), antialiasingMode: .none)
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
                let shot = CACurrentMediaTime()
                let image = renderer.snapshot(atTime: CACurrentMediaTime(), with: size, antialiasingMode: .multisampling4X)
                log += "  кадр \(k): \(Int((CACurrentMediaTime() - shot) * 1000)) мс\n"
                try? image.jpegData(compressionQuality: 0.86)?.write(to: folder.appendingPathComponent("\(what)-\(place)-\(k).jpg"))
            }
        }
        if warm.contains("trial") {
            for evening in [true, false] {
                stage.setEvening(evening)
                log += evening ? "вечером\n" : "днём\n"
                log += trials(stage, renderer)
            }
        }
        // Эскиз для ИИ: как прежде, без накладок и нового света; потом вид возвращается.
        stage.look = .full
        stage.setEvening(false)
        if let item = poses.first(where: { $0.room == 3 }) ?? poses.first {
            stage.setOutside(false)
            stage.activate(room: item.room)
            let rig = stage.sketchRig(device: device)
            if let sketch = stage.sketch(item.pose, room: item.room, fov: 74, size: CGSize(width: 1024, height: 768), rig: rig) {
                try? sketch.beauty.jpegData(compressionQuality: 0.85)?.write(to: folder.appendingPathComponent("\(what)-sketch.jpg"))
            }
            stage.place(item.pose)
            _ = renderer.snapshot(atTime: CACurrentMediaTime(), with: CGSize(width: 200, height: 380), antialiasingMode: .none)
            try? await Task.sleep(nanoseconds: 700_000_000)
            let after = renderer.snapshot(atTime: CACurrentMediaTime(), with: size, antialiasingMode: .multisampling4X)
            try? after.jpegData(compressionQuality: 0.86)?.write(to: folder.appendingPathComponent("\(what)-after-sketch.jpg"))
        }
        try? log.write(to: folder.appendingPathComponent("\(what).txt"), atomically: true, encoding: .utf8)
        try? "ok".write(to: folder.appendingPathComponent("done"), atomically: true, encoding: .utf8)
    }
}
#endif

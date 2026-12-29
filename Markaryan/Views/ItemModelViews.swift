import SwiftUI
import SceneKit
import CoreMotion

// MARK: - «Предмет в 3D»: кольцо обхода, рамка с размерами и похожие вещи
// Кольцо зажигается, пока человек идёт вокруг: замкнулось — модель собирается сама. На готовой модели — рамка с длиной, шириной и
// высотой (Core/ItemBox.swift). «Найти похожие»: ИИ узнаёт вещь по виду, сервер ищет такие же в магазинах — с ценой и размером.

/// Кольцо обхода: сколько круга уже прошли. Одно для предмета и для кучи.
struct TrailRing: View {
    let trail: CircleTrail
    var size: CGFloat = 58

    var body: some View {
        ZStack {
            ForEach(0..<CircleTrail.parts, id: \.self) { i in
                Capsule().fill(trail.lit[i] ? Theme.sceneAccent : Theme.onScene.opacity(0.25))
                    .frame(width: size * 0.055, height: size * 0.16).offset(y: -size * 0.42)
                    .rotationEffect(.degrees(Double(i) / Double(CircleTrail.parts) * 360))
            }
            if trail.isClosed {
                Image(systemName: "checkmark").font(.system(size: size * 0.3, weight: .semibold)).foregroundStyle(Theme.sceneAccent)
            } else {
                Text(verbatim: "\(percent)%").font(.system(size: max(13, size * 0.22), weight: .semibold).monospacedDigit()).foregroundStyle(Theme.onScene)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.2), value: trail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(format: "Обошли %lld %% круга".tr, percent)))
    }

    private var percent: Int { Int((trail.share * 100).rounded()) }
}

/// Куда смотрит телефон, пока вещь снимают: идут вокруг — камера поворачивается вместе с человеком.
@MainActor final class OrbitTrail: ObservableObject {
    @Published private(set) var trail = CircleTrail()
    private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.12
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let m = sample?.attitude.rotationMatrix else { return }
            // Взгляд камеры — «от экрана назад»; телефон смотрит в пол — направления нет.
            let x = -m.m31, y = -m.m32
            guard (x * x + y * y).squareRoot() > 0.25 else { return }
            MainActor.assumeIsolated { self?.look(atan2(y, x)) }
        }
    }

    func stop() { if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() } }

    /// Ещё круг — кольцо заново.
    func reset() { trail = CircleTrail() }

    private func look(_ angle: Double) {
        var next = trail
        next.add(angle)
        if next != trail { trail = next }
    }
}

/// Круг пройден: модель собирается сама через несколько секунд, если не попросить «Ещё круг».
struct RingClosedCard: View {
    /// Спрашиваем, закрыть ли съёмку: отсчёт ждёт ответа.
    var paused = false
    let again: () -> Void
    let build: () -> Void
    @State private var left = 6

    var body: some View {
        VStack(spacing: 10) {
            Text("Круг замкнулся — можно собирать").font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
            Button { Haptics.tap(); build() } label: {
                MaketButtonFace(title: String(format: "Собрать модель · %lld".tr, left), icon: "cube", kind: .primary)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            Button { Haptics.tap(); again() } label: { MaketButtonFace(title: "Ещё круг — точнее", icon: "arrow.triangle.2.circlepath", kind: .second) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .environment(\.colorScheme, .dark)
        .padding(14)
        .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .task(id: paused) {
            guard !paused else { return }
            while left > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                left -= 1
            }
            build()
        }
    }
}

// MARK: - Рамка с размерами на модели

@MainActor enum ItemFrame {
    static let gold = UIColor(red: 1, green: 0.80, blue: 0.16, alpha: 1)

    /// Двенадцать тонких рёбер и три подписи, которые всегда повёрнуты к человеку.
    static func node(_ box: ItemBox) -> SCNNode {
        let holder = SCNNode()
        holder.name = "frame"
        let corners = box.corners, big = max(box.length, max(box.width, box.height))
        let paint = SCNMaterial()
        paint.diffuse.contents = gold
        paint.lightingModel = .constant
        for (a, b) in ItemBox.edges { holder.addChildNode(edge(corners[a], corners[b], radius: big * 0.004, paint)) }
        for (a, b) in ItemBox.labels {
            // Высота — выше середины своего ребра: внизу сходятся все три подписи и ложились друг на друга.
            let p = corners[a], q = corners[b], long = (q - p).length, part = b == a + 4 ? 0.74 : 0.5
            holder.addChildNode(label(Units.length(long), at: P3(x: p.x + (q.x - p.x) * part, y: p.y + (q.y - p.y) * part, z: p.z + (q.z - p.z) * part), height: big * 0.11))
        }
        // Рамка — не предмет: касания и тени проходят сквозь неё.
        holder.enumerateHierarchy { node, _ in node.castsShadow = false; node.categoryBitMask = 1 << 6 }
        return holder
    }

    private static func edge(_ a: P3, _ b: P3, radius: Double, _ paint: SCNMaterial) -> SCNNode {
        let line = SCNCylinder(radius: CGFloat(radius), height: CGFloat((b - a).length))
        line.firstMaterial = paint
        let node = SCNNode(geometry: line), way = (b - a).unit
        node.simdPosition = SIMD3(Float((a.x + b.x) / 2), Float((a.y + b.y) / 2), Float((a.z + b.z) / 2))
        node.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: SIMD3<Float>(Float(way.x), Float(way.y), Float(way.z)))
        return node
    }

    private static func label(_ words: String, at place: P3, height: Double) -> SCNNode {
        let font = UIFont.systemFont(ofSize: 44, weight: .semibold)
        let text = NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: UIColor.white])
        let size = CGSize(width: text.size().width + 44, height: text.size().height + 24)
        let picture = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor(white: 0.09, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 20).fill()
            text.draw(at: CGPoint(x: 22, y: 12))
        }
        let plate = SCNPlane(width: CGFloat(height) * size.width / size.height, height: CGFloat(height))
        let paint = SCNMaterial()
        paint.diffuse.contents = picture
        paint.lightingModel = .constant
        paint.isDoubleSided = true
        paint.readsFromDepthBuffer = false
        plate.firstMaterial = paint
        let node = SCNNode(geometry: plate)
        node.simdPosition = SIMD3(Float(place.x), Float(place.y), Float(place.z))
        node.renderingOrder = 20
        node.constraints = [SCNBillboardConstraint()]
        return node
    }
}

/// Три числа под моделью: длина, ширина, высота.
struct ItemSizeRow: View {
    let box: ItemBox

    var body: some View {
        HStack(spacing: 10) {
            side("Длина", box.length)
            side("Ширина", box.width)
            side("Высота", box.height)
        }
    }

    private func side(_ title: String, _ metres: Double) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: Units.length(metres)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 12).padding(.horizontal, 6).frame(maxWidth: .infinity)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Найти похожие

/// Что уже нашли для этой вещи: лежит рядом с моделью и удаляется вместе с ней.
struct SimilarNote: Codable, Equatable {
    /// Как ИИ назвал вещь; помним — повторный поиск за это уже не берёт.
    var name: String
    var goods: [SimilarGood] = []
    var city = ""
    var date = Date()

    private static func file(_ id: UUID) -> URL { PhotoScanStoreFiles.folder(id).appendingPathComponent("similar.json") }
    static func load(_ id: UUID) -> SimilarNote? { (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(SimilarNote.self, from: $0) } }
    func save(_ id: UUID) { if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.file(id), options: .atomic) } }
}

/// Папка модели без привязки к экрану.
enum PhotoScanStoreFiles {
    /// Модель из примера «Дом в соснах».
    static let sample = UUID(uuidString: "00000000-0000-0000-0000-00000000D3D1")!
    static func folder(_ id: UUID) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoScans", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
    }
}

struct SimilarGoodsView: View {
    @EnvironmentObject private var store: AppStore
    let id: UUID
    let title: String
    let box: ItemBox?
    /// Снимок вещи так, как её сейчас видно.
    let picture: UIImage?
    @State private var note: SimilarNote?
    @State private var searching = false

    init(id: UUID, title: String, box: ItemBox?, picture: UIImage?) {
        self.id = id
        self.title = title
        self.box = box
        self.picture = picture
        _note = State(initialValue: SimilarNote.load(id))
    }

    private var size: String { box.map { SimilarGoods.words(($0.length, $0.width, $0.height)) } ?? "" }
    private var goods: [SimilarGood] { note?.goods ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                head
                if searching { AIWaitCard(.similar, stage: note == nil ? "Узнаём, что это за вещь…" : "Ищем похожие в магазинах…") }
                if goods.isEmpty {
                    launch(second: false)
                } else {
                    VStack(spacing: 0) {
                        ForEach(goods) { good in
                            row(good)
                            if good.id != goods.last?.id { Divider().overlay(Theme.hairline).padding(.leading, 16) }
                        }
                    }
                    .softCard()
                    Text(verbatim: String(format: "Цены от %@".tr, (note?.date ?? Date()).formatted(date: .abbreviated, time: .omitted)) + ((note?.city ?? "").isEmpty ? "" : " · " + (note?.city ?? "")))
                        .captionStyle()
                    launch(second: true)
                }
                shops
            }
            .padding(20).readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("Похожие вещи")
        .helperScreen("Похожие вещи")
    }

    private var head: some View {
        HStack(spacing: 14) {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill().frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: note?.name ?? title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                if let box {
                    Text(verbatim: [box.length, box.width, box.height].map { Units.length($0) }.joined(separator: " × ")).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14).softCard()
        .accessibilityElement(children: .combine)
    }

    private func launch(second: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.projectCityOrNil == nil { PriceCityRow(note: "магазины ищем в нём".tr) }
            // Как вещь зовётся, ИИ скажет и тогда, когда похожих нет: за это кредит не возвращается.
            AIGateBox(.similar, items: 1, verb: second ? "Поискать ещё раз" : "Найти похожие", busyVerb: "Ищем…",
                      place: AIPlace(title: title, objectID: store.activeProjectID),
                      blocked: store.projectCityOrNil == nil ? "Выберите город: цены ищем в нём" : (picture == nil && note == nil ? "Модель ещё открывается" : nil),
                      secondary: second, asks: false, refund: (note?.name ?? "").isEmpty ? "Не найдём похожих — вернём кредиты за поиск." : nil) { _ in try await find(again: second) }
        }
    }

    private func find(again: Bool) async throws {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Поиск работает через сервер приложения.") }
        searching = true
        defer { searching = false }
        var now = note ?? SimilarNote(name: "")
        if now.name.isEmpty, let picture {
            let known = try await MaterialRecognizer.identifyItem(picture, room: "")
            now.name = known.title
            now.save(id)
            note = now
        }
        let city = store.projectCityOrNil ?? Brand.city
        // «Ещё раз» — новый поиск, а не прежний ответ; оборвалась связь — тот же ключ, пока список не обновился.
        let day = String(Int(Date().timeIntervalSince1970 / 86_400)), turn = again ? [String(Int(now.date.timeIntervalSince1970))] : []
        let key = "similar:" + AILaunch.mark([id.uuidString, now.name, size, city, day] + turn)
        // `note` — чья это вещь: ответ, который пришёл без экрана, ляжет к её модели (PaidDelivery).
        let data = try await ServerAIClient(base: base).owned(PaidOwner(object: store.activeProjectID, note: id.uuidString)).similarGoods(name: now.name, size: size, city: city, again: again, requestKey: key)
        let found = SimilarGoods.read(data, like: box.map { ($0.length, $0.width, $0.height) })
        guard !found.isEmpty else { throw ClaudeError.api("Похожих вещей с ценой не нашлось. Попробуйте показать предмет с другой стороны.") }
        now.goods = found
        now.city = city
        now.date = SimilarGoods.date(data) ?? Date()
        now.save(id)
        withAnimation(.snappy) { note = now }
        Haptics.success()
        store.track("similar_goods")
    }

    private func row(_ good: SimilarGood) -> some View {
        Button { if let url = URL(string: good.url) { UIApplication.shared.open(url) } } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: good.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                    Text(verbatim: good.shopName + " · " + (good.size ?? "размер — в магазине".tr)).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: CalculationEngine.money(good.price)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                }
            }
            .padding(16).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityHint(Text("Откроется страница магазина"))
    }

    /// Бесплатная дорога: те же слова — в поиск самого магазина.
    private var shops: some View {
        let words = [note?.name ?? title, size].filter { !$0.isEmpty }.joined(separator: " ")
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Поискать самому")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FurnitureShop.stores.prefix(5)) { shop in
                        GlassChip(shop.name, selected: false) { if let url = FurnitureShop.searchURL(store: shop, query: words) { UIApplication.shared.open(url) } }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }
}

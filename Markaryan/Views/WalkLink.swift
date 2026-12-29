import SwiftUI
import SceneKit

// MARK: - Прогулка ссылкой: клиент смотрит в браузере, без приложения (/w/<номер>, 60 дней)
// Есть кадры, нарисованные ИИ, — уходят они; нет — iPhone бесплатно снимает до двенадцати видов с 3D‑модели.

enum WalkShareLink {
    /// Больше сервер не берёт.
    static let limit = 12

    /// Кадры для ссылки и подписи комнат к ним.
    struct Pack {
        var frames: [PhotoTourFrame]
        var rooms: [String]
        /// Кадры нарисовал ИИ (иначе это виды 3D‑модели).
        var drawn: Bool
    }

    /// Кадры прогулки этой комнаты или квартиры: нарисованные раньше, иначе — виды с 3D‑модели.
    /// `house` и `level` — этаж дома: за окнами второго двор внизу, а не вровень с полом. `only` — одна комната этажа.
    @MainActor static func frames(_ map: WalkMap, bodies: [WallBody]?, house: WalkHouse? = nil, level: Int = 0, only: UUID? = nil, setting: ObjectSetting? = nil,
                                  progress: @MainActor (Double) -> Void = { _ in }) async -> Pack? {
        func name(_ room: Int?) -> String { room.flatMap { map.rooms.indices.contains($0) ? map.rooms[$0].name : nil } ?? "" }
        if only == nil, let ready = PhotoTourStore.load(PhotoTourStore.key(map)), ready.count > 1 {
            return Pack(frames: Array(ready.prefix(limit)), rooms: ready.map { name($0.room) }, drawn: true)
        }
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let poses = viewpoints(map, only: only)
        guard poses.count > 1 else { return nil }
        let stage: WalkthroughStage
        if let live = CineWalkPipeline.liveStage, PhotoTourStore.key(live.map) == PhotoTourStore.key(map) {
            stage = live
        } else {
            let input = HouseBuildBox(value: (map: map, bodies: bodies, house: house, level: level))
            let prebuilt = await Task.detached(priority: .userInitiated) {
                let made = WalkthroughStage.prebuild(map: input.value.map, bodies: input.value.bodies, house: input.value.house, level: input.value.level, rich: true)
                SCNTransaction.flush()
                return HouseBuildBox(value: made)
            }.value.value
            guard !Task.isCancelled else { return nil }
            stage = WalkthroughStage(map: map, bodies: bodies, house: house, level: level, setting: setting ?? .forMap(map), prebuilt: prebuilt, look: .full)
        }
        var made: [PhotoTourFrame] = []
        for (index, view) in poses.enumerated() {
            var image: UIImage
            repeat {
                // Свёрнутому приложению iOS рисовать не даёт — кадр вышел бы чёрным: ждём, пока вернутся.
                while UIApplication.shared.applicationState == .background, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
                guard !Task.isCancelled else { return nil }
                image = autoreleasepool { WalkShareLink.shrink(stage.photoFrame(view.pose, room: view.room, device: device)) }
            } while UIApplication.shared.applicationState == .background
            made.append(PhotoTourFrame(image: image, pose: view.pose, room: view.room))
            progress(Double(index + 1) / Double(poses.count))
            await Task.yield()
        }
        return Pack(frames: made, rooms: made.map { name($0.room) }, drawn: false)
    }

    /// Откуда снимать: по ходу авто‑прогулки, лучший вид каждой комнаты; остались места — и вид от входа.
    static func viewpoints(_ map: WalkMap, only: UUID? = nil) -> [(pose: WalkPose, room: Int)] {
        let shots = map.tour().filter { only == nil || map.rooms[$0.room].id == only }
        guard shots.count < limit else { return shots.prefix(limit).map { ($0.to, $0.room) } }
        var spare = limit - shots.count
        return shots.flatMap { shot -> [(pose: WalkPose, room: Int)] in
            guard spare > 0 else { return [(shot.to, shot.room)] }
            spare -= 1
            return [(shot.from, shot.room), (shot.to, shot.room)]
        }
    }

    /// `drawn: false` — виды из 3D, а не прогулка по дизайну: страница так и напишет.
    static func create(frames: [PhotoTourFrame], title: String, rooms: [String], drawn: Bool = true) async throws -> URL {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Ссылки работают через сервер приложения.") }
        var request = AIServerConfig.request(base, "v1/share/walk", method: "POST", timeout: 180)
        let items: [[String: Any]] = frames.prefix(limit).enumerated().compactMap { index, frame in
            guard let data = shrink(frame.image).jpegData(compressionQuality: 0.82) else { return nil }
            return ["image": data.base64EncodedString(), "room": rooms.indices.contains(index) ? rooms[index] : ""]
        }
        var body: [String: Any] = ["title": title, "lang": AppLanguage.code, "frames": items, "drawn": drawn]
        if let first = frames.first?.image, let cover = cover(first) { body["cover"] = cover }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ClaudeError.api("Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let link = json["url"] as? String, let url = URL(string: link) else { throw ClaudeError.from(data, status: status) }
        return url
    }

    /// Картинка для превью в мессенджере: большие кадры он не показывает (до 600 КБ).
    private static func cover(_ image: UIImage) -> String? {
        let small = shrink(image, maxSide: 1200)
        for quality in [0.75, 0.55, 0.35] {
            if let data = small.jpegData(compressionQuality: quality), data.count <= 600_000 { return data.base64EncodedString() }
        }
        return nil
    }

    /// Для браузера хватает 1600 px по длинной стороне: страница грузится быстро и на мобильном интернете.
    static func shrink(_ image: UIImage, maxSide: CGFloat = 1600) -> UIImage {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        guard scale < 1 else { return image }
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// Окно «Прогулка ссылкой»: что увидит клиент, сколько живёт ссылка, и «Отправить». Открывается из прогулки, ролика, кадров и из
/// чертежей («Отправить» → «Близкому»).
struct WalkLinkSheet: View {
    enum Source {
        /// Готовые кадры и комнаты к ним.
        case frames([PhotoTourFrame], rooms: [String])
        /// Комната или квартира: кадры ИИ, если есть, иначе виды с 3D.
        case place(WalkMap, bodies: [WallBody]?, setting: ObjectSetting?)
    }

    let source: Source
    let title: String
    @Environment(\.openPlace) private var open
    @State private var pack: WalkShareLink.Pack?
    @State private var link: URL?
    @State private var busy: String?
    @State private var problem: String?
    @State private var share: SharedFile?
    @State private var job: Task<Void, Never>?

    /// Одна комната или вся квартира.
    init(apartment: Apartment, setting: ObjectSetting? = nil) {
        let layout = apartment.layout
        self.init(source: .place(WalkMap(layout: layout), bodies: layout.wallBodies(), setting: setting), title: apartment.name)
    }

    init(source: Source, title: String) {
        self.source = source
        self.title = title
        if case .frames(let frames, let rooms) = source { _pack = State(initialValue: WalkShareLink.Pack(frames: frames, rooms: rooms, drawn: true)) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Прогулка ссылкой")
                if let first = pack?.frames.first?.image { cover(first) }
                Text("Клиент откроет прогулку в браузере — приложение не нужно. Ссылка работает 60 дней.").font(.body).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(contents.tr).captionStyle().fixedSize(horizontal: false, vertical: true)
                if let busy {
                    HStack(spacing: 12) { ProgressView(); Text(verbatim: busy).font(.headline).foregroundStyle(Theme.ink).monospacedDigit() }.padding(.vertical, 6)
                }
                if let problem { DesignFailureCard(text: problem, retry: { start() }) }
                if link != nil {
                    SavedLine(text: "Ссылка готова и скопирована")
                    HStack(spacing: 10) {
                        Text("Закрыть её раньше можно в «Кто видит объект».").captionStyle().fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button("Открыть") { Haptics.tap(); open(.whoSees) }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: link == nil ? "Сделать ссылку" : "Отправить ссылку", icon: link == nil ? "link" : "square.and.arrow.up") {
                if let link { share = SharedFile(url: link) } else { start() }
            }
            .disabled(busy != nil)
        }
        .presentationDetents([.medium, .large])
        .helperScreen("Прогулка ссылкой")
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .onDisappear { job?.cancel() }
    }

    private var contents: String {
        if let pack { return pack.drawn ? "Уйдут готовые кадры прогулки с подписями комнат. Бесплатно." : "Уйдут виды вашей 3D‑модели с подписями комнат. Бесплатно." }
        return "Уйдут готовые кадры прогулки, а если их нет — виды вашей 3D‑модели. Бесплатно."
    }

    private func cover(_ image: UIImage) -> some View {
        Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
            .frame(height: 190).frame(maxWidth: .infinity).clipped()
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .accessibilityHidden(true)
    }

    private func start() {
        guard busy == nil else { return }
        problem = nil
        busy = "Готовим кадры…".tr
        job = Task {
            defer { busy = nil }
            if pack == nil, case .place(let map, let bodies, let setting) = source {
                pack = await WalkShareLink.frames(map, bodies: bodies, setting: setting) { value in busy = "Готовим кадры…".tr + " \(Int(value * 100)) %" }
            }
            guard !Task.isCancelled else { return }
            guard let pack, pack.frames.count > 1 else {
                problem = "Кадров не хватило. Откройте прогулку и пройдитесь: ссылка соберётся оттуда."
                return
            }
            busy = "Отправляем кадры…".tr
            do {
                let url = try await WalkShareLink.create(frames: pack.frames, title: title, rooms: pack.rooms, drawn: pack.drawn)
                guard !Task.isCancelled else { return }
                link = url
                UIPasteboard.general.url = url
                Haptics.success()
                share = SharedFile(url: url)
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }
}

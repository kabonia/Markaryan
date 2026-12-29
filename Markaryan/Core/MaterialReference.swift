import SwiftUI
import PhotosUI
import PDFKit
import UniformTypeIdentifiers

// MARK: - «Свой материал»: a photo or a file of the exact tile, facade, toilet, sink… the client wants to see in the render

struct MaterialChoice: Codable, Hashable { var ru: String; var en: String }

struct MaterialReference: Identifiable {
    var id = UUID()
    var image: UIImage
    var fileName: String = ""
    var fileText: String = ""
    var recognizing = true
    var failure: String? = nil
    var title = ""
    var english = ""
    var question = ""
    var placements: [MaterialChoice] = []
    var methods: [MaterialChoice] = []
    var placement: MaterialChoice? = nil
    var method: MaterialChoice? = nil
    var note = ""
    /// The note translated for the image model (filled right before the render).
    var noteEnglish = ""
    /// Запуск, ответ на который не дошёл: «Повторить» забирает его без второй оплаты.
    var launch: AILaunch? = nil

    var ready: Bool { !recognizing && failure == nil && placement != nil }
    /// Что и куда: поменяли место, укладку или уточнение — картинка нужна другая.
    var mark: String { "\(id.uuidString)/\(placement?.en ?? "")/\(method?.en ?? "")/\(note)" }

    /// JPEG for the server: long side 1024 px is enough to keep pattern and colour.
    var jpeg: Data? {
        let scale = min(1, 1024 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.85)
    }

    /// The part of the render prompt about the client's materials; reference images go after the main picture (image 1).
    static func prompt(_ list: [MaterialReference]) -> String {
        let ready = list.filter(\.ready)
        guard !ready.isEmpty else { return "" }
        let lines = ready.enumerated().map { index, item in
            var line = "Reference image \(index + 2) shows a real product/material chosen by the client: \(item.english.isEmpty ? item.title : item.english). Use exactly this item for: \(item.placement?.en ?? "the most suitable place")."
            if let method = item.method { line += " Installation / layout: \(method.en)." }
            if !item.noteEnglish.isEmpty { line += " Client's note: \(item.noteEnglish)." }
            return line
        }
        return "\n\nCLIENT'S OWN MATERIALS — mandatory. The first image is the scene to edit; the next images are only samples of materials and products, never copy their background or framing. "
            + lines.joined(separator: " ")
            + " Reproduce each sample's exact colour, pattern, texture, finish, format and design at a realistic scale for the room; keep the room geometry, walls, windows and camera exactly as in the first image."
    }
}

/// Узнанные образцы на диске: за узнавание заплатили, и уход с экрана их не стирает.
enum MaterialShelf {
    private struct Saved: Codable {
        var id: UUID
        var fileName, fileText, title, english, question, note: String
        var placements, methods: [MaterialChoice]
        var placement, method: MaterialChoice?
    }
    private static let list = "samples.json"

    /// Образцы комнаты лежат у её картинок и удаляются вместе с ними.
    static func room(_ id: UUID) -> URL { UserDataPaths.base.appendingPathComponent("RoomLooks/\(id.uuidString)-samples", isDirectory: true) }

    static func load(_ folder: URL) -> [MaterialReference] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(list)), let saved = try? JSONDecoder().decode([Saved].self, from: data) else { return [] }
        return saved.compactMap { item in
            UIImage(contentsOfFile: folder.appendingPathComponent(item.id.uuidString + ".jpg").path).map {
                MaterialReference(id: item.id, image: $0, fileName: item.fileName, fileText: item.fileText, recognizing: false, title: item.title, english: item.english,
                                  question: item.question, placements: item.placements, methods: item.methods, placement: item.placement, method: item.method, note: item.note)
            }
        }
    }

    static func save(_ items: [MaterialReference], to folder: URL) {
        let known = items.filter { !$0.recognizing && $0.failure == nil }, fm = FileManager.default
        guard !known.isEmpty else { try? fm.removeItem(at: folder); return }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = Set([list] + known.map { $0.id.uuidString + ".jpg" })
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !names.contains(name) { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        for item in known {
            let url = folder.appendingPathComponent(item.id.uuidString + ".jpg")
            if !fm.fileExists(atPath: url.path) { try? item.jpeg?.write(to: url, options: .atomic) }
        }
        let saved = known.map {
            Saved(id: $0.id, fileName: $0.fileName, fileText: $0.fileText, title: $0.title, english: $0.english, question: $0.question, note: $0.note,
                  placements: $0.placements, methods: $0.methods, placement: $0.placement, method: $0.method)
        }
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: folder.appendingPathComponent(list), options: .atomic) }
    }
}

/// Что на фото для студии комнаты: предмет (вид 3D‑модели, реальный размер, цвет, материал) или отделка (стены/пол, размер рисунка).
struct PhotoItem: Identifiable {
    let id = UUID()
    var image: UIImage
    var title: String
    var english: String
    var category: String
    /// Вид 3D‑модели (`FixtureModel`); "none" — это отделка, а не предмет.
    var kind: String
    var width: Double
    var depth: Double
    var height: Double
    var color: String?
    var finish: String
    /// Отделка: wall, floor, both; предмет — none.
    var use: String
    var tileWidthCM: Double
    var tileHeightCM: Double

    var isFinish: Bool { kind == "none" }
    /// Материал мебели из каталога приложения по основному материалу с фото.
    var furnitureMaterial: String? {
        switch finish {
        case "wood-light": return "oak"
        case "wood-dark": return "walnut"
        case "white-gloss": return "white-gloss"
        case "fabric": return "fabric"
        case "velvet": return "velvet"
        case "leather": return "leather"
        case "metal": return "metal-black"
        case "brass": return "brass"
        case "marble": return "marble"
        case "glass": return "glass"
        default: return nil
        }
    }
    /// Как ссылка для фотореализма: «поставить именно это сюда».
    func reference(placement: MaterialChoice) -> MaterialReference {
        var reference = MaterialReference(image: image)
        reference.recognizing = false
        reference.title = title
        reference.english = english
        reference.placement = placement
        return reference
    }
}

/// Фото товаров, с которых предметы добавлены в комнату («По фото»): Application Support/FurniturePhotos/<ключ>.jpg и .json.
/// Рендер комнаты, кадры прогулки и «Живой рендер 360°» получают их образцами — ИИ рисует именно этот диван, а не похожий.
enum FurniturePhotos {
    private struct Info: Codable { var title: String; var english: String }

    static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FurniturePhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Сохранить фото (длинная сторона до 1024 px) — ключ для `DesignFurniture.photo`.
    static func save(_ image: UIImage, title: String, english: String) -> String? {
        let key = UUID().uuidString
        let scale = min(1, 1024 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = small.jpegData(compressionQuality: 0.85) else { return nil }
        do {
            try jpeg.write(to: folder.appendingPathComponent(key + ".jpg"))
            try JSONEncoder().encode(Info(title: title, english: english)).write(to: folder.appendingPathComponent(key + ".json"))
        } catch { return nil }
        return key
    }

    /// Образцы для ИИ: товары с фото среди предметов (не больше `limit` — столько принимает сервер).
    static func references(for furniture: [DesignFurniture], limit: Int = 4) -> [MaterialReference] {
        var seen = Set<String>()
        var out: [MaterialReference] = []
        for item in furniture {
            guard out.count < limit, let key = item.photo, !seen.contains(key),
                  let image = UIImage(contentsOfFile: folder.appendingPathComponent(key + ".jpg").path) else { continue }
            seen.insert(key)
            let info = (try? Data(contentsOf: folder.appendingPathComponent(key + ".json"))).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
            let english = info?.english.isEmpty == false ? info!.english : item.name
            var reference = MaterialReference(image: image)
            reference.recognizing = false
            reference.title = info?.title ?? item.name
            reference.english = english
            reference.placement = MaterialChoice(ru: item.name, en: "the \(english) that stands in the 3D sketch — exactly its place, size and outline")
            out.append(reference)
        }
        return out
    }
}

@MainActor
enum MaterialRecognizer {
    /// Фото предмета или отделки → что это, какого размера и цвета (для студии комнаты). 1 кредит, как «Свой материал».
    static func identifyItem(_ image: UIImage, room: String) async throws -> PhotoItem {
        var source = MaterialReference(image: image)
        source.recognizing = true
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Распознавание по фото работает через сервер приложения.") }
        guard let jpeg = source.jpeg else { throw ClaudeError.api("Не удалось подготовить изображение.") }
        guard await AIConsent.require(.photo) else { throw AIConsentDeclined() }
        var request = AIServerConfig.request(base, "v1/ai/material-identify", method: "POST", timeout: 120)
        request.httpBody = try Self.body(["image": jpeg.base64EncodedString(), "screen": "Студия комнаты: поставить предмет или отделку", "room": room])
        let (data, response) = try await Self.load(request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ClaudeError.from(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, fallback: "Не удалось распознать фото.")
        }
        let size = json["size"] as? [String: Any] ?? [:]
        let tile = json["tile"] as? [String: Any] ?? [:]
        func number(_ dict: [String: Any], _ key: String, _ fallback: Double) -> Double { (dict[key] as? NSNumber)?.doubleValue ?? fallback }
        return PhotoItem(image: image, title: json["title"] as? String ?? "Предмет", english: json["english"] as? String ?? "",
                         category: json["category"] as? String ?? "other", kind: json["kind"] as? String ?? "none",
                         width: number(size, "width", 0.6), depth: number(size, "depth", 0.6), height: number(size, "height", 0.8),
                         color: json["color"] as? String, finish: json["finish"] as? String ?? "other", use: json["use"] as? String ?? "none",
                         tileWidthCM: number(tile, "width", 30), tileHeightCM: number(tile, "height", 30))
    }

    /// Тело запроса: с экрана с ценой — от имени его запуска (`AILaunch`), иначе со своим ключом повтора.
    private static func body(_ fields: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: AILaunch.current?.signed(fields) ?? fields.merging(["requestKey": UUID().uuidString]) { own, _ in own })
    }

    /// Запрос с ключом повтора: оборвалась связь — один повтор с тем же телом (сервер не спишет второй раз). Цена вышла выше той,
    /// что на кнопке, — `AIPayNeeded`: ничего не списано, экран спросит.
    private static func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        func once() async throws -> (Data, URLResponse) {
            let answer = try await URLSession.shared.data(for: request)
            if let need = AIPayNeeded(answer.0, status: (answer.1 as? HTTPURLResponse)?.statusCode ?? 0) { throw need }
            return answer
        }
        do {
            return try await once()
        } catch let error as URLError where [.networkConnectionLost, .timedOut].contains(error.code) {
            return try await once()
        }
    }

    static func identify(_ item: MaterialReference, screen: String, room: String) async throws -> MaterialReference {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Распознавание материалов работает через сервер приложения.") }
        guard let jpeg = item.jpeg else { throw ClaudeError.api("Не удалось подготовить изображение.") }
        // Из файла (PDF, документ) уходит и его текст — в окне это «документы».
        guard await AIConsent.require(item.fileText.isEmpty ? .photo : .document) else { throw AIConsentDeclined() }
        var request = AIServerConfig.request(base, "v1/ai/material-identify", method: "POST", timeout: 120)
        request.httpBody = try Self.body(["image": jpeg.base64EncodedString(), "screen": screen, "room": room, "fileName": item.fileName, "text": item.fileText])
        let (data, response) = try await Self.load(request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ClaudeError.from(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, fallback: "Не удалось распознать материал.")
        }
        func choices(_ key: String) -> [MaterialChoice] {
            (json[key] as? [[String: Any]] ?? []).compactMap { o in
                guard let ru = o["ru"] as? String, let en = o["en"] as? String else { return nil }
                return MaterialChoice(ru: ru, en: en)
            }
        }
        var result = item
        result.recognizing = false
        result.failure = nil
        result.title = json["title"] as? String ?? "Материал"
        result.english = json["english"] as? String ?? ""
        result.question = json["question"] as? String ?? "Куда это поставить и как?"
        result.placements = choices("placements")
        result.methods = choices("methods")
        result.placement = result.placements.first
        result.method = result.methods.first
        return result
    }
}

/// «Свои материалы и товары»: add a photo or a file, the AI recognises it and asks where and how.
struct MaterialReferencesSection: View {
    @EnvironmentObject private var store: AppStore
    @Binding var items: [MaterialReference]
    /// For the AI: which screen and which room (bathroom, facade…).
    var screen: String
    var room: String
    @State private var picked: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var showCamera = false
    @State private var captured: UIImage?

    static let limit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Свои материалы и товары").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                if !items.isEmpty { Text("\(items.count) из \(Self.limit)").font(.footnote).foregroundStyle(Theme.muted) }
            }
            Text("Плитка, фасад, унитаз, раковина, обои, ламинат, светильник — пришлите фото или файл, ИИ узнает, что это, спросит, куда и как, и поставит именно это.")
                .font(.footnote).foregroundStyle(Theme.muted)
            ForEach(rows: $items) { $item in MaterialReferenceCard(item: $item, retry: { recognize(item.id) }, remove: { items.removeAll { $0.id == item.id } }) }
            if items.count < Self.limit {
                HStack(spacing: 8) {
                    PhotosPicker(selection: $picked, maxSelectionCount: Self.limit - items.count, matching: .images) { chip("Фото", "photo") }
                    Button { showCamera = true } label: { chip("Камера", "camera") }
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    Button { importing = true } label: { chip("Файл", "doc") }
                }
                .buttonStyle(PremiumPressStyle())
                // ИИ узнаёт материал сразу после добавления — цена видна до того, как фото выбрано.
                if BillingCenter.shared.credits(for: "material") != nil {
                    HStack(spacing: 6) {
                        Text("Распознать одно фото:").font(.footnote).foregroundStyle(Theme.muted)
                        PaidNote(kind: "material")
                    }
                }
            }
        }
        .padding(16).panelCard(20)
        .onChange(of: picked) { _, list in Task { await addPhotos(list) } }
        .onChange(of: captured) { _, image in if let image { add(image, name: "Фото с камеры") }; captured = nil }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $captured).ignoresSafeArea() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { for url in urls { addFile(url) } }
        }
    }

    private func chip(_ title: String, _ icon: String) -> some View {
        Label(title.tr, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.orange)
            .frame(maxWidth: .infinity).padding(.vertical, 12).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func addPhotos(_ list: [PhotosPickerItem]) async {
        guard !list.isEmpty else { return }
        for item in list {
            if let data = try? await item.loadTransferable(type: Data.self), let image = PhotoQuality.downsample(data, maxPixel: 1600) ?? UIImage(data: data) { add(image, name: "") }
        }
        picked = []
    }

    private func addFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        if url.pathExtension.lowercased() == "pdf", let document = PDFDocument(url: url), let page = document.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            let scale = 1400 / max(bounds.width, bounds.height, 1)
            add(page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox), name: name, text: String((document.string ?? "").prefix(4000)))
        } else if let data = try? Data(contentsOf: url), let image = PhotoQuality.downsample(data, maxPixel: 1600) ?? UIImage(data: data) {
            add(image, name: name)
        }
    }

    private func add(_ image: UIImage, name: String, text: String = "") {
        guard items.count < Self.limit, !ExampleHouse.shared.stops(.ownMaterial) else { return }
        let item = MaterialReference(image: image, fileName: name, fileText: text)
        items.append(item)
        recognize(item.id)
    }

    private func recognize(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        // Цена — та, что написана под кнопками: дороже сервер не спишет, а спросит.
        let launch = items[index].launch ?? AILaunch(.ownMaterial, price: BillingCenter.shared.price(.ownMaterial))
        items[index].recognizing = true
        items[index].failure = nil
        items[index].launch = launch
        let item = items[index]
        Task {
            do {
                var result = try await launch.run { try await MaterialRecognizer.identify(item, screen: screen, room: room) }
                result.launch = nil
                if let i = items.firstIndex(where: { $0.id == id }) { withAnimation(.snappy) { items[i] = result } }
                Haptics.success()
            } catch {
                if let i = items.firstIndex(where: { $0.id == id }) {
                    items[i].recognizing = false
                    items[i].failure = error.localizedDescription
                    items[i].launch = launch.next(after: error)
                }
                HelperCenter.shared.failed(error, action: "Распознать свой материал")
            }
        }
    }
}

struct MaterialReferenceCard: View {
    @Binding var item: MaterialReference
    var retry: () -> Void
    var remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(uiImage: item.image).resizable().scaledToFill().frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    if item.recognizing {
                        HStack(spacing: 8) { ProgressView(); Text("ИИ распознаёт…").font(.subheadline).foregroundStyle(Theme.muted) }
                    } else if let failure = item.failure {
                        Text(failure).font(.footnote).foregroundStyle(Theme.danger)
                        Button("Повторить", action: retry).font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                    } else {
                        Text(AppLanguage.isRussian || item.english.isEmpty ? item.title.tr : item.english).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        Text(item.question.tr).font(.footnote).foregroundStyle(Theme.orange)
                    }
                }
                Spacer(minLength: 4)
                Button(action: remove) { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }.accessibilityLabel("Убрать")
            }
            if !item.recognizing && item.failure == nil {
                if !item.placements.isEmpty {
                    Text("Куда").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    choices(item.placements, selected: item.placement) { item.placement = $0 }
                }
                if item.methods.count > 1 {
                    Text("Как").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    choices(item.methods, selected: item.method) { item.method = $0 }
                }
                TextField("Уточнение: например, шов 2 мм графит, только нижняя половина стены", text: $item.note, axis: .vertical)
                    .font(.subheadline).foregroundStyle(Theme.ink).lineLimit(1...3)
                    .padding(10).background(Theme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(12)
        .background(Theme.panelRaised.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func choices(_ list: [MaterialChoice], selected: MaterialChoice?, pick: @escaping (MaterialChoice) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(list, id: \.self) { option in
                    let on = option == selected
                    Button { Haptics.tap(); pick(option) } label: {
                        Text(AppLanguage.isRussian || option.en.isEmpty ? option.ru : option.en).font(.footnote.weight(.semibold)).padding(.horizontal, 11).padding(.vertical, 7).tapArea(7, .vertical)
                            .background(on ? Theme.fill : Theme.panel, in: MaketPlate()).overlay(MaketPlate().strokeBorder(Theme.stroke, lineWidth: 1))
                            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                            .overlay(MaketPlate().strokeBorder(Theme.stroke))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

extension Array where Element == MaterialReference {
    /// Translates the clients' notes before the render (the image models work best in English).
    @MainActor
    func preparedForRender(_ store: AppStore) async -> [MaterialReference] {
        var result = filter { $0.ready }
        await withTaskGroup(of: (Int, String).self) { group in
            for (index, item) in result.enumerated() {
                let note = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
                if note.isEmpty { result[index].noteEnglish = ""; continue }
                group.addTask { @MainActor in (index, await store.englishPrompt(note)) }
            }
            for await (index, text) in group { result[index].noteEnglish = text }
        }
        return result
    }
}

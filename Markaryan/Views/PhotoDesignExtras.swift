import CoreGraphics
import SwiftUI
import UIKit

// MARK: - «Дизайн по фото»: вещь на картинке, выбор семьи и правка, которая не трогает остальное

/// Нажали на диван или люстру на картинке: сколько такая стоит, какого размера и где искать похожую.
struct PhotoThingSheet: View {
    let thing: PhotoThing
    let picture: UIImage
    /// Дизайн и вариант, на котором нажали вещь.
    let source: String
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    @Environment(\.openPlace) private var open
    /// Прежний список закупки — вернуть по «Отменить».
    @State private var added: ShoppingList??
    @State private var cut: UIImage?

    private var item: DesignFurniture? { FurnitureCatalog.all.first { $0.name == thing.name }?.item }
    private var price: Double? { item.map(StudioPriceBook.furniture).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: thing.name)
                // Сама вещь, вырезанная из картинки: видно, что искать.
                if let cut {
                    Image(uiImage: cut).resizable().scaledToFit().frame(maxWidth: .infinity).frame(height: 190)
                        .background(Theme.panelRaised).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .accessibilityHidden(true)
                }
                HStack(alignment: .firstTextBaseline) {
                    if let price { Text(verbatim: "≈ " + CalculationEngine.money(price)).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink) }
                    Spacer(minLength: 8)
                    if let item { Text(verbatim: FurnitureProductText.size(item)).foregroundStyle(Theme.muted).monospacedDigit() }
                }
                Text("Обычная цена и размер такой вещи. Точные — на сайте магазина.").captionStyle().fixedSize(horizontal: false, vertical: true)
                if let item { shops(item) }
                if added != nil {
                    SavedLine(text: "Добавлено в закупку") { open(.shopping) }
                    Button("Отменить") { undo() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20).readableWidth()
        }
        .screenBackground()
        .maketPinned {
            if added == nil { PrimaryButton(title: "В закупку", icon: "cart.badge.plus") { buy() } }
        }
        .presentationDetents([.medium, .large])
        .helperScreen("Вещь на картинке")
        .onAppear { if cut == nil { cut = Self.crop(picture, thing) } }
    }

    static func crop(_ image: UIImage, _ thing: PhotoThing) -> UIImage? {
        guard let cg = image.uprightCGImage(maxSide: 1600) else { return nil }
        let w = Double(cg.width), h = Double(cg.height), pad = 0.03
        let x0 = max(0, thing.x - pad), y0 = max(0, thing.y - pad)
        let x1 = min(1, thing.x + thing.width + pad), y1 = min(1, thing.y + thing.height + pad)
        let rect = CGRect(x: x0 * w, y: y0 * h, width: (x1 - x0) * w, height: (y1 - y0) * h).integral
        return cg.cropping(to: rect).map { UIImage(cgImage: $0) }
    }

    private func shops(_ item: DesignFurniture) -> some View {
        let query = FurnitureShop.query(for: item, roomKind: nil)
        return VStack(spacing: 0) {
            ForEach(FurnitureShop.stores(for: item).prefix(5)) { shop in
                Button {
                    guard let url = FurnitureShop.searchURL(store: shop, query: query) else { return }
                    Haptics.tap()
                    store.track("photo_thing_shop")
                    openURL(url)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shop.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(shop.note.tr).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
                    }
                    .frame(minHeight: 54).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(format: "Искать: %@".tr, shop.name.tr)))
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
        }
    }

    /// У каждой вещи на каждой картинке свой источник: второе такое же кресло прибавится, а повторное нажатие не задвоит.
    private var origin: ShoppingImportSource { ShoppingImportSource(key: "photo-thing-\(source)-\(thing.id)", title: "Вещи с картинки".tr) }
    private var key: String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }

    private func buy() {
        let io = ShoppingListStore(), before = io.load(key)
        var list = before ?? ShoppingList(projectKey: key, title: store.projectDisplayName, reservePercent: 0)
        list.merge([ShoppingSourceLine(name: thing.name.tr, quantity: 1, unit: "шт".tr, unitPrice: price, reserveIncluded: true)], from: origin)
        guard (try? io.save(list)) != nil else { Haptics.warning(); return }
        store.track("photo_thing_to_shopping")
        Haptics.success()
        withAnimation(.snappy) { added = .some(before) }
    }

    private func undo() {
        guard case .some(let before) = added else { return }
        let io = ShoppingListStore()
        if let before { try? io.save(before) } else if var list = io.load(key) { list.merge([], from: origin); try? io.save(list) }
        withAnimation(.snappy) { added = nil }
    }
}

// MARK: - Правка: меняется только сказанное

enum PhotoEditLock {
    /// Картинка после правки, в которой всё, чего не просили, — точно прежнее. Поменялось почти всё или кадр уехал — как пришла.
    nonisolated static func keep(_ base: UIImage, edited: UIImage) -> UIImage {
        let size = CGSize(width: base.size.width * base.scale, height: base.size.height * base.scale)
        guard size.width > 64, size.height > 64 else { return edited }
        let fitted = LockedShots.filled(edited, size: size)
        guard let was = RenderSketch.gray(base), let now = RenderSketch.gray(fitted) else { return edited }
        let match = RenderVerifier.register(reference: RenderVerifier.edges(was), candidate: now)
        // Меньше половины линий на месте — это уже другая комната: прежние куски смотрелись бы чужими.
        guard match.recall > 0.5 else { return edited }
        let aligned = RenderSketch.register(fitted, to: size, dx: match.dx, dy: match.dy, scale: match.scale)
        let k = 256 / max(size.width, size.height)
        let w = max(16, Int(size.width * k)), h = max(16, Int(size.height * k))
        guard let a = colors(base, w, h), let b = colors(aligned, w, h),
              let mask = PhotoEditMask.changed(a, b, width: w, height: h),
              let gray = SketchRig.grayImage(mask.map { UInt8(max(0, min(255, $0 * 255))) }, width: w, height: h) else { return edited }
        return RenderSketch.composite(base: base, over: aligned, mask: UIImage(cgImage: gray), matchGain: false)
    }

    private nonisolated static func colors(_ image: UIImage, _ w: Int, _ h: Int) -> [SIMD3<Float>]? {
        guard let bytes = RenderSketch.rgba(image, width: w, height: h) else { return nil }
        var out = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 0), count: w * h)
        for i in 0..<(w * h) {
            let r = Float(bytes[i * 4]), g = Float(bytes[i * 4 + 1]), b = Float(bytes[i * 4 + 2])
            out[i] = SIMD3<Float>(r, g, b) / 255
        }
        return out
    }
}

// MARK: - Выбирает семья

enum FamilyVote {
    struct Result: Codable, Equatable {
        var hearts: [Int] = []
        var people = 0
        /// Ссылку закрыли или вышел срок.
        var closed = false

        /// Победитель — если он один: при равенстве решать людям.
        var winner: Int? {
            guard let most = hearts.max(), most > 0 else { return nil }
            let best = hearts.indices.filter { hearts[$0] == most }
            return best.count == 1 ? best[0] : nil
        }
    }

    struct Option { var picture: URL; var name: String; var price: Double? }

    /// Готовая ссылка: номер, адрес и варианты по порядку (имена файлов).
    struct Link { let id: String, url: URL, versions: [String] }

    private static func send(_ request: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ClaudeError.api("Нет связи с сервером. Проверьте интернет и попробуйте ещё раз.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Сервер прежней версии о голосовании не знает.
        if status == 404 { throw ClaudeError.api("Ссылка для семьи появится после обновления сервера. Пока можно отправить картинку.") }
        guard (200...299).contains(status) else { throw ClaudeError.from(data, status: status) }
        return data
    }

    static func create(title: String, options: [Option]) async throws -> Link {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Ссылки работают через сервер приложения.") }
        let items = await Task.detached(priority: .userInitiated) { () -> [[String: Any]] in
            options.compactMap { option in
                guard let image = UIImage(contentsOfFile: option.picture.path), let data = WalkShareLink.shrink(image, maxSide: 1400).jpegData(compressionQuality: 0.8) else { return nil }
                var item: [String: Any] = ["image": data.base64EncodedString(), "name": option.name]
                if let price = option.price { item["price"] = price }
                return item
            }
        }.value
        var request = AIServerConfig.request(base, "v1/share/vote", method: "POST", timeout: 120)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["title": title, "lang": AppLanguage.code, "options": items] as [String: Any])
        let data = try await send(request)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let id = json["id"] as? String,
              let link = json["url"] as? String, let url = URL(string: link) else { throw ClaudeError.api("Сервер не ответил. Попробуйте ещё раз.") }
        return Link(id: id, url: url, versions: options.map(\.picture.lastPathComponent))
    }

    static func result(_ id: String) async throws -> Result {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Ссылки работают через сервер приложения.") }
        let result = try JSONDecoder().decode(Result.self, from: await send(AIServerConfig.request(base, "v1/share/vote/" + id)))
        if !result.closed, let data = try? JSONEncoder().encode(result) { UserDefaults.standard.set(data, forKey: "familyVote." + id) }
        return result
    }

    /// Последние голоса, которые видел телефон: закрытая ссылка на сервере их уже не хранит.
    static func last(_ id: String) -> Result? {
        UserDefaults.standard.data(forKey: "familyVote." + id).flatMap { try? JSONDecoder().decode(Result.self, from: $0) }.flatMap { $0.people > 0 ? $0 : nil }
    }
}

/// Окно «Пусть выберет семья»: что увидят близкие и одна кнопка.
struct FamilyVoteSheet: View {
    let record: PhotoDesignRecord
    /// Название и цена варианта по его номеру в дизайне.
    let name: (Int) -> String
    let price: (Int) -> Double?
    let made: (FamilyVote.Link) -> Void
    @EnvironmentObject private var store: AppStore
    @State private var busy = false
    @State private var link: URL?
    @State private var problem: String?
    @State private var share: SharedFile?

    private var title: String { (PhotoDesignRoom(rawValue: record.room) ?? .other).title.tr }
    private var versions: [String] { FamilyChoice.pick(record.versions, kept: record.kept) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Пусть выберет семья")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(versions, id: \.self) { version in
                            LocalThumbnail(url: PhotoDesignLibrary.url(version, in: record.id), maxPixel: 450).frame(width: 118, height: 148).clipped()
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                                .overlay(alignment: .bottomTrailing) { Image(systemName: "heart.fill").font(.headline).foregroundStyle(Theme.onScene).padding(9).background(Theme.photoTag, in: Circle()).padding(6) }
                        }
                    }
                }
                .accessibilityHidden(true)
                if versions.count < record.versions.count { Text("Вариантов много — в ссылку войдут эти пять.").captionStyle().fixedSize(horizontal: false, vertical: true) }
                Text("Близкие откроют варианты в браузере и поставят сердечки. Приложение не нужно, ссылка работает 60 дней.").font(.body).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if busy { HStack(spacing: 12) { ProgressView(); Text("Готовим ссылку…").font(.headline).foregroundStyle(Theme.ink) }.padding(.vertical, 6) }
                if let problem { DesignFailureCard(text: problem, retry: { start() }) }
                if link != nil { SavedLine(text: "Ссылка готова и скопирована") }
            }
            .padding(.horizontal, 20).padding(.bottom, 20).readableWidth()
        }
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: link == nil ? "Сделать ссылку" : "Отправить ссылку", icon: link == nil ? "link" : "square.and.arrow.up") {
                if let link { share = SharedFile(url: link) } else { start() }
            }
            .disabled(busy || versions.count < 2)
        }
        .presentationDetents([.medium, .large])
        .helperScreen("Пусть выберет семья")
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
    }

    private func start() {
        guard !busy else { return }
        busy = true
        problem = nil
        let options = versions.map { version in
            let place = record.versions.firstIndex(of: version) ?? 0
            return FamilyVote.Option(picture: PhotoDesignLibrary.url(version, in: record.id), name: name(place), price: price(place))
        }
        Task {
            defer { busy = false }
            do {
                let ready = try await FamilyVote.create(title: title, options: options)
                link = ready.url
                made(ready)
                UIPasteboard.general.url = ready.url
                store.track("photo_design_vote")
                Haptics.success()
                share = SharedFile(url: ready.url)
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Сколько сердечек у каждого варианта. Нажали победителя — он становится «любимым».
struct FamilyVoteCard: View {
    let id: String
    /// Адрес, чтобы отправить ещё раз; у прежних ссылок его нет.
    let link: URL?
    let titles: [String]
    /// Появились варианты, которых в ссылке нет.
    let outdated: Bool
    let pick: (Int) -> Void
    let renew: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var result: FamilyVote.Result?
    @State private var problem: String?
    @State private var share: SharedFile?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Выбирает семья").font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let result, !result.closed { Text(verbatim: people(result.people)).captionStyle().monospacedDigit() }
            }
            if let result {
                if !result.closed { rows(result) } else if let last = FamilyVote.last(id) {
                    Text("Ссылка закрыта. Вот что выбрали.").captionStyle()
                    rows(last)
                } else { Text("Ссылка закрыта — голоса больше не собираются.").captionStyle() }
            } else if let problem {
                Text(verbatim: problem).captionStyle().fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 44)
            }
            let closed = result?.closed == true
            HStack(spacing: 18) {
                if let link, !closed { Button("Отправить ещё раз") { Haptics.tap(); share = SharedFile(url: link) } }
                if closed || outdated { Button("Сделать новую ссылку") { Haptics.tap(); renew() } }
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        .padding(16).softCard()
        .task(id: phase == .active ? id : "") { if phase == .active { await watch() } }
        .onChange(of: id) { _, _ in result = nil; problem = nil }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
    }

    private func people(_ count: Int) -> String { count == 0 ? "пока никто не ответил".tr : String(format: "ответили: %lld".tr, count) }

    private func rows(_ result: FamilyVote.Result) -> some View {
        ForEach(Array(titles.enumerated().prefix(result.hearts.count)), id: \.offset) { index, title in
            let hearts = result.hearts[index], best = result.winner == index
            Button { Haptics.tap(); pick(index) } label: {
                HStack(spacing: 10) {
                    Text(verbatim: title).fontWeight(best ? .semibold : .regular).foregroundStyle(Theme.ink)
                    if best { Text("нравится больше всех").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent).padding(.horizontal, 8).padding(.vertical, 3).background(Theme.fill, in: Capsule()) }
                    Spacer(minLength: 8)
                    Image(systemName: hearts > 0 ? "heart.fill" : "heart").foregroundStyle(hearts > 0 ? Theme.ink : Theme.muted).accessibilityHidden(true)
                    Text(verbatim: "\(hearts)").fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.ink)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Оставить этот вариант"))
        }
    }

    /// Пока экран открыт, голоса приходят сами.
    private func watch() async {
        while !Task.isCancelled {
            do { result = try await FamilyVote.result(id); problem = nil } catch is CancellationError { return } catch { if result == nil { problem = error.localizedDescription } }
            if result?.closed == true { return }
            try? await Task.sleep(for: .seconds(20))
        }
    }
}

// MARK: - Сколько стоит такой ремонт

/// «Посчитать смету» после «Дизайна по фото» и «Примерить отделку». Комната есть — показанное ложится в неё и открывается её «Смета»;
/// нет — вид и картинка уходят вместе с фото в «Размеры по фото».
struct EstimateLookRow: View {
    let before: UIImage
    let after: UIImage
    let wish: RoomWish
    let planID: UUID?
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        if let plan = planID.flatMap({ store.planInAnyObject($0) }) {
            MaketActionRow(symbol: "list.bullet.rectangle", title: "Посчитать смету", detail: "сколько стоит такой ремонт", separator: true, clip: "smeta") {
                wear(plan)
                open(.room(plan.id, .estimate))
            }
        } else {
            NavigationLink { PhotoRoomView(initialPhotos: [before], wish: wish, after: after) } label: {
                MaketActionRowLabel(symbol: "list.bullet.rectangle", title: "Посчитать смету", detail: "сколько стоит такой ремонт", priceKind: "vision", separator: true, clip: "smeta")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func wear(_ plan: FloorPlan) {
        guard let room = wish.wear(plan) else { return }
        store.updatePlanInAnyObject(room)
        store.track("look_in_room")
        UndoCenter.shared.offer(String(format: "Сохранено в комнате «%@»".tr, plan.name.tr)) { [store] in
            guard var now = store.planInAnyObject(plan.id) else { return }
            now.proposals = plan.proposals
            store.updatePlanInAnyObject(now)
        }
    }
}

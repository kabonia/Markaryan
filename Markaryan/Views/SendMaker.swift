import SceneKit
import SwiftUI
import UIKit

// MARK: - «Отправить файлы»: сборка
// Кто что получает и какими словами — Core/SendKit; ход и остановка — Core/SendRunner. Здесь каждый файл и каждая ссылка
// собираются из данных объекта. Мастеру — ни одной суммы: чей это комплект, знает `kit`.

/// Что уходит в «Поделиться»: файл или текст («Отчёт сообщением»).
enum SendItem {
    case file(URL), text(String)

    var share: Any {
        switch self {
        case .file(let url): return url
        case .text(let text): return text
        }
    }
}

@MainActor struct SendMaker {
    let store: AppStore
    /// Комнаты выбранного: одна, этаж или все.
    let plans: [FloorPlan]
    /// Как назвать файлы: комната или объект.
    let name: String
    /// Комната или этаж, а не всё: акту нужны только их снимки.
    let part: Bool
    let place: SendPlace
    let recipient: SendRecipient
    let kit: KitAudience
    let docEstimate: DocEstimateResult?
    /// Последние рендеры выбранного (`SendShelf`).
    let pictures: [URL]

    // MARK: Комнаты: квартиры целиком и отдельные

    /// Комнаты одного скана — одним комплектом; снятые по одной — каждая своим файлом: где они стоят, приложение не знает.
    private var homes: [Apartment] { Apartment.group(plans).filter { $0.rooms.count > 1 } }

    private var singles: [FloorPlan] {
        let inside = Set(homes.flatMap { $0.rooms.map(\.id) })
        return plans.filter { !inside.contains($0.id) }
    }

    private var sources: [(source: DrawingSource, name: String)] {
        let house = store.objectKind == .house
        let whole = homes.map { home -> (source: DrawingSource, name: String) in
            let source: DrawingSource = home.levels.count > 1 || house ? .apartment(home, house: house) : .layout(home.layout, home.name.tr)
            return (source, home.name.tr)
        }
        return whole + singles.map { (.room($0, $0.chosenProposal), $0.name.tr) }
    }

    // MARK: Файлы

    func files(_ format: SendFormat) async throws -> [SendItem] {
        switch format {
        case .report: return [.text(report)]
        case .renders: return pictures.prefix(SendKit.maxRenders).map(SendItem.file)
        default: return try await urls(format).map(SendItem.file)
        }
    }

    private func urls(_ format: SendFormat) async throws -> [URL] {
        switch format {
        case .drawings: return try await drawings()
        case .smeta: return [try await smeta()]
        case .csv: return [try table()]
        case .act:
            let photos = store.projectPhotos.filter { photo in photo.hidden == true && (!part || plans.contains { $0.id == photo.roomID }) }
            return [try await HiddenWorksAct.pdf(photos: photos, store: store, title: name)]
        case .kit: return [try await objectKit()]
        case .picture: return try await planPictures()
        case .model, .glb, .obj, .stl: return [try await ObjectModelFile.write(plans, name: name, format: format)]
        case .dxf: return try await dxf()
        case .ifc: return try await ifc()
        case .renders, .report: return []
        }
    }

    private func drawings() async throws -> [URL] {
        let engineering = DrawingExport.engineering(store), audience = SendKit.sheets(for: recipient, from: place)
        let house = store.objectKind == .house, object = store.projectDisplayName
        var makes: [() async throws -> URL] = homes.map { home in
            {
                if home.levels.count > 1 || house {
                    return try await DrawingsPDF.renderAsync(levels: home, house: house, projectName: object, engineering: engineering, audience: audience)
                }
                return try await DrawingsPDF.renderAsync(apartment: home.layout, name: home.name, projectName: object, engineering: engineering, audience: audience)
            }
        }
        for plan in singles {
            makes.append { try await DrawingsPDF.renderAsync(plan: plan, proposal: plan.chosenProposal, projectName: object, engineering: engineering, audience: audience) }
        }
        return try await SendRunner.parts(makes)
    }

    /// Смета по документам, а без неё — комплект объекта: комнаты, материалы и этапы.
    private func smeta() async throws -> URL {
        if let docEstimate {
            guard let url = DocEstimateExport.pdf(docEstimate, showPrices: [.all, .prices].contains(recipient.money)) else { throw Self.unmade }
            return url
        }
        return try await objectKit()
    }

    private func objectKit() async throws -> URL {
        guard let url = await ObjectKit.pdf(store: store, audience: kit) else { throw Self.unmade }
        return url
    }

    /// Таблица вся из цен: чужим её не предлагают (`SendKit.problem`), а здесь — последняя проверка.
    private func table() throws -> URL {
        guard recipient.money == .all || recipient.money == .prices && docEstimate != nil else { throw ClaudeError.api("там цены — только себе".tr) }
        let url: URL?
        if let docEstimate {
            url = DocEstimateExport.csv(docEstimate)
        } else {
            let rows = store.budgetItems.filter(\.included).map { [$0.title.tr, CSVTable.number($0.planned), CSVTable.number($0.actual)] }
            let header = ["Статья".tr, "План, ₽".tr, "Потрачено, ₽".tr]
            url = CSVTable.write(name: "Бюджет".tr + " — " + store.projectDisplayName, header: header, rows: rows)
        }
        guard let url else { throw Self.unmade }
        return url
    }

    private func planPictures() async throws -> [URL] {
        let rooms = HouseBuildBox(value: plans)
        return try await SendRunner.background {
            try rooms.value.map { plan in
                try Task.checkCancellation()
                let image = DrawingsPDF.planPicture(plan: plan, proposal: plan.chosenProposal, furniture: true)
                let url = ExportFiles.url(DrawingFileName.clean("План".tr + " — " + plan.name.tr) + ".jpg")
                guard let data = image.jpegData(compressionQuality: 0.9) else { throw Self.unmade }
                try data.write(to: url, options: .atomic)
                return url
            }
        }
    }

    private func dxf() async throws -> [URL] {
        var urls: [URL] = []
        for home in homes { urls += try await Self.dxf(home) }
        for plan in singles {
            try Task.checkCancellation()
            let design = plan.chosenProposal
            urls.append(try await PlanDXF.fileAsync(plan: plan, proposal: design, room: RoomKind.detect(plan: plan, proposal: design)))
        }
        return urls
    }

    /// Каждый этаж — своим чертежом: друг на друге их не прочитать.
    static func dxf(_ home: Apartment) async throws -> [URL] {
        let levels = home.levels
        var urls: [URL] = []
        for level in levels {
            try Task.checkCancellation()
            let title = levels.count > 1 ? home.name.tr + " · " + String(format: "Этаж %lld".tr, level + 1) : home.name
            let layout = levels.count > 1 ? ApartmentLayout(home, level: level) : home.layout
            urls.append(try await PlanDXF.fileAsync(apartment: layout, name: title))
        }
        return urls
    }

    private func ifc() async throws -> [URL] {
        let engineering = DrawingExport.engineering(store), address = store.passport.address
        var urls: [URL] = []
        for item in sources {
            let object = [store.projectDisplayName, item.name].filter { !$0.isEmpty }.joined(separator: ". ")
            let input = HouseBuildBox(value: (source: item.source, info: DrawingExport.info(object: object, address: address), engineering: engineering))
            urls.append(try await SendRunner.background {
                try DrawingExport.ifc(project: input.value.source.project(info: input.value.info, engineering: input.value.engineering))
            })
        }
        return urls
    }

    private var report: String {
        var input = ObjectReport.Input(name: store.projectDisplayName)
        input.address = store.passport.address
        input.area = store.passport.area
        let path = MaketPath.active(store), readiness = path.readiness
        input.ready = [readiness.title, readiness.note()].compactMap { $0 }.joined(separator: " · ")
        input.stages = MaketStage.allCases.map { (title: $0.title, done: path.isDone($0)) }
        input.budget = store.budgetItems.filter(\.included).map { ContractorKit.BudgetLine(title: $0.title, planned: $0.planned, actual: $0.actual) }
        input.last = store.diary.first.map { (date: $0.date.formatted(date: .abbreviated, time: .omitted), text: $0.text) }
        input.footer = Brand.shareFooter
        return ObjectReport.text(input, money: recipient.money, format: { CalculationEngine.money($0) })
    }

    // MARK: Ссылки

    func link(_ link: SendLink) async throws -> URL {
        switch link {
        case .walk:
            let pack = try await walk()
            return try await WalkShareLink.create(frames: pack.frames, title: name, rooms: pack.rooms, drawn: pack.drawn)
        case .model:
            // Снимок сделаем с самой модели: рендер вместо неё сбивает. Страница знает, что это комната или квартира.
            return try await ModelShare.upload(ModelGoods(title: name, plans: plans))
        case .page:
            let page = SendLink.page(for: kit)
            // Имя исполнителя и «подрядчику» — чтобы «Кто видит объект» сказал, что в ссылке видно.
            var to: String?
            switch page {
            case .assignee(let who): to = who
            case .contractor, .client: to = OpenLink.contractor
            case .designer: to = recipient == .designer ? OpenLink.designer : nil
            case .owner, .master: to = nil
            }
            return try await ObjectPageLink.create(title: store.projectDisplayName, text: ObjectKit.text(store: store, audience: page),
                                                   images: try await ObjectKit.pictures(store: store), to: to)
        }
    }

    /// Кадры прогулки по выбранному: нарисованные ИИ, а где их нет — виды из 3D, бесплатно. Этажи и отдельные комнаты — подряд.
    private func walk() async throws -> (frames: [PhotoTourFrame], rooms: [String], drawn: Bool) {
        var frames: [PhotoTourFrame] = [], rooms: [String] = [], drawn = true
        let parts = Self.walkParts(homes: homes, singles: singles, all: store.floorPlans)
        // На каждую часть — поровну кадров: иначе первая комната заняла бы всю ссылку.
        let share = max(2, WalkShareLink.limit / max(1, parts.count))
        for part in parts where frames.count < WalkShareLink.limit {
            try Task.checkCancellation()
            guard let pack = await WalkShareLink.frames(part.map, bodies: part.bodies, house: part.house, level: part.level, only: part.room) else { continue }
            let count = min(share, pack.frames.count, WalkShareLink.limit - frames.count)
            // Хоть одна часть — виды из 3D: страница «прогулкой по дизайну» себя не назовёт.
            drawn = drawn && pack.drawn
            frames += pack.frames.prefix(count)
            rooms += (0..<count).map { pack.rooms.indices.contains($0) ? pack.rooms[$0].tr : "" }
        }
        try Task.checkCancellation()
        guard !frames.isEmpty else { throw ClaudeError.api("Прогулка не собралась. Попробуйте ещё раз.".tr) }
        return (frames, rooms, drawn)
    }

    /// Что снимать для ссылки: этаж или одна его комната (`room`).
    private struct WalkPart {
        var map: WalkMap
        var bodies: [WallBody]
        var house: WalkHouse?
        var level = 0
        var room: UUID?
    }

    /// Этажи дома — вместе с домом, даже когда отправляют один: второй стоит на первом, а не на земле. `all` — все комнаты объекта.
    private static func walkParts(homes: [Apartment], singles: [FloorPlan], all: [FloorPlan]) -> [WalkPart] {
        var houses: [UUID: WalkHouse] = [:]
        for home in Apartment.group(all) { houses[home.id] = WalkHouse(apartment: home) }
        let floors = homes.flatMap { home -> [WalkPart] in
            guard let house = houses[home.id] else { return [WalkPart(map: WalkMap(layout: home.layout), bodies: home.layout.wallBodies())] }
            let levels = Set(home.levels)
            return house.floors.filter { levels.contains($0.level) }.map { WalkPart(map: $0.map, bodies: $0.bodies, house: house, level: $0.level) }
        }
        return floors + singles.map { plan in
            let layout = Apartment(id: plan.id, name: plan.name, rooms: [plan]).layout, map = WalkMap(layout: layout)
            // Комната верхнего этажа — на своём месте в доме: за окном двор внизу. Есть кадры ИИ этой комнаты — берём их.
            if let house = plan.apartmentID.flatMap({ houses[$0] }), let floor = house.floor(plan.level ?? 0), !house.isGround(floor.level),
               !PhotoTourStore.exists(PhotoTourStore.key(map)) {
                return WalkPart(map: floor.map, bodies: floor.bodies, house: house, level: floor.level, room: plan.id)
            }
            return WalkPart(map: map, bodies: layout.wallBodies())
        }
    }

    nonisolated static func walkLayouts(homes: [Apartment], singles: [FloorPlan]) -> [ApartmentLayout] {
        homes.flatMap { home in home.levels.count > 1 ? home.levels.map { ApartmentLayout(home, level: $0) } : [home.layout] }
            + singles.map { Apartment(id: $0.id, name: $0.name, rooms: [$0]).layout }
    }

    nonisolated private static var unmade: Error { ClaudeError.api("Не удалось собрать файл. Попробуйте ещё раз.".tr) }
}

// MARK: - Что уже есть: рендеры и прогулки

/// Рендеры и прогулки открытого объекта для «Отправить»: диск читается не на главном потоке.
@MainActor final class SendShelf: ObservableObject {
    /// Свежие первыми.
    @Published private(set) var renders: [FileEntry] = []
    /// Прогулки выбранного, у которых есть рендеры ИИ.
    @Published private(set) var walks = 0

    func load(_ store: AppStore) async {
        guard let object = store.activeProjectID else { return }
        var input = FilesCenter.input(store)
        input.objects.removeAll { $0.id != object }
        let box = HouseBuildBox(value: input)
        let found = await Task.detached(priority: .userInitiated) { () -> [FileEntry] in
            let all = FilesLibrary.list(FilesLibrary.scan(box.value), scope: .object(object), shelf: .pictures)
            let pictures = all.filter { entry in ["jpg", "jpeg", "png", "heic"].contains(entry.file?.pathExtension.lowercased() ?? "") }
            // Рендеры прогулок — только когда других нет: они уйдут прогулкой.
            let own = pictures.filter { !$0.minor }
            return FilesLibrary.sorted(own.isEmpty ? pictures : own)
        }.value
        guard !Task.isCancelled else { return }
        renders = found
    }

    func look(_ plans: [FloorPlan]) async {
        let box = HouseBuildBox(value: plans)
        let count = await Task.detached(priority: .utility) { () -> Int in
            let homes = Apartment.group(box.value).filter { $0.rooms.count > 1 }
            let inside = Set(homes.flatMap { $0.rooms.map(\.id) })
            let layouts = SendMaker.walkLayouts(homes: homes, singles: box.value.filter { !inside.contains($0.id) })
            return layouts.filter { PhotoTourStore.exists(PhotoTourStore.key(WalkMap(layout: $0))) }.count
        }.value
        guard !Task.isCancelled else { return }
        walks = count
    }

    /// Рендеры комнаты или этажа; `rooms` nil — всего объекта.
    func pictures(rooms: Set<UUID>?) -> [URL] {
        renders.filter { entry in rooms.map { own in entry.room.map(own.contains) ?? false } ?? true }.compactMap(\.file)
    }
}

// MARK: - Страница объекта ссылкой

/// Страница в браузере: размеры, материалы, этапы и задачи. Живёт 30 дней, закрыть раньше — «Кто видит объект».
enum ObjectPageLink {
    @MainActor static func create(title: String, text: String, images: [UIImage], to: String?, until: Date? = nil) async throws -> URL {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.api("Нет связи с сервером.".tr) }
        var request = AIServerConfig.request(base, "v1/share", method: "POST", timeout: 60)
        let shots = HouseBuildBox(value: Array(images.prefix(4)))
        let pictures = try await SendRunner.background { shots.value.compactMap { SupportCenter.jpeg($0)?.base64EncodedString() } }
        var body: [String: Any] = ["title": title, "text": text, "images": pictures]
        if let to { body["to"] = to }
        // Прежний сервер срока не знает: у ссылки останутся обычные 30 дней.
        if let until { body["until"] = AccessTerm.text(until) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ClaudeError.api("Нет интернета.".tr)
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let value = json["url"] as? String, let url = URL(string: value) else {
            throw ClaudeError.api((json["error"] as? String) ?? "Не получилось сделать ссылку.".tr)
        }
        return url
    }
}

// MARK: - Акт скрытых работ (PDF)

/// Акт освидетельствования скрытых работ: фото до закрытия с комнатой, стеной, датой съёмки и подписью; внизу — подписи
/// сторон. Всегда светлый — как на печати (цвета «бумаги» из Theme). Рисуется не на главном потоке: снимков бывает много.
enum HiddenWorksAct {
    fileprivate struct Shot {
        var file: URL?
        var place: String
        var caption: String
    }

    @MainActor static func pdf(photos: [ProjectPhoto], store: AppStore, title: String) async throws -> URL {
        let day: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }
        let shots = ActPhotos.sorted(photos, taken: { $0.takenAt }, added: { $0.createdAt }).map { photo -> Shot in
            let room = photo.roomID.flatMap { id in store.floorPlans.first { $0.id == id }?.name.tr }
            let place = [room, photo.wall.map(MaketWalls.title)].compactMap { $0 }.joined(separator: " · ")
            let date = ActPhotos.date(taken: photo.takenAt, added: photo.createdAt, day: day)
            return Shot(file: store.projectPhotoURL(photo), place: place.isEmpty ? "Объект".tr : place,
                        caption: [photo.caption, date].filter { !$0.isEmpty }.joined(separator: " · "))
        }
        let head = [store.projectDisplayName, store.passport.address, Date().formatted(date: .long, time: .omitted)].filter { !$0.isEmpty }.joined(separator: " · ")
        return try await SendRunner.background { try draw(shots, head: head, title: title) }
    }

    nonisolated private static func draw(_ shots: [Shot], head: String, title: String) throws -> URL {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let url = ExportFiles.url(DrawingFileName.clean("Акт скрытых работ".tr + " — " + title) + ".pdf")
        let ink = UIColor(Theme.paperInk), muted = UIColor(Theme.paperMuted), accent = UIColor(Theme.paperAccent)
        func attrs(_ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) -> [NSAttributedString.Key: Any] {
            [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        }
        func write(_ text: String, _ rect: CGRect, _ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) {
            (text as NSString).draw(in: rect, withAttributes: attrs(size, weight, color))
        }
        var stopped = false
        let width = page.width - margin * 2
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { context in
            context.beginPage()
            var y = margin
            write("Акт освидетельствования скрытых работ".tr, CGRect(x: margin, y: y, width: width, height: 50), 20, .semibold, ink)
            y += 52
            write(head, CGRect(x: margin, y: y, width: width, height: 20), 11, .regular, muted)
            y += 30
            if shots.isEmpty {
                write("Фото скрытых работ пока нет. Снимайте трассы, гидроизоляцию и армирование до закрытия — они попадут в акт.".tr,
                      CGRect(x: margin, y: y, width: width, height: 60), 12, .regular, ink)
                y += 70
            }
            let cell = (width - 16) / 2
            var column = 0
            for (index, shot) in shots.enumerated() {
                guard !Task.isCancelled else { stopped = true; return }
                if y + cell * 0.75 + 46 > page.height - 120 && column == 0 {
                    context.beginPage()
                    y = margin
                }
                let x = margin + CGFloat(column) * (cell + 16)
                let frame = CGRect(x: x, y: y, width: cell, height: cell * 0.75)
                autoreleasepool { picture(shot.file, in: frame, context.cgContext) }
                write("\(index + 1). " + shot.place, CGRect(x: x, y: frame.maxY + 4, width: cell, height: 16), 11, .bold, accent)
                write(shot.caption, CGRect(x: x, y: frame.maxY + 20, width: cell, height: 24), 9, .regular, muted)
                column += 1
                if column == 2 { column = 0; y = frame.maxY + 52 }
            }
            if column == 1 { y += cell * 0.75 + 52 }
            if y > page.height - 120 { context.beginPage() }
            write("Работы выполнены и приняты к закрытию.".tr + "\n\n" + "Прораб ____________________      Заказчик ____________________".tr,
                  CGRect(x: margin, y: page.height - 110, width: width, height: 60), 11, .regular, ink)
            write(String(format: "Подготовлено в приложении «%@»".tr, Brand.name), CGRect(x: margin, y: page.height - 34, width: width, height: 14), 8, .regular, muted)
        }
        if stopped { throw CancellationError() }
        return url
    }

    /// Снимок по ширине ячейки, лишнее обрезано. Уменьшаем до размера печати: файл из сорока снимков иначе не отправить.
    nonisolated private static func picture(_ file: URL?, in frame: CGRect, _ context: CGContext) {
        guard let file, let image = UIImage(contentsOfFile: file.path), image.size.width > 0, image.size.height > 0 else { return }
        let small = image.preparingThumbnail(of: fitted(image.size, side: 1100)) ?? image
        context.saveGState()
        defer { context.restoreGState() }
        UIBezierPath(roundedRect: frame, cornerRadius: 8).addClip()
        let scale = max(frame.width / small.size.width, frame.height / small.size.height)
        let size = CGSize(width: small.size.width * scale, height: small.size.height * scale)
        small.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
    }

    nonisolated private static func fitted(_ size: CGSize, side: CGFloat) -> CGSize {
        let scale = min(1, side / max(size.width, size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

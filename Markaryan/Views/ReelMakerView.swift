import SwiftUI
import UIKit
import AVKit
import Photos
import PhotosUI

// MARK: - «Видео для заказчика»: вертикальный или горизонтальный ролик одной кнопкой
// Кадры — все рендеры этого объекта, прогулки и фото объекта, новые первыми (своих нет — вшитый пример «Дом в соснах»),
// голос за кадром, субтитры, смета и контакты. Сборка — ReelComposer (не на главном потоке), сценарий — ReelScriptBuilder.

/// Картинка, которую можно поставить в ролик.
struct ReelCandidate: Identifiable {
    let id: String
    var title: String
    var kind: ReelStill.Kind
    var asset: ReelAsset
    var thumb: CGImage? = nil
    var failed = false
    /// Когда сделан: новые — первыми.
    var date = Date.distantPast
    /// Главное на картинке, резкость и яркость: считает iPhone, пока грузятся миниатюры.
    var focus = (x: 0.5, y: 0.5)
    var sharpness = 0.0
    var light = 0.5
    /// Маленький серый отпечаток: одна и та же картинка из двух мест показывается один раз.
    var print: [UInt8] = []

    var aspect: Double {
        guard let thumb, thumb.height > 0 else { return 4.0 / 3.0 }
        return Double(thumb.width) / Double(thumb.height)
    }
}

/// Что собираем: фильм об объекте или «было и стало» за 10 секунд.
enum ReelFilm: String, Hashable { case story, compare }

/// Откуда кадры: свой проект или вшитый пример.
enum ReelSourceKind: String, Hashable { case project, demo }

/// Состояние экрана: выбор, сборка, готовый ролик.
@MainActor final class ReelMakerModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case rendering(Double, ReelComposer.Stage)
        case done(URL)
        case failed(String)
    }

    @Published var source: ReelSourceKind = .demo
    @Published var candidates: [ReelCandidate] = []
    /// Выбранные кадры — в порядке показа.
    @Published var selected: [String] = []
    @Published var film = ReelFilm.story
    /// «Было и стало»: два снимка одного места.
    @Published var before: ReelCandidate?
    @Published var after: ReelCandidate?
    /// Пример или пара из «Дизайна по фото» — встаёт сама, пока человек не выбрал своё.
    @Published private(set) var pairIsDemo = false
    @Published var format: ReelFormat = .vertical
    @Published var language: ReelLanguage = .app(AppLanguage.code)
    @Published var music = ReelMusic.calm
    /// Свои слова вместо готового рассказа.
    @Published var words: [String: String] = [:]
    /// Готовые форматы одного ролика и тот, что собирается сейчас.
    @Published private(set) var films: [ReelFormat: URL] = [:]
    @Published private(set) var making: ReelFormat?
    /// Не собрались: на кнопке — «ещё раз».
    @Published private(set) var missed: Set<ReelFormat> = []
    /// Ролик в остальных форматах и голос к нему.
    private var rest: [ReelComposer.Request] = []
    private var voice: ReelComposer.Voice = [:]
    /// Кадры и порядок выбрал человек — сами больше не переставляем.
    private var touched = false
    @Published var voiceOver = true
    @Published var captions = true
    /// Сумму увидит любой, кому перешлют ролик, — включают сами.
    @Published var showEstimate = false
    @Published var showContacts = true
    @Published var voiceID: String? = nil
    @Published var phase: Phase = .idle
    @Published var storyboard: [UIImage] = []
    @Published var saveState: String? = nil
    @Published private(set) var isSaving = false

    static let maxStills = 8
    private var job: Task<Void, Never>?
    /// Номер текущей сборки: отменённая сборка не трогает экран, даже если её ответ пришёл позже новой.
    private var run = 0
    private var ownFacts = ReelFacts(name: "")
    private(set) var hasOwnStills = false
    private var loading: Task<Void, Never>?
    /// Номер раскадровки: рисуется не на главном потоке, устаревшая на экран не попадёт.
    private var drawing = 0

    var isRendering: Bool { if case .rendering = phase { return true } else { return false } }

    // MARK: Источники

    func load(store: AppStore, preferDemo: Bool) {
        let own = Self.projectCandidates(store)
        hasOwnStills = !own.isEmpty
        ownFacts = Self.projectFacts(store)
        plans = store.floorPlans
        let useDemo = preferDemo || own.isEmpty
        setSource(useDemo ? .demo : .project, own: own)
    }

    func switchSource(_ kind: ReelSourceKind, store: AppStore) {
        guard kind != source else { return }
        setSource(kind, own: Self.projectCandidates(store))
    }

    private func setSource(_ kind: ReelSourceKind, own: [ReelCandidate]) {
        source = kind
        candidates = kind == .demo ? Self.demoCandidates() : own
        selected = Array(candidates.prefix(6).map(\.id))
        touched = false
        storyboard = []
        drawing += 1
        loadThumbs()
    }

    /// По четыре за раз: полсотни снимков сразу не дали бы прокрутить экран.
    private func loadThumbs() {
        loading?.cancel()
        let list = candidates
        loading = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for (index, item) in list.enumerated() {
                    if index >= 4 { _ = await group.next() }
                    guard !Task.isCancelled else { return }
                    group.addTask { [weak self] in await self?.loadThumb(item) }
                }
            }
        }
    }

    private func loadThumb(_ item: ReelCandidate) async {
        let image = await item.asset.image(maxPixel: 520)
        var look: (print: [UInt8], quality: (luminance: Double, sharpness: Double)?, focus: (x: Double, y: Double))?
        if let image {
            let measured = await Task.detached(priority: .userInitiated) { (Self.print(image), PhotoQuality.measure(image)) }.value
            look = (measured.0, measured.1, await ReelFocusFinder.focus(image))
        }
        guard !Task.isCancelled, let index = candidates.firstIndex(where: { $0.id == item.id }) else { return }
        let before = shown.map(\.id)
        // Не открылась или та же картинка уже есть (рендер лежит и в презентации, и в файлах) — не показываем.
        if let image, let look, !candidates.contains(where: { $0.id != item.id && !$0.failed && !$0.print.isEmpty && Self.same($0.print, look.print) }) {
            candidates[index].thumb = image
            candidates[index].print = look.print
            candidates[index].focus = look.focus
            candidates[index].sharpness = look.quality?.sharpness ?? 0
            candidates[index].light = look.quality?.luminance ?? 0.5
        } else {
            candidates[index].failed = true
            selected.removeAll { $0 == item.id }
        }
        chooseBest()
        let now = shown.map(\.id)
        if now != before || now.contains(item.id) { refreshStoryboard() }
    }

    /// Все миниатюры на месте — лучшие кадры выбраны сами: резкие, светлые, разные комнаты. В примере порядок уже хорош.
    private func chooseBest() {
        guard source == .project, !touched, candidates.allSatisfy({ $0.failed || $0.thumb != nil }) else { return }
        let shots = candidates.filter { !$0.failed }.map { item in
            ReelPick.Shot(id: item.id, sharpness: item.sharpness, light: item.light, print: item.print, place: item.title, photo: item.kind == .photo)
        }
        let best = ReelPick.best(shots)
        if !best.isEmpty { selected = best }
    }

    /// 16 × 16 серых точек.
    nonisolated static func print(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 256)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return true
        }
        return drawn ? pixels : []
    }

    /// Один и тот же снимок, пережатый по‑разному, отличается на пару тонов; другой стиль той же комнаты — заметно больше.
    nonisolated static func same(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return false }
        return zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } < a.count * 2
    }

    // MARK: Выбор и порядок

    func toggle(_ id: String) {
        touched = true
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
        } else if selected.count < Self.maxStills {
            selected.append(id)
        } else {
            Haptics.warning()
            return
        }
        Haptics.selection()
        refreshStoryboard()
    }

    func move(_ id: String, by step: Int) {
        guard let index = selected.firstIndex(of: id) else { return }
        let target = index + step
        guard selected.indices.contains(target) else { return }
        touched = true
        selected.swapAt(index, target)
        Haptics.selection()
        refreshStoryboard()
    }

    var chosen: [ReelCandidate] {
        selected.compactMap { id in candidates.first { $0.id == id && !$0.failed } }
    }

    // MARK: Сценарий

    var facts: ReelFacts {
        var facts = source == .demo ? ReelFacts.pineHouse(language) : ownFacts
        let profile = ProposalProfileStore.shared.profile
        facts.company = profile.company
        facts.phone = profile.phone
        facts.website = profile.website.isEmpty ? profile.email : profile.website
        return facts
    }

    var options: ReelOptions {
        var options = ReelOptions()
        options.format = format
        options.language = language
        options.voiceOver = voiceOver
        options.captions = captions
        options.showEstimate = showEstimate
        options.showContacts = showContacts
        options.imperial = Units.imperial
        options.words = words
        return options
    }

    /// Планы объекта: рассказ знает площадь, пол и стены комнаты на кадре.
    private var plans: [FloorPlan] = []

    private func still(_ item: ReelCandidate) -> ReelStill {
        ReelStill(id: item.id, title: item.title, kind: item.kind, aspect: item.aspect, focusX: item.focus.x, focusY: item.focus.y, note: note(item))
    }

    /// Что сказать о комнате: только то, что есть в плане и дизайне. Материалы и мебель называем на языке приложения и по‑русски.
    private func note(_ item: ReelCandidate) -> ReelRoomNote? {
        guard source == .project, item.kind != .photo, !item.title.isEmpty else { return nil }
        guard let plan = ReelPick.room(on: item.title, names: plans.map { [$0.name, $0.name.tr] }).map({ plans[$0] }) else { return nil }
        var note = ReelRoomNote(area: plan.area)
        let same = language == .app(AppLanguage.code)
        guard same || language == .ru, let design = plan.proposals.last else { return note }
        func say(_ text: String) -> String { same ? text.tr : text }
        note.floor = say(design.floor.material)
        note.walls = say(design.walls.material.replacingOccurrences(of: "Краска: ", with: ""))
        var things: [String] = []
        for thing in design.furniture where !things.contains(say(thing.name)) { things.append(say(thing.name)) }
        note.things = Array(things.prefix(3))
        return note
    }

    var script: ReelScript { script(format) }

    private func script(_ format: ReelFormat) -> ReelScript {
        var options = options
        options.format = format
        if film == .compare, let before, let after {
            return ReelScriptBuilder.compare(facts: facts, before: still(before), after: still(after), options: options)
        }
        return ReelScriptBuilder.build(facts: facts, stills: chosen.map(still), options: options)
    }

    /// Кадры этого ролика.
    private var shown: [ReelCandidate] { film == .compare ? [before, after].compactMap { $0 } : chosen }
    var canMake: Bool { film == .compare ? before != nil && after != nil : !chosen.isEmpty }

    // MARK: Было и стало

    /// Пара сама: последний «Дизайн по фото» — снимок и любимый вариант; нет — пример.
    func fillPair() {
        guard before == nil, after == nil else { return }
        for item in PhotoDesignLibrary.all().prefix(5) {
            let folder = PhotoDesignLibrary.directory(item.id)
            guard let name = item.kept ?? item.versions.last else { continue }
            let was = folder.appendingPathComponent("source.jpg"), now = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: was.path), FileManager.default.fileExists(atPath: now.path) else { continue }
            setPair(before: was, after: now)
            return
        }
        guard let was = Self.assetFile("room-before"), let now = Self.assetFile("room-after") else { return }
        setPair(before: was, after: now, demo: true)
    }

    func setPair(before was: URL?, after now: URL?, demo: Bool = false) {
        // Один снимок свой, а второй ещё из примера — пример уходит: чужое «стало» к своему «было» не подходит.
        if pairIsDemo, !demo { before = nil; after = nil }
        pairIsDemo = demo
        if let was { before = ReelCandidate(id: "pair-before", title: "", kind: .photo, asset: .file(was)) }
        if let now { after = ReelCandidate(id: "pair-after", title: "", kind: .interior, asset: .file(now)) }
        Task {
            if was != nil { await self.prepare(\.before) }
            if now != nil { await self.prepare(\.after) }
            self.refreshStoryboard()
        }
    }

    private func prepare(_ side: ReferenceWritableKeyPath<ReelMakerModel, ReelCandidate?>) async {
        guard let asset = self[keyPath: side]?.asset, let image = await asset.image(maxPixel: 520) else { return }
        let focus = await ReelFocusFinder.focus(image)
        guard self[keyPath: side]?.asset == asset else { return }
        self[keyPath: side]?.thumb = image
        self[keyPath: side]?.focus = focus
    }

    /// Снимок из «Фото» — в свою папку: ролику нужен файл.
    static func keep(_ image: UIImage, name: String) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ReelStills", isDirectory: true)
        let url = dir.appendingPathComponent(name + "-" + UUID().uuidString.prefix(6) + ".jpg")
        guard let data = image.jpegData(compressionQuality: 0.92) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    private static func assetFile(_ name: String) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ReelStills", isDirectory: true)
        let url = dir.appendingPathComponent(name + ".jpg")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let data = UIImage(named: name)?.jpegData(compressionQuality: 0.92) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    var canMakeEstimate: Bool { facts.hasEstimate }
    var canShowContacts: Bool { facts.hasContacts }

    func refreshStoryboard() {
        let chosen = shown
        drawing += 1
        if chosen.isEmpty { storyboard = []; return }
        guard chosen.allSatisfy({ $0.thumb != nil }) else { return }
        let script = self.script, turn = drawing
        let images: [CGImage?] = script.stills.map { still in chosen.first { $0.id == still.id }?.thumb }
        let input = HouseBuildBox(value: (script: script, images: images, mark: UIImage(named: "BrandMark"), logo: showContacts ? ProposalProfileStore.shared.logo : nil,
                                          width: CGFloat(format == .horizontal ? 300 : 180)))
        Task {
            let posters = await Task.detached(priority: .userInitiated) {
                ReelComposer.posters(input.value.script, images: input.value.images, mark: input.value.mark, logo: input.value.logo, width: input.value.width)
            }.value
            if turn == self.drawing { self.storyboard = posters }
        }
    }

    // MARK: Сборка

    func start() {
        guard !isRendering, canMake else { return }
        let chosen = shown
        // Первым — тот формат, что на экране, следом сами собираются остальные два.
        let order = [format] + ReelFormat.allCases.filter { $0 != format }
        let requests = order.map { format -> ReelComposer.Request in
            let script = self.script(format)
            let assets: [ReelAsset?] = script.stills.map { still in chosen.first { $0.id == still.id }?.asset }
            return ReelComposer.Request(script: script, assets: assets, voiceOver: voiceOver, voiceIdentifier: voiceID,
                                        nika: voiceID == nil && language == .app(AppLanguage.code), music: music,
                                        mark: UIImage(named: "BrandMark"),
                                        logo: showContacts ? ProposalProfileStore.shared.logo : nil,
                                        fileName: film == .compare ? "Было и стало".tr : facts.name)
        }
        let request = requests[0]
        saveState = nil
        films = [:]
        missed = []
        phase = .rendering(0, .voice)
        ScreenAwake.hold("reel")
        run += 1
        let current = run
        job = Task { [weak self] in
            do {
                let voice = await ReelComposer.record(request) { value in
                    Task { @MainActor [weak self] in
                        guard let self, self.run == current, self.isRendering else { return }
                        self.phase = .rendering(value * 0.12, .voice)
                    }
                }
                try Task.checkCancellation()
                let url = try await ReelComposer.render(request, voice: voice) { value, stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.run == current, self.isRendering else { return }
                        self.phase = .rendering(value, stage)
                    }
                }
                guard let self, self.run == current, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                ScreenAwake.release("reel")
                Haptics.success()
                // Как остальные видео приложения — копией в «Мои файлы»: «Назад» не теряет готовый ролик.
                self.keep(url, request)
                self.phase = .done(url)
                self.voice = voice
                self.rest = Array(requests.dropFirst())
                self.makeRest()
            } catch {
                guard let self, self.run == current else { return }
                ScreenAwake.release("reel")
                if error is CancellationError || Task.isCancelled {
                    self.phase = .idle
                } else {
                    Haptics.warning()
                    self.phase = .failed("Не получилось собрать видео. Попробуйте ещё раз.".tr)
                }
            }
        }
    }

    /// В «Видео» лягут три файла: по имени видно, какой для чего.
    private func keep(_ url: URL, _ request: ReelComposer.Request) {
        MyFiles.add(file: url, to: .videos, title: request.fileName.prefix(44) + " · " + request.script.format.title.tr)
        films[request.script.format] = url
    }

    /// Тот же ролик в остальных форматах: первый уже можно смотреть и отправлять, эти появляются рядом. `first` — какой попросили.
    func makeRest(first: ReelFormat? = nil) {
        guard making == nil, case .done = phase else { return }
        var queue = rest.filter { films[$0.script.format] == nil }
        if let index = queue.firstIndex(where: { $0.script.format == first }) { queue.insert(queue.remove(at: index), at: 0) }
        guard !queue.isEmpty else { return }
        missed = []
        making = queue[0].script.format
        // Экран погаснет — iOS остановит сборку.
        ScreenAwake.hold("reel")
        let current = run, voice = voice
        job = Task { [weak self] in
            for request in queue {
                guard let self, self.run == current else { return }
                self.making = request.script.format
                let url = try? await ReelComposer.render(request, voice: voice, progress: { _, _ in })
                guard self.run == current else {
                    if let url { try? FileManager.default.removeItem(at: url) }
                    return
                }
                if let url { self.keep(url, request) } else { self.missed.insert(request.script.format) }
            }
            self?.making = nil
            ScreenAwake.release("reel")
        }
    }

    /// Ушли со страницы: готовый ролик остаётся, остальные форматы дособерутся, когда вернутся.
    func stopRest() {
        guard making != nil else { return }
        run += 1
        job?.cancel()
        making = nil
        ScreenAwake.release("reel")
    }

    /// Показать готовый формат.
    func show(_ format: ReelFormat) {
        guard let url = films[format] else { return }
        self.format = format
        phase = .done(url)
    }

    func cancel() {
        run += 1
        making = nil
        job?.cancel()
        job = nil
        ScreenAwake.release("reel")
        phase = .idle
    }

    func reset() {
        stopRest()
        for url in films.values { try? FileManager.default.removeItem(at: url) }
        films = [:]
        rest = []
        missed = []
        phase = .idle
        saveState = nil
    }

    func saveToPhotos(_ url: URL) {
        guard !isSaving else { return }
        isSaving = true
        saveState = "Сохраняем…".tr
        Task {
            defer { isSaving = false }
            // Только «добавить в Фото» — доступ к библиотеке не нужен; спрашиваем в момент первого сохранения.
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                Haptics.warning()
                saveState = "Нет доступа к «Фото». Разрешите в Настройках iPhone.".tr
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                Haptics.success()
                saveState = "Сохранено в «Фото».".tr
            } catch {
                Haptics.warning()
                saveState = "Не получилось сохранить видео.".tr
            }
        }
    }

    // MARK: Кадры проекта

    static func projectCandidates(_ store: AppStore) -> [ReelCandidate] {
        var out: [ReelCandidate] = []
        func made(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        // 0. Все рендеры объекта: студия, «Дизайн по фото», фасад, кадры из прогулки — они сами ложатся в файлы.
        for item in MyFiles.items() where (item.section == .renders || item.section == .walks) && !item.isVideo {
            guard DataLedger.project(of: .myFile, key: MyFileKey.from(item.url)) == store.activeProjectID else { continue }
            out.append(ReelCandidate(id: "file-\(item.url.lastPathComponent)", title: fileTitle(item.url), kind: .interior, asset: .file(item.url), date: item.date))
        }
        // 1. Рендеры клиентских презентаций.
        if let root = try? AppStore.presentationsFolder() {
            for plan in store.floorPlans {
                for proposal in plan.proposals {
                    guard let saved = proposal.presentation else { continue }
                    for (index, picture) in saved.pictures.enumerated() {
                        let url = root.appendingPathComponent(saved.folder, isDirectory: true).appendingPathComponent(picture.file)
                        guard FileManager.default.fileExists(atPath: url.path) else { continue }
                        let title = picture.title.isEmpty ? plan.name : picture.title
                        out.append(ReelCandidate(id: "pres-\(proposal.id.uuidString)-\(index)", title: title, kind: .interior, asset: .file(url), date: made(url)))
                    }
                }
            }
        }
        // 2. Кадры сохранённых фото‑прогулок (по три с прогулки).
        let walks = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoTours", isDirectory: true)
        // Только прогулки этого объекта: кадры чужой квартиры в ролик клиенту не попадают.
        // У старых прогулок (до журнала) хозяина нет — узнаём их по ключам своих комнат; считаем ключи, только если такие есть.
        let saved = PhotoTourStore.saved().map { (walk: $0, owner: DataLedger.project(of: .walk, key: $0.key)) }
        let own = saved.contains { $0.owner == nil } ? Set(DataDeletionCenter.derivedKeys(store.floorPlans).walks) : []
        let mine = saved.filter { entry in
            entry.owner.map { $0 == store.activeProjectID } ?? own.contains(entry.walk.key)
        }.map(\.walk)
        for walk in mine.prefix(3) {
            let dir = walks.appendingPathComponent(walk.key, isDirectory: true)
            let picks = walk.frames <= 3 ? Array(0..<walk.frames) : [0, walk.frames / 2, walk.frames - 1]
            for index in picks {
                let url = dir.appendingPathComponent("\(index).jpg")
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                let room = walk.rooms.indices.contains(index) ? walk.rooms[index] : walk.title
                out.append(ReelCandidate(id: "walk-\(walk.key)-\(index)", title: room, kind: .walk, asset: .file(url), date: walk.date))
            }
        }
        // 3. Фото объекта.
        for photo in store.projectPhotos.prefix(12) {
            guard let url = store.projectPhotoURL(photo) else { continue }
            out.append(ReelCandidate(id: "photo-\(photo.id.uuidString)", title: photo.caption, kind: .photo, asset: .file(url), date: made(url)))
        }
        // Новые первыми; фото объекта — после рендеров. Рендеров — последние полсотни: больше не удержит память.
        let sorted = out.enumerated().sorted { a, b in a.element.date == b.element.date ? a.offset < b.offset : a.element.date > b.element.date }.map(\.element)
        return sorted.filter { $0.kind != .photo }.prefix(48) + sorted.filter { $0.kind == .photo }
    }

    /// «2026-07-12 10-31-05 Кухня 3F2A.jpg» → «Кухня».
    static func fileTitle(_ url: URL) -> String {
        var words = url.deletingPathExtension().lastPathComponent.split(separator: " ").map(String.init)
        if words.count > 3, words[0].count == 10, words[1].count == 8 { words.removeFirst(2); words.removeLast() }
        return words.joined(separator: " ")
    }

    static func projectFacts(_ store: AppStore) -> ReelFacts {
        let passport = store.passport
        let plans = store.floorPlans
        var facts = ReelFacts(name: passport.name.trimmingCharacters(in: .whitespacesAndNewlines))
        if facts.name.isEmpty { facts.name = "Мой объект".tr }
        let typed = Double(passport.area.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) })
        let measured = plans.reduce(0) { $0 + $1.area }
        if let typed, typed > 0 { facts.area = typed } else if measured > 1 { facts.area = measured }
        if !plans.isEmpty { facts.rooms = plans.count }
        let levels = Set(plans.map { $0.level ?? 0 }).count
        if levels > 1 { facts.floors = levels }
        let guess = store.kindGuess
        switch guess.isSure ? guess.kind : nil {
        case .house?: facts.kind = .house
        case .premises?: facts.kind = .project
        default: facts.kind = plans.count > 1 ? .apartment : plans.count == 1 ? .room : .project
        }
        facts.style = plans.lazy.compactMap(\.chosenProposal).first { !$0.style.isEmpty }?.style
        let budget = store.budgetItems.filter { $0.included && $0.planned > 0 }
        let total = budget.reduce(0) { $0 + $1.planned }
        if total >= 1 {
            facts.estimateTotal = total
            facts.sections = budget.sorted { $0.planned > $1.planned }.prefix(5)
                .map { ReelFacts.Section(title: $0.title.tr, amount: $0.planned) }
        }
        return facts
    }

    // MARK: Пример «Дом в соснах»

    static func demoCandidates() -> [ReelCandidate] {
        var out: [ReelCandidate] = []
        if let url = pinesHeroFile() {
            out.append(ReelCandidate(id: "demo-pines", title: "Фасад".tr, kind: .exterior, asset: .file(url)))
        }
        let houseTitles = ["Вид с участка", "Вход и терраса", "Дом в соснах"]
        for index in 0..<3 {
            guard let url = Bundle.main.url(forResource: "demo-house-\(index)", withExtension: "jpg") else { continue }
            out.append(ReelCandidate(id: "demo-house-\(index)", title: houseTitles[index].tr, kind: .exterior, asset: .file(url)))
        }
        let map = WalkMap(layout: DemoContent.apartment().layout)
        let poses = DemoContent.tourPoses(map)
        for index in 0..<5 {
            guard let url = Bundle.main.url(forResource: "demo-apt-\(index)", withExtension: "jpg") else { continue }
            var title = ""
            if poses.indices.contains(index), map.rooms.indices.contains(poses[index].room) { title = map.rooms[poses[index].room].name }
            out.append(ReelCandidate(id: "demo-apt-\(index)", title: title, kind: .interior, asset: .file(url)))
        }
        if let video = DemoCine.video("demo-walk") {
            out.append(ReelCandidate(id: "demo-walk-a", title: "Видеоролик прогулки".tr, kind: .walk, asset: .videoFrame(video, seconds: 3)))
            out.append(ReelCandidate(id: "demo-walk-b", title: "Видеоролик прогулки".tr, kind: .walk, asset: .videoFrame(video, seconds: 9)))
        }
        // Сначала дом снаружи, потом комнаты — так ролик начинается с главного кадра.
        return out
    }

    /// Рендер «Дом в соснах» лежит в каталоге ассетов — для ролика нужен файл.
    private static func pinesHeroFile() -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ReelStills", isDirectory: true)
        let url = dir.appendingPathComponent("demo-pines-hero.jpg")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let data = UIImage(named: "DemoPinesHero")?.jpegData(compressionQuality: 0.92) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }
}

// MARK: - Экран

struct ReelMakerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @StateObject private var model = ReelMakerModel()
    @State private var loaded = false
    /// Пример включился сам (своих кадров нет): при возврате на экран кадры перечитываются.
    @State private var autoDemo = false
    @State private var player: AVPlayer?
    private let preferDemo: Bool
    private let startFormat: ReelFormat

    /// «Было и стало» с готовой парой снимков.
    private let pair: (before: UIImage, after: UIImage)?
    private let startFilm: ReelFilm
    @State private var showSetup = false
    @State private var showWords = false
    @State private var picking: Side?
    @State private var picked: PhotosPickerItem?
    private enum Side: String, Identifiable { case before, after; var id: String { rawValue } }

    /// demo — сразу пример «Дом в соснах»; иначе свой проект, если в нём хватает кадров.
    init(demo: Bool = false, format: ReelFormat = .vertical, film: ReelFilm = .story, pair: (before: UIImage, after: UIImage)? = nil) {
        preferDemo = demo
        startFormat = format
        self.pair = pair
        startFilm = pair == nil ? film : .compare
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                switch model.phase {
                case .done(let url): resultSection(url)
                case .rendering(let value, let stage): renderingSection(value, stage)
                default: setupSections
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .screenBackground()
        .pageTitle("Видео для заказчика").helperScreen("Видео для заказчика")
        .maketPinned { bottomBar }
        .onAppear {
            guard !loaded else { refreshOnReturn(); return }
            loaded = true
            model.format = startFormat
            model.film = startFilm
            model.music = startFilm == .compare ? .bright : .calm
            model.load(store: store, preferDemo: preferDemo)
            if let pair { model.setPair(before: ReelMakerModel.keep(pair.before, name: "before"), after: ReelMakerModel.keep(pair.after, name: "after")) } else { model.fillPair() }
            autoDemo = !preferDemo && model.source == .demo
        }
        .onDisappear {
            if model.isRendering { model.cancel() } else { model.stopRest() }
            player?.pause()
            VoiceSession.shared.end(.video)
        }
        .onChange(of: model.phase) { _, phase in
            if case .done(let url) = phase {
                // Голос за кадром слышен и при выключенном звонке.
                try? VoiceSession.shared.begin(.video)
                let next = AVPlayer(url: url)
                player = next
                next.play()
            } else {
                showSetup = false
                player?.pause()
                player = nil
                VoiceSession.shared.end(.video)
            }
        }
    }

    /// Возврат с экрана фото объекта или реквизитов: подхватить новые кадры и контакты.
    private func refreshOnReturn() {
        // Переключатель «Контакты» читает реквизиты при перерисовке.
        model.objectWillChange.send()
        if case .done = model.phase {
            try? VoiceSession.shared.begin(.video)
            model.makeRest()
        }
        guard autoDemo, model.source == .demo else { return }
        // Пример перезагружаем, только если у объекта появились свои кадры: иначе выбор и порядок кадров сбросятся.
        if case .idle = model.phase, !ReelMakerModel.projectCandidates(store).isEmpty {
            model.load(store: store, preferDemo: false)
            autoDemo = model.source == .demo
        }
    }

    // MARK: Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.film == .compare ? "Два снимка одного места, шторка и музыка — ролик на 10 секунд." : "Лучшие кадры, музыка, титры и рассказ — ролик собирается сам. Бесплатно, на вашем iPhone.").font(.body)
                .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Настройка

    @ViewBuilder private var setupSections: some View {
        if case .failed(let message) = model.phase {
            DesignFailureCard(text: message, retry: { model.start() })
        }
        PillSegmented(selection: $model.film, segments: [PillSegment("Фильм", value: ReelFilm.story, icon: "film"),
                                                         PillSegment("Было и стало", value: ReelFilm.compare, icon: "rectangle.lefthalf.inset.filled")], style: .neutral)
            .onChange(of: model.film) { _, value in
                model.music = value == .compare ? .bright : .calm
                model.refreshStoryboard()
            }
        if model.film == .compare { pairCard }
        if !model.storyboard.isEmpty { storyboardCard }
        // Всё уже выбрано — настройки открывает тот, кому они нужны.
        Button { withAnimation(.snappy) { showSetup.toggle() } } label: {
            HStack {
                Text("Настроить").font(.headline).foregroundStyle(Theme.ink)
                Text(verbatim: summary).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).rotationEffect(.degrees(showSetup ? 180 : 0)).accessibilityHidden(true)
            }
            .padding(16).frame(minHeight: 56).contentShape(Rectangle()).softCard()
        }
        .buttonStyle(.plain)
        if showSetup {
            formatCard
            if model.film == .story {
                if model.hasOwnStills { sourcePicker }
                stillsCard
            }
            optionsCard
            wordsCard
        } else if model.film == .story, model.source == .demo {
            demoNote.padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    /// «Спокойная музыка, рассказ, 6 кадров».
    private var summary: String {
        // Музыку видно внутри: втроём слова в строку не помещались.
        var parts: [String] = []
        if model.film != .story || !model.voiceOver { parts.append(model.music.title.tr) }
        if model.film == .story {
            if model.voiceOver { parts.append("рассказ".tr) }
            parts.append(String(format: "кадров: %lld".tr, model.chosen.count))
        }
        return parts.joined(separator: ", ").lowercased()
    }

    private var pairCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                pairTile("Было", model.before, .before)
                pairTile("Стало", model.after, .after)
            }
            Text(model.pairIsDemo ? "Это пример. Нажмите на снимок и выберите свой." : "Нажмите на снимок, чтобы заменить. Лучше, когда оба сняты с одного места.").captionStyle()
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).softCard()
        .photosPicker(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }), selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in take(item) }
    }

    @State private var target = Side.before

    private func pairTile(_ title: String, _ item: ReelCandidate?, _ side: Side) -> some View {
        Button { Haptics.tap(); target = side; picking = side } label: {
            Theme.panelRaised.aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    if let thumb = item?.thumb { Image(decorative: thumb, scale: 1).resizable().scaledToFill() } else {
                        Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.photoTag, in: Capsule()).padding(8)
                }
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(Text(String(format: "%@: выбрать снимок".tr, title.tr)))
    }

    private func take(_ item: PhotosPickerItem?) {
        guard let item else { return }
        let side = target
        picked = nil
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = PhotoQuality.downsample(data),
                  let url = ReelMakerModel.keep(image, name: side.rawValue) else { Haptics.warning(); return }
            model.setPair(before: side == .before ? url : nil, after: side == .after ? url : nil)
        }
    }

    /// Рассказ словами: у каждой сцены свой текст, его можно сказать по‑своему.
    private var wordsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy) { showWords.toggle() } } label: {
                HStack {
                    Text("Сказать своими словами").font(.cardTitle).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).rotationEffect(.degrees(showWords ? 180 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showWords {
                ForEach(model.script.scenes.filter { $0.kind != .cta }, id: \.key) { scene in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: sceneTitle(scene)).captionStyle()
                        WishField(example: scene.kind == .compare ? "Например: кухня за три недели".tr : scene.narration, text: words(scene))
                    }
                }
            }
        }
        .padding(16).softCard()
    }

    private func words(_ scene: ReelScene) -> Binding<String> {
        Binding(get: { model.words[scene.key] ?? scene.narration }, set: { model.words[scene.key] = $0 })
    }

    private func sceneTitle(_ scene: ReelScene) -> String {
        switch scene.kind {
        case .title: return "Начало".tr
        case .estimate: return "Смета".tr
        case .compare: return "Было и стало".tr
        default: return scene.headline.isEmpty ? "Кадр".tr : scene.headline
        }
    }

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Какой формат первым", inCard: true)
            PillSegmented(selection: $model.format, segments: [
                PillSegment(ReelFormat.vertical.title, value: ReelFormat.vertical, icon: "rectangle.portrait"),
                PillSegment(ReelFormat.square.title, value: ReelFormat.square, icon: "square"),
                PillSegment(ReelFormat.horizontal.title, value: ReelFormat.horizontal, icon: "rectangle")
            ], style: .neutral)
            .onChange(of: model.format) { _, _ in model.refreshStoryboard() }
            // Собираются все три: здесь — какой готов первым.
            Text("Соберутся все три. Этот будет готов первым.")
                .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.caption)
                Text(verbatim: durationLine).font(.captionMedium).monospacedDigit()
            }
            .foregroundStyle(Theme.muted)
        }
        .padding(16).softCard()
    }

    private var durationLine: String {
        let script = model.script
        let seconds = Int(script.duration.rounded())
        let scenes = script.scenes.count
        if AppLanguage.isRussian {
            return "Около \(seconds) " + ShoppingText.plural(seconds, "секунды", "секунд", "секунд")
                + " · \(scenes) " + ShoppingText.plural(scenes, "сцена", "сцены", "сцен")
        }
        return String(format: "Около %lld секунд · %lld сцен".tr, seconds, scenes)
    }

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Откуда кадры").font(.captionMedium).foregroundStyle(Theme.muted)
            PillSegmented(selection: Binding(get: { model.source }, set: { model.switchSource($0, store: store) }), segments: [
                PillSegment("Мой объект", value: ReelSourceKind.project, icon: "house"),
                PillSegment("Пример", value: ReelSourceKind.demo, icon: "sparkles")
            ], style: .neutral)
        }
    }

    /// Пример «Дом в соснах» вместо своего: метка, откуда возьмутся свои кадры и переход к фото объекта.
    private var demoNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                DemoBadge()
                Text(LocalizedStringKey(model.hasOwnStills ? "Это пример — «Дом в соснах»."
                                        : "Это пример — «Дом в соснах». Своих кадров пока нет."))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Свои кадры появятся здесь после рендера комнаты, видеоролика прогулки или фото объекта.").captionStyle()
                .fixedSize(horizontal: false, vertical: true)
            PlaceLink(place: .files) {
                Label("Добавить фото объекта", systemImage: "photo.badge.plus").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var stillsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader("Кадры", inCard: true)
                Spacer()
                Text(String(format: "Выбрано %lld из %lld".tr, model.selected.count, ReelMakerModel.maxStills))
                    .font(.captionMedium).monospacedDigit().foregroundStyle(Theme.muted)
            }
            Text("Нажмите на кадр, чтобы добавить или убрать. Цифра — порядок в ролике. Можно до 8 кадров.").captionStyle()
                .fixedSize(horizontal: false, vertical: true)
            if model.source == .demo { demoNote } else if model.candidates.filter({ !$0.failed }).count == 1 {
                Text("Кадр пока один. Добавьте рендер или фото объекта — ролик станет живее.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(model.candidates.filter { !$0.failed }) { item in
                    thumbButton(item)
                }
            }
            if model.selected.count > 1 { orderStrip }
        }
        .padding(16).softCard()
    }

    private func thumbButton(_ item: ReelCandidate) -> some View {
        let order = model.selected.firstIndex(of: item.id)
        return Button { model.toggle(item.id) } label: {
            ZStack(alignment: .topTrailing) {
                Theme.panelRaised
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let thumb = item.thumb {
                            Image(decorative: thumb, scale: 1).resizable().scaledToFill()
                        } else {
                            ProgressView()
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if !item.title.isEmpty {
                            Text(verbatim: item.title).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.onScene)
                                .lineLimit(1).padding(.horizontal, 6).padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LinearGradient(colors: [.clear, Theme.scene.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(order == nil ? Theme.stroke : Theme.fill, lineWidth: order == nil ? 1 : 3))
                ZStack {
                    Circle().fill(order == nil ? AnyShapeStyle(Theme.darkGlass) : AnyShapeStyle(Theme.accentGradient))
                    if let order {
                        Text(verbatim: "\(order + 1)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    } else {
                        Circle().strokeBorder(Theme.onScene, lineWidth: 1.5)
                    }
                }
                .frame(width: 28, height: 28).padding(6)
            }
            .opacity(order == nil && model.selected.count >= ReelMakerModel.maxStills ? 0.45 : 1)
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(item.title.isEmpty ? "Кадр".tr : item.title)
        .accessibilityAddTraits(order == nil ? [] : .isSelected)
    }

    /// Порядок показа: стрелки «раньше / позже».
    private var orderStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Порядок в ролике — двигайте стрелками").font(.captionMedium).foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(model.chosen.enumerated()), id: \.element.id) { index, item in
                        VStack(spacing: 4) {
                            Group {
                                if let thumb = item.thumb {
                                    Image(decorative: thumb, scale: 1).resizable().scaledToFill()
                                } else { Theme.panelRaised }
                            }
                            .frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            HStack(spacing: 2) {
                                orderButton("chevron.left", label: "Раньше", enabled: index > 0) { model.move(item.id, by: -1) }
                                Text(verbatim: "\(index + 1)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).frame(minWidth: 14)
                                orderButton("chevron.right", label: "Позже", enabled: index < model.chosen.count - 1) { model.move(item.id, by: 1) }
                            }
                        }
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.selected)
            }
        }
    }

    private func orderButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.footnote.weight(.semibold)).frame(width: 30, height: 30)
                .foregroundStyle(enabled ? Theme.accent : Theme.faint)
                .background(Theme.accentTint.opacity(enabled ? 1 : 0.4), in: MaketPlate())
                .tapArea(7)
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(label.tr)
    }

    private var storyboardCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Так будет выглядеть ролик", inCard: true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    let scenes = model.script.scenes
                    ForEach(Array(model.storyboard.enumerated()), id: \.offset) { index, poster in
                        VStack(alignment: .leading, spacing: 4) {
                            Image(uiImage: poster).resizable().scaledToFit()
                                .frame(height: model.format == .vertical ? 240 : model.format == .square ? 170 : 130)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.stroke))
                            if scenes.indices.contains(index) {
                                Text(verbatim: String(format: "%.1f с".tr, scenes[index].duration))
                                    .font(.captionSmall).monospacedDigit().foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
            }
        }
        .padding(16).softCard()
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader("В ролике", inCard: true).padding(.bottom, 6)
            HStack {
                Label("Музыка", systemImage: "music.note").font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                Spacer()
                Picker("Музыка", selection: $model.music) {
                    ForEach([ReelMusic.calm, .bright, .none], id: \.self) { item in Text(item.title.tr).tag(item) }
                }
                .pickerStyle(.menu).tint(Theme.accent)
            }
            .frame(minHeight: 44)
            toggleRow("Рассказ голосом", icon: "waveform", isOn: $model.voiceOver)
            if model.voiceOver { voiceRow }
            toggleRow("Субтитры", icon: "captions.bubble", isOn: $model.captions)
            toggleRow("Смета в ролике", icon: "rublesign.circle", isOn: $model.showEstimate, enabled: model.canMakeEstimate,
                      hint: model.canMakeEstimate ? (model.showEstimate ? "Сумму увидят все, кому вы отправите ролик." : nil) : "Заполните бюджет объекта — сумму можно будет показать.")
            toggleRow("Контакты", icon: "person.crop.rectangle", isOn: $model.showContacts, enabled: model.canShowContacts,
                      hint: model.canShowContacts ? nil : "Нужны реквизиты компании", fillsProfile: !model.canShowContacts)
            Divider().padding(.vertical, 6)
            HStack {
                Label("Язык ролика", systemImage: "globe").font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                Spacer()
                Picker("Язык ролика", selection: $model.language) {
                    ForEach(ReelLanguage.allCases, id: \.self) { item in Text(verbatim: item.title).tag(item) }
                }
                .pickerStyle(.menu).tint(Theme.accent)
            }
        }
        .padding(16).softCard()
        .onChange(of: model.language) { _, _ in model.voiceID = nil; model.words = [:]; model.refreshStoryboard() }
        .onChange(of: model.showEstimate) { _, _ in model.refreshStoryboard() }
        .onChange(of: model.showContacts) { _, _ in model.refreshStoryboard() }
        .onChange(of: model.captions) { _, _ in model.refreshStoryboard() }
    }

    /// `fillsProfile` — рядом с подсказкой ссылка «Заполнить» на реквизиты компании.
    private func toggleRow(_ title: String, icon: String, isOn: Binding<Bool>, enabled: Bool = true, hint: String? = nil,
                           fillsProfile: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(get: { isOn.wrappedValue && enabled }, set: { isOn.wrappedValue = $0 })) {
                Label(title.tr, systemImage: icon).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
            }
            .tint(Theme.fill).disabled(!enabled)
            if let hint {
                HStack(spacing: 8) {
                    Text(hint.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    if fillsProfile {
                        NavigationLink { ProposalProfileView().environment(\.windowTop, false) } label: {
                            Text("Заполнить").font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.quiet)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var voiceRow: some View {
        let voices = ReelVoices.voices(for: model.language), nika = model.language == .app(AppLanguage.code)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Голос").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                Picker("Голос", selection: $model.voiceID) {
                    Text(nika ? "Ника" : "Авто — лучший голос").tag(String?.none)
                    ForEach(voices, id: \.identifier) { voice in
                        Text(verbatim: "\(voice.name) · \(ReelVoices.qualityTitle(voice))").tag(String?.some(voice.identifier))
                    }
                }
                .pickerStyle(.menu).tint(Theme.accent)
            }
            if nika, model.voiceID == nil {
                Text("Слова рассказа озвучит наш сервер. Без сети прочитает голос iPhone.").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 30).padding(.bottom, 2)
    }

    // MARK: Сборка

    private func renderingSection(_ value: Double, _ stage: ReelComposer.Stage) -> some View {
        WaitCard(title: stageTitle(stage), clip: "reel", progress: value,
                 lines: [.init("iphone", "Обычно около минуты. Не сворачивайте приложение: ролик собирает сам iPhone.")],
                 onCancel: { model.cancel() })
    }

    private func stageTitle(_ stage: ReelComposer.Stage) -> String {
        switch stage {
        case .voice: return "Записываем голос за кадром…"
        case .frames: return "Рисуем кадры…"
        case .finishing: return "Сводим звук и видео…"
        }
    }

    // MARK: Готово

    private func resultSection(_ url: URL) -> some View {
        VStack(spacing: 14) {
            Group {
                if let player {
                    VideoPlayer(player: player)
                } else {
                    Theme.panelRaised
                }
            }
            .aspectRatio(CGFloat(model.format.aspect), contentMode: .fit)
            .frame(maxHeight: model.format == .vertical ? 520 : nil)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                formatChip(.vertical)
                formatChip(.square)
                formatChip(.horizontal)
            }
            if !model.missed.isEmpty { Text("Формат со стрелкой не собрался. Нажмите на него ещё раз.").captionStyle() }

            HStack(spacing: 8) {
                StatusTag("Готово", kind: .success, icon: "checkmark")
                Text(verbatim: fileInfo(url)).font(.captionMedium).monospacedDigit().foregroundStyle(Theme.muted)
                Spacer()
            }

            ShareLink(item: url) {
                MaketButtonFace(title: isExample ? "Отправить пример" : "Отправить", icon: "square.and.arrow.up")
            }
            .buttonStyle(.pressScale)

            Button { model.saveToPhotos(url) } label: { SecondaryActionLabel(title: "В «Фото»", icon: "square.and.arrow.down") }
                .buttonStyle(.pressScale).disabled(model.isSaving)
            SavedLine(text: "Ролик сохранён в «Фото и файлы»", open: { open(.file("videos")) })
            if let state = model.saveState {
                Text(verbatim: state).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            Button { model.reset() } label: {
                Label("Изменить и собрать заново", systemImage: "arrow.counterclockwise").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.quiet)
            .padding(.top, 4)
        }
    }

    private func fileInfo(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        switch model.format {
        case .vertical: return String(format: "Вертикальное видео · %@".tr, size)
        case .horizontal: return String(format: "Горизонтальное видео · %@".tr, size)
        case .square: return String(format: "Квадратное видео · %@".tr, size)
        }
    }

    private var isExample: Bool { model.film == .compare ? model.pairIsDemo : model.source == .demo }

    /// Формат готового ролика: ещё собирается — крутится, готов — показывается по касанию, не собрался — касание соберёт.
    private func formatChip(_ format: ReelFormat) -> some View {
        let ready = model.films[format] != nil, on = model.format == format, missed = model.missed.contains(format)
        return Button { Haptics.selection(); if ready { model.show(format) } else { model.makeRest(first: format) } } label: {
            HStack(spacing: 6) {
                if model.making == format { ProgressView().controlSize(.small) } else if missed { Image(systemName: "arrow.clockwise").font(.footnote.weight(.semibold)) }
                Text(format.title.tr).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? Theme.onAccent : ready || missed ? Theme.ink : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 46).background(on ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
        }
        .buttonStyle(.pressScale).disabled(!ready && model.making != nil)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Низ

    @ViewBuilder private var bottomBar: some View {
        if case .idle = model.phase {
            createButton
        } else if case .failed = model.phase {
            createButton
        }
    }

    /// Подпись главной кнопки: без кадров — что сделать сначала, на примере — что соберётся пример.
    private var createTitle: String {
        if !model.canMake { return model.film == .compare ? "Сначала выберите два снимка" : "Сначала выберите кадры" }
        return isExample ? "Собрать ролик из примера" : "Сделать ролик"
    }

    private var createButton: some View {
        VStack(spacing: 6) {
            PrimaryButton(title: createTitle, icon: "film.stack") { model.start() }
                .disabled(!model.canMake)
            Text("Бесплатно. Сразу для сторис, поста и телевизора.").captionStyle()
        }
    }
}

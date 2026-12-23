import SwiftUI
import UIKit
import AVKit
import Photos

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
    /// Маленький серый отпечаток: одна и та же картинка из двух мест показывается один раз.
    var print: [UInt8] = []

    var aspect: Double {
        guard let thumb, thumb.height > 0 else { return 4.0 / 3.0 }
        return Double(thumb.width) / Double(thumb.height)
    }
}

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
    @Published var format: ReelFormat = .vertical
    @Published var language: ReelLanguage = AppLanguage.isRussian ? .ru : .en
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

    var isRendering: Bool { if case .rendering = phase { return true } else { return false } }

    // MARK: Источники

    func load(store: AppStore, preferDemo: Bool) {
        let own = Self.projectCandidates(store)
        hasOwnStills = !own.isEmpty
        ownFacts = Self.projectFacts(store)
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
        storyboard = []
        loadThumbs()
    }

    private func loadThumbs() {
        let list = candidates
        for item in list {
            Task {
                let image = await item.asset.image(maxPixel: 520)
                guard let index = self.candidates.firstIndex(where: { $0.id == item.id }) else { return }
                if let image {
                    let print = Self.print(image)
                    // Та же картинка уже есть (рендер лежит и в презентации, и в файлах) — второй раз не показываем.
                    if self.candidates.contains(where: { $0.id != item.id && !$0.failed && !$0.print.isEmpty && Self.same($0.print, print) }) {
                        self.candidates[index].failed = true
                        self.selected.removeAll { $0 == item.id }
                    } else {
                        self.candidates[index].thumb = image
                        self.candidates[index].print = print
                    }
                } else {
                    self.candidates[index].failed = true
                    self.selected.removeAll { $0 == item.id }
                }
                self.refreshStoryboard()
            }
        }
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
        return options
    }

    var script: ReelScript {
        let stills = chosen.map { ReelStill(id: $0.id, title: $0.title, kind: $0.kind, aspect: $0.aspect) }
        return ReelScriptBuilder.build(facts: facts, stills: stills, options: options)
    }

    var canMakeEstimate: Bool { facts.hasEstimate }
    var canShowContacts: Bool { facts.hasContacts }

    func refreshStoryboard() {
        let chosen = self.chosen
        if chosen.isEmpty { storyboard = []; return }
        guard chosen.allSatisfy({ $0.thumb != nil }) else { return }
        let script = self.script
        let images: [CGImage?] = script.stills.map { still in chosen.first { $0.id == still.id }?.thumb }
        storyboard = ReelComposer.posters(script, images: images, mark: UIImage(named: "BrandMark"),
                                          logo: showContacts ? ProposalProfileStore.shared.logo : nil,
                                          width: format == .vertical ? 180 : 300)
    }

    // MARK: Сборка

    func start() {
        guard !isRendering else { return }
        let chosen = self.chosen
        guard !chosen.isEmpty else { return }
        let script = self.script
        let assets: [ReelAsset?] = script.stills.map { still in chosen.first { $0.id == still.id }?.asset }
        let request = ReelComposer.Request(script: script, assets: assets, voiceOver: voiceOver, voiceIdentifier: voiceID,
                                           mark: UIImage(named: "BrandMark"),
                                           logo: showContacts ? ProposalProfileStore.shared.logo : nil,
                                           fileName: facts.name)
        saveState = nil
        phase = .rendering(0, .voice)
        UIApplication.shared.isIdleTimerDisabled = true
        run += 1
        let current = run
        job = Task { [weak self] in
            do {
                let url = try await ReelComposer.render(request) { value, stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.run == current, self.isRendering else { return }
                        self.phase = .rendering(value, stage)
                    }
                }
                guard let self, self.run == current, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                UIApplication.shared.isIdleTimerDisabled = false
                Haptics.success()
                // Как остальные видео приложения — копией в «Мои файлы»: «Назад» не теряет готовый ролик.
                MyFiles.add(file: url, to: .videos, title: request.fileName)
                self.phase = .done(url)
            } catch {
                guard let self, self.run == current else { return }
                UIApplication.shared.isIdleTimerDisabled = false
                if error is CancellationError || Task.isCancelled {
                    self.phase = .idle
                } else {
                    Haptics.warning()
                    self.phase = .failed("Не получилось собрать видео. Попробуйте ещё раз.".tr)
                }
            }
        }
    }

    func cancel() {
        run += 1
        job?.cancel()
        job = nil
        UIApplication.shared.isIdleTimerDisabled = false
        phase = .idle
    }

    func reset() {
        if case .done(let url) = phase { try? FileManager.default.removeItem(at: url) }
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
        // Новые первыми; фото объекта — после рендеров.
        return out.enumerated().sorted { a, b in
            let left = a.element.kind == .photo, right = b.element.kind == .photo
            if left != right { return right }
            return a.element.date == b.element.date ? a.offset < b.offset : a.element.date > b.element.date
        }.map(\.element)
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
        facts.kind = plans.count > 1 ? .apartment : plans.count == 1 ? .room : .project
        facts.style = plans.lazy.flatMap(\.proposals).first.map(\.style)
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

    /// demo — сразу пример «Дом в соснах»; иначе свой проект, если в нём хватает кадров.
    init(demo: Bool = false, format: ReelFormat = .vertical) {
        preferDemo = demo
        startFormat = format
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
        .navigationTitle("Видео для заказчика").helperScreen("Видео для заказчика")
        .navigationBarTitleDisplayMode(.inline)
        .maketPinned { bottomBar }
        .onAppear {
            guard !loaded else { refreshOnReturn(); return }
            loaded = true
            model.format = startFormat
            model.load(store: store, preferDemo: preferDemo)
            autoDemo = !preferDemo && model.source == .demo
        }
        .onDisappear {
            if model.isRendering { model.cancel() }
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
            Text("Рендеры, прогулка и фото объекта — в одном ролике: с голосом и субтитрами. Бесплатно, собирает сам iPhone.").font(.body)
                .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Настройка

    @ViewBuilder private var setupSections: some View {
        if case .failed(let message) = model.phase {
            DesignFailureCard(text: message, retry: { model.start() })
        }
        formatCard
        if model.hasOwnStills { sourcePicker }
        stillsCard
        if !model.storyboard.isEmpty { storyboardCard }
        optionsCard
    }

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Формат", inCard: true)
            PillSegmented(selection: $model.format, segments: [
                PillSegment("Вертикальное", value: ReelFormat.vertical, icon: "rectangle.portrait"),
                PillSegment("Горизонтальное", value: ReelFormat.horizontal, icon: "rectangle")
            ], style: .neutral)
            .onChange(of: model.format) { _, _ in model.refreshStoryboard() }
            // Когда какой формат брать — простыми словами вместо соотношения сторон.
            Text(LocalizedStringKey(model.format == .vertical ? "Для телефона: мессенджеры и соцсети"
                                    : "Для телевизора и компьютера"))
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
                Label("Добавить фото объекта", systemImage: "photo.badge.plus").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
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
                        Text(verbatim: "\(order + 1)").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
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
                                Text(verbatim: "\(index + 1)").font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink).frame(minWidth: 14)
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
            Image(systemName: symbol).font(.footnote.weight(.bold)).frame(width: 30, height: 30)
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
                                .frame(height: model.format == .vertical ? 200 : 120)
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
            toggleRow("Озвучка", icon: "waveform", isOn: $model.voiceOver)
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
                    Text(verbatim: "Русский").tag(ReelLanguage.ru)
                    Text(verbatim: "English").tag(ReelLanguage.en)
                }
                .pickerStyle(.menu).tint(Theme.accent)
            }
        }
        .padding(16).softCard()
        .onChange(of: model.language) { _, _ in model.voiceID = nil; model.refreshStoryboard() }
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
                        NavigationLink { ProposalProfileView() } label: {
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
        let voices = ReelVoices.voices(for: model.language)
        return HStack {
            Text("Голос").font(.subheadline).foregroundStyle(Theme.muted).padding(.leading, 30)
            Spacer()
            Picker("Голос", selection: $model.voiceID) {
                Text("Авто — лучший голос").tag(String?.none)
                ForEach(voices, id: \.identifier) { voice in
                    Text(verbatim: "\(voice.name) · \(ReelVoices.qualityTitle(voice))").tag(String?.some(voice.identifier))
                }
            }
            .pickerStyle(.menu).tint(Theme.accent)
        }
        .padding(.bottom, 2)
    }

    // MARK: Сборка

    private func renderingSection(_ value: Double, _ stage: ReelComposer.Stage) -> some View {
        VStack(spacing: 18) {
            ProgressRing(progress: value, size: 120, lineWidth: 8, caption: "готово")
                .animation(.easeOut(duration: 0.25), value: value)
            Text(stageTitle(stage)).font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Обычно около минуты. Не сворачивайте приложение: ролик собирает сам iPhone.").captionStyle().multilineTextAlignment(.center)
            Button(role: .cancel) { model.cancel() } label: {
                Label("Отменить", systemImage: "xmark").font(.buttonLabel).foregroundStyle(Theme.danger)
                    .padding(.horizontal, 22).padding(.vertical, 12)
                    .background(Theme.dangerTint, in: MaketPlate())
            }
            .buttonStyle(.pressScale)
        }
        .padding(.vertical, 36).frame(maxWidth: .infinity).softCard()
    }

    private func stageTitle(_ stage: ReelComposer.Stage) -> LocalizedStringKey {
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
                StatusTag("Готово", kind: .success, icon: "checkmark")
                Text(verbatim: fileInfo(url)).font(.captionMedium).monospacedDigit().foregroundStyle(Theme.muted)
                Spacer()
            }

            ShareLink(item: url) {
                MaketButtonFace(title: model.source == .demo ? "Отправить пример" : "Отправить", icon: "square.and.arrow.up")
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
        return String(format: (model.format == .vertical ? "Вертикальное видео · %@" : "Горизонтальное видео · %@").tr, size)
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
        if model.chosen.isEmpty { return "Сначала выберите кадры" }
        return model.source == .demo ? "Собрать ролик из примера" : "Сделать ролик"
    }

    private var createButton: some View {
        VStack(spacing: 6) {
            PrimaryButton(title: createTitle, icon: "film.stack") { model.start() }
                .disabled(model.chosen.isEmpty)
            Text("Бесплатно · около минуты").captionStyle()
        }
    }
}

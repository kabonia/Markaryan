import Foundation
import UIKit

// MARK: - Рендеры комнаты «в работе»
// Раньше картинки рисовал сам экран: ушли — и хода не видно, вернулись — снова кнопка с ценой. Здесь рисует приложение, а
// экран только показывает ход и готовое. Рисуем лишь те ракурсы, которых не хватает: готовые остаются, второй раз за них
// не берём. Какие ракурсы готовы — `RoomRenders` (Tests/Room). Не гасить экран, пока рисуем, — дело страницы, которая
// показывает ход: отсюда не видно, что в это же время идёт скан.

@MainActor final class RoomRenderJobs: ObservableObject {
    static let shared = RoomRenderJobs()

    /// Больше ракурсов у комнаты не рисуем.
    static let limit = 4

    struct Job {
        let planID: UUID
        let startedAt: Date
        /// Сколько ракурсов рисуем сейчас.
        var total: Int
        /// Сколько готово.
        var done = 0
        /// Готовые кадры, которые в вариант ещё не легли (кончилось место).
        var photos: [UIImage] = []
        /// Что делается — уже переведено.
        var stage: String
        /// Почему вышло не всё — уже переведено; nil — ещё идёт.
        var failure: String?
        var isRunning: Bool { failure == nil }
    }

    /// По вариантам дизайна. Вышло всё — записи нет: картинки уже в варианте.
    @Published private(set) var jobs: [UUID: Job] = [:]

    /// Кадр ракурса: рендер или, если ИИ нарисовал неточно, вид из 3D.
    private struct Frame {
        let image: UIImage
        let exact: Bool
        var engine: String? = nil
        /// Имя файла в папке варианта; nil — ещё не сохранён.
        var file: String? = nil
    }

    /// Нарисованное, которое не удалось сохранить (кончилось место). Запустят снова, а комната та же — берём эти кадры:
    /// второй раз за них не платят.
    private var unsaved: [UUID: (look: String, frames: [Int: Frame])] = [:]

    /// Свои образцы для рендеров — по комнатам. Узнанные лежат и на диске: за них заплачено.
    @Published private(set) var samples: [UUID: [MaterialReference]] = [:]

    func openSamples(_ room: UUID) { if samples[room] == nil { samples[room] = MaterialShelf.load(MaterialShelf.room(room)) } }
    func putSamples(_ items: [MaterialReference], for room: UUID) {
        samples[room] = items
        MaterialShelf.save(items, to: MaterialShelf.room(room))
    }

    func job(_ proposalID: UUID) -> Job? { jobs[proposalID] }
    func isRunning(_ proposalID: UUID) -> Bool { jobs[proposalID]?.isRunning == true || Self.onPlate(proposalID) }
    /// Причину прочитали или запускают снова.
    func clear(_ proposalID: UUID) { if jobs[proposalID]?.isRunning == false { jobs[proposalID] = nil } }

    /// Тот же номер, что у прежних запусков: по нему «Остановить» на плашке находит кадры («pres-…»).
    private static func task(_ proposalID: UUID) -> String { "design-pres-" + proposalID.uuidString }

    /// Картинки варианта рисует ещё прежний экран.
    private static func onPlate(_ proposalID: UUID) -> Bool {
        TaskCenter.shared.items.contains { !$0.finished && $0.id == task(proposalID) }
    }

    /// Сколько ракурсов у комнаты с этим вариантом: от них цена.
    static func shots(_ plan: FloorPlan, proposal: DesignProposal? = nil) -> Int {
        guard let proposal = proposal ?? plan.chosenProposal, !proposal.furniture.isEmpty else { return 0 }
        return min(limit, Room3DBuilder.interiorShots(plan: plan, proposal: proposal).count)
    }

    /// Нарисовать картинки варианта. `shots` — номера ракурсов, пусто — все заново; `samples` — свои образцы отделки;
    /// `open` — как вернуться к комнате с плашки задач. false — их уже рисуют или варианта больше нет.
    @discardableResult
    func start(planID: UUID, proposalID: UUID, shots: [Int] = [], samples: [MaterialReference] = [], store: AppStore,
               open: (@MainActor () -> Void)? = nil) -> Bool {
        guard !isRunning(proposalID), !ExampleHouse.shared.stops(.render), let plan = store.planInAnyObject(planID),
              let proposal = plan.proposals.first(where: { $0.id == proposalID }) else { return false }
        jobs[proposalID] = Job(planID: planID, startedAt: Date(), total: shots.isEmpty ? Self.limit : shots.count, stage: "Готовим вид комнаты…".tr)
        // Каждая картинка — свой запрос: дороже цены одной, показанной на кнопке, сервер не спишет.
        let place = AIPlace(title: plan.name, planID: plan.id, objectID: store.activeProjectID)
        let count = shots.isEmpty ? max(1, Self.shots(plan, proposal: proposal)) : shots.count
        let launch = AILaunch(.render, price: BillingCenter.shared.price(.render, each: count), place: place)
        Task {
            let failure = await launch.run { await draw(proposal, plan: plan, wanted: shots, samples: samples, store: store, open: open) }
            jobs[proposalID]?.failure = failure
            if failure == nil { jobs[proposalID] = nil }
        }
        return true
    }

    /// Вариант удаляют — остальные кадры не рисуем и не списываем.
    func stop(_ proposalID: UUID) {
        unsaved[proposalID] = nil
        if isRunning(proposalID) { LiveProgress.shared.cancel(Self.task(proposalID)) } else { jobs[proposalID] = nil }
    }

    /// Удаляют комнаты или весь объект.
    func stop(in plans: [FloorPlan]) { for proposal in plans.flatMap(\.proposals) { stop(proposal.id) } }

    // MARK: Работа

    private struct Shot {
        let index: Int
        /// Русский ключ: «Вид от входа».
        let title: String
        let sketch: SketchPasses
    }

    /// Чем кончился один ракурс.
    private struct Outcome {
        var image: UIImage?
        /// Точный вид из 3D: ИИ нарисовал неточно.
        var exact = false
        var engine: String?
        /// Списано за кадр и возвращено за неточный — по ответам сервера; nil — сервер суммы не сообщил.
        var charged: Int?
        var refunded = 0
        var error: Error?
    }

    /// Возвращает, почему вышло не всё; nil — всё хорошо (или человек сам остановил).
    private func draw(_ original: DesignProposal, plan: FloorPlan, wanted: [Int], samples: [MaterialReference], store: AppStore,
                      open: (@MainActor () -> Void)?) async -> String? {
        let id = original.id, started = Date()
        // Точный вид из 3D — основа рендера: ИИ добавляет материалы и свет, а линии каждого ответа сверяет iPhone.
        let proposal = original.placed(in: plan)
        let all = Array(Room3DBuilder.interiorShots(plan: plan, proposal: proposal).prefix(Self.limit))
        // Уже нарисованное, но не сохранённое в прошлый раз; комнату или образцы с тех пор поменяли — эти кадры не годятся.
        let look = ([plan.choosing(id).lookStamp] + samples.map { $0.id.uuidString }).joined(separator: "+")
        if unsaved[id]?.look != look { unsaved[id] = nil }
        let paid = unsaved[id]?.frames ?? [:]
        let need = (wanted.isEmpty ? Array(all.indices) : wanted.filter(all.indices.contains)).filter { paid[$0] == nil }

        var shots: [Shot] = []
        if !need.isEmpty || paid.isEmpty {
            // Возможности сервера ещё не пришли (запуск без сети, первые секунды) — спросить сейчас.
            await store.refreshAICapabilities(force: !store.photorealAvailable)
            guard store.photorealAvailable else { return "Сервер ИИ недоступен — проверьте интернет.".tr }
            for index in need {
                // Снимок SceneKit занимает главный поток: между ракурсами отдаём его пальцу.
                if !shots.isEmpty { try? await Task.sleep(for: .milliseconds(60)) }
                guard let sketch = await LockedShots.roomAsync(plan: plan, proposal: proposal, shot: all[index]), RenderQuality.isUsable(sketch.beauty) else { continue }
                shots.append(Shot(index: index, title: all[index].title, sketch: sketch))
            }
            guard !shots.isEmpty else { return "Не удалось построить вид комнаты в 3D".tr }
            // Согласие — до первого запроса к ИИ. «Не сейчас» — ничего не рисуем и не списываем.
            guard await AIConsent.require(.photo) else { return nil }
            jobs[id]?.total = shots.count
        }
        guard exists(id, in: plan.id, store: store) else { return nil }

        let task = Self.task(id)
        LiveProgress.shared.start(task, kind: "render", title: "Рендеры комнаты".tr, symbol: "wand.and.stars",
                                  stage: (shots.isEmpty ? "Собираем PDF…" : "ИИ рисует фото комнаты…").tr,
                                  steps: shots.map { $0.title.tr }, place: plan.name.tr, expected: shots.isEmpty ? 10 : 90, open: open,
                                  retry: { [weak self] in _ = self?.start(planID: plan.id, proposalID: id, shots: wanted, samples: samples, store: store, open: open) })
        // Всё заново — прежний опорный кадр не нужен: он тянул бы ИИ к старым материалам. Дорисовываем — наоборот, берём
        // движок и опору из готовых кадров: материалы и свет у всех ракурсов одни.
        let kept = (wanted.isEmpty ? [:] : Self.saved(original, store: store)).merging(paid) { _, new in new }
        let painted = shots.isEmpty ? (outcomes: [:], frames: kept) : await paintAll(shots, original: original, proposal: proposal, plan: plan, kept: kept, samples: samples, store: store) { ready in
            // Каждый кадр — сразу в вариант: закроют приложение — оплаченное не пропадёт, останется дорисовать остальные.
            await self.keep(ready, all: all.map(\.title), pdf: nil, original: original, planID: plan.id, store: store, started: started)
        }

        let outcomes = painted.outcomes, errors = shots.compactMap { outcomes[$0.index]?.error }
        guard !paid.isEmpty || outcomes.values.contains(where: { $0.image != nil }) else {
            // Ни одного кадра: прежние картинки остаются как были. Остановил сам человек — это не ошибка.
            if errors.allSatisfy({ ($0 as? RenderStop) == .cancelled || $0 is CancellationError }) {
                LiveProgress.shared.cancel(task)
                return nil
            }
            LiveProgress.shared.finish(task, stage: "Рендеры не получились".tr, failed: true)
            if let error = errors.first(where: { ($0 as? ClaudeError)?.needsTopUp == true }) { HelperCenter.shared.failed(error) }
            return errors.first?.localizedDescription ?? "ИИ не ответил.".tr
        }

        guard exists(id, in: plan.id, store: store) else {
            // Комнату или вариант удалили, пока рисовалось: показывать негде, а оплаченные картинки уже в «Моих файлах».
            unsaved[id] = nil
            LiveProgress.shared.finish(task, stage: "Рендеры готовы — они в «Моих файлах»".tr)
            return nil
        }

        jobs[id]?.stage = "Собираем PDF…".tr
        let project = store.projectWorkspaces.first { $0.floorPlans.contains { $0.id == plan.id } }?.id ?? store.activeProjectID
        let pictures = all.indices.compactMap { index in painted.frames[index].map { (title: all[index].title, image: $0.image, exact: $0.exact) } }
        // PDF не собрался — картинки уже в варианте, а его соберёт «Отправить».
        let pdf = try? await Self.pdf(plan: plan, proposal: proposal, pictures: pictures, projectName: store.objectName(project) ?? store.projectDisplayName)
        let stored = await keep(painted.frames, all: all.map(\.title), pdf: pdf, original: original, planID: plan.id, store: store, started: started)
        let homeless = stored.frames.filter { $0.value.file == nil }
        if !homeless.isEmpty {
            unsaved[id] = (look, homeless)
            LiveProgress.shared.finish(task, stage: "Рендеры не получились".tr, failed: true)
            return stored.error?.localizedDescription ?? "ИИ не ответил.".tr
        }
        unsaved[id] = nil
        jobs[id]?.photos = []
        store.track("design_presentation")
        let done = outcomes.values.filter { $0.image != nil }, missing = shots.count - done.count
        let result = missing == 0 ? "Рендеры готовы".tr : String(format: "Готово фото: %lld из %lld".tr, done.count, shots.count)
        LiveProgress.shared.finish(task, stage: ([result] + Self.money(done)).joined(separator: " · "), action: "Смотреть".tr)
        guard missing > 0 else { return nil }
        if let error = errors.first(where: { ($0 as? ClaudeError)?.needsTopUp == true }) { HelperCenter.shared.failed(error) }
        return errors.first?.localizedDescription ?? "ИИ не ответил.".tr
    }

    /// Кадры — в вариант, каждый на своё место; возвращает их же с именами файлов. Не записались — прежняя папка цела.
    private func keep(_ frames: [Int: Frame], all titles: [String], pdf: URL?, original: DesignProposal, planID: UUID, store: AppStore,
                      started: Date) async -> (frames: [Int: Frame], error: Error?) {
        guard exists(original.id, in: planID, store: store) else { return (frames, nil) }
        let places = titles.indices.filter { frames[$0] != nil }
        let shots = places.map { place -> PresentationFiles.Shot in
            let frame = frames[place]!
            return PresentationFiles.Shot(title: titles[place], shot: place, exact: frame.exact, file: frame.file) { frame.image.jpegData(compressionQuality: 0.93) }
        }
        do {
            let record = try await store.savePresentation(pdf: pdf, pictures: shots, engine: places.compactMap { frames[$0]?.engine }.first ?? original.presentation?.engine,
                                                          proposalID: original.id, planID: planID, shots: titles.count, startedAt: started)
            var out = frames
            for picture in record.pictures { if let place = picture.shot { out[place]?.file = picture.file } }
            return (out, nil)
        } catch {
            return (frames, error)
        }
    }

    /// Нарисовать все ракурсы: первый кадр — один, он задаёт движок и опору, остальные — разом, уже по нему.
    private func paintAll(_ shots: [Shot], original: DesignProposal, proposal: DesignProposal, plan: FloorPlan, kept: [Int: Frame], samples: [MaterialReference],
                          store: AppStore, save: ([Int: Frame]) async -> (frames: [Int: Frame], error: Error?)) async -> (outcomes: [Int: Outcome], frames: [Int: Frame]) {
        let id = original.id, task = Self.task(id), started = jobs[id]?.startedAt ?? Date()
        let facts = await Self.facts(plan: plan, proposal: proposal, store: store)
        let products = await samples.preparedForRender(store)
        let job = RenderJobState.shared("design-" + id.uuidString)
        job.reset()
        if let sample = kept.filter({ !$0.value.exact }).min(by: { $0.key < $1.key })?.value {
            let engine = sample.engine ?? original.presentation?.engine
            job.restore(engine: store.imageEngines.first { $0.title == engine }?.id, anchors: [.interior: sample.image])
        }
        job.begin(frames: shots.count)
        // Своя метка у каждого запуска: новые кадры, а не прошлые из кэша сервера.
        let run = String(UUID().uuidString.prefix(6))
        let paint: (Shot) async -> Outcome = { shot in
            await Self.paint(shot, style: LockedShots.style(proposal), facts: facts, products: products, key: "design:pres-\(id.uuidString):\(shot.index)-\(run)", job: job, store: store)
        }

        var outcomes: [Int: Outcome] = [:], frames = kept
        func report(_ index: Int, _ outcome: Outcome) async {
            outcomes[index] = outcome
            if let image = outcome.image {
                frames[index] = Frame(image: image, exact: outcome.exact, engine: outcome.engine)
                frames = await save(frames).frames
                jobs[id]?.photos = frames.values.filter { $0.file == nil }.map(\.image)
            }
            let done = outcomes.values.filter { $0.image != nil }.count, progress = Double(done) / Double(shots.count)
            let stage = String(format: "Готово фото: %lld из %lld".tr, done, shots.count)
            jobs[id]?.stage = stage
            jobs[id]?.done = done
            LiveProgress.shared.update(task, stage: stage, progress: progress, step: done,
                                       remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: 60))
        }
        var rest = shots
        if job.anchor(.interior) == nil {
            let first = rest.removeFirst()
            await report(first.index, await paint(first))
        }
        await withTaskGroup(of: (Int, Outcome).self) { group in
            for shot in rest { group.addTask { (shot.index, await paint(shot)) } }
            for await (index, outcome) in group { await report(index, outcome) }
        }
        return (outcomes, frames)
    }

    /// Вариант ещё на месте: пока рисуем, комнату или его могли удалить.
    private func exists(_ proposalID: UUID, in planID: UUID, store: AppStore) -> Bool {
        store.planInAnyObject(planID)?.proposals.contains { $0.id == proposalID } == true
    }

    /// «Списано: 12 кредитов», «Кредиты за кадр возвращены: 4» — за все кадры запуска. Сумма хоть одного неизвестна — о списании молчим.
    private static func money(_ done: [Outcome]) -> [String] {
        let refunded = done.reduce(0) { $0 + $1.refunded }, charged = done.compactMap(\.charged)
        return [RenderCharge.note(charged: charged.count == done.count ? charged.reduce(0, +) : nil, refunded: refunded), RenderRefund.note(refunded)].compactMap { $0 }
    }

    /// Один ракурс через общий путь рендера: сверка линий на iPhone, повторы, точный вид из 3D вместо неточного.
    private static func paint(_ shot: Shot, style: String?, facts: String, products: [MaterialReference], key: String, job: RenderJobState,
                              store: AppStore) async -> Outcome {
        var recipe = RenderRecipe(feature: .design, view: .interior, fov: shot.sketch.fov, aspect: "4:3")
        recipe.light = .day
        recipe.outside = .plain
        recipe.style = style
        do {
            let result = try await LockedShots.render(shot.sketch, recipe: recipe, facts: facts, products: products, requestKey: key, library: .renders,
                                                      useAnchor: true, job: job, store: store)
            store.track(result.fallback ? "geometry_rejected" : (result.verified ? "photo_accepted" : "photo_accepted_soft"))
            let engine = result.engine.map { id in store.imageEngines.first { $0.id == id }?.title ?? id }
            return Outcome(image: result.image, exact: result.fallback, engine: result.fallback ? nil : engine, charged: result.chargedCredits,
                           refunded: result.refundedCredits)
        } catch {
            return Outcome(error: error)
        }
    }

    /// Что стоит в комнате — словами для ИИ. Названия мебели по‑английски берём из словаря на iPhone, ИИ — если там чего‑то нет.
    private static func facts(plan: FloorPlan, proposal: DesignProposal, store: AppStore) async -> String {
        let scene = Room3DBuilder.facts(plan: plan, proposal: proposal)
        var items = OfflineDesigner.englishNames(proposal.furniture)
        if items.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil {
            let names = proposal.furniture.filter { $0.model != "hiddenlight" }.map(\.name).joined(separator: ", ")
            if !names.isEmpty { items = await store.englishPrompt(names) }
        }
        return items.isEmpty ? scene : scene + " Furniture in the room: \(items)."
    }

    /// Картинки прежнего запуска по ракурсам. Читаем целиком: папку при записи новых меняют.
    private static func saved(_ proposal: DesignProposal, store: AppStore) -> [Int: Frame] {
        guard let saved = proposal.presentation else { return [:] }
        var out: [Int: Frame] = [:]
        for (place, picture) in saved.pictures.enumerated() {
            guard let url = store.presentationFile(saved, picture.file), let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { continue }
            out[picture.shot ?? place] = Frame(image: image, exact: picture.isExact, file: picture.file)
        }
        return out
    }

    // MARK: PDF

    /// PDF варианта: планы, картинки (сколько есть), спецификация и бюджет. Без единой картинки тоже собирается —
    /// «Отправить» → PDF до рендеров. `title` — русский ключ ракурса.
    static func pdf(plan: FloorPlan, proposal original: DesignProposal, pictures: [(title: String, image: UIImage, exact: Bool)], projectName: String) async throws -> URL {
        let input = HouseBuildBox(value: pictures)
        // Планы и листы с фото 2K — вне главного потока: экран не замирает.
        return try await Task.detached(priority: .userInitiated) {
            let proposal = original.placed(in: plan)
            let content = DesignPresentationContent(projectName: projectName, plan: plan, proposal: proposal, roomKind: RoomKind.detect(plan: plan, proposal: proposal),
                                                    measuredPlan: DrawingsPDF.planPicture(plan: plan, proposal: nil, furniture: false),
                                                    planImage: proposal.furniture.isEmpty ? nil : DrawingsPDF.planPicture(plan: plan, proposal: proposal, furniture: true),
                                                    engineering: DrawingsPDF.engineeringPicture(plan: plan, proposal: proposal), topRender: nil, isoRender: nil,
                                                    interiorPhotos: input.value.map { (title: $0.exact ? String(format: "%@ · вид из 3D".tr, $0.title.tr) : $0.title.tr, image: $0.image) })
            return try DesignPresentationPDF.render(content)
        }.value
    }
}

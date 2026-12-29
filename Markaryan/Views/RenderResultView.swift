import SwiftUI
import PhotosUI

// MARK: - Картинка во весь экран — одна на всё приложение
// Приблизить щипком и двигать, «Отправить», «В «Фото»», «В «Фото и файлы»»; у рендера комнаты — «Поправить место» и «Раньше»;
// у примера — «Сделать так у себя». Открывается и страницей, и окном: своя шапка, «Назад» — туда, откуда пришли.

struct RenderResultView: View {
    /// Откуда картинка: от этого зависят подпись и кнопки.
    enum Origin {
        /// Рендер по 3D‑макету комнаты или дома.
        case model
        /// Дизайн по фото: плана не было, про размеры — ни слова.
        case photo
        /// Чужой пример: в свои файлы не кладём.
        case example
    }

    /// Рендер варианта дизайна комнаты: его можно поправить в отмеченном месте.
    struct Editing: Equatable {
        let planID: UUID
        let proposalID: UUID
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    let image: UIImage
    /// Русский ключ или уже переведённая подпись.
    let title: String
    /// «Готово за 42 с»; nil — строки нет.
    var done: String? = nil
    var origin: Origin = .model
    var editing: Editing? = nil
    /// «Сделать так у себя»; nil — кнопки нет.
    var onTryOn: (() -> Void)? = nil

    @State private var edited: UIImage?
    @State private var earlier: [(image: UIImage, fov: Double?)] = []
    @State private var shareFile: SharedFile?
    @State private var sending = false
    @State private var note: Note?
    @State private var controls = true
    // «Поправить место»
    @State private var marking = false
    @State private var mark: CGPoint?
    @State private var asking = false
    @State private var working: Date?
    @State private var alive: AlivePicture?

    private struct Note: Equatable {
        var text: String
        var opensFiles = false
        var bad = false
    }

    private var shown: UIImage { edited ?? image }

    var body: some View {
        ZStack {
            Theme.scene.ignoresSafeArea()
            ZoomPicture(image: shown, onTap: tapped, mark: mark)
                .ignoresSafeArea()
                .accessibilityLabel(Text(title.tr))
            if controls { VStack(spacing: 10) { top; Spacer(minLength: 0); bottom }.transition(.opacity) }
            if let working { wait(since: working) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Картинка")
        .onAppear { if let editing, earlier.isEmpty { earlier = StudioRenders.entries(editing.proposalID) } }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(item: $alive) { PhotoAliveSheet(image: $0.image, title: $0.title) }
        .sheet(isPresented: $asking, onDismiss: { if working == nil { mark = nil } }) {
            if let editing { PlaceEditSheet(room: store.floorPlans.first { $0.id == editing.planID }?.name ?? "") { text, item in change(text, item) } }
        }
    }

    /// Касание: в «Поправить место» — отметить, иначе — убрать кнопки, чтобы ничего не закрывало картинку.
    private func tapped(_ point: CGPoint) {
        guard working == nil else { return }
        if marking {
            Haptics.tap()
            mark = point
            asking = true
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { controls.toggle() }
        }
    }

    // MARK: Верх

    private var top: some View {
        HStack(alignment: .top, spacing: 10) {
            CircleGlassButton("chevron.left", label: "Назад", tone: .dark) { dismiss() }
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(2)
                Text([origin == .photo ? "Сделано ИИ по вашему фото".tr : origin == .example ? "Сделано в СтройПлан 3D".tr : "Рендер по вашему 3D‑макету".tr, done]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.onScene.opacity(0.8)).lineLimit(2)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Theme.darkGlass, in: MaketPlate())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    // MARK: Низ

    private var bottom: some View {
        VStack(spacing: 10) {
            if marking {
                MaketTag("Коснитесь места, которое нужно поправить", kind: .photo, large: true)
                darkButton("Не сейчас", icon: "xmark") { withAnimation { marking = false; mark = nil } }
            } else {
                if let note { noteLine(note) }
                if earlier.count > 1 { history }
                main
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, Theme.scene.opacity(0.75)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
        }
    }

    @ViewBuilder private var main: some View {
        if let onTryOn {
            PrimaryButton(title: "Сделать так у себя", icon: "wand.and.stars") { dismiss(); onTryOn() }
            darkButton("Отправить", icon: "paperplane") { share() }
        } else {
            HStack(spacing: 10) {
                PrimaryButton(title: "Отправить", icon: "paperplane") { share() }
                darkButton("Оживить", icon: "livephoto") { alive = AlivePicture(image: shown, title: title) }.frame(maxWidth: 170)
            }
            HStack(spacing: 10) {
                darkButton("В «Фото»", icon: "square.and.arrow.down") { toPhotos() }
                if editing != nil {
                    darkButton("Поправить место", icon: "hand.tap") { withAnimation { marking = true; note = nil } }
                } else if origin != .example {
                    darkButton("В файлы объекта", icon: "folder") { toFiles() }
                }
            }
            if editing != nil { darkButton("В файлы объекта", icon: "folder") { toFiles() } }
        }
    }

    private func darkButton(_ title: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: icon).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(minHeight: 52)
                .background(Theme.darkGlass, in: MaketPlate())
                .overlay(MaketPlate().strokeBorder(Theme.onScene.opacity(0.35), lineWidth: 1))
                .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func noteLine(_ note: Note) -> some View {
        HStack(spacing: 10) {
            Image(systemName: note.bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(note.bad ? Theme.sceneDanger : Theme.sceneAccent)
                .accessibilityHidden(true)
            Text(note.text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if note.opensFiles {
                Button { Haptics.tap(); dismiss(); open(.files) } label: {
                    Text("Открыть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sceneAccent).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
    }

    /// Прошлые рендеры этого варианта: касание показывает, поправить можно любой.
    private var history: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Раньше").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(earlier.indices, id: \.self) { index in
                        let item = earlier[index].image, on = shown === item
                        Button { Haptics.selection(); withAnimation(.snappy) { edited = item }; note = nil } label: {
                            SmallPicture(image: item).frame(width: 84, height: 62).clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Theme.fill : Theme.onScene.opacity(0.4), lineWidth: on ? 3 : 1))
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityLabel(Text(verbatim: String(format: "Рендер %lld".tr, index + 1)))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func wait(since: Date) -> some View {
        AIWaitCard(.renderEdit, stage: "Меняем отмеченное место", startedAt: since).frame(maxWidth: 460).padding(20)
    }

    // MARK: Действия

    private func share() {
        guard !sending else { return }
        sending = true
        Task {
            let url = await PictureActions.file(shown, name: title.tr)
            sending = false
            if let url { shareFile = SharedFile(url: url) }
        }
    }

    private func toPhotos() {
        let picture = shown
        Task {
            let ok = await PictureActions.toPhotos(picture)
            withAnimation { note = ok ? Note(text: "Сохранено в «Фото»") : Note(text: PictureActions.noAccess, bad: true) }
            ok ? Haptics.success() : Haptics.warning()
        }
    }

    private func toFiles() {
        do {
            _ = try store.addProjectPhoto(shown, caption: title.tr, roomID: editing?.planID, wall: nil, hidden: nil)
            Haptics.success()
            withAnimation { note = Note(text: "Сохранено в «Фото и файлы»", opensFiles: true) }
        } catch { withAnimation { note = Note(text: error.localizedDescription, bad: true) } }
    }

    private func change(_ text: String, _ item: PhotoItem?) {
        guard let editing, let place = mark, working == nil, !ExampleHouse.shared.stops(.render) else { return }
        let picture = shown
        let fov = earlier.first { $0.image === picture }?.fov
        working = Date()
        marking = false
        note = nil
        // Дороже цены на кнопке «Поправить» сервер не спишет, а спросит.
        let launch = AILaunch(.render, price: StudioRenderPricing.hd().launch, place: AIPlace(title: title, planID: editing.planID, objectID: store.activeProjectID))
        Task {
            defer { working = nil; mark = nil }
            do {
                let made = try await launch.run {
                    try await RoomPictureEdit.apply(to: picture, at: place, text: text, reference: item, planID: editing.planID,
                                                    proposalID: editing.proposalID, fov: fov, store: store)
                }
                guard let result = made else { return }
                earlier.insert((result.image, result.fov), at: 0)
                withAnimation { edited = result.image }
                if !result.exact { note = Note(text: RoomPictureEdit.inexact, bad: true) } else { Haptics.success() }
            } catch {
                note = Note(text: error.localizedDescription, bad: true)
                Haptics.warning()
            }
        }
    }
}

/// Плитка большой картинки: целиком в память ради неё не разворачиваем.
private struct SmallPicture: View {
    let image: UIImage
    @State private var small: UIImage?

    var body: some View {
        Color.clear.overlay { if let small { Image(uiImage: small).resizable().scaledToFill() } }
            .task(id: ObjectIdentifier(image)) { small = await image.byPreparingThumbnail(ofSize: CGSize(width: 252, height: 252)) }
    }
}

// MARK: - «Поправить место»: что поставить вместо отмеченного

private struct PlaceEditSheet: View {
    let room: String
    let apply: (String, PhotoItem?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var item: PhotoItem?
    @State private var picked: PhotosPickerItem?
    @State private var recognizing = false
    /// Запуски, ответ на которые не дошёл, — по отпечатку снимка: повтор без второй оплаты.
    @State private var launches: [String: AILaunch] = [:]
    @State private var problem: String?

    private let ideas = ["Убрать предмет", "Другой диван", "Кресло", "Растение", "Торшер", "Ковёр", "Картина", "Шкаф"]
    private var ready: Bool { !recognizing && (item != nil || !text.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Что здесь поменять?")
                TextField("Например: зелёный бархатный диван".tr, text: $text, axis: .vertical).lineLimit(2...4).padding(14).fieldSurface()
                FlowLayout(spacing: 8) { ForEach(ideas, id: \.self) { idea in GlassChip(idea, selected: text == idea.tr) { text = idea.tr } } }
                if let item {
                    HStack(spacing: 12) {
                        Image(uiImage: item.image).resizable().scaledToFill().frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Поставим именно это").captionStyle()
                            Text(item.title.tr).font(.headline).foregroundStyle(Theme.ink)
                        }
                        Spacer(minLength: 6)
                        CircleGlassButton("xmark", label: "Убрать фото") { self.item = nil }
                    }
                } else {
                    PhotosPicker(selection: $picked, matching: .images) {
                        SecondaryActionLabel(title: recognizing ? "Узнаём, что на фото…" : "Свой предмет по фото", icon: "photo")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(recognizing)
                    PaidNote(kind: "material")
                }
                if let problem { DesignFailureCard(text: problem) }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: title, icon: "wand.and.stars") { apply(text, item); dismiss() }
                .maketDisabled(ready ? nil : "Напишите, что поменять, или добавьте фото предмета.", dims: false)
        }
        .presentationDetents([.large])
        .onChange(of: picked) { _, value in Task { await recognize(value) } }
    }

    private var title: String {
        let price = StudioRenderPricing.hd()
        return price.isLoading ? "Поправить".tr : "Поправить".tr + " · " + price.text
    }

    private func recognize(_ value: PhotosPickerItem?) async {
        guard let value else { return }
        picked = nil
        guard !ExampleHouse.shared.stops(.ownMaterial) else { return }
        guard let data = await value.seenByNika(), let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        recognizing = true
        problem = nil
        defer { recognizing = false }
        let mark = pictureMark(data), launch = launches[mark] ?? AILaunch(.ownMaterial, price: BillingCenter.shared.price(.ownMaterial), place: AIPlace(title: room))
        do {
            item = try await launch.run { try await MaterialRecognizer.identifyItem(image, room: room) }
            launches[mark] = nil
        } catch {
            launches[mark] = launch.next(after: error)
            problem = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
        }
    }
}

// MARK: - Правка рендера в отмеченном месте

/// Место обведено кольцом, ИИ меняет только его. Всё вне кольца остаётся исходным пиксель в пиксель: ответ совмещается с
/// исходником по линиям и вклеивается только внутрь. Сдвинул кадр или оставил след кольца — ещё попытка из запаса задачи.
@MainActor enum RoomPictureEdit {
    struct Result {
        let image: UIImage
        /// Правка легла точно.
        let exact: Bool
        let fov: Double
    }

    static let inexact = "Правка легла неточно — показан лучший вариант. Прежний — в «Раньше»."

    /// nil — человек не дал согласия на ИИ.
    static func apply(to current: UIImage, at mark: CGPoint, text: String, reference: PhotoItem?, planID: UUID, proposalID: UUID, fov known: Double?,
                      store: AppStore) async throws -> Result? {
        let fov = known ?? Self.estimatedFOV(current)
        let marked = Self.marked(current, at: mark)
        let plan = store.floorPlans.first { $0.id == planID }
        let concept = plan?.proposals.first { $0.id == proposalID }
        // Согласие — до перевода запроса: окно называет то, что уйдёт нейросети, — фото рендера.
        guard await AIConsent.require(.photo) else { return nil }
        var instruction = await store.englishPrompt(text)
        var references: [MaterialReference] = []
        if let reference {
            references = [reference.reference(placement: MaterialChoice(ru: "в отмеченное место", en: "inside the red circle"))]
            if instruction.isEmpty { instruction = "put the product from reference image 2 here" }
        }
        let lead = "Image 1 is a finished photorealistic photo of this room; the red circle marks the only area to change."
        let facts = plan.map { lead + " " + Room3DBuilder.facts(plan: $0, proposal: concept) } ?? lead
        let liveID = "render-\(proposalID.uuidString)"
        LiveProgress.shared.start(liveID, kind: "render", title: "Правка рендера".tr, symbol: "wand.and.stars", stage: "Меняем отмеченное место…".tr,
                                  place: plan?.name, expected: 45)
        // Ту же правку, за которую уже заплатили, а увидеть не успели, сервер отдаст по прежнему ключу.
        let requestKey = FrameKeys.shared.beginEdit("render:\(proposalID.uuidString):\(UUID().uuidString.prefix(8))", of: current, text: text, at: mark,
                                                    goods: [reference?.title].compactMap { $0 }, engine: store.renderPrefer)
        let edits = references
        let job = RenderJobState.shared("plan-" + proposalID.uuidString)
        var recipe = RenderRecipe(feature: .roomEdit, view: .interior, fov: fov, aspect: LockedShots.aspect(of: current))
        recipe.outside = .sketch
        recipe.allowDecor = false
        recipe.edit = instruction
        // Попыток не больше, чем в цене на кнопке: кадр и запас перерисовок задачи на один кадр.
        // Свой запуск: рендер комнаты того же дизайна, начатый рядом, не тратит и не пополняет запас этой правки.
        let editRun = job.begin(frames: 1)
        let maxAttempts = 1 + GeometryLockedRender.retryBudget(frames: 1)
        var best: (image: UIImage, score: Double)?
        var accepted: UIImage?
        do {
            // Закреплённый движок дома отверг запрос или временно недоступен — та же попытка движками сервера по порядку.
            var useAuto = false
            var engineRetried = false
            var attempt = 1
            attempts: while attempt <= maxAttempts {
                try Task.checkCancellation()
                recipe.attempt = attempt
                let asked = recipe
                let key = requestKey + ":a\(attempt)"
                let engine = useAuto ? nil : job.engine
                let seed = (job.seed + attempt - 1) % 2_147_483_648
                let rendered: RenderedImage
                do {
                    rendered = try await RenderRetry.run {
                        try await store.recipeRender(marked, recipe: asked, facts: facts, products: edits, engine: engine,
                                                     seed: seed, requestKey: key)
                    }
                } catch {
                    if error is CancellationError { throw error }
                    if let rejected = error as? RenderEngineRejected, engine != nil, !engineRetried {
                        // Движка нет на сервере — закрепление дома снимается; временный сбой — только эта правка идёт с подстраховкой.
                        if !rejected.transient { job.unpin() }
                        useAuto = true
                        engineRetried = true
                        continue attempts
                    }
                    // Уже есть вариант — показываем его; нет ни одного — это ошибка правки.
                    if best == nil { throw error }
                    break attempts
                }
                PerfTrack.answer(requestKey: key, engine: rendered.title, credits: rendered.chargedCredits)
                // Совмещение и вклейка по пикселям — не на главном потоке (большой рендер иначе подвешивает экран).
                let result = rendered.image
                let check = await Task.detached(priority: .userInitiated) {
                    Self.editComposite(original: current, result: result, mark: mark)
                }.value
                let score = check.recall - 5 * check.red
                if score > (best?.score ?? -.infinity) { best = (check.image, score) }
                if check.recall >= 0.85 && check.red <= 0.02 {
                    accepted = check.image
                    break attempts
                }
                var fixes: [String] = []
                if check.recall < 0.85 { fixes.append("Keep everything outside the red circle exactly as in image 1; no shift, no zoom.") }
                if check.red > 0.02 { fixes.append("Remove the red circle completely.") }
                recipe.fix = fixes.joined(separator: " ")
                guard attempt < maxAttempts, editRun.useRetry() else { break attempts }
                attempt += 1
            }
            guard let picture = accepted ?? best?.image else { throw ClaudeError.badResponse }
            // Правка не легла точно — в журнале скорости итог «лучший вариант».
            if accepted == nil { PerfTrack.answer(requestKey: requestKey, engine: nil, credits: nil, attempts: 0, outcome: .best) }
            await Task.detached(priority: .userInitiated) { StudioRenders.save(picture, proposal: proposalID, fov: fov) }.value
            FrameKeys.shared.done(requestKey)
            let title = "Рендер".tr
            Task.detached(priority: .utility) { _ = MyFiles.add(picture, to: .renders, title: title) }
            LiveProgress.shared.finish(liveID, stage: "Рендер изменён".tr, action: "Смотреть".tr)
            return Result(image: picture, exact: accepted != nil, fov: fov)
        } catch {
            if case ClaudeError.badResponse = error { FrameKeys.shared.done(requestKey) }
            HelperCenter.shared.offerTopUp(error)
            LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true)
            throw error
        }
    }

    // MARK: Метка и вклейка

    /// Угол обзора кадра без записанного угла (рендеры прошлых версий, кадры презентации): камера комнаты по умолчанию —
    /// 72° по вертикали (`Room3DBuilder`), пересчитанные в горизонтальный угол по пропорции самого кадра.
    static func estimatedFOV(_ image: UIImage) -> Double {
        let aspect = Double(image.size.width / max(1, image.size.height))
        let half = tan(72 * Double.pi / 360) * max(0.01, aspect)
        return 2 * atan(half) * 180 / Double.pi
    }

    /// Ответ ИИ на правку → кадр, где изменено только место в круге.
    /// recall — доля линий исходника вне 1,3 r, которые нашлись в ответе после совмещения (кадр не сдвинут и не увеличен);
    /// red — доля красных точек на кольце 0,85–1,15 r (ИИ не стёр круг‑метку).
    nonisolated static func editComposite(original: UIImage, result: UIImage, mark: CGPoint) -> (image: UIImage, recall: Double, red: Double) {
        let size = CGSize(width: original.size.width * original.scale, height: original.size.height * original.scale)
        let fitted = LockedShots.filled(result, size: size)
        let radius = size.width * 0.09
        var recall = 0.0, dx = 0.0, dy = 0.0, scale = 1.0
        if let reference = RenderSketch.gray(original), let candidate = RenderSketch.gray(fitted) {
            let edges = RenderVerifier.edges(reference)
            // Внутри круга ИИ и должен был всё поменять: считаются только линии дальше 1,3 r от центра.
            var outside = GrayMap(width: reference.width, height: reference.height, fill: 0)
            let k = Double(reference.width) / Double(max(1, size.width))
            let cx = Double(mark.x) * Double(reference.width), cy = Double(mark.y) * Double(reference.height)
            let limit = Double(radius) * k * 1.3
            for y in 0..<outside.height {
                for x in 0..<outside.width {
                    let ox = Double(x) + 0.5 - cx, oy = Double(y) + 0.5 - cy
                    if ox * ox + oy * oy > limit * limit { outside.values[y * outside.width + x] = 1 }
                }
            }
            let fit = RenderVerifier.register(reference: edges, candidate: candidate, mask: outside)
            recall = fit.recall
            dx = fit.dx
            dy = fit.dy
            scale = fit.scale
        }
        let registered = RenderSketch.register(fitted, to: size, dx: dx, dy: dy, scale: scale)
        let center = CGPoint(x: mark.x * size.width, y: mark.y * size.height)
        let disk = RenderSketch.diskMask(size: size, center: center, radius: radius * 1.12, feather: radius * 0.25)
        let composite = RenderSketch.composite(base: original, over: registered, mask: disk, matchGain: false)
        return (composite, recall, redShare(registered, mark: mark))
    }

    /// Доля «красной метки» на кольце 0,85–1,15 r вокруг отмеченного места (r = 0,09 ширины, как у `marked`).
    nonisolated static func redShare(_ image: UIImage, mark: CGPoint) -> Double {
        let width = 512
        let height = max(1, Int((Double(width) * Double(image.size.height / max(1, image.size.width))).rounded()))
        guard let pixels = RenderSketch.rgba(image, width: width, height: height), pixels.count >= width * height * 4 else { return 0 }
        let r = Double(width) * 0.09
        let cx = Double(mark.x) * Double(width), cy = Double(mark.y) * Double(height)
        var ring = 0, red = 0
        let y0 = max(0, Int(cy - r * 1.15) - 1), y1 = min(height - 1, Int(cy + r * 1.15) + 1)
        let x0 = max(0, Int(cx - r * 1.15) - 1), x1 = min(width - 1, Int(cx + r * 1.15) + 1)
        guard y0 <= y1, x0 <= x1 else { return 0 }
        for y in y0...y1 {
            for x in x0...x1 {
                let d = hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy)
                guard d >= r * 0.85, d <= r * 1.15 else { continue }
                ring += 1
                let i = (y * width + x) * 4
                let R = Double(pixels[i]) / 255, G = Double(pixels[i + 1]) / 255, B = Double(pixels[i + 2]) / 255
                if R > 0.6, G < 0.35, B < 0.35, R - max(G, B) > 0.3 { red += 1 }
            }
        }
        return ring > 0 ? Double(red) / Double(ring) : 0
    }

    /// Красный круг в отмеченном месте (для ИИ: «менять здесь»).
    static func marked(_ image: UIImage, at point: CGPoint) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            let radius = size.width * 0.09
            let center = CGPoint(x: point.x * size.width, y: point.y * size.height)
            context.cgContext.setStrokeColor(UIColor.red.cgColor)
            context.cgContext.setLineWidth(max(4, size.width * 0.006))
            context.cgContext.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }
}

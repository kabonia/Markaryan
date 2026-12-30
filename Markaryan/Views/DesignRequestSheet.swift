import SwiftUI
import Combine

/// «Сделать дизайн»: назначение → стиль → пожелания. Кнопка с ценой закреплена внизу; комнату в этом стиле можно увидеть сразу.
struct DesignRequestSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @ObservedObject private var previews = StylePreviews.shared
    /// Тип по скану, названию или прошлому варианту.
    var suggested: RoomKind? = nil
    var reason: String? = nil
    /// Комната: по её 3D‑макету рисуется проба стиля.
    var plan: FloorPlan? = nil
    /// Простой вариант — мебель ставит сам iPhone, бесплатно: предлагаем, когда ИИ не ответит или не хватает кредитов.
    /// nil — экран умеет только ИИ.
    var onSimple: ((String, String, String) -> Void)? = nil
    let onSubmit: (String, String, String) -> Void
    /// За человека не выбрано ничего: ИИ начнёт, только когда выбран стиль и нажата кнопка.
    @State private var style: DesignStyle?
    @State private var purpose = ""
    @State private var wishes = ""
    @State private var own: [String: UIImage] = [:]
    @State private var viewing: PhotoSheetItem?
    // «Как в гостиной» и вкусы из памяти Ники
    @State private var examples: [RoomExample] = []
    @State private var example: RoomExample?
    @State private var tastes: [String] = []
    @State private var skipped: Set<String> = []
    @StateObject private var task = AITask()

    private let purposes = ["Санузел", "Кухня", "Кухня‑гостиная", "Гостиная", "Спальня", "Детская", "Кабинет", "Прихожая", "Студия", "Терраса"]
    private var chosen: RoomKind? { RoomKind.keyword(purpose) }
    /// Стиль образца, даже если ИИ назвал его по‑своему и плитки с ним нет.
    private var styleName: String? { style?.title ?? example?.style }

    var body: some View {
        let _ = task.now("Дизайн комнаты".tr, price: onlySimple ? .free : gate.price, blocked: submitReason, running: false) { asked() }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !examples.isEmpty { exampleBlock }
                purposeBlock
                DesignBlock(title: "Стиль", asks: styleName == nil) {
                    StyleStrip(selection: Binding(get: { style }, set: { style = $0; example = nil }), previews: own)
                    if let style, plan != nil, store.photorealAvailable { myRoom(style) }
                }
                DesignBlock(title: "Пожелания", value: "по желанию") {
                    WishField(example: (chosen == .bathroom ? "Например: душ вместо ванны, место под стиральную машину" : "Например: рабочее место у окна, кровать 180 см").tr, text: $wishes)
                    if !tastes.isEmpty { tasteChips }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { bottom }
        .pageTitle("Сделать дизайн").helperScreen("Сделать дизайн", details: "Комната: \(purpose.isEmpty ? "не выбрана" : purpose). Стиль: \(styleName ?? "не выбран").")
        .aiTask(task, words: $wishes)
        .windowBar { dismiss() }
        .fullScreenCover(item: $viewing) { item in RenderResultView(image: item.image, title: style?.title ?? "Рендер") }
        .holdsScreen(styleName != nil || !wishes.isEmpty)
        .onAppear {
            if purpose.isEmpty, let kind = guess?.kind ?? suggested { purpose = kind.purposeTitle }
            Task { await loadOwn() }
            loadHints()
        }
        .onReceive(StudioReel.bus) { word in
            if word.hasPrefix("design-style ") { style = DesignStyle.all.first { $0.id == String(word.dropFirst(13)) } }
            if word.hasPrefix("design-room ") { purpose = String(word.dropFirst(12)) }
            if word == "design-simple" { submit(simple: true) }
        }
        .onReceive(previews.saved) { id in if id == plan?.id { Task { await loadOwn() } } }
    }

    private func loadOwn() async {
        guard let plan else { return }
        let found = await StylePreviews.all(plan.id)
        withAnimation(.snappy) { own = found }
    }

    private func loadHints() {
        guard examples.isEmpty, tastes.isEmpty else { return }
        let hints = store.designHints(plan?.id)
        examples = hints.examples
        tastes = hints.tastes
    }

    // MARK: Как в другой комнате

    /// Одна комната — последняя с дизайном; остальные — «Другая комната».
    private var exampleBlock: some View {
        let shown = example ?? examples[0], on = example != nil
        return DesignBlock(title: "Повторить стиль другой комнаты") {
            Button { pick(on ? nil : shown) } label: {
                HStack(spacing: 14) {
                    MaketRoomPicture(planID: shown.id, maxPixel: 300).frame(width: 92, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: String(format: "Как в комнате «%@»".tr, shown.name.tr)).font(.headline).foregroundStyle(Theme.ink)
                        Text(verbatim: shown.style.tr).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(on ? Theme.accent : Theme.faint)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityAddTraits(on ? .isSelected : [])
            if examples.count > 1 {
                Menu {
                    ForEach(examples) { item in Button { pick(item) } label: { Text(verbatim: item.name.tr + " · " + item.style.tr) } }
                } label: {
                    Text("Другая комната").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
        }
    }

    private func pick(_ item: RoomExample?) {
        Haptics.selection()
        withAnimation(.snappy) {
            example = item
            style = item.flatMap { picked in DesignStyle.all.first { $0.title == picked.style } }
        }
    }

    // MARK: Вкусы

    private var tasteChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ника помнит ваши вкусы. Лишнее снимите касанием.").captionStyle().fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8) {
                ForEach(tastes, id: \.self) { taste in
                    let on = !skipped.contains(taste)
                    Button { Haptics.selection(); if on { skipped.insert(taste) } else { skipped.remove(taste) } } label: {
                        Text(verbatim: taste).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 44).maketChoice(on)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Назначение

    private var guess: RoomKind.Guess? { plan.flatMap { RoomKind.guess($0) } }

    private var purposeBlock: some View {
        DesignBlock(title: "Какая это комната?", asks: purpose.isEmpty) {
            if let line = suggestion { Text(verbatim: line).captionStyle().fixedSize(horizontal: false, vertical: true) }
            FlowChips(items: purposes, selection: $purpose)
            if let kind = guess?.kind ?? suggested, let chosen, kind != chosen {
                Label(String(format: "Похоже на другое: %@. Проверьте, пожалуйста.".tr, kind.russianName.tr), systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// «Похоже, это кухня — по названию», «Похоже, это кухня: камера увидела — плита». Тип выбрал сам человек — не гадаем.
    private var suggestion: String? {
        guard let guess else {
            return suggested.map { String(format: "Похоже, это %@".tr, $0.russianName.tr) + (reason.map { " — \($0.tr)" } ?? "") }
        }
        let kind = guess.kind.russianName.tr
        switch guess.reason {
        case .chosen: return nil
        case .name: return String(format: guess.format.tr, kind)
        case .objects(let seen):
            guard !seen.isEmpty else { return String(format: "Похоже, это %@".tr, kind) }
            return String(format: guess.format.tr, kind, seen.map { $0.tr.lowercased() }.joined(separator: ", "))
        }
    }

    // MARK: Своя комната в этом стиле

    @ViewBuilder private func myRoom(_ style: DesignStyle) -> some View {
        let id = plan.map { StylePreviews.key($0.id, style.id) } ?? ""
        if let run = previews.runs[id] {
            AIWaitCard(.stylePreview, startedAt: run, picture: StylePicture.image(style.id))
        } else if let plan, let image = own[style.id] {
            Button { Haptics.tap(); viewing = PhotoSheetItem(image: StylePreviews.whole(plan.id, style.id) ?? image) } label: {
                Color.clear.aspectRatio(image.size, contentMode: .fit)
                    .overlay { LocalThumbnail(url: StylePreviews.url(plan.id, style.id), maxPixel: 1200).id(ObjectIdentifier(image)) }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    .overlay(alignment: .topLeading) { MaketTag("Ваша комната", kind: .photo).padding(10) }
                    .overlay(alignment: .bottomTrailing) { MadeByAIBadge().padding(10) }
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityLabel(Text(verbatim: "Ваша комната".tr + ". " + style.title.tr))
            if StylePreviews.isOld(plan, style.id) {
                Text("Комнату поправили — на картинке она прежняя.").captionStyle().fixedSize(horizontal: false, vertical: true)
                drawButton("Нарисовать заново", style)
            }
        } else {
            drawButton("Показать мою комнату", style)
            Text("Одна картинка, чтобы примерить стиль. Около 30 секунд.").captionStyle()
        }
        if let failure = previews.failures[id] { DesignFailureCard(text: failure) { draw(style) } }
    }

    private func drawButton(_ title: String, _ style: DesignStyle) -> some View {
        let price = StudioRenderPricing.hd()
        return Button { Haptics.tap(); draw(style) } label: { SecondaryActionLabel(title: price.isLoading ? title : title.tr + " · " + price.text, icon: "eye") }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(!previews.runs.isEmpty)
    }

    private func draw(_ style: DesignStyle) {
        guard let plan else { return }
        previews.draw(style, plan: plan, store: store)
    }

    // MARK: Главная кнопка

    /// ИИ сейчас не ответит: на кнопке не цена, а то, что iPhone сделает сам.
    private var onlySimple: Bool { onSimple != nil && RoomDesignJobs.onlySimple(store) }
    private var gate: AIGate { billing.gate(.roomDesign, online: network.online) }

    @ViewBuilder private var bottom: some View {
        let gate = self.gate, wait = submitReason
        if onlySimple {
            PrimaryButton(title: "Простой вариант · бесплатно", icon: "wand.and.stars") { submit(simple: true) }.maketDisabled(wait, dims: false).reelSpot("Простой вариант")
            Text(network.online ? "ИИ сейчас недоступен — мебель расставит сам iPhone." : "Нет связи — мебель расставит сам iPhone.")
                .pinnedNote()
        } else {
            PrimaryButton(title: gate.button("Сделать дизайн"), icon: gate.missing == nil ? "wand.and.stars" : "plus") { press(gate) }
                .maketDisabled(wait ?? (gate.enabled ? nil : gate.note), dims: false)
            if gate.missing != nil, let note = gate.note { Text(verbatim: note).pinnedNote() }
            if gate.missing != nil, wait == nil, onSimple != nil {
                MaketButton(title: "Простой вариант · бесплатно", icon: "iphone", primary: false, fill: true) { submit(simple: true) }
            } else if let path {
                Text(verbatim: path).pinnedNote()
            }
        }
    }

    /// Во что обойдётся весь путь: «Дизайн — 7 кредитов, потом рендеры — до 16 кредитов».
    private var path: String? {
        let design = billing.price(.roomDesign), renders = billing.price(.render, frames: RoomRenderJobs.limit)
        guard plan != nil, store.photorealAvailable, design.credits != nil, renders.credits != nil else {
            return "Расстановка мебели, отделка и материалы. Обычно 1–2 минуты.".tr
        }
        return String(format: "Дизайн — %@, потом рендеры — %@".tr, design.text, renders.text)
    }

    /// Почему кнопка недоступна. Русский ключ; nil — всё выбрано.
    private var submitReason: String? {
        if purpose.isEmpty { return "Выберите, какая это комната." }
        if styleName == nil { return "Выберите стиль." }
        return nil
    }

    private func press(_ gate: AIGate) {
        switch gate.action {
        case .topUp: open(.credits)
        case .retry: Task { await billing.refreshBalance() }
        case .wait: break
        case .run: submit(simple: false)
        }
    }

    /// То же самое голосом: Ника называет цену и начинает после «да».
    private func asked() -> AssistantOutcome {
        guard !onlySimple else { return AITask.started("Дизайн комнаты".tr) { submit(simple: true) } }
        let gate = self.gate
        switch gate.action {
        case .run: return AITask.started("Дизайн комнаты".tr) { submit(simple: false) }
        case .topUp:
            press(gate)
            return AssistantScreenText.failed("Не хватает кредитов".tr)
        case .retry, .wait:
            press(gate)
            return AssistantScreenText.failed(gate.note ?? "Баланс ещё загружается — скажите ещё раз через пару секунд".tr)
        }
    }

    private func submit(simple: Bool) {
        guard submitReason == nil, let styleName else { return }
        let wanted = DesignTastes.wishes(wishes, example: example, tastes: tastes.filter { !skipped.contains($0) })
        if simple { onSimple?(styleName, purpose, wanted) } else { onSubmit(styleName, purpose, wanted) }
        dismiss()
    }

    /// Комната, одетая в стиль, — для пробы: расстановка и отделка встроенного дизайнера, цвета стен и пола — с карточки
    /// стиля (палитра: стена, пол, акцент, текстиль).
    static func styledProposal(_ item: DesignStyle, plan: FloorPlan) -> DesignProposal? {
        guard var proposal = OfflineDesigner.propose(plan: plan, style: item.title, purpose: "", wishes: "") else { return nil }
        proposal.palette = item.palette
        if let wall = item.palette.first { proposal.walls.color = wall }
        if item.palette.count > 1 { proposal.floor.color = item.palette[1] }
        proposal.renderPromptEnglish = item.english
        return proposal
    }
}

private extension View {
    /// Подписи под кнопкой — от левого края, как и причина, почему она серая.
    func pinnedNote() -> some View {
        captionStyle().multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Пробы стилей: «Показать мою комнату»

/// Рисует приложение, а не лист: закрыли — картинка всё равно сохранится у комнаты и будет ждать в этом же листе.
/// Файлы — рядом с «Как станет»: RoomLooks/<комната>-style-<стиль>.jpg.
@MainActor final class StylePreviews: ObservableObject {
    static let shared = StylePreviews()

    /// Когда начали, по «<комната>-style-<стиль>».
    @Published private(set) var runs: [String: Date] = [:]
    @Published private(set) var failures: [String: String] = [:]
    /// Ключ пробы, ответ на которую не дошёл (связь, срок): «Повторить» забирает ту же картинку без второй оплаты. Комнату успели
    /// поправить — картинка нужна другая.
    private var pending: [String: (room: Date?, nonce: String)] = [:]
    /// Комната, у которой появилась картинка.
    let saved = PassthroughSubject<UUID, Never>()

    nonisolated static func key(_ plan: UUID, _ style: String) -> String { "\(plan.uuidString)-style-\(style)" }

    nonisolated static func url(_ plan: UUID, _ style: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("RoomLooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(key(plan, style) + ".jpg")
    }

    /// Уменьшенные — для плиток стилей.
    static func all(_ plan: UUID) async -> [String: UIImage] {
        await Task.detached(priority: .userInitiated) {
            HouseBuildBox(value: DesignStyle.all.reduce(into: [String: UIImage]()) { out, style in out[style.id] = RenderThumbnails.thumbnail(url(plan, style.id), maxPixel: 600) })
        }.value.value
    }

    static func whole(_ plan: UUID, _ style: String) -> UIImage? { UIImage(contentsOfFile: url(plan, style).path) }

    /// Комнату поправили после пробы.
    static func isOld(_ plan: FloorPlan, _ style: String) -> Bool {
        guard let edited = plan.editedAt, let file = try? FileManager.default.attributesOfItem(atPath: url(plan.id, style).path) else { return false }
        return (file[.modificationDate] as? Date).map { $0 < edited } ?? false
    }

    /// Точный 3D‑вид от входа → картинка в стиле через общий конвейер. Стиль сначала ставится в 3D (отделка, цвета, мебель):
    /// ИИ добавляет только материалы и свет, а сверка линий сравнивает одно и то же.
    func draw(_ item: DesignStyle, plan: FloorPlan, store: AppStore) {
        let id = Self.key(plan.id, item.id)
        guard runs[id] == nil, !ExampleHouse.shared.stops(.render) else { return }
        runs[id] = Date()
        failures[id] = nil
        let nonce = pending[id].flatMap { $0.room == plan.editedAt ? $0.nonce : nil } ?? String(UUID().uuidString.prefix(8))
        pending[id] = (plan.editedAt, nonce)
        // Дороже цены на кнопке сервер не спишет, а спросит.
        let launch = AILaunch(.render, price: StudioRenderPricing.hd().launch, place: AIPlace(title: plan.name, planID: plan.id))
        Task {
            defer { runs[id] = nil }
            let styled = DesignRequestSheet.styledProposal(item, plan: plan)
            guard let shot = Room3DBuilder.interiorShots(plan: plan, proposal: styled).first,
                  let sketch = await LockedShots.roomAsync(plan: plan, proposal: styled, shot: shot) else {
                failures[id] = "Не получилось снять вид комнаты. Проверьте размеры и попробуйте ещё раз."
                return
            }
            var recipe = RenderRecipe(feature: .design, view: .interior, fov: sketch.fov, aspect: "4:3")
            recipe.light = .day
            recipe.outside = .plain
            // Только материалы и цвета стиля: вид комнаты, размеры и отделка — в фактах.
            recipe.style = item.english
            // Свой «почерк» у каждого стиля этой комнаты: пробы не тянут материалы друг у друга.
            let job = RenderJobState.shared("style-\(plan.id)-\(item.id)")
            job.begin(frames: 1)
            do {
                let look = recipe
                let result = try await launch.run {
                    try await LockedShots.render(sketch, recipe: look, facts: Room3DBuilder.facts(plan: plan, proposal: styled),
                                                 requestKey: "render:style-\(plan.id)-\(item.id):\(nonce)",
                                                 library: .renders, useAnchor: false, job: job, store: store)
                }
                pending[id] = nil
                guard !result.fallback else {
                    // ИИ исказил комнату: её точный 3D‑вид за «комнату в этом стиле» не выдаём, кредиты сервер вернул.
                    failures[id] = result.fallbackMessage(" ")
                    Haptics.warning()
                    return
                }
                guard let data = result.image.jpegData(compressionQuality: 0.88), (try? data.write(to: Self.url(plan.id, item.id), options: .atomic)) != nil else {
                    pending[id] = (plan.editedAt, nonce)
                    failures[id] = "Не хватает места на iPhone. Освободите немного и нажмите «Повторить»: картинка уже оплачена."
                    Haptics.warning()
                    return
                }
                Haptics.success()
                saved.send(plan.id)
            } catch {
                if error is ClaudeError { pending[id] = nil }
                failures[id] = error.localizedDescription
                HelperCenter.shared.offerTopUp(error)
            }
        }
    }
}

/// A tiny interior drawn in four colours: wall, floor, sofa, accent.
struct StyleRoomIllustration: View {
    let palette: [String]
    private func color(_ index: Int, _ fallback: Color) -> Color { palette.indices.contains(index) ? (Color(hex: palette[index]) ?? fallback) : fallback }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let wall = color(0, .gray), floor = color(1, .brown), sofa = color(2, .black), accent = color(3, .orange)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [wall, wall.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                // Window with daylight
                RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Color.white.opacity(0.95), Color(red: 0.80, green: 0.88, blue: 0.95)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.22, height: h * 0.38).offset(x: w * 0.66, y: h * 0.12)
                Rectangle().fill(sofa.opacity(0.35)).frame(width: 1.5, height: h * 0.38).offset(x: w * 0.77 - 0.75, y: h * 0.12)
                // Picture on the wall
                RoundedRectangle(cornerRadius: 2).fill(accent.opacity(0.85))
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(sofa.opacity(0.4), lineWidth: 1))
                    .frame(width: w * 0.16, height: h * 0.18).offset(x: w * 0.22, y: h * 0.18)
                // Floor
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.68)); path.addLine(to: CGPoint(x: w, y: h * 0.68))
                    path.addLine(to: CGPoint(x: w, y: h)); path.addLine(to: CGPoint(x: 0, y: h)); path.closeSubpath()
                }
                .fill(LinearGradient(colors: [floor, floor.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                // Rug
                Ellipse().fill(accent.opacity(0.35)).frame(width: w * 0.5, height: h * 0.12).offset(x: w * 0.16, y: h * 0.80)
                // Sofa
                RoundedRectangle(cornerRadius: 5).fill(sofa).frame(width: w * 0.46, height: h * 0.14).offset(x: w * 0.12, y: h * 0.52)
                RoundedRectangle(cornerRadius: 6).fill(sofa.opacity(0.9)).frame(width: w * 0.50, height: h * 0.12).offset(x: w * 0.10, y: h * 0.62)
                RoundedRectangle(cornerRadius: 3).fill(accent).frame(width: w * 0.09, height: h * 0.08).offset(x: w * 0.16, y: h * 0.55)
                // Floor lamp
                Rectangle().fill(sofa.opacity(0.8)).frame(width: 1.5, height: h * 0.36).offset(x: w * 0.66, y: h * 0.40)
                MaketPlate().fill(accent.opacity(0.9)).frame(width: w * 0.08, height: h * 0.06).offset(x: w * 0.625, y: h * 0.36)
                Circle().fill(Color.yellow.opacity(0.18)).frame(width: w * 0.22, height: w * 0.22).blur(radius: 8).offset(x: w * 0.555, y: h * 0.26)
                // Plant
                Circle().fill(Color(red: 0.36, green: 0.52, blue: 0.36)).frame(width: w * 0.10, height: w * 0.10).offset(x: w * 0.84, y: h * 0.55)
                RoundedRectangle(cornerRadius: 2).fill(floor.opacity(0.9)).frame(width: w * 0.06, height: h * 0.08).offset(x: w * 0.86, y: h * 0.63)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Wrapping chips (simple flow layout).
struct FlowChips: View {
    let items: [String]
    @Binding var selection: String
    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button { Haptics.tap(); selection = item } label: {
                    Text(item.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(selection == item)
                }
                .buttonStyle(.pressScale)
                .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Ряды по центру, а не от левого края.
    var centered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 360, rows = rows(subviews, maxWidth)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: centered ? maxWidth : min(maxWidth, rows.map(\.width).max() ?? 0), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, bounds.width) {
            var x = bounds.minX + (centered ? max(0, (bounds.width - row.width) / 2) : 0)
            for index in row.items {
                let size = Self.whole(subviews[index])
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    /// Размер до целых точек вверх: из‑за доли точки слово обрывалось многоточием — «Моск…».
    private static func whole(_ view: LayoutSubview) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        return CGSize(width: size.width.rounded(.up) + 1, height: size.height.rounded(.up))
    }

    private struct Row { var items: [Int] = [], width: CGFloat = 0, height: CGFloat = 0 }

    private func rows(_ subviews: Subviews, _ maxWidth: CGFloat) -> [Row] {
        var out = [Row()]
        for (index, subview) in subviews.enumerated() {
            let size = Self.whole(subview)
            if !out[out.count - 1].items.isEmpty, out[out.count - 1].width + spacing + size.width > maxWidth { out.append(Row()) }
            out[out.count - 1].width += (out[out.count - 1].items.isEmpty ? 0 : spacing) + size.width
            out[out.count - 1].height = max(out[out.count - 1].height, size.height)
            out[out.count - 1].items.append(index)
        }
        return out
    }
}

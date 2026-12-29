import SwiftUI
import QuickLook

// MARK: - Вкладка «Дизайн» страницы комнаты
// Сверху — как станет: рендеры выбранного варианта; ниже варианты плитками и что с ними делают. Работает ИИ — вместо платной
// кнопки его ход, не вышло — почему и что нажать. Жёлтую кнопку внизу ставит страница (`RoomButton.on`).

struct RoomDesignTab: View {
    let plan: FloorPlan
    let facts: RoomFacts
    @Binding var samples: [MaterialReference]
    /// Дело кнопки `RoomButton` — то же, что у жёлтой внизу.
    let press: (RoomButton) -> Void
    let newDesign: () -> Void
    @ObservedObject private var designs = RoomDesignJobs.shared

    var body: some View {
        let variant = plan.chosenVariant
        if let job = designs.job(plan.id) { RoomDesignJobCard(plan: plan, job: job) }
        if let variant {
            RoomLookBlock(plan: plan, variant: variant, facts: facts, samples: samples, press: press)
            RoomVariantGrid(plan: plan, busy: facts.designing, newDesign: newDesign)
        } else if designs.job(plan.id) == nil {
            RoomLookEmpty(plan: plan)
        }
        RoomDesignActions(plan: plan, variant: variant, facts: facts, samples: $samples, press: press)
    }
}

/// Образец плитки или мебели для рендера.
enum RoomSamples {
    /// Нераспознанный образец в рендер не попадёт — не даём заплатить без него. Русский ключ; nil — всё готово.
    static func reason(_ samples: [MaterialReference]) -> String? {
        if samples.contains(where: \.recognizing) { return "Подождите: ИИ узнаёт ваш образец." }
        return samples.contains { $0.failure != nil } ? "Образец не узнали — повторите или уберите его." : nil
    }
}

// MARK: - Дизайн делается или не вышел

/// Ход ИИ вместо кнопки с ценой: ушли и вернулись — он на месте. Не вышло — причина и две кнопки.
private struct RoomDesignJobCard: View {
    let plan: FloorPlan
    let job: RoomDesignJobs.Job
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared

    var body: some View {
        if let failure = job.failure {
            failed(failure)
        } else if job.simple {
            HStack(spacing: 12) {
                ProgressView()
                Text("Расставляем мебель…").font(.headline).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            .padding(16).softCard()
        } else {
            AIWaitCard(.roomDesign, startedAt: job.startedAt, expected: RoomDesignJobs.expected)
        }
    }

    private func failed(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(Theme.danger).accessibilityHidden(true)
                Text(reason.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { Haptics.tap(); RoomDesignJobs.shared.clear(plan.id) } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.top, -12).padding(.trailing, -10)
                .accessibilityLabel(Text("Закрыть"))
            }
            again
            if job.offersSimple {
                MaketButton(title: "Простой вариант · бесплатно", icon: "iphone", primary: false, fill: true) {
                    RoomDesignJobs.shared.startSimple(job.request, plan: plan, store: store)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    @ViewBuilder private var again: some View {
        let gate = billing.gate(.roomDesign, online: network.online)
        if job.simple {
            EmptyView()
        } else if job.needsCredits || gate.missing != nil {
            MaketButton(title: "Пополнить", icon: "plus", primary: false, fill: true) { open(.credits) }
        } else {
            MaketButton(title: gate.button("Сделать ещё раз"), icon: "arrow.clockwise", primary: false, fill: true) { repeatDesign() }
                .maketDisabled(gate.enabled ? nil : gate.note, dims: false)
        }
    }

    private func repeatDesign() {
        let id = plan.id
        RoomDesignJobs.shared.start(job.request, plan: plan, image: RoomPlanPicture.forAI(plan), store: store) { AppNavigator.shared.go(.room(id, .design)) }
    }
}

// MARK: - Как станет

/// Рендеры выбранного варианта крупно, под ними — всё ли вышло и куда их отправить.
private struct RoomLookBlock: View {
    let plan: FloorPlan
    let variant: DesignVariant
    let facts: RoomFacts
    let samples: [MaterialReference]
    let press: (RoomButton) -> Void
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var jobs = RoomRenderJobs.shared
    @State private var shown: RoomRender?
    @State private var files: Files?
    @State private var sending = false
    @State private var note: Saved?

    private struct Files: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    private enum Saved { case done, refused }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if facts.rendering { progress }
            RoomVariantPictures(plan: plan, variant: variant, tag: String(format: "Вариант %lld".tr, variant.number)) { shown = $0 }
            if variant.proposal.isSimple { RoomSimpleNote() }
            status
            if let button = RoomButton.second(.design, facts), case .makeRenders = button.action {
                RoomPriceButton(button: button, icon: "photo", primary: false, blocked: RoomSamples.reason(samples)) { press(button) }
            }
            if facts.renders.hasPictures { share }
        }
        .fullScreenCover(item: $shown) { render in RoomRenderViewer(plan: plan, render: render) { fresh() } }
        .sheet(item: $files) { ActivityShareSheet(items: $0.urls) }
    }

    private func fresh() -> [RoomRender] {
        let variant = store.floorPlans.first { $0.id == plan.id }?.chosenVariant
        return variant.map { RoomRender.list($0, store) } ?? []
    }

    /// Готовые кадры появляются по одному.
    @ViewBuilder private var progress: some View {
        let job = jobs.job(variant.id)
        let done = job?.photos ?? []
        let part = job.map { $0.total > 0 ? Double($0.done) / Double($0.total) : 0 } ?? 0
        AIWaitCard(.render, stage: job?.stage, startedAt: job?.startedAt, progress: part > 0 ? part : nil,
                   onCancel: { RoomRenderJobs.shared.stop(variant.id) })
        if !done.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(done.indices, id: \.self) { index in
                        Image(uiImage: done[index]).resizable().scaledToFill().frame(width: 180, height: 135).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var status: some View {
        let renders = facts.renders
        if let failure = jobs.job(variant.id)?.failure {
            DesignFailureCard(text: renders.isPartial ? made(renders) + ". " + failure : failure)
        } else if facts.rendering {
            EmptyView()
        } else if renders.isPartial {
            line(made(renders), "photo.on.rectangle")
        } else if renders.outdated {
            line("Комнату поправили после рендеров — на картинках она прежняя.", "clock.arrow.circlepath")
        } else if renders.elsewhere {
            line("Рендеров нет на этом iPhone — их сделали на другом.", "iphone")
        }
    }

    private func made(_ renders: RoomRenders) -> String {
        String(format: "Готово %lld фото из %lld".tr, renders.ready + renders.exact, renders.planned)
    }

    private func line(_ text: String, _ symbol: String) -> some View {
        Label(text.tr, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var share: some View {
        MaketButtonRow {
            MaketButton(title: "Отправить", icon: "paperplane", primary: false, fill: true) { send() }.disabled(sending)
            MaketButton(title: "В «Фото»", icon: "square.and.arrow.down", primary: false, fill: true) { save() }
        }
        switch note {
        case .done: SavedLine(text: "Сохранено в «Фото»")
        case .refused: DesignFailureCard(text: PictureActions.noAccess)
        case nil: EmptyView()
        }
    }

    private func send() {
        let ready = fresh().map { (url: $0.url, name: plan.name.tr + ", " + $0.caption) }
        sending = true
        Task {
            let urls = await PictureActions.files(ready)
            sending = false
            if !urls.isEmpty { files = Files(urls: urls) }
        }
    }

    private func save() {
        let images = fresh().compactMap { UIImage(contentsOfFile: $0.url.path) }
        Task {
            let ok = await MediaSaver.save(images: images)
            withAnimation(.snappy) { note = ok ? .done : .refused }
            if ok { Haptics.success() } else { Haptics.warning() }
        }
    }
}

/// Дизайна ещё нет: примерка, если её делали, или пример и что получится.
private struct RoomLookEmpty: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    /// Новая примерка ложится в тот же файл — картинку перечитываем.
    @State private var fresh = 0

    var body: some View {
        if let url = store.roomPicture(plan) {
            Color.clear.aspectRatio(4 / 3, contentMode: .fit)
                .overlay { LocalThumbnail(url: url, maxPixel: 1400).id(fresh) }
                .onReceive(NotificationCenter.default.publisher(for: MyFiles.changed)) { _ in fresh += 1 }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(alignment: .topLeading) { MaketTag("Примерка", kind: .photo, large: true).padding(12) }
                .accessibilityElement(children: .ignore).accessibilityLabel(Text("Примерка"))
        }
        MaketEmptyState(clip: "magic", title: "Комната в новом стиле", text: "Выберите стиль — ИИ расставит мебель, подберёт пол, стены и свет. Размеры комнаты останутся вашими.")
    }
}

// MARK: - Варианты плитками

/// Все варианты, новые первыми; выбранный — с меткой. Последней — «Новый вариант» с ценой.
private struct RoomVariantGrid: View {
    let plan: FloorPlan
    let busy: Bool
    let newDesign: () -> Void
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @State private var deleting: DesignVariant?

    var body: some View {
        let variants = plan.designVariants
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Варианты", note: "\(variants.count)")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(variants) { RoomVariantTile(plan: plan, variant: $0) { deleting = $0 } }
                if !busy { MaketAddTile(title: another, minHeight: 176, fills: true, action: newDesign) }
            }
        }
        .confirmationDialog(deleting.map { String(format: "Удалить вариант %lld?".tr, $0.number) } ?? "",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { variant in
            Button("Удалить", role: .destructive) { withAnimation(.snappy) { _ = store.deleteDesign(variant.id, planID: plan.id) } }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Мебель, отделка и картинки этого варианта удалятся. Оплаченное останется в «Оплаченных».")
        }
    }

    private var another: String {
        let price = billing.price(.roomDesign)
        guard price.credits != nil else { return "Новый вариант" }
        return "Новый вариант".tr + " · " + price.text
    }
}

private struct RoomVariantTile: View {
    let plan: FloorPlan
    let variant: DesignVariant
    let delete: (DesignVariant) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        NavigationLink { RoomVariantPage(planID: plan.id, proposalID: variant.id) } label: { face }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .overlay(alignment: .topTrailing) { more }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 0) {
            DesignPicture(plan: plan, design: variant.proposal, whole: true).frame(height: width == .regular ? 180 : 132)
                .overlay(alignment: .topLeading) { if variant.chosen { MaketTag("Выбран", kind: .action).padding(8) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: String(format: "Вариант %lld".tr, variant.number)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(variant.caption.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                if variant.proposal.isSimple { Text("Простой вариант, бесплатно").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
            }
            .padding(12)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 176, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.fit(Theme.Radius.tile), style: .continuous))
        .softCard(radius: Theme.Radius.tile)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(variant.chosen ? .isSelected : [])
    }

    private var more: some View {
        Menu {
            if !variant.chosen {
                Button {
                    withAnimation(.snappy) { _ = store.chooseDesign(variant.id, planID: plan.id) }
                    Haptics.success()
                } label: { Label("Выбрать этот вариант", systemImage: "checkmark") }
            }
            Button(role: .destructive) { delete(variant) } label: { Label("Удалить вариант", systemImage: "trash") }
        } label: {
            Text("Ещё").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                .padding(.horizontal, 10).frame(minHeight: 30).background(Theme.photoTag, in: MaketPlate(limit: 9))
                .frame(minWidth: 56, minHeight: 46).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: "Ещё".tr + ", " + String(format: "Вариант %lld".tr, variant.number)))
    }
}

// MARK: - Что делают с дизайном

private struct RoomDesignActions: View {
    let plan: FloorPlan
    let variant: DesignVariant?
    let facts: RoomFacts
    @Binding var samples: [MaterialReference]
    let press: (RoomButton) -> Void
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @State private var editing = false
    @State private var sampling = false
    @State private var redraw = false
    @State private var making = false
    @State private var pdf: URL?
    @State private var failure: String?

    /// Открыть студию уже зовёт жёлтая кнопка (а пока ИИ работает — белая на её месте).
    private var opens3D: Bool { [.open3D, .wait].contains(RoomButton.on(.design, facts).action) }

    var body: some View {
        MaketActionGroup {
            if variant != nil, !facts.designing {
                MaketActionRow(symbol: "text.bubble", title: "Поправить словами", detail: "например: диван к окну, пол светлее", priceKind: "json", separator: true, clip: "magic") { editing = true }
            }
            if plan.proposals.count > 1 {
                NavigationLink { RoomComparePage(planID: plan.id) } label: {
                    MaketActionRowLabel(symbol: "rectangle.split.2x1", title: "Сравнить варианты", detail: "чем отличаются и сколько стоят", separator: true, clip: "variants")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if !opens3D { PlaceRow(.studioRoom(plan.id), "cube", "Открыть в 3D", "мебель и отделка — своими руками", clip: "studio") }
            PlaceRow(.walkRoom(plan.id), "figure.walk", "Прогулка", "пройтись по комнате", clip: "tour")
            NavigationLink { PlaceStep { TryFinishPage(planID: plan.id) } } label: {
                MaketActionRowLabel(symbol: "paintbrush", title: "Примерить отделку", detail: "пол, стены и потолок на фото", separator: true, clip: "roller")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            PlaceRow(.ideas, "heart", "Идеи", "сделать так у себя", clip: "variants", last: variant == nil)
            if variant != nil { presentation }
        }
        .sheet(isPresented: $editing) { if let variant { RoomEditSheet(plan: plan, design: variant.proposal) } }
        .quickLookPreview($pdf)
        if let failure { DesignFailureCard(text: failure) { send() } }
        if draws { sampleBlock }
        if redraws { again }
    }

    /// PDF бесплатный: с рендерами, если они есть, и без них.
    @ViewBuilder private var presentation: some View {
        if making {
            MaketActionRowLabel(symbol: "doc.richtext", title: "Презентация заказчику", detail: "собираем PDF…", chevron: false, clip: "docs")
        } else {
            MaketActionRow(symbol: "doc.richtext", title: "Презентация заказчику", detail: "PDF: планы, рендеры, мебель и бюджет", clip: "docs") { send() }
        }
    }

    private func send() {
        guard !making, let design = variant?.proposal else { return }
        making = true
        failure = nil
        Task {
            do { pdf = try await RoomPresentation.file(plan, design, store) } catch { failure = error.localizedDescription }
            making = false
        }
    }

    // MARK: Рендеры: образцы и «Нарисовать заново»

    /// Рендеры можно сделать, и сейчас их не рисуют.
    private var draws: Bool { variant != nil && facts.canRender && facts.hasFurniture && facts.shots > 0 && !facts.rendering && !facts.designing }
    /// Всё готово и не устарело: заново — только если человек сам захотел.
    private var redraws: Bool {
        let renders = facts.renders
        return draws && renders.hasPictures && !renders.outdated && !renders.isPartial && renders.ready > 0 && renders.missing.isEmpty
    }

    @ViewBuilder private var sampleBlock: some View {
        if sampling || !samples.isEmpty {
            MaterialReferencesSection(items: $samples, screen: "Дизайн комнаты по скану", room: RoomKind.detect(plan: plan, proposal: variant?.proposal).russianName)
        } else {
            MaketActionGroup {
                MaketActionRow(symbol: "photo.badge.plus", title: "Добавить образец", detail: "ваша плитка, обои или мебель появятся на рендерах", chevron: false, clip: "mats") {
                    withAnimation(.snappy) { sampling = true }
                }
            }
        }
    }

    private var redrawButton: RoomButton { RoomButton(action: .makeRenders([]), title: "Нарисовать заново", price: .renders(facts.shots)) }

    private var again: some View {
        let price = billing.price(.render, frames: facts.shots)
        let title = price.credits == nil ? "Нарисовать заново".tr : "Нарисовать заново".tr + " · " + price.text
        return MaketLink(title, chevron: false) { redraw = true }
            .confirmationDialog("Нарисовать рендеры заново?", isPresented: $redraw, titleVisibility: .visible) {
                Button(title) { press(redrawButton) }
                Button("Отмена", role: .cancel) {}
            } message: { Text("Новые картинки встанут на место прежних.") }
    }
}

// MARK: - «Поправить словами»

/// Что поменять — своими словами: получится новый вариант, этот останется. Не вышло — текст на месте.
struct RoomEditSheet: View {
    let plan: FloorPlan
    let design: DesignProposal
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @State private var text = ""
    @FocusState private var writing: Bool

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var examples: [String] {
        switch RoomKind.detect(plan: plan, proposal: design) {
        case .bathroom: return ["Душ вместо ванны", "Плитка светлее", "Место для стиральной машины", "Больше света"]
        case .kitchen: return ["Кухня светлее", "Стол у окна", "Больше шкафов", "Убрать остров"]
        case .bedroom, .kids: return ["Кровать к окну", "Стены светлее", "Большой шкаф", "Рабочее место"]
        case .hall: return ["Большой шкаф", "Зеркало у двери", "Пол из плитки", "Больше света"]
        default: return ["Диван к окну", "Пол светлее", "Больше места для вещей", "Рабочее место"]
        }
    }

    var body: some View {
        let gate = billing.gate(.roomDesign, online: network.online)
        MaketFitSheet(guess: 430) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Поправить словами")
                Text("ИИ сделает новый вариант, а этот останется.").captionStyle()
                TextField("Что поменять?", text: $text, axis: .vertical).lineLimit(3...8)
                    .font(.headline).padding(14).fieldSurface().focused($writing)
                FlowLayout(spacing: 8) {
                    ForEach(examples, id: \.self) { example in
                        Button { Haptics.selection(); add(example.tr) } label: {
                            Text(example.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44).maketChoice(false)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                }
                PrimaryButton(title: gate.button("Сделать новый вариант"), icon: gate.missing == nil ? "wand.and.stars" : "plus") { run(gate) }
                    .maketDisabled(clean.isEmpty ? "Напишите, что поменять." : (gate.enabled ? nil : gate.note), dims: false)
                if let note = gate.note, gate.missing != nil { Text(verbatim: note).captionStyle() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .holdsScreen(!clean.isEmpty)
        .onAppear { if text.isEmpty { text = RoomDesignJobs.shared.job(plan.id)?.request.correction ?? "" } }
    }

    private func add(_ example: String) {
        text = clean.isEmpty ? example : clean + ", " + example.prefix(1).lowercased() + example.dropFirst()
    }

    private func run(_ gate: AIGate) {
        switch gate.action {
        case .topUp: open(.credits)
        case .retry: Task { await billing.refreshBalance() }
        case .wait: break
        case .run:
            let id = plan.id
            RoomDesignJobs.shared.start(.edit(design, clean), plan: plan, image: RoomPlanPicture.forAI(plan), store: store) { AppNavigator.shared.go(.room(id, .design)) }
            dismiss()
        }
    }
}

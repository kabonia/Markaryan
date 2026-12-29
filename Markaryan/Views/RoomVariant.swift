import SwiftUI

// MARK: - Вариант дизайна целиком, «Сравнить» и рендеры во весь экран
// Какой вариант выбран, номера и подписи — Core (`FloorPlan.designVariants`), чем варианты отличаются — `DesignComparison`.

// MARK: Рендеры комнаты

/// Один рендер комнаты: чей вариант, какой ракурс и файл на этом iPhone.
struct RoomRender: Identifiable, Equatable {
    let proposalID: UUID
    /// Номер варианта: «Вариант 2».
    let number: Int
    let url: URL
    /// Ракурс, уже переведён: «Вид от входа».
    let caption: String
    /// Точный вид из 3D вместо рендера: ИИ нарисовал неточно.
    var exact = false
    var id: String { url.path }

    /// Рендеры варианта: сначала сделанные на странице комнаты, потом — из 3D‑студии и поправленные, новые первыми.
    @MainActor static func list(_ variant: DesignVariant, _ store: AppStore) -> [RoomRender] {
        let id = variant.proposal.id, number = variant.number
        var out: [RoomRender] = []
        if let saved = variant.proposal.presentation {
            out = saved.pictures.compactMap { picture in
                store.presentationFile(saved, picture.file).map {
                    RoomRender(proposalID: id, number: number, url: $0, caption: picture.caption.tr, exact: picture.isExact)
                }
            }
        }
        let studio = UserDataPaths.paidFiles(.studioRender, key: id.uuidString).filter { $0.pathExtension == "jpg" }
        out += studio.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(12).map {
            RoomRender(proposalID: id, number: number, url: $0, caption: "Рендер из 3D".tr)
        }
        return out
    }

    @MainActor static func all(_ plan: FloorPlan, _ store: AppStore) -> [RoomRender] { plan.designVariants.flatMap { list($0, store) } }

    /// «Вариант 2 · Вид от входа».
    var title: String { String(format: "Вариант %lld".tr, number) + " · " + caption }
}

/// Рендер плиткой: картинка, чей вариант и ракурс.
struct RoomRenderTile: View {
    let render: RoomRender

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(4 / 3, contentMode: .fit)
                .overlay { LocalThumbnail(url: render.url, maxPixel: 600) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .overlay(alignment: .topLeading) { MaketTag(String(format: "Вариант %lld".tr, render.number), kind: .photo).padding(8) }
            Text(verbatim: render.caption).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: render.title))
        .accessibilityAddTraits(.isButton)
    }
}

/// Рендеры комнаты во весь экран: листать, приблизить, отправить, сохранить и поправить отмеченное место.
struct RoomRenderViewer: View {
    let plan: FloorPlan
    /// Набор, который листают; поправили место — новая картинка появится в нём.
    let load: () -> [RoomRender]
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var renders: [RoomRender] = []
    @State private var shown: String
    @State private var bare = false
    @State private var note: ViewerNote?
    @State private var file: SharedFile?
    @State private var sending = false
    @State private var fixing: Fixing?
    @State private var alive: AlivePicture?

    private struct Fixing: Identifiable {
        let id = UUID()
        let image: UIImage
        let render: RoomRender
    }

    init(plan: FloorPlan, render: RoomRender, load: @escaping () -> [RoomRender]) {
        self.plan = plan
        self.load = load
        _shown = State(initialValue: render.id)
    }

    private var index: Int { renders.firstIndex { $0.id == shown } ?? 0 }

    var body: some View {
        ZStack {
            Theme.scene.ignoresSafeArea()
            PicturePager(pages: renders.map { PicturePager.Page(id: $0.id, url: $0.url, label: $0.title) }, shown: $shown) {
                withAnimation(.easeInOut(duration: 0.2)) { bare.toggle() }
            }
            if !bare, renders.indices.contains(index) {
                VStack(spacing: 0) {
                    top
                    Spacer(minLength: 0)
                    bottom(renders[index])
                }
                .transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(bare)
        .helperScreen("Рендер")
        .onAppear { if renders.isEmpty { renders = load() } }
        .onChange(of: shown) { _, _ in note = nil }
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
        .sheet(item: $alive) { PhotoAliveSheet(image: $0.image, title: $0.title) }
        .fullScreenCover(item: $fixing, onDismiss: refresh) { item in
            RenderResultView(image: item.image, title: item.render.title, editing: .init(planID: plan.id, proposalID: item.render.proposalID))
        }
    }

    private var top: some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            Spacer(minLength: 0)
            if renders.count > 1 { ViewerCounter(index: index, count: renders.count) }
            Spacer(minLength: 0)
            Color.clear.frame(width: 48, height: 48).accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func bottom(_ render: RoomRender) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note { ViewerNoteLine(note: note) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: render.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                if render.exact { Text(GeometryLockedRender.fallbackNote.tr).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.85)) }
            }
            .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Отправить", icon: "paperplane") { send(render) }.disabled(sending)
            MaketButtonRow {
                dark("Оживить", "livephoto") {
                    if let image = UIImage(contentsOfFile: render.url.path) { alive = AlivePicture(image: image, title: plan.name.tr + ", " + render.caption) }
                }
                dark("В «Фото»", "square.and.arrow.down") { Task { note = await ViewerNote.toPhotos(render.url, video: false) } }
                dark("Поправить место", "hand.tap") { if let image = UIImage(contentsOfFile: render.url.path) { fixing = Fixing(image: image, render: render) } }
            }
        }
        .modifier(ViewerBottom())
    }

    private func dark(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: icon).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                .lineLimit(title.tr.wordLines).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.darkGlass, in: MaketPlate())
                .overlay(MaketPlate().strokeBorder(Theme.onScene.opacity(0.35), lineWidth: 1))
                .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func send(_ render: RoomRender) {
        sending = true
        Task {
            let url = await PictureActions.files([(url: render.url, name: plan.name.tr + ", " + render.caption)]).first
            sending = false
            if let url { file = SharedFile(url: url) }
        }
    }

    /// После «Поправить место» новая картинка первой среди рендеров из 3D — её и показываем.
    private func refresh() {
        let known = Set(renders.map(\.id)), now = load()
        renders = now
        if let fresh = now.first(where: { !known.contains($0.id) }) { shown = fresh.id }
    }
}

// MARK: - Презентация варианта

@MainActor enum RoomPresentation {
    /// PDF варианта: планы, рендеры, список мебели и бюджет. Рендеры прежние — собираем заново с нынешним планом; рендеров
    /// нет — без них. Бесплатно в любом случае.
    static func file(_ plan: FloorPlan, _ design: DesignProposal, _ store: AppStore) async throws -> URL {
        guard let saved = design.presentation else { return try await make(plan, design, [], store) }
        if !store.roomRenders(plan, proposal: design).outdated, let url = store.presentationFile(saved, saved.pdf) { return url }
        let pictures = saved.pictures.compactMap { picture -> (title: String, image: UIImage, exact: Bool)? in
            guard let url = store.presentationFile(saved, picture.file), let image = UIImage(contentsOfFile: url.path) else { return nil }
            return (picture.caption, image, picture.isExact)
        }
        return try await make(plan, design, pictures, store)
    }

    private static func make(_ plan: FloorPlan, _ design: DesignProposal, _ pictures: [(title: String, image: UIImage, exact: Bool)], _ store: AppStore) async throws -> URL {
        try await RoomRenderJobs.pdf(plan: plan, proposal: design, pictures: pictures, projectName: store.projectDisplayName)
    }
}

// MARK: - Страница варианта

/// Вариант целиком: картинки, отделка, мебель, материалы, свет и бюджет. Не выбран — жёлтая «Выбрать этот вариант».
struct RoomVariantPage: View {
    let planID: UUID
    let proposalID: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var deleting = false
    @State private var comparing = false
    @State private var shown: RoomRender?
    @State private var file: SharedFile?
    @State private var making = false
    @State private var failure: String?

    var body: some View {
        Group {
            if let plan = store.floorPlans.first(where: { $0.id == planID }), let variant = plan.designVariants.first(where: { $0.id == proposalID }) {
                page(plan, variant)
            } else {
                MaketEmptyState(symbol: "sofa", title: "Этого варианта больше нет", text: "Его удалили. Остальные — в «Дизайне» комнаты.",
                                button: "К вариантам", icon: "arrow.left", page: true) { dismiss() }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Вариант дизайна")
    }

    private func page(_ plan: FloorPlan, _ variant: DesignVariant) -> some View {
        let design = variant.proposal
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RoomVariantPictures(plan: plan, variant: variant) { shown = $0 }
                about(design)
                RoomVariantFinishes(design: design)
                RoomVariantFurniture(plan: plan, design: design)
                RoomVariantMaterials(design: design)
                RoomVariantMoney(plan: plan, variant: variant)
                if let failure { DesignFailureCard(text: failure) }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: String(format: "Вариант %lld".tr, variant.number), subtitle: plan.name.tr + " · " + design.style.tr, back: { dismiss() }) { menu(plan) }
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned { bottom(plan, variant) }
        .fullScreenCover(item: $shown) { render in RoomRenderViewer(plan: plan, render: render) { fresh() } }
        .navigationDestination(isPresented: $comparing) { RoomComparePage(planID: planID, first: proposalID) }
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
        .confirmationDialog(String(format: "Удалить вариант %lld?".tr, variant.number), isPresented: $deleting, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                dismiss()
                store.deleteDesign(proposalID, planID: planID)
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Мебель, отделка и картинки этого варианта удалятся. Оплаченное останется в «Оплаченных».")
        }
    }

    private func fresh() -> [RoomRender] {
        let variant = store.floorPlans.first { $0.id == planID }?.designVariants.first { $0.id == proposalID }
        return variant.map { RoomRender.list($0, store) } ?? []
    }

    @ViewBuilder private func menu(_ plan: FloorPlan) -> some View {
        if plan.proposals.count > 1 {
            Button { comparing = true } label: { Label("Сравнить варианты", systemImage: "rectangle.split.2x1") }
        }
        Button { send(plan) } label: { Label("Отправить", systemImage: "paperplane") }
        Divider()
        Button(role: .destructive) { deleting = true } label: { Label("Удалить вариант", systemImage: "trash") }
    }

    /// PDF этого варианта: готовый или соберём сейчас.
    private func send(_ plan: FloorPlan) {
        guard !making, let design = plan.proposals.first(where: { $0.id == proposalID }) else { return }
        making = true
        failure = nil
        Task {
            do { file = SharedFile(url: try await RoomPresentation.file(plan, design, store)) } catch { failure = error.localizedDescription }
            making = false
        }
    }

    // MARK: Низ

    @ViewBuilder private func bottom(_ plan: FloorPlan, _ variant: DesignVariant) -> some View {
        if making {
            HStack(spacing: 12) {
                ProgressView()
                Text("Собираем PDF…").font(.headline).foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
        } else if variant.chosen {
            PrimaryButton(title: "Открыть в 3D", icon: "cube") { open(.studioRoom(planID)) }
        } else {
            PrimaryButton(title: "Выбрать этот вариант", icon: "checkmark") {
                withAnimation(.snappy) { _ = store.chooseDesign(proposalID, planID: planID) }
                Haptics.success()
            }
            Text("Его возьмут прогулка, рендеры, чертежи и смета.").captionStyle().multilineTextAlignment(.center)
        }
    }

    private func about(_ design: DesignProposal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !design.title.isEmpty { Text(design.title.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink) }
            if design.isSimple { RoomSimpleNote() }
            if !design.summary.isEmpty { Text(design.summary.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary) }
            ForEach(design.layoutNotes, id: \.self) { note in
                Label(LayoutIssue.text(saved: note), systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Вариант собрал сам iPhone.
struct RoomSimpleNote: View {
    var body: some View {
        Label("Простой вариант, бесплатно", systemImage: "iphone").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
    }
}

/// Картинки варианта: листаются, касание — во весь экран. Рендеров нет — комната в 3D с его мебелью.
struct RoomVariantPictures: View {
    let plan: FloorPlan
    let variant: DesignVariant
    /// Отметка «Выбран»; на вкладке «Дизайн» её заменяет номер варианта.
    var tag: String? = nil
    let open: (RoomRender) -> Void
    @EnvironmentObject private var store: AppStore
    @State private var shown = ""

    private var title: String? { tag ?? (variant.chosen ? "Выбран".tr : nil) }

    var body: some View {
        let renders = RoomRender.list(variant, store)
        let current = renders.first { $0.id == shown } ?? renders.first
        VStack(alignment: .leading, spacing: 8) {
            Color.clear.aspectRatio(4 / 3, contentMode: .fit)
                .overlay { picture(renders) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(alignment: .topLeading) { if let title { MaketTag(title, kind: .photo, large: true).padding(12).allowsHitTesting(false) } }
                .overlay(alignment: .bottomTrailing) { if !renders.isEmpty { MadeByAIBadge().padding(12).allowsHitTesting(false) } }
            if let current {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: current.caption).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    if renders.count > 1, let index = renders.firstIndex(of: current) {
                        Text(verbatim: String(format: "%lld из %lld".tr, index + 1, renders.count)).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                }
                if current.exact { Text(GeometryLockedRender.fallbackNote.tr).captionStyle().fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    @ViewBuilder private func picture(_ renders: [RoomRender]) -> some View {
        if renders.isEmpty {
            RoomLook3D(plan: plan, design: variant.proposal)
        } else {
            TabView(selection: $shown) {
                ForEach(renders) { render in
                    Button { Haptics.tap(); open(render) } label: {
                        LocalThumbnail(url: render.url, maxPixel: 1400).frame(maxWidth: .infinity, maxHeight: .infinity).clipped().contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: render.title))
                    .accessibilityHint(Text("Открыть во весь экран"))
                    .tag(render.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: renders.count > 1 ? .always : .never))
        }
    }
}

// MARK: Отделка, мебель, материалы, деньги

/// Пол, стены и потолок: кружок цвета, материал и цвет словом — кода цвета на экране нет.
struct RoomVariantFinishes: View {
    let design: DesignProposal

    private var rows: [(title: String, finish: DesignFinish)] {
        [("Пол", design.floor), ("Стены", design.walls), ("Потолок", design.ceiling)].filter { !$0.1.isEmpty }
    }

    var body: some View {
        if !rows.isEmpty {
            DesignBlock(title: "Отделка") {
                ForEach(rows.indices, id: \.self) { index in row(rows[index].title, rows[index].finish) }
            }
        }
    }

    private func row(_ title: String, _ finish: DesignFinish) -> some View {
        let name = finish.material.isEmpty ? finish.details : finish.material
        let color = finish.colorTitle?.tr ?? finish.colorWord?.tr
        let note = [color, finish.material.isEmpty ? nil : finish.details.tr].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
        return HStack(alignment: .top, spacing: 12) {
            Circle().fill(Color(hex: finish.color) ?? Theme.panelRaised).frame(width: 36, height: 36)
                .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                Text(name.tr).font(.headline).foregroundStyle(Theme.ink)
                if !note.isEmpty { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Мебель и техника: название в две строки, размеры — под ним.
struct RoomVariantFurniture: View {
    let plan: FloorPlan
    let design: DesignProposal
    @State private var all = false

    /// Длинный список сначала коротко.
    private static let short = 6
    private var items: [DesignFurniture] { design.furniture.filter { $0.model != "hiddenlight" } }

    var body: some View {
        let list = items
        if design.furniture.isEmpty {
            DesignFailureCard(text: "В этом варианте нет расстановки мебели — сделайте новый вариант.")
        } else if !list.isEmpty {
            DesignBlock(title: RoomKind.detect(plan: plan, proposal: design).specificationTitle, value: "\(list.count)") {
                let shown = all ? list : Array(list.prefix(Self.short))
                ForEach(shown.indices, id: \.self) { index in row(shown[index]) }
                if list.count > Self.short {
                    MaketLink(all ? "Свернуть" : "Показать все", chevron: false) { withAnimation(.snappy) { all.toggle() } }
                }
            }
        }
    }

    private func row(_ item: DesignFurniture) -> some View {
        let size = Units.length(item.width, digits: 1) + " × " + Units.length(item.depth, digits: 1)
        return HStack(spacing: 12) {
            Circle().fill(FurnitureStyle.color(item.model)).frame(width: 12, height: 12).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: size).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Материалы, свет и советы.
struct RoomVariantMaterials: View {
    let design: DesignProposal

    var body: some View {
        if !design.materials.isEmpty {
            DesignBlock(title: "Материалы", value: "\(design.materials.count)") {
                ForEach(design.materials, id: \.self) { material in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(material.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: [material.where.tr, material.amount.tr].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        if !design.lighting.isEmpty || !design.tips.isEmpty {
            DesignBlock(title: "Свет и советы") {
                if !design.lighting.isEmpty { line(design.lighting, "lightbulb") }
                ForEach(design.tips, id: \.self) { line($0, "checkmark") }
            }
        }
    }

    private func line(_ text: String, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 22).accessibilityHidden(true)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Во сколько обойдётся комната с этим вариантом — та же смета, что у комнаты, и точная цена по магазинам города.
struct RoomVariantMoney: View {
    let plan: FloorPlan
    let variant: DesignVariant
    @EnvironmentObject private var store: AppStore
    @State private var quote: RepairQuote?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let quote, !quote.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(quote.isTurnkey ? "Ремонт под ключ" : "Отделка").font(.headline).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(verbatim: MoneyText.fromTo(quote.total.low, quote.total.high)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.vertical, 14)
                Divider().overlay(Theme.hairline)
            }
            NavigationLink { MarketEstimateView(plan: plan, proposal: variant.proposal) } label: {
                MaketActionRowLabel(symbol: "rublesign.circle", title: "Цена этого дизайна", detail: "по магазинам и мастерам вашего города", priceKind: "priceEstimate25", clip: "mats")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(.horizontal, 16)
        .softCard()
        .task(id: store.quoteKey) {
            let next = await store.roomQuoteLater(plan.id, design: variant.proposal)
            if !Task.isCancelled { quote = next }
        }
    }
}

// MARK: - «Сравнить»

/// Два варианта рядом: картинки, чем отличаются, чего нет в другом. Одинаковое — тихо. Выбрать можно любой.
struct RoomComparePage: View {
    let planID: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var left: UUID?
    @State private var right: UUID?
    @State private var prices: [UUID: (low: Double, high: Double)] = [:]

    /// `first` — вариант, с которого открыли; без него сравниваем выбранный с самым новым из остальных.
    init(planID: UUID, first: UUID? = nil) {
        self.planID = planID
        _right = State(initialValue: first)
    }

    var body: some View {
        Group {
            if let plan = store.floorPlans.first(where: { $0.id == planID }), let pair = pair(plan) {
                page(plan, pair.0, pair.1)
            } else {
                MaketEmptyState(symbol: "rectangle.split.2x1", title: "Сравнивать пока нечего", text: "Нужны два варианта дизайна этой комнаты.",
                                button: "Назад", icon: "arrow.left", page: true) { dismiss() }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Сравнить варианты")
    }

    /// Слева — выбранный, справа — другой: сразу видно, на что меняем.
    private func pair(_ plan: FloorPlan) -> (DesignVariant, DesignVariant)? {
        let all = plan.designVariants
        func find(_ id: UUID?) -> DesignVariant? { all.first { $0.id == id } }
        guard let one = find(left) ?? all.first(where: { $0.chosen && $0.id != right }) ?? all.first(where: { $0.id != right }) else { return nil }
        let picked = find(right).flatMap { $0.id == one.id ? nil : $0 }
        guard let two = picked ?? all.first(where: { $0.id != one.id }) else { return nil }
        return (one, two)
    }

    private func page(_ plan: FloorPlan, _ a: DesignVariant, _ b: DesignVariant) -> some View {
        let result = DesignComparison.make(a.proposal, b.proposal) { prices[$0.id] }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    column(a, plan, other: b) { left = $0 }
                    column(b, plan, other: a) { right = $0 }
                }
                if result.isSame {
                    MaketEmptyState(symbol: "equal", title: "Варианты одинаковые", text: "Мебель, отделка и цена совпадают.")
                } else {
                    rows(result)
                    only(result.onlyLeft, a)
                    only(result.onlyRight, b)
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Сравнить".tr, subtitle: plan.name.tr, back: { dismiss() }) { EmptyView() }
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            MaketButtonRow {
                choose(a, gold: !a.chosen && b.chosen)
                choose(b, gold: !b.chosen && a.chosen)
            }
        }
        // Выбрали другой вариант — картинки остаются на своих сторонах.
        .onAppear { left = a.id; right = b.id }
        .task(id: [a.id, b.id].map(\.uuidString).joined() + "\(store.quoteKey)") {
            for variant in [a, b] {
                guard let quote = await store.roomQuoteLater(plan.id, design: variant.proposal), !Task.isCancelled, !quote.isEmpty else { continue }
                prices[variant.id] = (quote.total.low, quote.total.high)
            }
        }
    }

    /// Картинка и номер; вариантов больше двух — номер меняется списком.
    private func column(_ variant: DesignVariant, _ plan: FloorPlan, other: DesignVariant, pick: @escaping (UUID) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(4 / 3, contentMode: .fit)
                .overlay { DesignPicture(plan: plan, design: variant.proposal) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .overlay { if variant.chosen { RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.fill, lineWidth: 2.5) } }
            if plan.proposals.count > 2 {
                Menu {
                    ForEach(plan.designVariants.filter { $0.id != other.id }) { item in
                        Button { pick(item.id) } label: { Text(verbatim: String(format: "Вариант %lld".tr, item.number) + " · " + item.caption.tr) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        name(variant)
                        Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
            } else {
                name(variant)
            }
            Text(variant.caption.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(3)
            if variant.proposal.isSimple { RoomSimpleNote() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func name(_ variant: DesignVariant) -> some View {
        Text(verbatim: String(format: "Вариант %lld".tr, variant.number)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
    }

    private func choose(_ variant: DesignVariant, gold: Bool) -> some View {
        MaketButton(title: variant.chosen ? "Выбран" : String(format: "Выбрать вариант %lld".tr, variant.number), icon: variant.chosen ? "checkmark" : nil, primary: gold, fill: true) {
            guard !variant.chosen else { return }
            withAnimation(.snappy) { _ = store.chooseDesign(variant.id, planID: planID) }
            Haptics.success()
        }
        .accessibilityLabel(Text(verbatim: String(format: (variant.chosen ? "Вариант %lld выбран" : "Выбрать вариант %lld").tr, variant.number)))
    }

    // MARK: Чем отличаются

    @ViewBuilder private func rows(_ result: DesignComparison) -> some View {
        let different = result.rows.filter { !$0.same }, same = result.rows.filter(\.same)
        if !different.isEmpty {
            VStack(spacing: 0) {
                ForEach(different) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                        HStack(alignment: .top, spacing: 10) {
                            value(row.left)
                            value(row.right)
                        }
                    }
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                    if row.id != different.last?.id { Divider().overlay(Theme.hairline) }
                }
            }
            .padding(.horizontal, 16)
            .softCard()
        }
        if !same.isEmpty {
            Text(verbatim: String(format: "Одинаково: %@".tr, same.map { $0.title.tr.lowercased() }.joined(separator: ", "))).captionStyle()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func value(_ value: DesignComparison.Value) -> some View {
        Text(verbatim: text(value)).font(.headline).foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func text(_ value: DesignComparison.Value) -> String {
        switch value {
        case .text(let text): return text.tr
        case .count(let count): return "\(count)"
        case .money(let low, let high): return MoneyText.fromTo(low, high)
        case .none: return "—"
        }
    }

    @ViewBuilder private func only(_ extras: [DesignComparison.Extra], _ variant: DesignVariant) -> some View {
        if !extras.isEmpty {
            DesignBlock(title: String(format: "Только в варианте %lld".tr, variant.number)) {
                Text(verbatim: extras.map { $0.name.tr + ($0.count > 1 ? " × \($0.count)" : "") }.joined(separator: ", "))
                    .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

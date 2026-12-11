import SwiftUI

// MARK: - Гибрид «Шаги + живая витрина»: на главной — путь проекта из 4 живых шагов, у каждого шага — живая витрина
// его функций, «Все функции» — списком по шагам. Один «пульт» открывает любую из 29 функций.

/// С чего открыть живую витрину: с функции, с шага (только его функции) или всё подряд.
struct ShowcaseStart: Identifiable, Hashable {
    var item: String? = nil
    var step: ShowcaseStep? = nil
    var id: String { (step?.rawValue ?? "all") + ":" + (item ?? "") }
}

/// Что из пути проекта уже сделано — по тому, что лежит в приложении.
enum ProjectPath {
    @MainActor static func done(store: AppStore, links: ObjectLinks, smeta: DocEstimateCenter) -> Set<ShowcaseStep> {
        let kinds = Set(links.links.map(\.kind))
        func has(_ kind: ObjectLinks.Kind) -> Bool { kinds.contains(kind.rawValue) }
        var done = Set<ShowcaseStep>()
        if !store.floorPlans.isEmpty || has(.houseScan) || has(.photoScan) { done.insert(.measure) }
        if store.floorPlans.contains(where: { !$0.proposals.isEmpty }) || has(.picture) { done.insert(.design) }
        if !store.calculations.isEmpty || !smeta.saved.isEmpty || has(.docEstimate) || has(.calculation) { done.insert(.smeta) }
        if store.budgetActual > 0 || store.milestones.contains(where: \.completed) || !store.projectTasks.isEmpty || !store.projectPhotos.isEmpty {
            done.insert(.object)
        }
        return done
    }
}

/// Открывает функцию: экраны — переходом, сканы, прогулки и студия — на весь экран. Один на главной и в каталоге.
struct FeatureLauncher: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var open: ShowcaseItem?
    @Binding var watch: ShowcaseStart?
    @State private var push: String?
    @State private var live360: HomeLiveWalk?
    @State private var studio: HomeLiveWalk?
    @State private var demoTour = false
    /// Пояснение перед действием: «это пример» или «сначала добавьте комнату» — вместо молчаливого перехода.
    @State private var note: LauncherNote?

    func body(content: Content) -> some View {
        content
            .sheet(item: $note) { kind in
                LauncherNoteSheet(kind: kind, onScan: { scanFromNote() }, onContinue: { continueFromNote(kind) })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .onChange(of: open) { _, item in
                guard let item else { return }
                open = nil
                launch(item)
            }
            .navigationDestination(item: $push) { id in FeatureScreen(id: id) }
            .fullScreenCover(item: $watch) { start in
                LiveShowcaseView(start: start.item, step: start.step, demoItems: demoItems) { item in
                    watch = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { open = item }
                }
            }
            .fullScreenCover(item: $live360) { walk in
                if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkHouseView.any(walk.apartment) }
            }
            .fullScreenCover(item: $studio) { walk in
                if let plan = walk.plan {
                    ProStudioScreen(planID: plan.id)
                } else if store.floorPlans.contains(where: { $0.apartmentID == walk.apartment.id }) {
                    ProStudioScreen(apartmentID: walk.apartment.id)
                } else {
                    ProStudioView(plans: walk.apartment.rooms, focus: nil, title: walk.apartment.name, house: nil, startOutside: false, persist: false)
                }
            }
            .fullScreenCover(isPresented: $demoTour) {
                if let demo = DemoRenders.apartment {
                    if let video = DemoCine.video("demo-walk") {
                        CineWalkScreen(video: video, track: DemoCine.track("demo-walk"), map: demo.map, frames: demo.frames, title: "Пример видеоролика прогулки".tr)
                    } else {
                        PhotoTourScreen(frames: demo.frames, map: demo.map, title: "Пример: кадры прогулки".tr)
                    }
                }
            }
    }

    @MainActor private func launch(_ item: ShowcaseItem) {
        let plan = store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
        switch item.id {
        case "scan": store.showRoomScan = true
        case "house": store.showHouseScan = true
        case "ar": store.showAR = true
        case "live360":
            // Своих комнат с дизайном нет — сначала честно говорим, что откроется пример.
            if HomeLiveWalk.usesDemo(store) { note = .demoWalk } else { live360 = HomeLiveWalk.latest(store) }
        case "studio":
            if HomeLiveWalk.usesDemo(store) { note = .demoStudio } else { studio = HomeLiveWalk.latest(store) }
        case "walk":
            if DemoRenders.apartment != nil {
                demoTour = true
            } else if plan == nil {
                note = .needRoom
            } else {
                store.tab = 2
            }
        // «Помощник» в пути проекта — голосовой: открывается поверх и сразу слушает (текстовый — только в «Поддержке»).
        case "helper": AssistantBus.shared.listen()
        case "apartment":
            if plan == nil { note = .needRoom } else { store.tab = 2 }
        case "roomDesign", "market", "roomMaterials":
            // Дизайн, цены и материалы — внутри комнаты: открываем последнюю; нет комнат — объясняем, что сначала нужна комната.
            if let plan {
                store.planToOpen = plan.id
                store.tab = 2
            } else {
                note = .needRoom
            }
        default: push = item.id
        }
    }

    /// Какие функции витрины сейчас откроют пример, а не своё.
    @MainActor private var demoItems: Set<String> {
        HomeLiveWalk.usesDemo(store) ? ["live360", "studio"] : []
    }

    /// «Сканировать» из пояснения: закрываем лист и открываем скан комнаты.
    @MainActor private func scanFromNote() {
        note = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            store.showRoomScan = true
        }
    }

    /// Второе действие пояснения: посмотреть пример или перейти на вкладку «Дизайн».
    @MainActor private func continueFromNote(_ kind: LauncherNote) {
        note = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            switch kind {
            case .demoWalk: live360 = HomeLiveWalk.latest(store)
            case .demoStudio: studio = HomeLiveWalk.latest(store)
            case .needRoom: store.tab = 2
            }
        }
    }
}

/// Что объяснить перед тем, как открыть функцию.
enum LauncherNote: String, Identifiable {
    case demoWalk, demoStudio, needRoom
    var id: String { rawValue }

    var isDemo: Bool { self != .needRoom }
    var icon: String {
        switch self {
        case .demoWalk: return "figure.walk"
        case .demoStudio: return "cube.transparent"
        case .needRoom: return "square.dashed"
        }
    }
    var title: String {
        switch self {
        case .demoWalk, .demoStudio: return "Это пример: «Дом в соснах»"
        case .needRoom: return "Здесь нужна ваша комната"
        }
    }
    var text: String {
        switch self {
        case .demoWalk, .demoStudio: return "Это пример: отсканируйте свою комнату — рендер будет по ней"
        case .needRoom: return "Сначала добавьте комнату — «Сканировать» или «Ввести размеры»."
        }
    }
    var detail: String {
        switch self {
        case .demoWalk, .demoStudio: return "Смотреть и ходить по примеру можно бесплатно. Платные рендеры здесь нарисуют чужой дом — кредиты лучше потратить на свой проект."
        case .needRoom: return "Дизайн, материалы и цены считаются по размерам комнаты. Скан занимает около минуты."
        }
    }
    var continueTitle: String {
        switch self {
        case .demoWalk, .demoStudio: return "Смотреть пример"
        case .needRoom: return "Ввести размеры"
        }
    }
    var continueIcon: String {
        switch self {
        case .demoWalk, .demoStudio: return "play.fill"
        case .needRoom: return "ruler"
        }
    }
}

/// Метка «Пример» на карточках и экранах, которые открывают образец, а не своё.
struct DemoBadge: View {
    var body: some View {
        Text("ПРИМЕР").font(.system(size: 10, weight: .heavy)).tracking(0.8).foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.accentGradient, in: Capsule())
            .fixedSize()
            .accessibilityLabel(Text("Пример"))
    }
}

/// Лист‑пояснение перед функцией: что сейчас откроется и что лучше сделать сначала.
struct LauncherNoteSheet: View {
    let kind: LauncherNote
    var onScan: () -> Void
    var onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    GradientIconTile(kind.icon, palette: kind.isDemo ? .violet : .blue, size: 56)
                    if kind.isDemo { DemoBadge() }
                    Spacer(minLength: 0)
                }
                Text(kind.title.tr).sectionTitleStyle()
                    .fixedSize(horizontal: false, vertical: true)
                Text(kind.text.tr).font(.body).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(kind.detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: "Сканировать", icon: "camera.metering.matrix", action: onScan)
                    .padding(.top, 6)
                Button { Haptics.tap(); onContinue() } label: {
                    SecondaryActionLabel(title: kind.continueTitle, icon: kind.continueIcon)
                }
                .buttonStyle(PremiumPressStyle())
            }
            .padding(20)
            .padding(.top, 10)
        }
        .screenBackground()
    }
}

/// «С чего начнём?» — три понятных пути вместо витрины: комната, дом или смета по документам.
struct ProjectStartSheet: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Выберите, что у вас. Дальше приложение поведёт по шагам.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 4)
                    path(id: "scan", icon: "camera.metering.matrix", palette: .blue, title: "Ремонт комнаты",
                         lead: "Скан iPhone", text: "план, дизайн и смета комнаты",
                         steps: "Скан → дизайн → смета")
                    path(id: "house", icon: "house.lodge.fill", palette: .green, title: "Дом",
                         lead: "Обход снаружи", text: "3D‑модель с размерами стен, крыши и фасадов",
                         steps: "Обход → 3D‑модель → смета дома")
                    path(id: "docs", icon: "doc.text.magnifyingglass", palette: .orange, title: "Смета по документам",
                         lead: "Чертежи или ТЗ", text: "ИИ посчитает объёмы и цены вашего города",
                         steps: "Файлы → расчёт → предложение PDF")
                    InfoNote(text: "Нет iPhone Pro с лидаром? Комнату можно ввести по размерам на вкладке «Дизайн».")
                        .padding(.top, 4)
                }
                .padding(20)
            }
            .screenBackground()
            .navigationTitle("С чего начнём?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func path(id: String, icon: String, palette: IconPalette, title: String, lead: String, text: String, steps: String) -> some View {
        Button { Haptics.tap(); onPick(id) } label: {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile(icon, palette: palette, size: 52)
                    .tileScope("start")
                VStack(alignment: .leading, spacing: 5) {
                    Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
                    TileCaption(text, lead: lead, tint: palette.ink, style: .row)
                    Label(steps.tr, systemImage: "arrow.triangle.turn.up.right.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Theme.accentTint, in: Capsule())
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                    .padding(.top, 4)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
        }
        .buttonStyle(TiltPressStyle(scale: 0.97, maxTilt: 4))
    }
}

/// Экран функции для перехода (то, что не открывается на весь экран).
struct FeatureScreen: View {
    let id: String

    var body: some View {
        switch id {
        case "photoRoom": PhotoRoomView()
        case "photoScan": PhotoScanHubView()
        case "parcel": ParcelView()
        case "houseRooms": HouseFromRoomsView()
        case "design": PhotoDesignView()
        case "finish": FinishTryOnView()
        case "facade": AIVisionStudioView(initialStyle: .object)
        case "materials": UserMaterialsView()
        case "docs": DocEstimateHubView()
        case "houseEstimate": HouseEstimateParamsView()
        case "fullEstimate": FullEstimateHubView()
        case "metal": MetalEstimateParamsView()
        case "calculators": CalculatorsView()
        case "count": PhotoCountView()
        case "purchase": ShoppingListView()
        case "project": ProjectHubView()
        case "receipt": ReceiptScanView()
        case "quoteCheck": QuoteCheckView()
        case "acceptance": AcceptanceView()
        case "lidarAcceptance": AsBuiltCheckHubView()
        case "siri": SmetaSiriGuideView()
        case "reel": ReelMakerView()
        default: ContentUnavailableView("Функция скоро появится", systemImage: "sparkles")
        }
    }
}

// MARK: - Главная: путь проекта

/// Путь проекта на главной. Новичку — знакомство (живое видео, «Начать свой проект», «Сначала посмотреть»),
/// с проектом — прогресс «N из 4». Ниже 4 живые карточки шагов: Готово / Сейчас / Дальше.
struct HomeProjectPath: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var smeta = DocEstimateCenter.shared
    let paused: Bool
    var onStep: (ShowcaseStep) -> Void
    var onStart: () -> Void
    var onWatchAll: () -> Void

    var body: some View {
        let done = ProjectPath.done(store: store, links: links, smeta: smeta)
        let now = ShowcaseStep.allCases.first { !done.contains($0) }
        VStack(alignment: .leading, spacing: 12) {
            if done.isEmpty {
                HomeWelcomeCard(paused: paused, onStart: onStart, onWatch: onWatchAll)
            } else {
                NavigationLink { ProjectHubView() } label: { HomePathProgress(done: done, now: now, name: store.projectDisplayName) }
                    .buttonStyle(PremiumCardPressStyle())
            }
        }
    }
}

/// Знакомство для новичка: живое видео, что это за приложение, 4 шага и два понятных действия.
struct HomeWelcomeCard: View {
    let paused: Bool
    var onStart: () -> Void
    var onWatch: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ShowcaseVideo(name: "demo-walk", active: !paused)
            LinearGradient(stops: [.init(color: .black.opacity(0.4), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.26), .init(color: Color.black.opacity(0.88), location: 0.62)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(String(format: "ДОБРО ПОЖАЛОВАТЬ В %@".tr, Brand.name.uppercased()))
                    .font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 0)
                Text("Ремонт и стройка — увидеть, посчитать, проконтролировать")
                    .font(.system(size: 28, weight: .bold)).tracking(-0.5).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Как:").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    Text("4 шага — от замера камерой до приёмки работ. Каждый можно посмотреть вживую.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    ForEach(ShowcaseStep.allCases) { step in
                        Text("\(step.number) \(step.title.tr)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(.white.opacity(0.16), in: Capsule())
                    }
                }
                Button(action: onStart) {
                    Text("Начать свой проект").font(.headline).foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(PremiumPressStyle())
                .padding(.top, 4)
                Button(action: onWatch) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.paperInk)
                            .frame(width: 24, height: 24).background(.white, in: Circle())
                        Text("Сначала посмотреть, что умеет").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tone: .photo)
                }
                .buttonStyle(PremiumPressStyle())
            }
            .padding(18)
        }
        .frame(height: 500)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
        .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
    }
}

/// «Мой проект»: кольцо N из 4, название и что сейчас.
struct HomePathProgress: View {
    let done: Set<ShowcaseStep>
    let now: ShowcaseStep?
    let name: String
    @State private var shown = false

    private var fraction: Double { Double(done.count) / Double(ShowcaseStep.allCases.count) }
    private var status: String {
        guard let now else { return "Все 4 шага пройдены — объект под контролем".tr }
        let ready = ShowcaseStep.allCases.filter { done.contains($0) }.map { $0.title.tr.lowercased() }.joined(separator: ", ")
        return String(format: "Готово: %@. Сейчас — %@".tr, ready, now.title.tr.lowercased())
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.ink.opacity(0.08), lineWidth: 7)
                Circle().trim(from: 0, to: shown ? fraction : 0)
                    .stroke(Theme.accentGradient,
                            style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(done.count)/\(ShowcaseStep.allCases.count)").font(.system(size: 17, weight: .bold, design: .default)).foregroundStyle(Theme.ink)
            }
            .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text("МОЙ ПРОЕКТ").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(Theme.muted)
                Text(name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                Text(status).font(.caption.weight(.medium)).foregroundStyle(Theme.captionInk).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(14)
        .softCard()
        .onAppear { withAnimation(.easeOut(duration: 1.1).delay(0.2)) { shown = true } }
    }
}

/// Живая карточка шага: фон — ролик или фото с медленным наездом, номер, что даёт шаг, сколько в нём функций.
struct HomeStepCard: View {
    enum Status { case done, now, next }
    let step: ShowcaseStep
    let status: Status
    let live: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                ShowcasePhoto(name: step.video, active: true)
                if live { ShowcaseVideo(name: step.video, active: true) }
            }
            LinearGradient(colors: [Color(red: 0.03, green: 0.08, blue: 0.06).opacity(0.9), Color(red: 0.03, green: 0.08, blue: 0.06).opacity(0.5), .clear],
                           startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("\(step.number)").font(.caption.weight(.heavy)).foregroundStyle(Theme.ink)
                        .frame(width: 24, height: 24).background(Color.white, in: Circle())
                    Text(String(format: "ШАГ %lld".tr, step.number)).font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.85))
                }
                Text(step.title.tr).font(.system(size: 25, weight: .bold, design: .default)).foregroundStyle(.white).padding(.top, 3)
                Text(step.lead.tr).font(.footnote).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 7) {
                    Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.paperInk)
                        .frame(width: 20, height: 20).background(.white, in: Circle())
                    Text(String(format: "%lld функций — смотреть вживую".tr, step.items.count)).font(.caption.weight(.heavy)).foregroundStyle(.white)
                }
                .padding(.leading, 5).padding(.trailing, 11).padding(.vertical, 5)
                .background(.white.opacity(0.18), in: Capsule())
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            badge.frame(maxWidth: .infinity, alignment: .topTrailing).padding(14)
        }
        .frame(height: 158)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            if status == .now { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.accentGradient, lineWidth: 3) }
        }
        .shadow(color: status == .now ? Theme.raisedShadow : Theme.cardShadow, radius: status == .now ? 18 : 12, y: status == .now ? 12 : 8)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var badge: some View {
        switch status {
        case .done:
            Label("Готово", systemImage: "checkmark").font(.caption2.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.success.opacity(0.92), in: Capsule())
        case .now:
            Text("Сейчас").font(.caption2.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.orange, in: Capsule())
        case .next:
            Text("Дальше").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 5).background(.white.opacity(0.2), in: Capsule())
        }
    }
}

// MARK: - Все функции

/// Все функции — списком по шагам проекта: превью, что это, зачем; нажатие — открыть, ▶ — посмотреть вживую.
struct AllFeaturesView: View {
    var only: ShowcaseStep? = nil
    /// Выбор из витрины (лист «Списком»): что делать решает витрина. Без них — открывает сам.
    var onOpen: ((ShowcaseItem) -> Void)? = nil
    var onWatch: ((ShowcaseItem) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?

    private var steps: [ShowcaseStep] { only.map { [$0] } ?? ShowcaseStep.allCases }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(String(format: "%lld функций — по шагам проекта. Нажмите, чтобы открыть; ▶ — посмотреть вживую.".tr,
                            only?.items.count ?? ShowcaseItem.all.count))
                    .font(.subheadline).foregroundStyle(Theme.muted)
                ForEach(steps) { step in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Text("\(step.number)").font(.subheadline.weight(.heavy)).foregroundStyle(Color.white)
                                .frame(width: 34, height: 34)
                                .background(IconPalette.cycle(step.number).gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .shadow(color: IconPalette.cycle(step.number).deep.opacity(0.3), radius: 6, y: 3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(String(format: "Шаг %lld · %@".tr, step.number, step.title.tr)).font(.headline).foregroundStyle(Theme.ink)
                                Text(step.lead.tr).font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                        ForEach(step.items) { item in row(item) }
                    }
                }
                if only == nil { tariffs }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle(only.map { String(format: "Шаг %lld · %@".tr, $0.number, $0.title.tr) } ?? "Все функции".tr)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onOpen != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
        }
        .modifier(FeatureLauncher(open: $open, watch: $watch))
    }

    private func row(_ item: ShowcaseItem) -> some View {
        HStack(spacing: 12) {
            Button {
                Haptics.tap()
                if let onOpen { onOpen(item) } else { open = item }
            } label: {
                HStack(spacing: 12) {
                    ShowcaseThumb(name: item.poster)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                            if let tag = item.tag {
                                TileBadge(tag.tr.uppercased())
                            }
                        }
                        TileCaption(item.why, tint: IconPalette.cycle(item.step.number).ink, style: .row)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TiltPressStyle(scale: 0.98, maxTilt: 3))
            Button {
                Haptics.tap()
                if let onWatch { onWatch(item) } else { watch = ShowcaseStart(item: item.id, step: item.step) }
            } label: {
                Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                    .frame(width: 38, height: 38).background(Theme.accentTint, in: Circle())
            }
            .buttonStyle(PremiumPressStyle())
            .accessibilityLabel(String(format: "Посмотреть вживую: %@".tr, item.name.tr))
        }
        .padding(12)
        .panelCard(Theme.Radius.card)
    }

    private var tariffs: some View {
        NavigationLink { BillingView() } label: {
            VStack(alignment: .leading, spacing: 8) {
                GradientIconTile("creditcard.fill", palette: .green, size: 40)
                Text("ТАРИФЫ И КРЕДИТЫ").font(.caption.weight(.semibold)).tracking(0.6).foregroundStyle(Theme.muted)
                Text("Что бесплатно, что за кредиты, подписка и пакеты — на одном экране").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Text("Открыть тарифы")
                    Image(systemName: "chevron.right").font(.caption.weight(.bold))
                }
                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.gold)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .panelCard(18)
        }
        .buttonStyle(PremiumCardPressStyle())
    }
}

/// Превью функции в списке: маленькая копия картинки с сервера (ImageIO), не весь кадр.
struct ShowcaseThumb: View {
    let name: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.08)
            if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) }
        }
        .clipped()
        .task(id: name) {
            let loaded = await ShowcaseMedia.image(name, maxPixel: 220)
            withAnimation(.easeOut(duration: 0.25)) { image = loaded }
        }
    }
}


// MARK: - Поиск по приложению: объекты, комнаты, задачи, журнал, бюджет, расчёты, сметы и функции — одной строкой.

/// Что открыть после выбора найденного в объекте (объект сначала становится текущим).
private enum AppSearchDestination: Hashable { case tasks, diary, budget }

/// Найденное в одном объекте: само объект (название, адрес), комнаты, задачи, записи журнала и статьи бюджета.
private struct ObjectSearchHits: Identifiable {
    let objectID: UUID?
    let header: String
    let name: String
    let address: String
    let objectMatch: Bool
    let rooms: [FloorPlan]
    let tasks: [ProjectTask]
    let diary: [DiaryEntry]
    let budget: [ProjectBudgetItem]
    var id: String { objectID?.uuidString ?? "current" }
    var isEmpty: Bool { !objectMatch && rooms.isEmpty && tasks.isEmpty && diary.isEmpty && budget.isEmpty }
}

struct AppSearchView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var docs = DocEstimateCenter.shared
    @State private var query = ""
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @State private var destination: AppSearchDestination?

    private var needle: String { query.trimmingCharacters(in: .whitespaces).lowercased() }
    private func hit(_ texts: String...) -> Bool {
        needle.isEmpty || texts.contains { $0.lowercased().contains(needle) || $0.tr.lowercased().contains(needle) }
    }

    private var features: [ShowcaseItem] { ShowcaseItem.all.filter { hit($0.name, $0.why) } }
    private var calculators: [CalculationKind] { CalculationKind.allCases.filter { hit($0.title, $0.summary) } }
    private var calculations: [SavedCalculation] { needle.isEmpty ? [] : store.calculations.filter { hit($0.kind.title, $0.object) } }
    private var estimates: [DocEstimateCenter.Saved] { needle.isEmpty ? [] : docs.saved.filter { hit($0.title, $0.city) } }

    /// Все объекты: открытый — первым и по живым данным, остальные — по сохранённым.
    private var objectHits: [ObjectSearchHits] {
        guard !needle.isEmpty else { return [] }
        let active = store.activeProjectID
        var result: [ObjectSearchHits] = []
        if let current = hits(objectID: active, passport: store.passport, plans: store.floorPlans, tasks: store.projectTasks,
                              diary: store.diary, budget: store.budgetItems) {
            result.append(current)
        }
        for workspace in store.objects where workspace.id != active {
            if let found = hits(objectID: workspace.id, passport: workspace.passport, plans: workspace.floorPlans, tasks: workspace.tasks,
                                diary: workspace.diary, budget: workspace.budgetItems) {
                result.append(found)
            }
        }
        return result
    }

    private var empty: Bool { features.isEmpty && calculators.isEmpty && calculations.isEmpty && estimates.isEmpty && objectHits.isEmpty }

    private func hits(objectID: UUID?, passport: ObjectPassport, plans: [FloorPlan], tasks: [ProjectTask],
                      diary: [DiaryEntry], budget: [ProjectBudgetItem]) -> ObjectSearchHits? {
        let loose = objectID == nil || objectID == AppStore.looseWorkID
        let clean = passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = loose ? "Без объекта".tr : (clean.isEmpty ? "Мой объект".tr : clean)
        let found = ObjectSearchHits(
            objectID: objectID,
            header: loose ? name : String(format: "В объекте «%@»".tr, name),
            name: name,
            address: passport.address,
            objectMatch: !loose && hit(passport.name, passport.address),
            rooms: Array(plans.filter { hit($0.name) }.prefix(30)),
            tasks: Array(tasks.filter { hit($0.title, $0.notes, $0.assignee) }.prefix(30)),
            diary: Array(diary.filter { hit($0.text) }.prefix(30)),
            budget: Array(budget.filter { hit($0.title) }.prefix(30)))
        return found.isEmpty ? nil : found
    }

    var body: some View {
        List {
            if empty {
                ContentUnavailableView.search(text: query)
            }
            ForEach(objectHits) { found in objectSection(found) }
            if !estimates.isEmpty {
                Section("Сметы") {
                    ForEach(estimates) { item in
                        NavigationLink { DocEstimateResultLoader(id: item.id) } label: {
                            row("doc.richtext", item.title, "\(item.city) · \(CalculationEngine.money(item.total))")
                        }
                    }
                }
            }
            if !calculations.isEmpty {
                Section("Мои расчёты") {
                    ForEach(calculations) { item in
                        NavigationLink { SavedCalculationView(item: item) } label: {
                            row(item.kind.icon, item.kind.title.tr, "\(item.object) · \(item.date.formatted(date: .abbreviated, time: .omitted))")
                        }
                    }
                }
            }
            if !features.isEmpty {
                Section("Функции") {
                    ForEach(features) { item in
                        Button { Haptics.tap(); open = item } label: { row("sparkles", item.name.tr, item.why.tr) }
                    }
                }
            }
            if !calculators.isEmpty {
                Section("Калькуляторы") {
                    ForEach(calculators) { kind in
                        NavigationLink { CalculatorView(kind: kind) } label: { row(kind.icon, kind.title.tr, kind.summary.tr) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Объект, комната, задача, функция"))
        .navigationTitle("Поиск").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $destination) { target in
            switch target {
            case .tasks: ProjectTasksView()
            case .diary: ConstructionDiaryView()
            case .budget: ProjectBudgetTrackerView()
            }
        }
        .modifier(FeatureLauncher(open: $open, watch: $watch))
    }

    /// Секция одного объекта: сам объект, комнаты, задачи, журнал и бюджет.
    private func objectSection(_ found: ObjectSearchHits) -> some View {
        Section(found.header) {
            if found.objectMatch {
                Button { go(found.objectID) { store.tab = 3 } } label: {
                    row("building.2.fill", found.name, found.address.isEmpty ? "Адрес не указан".tr : found.address)
                }
            }
            ForEach(found.rooms) { plan in
                Button { go(found.objectID) { store.tab = 2; store.planToOpen = plan.id } } label: {
                    row("square.split.bottomrightquarter", plan.name.tr, Units.area(plan.area))
                }
            }
            ForEach(found.tasks) { task in
                Button { go(found.objectID) { destination = .tasks } } label: {
                    row(task.status == .done ? "checkmark.circle.fill" : "circle", task.title.tr,
                        [task.assignee, task.dueDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? ""]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
            ForEach(found.diary) { entry in
                Button { go(found.objectID) { destination = .diary } } label: {
                    row("book.closed.fill", entry.text, entry.date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            ForEach(found.budget) { item in
                Button { go(found.objectID) { destination = .budget } } label: {
                    row("rublesign.circle.fill", item.title.tr,
                        item.planned > 0 ? String(format: "План %@".tr, CalculationEngine.money(item.planned)) : "")
                }
            }
        }
    }

    /// Сначала сделать объект текущим (если он другой), затем открыть найденное.
    private func go(_ objectID: UUID?, then action: () -> Void) {
        Haptics.tap()
        if let objectID, objectID != store.activeProjectID { store.selectProject(objectID) }
        action()
    }

    private func row(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            GradientIconTile(icon, palette: IconPalette.forSymbol(icon), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

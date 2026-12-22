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
            if !HomeLiveWalk.usesDemo(store) {
                // Свои комнаты с дизайном есть — прогулка по ним: готовый ролик или вопрос с ценой.
                WalkthroughView.startCine = true
                live360 = HomeLiveWalk.latest(store)
            } else if DemoRenders.apartment != nil {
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

    /// Экран «По размерам» — его нет в витрине, открывается только из пояснения «сначала нужна комната».
    static let manualRoom = "manualRoom"

    /// Второе действие пояснения: посмотреть пример или ввести размеры комнаты.
    @MainActor private func continueFromNote(_ kind: LauncherNote) {
        note = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            switch kind {
            case .demoWalk: live360 = HomeLiveWalk.latest(store)
            case .demoStudio: studio = HomeLiveWalk.latest(store)
            case .needRoom: push = Self.manualRoom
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
        case "engineering": EngineeringScreen()
        case FeatureLauncher.manualRoom: MaketManualRoomView()
        // Незнакомый адрес (старая ссылка, новая функция) — не тупик: каталог всех функций.
        default: AllFeaturesView()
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

/// «Что умеет приложение» — все функции: «Лучшее» с настоящими результатами, затем по шагам проекта и «Инструменты»,
/// у каждой — что даёт, цена в кредитах или «бесплатно» и две подписанные кнопки: «Открыть» и «Пример» (посмотреть вживую).
/// `only` — функции одного шага (лист «Списком» в ленте шага витрины).
struct AllFeaturesView: View {
    var only: ShowcaseStep? = nil
    /// Выбор из витрины (лист «Списком»): что делать решает витрина. Без них — открывает сам.
    var onOpen: ((ShowcaseItem) -> Void)? = nil
    var onWatch: ((ShowcaseItem) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if only == nil { CatalogBestCarousel(onOpen: { openItem($0) }) }
                ForEach(homes) { home in
                    VStack(alignment: .leading, spacing: 10) {
                        CatalogHomeHeader(home: home)
                        ForEach(items(home)) { item in
                            AllFeaturesRow(item: item, onOpen: { openItem(item) }, onWatch: { watchItem(item) })
                        }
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

    private var homes: [CatalogHome] { only.map { [CatalogHome.stage($0)] } ?? CatalogHome.all }

    /// Функции раздела: в ленте шага — все функции шага (как в витрине), в каталоге — по дому функции.
    private func items(_ home: CatalogHome) -> [ShowcaseItem] {
        if let only { return only.items }
        return FeatureCatalog.items(in: home)
    }

    /// Заголовок и как читать список: «Открыть» — начать, «Пример» — посмотреть, цена — на каждой строке.
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if only == nil {
                Text("Что умеет приложение").sectionTitleStyle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("По шагам проекта. У каждой функции — что она даёт и цена: «бесплатно» или в кредитах.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                MaketInfoButton("Что такое кредиты",
                                text: "Кредиты — внутренняя валюта приложения. Ими платят только за работу ИИ: визуализации, сметы по документам, макет дома по фото. Калькуляторы, скан комнаты, планы и сметы по ценам города — бесплатно. Если ИИ не справился, кредиты возвращаются сами.")
            }
            MaketHint("«Открыть» — начать работу с функцией. «Пример» — посмотреть, как она работает, ничего не тратя.",
                      key: "features.open-or-watch")
        }
    }

    /// Открыть функцию: выбор из витрины решает витрина, иначе — тот же пульт, что на главной.
    private func openItem(_ item: ShowcaseItem) {
        Haptics.tap()
        if let onOpen { onOpen(item) } else { open = item }
    }

    /// ▶ — посмотреть вживую: в витрине — перейти к карточке функции, иначе — открыть ленту её шага с этой функции.
    private func watchItem(_ item: ShowcaseItem) {
        Haptics.tap()
        if let onWatch { onWatch(item) } else { watch = ShowcaseStart(item: item.id, step: item.step) }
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

/// Функция в списке «Что умеет приложение»: значок, название (с меткой «НОВОЕ», «ХИТ»…), что даёт — одной‑двумя строками,
/// цена чипом и две подписанные кнопки: «Пример» (посмотреть вживую) и «Открыть». Нажатие на текст тоже открывает.
/// Крупный шрифт — кнопки уходят под описание, растянутые на ширину.
private struct AllFeaturesRow: View {
    let item: ShowcaseItem
    let onOpen: () -> Void
    let onWatch: () -> Void
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let price: CatalogPriceLabel? = FeatureCatalog.label(FeatureCatalog.price(of: item.id), billing: billing)
        let stacked: Bool = typeSize > .large
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Button(action: onOpen) {
                    HStack(alignment: .top, spacing: 12) {
                        GradientIconTile(item.symbol, palette: item.palette, size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                    .lineLimit(item.name.tr.contains(" ") ? 2 : 1).minimumScaleFactor(0.8)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let badge { TileBadge(badge) }
                            }
                            Text(item.title.tr).font(.footnote).foregroundStyle(Theme.muted)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            priceLine(price)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(TiltPressStyle(scale: 0.98, maxTilt: 3))
                .accessibilityValue(price?.spoken ?? "")
                if !stacked {
                    VStack(alignment: .trailing, spacing: 6) {
                        openButton(wide: false)
                        watchButton(wide: false)
                    }
                }
            }
            if stacked {
                HStack(spacing: 8) {
                    watchButton(wide: true)
                    openButton(wide: true)
                }
            }
        }
        .padding(12)
        .panelCard(Theme.Radius.card)
    }

    /// Цена: «бесплатно», «4 кр.», «Из пакета»; цену, которая зависит от задачи, функция покажет сама.
    @ViewBuilder private func priceLine(_ price: CatalogPriceLabel?) -> some View {
        if let price {
            CatalogPriceChip(label: price).accessibilityHidden(true)
        } else {
            Text("цена — перед запуском")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.muted)
        }
    }

    private func openButton(wide: Bool) -> some View {
        Button(action: onOpen) {
            HStack(spacing: 4) {
                Text("Открыть")
                Image(systemName: "arrow.right").font(.caption.weight(.bold)).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Theme.onAccent)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: wide ? CGFloat.infinity : nil, minHeight: 40)
            .background(Theme.accentGradient, in: Capsule())
            .contentShape(Capsule())
            .tapArea(2, .vertical)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityLabel(Text(verbatim: String(format: "Открыть: %@".tr, item.name.tr)))
    }

    private func watchButton(wide: Bool) -> some View {
        Button(action: onWatch) {
            HStack(spacing: 4) {
                Image(systemName: "play.fill").font(.caption2.weight(.bold)).accessibilityHidden(true)
                Text("Пример")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.accentDeep)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(maxWidth: wide ? CGFloat.infinity : nil, minHeight: wide ? 40 : 32)
            .background(Theme.accentTint, in: Capsule())
            .contentShape(Capsule())
            .tapArea(6, .vertical)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityLabel(Text(verbatim: String(format: "Посмотреть вживую: %@".tr, item.name.tr)))
    }

    /// Метка у названия; «бесплатно» уже на ценнике — не повторяем.
    private var badge: String? {
        guard let tag = item.tag, tag != "бесплатно" else { return nil }
        return tag.tr.uppercased()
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


// MARK: - Поиск по приложению (макет «Поиск» и «Результаты»). Без запроса — «Поиск» и «?», своё поле с микрофоном,
// недавние запросы, инструменты камерой, калькуляторы и проверка сметы бригады. С запросом — поле и «Отмена», чипы
// «Все · Закупка · Работы · Фото · Калькулятор…» и разделы найденного: закупка, задачи, фото, калькуляторы, расчёты,
// сметы, объекты, комнаты, журнал, бюджет и функции; внизу — «Спросить Нику про …».

/// Куда перейти: найденное в объекте (объект сначала становится текущим), калькуляторы, сметы и экраны пустого поиска.
private enum AppSearchDestination: Hashable {
    case tasks, diary, budget, shopping, photos
    case capabilities, calculators, tileCalculator
    case calculator(CalculationKind)
    case saved(UUID)
    case estimate(String)
}

/// Чипы над найденным и разделы — в одном порядке. Первые пять — как в макете (видны всегда), остальные — когда нашлось.
private enum AppSearchFilter: String, CaseIterable, Identifiable {
    case all, shopping, works, photos, calculators, calculations, estimates, objects, rooms, diary, budget, features
    var id: String { rawValue }

    /// Подпись чипа (русский ключ); «Калькулятор» — в единственном числе, как в макете.
    var chip: String {
        switch self {
        case .calculators: return "Калькулятор"
        default: return section
        }
    }

    /// Заголовок раздела найденного (русский ключ).
    var section: String {
        switch self {
        case .all: return "Все"
        case .shopping: return "Закупка"
        case .works: return "Работы"
        case .photos: return "Фото"
        case .calculators: return "Калькуляторы"
        case .calculations: return "Мои расчёты"
        case .estimates: return "Сметы"
        case .objects: return "Объекты"
        case .rooms: return "Комнаты"
        case .diary: return "Журнал"
        case .budget: return "Бюджет"
        case .features: return "Функции"
        }
    }

    /// Чип виден, даже когда в нём ничего нет.
    var always: Bool { [AppSearchFilter.all, .shopping, .works, .photos, .calculators].contains(self) }
    /// Число на чипе; у «Калькулятор» его нет, как в макете.
    var showsCount: Bool { self != .calculators }
    /// Разделы найденного по порядку чипов.
    static let sections: [AppSearchFilter] = allCases.filter { $0 != .all }
}

/// Найденное в одном объекте: сам объект (название, адрес), комнаты, задачи, записи журнала, статьи бюджета, позиции
/// списка покупок и фото (по подписи).
private struct ObjectSearchHits: Identifiable {
    let objectID: UUID?
    let name: String
    let address: String
    let objectMatch: Bool
    let rooms: [FloorPlan]
    let tasks: [ProjectTask]
    let diary: [DiaryEntry]
    let budget: [ProjectBudgetItem]
    let shopping: [ShoppingItem]
    /// Запас списка покупок — «сколько купить» как в самом списке.
    let shoppingReserve: Double
    let photos: [ProjectPhoto]
    var id: String { objectID?.uuidString ?? "current" }
    var isEmpty: Bool { !objectMatch && rooms.isEmpty && tasks.isEmpty && diary.isEmpty && budget.isEmpty && shopping.isEmpty && photos.isEmpty }

    /// Сколько найдено в этом объекте под чипом (калькуляторы, расчёты, сметы и функции — не про объект).
    func count(_ filter: AppSearchFilter) -> Int {
        switch filter {
        case .all: return (objectMatch ? 1 : 0) + rooms.count + tasks.count + diary.count + budget.count + shopping.count + photos.count
        case .shopping: return shopping.count
        case .works: return tasks.count
        case .photos: return photos.count
        case .objects: return objectMatch ? 1 : 0
        case .rooms: return rooms.count
        case .diary: return diary.count
        case .budget: return budget.count
        case .calculators, .calculations, .estimates, .features: return 0
        }
    }
}

/// Недавние запросы: последние шесть, новые первыми. Хранятся только на этом iPhone (строкой через перевод строки).
private enum AppSearchRecents {
    static let key = "search.recent"
    static let limit = 6

    static func list(_ raw: String) -> [String] {
        raw.split(separator: "\n").map { String($0) }.filter { !$0.isEmpty }
    }

    /// Запрос — первым; такой же (без учёта регистра) уходит из середины.
    static func adding(_ query: String, to raw: String) -> String {
        let clean = String(query.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefix(60))
        guard clean.count >= 2 else { return raw }
        let rest = list(raw).filter { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame }
        return ([clean] + rest).prefix(limit).joined(separator: "\n")
    }

    static func removing(_ query: String, from raw: String) -> String {
        list(raw).filter { $0 != query }.joined(separator: "\n")
    }
}

/// Подсветка совпадения в названии: фон rgba(14,143,110,.14) — один и тот же днём и вечером.
private enum AppSearchHighlight {
    static let color = Color(red: 14 / 255, green: 143 / 255, blue: 110 / 255).opacity(0.14)

    static func text(_ title: String, needle: String) -> AttributedString {
        var text = AttributedString(title)
        guard !needle.isEmpty, let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { return text }
        let fill: Color = color
        text[range].backgroundColor = fill
        return text
    }
}

/// Сравнение для поиска (`AppSearchView`). Найдено то же, что раньше: запрос — подстрока подписи строчными или её
/// перевода строчными. Но подпись с переводом приводятся к строчным, к NFC и в байты UTF‑8 один раз на строку и
/// запоминаются, а совпадение — поиск байтов. Раньше на каждое нажатие для каждого текста каталога (161 калькулятор
/// и 34 функции, по два текста) шли `lowercased()`, перевод `.tr` и `contains` через NSString — и всё это дважды
/// (счётчики на чипах и строки выдачи). Выдача каталогов на один и тот же запрос тоже запоминается.
/// Язык перевода до перезапуска не меняется (`.tr` берёт Bundle.main), так что запомненное не устаревает.
/// Только главный поток (вызывается из `body`).
enum AppSearchMatch {
    nonisolated(unsafe) private static var folded: [String: [[UInt8]]] = [:]
    nonisolated(unsafe) private static var lastNeedle = ""
    nonisolated(unsafe) private static var lastKey: [UInt8] = []
    nonisolated(unsafe) private static var featureHits: (needle: String, items: [ShowcaseItem])?
    nonisolated(unsafe) private static var calculatorHits: (needle: String, items: [CalculationKind])?

    /// Запрос (уже без пробелов по краям и строчный) — в байты для сравнения.
    static func key(_ needle: String) -> [UInt8] {
        if needle != lastNeedle {
            lastNeedle = needle
            lastKey = Array(needle.precomposedStringWithCanonicalMapping.utf8)
        }
        return lastKey
    }

    /// Есть ли `key` в одном из текстов или в его переводе. Пустой запрос — подходит всё.
    static func hit(_ key: [UInt8], _ texts: [String]) -> Bool {
        key.isEmpty || texts.contains { text in variants(text).contains { find(key, in: $0) } }
    }

    /// Функции из витрины, где есть запрос (порядок каталога).
    static func features(_ needle: String) -> [ShowcaseItem] {
        if let known = featureHits, known.needle == needle { return known.items }
        let probe = Self.key(needle)
        let items = ShowcaseItem.all.filter { hit(probe, [$0.name, $0.why]) }
        featureHits = (needle, items)
        return items
    }

    /// Калькуляторы, где есть запрос (порядок `CalculationKind.allCases`).
    static func calculators(_ needle: String) -> [CalculationKind] {
        if let known = calculatorHits, known.needle == needle { return known.items }
        let probe = Self.key(needle)
        let items = CalculationKind.allCases.filter { hit(probe, [$0.title, $0.summary]) }
        calculatorHits = (needle, items)
        return items
    }

    /// Текст строчными и его перевод строчными (перевод — только если он другой), байтами NFC.
    private static func variants(_ text: String) -> [[UInt8]] {
        if let known = folded[text] { return known }
        let own = Array(text.lowercased().precomposedStringWithCanonicalMapping.utf8)
        let translated = Array(text.tr.lowercased().precomposedStringWithCanonicalMapping.utf8)
        let out = translated == own ? [own] : [own, translated]
        // Тексты объектов (задачи, дневник, покупки) меняются — запомненное не копим без конца.
        if folded.count > 4000 { folded.removeAll(keepingCapacity: true) }
        folded[text] = out
        return out
    }

    /// Подстрока в байтах UTF‑8: совпадение всегда начинается на границе символа (UTF‑8 самосинхронизируется).
    private static func find(_ needle: [UInt8], in hay: [UInt8]) -> Bool {
        let n = needle.count, h = hay.count
        guard n > 0 else { return true }
        guard n <= h else { return false }
        let first = needle[0]
        var i = 0
        while i <= h - n {
            if hay[i] == first {
                var j = 1
                while j < n, hay[i + j] == needle[j] { j += 1 }
                if j == n { return true }
            }
            i += 1
        }
        return false
    }
}

/// Инструмент сетки «Инструменты» (4 × 2): что открыть — решает `AppSearchView.runTool`.
private struct AppSearchTool: Identifiable {
    let id: String
    /// Русский ключ.
    let title: String
    let symbol: String
    /// Платный разбор ИИ: фиолетовая плитка и цена в углу.
    var ai = false
    /// Что откроется на самом деле, если в приложении инструмент зовётся иначе (русский ключ, для VoiceOver).
    var hint: String? = nil
    /// Стеклянный значок «Стекла» (`glass-…`).
    var glass: String? = nil

    static let all: [AppSearchTool] = [
        AppSearchTool(id: "ruler", title: "Рулетка", symbol: "ruler", glass: "glass-ruler"),
        AppSearchTool(id: "area", title: "Площадь", symbol: "cube", glass: "glass-photomeasure"),
        AppSearchTool(id: "scan", title: "Скан", symbol: "viewfinder", glass: "glass-scan"),
        AppSearchTool(id: "level", title: "Уровень", symbol: "level", hint: "Приёмка без приёмщика", glass: "glass-shield"),
        AppSearchTool(id: "barcode", title: "Штрихкод", symbol: "barcode", hint: "Список покупок", glass: "glass-cart"),
        AppSearchTool(id: "receipt", title: "Чек", symbol: "receipt", glass: "glass-receipt"),
        AppSearchTool(id: "pano", title: "Панорама", symbol: "pano", glass: "glass-tour"),
        AppSearchTool(id: "count", title: "Счёт штук", symbol: "circle.grid.2x2", ai: true, glass: "glass-count"),
    ]
}

/// Калькулятор сетки «Калькуляторы» (3 × 2 вместе с «Все N»).
private struct AppSearchCalc: Identifiable {
    /// Русские ключи.
    let title: String
    let detail: String
    let kind: CalculationKind
    var id: String { kind.rawValue }

    static let all: [AppSearchCalc] = [
        AppSearchCalc(title: "Плитка", detail: "и клей, затирка", kind: .tiles),
        AppSearchCalc(title: "Обои", detail: "рулоны", kind: .wallpaper),
        AppSearchCalc(title: "Ламинат", detail: "и подложка", kind: .laminate),
        AppSearchCalc(title: "Краска", detail: "и грунт", kind: .paint),
        AppSearchCalc(title: "Стяжка", detail: "смесь, мешки", kind: .screed),
    ]
}

/// Строка найденного: плитка со значком, название (с подсветкой), подпись и справа — цена, галочка или шеврон.
private struct AppSearchRow: Identifiable {
    enum Trailing { case chevron, check, value(String) }
    let id: String
    let icon: String
    let title: String
    var subtitle: String = ""
    var trailing: Trailing = .chevron
    let action: () -> Void
}

/// Фото из найденного и его объект.
private struct AppSearchPhoto: Identifiable {
    let objectID: UUID?
    let photo: ProjectPhoto
    var id: String { (objectID?.uuidString ?? "current") + "-" + photo.id.uuidString }
}

struct AppSearchView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var docs = DocEstimateCenter.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @ObservedObject private var billing = BillingCenter.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"
    @AppStorage(AppSearchRecents.key) private var recentRaw = ""
    @Environment(\.dismiss) private var dismiss
    /// Открыт переходом (с «Дома»): слева от заголовка — круг «Назад».
    @Environment(\.isPresented) private var isPresented
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @State private var destination: AppSearchDestination?
    @State private var filter: AppSearchFilter = .all
    @State private var panorama = false
    @State private var savedPanorama: PanoramaItem?
    /// Списки покупок объектов (файлы, не AppStore) — читаются раз на открытие поиска.
    @State private var shoppingLists: [UUID: ShoppingList] = [:]

    private var needle: String { query.trimmingCharacters(in: .whitespaces).lowercased() }
    private var topic: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Идёт поиск: поле в фокусе или в нём запрос — заголовок уходит, рядом с полем «Отмена».
    private var searching: Bool { focused || !needle.isEmpty }
    private var recents: [String] { AppSearchRecents.list(recentRaw) }

    /// Есть ли запрос в одном из текстов (или в его переводе) — см. `AppSearchMatch`.
    private func hit(_ texts: String...) -> Bool {
        let probe = needle
        return probe.isEmpty || AppSearchMatch.hit(AppSearchMatch.key(probe), texts)
    }

    private var features: [ShowcaseItem] { AppSearchMatch.features(needle) }
    private var calculators: [CalculationKind] { AppSearchMatch.calculators(needle) }

    /// Строка поиска. В UI‑прогоне (`-qaPerf YES`) каждое нажатие — замер «search»: сколько главный поток считал выдачу.
    private var searchText: Binding<String> {
        Binding(get: { query }, set: { value in
            if value != query { QAPerf.step("search") }
            query = value
        })
    }
    private var calculations: [SavedCalculation] { needle.isEmpty ? [] : store.calculations.filter { hit($0.kind.title, $0.object) } }
    private var estimates: [DocEstimateCenter.Saved] { needle.isEmpty ? [] : docs.saved.filter { hit($0.title, $0.city) } }

    /// Все объекты: открытый — первым и по живым данным, остальные — по сохранённым.
    private var objectHits: [ObjectSearchHits] {
        guard !needle.isEmpty else { return [] }
        let active = store.activeProjectID
        var result: [ObjectSearchHits] = []
        if let current = hits(objectID: active, passport: store.passport, plans: store.floorPlans, tasks: store.projectTasks,
                              diary: store.diary, budget: store.budgetItems,
                              shopping: shoppingLists[active ?? AppStore.looseWorkID], photos: store.projectPhotos) {
            result.append(current)
        }
        for workspace in store.objects where workspace.id != active {
            if let found = hits(objectID: workspace.id, passport: workspace.passport, plans: workspace.floorPlans, tasks: workspace.tasks,
                                diary: workspace.diary, budget: workspace.budgetItems,
                                shopping: shoppingLists[workspace.id], photos: workspace.projectPhotos) {
                result.append(found)
            }
        }
        return result
    }

    private func hits(objectID: UUID?, passport: ObjectPassport, plans: [FloorPlan], tasks: [ProjectTask],
                      diary: [DiaryEntry], budget: [ProjectBudgetItem], shopping: ShoppingList?, photos: [ProjectPhoto]) -> ObjectSearchHits? {
        let loose = objectID == nil || objectID == AppStore.looseWorkID
        let clean = passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = loose ? "Без объекта".tr : (clean.isEmpty ? "Мой объект".tr : clean)
        let found = ObjectSearchHits(
            objectID: objectID,
            name: name,
            address: passport.address,
            objectMatch: !loose && hit(passport.name, passport.address),
            rooms: Array(plans.filter { hit($0.name) }.prefix(30)),
            tasks: Array(tasks.filter { hit($0.title, $0.notes, $0.assignee) }.prefix(30)),
            diary: Array(diary.filter { hit($0.text) }.prefix(30)),
            budget: Array(budget.filter { hit($0.title) }.prefix(30)),
            shopping: Array((shopping?.items ?? []).filter { hit($0.name, $0.note) }.prefix(30)),
            shoppingReserve: shopping?.reserve ?? 0,
            photos: Array(photos.filter { hit($0.caption) }.sorted { $0.createdAt > $1.createdAt }.prefix(24)))
        return found.isEmpty ? nil : found
    }

    /// Списки покупок всех объектов — с диска, один раз.
    private func loadShopping() async {
        let ids = [store.activeProjectID ?? AppStore.looseWorkID] + store.objects.map(\.id)
        let lists = await Task.detached(priority: .userInitiated) { () -> [UUID: ShoppingList] in
            let io = ShoppingListStore()
            var out: [UUID: ShoppingList] = [:]
            for id in Set(ids) { if let list = io.load(id.uuidString) { out[id] = list } }
            return out
        }.value
        shoppingLists = lists
    }

    /// Сколько найдено под каждым чипом.
    private func tally(_ found: [ObjectSearchHits]) -> [AppSearchFilter: Int] {
        var out: [AppSearchFilter: Int] = [:]
        for kind in AppSearchFilter.sections {
            out[kind] = found.reduce(0) { $0 + $1.count(kind) }
        }
        out[.calculators] = calculators.count
        out[.calculations] = calculations.count
        out[.estimates] = estimates.count
        out[.features] = features.count
        out[.all] = out.values.reduce(0, +)
        return out
    }

    var body: some View {
        // Поле одно на оба вида (без запроса и с ним): строка поиска не теряет фокус, когда пустой поиск сменяется найденным.
        VStack(spacing: 0) {
            header
            ZStack {
                if needle.isEmpty { idle } else { results }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .background { MeshBackground(intensity: 0.8).ignoresSafeArea() }
        .navigationTitle("Поиск")
        .toolbar(.hidden, for: .navigationBar)
        // Найденное — без вкладок, как в макете «Результаты».
        .hidesFloatingTabBar(!needle.isEmpty)
        .animation(.snappy(duration: 0.25), value: searching)
        .onChange(of: needle.isEmpty) { _, empty in
            if empty { filter = .all }
        }
        .navigationDestination(item: $destination) { target in destinationView(target) }
        .fullScreenCover(isPresented: $panorama) {
            PanoramaCaptureView { item in savedPanorama = item }
        }
        .fullScreenCover(item: $savedPanorama) { item in PanoramaScreen(item: item) }
        .modifier(FeatureLauncher(open: $open, watch: $watch))
        .task { await loadShopping() }
    }

    @ViewBuilder private func destinationView(_ target: AppSearchDestination) -> some View {
        switch target {
        case .tasks: ProjectTasksView()
        case .diary: ConstructionDiaryView()
        case .budget: ProjectBudgetTrackerView()
        case .shopping: ShoppingListView()
        case .photos: ProjectPhotoDiaryView()
        case .capabilities: MaketCapabilitiesView()
        case .calculators: CalculatorsView()
        case .tileCalculator: MaketTileCalcView()
        case .calculator(let kind): CalculatorView(kind: kind)
        case .saved(let id):
            if let item = store.calculations.first(where: { $0.id == id }) { SavedCalculationView(item: item) }
        case .estimate(let id): DocEstimateResultLoader(id: id)
        }
    }

    // MARK: Шапка

    /// Без запроса — «Поиск» 32 и «?» над полем; пока ищут — поле и «Отмена».
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !searching {
                titleRow
                    .padding(.bottom, 18)
                    .transition(.opacity)
            }
            HStack(spacing: 10) {
                AppSearchField(text: searchText, focused: $focused, searching: searching,
                               onSubmit: { remember() }, onMic: { VoiceAssistantModel.shared.listen() })
                if searching {
                    Button { cancel() } label: {
                        Text("Отмена")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(NikaInk.accentInk)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .readableWidth()
    }

    private var titleRow: some View {
        HStack(spacing: 10) {
            if isPresented {
                AppSearchRoundButton(symbol: "chevron.left", label: "Назад") { dismiss() }
            }
            Text("Поиск")
                .font(NikaInk.font(32, NikaInk.w750))
                .tracking(-0.8)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            AppSearchRoundButton(symbol: "questionmark.circle", label: "Что умеет приложение", caption: "Что умеет") {
                destination = .capabilities
            }
        }
        .padding(.leading, isPresented ? 0 : 4)
    }

    // MARK: Без запроса

    /// Недавние, «Инструменты» 4 × 2, «Калькуляторы» 3 × 2 и «Проверить смету бригады».
    private var idle: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !recents.isEmpty { recentRow }
                examples
                AppSearchSectionTitle(title: "Инструменты".tr) {
                    Text("камерой iPhone · бесплатно")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                toolsGrid
                AppSearchSectionTitle(title: "Калькуляторы".tr) {
                    Button { openCalculators() } label: {
                        Text(String(format: "Все %lld".tr, CalculationKind.allCases.count))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(NikaInk.accentInk)
                    }
                    .buttonStyle(.plain)
                }
                calculatorsGrid
                AppSearchQuoteCard(price: quotePrice) {
                    Haptics.tap()
                    launch("quoteCheck")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    /// Пустой поиск: что здесь ищется и примеры запросов — нажатие подставляет пример в поле.
    private var examples: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppSearchSectionTitle(title: "Что можно найти".tr) { EmptyView() }
            Text("Задачи, покупки, фото, комнаты, расчёты и функции приложения — сразу по всем объектам. Можно голосом: нажмите микрофон в поле.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(AppSearchExampleChip.samples, id: \.self) { sample in
                        AppSearchExampleChip(text: sample.tr) { tryExample(sample.tr) }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }

    private var recentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(recents, id: \.self) { text in
                    AppSearchRecentChip(text: text, onPick: { pick(text) }, onForget: { forget(text) })
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
        .padding(.top, 10)
    }

    private var toolsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(AppSearchTool.all) { tool in
                AppSearchToolTile(tool: tool, badge: tool.ai ? countBadge : nil) { runTool(tool) }
            }
        }
    }

    private var calculatorsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(AppSearchCalc.all) { calc in
                Button { openCalculator(calc.kind) } label: {
                    AppSearchCalcCell(title: calc.title.tr, detail: calc.detail.tr)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            Button { openCalculators() } label: {
                AppSearchAllCalcCell(count: CalculationKind.allCases.count)
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
    }

    /// Метка цены на «Счёт штук» — цена разбора фото, как в каталоге функций. «Бесплатно» и «Из пакета» — без метки.
    private var countBadge: String? {
        guard let label = FeatureCatalog.label(FeatureCatalog.price(of: "count"), billing: billing), label.style == .credits else { return nil }
        return label.text
    }

    /// «от 3 кр.» у проверки сметы — цена из каталога функций (разбор фото и цены рынка).
    private var quotePrice: String? {
        FeatureCatalog.label(FeatureCatalog.price(of: "quoteCheck"), billing: billing)?.text
    }

    // MARK: С запросом

    /// Чипы, разделы найденного (или «Ничего не найдено») и «Спросить Нику про …».
    private var results: some View {
        let found = objectHits
        let counts = tally(found)
        let shown = AppSearchFilter.sections.filter { (filter == .all || filter == $0) && (counts[$0] ?? 0) > 0 }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                chips(counts)
                if (counts[filter] ?? 0) == 0 {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                    Text((filter == .all ? "Проверьте написание или попробуйте другое слово. Ника поищет в данных объекта — кнопка ниже."
                                         : "В этом разделе пусто — нажмите «Все», чтобы искать везде.").tr)
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 12)
                }
                ForEach(shown) { kind in
                    section(kind, found: found, count: counts[kind] ?? 0)
                }
                AppSearchAskRow(label: askLabel, price: askPrice) { ask() }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        // Плавающего шара на найденном нет, как в макете; лист Ники («Спросить Нику про …») при этом открывается.
        .background { AssistantOrbProbe().accessibilityHidden(true) }
    }

    /// «Все 11 · Закупка 3 · Работы 3 · Фото 4 · Калькулятор» и остальное найденное.
    private func chips(_ counts: [AppSearchFilter: Int]) -> some View {
        let visible = AppSearchFilter.allCases.filter { $0.always || $0 == filter || (counts[$0] ?? 0) > 0 }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(visible) { item in
                    AppSearchChip(title: item.chip.tr, count: item.showsCount ? (counts[item] ?? 0) : nil, selected: filter == item) {
                        Haptics.selection()
                        filter = item
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
        .padding(.top, 12)
    }

    @ViewBuilder private func section(_ kind: AppSearchFilter, found: [ObjectSearchHits], count: Int) -> some View {
        AppSearchSectionTitle(title: kind.section.tr, top: 16) {
            Text(verbatim: "\(count)")
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(NikaInk.accentInk)
        }
        if kind == .photos {
            photoStrip(found)
        } else {
            AppSearchCard(rows: rows(kind, found: found), needle: needle)
        }
    }

    private func rows(_ kind: AppSearchFilter, found: [ObjectSearchHits]) -> [AppSearchRow] {
        switch kind {
        case .all, .photos: return []
        case .shopping: return found.flatMap { shoppingRows($0) }
        case .works: return found.flatMap { taskRows($0) }
        case .objects: return found.compactMap { objectRow($0) }
        case .rooms: return found.flatMap { roomRows($0) }
        case .diary: return found.flatMap { diaryRows($0) }
        case .budget: return found.flatMap { budgetRows($0) }
        case .calculators: return calculatorRows
        case .calculations: return calculationRows
        case .estimates: return estimateRows
        case .features: return featureRows
        }
    }

    /// Найдено не в открытом объекте — подпись называет объект: разделы общие для всех объектов.
    private func tag(_ hits: ObjectSearchHits) -> String? {
        hits.objectID == store.activeProjectID ? nil : hits.name
    }

    private func join(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Купленное — с галочкой, остальное — с ценой по плану (если она есть).
    private func shoppingRows(_ hits: ObjectSearchHits) -> [AppSearchRow] {
        hits.shopping.map { item -> AppSearchRow in
            let total = item.plannedTotal(reserve: hits.shoppingReserve) ?? 0
            let trailing: AppSearchRow.Trailing = item.isBought ? .check : (total > 0 ? .value(CalculationEngine.money(total)) : .chevron)
            return AppSearchRow(id: "shop-\(hits.id)-\(item.id)", icon: item.symbol, title: item.name.tr,
                                subtitle: join([item.status.title.tr, item.buyText(reserve: hits.shoppingReserve), tag(hits)]),
                                trailing: trailing) {
                show(hits.objectID, .shopping)
            }
        }
    }

    private func taskRows(_ hits: ObjectSearchHits) -> [AppSearchRow] {
        hits.tasks.map { task -> AppSearchRow in
            let due = task.dueDate.map { $0.formatted(date: .abbreviated, time: .omitted) }
            return AppSearchRow(id: "task-\(hits.id)-\(task.id)", icon: "pencil", title: task.title.tr,
                                subtitle: join([task.status.title.tr.lowercased(), task.assignee, due, tag(hits)])) {
                show(hits.objectID, .tasks)
            }
        }
    }

    private func objectRow(_ hits: ObjectSearchHits) -> AppSearchRow? {
        guard hits.objectMatch else { return nil }
        return AppSearchRow(id: "object-\(hits.id)", icon: "building.2", title: hits.name,
                            subtitle: hits.address.isEmpty ? "Адрес не указан".tr : hits.address) {
            // Объекты живут в своей вкладке (5); 3 — «Работы».
            go(hits.objectID) { store.tab = 5 }
        }
    }

    private func roomRows(_ hits: ObjectSearchHits) -> [AppSearchRow] {
        hits.rooms.map { plan -> AppSearchRow in
            AppSearchRow(id: "room-\(hits.id)-\(plan.id)", icon: "square.split.bottomrightquarter", title: plan.name.tr,
                         subtitle: join([Units.area(plan.area), tag(hits)])) {
                go(hits.objectID) {
                    store.tab = 2
                    store.planToOpen = plan.id
                }
            }
        }
    }

    private func diaryRows(_ hits: ObjectSearchHits) -> [AppSearchRow] {
        hits.diary.map { entry -> AppSearchRow in
            AppSearchRow(id: "diary-\(hits.id)-\(entry.id)", icon: "book.closed", title: entry.text,
                         subtitle: join([entry.date.formatted(date: .abbreviated, time: .shortened), tag(hits)])) {
                show(hits.objectID, .diary)
            }
        }
    }

    private func budgetRows(_ hits: ObjectSearchHits) -> [AppSearchRow] {
        hits.budget.map { item -> AppSearchRow in
            let plan: String? = item.planned > 0 ? String(format: "План %@".tr, CalculationEngine.money(item.planned)) : nil
            return AppSearchRow(id: "budget-\(hits.id)-\(item.id)", icon: "rublesign.circle", title: item.title.tr,
                                subtitle: join([plan, tag(hits)])) {
                show(hits.objectID, .budget)
            }
        }
    }

    private var calculatorRows: [AppSearchRow] {
        calculators.map { kind -> AppSearchRow in
            AppSearchRow(id: "calc-\(kind.rawValue)", icon: kind.icon, title: kind.title.tr, subtitle: kind.summary.tr) {
                push(.calculator(kind))
            }
        }
    }

    private var calculationRows: [AppSearchRow] {
        calculations.map { item -> AppSearchRow in
            AppSearchRow(id: "saved-\(item.id)", icon: item.kind.icon, title: item.kind.title.tr,
                         subtitle: join([item.object, item.date.formatted(date: .abbreviated, time: .omitted)])) {
                push(.saved(item.id))
            }
        }
    }

    private var estimateRows: [AppSearchRow] {
        estimates.map { item -> AppSearchRow in
            AppSearchRow(id: "estimate-\(item.id)", icon: "doc.richtext", title: item.title,
                         subtitle: join([item.city, CalculationEngine.money(item.total)])) {
                push(.estimate(item.id))
            }
        }
    }

    private var featureRows: [AppSearchRow] {
        features.map { item -> AppSearchRow in
            AppSearchRow(id: "feature-\(item.id)", icon: "sparkles", title: item.name.tr, subtitle: item.why.tr) {
                Haptics.tap()
                remember()
                open = item
            }
        }
    }

    /// «Фото»: под «Все» — лента из четырёх (на последнем «+N» открывает чип «Фото»), под «Фото» — все найденные.
    private func photoStrip(_ found: [ObjectSearchHits]) -> some View {
        let all = found.flatMap { hits in hits.photos.map { AppSearchPhoto(objectID: hits.objectID, photo: $0) } }
        let shown = filter == .photos ? all : Array(all.prefix(4))
        let more = all.count - shown.count
        let lastID = shown.last?.id
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(shown) { item in
                photoThumb(item, more: item.id == lastID ? more : 0)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private func photoThumb(_ item: AppSearchPhoto, more: Int) -> some View {
        Button {
            if more > 0 {
                Haptics.selection()
                filter = .photos
            } else {
                show(item.objectID, .photos)
            }
        } label: {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .overlay { LocalThumbnail(url: store.projectPhotoURL(item.photo), maxPixel: 240) }
                .overlay {
                    if more > 0 {
                        ZStack {
                            Color.black.opacity(0.45)
                            Text(verbatim: "+\(more)")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Color.white)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(more > 0 ? Text(String(format: "Ещё %lld фото".tr, more))
                                     : Text(item.photo.caption.isEmpty ? "Фото объекта".tr : item.photo.caption))
    }

    /// «Спросить Нику про плитку» — запрос без кавычек; имя помощника склоняется, как у шара.
    private var askLabel: String {
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return String(format: "Спросить Нику про %@".tr, topic)
        case .max: return String(format: "Спросить Макса про %@".tr, topic)
        case .custom: return String(format: "Спросить помощника про %@".tr, topic)
        }
    }

    /// Цена вопроса: пока есть бесплатные на сегодня — «бесплатно», иначе — кредиты.
    private var askPrice: String? {
        guard let me = billing.me else { return nil }
        guard me.enabled else { return "бесплатно".tr }
        let perDay = me.helperFreePerDay ?? 0
        let left = perDay - (me.freeUsed?["helper"] ?? 0)
        let credits = me.prices["assistant"] ?? 0
        if perDay > 0 && (left > 0 || credits <= 0) { return "бесплатно".tr }
        if credits > 0 { return String(format: "%lld кр.".tr, credits) }
        return nil
    }

    // MARK: Действия

    /// Вопрос Нике по данным объекта: лист открывается без микрофона, фраза уходит как написанная.
    private func ask() {
        Haptics.tap()
        remember()
        focused = false
        VoiceAssistantModel.shared.ask(String(format: "Что по объекту есть про «%@»?".tr, topic))
    }

    /// «Отмена»: запрос стирается, поиск возвращается к виду без запроса.
    private func cancel() {
        Haptics.tap()
        query = ""
        filter = .all
        focused = false
    }

    private func remember() {
        recentRaw = AppSearchRecents.adding(query, to: recentRaw)
    }

    private func pick(_ text: String) {
        Haptics.selection()
        query = text
        recentRaw = AppSearchRecents.adding(text, to: recentRaw)
    }

    /// Пример запроса: подставить в поле, не запоминая в «Недавних».
    private func tryExample(_ text: String) {
        Haptics.selection()
        query = text
    }

    private func forget(_ text: String) {
        recentRaw = AppSearchRecents.removing(text, from: recentRaw)
    }

    /// Сначала сделать объект текущим (если он другой), затем открыть найденное.
    private func go(_ objectID: UUID?, then action: () -> Void) {
        Haptics.tap()
        remember()
        if let objectID, objectID != store.activeProjectID { store.selectProject(objectID) }
        action()
    }

    private func show(_ objectID: UUID?, _ target: AppSearchDestination) {
        go(objectID) { destination = target }
    }

    private func push(_ target: AppSearchDestination) {
        Haptics.tap()
        remember()
        destination = target
    }

    /// Функция витрины по id — тем же пультом, что на «Доме» и в «Что умеет приложение».
    private func launch(_ id: String) {
        open = ShowcaseItem.all.first { $0.id == id }
    }

    /// Инструменты макета → настоящие функции: рулетка и площадь — AR‑рулетка, уровень — ровность стен лидаром
    /// («Приёмка без приёмщика»), штрихкод — список покупок со сканером, панорама — съёмка 360°, остальное — функции
    /// витрины с тем же id (скан комнаты, чек → в бюджет, счёт по фото).
    private func runTool(_ tool: AppSearchTool) {
        Haptics.tap()
        switch tool.id {
        case "ruler", "area": launch("ar")
        case "level": launch("acceptance")
        case "barcode": destination = .shopping
        case "pano": panorama = true
        default: launch(tool.id)
        }
    }

    /// Плитка — калькулятор плитки по обмеру из макета, остальные — свои калькуляторы.
    private func openCalculator(_ kind: CalculationKind) {
        Haptics.tap()
        let target: AppSearchDestination = kind == .tiles ? .tileCalculator : .calculator(kind)
        destination = target
    }

    private func openCalculators() {
        Haptics.tap()
        destination = .calculators
    }
}

// MARK: Детали экрана поиска

/// Поле 50: без запроса — заглушка и микрофон 38 (голос Ники), пока ищут — значок поиска, запрос и «×» 24.
private struct AppSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let searching: Bool
    let onSubmit: () -> Void
    let onMic: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            entry
            if text.isEmpty { mic } else { clear }
        }
        .padding(.leading, 15)
        .padding(.trailing, 6)
        .frame(height: 50)
        .glassPanel(in: Capsule(), chip: true)
    }

    /// Значок и само поле; касание мимо текста тоже ставит курсор.
    private var entry: some View {
        HStack(spacing: 9) {
            if searching {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
            }
            TextField(text: $text, prompt: Text("Плитка, смеситель, задача…").font(.system(size: 16)).foregroundColor(NikaInk.text3)) {
                Text("Поиск")
            }
            .font(NikaInk.font(16, NikaInk.w550))
            .foregroundStyle(Theme.ink)
            .tint(Theme.accent)
            .focused(focused)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .onSubmit(onSubmit)
        }
        .frame(maxHeight: .infinity)
        .overlay {
            if !focused.wrappedValue {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { focused.wrappedValue = true }
                    .accessibilityHidden(true)
            }
        }
    }

    private var mic: some View {
        Button {
            focused.wrappedValue = false
            onMic()
        } label: {
            Image(systemName: "mic")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 38, height: 38)
                .background(NikaInk.panel2, in: Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text("Сказать голосом"))
    }

    private var clear: some View {
        Button {
            Haptics.tap()
            text = ""
            focused.wrappedValue = true
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(Theme.ink)
                .frame(width: 24, height: 24)
                .background(Theme.stroke, in: Circle())
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Очистить поиск"))
    }
}

/// Круглая кнопка 36 у заголовка: `--panel`, линия, `--sh-1`.
private struct AppSearchRoundButton: View {
    let symbol: String
    /// Русский ключ для VoiceOver.
    let label: String
    /// Подпись рядом со значком (русский ключ); nil — только круглый значок.
    var caption: String? = nil
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            face
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(label.tr))
    }

    /// С подписью — капсула «значок + слово», без неё — круг 36.
    @ViewBuilder private var face: some View {
        if let caption {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)
                Text(caption.tr)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .appSearchCard(18)
            .tapArea(4)
        } else {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 36, height: 36)
                .appSearchCard(18)
                .tapArea(4)
        }
    }
}

/// Пример запроса для пустого поиска — капсула 34 с лупой; нажатие подставляет пример в поле.
private struct AppSearchExampleChip: View {
    /// Уже переведён.
    let text: String
    let onPick: () -> Void

    /// Примеры (русские ключи).
    static let samples: [String] = ["плитка", "смеситель", "электрика", "оплата бригаде", "кухня"]

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NikaInk.accentInk)
                    .accessibilityHidden(true)
                Text(verbatim: text)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .glassPanel(in: Capsule(), chip: true)
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
            .tapArea(5, .vertical)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityHint(Text("Пример запроса"))
    }
}

/// Недавний запрос — капсула 34 со значком истории; долгое нажатие — «Удалить».
private struct AppSearchRecentChip: View {
    let text: String
    let onPick: () -> Void
    let onForget: () -> Void

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NikaInk.text3)
                    .accessibilityHidden(true)
                Text(verbatim: text)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .glassPanel(in: Capsule(), chip: true)
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
            .tapArea(5, .vertical)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .contextMenu {
            Button(role: .destructive, action: onForget) {
                Label("Удалить", systemImage: "trash")
            }
        }
        .accessibilityHint(Text("Недавние"))
    }
}

/// Заголовок раздела: 16.5 жирным слева, справа — подпись, ссылка или число найденного.
private struct AppSearchSectionTitle<Trailing: View>: View {
    /// Уже переведён.
    let title: String
    var top: CGFloat = 18
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title)
                .font(.system(size: 16.5, weight: .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 2)
        .padding(.top, top)
        .padding(.bottom, 8)
    }
}

/// Плитка инструмента 80: значок в плитке 36 (зелёной, у платного ИИ — фиолетовой) и подпись; цена — в углу.
private struct AppSearchToolTile: View {
    let tool: AppSearchTool
    let badge: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                if let glass = tool.glass.flatMap({ GlassIcon.name(forAsset: $0) }) {
                    GlassIconImage(name: glass, size: 38, radius: 12)
                } else {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(tool.ai ? Theme.assistant : NikaInk.accentInk)
                        .frame(width: 36, height: 36)
                        .background(tool.ai ? Theme.assistantTint : Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                }
                Text(verbatim: tool.title.tr)
                    .font(NikaInk.font(12.5, NikaInk.w650))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 80)
            .appSearchCard(18)
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Text(verbatim: badge)
                        .font(NikaInk.font(10, NikaInk.w750))
                        .foregroundStyle(Theme.assistant)
                        .padding(.top, 5)
                        .padding(.trailing, 6)
                }
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityHint(Text(verbatim: tool.hint?.tr ?? ""))
    }
}

/// Карточка калькулятора: название 14 и подпись 11.5.
private struct AppSearchCalcCell: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(NikaInk.font(14, NikaInk.w650))
                .foregroundStyle(Theme.ink)
            Text(verbatim: detail)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .padding(.horizontal, 11)
        .appSearchCard(16)
    }
}

/// «Все N ›» — той же высоты, что карточки калькуляторов.
private struct AppSearchAllCalcCell: View {
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "Ag").font(NikaInk.font(14, NikaInk.w650))
            Text(verbatim: "Ag").font(.system(size: 11.5, weight: .medium))
        }
        .hidden()
        .accessibilityHidden(true)
        .frame(maxWidth: .infinity)
        .overlay {
            HStack(spacing: 2) {
                Text(verbatim: String(format: "Все %lld".tr, count))
                    .font(NikaInk.font(14, NikaInk.w650))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(NikaInk.accentInk)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 11)
        .appSearchCard(16)
    }
}

/// «Проверить смету бригады» / «по фото или PDF» · цена.
private struct AppSearchQuoteCard: View {
    let price: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                if let glass = GlassIcon.name(forAsset: "glass-quotecheck") {
                    GlassIconImage(name: glass, size: 40, radius: 13)
                } else {
                    Image(systemName: "doc.text")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Theme.assistant)
                        .frame(width: 40, height: 40)
                        .background(Theme.assistantTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Проверить смету бригады")
                        .font(NikaInk.font(15, NikaInk.w650))
                        .foregroundStyle(Theme.ink)
                    Text("по фото или PDF")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if let price {
                    Text(verbatim: price)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.assistant)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 12)
            .appSearchCard(18)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .padding(.top, 8)
    }
}

/// Чип фильтра 34: выбранный — заливка цветом текста, текст цветом фона.
private struct AppSearchChip: View {
    /// Уже переведён.
    let title: String
    let count: Int?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(verbatim: title)
                    .font(NikaInk.font(13.5, NikaInk.w650))
                if let count {
                    Text(verbatim: "\(count)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(selected ? Theme.background.opacity(0.7) : Theme.muted)
                }
            }
            .foregroundStyle(selected ? Theme.background : Theme.ink)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background { if selected { Capsule().fill(Theme.ink) } else { GlassPanelBackground(shape: Capsule(), chip: true) } }
            .tapArea(5, .vertical)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Карточка раздела найденного: строки через тонкую линию, отступы 0/14.
private struct AppSearchCard: View {
    let rows: [AppSearchRow]
    let needle: String

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                AppSearchRowView(row: row, needle: needle)
                    .overlay(alignment: .top) {
                        if index > 0 {
                            Rectangle().fill(Theme.hairline).frame(height: 1)
                        }
                    }
            }
        }
        .padding(.horizontal, 14)
        .appSearchCard(22)
    }
}

/// Строка найденного: плитка 38, название 15 с подсветкой совпадения, подпись 12.5; справа — цена, галочка или шеврон.
private struct AppSearchRowView: View {
    let row: AppSearchRow
    let needle: String

    var body: some View {
        Button(action: row.action) {
            HStack(spacing: 11) {
                if let glass = GlassIcon.name(forSymbol: row.icon, size: Icon3D.minSize) {
                    GlassIconImage(name: glass, size: 38, radius: 12)
                } else {
                    Image(systemName: row.icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 38, height: 38)
                        .background(NikaInk.panel2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(AppSearchHighlight.text(row.title, needle: needle))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if !row.subtitle.isEmpty {
                        Text(verbatim: row.subtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    @ViewBuilder private var trailing: some View {
        switch row.trailing {
        case .chevron:
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NikaInk.text3)
                .accessibilityHidden(true)
        case .check:
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(NikaInk.accentInk)
                .accessibilityLabel(Text("Куплено"))
        case .value(let text):
            Text(verbatim: text)
                .font(NikaInk.font(13, NikaInk.w650))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// «Спросить Нику про плитку · бесплатно»: шар 26, фиолетовая подложка, отступы 11/12, радиус 18.
private struct AppSearchAskRow: View {
    /// Уже переведена.
    let label: String
    let price: String?
    let action: () -> Void
    @ObservedObject private var consent = AIConsent.shared

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                NikaOrb(size: 26, isOff: consent.record?.granted == false)
                Text(verbatim: label)
                    .font(NikaInk.font(14.5, NikaInk.w650))
                    .foregroundStyle(Theme.assistant)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let price {
                    Text(verbatim: price)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .fixedSize()
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 12)
            .background(Theme.assistantTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .padding(.top, 10)
    }
}

private extension View {
    /// Тень `--sh-1`: тонкая под краем и мягкая ниже.
    func appSearchShadow() -> some View {
        shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 6)
    }

    /// Карточка макета: `--panel`, линия `--line`, тень `--sh-1`.
    /// «Стекло»: стеклянная подложка (`glassPanel`); стиль выключен — прежняя белая карточка.
    @ViewBuilder func appSearchCard(_ radius: CGFloat) -> some View {
        if GlassStyle.on {
            glassPanel(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            background(Theme.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                .appSearchShadow()
        }
    }
}

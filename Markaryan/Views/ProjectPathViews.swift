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

    func body(content: Content) -> some View {
        content
            .onChange(of: open) { _, item in
                guard let item else { return }
                open = nil
                launch(item)
            }
            .navigationDestination(item: $push) { id in FeatureScreen(id: id) }
            .fullScreenCover(item: $watch) { start in
                LiveShowcaseView(start: start.item, step: start.step) { item in
                    watch = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { open = item }
                }
            }
            .fullScreenCover(item: $live360) { walk in
                if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkthroughView(apartment: walk.apartment) }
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
                        CineWalkScreen(video: video, track: DemoCine.track("demo-walk"), map: demo.map, frames: demo.frames, title: "Пример кино‑прогулки".tr)
                    } else {
                        PhotoTourScreen(frames: demo.frames, map: demo.map, title: "Пример фото‑тура".tr)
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
        case "live360": live360 = HomeLiveWalk.latest(store)
        case "studio": studio = HomeLiveWalk.latest(store)
        case "walk":
            if DemoRenders.apartment != nil { demoTour = true } else { store.tab = 2 }
        case "helper": HelperCenter.shared.isOpen = true
        case "apartment": store.tab = 2
        case "roomDesign", "market", "roomMaterials":
            // Дизайн, цены и материалы — внутри комнаты: открываем последнюю, нет комнат — вкладку «Дизайн».
            if let plan { store.planToOpen = plan.id }
            store.tab = 2
        default: push = item.id
        }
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
        case "purchase": ObjectPurchaseView()
        case "project": ProjectHubView()
        case "receipt": ReceiptScanView()
        case "quoteCheck": QuoteCheckView()
        case "acceptance": AcceptanceView()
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
            HStack(alignment: .lastTextBaseline) {
                HomeSectionHeader(eyebrow: "Путь проекта", title: "Ваш проект — 4 шага")
                Spacer()
                NavigationLink { AllFeaturesView() } label: {
                    HStack(spacing: 3) {
                        Text("Все функции")
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.gold)
                }
            }
            .padding(.top, 6)
            ForEach(ShowcaseStep.allCases) { step in
                Button { Haptics.tap(); onStep(step) } label: {
                    HomeStepCard(step: step, status: done.contains(step) ? .done : step == now ? .now : .next, live: step == now && !paused)
                }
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
            ShowcaseVideo(name: "w1-living", active: !paused)
            LinearGradient(stops: [.init(color: .black.opacity(0.4), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.34), .init(color: Color(red: 0.02, green: 0.06, blue: 0.05).opacity(0.93), location: 0.78)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(String(format: "ДОБРО ПОЖАЛОВАТЬ В %@".tr, Brand.name.uppercased()))
                    .font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.goldLight)
                Spacer(minLength: 0)
                Text("Ремонт и стройка — увидеть, посчитать, проконтролировать")
                    .font(.system(size: 27, weight: .bold, design: .serif)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Как:").font(.subheadline.weight(.bold)).foregroundStyle(Theme.goldLight)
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
                    Text("Начать свой проект").font(.headline).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(Lux.goldGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Lux.goldMid.opacity(0.4), radius: 12, y: 5)
                }
                .buttonStyle(PremiumPressStyle())
                .padding(.top, 4)
                Button(action: onWatch) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.ink)
                            .frame(width: 24, height: 24).background(.white, in: Circle())
                        Text("Сначала посмотреть, что умеет").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 1))
                    .environment(\.colorScheme, .dark)
                }
                .buttonStyle(PremiumPressStyle())
            }
            .padding(18)
        }
        .frame(height: 540)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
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
                    .stroke(LinearGradient(colors: [Theme.success, Lux.goldMid], startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(done.count)/\(ShowcaseStep.allCases.count)").font(.system(size: 17, weight: .bold, design: .serif)).foregroundStyle(Theme.ink)
            }
            .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text("МОЙ ПРОЕКТ").font(.caption2.weight(.heavy)).tracking(1.3).foregroundStyle(Theme.gold)
                Text(name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                Text(status).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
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
                        .frame(width: 24, height: 24).background(Lux.goldGradient, in: Circle())
                    Text(String(format: "ШАГ %lld".tr, step.number)).font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.goldLight)
                }
                Text(step.title.tr).font(.system(size: 25, weight: .bold, design: .serif)).foregroundStyle(.white).padding(.top, 3)
                Text(step.lead.tr).font(.footnote).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 7) {
                    Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink)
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
            if status == .now { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Lux.goldGradient, lineWidth: 2) }
        }
        .shadow(color: status == .now ? Lux.goldMid.opacity(0.35) : .black.opacity(0.14), radius: status == .now ? 16 : 12, y: 8)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var badge: some View {
        switch status {
        case .done:
            Label("Готово", systemImage: "checkmark").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.success.opacity(0.92), in: Capsule())
        case .now:
            Text("Сейчас").font(.caption2.weight(.heavy)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 9).padding(.vertical, 5).background(Lux.goldGradient, in: Capsule())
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
                            Text("\(step.number)").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.ink)
                                .frame(width: 32, height: 32).background(Lux.goldGradient, in: Circle())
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
        .background(Theme.background)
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
                                Text(tag.tr.uppercased()).font(.system(size: 9, weight: .heavy)).tracking(0.6).foregroundStyle(Theme.ink)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Lux.goldGradient, in: Capsule())
                                    .fixedSize()
                            }
                        }
                        Text(item.why.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Haptics.tap()
                if let onWatch { onWatch(item) } else { watch = ShowcaseStart(item: item.id, step: item.step) }
            } label: {
                Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.ink)
                    .frame(width: 36, height: 36).background(Lux.goldGradient, in: Circle())
            }
            .buttonStyle(PremiumPressStyle())
            .accessibilityLabel(String(format: "Посмотреть вживую: %@".tr, item.name.tr))
        }
        .padding(12)
        .panelCard(18)
    }

    private var tariffs: some View {
        NavigationLink { BillingView() } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("ТАРИФЫ И КРЕДИТЫ").font(.caption.weight(.heavy)).tracking(1.3).foregroundStyle(Theme.gold)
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

import SwiftUI
import QuickLook
import Photos

/// Порядок карточек комнат на вкладке «Дизайн» (запоминается).
private enum DesignRoomSort: String, CaseIterable, Identifiable {
    case recent, name, area
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: return "Сначала новые"
        case .name: return "По названию"
        case .area: return "По площади"
        }
    }
    func sorted(_ plans: [FloorPlan]) -> [FloorPlan] {
        switch self {
        case .recent: return plans.sorted { ($0.editedAt ?? $0.createdAt) > ($1.editedAt ?? $1.createdAt) }
        case .name: return plans.sorted { $0.name.tr.localizedStandardCompare($1.name.tr) == .orderedAscending }
        case .area: return plans.sorted { $0.netFloorArea > $1.netFloorArea }
        }
    }
}

struct FloorPlansView: View {
    @EnvironmentObject private var store: AppStore
    @State private var planToDelete: FloorPlan?
    /// «Переименовать» из меню карточки комнаты.
    @State private var planToRename: FloorPlan?
    @State private var roomName = ""
    /// Поиск по комнатам — когда их больше шести.
    @State private var roomQuery = ""
    @AppStorage("design.roomSort") private var roomSortRaw = DesignRoomSort.recent.rawValue

    private var roomSort: DesignRoomSort { DesignRoomSort(rawValue: roomSortRaw) ?? .recent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                mine
                createTiles
                FeatureGuideCard(.design)
                newRoom
                more
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Удалить комнату со всеми дизайнами и чертежами?", isPresented: Binding(get: { planToDelete != nil }, set: { if !$0 { planToDelete = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let plan = planToDelete { withAnimation { store.deletePlan(plan) } }; planToDelete = nil }
            Button("Отмена", role: .cancel) { planToDelete = nil }
        } message: {
            Text("Оплаченное останется в «Профиль → История кредитов → Оплаченные».")
        }
        .alert("Переименовать комнату", isPresented: Binding(get: { planToRename != nil }, set: { if !$0 { planToRename = nil } })) {
            TextField("Название комнаты", text: $roomName)
            Button("Сохранить") { renamePlan() }
            Button("Отмена", role: .cancel) { planToRename = nil }
        }
        .navigationTitle("Студия").helperScreen("Дизайн").featureIntro(.design)
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(item: $store.planToOpen) { id in FloorPlanDetailView(planID: id) }
        .navigationDestination(item: $store.apartmentToOpen) { id in ApartmentView(apartmentID: id) }
    }

    /// Шапка вкладки: крупный заголовок и аватар профиля.
    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Студия").screenTitleStyle()
                Text("Планы, 3D‑студия, стиль и рендеры").captionStyle()
            }
            Spacer(minLength: 8)
            ProfileAvatarButton(size: 44)
        }
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
    }

    /// Верх вкладки: галерея своих комнат и квартир (или «Дом в соснах» — самый лёгкий старт),
    /// под ними — обмеры домов: раньше их было видно только изнутри экрана сканирования дома.
    private var mine: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.floorPlans.isEmpty {
                DesignStudioHero(openDemo: { AssistantBus.shared.openStudio(demo: true, mode: .plan) },
                                 openExample: { openExample() })
            } else {
                myRooms
            }
            // Сам рисует заголовок и строки; пока обмеров домов нет — ничего не показывает.
            HouseScansInline()
        }
    }

    /// Мои квартиры и комнаты — галерея больших карточек, у каждой «Открыть студию».
    private var myRooms: some View {
        let allSingles = store.floorPlans.filter { $0.apartmentID == nil }
        let allApartments = store.apartments
        let total = allSingles.count + allApartments.count
        // Поле поиска — только когда карточек больше шести; скрытое поле ничего не фильтрует.
        let query = total > 6 ? roomQuery.trimmingCharacters(in: .whitespaces) : ""
        let singles = roomSort.sorted(allSingles.filter { roomMatches($0.name, query) })
        let apartments = allApartments.filter { roomMatches($0.name, query) }
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Мои проекты", actionTitle: "Студия") { openLatestStudio() }
            if total > 1 {
                roomTools(search: total > 6)
            }
            if !query.isEmpty && singles.isEmpty && apartments.isEmpty {
                ContentUnavailableView.search(text: query)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                ForEach(Array(apartments.enumerated()), id: \.element.id) { index, apartment in
                    ProjectGalleryCard(title: apartment.name, subtitle: apartmentSubtitle(apartment),
                                       tag: "Квартира целиком", cover: coverURL(apartment.rooms),
                                       openStudio: { AssistantBus.shared.openStudio(apartmentID: apartment.id) }) {
                        ApartmentCanvas(layout: apartment.levels.count > 1 ? ApartmentLayout(apartment, level: apartment.levels[0]) : apartment.layout, compact: true)
                    } link: { label in
                        NavigationLink { ApartmentView(apartmentID: apartment.id) } label: { label }
                    }
                    .contextMenu {
                        Button { AssistantBus.shared.openStudio(apartmentID: apartment.id) } label: { Label("Открыть в студии", systemImage: "cube.transparent") }
                    }
                    .appearStagger(index: index)
                }
                ForEach(Array(singles.enumerated()), id: \.element.id) { index, plan in
                    ProjectGalleryCard(title: plan.name, subtitle: planSubtitle(plan),
                                       tag: plan.source == .lidar ? "Скан лидаром" : "Комната", cover: coverURL([plan]),
                                       openStudio: { AssistantBus.shared.openStudio(planID: plan.id) }) {
                        FloorPlanCanvas(plan: plan, proposal: plan.proposals.last, showDimensions: false, compact: true)
                    } link: { label in
                        NavigationLink { FloorPlanDetailView(planID: plan.id) } label: { label }
                    }
                    .contextMenu {
                        Button { AssistantBus.shared.openStudio(planID: plan.id) } label: { Label("Открыть в студии", systemImage: "cube.transparent") }
                        Button {
                            roomName = plan.name.tr
                            planToRename = plan
                        } label: { Label("Переименовать", systemImage: "pencil") }
                        Button { duplicate(plan) } label: { Label("Дублировать", systemImage: "plus.square.on.square") }
                        Button(role: .destructive) { planToDelete = plan } label: { Label("Удалить комнату", systemImage: "trash") }
                    }
                    .appearStagger(index: apartments.count + index)
                }
            }
            PinesExampleCard { AssistantBus.shared.openStudio(demo: true, mode: .plan) }
        }
    }

    /// Поиск (когда комнат много) и порядок карточек.
    private func roomTools(search: Bool) -> some View {
        HStack(spacing: 10) {
            if search {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField("Поиск комнаты", text: $roomQuery)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                    if !roomQuery.isEmpty {
                        Button { roomQuery = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Очистить")
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .fieldSurface()
            } else {
                Spacer(minLength: 0)
            }
            Menu {
                Picker("Сортировка", selection: $roomSortRaw) {
                    ForEach(DesignRoomSort.allCases) { Text($0.title.tr).tag($0.rawValue) }
                }
            } label: {
                Label(roomSort.title.tr, systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .padding(.horizontal, 12).frame(minHeight: 40)
                    .background(Theme.accentTint, in: Capsule())
            }
            .accessibilityLabel(String(format: "Сортировка: %@".tr, roomSort.title.tr))
        }
    }

    private func roomMatches(_ name: String, _ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return name.localizedCaseInsensitiveContains(query) || name.tr.localizedCaseInsensitiveContains(query)
    }

    private func renamePlan() {
        guard let plan = planToRename else { return }
        planToRename = nil
        let clean = roomName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != plan.name.tr, let index = store.floorPlans.firstIndex(where: { $0.id == plan.id }) else { return }
        store.floorPlans[index].name = clean
        Haptics.success()
    }

    /// Копия комнаты с размерами, проёмами, отделкой и работами — рядом с оригиналом (рендеры остаются у оригинала).
    private func duplicate(_ plan: FloorPlan) {
        withAnimation(.snappy) { _ = store.duplicateRoom(plan.id) }
        Haptics.success()
    }

    private func apartmentSubtitle(_ apartment: Apartment) -> String {
        let area = apartment.rooms.reduce(0) { $0 + $1.netFloorArea }
        return "\(apartment.rooms.count) \(ApartmentView.roomsWord(apartment.rooms.count)) · \(Units.area(area))"
    }

    private func planSubtitle(_ plan: FloorPlan) -> String {
        let area = Units.area(plan.netFloorArea)
        let concepts = plan.proposals.isEmpty ? "Дизайн ещё не создан".tr : String(format: "Концепций: %lld".tr, plan.proposals.count)
        return area + " · " + concepts
    }

    /// Обложка: первый рендер последней концепции, у которой есть презентация.
    private func coverURL(_ plans: [FloorPlan]) -> URL? {
        for plan in plans.reversed() {
            for proposal in plan.proposals.reversed() {
                if let saved = proposal.presentation, let first = saved.pictures.first, let url = store.presentationFile(saved, first.file) { return url }
            }
        }
        return nil
    }

    /// «Студия» у заголовка: последняя квартира или последняя комната.
    private func openLatestStudio() {
        if let latest = store.floorPlans.max(by: { $0.createdAt < $1.createdAt }) {
            if let apartment = latest.apartmentID { AssistantBus.shared.openStudio(apartmentID: apartment) }
            else { AssistantBus.shared.openStudio(planID: latest.id) }
        } else {
            AssistantBus.shared.openStudio(demo: true, mode: .plan)
        }
    }

    /// Быстрый старт: четыре объёмные плитки, как на Главной.
    private var createTiles: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Новый проект")
            LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
                Button { store.showRoomScan = true } label: { createTile("Скан", symbol: "viewfinder", palette: .blue) }
                    .buttonStyle(TiltPressStyle(haptic: true))
                NavigationLink { PlanSketchView() } label: { createTile("Нарисовать", symbol: "pencil.and.ruler", palette: .orange) }
                    .buttonStyle(TiltPressStyle(haptic: true))
                NavigationLink { RoomTemplatesView() } label: { createTile("Шаблон", symbol: "square.grid.2x2.fill", palette: .green) }
                    .buttonStyle(TiltPressStyle(haptic: true))
                NavigationLink { PhotoDesignView() } label: { createTile("По фото", symbol: "photo.fill", palette: .violet) }
                    .buttonStyle(TiltPressStyle(haptic: true))
            }
        }
    }

    private func createTile(_ title: String, symbol: String, palette: IconPalette) -> some View {
        VStack(spacing: 9) {
            GradientIconTile(symbol, palette: palette)
            Text(title.tr)
                .font(.caption.weight(.bold)).tracking(-0.15)
                .multilineTextAlignment(.center).foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 13).padding(.bottom, 11).padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .softCard()
        .tileScope("design")
    }

    /// Все способы взять комнату: шесть способов, у каждого одна строка «что это».
    private var newRoom: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Откуда взять комнату")
            StepsBar(steps: ["Комната", "Дизайн", "3D, прогулка и смета"], current: 0,
                     hint: "выберите, откуда взять комнату: скан, камера, рисунок пальцем, размеры, картинка плана или готовая.")
            VStack(spacing: 0) {
                Button { store.showRoomScan = true } label: {
                    startRow(icon: "cube.transparent", palette: .blue, title: "Сканировать", lead: "За минуту", subtitle: "стены, окна, двери и мебель · iPhone Pro")
                }
                Divider().padding(.leading, 76)
                Button { store.showAR = true } label: {
                    startRow(icon: "point.topleft.down.to.point.bottomright.curvepath", palette: .teal, title: "Обвести камерой", lead: "Любой iPhone", subtitle: "отметьте углы пола")
                }
                Divider().padding(.leading, 76)
                NavigationLink { PlanSketchView() } label: {
                    startRow(icon: "scribble.variable", palette: .pink, title: "Нарисовать пальцем", lead: "Как на бумаге", subtitle: "комната, квартира или дом — стены выпрямятся, размеры впишете")
                }
                Divider().padding(.leading, 76)
                NavigationLink { ManualRoomView() } label: {
                    startRow(icon: "square.dashed", palette: .orange, title: "Ввести размеры", lead: "3 числа", subtitle: "ширина, длина и высота потолка")
                }
                Divider().padding(.leading, 76)
                NavigationLink { PlanFromImageView() } label: {
                    startRow(icon: "doc.viewfinder", palette: .violet, title: "По картинке плана", lead: "ИИ", subtitle: "прочитает комнаты с фото или скриншота плана")
                }
                Divider().padding(.leading, 76)
                NavigationLink { RoomTemplatesView() } label: {
                    startRow(icon: "square.grid.2x2.fill", palette: .green, title: "Готовая комната", lead: "16 планировок", subtitle: "с мебелью и отделкой")
                }
            }
            .buttonStyle(TiltPressStyle(scale: 0.98, maxTilt: 2))
            .softCard()
            .tileScope("design")
        }
    }

    private func startRow(icon: String, palette: IconPalette, title: String, lead: String, subtitle: String) -> some View {
        HStack(spacing: 14) {
            GradientIconTile(icon, palette: palette, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                TileCaption(subtitle, lead: lead, tint: palette.ink, style: .row)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    /// Ещё в дизайне: фото, дом, фасад, свои материалы, примерка, идеи.
    private var more: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Другие инструменты")
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                NavigationLink { PhotoDesignView() } label: {
                    DesignTile(icon: "camera.aperture", title: "Дизайн по фото", subtitle: "комната в новом стиле за минуту", badge: "ИИ", palette: .violet, lead: "1 фото")
                }
                Button { store.showHouseScan = true } label: {
                    DesignTile(icon: "house.lodge.fill", title: "Макет дома снаружи", subtitle: "стены, окна, крыша и площади", badge: "НОВОЕ", palette: .blue, lead: "Обход")
                }
                NavigationLink { AIVisionStudioView(initialStyle: .object) } label: {
                    DesignTile(icon: "house.and.flag.fill", title: "Фасад и участок", subtitle: "дом, крыша и забор в новом виде", badge: nil, palette: .green, lead: "Снаружи")
                }
                NavigationLink { UserMaterialsView() } label: {
                    DesignTile(icon: "photo.on.rectangle.angled", title: "Мои материалы", subtitle: "своя плитка, обои и ламинат", badge: nil, palette: .amber, lead: "По фото")
                }
            }
            .buttonStyle(TiltPressStyle(scale: 0.97, maxTilt: 5))
            .tileScope("design")
            NavigationLink { FinishTryOnView() } label: { FinishTryOnPromo() }
                .accessibilityLabel("Примерка отделки: краска, пол и потолок на фото вашей комнаты")
            NavigationLink { IdeasGalleryView() } label: { SecondaryActionLabel(title: "Галерея идей: примеры и стили", icon: "sparkles.rectangle.stack") }
                .buttonStyle(PremiumPressStyle())
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    /// Готовый проект для старта: пример с дизайном — копия, её можно менять как свою.
    private func openExample() {
        let demo = DemoContent.villa()
        let id = UUID()
        let start = Date()
        let rooms = demo.rooms.enumerated().map { index, plan -> FloorPlan in
            var copy = plan
            copy.id = UUID()
            copy.apartmentID = id
            copy.apartmentName = "Пример: Дом в соснах".tr
            copy.createdAt = start.addingTimeInterval(Double(index) * 0.001)
            copy.proposals = plan.proposals.map { proposal in var p = proposal; p.id = UUID(); return p }
            return copy
        }
        store.floorPlans.append(contentsOf: rooms)
        store.track("example_opened")
        Haptics.success()
        store.apartmentToOpen = id
    }
}

/// Карточка проекта в галерее «Дизайна»: большая обложка (рендер или план), название, цифры и «Открыть студию».
private struct ProjectGalleryCard<PreviewContent: View, Destination: View>: View {
    let title: String
    let subtitle: String
    let tag: String
    let cover: URL?
    let openStudio: () -> Void
    @ViewBuilder let preview: () -> PreviewContent
    let link: (AnyView) -> Destination
    @State private var image: UIImage?

    init(title: String, subtitle: String, tag: String, cover: URL?, openStudio: @escaping () -> Void,
         @ViewBuilder preview: @escaping () -> PreviewContent, link: @escaping (AnyView) -> Destination) {
        self.title = title
        self.subtitle = subtitle
        self.tag = tag
        self.cover = cover
        self.openStudio = openStudio
        self.preview = preview
        self.link = link
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            link(AnyView(card))
                .buttonStyle(PremiumCardPressStyle())
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(subtitle).font(.caption).foregroundStyle(Theme.muted).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 6)
                Button { Haptics.tap(); openStudio() } label: {
                    // Короткая подпись целиком, без «Открыть студ…»: название проекта уступает место кнопке.
                    Label("В студию", systemImage: "cube.transparent")
                        .font(.footnote.weight(.bold)).lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Theme.accentGradient, in: Capsule())
                        .shadow(color: Theme.accent.opacity(0.3), radius: 8, y: 4)
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .softCard(radius: Theme.Radius.card)
        .task(id: cover) {
            guard let cover else { image = nil; return }
            let loaded = UIImage(contentsOfFile: cover.path)?.preparingThumbnail(of: CGSize(width: 900, height: 600))
            withAnimation(.easeOut(duration: 0.3)) { image = loaded }
        }
    }

    private var card: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(colors: [Color(red: 0.984, green: 0.984, blue: 0.988), Theme.panelRaised], startPoint: .top, endPoint: .bottom)
                        preview().padding(18)
                    }
                }
            }
            .frame(maxWidth: .infinity).frame(height: 210).clipped()
            Text(tag.tr).font(.caption.weight(.bold)).foregroundStyle(image == nil ? Theme.ink : .white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .glassSurface(in: Capsule(), tone: image == nil ? .light : .photo)
                .padding(12)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.card, bottomLeadingRadius: 0, bottomTrailingRadius: 0,
                                          topTrailingRadius: Theme.Radius.card, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Пример «Дом в соснах» — студия на готовом проекте (бесплатно), крупной картинкой.
private struct PinesExampleCard: View {
    let open: () -> Void

    var body: some View {
        Button { Haptics.tap(); open() } label: {
            ZStack(alignment: .bottomLeading) {
                Image("DemoPinesHero").resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 170).clipped()
                LinearGradient(colors: [.clear, Theme.heroShade], startPoint: .top, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        HeroTag(title: "Пример")
                        Text("Дом в соснах").font(.title3.weight(.heavy)).tracking(-0.5).foregroundStyle(.white)
                        Text("Студия 2D и 3D на готовом проекте").font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.Day.ink)
                        .frame(width: 38, height: 38).background(.white, in: Circle())
                }
                .padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 12, y: 8)
        }
        .buttonStyle(PremiumCardPressStyle())
        .accessibilityLabel("Дом в соснах — студия на примере")
    }
}

/// Верх вкладки «Дизайн» для новичка: реалистичный «Дом в соснах» и два входа — студия и пример с дизайном.
struct DesignStudioHero: View {
    var openDemo: () -> Void = { AssistantBus.shared.openStudio(demo: true, mode: .plan) }
    var openExample: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HeroImageCard(image: WowAssets.clear, title: "Любое помещение — в новом стиле",
                          subtitle: "Скан → обмеры → стиль → фотореалистичный рендер по точной геометрии и PDF.",
                          tag: "Дом в соснах", height: 360) {
                HeroButton("Студия на примере", icon: "cube.transparent", primary: true, minScale: 0.66) { openDemo() }
                if let openExample {
                    HeroButton("Пример с дизайном", icon: "sparkles", minScale: 0.66) { openExample() }
                }
            }
            .background {
                PinesShowcaseCarousel(captionPadding: EdgeInsets(top: 54, leading: 14, bottom: 0, trailing: 14))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            }
        }
    }
}

struct DesignStartCard: View {
    let icon: String
    let eyebrow: String
    let title: String
    let subtitle: String
    let accent: Color
    var prominent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 44, height: 44).background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(accent)
            }
            Text(eyebrow.tr).font(.caption2.weight(.bold)).tracking(1.1).foregroundStyle(accent)
            Text(title.tr).font(prominent ? .title3.bold() : .headline).foregroundStyle(Theme.ink).lineLimit(2)
            Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: prominent ? 0 : 196, alignment: .topLeading)
        .background(
            LinearGradient(colors: [accent.opacity(prominent ? 0.20 : 0.12), Theme.panel], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(accent.opacity(0.25), lineWidth: 1))
    }
}

/// How the room work goes, in one glance.
struct DesignStepsStrip: View {
    private let steps: [(String, String, String)] = [
        ("cube.transparent", "Скан", "Стены, окна, двери"),
        ("ruler", "Обмер", "Площади, плинтус, откосы"),
        ("paintpalette", "Дизайн", "Стиль и правки текстом"),
        ("photo.on.rectangle.angled", "Результат", "Рендеры и PDF"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("КАК ЭТО РАБОТАЕТ").font(.caption.weight(.bold)).tracking(1.3).foregroundStyle(Theme.muted)
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    VStack(spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            GradientIconTile(step.0, palette: IconPalette.cycle(index), size: 42)
                            Text("\(index + 1)").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.onAccent)
                                .frame(width: 15, height: 15).background(Theme.accent, in: Circle()).offset(x: 3, y: -3)
                        }
                        Text(step.1).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(step.2).font(.system(size: 10)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .softCard()
    }
}

struct FloorPlanRow: View {
    let plan: FloorPlan

    /// Сколько из трёх шагов комнаты пройдено: обмер есть всегда, дальше — дизайн и рендер.
    private var stepsDone: Int {
        if plan.proposals.isEmpty { return 1 }
        let rendered: Bool = plan.proposals.contains { $0.presentation != nil }
        return rendered ? 3 : 2
    }

    var body: some View {
        HStack(spacing: 14) {
            FloorPlanCanvas(plan: plan, proposal: plan.proposals.last, showDimensions: false, compact: true)
                .frame(width: 92, height: 72).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(plan.name.tr).font(.headline).foregroundStyle(Theme.ink)
                Text("\(CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)) м² · \(plan.source == .lidar ? "скан".tr : "по камере".tr)").font(.caption).foregroundStyle(Theme.muted)
                Text(plan.proposals.isEmpty ? "Дизайн ещё не создан" : "Концепций: \(plan.proposals.count)").font(.caption.weight(.semibold)).foregroundStyle(plan.proposals.isEmpty ? Theme.muted : Theme.accent)
                // Мини‑прогресс: обмер → дизайн → результат.
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule().fill(index < stepsDone ? Theme.accent : Theme.panelRaised).frame(width: 18, height: 4)
                    }
                }
                .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
        }
        .padding(12)
        .softCard(radius: Theme.Radius.card)
    }
}

// MARK: - Plan detail with AI design

/// Плитка раздела на вкладке «Дизайн»: значок, название и что получите — крупно, чтобы не путаться.
struct DesignTile: View {
    let icon: String
    let title: String
    let subtitle: String
    let badge: String?
    var palette: IconPalette = .green
    /// Цветное «ведущее» слово описания: «1 фото · комната в новом стиле».
    var lead: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                GradientIconTile(icon, palette: palette, size: 48)
                    .tileFeatured(badge == "НОВОЕ")
                Spacer()
                if let badge {
                    TileBadge(badge, size: 10)
                }
            }
            Text(title.tr).font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.85)
            TileCaption(subtitle, lead: lead, tint: palette.ink, style: .card, lines: 3)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 164, alignment: .topLeading)
        .softCard()
    }
}

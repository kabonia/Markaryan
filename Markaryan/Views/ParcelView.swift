import SwiftUI

// MARK: - «Участок»: можно ли строить, где поставить дом, сколько нужно забора
//
// Сверху — ответ словами, под ним чертёж: дом и постройки двигают пальцем, за ручку вертят, у границы говорят, что за ней.
// Границы берут тремя способами: карта (ParcelMapView), стороны рулеткой (ParcelSidesView), выписка (ParcelExtractView).
// Правила и слова — Core/Parcel*.swift, файл объекта — ParcelStore. Главная кнопка внизу всегда одна — следующий шаг.

enum ParcelStep: Identifiable, Equatable {
    case sides, extract, facts, send
    /// Новая постройка.
    case add(SiteBuilding.Kind)
    case building(UUID)

    var id: String {
        switch self {
        case .sides: return "sides"
        case .extract: return "extract"
        case .facts: return "facts"
        case .send: return "send"
        case .add(let kind): return "add-" + kind.rawValue
        case .building(let id): return id.uuidString
        }
    }
}

/// Карта — во весь экран: отметить углы или поставить готовую форму.
enum ParcelCover: String, Identifiable {
    case corners, place
    var id: String { rawValue }
}

struct ParcelView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var openPlace
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var reading = ParcelReading.shared
    /// Страницей (PlaceScreen): стек уже есть; листом — свой.
    var embedded = false
    /// Для снимков экрана: ничего не сохраняет.
    var demo: ParcelDemo?

    @State private var parcel: CadastralParcel?
    /// Объект, чей это участок.
    @State private var object: UUID?
    @State private var selected: UUID?
    /// Поместится ли дом на участке хоть где‑нибудь; nil — ещё считаем.
    @State private var room: Bool?
    @State private var step: ParcelStep?
    @State private var cover: ParcelCover?
    @State private var fenceShown = false
    @State private var placing = false
    /// Искали место для этой постройки и не нашли.
    @State private var noPlace: UUID?
    @State private var asksDelete = false

    private let words = ParcelWords.app

    private var plan: ParcelPlan? { parcel?.layout }
    private var house: ParcelBuilding? { plan?.buildings.first { $0.kind == .house } }
    private var readingState: ParcelReading.State? { object.flatMap { reading.states[$0] } }

    var body: some View {
        SheetStack(on: !embedded) {
            page
                .toolbar(.hidden, for: .navigationBar)
                .hidesFloatingTabBar()
                .navigationDestination(isPresented: $fenceShown) { PlaceView(.metalEstimate) }
        }
        .sheet(item: $step) { sheet($0) }
        .fullScreenCover(item: $cover) { map($0) }
        .confirmationDialog("Удалить участок?", isPresented: $asksDelete, titleVisibility: .visible) {
            Button("Удалить участок", role: .destructive) { deleteParcel() }
            Button("Оставить", role: .cancel) {}
        } message: {
            Text("Границы, постройки и данные выписки этого объекта. Сразу после удаления можно нажать «Отменить».")
        }
        .onAppear(perform: appear)
        .onDisappear { if let object, demo == nil { reading.watch(object, false) } }
        .onReceive(NotificationCenter.default.publisher(for: ParcelStore.changed)) { note in
            guard demo == nil, let object, note.object as? UUID == object else { return }
            let fresh = ParcelStore.load(object)
            if fresh != parcel { withAnimation(.snappy) { parcel = fresh } }
        }
        .task(id: question) { await measureRoom() }
        .helperScreen("Участок", details: details)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                readingCard
                if let parcel, let plan { ready(parcel, plan) } else { start }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .maketHeader {
            header
        }
        .screenBackground()
        .maketPinned { mainButton }
    }

    // MARK: Шапка

    private var header: some View {
        MaketTopBar(title: "Участок".tr, subtitle: subtitle, back: { dismiss() }) {
            if plan != nil {
                Button { step = .send } label: { Label("Отправить план", systemImage: "square.and.arrow.up") }
            }
            Button { step = .facts } label: { Label("Данные из выписки", systemImage: "doc.text") }
            if parcel != nil {
                Divider()
                Button(role: .destructive) { asksDelete = true } label: { Label("Удалить участок", systemImage: "trash") }
            }
        }
    }

    private var subtitle: String {
        if let number = parcel?.number { return number }
        return parcel?.address ?? ""
    }

    // MARK: Чтение выписки

    @ViewBuilder private var readingCard: some View {
        switch readingState {
        case .reading(let since):
            AIWaitCard(.parcel, startedAt: since)
        case .ready:
            notice("checkmark.circle.fill", "Выписка прочитана", "Проверьте цифры — и они лягут в участок.", ink: Theme.success, button: "Проверить") { step = .extract }
        case .failed(let failure):
            notice("exclamationmark.triangle.fill", "Выписка не прочиталась", failure.text, ink: Theme.danger, button: "Что делать") { step = .extract }
        case nil:
            EmptyView()
        }
    }

    private func notice(_ symbol: String, _ title: String, _ text: String, ink: Color, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.title2.weight(.semibold)).foregroundStyle(ink).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(text.tr).captionStyle()
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            MaketButton(title: button, icon: nil, primary: false, fill: true, action: action)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    // MARK: Границ ещё нет

    @ViewBuilder private var start: some View {
        startHead
        SectionHeader("Где взять границы?")
        MaketActionGroup {
            MaketActionRow(symbol: "map", title: "Отметить на карте", detail: "подведите прицел к каждому углу", value: "бесплатно", separator: true, clip: "facadesite") { cover = .corners }
            MaketActionRow(symbol: "ruler", title: "Вписать стороны", detail: "если измерили рулеткой", value: "бесплатно", separator: true, clip: "ruler") { step = .sides }
            MaketActionRow(symbol: "doc.text", title: "Взять из выписки", detail: "PDF с Госуслуг или фото бумаги", clip: "docs") { step = .extract }
        }
        if let parcel { lawCard(parcel) } else {
            MaketActionGroup {
                MaketActionRow(symbol: "checkmark.seal", title: "Можно ли строить дом?", detail: "ответим по категории земли и виду использования") { step = .facts }
            }
        }
        FeatureGuideCard(.parcel)
    }

    private var startHead: some View {
        let head = parcel.map { words.headline($0, room: nil) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: head?.text ?? "Дом, забор и отступы".tr)
                .maketFont(25, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.onHero)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: head?.note ?? "Отметьте границы — скажем, где поставить дом и сколько нужно забора.".tr)
                .font(.subheadline).foregroundStyle(Theme.onHeroMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .maketHero()
    }

    // MARK: Участок есть

    @ViewBuilder private func ready(_ parcel: CadastralParcel, _ plan: ParcelPlan) -> some View {
        hero(parcel, plan)
        drawing(plan)
        buildings(plan)
        fence(plan)
        borders(parcel, plan)
        lawCard(parcel)
        Text("Расстояния — по СП 53.13330 и СП 42.13330. В местных правилах застройки могут быть другие: уточните в администрации. Чертёж не заменяет межевание.")
            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func hero(_ parcel: CadastralParcel, _ plan: ParcelPlan) -> some View {
        let head = words.headline(parcel, room: room)
        let symbol = [ParcelWords.Headline.Mood.good: "checkmark.circle.fill", .bad: "exclamationmark.triangle.fill"][head.mood]
        let ink = head.mood == .bad ? Theme.sceneDanger : Theme.sceneAccent
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                if let symbol { Image(systemName: symbol).font(.title2.weight(.semibold)).foregroundStyle(ink).padding(.top, 2).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: head.text).maketFont(25, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.onHero)
                        .accessibilityAddTraits(.isHeader)
                    if !head.note.isEmpty { Text(verbatim: head.note).font(.subheadline).foregroundStyle(Theme.onHeroMuted) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            heroNumbers(plan)
        }
        .maketHero()
    }

    private func heroNumbers(_ plan: ParcelPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !plan.buildings.isEmpty {
                let limit = plan.maxCoverage ?? ParcelRules.usualCoverage
                MaketRuler(progress: limit > 0 ? plan.coverage / limit : 1, over: plan.coverage > limit)
                    .accessibilityHidden(true)
                heroLine(words.coverage(plan))
            }
            heroLine(words.text("Участок %@", words.area(plan.area)) + " · " + words.fence(plan))
        }
    }

    private func heroLine(_ text: String) -> some View {
        Text(verbatim: text).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.onHero).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Чертёж

    private func drawing(_ plan: ParcelPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ParcelCanvas(plan: plan, selected: $selected, commit: replace, setSide: { index, kind in change { $0.setSide(index, kind) } })
                .frame(height: canvasHeight(plan))
                .overlay(alignment: .topTrailing) { if plan.anchor != nil { ParcelNorth().padding(2) } }
                .overlay { if placing { ProgressView().padding(14).background(Theme.panel, in: MaketPlate()) } }
            if let building = plan.buildings.first(where: { $0.id == selected }) {
                selectedBar(building, plan)
            } else {
                Text(plan.buildings.isEmpty ? "Коснитесь границы и скажите, что за ней: сосед, улица или проезд."
                     : "Двигайте постройку пальцем. Коснитесь её, чтобы повернуть. Коснитесь границы — что за ней: сосед, улица или проезд.")
                    .captionStyle().fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12).softCard()
    }

    /// Вытянутому участку — выше, широкому — ниже: чертёж занимает карточку, а не висит в пустоте.
    private func canvasHeight(_ plan: ParcelPlan) -> CGFloat {
        let xs = plan.corners.map(\.x), ys = plan.corners.map(\.y)
        let wide = max(1, (xs.max() ?? 1) - (xs.min() ?? 0)), tall = max(1, (ys.max() ?? 1) - (ys.min() ?? 0))
        return min(460, max(280, 92 + 250 * tall / wide))
    }

    private func selectedBar(_ building: ParcelBuilding, _ plan: ParcelPlan) -> some View {
        let status = words.status(building, in: plan)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: words.name(building)).font(.cardTitle).foregroundStyle(Theme.ink)
                Text(verbatim: status.text).font(.subheadline.weight(status.ok ? .regular : .semibold)).foregroundStyle(status.ok ? Theme.muted : Theme.danger)
                if noPlace == building.id {
                    Text("Свободного места по нормам для этой постройки нет.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                tool("Размеры", "arrow.left.and.right") { step = .building(building.id) }
                tool("Повернуть", "rotate.right") { turn(building, plan) }
                tool("Найти место", "sparkle.magnifyingglass") { find(building, plan) }
                tool("Убрать", "trash", danger: true) { remove(building) }
            }
        }
    }

    private func tool(_ title: String, _ symbol: String, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.headline.weight(.semibold)).accessibilityHidden(true)
                Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(danger ? Theme.danger : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 56)
            .quietPlate()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    // MARK: Постройки

    @ViewBuilder private func buildings(_ plan: ParcelPlan) -> some View {
        SectionHeader("Постройки")
        if !plan.buildings.isEmpty {
            MaketActionGroup {
                ForEach(plan.buildings) { building in
                    let status = words.status(building, in: plan)
                    MaketActionRow(symbol: building.kind.symbol, title: words.name(building), detail: status.text, value: status.ok ? nil : "Близко", valueKind: .danger,
                                   separator: building.id != plan.buildings.last?.id) { withAnimation(.snappy) { selected = building.id }; step = .building(building.id) }
                }
            }
        }
        clashes(plan)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SiteBuilding.Kind.allCases, id: \.self) { kind in
                    GlassChip(kind.title, icon: "plus") { step = .add(kind) }
                        .accessibilityLabel(Text(verbatim: words.text("Поставить: %@", kind.title)))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    @ViewBuilder private func clashes(_ plan: ParcelPlan) -> some View {
        let list = ParcelRules.clashes(plan)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(list.indices, id: \.self) { index in
                    Label { Text(verbatim: words.clash(list[index])).foregroundStyle(Theme.ink) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                        .font(.subheadline.weight(.semibold))
                }
                Text(verbatim: "Это совет, а не запрет.".tr + " " + ParcelRules.betweenNorm).font(.footnote).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    // MARK: Забор и границы

    private func fence(_ plan: ParcelPlan) -> some View {
        MaketActionGroup {
            MaketActionRow(symbol: "rectangle.split.3x1", title: words.fence(plan), detail: plan.perimeter > 200 ? "посчитать цену — за раз до 200 м" : "посчитать столбы, листы и цену", clip: "metal") { countFence(plan) }
        }
    }

    @ViewBuilder private func borders(_ parcel: CadastralParcel, _ plan: ParcelPlan) -> some View {
        SectionHeader("Границы")
        if plan.rough {
            line("Форма примерная: впишите диагональ или отметьте прямой угол.", ok: false)
        }
        if let areas = words.areas(plan, document: parcel.areaDocument) { line(areas.text, ok: areas.ok) }
        MaketActionGroup {
            if plan.anchor == nil {
                MaketActionRow(symbol: "map", title: "Поставить на карту", detail: "станет видно, где север и что вокруг", separator: true, clip: "facadesite") { cover = .place }
            } else {
                MaketActionRow(symbol: "map", title: "Поправить на карте", detail: "подвинуть, добавить или убрать угол", separator: true, clip: "facadesite") { cover = .corners }
            }
            MaketActionRow(symbol: "ruler", title: plan.way == .sides ? "Изменить стороны" : "Вписать стороны", detail: sidesNote(plan), separator: true, clip: "ruler") { step = .sides }
            MaketActionRow(symbol: "doc.text", title: "Взять из выписки", detail: "PDF с Госуслуг или фото бумаги", clip: "docs") { step = .extract }
        }
    }

    private func sidesNote(_ plan: ParcelPlan) -> String {
        plan.sideLengths.prefix(6).map { ParcelWords.metres($0) }.joined(separator: " · ") + (plan.corners.count > 6 ? "…" : "")
    }

    private func line(_ text: String, ok: Bool) -> some View {
        Label { Text(text.tr).foregroundStyle(Theme.ink) } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok ? Theme.success : Theme.warning)
        }
        .font(.subheadline.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    // MARK: Можно ли строить

    private func lawCard(_ parcel: CadastralParcel) -> some View {
        let verdict = ParcelRules.verdict(category: parcel.category, use: parcel.permittedUse)
        let look = Self.look(verdict.answer)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: look.0).font(.title2.weight(.semibold)).foregroundStyle(look.1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: verdict.title.render(words.tr)).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(verbatim: verdict.detail.render(words.tr)).captionStyle()
                    if let norm = verdict.norm { Text(verbatim: norm).font(.footnote).foregroundStyle(Theme.muted) }
                }
            }
            ForEach(facts(parcel), id: \.0) { fact in
                VStack(alignment: .leading, spacing: 1) {
                    Text(fact.0.tr).font(.footnote).foregroundStyle(Theme.muted)
                    Text(verbatim: fact.1).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                }
                .accessibilityElement(children: .combine)
            }
            MaketButton(title: verdict.answer == .ask ? "Выбрать" : "Изменить данные", icon: nil, primary: false, fill: true) { step = .facts }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private static func look(_ answer: ParcelVerdict.Answer) -> (String, Color) {
        switch answer {
        case .ask: return ("questionmark.circle.fill", Theme.muted)
        case .yes: return ("checkmark.circle.fill", Theme.success)
        case .maybe: return ("exclamationmark.triangle.fill", Theme.warning)
        case .no: return ("xmark.octagon.fill", Theme.danger)
        }
    }

    private func facts(_ parcel: CadastralParcel) -> [(String, String)] {
        var list: [(String, String)] = []
        if let category = parcel.category, !category.isEmpty { list.append(("Категория земли", category.tr)) }
        if let use = parcel.permittedUse, !use.isEmpty { list.append(("Вид использования", use.tr)) }
        if let area = parcel.areaDocument { list.append(("Площадь по выписке", words.area(area))) }
        if let address = parcel.address, !address.isEmpty { list.append(("Адрес", address)) }
        return list
    }

    // MARK: Главная кнопка

    @ViewBuilder private var mainButton: some View {
        if let plan {
            if let house, room == true, !ParcelRules.fits(house, in: plan) {
                PrimaryButton(title: "Найти место для дома", icon: "sparkle.magnifyingglass") { find(house, plan) }.disabled(placing)
            } else if house == nil {
                PrimaryButton(title: "Поставить дом", icon: "house.fill") { step = .add(.house) }.disabled(placing)
            } else {
                PrimaryButton(title: "Отправить план", icon: "square.and.arrow.up") { step = .send }
            }
        } else {
            PrimaryButton(title: "Отметить на карте", icon: "map.fill") { cover = .corners }
        }
    }

    // MARK: Окна

    @ViewBuilder private func sheet(_ step: ParcelStep) -> some View {
        switch step {
        case .sides:
            ParcelSidesView(entered: plan?.entered, plan: plan, document: parcel?.areaDocument) { take($0) }
        case .extract:
            ParcelExtractView(object: object ?? AppStore.looseWorkID) { found in
                change(whole: { found.fill(&$0) })
                if found.outlineIsMissing, plan?.anchor == nil { offerMap() }
            }
        case .facts:
            ParcelFactsView(parcel: parcel ?? CadastralParcel()) { edited in change(whole: { $0 = edited }) }
        case .send:
            if let parcel { ParcelSendView(parcel: parcel, headline: words.headline(parcel, room: room), title: objectTitle) }
        case .add(let kind):
            ParcelBuildingSheet(building: ParcelBuilding(kind), plan: plan, ready: kind == .house && demo == nil ? ParcelHouse.known(store, parcel: parcel) : [], isNew: true,
                                done: add, remove: nil)
        case .building(let id):
            if let plan, let building = plan.buildings.first(where: { $0.id == id }) {
                ParcelBuildingSheet(building: building, plan: plan, ready: building.kind == .house && demo == nil ? ParcelHouse.known(store, parcel: parcel) : [], isNew: false,
                                    done: resize, remove: { remove(building) })
            }
        }
    }

    private func map(_ cover: ParcelCover) -> some View {
        var mode = ParcelMapView.Mode.corners(parcel?.outline ?? [])
        if cover == .place, let plan { mode = .place(plan) }
        return ParcelMapView(mode: mode, document: parcel?.areaDocument, address: address, region: region, done: take)
    }

    private var objectTitle: String { store.passport.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var address: String {
        if let own = parcel?.address, !own.isEmpty { return own }
        return store.passport.address
    }

    private var region: GeoPoint? {
        if let lat = store.passport.latitude, let lon = store.passport.longitude { return GeoPoint(lat: lat, lon: lon) }
        if let lat = store.userRegion?.latitude, let lon = store.userRegion?.longitude { return GeoPoint(lat: lat, lon: lon) }
        return nil
    }

    // MARK: Правки

    private func appear() {
        if let demo {
            object = demo.object
            parcel = demo.parcel
            selected = demo.selected
            step = demo.step
            cover = demo.cover
            if let state = demo.reading { reading.show(state, for: demo.object) }
            return
        }
        if object == nil {
            let current = store.activeProjectID ?? AppStore.looseWorkID
            object = current
            parcel = ParcelStore.load(current)
            reading.open(current)
        }
        if let object { reading.watch(object, true) }
    }

    private func change(_ edit: @escaping (inout ParcelPlan) -> Void) { change(whole: { $0.edit(edit) }) }

    private func change(whole edit: (inout CadastralParcel) -> Void) {
        noPlace = nil
        var next = parcel ?? CadastralParcel()
        edit(&next)
        next.editedAt = Date()
        withAnimation(.snappy) { parcel = next }
        guard demo == nil, let object else { return }
        if !ParcelStore.save(next, object: object) {
            Haptics.warning()
            store.storageError = "Участок не сохранился: на iPhone мало места. Освободите место и повторите.".tr
        }
    }

    /// Новые границы: постройки остаются на своих местах.
    private func take(_ new: ParcelPlan) {
        selected = nil
        change(whole: { parcel in
            // Поставили на карту ту же форму — она уже повёрнута вместе с постройками.
            let same = new.buildings.map(\.id) == (parcel.layout?.buildings ?? []).map(\.id) && !new.buildings.isEmpty
            parcel.setPlan(same ? new : ParcelShape.replaced(parcel.layout, by: new))
        })
        Haptics.success()
    }

    private func replace(_ building: ParcelBuilding) {
        change { plan in
            guard let index = plan.buildings.firstIndex(where: { $0.id == building.id }) else { return }
            plan.buildings[index] = building
        }
    }

    private func resize(_ building: ParcelBuilding) {
        replace(building)
        selected = building.id
    }

    /// Новая постройка — сразу на свободное место; места нет — посередине, и сверху написано почему.
    private func add(_ building: ParcelBuilding) {
        guard let plan else { return }
        // Снятый дом уже стоит на своём месте: его привязали к карте при съёмке.
        if building.shape != nil, GeoMath.contains(building.center, plan.polygon), plan.anchor != nil { return put(building) }
        placing = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { ParcelShape.place(building, in: plan) }.value
            placing = false
            var placed = found ?? building
            if found == nil { placed.center = GeoMath.middle(plan.polygon) }
            put(placed)
        }
    }

    private func put(_ building: ParcelBuilding) {
        change { $0.buildings.append(building) }
        withAnimation(.snappy) { selected = building.id }
        Haptics.success()
    }

    private func find(_ building: ParcelBuilding, _ plan: ParcelPlan) {
        guard !placing else { return }
        placing = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { ParcelShape.place(building, in: plan) }.value
            placing = false
            guard let found else {
                Haptics.warning()
                withAnimation(.snappy) { noPlace = building.id }
                return
            }
            replace(found)
            withAnimation(.snappy) { selected = building.id }
            Haptics.success()
        }
    }

    private func turn(_ building: ParcelBuilding, _ plan: ParcelPlan) {
        var turned = building
        turned.angle = ParcelShape.normal(building.angle + 90)
        replace(turned)
    }

    private func remove(_ building: ParcelBuilding) {
        step = nil
        selected = nil
        change { $0.buildings.removeAll { $0.id == building.id } }
        UndoCenter.shared.deleted(words.text("Убрали: %@", words.name(building))) {
            guard let object, demo == nil else { return }
            ParcelStore.edit(object) { plan in
                if !plan.buildings.contains(where: { $0.id == building.id }) { plan.buildings.append(building) }
            }
        }
    }

    private func deleteParcel() {
        guard let object, let old = parcel else { return }
        selected = nil
        withAnimation(.snappy) { parcel = nil }
        guard demo == nil else { return }
        ParcelStore.hide(object)
        UndoCenter.shared.deleted("Участок удалён".tr, gone: { if ParcelStore.load(object) == nil { ParcelReading.shared.finish(object) } }) {
            // Уже успели завести новый — старый его не затирает.
            guard ParcelStore.load(object) == nil else { return }
            ParcelStore.save(old, object: object)
        }
    }

    /// Выписка с местной системой координат дала форму, а место на карте ставит человек.
    private func offerMap() {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if step == nil { cover = .place }
        }
    }

    /// Смета забора — тот же расчёт, что в «Деньгах»: длина уже вписана.
    private func countFence(_ plan: ParcelPlan) {
        ParcelHouse.prepareFence(length: plan.perimeter)
        // Листом (перед съёмкой дома) место открылось бы под ним — там идём дальше внутри листа.
        if embedded { openPlace(.metalEstimate) } else { fenceShown = true }
    }

    // MARK: Поместится ли дом

    private struct Question: Equatable {
        var plan: ParcelPlan
        var house: ParcelBuilding
    }

    private var question: Question? {
        guard let plan, let house, !ParcelRules.fits(house, in: plan) else { return nil }
        return Question(plan: plan, house: house)
    }

    private func measureRoom() async {
        guard let question else { room = nil; return }
        let answer = await Task.detached(priority: .userInitiated) { ParcelShape.canPlace(question.house, in: question.plan) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.snappy) { room = answer }
    }

    // MARK: Для Ники

    private var details: String {
        guard let parcel else { return "Участок ещё не заведён: нужны границы — карта, стороны или выписка." }
        let head = words.headline(parcel, room: room)
        var lines = [head.text, head.note]
        if let plan {
            lines.append(words.coverage(plan) + ". " + words.fence(plan) + ".")
            for building in plan.buildings { lines.append(words.name(building) + ": " + words.status(building, in: plan).text) }
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

extension SiteBuilding.Kind {
    var symbol: String {
        switch self {
        case .house: return "house.fill"
        case .bathhouse: return "drop.fill"
        case .garage: return "car.fill"
        case .outbuilding: return "shippingbox.fill"
        case .greenhouse: return "leaf.fill"
        case .animals: return "bird.fill"
        case .toilet: return "toilet.fill"
        case .septic: return "arrow.down.to.line"
        case .well: return "circle.circle"
        }
    }
}

extension URL: Identifiable { public var id: String { absoluteString } }

/// Строка проверки — на странице дома снаружи.
struct FindingRow: View {
    let finding: ParcelFinding

    private var icon: (String, Color) {
        switch finding.level {
        case .ok: return ("checkmark.circle.fill", Theme.success)
        case .warning: return ("exclamationmark.triangle.fill", Theme.warning)
        case .problem: return ("xmark.octagon.fill", Theme.danger)
        case .info: return ("info.circle.fill", Theme.sky)
        }
    }

    var body: some View {
        let tr: (String) -> String = { $0.tr }
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon.0).font(.title3.weight(.semibold)).foregroundStyle(icon.1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: finding.titleText.render(tr)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: finding.detailText.render(tr)).font(.footnote).foregroundStyle(Theme.muted)
                if let norm = finding.norm { Text(verbatim: norm).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .accessibilityElement(children: .combine)
    }
}

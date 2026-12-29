import SwiftUI

// MARK: - «Участок»: можно ли строить, где поставить дом, сколько нужно забора
//
// Границы есть — участок в объёме (ParcelStage): постройки двигают пальцем, смотрят тень в любой час и где больше солнца; ответ
// словами — на плашке снизу. «Все отступы» и «Границы участка» — страницы в ParcelPages: там же чертёж, где вертят за ручку.
// Границы берут тремя способами: карта (ParcelMapView), стороны рулеткой (ParcelSidesView), выписка (ParcelExtractView).
// Правила и слова — Core/Parcel*.swift, файл объекта — ParcelStore. Жёлтая кнопка на плашке всегда одна — следующий шаг.

enum ParcelStep: Identifiable, Equatable {
    case sides, extract, facts, send, kinds
    /// Новая постройка.
    case add(SiteBuilding.Kind)
    case building(UUID)

    var id: String {
        switch self {
        case .sides: return "sides"
        case .extract: return "extract"
        case .facts: return "facts"
        case .send: return "send"
        case .kinds: return "kinds"
        case .add(let kind): return "add-" + kind.rawValue
        case .building(let id): return id.uuidString
        }
    }
}

/// Карта — во весь экран: отметить углы или поставить готовую форму; `ground` — граница и дом на земле, через камеру.
enum ParcelCover: String, Identifiable {
    case corners, place, ground
    var id: String { rawValue }
}

/// Страницы участка.
enum ParcelPage: String, Identifiable, Hashable {
    case gaps, borders
    var id: String { rawValue }
}

struct ParcelView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    /// Куда лучше поставить: спросили помощника или нажали «Место» — постройка там и почему.
    @State private var advice: ParcelAdvice?
    /// Спросили про постройку, которой ещё нет или которая стоит в другом месте: ждём «Поставить сюда».
    @State private var offered = false
    /// Спросили, а по нормам места нет.
    @State private var nowhere: SiteBuilding.Kind?
    @State private var asksDelete = false
    @State private var inner: ParcelPage?
    @State private var mode = ParcelMode.move
    @State private var season = ParcelSun.Season.summer
    @State private var hour = 14.0
    /// «Прожить день»: солнце идёт само.
    @State private var living = false
    @State private var light: SunAnswer?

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
                .navigationDestination(item: $inner) { innerPage($0) }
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
        .task(id: sunQuestion) { await measureSun() }
        .task(id: living) { await liveDay() }
        // Предложили место, а участок изменился — его могли занять: ищем заново.
        .onChange(of: plan) { _, _ in
            guard offered, let kind = advice?.building.kind else { return }
            offered = false
            advice = nil
            if mode == .move { answer(kind) }
        }
        // Спросили голосом, когда участок уже открыт.
        .onReceive(NotificationCenter.default.publisher(for: ParcelAsk.asked)) { _ in readQuestion() }
        .helperScreen("Участок", details: details)
    }

    @ViewBuilder private var page: some View {
        if let parcel, let plan { stage(parcel, plan) } else { empty }
    }

    /// Границ ещё нет.
    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                readingCard
                start
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .maketHeader { header }
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Отметить на карте", icon: "map.fill") { cover = .corners } }
    }

    // MARK: Участок в объёме

    private func stage(_ parcel: CadastralParcel, _ plan: ParcelPlan) -> some View {
        GeometryReader { box in
            VStack(spacing: -26) {
                ParcelStage(plan: plan, selected: $selected, mode: mode, sun: ParcelSun.position(mode == .shade ? season : .summer, hour: mode == .shade ? hour : 13.5, sunPlace),
                            map: light?.map, best: light?.spot?.center, offer: offered ? advice?.building : nil, commit: replace)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // На крупном шрифте сцена ниже: дальний край участка не прячется под кнопками.
                    .padding(.top, typeSize.isBig ? (embedded ? 48 : 60) : 0)
                    .allowsHitTesting(!placing)
                    .overlay(alignment: .bottomTrailing) { if mode == .move, !offered { groundButton.padding(.trailing, 14).padding(.bottom, 40) } }
                    .overlay { if placing { ProgressView().padding(16).background(Theme.panel, in: MaketPlate()) } }
                MaketFloor(limit: box.size.height * 0.62) {
                    readingCard
                    switch mode {
                    case .move: movePanel(parcel, plan)
                    case .shade: shadePanel
                    case .sun: sunPanel(plan)
                    }
                }
            }
        }
        .overlay(alignment: .top) { stageBar }
        .screenBackground()
    }

    private var stageBar: some View {
        HStack(spacing: 8) {
            CircleGlassButton(embedded ? "chevron.left" : "xmark", label: embedded ? "Назад" : "Закрыть") { dismiss() }
            PillSegmented(selection: $mode, segments: ParcelMode.allCases.map { PillSegment($0.title, value: $0) }, style: .neutral)
                .onChange(of: mode) { _, now in living = false; if now != .move { withAnimation(.snappy) { selected = nil } } }
            Menu { menuItems } label: { CircleGlassLabel("ellipsis", label: "Ещё") }
        }
        .padding(.horizontal, 16).padding(.top, embedded ? 0 : 12)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .readableWidth()
    }

    /// Граница золотой линией на траве и дом в полный рост — на самом участке.
    private var groundButton: some View {
        Button { Haptics.tap(); cover = .ground } label: {
            Label("На земле", systemImage: "camera.viewfinder").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 16).frame(minHeight: 48).glassPanel(in: MaketPlate(), chip: true)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityHint(Text("Граница и дом через камеру, на самом участке"))
    }

    // MARK: Двигать

    private struct Trouble { let building: ParcelBuilding, text: String }

    /// Что стоит не там: сначала границы, потом соседство построек.
    private func troubles(_ plan: ParcelPlan) -> [Trouble] {
        let borders = plan.buildings.flatMap { building in words.troubles(building, in: plan).map { Trouble(building: building, text: words.name(building) + ". " + $0) } }
        let clashes = ParcelRules.clashes(plan).compactMap { clash -> Trouble? in
            plan.buildings.first { $0.id == clash.secondID }.map { Trouble(building: $0, text: words.clash(clash)) }
        }
        return borders + clashes
    }

    @ViewBuilder private func movePanel(_ parcel: CadastralParcel, _ plan: ParcelPlan) -> some View {
        if offered, let advice { offerPanel(advice) } else if let building = plan.buildings.first(where: { $0.id == selected }) { selectedPanel(building, plan) } else {
            let list = troubles(plan), head = words.headline(parcel, room: room)
            let banned = ParcelRules.verdict(category: parcel.category, use: parcel.permittedUse).answer == .no
            if let nowhere {
                panelWords(words.text("%@: места по нормам нет", nowhere.title), "Мешают расстояния до границ и построек. Возьмите размер поменьше.".tr, bad: true)
            } else if banned || house == nil {
                panelWords(head.text, head.note, bad: head.mood == .bad)
            } else if let first = list.first {
                panelWords(list.count == 1 ? "Одно близко".tr : words.text("Близко: %@", String(list.count)), first.text, bad: true)
            } else {
                panelWords("Всё на своих местах".tr, words.coverage(plan) + ". " + "Правила вашего посёлка проверьте отдельно.".tr, bad: false)
            }
            HStack(spacing: 8) {
                if house == nil {
                    MaketButton(title: "Поставить дом", icon: "house.fill", primary: true, fill: true) { step = .add(.house) }
                } else if let first = list.first {
                    MaketButton(title: "Подвинуть само", icon: nil, primary: true, fill: true) { find(first.building, plan) }
                } else {
                    MaketButton(title: "Все отступы", icon: nil, primary: true, fill: true) { inner = .gaps }
                }
                MaketButton(title: "Добавить", icon: "plus", primary: false, fill: true) { step = .kinds }
            }
            .disabled(placing)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) { links(clean: list.isEmpty && house != nil) }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) { links(clean: list.isEmpty && house != nil) }
            }
        }
    }

    @ViewBuilder private func links(clean: Bool) -> some View {
        MaketLink("Границы участка") { inner = .borders }
        if clean { MaketLink("Отправить план") { step = .send } } else { MaketLink("Все отступы") { inner = .gaps } }
    }

    private func panelWords(_ title: String, _ note: String, bad: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title.held).maketFont(22, .semibold, relativeTo: .title2).tracking(-0.5).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            if !note.isEmpty { Text(verbatim: note.held).font(.subheadline).foregroundStyle(bad ? Theme.danger : Theme.muted) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func selectedPanel(_ building: ParcelBuilding, _ plan: ParcelPlan) -> some View {
        let status = words.status(building, in: plan)
        // Приложение само поставило — рядом причина; подвинули — снова расстояния.
        let why = advice.flatMap { $0.building == building ? reasons($0) : nil }
        panelWords(words.name(building), noPlace == building.id ? "Свободного места по нормам для этой постройки нет.".tr : status.ok ? why ?? status.text : status.text,
                   bad: !status.ok || noPlace == building.id)
        MaketIconTiles {
            Button { Haptics.tap(); step = .building(building.id) } label: { MaketIconTile(symbol: "arrow.left.and.right", title: "Размеры", raised: true) }
            Button { Haptics.tap(); turn(building, plan) } label: { MaketIconTile(symbol: "rotate.right", title: "Повернуть", raised: true) }
            Button { Haptics.tap(); find(building, plan) } label: { MaketIconTile(symbol: "sparkle.magnifyingglass", title: "Место", raised: true) }
            Button { Haptics.tap(); remove(building) } label: { MaketIconTile(symbol: "trash", title: "Убрать", raised: true) }
        }
        .disabled(placing)
        MaketButton(title: "Готово", icon: nil, primary: true, fill: true) { withAnimation(.snappy) { selected = nil } }
    }

    // MARK: Куда лучше поставить

    /// «Солнце 9 ч в день, до дома 8,4 м — советуют от 8 м.»
    private func reasons(_ advice: ParcelAdvice) -> String {
        let line = advice.reasons.map { $0.render(words.tr) }.joined(separator: ", ")
        return line.isEmpty ? "" : line.prefix(1).uppercased() + line.dropFirst() + "."
    }

    @ViewBuilder private func offerPanel(_ advice: ParcelAdvice) -> some View {
        panelWords(words.text("%@ — лучше сюда", advice.building.kind.title), reasons(advice), bad: false)
        HStack(spacing: 8) {
            MaketButton(title: "Поставить сюда", icon: "checkmark", primary: true, fill: true) { takeOffer(advice) }
            MaketButton(title: "Не надо", icon: nil, primary: false, fill: true) { withAnimation(.snappy) { offered = false; self.advice = nil } }
        }
    }

    private func takeOffer(_ advice: ParcelAdvice) {
        offered = false
        if plan?.buildings.contains(where: { $0.id == advice.building.id }) == true {
            replace(advice.building)
            withAnimation(.snappy) { selected = advice.building.id }
            Haptics.success()
        } else { put(advice.building) }
    }

    /// «Куда поставить теплицу?» — показать место и объяснить; ничего не двигаем, пока не нажали «Поставить сюда».
    private func answer(_ kind: SiteBuilding.Kind) {
        guard let plan, !placing else { return }
        mode = .move
        selected = nil
        let own = plan.buildings.first { $0.kind == kind } ?? ParcelBuilding(kind)
        Task {
            guard let found = await seek(own, plan) else {
                Haptics.warning()
                withAnimation(.snappy) { nowhere = kind }
                return
            }
            withAnimation(.snappy) { advice = found; offered = true }
            Haptics.success()
        }
    }

    /// Место и причины — не на главном потоке: перебираются сотни мест.
    private func seek(_ building: ParcelBuilding, _ plan: ParcelPlan) async -> ParcelAdvice? {
        placing = true
        defer { placing = false }
        let place = sunPlace
        return await Task.detached(priority: .userInitiated) {
            ParcelAdvice.best(building, in: plan, place) { meters in Units.length(meters, digits: 1) }
        }.value
    }

    private func readQuestion() { if demo == nil, plan != nil, let kind = ParcelAsk.take().flatMap(SiteBuilding.Kind.init(rawValue:)) { answer(kind) } }

    // MARK: Тень

    /// Где участок: на карте — точно, иначе город человека.
    private var sunPlace: ParcelSun.Place {
        var place = ParcelSun.Place()
        if let at = plan?.anchor ?? region { place.latitude = at.lat; place.longitude = at.lon }
        place.known = plan?.anchor != nil
        // Часы — как на телефоне, если он в том же поясе; участок за тысячи километров живёт по своим.
        let own = TimeZone.current, solar = place.longitude / 15
        place.zone = abs(Double(own.secondsFromGMT()) / 3600 - solar) < 2.2 ? own : TimeZone(secondsFromGMT: Int(solar.rounded()) * 3600) ?? own
        return place
    }

    static func clock(_ hour: Double) -> String {
        let minutes = Int((hour * 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    @ViewBuilder private var shadePanel: some View {
        let sun = ParcelSun.position(season, hour: hour, sunPlace)
        panelWords(words.text(season == .summer ? "%@, июнь" : "%@, декабрь", Self.clock(hour)),
                   sun.elevation <= 0 ? "Солнце за горизонтом.".tr : sunPlace.known ? "" : "Участок не на карте: север считаем сверху чертежа.".tr, bad: false)
        MaketRulerPicker(title: "Время", value: Binding(get: { hour }, set: { living = false; hour = $0 }), scale: RulerScale(low: 4, high: 22, step: 0.25, major: 8, pitch: 12), text: Self.clock,
                         mark: { CalculationEngine.format($0) }, fill: Theme.panelRaised)
        HStack(spacing: 8) {
            MaketButton(title: living ? "Остановить" : "Прожить день", icon: living ? "pause.fill" : "play.fill", primary: true, fill: true) { living.toggle() }
            MaketButton(title: season == .summer ? "Зимой" : "Летом", icon: nil, primary: false, fill: true) { withAnimation(.snappy) { season = season == .summer ? .winter : .summer } }
        }
    }

    /// Солнце проходит день за восемь секунд: от восхода до заката.
    private func liveDay() async {
        guard living, let day = ParcelSun.daylight(season, sunPlace) else { living = false; return }
        let from = max(4, day.lowerBound), to = min(22, day.upperBound)
        if hour >= to - 0.3 || hour < from { hour = from }
        // «Уменьшение движения» — по часу, без скольжения.
        let step = reduceMotion ? 1.0 : (to - from) / 240, pause = reduceMotion ? 700 : 33
        while !Task.isCancelled, living, hour < to {
            try? await Task.sleep(for: .milliseconds(pause))
            guard !Task.isCancelled, living else { return }
            hour = min(to, hour + step)
        }
        living = false
    }

    // MARK: Где больше солнца

    /// Что посчитали: часы по участку и лучшее место для постройки, которой нужен свет.
    struct SunAnswer: Equatable {
        var map: ParcelSun.Map
        var building: ParcelBuilding?
        /// Сколько часов достаётся ей сейчас.
        var now: Double?
        var spot: ParcelBuilding?
        var hours: Double?
    }

    private struct SunQuestion: Equatable {
        var plan: ParcelPlan
        var season: ParcelSun.Season
        var place: ParcelSun.Place
    }

    private var sunQuestion: SunQuestion? {
        guard mode == .sun, let plan else { return nil }
        return SunQuestion(plan: plan, season: season, place: sunPlace)
    }

    private func measureSun() async {
        guard let sunQuestion else { return }
        let answer = await Task.detached(priority: .userInitiated) { Self.sunlight(sunQuestion) }.value
        guard !Task.isCancelled else { return }
        light = answer
    }

    /// Свет нужнее всего теплице; нет её — детской площадке и беседке не ищем, просто показываем участок.
    nonisolated private static func sunlight(_ question: SunQuestion) -> SunAnswer? {
        let plan = question.plan
        let building = plan.buildings.first { $0.kind == .greenhouse }
        guard let map = ParcelSun.map(plan, question.season, question.place, skipping: building?.id) else { return nil }
        var answer = SunAnswer(map: map, building: building)
        let seeker = building ?? ParcelBuilding(.greenhouse)
        answer.now = building.flatMap { map.hours(over: $0.footprint) }
        if let best = ParcelSun.sunniest(seeker, in: plan, map) { answer.spot = best.building; answer.hours = best.hours }
        return answer
    }

    private static func hours(_ value: Double) -> String { ParcelWords.metres((value * 2).rounded() / 2) }

    @ViewBuilder private func sunPanel(_ plan: ParcelPlan) -> some View {
        panelWords(season == .summer ? "Где больше солнца летом".tr : "Где больше солнца зимой".tr, "", bad: false)
        VStack(spacing: 6) {
            LinearGradient(colors: stride(from: 0, through: 1, by: 0.125).map { let c = ParcelStageModel.color($0); return Color(.sRGB, red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255) },
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 14).clipShape(Capsule())
            HStack {
                Text("тень")
                Spacer()
                if let light { Text(verbatim: words.text("%@ ч солнца", Self.hours(light.map.longest))) }
            }
            .font(.footnote).foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
        if let light { sunAdvice(light, plan) } else { ProgressView().frame(maxWidth: .infinity, minHeight: 60) }
    }

    @ViewBuilder private func sunAdvice(_ light: SunAnswer, _ plan: ParcelPlan) -> some View {
        let gain = (light.hours ?? 0) - (light.now ?? 0)
        Text(verbatim: advice(light, gain: gain).held).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            if let spot = light.spot, light.building == nil || gain >= 0.5 {
                MaketButton(title: light.building == nil ? "Поставить теплицу" : "Переставить теплицу", icon: nil, primary: true, fill: true) {
                    if light.building == nil { put(spot, select: false) } else { replace(spot); Haptics.success() }
                }
            }
            MaketButton(title: season == .summer ? "Зимой" : "Летом", icon: nil, primary: false, fill: true) { season = season == .summer ? .winter : .summer }
        }
    }

    private func advice(_ light: SunAnswer, gain: Double) -> String {
        guard let hours = light.hours else { return "Для теплицы свободного места по нормам нет.".tr }
        guard let now = light.now else { return words.text("Флажок — самое светлое место: %@ ч солнца в день.", Self.hours(hours)) }
        if gain < 0.5 { return words.text("Теплице здесь %@ ч солнца в день. Лучше места нет.", Self.hours(now)) }
        return words.text("Теплице здесь %@ ч солнца в день, у флажка — %@.", Self.hours(now), Self.hours(hours))
    }

    // MARK: Страницы

    @ViewBuilder private func innerPage(_ page: ParcelPage) -> some View {
        if let parcel, let plan {
            switch page {
            case .gaps:
                ParcelGapsPage(parcel: parcel, plan: plan, back: { inner = nil }, open: { id in inner = nil; mode = .move; withAnimation(.snappy) { selected = id } },
                               fence: { countFence(plan) }, facts: { step = .facts }, send: { step = .send })
            case .borders:
                ParcelBordersPage(parcel: parcel, plan: plan, selected: $selected, back: { inner = nil }, commit: replace,
                                  setSide: { index, kind in change { $0.setSide(index, kind) } }, step: { step = $0 }, cover: { cover = $0 })
            }
        }
    }

    // MARK: Шапка

    private var header: some View {
        MaketTopBar(title: "Участок".tr, subtitle: subtitle, back: { dismiss() }) { menuItems }
    }

    @ViewBuilder private var menuItems: some View {
        if plan != nil {
            Button { step = .send } label: { Label("Отправить план", systemImage: "square.and.arrow.up") }
            Button { inner = .gaps } label: { Label("Все отступы", systemImage: "ruler") }
        }
        Button { step = .facts } label: { Label("Данные из выписки", systemImage: "doc.text") }
        if parcel != nil {
            Divider()
            Button(role: .destructive) { asksDelete = true } label: { Label("Удалить участок", systemImage: "trash") }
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
        if let parcel { ParcelLawCard(parcel: parcel) { step = .facts } } else {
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
        case .kinds:
            ParcelKindsSheet { kind in
                // Дому размеры важнее всего — спрашиваем; остальное ставим обычным и сразу даём подвинуть.
                if kind == .house { self.step = .add(.house) } else { self.step = nil; add(ParcelBuilding(kind)) }
            }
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

    @ViewBuilder private func map(_ cover: ParcelCover) -> some View {
        if cover == .ground {
            SiteARView(plan: plan, house: SiteHouse.known(store, plan: plan)) { moved in replace(moved) }
        } else { chart(cover) }
    }

    private func chart(_ cover: ParcelCover) -> some View {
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
            mode = demo.mode
            season = demo.season
            hour = demo.hour
            inner = demo.page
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
        readQuestion()
    }

    private func change(_ edit: @escaping (inout ParcelPlan) -> Void) { change(whole: { $0.edit(edit) }) }

    private func change(whole edit: (inout CadastralParcel) -> Void) {
        noPlace = nil
        nowhere = nil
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
        Task {
            let found = await seek(building, plan)
            var placed = found?.building ?? building
            if found == nil { placed.center = GeoMath.middle(plan.polygon) }
            put(placed)
            advice = found
        }
    }

    private func put(_ building: ParcelBuilding, select: Bool = true) {
        change { plan in if !plan.buildings.contains(where: { $0.id == building.id }) { plan.buildings.append(building) } }
        if select { mode = .move; withAnimation(.snappy) { selected = building.id } }
        Haptics.success()
    }

    private func find(_ building: ParcelBuilding, _ plan: ParcelPlan) {
        guard !placing else { return }
        Task {
            guard let found = await seek(building, plan) else {
                Haptics.warning()
                withAnimation(.snappy) { selected = building.id; noPlace = building.id }
                return
            }
            replace(found.building)
            advice = found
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
        case .gazebo: return "tent.fill"
        case .carport: return "car.side.fill"
        case .pool: return "figure.pool.swim"
        case .playground: return "figure.play"
        case .compost: return "leaf.arrow.triangle.circlepath"
        case .tree: return "tree.fill"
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

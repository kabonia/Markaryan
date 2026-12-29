import SwiftUI

// MARK: - «Вся квартира» («Весь дом», «Всё помещение»)
// Такая же страница, как у комнаты: шапка со списком, крупный макет, цифры, комнаты строками и одна жёлтая кнопка. `id` — одна из
// квартир объекта, nil — все комнаты сразу, и снятые по одной. Что дальше — самый срочный шаг из комнат (`ApartmentSummary`).

struct ApartmentPage: View {
    let id: UUID?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open

    var body: some View {
        Group {
            if let apartment = store.wholeApartment(id) {
                ApartmentPageBody(apartment: apartment)
            } else {
                MaketEmptyState(clip: "apartment", title: "Комнат пока нет", text: "Добавьте первую — макет и план соберутся сами.",
                                button: "Добавить комнату", icon: "plus", page: true) { open(.addRoom) }
                    .maketHeader {
                        MaketTopBar(title: store.wholeTitle.tr, subtitle: store.projectDisplayName, back: { dismiss() }) { EmptyView() }
                    }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Вся квартира")
    }
}

private struct ApartmentPageBody: View {
    let apartment: Apartment
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    // Дизайн или рендеры делаются — шаг комнаты меняется сам.
    @ObservedObject private var designs = RoomDesignJobs.shared
    @ObservedObject private var renders = RoomRenderJobs.shared
    @ObservedObject private var estimates = DocEstimateCenter.shared
    @State private var threeD = true
    /// Этаж на макете: 0 — первый; nil — весь дом сразу, а если этаж один — он.
    @State private var level: Int?
    /// Этажи раскрыты: 0 — дом собран, 1 — врозь.
    @State private var spread = 0.0
    /// Комнаты летят на свои места.
    @State private var flight: PuzzleFlight?
    @State private var landed = 0.0
    /// Комнаты можно сложить, но сами мы в этом не уверены: предлагаем.
    @State private var offer: FlatPuzzle.Result?
    /// Пустые места этажа и то, которого коснулись.
    @State private var gaps: [FlatPuzzle.Gap] = []
    @State private var gap: FlatPuzzle.Gap?
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var selected: UUID?
    @State private var choosing = false
    @State private var naming = false
    @State private var question: Question?

    private enum Question: Identifiable {
        case split, delete
        var id: Self { self }
    }

    var body: some View {
        let summary = store.apartmentSummary(apartment)
        let house = apartment.isGrouped && summary.floors.count > 1
        let floor = summary.floors.first { $0.level == level } ?? (house ? nil : summary.floors.first)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if house, floor == nil { whole(summary) } else { maket(floor) }
                if summary.floors.count > 1 { floors(summary, now: floor?.level ?? Self.wholeHouse, house: house) }
                if let room = summary.rooms.first(where: { $0.id == selected }) { picked(room) }
                if let offer { joinCard(offer) }
                numbers(summary)
                WholeViewButtons(rooms: apartment.rooms, gold: false)
                rooms(summary)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            topBar(summary)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned { next(summary) }
        .featureIntro(.apartment)
        .sheet(isPresented: $choosing) { list }
        .sheet(isPresented: $naming) { ApartmentNameSheet(apartment: apartment) }
        .task(id: FlatPuzzle.key(apartment.rooms + store.floorPlans.filter { $0.apartmentID == nil })) { await puzzle() }
        .task(id: gapsKey(floor)) { await findGaps(floor) }
        .confirmationDialog(gap.map(gapTitle) ?? "", isPresented: Binding(get: { gap != nil }, set: { if !$0 { gap = nil } }), titleVisibility: .visible, presenting: gap) { gapAnswers($0) } message: { _ in
            Text("Снимете — комната встанет на это место сама.")
        }
        .confirmationDialog(title, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible, presenting: question) { answer($0) } message: { note($0) }
    }

    // MARK: Шапка

    /// Здесь все комнаты объекта: страница зовётся «Вся квартира» («Весь дом»), имя объекта — строкой ниже.
    private var isWhole: Bool { apartment.rooms.count >= store.floorPlans.count }

    private func topBar(_ summary: ApartmentSummary) -> some View {
        MaketTopBar(title: (isWhole ? store.objectKind.wholeTitle.tr : apartment.name.tr) + " · " + Units.area(summary.area, digits: 0), subtitle: store.projectDisplayName,
                    back: { dismiss() }, titleAction: { choosing = true }) {
            Button { open(.networks) } label: { Label("Электрика и трубы", systemImage: "bolt.horizontal") }
            Button { open(.drawings) } label: { Label("Чертежи", systemImage: "doc.text") }
            Button { open(.send) } label: { Label("Отправить", systemImage: "paperplane") }
            Button { open(.allRooms) } label: { Label("Объединить или перенести комнаты", systemImage: "square.grid.2x2") }
            if apartment.isGrouped {
                Divider()
                // Своё название видно, только пока в объекте есть и другие комнаты; у всего объекта имя меняют в «Моих объектах».
                if !isWhole { Button { naming = true } label: { Label("Переименовать", systemImage: "pencil") } }
                Button { question = .split } label: { Label("Разделить на комнаты", systemImage: "square.split.2x2") }
                Button(role: .destructive) { question = .delete } label: { Label("Удалить со всеми комнатами", systemImage: "trash") }
            }
        }
    }

    private var list: some View {
        RoomChoiceSheet(title: "Что открыть?", current: apartment.isGrouped && apartment.rooms.count < store.floorPlans.count ? .apartment(apartment.id) : .whole,
                        whole: true, adds: true) { choice in
            choosing = false
            switch choice {
            case .whole: if apartment.rooms.count < store.floorPlans.count { open(.objectMap) }
            case .apartment(let id): if id != apartment.id { open(.apartment(id)) }
            case .room(let id): open(.room(id))
            case .add: open(.addRoom)
            }
        }
    }

    // MARK: Макет

    private func maket(_ floor: ApartmentSummary.Floor?) -> some View {
        let layout = MaketLayout.cached(apartment.rooms, level: floor?.level)
        // Номер на плане — тот же, что в списке под макетом.
        let numbers = Dictionary((floor?.rooms ?? []).map { ($0.id, $0.number) }, uniquingKeysWith: { first, _ in first })
        let insets = EdgeInsets(top: 12, leading: threeD ? 4 : 30, bottom: 12, trailing: 4)
        return ZStack(alignment: .topTrailing) {
            if let flight {
                PuzzleFlightView(flight: flight, share: landed, insets: insets).transition(.opacity)
            } else {
                MaketModelView(layout: layout, rooms: threeD ? MaketRoomInfo.all(plans: apartment.rooms, tasks: store.projectTasks, works: store.objectWorks) : [],
                               threeD: threeD, selected: $selected, showChips: threeD, numbers: numbers, insets: insets, gaps: marks) { id in gap = gaps.first { $0.id == id } }
                    .overlay { if !threeD { ApartmentNumbers(layout: layout, numbers: numbers, selected: selected, insets: insets) } }
                    .transition(.opacity)
            }
            MaketSegments(selection: $threeD, items: [(false, "2D", nil), (true, "3D", nil)])
        }
        .frame(height: 330)
        .animation(.snappy, value: threeD)
    }

    /// Весь дом: разведите пальцы — этажи разлетаются, коснитесь комнаты — войдите в неё.
    private func whole(_ summary: ApartmentSummary) -> some View {
        MaketFloorsView(plans: apartment.rooms, levels: summary.floors.map(\.level), selected: $selected,
                        insets: EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8), spread: $spread)
            .frame(height: 400)
            .overlay(alignment: .bottomTrailing) {
                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { spread = spread < 0.5 ? 1 : 0 }
                } label: {
                    Label(spread < 0.5 ? "Раскрыть этажи" : "Собрать дом", systemImage: spread < 0.5 ? "arrow.up.and.down" : "arrow.down.and.line.horizontal.and.arrow.up")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).frame(minHeight: 44).glassPanel(in: MaketPlate(), chip: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
    }

    /// «Весь дом» в переключателе этажей.
    private static let wholeHouse = -99

    private func floors(_ summary: ApartmentSummary, now: Int, house: Bool) -> some View {
        let all: [(Int, String, String?)] = summary.floors.map { ($0.level, MaketLayout.floorTitle($0.level), nil) }
        return MaketSegments(selection: Binding(get: { now }, set: { level = $0 == Self.wholeHouse ? nil : $0; selected = nil }),
                             items: (house ? [(Self.wholeHouse, "Весь дом", nil)] : []) + all, fill: true)
    }

    // MARK: Комнаты прилипают

    /// Комнаты, снятые по одной, — на свои места. Уверены — складываем сразу (это можно отменить), нет — предлагаем.
    private func puzzle() async {
        offer = nil
        if let wish = FlatMemory.wish, apartment.rooms.contains(where: { $0.apartmentID == wish.home }),
           let new = store.floorPlans.first(where: { $0.apartmentID == nil && !wish.known.contains($0.id) }) {
            await settle(new, wish)
            return
        }
        let rooms = apartment.rooms, key = FlatPuzzle.key(rooms)
        guard isWhole, rooms.count > 1, rooms.count <= 24, !FlatMemory.declined(key) else { return }
        let box = HouseBuildBox(value: rooms)
        let found = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: FlatPuzzle.solve(box.value)) }.value.value
        guard !Task.isCancelled, let found, found.joined > 1 else { return }
        // Своим делом: набор комнат сейчас изменится, и эта задача закончится, а полёт должен долететь.
        if found.isSure { Task { await join(found) } } else { withAnimation(.snappy) { offer = found } }
    }

    /// Снятая для пустого места — на него, как и обещали.
    private func settle(_ new: FloorPlan, _ wish: FlatWish) async {
        let home = store.floorPlans.filter { $0.apartmentID == wish.home }, box = HouseBuildBox(value: (new, home))
        let pose = await Task.detached(priority: .userInitiated) { FlatPuzzle.pose(of: box.value.0, for: wish.outline, level: wish.level, among: box.value.1) }.value
        guard !Task.isCancelled else { return }
        FlatMemory.wish = nil
        level = wish.level
        Task { await fly(home + [new], doors: 0) { store.settle(new.id, wish, pose: pose) } }
    }

    private func join(_ result: FlatPuzzle.Result) async {
        let ids = Set(result.rooms.map(\.id))
        await fly(apartment.rooms.filter { ids.contains($0.id) }, doors: result.doors) { store.joinRooms(result) }
    }

    /// Комнаты перелетают с прежних мест на новые: `move` их там и сохраняет.
    private func fly(_ rooms: [FloorPlan], doors: Int, move: () -> Void) async {
        let from = MaketLayout.cached(rooms, level: level ?? 0), ids = Set(rooms.map(\.id))
        withAnimation(.snappy) { offer = nil; threeD = true }
        move()
        let to = MaketLayout.cached(store.floorPlans.filter { ids.contains($0.id) }, level: level ?? 0)
        Haptics.success()
        guard !still, from.rooms.count > 1 else { return }
        landed = 0
        flight = PuzzleFlight(from: from, to: to, doors: doors)
        withAnimation(.linear(duration: 1.7)) { landed = 1 }
        try? await Task.sleep(for: .milliseconds(1750))
        withAnimation(.easeInOut(duration: 0.35)) { flight = nil }
    }

    private func joinCard(_ result: FlatPuzzle.Result) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: String(format: "Комнаты складываются: %lld из %lld".tr, result.joined, result.rooms.count)).font(.headline).foregroundStyle(Theme.ink)
            Text(result.loose.isEmpty ? "Двери и стены сошлись не везде — посмотрите, всё ли на месте." : "Остальные встанут рядом — их подвинете пальцем на плане.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            MaketButtonRow {
                MaketButton(title: "Сложить", icon: "puzzlepiece", primary: false, fill: true) { Task { await join(result) } }
                MaketButton(title: "Не надо", primary: false, fill: true) {
                    FlatMemory.decline(FlatPuzzle.key(apartment.rooms))
                    withAnimation(.snappy) { offer = nil }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .transition(.opacity)
    }

    // MARK: Чего не хватает

    private func gapsKey(_ floor: ApartmentSummary.Floor?) -> String { FlatPuzzle.key(apartment.rooms) + "#\(floor?.level ?? Self.wholeHouse)" }

    private func findGaps(_ floor: ApartmentSummary.Floor?) async {
        gaps = []
        guard apartment.isGrouped, let floor else { return }
        let box = HouseBuildBox(value: apartment.rooms.map { HouseAssembly.Room(plan: $0) }), shown = floor.level
        let found = await Task.detached(priority: .userInitiated) { FlatPuzzle.gaps(box.value, level: shown) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.snappy) { gaps = found.filter { !FlatMemory.declined(gapMark($0)) }.prefix(3).map { $0 } }
    }

    /// Дыра этой квартиры: у другой с таким же номером она своя.
    private func gapMark(_ gap: FlatPuzzle.Gap) -> String { apartment.id.uuidString.prefix(8) + gap.id }

    /// На макете — в его координатах.
    private var marks: [MaketGap] {
        guard !gaps.isEmpty else { return [] }
        let place = HouseAssembly.layoutTransform(apartment.rooms)
        return gaps.map { MaketGap(id: $0.id, outline: $0.outline.map(place.apply), title: String(format: "Здесь %@?".tr, $0.guess.tr.lowercased())) }
    }

    private func gapTitle(_ gap: FlatPuzzle.Gap) -> String { String(format: "Похоже, здесь %@, %@".tr, gap.guess.tr.lowercased(), Units.area(gap.area, digits: 0)) }

    @ViewBuilder private func gapAnswers(_ gap: FlatPuzzle.Gap) -> some View {
        Button("Снять за минуту") {
            RoomRetaking.shared.stop()
            FlatMemory.wish = FlatWish(home: apartment.id, known: Set(store.floorPlans.map(\.id)), outline: gap.outline, level: gap.level)
            open(.scanRoom)
        }
        Button("Добавить без съёмки, примерно") {
            FlatMemory.wish = nil
            if store.fillGap(gap, home: apartment) != nil { Haptics.success() }
        }
        Button("Здесь ничего нет") {
            FlatMemory.wish = nil
            FlatMemory.decline(gapMark(gap))
            withAnimation(.snappy) { gaps.removeAll { $0.id == gap.id } }
        }
        Button("Отмена", role: .cancel) {}
    }

    /// Комнаты коснулись на макете: что это за комната и как её открыть.
    private func picked(_ room: ApartmentSummary.Room) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                MaketRoomPicture(planID: room.id, maxPixel: 300).frame(width: 72, height: 56).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: room.name.tr + " · " + Units.area(room.area)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(room.step.short.tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            MaketButtonRow {
                MaketButton(title: "Войти", icon: "figure.walk", primary: false, fill: true) { open(.walkRoom(room.id)) }
                MaketButton(title: "Открыть комнату", primary: false, fill: true) { open(.room(room.id)) }
            }
        }
        .padding(12).softCard()
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: Цифры и кнопки

    private func numbers(_ summary: ApartmentSummary) -> some View {
        let count = summary.rooms.count
        return RoomNumbers(items: [
            .init(value: Units.number(area: summary.area), label: Units.areaUnitTitle("площадь"), spoken: "площадь".tr + " " + Units.area(summary.area)),
            .init(value: "\(count)", label: PlanCounts.plural(count, "комната", "комнаты", "комнат").tr, spoken: PlanCounts.rooms(count)),
            .init(value: String(format: "%lld и %lld".tr, summary.windows, summary.doors), label: "окна и двери".tr,
                  spoken: RoomOpeningsText.count(windows: summary.windows, doors: summary.doors)),
            .init(value: String(format: "%lld из %lld".tr, summary.designed, count), label: "с дизайном".tr,
                  spoken: "с дизайном".tr + " " + String(format: "%lld из %lld".tr, summary.designed, count)),
        ])
    }

    // MARK: Комнаты

    @ViewBuilder private func rooms(_ summary: ApartmentSummary) -> some View {
        ForEach(summary.floors) { floor in
            SectionHeader(summary.floors.count > 1 ? MaketLayout.floorTitle(floor.level) : "Комнаты",
                          note: summary.floors.count > 1 ? Units.area(floor.area) : nil)
            VStack(spacing: 0) {
                ForEach(floor.rooms) { room in
                    ApartmentRoomRow(room: room)
                    if room.id != floor.rooms.last?.id { Divider().overlay(Theme.hairline) }
                }
            }
            .padding(.horizontal, 14).softCard()
        }
        MaketActionGroup {
            MaketActionRow(symbol: "plus", title: "Добавить комнату", detail: "камерой, по фото плана, размерами или рисунком", chevron: false, clip: "blank") { open(.addRoom) }
        }
    }

    // MARK: Дальше

    @ViewBuilder private func next(_ summary: ApartmentSummary) -> some View {
        switch summary.next {
        case .room(let room):
            PrimaryButton(title: String(format: summary.next.button.tr, room.name.tr, room.step.short.tr), icon: "arrow.right") { open(.room(room.id, room.step.tab)) }
        case .estimate: PrimaryButton(title: summary.next.button, icon: "doc.text") { open(.estimate) }
        case .done: PrimaryButton(title: summary.next.button, icon: "checkmark") { open(.acceptance) }
        case .empty: PrimaryButton(title: summary.next.button, icon: "plus") { open(.addRoom) }
        }
    }

    // MARK: Вопросы

    private var title: String {
        switch question {
        case .split: return "Разделить на отдельные комнаты?".tr
        case .delete, nil: return String(format: "Удалить «%@» со всеми комнатами?".tr, apartment.name.tr)
        }
    }

    @ViewBuilder private func answer(_ question: Question) -> some View {
        switch question {
        case .split: Button("Разделить") { store.ungroupApartment(apartment.id); Haptics.success(); dismiss() }
        case .delete: Button("Удалить", role: .destructive) { dismiss(); store.deleteApartment(apartment.id) }
        }
        Button("Отмена", role: .cancel) {}
    }

    private func note(_ question: Question) -> some View {
        Text(question == .split ? "Размеры, дизайн и работы комнат останутся. Общего плана не будет." : "Размеры, дизайн и рендеры комнат удалятся. Оплаченное останется в «Оплаченных».")
    }
}

/// «Открыть в 3D» и «Прогулка» для всех комнат сразу. Комнаты стоят одной квартирой — открывается она вся. Сняты по одной и
/// вместе не собраны — сначала спросим, какую: иначе под «Всей квартирой» молча открылась бы последняя комната.
struct WholeViewButtons: View {
    let rooms: [FloorPlan]
    let gold: Bool
    @Environment(\.openPlace) private var open
    @State private var asking: Way?

    private enum Way: Identifiable {
        case studio, walk
        var id: Self { self }
        func place(_ room: UUID) -> AppPlace { self == .studio ? .studioRoom(room) : .walkRoom(room) }
    }

    /// Любая комната, по которой откроется всё; nil — комнаты друг с другом не соединены.
    private var joined: UUID? {
        guard let first = rooms.first else { return nil }
        let together = rooms.allSatisfy { $0.apartmentID == first.apartmentID }
        return rooms.count == 1 || first.apartmentID != nil && together ? first.id : nil
    }

    var body: some View {
        MaketButtonRow {
            MaketButton(title: "Открыть в 3D", icon: "cube", primary: gold, fill: true) { press(.studio) }
            MaketButton(title: "Прогулка", icon: "figure.walk", primary: false, fill: true) { press(.walk) }
        }
        .sheet(item: $asking) { way in
            RoomChoiceSheet(title: "Какую комнату открыть?", current: nil, recent: true) { choice in
                asking = nil
                if case .room(let id) = choice { open(way.place(id)) }
            }
        }
    }

    private func press(_ way: Way) {
        if let joined { open(way.place(joined)) } else { asking = way }
    }
}

/// Комната строкой: номер, имя, площадь и что дальше; «Ещё» — открыть в 3D и перенести на другой этаж.
private struct ApartmentRoomRow: View {
    let room: ApartmentSummary.Room
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    private var note: String {
        [Units.area(room.area), room.variants > 0 ? DesignText.variants(room.variants) : nil, room.step.short.tr].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 6) {
            Button { Haptics.tap(); open(.room(room.id)) } label: {
                HStack(spacing: 12) {
                    Text(verbatim: "\(room.number)").font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        .frame(width: 40, height: 40).background(Theme.panelRaised, in: MaketPlate(limit: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(room.name.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 10).frame(minHeight: 64).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityElement(children: .combine)
            if let plan = store.floorPlans.first(where: { $0.id == room.id }) {
                Menu {
                    Button { open(.studioRoom(room.id)) } label: { Label("Открыть в 3D", systemImage: "cube") }
                    RoomLevelMenu(plan: plan)
                } label: {
                    Text("Ещё").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(minHeight: 44).background(Theme.panelRaised, in: MaketPlate(limit: 12)).contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "Ещё".tr + ", " + room.name.tr))
            }
        }
    }
}

/// Номера и имена на плане: номер — всегда, имя — только если помещается в комнату целиком; остальное — в списке под макетом.
private struct ApartmentNumbers: View {
    let layout: MaketLayout
    let numbers: [UUID: Int]
    let selected: UUID?
    let insets: EdgeInsets

    /// Имя 13 pt и примерная ширина буквы.
    private static let line: Double = 18, letter: Double = 7.6

    var body: some View {
        GeometryReader { box in
            let frame = CGRect(x: insets.leading, y: insets.top, width: max(10, box.size.width - insets.leading - insets.trailing),
                               height: max(10, box.size.height - insets.top - insets.bottom))
            // Та же проекция, что у макета без ярлыков.
            let projection = MaketProjection(layout: layout, threeD: false, angle: 0, frame: frame, top: 4)
            ForEach(layout.rooms) { room in
                VStack(spacing: 2) {
                    Text(verbatim: "\(numbers[room.id] ?? 0)").maketFont(13, .semibold, relativeTo: .footnote, digits: true)
                        .foregroundStyle(room.id == selected ? Theme.onSelectedChip : Theme.onScene)
                        .frame(width: 26, height: 26).background(room.id == selected ? Theme.selectedChip : Theme.photoTag, in: Circle())
                    if fits(room, projection) {
                        Text(verbatim: room.name.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.Day.ink).lineLimit(1).fixedSize()
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .position(projection.point(room.label, z: 0))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func fits(_ room: MaketLayout.Room, _ projection: MaketProjection) -> Bool {
        let a = projection.point(PlanPoint(x: 0, y: 0), z: 0), b = projection.point(PlanPoint(x: 1, y: 0), z: 0)
        let scale = Double(b.x - a.x)
        guard scale > 0 else { return false }
        let shape = FloorPlan(name: "", source: .contour, segments: [], objects: [], floorPolygon: room.outline, ceilingHeight: 2.7)
        return shape.roomForLabel(at: room.label, height: (Self.line + 28) / scale) * scale >= Double(room.name.tr.count) * Self.letter
    }
}

/// Название квартиры — окном, как у комнаты.
private struct ApartmentNameSheet: View {
    let apartment: Apartment
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        MaketFitSheet(guess: 240) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Название квартиры")
                TextField("Например, квартира на Ленина", text: $name).font(.headline).submitLabel(.done)
                    .padding(.horizontal, 14).frame(minHeight: 54).fieldSurface(14)
                PrimaryButton(title: "Сохранить", icon: "checkmark") {
                    store.renameApartment(apartment.id, to: clean)
                    Haptics.success()
                    dismiss()
                }
                .maketDisabled(clean.isEmpty ? "Напишите название." : nil, dims: false)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .onAppear { if name.isEmpty { name = apartment.name.tr } }
    }
}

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
                    .safeAreaInset(edge: .top) {
                        MaketTopBar(title: store.objectKind.wholeTitle.tr, subtitle: store.projectDisplayName, back: { dismiss() }) { EmptyView() }
                            .padding(.horizontal, 16).padding(.top, 4)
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
    /// Этаж на макете: 0 — первый; nil — нижний из имеющихся.
    @State private var level: Int?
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
        let floor = summary.floors.first { $0.level == level } ?? summary.floors.first
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                topBar(summary)
                maket(floor)
                if summary.floors.count > 1, let floor { floors(summary, now: floor.level) }
                if let room = summary.rooms.first(where: { $0.id == selected }) { picked(room) }
                numbers(summary)
                WholeViewButtons(rooms: apartment.rooms, gold: false)
                rooms(summary)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned { next(summary) }
        .featureIntro(.apartment)
        .sheet(isPresented: $choosing) { list }
        .sheet(isPresented: $naming) { ApartmentNameSheet(apartment: apartment) }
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
            MaketModelView(layout: layout, rooms: threeD ? MaketRoomInfo.all(plans: apartment.rooms, tasks: store.projectTasks, works: store.objectWorks) : [],
                           threeD: threeD, selected: $selected, numbers: numbers, showChips: threeD, insets: insets)
                .overlay { if !threeD { ApartmentNumbers(layout: layout, numbers: numbers, selected: selected, insets: insets) } }
            MaketSegments(selection: $threeD, items: [(false, "2D", nil), (true, "3D", nil)])
        }
        .frame(height: 330)
        .animation(.snappy, value: threeD)
    }

    private func floors(_ summary: ApartmentSummary, now: Int) -> some View {
        MaketSegments(selection: Binding(get: { now }, set: { level = $0; selected = nil }),
                      items: summary.floors.map { ($0.level, MaketLayout.floorTitle($0.level), nil) }, fill: true)
    }

    /// Комнаты коснулись на макете: что это за комната и как её открыть.
    private func picked(_ room: ApartmentSummary.Room) -> some View {
        HStack(spacing: 12) {
            MaketRoomPicture(planID: room.id).frame(width: 72, height: 56).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: room.name.tr + " · " + Units.area(room.area)).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                Text(room.step.short.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            MaketButton(title: "Открыть комнату", primary: false) { open(.room(room.id)) }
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
                    Text(verbatim: "\(room.number)").font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                        .frame(width: 40, height: 40).background(Theme.panelRaised, in: MaketPlate(limit: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(room.name.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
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
                    Text("Ещё").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.ink)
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
                    Text(verbatim: "\(numbers[room.id] ?? 0)").maketFont(13, .heavy, relativeTo: .footnote, digits: true)
                        .foregroundStyle(room.id == selected ? Theme.onSelectedChip : Theme.onScene)
                        .frame(width: 26, height: 26).background(room.id == selected ? Theme.selectedChip : Theme.photoTag, in: Circle())
                    if fits(room, projection) {
                        Text(verbatim: room.name.tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.Day.ink).lineLimit(1).fixedSize()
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

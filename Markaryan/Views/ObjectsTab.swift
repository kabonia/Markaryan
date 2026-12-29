import SwiftUI

// MARK: - Вкладка «Объекты»: всё, что вы начали
// Сверху карточки объектов, под ними одно дело: просроченное или то, что ждёт вас, — потом комната, с которой остановились, — потом
// дело всего объекта. Ниже комнаты: у каждой своё дело или «Готово». Последним — «Пример», где всё уже сделано (ExampleView.swift),
// остальное — за «Ещё». Какое дело у комнаты и объекта, решает ядро (`RoomStep`, `NextStep`), здесь только показываем.

struct ObjectsTabView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var purchases = PurchaseFacts.shared
    @ObservedObject private var scans = HouseScanCenter.shared
    @ObservedObject private var archive = MaketObjectArchive.shared
    @ObservedObject private var undo = UndoCenter.shared
    @Environment(\.openPlace) private var open
    @Environment(\.clipsPaused) private var covered
    @State private var more = false
    /// У дома есть комнаты, а двор ещё не снят.
    @State private var needsYard = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if store.isFreshStart {
                    fresh
                } else {
                    ObjectCards()
                    ObjectKindAskChip()
                    if store.isActiveObjectBlank { empty } else { content }
                    MoreRow(note: "документы, фото, чертежи") { more = true }
                }
                ExampleShelf()
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        #if DEBUG
        .defaultScrollAnchor(ScreenshotRoute.current?.hasSuffix("-low") == true ? .bottom : .top)
        #endif
        .screenBackground()
        .helperScreen("Объекты")
        .assistantScreen("object", title: store.projectDisplayName, tools: ObjectDashboard.assistantTools,
                         details: { ObjectDashboard.assistantDetails(store: store) },
                         handle: { action in ObjectDashboard.voiceHandle(action, store: store) })
        // Этап «Закупка» и «пуст ли объект» знают о покупках только отсюда: список лежит файлом.
        .task(id: store.activeProjectID) { await purchases.refresh(store) }
        .task { await tidyScans() }
        // `covered`: двор и дом снимают поверх этого экрана — вернулись, строка об этом уже не нужна.
        .task(id: YardKey(object: store.activeProjectID, rooms: store.floorPlans.count, covered: covered)) { if !covered { needsYard = store.lacksYard } }
        .onReceive(NotificationCenter.default.publisher(for: ParcelStore.changed)) { _ in needsYard = store.lacksYard }
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in scans.reloadUnsent() }
        #if DEBUG
        .onAppear { if HomeDemo.sheet == "more" { HomeDemo.sheet = nil; more = true } }
        #endif
        .sheet(isPresented: $more) { MoreSheet(title: "Ещё по объекту", items: moreItems, rare: rareItems) }
    }

    private struct YardKey: Equatable { let object: UUID?, rooms: Int, covered: Bool }

    private func tidyScans() async {
        scans.reloadUnsent()
        await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
    }

    // MARK: Пусто

    /// Ещё ничего нет: одно жёлтое дело, ниже — пример, где всё уже сделано.
    private var fresh: some View {
        VStack(spacing: 4) {
            StartCard(title: "Снять свою комнату", note: "она появится здесь") { open(AppPlace(FirstRun.advised(.this))) }
            MaketLink("Другие способы") { open(.addRoom) }
            MaketLink("Меня пригласили или есть копия") { open(.joinByCode) }
        }
    }

    private var empty: some View {
        VStack(spacing: 4) {
            StartCard(title: "Снять первую комнату", note: "всё остальное начнётся с неё") { open(AppPlace(FirstRun.advised(.this))) }
            MaketLink("Другие способы") { open(.addRoom) }
        }
    }

    // MARK: Начатое

    private var content: some View {
        let steps = store.roomSteps()
        let rooms = RoomStep.queue(store.floorPlans, steps: steps)
        let deal = NextStep.active(store)
        let isUrgent = [.overdue, .today, .waiting].contains(deal.step.kind)
        let now = isUrgent ? nil : rooms.first { steps[$0.id]?.leads == true }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 4) {
                if let now, let step = steps[now.id] {
                    ResumeCard(title: now.name.tr, note: step.left.tr) { MaketRoomPicture(planID: now.id, maxPixel: 480) } action: { open(step.place(now.id)) }
                    notNeeded(step)
                } else if deal.step.kind == .finished {
                    finished
                } else {
                    next(deal)
                }
            }
            list(rooms.filter { $0.id != now?.id }, steps)
        }
    }

    /// Этап этому объекту не нужен — одним касанием, без дороги через «Путь ремонта».
    @ViewBuilder private func notNeeded(_ step: RoomStep) -> some View {
        switch step {
        case .design: MaketLink("Дизайн не нужен", chevron: false) { StageMarks.run(.skip, .dizain, store: store) }
        case .estimate: MaketLink("Смета не нужна", chevron: false) { StageMarks.run(.skip, .smeta, store: store) }
        default: EmptyView()
        }
    }

    /// Срочное или дело всего объекта: закупка, график, приёмка.
    @ViewBuilder private func next(_ deal: NextStep.Choice) -> some View {
        let step = deal.step
        ResumeCard(kicker: step.kicker, isLate: step.isLate, title: step.title, note: step.detail, button: step.button) { MaketShelfClipFace(name: step.clip) } action: { open(step.open) }
        if deal.more > 0 {
            MaketLink(String(format: "ещё срочного: %lld".tr, deal.more)) { open(.inbox) }
        } else if let stage = step.stage {
            MaketLink("Уже сделано или не нужно", chevron: false) { open(.stage(stage.rawValue + 1)) }
        }
    }

    /// Ремонт позади: ролик на память и следующий объект.
    @ViewBuilder private var finished: some View {
        ResumeCard(kicker: "", title: "Готово, можно жить".tr, note: "", button: "Собрать ролик на память") { MaketShelfClipFace(name: "shield") } action: { open(.movie) }
        MaketLink("Начать новый объект") { open(.newObject) }
    }

    /// Не больше восьми комнат, остальные — на своей странице.
    private func list(_ rooms: [FloorPlan], _ steps: [UUID: RoomStep]) -> some View {
        let houses = store.activeProjectID.map { links.items(in: $0, kind: .houseScan) } ?? []
        let pictures = store.activeProjectID.map { links.items(in: $0, kind: .picture).count } ?? 0
        return VStack(spacing: 0) {
            if !scans.unsent.isEmpty {
                row("Скан дома не отправлен".tr, "осталось загрузить".tr, "Загрузить", .houseOutside) { MaketShelfClipFace(name: "housescan") }
            }
            if pipes {
                row("Трубы и провода".tr, "снимите, пока стены открыты".tr, "Снять фото", .files, before: { PhotoSearchDesk.shared.shelf = .hidden }) { MaketShelfClipFace(name: "photo") }
            }
            ForEach(rooms.prefix(8)) { room in
                let step = steps[room.id] ?? .design
                row(room.name.tr, step.left.tr, step.isFinished ? nil : step.action, step.place(room.id)) {
                    MaketRoomPicture(planID: room.id, maxPixel: 300)
                }
            }
            ForEach(houses.prefix(2)) { house in
                row("Дом снаружи".tr, house.subtitle ?? house.title.tr, "Открыть", .house(house.itemID)) { MaketShelfClipFace(name: "housescan") }
            }
            if needsYard {
                row("Двор и участок".tr, "обойдите забор — двор появится в 3D".tr, "Снять", .yardScan) { CarouselPhoto(name: "live-scan", maxPixel: 300) }
            }
            if pictures > 0 {
                row("Картинки в новом стиле".tr, String(format: "готово: %lld".tr, pictures), "Открыть", .pictures) { MaketShelfClipFace(name: "render") }
            }
            if rooms.count > 8 {
                row(String(format: "Все комнаты: %lld".tr, store.floorPlans.count), "найти, перенести, объединить".tr, "Открыть", .allRooms) { MaketShelfClipFace(name: "template") }
            }
            Button { Haptics.tap(); open(.addRoom) } label: {
                Label("Добавить комнату", systemImage: "plus").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .softCard()
    }

    private var pipes: Bool {
        let states = RoomWorkState.all(plans: store.floorPlans, tasks: store.projectTasks, works: store.objectWorks)
        return HiddenWorksHint.shows(path: MaketPath.active(store), plans: store.floorPlans, photos: store.projectPhotos, states: states)
    }

    /// Строка начатого: картинка, что это, что осталось и одно дело справа; `action` nil — готово.
    private func row<Picture: View>(_ title: String, _ note: String, _ action: String?, _ place: AppPlace, before: @escaping () -> Void = {},
                                    @ViewBuilder picture: () -> Picture) -> some View {
        let picture = picture()
        return Button { Haptics.tap(); before(); open(place) } label: {
            HStack(spacing: 14) {
                picture.frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let action {
                    Text(action.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).multilineTextAlignment(.trailing)
                } else {
                    Label("Готово", systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success).lineLimit(1).fixedSize()
                }
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: «Ещё»

    private var moreItems: [MoreItem] {
        MoreItem.list([.repairPath, .files, .documents, .drawings, .estimate, .objectMap, .passport, .send], whole: store.wholeTitle, open: open)
    }

    private var rareItems: [MoreItem] {
        // «Архив» и «Удалённое» — только когда там что‑то лежит.
        let removed: [AppSpot] = (store.archivedCount > 0 ? [.archive] : []) + (archive.trashed.isEmpty && undo.past.isEmpty ? [] : [.trash])
        return MoreItem.list([.designPhoto, .studio, .walk, .networks, .materials, .furniture, .openings, .pictures, .movie, .allRooms, .houseFromRooms, .houseYard, .whoSees, .cad] + removed,
                             whole: store.wholeTitle, open: open)
    }
}

// MARK: - Карточки объектов

/// Все объекты в ряд, открытый — в жёлтой рамке, последним «Новый». Касание открытого — его имя, копия, архив и кто видит.
private struct ObjectCards: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ScaledMetric(relativeTo: .title3) private var tall: CGFloat = 158
    /// Что лежит «Без объекта», читаем с диска: не при каждой перерисовке.
    @State private var hasLoose = false

    private func look() { hasLoose = !store.looseContents().isEmpty }

    var body: some View {
        ScrollViewReader { line in
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    if !store.inObject { loose }
                    ForEach(store.listedObjects) { object in card(object).id(object.id) }
                    if store.inObject, hasLoose { loose }
                    add
                }
                .padding(.vertical, 6)
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .scrollTargetBehavior(.viewAligned)
            .onReceive(NotificationCenter.default.publisher(for: ShoppingListStore.changed)) { _ in look() }
            .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in look() }
            .onAppear { look(); if let id = store.activeProjectID { line.scrollTo(id, anchor: .leading) } }
            .onChange(of: store.activeProjectID) { _, id in
                look()
                guard let id else { return }
                withAnimation(.snappy) { line.scrollTo(id, anchor: .leading) }
            }
        }
    }

    private func card(_ object: ProjectWorkspace) -> some View {
        let isOpen = object.id == store.activeProjectID
        return Button {
            Haptics.selection()
            if isOpen { open(.objectCard(object.id)) } else { withAnimation(.easeInOut(duration: 0.25)) { store.selectProject(object.id) } }
        } label: {
            face(object.displayName, ObjectWords.line(object, store), isOpen: isOpen) { ObjectCover(object: object) }
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityHint(Text(isOpen ? "Имя, копия, архив и доступ" : "Открыть объект"))
    }

    /// Снятое и посчитанное без объекта.
    private var loose: some View {
        Button {
            Haptics.selection()
            if store.inObject { withAnimation(.easeInOut(duration: 0.25)) { store.workWithoutObject() } } else { open(.library(AppStore.looseWorkID)) }
        } label: {
            face("Без объекта".tr, "то, что вы сняли и посчитали отдельно".tr, isOpen: !store.inObject) { Image("room-before").resizable().scaledToFill() }
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityAddTraits(store.inObject ? [] : .isSelected)
    }

    private func face<Cover: View>(_ title: String, _ note: String, isOpen: Bool, @ViewBuilder cover: () -> Cover) -> some View {
        let cover = cover(), shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return Color.clear.frame(width: tall * 1.6, height: tall)
            .overlay { cover }
            .clipped()
            .overlay { LinearGradient(stops: [.init(color: Color.black.opacity(0.18), location: 0), .init(color: Color.black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).maketFont(21, .semibold, relativeTo: .title3).tracking(-0.4).lineLimit(2).minimumScaleFactor(0.8)
                    Text(verbatim: note).font(.subheadline).lineLimit(2).minimumScaleFactor(0.85)
                }
                .foregroundStyle(Theme.onScene)
                .multilineTextAlignment(.leading)
                .padding(16)
            }
            .overlay(alignment: .topTrailing) {
                if isOpen {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .frame(width: 38, height: 38).background(Theme.photoTag.opacity(0.7), in: Circle()).padding(10).accessibilityHidden(true)
                }
            }
            .clipShape(shape)
            .padding(4)
            .overlay { if isOpen { RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(Theme.fill, lineWidth: 3) } }
            .contentShape(shape)
            .accessibilityElement(children: .combine)
    }

    private var add: some View {
        Button { Haptics.tap(); open(.newObject) } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").maketFont(30, .light, relativeTo: .title).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text("Новый").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .frame(width: tall * 0.82, height: tall)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Новый объект"))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

/// «4 комнаты, ремонт» — что с объектом, без процентов и номеров.
@MainActor enum ObjectWords {
    static func line(_ object: ProjectWorkspace, _ store: AppStore) -> String {
        let path = MaketPath.of(object, store: store)
        if object.isBlank, path.isEmpty { return "пока пусто".tr }
        let rooms = object.floorPlans.isEmpty ? nil : PlanCounts.rooms(object.floorPlans.count)
        let stage = path.current.map { $0.title.tr.lowercased() } ?? "всё готово".tr
        return [rooms, stage].compactMap { $0 }.joined(separator: ", ")
    }
}

extension AppStore {
    /// Дом без двора: комнаты есть, а участок не снят и не начерчен.
    var lacksYard: Bool {
        guard objectKind.hasExterior, !floorPlans.isEmpty, ParcelStore.load(activeProjectID ?? Self.looseWorkID)?.layout == nil else { return false }
        return !LiveHouseStore.hasYard(activeProjectID ?? Self.looseWorkID, floorPlans)
    }
}

// MARK: - С чего начать

/// Жёлтая карточка во всю ширину: одно дело и что из него выйдет.
private struct StartCard: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).maketFont(22, .semibold, relativeTo: .title2).tracking(-0.5)
                    Text(note).font(.body)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.title3.weight(.semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 20).padding(.vertical, 18)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - «Вы остановились здесь»

private struct ResumeCard<Picture: View>: View {
    let kicker: String
    let isLate: Bool
    /// Уже переведены: там имена комнат и работ.
    let title: String
    let note: String
    let button: String
    let picture: Picture
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    init(kicker: String = "Вы остановились здесь".tr, isLate: Bool = false, title: String, note: String, button: String = "Продолжить".tr,
         @ViewBuilder picture: () -> Picture, action: @escaping () -> Void) {
        self.kicker = kicker
        self.isLate = isLate
        self.title = title
        self.note = note
        self.button = button
        self.picture = picture()
        self.action = action
    }

    var body: some View {
        // Карточка целиком ведёт туда же, куда жёлтая кнопка.
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    if !typeSize.isBig {
                        picture.frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if !kicker.isEmpty { Text(verbatim: kicker).font(.subheadline.weight(.semibold)).foregroundStyle(isLate ? Theme.danger : Theme.accent) }
                        Text(verbatim: title).maketFont(23, .semibold, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.ink).lineLimit(3)
                        if !note.isEmpty { Text(verbatim: note).font(.body).foregroundStyle(Theme.muted).lineLimit(3) }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                MaketButtonFace(title: button, kind: .primary)
            }
            .padding(10)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

import SwiftUI

// MARK: - «Размеры по фото»
// 1–3 снимка из угла → ИИ оценивает размеры, окна и двери → человек поправляет на чертеже → готовая комната. Оценка живёт в
// `PhotoSizes` (Core/SavedResults+App.swift): ушли — допишется и ждёт в «Начатых» и в «Фото и файлах». Стены и проёмы —
// Core/PhotoRoom.swift. Из «Дизайна по фото» и «Примерки отделки» приходят со стилем: комната сразу получает его и смету.

struct PhotoRoomView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var sizes = PhotoSizes.shared
    @State private var current: UUID?
    @State private var photos: [PickedPhoto]
    @State private var stuck: SavedFailure?
    /// Прошлые снимки не подошли, выбрали другие: новая оценка встанет на место прежней, со стилем и картинкой «после».
    @State private var replacing: UUID?
    @State private var editing: Editing?
    @FocusState private var typing: Bool
    private let wish: RoomWish?
    private let after: UIImage?

    private struct Editing: Identifiable {
        let draft: MaketOpeningDraft
        let isNew: Bool
        var id: UUID { draft.id }
    }

    init(initialPhotos: [UIImage] = [], open: UUID? = nil, wish: RoomWish? = nil, after: UIImage? = nil) {
        _photos = State(initialValue: initialPhotos.prefix(Self.limit).map { PickedPhoto(image: $0) })
        _current = State(initialValue: open)
        self.wish = wish
        self.after = after
    }

    private static let limit = 3
    private var record: RoomSizesRecord? { current.flatMap { sizes.record($0) } }
    private var busy: Bool { current.map { sizes.reading.contains($0) } ?? false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let record { saved(record) } else { start }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .modifier(PinnedBar(shown: hasBar) { bar })
        .pageTitle("Размеры по фото")
        .toolbar {
            if let record, !busy { ToolbarItem(placement: .topBarTrailing) { menu(record) } }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { typing = false } }
        }
        .helperScreen("Размеры по фото")
        .hidesFloatingTabBar()
        .sheet(item: $editing) { item in editor(item) }
        .showsResult(current.map { ResultAddress(.saved, id: FileEntry.id(.savedResult, SavedResultKind.sizes.key($0))) })
    }

    private func menu(_ record: RoomSizesRecord) -> some View {
        Menu {
            Button { again() } label: { Label("Другая комната", systemImage: "plus") }
            Button(role: .destructive) { remove(record.id) } label: { Label("Удалить", systemImage: "trash") }
        } label: { Text("Ещё").font(.callout.weight(.semibold)).frame(minWidth: 44, minHeight: 44) }
    }

    private func again() {
        Haptics.tap()
        current = nil
        photos = []
        stuck = nil
        replacing = nil
    }

    private func remove(_ id: UUID) {
        guard let record = sizes.record(id) else { return }
        if current == id { current = nil }
        if replacing == id { replacing = nil }
        let title = record.name.isEmpty ? SavedResultKind.sizes.title.tr : record.name
        SavedRemoval.remove(.sizes, id, title: title) { sizes.delete(id) }
    }

    // MARK: Низ

    private var hasBar: Bool {
        if let record { return !busy && !record.isDraft }
        return !photos.isEmpty
    }

    @ViewBuilder private var bar: some View {
        if let record {
            PrimaryButton(title: "Создать комнату", icon: "checkmark") { make(record.id) }.disabled(!record.isRoom)
            if !record.isRoom { MaketDisabledReason("Проверьте цифры: длина и ширина — от 0,8 м, высота — от 1,8 до 8 м") }
        } else {
            AIGateBox(.roomSize, verb: "Оценить размеры") { _ in await begin(photos, instead: replacing) }
        }
    }

    private func begin(_ picked: [PickedPhoto], instead: UUID?) async {
        // Другие фото — для той же комнаты: стиль и картинка «после» остаются с ней.
        let old = instead.flatMap { sizes.record($0) }
        let look = after ?? old.flatMap { old in old.after.flatMap { SavedResults.image($0, .sizes, old.id) } }
        guard let id = await sizes.start(picked.map(\.image), object: store.activeProjectID, wish: wish ?? old?.wish, after: look, instead: instead) else { return }
        guard sizes.record(id) != nil else {
            stuck = sizes.failures[id]
            return
        }
        stuck = nil
        photos = []
        replacing = nil
        withAnimation(.snappy) { current = id }
    }

    /// Комната готова: пришли за сметой — сразу она, иначе страница комнаты.
    private func make(_ id: UUID) {
        typing = false
        let priced = sizes.record(id)?.wish != nil
        guard let plan = sizes.makeRoom(id, store: store) else { return }
        current = nil
        AppNavigator.shared.go(priced ? .room(plan.id, .estimate) : .room(plan.id))
    }

    // MARK: Начало

    @ViewBuilder private var start: some View {
        if photos.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    MaketShelfClipIcon(name: "photomeasure", size: 84, playing: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Снимите комнату из угла").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: "Чтобы были видны пол, потолок и дверь. ИИ оценит размеры, вы поправите.".tr).wholeWords("Чтобы были видны пол, потолок и дверь. ИИ оценит размеры, вы поправите.".tr).font(.body).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                SourcePicker(camera: "Снять комнату", limit: Self.limit, pick: add)
            }
            .padding(16).softCard()
            .featureIntro(.photoRoom)
            unfinished
        } else {
            VStack(alignment: .leading, spacing: 12) {
                PageStrip(images: photos.map(\.image)) { index in withAnimation(.snappy) { _ = photos.remove(at: index) } }
                if photos.count < Self.limit {
                    SourcePicker(camera: "Снять", limit: Self.limit - photos.count, more: "Ещё угол комнаты", pick: add)
                }
                Text("Получите длину, ширину, высоту, окна и двери. Точность — 5–10 %, цифры можно поправить.").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if wish != nil {
                    Label { Text("Потом бесплатно: комната в выбранном стиле и её смета.") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success) }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                }
            }
            .padding(16).softCard()
            if let stuck { FailureNote(stuck) }
        }
    }

    private func add(_ picked: [PickedPhoto]) { withAnimation(.snappy) { photos = Array((photos + picked).prefix(Self.limit)) } }

    @ViewBuilder private var unfinished: some View {
        let list = sizes.records.filter { $0.object == nil || $0.object == store.activeProjectID }
        if !list.isEmpty {
            SectionHeader("Начатые")
            SavedList(items: list.map { record in
                SavedList.Item(id: record.id, title: record.name.isEmpty ? "Комната".tr : record.name.tr, note: record.headline(.app), date: record.createdAt,
                               picture: record.photos.first.map { SavedResults.file($0, .sizes, record.id) }, busy: sizes.reading.contains(record.id))
            }, open: { current = $0 }, remove: remove)
        }
    }

    // MARK: Одна комната

    private func images(_ record: RoomSizesRecord) -> [UIImage] { record.photos.compactMap { SavedResults.image($0, .sizes, record.id) } }

    @ViewBuilder private func saved(_ record: RoomSizesRecord) -> some View {
        if busy {
            AIWaitCard(.roomSize, stage: "Оцениваем размеры…", startedAt: sizes.began[record.id])
            PageStrip(images: images(record))
        } else if record.isDraft {
            unread(record)
        } else {
            if let failure = sizes.failures[record.id] { FailureNote(failure) }
            drawing(record)
            openings(record)
            fields(record)
        }
    }

    @ViewBuilder private func unread(_ record: RoomSizesRecord) -> some View {
        let failure = sizes.failures[record.id], other = failure?.needsNewPhotos == true
        VStack(alignment: .leading, spacing: 14) {
            Text("Размеры ещё не оценили").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            PageStrip(images: images(record))
            if let failure { FailureNote(failure) }
            if other {
                SourcePicker(camera: "Снять ещё раз", gallery: "Другие фото", limit: Self.limit) { picked in
                    replacing = record.id
                    withAnimation(.snappy) { photos = Array(picked.prefix(Self.limit)); current = nil }
                }
            }
            AIGateBox(.roomSize, verb: other ? "Попробовать ещё раз" : "Продолжить", secondary: other) { _ in sizes.read(record.id) }
        }
        .padding(16).softCard()
    }

    // MARK: Чертёж, окна и двери

    @ViewBuilder private func drawing(_ record: RoomSizesRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let plan = record.plan() {
                MaketPlanDrawing(polygon: plan.outline, openings: plan.segments.filter { $0.kind != .wall }, title: Units.area(plan.area, digits: 1))
                    .frame(height: 280)
            } else {
                Text("Чертёж появится, когда цифры сойдутся в комнату.").font(.body).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
            Text("Это оценка по фото. Измерьте рулеткой одну стену и поправьте цифру — остальное станет точнее.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let notes = record.reading?.notes, !notes.isEmpty {
                Text(verbatim: notes).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func count(_ record: RoomSizesRecord) -> String {
        let drafts = record.drafts, windows = drafts.filter { $0.kind == .window }.count
        return String(format: "Окон: %lld, дверей: %lld".tr, windows, drafts.count - windows)
    }

    private func openings(_ record: RoomSizesRecord) -> some View {
        let drafts = record.drafts
        return VStack(alignment: .leading, spacing: 0) {
            Text("Проверьте место окон и дверей").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(verbatim: count(record)).font(.subheadline).foregroundStyle(Theme.muted).padding(.bottom, 6)
            ForEach(drafts) { draft in
                MaketActionRow(symbol: draft.kind == .window ? "window.vertical.closed" : "door.left.hand.closed", title: draft.title,
                               detail: place(draft), separator: true) { editing = Editing(draft: draft, isNew: false) }
            }
            MaketButtonRow {
                MaketButton(title: "Добавить окно", icon: "plus", primary: false) { new(.window, record) }
                MaketButton(title: "Добавить дверь", icon: "plus", primary: false) { new(.door, record) }
            }
            .disabled(!record.isRoom)
            .padding(.top, 12)
        }
        .padding(16).softCard()
    }

    /// «Стена А · 1,45 × 1,5 м · 0,8 м от угла».
    private func place(_ draft: MaketOpeningDraft) -> String {
        let size = MaketMeasureText.meters(draft.width) + " × " + MaketMeasureText.meters(draft.height) + " " + "м".tr
        let corner = String(format: "%@ м от угла".tr, MaketMeasureText.meters(draft.offset))
        return [MaketWalls.title(draft.wall), size, corner].joined(separator: " · ")
    }

    private func sides(_ record: RoomSizesRecord) -> [(a: PlanPoint, b: PlanPoint)] { record.plan().map(MaketPlanBuilder.sides) ?? [] }

    private func new(_ kind: PlanSegment.Kind, _ record: RoomSizesRecord) {
        let sides = sides(record)
        guard !sides.isEmpty else { return }
        // Окно — на стену, где окон ещё нет, дверь — на первую свободную.
        let used = Set(record.drafts.map(\.wall)), wall = sides.indices.first { !used.contains($0) } ?? 0
        let length = sides[wall].a.distance(to: sides[wall].b)
        editing = Editing(draft: kind == .window ? .window(wall: wall, length: length) : .door(wall: wall, length: length), isNew: true)
    }

    @ViewBuilder private func editor(_ item: Editing) -> some View {
        if let record, let plan = record.plan() {
            MaketOpeningEditor(draft: item.draft, sides: MaketPlanBuilder.sides(plan), ceiling: plan.ceilingHeight, isNew: item.isNew) { changed in
                sizes.edit(record.id) { record in
                    var drafts = record.drafts
                    if let index = drafts.firstIndex(where: { $0.id == changed.id }) { drafts[index] = changed } else { drafts.append(changed) }
                    record.drafts = drafts
                }
            } delete: { gone in
                sizes.edit(record.id) { $0.drafts = $0.drafts.filter { $0.id != gone } }
            }
        }
    }

    // MARK: Название и размеры

    private func fields(_ record: RoomSizesRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Название", "Комната", bind(record.id, \.name), number: false)
            HStack(alignment: .top, spacing: 10) {
                field("Длина, м", "0", bind(record.id, \.length))
                field("Ширина, м", "0", bind(record.id, \.width))
                field("Высота, м", "0", bind(record.id, \.height))
            }
        }
        .padding(16).softCard()
    }

    private func bind(_ id: UUID, _ path: WritableKeyPath<RoomSizesRecord, String>) -> Binding<String> {
        Binding(get: { sizes.record(id)?[keyPath: path] ?? "" }, set: { value in sizes.edit(id) { $0[keyPath: path] = value } })
    }

    private func field(_ title: String, _ empty: String, _ text: Binding<String>, number: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            TextField(empty.tr, text: text).keyboardType(number ? .decimalPad : .default).focused($typing).font(.headline.monospacedDigit())
                .padding(.horizontal, 12).frame(minHeight: 48).fieldSurface(12)
                .accessibilityLabel(Text(title.tr))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

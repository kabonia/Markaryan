import SwiftUI

// MARK: - «Размеры по фото»
// 1–3 снимка из угла → числа встают прямо на снимок: зелёным — чему верить, жёлтым — что проверить рулеткой → измерили одно место, и
// остальное стало точнее → готовая комната. Масштаб берём с вещи известного размера: дверь, розетка, лист А4. Оценка живёт в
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
    /// Какой снимок на экране и какой размер вписывают рулеткой.
    @State private var photo = 0
    @State private var measuring: Measuring?
    /// Снимки открытой комнаты: с диска — один раз, а не на каждую букву названия.
    @State private var images: [UIImage] = []
    /// Рулетка отдала размер, какого у комнаты не бывает.
    @State private var refused = false
    @FocusState private var typing: Bool
    private let wish: RoomWish?
    private let after: UIImage?

    /// Что вписывают: сторона комнаты или сама мерка.
    private enum Measuring: Identifiable {
        case side(RoomSizesRecord.Side), yard
        var id: String { if case .side(let side) = self { return side.rawValue } else { return "yard" } }
    }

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
        .sheet(item: $measuring) { item in number(item) }
        .task(id: record?.id) { await load() }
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
                        Text("Пол, потолок и дверь в кадре: по двери поймём размеры. Двери не видно — положите на пол лист А4.").font(.body).foregroundStyle(Theme.inkSecondary)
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
                    .photoQuality(photos.map(\.image)) { bad, fresh in
                        photos.removeAll { page in bad.contains { $0 === page.image } }
                        add(fresh)
                    }
                if photos.count < Self.limit {
                    SourcePicker(camera: "Снять", limit: Self.limit - photos.count, more: "Ещё угол комнаты", pick: add)
                }
                Text("Размеры встанут прямо на фото. Ошибка обычно 5–10 %: где сомневаемся, покажем жёлтым.").font(.subheadline).foregroundStyle(Theme.muted)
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

    private func load() async {
        images = []
        refused = false
        guard let record else { return }
        let files = record.photos.map { SavedResults.file($0, .sizes, record.id) }
        let made = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: files.compactMap { ReelImages.downsample($0, maxPixel: 1600) }.map { UIImage(cgImage: $0) }) }.value
        if !Task.isCancelled { images = made.value }
    }

    @ViewBuilder private func saved(_ record: RoomSizesRecord) -> some View {
        if busy {
            AIWaitCard(.roomSize, stage: "Оцениваем размеры…", startedAt: sizes.began[record.id])
            PageStrip(images: images)
        } else if record.isDraft {
            unread(record)
        } else {
            if let failure = sizes.failures[record.id] { FailureNote(failure) }
            shots(record)
            accuracy(record)
            drawing(record)
            openings(record)
            fields(record)
        }
    }

    @ViewBuilder private func unread(_ record: RoomSizesRecord) -> some View {
        let failure = sizes.failures[record.id], other = failure?.needsNewPhotos == true
        VStack(alignment: .leading, spacing: 14) {
            Text("Размеры ещё не оценили").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            PageStrip(images: images)
            if let failure { FailureNote(failure) }
            if other {
                SourcePicker(camera: "Переснять", gallery: "Другие фото", limit: Self.limit) { picked in
                    replacing = record.id
                    withAnimation(.snappy) { photos = Array(picked.prefix(Self.limit)); current = nil }
                }
            }
            AIGateBox(.roomSize, verb: other ? "Попробовать ещё раз" : "Продолжить", secondary: other) { _ in sizes.read(record.id) }
        }
        .padding(16).softCard()
    }

    // MARK: Размеры на снимке

    @ViewBuilder private func shots(_ record: RoomSizesRecord) -> some View {
        let all = images, now = min(photo, max(0, all.count - 1))
        if all.indices.contains(now) {
            VStack(alignment: .leading, spacing: 10) {
                SizePhoto(image: all[now], lines: lines(record, now), yard: record.reading?.yard?.photo ?? 0 == now ? record.reading?.yard?.box : nil,
                          yardTitle: record.reading?.yard.map { yardName($0.what) + " " + Units.length(record.yardSize ?? $0.metres) } ?? "")
                if all.count > 1 {
                    MaketSegments(selection: Binding(get: { now }, set: { photo = $0 }), items: all.indices.map { ($0, String(format: "Фото %lld".tr, $0 + 1), nil) }, fill: true)
                }
                if record.marks(photo: now).isEmpty {
                    Text(record.reading?.marks == nil ? "Размеры — в цифрах ниже." : "На этом снимке мерить нечего — размеры на другом фото.").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12).softCard()
        }
    }

    private func lines(_ record: RoomSizesRecord, _ photo: Int) -> [(mark: SizeMark, text: String, tone: PhotoMarks.Tone)] {
        record.marks(photo: photo).map { mark in
            let sure = record.isSure(mark), value = record.value(mark)
            let word: String? = mark.what == .window ? "окно".tr : mark.what == .door ? "дверь".tr : nil
            return (mark, [word, Units.length(value)].compactMap { $0 }.joined(separator: " "), sure ? .sure : .check)
        }
    }

    private func yardName(_ what: SizeYard.What) -> String {
        switch what {
        case .door: return "Дверь".tr
        case .socket: return "Розетка".tr
        case .a4: return "Лист А4".tr
        case .tile: return "Плитка".tr
        case .sill: return "Подоконник".tr
        case .switch: return "Выключатель".tr
        case .other: return "Мерка".tr
        }
    }

    // MARK: Чему верить

    /// Зелёное — можно строить план, жёлтое — проверить рулеткой: одно измеренное место поправляет и остальные.
    private func accuracy(_ record: RoomSizesRecord) -> some View {
        let weak = record.weakest
        return VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: weak.map { String(format: "Проверьте: %@".tr, $0.title.tr.lowercased()) } ?? "Размерам можно верить".tr)
                .font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(RoomSizesRecord.Side.allCases) { side in sideRow(record, side) }
            }
            yardRow(record)
            if let weak {
                MaketButtonRow {
                    MaketButton(title: "Померить сейчас", icon: "ruler", primary: false, fill: true) { measure(record.id, weak) }
                    MaketButton(title: "Вписать размер", icon: "pencil", primary: false, fill: true) { measuring = .side(weak) }
                }
                if refused {
                    MaketDisabledReason("Проверьте цифры: длина и ширина — от 0,8 м, высота — от 1,8 до 8 м", symbol: "exclamationmark.triangle")
                } else if record.tape != nil || record.checked.isEmpty {
                    Text(record.tape != nil ? "Остальные размеры уже подтянулись под измеренное." : "Измерьте одно место — остальные размеры подтянутся сами.").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func sideRow(_ record: RoomSizesRecord, _ side: RoomSizesRecord.Side) -> some View {
        let sure = record.isSure(side), checked = record.isChecked(side), spread = record.spread(side)
        return Button { Haptics.tap(); measuring = .side(side) } label: {
            HStack(spacing: 12) {
                Circle().fill(sure ? Theme.success : Theme.fill).frame(width: 14, height: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(side.title.tr).font(.headline).foregroundStyle(Theme.ink)
                    Text((checked ? "измерено вами" : sure ? "довольно точно" : "проверьте").tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                Text(verbatim: Units.length(record.metres(side)) + (checked || spread < 0.005 ? "" : " " + Units.tolerance(spread))).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                Image(systemName: "pencil").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            .padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Вписать размер по рулетке"))
    }

    /// По чему мерили; другая дверь — впишите её высоту, и всё пересчитается.
    @ViewBuilder private func yardRow(_ record: RoomSizesRecord) -> some View {
        if let yard = record.reading?.yard {
            Button { Haptics.tap(); measuring = .yard } label: {
                HStack(spacing: 12) {
                    Image(systemName: "ruler.fill").font(.headline).foregroundStyle(Theme.accent).frame(width: 24).accessibilityHidden(true)
                    Text(verbatim: String(format: "Мерили по вещи: %@, %@".tr, yardName(yard.what).lowercased(), Units.length(record.yardSize ?? yard.metres))).font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text("Другая").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.horizontal, 12).frame(minHeight: 36).quietPlate()
                }
                .frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        } else if record.reading?.marks != nil {
            Text("Двери и других знакомых вещей в кадре не нашли. С листом А4 на полу будет точнее.").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Рулетка камерой отдаёт один размер и возвращается сюда.
    private func measure(_ id: UUID, _ side: RoomSizesRecord.Side) {
        RulerAsk.next = RulerAsk(title: side.title.tr) { length in
            if change(id, { $0.measured(side, length) }) { Haptics.success() } else { refused = true; Haptics.warning() }
        }
        AppNavigator.shared.open(.ruler)
    }

    /// false — размер не подошёл, запись прежняя.
    private func change(_ id: UUID, _ edit: (inout RoomSizesRecord) -> Bool) -> Bool {
        var ok = false
        withAnimation(.snappy) { sizes.edit(id) { ok = edit(&$0) } }
        if ok { refused = false }
        return ok
    }

    @ViewBuilder private func number(_ item: Measuring) -> some View {
        if let record {
            switch item {
            case .side(let side):
                MaketNumberSheet(title: side.title.tr, hint: "по рулетке", initial: record.metres(side)) { value in change(record.id) { $0.measured(side, value) } }
            case .yard:
                MaketNumberSheet(title: (record.reading?.yard).map { yardName($0.what) } ?? "Мерка".tr, hint: "её настоящий размер", initial: record.yardSize ?? record.reading?.yard?.metres ?? 2) { value in
                    change(record.id) { $0.measuredYard(value) }
                }
            }
        }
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

    /// «Стена А · 1,45 × 1,5 м · от угла 0,80 м».
    private func place(_ draft: MaketOpeningDraft) -> String {
        [MaketWalls.title(draft.wall), MaketMeasureText.size(draft.width, draft.height), String(format: "от угла %@".tr, Units.length(draft.offset))].joined(separator: " · ")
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

    // MARK: Название

    private func fields(_ record: RoomSizesRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Название").font(.subheadline).foregroundStyle(Theme.muted)
            TextField("Комната", text: Binding(get: { sizes.record(record.id)?.name ?? "" }, set: { sizes.rename(record.id, $0) })).focused($typing).font(.headline)
                .padding(.horizontal, 12).frame(minHeight: 48).fieldSurface(12)
                .accessibilityLabel(Text("Название"))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

/// Снимок с размерами: зелёные и жёлтые линии на своих местах и рамка вокруг мерки.
private struct SizePhoto: View {
    let image: UIImage
    let lines: [(mark: SizeMark, text: String, tone: PhotoMarks.Tone)]
    let yard: [Double]?
    let yardTitle: String
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                GeometryReader { box in
                    MarksOverlay(lines: placed(box.size), fills: frame(box.size)).opacity(shown ? 1 : 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .frame(maxWidth: .infinity).frame(maxHeight: 420)
            .onAppear { withAnimation(still ? nil : .easeOut(duration: 0.6).delay(0.2)) { shown = true } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "Размеры на фото".tr + ": " + lines.map(\.text).joined(separator: ", ")))
    }

    private static let ids = (0..<8).map { _ in UUID() }

    private func placed(_ size: CGSize) -> [PhotoMarks.Line] {
        lines.enumerated().map { index, line in
            PhotoMarks.Line(id: Self.ids[index % 8], a: CGPoint(x: line.mark.from[0] * size.width, y: line.mark.from[1] * size.height),
                            b: CGPoint(x: line.mark.to[0] * size.width, y: line.mark.to[1] * size.height), text: line.text, tone: line.tone)
        }
    }

    private func frame(_ size: CGSize) -> [MarksOverlay.Fill] {
        guard let yard, yard.count == 4 else { return [] }
        let x0 = yard[0] * size.width, y0 = yard[1] * size.height, x1 = x0 + yard[2] * size.width, y1 = y0 + yard[3] * size.height
        return [MarksOverlay.Fill(corners: [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)], isGap: true, text: yardTitle)]
    }
}

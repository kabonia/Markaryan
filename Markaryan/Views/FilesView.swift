import SwiftUI

// MARK: - «Фото и файлы», «Мои файлы», «Мои рендеры» — один экран
// Из объекта — «Фото и файлы» (сначала этот объект), из «Профиля» — «Мои файлы» (сначала все), из «Дизайна» — «Мои рендеры»
// (сразу полка рендеров). Что лежит в списке и чьё — Core/FilesLibrary.swift, читает и удаляет — `FilesCenter`.
// Одну вещь открывает место `.file(ключ)`: ключ — `FileEntry.id`.

struct FilesView: View {
    enum Door { case object, mine, pictures }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @Environment(\.horizontalSizeClass) private var width
    @StateObject private var files = FilesCenter()
    /// Что телефон увидел на снимках и ответ Ники, если искала она.
    @ObservedObject private var sight = PhotoSight.shared
    @ObservedObject private var desk = PhotoSearchDesk.shared
    @StateObject private var asked = PhotoAsk()

    private let door: Door
    /// Вещь, которую просили открыть; берётся один раз.
    @State private var wanted: String?
    @State private var all: Bool
    @State private var shelf: FileShelf?
    @State private var room: UUID?
    @State private var search = ""
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var minorOpen = false

    @State private var cover: FileCover?
    @State private var step: FileStep?
    @State private var renaming: FileEntry?
    @State private var newName = ""
    @State private var share: ShareBundle?
    @State private var source: PhotoSource?
    @State private var adding: PhotoBatch?
    @State private var spot = PhotoSpot()
    /// «Из файла» на полке 3D‑моделей.
    @State private var importing = false

    /// `open` — номер вещи или имя раздела «Моих файлов» («videos»): сразу его полка.
    init(_ door: Door = .object, shelf: FileShelf? = nil, open wanted: String? = nil) {
        self.door = door
        let section = wanted.flatMap { MyFiles.Section(rawValue: $0) }
        let first: FileShelf? = section.map { $0 == .videos ? .walks : .pictures } ?? shelf ?? (door == .pictures ? .pictures : nil)
        _shelf = State(initialValue: first)
        _wanted = State(initialValue: section == nil ? wanted : nil)
        _all = State(initialValue: door == .mine)
    }

    // MARK: Что показываем

    private var object: UUID? { store.activeProjectID }
    private var scope: FilesScope { object.flatMap { all ? nil : .object($0) } ?? .all }
    /// Комнаты и стены знаем только у открытого объекта.
    private var inObject: Bool { scope != .all }

    private var title: String {
        switch door {
        case .object: return "Фото и файлы"
        case .mine: return "Мои файлы"
        case .pictures: return "Мои рендеры"
        }
    }

    var body: some View {
        page
            .task {
                files.load(store)
                if let asked = desk.shelf { (shelf, desk.shelf) = (asked, nil) }
            }
            .task(id: store.projectPhotos.count) { if door == .object { sight.look(store) } }
            .onChange(of: desk.wanted, initial: true) { _, query in take(query) }
            .onChange(of: files.entries, initial: true) { _, entries in openWanted(entries) }
            .onChange(of: files.loaded) { _, _ in openWanted(files.entries) }
            .onChange(of: store.activeProjectID) { _, _ in room = nil; stopSelecting() }
            .photoSource($source, limit: 10) { picked in adding = PhotoBatch(photos: picked, spot: spot) }
            .modifier(FilesWindows(files: files, cover: $cover, step: $step, adding: $adding, share: $share, renaming: $renaming, name: $newName))
            .modelImport($importing) { key in step = .imported(key) }
    }

    private var page: some View {
        let counts = FilesLibrary.counts(files.entries, scope: scope, room: room)
        let list = shown
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if files.loaded { chips(counts) }
                content(list)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            header(list)
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen(title)
        .modifier(PinnedBar(shown: selecting || mainAction != nil) { if selecting { selectBar(list) } else { mainBar } })
    }

    /// Список; ищут — сначала снимки, на которых это видно, потом то, что нашлось по словам.
    private var shown: [FileEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = FilesLibrary.list(files.entries, scope: scope, shelf: shelf, room: room, search: search)
        guard !query.isEmpty, inObject else { return plain }
        let ids = asked.answer.flatMap { $0.query == query ? $0.photos : nil } ?? sight.find(query, store: store)
        let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let photos = FilesLibrary.list(files.entries, scope: scope, shelf: shelf, room: room).filter { $0.photo.map { order[$0] != nil } ?? false }
            .sorted { a, b in (a.photo.flatMap { order[$0] } ?? 0) < (b.photo.flatMap { order[$0] } ?? 0) }
        let found = Set(photos.map(\.id))
        return photos + plain.filter { !found.contains($0.id) }
    }

    /// Ника нашла фото по просьбе: вся полка объекта и её слова в поле.
    private func take(_ query: String?) {
        guard door == .object, let query, !query.isEmpty else { return }
        desk.wanted = nil
        shelf = nil
        room = nil
        all = false
        search = query
        sight.look(store)
    }

    // MARK: Верх

    private func header(_ list: [FileEntry]) -> some View {
        VStack(spacing: 8) {
            MaketTopBar(title: title.tr, subtitle: inObject ? store.projectDisplayName : "", trailingCaption: selecting ? "Отмена" : "Выбрать",
                        trailingAction: toggleSelecting, back: { dismiss() }) { EmptyView() }
            if object != nil, files.loaded {
                PillSegmented(selection: $all.animation(.snappy), segments: [PillSegment("Этот объект", value: false), PillSegment("Все объекты", value: true)], style: .neutral)
                    .onChange(of: all) { _, _ in room = nil; stopSelecting() }
            }
        }
    }

    private func chips(_ counts: [FileShelf: Int]) -> some View {
        let shown = shelves(counts)
        return VStack(alignment: .leading, spacing: 12) {
            // Файлов ещё нет — выбирать не из чего: одинокое «Все» только занимало место.
            if !shown.isEmpty {
                ScrollViewReader { strip in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("Все", counts.values.reduce(0, +), nil)
                            ForEach(shown) { item in chip(item.title, counts[item] ?? 0, item).id(item) }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollClipDisabled()
                    .onChange(of: shelf, initial: true) { _, now in if let now { withAnimation(.snappy) { strip.scrollTo(now, anchor: .center) } } }
                }
            }
            if inObject, !store.floorPlans.isEmpty { roomMenu }
            if inObject, !store.projectPhotos.isEmpty { PhotoSearchField(search: $search) } else if !search.isEmpty || FilesLibrary.list(files.entries, scope: scope).count > 12 { searchField }
        }
    }

    /// Пустые полки не мешают; «Скрытые работы» у объекта с комнатами видны всегда: их снимают, пока стены открыты.
    private func shelves(_ counts: [FileShelf: Int]) -> [FileShelf] {
        FileShelf.allCases.filter { item in
            counts[item] != nil || item == shelf || (item == .hidden && inObject && !store.floorPlans.isEmpty)
        }
    }

    private func chip(_ title: String, _ count: Int, _ value: FileShelf?) -> some View {
        let on = shelf == value
        return Button { Haptics.selection(); withAnimation(.snappy) { shelf = value }; selected = [] } label: {
            HStack(spacing: 6) {
                Text(title.tr).font(.subheadline.weight(.semibold))
                if count > 0 { Text(verbatim: "\(count)").font(.subheadline).monospacedDigit() }
            }
            .padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var roomMenu: some View {
        Menu {
            Button("Все комнаты") { room = nil }
            ForEach(store.floorPlans) { plan in Button(plan.name.tr) { room = plan.id } }
        } label: {
            HStack(spacing: 6) {
                Text(roomName(room) ?? "Все комнаты".tr).font(.headline).foregroundStyle(Theme.ink)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Комната"))
        .accessibilityValue(Text(verbatim: roomName(room) ?? "Все комнаты".tr))
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField("Найти в файлах", text: $search).font(.body).submitLabel(.search)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                    .accessibilityLabel(Text("Стереть"))
            }
        }
        .padding(.leading, 14).padding(.trailing, search.isEmpty ? 14 : 0).frame(minHeight: 48).fieldSurface(14)
    }

    // MARK: Середина

    @ViewBuilder private func content(_ list: [FileEntry]) -> some View {
        if !files.loaded {
            HStack(spacing: 10) {
                ProgressView()
                Text("Собираем файлы…").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
        } else if !search.isEmpty, list.isEmpty {
            nothing
        } else if !search.isEmpty, inObject {
            section(String(format: "Нашлось: %lld".tr, list.count), list, in: list)
        } else if shelf == .hidden, inObject, search.isEmpty, !store.floorPlans.isEmpty {
            HiddenWorkRooms(plans: store.floorPlans.filter { room == nil || $0.id == room }, entries: list, showLoose: room == nil,
                            shoot: { shoot(PhotoSpot(room: $0, wall: $1, hidden: true)) }) { show($0, in: list) }
        } else if list.isEmpty {
            empty
            if shelf == .pictures, inObject { roomsWithoutPictures(list) }
        } else if shelf == .pictures, inObject, search.isEmpty {
            byRooms(list)
        } else {
            ForEach(FilesLibrary.days(list.filter { !$0.minor }), id: \.day) { group in
                section(dayTitle(group.day), group.entries, in: list)
            }
            minors(list)
        }
    }

    /// По словам и узнанному — ничего: Ника может посмотреть последние снимки сама, с ценой на кнопке.
    @ViewBuilder private var nothing: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let photos = store.projectPhotos.filter { room == nil || $0.roomID == room }.sorted { $0.date > $1.date }
        MaketEmptyState.nothingFound(search)
        if inObject, sight.left > 0 {
            Text(String(format: "Телефон ещё смотрит снимки: осталось %lld".tr, sight.left)).captionStyle()
        } else if inObject, !photos.isEmpty, asked.answer?.query != query {
            AIGateBox(.photoQuestion, verb: "Пусть посмотрит Ника", busyVerb: "Ника смотрит…", asks: false) { _ in try await asked.ask(query, photos: photos, store: store) }
            if photos.count > PhotoSight.sheetLimit { Text(String(format: "Посмотрит последние снимки: %lld. Нужны старые — выберите комнату.".tr, PhotoSight.sheetLimit)).captionStyle() }
        }
    }

    /// Рендеры объекта — по комнатам; ниже — комнаты, у которых картинки ещё нет.
    @ViewBuilder private func byRooms(_ list: [FileEntry]) -> some View {
        ForEach(FilesLibrary.rooms(list.filter { !$0.minor }, order: store.floorPlans.map(\.id)), id: \.room) { group in
            section(roomName(group.room) ?? "Без комнаты".tr, group.entries, in: list, room: group.room)
        }
        minors(list)
        if room == nil { roomsWithoutPictures(list) }
    }

    @ViewBuilder private func section(_ title: String, _ entries: [FileEntry], in list: [FileEntry], room: UUID? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let room {
                SectionHeader(title, actionTitle: "Открыть комнату", inCard: true) { open(.room(room, .design)) }
            } else {
                SectionHeader(title, inCard: true)
            }
            FileGroup(entries: entries, ownerName: scope == .all ? { ownerName($0) } : nil, selected: selecting ? selected : nil, large: shelf == .pictures,
                      open: { tap($0, in: list) }) { entryMenu($0) }
        }
    }

    /// Рендеры прогулок лежат и внутри самих прогулок: одной строкой в конце, чтобы не закрывать остальное.
    @ViewBuilder private func minors(_ list: [FileEntry]) -> some View {
        let minor = list.filter(\.minor)
        if !minor.isEmpty {
            let alone = minor.count == list.count, shown = minorOpen || alone
            if !alone {
                Button { Haptics.selection(); withAnimation(.snappy) { minorOpen.toggle() } } label: {
                    HStack(spacing: 8) {
                        Text("Рендеры прогулок").font(.headline).foregroundStyle(Theme.ink)
                        Text(verbatim: "\(minor.count)").font(.subheadline).foregroundStyle(Theme.muted)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).rotationEffect(.degrees(shown ? 180 : 0)).foregroundStyle(Theme.ink)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 52).softCard()
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityHint(Text(shown ? "Свернуть" : "Показать"))
            }
            if shown {
                FileGroup(entries: minor, ownerName: nil, selected: selecting ? selected : nil, open: { tap($0, in: list) }) { entryMenu($0) }
            }
        }
    }

    @ViewBuilder private func roomsWithoutPictures(_ list: [FileEntry]) -> some View {
        let bare = store.floorPlans.filter { plan in !list.contains { $0.room == plan.id } }
        if !bare.isEmpty {
            SectionHeader("Пока без рендера", inCard: true)
            MaketActionGroup {
                ForEach(bare) { plan in
                    MaketActionRow(symbol: "wand.and.stars", title: plan.name.tr, detail: Units.area(plan.area, digits: 1),
                                   separator: plan.id != bare.last?.id, clip: "render") { open(.room(plan.id, .design)) }
                        .overlay(alignment: .leading) {
                            if width == .regular {
                                MaketRoomPicture(planID: plan.id, maxPixel: 300).frame(width: 48, height: 48).background(Theme.panelRaised)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).allowsHitTesting(false)
                            }
                        }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        switch shelf {
        case .hidden:
            MaketEmptyState(symbol: "square.3.layers.3d", title: "Скрытых работ пока нет",
                            text: "Снимайте трубы, провода и гидроизоляцию, пока их не закрыли, — с привязкой к комнате и стене.")
        case .pictures:
            MaketEmptyState(clip: "render", title: "Рендеров пока нет", text: "Сделайте дизайн комнаты — картинки появятся здесь.")
        case .walks:
            MaketEmptyState(clip: "tour", title: "Прогулок пока нет", text: "Пройдите по своей квартире в 3D и снимите ролик.",
                            button: "Сделать прогулку", icon: "figure.walk") { open(.walk) }
        case .panoramas:
            MaketEmptyState(clip: "tour", title: "Фото 360° пока нет", text: "Откройте прогулку и выберите «Фото 360°» — комнаты станут как на фотографии.",
                            button: "Сделать прогулку", icon: "figure.walk") { open(.walk) }
        case .models:
            MaketEmptyState(symbol: "rotate.3d", title: "3D‑моделей пока нет", text: "Снимите предмет камерой или загрузите модель из файла.")
        case .checks:
            MaketEmptyState(clip: "quotecheck", title: "Проверок пока нет", text: "Снимите смету мастера — скажем, где дорого и что забыли.",
                            button: "Проверить смету мастера", icon: "checklist.checked") { open(.quoteCheck) }
        case nil where mainAction == nil && object != nil:
            MaketEmptyState(symbol: "camera", title: "Пока нет фото", text: "Фото снимают в объекте — они лягут по дням и комнатам.", button: "Открыть этот объект", icon: "folder") {
                withAnimation(.snappy) { all = false }
            }
        case nil where mainAction == nil:
            MaketEmptyState(symbol: "camera", title: "Пока нет фото", text: "Фото снимают в объекте — они лягут по дням и комнатам.", button: "Мои объекты", icon: "folder") { open(.objects) }
        case .photos, nil:
            MaketEmptyState(symbol: "camera", title: "Пока нет фото", text: "Снимайте ход работ кнопкой внизу — фото лягут по дням и комнатам.")
        }
    }

    // MARK: Низ

    private enum MainAction { case photo, design, model }

    /// Главная кнопка полки; на пустых «Прогулках», «Фото 360°» и «Проверках» она внутри пустого места.
    private var mainAction: MainAction? {
        switch shelf {
        case .photos, .hidden: return .photo
        case nil: return door == .mine && all ? nil : .photo
        case .pictures: return .design
        case .models: return .model
        case .walks, .panoramas, .checks: return nil
        }
    }

    @ViewBuilder private var mainBar: some View {
        switch mainAction {
        case .photo:
            MaketButtonRow {
                if PhotoSource.hasCamera { MaketButton(title: "Снять", icon: "camera") { shoot(PhotoSpot(room: room, hidden: shelf == .hidden)) } }
                MaketButton(title: "Из галереи", icon: "photo", primary: !PhotoSource.hasCamera) {
                    spot = PhotoSpot(room: room, hidden: shelf == .hidden)
                    source = .gallery
                }
            }
            if shelf == .hidden, inObject, files.entries.contains(where: { $0.kind == .hidden && $0.objects == object.map { [$0] } }) {
                Button { open(.sendFile("act")) } label: { SecondaryActionLabel(title: "Акт скрытых работ · PDF", icon: "doc.text") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        case .design:
            PrimaryButton(title: "Сделать дизайн", icon: "wand.and.stars") { open(room.map { .room($0, .design) } ?? .roomDesign) }
        case .model:
            MaketButtonRow {
                MaketButton(title: "Снять предмет", icon: "rotate.3d") { open(.item3D) }
                MaketButton(title: "Из файла", icon: "doc", primary: false) { importing = true }
            }
        case nil: EmptyView()
        }
    }

    private func shoot(_ next: PhotoSpot) {
        spot = next
        source = PhotoSource.hasCamera ? .camera : .gallery
    }

    @ViewBuilder private func selectBar(_ list: [FileEntry]) -> some View {
        let picked = list.filter { selected.contains($0.id) }
        MaketButtonRow {
            MaketButton(title: picked.isEmpty ? "Отправить" : String(format: "Отправить · %lld".tr, picked.count), icon: "paperplane") { send(picked) }
                .disabled(picked.isEmpty)
            Button {
                Haptics.tap()
                picked.forEach(files.remove)
                stopSelecting()
            } label: { MaketButtonFace(title: "Удалить", icon: "trash", kind: .danger) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(picked.isEmpty)
        }
        if picked.isEmpty { MaketDisabledReason("Отметьте файлы") }
    }

    private func toggleSelecting() { if selecting { stopSelecting() } else { startSelecting() } }
    private func startSelecting() { withAnimation(.snappy) { selecting = true; selected = [] } }
    private func stopSelecting() { withAnimation(.snappy) { selecting = false; selected = [] } }

    // MARK: Дела с вещью

    @ViewBuilder private func entryMenu(_ entry: FileEntry) -> some View {
        Button { show(entry, in: [entry]) } label: { Label("Открыть", systemImage: "arrow.up.forward") }
        Button { send([entry]) } label: { Label("Отправить", systemImage: "paperplane") }
        if entry.canRename { Button { newName = entry.title; renaming = entry } label: { Label("Переименовать", systemImage: "pencil") } }
        if let room = entry.room, store.floorPlans.contains(where: { $0.id == room }) {
            Button { open(.room(room, .design)) } label: { Label("Открыть комнату", systemImage: "square.split.bottomrightquarter") }
        }
        if FilesCenter.isLinked(entry) { Button { files.takeOut(entry) } label: { Label("Убрать из объекта", systemImage: "minus.circle") } }
        Button(role: .destructive) { files.remove(entry) } label: { Label("Удалить", systemImage: "trash") }
    }

    private func tap(_ entry: FileEntry, in list: [FileEntry]) {
        guard selecting else { show(entry, in: list); return }
        Haptics.selection()
        if selected.contains(entry.id) { selected.remove(entry.id) } else { selected.insert(entry.id) }
    }

    private func send(_ entries: [FileEntry]) {
        let urls = entries.flatMap(FileSending.files)
        guard !urls.isEmpty else {
            HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "files-send", title: "Отправлять пока нечего".tr,
                                               text: "Откройте и доделайте: файл появится, когда будет результат.".tr, buttons: [], at: Date()))
            return
        }
        share = ShareBundle(urls: urls)
        stopSelecting()
    }

    /// Открыть вещь так, как её делали: снимок — просмотром, проверку — её разбором, цены — их экраном.
    private func show(_ entry: FileEntry, in list: [FileEntry]) {
        Haptics.tap()
        switch entry.kind {
        case .photo, .hidden:
            guard let photo = entry.photo else { return }
            let same = list.filter { $0.kind == .photo || $0.kind == .hidden }
            cover = .photo(photo, FilesLibrary.sorted(same).compactMap(\.photo))
        case .picture, .snapshot, .frame, .video: cover = .files(entry.id, FileCover.pictures(list, with: entry))
        case .house, .walk, .panorama, .presentation: cover = .entry(entry)
        case .design: step = entry.record.map { .design($0) }
        case .model: step = entry.data == .importedModel ? .imported(entry.key) : .model(entry.key)
        case .quote: step = entry.record.map { .quote($0) }
        case .count: step = entry.record.map { .count($0) }
        case .sizes: step = entry.record.map { .sizes($0) }
        case .prices:
            guard let id = entry.record else { return }
            if let kind = MaterialPrices.shared.records[id]?.calculator { open(.calculator(kind)) } else { inside(entry) { open(.materialsRoom(id)) } }
        case .market: inside(entry) { if let room = entry.room { open(.priceRoom(room)) } }
        case .estimate: open(.savedEstimate(entry.key))
        }
    }

    /// Комната другого объекта: сначала открываем её объект и говорим об этом.
    private func inside(_ entry: FileEntry, _ run: @escaping () -> Void) {
        if let owner = entry.objects.first, owner != store.activeProjectID {
            store.selectProject(owner)
            UndoCenter.shared.saved(String(format: "Открыт объект «%@»".tr, store.objectName(owner) ?? ""))
        }
        run()
    }

    /// Просили открыть одну вещь: как только она нашлась. Прочитали всё, а её нет — удалена.
    private func openWanted(_ entries: [FileEntry]) {
        guard let id = wanted else { return }
        if let entry = FilesLibrary.find(entries, id) {
            wanted = nil
            show(entry, in: [entry])
        } else if files.loaded {
            wanted = nil
            HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "file-gone", title: "Этого файла больше нет".tr,
                                               text: "Его удалили. Оплаченное лежит в «Удалённых» — в истории кредитов.".tr, buttons: [], at: Date()))
        }
    }

    // MARK: Слова

    private func roomName(_ id: UUID?) -> String? { id.flatMap { id in store.floorPlans.first { $0.id == id }?.name.tr } }
    private func ownerName(_ entry: FileEntry) -> String { store.objectName(entry.objects.first) ?? "Без объекта".tr }

    private func dayTitle(_ day: Date) -> String {
        guard day > Date(timeIntervalSince1970: 0) else { return "Дата неизвестна".tr }
        if Calendar.current.isDateInToday(day) { return "Сегодня".tr }
        if Calendar.current.isDateInYesterday(day) { return "Вчера".tr }
        let year = Calendar.current.isDate(day, equalTo: Date(), toGranularity: .year)
        return year ? day.formatted(.dateTime.day().month(.wide)) : day.formatted(.dateTime.day().month(.wide).year())
    }
}

/// Окна экрана файлов — отдельно от него: одной цепочкой компилятор Xcode их не осиливает.
private struct FilesWindows: ViewModifier {
    let files: FilesCenter
    @Binding var cover: FileCover?
    @Binding var step: FileStep?
    @Binding var adding: PhotoBatch?
    @Binding var share: ShareBundle?
    @Binding var renaming: FileEntry?
    @Binding var name: String

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $cover) { item in FileCoverView(cover: item, files: files) }
            .navigationDestination(item: $step) { item in item.screen }
            .sheet(item: $adding) { batch in PhotoTagSheet(batch: batch) }
            .sheet(item: $share) { bundle in ActivityShareSheet(items: bundle.urls) }
            .alert("Новое название", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Название", text: $name)
                Button("Сохранить") { if let entry = renaming { files.rename(entry, to: name) } }
                Button("Отмена", role: .cancel) {}
            }
    }
}

// MARK: - Куда открывается

/// Во весь экран поверх списка.
enum FileCover: Identifiable {
    case photo(UUID, [UUID])
    case files(String, [FileEntry])
    case entry(FileEntry)

    var id: String {
        switch self {
        case .photo(let id, _): return id.uuidString
        case .files(let id, _): return id
        case .entry(let entry): return entry.id
        }
    }

    /// Что листать рядом с картинкой: картинки того же списка; ролик смотрят один.
    static func pictures(_ list: [FileEntry], with entry: FileEntry) -> [FileEntry] {
        guard !entry.isVideo else { return [entry] }
        let same = list.filter { [.picture, .snapshot, .frame].contains($0.kind) && $0.minor == entry.minor }
        return same.contains { $0.id == entry.id } ? same : [entry]
    }
}

struct FileCoverView: View {
    let cover: FileCover
    @ObservedObject var files: FilesCenter

    var body: some View {
        switch cover {
        case .photo(let id, let among): MaketPhotoViewer(photoID: id, among: among)
        case .files(let id, let entries): FileViewer(shown: id, among: entries, files: files)
        case .entry(let entry): whole(entry)
        }
    }

    @ViewBuilder private func whole(_ entry: FileEntry) -> some View {
        switch entry.data {
        case .walk: walk(entry)
        case .live360: PanoramaPager(entry)
        case .panorama:
            if let item = PanoramaStore.list().first(where: { $0.id.uuidString == entry.key }) { PanoramaScreen(item: item) } else { gone(entry) }
        case .presentation: ResultScreen(address: ResultAddress(.presentation, id: entry.key))
        default: gone(entry)
        }
    }

    /// Прогулка: есть ролик — он, иначе её рендеры. Рендеры дома снаружи — тем же просмотром.
    @ViewBuilder private func walk(_ entry: FileEntry) -> some View {
        let frames = PhotoTourStore.load(entry.key) ?? []
        if entry.isVideo, let video = entry.file {
            CineWalkScreen(video: video, track: CineWalkStore.track(entry.key), map: nil, frames: frames, title: entry.title, key: entry.key,
                           exterior: entry.kind == .house)
        } else if !frames.isEmpty {
            PhotoTourScreen(frames: frames, map: nil, title: entry.title)
        } else { gone(entry) }
    }

    private func gone(_ entry: FileEntry) -> some View { FileViewer(shown: entry.id, among: [entry], files: files) }
}

/// Следующей страницей: «Назад» — в список.
enum FileStep: Hashable, Identifiable {
    case design(UUID), model(String), imported(String), quote(UUID), count(UUID), sizes(UUID)
    var id: Self { self }

    @MainActor @ViewBuilder var screen: some View {
        switch self {
        case .design(let id): PhotoDesignView(open: id)
        case .model(let key):
            if let item = PhotoScanStore.item(key) { PhotoModelView(item: item) } else {
                MaketEmptyState(symbol: "rotate.3d", title: "Модель не открылась", text: "Снимите предмет ещё раз.", page: true)
            }
        case .imported(let key): ImportedModelScreen(key: key)
        case .quote(let id): QuoteCheckView(open: id)
        case .count(let id): PhotoCountView(open: id)
        case .sizes(let id): PhotoRoomView(open: id)
        }
    }
}

/// Что уходит по «Отправить»: файл, все рендеры прогулки, а у проверок и расчётов — их словами.
@MainActor enum FileSending {
    static func files(_ entry: FileEntry) -> [URL] {
        let own = FilesLibrary.outgoing(entry)
        if !own.isEmpty { return own }
        guard let text = text(entry) else { return entry.preview.map { [$0] } ?? [] }
        let name = entry.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(String(name.prefix(60)) + ".txt")
        return (try? text.write(to: url, atomically: true, encoding: .utf8)) == nil ? [] : [url]
    }

    private static func text(_ entry: FileEntry) -> String? {
        guard let id = entry.record else { return nil }
        let words: String?
        switch entry.kind {
        case .quote: words = QuoteChecks.shared.record(id).flatMap { $0.isDraft ? nil : $0.report(.app) }
        case .count: words = SavedResults.load(PhotoCountRecord.self, id).flatMap { $0.isDraft ? nil : $0.report(.app) }
        case .sizes: words = PhotoSizes.shared.record(id).flatMap { $0.isDraft ? nil : [$0.name, $0.headline(.app)].filter { !$0.isEmpty }.joined(separator: "\n") }
        case .prices: words = MaterialPrices.shared.records[id].map { priced($0.prices.entries.values.map(\.row), entry) }
        default: words = nil
        }
        return words.map { $0 + "\n\n" + Brand.shareFooter }
    }

    private static func priced(_ rows: [MarketEstimateRow], _ entry: FileEntry) -> String {
        var lines = [entry.title, entry.note, ""]
        for row in rows.sorted(by: { $0.name < $1.name }) {
            let price = row.typical.map { CalculationEngine.money($0) } ?? "нет цены".tr
            lines.append("• " + row.name.trNumbers + ": " + price + (row.unit.map { "/" + $0.tr } ?? ""))
        }
        return lines.joined(separator: "\n")
    }
}

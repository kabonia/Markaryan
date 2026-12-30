import SwiftUI
import Combine
import PhotosUI
import Photos
import ImageIO
import CoreImage
import CoreImage.CIFilterBuiltins

/// «Дизайн по фото»: снимок любой части дома — ИИ делает новый дизайн или меняет только то, что написали. Порядок на экране:
/// фото → что на нём и стиль → результат. Рисует приложение, а не экран (`PhotoDesignCenter`): ушли и вернулись — видно ход.
/// Каждый вариант сохраняется сам и открывается снова бесплатно.
struct PhotoDesignView: View {
    /// С чего начать сразу: кнопки «Сфотографировать комнату» и «Из галереи» на вкладке «Дизайн».
    enum Start { case camera, gallery }

    /// Что открыть вместе с экраном (место «Дизайн по фото» одно, без параметров). Берётся один раз.
    struct Entry {
        var start: Start?
        /// Стиль, выбранный в «Идеях».
        var style: DesignStyle?
        /// Из какой комнаты пришли: готовая картинка вернётся в неё.
        var room: UUID?
        /// Сохранённый дизайн из «Моих рендеров».
        var record: UUID?
    }
    @MainActor static var next = Entry()
    @MainActor static var startWith: Start? {
        get { next.start }
        set { next.start = newValue }
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var center = PhotoDesignCenter.shared
    @ObservedObject private var network = AppNetwork.shared

    private let entry: Entry?
    /// Стиль, выбранный заранее; `open` — сохранённый дизайн (`PhotoDesignRecord.id`).
    init(initialStyle: DesignStyle? = nil, open record: UUID? = nil, room: UUID? = nil) {
        entry = initialStyle == nil && record == nil && room == nil ? nil : Entry(style: initialStyle, room: room, record: record)
    }

    @State private var loaded = false
    /// Проверяем связь с ИИ по кнопке «Повторить».
    @State private var checking = false
    /// Готовая картинка вернётся в эту комнату.
    @State private var planID: UUID?
    @State private var source: UIImage?
    @State private var record: PhotoDesignRecord?
    @State private var results: [UIImage] = []
    @State private var shown = 0
    @State private var choice = PhotoDesignChoice(keep: Set([PhotoDesignKeep.openings, .pipes].map(\.rawValue)))
    /// Выбор, с которым сделан последний вариант: поменяли — главная кнопка снова рисует.
    @State private var made: PhotoDesignChoice?
    @State private var correction = ""
    /// Последняя правка словами: не вышло — текст возвращается в поле.
    @State private var sentFix: String?
    /// Картинку просили, а она не дошла: приложение закрыли или пропала связь.
    @State private var missed = false
    /// Фото осветлили: это уже другой снимок, прежний оплаченный ответ к нему не подходит.
    @State private var lighter = false
    @State private var library: [PhotoDesignRecord] = []
    @State private var confirmDelete: PhotoDesignRecord?
    /// Не ИИ: фото не открылось, нет доступа к «Фото». Русский ключ или готовый текст.
    @State private var problem: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showGallery = false
    @State private var captured: UIImage?
    @State private var shareFile: SharedFile?
    @State private var sending = false
    @State private var viewing: PhotoSheetItem?
    @State private var savedToPhotos = false
    @State private var savedToFiles = false
    @State private var materials: [MaterialReference] = []
    @State private var moreSettings = false
    @StateObject private var task = AITask()
    /// Картинка только что нарисована: шторка один раз открывается сама.
    @State private var fresh = false
    /// Проверка фото до платного вызова: тёмное, пересвеченное, смазанное, маленькое.
    @State private var quality: PhotoQuality.Report?
    @State private var checkingQuality = false
    @State private var qualityAccepted = false
    @State private var qualityNudge = 0
    @AppStorage("photoDesign.mode") private var savedMode = ""
    @AppStorage("photoDesign.style") private var savedStyle = ""
    /// Лента вариантов: −1 — «Как сейчас», дальше — варианты.
    @State private var page = 0
    /// Шторка вместо ленты.
    @State private var curtain = true
    /// Цена комнаты в каждом стиле; площадь — из комнаты или обычная, её поправляют.
    @State private var quotes: [String: StyleQuote] = [:]
    @State private var area: Double?
    @State private var askArea = false
    /// Вещи на показанной картинке — их нажимают.
    @State private var things: [PhotoThing] = []
    @State private var thing: PhotoThing?
    /// Просьбу «стены зелёные» выполняет сам iPhone.
    @State private var painting = false
    @State private var voting = false
    @State private var alive: AlivePicture?

    private static let top = "now", picture = "picture", check = "quality"

    private var style: DesignStyle? { choice.style.flatMap { id in DesignStyle.all.first { $0.id == id } } }
    private var styleBinding: Binding<DesignStyle?> {
        Binding(get: { style }, set: { choice.style = $0?.id; if let id = $0?.id { savedStyle = id } })
    }
    private var plan: FloorPlan? { planID.flatMap { id in store.floorPlans.first { $0.id == id } } }
    private var current: UIImage? { results.indices.contains(shown) ? results[shown] : nil }
    private var run: PhotoDesignCenter.Run? { record.flatMap { center.runs[$0.id] } }
    private var failure: String? {
        guard let record, run == nil else { return nil }
        return center.failures[record.id] ?? (missed ? "Картинку не успели получить. Нажмите «Повторить»: за нарисованную второй раз не платите." : nil)
    }
    private var step: PhotoDesignStep {
        .now(hasPhoto: source != nil, drawing: run != nil || painting, results: results.count, made: made, choice: full, kept: keptShown)
    }
    /// Выбор вместе с материалами — их держит свой раздел экрана.
    private var full: PhotoDesignChoice {
        var value = choice
        value.materials = materials.map(\.mark)
        return value
    }

    var body: some View {
        let _ = task.now("Дизайн по фото".tr, price: recolours ? .free : (fixes ? gate(1) : gate).price,
                         blocked: source == nil ? "Сначала сфотографируйте комнату" : fixes ? nil : missing ?? (asksQuality ? "Сначала ответьте на замечание к фото" : nil), running: run != nil) { asked() }
        ScrollViewReader { proxy in
            ScrollView {
                if let source { if run == nil { stage(source).id(Self.picture) } } else { hero }
                VStack(alignment: .leading, spacing: 14) {
                    if let source { work(source) } else { start }
                }
                .padding(.horizontal, 20).padding(.top, source == nil ? 0 : 12).padding(.bottom, 20)
                .readableWidth()
            }
            .ignoresSafeArea(.container, edges: run == nil ? .top : [])
            .scrollDismissesKeyboard(.interactively)
            // Кнопка внизу, а ход, картинка и ошибка — вверху: экран сам едет к ним.
            .onChange(of: run == nil) { _, _ in toTop(proxy) }
            .onChange(of: failure) { _, now in if now != nil { toTop(proxy) } }
            .onChange(of: record?.id) { _, _ in toTop(proxy) }
            // Перекрасили стены или пришёл новый вариант — он наверху.
            .onChange(of: results.count) { old, now in if now > old, run == nil { toTop(proxy) } }
            // Предупреждение о фото — выше кнопки: без ответа на него она не рисует.
            .onChange(of: qualityNudge) { _, _ in withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.check, anchor: .center) } }
        }
        .screenBackground()
        .maketPinned { bar }
        // Снимок — во всю ширину под шапкой; название нужно, только пока ИИ рисует.
        .pageTitle(run == nil ? "" : "Дизайн по фото".tr).helperScreen("Дизайн по фото")
        // Картинка уже есть — сказанное Нике правит её, а не задание для новой.
        .aiTask(task, words: results.isEmpty ? $choice.wishes : $correction)
        .toolbarBackground(run == nil ? .hidden : .automatic, for: .navigationBar)
        .onChange(of: pickerItem) { _, item in Task { await load(item) } }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $captured).ignoresSafeArea() }
        .photosPicker(isPresented: $showGallery, selection: $pickerItem, matching: .images)
        .onChange(of: captured) { _, image in
            guard let image else { return }
            captured = nil
            take(image)
        }
        .onAppear(perform: enter)
        .showsResult(record.map { ResultAddress(.photoDesign, id: $0.id.uuidString) })
        .onReceive(center.finished) { id in finished(id) }
        .onReceive(center.asked) { id in
            Self.next = Entry()
            if id != record?.id, let item = PhotoDesignLibrary.record(id) { show(item) }
        }
        .onChange(of: center.runs[record?.id ?? UUID()]?.done) { _, _ in refresh() }
        .onChange(of: page) { _, now in if results.indices.contains(now), shown != now { shown = now; clearSaved() } }
        .onChange(of: shown) { _, now in if page != now { page = now } }
        .task(id: quoteKey) { await price() }
        .task(id: record.map { "\($0.id)/\(shown)/\(results.count)" } ?? "") { await findThings() }
        .sheet(item: $thing) { thing in if let current { PhotoThingSheet(thing: thing, picture: current, source: "\(record?.id.uuidString.prefix(8) ?? "")-\(shown)") } }
        .sheet(item: $alive) { PhotoAliveSheet(image: $0.image, title: $0.title) }
        .sheet(isPresented: $voting) {
            if let record {
                FamilyVoteSheet(record: record, name: { styleTitle($0) ?? String(format: "Вариант %lld".tr, $0 + 1) }, price: { quote($0)?.total }) { link in
                    self.record = PhotoDesignLibrary.change(record.id) { ($0.vote, $0.voteURL, $0.voted) = (link.id, link.url, link.versions) } ?? self.record
                }
            }
        }
        .sheet(isPresented: $askArea) {
            MaketNumberSheet(title: "Площадь комнаты".tr, hint: "по полу, примерно", initial: shownArea ?? 14, unit: "м²") { value in
                guard value >= 1.5, value <= 200 else { return false }
                area = value
                return true
            }
        }
        .confirmationDialog("Удалить этот дизайн с iPhone?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let item = confirmDelete { remove(item) }; confirmDelete = nil }
        } message: {
            Text(DataDeletion.paidStays.tr)
        }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .fullScreenCover(item: $viewing) { item in RenderResultView(image: item.image, title: caption, origin: .photo) }
    }

    private func toTop(_ proxy: ScrollViewProxy) {
        // После того как блок появился на экране. Готовая картинка — над текстом: едем к ней, а не под неё.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let ready = run == nil && !results.isEmpty && failure == nil
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(ready ? Self.picture : Self.top, anchor: .top) }
        }
    }

    private var caption: String {
        [(choice.room ?? .other).title.tr, styleTitle(shown)].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Фото ещё нет

    /// Комната до и после во всю ширину, слова — на снимке.
    private var hero: some View {
        BeforeAfterHero(before: Image("room-before"), after: Image("room-after"))
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.45), location: 0), .init(color: Color.black.opacity(0), location: 0.28),
                                       .init(color: Theme.background.opacity(0), location: typeSize.isBig ? 0.28 : 0.55), .init(color: Theme.background.opacity(typeSize.isBig ? 0.86 : 0.4), location: typeSize.isBig ? 0.52 : 0.73),
                                       .init(color: Theme.background, location: 1)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    Text(verbatim: (plan.map { String(format: "«%@» в новом стиле".tr, $0.name.tr) } ?? "Ваша комната после ремонта".tr).held)
                        .maketFont(32, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: "Снимите её — и через минуту увидите. Стены и окна останутся на месте.".tr.held).font(.body).foregroundStyle(Theme.inkSecondary)
                }
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24).padding(.bottom, 14)
                .allowsHitTesting(false)
            }
    }

    @ViewBuilder private var start: some View {
        if let problem { DesignFailureCard(text: problem) }
        roomPhotos
        FeatureGuideCard(.photoDesign)
        if !store.photorealAvailable { offline }
        saved
    }

    private var offline: some View {
        VStack(alignment: .leading, spacing: 10) {
            InfoNote(text: "Картинки ИИ сейчас недоступны. Проверьте интернет.")
            MaketButton(title: checking ? "Проверяем…" : "Повторить", icon: "arrow.clockwise", primary: false, fill: true) {
                checking = true
                Task { await store.refreshAICapabilities(force: true); checking = false }
            }
            .disabled(checking)
        }
    }

    /// Пришли из комнаты, а её уже снимали: взять готовое фото.
    @ViewBuilder private var roomPhotos: some View {
        let photos = planID.map { id in Array(store.projectPhotos.filter { $0.roomID == id }.prefix(8)) } ?? []
        if !photos.isEmpty {
            SectionHeader("Фото этой комнаты")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(photos) { photo in
                        if let url = store.projectPhotoURL(photo) {
                            Button { Haptics.tap(); if let image = UIImage(contentsOfFile: url.path) { take(image) } } label: {
                                LocalThumbnail(url: url, maxPixel: 400).frame(width: 132, height: 98).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                            .accessibilityLabel(photo.caption.isEmpty ? "Фото комнаты".tr : photo.caption)
                        }
                    }
                }
            }
        }
    }

    /// Сделанные раньше: три последних, остальные — в «Моих рендерах».
    @ViewBuilder private var saved: some View {
        if !library.isEmpty {
            SectionHeader("Сделано раньше", actionTitle: "Мои рендеры") { open(.pictures) }.padding(.top, 8)
            ForEach(library.prefix(3)) { item in
                Button { Haptics.tap(); show(item) } label: { PhotoDesignRow(record: item) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .contextMenu { Button(role: .destructive) { confirmDelete = item } label: { Label("Удалить", systemImage: "trash") } }
            }
        }
    }

    // MARK: Фото есть

    /// Ваш снимок, а после рисования — шторка «сейчас и как станет»: во всю ширину, до самого верха.
    @ViewBuilder private func stage(_ source: UIImage) -> some View {
        if let current, curtain {
            BeforeAfterSlider(before: source, after: current, opensItself: fresh, tagTop: 112) { viewing = PhotoSheetItem(image: current) }
                .overlay(alignment: .top) { shade }
                .id(shown)
        } else if current != nil {
            ribbon(source).overlay(alignment: .top) { shade }
        } else {
            Color.clear.frame(height: 430)
                .overlay { Image(uiImage: source).resizable().scaledToFill() }
                .clipped()
                .overlay(alignment: .top) { shade }
                .overlay { LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: UnitPoint(x: 0.5, y: 0.72), endPoint: .bottom).allowsHitTesting(false) }
                .overlay(alignment: .bottomTrailing) { AnotherPhotoMenu(camera: { showCamera = true }, gallery: { showGallery = true }).padding(.trailing, 20).padding(.bottom, 18) }
                .accessibilityElement(children: .contain)
        }
    }

    // MARK: Лента: как сейчас и все варианты

    /// Варианты во весь экран листаются пальцем: стиль и цена — на самой картинке, вещи на ней нажимаются.
    private func ribbon(_ source: UIImage) -> some View {
        TabView(selection: $page) {
            slide(source, title: "Как сейчас".tr, price: nil, dots: []).tag(-1)
            ForEach(Array(results.enumerated()), id: \.offset) { index, image in
                slide(image, title: styleTitle(index) ?? String(format: "вариант %lld из %lld".tr, index + 1, results.count), price: quote(index),
                      dots: index == shown ? things : []).tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: 470)
    }

    private func slide(_ image: UIImage, title: String, price: StyleQuote?, dots: [PhotoThing]) -> some View {
        GeometryReader { geo in
            Image(uiImage: image).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                .overlay {
                    LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.55)], startPoint: UnitPoint(x: 0.5, y: 0.62), endPoint: .bottom).allowsHitTesting(false)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title).maketFont(28, .semibold, relativeTo: .title).tracking(-0.6)
                        if let price { Text(verbatim: "≈ " + CalculationEngine.money(price.total)).font(.headline).monospacedDigit() }
                    }
                    .foregroundStyle(Theme.onScene).padding(.horizontal, 20).padding(.bottom, 18).allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onTapGesture { viewing = PhotoSheetItem(image: image) }
                .overlay { ForEach(dots) { item in dot(item, image.size, geo.size) } }
        }
    }

    /// Точка на вещи: нажали — похожие в магазинах и примерная цена.
    private func dot(_ item: PhotoThing, _ picture: CGSize, _ frame: CGSize) -> some View {
        let k = max(frame.width / max(1, picture.width), frame.height / max(1, picture.height))
        let x = frame.width / 2 + (item.spotX - 0.5) * picture.width * k, y = frame.height / 2 + (item.spotY - 0.5) * picture.height * k
        return Button { Haptics.tap(); thing = item } label: {
            Circle().fill(Theme.onScene).frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Theme.fill, lineWidth: 4))
                .padding(5).background(Theme.photoTag.opacity(0.55), in: Circle())
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        // У края кадра точку не нажать — подвигаем внутрь.
        .position(x: min(frame.width - 26, max(26, x)), y: min(frame.height - 96, max(120, y)))
        .accessibilityLabel(Text(item.name.tr))
        .accessibilityHint(Text("Похожие в магазинах"))
    }

    // MARK: Цена стиля

    /// Стиль варианта; у «Только правки» его нет, а записи без списка стилей сделаны в одном.
    private func styleID(_ index: Int) -> String? {
        guard let styles = record?.styles, styles.indices.contains(index) else { return record?.style }
        return styles[index].isEmpty ? nil : styles[index]
    }
    private func styleTitle(_ index: Int) -> String? { styleID(index).flatMap { id in DesignStyle.all.first { $0.id == id }?.title.tr } }
    private func quote(_ index: Int) -> StyleQuote? { styleID(index).flatMap { quotes[$0] } }
    private var shownArea: Double? { plan?.netFloorArea ?? area ?? StyleQuote.usualArea(choice.room ?? .other) }
    private var quoteKey: String { "\(record?.id.uuidString ?? "")/\(results.count)/\(choice.room?.rawValue ?? "")/\(area ?? 0)/\(plan?.id.uuidString ?? "")/\(store.quoteKey)" }

    private func price() async {
        guard !results.isEmpty, let shownArea, let room = choice.room else { quotes = [:]; return }
        let ids = Set(results.indices.compactMap(styleID)), input = HouseBuildBox(value: (plan: plan, options: store.styleOptions))
        let made = await Task.detached(priority: .utility) { () -> [String: StyleQuote] in
            var out: [String: StyleQuote] = [:]
            for style in DesignStyle.all where ids.contains(style.id) {
                out[style.id] = StyleQuote.make(style: style, room: room, plan: input.value.plan, area: shownArea, options: input.value.options)
            }
            return out
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(.snappy) { quotes = made }
    }

    /// Вещи ищет нейросеть на iPhone — бесплатно и без сети.
    private func findThings() async {
        things = []
        guard let current, let cg = current.uprightCGImage(maxSide: 1024), let parts = try? await OnDeviceVision.shared.segment(cg), !Task.isCancelled else { return }
        things = PhotoThing.find(width: parts.width, height: parts.height, labels: parts.labels)
    }

    // MARK: Оставить любимый

    private var version: String? { record.flatMap { $0.versions.indices.contains(shown) ? $0.versions[shown] : nil } }
    private var keptShown: Bool { version != nil && record?.kept == version }
    /// Показанный вариант — вид комнаты: первый готовый или тот, что оставили.
    private var isInRoom: Bool { version != nil && (record?.inRoom ?? record?.kept ?? record?.versions.first) == version }

    private func keep() {
        guard var item = record, item.versions.indices.contains(shown), let current else { return }
        item.kept = item.versions[shown]
        if item.plan != nil { item.inRoom = item.kept }
        try? PhotoDesignLibrary.save(item)
        record = item
        let picture = HouseBuildBox(value: current), id = item.id, plan = item.plan
        Task.detached(priority: .userInitiated) {
            try? PhotoDesignLibrary.writeThumbnail(picture.value, in: id)
            // Пришли из комнаты — «Как станет» у неё теперь этот.
            guard let plan else { return }
            RoomLookStore.save(picture.value, for: plan)
            await MainActor.run { NotificationCenter.default.post(name: MyFiles.changed, object: nil) }
        }
        store.track("photo_design_kept")
        Haptics.success()
    }

    /// Часы и «Назад» читаются на любом снимке.
    private var shade: some View {
        LinearGradient(colors: [Color.black.opacity(0.5), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 130).allowsHitTesting(false)
    }

    @ViewBuilder private func work(_ source: UIImage) -> some View {
        Group {
            if let run {
                AIWaitCard(.photoDesign, stage: run.total > 1 ? String(format: "Готово %lld из %lld".tr, run.done, run.total) : "Рисуем", startedAt: run.startedAt,
                           expected: PhotoDesignCenter.expected(run.total), progress: run.total > 1 ? Double(run.done) / Double(run.total) : nil,
                           picture: results.last ?? run.base, onCancel: { if let record { center.stop(record.id) } })
            } else if let failure, current == nil {
                DesignFailureCard(text: failure) { again() }
            } else if let current {
                result(after: current)
            }
        }
        .id(Self.top)
        if let problem { DesignFailureCard(text: problem) }
        if run == nil, current == nil { qualityBanner.id(Self.check) }
        if let current, run == nil {
            if let failure { DesignFailureCard(text: failure) { again() } }
            variants
            if let record, let vote = record.vote { family(record, vote) }
            fixBlock(current)
            next(before: source, after: current)
        }
        settings
    }

    /// Сердечки семьи; варианты ссылки — по именам файлов: за ней могли появиться новые.
    private func family(_ record: PhotoDesignRecord, _ vote: String) -> some View {
        let places = record.choices.map { record.versions.firstIndex(of: $0) }
        return FamilyVoteCard(id: vote, link: record.voteURL, titles: places.map { $0.flatMap(styleTitle) ?? "\(($0 ?? 0) + 1)" },
                              outdated: FamilyChoice.pick(record.versions, kept: record.kept) != record.choices) { index in
            guard places.indices.contains(index), let place = places[index] else { return }
            withAnimation(.snappy) { shown = place }
            keep()
        } renew: { voting = true }
    }

    @ViewBuilder private var settings: some View {
        if results.isEmpty { EmptyView() } else { SectionHeader("Другой вариант").padding(.top, 8) }
        DesignBlock(title: "Что на фото?", asks: choice.room == nil) {
            FlowLayout(spacing: 8) {
                ForEach(PhotoDesignRoom.allCases) { item in
                    GlassChip(item.title, selected: choice.room == item) { choice.room = item }
                }
            }
        }
        DesignBlock(title: "Что сделать?") {
            PillSegmented(selection: $choice.mode, segments: [PillSegment("Новый дизайн", value: PhotoDesignMode.redesign),
                                                              PillSegment("Только правки", value: PhotoDesignMode.refine)], style: .neutral)
            Text((choice.mode == .redesign ? "Новая отделка, мебель и свет. Стены и окна — на месте." : "Всё остаётся как есть, меняем только то, что напишете.").tr)
                .captionStyle().fixedSize(horizontal: false, vertical: true)
        }
        DesignBlock(title: "Стиль", asks: choice.mode == .redesign && choice.style == nil && !choice.several) {
            if choice.mode == .redesign {
                PillSegmented(selection: $choice.several, segments: [PillSegment("Пять сразу", value: true), PillSegment("Один", value: false)], style: .neutral)
            }
            if choice.mode == .redesign, choice.several {
                Text(verbatim: PhotoStyles.five(first: choice.style).compactMap { id in DesignStyle.all.first { $0.id == id }?.title.tr }.joined(separator: ", ") + ". " + "Листайте и оставьте любимый.".tr)
                    .captionStyle().fixedSize(horizontal: false, vertical: true)
            } else {
                StyleStrip(selection: styleBinding, none: choice.mode == .refine ? "Как сейчас" : nil)
            }
        }
        if choice.mode == .redesign { keepBlock }
        DesignBlock(title: "Пожелания", value: choice.mode == .refine ? nil : "по желанию") {
            WishField(example: wishesExample.tr, text: $choice.wishes)
        }
        DisclosureGroup(isExpanded: $moreSettings) {
            VStack(alignment: .leading, spacing: 14) {
                MaterialReferencesSection(items: $materials, screen: "Дизайн по фото / Live", room: choice.room?.title ?? "не выбрано")
            }
            .padding(.top, 12)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ещё настройки").font(.cardTitle).foregroundStyle(Theme.ink)
                Text("своя плитка и мебель").captionStyle().multilineTextAlignment(.leading)
            }
            .frame(minHeight: 48)
        }
        .tint(Theme.ink)
        .padding(16).softCard()
        .onChange(of: choice.mode) { _, value in savedMode = value.rawValue }
    }

    private var wishesExample: String {
        if choice.mode == .refine { return "Например: убрать люстру, стены светлее" }
        switch choice.room {
        case .bathroom: return "Например: душ вместо ванны, крупная светлая плитка"
        case .kitchen: return "Например: фасады цвета шалфея, столешница под камень"
        default: return "Например: светлый пол, больше хранения, рабочее место у окна"
        }
    }

    private var keepBlock: some View {
        DesignBlock(title: "Что оставить?", value: "что трогать нельзя") {
            FlowLayout(spacing: 8) {
                ForEach(PhotoDesignKeep.allCases) { item in
                    let on = choice.keep.contains(item.rawValue)
                    GlassChip(item.title, icon: on ? "lock.fill" : "lock.open", selected: on) {
                        if on { choice.keep.remove(item.rawValue) } else { choice.keep.insert(item.rawValue) }
                    }
                }
            }
            if choice.keep.contains(PhotoDesignKeep.pipes.rawValue) {
                Text("Места розеток на картинке примерные.").font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Предупреждение о качестве фото — до платного вызова.
    private var qualityBanner: some View {
        let retake: (() -> Void)? = UIImagePickerController.isSourceTypeAvailable(.camera) ? { showCamera = true } : nil
        return PhotoQualityBanner(report: qualityAccepted ? nil : quality, checking: checkingQuality, nudge: qualityNudge,
                                  onRetake: retake, onBrighten: { brighten() },
                                  onContinue: { withAnimation(.snappy) { qualityAccepted = true } })
    }

    private var asksQuality: Bool { quality?.hasIssues == true && !qualityAccepted && results.isEmpty }

    // MARK: Результат

    private func result(after: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: variantTitle).font(.title2.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            if let price = quote(shown) {
                HStack(spacing: 8) {
                    Text(verbatim: "≈ " + CalculationEngine.money(price.total)).font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
                    Text(verbatim: String(format: "работа, материалы и мебель, %@".tr, Units.area(price.area))).font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if plan == nil { Button("Изменить") { Haptics.tap(); askArea = true }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet).accessibilityLabel(Text("Изменить площадь")) }
                }
            }
            HStack(spacing: 10) {
                Button((curtain ? "Вещи и цены" : "Шторка").tr) { Haptics.selection(); fresh = false; withAnimation(.snappy) { curtain.toggle() } }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                Button("Приблизить") { Haptics.tap(); viewing = PhotoSheetItem(image: after) }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                Spacer(minLength: 0)
                AnotherPhotoMenu(onCard: true, camera: { showCamera = true }, gallery: { showGallery = true })
            }
            if let plan, isInRoom {
                SavedLine(text: String(format: "Сохранено в комнате «%@»".tr, plan.name.tr)) { open(.room(plan.id, .design)) }
            }
        }
        .padding(12).softCard()
    }

    private var variantTitle: String {
        let number = results.count > 1 ? String(format: "вариант %lld из %lld".tr, shown + 1, results.count) : nil
        return [styleTitle(shown) ?? (choice.room ?? .other).title.tr, number].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var variants: some View {
        if results.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(results.indices, id: \.self) { index in
                        // Лента могла стоять на «Как сейчас» — страницу ставим и тогда, когда вариант тот же.
                        Button { Haptics.selection(); fresh = false; withAnimation(.snappy) { shown = index; page = index }; clearSaved() } label: {
                            LocalThumbnail(url: file(index), maxPixel: 330).frame(width: 108, height: 80).clipped()
                                .modifier(StyleTileFrame(on: index == shown))
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .accessibilityLabel(Text(verbatim: String(format: "вариант %lld из %lld".tr, index + 1, results.count)))
                        .accessibilityAddTraits(index == shown ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func file(_ index: Int) -> URL? {
        record.flatMap { $0.versions.indices.contains(index) ? PhotoDesignLibrary.url($0.versions[index], in: $0.id) : nil }
    }

    private func fixBlock(_ image: UIImage) -> some View {
        DesignBlock(title: "Поменять одно") {
            WishField(example: "Например: стены зелёные, вместо дивана кресло".tr, text: $correction)
            if fixes {
                let own = recolours, one = gate(1)
                Button { Haptics.tap(); if own || pay(one) { fix(image) } } label: {
                    SecondaryActionLabel(title: own ? "Перекрасить · бесплатно" : one.button("Поправить"), icon: own ? "paintbrush.pointed" : one.missing == nil ? "wand.and.stars" : "plus")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(painting)
                .maketDisabled(own || one.enabled ? nil : one.note, dims: true)
            }
            Text("Поменяется только это, остальное не сдвинется.").captionStyle().fixedSize(horizontal: false, vertical: true)
        }
    }

    private func next(before: UIImage, after: UIImage) -> some View {
        VStack(spacing: 10) {
            MaketActionGroup {
                if choice.room == .facade {
                    MaketActionRow(symbol: "list.bullet.rectangle", title: "Смета дома", detail: "впишите размеры — посчитаем бесплатно", separator: true, clip: "smeta") { open(.houseEstimate) }
                } else {
                    EstimateLookRow(before: before, after: after, wish: wish, planID: plan?.id)
                }
                if results.count > 1, record?.vote == nil {
                    MaketActionRow(symbol: "heart", title: "Пусть выберет семья", detail: "ссылка с вариантами, сердечки без приложения", separator: true) { voting = true }
                }
                NavigationLink { ReelMakerView(pair: (before: before, after: after)) } label: {
                    MaketActionRowLabel(symbol: "film", title: "Ролик «Было и стало»", detail: "10 секунд с музыкой, бесплатно", separator: true, clip: "reel")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketActionRow(symbol: "livephoto", title: "Оживить", detail: "ролик на 5 секунд, бесплатно", separator: true) { alive = AlivePicture(image: after, title: "Дизайн по фото") }
                MaketActionRow(symbol: savedToPhotos ? "checkmark" : "square.and.arrow.down", title: savedToPhotos ? "Сохранено в «Фото»" : "Сохранить в «Фото»",
                               detail: "в полном качестве", separator: true) { toPhotos(after) }
                MaketActionRow(symbol: savedToFiles ? "checkmark" : "folder", title: savedToFiles ? "Сохранено в «Фото и файлы»" : "В «Фото и файлы»",
                               detail: savedToFiles ? "открыть" : "к фото этого объекта", separator: true) { savedToFiles ? open(.files) : toFiles(after) }
                MaketActionRow(symbol: "trash", title: "Удалить дизайн", detail: "со всеми вариантами") { confirmDelete = record }
            }
            if let record, let model = record.models.flatMap({ $0.indices.contains(shown) ? $0[shown] : nil }) {
                Text(verbatim: String(format: "Сделано ИИ по вашему фото · %@".tr, model)).font(.footnote).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Закреплённый низ

    @ViewBuilder private var bar: some View {
        switch step {
        case .photo:
            PhotoStartBar(title: "Сфотографировать комнату", note: startNote, camera: { showCamera = true }, gallery: { showGallery = true })
        case .wait:
            PrimaryButton(title: "ИИ рисует…", icon: "wand.and.stars") {}.disabled(true)
        case .draw, .redraw:
            let gate = self.gate
            PrimaryButton(title: gate.button(drawTitle), icon: gate.missing == nil ? "wand.and.stars" : "plus") { if pay(gate) { generate() } }
                .maketDisabled(missing ?? (gate.enabled ? nil : gate.note), dims: false)
            if missing == nil, gate.enabled {
                Text(verbatim: gate.missing == nil ? (count > 1 ? "Две‑три минуты, картинки появляются по одной. Какая не получится — кредиты за неё вернутся." : "Около минуты. Не получится — кредиты вернутся.").tr : gate.note ?? "")
                    .captionStyle().multilineTextAlignment(.center)
            }
        case .keep:
            PrimaryButton(title: styleTitle(shown).map { String(format: "Оставить «%@»".tr, $0) } ?? "Оставить этот", icon: "checkmark") { keep() }
            Button { Haptics.tap(); share() } label: { SecondaryActionLabel(title: "Отправить", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
        case .send:
            PrimaryButton(title: "Отправить", icon: "paperplane") { share() }
            let one = gate(1)
            Button { Haptics.tap(); if pay(one) { choice.oneMore(shown: styleID(shown)); generate() } } label: {
                SecondaryActionLabel(title: one.button("Ещё вариант"), icon: one.missing == nil ? "arrow.clockwise" : "plus")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .maketDisabled(missing ?? (one.enabled ? nil : one.note), dims: true)
        }
    }

    /// Чего не хватает до запуска. Нераспознанный образец в картинку не попадёт — не даём заплатить без него.
    private var missing: String? {
        if let reason = choice.missing { return reason }
        if materials.contains(where: \.recognizing) { return "Подождите: ИИ распознаёт ваш материал" }
        if materials.contains(where: { $0.failure != nil }) { return "Материал не распознан — повторите или уберите его" }
        return nil
    }

    /// Что нарисует главная кнопка: пять стилей, недостающие из них или одна картинка.
    private var styles: [String?] { choice.styles(made: results.indices.compactMap(styleID)) }
    private var count: Int { styles.count }

    private var drawTitle: String {
        if choice.mode == .redesign, choice.several { return count == 5 ? "Пять стилей".tr : String(format: "Ещё стилей: %lld".tr, count) }
        guard choice.mode == .redesign, let style else { return "Сделать" }
        return String(format: "Сделать «%@»".tr, style.title.tr)
    }

    private var startNote: String {
        guard store.photorealAvailable else { return "Фото можно выбрать сейчас, картинку сделаем, когда появится связь.".tr }
        return MaketPrice.promise(MaketPrice.credits(.photoDesign), pack: billing.me?.packLeft("imageEdit") ?? 0 > 0)
    }

    // MARK: Цена и запуск

    private var gate: AIGate { gate(count) }
    private func gate(_ pictures: Int) -> AIGate { billing.gate(.photoDesign, items: pictures, online: network.online) }

    /// Хватает — true; нет — вместо запуска «Пополнить» или цена ещё раз.
    private func pay(_ gate: AIGate) -> Bool {
        switch gate.action {
        case .run: return true
        case .topUp: open(.credits)
        case .retry: Task { await billing.refreshBalance() }
        case .wait: break
        }
        return false
    }

    /// Картинка есть и написано, что поменять: сказанное Нике — правка, а не новый вариант.
    private var fixes: Bool { current != nil && !correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var recolours: Bool { fixes && PhotoWish.parse(correction, colour: AssistantColors.hex(for:)) != nil }

    /// То же голосом: Ника называет цену и начинает после «да».
    private func asked() -> AssistantOutcome {
        let gate = fixes ? self.gate(1) : self.gate
        guard recolours || pay(gate) else { return AssistantScreenText.failed(gate.note ?? "Не хватает кредитов".tr) }
        return AITask.started("Дизайн по фото".tr) { if let current, fixes { fix(current) } else { generate() } }
    }

    // MARK: Действия

    private func enter() {
        PhotoDesignLibrary.sweep()
        library = PhotoDesignLibrary.all()
        guard !loaded else { refresh(); return }
        loaded = true
        let entry = entry ?? Self.next
        Self.next = Entry()
        choice.style = entry.style?.id ?? DesignStyle.all.first { $0.id == savedStyle }?.id
        choice.mode = entry.style == nil ? PhotoDesignMode(rawValue: savedMode) ?? .redesign : .redesign
        // Обычно — пять стилей разом; стиль выбрали в «Идеях» или кредитов хватает только на одну картинку — один.
        choice.several = entry.style == nil && gate(5).missing == nil
        planID = entry.room
        if let id = entry.record, let item = PhotoDesignLibrary.record(id) { show(item) }
        else if entry.start == nil, entry.style == nil, let item = center.runs.keys.first.flatMap(PhotoDesignLibrary.record) ?? PhotoDesignLibrary.interrupted(),
                entry.room == nil || entry.room == item.plan {
            // Картинку ещё рисуют или её не успели получить — показать это, а не пустое начало.
            show(item)
        }
        guard let start = entry.start else { return }
        // Лист поверх идущего перехода iOS может не показать.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if start == .camera, UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true } else { showGallery = true }
        }
    }

    /// Новый снимок: прежний дизайн остаётся сохранённым, вопросы — заново.
    private func take(_ image: UIImage) {
        source = image
        record = nil
        results = []
        shown = 0
        made = nil
        problem = nil
        correction = ""
        fresh = false
        lighter = false
        sentFix = nil
        missed = false
        materials = []
        curtain = true
        page = 0
        area = nil
        quotes = [:]
        clearSaved()
        choice.newPhoto(room: plan.map { PhotoDesignRoom(RoomKind.detect(plan: $0, proposal: $0.chosenProposal)) })
        quality = nil
        qualityAccepted = false
        checkQuality(image)
    }

    private func clearSaved() { savedToPhotos = false; savedToFiles = false }

    /// Локальная проверка (без сети и кредитов); ответ для старого фото не нужен.
    private func checkQuality(_ image: UIImage) {
        checkingQuality = true
        Task {
            let report = await PhotoQuality.assess(image)
            guard source === image else { return }
            withAnimation(.snappy) { quality = report; checkingQuality = false }
        }
    }

    /// «Осветлить»: автокоррекция на iPhone, затем новая проверка. Что на фото, уже ответили — не спрашиваем снова.
    private func brighten() {
        guard let image = source, !checkingQuality else { return }
        Haptics.tap()
        checkingQuality = true
        Task {
            let lighter = await PhotoQuality.brightened(image)
            guard source === image else { return }
            source = lighter
            self.lighter = true
            quality = nil
            checkQuality(lighter)
        }
    }

    /// Сохранённый дизайн: фото, все варианты и выбор, с которым их делали.
    private func show(_ item: PhotoDesignRecord) {
        guard let photo = PhotoDesignLibrary.image("source.jpg", in: item.id) else {
            problem = "Файлы этого дизайна не найдены на iPhone."
            return
        }
        source = photo
        record = item
        results = item.versions.compactMap { PhotoDesignLibrary.image($0, in: item.id) }
        shown = item.kept.flatMap { item.versions.firstIndex(of: $0) } ?? max(0, results.count - 1)
        page = shown
        curtain = results.count < 2
        area = nil
        planID = item.plan ?? planID
        choice.room = PhotoDesignRoom(rawValue: item.room)
        choice.mode = PhotoDesignMode(rawValue: item.mode) ?? .redesign
        choice.style = item.style
        choice.several = item.versions.isEmpty && item.left?.count ?? 0 > 1
        choice.wishes = item.wishes
        materials = MaterialShelf.load(PhotoDesignLibrary.shelf(item.id))
        missed = PhotoDesignCenter.waits(item)
        made = full
        problem = nil
        correction = ""
        sentFix = nil
        lighter = false
        fresh = false
        clearSaved()
        // Уже сделан по этому фото — не предупреждаем снова.
        quality = nil
        checkingQuality = false
        qualityAccepted = true
    }

    /// Картинка дорисовалась (или нет): перечитать дизайн с диска.
    private func refresh() {
        library = PhotoDesignLibrary.all()
        guard let id = record?.id, let item = PhotoDesignLibrary.record(id) else { return }
        let before = results.count
        record = item
        missed = PhotoDesignCenter.waits(item)
        guard item.versions.count > before else { return }
        results = item.versions.compactMap { PhotoDesignLibrary.image($0, in: item.id) }
        guard results.count > before else { return }
        shown = results.count - 1
        page = shown
        // Первая картинка открывается шторкой, несколько стилей — лентой.
        curtain = results.count < 2
        fresh = curtain
        clearSaved()
    }

    /// Работа над дизайном кончилась: вышло — новый вариант, нет — вернуть текст правки в поле.
    private func finished(_ id: UUID) {
        guard id == record?.id else { library = PhotoDesignLibrary.all(); return }
        refresh()
        guard let sentFix else { return }
        if record?.left?.isEmpty == false {
            if correction.isEmpty { correction = sentFix }
        } else {
            if correction == sentFix { correction = "" }
            self.sentFix = nil
        }
    }

    private func remove(_ item: PhotoDesignRecord) {
        center.stop(item.id)
        UndoCenter.shared.delete(.photoDesign(item.id), title: "Дизайн по фото".tr, store: store) {
            withAnimation(.snappy) { library = PhotoDesignLibrary.all() }
        }
        if record?.id == item.id {
            record = nil; results = []; source = nil; made = nil; problem = nil
        }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        pickerItem = nil
        guard let data = await item.seenByNika(), let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        take(image)
    }

    /// Новые варианты из исходного фото.
    private func generate() {
        guard source != nil, missing == nil, run == nil else { return }
        // Фото с замечанием: сначала ответ на предупреждение — кредиты не тратятся впустую.
        if asksQuality {
            qualityNudge += 1
            Haptics.warning()
            return
        }
        sentFix = nil
        launch(styles.map { ask(lighter ? "source+" : "source", choice.mode, style: $0, wishes: choice.cleanWishes) })
        made = full
    }

    private func ask(_ name: String, _ mode: PhotoDesignMode, style: String? = nil, label: String? = nil, wishes: String) -> PhotoDesignAsk {
        PhotoDesignAsk(name: name, room: choice.room ?? .other, mode: mode, style: style, label: label, wishes: wishes,
                       keep: PhotoDesignKeep.allCases.filter { choice.keep.contains($0.rawValue) }.map(\.english), samples: full.materials)
    }

    /// «Стены зелёные», «пол потемнее»: одна поверхность — красит сам iPhone, сразу и бесплатно; тени и мебель на месте.
    private func paint(_ wish: PhotoWish, _ image: UIImage) {
        guard let record, !painting else { return }
        painting = true
        problem = nil
        let words = correction
        Task {
            defer { painting = false }
            var look = FinishChoice()
            switch wish {
            case .walls(let hex): look.wall = FinishChoice.linear(hex: PhotoWish.paint(hex, said: words))
            case .ceiling(let hex): look.ceiling = FinishChoice.linear(hex: PhotoWish.paint(hex, said: words))
            case .floor(let id): look.floor = id
            }
            do {
                let output = try await FinishEngine.apply(image, choice: look, maxSide: 2048)
                try await PhotoDesignLibrary.add(PhotoDesignLibrary.packed(output.image), model: "iPhone", style: styleID(shown), to: record.id)
                store.track("photo_design_painted")
                Haptics.success()
                if correction == words { correction = "" }
                refresh()
            } catch {
                problem = error.localizedDescription
                Haptics.warning()
            }
        }
    }

    /// Показанный вариант — меняем только написанное.
    private func fix(_ image: UIImage) {
        let text = correction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, run == nil, !painting else { return }
        if let wish = PhotoWish.parse(text, colour: AssistantColors.hex(for:)) { paint(wish, image); return }
        guard let version else { return }
        sentFix = text
        launch([ask(version, .refine, label: styleID(shown), wishes: text)])
        correction = ""
    }

    /// «Повторить» — только то, что не вышло.
    private func again() {
        guard let record else { return }
        if record.left?.isEmpty == false { center.again(record.id, store: store) } else { generate() }
    }

    private func launch(_ asks: [PhotoDesignAsk]) {
        problem = nil
        var item = record ?? PhotoDesignRecord(id: UUID(), date: .now, room: "", mode: "", style: choice.style, wishes: "", versions: [], plan: planID)
        item.date = .now
        item.room = (choice.room ?? .other).rawValue
        item.mode = choice.mode.rawValue
        item.wishes = choice.cleanWishes
        do { try PhotoDesignLibrary.begin(item, source: results.isEmpty ? source : nil, samples: materials) } catch {
            problem = "Не хватает места на iPhone. Освободите немного и попробуйте ещё раз."
            return
        }
        record = item
        missed = false
        center.start(asks, id: item.id, store: store)
    }

    private func toPhotos(_ image: UIImage) {
        Task {
            if await PictureActions.toPhotos(image) { savedToPhotos = true; problem = nil; Haptics.success() } else { problem = PictureActions.noAccess }
        }
    }

    private func toFiles(_ image: UIImage) {
        do {
            _ = try store.addProjectPhoto(image, caption: "Дизайн по фото".tr + ": " + caption, roomID: planID, wall: nil, hidden: nil)
            savedToFiles = true
            Haptics.success()
        } catch { problem = error.localizedDescription }
    }

    /// Что показано: по нему комната получит тот же вид и его смету.
    private var wish: RoomWish {
        guard let style = DesignStyle.all.first(where: { $0.id == styleID(shown) }) else { return RoomWish(wishes: choice.cleanWishes) }
        let look = StyleQuote.finish(style.id, wet: choice.room == .bathroom)
        return RoomWish(style: style.title, wishes: choice.cleanWishes, wallPattern: look.walls, floorPattern: look.floor)
    }

    private func share() {
        guard !sending, let current else { return }
        sending = true
        Task {
            let url = await PictureActions.file(current, name: caption)
            sending = false
            guard let url else { return }
            shareFile = SharedFile(url: url)
            store.track("photo_design_shared")
        }
    }
}

// MARK: - Рисует приложение, а не экран

/// Дизайны по фото «в работе». Экран закрыли — картинка всё равно ложится в свой дизайн и в свою комнату, а ход видно на плашке задач.
@MainActor final class PhotoDesignCenter: ObservableObject {
    static let shared = PhotoDesignCenter()

    struct Run {
        /// С какой картинки рисуем.
        let base: UIImage?
        let startedAt: Date
        /// Сколько картинок просили и сколько уже есть.
        let total: Int
        var done = 0
    }

    /// По номеру дизайна (`PhotoDesignRecord.id`).
    @Published private(set) var runs: [UUID: Run] = [:]
    /// Почему в последний раз не вышло; новый запуск стирает.
    @Published private(set) var failures: [UUID: String] = [:]
    /// Работа над этим дизайном кончилась (получилось или нет).
    let finished = PassthroughSubject<UUID, Never>()
    /// Просят показать этот дизайн, а экран уже открыт.
    let asked = PassthroughSubject<UUID, Never>()
    /// Рисуем сразу не больше стольких: сервер берёт запросы по порядку, а картинка в памяти большая.
    private static let lanes = 3

    /// Номер задачи на плашке; с него же начинаются ключи её картинок.
    private static func task(_ id: UUID) -> String { "photodesign-" + id.uuidString }
    private static func key(_ id: UUID) -> String { "photodesign:" + id.uuidString + ":" }

    /// Картинку просили, а она не дошла: тот же запрос ещё раз сервер отдаст без второй оплаты.
    static func waits(_ record: PhotoDesignRecord) -> Bool { record.left?.isEmpty == false && FrameKeys.shared.holds { $0.hasPrefix(key(record.id)) } }

    /// Показать дизайн — с плашки задач или из уведомления.
    static func open(_ id: UUID) {
        PhotoDesignView.next = PhotoDesignView.Entry(record: id)
        Task {
            await AppNavigator.shared.go(.designPhoto).value
            if PhotoDesignView.next.record == id { shared.asked.send(id) }
        }
    }

    /// Рисуем, только пока приложение открыто. Каждая картинка ложится в дизайн, как только готова; какие‑то не вышли — остальные на
    /// месте, а «Повторить» просит только их.
    func start(_ asks: [PhotoDesignAsk], id: UUID, store: AppStore) {
        guard runs[id] == nil, let first = asks.first, !ExampleHouse.shared.stops(.photoDesign), let record = PhotoDesignLibrary.change(id, { $0.left = asks }) else { return }
        let task = Self.task(id), started = Date(), count = asks.count, plan = record.plan.flatMap { store.planInAnyObject($0) }
        failures[id] = nil
        runs[id] = Run(base: PhotoDesignLibrary.base(first.name, in: id), startedAt: started, total: count)
        ScreenAwake.hold(task)
        LiveProgress.shared.start(task, kind: "render", title: "Дизайн по фото".tr, symbol: AIWork.photoDesign.symbol, stage: "ИИ рисует картинку".tr,
                                  steps: count > 1 ? asks.map { Self.style($0.style)?.title.tr ?? "" } : [], place: plan?.name.tr, expected: Self.expected(count),
                                  open: { Self.open(id) }, retry: { [weak self] in self?.again(id, store: store) })
        // Цена с кнопки — потолок каждой картинки: дороже сервер не спишет, а спросит.
        let launch = AILaunch(.photoDesign, price: BillingCenter.shared.price(.photoDesign, each: count), place: plan.map { AIPlace(title: $0.name, planID: $0.id) })
        Task {
            let samples = await MaterialShelf.load(PhotoDesignLibrary.shelf(id)).preparedForRender(store)
            let wishes = first.wishes.isEmpty ? "" : await store.englishPrompt(first.wishes)
            var errors: [Error] = []
            // Готовая картинка сразу уступает место следующей: самая долгая не держит остальных.
            await withTaskGroup(of: Error?.self) { group in
                var next = 0
                func launchNext() {
                    guard next < count, errors.allSatisfy(Self.goesOn) else { return }
                    let ask = asks[next], job = HouseBuildBox(value: (samples: samples, store: store))
                    next += 1
                    group.addTask { @MainActor in await Self.shared.draw(ask, record: record, wishes: wishes, samples: job.value.samples, launch: launch, store: job.value.store) }
                }
                for _ in 0..<min(Self.lanes, count) { launchNext() }
                while let error = await group.next() {
                    if let error { errors.append(error) }
                    launchNext()
                }
            }
            end(id, task: task, errors: errors)
        }
    }

    /// «Повторить»: только то, что не вышло.
    func again(_ id: UUID, store: AppStore) { start(PhotoDesignLibrary.record(id)?.left ?? [], id: id, store: store) }

    /// «Остановить»: что уже рисует сервер, потом отдаст по прежнему ключу, остальное не начинаем.
    func stop(_ id: UUID) { LiveProgress.shared.cancel(Self.task(id)) }

    private func end(_ id: UUID, task: String, errors: [Error]) {
        let run = runs[id], made = run?.done ?? 0, total = run?.total ?? 1
        runs[id] = nil
        ScreenAwake.release(task)
        let ready = String(format: "Готово %lld из %lld".tr, made, total)
        // Сначала — то, что остановило всех: кредиты, сеть.
        if let error = errors.first(where: { !Self.goesOn($0) }) ?? errors.first {
            if error is CancellationError || (error as? RenderStop) == .cancelled {
                LiveProgress.shared.cancel(task)
            } else {
                failures[id] = (made > 0 ? String(format: "Готово %lld из %lld.".tr, made, total) + " " : "") + error.localizedDescription
                HelperCenter.shared.noted(error, action: "Дизайн по фото")
                LiveProgress.shared.finish(task, stage: made > 0 ? ready : "Картинка не получилась".tr, failed: made == 0)
            }
        } else {
            LiveProgress.shared.finish(task, stage: total > 1 ? ready : "Картинка готова".tr)
        }
        if made > 0 { HelperCenter.shared.worked("Дизайн по фото") }
        finished.send(id)
    }

    /// Отказали в одной картинке — остальные рисуем; кредиты, сеть, согласие и место на iPhone касаются всех.
    nonisolated private static func goesOn(_ error: Error) -> Bool {
        if let refusal = error as? ClaudeError { return !refusal.needsTopUp }
        return error is RenderBusy || (error as? RenderStop) == .timedOut
    }

    /// Секунд на запуск: одна картинка — как обычно, несколько — по три разом.
    static func expected(_ count: Int) -> TimeInterval { Double((count + lanes - 1) / lanes) * AIWait.photoDesign.typical }

    private static func style(_ id: String?) -> DesignStyle? { DesignStyle.all.first { $0.id == id } }

    /// Одна картинка; nil — вышло.
    private func draw(_ ask: PhotoDesignAsk, record: PhotoDesignRecord, wishes: String, samples: [MaterialReference], launch: AILaunch, store: AppStore) async -> Error? {
        let id = record.id, started = Date(), style = Self.style(ask.style)
        guard let base = PhotoDesignLibrary.base(ask.name, in: id) else { return CocoaError(.fileReadNoSuchFile) }
        let key = FrameKeys.shared.begin(Self.key(id) + (ask.style ?? "fix") + RenderJobKey.nonce(), mark: FrameKeyBook.mark(words: ask.words, pixels: []))
        do {
            let prompt = ask.mode.prompt(room: ask.room, style: style, wishesEnglish: wishes, keep: ask.keep)
            let result = try await launch.run {
                try await RenderRetry.run(job: id.uuidString, title: style?.title.tr ?? "") {
                    try await store.photorealRender(base, prompt: prompt, references: samples, requestKey: key)
                }
            }
            let seconds = Date().timeIntervalSince(started)
            PerfLog.record(kind: .photoDesign, seconds: seconds, firstFrame: seconds, engine: result.title, credits: result.chargedCredits, started: started)
            // Правка словами: всё, чего просьба не касалась, возвращаем с исходной картинки точка в точку.
            var picture = result.image
            if ask.mode == .refine {
                let input = HouseBuildBox(value: (base: base, made: picture))
                picture = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: PhotoEditLock.keep(input.value.base, edited: input.value.made)) }.value.value
            }
            let name: String
            do {
                name = try await PhotoDesignLibrary.add(PhotoDesignLibrary.packed(picture), model: result.title + " · " + PerfText.done(seconds), style: ask.style ?? ask.label, ask: ask, to: id)
            } catch CocoaError.fileNoSuchFile {
                // Дизайн удалили, пока ИИ рисовал.
                throw CancellationError()
            } catch {
                throw Unsaved()
            }
            FrameKeys.shared.done(key)
            runs[id]?.done += 1
            progress(id)
            await show(picture, name, of: record)
            store.track("photo_design")
            store.registerMeaningfulAction()
            return nil
        } catch {
            let stopped = error is CancellationError || (error as? RenderStop) == .cancelled
            PerfLog.record(kind: .photoDesign, seconds: Date().timeIntervalSince(started), outcome: stopped ? .stopped : .failed, started: started)
            // Картинка пришла испорченной — просить её же незачем. На остальных ошибках ключ остаётся: успел сервер нарисовать — отдаст.
            if case ClaudeError.badResponse = error { FrameKeys.shared.done(key) }
            return error
        }
    }

    private struct Unsaved: LocalizedError {
        var errorDescription: String? { "Не хватает места на iPhone. Освободите немного и нажмите «Повторить»: картинка уже оплачена.".tr }
    }

    private func progress(_ id: UUID) {
        guard let run = runs[id], run.total > 1 else { return }
        let part = Double(run.done) / Double(run.total)
        LiveProgress.shared.update(Self.task(id), stage: String(format: "Готово %lld из %lld".tr, run.done, run.total), progress: part, step: run.done,
                                   remaining: LiveProgress.remaining(startedAt: run.startedAt, progress: part, fallback: 60))
    }

    /// Пришли из комнаты — картинка становится её «Как станет»: из нескольких стилей первая, дальше выберут сами. Любимую новая не вытесняет.
    private func show(_ picture: UIImage, _ name: String, of record: PhotoDesignRecord) async {
        guard let plan = record.plan, let run = runs[record.id], run.total == 1 || run.done == 1, PhotoDesignLibrary.record(record.id)?.kept == nil else { return }
        let input = HouseBuildBox(value: picture), id = record.id
        await Task.detached(priority: .userInitiated) {
            RoomLookStore.save(input.value, for: plan)
            if let photo = PhotoDesignLibrary.image("source.jpg", in: id) { RoomLookStore.saveBase(photo, for: plan) }
        }.value
        PhotoDesignLibrary.change(record.id) { $0.inRoom = name }
        NotificationCenter.default.post(name: MyFiles.changed, object: nil)
    }
}

/// A design by photo kept on the iPhone: Application Support/PhotoDesigns/<id>/ — source.jpg, v1.jpg…, thumb.jpg, meta.json.
struct PhotoDesignRecord: Codable, Identifiable, Equatable {
    let id: UUID
    var date: Date
    var room: String
    var mode: String
    var style: String?
    var wishes: String
    var versions: [String]
    /// Which model drew each variant (older records have none).
    var models: [String]? = nil
    /// Комната, из которой снимали: картинка живёт и у неё.
    var plan: UUID? = nil
    /// Стиль каждого варианта; пустая строка — без стиля.
    var styles: [String]? = nil
    /// Любимый вариант (имя файла) и ссылка, по которой выбирает семья: номер, адрес и варианты в ней по порядку.
    var kept: String? = nil
    var vote: String? = nil
    var voteURL: URL? = nil
    var voted: [String]? = nil
    /// Вариант, который сейчас — вид комнаты.
    var inRoom: String? = nil
    /// Картинки последнего запуска, которых ещё нет.
    var left: [PhotoDesignAsk]? = nil

    /// Варианты в ссылке; у ссылок до этого списка — первые пять.
    var choices: [String] { voted ?? Array(versions.prefix(FamilyChoice.limit)) }
}

enum PhotoDesignLibrary {
    /// Поправить запись на диске; nil — дизайна уже нет.
    @discardableResult
    static func change(_ id: UUID, _ edit: (inout PhotoDesignRecord) -> Void) -> PhotoDesignRecord? {
        guard var item = record(id) else { return nil }
        edit(&item)
        try? save(item)
        return item
    }

    /// Начатые и брошенные больше суток назад: картинок нет и взять их уже негде.
    static func sweep(now: Date = .now) {
        for item in records() where item.versions.isEmpty && now.timeIntervalSince(item.date) > 86_400 {
            try? FileManager.default.removeItem(at: directory(item.id))
            DataLedger.forget(.photoDesign, key: item.id.uuidString)
        }
    }

    /// Начали, а картинку не получили — приложение закрыли или пропала связь: сервер ещё может её отдать.
    @MainActor static func interrupted() -> PhotoDesignRecord? {
        records().filter { $0.versions.isEmpty && PhotoDesignCenter.waits($0) }.max { $0.date < $1.date }
    }

    static var folder: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("PhotoDesigns", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func directory(_ id: UUID) -> URL {
        let url = folder.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func all() -> [PhotoDesignRecord] { records().filter { !$0.versions.isEmpty }.sorted { $0.date > $1.date } }

    private static func records() -> [PhotoDesignRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url in
            (try? Data(contentsOf: url.appendingPathComponent("meta.json"))).flatMap { try? decoder.decode(PhotoDesignRecord.self, from: $0) }
        }
    }

    static func record(_ id: UUID) -> PhotoDesignRecord? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: folder.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("meta.json")))
            .flatMap { try? decoder.decode(PhotoDesignRecord.self, from: $0) }
    }

    /// Дизайн начат: фото, выбор и образцы — на диск до запуска ИИ, чтобы оплаченной картинке было куда лечь.
    static func begin(_ record: PhotoDesignRecord, source: UIImage?, samples: [MaterialReference] = []) throws {
        if let source { try write(source, name: "source.jpg", in: record.id) }
        MaterialShelf.save(samples, to: shelf(record.id))
        try save(record)
    }

    /// Свои материалы этого дизайна.
    static func shelf(_ id: UUID) -> URL { directory(id).appendingPathComponent("samples", isDirectory: true) }

    /// Картинка и её миниатюра, уже сжатые.
    struct Packed: Sendable {
        let picture: Data
        let thumb: Data?
    }

    static func pack(_ image: UIImage) throws -> Packed {
        guard let picture = image.jpegData(compressionQuality: 0.92) else { throw CocoaError(.fileWriteUnknown) }
        return Packed(picture: picture, thumb: small(image).jpegData(compressionQuality: 0.92))
    }

    /// Сжатие кадра 2K — вне главного потока.
    static func packed(_ image: UIImage) async throws -> Packed {
        let input = HouseBuildBox(value: image)
        return try await Task.detached(priority: .userInitiated) { try pack(input.value) }.value
    }

    /// Готовый вариант — в свой дизайн; `ask` — запрос, который им закончился. Возвращает имя файла.
    @discardableResult
    static func add(_ image: Packed, model: String, style: String?, ask: PhotoDesignAsk? = nil, to id: UUID) throws -> String {
        guard var item = record(id) else { throw CocoaError(.fileNoSuchFile) }
        let name = "v\(item.versions.count + 1).jpg"
        try write(image.picture, name: name, in: id)
        if let thumb = image.thumb { try write(thumb, name: "thumb.jpg", in: id) }
        // Старые записи без списка стилей: прежние варианты — стиль записи.
        item.styles = (item.styles ?? item.versions.map { _ in item.style ?? "" }) + [style ?? ""]
        item.models = (item.models ?? item.versions.map { _ in "" }) + [model]
        item.versions.append(name)
        item.style = style ?? item.style
        item.date = .now
        if let ask, let index = item.left?.firstIndex(of: ask) { item.left?.remove(at: index) }
        try save(item)
        return name
    }

    static func save(_ record: PhotoDesignRecord) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: directory(record.id).appendingPathComponent("meta.json"), options: .atomic)
        if DataLedger.project(of: .photoDesign, key: record.id.uuidString) == nil { DataLedger.record(.photoDesign, key: record.id.uuidString) }
    }

    static func write(_ image: UIImage, name: String, in id: UUID) throws {
        guard let data = image.jpegData(compressionQuality: 0.92) else { throw CocoaError(.fileWriteUnknown) }
        try write(data, name: name, in: id)
    }

    /// Телефон могли заблокировать, пока ИИ рисует: оплаченная картинка всё равно ложится на диск.
    private static func write(_ data: Data, name: String, in id: UUID) throws {
        try data.write(to: directory(id).appendingPathComponent(name), options: StoreFiles.writing)
    }

    static func writeThumbnail(_ image: UIImage, in id: UUID) throws { try write(small(image), name: "thumb.jpg", in: id) }

    private static func small(_ image: UIImage) -> UIImage {
        let side: CGFloat = 360
        let scale = min(1, side / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    static func url(_ name: String, in id: UUID) -> URL { folder.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent(name) }
    static func image(_ name: String, in id: UUID) -> UIImage? { UIImage(contentsOfFile: url(name, in: id).path) }

    /// Что рисуем: само фото или готовый вариант (`PhotoDesignAsk.name`).
    static func base(_ name: String, in id: UUID) -> UIImage? { image(name.hasPrefix("source") ? "source.jpg" : name, in: id) }

    /// Удалить дизайн: оплаченные варианты уходят в «Оплаченные» (Профиль → История кредитов).
    static func delete(_ id: UUID) {
        DataDeletion.remove(.photoDesign, key: id.uuidString, title: "Дизайн по фото")
    }
}

struct PhotoDesignRow: View {
    let record: PhotoDesignRecord

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumb = PhotoDesignLibrary.image("thumb.jpg", in: record.id) {
                    Image(uiImage: thumb).resizable().scaledToFill()
                } else {
                    Theme.panelRaised
                }
            }
            .frame(width: 88, height: 66).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                let room = PhotoDesignRoom(rawValue: record.room) ?? .other
                let style = record.style.flatMap { id in DesignStyle.all.first { $0.id == id } }
                Text(verbatim: "\(room.title.tr)\(style.map { " · \($0.title.tr)" } ?? "")").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("\(record.date.formatted(date: .abbreviated, time: .shortened)) · вариантов: \(record.versions.count)")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.faint)
        }
        .padding(10)
        .softCard(radius: 20)
    }
}

// MARK: - Проверка фото перед ИИ (на iPhone: без сети и без кредитов)

/// Тёмное, пересвеченное, смазанное или слишком маленькое фото: ИИ ошибается, а кредиты уходят.
/// Яркость и резкость (дисперсия лапласиана) считаются по серой копии ≤ 512 px, размер — по самому фото.
/// Используют «Дизайн по фото», «Примерка отделки» и «Счёт по фото».
enum PhotoQuality {
    /// Средняя яркость 0…1.
    static let darkBelow = 0.18
    static let brightAbove = 0.92
    /// Дисперсия лапласиана на копии 512 px: у резких снимков — сотни и тысячи, у сильно смазанных — единицы.
    static let blurBelow = 12.0
    /// Короткая сторона, px.
    static let minShortSide: CGFloat = 720
    private static let sampleSide = 512
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    struct Report: Equatable {
        var dark = false
        var overexposed = false
        var blurred = false
        var small = false
        /// Средняя яркость 0…1.
        var luminance = 0.5

        var hasIssues: Bool { dark || overexposed || blurred || small }

        /// Что не так — русские ключи каталога, по одному на строку.
        var problems: [String] {
            var list: [String] = []
            if dark { list.append("Фото тёмное — ИИ может ошибиться") }
            if overexposed { list.append("Фото пересвечено — детали потеряются") }
            if blurred { list.append("Фото смазано — держите телефон неподвижно") }
            if small { list.append("Фото слишком маленькое") }
            return list
        }

        /// Сводка по нескольким фото: любое замечание любого фото.
        func merged(with other: Report) -> Report {
            Report(dark: dark || other.dark, overexposed: overexposed || other.overexposed, blurred: blurred || other.blurred,
                   small: small || other.small, luminance: min(luminance, other.luminance))
        }
    }

    /// Фото из галереи сразу в разумном размере (48 Мп целиком в память не берём), с учётом поворота. Не увеличивает.
    static func downsample(_ data: Data, maxPixel: Int = 2560) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        var limit = maxPixel
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
           max(width, height) > 0 {
            limit = min(maxPixel, max(width, height))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// Оценка вне главного потока (доли секунды).
    static func assess(_ image: UIImage) async -> Report {
        let small = min(image.size.width, image.size.height) * image.scale < minShortSide
        guard let cgImage = image.cgImage else { return Report(small: small) }
        let measured = await Task.detached(priority: .userInitiated) { PhotoQuality.measure(cgImage) }.value
        guard let measured else { return Report(small: small) }
        let dark = measured.luminance < darkBelow
        // У тёмного фото мало контраста — «смазано» в этом случае не пишем, главное — свет.
        return Report(dark: dark, overexposed: measured.luminance > brightAbove,
                      blurred: !dark && measured.sharpness < blurBelow, small: small, luminance: measured.luminance)
    }

    /// «Осветлить»: автокоррекция iOS, а если всё ещё темно — плюс экспозиция.
    static func brightened(_ image: UIImage) async -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let scale = image.scale, orientation = image.imageOrientation
        let output = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            var picture = CIImage(cgImage: cgImage)
            for filter in picture.autoAdjustmentFilters(options: [CIImageAutoAdjustmentOption.redEye: false]) {
                filter.setValue(picture, forKey: kCIInputImageKey)
                if let adjusted = filter.outputImage { picture = adjusted }
            }
            guard var result = PhotoQuality.ciContext.createCGImage(picture, from: picture.extent) else { return nil }
            if let level = PhotoQuality.measure(result)?.luminance, level < 0.3 {
                let exposure = CIFilter.exposureAdjust()
                exposure.inputImage = CIImage(cgImage: result)
                exposure.ev = Float(min(2, max(0.3, log2(0.42 / max(level, 0.02)))))
                if let lighter = exposure.outputImage, let rendered = PhotoQuality.ciContext.createCGImage(lighter, from: lighter.extent) {
                    result = rendered
                }
            }
            return result
        }.value
        guard let output else { return image }
        return UIImage(cgImage: output, scale: scale, orientation: orientation)
    }

    /// Средняя яркость (0…1) и дисперсия лапласиана по серой копии ≤ 512 px.
    static func measure(_ image: CGImage) -> (luminance: Double, sharpness: Double)? {
        let long = max(image.width, image.height)
        guard long > 0 else { return nil }
        let scale = min(1, Double(sampleSide) / Double(long))
        let width = max(3, Int((Double(image.width) * scale).rounded()))
        let height = max(3, Int((Double(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let gray = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            gray.interpolationQuality = .high
            gray.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var total = 0
        for value in pixels { total += Int(value) }
        let luminance = Double(total) / Double(width * height) / 255
        var sum = 0.0, squares = 0.0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let center = Int(pixels[row + x]) * 4
                let laplacian = center - Int(pixels[row + x - 1]) - Int(pixels[row + x + 1])
                    - Int(pixels[row - width + x]) - Int(pixels[row + width + x])
                let value = Double(laplacian)
                sum += value
                squares += value * value
            }
        }
        let count = Double((width - 2) * (height - 2))
        let mean = sum / count
        return (luminance, squares / count - mean * mean)
    }
}

/// Карточка над кнопкой ИИ: что не так с фото и три выхода — переснять, осветлить (тёмное), всё равно продолжить.
/// Ничего не рисует, пока проверка не нашла замечаний.
struct PhotoQualityBanner: View {
    let report: PhotoQuality.Report?
    var checking = false
    /// Растёт, когда нажали ИИ, не ответив на предупреждение, — значок подпрыгивает.
    var nudge = 0
    var onRetake: (() -> Void)? = nil
    var onBrighten: (() -> Void)? = nil
    let onContinue: () -> Void

    var body: some View {
        if checking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Проверяем фото…").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
        } else if let report, report.hasIssues {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(Theme.orange)
                        .symbolEffect(.bounce, value: nudge)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(report.problems, id: \.self) { problem in
                            Text(problem.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                HStack(spacing: 8) {
                    if let onRetake { chip("Переснять", icon: "camera.fill", action: onRetake) }
                    if report.dark, let onBrighten { chip("Осветлить", icon: "sun.max.fill", action: onBrighten) }
                    Spacer(minLength: 0)
                }
                Button { Haptics.tap(); onContinue() } label: {
                    Text("Всё равно продолжить").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).underline()
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func chip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title.tr, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassPanel(in: MaketPlate(), chip: true)
        }
        .buttonStyle(.plain)
    }
}

/// Шторка «Сейчас — Как станет». Высоту берёт по пропорции картинки сама: внутри прокрутки её не нужно задавать.
struct BeforeAfterSlider: View {
    let before: UIImage
    let after: UIImage
    /// Картинка «как станет» нарисована ИИ — метка «Сделано ИИ» в углу.
    var madeByAI = true
    /// Только что готово: шторка один раз сама открывается от «Сейчас» к «Как станет».
    var opensItself = false
    /// Отступ меток сверху: снимок под шапкой — метки ниже неё.
    var tagTop: CGFloat = 10
    /// Подписи половин — русские ключи: у рендера из студии — «3D» и «Фото».
    var tags = ("Сейчас", "Как станет")
    /// Выше не бывает: на iPad под снимком должна быть видна карточка. Лишнее срезаем сверху и снизу поровну.
    var tallest: CGFloat?
    /// Касание — во весь экран.
    var onOpen: (() -> Void)? = nil
    @State private var split: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(before: UIImage, after: UIImage, madeByAI: Bool = true, opensItself: Bool = false, tagTop: CGFloat = 10, tags: (String, String) = ("Сейчас", "Как станет"),
         tallest: CGFloat? = nil, onOpen: (() -> Void)? = nil) {
        self.tallest = tallest
        self.tagTop = tagTop
        self.tags = tags
        self.before = before
        self.after = after
        self.madeByAI = madeByAI
        self.opensItself = opensItself
        self.onOpen = onOpen
        _split = State(initialValue: opensItself ? 1 : 0.5)
    }

    private var aspect: CGFloat {
        let size = after.size
        guard size.width > 0, size.height > 0 else { return 4 / 3 }
        return min(2, max(0.7, size.width / size.height))
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width, height = geo.size.height
            ZStack(alignment: .leading) {
                Image(uiImage: after).resizable().scaledToFill().frame(width: width, height: height).clipped()
                Image(uiImage: before).resizable().scaledToFill().frame(width: width, height: height).clipped()
                    .mask(alignment: .leading) { Rectangle().frame(width: max(0, width * split)) }
                Rectangle().fill(Theme.onScene).frame(width: 3, height: height).offset(x: width * split - 1.5)
                Image(systemName: "arrow.left.and.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 44, height: 44).background(Theme.fill, in: MaketPlate())
                    .offset(x: min(width - 44, max(0, width * split - 22)))
                MaketTag(tags.0, kind: .photo).opacity(split > 0.18 ? 1 : 0)
                    .frame(maxHeight: .infinity, alignment: .top).padding(.horizontal, 10).padding(.top, tagTop)
                MaketTag(tags.1, kind: .photo).opacity(split < 0.78 ? 1 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.horizontal, 10).padding(.top, tagTop)
                if madeByAI {
                    MadeByAIBadge()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(10)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen?() }
            // 10 точек: вертикальная прокрутка страницы не цепляет шторку.
            .gesture(DragGesture(minimumDistance: 10).onChanged { value in
                split = min(1, max(0, value.location.x / max(1, width)))
            })
        }
        .modifier(PictureHeight(aspect: aspect, tallest: tallest))
        .onAppear {
            guard opensItself, split == 1 else { return }
            if reduceMotion { split = 0.08 } else { withAnimation(.easeInOut(duration: 1.6).delay(0.4)) { split = 0.08 } }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: tags.0.tr + ", " + tags.1.tr))
        .accessibilityValue(Text(verbatim: "\(Int((1 - split) * 100)) %"))
        .accessibilityAdjustableAction { direction in
            split = min(1, max(0, split + (direction == .increment ? -0.25 : 0.25)))
        }
        .accessibilityAction { onOpen?() }
    }
}

/// Высота снимка — по его пропорции, но не больше `tallest`.
private struct PictureHeight: ViewModifier {
    let aspect: CGFloat
    let tallest: CGFloat?

    @ViewBuilder func body(content: Content) -> some View {
        if let tallest { Limit(aspect: aspect, tallest: tallest) { content } } else { content.aspectRatio(aspect, contentMode: .fit) }
    }

    private struct Limit: Layout {
        let aspect: CGFloat
        let tallest: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.replacingUnspecifiedDimensions().width
            return CGSize(width: width, height: min(width / aspect, tallest))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
        }
    }
}

/// Метка «Сделано ИИ» на картинках, которые нарисовал ИИ (дизайн по фото, рендер, примерка, план по фото).
struct MadeByAIBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.caption2.weight(.semibold))
            Text("Сделано ИИ").font(.footnote.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .glassSurface(in: MaketPlate(), tone: .dark)
        .accessibilityElement(children: .combine)
    }
}

/// «Оставить как есть» в дизайне по фото: что ИИ не трогает.
enum PhotoDesignKeep: String, CaseIterable, Identifiable {
    case openings, floor, ceiling, pipes
    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .openings: "Окно и дверь"
        case .pipes: "Трубы и розетки"
        case .floor: "Пол"
        case .ceiling: "Потолок"
        }
    }

    var english: String {
        switch self {
        case .openings: "windows and doors (position, size, frames)"
        case .ceiling: "the ceiling"
        case .pipes: "pipes, risers, sockets and switches"
        case .floor: "the floor covering"
        }
    }
}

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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var center = PhotoDesignCenter.shared

    private let entry: Entry?
    /// Стиль, выбранный заранее; `open` — сохранённый дизайн (`PhotoDesignRecord.id`).
    init(initialStyle: DesignStyle? = nil, open record: UUID? = nil, room: UUID? = nil) {
        entry = initialStyle == nil && record == nil && room == nil ? nil : Entry(style: initialStyle, room: room, record: record)
    }

    @State private var loaded = false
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
    /// Последняя правка словами: не вышло — текст возвращается в поле, а «Повторить» шлёт его же.
    @State private var sentFix: String?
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

    private static let top = "now"

    private var style: DesignStyle? { choice.style.flatMap { id in DesignStyle.all.first { $0.id == id } } }
    private var styleBinding: Binding<DesignStyle?> {
        Binding(get: { style }, set: { choice.style = $0?.id; if let id = $0?.id { savedStyle = id } })
    }
    private var plan: FloorPlan? { planID.flatMap { id in store.floorPlans.first { $0.id == id } } }
    private var current: UIImage? { results.indices.contains(shown) ? results[shown] : nil }
    private var run: PhotoDesignCenter.Run? { record.flatMap { center.runs[$0.id] } }
    private var failure: String? { record.flatMap { center.failures[$0.id] } }
    private var step: PhotoDesignStep {
        .now(hasPhoto: source != nil, drawing: run != nil || painting, results: results.count, made: made, choice: full, kept: keptShown)
    }
    /// Выбор вместе с материалами — их держит свой раздел экрана.
    private var full: PhotoDesignChoice {
        var value = choice
        value.materials = materials.map { "\($0.id.uuidString)/\($0.placement?.en ?? "")/\($0.method?.en ?? "")/\($0.note)" }
        return value
    }

    var body: some View {
        let _ = task.now("Дизайн по фото".tr, price: packLeft > 0 ? .pack(after: packLeft - 1) : billing.price(.photoDesign),
                         blocked: source == nil ? "Сначала сфотографируйте комнату" : missing, running: run != nil) {
            AITask.started("Дизайн по фото".tr) { if let current, !correction.isEmpty { fix(current) } else { generate() } }
        }
        ScrollViewReader { proxy in
            ScrollView {
                if let source { if run == nil { stage(source) } } else { hero }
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
        .onAppear { center.watching += 1 }
        .onDisappear { center.watching -= 1 }
        .onReceive(center.finished) { id in finished(id) }
        .onChange(of: center.runs[record?.id ?? UUID()]?.done) { _, _ in refresh() }
        .onChange(of: page) { _, now in if results.indices.contains(now), shown != now { shown = now; clearSaved() } }
        .onChange(of: shown) { _, now in if page != now { page = now } }
        .task(id: quoteKey) { await price() }
        .task(id: record.map { "\($0.id)/\(shown)/\(results.count)" } ?? "") { await findThings() }
        .sheet(item: $thing) { thing in if let current { PhotoThingSheet(thing: thing, picture: current, room: choice.room ?? .other) } }
        .sheet(item: $alive) { PhotoAliveSheet(image: $0.image, title: $0.title) }
        .sheet(isPresented: $voting) { if let record { FamilyVoteSheet(record: record, prices: voteQuotes) { id in self.record = PhotoDesignLibrary.vote(id, record: record.id) ?? self.record } } }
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
        // После того как блок появился на экране.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.top, anchor: .top) } }
    }

    private var caption: String {
        [(choice.room ?? .other).title.tr, style?.title.tr].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Фото ещё нет

    /// Комната до и после во всю ширину, слова — на снимке.
    private var hero: some View {
        BeforeAfterHero(before: Image("room-before"), after: Image("room-after"))
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.45), location: 0), .init(color: Color.black.opacity(0), location: 0.28),
                                       .init(color: Theme.background.opacity(0), location: 0.55), .init(color: Theme.background, location: 1)], startPoint: .top, endPoint: .bottom)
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
        if !store.photorealAvailable { InfoNote(text: "Картинки ИИ сейчас недоступны. Проверьте интернет и откройте экран ещё раз.") }
        saved
    }

    /// Пришли из комнаты, а её уже снимали: взять готовое фото.
    @ViewBuilder private var roomPhotos: some View {
        let photos = planID.map { id in Array(store.projectPhotos.filter { $0.roomID == id }.prefix(8)) } ?? []
        if !photos.isEmpty {
            SectionHeader("Фото этой комнаты")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(photos) { photo in
                        if let url = store.projectPhotoURL(photo), let image = UIImage(contentsOfFile: url.path) {
                            Button { Haptics.tap(); take(image) } label: {
                                Color.clear.frame(width: 132, height: 98).overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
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

    private func styleID(_ index: Int) -> String? { record?.styles.flatMap { $0.indices.contains(index) ? $0[index] : nil }.flatMap { $0.isEmpty ? nil : $0 } ?? record?.style }
    private func styleTitle(_ index: Int) -> String? { styleID(index).flatMap { id in DesignStyle.all.first { $0.id == id }?.title.tr } }
    private func quote(_ index: Int) -> StyleQuote? { styleID(index).flatMap { quotes[$0] } }
    private var shownArea: Double? { plan?.netFloorArea ?? area ?? StyleQuote.usualArea(choice.room ?? .other) }
    private var quoteKey: String { "\(record?.id.uuidString ?? "")/\(results.count)/\(choice.room?.rawValue ?? "")/\(area ?? 0)/\(plan?.id.uuidString ?? "")" }
    private var voteQuotes: [Double?] { results.indices.map { quote($0)?.total } }

    private func price() async {
        guard !results.isEmpty, let shownArea, let room = choice.room else { quotes = [:]; return }
        let ids = Set(results.indices.compactMap(styleID)), input = HouseBuildBox(value: plan)
        let made = await Task.detached(priority: .utility) { () -> [String: StyleQuote] in
            var out: [String: StyleQuote] = [:]
            for style in DesignStyle.all where ids.contains(style.id) { out[style.id] = StyleQuote.make(style: style, room: room, plan: input.value, area: shownArea) }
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

    private var keptShown: Bool { record.map { item in item.kept != nil && item.versions.indices.contains(shown) && item.kept == item.versions[shown] } ?? false }

    private func keep() {
        guard var item = record, item.versions.indices.contains(shown), let current else { return }
        item.kept = item.versions[shown]
        try? PhotoDesignLibrary.save(item)
        try? PhotoDesignLibrary.writeThumbnail(current, in: item.id)
        record = item
        // Пришли из комнаты — «Как станет» у неё теперь этот.
        if let plan = item.plan { RoomLookStore.save(current, for: plan); NotificationCenter.default.post(name: MyFiles.changed, object: nil) }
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
                           progress: run.total > 1 ? Double(run.done) / Double(run.total) : nil, picture: results.last ?? run.base)
            } else if let failure, current == nil {
                DesignFailureCard(text: failure) { generate() }
            } else if let current {
                result(after: current)
            }
        }
        .id(Self.top)
        if let problem { DesignFailureCard(text: problem) }
        if run == nil, current == nil { qualityBanner }
        if let current, run == nil {
            if let failure { DesignFailureCard(text: failure) { again(current) } }
            variants
            if let vote = record?.vote { FamilyVoteCard(id: vote, titles: results.indices.map { styleTitle($0) ?? "\($0 + 1)" }) { index in withAnimation(.snappy) { shown = index }; keep() } }
            fixBlock(current)
            next(before: source, after: current)
        }
        settings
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
                Text(verbatim: five.compactMap { id in DesignStyle.all.first { $0.id == id }?.title.tr }.joined(separator: ", ") + ". " + "Листайте и оставьте любимый.".tr)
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
        }
    }

    /// Предупреждение о качестве фото — до платного вызова.
    private var qualityBanner: some View {
        let retake: (() -> Void)? = UIImagePickerController.isSourceTypeAvailable(.camera) ? { showCamera = true } : nil
        return PhotoQualityBanner(report: qualityAccepted ? nil : quality, checking: checkingQuality, nudge: qualityNudge,
                                  onRetake: retake, onBrighten: { brighten() },
                                  onContinue: { withAnimation(.snappy) { qualityAccepted = true } })
    }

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
            if let plan {
                SavedLine(text: String(format: "Сохранено в комнате «%@»".tr, plan.name.tr)) { open(.room(plan.id, .design)) }
            }
        }
        .padding(12).softCard()
    }

    private var variantTitle: String {
        let made = record?.styles.flatMap { $0.indices.contains(shown) ? $0[shown] : nil }.flatMap { id in DesignStyle.all.first { $0.id == id }?.title.tr }
        let number = results.count > 1 ? String(format: "вариант %lld из %lld".tr, shown + 1, results.count) : nil
        return [made ?? style?.title.tr ?? (choice.room ?? .other).title.tr, number].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var variants: some View {
        if results.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(results.enumerated()), id: \.offset) { index, image in
                        Button { Haptics.selection(); fresh = false; withAnimation(.snappy) { shown = index }; clearSaved() } label: {
                            Color.clear.frame(width: 108, height: 80).overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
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

    private func fixBlock(_ image: UIImage) -> some View {
        let empty = correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return DesignBlock(title: "Поменять одно") {
            WishField(example: "Например: стены зелёные, вместо дивана кресло".tr, text: $correction)
            if !empty {
                let own = PhotoWish.parse(correction, colour: AssistantColors.hex(for:)) != nil
                Button { Haptics.tap(); fix(image) } label: {
                    SecondaryActionLabel(title: own ? "Перекрасить · бесплатно" : String(format: "Поправить · %@".tr, price(.photoDesign)), icon: own ? "paintbrush.pointed" : "wand.and.stars")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(painting)
            }
            Text("Поменяется только это, остальное не сдвинется.").captionStyle().fixedSize(horizontal: false, vertical: true)
        }
    }

    private func next(before: UIImage, after: UIImage) -> some View {
        VStack(spacing: 10) {
            MaketActionGroup {
                NavigationLink { DesignEstimate.screen(before: before, after: after, wish: RoomWish(style: style?.title ?? "", wishes: choice.cleanWishes), planID: plan?.id) } label: {
                    MaketActionRowLabel(symbol: "list.bullet.rectangle", title: "Посчитать смету", detail: "сколько стоит такой ремонт", priceKind: plan == nil ? "vision" : nil,
                                        separator: true, clip: "smeta")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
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
            PrimaryButton(title: drawTitle, icon: "wand.and.stars") { generate() }
                .maketDisabled(missing, dims: false)
            if missing == nil {
                Text(verbatim: (drawsFive ? "Две‑три минуты, картинки появляются по одной. Какая не получится — кредиты за неё вернутся." : "Около минуты. Не получится — кредиты вернутся.").tr)
                    .captionStyle().multilineTextAlignment(.center)
            }
        case .keep:
            PrimaryButton(title: styleTitle(shown).map { String(format: "Оставить «%@»".tr, $0) } ?? "Оставить этот", icon: "checkmark") { keep() }
            Button { Haptics.tap(); share() } label: { SecondaryActionLabel(title: "Отправить", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
        case .send:
            PrimaryButton(title: "Отправить", icon: "paperplane") { share() }
            Button { Haptics.tap(); generate() } label: { SecondaryActionLabel(title: String(format: "Ещё вариант · %@".tr, variantPrice), icon: "arrow.clockwise") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .maketDisabled(missing, dims: true)
        }
    }

    /// Чего не хватает до запуска. Нераспознанный образец в картинку не попадёт — не даём заплатить без него.
    private var missing: String? {
        if let reason = choice.missing { return reason }
        if materials.contains(where: \.recognizing) { return "Подождите: ИИ распознаёт ваш материал" }
        if materials.contains(where: { $0.failure != nil }) { return "Материал не распознан — повторите или уберите его" }
        return nil
    }

    /// Пять стилей сразу; часть уже есть — рисуем только недостающие.
    private var drawsFive: Bool { choice.mode == .redesign && choice.several }
    private var five: [String] { PhotoStyles.five(first: choice.style) }
    private var wanted: [String] {
        let left = PhotoStyles.missing(five, made: record?.styles ?? [])
        // Все пять уже нарисованы, а выбор поменяли — рисуем заново.
        return left.isEmpty ? five : left
    }
    private var fivePrice: String {
        if packLeft >= wanted.count { return "из пакета".tr }
        guard let first = MaketPrice.credits(.photoDesign) else { return MaketPrice.label(nil) }
        return MaketPrice.label(first + (wanted.count - 1) * (MaketPrice.credits(.photoDesignStyle) ?? first))
    }

    private var drawTitle: String {
        if drawsFive { return (wanted.count == 5 ? "Пять стилей".tr : String(format: "Ещё стилей: %lld".tr, wanted.count)) + " · " + fivePrice }
        guard choice.mode == .redesign, let style else { return String(format: "Сделать · %@".tr, variantPrice) }
        return String(format: "Сделать «%@» · %@".tr, style.title.tr, variantPrice)
    }

    private var startNote: String { MaketPrice.promise(MaketPrice.credits(.photoDesign), pack: packLeft > 0) }

    /// Остался пакет картинок — платится из него, а не кредитами.
    private var packLeft: Int {
        guard billing.me?.enabled == true else { return 0 }
        return billing.me?.packs?[BillingView.packKey("imageEdit")] ?? 0
    }

    private func price(_ kind: MaketPrice.Kind) -> String { packLeft > 0 ? "из пакета".tr : MaketPrice.label(MaketPrice.credits(kind)) }

    /// Новый стиль к уже сделанному дизайну — своя цена, иначе — цена варианта (цены — с сервера).
    private var variantPrice: String {
        let other = record?.style != nil && choice.mode == .redesign && choice.style != record?.style && !results.isEmpty
        return price(other ? .photoDesignStyle : .photoDesign)
    }

    // MARK: Действия

    private func enter() {
        library = PhotoDesignLibrary.all()
        guard !loaded else { refresh(); return }
        loaded = true
        let entry = entry ?? Self.next
        Self.next = Entry()
        choice.style = entry.style?.id ?? DesignStyle.all.first { $0.id == savedStyle }?.id
        choice.mode = entry.style == nil ? PhotoDesignMode(rawValue: savedMode) ?? .redesign : .redesign
        // Обычно — пять стилей разом; стиль выбрали в «Идеях» или кредитов хватает только на одну картинку — один.
        let cost = MaketPrice.credits(.photoDesign).map { $0 * 5 }
        choice.several = entry.style == nil && (cost == nil || packLeft >= 5 || MaketPrice.balance.map { $0 >= cost ?? 0 } ?? true)
        planID = entry.room
        if let id = entry.record, let item = library.first(where: { $0.id == id }) { show(item) }
        else if let active = center.runs.keys.first, entry.start == nil, entry.room == nil, entry.style == nil, let item = PhotoDesignLibrary.record(active) {
            // Картинку ещё рисуют: вернулись на экран — показать ход, а не пустое начало.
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
        choice.several = false
        choice.wishes = item.wishes
        materials = []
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
        if failure != nil, let sentFix { if correction.isEmpty { correction = sentFix } } else { sentFix = nil }
    }

    private func remove(_ item: PhotoDesignRecord) {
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

    /// Новый вариант из исходного фото.
    private func generate() {
        guard let source, missing == nil, run == nil else { return }
        // Фото с замечанием: сначала ответ на предупреждение — кредиты не тратятся впустую.
        if quality?.hasIssues == true, !qualityAccepted, results.isEmpty {
            qualityNudge += 1
            Haptics.warning()
            return
        }
        sentFix = nil
        if drawsFive {
            launch(base: source, name: lighter ? "source+" : "source", mode: .redesign, styles: wanted, wishes: choice.cleanWishes)
        } else {
            launch(base: source, name: lighter ? "source+" : "source", mode: choice.mode, styles: [choice.style], wishes: choice.cleanWishes)
        }
        made = full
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
            case .walls(let hex): look.wall = FinishChoice.linear(hex: hex)
            case .ceiling(let hex): look.ceiling = FinishChoice.linear(hex: hex)
            case .floor(let id): look.floor = id
            }
            do {
                let output = try await FinishEngine.apply(image, choice: look, maxSide: 2048)
                try PhotoDesignLibrary.add(output.image, model: "iPhone", style: styleID(shown), to: record.id)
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
        sentFix = text
        launch(base: image, name: record?.versions.indices.contains(shown) == true ? record?.versions[shown] ?? "" : "", mode: .refine, styles: [nil], wishes: text)
        correction = ""
    }

    /// «Повторить» при готовых вариантах: то же, что не вышло, — правка словами или новый вариант.
    private func again(_ image: UIImage) {
        if sentFix != nil { fix(image) } else { generate() }
    }

    /// `name` — что рисуем: по нему повтор после обрыва узнаёт уже оплаченный ответ, даже если экран открыли заново.
    private func launch(base: UIImage, name: String, mode: PhotoDesignMode, styles: [String?], wishes: String) {
        guard let source else { return }
        problem = nil
        var item = record ?? PhotoDesignRecord(id: UUID(), date: .now, room: (choice.room ?? .other).rawValue, mode: choice.mode.rawValue,
                                               style: choice.style, wishes: choice.cleanWishes, versions: [], plan: planID)
        item.room = (choice.room ?? .other).rawValue
        do { try PhotoDesignLibrary.begin(item, source: results.isEmpty ? source : nil) } catch {
            problem = "Не хватает места на iPhone. Освободите немного и попробуйте ещё раз."
            return
        }
        record = item
        let kept = PhotoDesignKeep.allCases.filter { choice.keep.contains($0.rawValue) }.map(\.english)
        center.start(styles.map { PhotoDesignCenter.Ask(base: base, name: name, room: choice.room ?? .other, mode: mode, style: $0, wishes: wishes, keep: kept, materials: materials) },
                     record: item, store: store)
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

/// Дизайны по фото «в работе». Экран закрыли — картинка всё равно ложится в свой дизайн и в свою комнату; вернулись — видно ход.
@MainActor final class PhotoDesignCenter: ObservableObject {
    static let shared = PhotoDesignCenter()

    struct Ask {
        let base: UIImage
        /// Что это за картинка: «source», «v2.jpg».
        let name: String
        let room: PhotoDesignRoom
        let mode: PhotoDesignMode
        let style: String?
        /// Как написал человек.
        let wishes: String
        /// Что не трогать, по‑английски.
        let keep: [String]
        let materials: [MaterialReference]
    }

    struct Run {
        let base: UIImage
        let startedAt: Date
        /// Сколько картинок просили и сколько уже есть.
        var total = 1
        var done = 0
    }

    /// По номеру дизайна (`PhotoDesignRecord.id`).
    @Published private(set) var runs: [UUID: Run] = [:]
    /// Почему в последний раз не вышло; новый запуск стирает.
    @Published private(set) var failures: [UUID: String] = [:]
    /// Работа над этим дизайном кончилась (получилось или нет).
    let finished = PassthroughSubject<UUID, Never>()
    /// Сколько экранов «Дизайна по фото» открыто: ход, картинку и ошибку они показывают сами, иначе скажет общая плашка.
    var watching = 0
    /// Ключ варианта, ответ на который не дошёл (связь, срок): тот же запрос ещё раз забирает готовую картинку без второй оплаты.
    private var pending: [String: String] = [:]
    /// Рисуем сразу не больше стольких: сервер берёт запросы по порядку, а картинка в памяти большая.
    private static let lanes = 3

    /// Пока ИИ рисует: картинка рисуется, только пока приложение открыто. Несколько стилей — по одной картинке, каждая ложится
    /// в дизайн, как только готова; какие‑то не вышли — остальные на месте.
    func start(_ asks: [Ask], record: PhotoDesignRecord, store: AppStore) {
        let id = record.id
        guard runs[id] == nil, let first = asks.first else { return }
        failures[id] = nil
        runs[id] = Run(base: first.base, startedAt: Date(), total: asks.count)
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            var errors: [Error] = [], at = 0
            while at < asks.count {
                let part = Array(asks[at..<min(at + Self.lanes, asks.count)])
                at += part.count
                await withTaskGroup(of: Error?.self) { group in
                    for ask in part {
                        let job = HouseBuildBox(value: (ask: ask, record: record, store: store))
                        group.addTask { @MainActor in await PhotoDesignCenter.shared.draw(job.value.ask, record: job.value.record, store: job.value.store) }
                    }
                    for await error in group { if let error { errors.append(error) } }
                }
                // Кредиты кончились, нет сети, остановили — следующие стили ждёт то же самое.
                if !errors.isEmpty { break }
            }
            let made = runs[id]?.done ?? 0
            runs[id] = nil
            if runs.isEmpty { UIApplication.shared.isIdleTimerDisabled = false }
            if let error = errors.first {
                failures[id] = made > 0 ? String(format: "Готово %lld из %lld.".tr, made, asks.count) + " " + error.localizedDescription : error.localizedDescription
                if watching > 0 { HelperCenter.shared.noted(error, action: "Дизайн по фото") } else {
                    let left = asks.filter { ask in !(PhotoDesignLibrary.record(id)?.styles ?? []).contains(ask.style ?? "") }
                    HelperCenter.shared.failed(error, action: "Дизайн по фото") { [weak self] in self?.start(left.isEmpty ? asks : left, record: record, store: store) }
                }
                Haptics.warning()
            }
            if made > 0 {
                HelperCenter.shared.worked("Дизайн по фото")
                Haptics.success()
                if watching == 0 {
                    UndoCenter.shared.ready("Дизайн по фото готов") {
                        PhotoDesignView.next = PhotoDesignView.Entry(record: id)
                        AppNavigator.shared.go(.designPhoto)
                    }
                }
            }
            finished.send(id)
        }
    }

    /// Одна картинка; nil — вышло.
    private func draw(_ ask: Ask, record: PhotoDesignRecord, store: AppStore) async -> Error? {
        let id = record.id, started = Date()
        let samples = ask.materials.map { "\($0.id.uuidString)/\($0.placement?.en ?? "")/\($0.method?.en ?? "")/\($0.note)" }.joined(separator: ";")
        let signature = [id.uuidString, "\(record.versions.count)", ask.mode.rawValue, ask.room.rawValue, ask.style ?? "", ask.wishes, ask.keep.joined(separator: ","), samples,
                         ask.name].joined(separator: "|")
        let key = pending[signature] ?? "photodesign:\(id.uuidString.prefix(8)):\(record.versions.count)\(RenderJobKey.nonce())"
        pending[signature] = key
        // Цена с кнопки: дороже сервер не спишет, а спросит.
        let launch = AILaunch(.photoDesign, price: BillingCenter.shared.price(.photoDesign),
                              place: record.plan.flatMap { store.planInAnyObject($0) }.map { AIPlace(title: $0.name, planID: $0.id) })
        do {
            var english = ask.wishes.isEmpty ? "" : await store.englishPrompt(ask.wishes)
            if !ask.keep.isEmpty { english += (english.isEmpty ? "" : ". ") + "Keep exactly as in the photo: " + ask.keep.joined(separator: ", ") }
            let style = ask.style.flatMap { id in DesignStyle.all.first { $0.id == id } }
            let prompt = ask.mode.prompt(room: ask.room, style: style, wishesEnglish: english)
            let samples = await ask.materials.preparedForRender(store)
            do {
                let result = try await launch.run {
                    try await RenderRetry.run(track: false) {
                        try await store.photorealRender(ask.base, prompt: prompt, references: samples, requestKey: key)
                    }
                }
                pending[signature] = nil
                let seconds = Date().timeIntervalSince(started)
                PerfLog.record(kind: .photoDesign, seconds: seconds, firstFrame: seconds, engine: result.title, credits: result.chargedCredits, started: started)
                // Правка словами: всё, чего просьба не касалась, возвращаем с исходной картинки точка в точку.
                var picture = result.image
                if ask.mode == .refine {
                    let input = HouseBuildBox(value: (base: ask.base, made: picture))
                    picture = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: PhotoEditLock.keep(input.value.base, edited: input.value.made)) }.value.value
                }
                try PhotoDesignLibrary.add(picture, model: result.title + " · " + PerfText.done(seconds), style: ask.style, to: id)
                runs[id]?.done += 1
                // Пришли из комнаты — картинка возвращается в неё: это её «Как станет». Из нескольких стилей — первый, дальше выберут сами.
                if let plan = record.plan, (runs[id]?.total ?? 1) == 1 || runs[id]?.done == 1 {
                    RoomLookStore.save(picture, for: plan)
                    if let photo = PhotoDesignLibrary.image("source.jpg", in: id) { RoomLookStore.saveBase(photo, for: plan) }
                    NotificationCenter.default.post(name: MyFiles.changed, object: nil)
                }
                store.track("photo_design")
                store.registerMeaningfulAction()
                return nil
            } catch {
                let stopped = error is CancellationError || (error as? RenderStop) == .cancelled
                PerfLog.record(kind: .photoDesign, seconds: Date().timeIntervalSince(started), outcome: stopped ? .stopped : .failed, started: started)
                // Сервер ответил отказом — картинки нет, следующий запуск новый; обрыв связи — ключ остаётся.
                if error is ClaudeError { pending[signature] = nil }
                return error
            }
        }
    }
}

/// «Посчитать смету» после «Дизайна по фото» и «Примерить отделку»: стиль, пожелания и картинка уходят вместе с фото.
/// Комната уже есть — новую не заводим, сразу её «Смета».
enum DesignEstimate {
    @MainActor @ViewBuilder static func screen(before: UIImage, after: UIImage, wish: RoomWish, planID: UUID?) -> some View {
        if let planID { PlaceView(.room(planID, .estimate)) } else { PhotoRoomView(initialPhotos: [before], wish: wish, after: after) }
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
    /// Любимый вариант (имя файла) и ссылка, по которой выбирает семья.
    var kept: String? = nil
    var vote: String? = nil
}

enum PhotoDesignLibrary {
    /// Запомнить ссылку голосования; nil — дизайна уже нет.
    static func vote(_ vote: String?, record id: UUID) -> PhotoDesignRecord? {
        guard var item = record(id) else { return nil }
        item.vote = vote
        try? save(item)
        return item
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

    static func all() -> [PhotoDesignRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url -> PhotoDesignRecord? in
            guard let data = try? Data(contentsOf: url.appendingPathComponent("meta.json")) else { return nil }
            return try? decoder.decode(PhotoDesignRecord.self, from: data)
        }
        .filter { !$0.versions.isEmpty }
        .sorted { $0.date > $1.date }
    }

    static func record(_ id: UUID) -> PhotoDesignRecord? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: folder.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("meta.json")))
            .flatMap { try? decoder.decode(PhotoDesignRecord.self, from: $0) }
    }

    /// Дизайн начат: фото и выбор — на диск до запуска ИИ, чтобы оплаченной картинке было куда лечь.
    static func begin(_ record: PhotoDesignRecord, source: UIImage?) throws {
        if let source { try write(source, name: "source.jpg", in: record.id) }
        try save(record)
    }

    /// Готовый вариант — в свой дизайн.
    static func add(_ image: UIImage, model: String, style: String?, to id: UUID) throws {
        guard var item = record(id) else { throw CocoaError(.fileNoSuchFile) }
        let name = "v\(item.versions.count + 1).jpg"
        try write(image, name: name, in: id)
        try writeThumbnail(image, in: id)
        // Старые записи без списка стилей: прежние варианты — стиль записи.
        item.styles = (item.styles ?? item.versions.map { _ in item.style ?? "" }) + [style ?? item.style ?? ""]
        item.models = (item.models ?? item.versions.map { _ in "" }) + [model]
        item.versions.append(name)
        item.style = style ?? item.style
        item.date = .now
        try save(item)
    }

    static func save(_ record: PhotoDesignRecord) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: directory(record.id).appendingPathComponent("meta.json"), options: .atomic)
        if DataLedger.project(of: .photoDesign, key: record.id.uuidString) == nil { DataLedger.record(.photoDesign, key: record.id.uuidString) }
    }

    static func write(_ image: UIImage, name: String, in id: UUID) throws {
        guard let data = image.jpegData(compressionQuality: 0.92) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: directory(id).appendingPathComponent(name), options: [.atomic, .completeFileProtection])
    }

    static func writeThumbnail(_ image: UIImage, in id: UUID) throws {
        let side: CGFloat = 360
        let scale = min(1, side / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        try write(small, name: "thumb.jpg", in: id)
    }

    static func image(_ name: String, in id: UUID) -> UIImage? {
        UIImage(contentsOfFile: folder.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent(name).path)
    }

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
    /// Касание — во весь экран.
    var onOpen: (() -> Void)? = nil
    @State private var split: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(before: UIImage, after: UIImage, madeByAI: Bool = true, opensItself: Bool = false, tagTop: CGFloat = 10, tags: (String, String) = ("Сейчас", "Как станет"),
         onOpen: (() -> Void)? = nil) {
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
        .aspectRatio(aspect, contentMode: .fit)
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

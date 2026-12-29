import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import Combine

// MARK: - «Фасад дома»: фото → каким сделать → результат. Можно и без фото — описать словами.
// Рисует приложение, а не экран (`FacadeCenter`): ушли и вернулись — видно ход или готовое.

/// Каким сделать дом или участок: готовые ответы вместо пустого поля.
struct FacadeLook: Identifiable, Hashable {
    let id: String
    /// Русский ключ.
    let title: String
    let english: String
    /// Тот же домик с этой отделкой или двором.
    var picture: String { "facade-" + id }
    /// Отделка и кровля в анкете «Смета дома» (`HouseOptions`); у двора сметы дома нет.
    var estimate: (facade: String, cover: String)? {
        switch id {
        case "plaster", "classic": return ("bark", id == "classic" ? "ceramic" : "seamroof")
        case "mix": return ("bark", "seamroof")
        case "brick": return ("clinker", "metaltile")
        case "wood", "barn", "scandi": return ("planken", "seamroof")
        default: return nil
        }
    }

    static let house: [FacadeLook] = [
        .init(id: "plaster", title: "Светлая штукатурка", english: "smooth light warm-white plaster facade with graphite window frames and a dark roof"),
        .init(id: "brick", title: "Клинкерный кирпич", english: "clinker brick facade in warm brown tones with neat grey joints and graphite window frames"),
        .init(id: "wood", title: "Дерево", english: "natural vertical timber cladding, larch planks with a soft matte oil finish, black window frames"),
        .init(id: "mix", title: "Штукатурка и дерево", english: "white plaster facade combined with vertical timber accents around the entrance and windows"),
        .init(id: "stone", title: "Камень", english: "natural sandstone cladding on the plinth and entrance, light plaster above"),
        .init(id: "barn", title: "Барнхаус", english: "modern barnhouse look: dark standing-seam metal roof running down the walls, timber gable, large windows"),
        .init(id: "scandi", title: "Скандинавский", english: "Scandinavian house: painted timber cladding, white trims, simple clean details"),
        .init(id: "classic", title: "Классика", english: "classic facade with cornices, window surrounds, light plaster and a stone plinth"),
    ]
    static let yard: [FacadeLook] = [
        .init(id: "lawn", title: "Газон и дорожки", english: "neat lawn, wide concrete paver paths and low path lights"),
        .init(id: "terrace", title: "Терраса", english: "timber deck terrace with outdoor furniture and soft warm lighting"),
        .init(id: "garden", title: "Сад и клумбы", english: "layered garden with ornamental grasses, shrubs and flower beds"),
        .init(id: "parking", title: "Навес для машин", english: "light carport with a paved driveway next to the house"),
        .init(id: "pines", title: "Сосны и мох", english: "natural pine garden with moss, boulders and gravel paths"),
        .init(id: "fence", title: "Забор и ворота", english: "modern fence and sliding gate matching the house"),
    ]
}

struct FacadeView: View {
    enum Subject: Hashable { case house, yard }
    /// Для снимков экрана: готовый результат без ИИ.
    var demo = false

    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    /// Сколько видно от верха до кнопок.
    @State private var tall: CGFloat = 0
    @Environment(\.openPlace) private var open
    @ObservedObject private var center = FacadeCenter.shared
    @State private var subject: Subject = .house
    @State private var look: FacadeLook?
    @State private var wishes = ""
    @StateObject private var task = AITask()
    @State private var source: UIImage?
    /// Без фото: рисуем по описанию.
    @State private var byWords = false
    @State private var results: [UIImage] = []
    @State private var shown = 0
    /// С чем сделан последний вариант: поменяли — главная кнопка снова рисует.
    @State private var made: String?
    @State private var fresh = false
    @State private var problem: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showGallery = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var captured: UIImage?
    @State private var shareFile: SharedFile?
    @State private var sending = false
    @State private var viewing: PhotoSheetItem?
    @State private var savedToPhotos = false
    @State private var savedToFiles = false
    /// Чем сделан каждый вариант — рядом с `results`: подпись, цена и «Ещё вариант» берутся отсюда, а не из выбранного внизу.
    @State private var asks: [FacadeCenter.Ask] = []
    /// Стены дома, если он снят или собран из комнат: тогда цена — за весь дом.
    @State private var walls: Double?
    @State private var fence: Double?

    private static let top = "now"
    private var ask: FacadeCenter.Ask? { asks.indices.contains(shown) ? asks[shown] : nil }
    private var added: [String] { ask?.added ?? [] }
    private var current: UIImage? { results.indices.contains(shown) ? results[shown] : nil }
    private var clean: String { wishes.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var signature: String { [subject == .house ? "house" : "yard", look?.id ?? "", clean].joined(separator: "|") }
    private var started: Bool { source != nil || byWords }
    /// Сверху снимок во всю ширину: ваш дом, а после рисования — шторка «сейчас и как станет».
    private var staged: Bool { started && center.run == nil && (current != nil || source != nil) }
    private var pictured: Bool { !started || staged }

    var body: some View {
        let _ = task.now("Фасад дома".tr, price: BillingCenter.shared.price(kind == "image" ? .picture : .facade), blocked: started ? missing : "Сначала сфотографируйте дом", running: center.run != nil) {
            AITask.started("Фасад дома".tr) { draw() }
        }
        ScrollViewReader { proxy in
            ScrollView {
                if !started { hero } else if staged { stage }
                VStack(alignment: .leading, spacing: 14) {
                    if started { work } else { start }
                }
                .padding(.horizontal, 20).padding(.top, started ? 12 : 0).padding(.bottom, 20)
                .readableWidth()
            }
            .ignoresSafeArea(.container, edges: pictured ? .top : [])
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: center.run == nil) { _, _ in toTop(proxy) }
            .onChange(of: center.failure) { _, now in if now != nil { toTop(proxy) } }
        }
        .screenBackground()
        .maketPinned { bar }
        // Под шапкой снимок во всю ширину; название нужно, только пока ИИ рисует или дом описывают словами.
        .pageTitle(pictured ? "" : "Фасад дома".tr).helperScreen("Фасад дома")
        .aiTask(task, words: $wishes)
        .toolbarBackground(pictured ? .hidden : .automatic, for: .navigationBar)
        .onAppear(perform: restore)
        .onAppear { center.watching += 1 }
        .onAppear { walls = HouseMoney.walls(store); fence = ParcelStore.load(store.activeProjectID)?.layout?.perimeter }
        .onDisappear { center.watching -= 1 }
        .onReceive(center.painted) { show($0) }
        .onChange(of: pickerItem) { _, item in Task { await load(item) } }
        .photosPicker(isPresented: $showGallery, selection: $pickerItem, matching: .images)
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $captured).ignoresSafeArea() }
        .onChange(of: captured) { _, image in
            guard let image else { return }
            captured = nil
            take(image)
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image]) { importImage($0) }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .fullScreenCover(item: $viewing) { item in RenderResultView(image: item.image, title: "Фасад дома", origin: .photo) }
    }

    private func toTop(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.top, anchor: .top) } }
    }

    // MARK: Начало

    /// Дом до и после во всю ширину, слова — на снимке.
    private var hero: some View {
        BeforeAfterHero(before: Image("house-before"), after: Image("house-after"), tall: 470)
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.4), location: 0), .init(color: Color.black.opacity(0), location: 0.26),
                                       // Слова стоят на снимке: в светлой теме подложка под ними плотнее.
                                       .init(color: Theme.background.opacity(0), location: typeSize.isBig ? 0.28 : scheme == .light ? 0.42 : 0.6),
                                       .init(color: Theme.background.opacity(typeSize.isBig || scheme == .light ? 0.86 : 0.55), location: typeSize.isBig ? 0.52 : scheme == .light ? 0.62 : 0.82), .init(color: Theme.background, location: 1)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    Text(verbatim: "Ваш дом с новым фасадом".tr.held).maketFont(32, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: "Снимите дом или двор. Форма и ракурс останутся на месте.".tr.held).font(.body).foregroundStyle(Theme.inkSecondary)
                }
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24).padding(.bottom, 14)
                .allowsHitTesting(false)
            }
    }

    @ViewBuilder private var start: some View {
        if let problem { DesignFailureCard(text: problem) }
        MaketActionGroup {
            MaketActionRow(symbol: "text.cursor", title: "Без фото, по описанию", detail: "дома ещё нет или снять не получается", separator: true, clip: "magic") {
                withAnimation(.snappy) { byWords = true }
            }
            MaketActionRow(symbol: "folder", title: "Картинка из файлов", detail: "рисунок или фото из «Файлов»", clip: "docs") { showFiles = true }
        }
        FeatureGuideCard(.facade)
    }

    // MARK: Работа

    @ViewBuilder private var work: some View {
        Group {
            if let run = center.run {
                AIWaitCard(.facade, stage: "Рисуем", startedAt: run.startedAt, picture: run.base)
            } else if let current {
                result(current)
            }
        }
        .id(Self.top)
        if center.run == nil, let failure = center.failure { DesignFailureCard(text: failure) { center.again(store) } }
        if let problem { DesignFailureCard(text: problem) }
        if let current, center.run == nil {
            if ask?.isPlot != true { yard }
            next(current)
        }
        DesignBlock(title: "Что на фото?") {
            PillSegmented(selection: $subject, segments: [PillSegment("Дом", value: Subject.house), PillSegment("Участок", value: Subject.yard)], style: .neutral)
                .onChange(of: subject) { _, _ in look = nil }
        }
        DesignBlock(title: "Каким сделать?", asks: missing != nil) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    if subject == .house { ForEach(FacadeLook.house) { wear($0) } } else { ForEach(FacadeLook.yard) { tile($0) } }
                }
                .scrollTargetLayout()
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
            .scrollTargetBehavior(.viewAligned)
            if subject == .house, walls == nil, HouseMoney.known {
                Text("Цена — за квадратный метр стены, с работой. Снимите дом — посчитаем за весь.").captionStyle()
            }
        }
        DesignBlock(title: "Пожелания", value: look == nil ? nil : "по желанию") {
            WishField(example: (byWords ? "Например: одноэтажный дом с террасой, тёмная крыша" : "Например: тёмная крыша, подсветка входа").tr, text: $wishes)
        }
        if byWords, source == nil {
            Button { Haptics.tap(); withAnimation(.snappy) { byWords = false } } label: { SecondaryActionLabel(title: "Всё-таки по фото", icon: "camera") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        ApplePlaygroundButton(prompt: [look?.english, clean.isEmpty ? nil : clean].compactMap { $0 }.joined(separator: ". ")) { image in
            center.keep(image, as: request)
            show(image)
        }
    }

    @ViewBuilder private var stage: some View {
        if let current, let source {
            BeforeAfterSlider(before: source, after: current, opensItself: fresh, tagTop: 112, tallest: width == .regular ? (tall > 0 ? tall * 0.6 : 620) : nil) { viewing = PhotoSheetItem(image: current) }
                .overlay(alignment: .top) { shade }
                .id(shown)
        } else if let picture = current ?? source {
            Color.clear.frame(height: 430)
                .overlay { Image(uiImage: picture).resizable().scaledToFill() }
                .clipped()
                .overlay(alignment: .top) { shade }
                .overlay { LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: UnitPoint(x: 0.5, y: 0.72), endPoint: .bottom).allowsHitTesting(false) }
                .overlay(alignment: .bottomTrailing) {
                    if current == nil { AnotherPhotoMenu(camera: { showCamera = true }, gallery: { showGallery = true }).padding(.trailing, 20).padding(.bottom, 18) }
                    else { MadeByAIBadge().padding(.trailing, 20).padding(.bottom, 18) }
                }
                .contentShape(Rectangle())
                .onTapGesture { if let current { viewing = PhotoSheetItem(image: current) } }
                .accessibilityElement(children: .contain)
        }
    }

    /// Часы и «Назад» читаются на любом снимке.
    private var shade: some View {
        LinearGradient(colors: [Color.black.opacity(0.5), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 130).allowsHitTesting(false)
    }

    /// Под снимком: что за отделка, варианты и другое фото.
    private func result(_ after: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: resultTitle).font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
                if let money = resultMoney { Text(verbatim: money).font(.headline).monospacedDigit().foregroundStyle(Theme.ink) }
                if results.count > 1 { Text(verbatim: String(format: "вариант %lld из %lld".tr, shown + 1, results.count)).font(.subheadline).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            if results.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(results.indices, id: \.self) { index in
                            Button { Haptics.selection(); fresh = false; withAnimation(.snappy) { shown = index }; clearSaved() } label: {
                                Color.clear.frame(width: 108, height: 80).overlay { Image(uiImage: results[index]).resizable().scaledToFill() }.clipped()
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
            HStack(spacing: 10) {
                Button("Приблизить") { Haptics.tap(); viewing = PhotoSheetItem(image: after) }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                Spacer(minLength: 0)
                AnotherPhotoMenu(onCard: true, camera: { showCamera = true }, gallery: { showGallery = true })
            }
            SavedLine(text: "Сохранено в «Моих рендерах»") { open(.pictures) }
        }
        .padding(16).softCard()
    }

    /// «Дерево · Терраса · Забор».
    private var resultTitle: String {
        let plot = ask?.isPlot == true
        let base = ((plot ? FacadeLook.yard : FacadeLook.house).first { $0.id == ask?.style }?.title ?? (plot ? "Новый двор" : "Новый фасад")).tr
        let more = added.compactMap { id in FacadeLook.yard.first { $0.id == id }?.title.tr }
        return ([base] + more).joined(separator: " · ")
    }

    /// Фасад и двор вместе — ориентир с работой; дом не снят — цены за дом нет, и сумму не выдумываем.
    private var resultMoney: String? {
        guard HouseMoney.known, ask?.isPlot != true else { return nil }
        let place = HouseMoney.place(store)
        let yard = added.reduce(0) { $0 + (YardAddition.of($1, fence: fence)?.cost(place) ?? 0) }
        guard let walls, let id = ask?.style, let wear = HouseWear.of(id) else { return yard > 0 ? String(format: "двор ≈ %@".tr, CalculationEngine.money(yard)) : nil }
        return "≈ " + CalculationEngine.money(wear.price(area: walls, place) + yard)
    }

    /// Фасады листаются крупно, как одежда: вид, цена с работой и сколько лет не трогать.
    private func wear(_ item: FacadeLook) -> some View {
        let on = look == item, wear = HouseWear.of(item.id)
        return Button { Haptics.selection(); withAnimation(.snappy) { look = on ? nil : item } } label: {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.frame(width: 236, height: 168).overlay { Image(item.picture).resizable().scaledToFill() }.clipped()
                    .modifier(StyleTileFrame(on: on))
                WearWords(title: item.title.tr, price: wear.flatMap { HouseMoney.price($0, area: walls, store) }, care: wear?.care.tr)
                    .frame(width: 236, alignment: .leading).padding(.leading, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Дом вместе с двором

    /// Забор, сад, терраса, стоянка — по одному касанию к тому дому, что уже нарисован.
    private var yard: some View {
        DesignBlock(title: "Добавить во двор") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(["terrace", "garden", "parking", "fence"].compactMap { id in FacadeLook.yard.first { $0.id == id } }) { addition($0) }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
            Text("Дом останется вашим: меняется только двор.").captionStyle()
        }
    }

    private func addition(_ item: FacadeLook) -> some View {
        let done = added.contains(item.id), info = YardAddition.of(item.id, fence: fence)
        return Button { Haptics.tap(); addToYard(item) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.frame(width: 148, height: 108).overlay { Image(item.picture).resizable().scaledToFill() }.clipped()
                    .modifier(StyleTileFrame(on: done))
                    .overlay(alignment: .bottomLeading) { if !done { MaketTag(price("imageEdit"), kind: .photo).padding(8) } }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if done { Text("стоит").font(.footnote).foregroundStyle(Theme.success) } else if let info {
                        Text(verbatim: yardNote(info)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                .frame(width: 148, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(done)
        .accessibilityElement(children: .combine)
    }

    /// «+ 286 000 ₽ · 24 м²».
    private func yardNote(_ info: YardAddition) -> String {
        let size = info.unit == "м" ? Units.run(info.amount) : Units.area(info.amount, digits: 0)
        guard HouseMoney.known else { return size }
        return "+ " + CalculationEngine.money(info.cost(HouseMoney.place(store))) + " · " + size
    }

    private func addToYard(_ item: FacadeLook) {
        guard center.run == nil, let base = current ?? source, !added.contains(item.id) else { return }
        problem = nil
        center.start(FacadeCenter.Ask(source: base, yard: true, look: item.id, english: item.english, wishes: ask?.wishes ?? "", origin: source, house: ask?.style, added: added + [item.id]), store: store)
    }

    private func tile(_ item: FacadeLook) -> some View {
        let on = look == item
        return Button { Haptics.selection(); withAnimation(.snappy) { look = on ? nil : item } } label: {
            VStack(spacing: 6) {
                Color.clear.frame(width: 132, height: 112).overlay { Image(item.picture).resizable().scaledToFill() }.clipped()
                    .modifier(StyleTileFrame(on: on))
                Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Theme.ink : Theme.inkSecondary).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: 132)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Смета дома откроется с этой отделкой: размеры и остальное человек уже выбирал — остаются.
    private func openEstimate() {
        if let choice = FacadeLook.house.first(where: { $0.id == ask?.style })?.estimate {
            let key = "houseParams.v1"
            var form = OwnEstimate.form(HouseParams.self, from: UserDefaults.standard.string(forKey: key)) ?? HouseParams()
            form.facade = choice.facade
            if !form.flatRoof, HouseOptions.roofCover.contains(where: { $0.0 == choice.cover }) { form.roofCover = choice.cover }
            UserDefaults.standard.set(OwnEstimate.answers(form), forKey: key)
        }
        open(.houseEstimate)
    }

    private func next(_ image: UIImage) -> some View {
        MaketActionGroup {
            if ask?.isPlot != true {
                MaketActionRow(symbol: "list.bullet.rectangle", title: "Из чего и сколько стоит", detail: "смета дома с этой отделкой", separator: true, clip: "smeta", action: openEstimate)
            }
            MaketActionRow(symbol: savedToPhotos ? "checkmark" : "square.and.arrow.down", title: savedToPhotos ? "Сохранено в «Фото»" : "Сохранить в «Фото»",
                           detail: "в полном качестве", separator: true) { toPhotos(image) }
            MaketActionRow(symbol: savedToFiles ? "checkmark" : "folder", title: savedToFiles ? "Сохранено в «Фото и файлы»" : "В «Фото и файлы»",
                           detail: savedToFiles ? "открыть" : "к фото этого объекта") { savedToFiles ? open(.files) : toFiles(image) }
        }
    }

    // MARK: Закреплённый низ

    /// Пустое поле без выбора — ИИ нарисовал бы дом, о котором не просили.
    private var missing: String? { look == nil && clean.isEmpty ? "Выберите отделку или напишите, что изменить." : nil }

    @ViewBuilder private var bar: some View {
        if !started {
            PhotoStartBar(title: "Сфотографировать дом", note: MaketPrice.promise(BillingCenter.shared.credits(for: "imageEdit"), pack: fromPack("imageEdit")),
                          camera: { showCamera = true }, gallery: { showGallery = true })
        } else if center.run != nil {
            PrimaryButton(title: "ИИ рисует…", icon: "wand.and.stars") {}.disabled(true)
        } else if current != nil, made == signature {
            PrimaryButton(title: "Отправить", icon: "paperplane") { share() }
            // Тот же дом с той же отделкой и двором, что на картинке сверху.
            let more = ask ?? request
            Button { Haptics.tap(); problem = nil; center.start(more, store: store) } label: { SecondaryActionLabel(title: String(format: "Ещё вариант · %@".tr, price(more.source == nil ? "image" : "imageEdit")), icon: "arrow.clockwise") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            PrimaryButton(title: String(format: "Сделать · %@".tr, price(kind)), icon: "wand.and.stars") { draw() }
                .maketDisabled(missing, dims: false)
            if missing == nil { Text("Около минуты. Не получится — кредиты вернутся.").captionStyle() }
        }
    }

    /// Правка фото или картинка по словам — у каждой своя цена.
    private var kind: String { byWords && source == nil ? "image" : "imageEdit" }

    private func price(_ kind: String) -> String { fromPack(kind) ? "из пакета".tr : MaketPrice.label(BillingCenter.shared.credits(for: kind)) }

    /// Остался пакет картинок — платится из него.
    private func fromPack(_ kind: String) -> Bool { (BillingCenter.shared.me?.packLeft(kind) ?? 0) > 0 }

    // MARK: Действия

    /// Вернулись на экран: последнее фото, готовые варианты или идущая работа.
    private func restore() {
        if demo, !started, let before = UIImage(named: "house-before"), let after = UIImage(named: "house-after") {
            source = before; results = [after, before]; look = FacadeLook.house.first { $0.id == "mix" }; made = signature
            asks = [request, request]
            return
        }
        guard !started, let last = center.last else { return }
        // Последним рисовали двор к этому дому — на экране дом и всё, что к нему добавили.
        source = last.added.isEmpty ? last.source : last.origin
        byWords = source == nil
        subject = last.isPlot ? .yard : .house
        look = (last.isPlot ? FacadeLook.yard : FacadeLook.house).first { $0.id == last.style }
        wishes = last.wishes
        results = center.results
        asks = center.asks
        shown = max(0, results.count - 1)
        made = signature
    }

    private func take(_ image: UIImage) {
        source = image
        byWords = false
        results = []
        shown = 0
        made = nil
        problem = nil
        fresh = false
        asks = []
        clearSaved()
        center.reset()
    }

    /// Новая картинка уже у `center` — показать её последней.
    private func show(_ image: UIImage) {
        guard let last = center.asks.last else { return }
        // Пока рисовали по словам, вернулись к «Сфотографировать дом» — картинка всё равно на экране.
        if source == nil { byWords = true }
        results.append(image)
        asks.append(last)
        shown = results.count - 1
        if made == nil { made = signature }
        fresh = true
        problem = nil
        clearSaved()
        Haptics.success()
    }

    private func clearSaved() { savedToPhotos = false; savedToFiles = false }

    /// Что просим по выбранному внизу.
    private var request: FacadeCenter.Ask { FacadeCenter.Ask(source: source, yard: subject == .yard, look: look?.id, english: look?.english ?? "", wishes: clean) }

    private func draw() {
        guard missing == nil, center.run == nil else { return }
        problem = nil
        // С этим выбором и рисуем: поменяют, пока ждут, — кнопка предложит нарисовать по‑новому.
        made = signature
        center.start(request, store: store)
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

    private func importImage(_ result: Result<URL, Error>) {
        guard let url = try? result.get() else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
            problem = "Этот файл не открылся. Подойдёт картинка JPG, PNG или HEIC."
            return
        }
        take(image)
    }

    private func toPhotos(_ image: UIImage) {
        Task {
            if await PictureActions.toPhotos(image) { savedToPhotos = true; problem = nil; Haptics.success() } else { problem = PictureActions.noAccess }
        }
    }

    private func toFiles(_ image: UIImage) {
        do {
            try store.addProjectPhoto(image, caption: "Фасад дома".tr + (ask?.style == nil && added.isEmpty ? "" : ": " + resultTitle))
            savedToFiles = true
            Haptics.success()
        } catch { problem = error.localizedDescription }
    }

    private func share() {
        guard !sending, let current else { return }
        sending = true
        Task {
            let url = await PictureActions.file(current, name: "Фасад дома".tr)
            sending = false
            guard let url else { return }
            shareFile = SharedFile(url: url)
            store.track("visualization_shared")
        }
    }
}

// MARK: - Рисует приложение, а не экран

@MainActor final class FacadeCenter: ObservableObject {
    static let shared = FacadeCenter()

    struct Ask {
        let source: UIImage?
        let yard: Bool
        let look: String?
        let english: String
        let wishes: String
        /// Двор добавляют к уже нарисованному дому: первое фото, отделка дома и всё, что во дворе вместе с новым.
        var origin: UIImage?
        var house: String?
        var added: [String] = []

        /// На картинке участок, а не дом.
        var isPlot: Bool { yard && added.isEmpty }
        /// Отделка дома на картинке, у участка — что с ним сделали.
        var style: String? { added.isEmpty ? look : house }
    }
    struct Run {
        let base: UIImage?
        let startedAt: Date
    }

    @Published private(set) var run: Run?
    @Published private(set) var failure: String?
    /// Что просили в последний раз и что получилось — пока приложение открыто; сами картинки уже в «Моих рендерах».
    private(set) var last: Ask?
    private(set) var results: [UIImage] = []
    /// Чем сделана каждая картинка.
    private(set) var asks: [Ask] = []
    let painted = PassthroughSubject<UIImage, Never>()
    /// Экран открыт: ход, картинку и ошибку показывает он сам, иначе скажет общая плашка.
    var watching = 0
    /// Ответ не дошёл (связь, срок): тот же запрос с тем же ключом забирает готовое без второй оплаты.
    private var pending: (signature: String, key: String)?
    /// Номер снимка: рисунок к прежнему фото на новый экран не попадёт.
    private var shoot = 0

    /// Новое фото: прежние варианты — не его.
    func reset() {
        shoot += 1
        last = nil
        results = []
        asks = []
        failure = nil
        pending = nil
    }

    /// Повторить то, что не вышло: и двор — двором, а не новым фасадом.
    func again(_ store: AppStore) {
        if let last { start(last, store: store) }
    }

    /// Картинка сделана без сервера: она тоже в «Моих рендерах» и не пропадёт с экрана.
    func keep(_ image: UIImage, as ask: Ask) {
        if last == nil { last = ask }
        results.append(image)
        asks.append(ask)
        let title = "Фасад дома".tr
        Task.detached(priority: .utility) { MyFiles.add(image, to: .renders, title: title) }
    }

    func start(_ ask: Ask, store: AppStore) {
        guard run == nil, !ExampleHouse.shared.stops(.facade) else { return }
        run = Run(base: ask.source, startedAt: Date())
        failure = nil
        last = ask
        ScreenAwake.hold("facade")
        let signature = [ask.yard ? "yard" : "house", ask.look ?? "", ask.wishes, ask.source.map { "\(ObjectIdentifier($0).hashValue)" } ?? "", "\(results.count)"].joined(separator: "|")
        let key = pending.flatMap { $0.signature == signature ? $0.key : nil } ?? "facade:\(UUID().uuidString.prefix(8)):0"
        pending = (signature, key)
        // Цена с кнопки: дороже сервер не спишет, а спросит.
        let launch = AILaunch(.facade, price: BillingCenter.shared.price(ask.source == nil ? .picture : .facade),
                              place: AIPlace(title: "Дом снаружи", objectID: store.activeProjectID))
        let shoot = shoot
        Task {
            defer { run = nil; ScreenAwake.release("facade") }
            do {
                let image = try await launch.run { try await draw(ask, key: key, store: store) }
                guard shoot == self.shoot else { return }
                pending = nil
                results.append(image)
                asks.append(ask)
                painted.send(image)
                store.track("visualization_created")
                store.registerMeaningfulAction()
                HelperCenter.shared.worked("Фасад дома")
                if watching == 0 {
                    UndoCenter.shared.ready("Фасад дома нарисован") { AppNavigator.shared.go(.facade) }
                }
            } catch {
                guard shoot == self.shoot else { return }
                if error is ClaudeError { pending = nil }
                failure = error.localizedDescription
                if watching > 0 { HelperCenter.shared.noted(error, action: "Фасад дома") } else {
                    HelperCenter.shared.failed(error, action: "Фасад дома") { [weak self] in self?.start(ask, store: store) }
                }
                Haptics.warning()
            }
        }
    }

    private func draw(_ ask: Ask, key: String, store: AppStore) async throws -> UIImage {
        // Запуск был без сети — возможности сервера ещё не пришли: спросить сейчас.
        if !store.photorealAvailable { await store.refreshAICapabilities(force: true) }
        // Пожелания были к самому дому: двор добавляют без них.
        let words = ask.wishes.isEmpty || !ask.added.isEmpty ? "" : await store.englishPrompt(ask.wishes)
        let wanted = [ask.english, words].filter { !$0.isEmpty }.joined(separator: ". ")
        if let source = ask.source, store.photorealAvailable {
            // К готовому дому добавляют двор: сам дом — каким нарисован.
            let place = ask.added.isEmpty ? (ask.yard ? "plot around a house" : "house") : "house with its yard"
            let prompt = RealPhotoEdit.prompt(place: place, wish: (ask.added.isEmpty ? "" : "add next to the house, on the ground: ") + wanted, outdoors: true)
            return try await RenderRetry.run(track: false) { try await store.photorealRender(source, prompt: prompt, requestKey: key) }.image
        }
        if ask.source == nil, store.picturesByDescriptionAvailable {
            let subject = ask.yard ? "a landscaped plot around a private house" : "a private house with its facade and garden"
            return try await store.pictureByDescription("Professional architectural photography of \(subject): \(wanted). Realistic materials, natural daylight, wide-angle lens, no people, no text.", aspectRatio: "16:9", requestKey: key)
        }
        return try await store.createVisualization(style: ask.yard ? "space" : "object", brief: wanted, source: ask.source)
    }
}

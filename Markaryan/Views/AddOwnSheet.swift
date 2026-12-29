import SwiftUI
import PhotosUI

// MARK: - «Добавить своё»: обои, плитка, пол, краска и мебель — три касания
// Что это → фото → размер, и отделка уже на стене, а предмет в комнате. Одно окно для студии, «Материалов» и примерки. Размеры на
// выбор, рамку и стык без шва считает Core/OwnTexture.swift. Правка названия, цены и упаковки — UserMaterialEditor.

/// С чем вышли из окна.
enum OwnResult {
    /// Отделка сохранена — положить её.
    case material(UserMaterial, OwnKind)
    case paint(OwnPaints.Paint)
    /// Предмет сохранён в «Моей мебели» — поставить его.
    case piece(DesignFurniture)
    /// Предмет узнает ИИ: хозяин окна сам снимает и спрашивает цену.
    case photo
    /// 3D‑модель из «Файлов».
    case file
}

/// Большая кнопка над образцами и каталогом студии.
struct AddOwnButton: View {
    /// Русские ключи.
    let title: String
    /// Без пояснения — в одну строку: в студии место нужно образцам.
    var note: String?
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 14) {
                Image(systemName: "plus").font(note == nil ? .headline.weight(.semibold) : .title3.weight(.semibold)).frame(width: note == nil ? 32 : 40, height: note == nil ? 32 : 40)
                    .foregroundStyle(Theme.accent).background(Theme.accentTint, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.tr).font(.headline.weight(.semibold))
                    if let note { Text(note.tr).font(.subheadline.weight(.medium)).opacity(0.8) }
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14).padding(.vertical, note == nil ? 8 : 10)
            .frame(minHeight: note == nil ? 48 : 64)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

struct AddOwnSheet: View {
    enum Start: String, Identifiable {
        case any, wall, floor, furniture, fabric, paint
        var id: String { rawValue }
    }

    private enum Step: Equatable {
        case kinds, photo(OwnKind), size(OwnKind), paint, things, thing(FurnitureCatalog.Entry)
    }

    /// Рядом нет комнаты («Материалы»): отделку только сохраняем.
    private let saveOnly: Bool
    /// Предмет есть куда поставить; нет (примерка на фото, стена) — он только сохраняется.
    private let placesThings: Bool
    private let start: Start
    private let done: (OwnResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var store = UserMaterialStore.shared
    @State private var path: [Step]

    // Фото
    @State private var picked: PhotosPickerItem?
    @State private var showGallery = false
    @State private var showCamera = false
    @State private var shot: UIImage?
    @State private var photo: UIImage?
    @State private var mark: String?
    @State private var problem: String?

    // Размер
    @State private var size = OwnKind.wallpaper.sizes[0]
    @State private var custom = false
    @State private var width = ""
    @State private var height = ""
    @State private var crop = OwnCrop()
    @State private var texture: OwnTextureMaker.Made?
    /// Из чего сделана `texture`: рамку или размер поменяли — это ещё прежняя картинка.
    @State private var madeFor: Making?
    /// Нажали «Поклеить», пока картинку делаем: сохраним, как только будет готова.
    @State private var hurry = false
    /// Сколько раз брали фото: то же фото ещё раз — тоже новое.
    @State private var takes = 0
    @State private var name = ""
    @State private var price = ""
    @State private var details = false
    /// ИИ узнал — и материал уже сохранён: за это заплачено.
    @State private var saved: UserMaterial?
    /// Какие снимки сейчас узнаёт ИИ (по отпечатку) и запуски, ответ на которые не дошёл: повтор — без второй оплаты.
    @State private var asking: [String: Date] = [:]
    @State private var launches: [String: AILaunch] = [:]
    /// На фото оказался предмет.
    @State private var thing: UserFurniture?
    /// Сколько раз повернули фото: доску часто снимают поперёк.
    @State private var turns = 0

    // Краска
    @State private var paint = Color(red: 0.86, green: 0.82, blue: 0.74)
    @State private var spot = CGPoint(x: 0.5, y: 0.5)

    // Предмет
    @State private var measures = OwnMeasures(width: 1, depth: 1, height: 1)
    @State private var tint: Color?

    init(start: Start, saveOnly: Bool = false, placesThings: Bool = true, done: @escaping (OwnResult) -> Void) {
        self.start = start
        self.saveOnly = saveOnly
        self.placesThings = placesThings
        self.done = done
        let first: Step
        switch start {
        case .furniture: first = .things
        case .fabric: first = .photo(.fabric)
        case .paint: first = .paint
        case .any, .wall, .floor: first = .kinds
        }
        _path = State(initialValue: [first])
    }

    #if DEBUG
    /// Для снимков: `any`, `wall`, `floor`, `furniture`, `paint` — первая страница; `photo` — «Обои», `size-wallpaper`, `size-laminate`… — фото в
    /// рамке, `thing` — свой размер дивана.
    static func demo(_ state: String) -> AddOwnSheet {
        var sheet = AddOwnSheet(start: Start(rawValue: state) ?? .any) { _ in }
        func show(_ steps: [Step], _ name: String? = nil) {
            sheet._path = State(initialValue: steps)
            let image = name.flatMap { UIImage(named: $0) ?? FinishFloor(id: $0, name: "").image }
            sheet._photo = State(initialValue: image?.uprightCGImage(maxSide: 1600).map { UIImage(cgImage: $0) })
            sheet._mark = State(initialValue: name)
        }
        if state.hasPrefix("size-"), let kind = OwnKind(rawValue: String(state.dropFirst(5))) {
            show([.kinds, .photo(kind), .size(kind)], kind.surface == .floor ? "oak-light" : "carousel-design-after.jpg")
            sheet._size = State(initialValue: kind.sizes[kind == .laminate ? 1 : 0])
        } else if state == "photo" {
            show([.kinds, .photo(.wallpaper)])
        } else if state == "thing", let sofa = FurnitureCatalog.all.first {
            show([.things, .thing(sofa)])
            sheet._measures = State(initialValue: OwnMeasures(sofa))
        }
        return sheet
    }
    #endif

    var body: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let problem { DesignFailureCard(text: problem) }
                    page
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .readableWidth()
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .screenBackground()
        .maketPinned { bar }
        .presentationDragIndicator(.visible)
        // Фото в рамке двигают пальцем: движение вниз не должно закрыть окно.
        .interactiveDismissDisabled(!asking.isEmpty || photo != nil)
        .photosPicker(isPresented: $showGallery, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in Task { await open(item) } }
        .fullScreenCover(isPresented: $showCamera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .onChange(of: shot) { _, image in
            guard let image else { return }
            shot = nil
            take(image, data: image.jpegData(compressionQuality: 0.9))
        }
        .task(id: making) { await make() }
    }

    // MARK: Верх

    private var step: Step { path.last ?? .kinds }

    private var head: some View {
        HStack(spacing: 12) {
            CircleGlassButton(path.count > 1 ? "chevron.left" : "xmark", label: path.count > 1 ? "Назад" : "Закрыть") {
                if path.count > 1 { back() } else { dismiss() }
            }
            Text(title.tr).windowTitleStyle(lines: 2).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 10)
    }

    private var title: String {
        switch step {
        case .kinds: return "Что добавить?"
        case .photo(let kind): return kind.title
        case .size: return "Что в рамке?"
        case .paint: return "Какой цвет?"
        case .things: return "Какая мебель?"
        case .thing(let entry): return entry.name
        }
    }

    private func go(_ next: Step) {
        problem = nil
        withAnimation(reduceMotion ? nil : .snappy) { path.append(next) }
    }

    private func back() {
        Haptics.tap()
        problem = nil
        withAnimation(reduceMotion ? nil : .snappy) { _ = path.removeLast() }
    }

    // MARK: Страницы

    @ViewBuilder private var page: some View {
        switch step {
        case .kinds: kinds
        case .photo(let kind): asking(kind)
        case .size(let kind): sizing(kind)
        case .paint: painting
        case .things: things
        case .thing(let entry): thingPage(entry)
        }
    }

    /// Плитки с картинками: на стены, на пол, мебель.
    @ViewBuilder private var kinds: some View {
        if start != .floor { group("На стены", OwnKind.allCases.filter { $0.surface == .wall }) }
        if start != .wall { group("На пол", OwnKind.allCases.filter { $0.surface == .floor }) }
        if start == .any {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("В комнату")
                tile("Мебель и свет", picture: .clip("finish"), wide: true) { go(.things) }
            }
        }
    }

    private func group(_ title: String, _ list: [OwnKind]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                ForEach(list) { kind in tile(kind.title, picture: OwnPicture(kind)) { choose(kind) } }
            }
        }
    }

    private func choose(_ kind: OwnKind) {
        photo = nil
        mark = nil
        thing = nil
        saved = nil
        forget()
        guard kind != .paint else { return go(.paint) }
        size = kind.sizes[0]
        custom = false
        go(.photo(kind))
    }

    /// Название и цена — прошлого материала: к новому не прилипают.
    private func forget() {
        name = ""
        price = ""
        details = false
    }

    private func tile(_ title: String, picture: OwnPicture, wide: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Color.clear.frame(height: wide ? 120 : 132).overlay { picture }.clipped()
                .overlay { LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.35), .init(color: Color.black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.leading).padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    private func asking(_ kind: OwnKind) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Color.clear.aspectRatio(1.35, contentMode: .fit).overlay { OwnPicture(kind) }.clipped()
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)).accessibilityHidden(true)
            Text(kind.hint.tr).font(.body).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Размер

    @ViewBuilder private func sizing(_ kind: OwnKind) -> some View {
        if let photo {
            OwnCropBox(photo: photo, ratio: size.ratio, crop: $crop, moving: $moving)
                .overlay(alignment: .topTrailing) { CircleGlassButton("rotate.right", label: "Повернуть фото", tone: .dark) { turn() }.padding(12) }
            Text("Двигайте и увеличивайте фото").font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
            FlowLayout(spacing: 8) {
                ForEach(kind.sizes, id: \.self) { item in
                    GlassChip(item.title.tr, selected: !custom && size == item) { custom = false; resize(item) }
                }
                GlassChip("Свой размер", selected: custom) {
                    custom = true
                    if width.isEmpty { width = UserMaterial.format(size.width); height = UserMaterial.format(size.height) }
                    retype(kind)
                }
            }
            if custom {
                HStack(spacing: 12) {
                    OwnField(title: "Ширина, см", text: $width)
                    OwnField(title: "Высота, см", text: $height)
                }
                .onChange(of: width + "×" + height) { _, _ in retype(kind) }
            }
            if let since = asking[mark ?? ""] {
                AIWaitCard(.ownMaterial, stage: "Узнаём материал", startedAt: since, picture: photo)
            } else {
                if let thing { found(thing) } else {
                    OwnWall(tile: texture?.image, meters: texture?.meters ?? CGSize(width: 0.5, height: 0.5), color: nil, surface: kind.surface)
                }
                if saved == nil, thing == nil {
                    MaketLink("Не знаю размер: узнать по фото".tr + " · " + MaketPrice.label(MaketPrice.credits(.ownMaterial)), chevron: false) { Task { await recognize(kind) } }
                }
                more
            }
        }
    }

    private func resize(_ item: OwnSize) {
        withAnimation(reduceMotion ? nil : .snappy) {
            size = item
            crop = held(crop, ratio: item.ratio)
        }
    }

    private func retype(_ kind: OwnKind) {
        guard custom, let w = Self.number(width), let h = Self.number(height), w >= 1, h >= 1 else { return }
        resize(kind.own(min(w, 1_000), min(h, 1_000)))
    }

    private func turn() {
        guard let photo, let turned = OwnTextureMaker.turned(photo) else { return }
        Haptics.tap()
        self.photo = turned
        crop = OwnCrop()
        turns += 1
    }

    private func held(_ crop: OwnCrop, ratio: Double) -> OwnCrop {
        guard let photo else { return crop }
        return crop.held(photo: photo.size.width, photo.size.height, ratio: ratio)
    }

    static func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }) }

    /// Название и цена — кому нужно: с ценой смета посчитает и этот материал.
    private var more: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { Haptics.tap(); withAnimation(reduceMotion ? nil : .snappy) { details.toggle() } } label: {
                HStack {
                    Text("Название и цена").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Text("по желанию").font(.subheadline).foregroundStyle(Theme.muted)
                    Image(systemName: details ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if details {
                TextField("Например, Обои в детскую", text: $name).font(.headline).padding(14).fieldSurface()
                OwnField(title: String(format: "Цена за м², %@".tr, CalculationEngine.currencySymbol), text: $price)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6).softCard()
    }

    private func found(_ item: UserFurniture) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: String(format: "Это предмет: %@".tr, item.name.tr)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            Text((placesThings ? "Он сохранён в «Своих предметах»." : "Он сохранён в «Своих предметах»: это 3D комнаты, вкладка «Мебель».").tr)
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if placesThings {
                Button { Haptics.success(); finish(.piece(item.piece)) } label: { MaketButtonFace(title: "Поставить в комнату", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .padding(16).softCard()
    }

    // MARK: Краска

    private var painting: some View {
        VStack(alignment: .leading, spacing: 16) {
            OwnWall(tile: nil, meters: .zero, color: paint, surface: .wall)
            if let photo {
                OwnColorPhoto(photo: photo, spot: $spot) { hex in if let color = Color(hex: hex) { paint = color } }
                Text("Коснитесь на фото нужного цвета").font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
            }
            MaketActionGroup {
                ColorPicker("Выбрать на палитре", selection: $paint, supportsOpacity: false)
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).frame(minHeight: 60)
                MWDivider()
                MaketActionRow(symbol: "camera", title: photo == nil ? "Взять цвет с фото" : "Другое фото", detail: "стена, карточка цвета или любая вещь", clip: "photo") {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true } else { showGallery = true }
                }
                MWDivider()
                MaketActionRow(symbol: "photo", title: "Фото из галереи") { showGallery = true }
            }
            TextField("Название, например RAL 7044", text: $name).font(.headline).padding(14).fieldSurface()
        }
    }

    // MARK: Мебель

    /// Чаще всего ставят — первыми; остальное находит каталог студии.
    private static let common = ["Диван", "Кресло", "Кровать 160×200", "Шкаф", "Обеденный стол", "Стул", "Комод", "Рабочий стол", "ТВ‑тумба с телевизором", "Стеллаж",
                                 "Журнальный столик", "Прикроватная тумба", "Ковёр", "Зеркало", "Торшер", "Люстра", "Растение", "Холодильник"]

    private var things: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 10) {
                Button { Haptics.tap(); finish(.photo) } label: { MaketButtonFace(title: "Сфотографировать предмет", icon: "camera", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                Text(verbatim: "ИИ сам поймёт, что это, размер и цвет".tr + "\n" + MaketPrice.label(MaketPrice.credits(.ownMaterial)))
                    .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 2) {
                SectionHeader("Или выберите сами")
                Text("Впишете свой размер и цвет, бесплатно").font(.subheadline).foregroundStyle(Theme.muted)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 14) {
                ForEach(Self.common.compactMap { name in FurnitureCatalog.all.first { $0.name == name } }) { entry in
                    Button { Haptics.tap(); begin(entry) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            StudioCatalogPicture(entry: entry, height: 92, radius: 18)
                            Text(entry.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                }
            }
            MaketActionGroup {
                MaketActionRow(symbol: "cube", title: "3D‑модель из файла", detail: "USDZ, GLB, OBJ, STL или PLY — бесплатно", clip: "photo3d") { finish(.file) }
            }
        }
    }

    private func begin(_ entry: FurnitureCatalog.Entry) {
        measures = OwnMeasures(entry)
        tint = nil
        photo = nil
        mark = nil
        name = ""
        go(.thing(entry))
    }

    private func thingPage(_ entry: FurnitureCatalog.Entry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Color.clear.frame(height: 190)
                .overlay { if let photo { Image(uiImage: photo).resizable().scaledToFill() } else { StudioCatalogPicture(entry: entry, height: 190, radius: 28) } }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)).accessibilityHidden(true)
            VStack(spacing: 0) {
                OwnStepper(title: "Ширина", value: $measures.width)
                MWDivider()
                OwnStepper(title: "Глубина", value: $measures.depth)
                MWDivider()
                OwnStepper(title: "Высота", value: $measures.height)
            }
            .padding(.horizontal, 16).softCard()
            MaketActionGroup {
                ColorPicker("Цвет", selection: Binding(get: { tint ?? Color(white: 0.75) }, set: { tint = $0 }), supportsOpacity: false)
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).frame(minHeight: 60)
                MWDivider()
                MaketActionRow(symbol: "photo", title: photo == nil ? "Добавить фото" : "Другое фото", detail: "возьмём цвет, а рендер нарисует именно ваш предмет", clip: "photo") { showGallery = true }
            }
            TextField("Название, например «Бабушкин комод»", text: $name).font(.headline).padding(14).fieldSurface()
        }
    }

    // MARK: Кнопка внизу

    @ViewBuilder private var bar: some View {
        switch step {
        case .kinds, .things: EmptyView()
        case .photo: PhotoStartBar(title: "Сфотографировать", camera: { showCamera = true }, gallery: { showGallery = true })
        case .size(let kind):
            if thing == nil {
                PrimaryButton(title: saveOnly ? "Сохранить" : kind.button, icon: "checkmark") { if madeFor == making { save(kind) } else { hurry = true } }
                    .disabled(texture == nil || asking[mark ?? ""] != nil)
            }
        case .paint: PrimaryButton(title: saveOnly ? "Сохранить" : (start == .paint ? "Покрасить" : OwnKind.paint.button), icon: "checkmark") { savePaint() }
        case .thing(let entry): PrimaryButton(title: "Поставить в комнату", icon: "checkmark") { saveThing(entry) }
        }
    }

    // MARK: Фото

    private func open(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        picked = nil
        guard let data = await item.seenByNika(), let image = PhotoQuality.downsample(data, maxPixel: 2400) ?? UIImage(data: data) else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        take(image, data: data)
    }

    private func take(_ image: UIImage, data: Data?) {
        guard let cg = image.uprightCGImage(maxSide: 2400), cg.width > 40, cg.height > 40 else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        problem = nil
        thing = nil
        photo = UIImage(cgImage: cg)
        crop = OwnCrop()
        texture = nil
        madeFor = nil
        hurry = false
        takes += 1
        mark = data.map(pictureMark) ?? UUID().uuidString
        switch step {
        case .photo(let kind):
            // Это фото ИИ уже узнавал: название и размер готовы, второй раз не платим.
            saved = mark.flatMap { store.found($0) }
            forget()
            if let saved {
                fill(saved.name, saved.widthCM, saved.heightCM, kind)
                price = saved.pricePerM2.map { UserMaterial.format($0) } ?? ""
            }
            go(.size(kind))
        case .paint: pickColor()
        case .thing: if let photo, let hex = OwnTextureMaker.color(photo, at: CGPoint(x: 0.5, y: 0.5)) { tint = Color(hex: hex) }
        default: break
        }
    }

    private func pickColor() {
        spot = CGPoint(x: 0.5, y: 0.5)
        if let photo, let hex = OwnTextureMaker.color(photo, at: spot), let color = Color(hex: hex) { paint = color }
    }

    private func fill(_ title: String, _ w: Double, _ h: Double, _ kind: OwnKind) {
        name = title
        width = UserMaterial.format(w)
        height = UserMaterial.format(h)
        custom = true
        resize(kind.own(w, h))
    }

    // MARK: Картинка для стены

    /// Палец ведёт фото: картинку для стены делаем, когда отпустят.
    @State private var moving = false

    private struct Making: Equatable {
        let take: Int
        let turns: Int
        let crop: OwnCrop
        let size: OwnSize
        let moving: Bool
    }

    private var making: Making { Making(take: takes, turns: turns, crop: crop, size: size, moving: moving) }

    private func make() async {
        guard case .size(let kind) = step, let photo, !moving else { return }
        let asked = making
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let crop = crop, size = size
        let made = await Task.detached(priority: .userInitiated) { OwnTextureMaker.make(photo, crop: crop, size: size, staggers: kind == .laminate) }.value
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { texture = made }
        madeFor = asked
        if hurry { hurry = false; save(kind) }
    }

    // MARK: ИИ

    /// ИИ узнаёт материал — и он сразу в «Материалах»: закроют окно или возьмут другое фото, а оплаченное останется.
    private func recognize(_ kind: OwnKind) async {
        guard let photo, let mark, asking[mark] == nil, !ExampleHouse.shared.stops(.ownMaterial) else { return }
        if let known = UserFurnitureStore.shared.found(mark) { thing = known; return }
        let face = texture?.image ?? UserMaterialStore.prepare(photo) ?? photo
        // Цена — та, что написана у этой строки: дороже сервер не спишет, а спросит.
        let launch = launches[mark] ?? AILaunch(.ownMaterial, price: BillingCenter.shared.price(.ownMaterial))
        asking[mark] = Date()
        launches[mark] = launch
        problem = nil
        defer { asking[mark] = nil }
        do {
            let answer = try await launch.run { try await MaterialRecognizer.identifyItem(photo, room: "") }
            guard answer.isFinish || answer.finish == "paint" else {
                let piece = UserFurnitureStore.shared.add(answer, source: mark)
                if self.mark == mark { thing = piece }
                return
            }
            let wide = max(1, answer.tileWidthCM), high = max(1, answer.tileHeightCM), here = self.mark == mark
            if var item = store.add(image: face, name: answer.title, uses: Self.uses(kind), width: wide, height: high, price: here ? Self.number(price) : nil, whole: true) {
                item.source = mark
                item.kind = kind.rawValue
                store.update(item)
                launches[mark] = nil
                if here { saved = item }
            } else if here {
                problem = "Не хватает места на iPhone. Освободите немного и попробуйте ещё раз."
            }
            guard here else { return }
            fill(answer.title, wide, high, kind)
            details = true
            Haptics.success()
        } catch {
            launches[mark] = launch.next(after: error)
            if self.mark == mark { problem = error.localizedDescription }
            HelperCenter.shared.offerTopUp(error)
        }
    }

    // MARK: Сохранить

    private static func uses(_ kind: OwnKind) -> [UserMaterial.Use] {
        switch kind.surface {
        case .wall: return [.wall]
        case .floor: return [.floor]
        case .furniture: return [.furniture]
        }
    }

    /// «Обои», а вторые — «Обои 2»: в списке их не спутать.
    private func called(_ kind: OwnKind) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.isEmpty else { return clean }
        let base = kind.title.tr, taken = Set(store.items.map(\.name))
        guard taken.contains(base) else { return base }
        return (2...).lazy.map { base + " \($0)" }.first { !taken.contains($0) } ?? base
    }

    private func save(_ kind: OwnKind) {
        guard let texture else { return }
        let price = Self.number(price).flatMap { $0 > 0 ? $0 : nil }
        guard var item = saved ?? store.add(image: texture.image, name: called(kind), uses: Self.uses(kind), width: size.width, height: size.height, price: price, whole: true) else {
            problem = "Не хватает места на iPhone. Освободите немного и попробуйте ещё раз."
            return
        }
        if saved != nil { item.name = called(kind); item.uses = Array(Set(item.uses + Self.uses(kind))).sorted { $0.rawValue < $1.rawValue } }
        item.widthCM = size.width
        item.heightCM = size.height
        item.pricePerM2 = price
        item.kind = kind.rawValue
        item.columns = texture.columns > 1 ? texture.columns : nil
        item.source = saved == nil ? nil : mark
        store.update(item, image: texture.image, whole: true)
        Haptics.success()
        finish(.material(item, kind))
    }

    private func savePaint() {
        let hex = "#" + SurfaceArt.hex(UIColor(paint)), clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let own = OwnPaints.Paint(hex: hex, name: clean.isEmpty ? "Свой цвет".tr : clean)
        let defaults = UserDefaults.standard
        defaults.set(OwnPaints.adding(own, to: defaults.string(forKey: OwnPaints.key) ?? ""), forKey: OwnPaints.key)
        Haptics.success()
        finish(.paint(own))
    }

    private func saveThing(_ entry: FurnitureCatalog.Entry) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = UserFurnitureStore.shared.add(name: clean.isEmpty ? entry.name : clean, kind: entry.kind, width: measures.width, depth: measures.depth, height: measures.height,
                                                 color: tint.map { "#" + SurfaceArt.hex(UIColor($0)) }, photo: photo)
        Haptics.success()
        finish(.piece(item.piece))
    }

    /// Окно уходит, потом действие: второе окно поверх уходящего iOS не показывает.
    private func finish(_ result: OwnResult) {
        let done = done
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            done(result)
        }
    }
}

// MARK: - Размеры предмета

struct OwnMeasures: Equatable {
    var width: Double
    var depth: Double
    var height: Double

    init(width: Double, depth: Double, height: Double) {
        self.width = width
        self.depth = depth
        self.height = height
    }

    init(_ entry: FurnitureCatalog.Entry) {
        self.init(width: entry.width, depth: entry.depth, height: entry.item.estimatedHeight)
    }
}

/// «Ширина  −  120 см  +»: по пять сантиметров, число можно вписать.
private struct OwnStepper: View {
    /// Русский ключ.
    let title: String
    /// Метры.
    @Binding var value: Double
    @State private var text = ""
    @FocusState private var typing: Bool

    private var cm: Int { Int((value * 100).rounded()) }

    var body: some View {
        HStack(spacing: 8) {
            Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
            button("minus", "Меньше") { set(cm - (cm > 20 ? 5 : 1)) }
            HStack(spacing: 4) {
                TextField("0", text: $text).keyboardType(.numberPad).multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit()
                    .focused($typing).frame(width: 52)
                Text("см").font(.subheadline).foregroundStyle(Theme.muted)
            }
            button("plus", "Больше") { set(cm + (cm >= 20 ? 5 : 1)) }
        }
        .frame(minHeight: 64)
        .onAppear { text = "\(cm)" }
        .onChange(of: value) { _, _ in if !typing { text = "\(cm)" } }
        .onChange(of: text) { _, new in if typing, let number = Int(new), number > 0 { value = Double(min(number, 2_000)) / 100 } }
        .onChange(of: typing) { _, on in if !on { text = "\(cm)" } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title.tr))
    }

    private func set(_ number: Int) {
        Haptics.selection()
        value = Double(min(max(number, 1), 2_000)) / 100
        text = "\(cm)"
    }

    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 46, height: 46)
                .background(Theme.panelRaised, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(label.tr))
    }
}

/// Число с подписью над полем.
private struct OwnField: View {
    /// Русский ключ или уже переведённая строка.
    let title: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            TextField("0", text: $text).keyboardType(.decimalPad).font(.headline).monospacedDigit().padding(.horizontal, 14).frame(minHeight: 50).fieldSurface()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title.tr))
    }
}

// MARK: - Рамка на фото

/// Рамка стоит, фото под ней двигают и увеличивают.
private struct OwnCropBox: View {
    let photo: UIImage
    let ratio: Double
    @Binding var crop: OwnCrop
    @Binding var moving: Bool
    @State private var base: OwnCrop?
    /// Пальцы на фото. Гаснет и тогда, когда жест перебила система: звонок, прокрутка.
    @GestureState private var held = false

    var body: some View {
        GeometryReader { box in
            let frame = frame(box.size), size = photo.size
            let part = crop.rect(photo: size.width, size.height, ratio: ratio), k = frame.width / part.width
            ZStack {
                Image(uiImage: photo).resizable().frame(width: size.width * k, height: size.height * k)
                    .offset(x: (size.width / 2 - part.x - part.width / 2) * k, y: (size.height / 2 - part.y - part.height / 2) * k)
                Color.black.opacity(0.55)
                    .mask { Rectangle().overlay { RoundedRectangle(cornerRadius: 6).frame(width: frame.width, height: frame.height).blendMode(.destinationOut) }.compositingGroup() }
                    .allowsHitTesting(false)
                RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.sceneAccent, lineWidth: 3).frame(width: frame.width, height: frame.height).allowsHitTesting(false)
            }
            .frame(width: box.size.width, height: box.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(drag(frame).simultaneously(with: pinch).updating($held) { _, state, _ in state = true })
        }
        .onChange(of: held) { _, on in if on { moving = true } else { settle(crop) } }
        .frame(height: 244)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Фото в рамке"))
        .accessibilityAdjustableAction { way in
            var next = crop
            next.zoom *= way == .increment ? 1.25 : 0.8
            settle(next)
        }
    }

    private func frame(_ box: CGSize) -> CGSize {
        let most = CGSize(width: box.width - 48, height: box.height - 32)
        return most.width / most.height > ratio ? CGSize(width: most.height * ratio, height: most.height) : CGSize(width: most.width, height: most.width / ratio)
    }

    private func drag(_ frame: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2).onChanged { value in
            let from = base ?? crop
            if base == nil { base = from }
            var next = crop
            next.x = from.x + value.translation.width / max(frame.width, 1)
            next.y = from.y + value.translation.height / max(frame.height, 1)
            crop = next
        }
        // Один палец убрали, второй ещё на фото: дальше считаем от того, что видно, без прыжка.
        .onEnded { _ in base?.x = crop.x; base?.y = crop.y }
    }

    private var pinch: some Gesture {
        MagnifyGesture().onChanged { value in
            let from = base ?? crop
            if base == nil { base = from }
            crop.zoom = min(max(from.zoom * value.magnification, OwnCrop.zooms.lowerBound), OwnCrop.zooms.upperBound)
        }
        .onEnded { _ in base?.zoom = crop.zoom }
    }

    /// Отпустили — сдвиг за край фото забываем: иначе следующий палец сначала тянул бы пустоту.
    private func settle(_ next: OwnCrop) {
        base = nil
        crop = next.held(photo: photo.size.width, photo.size.height, ratio: ratio)
        moving = false
    }
}

/// Фото, на котором касанием берут цвет.
private struct OwnColorPhoto: View {
    let photo: UIImage
    @Binding var spot: CGPoint
    let take: (String) -> Void

    var body: some View {
        Color.clear.aspectRatio(photo.size.width / max(photo.size.height, 1), contentMode: .fit)
            .overlay {
                GeometryReader { box in
                    Image(uiImage: photo).resizable()
                        .overlay {
                            Circle().strokeBorder(Color.white, lineWidth: 3).background(Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 5)).frame(width: 38, height: 38)
                                .position(x: spot.x * box.size.width, y: spot.y * box.size.height).allowsHitTesting(false)
                        }
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            spot = CGPoint(x: min(max(value.location.x / max(box.size.width, 1), 0), 1), y: min(max(value.location.y / max(box.size.height, 1), 0), 1))
                            if let hex = OwnTextureMaker.color(photo, at: spot) { take(hex) }
                        })
                }
            }
            .frame(maxHeight: 320)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Text("Коснитесь на фото нужного цвета"))
    }
}

// MARK: - Как это будет

/// Стена с дверью (90 × 200 см) или пол в перспективе: рисунок в настоящем размере.
private struct OwnWall: View {
    let tile: UIImage?
    /// Один повтор рисунка, м.
    let meters: CGSize
    let color: Color?
    let surface: OwnKind.Surface

    /// Сколько метров стены в ширину видно.
    private static let across = 3.4

    var body: some View {
        GeometryReader { box in
            let k = box.size.width / Self.across
            switch surface {
            case .wall: wall(k, box.size)
            case .floor: floor(k, box.size)
            case .furniture: paper(k * 3).clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous)).padding(20).frame(width: box.size.width, height: box.size.height).background(Theme.panelRaised)
            }
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(surface == .floor ? "Так будет на полу" : "Так будет на стене"))
    }

    @ViewBuilder private func paper(_ k: Double) -> some View {
        if let color { color } else if let tile, let small = OwnTextureMaker.tile(tile, width: meters.width * k, height: meters.height * k) {
            Image(uiImage: small).resizable(resizingMode: .tile)
        } else {
            Theme.panelRaised
        }
    }

    private func wall(_ k: Double, _ size: CGSize) -> some View {
        ZStack(alignment: .bottomTrailing) {
            paper(k)
            LinearGradient(colors: [Color.black.opacity(0.02), Color.black.opacity(0.2)], startPoint: .leading, endPoint: .trailing)
            Rectangle().fill(Color(white: 0.95)).frame(height: 0.08 * k)
            // Дверь — для размера: её ширину и высоту знают все.
            ZStack(alignment: .leading) {
                Rectangle().fill(Color(white: 0.93))
                Rectangle().strokeBorder(Color(white: 0.8), lineWidth: 0.06 * k)
                Capsule().fill(Color(white: 0.45)).frame(width: 0.12 * k, height: 0.03 * k).padding(.leading, 0.11 * k)
            }
            .frame(width: 0.9 * k, height: min(2.0 * k, size.height * 0.94)).padding(.trailing, 0.35 * k)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func floor(_ k: Double, _ size: CGSize) -> some View {
        ZStack(alignment: .bottom) {
            Color(white: 0.9)
            Rectangle().fill(Color(white: 0.98)).frame(height: 8).frame(maxHeight: .infinity, alignment: .top).padding(.top, size.height * 0.3 - 8)
            paper(k * 1.4).frame(width: size.width * 2.4, height: size.height * 2.2)
                .rotation3DEffect(.degrees(62), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.55)
                .frame(width: size.width, height: size.height * 0.7, alignment: .bottom)
                .clipped()
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

/// Чем показать вид отделки до фото.
private struct OwnPicture: View {
    private enum What { case kind(OwnKind), clip(String) }
    private let what: What

    init(_ kind: OwnKind) { what = .kind(kind) }
    private init(clip: String) { what = .clip(clip) }
    static func clip(_ name: String) -> OwnPicture { OwnPicture(clip: name) }

    var body: some View {
        switch what {
        case .clip(let name): MaketShelfClipFace(name: name)
        case .kind(let kind):
            switch kind {
            case .wallpaper: wall("wallpaper-leaves")
            case .wallTile: wall("tile-metro")
            case .panel: wall("panel-oak")
            case .paint: LinearGradient(colors: [Theme.rgb(0xAEB9A0), Theme.rgb(0xD8B7AD), Theme.rgb(0xB9C9D2)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .laminate: floor("oak-light")
            case .floorTile: floor("tile-white")
            case .carpet, .fabric: MaketShelfClipFace(name: "mats")
            }
        }
    }

    @ViewBuilder private func wall(_ id: String) -> some View {
        if let finish = WallFinishCatalog.finish(id) { WallFinishPicture(finish: finish) }
    }

    @ViewBuilder private func floor(_ id: String) -> some View {
        if let image = FinishFloor(id: id, name: "").image { Image(uiImage: image).resizable().scaledToFill() }
    }
}

// MARK: - Из фото — картинка отделки

enum OwnTextureMaker {
    struct Made: @unchecked Sendable {
        let image: UIImage
        /// Один повтор картинки, м.
        let meters: CGSize
        /// Сколько досок рядом в одной картинке.
        let columns: Int
    }

    /// Вырезать рамку, выровнять свет, свести края. Доски — тремя рядами вразбежку: одинаковые стыки в линию выдали бы подделку.
    static func make(_ photo: UIImage, crop: OwnCrop, size: OwnSize, staggers: Bool) -> Made? {
        guard let cg = photo.cgImage else { return nil }
        let whole = (w: Double(cg.width), h: Double(cg.height))
        let part = crop.rect(photo: whole.w, whole.h, ratio: size.ratio)
        let k = min(1, 1024 / max(part.width, part.height)), wide = max(8, Int((part.width * k).rounded())), tall = max(8, Int((part.height * k).rounded()))
        var out: OwnPixels
        if size.edge == .soft {
            // Полоса про запас справа и снизу: в ней один край переходит в другой. Фото впритык — берём её из самой рамки.
            let moreX = min(part.width * 0.14, whole.w - part.width), moreY = min(part.height * 0.14, whole.h - part.height)
            let x = min(part.x, whole.w - part.width - moreX), y = min(part.y, whole.h - part.height - moreY)
            guard var pixels = pixels(cg, CGRect(x: x, y: y, width: part.width + moreX, height: part.height + moreY),
                                      wide + Int((moreX * k).rounded()), tall + Int((moreY * k).rounded())) else { return nil }
            pixels.evenLight()
            out = pixels.seamless(moreX < part.width * 0.05 ? wide * 9 / 10 : wide, moreY < part.height * 0.05 ? tall * 9 / 10 : tall)
        } else {
            guard let pixels = pixels(cg, CGRect(x: part.x, y: part.y, width: part.width, height: part.height), wide, tall) else { return nil }
            out = pixels
            if size.edge != .none { out.evenLight() }
            out.border(size.edge, widthCM: size.width, heightCM: size.height)
        }
        let columns = staggers && size.edge == .gap ? 3 : 1
        if columns > 1 { out = out.staggered(columns) }
        guard let image = image(out) else { return nil }
        return Made(image: image, meters: CGSize(width: size.width * Double(columns) / 100, height: size.height / 100), columns: columns)
    }

    /// Фото на четверть оборота по часовой стрелке.
    static func turned(_ photo: UIImage) -> UIImage? {
        let size = CGSize(width: photo.size.height, height: photo.size.width), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: size.width, y: 0)
            context.cgContext.rotate(by: .pi / 2)
            photo.draw(in: CGRect(origin: .zero, size: photo.size))
        }
        return image.cgImage.map { UIImage(cgImage: $0) }
    }

    /// Цвет на фото; `at` — доли ширины и высоты.
    static func color(_ photo: UIImage, at spot: CGPoint) -> String? {
        guard let cg = photo.cgImage else { return nil }
        let side = max(24.0, Double(min(cg.width, cg.height)) * 0.04)
        let rect = CGRect(x: min(max(spot.x * Double(cg.width) - side / 2, 0), Double(cg.width) - side), y: min(max(spot.y * Double(cg.height) - side / 2, 0), Double(cg.height) - side), width: side, height: side)
        return pixels(cg, rect, 24, 24)?.color(x: 0.5, y: 0.5, reach: 0.4)
    }

    /// Плитка для показа: уже в размере экрана, чтобы мелкий рисунок не рябил.
    static func tile(_ image: UIImage, width: Double, height: Double) -> UIImage? {
        guard width >= 1, height >= 1 else { return nil }
        let size = CGSize(width: min(width, 900), height: min(height, 900)), format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private static func pixels(_ cg: CGImage, _ rect: CGRect, _ width: Int, _ height: Int) -> OwnPixels? {
        guard let part = cg.cropping(to: rect.integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))) else { return nil }
        var data = [UInt8](repeating: 255, count: width * height * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? OwnPixels(width: width, height: height, data: data) : nil
    }

    private static func image(_ pixels: OwnPixels) -> UIImage? {
        guard let provider = CGDataProvider(data: Data(pixels.data) as CFData),
              let cg = CGImage(width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.width * 4,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

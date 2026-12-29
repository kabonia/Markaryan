import SwiftUI
import SceneKit
import UniformTypeIdentifiers

// MARK: - Разделы страницы «Дом снаружи» (сама страница — HouseTwinView.swift)

/// Восемь разделов плитками: значок над словом, все сразу видны; крупный шрифт — по две в ряд.
struct HouseSectionGrid: View {
    @Binding var selection: HouseSection
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize >= .xxLarge ? 2 : 4)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(HouseSection.allCases) { item in
                let on = item == selection
                Button {
                    Haptics.selection()
                    withAnimation(.snappy) { selection = item }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.symbol).font(.system(size: 20, weight: .semibold)).frame(height: 24).foregroundStyle(on ? Theme.onAccent : Theme.accent)
                        Text(item.title.tr).font(.footnote.weight(.semibold)).lineLimit(item.title.tr.wordLines).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 4).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                    // Вкладка со значком над словом: выбранная — жёлтая, как во всём приложении.
                    .background(on ? Theme.fill : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Закреплённый низ — только у раздела, где есть главная кнопка.
struct HousePinned: ViewModifier {
    let bar: AnyView?

    func body(content: Content) -> some View {
        // Вид тот же, что у `maketPinned`, но прокрутка под ним одна и та же, есть кнопка или нет: место в разделе не теряется.
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if let bar {
                VStack(spacing: 8) { bar }
                    // Шар Ники встаёт над кнопкой, а не на неё.
                    .nikaOrbAvoids()
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .readableWidth()
                    .background { Theme.background.ignoresSafeArea(edges: .bottom) }
                    .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
    }
}

/// Платная кнопка: цена на ней самой, под ней — сколько останется. Кредитов не хватает — она же ведёт в «Кредиты», прайс не
/// загрузился — спрашивает его ещё раз, нет интернета — ждёт и говорит почему.
struct HouseAIButton: View {
    let work: AIWork
    var frames: Int? = nil
    var items: Int? = nil
    /// Русский ключ: «Сделать рендер», «Узнать цены».
    let verb: String
    var icon = "wand.and.stars"
    /// Уже идёт: слова вместо кнопки.
    var busy: String? = nil
    let run: (AILaunch) -> Void
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @State private var topUp = false

    var body: some View {
        let gate = billing.gate(work, items: items, frames: frames, online: network.online)
        VStack(spacing: 8) {
            PrimaryButton(title: busy ?? gate.button(verb), icon: gate.missing == nil ? icon : "plus") { press(gate) }
                .disabled(busy != nil || !gate.enabled)
            if busy == nil, let note = gate.note {
                Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
        }
        .sheet(isPresented: $topUp) { PlaceWindow(.credits) }
    }

    /// Сервер спрашивает согласие на каждую картинку: потолок — цена одной из тех, что сложены на кнопке, а не всей работы.
    private func launchPrice(_ gate: AIGate) -> AIPrice {
        guard (frames ?? 1) > 1, let one = billing.me?.framesCredits(1)?.top else { return gate.price }
        return .credits(one)
    }

    private func press(_ gate: AIGate) {
        guard !ExampleHouse.shared.stops(work) else { return }
        Haptics.tap()
        switch gate.action {
        case .run: run(AILaunch(work, price: launchPrice(gate), place: AIPlace(title: "Дом снаружи", objectID: store.activeProjectID)))
        case .topUp: topUp = true
        case .retry: Task { await billing.refresh() }
        case .wait: break
        }
    }
}

/// Карточка раздела: заголовок и содержимое.
struct HouseCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title, inCard: true)
            content()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

/// Строка «что — сколько». Значение уже переведено.
struct HouseFact: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 12)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Чипы выбора с переносом по строкам: все варианты видны сразу, ни один не уезжает за край.
struct HouseChips: View {
    let options: [(id: String, title: String)]
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(options, id: \.id) { option in
                let on = option.id == selected
                Button { Haptics.tap(); withAnimation(.snappy) { pick(option.id) } } label: {
                    Text(option.title.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44).maketChoice(on)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Образцы цвета с названием под каждым: по одному кружку не понять, «Бежевый» это или «Белый».
struct HouseSwatches: View {
    let colors: [(String, UIColor)]
    let selected: Int
    let pick: (Int) -> Void
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width == .regular ? 170 : 92), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(colors.indices, id: \.self) { index in
                let on = index == selected
                Button { Haptics.selection(); pick(index) } label: {
                    HStack(spacing: 8) {
                        Circle().fill(Color(colors[index].1)).frame(width: 26, height: 26)
                            .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
                        Text(colors[index].0.tr).font(.footnote.weight(.semibold)).lineLimit(colors[index].0.tr.wordLines).minimumScaleFactor(0.8)
                            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 8).frame(minHeight: 48)
                    .maketChoice(on)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text(colors[index].0.tr))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

// MARK: - Рендер

/// Что нарисовать: один выбор с ценой вместо трёх карточек в разных местах.
enum HouseRender: String, CaseIterable, Identifiable {
    case view, angles, around
    var id: String { rawValue }
    var title: String {
        switch self {
        case .view: return "Этот ракурс"
        case .angles: return "Три ракурса"
        case .around: return "Дом в 360°"
        }
    }
    var symbol: String {
        switch self {
        case .view: return "photo"
        case .angles: return "photo.on.rectangle.angled"
        case .around: return "view.3d"
        }
    }
}

struct HousePicture {
    var image: UIImage?
    /// Кадр макета с того же ракурса — для шторки «до и после»; nil — ИИ исказил дом, показан точный 3D.
    var before: UIImage?
    var note: String?
}

/// Готовый рендер: шторка «макет — рендер», открыть во весь экран, отправить, положить в объект.
struct HousePictureCard: View {
    let picture: HousePicture
    @State private var opened = false

    var body: some View {
        if let image = picture.image {
            VStack(alignment: .leading, spacing: 10) {
                if let before = picture.before {
                    BeforeAfterSlider(before: before, after: image).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                HStack(spacing: 10) {
                    MaketButton(title: "Открыть", icon: nil, primary: false, fill: true) { opened = true }
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("Дом", image: Image(uiImage: image))) {
                        MaketButtonFace(title: "Отправить", icon: "paperplane", kind: .second)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                }
                SavePictureToObjectButton(image: image, title: "Дом с отделкой")
            }
            .sheet(isPresented: $opened) { NavigationStack { RenderResultView(image: image, title: "Дом") } }
        }
    }
}

// MARK: - Тексты: что уходит из страницы дома

enum HouseTexts {
    static func sizes(_ result: HouseResult) -> String {
        var lines = ["Дом снаружи".tr]
        if let l = result.footprint?.length?.value, let w = result.footprint?.gableWidth?.value { lines.append(String(format: "Размеры: %@ × %@".tr, Units.length(l), Units.length(w))) }
        if let e = result.eaveHeight?.value { lines.append("Высота до карниза".tr + ": " + Units.length(e)) }
        if let r = result.roof?.ridgeHeight?.value { lines.append("Высота конька".tr + ": " + Units.length(r)) }
        if let p = result.roof?.pitchDeg?.value { lines.append("Уклон крыши".tr + ": \(Int(p.rounded()))°") }
        if let a = result.footprintArea { lines.append("Пятно застройки".tr + ": " + Units.area(a)) }
        if let a = result.roofArea { lines.append("Кровля".tr + ": " + Units.area(a)) }
        if let a = result.facadeNetArea ?? result.facadeArea { lines.append("Фасады".tr + ": " + Units.area(a)) }
        if let s = result.openingsSummary { lines.append(String(format: "Окон: %lld, дверей: %lld".tr, s.windows ?? 0, s.doors ?? 0)) }
        return (lines + ["", Brand.shareFooter]).joined(separator: "\n")
    }

    static func materials(_ lines: [TakeoffLine], prices: MarketEstimate?, object: String) -> String {
        let list = HouseTakeoff.text(lines, title: String(format: "Материалы · %@".tr, object)) { $0.tr }
        guard let prices else { return list + "\n\n" + Brand.shareFooter }
        let total = prices.items.reduce(0) { $0 + $1.total }
        let rows = prices.items.map { item in
            "• " + item.name.tr + ": " + (item.hasPrice ? CalculationEngine.money(item.total) : "нет цены".tr) + (item.sources?.first.map { " — " + $0.url } ?? "")
        }
        return list + "\n\n" + String(format: "Цены · %@".tr, prices.city) + "\n" + rows.joined(separator: "\n")
            + "\n" + String(format: "Итого: %@".tr, CalculationEngine.money(total)) + "\n\n" + Brand.shareFooter
    }
}

// MARK: - Отделка

struct HouseFinishSection: View {
    @ObservedObject var scene: TwinSceneController
    let onEdited: () -> Void
    @State private var editsOpenings = false

    private var twin: HouseTwin { scene.twin }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HouseCard("Фасад") {
                HouseWearRow(facade: Binding(get: { scene.look.facade }, set: { scene.look.facade = $0 }), area: twin.wallNet)
                HouseSwatches(colors: TwinLook.wallColors, selected: scene.look.wallColor) { scene.look.wallColor = $0 }
            }
            HouseCard("Крыша") {
                HouseChips(options: TwinCovering.allCases.map { ($0.rawValue, $0.title) }, selected: scene.look.covering.rawValue) { scene.look.covering = TwinCovering(rawValue: $0) ?? .metaltile }
                HouseSwatches(colors: TwinLook.roofColors, selected: scene.look.roofColor) { scene.look.roofColor = $0 }
            }
            HouseCard("Окна и рамы") {
                HouseSwatches(colors: TwinLook.frameColors, selected: scene.look.frameColor) { scene.look.frameColor = $0 }
                Text(String(format: "Окон: %lld, дверей: %lld".tr, twin.openings.filter { !$0.isDoor }.count, twin.openings.filter(\.isDoor).count))
                    .font(.subheadline).foregroundStyle(Theme.muted)
                openings
            }
            Text("Выбор сохраняется у дома: он же — в 3D‑студии и в смете.").font(.subheadline).foregroundStyle(Theme.muted)
                .padding(.horizontal, 4)
        }
    }

    /// Убрать лишнее окно или дверь (обмер ошибся или проём заложен) — стена станет сплошной; вернуть — одной кнопкой.
    @ViewBuilder private var openings: some View {
        let removed = TwinEdits.removedOpenings(twin.shapeKey)
        if !twin.openings.isEmpty {
            Button { withAnimation(.snappy) { editsOpenings.toggle() } } label: {
                Label("Убрать лишнее окно или дверь", systemImage: editsOpenings ? "chevron.up" : "chevron.down")
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        if editsOpenings {
            VStack(spacing: 0) {
                ForEach(twin.openings) { o in
                    HStack(spacing: 10) {
                        Image(systemName: o.isDoor ? "door.left.hand.closed" : "window.vertical.closed").foregroundStyle(Theme.ink).frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text((o.isDoor ? "Дверь" : "Окно").tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(String(format: "Стена %lld · %@ × %@ м".tr, o.wall + 1, HouseTakeoff.fmt(o.width, 2), HouseTakeoff.fmt(o.height, 2)))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button { remove(o.id, from: removed) } label: {
                            Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).frame(width: 44, height: 44).quietPlate()
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                        .accessibilityLabel(Text(String(format: "Убрать: %@".tr, (o.isDoor ? "Дверь" : "Окно").tr)))
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        if !removed.isEmpty {
            Button { save([]) } label: {
                Label(String(format: "Вернуть убранные (%lld)".tr, removed.count), systemImage: "arrow.uturn.backward")
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
    }

    private func remove(_ id: Int, from removed: Set<Int>) {
        save(removed.union([id]))
        UndoCenter.shared.offer("Убрали с дома") { save(removed) }
    }

    private func save(_ ids: Set<Int>) {
        TwinEdits.setRemoved(ids, key: twin.shapeKey)
        Haptics.tap()
        onEdited()
    }
}

// MARK: - Солнце

struct HouseSunSection: View {
    @ObservedObject var scene: TwinSceneController
    @Binding var day: Date
    @Binding var hour: Double
    let latitude: Double
    let longitude: Double
    let update: () -> Void

    private static let days: [(title: String, month: Int, day: Int)] = [("21 марта", 3, 21), ("21 июня", 6, 21), ("21 сентября", 9, 21), ("21 декабря", 12, 21)]

    var body: some View {
        HouseCard("Солнце и тени") {
            Text(line).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).contentTransition(.numericText())
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Image(systemName: "sunrise").foregroundStyle(Theme.muted).accessibilityHidden(true)
                Slider(value: $hour, in: 4...22, step: 0.25).tint(Theme.fill).onChange(of: hour) { _, _ in update() }
                    .accessibilityLabel(Text("Время дня")).accessibilityValue(Text(verbatim: clock))
                Image(systemName: "sunset").foregroundStyle(Theme.muted).accessibilityHidden(true)
            }
            FlowLayout(spacing: 8) {
                chip("Сейчас", on: false, action: now)
                ForEach(Self.days, id: \.title) { item in
                    chip(item.title, on: same(item.month, item.day)) { day = date(item.month, item.day); update() }
                }
            }
            if let light = daylight { Text(light).font(.subheadline).foregroundStyle(Theme.muted) }
            Text("Тени — по настоящему положению дома и солнца над вашим участком: видно, где будет тень на террасе, грядках или машине.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Text(title.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var clock: String {
        let h = Int(hour)
        return String(format: "%02d:%02d", h, Int((hour - Double(h)) * 60))
    }

    private var line: String {
        let when = day.formatted(.dateTime.day().month(.wide)) + ", " + clock
        let s = scene.sun
        guard s.elevation > 0 else { return when + " · " + "солнце за горизонтом".tr }
        return when + " · " + String(format: "солнце %@, %lld° над горизонтом".tr, TwinMath.compass(s.azimuth).tr, Int(s.elevation.rounded()))
    }

    private var daylight: String? {
        let light = TwinSun.daylight(on: day, latitude: latitude, longitude: longitude)
        guard let rise = light.sunrise, let set = light.sunset else { return nil }
        // Закат бывает и раньше восхода: белые ночи или город в другом часовом поясе.
        let minutes = (Int(set.timeIntervalSince(rise) / 60) + 1440) % 1440
        return String(format: "Восход %@ · закат %@ · день %lld ч %lld мин".tr, rise.formatted(date: .omitted, time: .shortened),
                      set.formatted(date: .omitted, time: .shortened), minutes / 60, minutes % 60)
    }

    private func now() {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
        day = Calendar.current.startOfDay(for: Date())
        hour = min(22, max(4, Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60))
        update()
    }

    private func date(_ month: Int, _ d: Int) -> Date {
        var c = Calendar.current.dateComponents([.year], from: Date())
        c.month = month; c.day = d
        return Calendar.current.date(from: c) ?? Date()
    }

    private func same(_ month: Int, _ d: Int) -> Bool {
        let c = Calendar.current.dateComponents([.month, .day], from: day)
        return c.month == month && c.day == d
    }
}

// MARK: - Вокруг дома

/// «Добавить на участок»: первой строкой — своя 3D‑модель из файла, ниже — готовые предметы.
struct HouseAddObjectMenu: View {
    @ObservedObject var scene: TwinSceneController
    @State private var showFiles = false
    @State private var importing: ModelImportDraft?
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 8) {
            Menu {
                Button { showFiles = true } label: { Label("Из файла", systemImage: "folder") }
                let own = ImportedModels.all().prefix(8)
                if !own.isEmpty {
                    Section("Мои 3D‑модели") {
                        ForEach(own) { meta in Button { scene.addUserModel(meta); Haptics.tap() } label: { Label(meta.name, systemImage: "cube") } }
                    }
                }
                Section("Готовые") {
                    ForEach(TwinSceneController.plotKinds, id: \.kind) { item in
                        Button { scene.addUserObject(item.kind); Haptics.tap() } label: { Label(item.title.tr, systemImage: item.icon) }
                    }
                }
            } label: {
                MaketButtonFace(title: "Добавить на участок", icon: "plus")
            }
            if let problem { MaketDisabledReason(problem, symbol: "exclamationmark.triangle") }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { picked in
            guard case .success(let urls) = picked else { return }
            do {
                switch try ImportedModels.read(urls) {
                case .model(let url): problem = nil; importing = ModelImportDraft(url: url)
                case .image: problem = "Для участка нужна 3D‑модель: USDZ, GLB, glTF, OBJ, STL или PLY."
                }
            } catch { problem = error.localizedDescription }
        }
        .sheet(item: $importing) { draft in
            NavigationStack { ModelImportSheet(url: draft.url, use: .yard) { meta in importing = nil; scene.addUserModel(meta) } }
        }
    }
}

struct HouseAroundSection: View {
    @ObservedObject var scene: TwinSceneController
    let result: HouseResult?
    @EnvironmentObject private var store: AppStore

    private var twin: HouseTwin { scene.twin }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !scene.userObjects.isEmpty { HouseCard("Вы добавили") { ForEach(scene.userObjects) { addedRow($0) } } }
            found
            ground
            plot
        }
    }

    // MARK: Предметы

    @ViewBuilder private var found: some View {
        HouseCard("Снято рядом с домом") {
            if twin.surroundingObjects.isEmpty {
                Text(twin.terrainStats == nil
                     ? "В конце обхода пройдите ещё раз, наклонив телефон к земле, в 2–3 м от стен — здесь появятся рельеф, деревья и машины."
                     : "Рядом с домом предметов не найдено.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(twin.surroundingObjects) { foundRow($0) }
                Text("Люди спрятаны сами. Деревья дают тени — их видно на крыше.").font(.subheadline).foregroundStyle(Theme.muted)
                if !scene.objectStates.isEmpty {
                    Button { restore() } label: { Label("Вернуть как было", systemImage: "arrow.uturn.backward") }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
        }
    }

    private func restore() {
        Haptics.tap()
        scene.resetObjects()
    }

    private func addedRow(_ o: TwinObject) -> some View {
        let info = TwinSceneController.plotKinds.first { $0.kind == o.kind }
        let own = o.asset.flatMap { ImportedModels.meta($0)?.name }
        let name = own ?? (info?.title ?? "Предмет").tr
        return row(symbol: own != nil ? "cube" : info?.icon ?? "shippingbox.fill", name: name,
                   note: String(format: "%@ × %@ м".tr, HouseTakeoff.fmt(o.length, 1), HouseTakeoff.fmt(o.width, 1)), id: o.id, dim: false) {
            Button { remove(o, name: name) } label: { face("trash", tint: Theme.danger) }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(Text(String(format: "Убрать: %@".tr, name)))
        }
    }

    private func remove(_ o: TwinObject, name: String) {
        let place = scene.objectStates[o.id]
        scene.removeUserObject(o.id)
        Haptics.tap()
        UndoCenter.shared.offer(String(format: "Убрали: %@".tr, name)) { scene.restoreUserObject(o, state: place) }
    }

    private func foundRow(_ o: TwinObject) -> some View {
        let st = scene.state(of: o.id)
        let info = TwinObject.kinds.first { $0.0 == (st.kind ?? o.kind) } ?? ("object", "Предмет", "shippingbox.fill")
        let size = String(format: "%@ × %@ × %@ м".tr, HouseTakeoff.fmt(o.length, 1), HouseTakeoff.fmt(o.width, 1), HouseTakeoff.fmt(o.height, 1))
        return row(symbol: info.2, name: info.1.tr, note: size + (st.dx != 0 || st.dz != 0 ? " · " + "передвинут".tr : ""), id: o.id, dim: st.hidden) {
            Menu {
                Section("Что это") {
                    ForEach(TwinObject.kinds, id: \.0) { k in Button { scene.setKind(o.id, k.0) } label: { Label(k.1.tr, systemImage: k.2) } }
                }
                Button { scene.setHidden(o.id, !st.hidden); Haptics.tap() } label: { Label(st.hidden ? "Показать" : "Спрятать", systemImage: st.hidden ? "eye" : "eye.slash") }
            } label: { face("ellipsis", tint: Theme.ink) }
                .accessibilityLabel(Text("Ещё"))
        }
    }

    private func row<Tail: View>(symbol: String, name: String, note: String, id: Int, dim: Bool, @ViewBuilder tail: () -> Tail) -> some View {
        let moving = scene.movingObject == id
        return HStack(spacing: 10) {
            Image(systemName: symbol).font(.body).foregroundStyle(dim ? Theme.faint : Theme.ink).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.subheadline.weight(.semibold)).foregroundStyle(dim ? Theme.muted : Theme.ink)
                Text(verbatim: dim ? "спрятан".tr : note).font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 6)
            Button { Haptics.tap(); scene.movingObject = moving ? nil : id } label: {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44).maketChoice(moving)
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .disabled(dim)
            .accessibilityLabel(Text(String(format: "Передвинуть: %@".tr, name)))
            tail()
        }
    }

    private func face(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint).frame(width: 44, height: 44).quietPlate()
    }

    // MARK: Земля

    @ViewBuilder private var ground: some View {
        if let st = twin.terrainStats, (st.cells ?? 0) > 12 {
            HouseCard("Рельеф участка") {
                HouseFact("Перепад высот", Units.length(st.range ?? 0))
                HouseFact("Уклон участка", HouseTakeoff.fmt(st.slopePct ?? 0, 1) + " %")
                HouseFact("Вода стекает на", TwinMath.compass(st.fallAzimuthDeg ?? 0).tr)
                HouseFact("Выровнять 3 м вокруг", String(format: "снять %@, подсыпать %@".tr, Units.volume(st.cutM3 ?? 0), Units.volume(st.fillM3 ?? 0)))
                if st.towardHouse == true {
                    Label("Земля понижается к дому — вода пойдёт к стенам. Нужен дренаж или отмостка с уклоном от дома.", systemImage: "drop.triangle.fill")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                }
                Text("Поверхность вокруг макета повторяет вашу землю. Грунт и дренаж посчитаны в «Материалах».")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Участок

    @ViewBuilder private var plot: some View {
        let stored = ParcelStore.load(store.activeProjectID)
        if let stored, let building = result?.siteBuilding(parcel: stored) {
            HouseCard("Дом на участке") {
                ForEach(ParcelRules.check(parcel: stored, buildings: [building])) { FindingRow(finding: $0) }
                Text("Предварительно: дом поставлен на карту по GPS и компасу, ошибка 5–15 м.").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        if store.objectKind == .house {
            MaketActionGroup {
                PlaceRow(.parcel, "map", "Участок", stored == nil ? "можно ли строить — по выписке" : "площадь, границы и отступы", last: true)
            }
        }
    }
}

// MARK: - Энергия

struct HouseEnergySection: View {
    @ObservedObject var scene: TwinSceneController
    /// Ключ дома: ответы «из чего дом» хранятся у него.
    let key: String
    let latitude: Double
    let longitude: Double
    @EnvironmentObject private var store: AppStore
    @State private var energy = EnergyInputs()
    @State private var loaded = false
    @State private var details = false
    @State private var satellite: [Int: (yield: Double, monthly: [Double])] = [:]
    @State private var asking = false
    @State private var problem: String?
    @State private var pricePerKW = 75_000.0

    private var twin: HouseTwin { scene.twin }
    private var rub: Bool { CalculationEngine.currencySymbol == "₽" }
    private var storeKey: String { "houseEnergy." + key }

    var body: some View {
        let report = EnergyAudit.report(twin, energy)
        VStack(alignment: .leading, spacing: 14) {
            heating(report)
            made
            if !report.upgrades.isEmpty { upgrades(report) }
            solar
        }
        .onAppear(perform: load)
        .onChange(of: energy) { _, now in
            if loaded, let data = try? JSONEncoder().encode(now) { UserDefaults.standard.set(data, forKey: storeKey) }
        }
    }

    private func load() {
        guard !loaded else { return }
        if let data = UserDefaults.standard.data(forKey: storeKey), let saved = try? JSONDecoder().decode(EnergyInputs.self, from: data) { energy = saved }
        else if !rub { energy.gasPrice = 0.45; energy.electricityPrice = 0.17 }
        // Город не выбран — считаем по широте дома, а не по чужому городу.
        energy.city = store.projectCityOrNil ?? ""
        energy.latitude = latitude
        pricePerKW = rub ? 75_000 : 2_800
        loaded = true
    }

    // MARK: Отопление

    private func heating(_ report: EnergyReport) -> some View {
        HouseCard("Отопление за год") {
            Text(CalculationEngine.money(report.fuelCost)).maketFont(30, .semibold, relativeTo: .largeTitle, digits: true).tracking(-0.8).foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: report.fuelCost))
            Text(String(format: "Тепла %@ кВт·ч · класс %@".tr, HouseTakeoff.fmt(report.heatKWh, 0), Self.grade(report.perSquareMeter)))
                .font(.subheadline).foregroundStyle(Theme.muted)
            Text("Куда уходит тепло").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.top, 2)
            let total = max(1, report.heatKWh)
            ForEach(report.elements) { e in share(e, of: total) }
            HouseFact("Вентиляция и щели", "\(Int(report.ventilationKWh / total * 100)) %")
            Text(details ? String(format: "Градусо‑сутки отопления: %lld. Расчёт примерный — по наружным размерам макета.".tr, Int(report.gsop))
                         : "Расчёт примерный — по наружным размерам макета.".tr)
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Button(details ? "Свернуть" : "Подробнее о расчёте") { withAnimation(.snappy) { details.toggle() } }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
    }

    private func share(_ e: EnergyElement, of total: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(e.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                if !e.ok { MaketTag("холоднее нормы", kind: .danger) }
                Spacer(minLength: 6)
                Text("\(Int(e.kWh / total * 100)) %").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
            }
            MaketRuler(progress: e.kWh / total, over: !e.ok, height: 12)
            if details {
                Text(String(format: "Сопротивление %@ при норме %@ м²·°C/Вт · %@".tr, HouseTakeoff.fmt(e.r, 2), HouseTakeoff.fmt(e.required, 2), Units.area(e.area, digits: 0)))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func grade(_ perM2: Double) -> String {
        switch perM2 { case ..<60: "A"; case ..<90: "B"; case ..<120: "C"; case ..<150: "D"; case ..<200: "E"; case ..<250: "F"; default: "G" }
    }

    // MARK: Из чего дом

    private var made: some View {
        HouseCard("Из чего дом") {
            picker("Стены", selection: $energy.walls) { ForEach(TwinWallKind.allCases) { Text($0.title.tr).tag($0) } }
            Stepper(value: $energy.wallInsulationMM, in: 0...200, step: 50) { Text(String(format: "Утеплитель фасада: %lld мм".tr, Int(energy.wallInsulationMM))) }
            Stepper(value: $energy.atticInsulationMM, in: 0...400, step: 50) { Text(String(format: "Утеплитель чердака: %lld мм".tr, Int(energy.atticInsulationMM))) }
            picker("Окна", selection: $energy.windows) { ForEach(TwinWindowKind.allCases) { Text($0.title.tr).tag($0) } }
            Toggle("Пол утеплён", isOn: $energy.floorInsulated)
            HouseChips(options: [("gas", "Газ"), ("power", "Электричество")], selected: energy.gas ? "gas" : "power") { energy.gas = $0 == "gas" }
            HStack {
                Text(String(format: (energy.gas ? "Газ, %@ за м³" : "Свет, %@ за кВт·ч").tr, CalculationEngine.currencySymbol)).foregroundStyle(Theme.muted)
                Spacer()
                TextField("", value: energy.gas ? $energy.gasPrice : $energy.electricityPrice, format: .number)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).padding(.horizontal, 10).frame(width: 96, height: 44).fieldSurface(12)
                    .accessibilityLabel(Text(energy.gas ? "Цена газа" : "Цена электричества"))
            }
        }
        .font(.subheadline)
    }

    private func picker<V: Hashable, C: View>(_ title: String, selection: Binding<V>, @ViewBuilder _ options: @escaping () -> C) -> some View {
        HStack {
            Text(title.tr).foregroundStyle(Theme.ink)
            Spacer()
            Picker(title.tr, selection: selection, content: options).pickerStyle(.menu).labelsHidden().tint(Theme.accent).frame(minHeight: 44)
        }
    }

    private func upgrades(_ report: EnergyReport) -> some View {
        HouseCard("Что утеплить — выгоднее всего") {
            ForEach(report.upgrades) { u in
                VStack(alignment: .leading, spacing: 2) {
                    Text(u.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(note(u)).font(.subheadline).foregroundStyle(rub && u.paybackYears < 8 ? Theme.success : Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Цены работ посчитаны в рублях: в других странах — только экономия, без чужой стоимости.
    private func note(_ u: EnergyUpgrade) -> String {
        let save = String(format: "экономия %@ в год".tr, CalculationEngine.money(u.savingPerYear))
        guard rub, u.paybackYears.isFinite else { return save }
        return save + " · " + String(format: "стоит около %@ · окупится за %@ лет".tr, CalculationEngine.money(u.cost), HouseTakeoff.fmt(u.paybackYears, 1))
    }

    // MARK: Солнечные панели

    private var solar: some View {
        let plan = SolarPlanner.plan(twin)
        let usable = plan.facets.filter(\.suitable)
        let annual = usable.reduce(0) { $0 + $1.kWp * (satellite[$1.facet.id]?.yield ?? $1.yieldPerKWp) }
        let power = usable.reduce(0) { $0 + $1.kWp }
        let saving = annual * energy.electricityPrice
        let cost = power * pricePerKW
        return HouseCard("Солнечные панели") {
            Toggle("Показать панели на крыше", isOn: $scene.showPanels).font(.subheadline.weight(.semibold))
            HouseFact("Поместится", String(format: "%lld шт. · %@ кВт".tr, usable.reduce(0) { $0 + $1.panels }, HouseTakeoff.fmt(power, 1)))
            HouseFact("Дадут за год", String(format: "%@ кВт·ч".tr, HouseTakeoff.fmt(annual, 0)))
            HouseFact("Экономия за год", CalculationEngine.money(saving))
            HouseFact("Стоят около", CalculationEngine.money(cost))
            if saving > 0 { HouseFact("Окупятся за", String(format: "%@ лет".tr, HouseTakeoff.fmt(cost / saving, 1))) }
            months(usable)
            ForEach(plan.facets) { f in
                HouseFact(String(format: "Скат: %@, %lld°".tr, f.facet.direction.tr, Int(f.facet.pitchDeg.rounded())), f.suitable ? String(format: "%lld шт".tr, f.panels) : (f.reason ?? "").tr)
            }
            HStack {
                Text(String(format: "Цена станции, %@ за кВт".tr, CalculationEngine.currencySymbol)).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                TextField("", value: $pricePerKW, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).font(.subheadline)
                    .padding(.horizontal, 10).frame(width: 110, height: 44).fieldSurface(12)
                    .accessibilityLabel(Text("Цена станции за киловатт"))
            }
            if satellite.isEmpty { ask(plan) }
            if let problem { Text(problem.tr).font(.subheadline).foregroundStyle(Theme.danger) }
            if rub { Text("Излишки можно продавать в сеть — для частного дома до 15 кВт.").font(.subheadline).foregroundStyle(Theme.muted) }
        }
    }

    @ViewBuilder private func ask(_ plan: (facets: [SolarFacetPlan], placements: [SolarPanelPlacement])) -> some View {
        MaketButton(title: asking ? "Считаем…" : "Уточнить по спутнику", icon: "sun.max", primary: false, fill: true) { Task { await askSatellite(plan) } }
            .disabled(asking)
        Text("Сейчас — примерно, по широте. Спутниковые данные учтут облачность вашего места. Бесплатно.").font(.subheadline).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func months(_ usable: [SolarFacetPlan]) -> some View {
        let values: [Double] = (0..<12).map { m in
            usable.reduce(0) { sum, f in
                let list = satellite[f.facet.id]?.monthly ?? []
                return sum + (list.indices.contains(m) ? list[m] : 0) * f.kWp
            }
        }
        if let top = values.max(), top > 0 {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<12, id: \.self) { m in
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.fill).frame(height: CGFloat(values[m] / top) * 70)
                        Text(Calendar.current.veryShortMonthSymbols[m]).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(minHeight: 92)
            .accessibilityHidden(true)
            Text("Выработка по месяцам, по спутниковым данным.").font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private func askSatellite(_ plan: (facets: [SolarFacetPlan], placements: [SolarPanelPlacement])) async {
        guard let base = AIServerConfig.marketURL else { problem = "Нет связи с сервером."; return }
        let facets = plan.facets.filter(\.suitable)
        guard !facets.isEmpty, !asking else { return }
        asking = true; problem = nil
        defer { asking = false }
        var request = URLRequest(url: base.appendingPathComponent("v1/house/solar"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["lat": latitude, "lon": longitude,
                                   "facets": facets.map { ["tilt": $0.facet.pitchDeg < 3 ? 30 : $0.facet.pitchDeg, "azimuth": $0.facet.pitchDeg < 3 ? 180 : $0.facet.azimuthDeg] }]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            guard (response as? HTTPURLResponse)?.statusCode == 200, let list = json["facets"] as? [[String: Any]], list.count == facets.count else {
                problem = (json["error"] as? String) ?? "Спутниковые данные не пришли — показан примерный расчёт."
                return
            }
            var out: [Int: (yield: Double, monthly: [Double])] = [:]
            for (f, r) in zip(facets, list) {
                out[f.facet.id] = ((r["kwhPerKWp"] as? Double) ?? Double(r["kwhPerKWp"] as? Int ?? 0), (r["monthly"] as? [Double]) ?? [])
            }
            satellite = out
            Haptics.success()
        } catch { problem = "Нет интернета — показан примерный расчёт." }
    }
}

// MARK: - Материалы

/// Найденные цены на материалы дома — у каждой строки своя, одни на «Крышу», «Фасад» и «Всё». Оплаченное лежит в памяти iPhone: за
/// те же материалы второй раз не платят.
@MainActor final class HousePrices: ObservableObject {
    @Published private(set) var found: FoundPrices?
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    private var shown = ""

    /// `old` — ключ прежней версии: у каждой отделки лежал свой ответ сервера целиком, он тоже оплачен.
    func load(_ key: String, old: String) {
        shown = key
        problem = nil
        let box = UserDefaults.standard
        var prices = box.data(forKey: key).flatMap { try? JSONDecoder().decode(FoundPrices.self, from: $0) }
        if let was = box.data(forKey: old).flatMap({ try? JSONDecoder().decode(MarketEstimate.self, from: $0) }) {
            func ask(_ row: MarketEstimateRow) -> PriceAsk { PriceAsk(name: row.name, kind: row.kind, unit: row.unit ?? "", quantity: row.quantity ?? 0) }
            let rows = was.items.filter { prices?.entry(ask($0)) == nil }
            var all = prices ?? FoundPrices(city: was.city)
            if !rows.isEmpty { all.merge(rows.map(ask), rows, city: was.city, at: .distantPast) }
            prices = all
        }
        found = prices
    }

    static func ask(_ line: TakeoffLine) -> PriceAsk { PriceAsk(name: line.name, kind: "material", unit: line.unit, quantity: (line.quantity * 10).rounded() / 10) }

    /// На что ищут цену: материалы с количеством, без площадей и строк «всего».
    private static func asks(_ lines: [TakeoffLine]) -> [PriceAsk] {
        lines.filter { !TakeoffPrice.isNote($0) && !$0.name.hasSuffix(": всего") }.map(ask)
    }

    /// Эти строки против найденных цен; nil — ни на одну ещё не искали.
    func fit(_ lines: [TakeoffLine]) -> MaterialPriceFit? {
        found.map { MaterialPriceFit($0, items: Self.asks(lines)) }.flatMap { $0.rows.isEmpty ? nil : $0 }
    }

    /// Что уйдёт на поиск — по нему и цена на кнопке.
    func batch(_ lines: [TakeoffLine], city: String) -> [PriceAsk] { MaterialPrices.batch(Self.asks(lines), known: found, city: city, refresh: false) }

    func find(_ lines: [TakeoffLine], key: String, city: String) async {
        let asks = batch(lines, city: city), known = found
        guard !busy, !asks.isEmpty else { return }
        busy = true; problem = nil
        defer { busy = false }
        do {
            let answer = try await FoundPrices.search(asks, city: city, requestKey: FoundPrices.requestKey(key, city: city, asks: asks, after: known))
            var prices = known ?? FoundPrices(city: answer.city)
            prices.merge(asks, answer.items, city: answer.city)
            if let data = try? JSONEncoder().encode(prices) { UserDefaults.standard.set(data, forKey: key) }
            // Пока искали, могли сменить город.
            if key == shown { found = prices }
            Haptics.success()
        } catch {
            problem = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
        }
    }
}

struct HouseMaterialsSection: View {
    @ObservedObject var scene: TwinSceneController
    @ObservedObject var prices: HousePrices
    let lines: [TakeoffLine]
    /// Крыша, фасад или всё.
    @Binding var part: TakeoffPart
    @Binding var withFence: Bool
    let parcelPerimeter: Double?
    let changeFinish: () -> Void
    @EnvironmentObject private var store: AppStore

    private var twin: HouseTwin { scene.twin }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PillSegmented(selection: $part, segments: TakeoffPart.allCases.map { PillSegment($0.title, value: $0) }, style: .neutral)
            guide
            if let problem = prices.problem {
                Label(problem.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.medium)).foregroundStyle(Theme.danger)
            }
            if prices.busy {
                AIWaitCard(.materialPrices, stage: "Ищем цены…", place: .house)
            } else if let fit = prices.fit(lines) { cost(fit) }
            ForEach(sections, id: \.self) { section in
                HouseCard(section) { rows(lines.filter { $0.section == section }) }
            }
            chosen
            masters
        }
    }

    /// Сколько это стоит примерно — сразу, без поиска: крыша 96 м², 42 листа, около 318 000 ₽.
    private var guide: some View {
        let total = TakeoffPrice.total(lines, materials: HouseMoney.place(store).materials)
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: headline).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
            if HouseMoney.known {
                Text(verbatim: "≈ " + CalculationEngine.money(total.sum)).maketFont(32, .semibold, relativeTo: .largeTitle, digits: true).tracking(-0.9).foregroundStyle(Theme.onHero)
                    .contentTransition(.numericText(value: total.sum))
                Text("Материалы, без работы. Ориентир — точные цены найдём в магазинах вашего города.").font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            } else {
                Text(verbatim: sheets ?? "").maketFont(26, .semibold, relativeTo: .title, digits: true).foregroundStyle(Theme.onHero)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
    }

    /// «Крыша 96 м² · 42 листа».
    private var headline: String {
        switch part {
        case .roof: return ["Крыша".tr + " " + Units.area(twin.roofArea, digits: 0), sheets].compactMap { $0 }.joined(separator: " · ")
        case .walls: return "Фасад".tr + " " + Units.area(twin.wallNet, digits: 0) + " · " + "без окон и дверей".tr
        case .all: return "Крыша".tr + " " + Units.area(twin.roofArea, digits: 0) + " · " + "Фасад".tr + " " + Units.area(twin.wallNet, digits: 0)
        }
    }

    private var sheets: String? {
        lines.first(where: TakeoffPrice.isSheets).map { String(format: "листов: %lld".tr, Int($0.quantity.rounded())) }
    }

    private var sections: [String] { lines.reduce(into: []) { if !$0.contains($1.section) { $0.append($1.section) } } }

    private var chosen: some View {
        HouseCard("Что посчитано") {
            if part != .walls { HouseFact("Крыша", scene.look.covering.title.tr) }
            if part != .roof { HouseFact("Фасад", scene.look.facade.title.tr) }
            Button("Изменить отделку", action: changeFinish).font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            if let parcelPerimeter, part == .all {
                Toggle(isOn: $withFence) { Text(String(format: "Забор по границе участка, %@".tr, Units.run(parcelPerimeter))).font(.subheadline) }
            }
            Text("Количество — по размерам макета: листы по длине ската, планки по коньку и карнизам, фасад без окон.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rows(_ list: [TakeoffLine]) -> some View {
        ForEach(list) { line in
            if line.unit.isEmpty {
                Label(line.note { $0.tr }, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.warning)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.name { $0.tr }).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text("\(HouseTakeoff.fmt(line.quantity, line.quantity < 20 ? 1 : 0)) \(line.unit.trUnit(line.quantity))").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                    }
                    Text(line.note { $0.tr }).font(.footnote).foregroundStyle(Theme.muted)
                }
                if line.id != list.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
    }

    private func cost(_ fit: MaterialPriceFit) -> some View {
        let priced = fit.rows.count - fit.notFound, all = fit.rows.count + fit.missing.count
        return HouseCard(String(format: "Цены · %@".tr, fit.city)) {
            Text(CalculationEngine.money(fit.total)).maketFont(27, .semibold, relativeTo: .title, digits: true).tracking(-0.7).foregroundStyle(Theme.ink)
            if priced < all { Text(verbatim: String(format: "В сумме %lld из %lld позиций".tr, priced, all)).font(.subheadline).foregroundStyle(Theme.warning) }
            VariantsRow(low: fit.low, typical: fit.total, high: fit.high)
            ForEach(fit.rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HouseFact(row.name, row.hasPrice ? CalculationEngine.money(row.total) : "нет цены".tr)
                    PriceSourceLinks(sources: row.sources ?? [], hasPrice: row.hasPrice)
                }
            }
        }
    }

    /// Работы по тем же объёмам — разослать мастерам и сравнить их цены.
    private var masters: some View {
        let look = scene.look
        let about = String(format: "Дом %@ м²: кровля «%@» %@ м², уклон %@°; фасад «%@» %@ м².".tr, HouseTakeoff.fmt(twin.footprintArea, 0), look.covering.title.tr,
                           HouseTakeoff.fmt(twin.roofArea, 0), HouseTakeoff.fmt(twin.pitchDeg, 0), look.facade.title.tr, HouseTakeoff.fmt(twin.wallNet, 0))
        return TenderStartButton(title: String(format: "Кровля и фасад · %@".tr, store.projectDisplayName), about: about) {
            HouseTakeoff.works(twin, covering: look.covering, facade: look.facade).map { TenderLineDraft(name: $0.name, unit: $0.unit, quantity: $0.quantity) }
        }
    }
}

// MARK: - Чертежи

struct HouseDrawingsSection: View {
    let twin: HouseTwin
    @State private var plan: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Color.white.aspectRatio(900 / 640, contentMode: .fit)
                .overlay { if let plan { Image(uiImage: plan).resizable().scaledToFit() } }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke))
                .accessibilityElement()
                .accessibilityLabel(Text("План дома"))
                .task(id: twin.shapeKey + "-\(twin.openings.count)") {
                    let box = HouseBuildBox(value: twin)
                    plan = await Task.detached(priority: .userInitiated) { HouseDrawings.planImage(box.value) }.value
                }
            HouseCard("Что внутри") {
                line("План с размерами, окнами, дверями и стрелкой на север", "square.dashed")
                line("Фасады со всех сторон: высоты и размеры окон", "building.columns")
                line("План крыши: скаты, уклоны и площади", "triangle")
                Text("Для кровельщика, фасадчика, архитектора или продажи дома. Бесплатно.").font(.subheadline).foregroundStyle(Theme.muted)
                PlaceLink(place: .requisites) { MaketButtonFace(title: "Ваши реквизиты в штампе", icon: "person.text.rectangle", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    private func line(_ text: String, _ symbol: String) -> some View {
        Label { Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: symbol).foregroundStyle(Theme.ink)
        }
    }
}

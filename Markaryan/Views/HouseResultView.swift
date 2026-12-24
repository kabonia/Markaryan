import SwiftUI
import SceneKit
import ModelIO
import SceneKit.ModelIO

// MARK: - «Дом снаружи» по номеру скана

/// Страница дома (`.house(номер)`): готовый — сразу с iPhone, даже без связи; считается — ход и сколько ждать;
/// не вышло — почему и что нажать.
struct HousePage: View {
    let id: String
    @ObservedObject private var center = HouseScanCenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var asked = false
    @State private var problem: String?

    var body: some View {
        Group {
            if let page = center.page(id) {
                if let house = HouseScanCenter.result(page.scan), page.scan.isReady {
                    HouseTwinEntry(result: house, page: page)
                } else {
                    plain { state(page.scan) }
                }
            } else if asked, center.loaded {
                plain { missing }
            } else {
                plain { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }
        .overlay { if center.deleting == id { deletingCover } }
        .task { await center.refresh(); asked = true }
        // Удалили этот дом — возвращаемся туда, откуда пришли.
        .onChange(of: center.page(id) == nil) { _, gone in if gone, DataLedger.isHidden(.houseScan, key: id) { dismiss() } }
        .showsResult(ResultAddress(.houseScans, id: id))
        .alert("Не получилось удалить", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(verbatim: problem ?? "") }
    }

    private var deletingCover: some View {
        ZStack {
            Theme.background.opacity(0.8).ignoresSafeArea()
            HStack(spacing: 10) { ProgressView(); Text("Удаляем…").font(.headline).foregroundStyle(Theme.ink) }
                .padding(.horizontal, 20).frame(minHeight: 56).softCard()
        }
    }

    private func plain<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .screenBackground()
            .navigationTitle("Дом снаружи")
            .navigationBarTitleDisplayMode(.inline)
            .hidesFloatingTabBar()
    }

    @ViewBuilder private func state(_ scan: HouseScanRemote) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if scan.isFailed {
                    MaketEmptyState(clip: "housescan", title: "Макет не получился", text: HouseScanCenter.failure(scan), button: "Снять заново", icon: "arrow.clockwise") { open(.houseOutside) }
                    removeButton(scan)
                } else if scan.status == "uploading" {
                    MaketEmptyState(clip: "housescan", title: "Загрузка не закончена", text: "Часть скана не дошла, а на этом iPhone его уже нет. Снимите дом заново, а этот скан удалите — кредиты вернутся.",
                                    button: "Снять заново", icon: "arrow.clockwise") { open(.houseOutside) }
                    removeButton(scan)
                } else {
                    HouseWaitCard(scan: scan)
                    Button { dismiss() } label: { SecondaryActionLabel(title: "Вернуться", icon: "chevron.left") }.buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(20).readableWidth()
        }
    }

    private func removeButton(_ scan: HouseScanRemote) -> some View {
        Button { Task { problem = await center.delete(scan) } } label: { SecondaryActionLabel(title: "Удалить", icon: "trash") }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    @ViewBuilder private var missing: some View {
        if let words = center.problem {
            MaketEmptyState(clip: "house", title: "Макет дома не загрузился", text: words, button: "Повторить", icon: "arrow.clockwise", page: true) {
                asked = false
                Task { await center.refresh(); asked = true }
            }
        } else {
            MaketEmptyState(clip: "house", title: "Этого макета больше нет", text: "Его удалили. Снимите дом ещё раз — макет появится здесь.",
                            button: "Снять дом", icon: "viewfinder", page: true) { open(.houseOutside) }
        }
    }
}

/// Макет считается: ход, сколько ждать и где он появится.
struct HouseWaitCard: View {
    let scan: HouseScanRemote

    var body: some View {
        AIWaitCard(.houseOutside, stage: HouseScanCenter.stage(scan), startedAt: scan.date, progress: scan.progress.flatMap { $0 > 0 ? $0 : nil })
    }
}

/// Дом без контура стен: макет не собрать, но всё, что снято, — на месте.
struct HouseBareView: View {
    let result: HouseResult
    let page: HouseScanBook.Page?
    @Environment(\.openPlace) private var open
    @State private var asScanned = false
    @State private var estimating = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketEmptyState(clip: "housescan", title: "Мало снято для макета", text: "Стены не замкнулись. Обойдите дом ещё раз со всех сторон.",
                                button: "Снять заново", icon: "arrow.clockwise") { open(.houseOutside) }
                HouseSizesSection(twin: nil, result: result, page: page, onSend: nil)
                if page?.scan.hasModel == true {
                    Button { asScanned = true } label: { SecondaryActionLabel(title: "Как снято, в 3D", icon: "cube") }.buttonStyle(PressScaleStyle(scale: 0.98))
                }
                Button { estimating = true } label: { SecondaryActionLabel(title: "Посчитать дом", icon: "rublesign.circle") }.buttonStyle(PressScaleStyle(scale: 0.98))
                ShareLink(item: HouseTexts.sizes(result)) { SecondaryActionLabel(title: "Отправить размеры", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(20).readableWidth()
        }
        .screenBackground()
        .navigationTitle("Дом снаружи")
        .navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
        .navigationDestination(isPresented: $estimating) { HouseEstimateDoor(result: result, page: page) }
        .sheet(isPresented: $asScanned) { if let page { HouseAsScanned(id: page.scan.id) } }
    }
}

/// «Как снято, в 3D»: модель дома прямо из скана, без отделки.
struct HouseAsScanned: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ZStack {
                if let url {
                    HouseModelView(url: url).ignoresSafeArea(edges: .bottom)
                } else if let problem {
                    MaketEmptyState(symbol: "cube", title: "Модель не загрузилась", text: problem, button: "Повторить", icon: "arrow.clockwise", page: true) { Task { await load() } }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .screenBackground()
            .overlay(alignment: .bottom) {
                if let url {
                    ShareLink(item: url) { MaketButtonFace(title: "Отправить файл", icon: "paperplane", kind: .second, wide: false) }
                        .buttonStyle(PressScaleStyle(scale: 0.97)).padding(20)
                }
            }
            .navigationTitle("Как снято, в 3D")
            .windowBar { dismiss() }
        }
        .task { await load() }
    }

    private func load() async {
        problem = nil
        guard let uploader = HouseScanUploader() else { problem = "Сервис макетов сейчас недоступен."; return }
        do { url = try await uploader.model(id) } catch { problem = error.localizedDescription }
    }
}

// MARK: - Раздел «Размеры»

struct HouseSizesSection: View {
    let twin: HouseTwin?
    let result: HouseResult?
    let page: HouseScanBook.Page?
    /// «Отправить» — белой кнопкой под размерами; nil — у экрана своя.
    let onSend: (() -> Void)?
    @State private var part = Part.walls

    enum Part: String, CaseIterable { case walls, roof, openings, areas }

    private var house: HouseResult { result ?? HouseResult() }

    /// Четыре вкладки: значок над словом — «Размеры, Крыша, Проёмы, Площади» видны целиком.
    private var parts: [MaketChoice<Part>] {
        var list = [MaketChoice(id: Part.walls, symbol: "ruler", title: "Стены", detail: ""), MaketChoice(id: Part.roof, symbol: "triangle", title: "Крыша", detail: "")]
        if !(house.openings ?? []).isEmpty { list.append(MaketChoice(id: Part.openings, symbol: "window.vertical.closed", title: "Окна", detail: "")) }
        list.append(MaketChoice(id: Part.areas, symbol: "square.dashed", title: "Площади", detail: ""))
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array((house.warnings ?? []).compactMap(\.text).enumerated()), id: \.offset) { _, text in
                Label(text.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accentDeep)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            MaketNumbers(items: numbers)
            if result == nil, let twin { plain(twin) } else {
                MaketModeSwitch(parts, selection: $part)
                Group {
                    switch part {
                    case .walls: walls
                    case .roof: roof
                    case .openings: openings
                    case .areas: areas
                    }
                }
            }
            if let onSend {
                Button { Haptics.tap(); onSend() } label: { SecondaryActionLabel(title: "Отправить", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            ForEach(twin?.notes ?? [], id: \.self) { note in
                Label(note.tr, systemImage: "info.circle").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    private var numbers: [(value: String, label: String)] {
        let floors = twin.map { $0.attic ? String(format: "%lld + мансарда".tr, $0.floors) : "\($0.floors)" }
        var list = [(value: (house.footprintArea ?? twin?.footprintArea).map { Units.area($0, digits: 0) } ?? "—", label: "застройка".tr),
                    (value: (house.roofArea ?? twin?.roofArea).map { Units.area($0, digits: 0) } ?? "—", label: "крыша".tr)]
        if let floors, let twin { list.append((value: floors, label: Self.floorsWord(twin))) }
        return list
    }

    /// «1 этаж», «2 этажа», «2 + мансарда — этажи».
    private static func floorsWord(_ twin: HouseTwin) -> String {
        guard AppLanguage.isRussian else { return "этажей".tr }
        return twin.attic ? "этажи" : ShoppingText.plural(twin.floors, "этаж", "этажа", "этажей")
    }

    /// Дом открыт с плашки задач: обмера под рукой нет, цифры — из самого макета.
    private func plain(_ twin: HouseTwin) -> some View {
        HouseCard("Размеры") {
            HouseFact("Периметр", Units.run(twin.perimeter))
            HouseFact("Высота до карниза", Units.length(twin.eave))
            HouseFact("Высота конька", Units.length(twin.ridge))
            HouseFact("Уклон крыши", "\(HouseTakeoff.fmt(twin.pitchDeg, 0))°")
            HouseFact("Фасады без окон и дверей", Units.area(twin.wallNet))
        }
    }

    private var walls: some View {
        HouseCard("Стены") {
            if let shape = house.shapeTitle, let sides = house.footprint?.polygon?.sides {
                Text(String(format: "%@ дом: стороны %@".tr, shape.tr, sides.map { Units.length($0) }.joined(separator: " · "))).font(.subheadline).foregroundStyle(Theme.muted)
            }
            MeasureRow(title: house.roof?.type == "gable" ? "Ширина торца" : "Ширина дома", measure: house.footprint?.gableWidth, unit: "м")
            MeasureRow(title: "Длина дома", measure: house.footprint?.length, unit: "м")
            MeasureRow(title: "Высота до карниза", measure: house.eaveHeight, unit: "м")
            if let control = house.control, let tape = control.tape, let delta = control.deltaCm {
                check(abs(delta) <= 3, String(format: "Рулетка %@ — макет %@".tr, Units.length(tape), Units.delta(cm: delta)))
            }
            if let side = house.blockedSide, let tape = side.tape, let delta = side.deltaCm {
                check(abs(delta) <= 5, String(format: "Недоступная сторона: введено %@ — достроено %@".tr, Units.length(tape), Units.delta(cm: delta)))
            }
            FlowLayout(spacing: 14) {
                Legend(color: MeasureRow.color(0), text: "измерено")
                Legend(color: MeasureRow.color(1), text: "по фото")
                Legend(color: MeasureRow.color(2), text: "предположение")
            }
            Text("Перед закупкой сверьте одну стену рулеткой.").font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private func check(_ good: Bool, _ text: String) -> some View {
        Label { Text(verbatim: text).font(.subheadline).foregroundStyle(Theme.ink) } icon: {
            Image(systemName: good ? "checkmark.seal.fill" : "exclamationmark.triangle.fill").foregroundStyle(good ? Theme.success : Theme.warning)
        }
    }

    private var roof: some View {
        HouseCard("Крыша") {
            Text(house.roofTitle.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            MeasureRow(title: "Высота конька", measure: house.roof?.ridgeHeight, unit: "м")
            MeasureRow(title: "Уклон", measure: house.roof?.pitchDeg, unit: "°", digits: 1)
            if let left = house.roof?.pitchLeftDeg, let right = house.roof?.pitchRightDeg, house.roof?.symmetric == false {
                Text(String(format: "Скаты разные: %@° и %@°".tr, ParcelRules.format(left, digits: 1), ParcelRules.format(right, digits: 1))).font(.subheadline).foregroundStyle(Theme.muted)
            }
            if house.hasOverhangs {
                MeasureRow(title: "Свес по карнизу", measure: house.roof?.overhangEave, unit: "м")
                MeasureRow(title: "Свес по фронтону", measure: house.roof?.overhangGable, unit: "м")
            }
            if let photo = house.roof?.byPhoto {
                if let covering = photo.covering, !covering.isEmpty { HouseFact("Кровля сейчас", covering) }
                if let color = photo.color, !color.isEmpty { HouseFact("Цвет", color) }
                let details = (photo.details ?? []).compactMap(Self.detail)
                if !details.isEmpty { HouseFact("На крыше", details.joined(separator: ", ")) }
                if let hidden = photo.hidden, !hidden.isEmpty { HouseFact("Не попало в кадр", hidden.joined(separator: "; ")) }
            }
        }
    }

    private static func detail(_ d: HouseResult.Detail) -> String? {
        guard let ru = d.ru, !ru.isEmpty else { return nil }
        let count = (d.count ?? 0) > 1 ? " ×\(Int(d.count ?? 0))" : ""
        return ru + count + (d.seen == false ? " (" + "предположение".tr + ")" : "")
    }

    private var openings: some View {
        HouseCard("Окна и двери") {
            if let s = house.openingsSummary {
                Text(String(format: "Окон: %lld, дверей: %lld".tr, s.windows ?? 0, s.doors ?? 0) + " · " + Units.area(s.area ?? 0)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            ForEach(house.openings ?? []) { o in
                HStack(spacing: 8) {
                    Circle().fill(MeasureRow.color(o.source == "photo" ? 1 : 2)).frame(width: 8, height: 8)
                    Text(o.title.tr).font(.subheadline).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(Units.length(o.width ?? 0)) × \(Units.length(o.height ?? 0))").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                        if let sill = o.sill, sill > 0.15 { Text(String(format: "от земли %@".tr, Units.length(sill))).font(.footnote).foregroundStyle(Theme.muted) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Text("Точность — 2–3 см. Серая метка — окно попало в один кадр: проверьте рулеткой.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var areas: some View {
        HouseCard("Площади") {
            if let a = house.footprintArea { HouseFact("Пятно застройки", Units.area(a)) }
            if let p = house.perimeter { HouseFact("Периметр (отмостка, цоколь)", Units.run(p)) }
            if let a = house.roofArea { HouseFact(house.hasOverhangs ? "Кровля (со свесами)" : "Кровля (без свесов)", Units.area(a)) }
            if let a = house.facadeArea { HouseFact("Фасады всего", Units.area(a)) }
            if !(house.openings ?? []).isEmpty, let a = house.facadeNetArea { HouseFact("Фасады без окон и дверей", Units.area(a)) }
            if let g = house.gutterLength { HouseFact("Водосточный жёлоб", Units.run(g)) }
            if let facade = house.roof?.byPhoto?.facade, !facade.isEmpty { HouseFact("Стены сейчас", facade) }
        }
    }
}

struct MeasureRow: View {
    let title: String
    let measure: HouseMeasure?
    let unit: String
    var digits = 2

    private var color: Color { Self.color(measure?.trust ?? 2) }

    /// Измерено, по фото, предположение — одни цвета у меток и у подписи под ними.
    static func color(_ trust: Int) -> Color { trust == 0 ? Theme.success : (trust == 1 ? Theme.pick : Theme.faint) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink)
                Spacer()
                if let value = measure?.value {
                    Text(unit == "м" ? Units.length(value, digits: digits) : "\(ParcelRules.format(value, digits: digits))\(unit)").font(.subheadline.weight(.semibold).monospacedDigit())
                    if let sigma = measure?.sigma, unit == "м" {
                        Text(Units.tolerance(sigma)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                } else {
                    Text("—").foregroundStyle(Theme.muted)
                }
            }
            if let measure, measure.value != nil {
                Text(verbatim: [measure.sourceTitle.tr, measure.note?.tr].compactMap { $0 }.joined(separator: ": ")).font(.footnote).foregroundStyle(Theme.muted).padding(.leading, 16)
            }
        }
    }
}

struct Legend: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(text.tr).font(.footnote).foregroundStyle(Theme.muted) }
    }
}

// MARK: - Дома списком

/// Снятые дома объекта: неотправленные, те, что считаются, готовые и неудачные — с одной кнопкой у каждого. Пусто — ничего
/// не показывает. Стоит на «Доме», во «Всех комнатах» и под съёмкой; второго списка домов в приложении нет.
struct HouseScansInline: View {
    /// Чьи дома; nil — открытого объекта.
    var object: UUID? = nil
    var title: String? = "Дома"
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = HouseScanCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    @State private var deleting: HouseScanRemote?
    @State private var moving: HouseScanRemote?
    @State private var problem: String?

    private var owner: UUID? { object ?? store.activeProjectID }

    var body: some View {
        let pages = center.pages(in: owner)
        VStack(alignment: .leading, spacing: 10) {
            if !pages.isEmpty || !center.unsent.isEmpty {
                if let title { SectionHeader(title) }
                ForEach(center.unsent) { scan in HouseUnsentRow(scan: scan, sending: center.sending) { center.deleteUnsent(scan) } failed: { problem = $0 } }
                ForEach(pages, id: \.scan.id) { page in row(page.scan) }
            }
        }
        .task { center.reloadUnsent(); await center.refresh() }
        .confirmationDialog("Удалить макет дома? Размеры и 3D‑модель сотрутся.", isPresented: shown($deleting), titleVisibility: .visible) {
            // Какой дом удаляем, запоминаем сразу: окно, закрываясь, стирает выбор.
            if let scan = deleting { Button("Удалить", role: .destructive) { Task { problem = await center.delete(scan) } } }
            Button("Отмена", role: .cancel) {}
        } message: { if deleting?.isReady == true { Text("Оплаченный макет останется в «Оплаченных».") } }
        .alert("Не получилось", isPresented: shown($problem)) { Button("Понятно", role: .cancel) {} } message: { Text(verbatim: problem ?? "") }
        .sheet(item: $moving) { scan in
            NavigationStack {
                ObjectPickerSheet(title: "В какой объект", current: links.object(of: .houseScan, id: scan.id), linkKind: .houseScan) { target in
                    links.link(.houseScan, id: scan.id, to: target, title: "Дом снаружи".tr)
                    if target == store.activeProjectID { store.scheduleKindRefresh() }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func shown<T>(_ value: Binding<T?>) -> Binding<Bool> { Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } }) }

    private func row(_ scan: HouseScanRemote) -> some View {
        HStack(spacing: 8) {
            PlaceLink(place: .house(scan.id)) { HouseScanRow(scan: scan) }.buttonStyle(PressScaleStyle(scale: 0.98))
            Menu {
                Button { moving = scan } label: { Label("В другой объект", systemImage: "folder") }
                Button(role: .destructive) { deleting = scan } label: { Label("Удалить", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.headline).foregroundStyle(Theme.ink).frame(width: 44, height: 44).quietPlate()
            }
            .accessibilityLabel(Text("Ещё"))
        }
        .padding(12).softCard()
        .opacity(center.deleting == scan.id ? 0.5 : 1)
        .disabled(center.deleting == scan.id)
    }
}

/// «Дома» во «Всех комнатах»: снятые дома, «Дом из комнат» и съёмка — под списком комнат.
struct HousesOfObject: View {
    let object: UUID
    @EnvironmentObject private var store: AppStore

    /// Дом собирают из комнат, когда их хотя бы две; у квартиры дома нет.
    private var fromRooms: Bool { store.objectKind.hasExterior && store.plans(in: object).count >= 2 }
    private var canScan: Bool { store.objectKind.hasExterior && RoomWay.scans }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HouseScansInline(object: object)
            if object == store.activeProjectID ?? AppStore.looseWorkID, fromRooms || canScan {
                MaketActionGroup {
                    if fromRooms { PlaceRow(.houseFromRooms, "square.on.square.dashed", "Дом из комнат", "собрать дом из снятых комнат", clip: "apartment", last: !canScan) }
                    if canScan { PlaceRow(.houseOutside, "house", "Снять дом снаружи", "обойдите дом с камерой", clip: "housescan", last: true) }
                }
            }
        }
        .padding(.top, 8)
    }
}

/// Снято, но не отправлено: «Отправить» и «Удалить» на виду.
private struct HouseUnsentRow: View {
    let scan: HouseScanStore.Pending
    let sending: HouseScanCenter.Sending?
    let erase: () -> Void
    let failed: (String) -> Void
    @Environment(\.openPlace) private var open

    private var mine: HouseScanCenter.Sending? { sending?.folder == scan.folder ? sending : nil }

    private var note: String {
        if let mine { return mine.text.tr }
        if scan.state.sendWhenOn == true { return "Отправим сами, когда обработка заработает.".tr }
        if scan.state.status == "uploading" { return "Загрузка прервалась — продолжим с того же места.".tr }
        return "Скан на iPhone, макет ещё не заказан.".tr
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile("icloud.and.arrow.up", size: 48, clip: "housescan")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Скан дома не отправлен").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: scan.state.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Theme.muted)
                    Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let mine {
                MaketRuler(progress: mine.share, height: 14)
            } else {
                // Прерванная загрузка уже оплачена: цена — только у того, что ещё не заказывали.
                if scan.state.serverID == nil { PaidNote(kind: "houseScan") }
                HStack(spacing: 10) {
                    MaketButton(title: "Отправить", icon: "icloud.and.arrow.up", fill: true) { send() }
                    MaketButton(title: "Удалить", icon: nil, primary: false, action: erase)
                }
            }
        }
        .padding(14).softCard()
    }

    private func send() {
        let launch = AILaunch(.houseOutside, price: BillingCenter.shared.price(.houseOutside), place: AIPlace(title: "Дом снаружи", objectID: scan.state.object))
        Task {
            let outcome = await launch.run { await HouseScanCenter.shared.send(scan.folder, frames: scan.state.frames, object: scan.state.object) }
            switch outcome {
            // Загрузка шла минуты, человек мог уйти: никуда не уводим — этот дом уже стоит здесь же строкой с ходом.
            case .sent: break
            case .later: failed("Обработка сейчас выключена у нас. Скан сохранён — отправим сами, когда заработает.".tr)
            case .short: open(.credits)
            case .trouble(let words, _): failed(words)
            }
        }
    }
}

struct HouseScanRow: View {
    let scan: HouseScanRemote

    private var title: String { scan.date.map { "Дом снаружи".tr + " · " + $0.formatted(.dateTime.day().month(.wide)) } ?? "Дом снаружи".tr }

    private var note: String {
        if scan.isReady {
            guard let w = scan.result?.footprint?.gableWidth?.value, let l = scan.result?.footprint?.length?.value else { return "Готов".tr }
            return Units.length(w) + " × " + Units.length(l)
        }
        if scan.isFailed { return HouseScanCenter.failure(scan) }
        if scan.status == "uploading" { return "Загрузка не закончена".tr }
        return HouseScanCenter.stage(scan) + " · " + "обычно 1–3 минуты".tr
    }

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(scan.isFailed ? "exclamationmark.triangle" : "house", size: 48, clip: scan.isFailed ? nil : "house")
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: note).font(.subheadline).foregroundStyle(scan.isFailed ? Theme.danger : Theme.muted).fixedSize(horizontal: false, vertical: true)
                if scan.isWorking { MaketRuler(progress: max(0.04, scan.progress ?? 0), height: 12) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
/// Для снимков экрана: дом считается, готов и не получился — без сервера.
struct HouseStatesDemo: View {
    private var scans: [HouseScanRemote] {
        let day = "2026-12-14T10:00:00Z"
        var working = HouseScanRemote(id: "demo-1", status: "processing", createdAt: Date().addingTimeInterval(-70).ISO8601Format())
        working.progress = 0.4
        return [working, HouseScanRemote(id: "demo-2", status: "ready", createdAt: day, result: DemoContent.house()),
                HouseScanRemote(id: "demo-3", status: "failed", createdAt: day)]
    }

    var body: some View {
        NavigationStack { page.navigationTitle("Дом снаружи").windowBar {} }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HouseWaitCard(scan: scans[0])
                SectionHeader("Дома")
                ForEach(scans) { scan in HouseScanRow(scan: scan).padding(12).softCard() }
            }
            .padding(20).readableWidth()
        }
        .screenBackground()
    }
}
#endif

/// 3D‑модель дома (OBJ из обработчика) в SceneKit: вращение и масштаб пальцами.
struct HouseModelView: UIViewRepresentable {
    let url: URL
    var snapshotter: SceneSnapshotter? = nil

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        snapshotter?.view = view
        // Модель 5–10 МБ разбирается не на главном потоке: экран не замирает, пока она открывается.
        let url = url
        DispatchQueue.global(qos: .userInitiated).async {
            let (scene, camera) = Self.scene(from: url)
            // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда модель уже рисуется.
            SCNTransaction.flush()
            DispatchQueue.main.async {
                view.scene = scene
                view.pointOfView = camera
            }
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    nonisolated static func scene(from url: URL) -> (SCNScene, SCNNode) {
        let asset = MDLAsset(url: url)
        let scene = SCNScene(mdlAsset: asset)
        let material = SCNMaterial()
        material.diffuse.contents = UIColor(red: 0.88, green: 0.88, blue: 0.86, alpha: 1)
        material.lightingModel = .physicallyBased
        material.roughness.contents = 0.85
        material.isDoubleSided = true
        scene.rootNode.enumerateChildNodes { node, _ in node.geometry?.materials = [material] }
        // Камера — по габаритам модели, сбоку и сверху (ARKit: y — вверх).
        let (low, high) = scene.rootNode.boundingBox
        let center = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        let size = max(high.x - low.x, high.z - low.z, high.y - low.y, 1)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zFar = Double(size * 20)
        camera.position = SCNVector3(center.x + size * 0.9, center.y + size * 0.7, center.z + size * 0.9)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)
        return (scene, camera)
    }
}

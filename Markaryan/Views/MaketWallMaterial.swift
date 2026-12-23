import SwiftUI
import PhotosUI

// MARK: - «Макет · Материалы»: материал на стене — сразу упаковки, смета и закупка одним шагом.

/// Материал для стены: плитка, камень (декоративные покрытия) или краска. Цена упаковки — ориентир, её можно поправить.
struct WallMaterial: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case tile, stone, paint
        var id: String { rawValue }
        /// Русский ключ.
        var title: String {
            switch self {
            case .tile: "Плитка"
            case .stone: "Камень"
            case .paint: "Краска"
            }
        }
    }

    var id: String
    var kind: Kind
    /// Русский ключ (своё — как ввёл человек).
    var name: String
    var detail: String
    /// Сколько м² закрывает одна упаковка (у краски — банка в два слоя).
    var packCoverage: Double
    /// Подпись упаковки: «упаковка 0,88 м²», «банка 2,7 л».
    var packTitle: String
    var packPrice: Double
    /// Текстура из FinishSwatches (texture-…​.jpg).
    var texture: String? = nil
    var hex: String? = nil
    /// Свой материал из «Материалов» (`UserMaterial.key`).
    var custom = false
    /// Запас на подрезку и бой: у плитки 10 %, у краски и покрытий 5 %.
    var reserve: Double { kind == .tile ? 0.10 : 0.05 }

    func packs(for area: Double) -> Int {
        guard packCoverage > 0, area > 0 else { return 0 }
        return Int((area * (1 + reserve) / packCoverage - 1e-9).rounded(.up))
    }

    var image: UIImage? {
        if custom { return UserMaterialFiles.image(id) }
        guard let texture, let url = Bundle.main.url(forResource: texture, withExtension: "jpg") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    var color: Color? {
        guard let hex else { return nil }
        let v = UInt64(hex.dropFirst(), radix: 16) ?? 0
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    /// Что ещё нужно к материалу (на м² с запасом): плитке — клей и затирка, краске — грунт.
    var companions: [WallCompanion] {
        switch kind {
        case .tile: [WallCompanion(name: "Плиточный клей", unit: "кг", perM2: 5), WallCompanion(name: "Затирка", unit: "кг", perM2: 0.4)]
        case .stone, .paint: [WallCompanion(name: "Грунтовка", unit: "л", perM2: 0.15)]
        }
    }
}

/// Что идёт к материалу: клей, затирка, грунт (русские ключи), на м² с запасом.
struct WallCompanion: Hashable {
    let name: String
    let unit: String
    let perM2: Double
}

enum WallMaterialCatalog {
    static let all: [WallMaterial] = [
        WallMaterial(id: "tile-metro-white", kind: .tile, name: "Кабанчик белый 10×20", detail: "глянец", packCoverage: 0.88,
                     packTitle: "упаковка 0,88 м²", packPrice: 1040, texture: "texture-tile-white"),
        WallMaterial(id: "tile-marble", kind: .tile, name: "Под мрамор 60×120", detail: "керамогранит", packCoverage: 1.44,
                     packTitle: "2 плиты · 1,44 м²", packPrice: 2470, texture: "texture-marble"),
        WallMaterial(id: "tile-grey", kind: .tile, name: "Серый 60×60", detail: "как в санузле", packCoverage: 1.44,
                     packTitle: "упаковка 1,44 м²", packPrice: 1560, texture: "texture-concrete"),
        WallMaterial(id: "tile-azulejo", kind: .tile, name: "Азулежу 20×20", detail: "с узором", packCoverage: 1,
                     packTitle: "упаковка 1 м²", packPrice: 1890, texture: "texture-tile-azulejo"),
        WallMaterial(id: "tile-checker", kind: .tile, name: "Шахматка 30×30", detail: "чёрно‑белая", packCoverage: 1.35,
                     packTitle: "упаковка 1,35 м²", packPrice: 1450, texture: "texture-tile-checker"),
        WallMaterial(id: "stone-microcement", kind: .stone, name: "Микроцемент", detail: "без швов", packCoverage: 5,
                     packTitle: "ведро на 5 м²", packPrice: 3900, texture: "texture-microcement"),
        WallMaterial(id: "stone-concrete", kind: .stone, name: "Декоративный бетон", detail: "штукатурка", packCoverage: 6,
                     packTitle: "ведро на 6 м²", packPrice: 3200, texture: "texture-concrete"),
        WallMaterial(id: "paint-sage", kind: .paint, name: "Краска шалфей", detail: "моющаяся", packCoverage: 18,
                     packTitle: "банка 2,7 л", packPrice: 3450, hex: "#AEB9A0"),
        WallMaterial(id: "paint-white", kind: .paint, name: "Краска тёплый белый", detail: "моющаяся", packCoverage: 18,
                     packTitle: "банка 2,7 л", packPrice: 3100, hex: "#F2EEE6"),
        WallMaterial(id: "paint-graphite", kind: .paint, name: "Краска графит", detail: "матовая", packCoverage: 18,
                     packTitle: "банка 2,7 л", packPrice: 3600, hex: "#4A4C4F"),
    ]
}

extension WallMaterial {
    /// Свой материал — тот же, что в «Материалах».
    init(_ own: UserMaterial) {
        let paint = own.paint == true
        let pack = own.packM2 ?? (paint ? 18 : 1)
        self.init(id: own.key, kind: paint ? .paint : .tile, name: own.name, detail: paint ? "краска".tr : own.sizeText, packCoverage: pack,
                  packTitle: paint ? "банка".tr : String(format: "упаковка %@ м²".tr, UserMaterial.format(pack)),
                  packPrice: own.packPrice ?? (own.pricePerM2 ?? 0) * pack, custom: true)
    }
}

/// Площадь под материал на стене: вся стена без окон и дверей или фартук 0,6 м.
enum WallMaterialArea: String, CaseIterable, Identifiable {
    case wall, apron
    var id: String { rawValue }

    /// Русский ключ.
    var title: String { self == .wall ? "Вся стена" : "Фартук" }

    static func area(_ plan: FloorPlan, wall: Int, zone: WallMaterialArea) -> Double {
        let sides = MaketPlanBuilder.sides(plan)
        guard sides.indices.contains(wall) else { return 0 }
        let length = sides[wall].a.distance(to: sides[wall].b)
        switch zone {
        case .apron:
            return (length * 0.6 * 10).rounded() / 10
        case .wall:
            let openings = plan.segments.filter { $0.kind != .wall && MaketWallEdit.sideIndex(of: $0, in: sides) == wall }
                .reduce(0) { $0 + $1.length * $1.height }
            return (max(0, length * plan.ceilingHeight - openings) * 10).rounded() / 10
        }
    }
}

/// «В бюджет и закупку» одним шагом: строки в закупку объекта (источник — эта стена, повтор не задваивает)
/// и сумма в бюджет, статья «Отделка» (повтор заменяет прежнюю сумму этой стены).
@MainActor enum WallMaterialApply {
    static func sourceKey(planID: UUID, wall: Int) -> String { "wall-\(planID.uuidString)-\(wall)" }

    static func lines(_ material: WallMaterial, area: Double, price: Double) -> [ShoppingSourceLine] {
        let packs = material.packs(for: area)
        let withReserve = area * (1 + material.reserve)
        var out = [ShoppingSourceLine(name: material.name.tr, quantity: (withReserve * 10).rounded() / 10, unit: "м²", packs: packs,
                                      pack: material.packTitle.tr, packPrice: price, stageHint: nil, reserveIncluded: true)]
        for extra in material.companions {
            out.append(ShoppingSourceLine(name: extra.name.tr, quantity: (withReserve * extra.perM2 * 10).rounded() / 10, unit: extra.unit,
                                          reserveIncluded: true))
        }
        return out
    }

    /// В закупке уже есть позиция с таким названием (затирка, клей, грунт) из другого источника.
    static func already(_ name: String, store: AppStore, except key: String) -> Bool {
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        guard let list = ShoppingListStore().load(projectKey) else { return false }
        let wanted = name.tr.lowercased()
        return list.items.contains { item in
            item.name.lowercased().contains(wanted) && item.contributions.keys.contains { $0 != key }
        }
    }

    /// Что добавилось — для «Добавлено: …» и «Отменить».
    struct Done {
        /// Сколько стоят упаковки, ₽: столько в смете комнаты и в бюджете.
        let sum: Double
        let packs: Int
        let money: MoneyUndo
        /// Прежняя строка сметы этой стены и прежний список закупки.
        let work: ObjectOwnWork?
        let list: ShoppingList?
    }

    /// Работа по этому материалу в прайсе.
    private static func code(_ material: WallMaterial) -> String { material.kind == .paint ? "finish.paint" : "finish.tile.wall" }

    private static func rowInEstimate(_ plan: FloorPlan, _ wall: Int, _ store: AppStore) -> ObjectOwnWork? {
        store.ownWorks.first { $0.source == ObjectOwnWork.wallSource(plan.id, wall) }
    }

    static func transfer(_ material: WallMaterial, area: Double, price: Double, plan: FloorPlan, wall: Int, store: AppStore) -> BudgetTransfer {
        store.wallTransfer(plan, wall: wall, area: area, sum: (Double(material.packs(for: area)) * price).rounded())
    }

    /// Смета, бюджет и закупка — разом; повтор на той же стене заменяет прежнее.
    static func run(_ material: WallMaterial, area: Double, price: Double, plan: FloorPlan, wall: Int, store: AppStore, answer: BudgetAnswer?) -> Done {
        let packs = material.packs(for: area), sum = (Double(packs) * price).rounded()
        let io = ShoppingListStore(), key = sourceKey(planID: plan.id, wall: wall)
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let before = io.load(projectKey)
        var list = before ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName, reservePercent: 0)
        list.merge(lines(material, area: area, price: price), from: ShoppingImportSource(key: key, title: plan.name.tr + " · " + MaketWalls.title(wall)))
        try? io.save(list)

        let work = rowInEstimate(plan, wall, store)
        store.putOwnWork(.wall(wall, of: plan, title: material.name, area: area, cost: sum, code: code(material)))

        let ledger = store.ledger, move = transfer(material, area: area, price: price, plan: plan, wall: wall, store: store)
        store.changeMoney { $0.put(move, answer: answer) }
        store.track("wall_material_applied")
        return Done(sum: sum, packs: packs, money: MoneyUndo(object: store.activeProjectID, before: ledger, after: store.ledger), work: work, list: before)
    }

    /// «Отменить»: смета, бюджет и закупка — как были.
    static func undo(_ done: Done, plan: FloorPlan, wall: Int, store: AppStore) {
        guard store.undoMoney(done.money) else { return }
        if let work = done.work { store.putOwnWork(work) } else if let row = rowInEstimate(plan, wall, store) { store.removeOwnWork(row.id) }
        let io = ShoppingListStore(), key = sourceKey(planID: plan.id, wall: wall)
        if let list = done.list { try? io.save(list) } else if var list = io.load((store.activeProjectID ?? AppStore.looseWorkID).uuidString) {
            list.merge([], from: ShoppingImportSource(key: key, title: plan.name.tr + " · " + MaketWalls.title(wall)))
            try? io.save(list)
        }
    }
}

// MARK: Экран «Материалы»

struct WallMaterialView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: UUID
    let wall: Int

    @State private var kind: WallMaterial.Kind = .tile
    @State private var own = false
    @ObservedObject private var mine = UserMaterialStore.shared
    @State private var adding = false
    private var custom: [WallMaterial] { mine.items(for: .wall).map(WallMaterial.init) }
    @State private var selected: WallMaterial?
    @State private var applying: WallMaterial?
    @State private var zone: WallMaterialArea = .wall
    @State private var search = ""
    @State private var searching = false

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == planID } }

    private var items: [WallMaterial] {
        let list = own ? custom : WallMaterialCatalog.all.filter { $0.kind == kind }
        guard !search.isEmpty else { return list }
        return list.filter { $0.name.tr.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        let area = plan.map { WallMaterialArea.area($0, wall: wall, zone: zone) } ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: (zone == .apron ? "Фартук".tr : "Стена".tr) + " · " + MaketWalls.title(wall).lowercased(),
                            subtitle: (plan?.name.tr ?? "") + " · " + Units.area(area, digits: 1),
                            trailingSymbol: "magnifyingglass", back: { dismiss() }) {
                    Button { searching.toggle() } label: { Label("Поиск", systemImage: "magnifyingglass") }
                }
                // Где материал — вся стена или фартук: оба варианта видны сразу, не в меню.
                MaketSegments(selection: $zone, items: WallMaterialArea.allCases.map { item -> (WallMaterialArea, String, String?) in (item, item.title, nil) })
                    .frame(maxWidth: .infinity)
                if searching {
                    TextField("Название материала", text: $search)
                        .padding(12)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(WallMaterial.Kind.allCases) { item in
                            chip(item.title, on: !own && kind == item) { own = false; kind = item }
                        }
                        chip("Свои", on: own) { own = true }
                    }
                }
                if own {
                    MaketActionGroup {
                        MaketActionRow(symbol: "plus", title: "Добавить свой материал", detail: "сфотографируйте плитку, обои или краску", clip: "mats") { adding = true }
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(items) { material in
                        Button { Haptics.selection(); selected = material } label: {
                            WallMaterialCard(material: material, area: area, on: selected?.id == material.id)
                        }
                        .buttonStyle(PremiumPressStyle())
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: "Примерить", icon: "checkmark") { applying = selected }
                .maketDisabled(selected == nil ? "Выберите материал." : nil, dims: false)
        }
        .onAppear { mine.adoptWallPhotos() }
        .sheet(isPresented: $adding) { UserMaterialEditor(use: .wall) { material in selected = WallMaterial(material) } }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .sheet(item: $applying) { material in
            if let plan {
                WallMaterialApplySheet(material: material, plan: plan, wall: wall, zone: zone)
            }
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 5) {
                if on { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                Text(title.tr).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(on ? Theme.onSelectedChip : Theme.ink)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(on ? Theme.selectedChip : Theme.panel, in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

struct WallMaterialCard: View {
    let material: WallMaterial
    let area: Double
    let on: Bool

    var body: some View {
        let packs = material.packs(for: area)
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let image = material.image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let color = material.color {
                    color
                } else {
                    Theme.panelRaised
                }
            }
            .frame(height: 104)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay(alignment: .topTrailing) {
                if on {
                    Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(Theme.onAccent)
                        .frame(width: 24, height: 24).background(Theme.fill, in: MaketPlate()).padding(8)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(material.custom ? material.name : material.name.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text((material.custom ? material.detail : material.detail.tr) + " · " + String(format: "%lld упак.".tr, packs))
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                Text(material.packPrice > 0 ? CalculationEngine.money(Double(packs) * material.packPrice) : "цена — в закупке".tr)
                    .font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            .padding(10)
        }
        .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 0.75)
        }
        .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
    }
}

// MARK: «Примерка»: площадь, запас, упаковки — и в смету и закупку одним шагом

struct WallMaterialApplySheet: View {
        @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let material: WallMaterial
    let plan: FloorPlan
    let wall: Int
    @State var zone: WallMaterialArea

    @State private var customArea: Double?
    @State private var priceText = ""
    @State private var areaSheet = false
    @State private var done: WallMaterialApply.Done?
    /// В плане уже есть вписанное руками: заменить или прибавить.
    @State private var question: BudgetQuestion?
    @Environment(\.openPlace) private var open

    private var area: Double { customArea ?? WallMaterialArea.area(plan, wall: wall, zone: zone) }
    private var price: Double { CalculationEngine.parse(priceText) ?? material.packPrice }

    var body: some View {
        let packs = material.packs(for: area)
        let key = WallMaterialApply.sourceKey(planID: plan.id, wall: wall)
        let have = material.companions.filter { WallMaterialApply.already($0.name, store: store, except: key) }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Group {
                        if let image = material.image { Image(uiImage: image).resizable().scaledToFill() }
                        else { (material.color ?? Theme.panelRaised) }
                    }
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(material.custom ? material.name : material.name.tr).font(.headline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(2)
                        Text((material.custom ? material.detail : material.detail.tr) + " · " + material.packTitle.tr)
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(price > 0 ? CalculationEngine.money(Double(packs) * price) : "—")
                        .font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                }
                Picker("Где", selection: $zone) {
                    ForEach(WallMaterialArea.allCases) { item in Text(item.title.tr).tag(item) }
                }
                .pickerStyle(.segmented)
                .onChange(of: zone) { _, _ in customArea = nil }
                VStack(spacing: 0) {
                    row(zone == .apron ? "Площадь фартука" : "Площадь стены", Units.area(area, digits: 1)) { areaSheet = true }
                    Divider().overlay(Theme.hairline)
                    row(String(format: "С запасом %lld %%".tr, Int((material.reserve * 100).rounded())), Units.area(area * (1 + material.reserve), digits: 1))
                    Divider().overlay(Theme.hairline)
                    HStack {
                        Text("Купить").foregroundStyle(Theme.ink)
                        Spacer()
                        Text(String(format: "%lld упак.".tr, packs)).font(.body.weight(.bold)).foregroundStyle(Theme.ink)
                    }
                    .padding(.vertical, 12)
                    Divider().overlay(Theme.hairline)
                    HStack {
                        Text("Цена упаковки, ₽").foregroundStyle(Theme.ink)
                        Spacer()
                        TextField("0", text: $priceText).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            .font(.body.weight(.semibold).monospacedDigit()).frame(maxWidth: 110)
                    }
                    .padding(.vertical, 12)
                }
                .padding(.horizontal, 14)
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                ForEach(material.companions, id: \.name) { extra in
                    let exists = have.contains { $0.name == extra.name }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: (exists ? "%@ уже есть" : "%@ — добавим").tr, extra.name.tr))
                                .font(.subheadline.weight(.bold)).foregroundStyle(exists ? Theme.accent : Theme.ink)
                            Text(String(format: "%@ %@ на эту стену".tr, CalculationEngine.format((area * (1 + material.reserve) * extra.perM2 * 10).rounded() / 10), extra.unit.tr))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if exists { Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent) }
                    }
                    .padding(12)
                    .background((exists ? Theme.accentTint : Theme.panelRaised), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text("Цена — ориентир, поправьте под свой магазин. Повторное добавление этой стены заменит прежнее, а не задвоит.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if let done { added(done) }
            }
            .padding(20)
        }
        .screenBackground()
        .maketPinned {
            if done == nil {
                PrimaryButton(title: "В смету, бюджет и закупку", icon: "cart.badge.plus") {
                    let move = WallMaterialApply.transfer(material, area: area, price: price, plan: plan, wall: wall, store: store)
                    if let ask = store.budgetQuestion(move) { question = ask } else { apply(nil) }
                }
                .maketDisabled(packs == 0 ? "Укажите площадь." : nil, dims: false)
            } else {
                PrimaryButton(title: "Готово", icon: "checkmark") { dismiss() }
            }
        }
        .presentationDetents([.large])
        .confirmationDialog(Text(verbatim: question?.title ?? ""), isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible, presenting: question) { ask in
            Button(ask.button(.add)) { apply(.add) }
            Button(ask.button(.replace)) { apply(.replace) }
        }
        .onAppear { if priceText.isEmpty, material.packPrice > 0 { priceText = String(Int(material.packPrice)) } }
        .sheet(isPresented: $areaSheet) {
            MaketNumberSheet(title: "Площадь".tr, hint: "сколько закрыть материалом", initial: area, unit: "м²") { value in
                guard value > 0, value < 500 else { return false }
                customArea = value
                return true
            }
        }
    }

    private func apply(_ answer: BudgetAnswer?) {
        done = WallMaterialApply.run(material, area: area, price: price, plan: plan, wall: wall, store: store, answer: answer)
        Haptics.success()
    }

    /// Что именно добавилось и куда — и сразу «Отменить».
    private func added(_ done: WallMaterialApply.Done) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(format: "Добавлено: %@ — в смету и бюджет, %lld упак. — в закупку.".tr, CalculationEngine.money(done.sum), done.packs), systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { Haptics.tap(); dismiss(); open(.shopping) } label: { MaketButtonFace(title: "Открыть закупку", icon: nil, kind: .second) }
                Button { Haptics.tap(); WallMaterialApply.undo(done, plan: plan, wall: wall, store: store); self.done = nil } label: {
                    MaketButtonFace(title: "Отменить", icon: nil, kind: .second)
                }
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.successTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private func row(_ title: String, _ value: String, action: (() -> Void)? = nil) -> some View {
        Button { action?() } label: {
            HStack {
                Text(title.tr).foregroundStyle(Theme.ink)
                Spacer()
                Text(value).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                if action != nil { Image(systemName: "pencil").font(.caption).foregroundStyle(Theme.muted) }
            }
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
    }
}

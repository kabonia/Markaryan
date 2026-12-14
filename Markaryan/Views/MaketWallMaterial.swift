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
    /// Своё фото (Application Support/WallMaterials/<id>.jpg).
    var custom = false
    /// Запас на подрезку и бой: у плитки 10 %, у краски и покрытий 5 %.
    var reserve: Double { kind == .tile ? 0.10 : 0.05 }

    func packs(for area: Double) -> Int {
        guard packCoverage > 0, area > 0 else { return 0 }
        return Int((area * (1 + reserve) / packCoverage - 1e-9).rounded(.up))
    }

    var image: UIImage? {
        if custom { return WallMaterialFiles.image(id) }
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

/// Фото своих материалов: Application Support/WallMaterials/<id>.jpg.
enum WallMaterialFiles {
    static var folder: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("WallMaterials", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func save(_ image: UIImage, id: String) {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: folder.appendingPathComponent(id + ".jpg"), options: [.atomic, .completeFileProtection])
    }

    static func image(_ id: String) -> UIImage? { UIImage(contentsOfFile: folder.appendingPathComponent(id + ".jpg").path) }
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

/// «Смета и закупка одним шагом»: строки в список покупок объекта (источник — эта стена, повтор не задваивает)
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

    static func run(_ material: WallMaterial, area: Double, price: Double, plan: FloorPlan, wall: Int, store: AppStore) {
        let key = sourceKey(planID: plan.id, wall: wall)
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let io = ShoppingListStore()
        var list = io.load(projectKey) ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName, reservePercent: 0)
        let title = plan.name.tr + " · " + MaketWalls.title(wall)
        list.merge(lines(material, area: area, price: price), from: ShoppingImportSource(key: key, title: title))
        try? io.save(list)

        let total = (Double(material.packs(for: area)) * price).rounded()
        let memory = "maket.wallMaterial.budget." + key
        let before = UserDefaults.standard.double(forKey: memory)
        let delta = total - before
        if abs(delta) > 0.5 {
            if let index = store.budgetItems.firstIndex(where: { $0.title == "Отделка" }) {
                store.budgetItems[index].planned = max(0, store.budgetItems[index].planned + delta)
            } else if delta > 0 {
                var item = ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: "Отделка")
                item.planned = delta
                store.budgetItems.append(item)
            }
        }
        UserDefaults.standard.set(total, forKey: memory)
        store.track("wall_material_applied")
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
    @State private var custom: [WallMaterial] = []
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
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(WallMaterial.Kind.allCases) { item in
                            chip(item.title, on: !own && kind == item) { own = false; kind = item }
                        }
                        chip("Своё фото", on: own) { own = true }
                    }
                }
                if own {
                    WallOwnMaterialCard(room: plan?.name ?? "") { material in
                        custom.insert(material, at: 0)
                        selected = material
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
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .background { Theme.background.ignoresSafeArea() }
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                MaketButton(title: "Примерить", icon: "checkmark", fill: true) {
                    applying = selected ?? items.first
                }
                .disabled(items.isEmpty && selected == nil)
                MaketButton(title: "Свой", icon: "camera", primary: false) { own = true }
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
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
            .background(on ? Theme.selectedChip : Theme.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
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
                        .frame(width: 24, height: 24).background(Theme.accent, in: Circle()).padding(8)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(material.custom ? material.name : material.name.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text((material.custom ? material.detail : material.detail.tr) + " · " + String(format: "%lld упак.".tr, packs))
                    .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                Text(material.packPrice > 0 ? CalculationEngine.money(Double(packs) * material.packPrice) : "цена — в закупке".tr)
                    .font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            .padding(10)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 0.75)
        }
        .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
    }
}

/// «Своё фото»: ИИ узнаёт материал по фото (цена до запуска), упаковку и цену можно поправить.
@MainActor struct WallOwnMaterialCard: View {
    let room: String
    let added: (WallMaterial) -> Void

    @State private var item: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let price = MaketPrice.credits(.ownMaterial)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder").font(.title3).foregroundStyle(Theme.assistant)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Свой материал по фото").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("ИИ узнает плитку или краску и её размер").font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(MaketPrice.label(price)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.assistant)
            }
            if let error { Text(error.tr).font(.footnote).foregroundStyle(Theme.danger) }
            PhotosPicker(selection: $item, matching: .images) {
                HStack {
                    if busy { ProgressView().tint(Theme.onAccent) }
                    Text((busy ? "Узнаём материал…" : "Выбрать фото").tr).font(.subheadline.weight(.bold))
                }
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.accentGradient, in: Capsule())
            }
            .disabled(busy)
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task { await recognize(picked) }
        }
    }

    private func recognize(_ picked: PhotosPickerItem) async {
        busy = true
        error = nil
        defer { busy = false; item = nil }
        guard let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            error = "Не удалось открыть фото."
            return
        }
        let id = "own-" + UUID().uuidString
        WallMaterialFiles.save(image, id: id)
        var material = WallMaterial(id: id, kind: .tile, name: "Свой материал".tr, detail: "", packCoverage: 1,
                                    packTitle: "упаковка 1 м²", packPrice: 0, custom: true)
        do {
            let found = try await MaterialRecognizer.identifyItem(image, room: room)
            material.name = found.title
            let tile = String(format: "%.0f×%.0f см", found.tileWidthCM, found.tileHeightCM)
            material.detail = found.kind == "paint" ? "краска".tr : tile
            if found.kind == "paint" { material.kind = .paint; material.packCoverage = 18; material.packTitle = "банка 2,7 л" }
        } catch is AIConsentDeclined {
            material.detail = "без распознавания".tr
        } catch {
            self.error = error.localizedDescription
            material.detail = "без распознавания".tr
        }
        Haptics.success()
        added(material)
    }
}

// MARK: «Примерка»: площадь, запас, упаковки — и в смету и закупку одним шагом

struct WallMaterialApplySheet: View {
    /// «В смету и закупку» прошло — галочка и конфетти поверх листа.
    @State private var celebrate = false
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let material: WallMaterial
    let plan: FloorPlan
    let wall: Int
    @State var zone: WallMaterialArea

    @State private var customArea: Double?
    @State private var priceText = ""
    @State private var areaSheet = false
    @State private var done = false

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
                        Text(String(format: "%lld упак.".tr, packs)).font(.body.weight(.bold)).foregroundStyle(Theme.accent)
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
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                    .background((exists ? Theme.accent.opacity(0.1) : Theme.panelRaised), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text("Цена — ориентир, поправьте под свой магазин. Повторное добавление этой стены заменит прежнее, а не задвоит.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if done {
                    Label("Добавлено в смету и закупку", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(20)
            .padding(.bottom, 80)
        }
        .background { Theme.background.ignoresSafeArea() }
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                MaketButton(title: "В смету и закупку", icon: "cart.badge.plus", fill: true) {
                    WallMaterialApply.run(material, area: area, price: price, plan: plan, wall: wall, store: store)
                    done = true
                    celebrate = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { dismiss() }
                }
                .disabled(packs == 0)
                MaketButton(title: "Отменить", primary: false) { dismiss() }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .overlay { MaketSuccess(isPresented: $celebrate) }
        .presentationDetents([.large])
        .onAppear { if priceText.isEmpty, material.packPrice > 0 { priceText = String(Int(material.packPrice)) } }
        .sheet(isPresented: $areaSheet) {
            MaketNumberSheet(title: "Площадь".tr, hint: "сколько закрыть материалом", initial: area, unit: "м²") { value in
                guard value > 0, value < 500 else { return false }
                customArea = value
                return true
            }
        }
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

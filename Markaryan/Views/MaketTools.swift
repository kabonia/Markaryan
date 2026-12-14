import SwiftUI

// MARK: - «Макет · Ника и поиск»: «Что умеет приложение» по задачам и инструменты (калькулятор плитки по обмеру).
// Логика Ники и поиск — в своём модуле; здесь только экран возможностей и инструменты.

/// Задача человека и функции витрины, которые её решают.
struct MaketCapabilityGroup: Identifiable, Hashable {
    let id: String
    /// Русские ключи.
    let title: String
    let detail: String
    let symbol: String
    let items: [String]

    static let all: [MaketCapabilityGroup] = [
        MaketCapabilityGroup(id: "measure", title: "Измерить квартиру", detail: "скан, рулетка, план по фото", symbol: "viewfinder",
                             items: ["scan", "ar", "photoRoom", "apartment", "photoScan", "house", "houseRooms", "parcel"]),
        MaketCapabilityGroup(id: "design", title: "Придумать дизайн", detail: "по фото, стили, «как станет»", symbol: "sparkles",
                             items: ["design", "roomDesign", "studio", "finish", "live360", "materials", "facade"]),
        MaketCapabilityGroup(id: "count", title: "Посчитать материалы", detail: "плитка, обои, стяжка и ещё 19", symbol: "function",
                             items: ["calculators", "roomMaterials", "count", "docs", "houseEstimate", "fullEstimate", "metal", "market"]),
        MaketCapabilityGroup(id: "repair", title: "Вести ремонт", detail: "график, задачи, приёмка, акты", symbol: "hammer",
                             items: ["project", "acceptance", "lidarAcceptance", "quoteCheck"]),
        MaketCapabilityGroup(id: "pay", title: "Платить и покупать", detail: "платежи, чеки, закупка", symbol: "creditcard",
                             items: ["purchase", "receipt"]),
        MaketCapabilityGroup(id: "show", title: "Показать и отправить", detail: "PDF, ссылка мастеру, прогулка", symbol: "square.and.arrow.up",
                             items: ["walk", "reel", "siri"]),
    ]

    var showcase: [ShowcaseItem] { items.compactMap { id in ShowcaseItem.all.first { $0.id == id } } }
}

struct MaketCapabilitiesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @State private var group: MaketCapabilityGroup?
    @State private var catalog = false
    @State private var support = false
    @State private var tiles = false
    @State private var material = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MaketTopBar(title: "Что умеет приложение".tr, subtitle: Brand.name, trailingSymbol: "magnifyingglass", back: { dismiss() }) {
                    Button { catalog = true } label: { Label("Все функции", systemImage: "square.grid.2x2") }
                    Button { support = true } label: { Label("Поддержка", systemImage: "headphones") }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("Новое").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Text(Date().formatted(.dateTime.month(.wide))).font(.subheadline).foregroundStyle(Theme.muted)
                }
                HStack(spacing: 12) {
                    MaketNewCard(image: "texture-tile-white", title: "Примерка на стене", detail: "материал → упаковки → закупка") { material = true }
                    MaketNewCard(image: "texture-microcement", title: "Калькулятор плитки", detail: "по обмеру · бесплатно") { tiles = true }
                }
                Text("Что хотите сделать?").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                VStack(spacing: 0) {
                    ForEach(MaketCapabilityGroup.all) { item in
                        Button { Haptics.tap(); group = item } label: { row(item) }
                            .buttonStyle(PremiumPressStyle())
                        if item.id != MaketCapabilityGroup.all.last?.id { Divider().overlay(Theme.hairline).padding(.leading, 66) }
                    }
                }
                .padding(.vertical, 4)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
                HStack(spacing: 12) {
                    bottomCard(title: "Спросить Нику", detail: "покажет, где это", orb: true) { VoiceOrbButton.openVoice() }
                    bottomCard(title: "Поддержка", detail: "отвечает человек", orb: false) { support = true }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background { Theme.background.ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .navigationDestination(item: $group) { item in MaketCapabilityGroupView(group: item) }
        .navigationDestination(isPresented: $catalog) { AllFeaturesView() }
        .navigationDestination(isPresented: $support) { SupportView() }
        .navigationDestination(isPresented: $tiles) { MaketTileCalcView() }
        .navigationDestination(isPresented: $material) { MaketMaterialEntry() }
        .modifier(FeatureLauncher(open: $open, watch: $watch))
    }

    private func row(_ item: MaketCapabilityGroup) -> some View {
        HStack(spacing: 14) {
            Image(systemName: item.symbol).font(.headline).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(item.detail.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text("\(item.showcase.count)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func bottomCard(title: String, detail: String, orb: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 10) {
                if orb {
                    VoiceOrb(size: 30, listening: false, level: 0)
                } else {
                    Image(systemName: "headphones").font(.headline).foregroundStyle(Theme.ink)
                        .frame(width: 32, height: 32).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(detail.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

struct MaketNewCard: View {
    let image: String
    /// Русские ключи.
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    if let url = Bundle.main.url(forResource: image, withExtension: "jpg"), let picture = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: picture).resizable().scaledToFill()
                    } else {
                        Theme.panelRaised
                    }
                }
                .frame(height: 84).frame(maxWidth: .infinity).clipped()
                .overlay(alignment: .topLeading) {
                    Text("Новое").font(.caption2.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Theme.accent, in: Capsule()).padding(8)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(detail.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

/// Функции одной задачи: название, зачем, цена — нажатие открывает функцию, ▶ — посмотреть вживую.
struct MaketCapabilityGroupView: View {
    @Environment(\.dismiss) private var dismiss
    let group: MaketCapabilityGroup
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: group.title.tr, subtitle: group.detail.tr, back: { dismiss() }) {
                    Button { VoiceOrbButton.openVoice() } label: { Label("Спросить Нику", systemImage: "sparkles") }
                }
                VStack(spacing: 10) {
                    ForEach(group.showcase) { item in
                        HStack(spacing: 12) {
                            Button { Haptics.tap(); open = item } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                    Text(item.why.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(3).multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button { Haptics.tap(); watch = ShowcaseStart(item: item.id, step: item.step) } label: {
                                Image(systemName: "play.fill").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                                    .frame(width: 36, height: 36).background(Theme.accent.opacity(0.12), in: Circle())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.94))
                            .accessibilityLabel(Text("Посмотреть вживую"))
                        }
                        .padding(14)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background { Theme.background.ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .modifier(FeatureLauncher(open: $open, watch: $watch))
    }
}

/// «Примерка на стене» с экрана возможностей: выбрать комнату и стену, затем материалы.
struct MaketMaterialEntry: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var choice: MaketWallChoice?

    var body: some View {
        let plans = store.floorPlans.sorted { $0.createdAt < $1.createdAt }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: "Примерка на стене".tr, subtitle: "выберите стену".tr, back: { dismiss() }) {
                    Button { dismiss() } label: { Label("Закрыть", systemImage: "xmark") }
                }
                if plans.isEmpty {
                    Text("Сначала измерьте комнату — скан, по размерам или план по фото.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    NavigationLink { MeasureHubView() } label: {
                        Text("Обмер").font(.headline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 50).background(Theme.accentGradient, in: Capsule())
                    }
                }
                ForEach(plans) { plan in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(plan.name.tr).font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(MaketWalls.sides(plan).enumerated()), id: \.offset) { index, side in
                                    Button { choice = MaketWallChoice(planID: plan.id, wall: index) } label: {
                                        Text(MaketWalls.title(index) + " · " + Units.length(side.length))
                                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                            .padding(.horizontal, 12).padding(.vertical, 8)
                                            .background(Theme.panel, in: Capsule())
                                            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                                    }
                                    .buttonStyle(PressScaleStyle(scale: 0.96))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
        }
        .background { Theme.background.ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .navigationDestination(item: $choice) { item in WallMaterialView(planID: item.planID, wall: item.wall) }
    }
}

struct MaketWallChoice: Hashable, Identifiable {
    let planID: UUID
    let wall: Int
    var id: String { planID.uuidString + "-\(wall)" }
}

// MARK: Калькулятор плитки по обмеру

/// Плитка, клей и затирка по площади из обмера: размер плитки, укладка (диагональ +15 %), упаковки и примерная цена.
enum MaketTileMath {
    struct Size: Hashable, Identifiable {
        let width: Double
        let height: Double
        /// Площадь в упаковке, м².
        let pack: Double
        var id: String { "\(Int(width))x\(Int(height))" }
        var title: String { "\(Int(width))×\(Int(height))" }
    }

    static let sizes = [Size(width: 30, height: 30, pack: 1.08), Size(width: 30, height: 60, pack: 1.44), Size(width: 60, height: 60, pack: 1.44)]

    struct Result {
        let area: Double
        let packs: Int
        let glueBags: Int
        let groutKg: Double
        let total: Double
    }

    /// `diagonal` — запас 25 % вместо 10 %. Клей 5 кг/м² (мешок 25 кг), затирка — по размеру плитки (мелкая — больше швов).
    static func result(area: Double, size: Size, diagonal: Bool, tilePrice: Double, gluePrice: Double, groutPrice: Double,
                       groutHave: Bool) -> Result {
        let reserve = diagonal ? 0.25 : 0.10
        let withReserve = area * (1 + reserve)
        let packs = size.pack > 0 ? Int((withReserve / size.pack - 1e-9).rounded(.up)) : 0
        let glue = Int((withReserve * 5 / 25 - 1e-9).rounded(.up))
        let groutPerM2 = 0.012 * (size.width + size.height) / (size.width * size.height) * 100
        let grout = (withReserve * groutPerM2 * 10).rounded() / 10
        let total = Double(packs) * size.pack * tilePrice + Double(glue) * gluePrice + (groutHave ? 0 : (grout / 2).rounded(.up) * groutPrice)
        return Result(area: (withReserve * 10).rounded() / 10, packs: packs, glueBags: glue, groutKg: grout, total: total.rounded())
    }
}

@MainActor struct MaketTileCalcView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum Surface: String, Hashable { case floor, walls }

    @State private var planID: UUID?
    @State private var surface: Surface = .floor
    @State private var size: MaketTileMath.Size = MaketTileMath.sizes[2]
    @State private var custom = false
    @State private var customW = "20"
    @State private var customH = "20"
    @State private var customPack = "1"
    @State private var diagonal = false
    @State private var tilePrice = "1100"
    @State private var picking = false
    @State private var added = false

    private var plans: [FloorPlan] { store.floorPlans.sorted { $0.createdAt < $1.createdAt } }
    private var plan: FloorPlan? { plans.first { $0.id == planID } ?? plans.first }

    private var area: Double {
        guard let plan else { return 0 }
        return surface == .floor ? plan.netFloorArea : plan.netWallArea
    }

    private var currentSize: MaketTileMath.Size {
        guard custom else { return size }
        return MaketTileMath.Size(width: max(1, CalculationEngine.parse(customW) ?? 20), height: max(1, CalculationEngine.parse(customH) ?? 20),
                                  pack: max(0.05, CalculationEngine.parse(customPack) ?? 1))
    }

    private var groutHave: Bool {
        WallMaterialApply.already("Затирка", store: store, except: sourceKey)
    }

    private var sourceKey: String { "calc-tiles-" + (plan?.id.uuidString ?? "none") + "-" + surface.rawValue }

    var body: some View {
        let result = MaketTileMath.result(area: area, size: currentSize, diagonal: diagonal, tilePrice: CalculationEngine.parse(tilePrice) ?? 0,
                                          gluePrice: 450, groutPrice: 380, groutHave: groutHave)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: "Калькулятор плитки".tr, subtitle: store.projectDisplayName, back: { dismiss() }) {
                    Button { picking = true } label: { Label("Сменить комнату", systemImage: "arrow.triangle.2.circlepath") }
                    Button { surface = surface == .floor ? .walls : .floor } label: {
                        Label((surface == .floor ? "Считать стены" : "Считать пол").tr, systemImage: "square.3.layers.3d")
                    }
                }
                if let plan {
                    HStack(spacing: 10) {
                        Image(systemName: "viewfinder").foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(plan.name.tr + " · " + (surface == .floor ? "пол".tr : "стены".tr) + " " + Units.area(area, digits: 1))
                                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                            Text("из обмера".tr + " · " + MaketMeasureLog.method(plan).accuracy.tr).font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Сменить") { picking = true }.font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                    }
                    .padding(14)
                    .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    Text("Сначала измерьте комнату — тогда площадь подставится сама.").font(.subheadline).foregroundStyle(Theme.muted)
                    NavigationLink { MeasureHubView() } label: {
                        Text("Обмер").font(.headline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 50).background(Theme.accentGradient, in: Capsule())
                    }
                }
                Text("Размер плитки").font(.subheadline).foregroundStyle(Theme.muted)
                HStack(spacing: 4) {
                    ForEach(MaketTileMath.sizes) { item in
                        segment(item.title, on: !custom && size == item) { custom = false; size = item }
                    }
                    segment("Свой", on: custom) { custom = true }
                }
                .padding(4)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                if custom {
                    HStack(spacing: 8) {
                        field("Ширина, см", $customW)
                        field("Длина, см", $customH)
                        field("В упаковке, м²", $customPack)
                    }
                }
                Text("Укладка").font(.subheadline).foregroundStyle(Theme.muted)
                HStack(spacing: 4) {
                    segment("Прямая", on: !diagonal) { diagonal = false }
                    segment("Диагональ +15 %", on: diagonal) { diagonal = true }
                }
                .padding(4)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(spacing: 0) {
                    line(String(format: "Площадь с запасом %lld %%".tr, diagonal ? 25 : 10), nil, Units.area(result.area, digits: 1))
                    Divider().overlay(Theme.hairline)
                    line("Плитка", String(format: "упаковка %@ м²".tr, CalculationEngine.format(currentSize.pack)), String(format: "%lld упак.".tr, result.packs))
                    Divider().overlay(Theme.hairline)
                    line("Клей", "мешок 25 кг", String(format: "%lld меш.".tr, result.glueBags))
                    Divider().overlay(Theme.hairline)
                    if groutHave {
                        line("Затирка", "уже есть в закупке", "хватит", accent: true)
                    } else {
                        line("Затирка", nil, String(format: "%@ кг".tr, CalculationEngine.format(result.groutKg)))
                    }
                    Divider().overlay(Theme.hairline)
                    HStack {
                        Text("Цена плитки за м², ₽").foregroundStyle(Theme.ink)
                        Spacer()
                        TextField("0", text: $tilePrice).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            .font(.body.weight(.semibold).monospacedDigit()).frame(maxWidth: 100)
                    }
                    .padding(.vertical, 12)
                    Divider().overlay(Theme.hairline)
                    line("Примерно", nil, CalculationEngine.money(result.total), accent: true)
                }
                .padding(.horizontal, 14)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
                Text("Цены — ориентир, поправьте под свой магазин. Калькулятор бесплатный.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if added {
                    Label("Добавлено в закупку", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .background { Theme.background.ignoresSafeArea() }
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                MaketButton(title: "В закупку", icon: "cart.badge.plus", fill: true) { addToShopping(result) }
                    .disabled(result.packs == 0)
                MaketButton(title: "Сохранить", primary: false) { addToShopping(result); dismiss() }
                    .disabled(result.packs == 0)
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .confirmationDialog("Комната", isPresented: $picking, titleVisibility: .visible) {
            ForEach(plans) { item in
                Button(item.name.tr + " · " + Units.area(item.area, digits: 1)) { planID = item.id }
            }
        }
    }

    private func segment(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background { if on { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.panel).shadow(color: Theme.cardShadow, radius: 4, x: 0, y: 2) } }
        }
        .buttonStyle(.plain)
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.tr).font(.caption2).foregroundStyle(Theme.muted)
            TextField("0", text: text).keyboardType(.decimalPad).font(.headline.monospacedDigit())
                .padding(10).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func line(_ title: String, _ detail: String?, _ value: String, accent: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).foregroundStyle(Theme.ink)
                if let detail { Text(detail.tr).font(.caption).foregroundStyle(Theme.muted) }
            }
            Spacer()
            Text(value.tr).font(.body.weight(.bold)).monospacedDigit().foregroundStyle(accent ? Theme.accent : Theme.ink)
        }
        .padding(.vertical, 12)
    }

    private func addToShopping(_ result: MaketTileMath.Result) {
        guard let plan else { return }
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let io = ShoppingListStore()
        var list = io.load(projectKey) ?? ShoppingList(projectKey: projectKey, title: store.projectDisplayName, reservePercent: 0)
        let size = currentSize
        let price = CalculationEngine.parse(tilePrice) ?? 0
        var lines = [ShoppingSourceLine(name: String(format: "Плитка %@ см".tr, size.title), quantity: result.area, unit: "м²", packs: result.packs,
                                        pack: String(format: "упаковка %@ м²".tr, CalculationEngine.format(size.pack)),
                                        unitPrice: price > 0 ? price : nil, reserveIncluded: true),
                     ShoppingSourceLine(name: "Плиточный клей".tr, quantity: Double(result.glueBags * 25), unit: "кг", packs: result.glueBags,
                                        pack: "мешок 25 кг".tr, reserveIncluded: true)]
        if !groutHave {
            lines.append(ShoppingSourceLine(name: "Затирка".tr, quantity: result.groutKg, unit: "кг", reserveIncluded: true))
        }
        let title = plan.name.tr + " · " + (surface == .floor ? "пол".tr : "стены".tr)
        list.merge(lines, from: ShoppingImportSource(key: sourceKey, title: title))
        try? io.save(list)
        store.track("tile_calc_to_shopping")
        Haptics.success()
        added = true
    }
}

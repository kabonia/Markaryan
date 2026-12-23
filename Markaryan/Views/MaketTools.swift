import SwiftUI

// MARK: - «Макет · Ника и поиск»: «Что умеет приложение» по задачам и инструменты (калькулятор плитки по обмеру).
// Логика Ники и поиск — в своём модуле; здесь только экран возможностей и инструменты.

/// «Примерка на стене» с экрана возможностей: выбрать комнату и стену, затем материалы.
struct MaketMaterialEntry: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    /// Вкладкой «На моей стене» внутри «Примерить отделку»: своей шапки нет.
    var embedded = false
    @State private var choice: MaketWallChoice?

    var body: some View {
        let plans = store.floorPlans.sorted { $0.createdAt < $1.createdAt }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if embedded {
                    if !plans.isEmpty { Text("Выберите стену — покажем на ней плитку, обои или краску.").captionStyle() }
                } else {
                    MaketTopBar(title: "Примерка на стене".tr, subtitle: "выберите стену".tr, back: { dismiss() }) {
                        Button { dismiss() } label: { Label("Закрыть", systemImage: "xmark") }
                    }
                }
                if plans.isEmpty {
                    MaketEmptyState(clip: "scan", title: "Сначала нужна комната", text: "Снимите её камерой, введите размеры или возьмите план по фото.",
                                    button: "Добавить комнату", icon: "plus") { open(.addRoom) }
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
                                            .glassPanel(in: MaketPlate(), chip: true)
                                            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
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
        .background { MeshBackground() }
        .toolbar(embedded ? .automatic : .hidden, for: .navigationBar)
        .hidesFloatingTabBar(!embedded)
        .navigationTitle("Примерить отделку")
        .navigationBarTitleDisplayMode(.inline)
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
        return MaketTileMath.Size(width: min(1000, max(1, CalculationEngine.parse(customW) ?? 20)), height: min(1000, max(1, CalculationEngine.parse(customH) ?? 20)),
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
                            Text("из обмера".tr + " · " + MaketMeasureLog.method(plan).accuracy.tr).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Сменить") { picking = true }.font(.subheadline.weight(.bold)).buttonStyle(.quiet)
                    }
                    .padding(14)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    Text("Сначала измерьте комнату — тогда площадь подставится сама.").font(.subheadline).foregroundStyle(Theme.muted)
                    NavigationLink { MeasureHubView() } label: {
                        Text("Обмер").font(.headline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 50).background(Theme.accentGradient, in: MaketPlate())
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
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
                Text("Цены — ориентир, поправьте под свой магазин. Калькулятор бесплатный.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                if added {
                    Label("Добавлено в закупку", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 10) {
                MaketButtonRow {
                    MaketButton(title: "В закупку", icon: "cart.badge.plus", fill: true) { addToShopping(result) }
                        .disabled(result.packs == 0)
                    MaketButton(title: "Сохранить", primary: false) { addToShopping(result); dismiss() }
                        .disabled(result.packs == 0)
                }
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
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Theme.onAccent : Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background { if on { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.fill) } }
        }
        .buttonStyle(.plain)
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
            TextField("0", text: text).keyboardType(.decimalPad).font(.headline.monospacedDigit())
                .padding(10).glassPanel(in: RoundedRectangle(cornerRadius: 12, style: .continuous), chip: true)
        }
    }

    private func line(_ title: String, _ detail: String?, _ value: String, accent: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).foregroundStyle(Theme.ink)
                if let detail { Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted) }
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

import SwiftUI

// MARK: - «Макет · Ника и поиск»: «Что умеет приложение» по задачам и инструменты (калькулятор плитки по обмеру).
// Логика Ники и поиск — в своём модуле; здесь только экран возможностей и инструменты.

/// Задача человека («Что хотите сделать?»): касание строки сразу открывает свой раздел.
struct MaketCapabilityGroup: Identifiable, Hashable {
    /// Куда ведёт строка.
    enum Target: Hashable { case measure, design, calculators, works, money, export }

    let id: String
    /// Русские ключи; `detail` у калькуляторов — формат с числом «ещё N».
    let title: String
    let detail: String
    let symbol: String
    let target: Target

    static let all: [MaketCapabilityGroup] = [
        MaketCapabilityGroup(id: "measure", title: "Измерить квартиру", detail: "скан, рулетка, план по фото", symbol: "viewfinder", target: .measure),
        MaketCapabilityGroup(id: "design", title: "Придумать дизайн", detail: "по фото, стили, «как станет»", symbol: "sparkles", target: .design),
        MaketCapabilityGroup(id: "count", title: "Посчитать материалы", detail: "плитка, обои, стяжка и ещё %lld", symbol: "plusminus", target: .calculators),
        MaketCapabilityGroup(id: "repair", title: "Вести ремонт", detail: "график, задачи, приёмка, акты", symbol: "pencil", target: .works),
        MaketCapabilityGroup(id: "pay", title: "Платить и покупать", detail: "платежи, чеки, закупка", symbol: "banknote", target: .money),
        MaketCapabilityGroup(id: "show", title: "Показать и отправить", detail: "PDF, ссылка мастеру, прогулка", symbol: "square.and.arrow.up", target: .export),
    ]
}

/// «Что умеет приложение» по макету: «Новое» (две карточки), «Что хотите сделать?» (шесть строк — касание сразу
/// открывает раздел; у каждой — цена чипом и «Открыть»), «Спросить Нику» и «Поддержка». Справа в шапке — «Поиск». «Все функции» (список
/// с «Посмотреть вживую») и калькулятор плитки по обмеру — в «Ещё» внизу. Плавающего шара Ники здесь нет.
struct MaketCapabilitiesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Своё имя помощника и голос — для «Спросить Нику» / «Спросить Макса».
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"
    @State private var open: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @State private var search = false
    @State private var measure = false
    @State private var export = false
    @State private var catalog = false
    @State private var support = false
    @State private var tiles = false
    @State private var material = false
    /// Цены разделов («план по фото 7 кр.») — обновляются, когда приходит прайс.
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground() }
        // Плавающего шара Ники здесь нет, как в макете: свой шар — в «Спросить Нику». Метка встроенного шара прячет
        // плавающий, но не лист Ники; `.hidesAssistantOrb()` спрятал бы и лист — «Спросить Нику» ничего бы не открыл.
        .background { AssistantOrbProbe().accessibilityHidden(true) }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .navigationDestination(isPresented: $search) { AppSearchView() }
        .navigationDestination(isPresented: $measure) { MeasureHubView() }
        .navigationDestination(isPresented: $catalog) { AllFeaturesView() }
        .navigationDestination(isPresented: $support) { SupportView() }
        .navigationDestination(isPresented: $tiles) { MaketTileCalcView() }
        .navigationDestination(isPresented: $material) { MaketMaterialEntry() }
        .sheet(isPresented: $export) { ExportSendSheet(planID: nil) }
        .modifier(FeatureLauncher(open: $open, watch: $watch))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            sectionTitle("Новое", trailing: Date().formatted(.dateTime.month(.wide)))
                .padding(.top, 12)
            newCards
            sectionTitle("Что хотите сделать?")
                .padding(.top, 16)
            tasksCard
            helpCards
                .padding(.top, 12)
            sectionTitle("Ещё")
                .padding(.top, 16)
            moreCard
        }
    }

    // MARK: Шапка

    private var header: some View {
        // Круг справа с подписью «Поиск» сразу открывает поиск по приложению, без меню.
        MaketTopBar(title: "Что умеет приложение".tr, subtitle: Brand.name, trailingSymbol: "magnifyingglass", trailingCaption: "Поиск",
                    trailingAction: { search = true }, back: { dismiss() }) {
            Button { search = true } label: { Label("Поиск", systemImage: "magnifyingglass") }
        }
    }

    /// Заголовок раздела — как у `SectionHeader`: 22, самый жирный; справа подпись 15.
    private func sectionTitle(_ title: LocalizedStringKey, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .padding(.horizontal, 2).padding(.bottom, 8)
    }

    // MARK: Новое

    private var newCards: some View {
        HStack(alignment: .top, spacing: 8) {
            MaketNewCard(title: "Примерка на стене", detail: "материал → упаковки → закупка", action: { material = true }) {
                MaketNewCardPhoto(file: "demo-apt-2.jpg")
            }
            // Сравнения цен со сроком доставки в приложении нет: ближе всего «Закупка» — у каждой позиции «Где купить»
            // (поиск на сайтах сетей и маркетплейсов) и «Магазины рядом». Подпись поэтому честная: «где купить».
            MaketNewCard(title: "Сравнить магазины", detail: "где купить · бесплатно", action: { openFeature("purchase") }) {
                MaketNewCardObject(asset: "i3d_cart", symbol: "cart")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Что хотите сделать?

    private var tasksCard: some View {
        VStack(spacing: 0) {
            ForEach(MaketCapabilityGroup.all) { item in
                if item.id != MaketCapabilityGroup.all.first?.id {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                }
                Button { Haptics.tap(); go(item.target) } label: {
                    MaketCapabilityRow(symbol: item.symbol, title: item.title.tr, subtitle: subtitle(item), count: nil,
                                       price: price(item.target))
                }
                .buttonStyle(PremiumPressStyle())
            }
        }
        .padding(.horizontal, 14)
        .modifier(MaketHelpSurface(radius: 22))
    }

    /// Подпись строки (уже переведена): у калькуляторов «и ещё N» — по настоящему числу калькуляторов.
    private func subtitle(_ item: MaketCapabilityGroup) -> String {
        guard item.target == .calculators else { return item.detail.tr }
        return String(format: item.detail.tr, max(count(.calculators) - 3, 0))
    }

    /// Сколько всего в разделе — по настоящим спискам приложения (в макете 4 · 5 · 22 · 6 · 5 · 4).
    private func count(_ target: MaketCapabilityGroup.Target) -> Int {
        switch target {
        // способы обмера: скан, по размерам (рулетка), план по фото, по эскизу
        case .measure: return [MaketMeasureMethod.scan, .manual, .photo, .sketch].count
        // по фото, по скану, 3D‑студия, примерка отделки («как станет»), фасад
        case .design: return ShowcaseItem.all.filter { Self.designTools.contains($0.id) }.count
        // все калькуляторы «Сметы»
        case .calculators: return CalculationKind.allCases.count
        // «Работы → Все разделы»: график, отчёты мастера, замечания, приёмка и акты, задачи, команда
        case .works: return [WorksRoute.schedule, .reports, .remarks, .acceptance, .tasks, .team].count
        // «Деньги»: смета, траты, закупка, платежи — и чеки
        case .money: return MoneyHubSection.allCases.count + 1
        // «Экспорт и отправка»: смета, таблица, чертежи, DXF, 3D‑модель, акт
        case .export: return ExportSendSheet.Format.allCases.count
        }
    }

    /// Цена раздела до нажатия, теми же чипами, что в «Все функции»: бесплатное — «бесплатно», платное — кредиты из прайса
    /// сервера (`MaketPrice`, `FeatureCatalog`). nil — цена ещё не пришла; строка тогда без чипа.
    private func price(_ target: MaketCapabilityGroup.Target) -> CatalogPriceLabel? {
        let free: CatalogPriceLabel? = FeatureCatalog.label(.free, billing: billing)
        switch target {
        case .measure:
            // Скан и рулетка — бесплатно, платный только план по фото: чип короткий, чтобы влезал рядом с «Открыть».
            guard let credits = MaketPrice.credits(.planPhoto), credits > 0 else { return free }
            let text: String = String(format: "план по фото — %@".tr, CreditsText.count(credits))
            return CatalogPriceLabel(text: text, spoken: text, style: .credits)
        case .design:
            guard let credits = MaketPrice.credits(.photoDesign), credits > 0 else { return free }
            let text: String = String(format: "от %@".tr, CreditsText.count(credits))
            return CatalogPriceLabel(text: text, spoken: text, style: .credits)
        case .works, .money:
            // Сами разделы бесплатны; кредиты — только за разбор фото (проверка работ, чеки): «4 кредита за фото».
            guard let photo = FeatureCatalog.label(.kinds(["vision"]), billing: billing), photo.style == .credits else { return free }
            let text: String = String(format: "%@ за фото".tr, photo.text)
            return CatalogPriceLabel(text: text, spoken: text, style: .credits)
        case .calculators, .export:
            return free
        }
    }

    private static let designTools: Set<String> = ["design", "roomDesign", "studio", "finish", "facade"]

    /// Касание строки — сразу в раздел.
    private func go(_ target: MaketCapabilityGroup.Target) {
        switch target {
        case .measure: measure = true
        case .design: openFeature("design")
        case .calculators: openFeature("calculators")
        case .works: AppNavigator.shared.open(.tab(.works))
        case .money: AppNavigator.shared.open(.tab(.money))
        case .export: export = true
        }
    }

    /// Функция витрины — тем же пультом, что на главной и в «Все функции» (FeatureLauncher).
    private func openFeature(_ id: String) {
        open = ShowcaseItem.all.first { $0.id == id }
    }

    // MARK: Помощь

    private var helpCards: some View {
        HStack(spacing: 8) {
            MaketHelpCard(title: askTitle, detail: "покажет, где это".tr, action: { VoiceAssistantModel.shared.openSheet() }) {
                VoiceOrb(size: 28)
            }
            MaketHelpCard(title: "Поддержка".tr, detail: "отвечает человек".tr, action: { Haptics.tap(); support = true }) {
                Image(systemName: "headphones").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.ink)
                    .frame(width: 30, height: 30)
                    .background(NikaInk.panel2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// «Спросить Нику» / «Спросить Макса»; своё имя помощника не склоняем — «Спросить помощника».
    private var askTitle: String {
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return "Спросить Нику".tr
        case .max: return "Спросить Макса".tr
        case .custom: return "Спросить помощника".tr
        }
    }

    // MARK: Ещё — чтобы ничего не пропало

    private var moreCard: some View {
        VStack(spacing: 0) {
            Button { Haptics.tap(); catalog = true } label: {
                MaketCapabilityRow(symbol: "square.grid.2x2", title: "Все функции".tr, subtitle: "по шагам · смотреть вживую".tr,
                                   count: ShowcaseItem.all.count)
            }
            .buttonStyle(PremiumPressStyle())
            Rectangle().fill(Theme.hairline).frame(height: 1)
            Button { Haptics.tap(); tiles = true } label: {
                MaketCapabilityRow(symbol: "square.grid.3x3", title: "Калькулятор плитки".tr, subtitle: "по обмеру".tr, count: nil,
                                   price: FeatureCatalog.label(.free, billing: billing))
            }
            .buttonStyle(PremiumPressStyle())
        }
        .padding(.horizontal, 14)
        .modifier(MaketHelpSurface(radius: 22))
    }
}

/// Карточка макета: панель, линия `--line` и тень `--sh-1` (0 1 2 и 0 6 16); содержимое обрезано по скруглению.
private struct MaketHelpSurface: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .background(Theme.panel)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
            .background {
                shape.fill(Theme.panel)
                    .shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
                    .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 6)
            }
    }
}

/// Карточка помощи внизу: значок, название 14/650 и подпись 11.5/500.
private struct MaketHelpCard<Icon: View>: View {
    /// Уже переведены.
    let title: String
    let detail: String
    let action: () -> Void
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                icon()
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(NikaInk.font(14, NikaInk.w650)).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(detail).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .modifier(MaketHelpSurface(radius: 18))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

/// Строка «Что хотите сделать?»: плитка 42 со значком, название 15.5/650, что внутри — одной строкой 12.5/500,
/// под ней цена чипом (как в «Все функции»); справа — подписанная кнопка «Открыть» (касание всей строки делает то же).
private struct MaketCapabilityRow: View {
    let symbol: String
    /// Уже переведены.
    let title: String
    let subtitle: String
    let count: Int?
    var price: CatalogPriceLabel? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(NikaInk.accentInk)
                .frame(width: 42, height: 42)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).font(NikaInk.font(15.5, NikaInk.w650)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if let count {
                        Text(verbatim: String(count)).font(NikaInk.font(13, NikaInk.w650)).monospacedDigit()
                            .foregroundStyle(Theme.muted)
                    }
                }
                Text(subtitle).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    .minimumScaleFactor(0.85)
                if let price {
                    CatalogPriceChip(label: price)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            openLabel
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    /// «Открыть →» капсулой: видно, что строка — кнопка и куда она ведёт.
    private var openLabel: some View {
        HStack(spacing: 3) {
            Text("Открыть")
            Image(systemName: "arrow.right").font(.caption2.weight(.bold))
        }
        .font(.footnote.weight(.bold))
        .foregroundStyle(Theme.onAccent)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(Theme.accentGradient, in: MaketPlate())
        .accessibilityHidden(true)
    }
}

/// Карточка «Новое»: картинка 84 с зелёной меткой «Новое», под ней название 14/650 и подпись 12/500.
private struct MaketNewCard<Picture: View>: View {
    /// Русские ключи.
    let title: String
    let detail: String
    let action: () -> Void
    @ViewBuilder var picture: () -> Picture

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(maxWidth: .infinity).frame(height: 84)
                    .overlay { picture() }
                    .clipped()
                    .overlay(alignment: .topLeading) { badge }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(NikaInk.font(14, NikaInk.w650)).foregroundStyle(Theme.ink)
                    Text(detail.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                }
                .lineSpacing(1.5)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .modifier(MaketHelpSurface(radius: 20))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    private var badge: some View {
        Text("Новое").font(NikaInk.font(10.5, NikaInk.w750)).foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 7).frame(height: 20)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(8)
    }
}

/// Картинка карточки из самого приложения (рендер кухни «Дома в соснах»), уменьшенная и закэшированная.
private struct MaketNewCardPhoto: View {
    let file: String

    var body: some View {
        if let image = ShowcaseMedia.cachedImage(file, maxPixel: 700) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Theme.panelRaised
        }
    }
}

/// Объёмная картинка набора Icon3D на светлом гипсе — как 3D‑тележка «Закупки» в макете.
private struct MaketNewCardObject: View {
    let asset: String
    let symbol: String

    var body: some View {
        ZStack {
            Theme.gypsum
            if UIImage(named: asset) != nil {
                Image(asset).resizable().interpolation(.high).scaledToFit()
                    .padding(.vertical, 6)
                    .shadow(color: Theme.Model.shadow, radius: 3, x: 0, y: 3)
            } else {
                Image(systemName: symbol).font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.ink)
            }
        }
    }
}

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

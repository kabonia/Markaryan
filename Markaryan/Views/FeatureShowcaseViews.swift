import SwiftUI
import UIKit

// MARK: - «Что умеет приложение»: каталог функций — экран «Все функции» и пустой поиск.
// Сверху — «Лучшее»: настоящие результаты пяти функций (картинки из приложения). Ниже — все функции по шагам проекта
// и «Инструменты». У каждой функции один дом (шаг или «Инструменты») и цена: «N кр.» или «бесплатно».
// Функцию открывает тот же пульт, что и раньше (`FeatureLauncher`); «Пример» — посмотреть её вживую в витрине.

/// Где функция живёт в каталоге: шаг проекта или «Инструменты». У каждой функции — ровно один дом.
enum CatalogHome: Hashable, Identifiable {
    case stage(ShowcaseStep)
    case tools

    var id: String {
        switch self {
        case .stage(let step): return step.rawValue
        case .tools: return "tools"
        }
    }

    /// По порядку: Обмер → Дизайн → Смета → Проект → Инструменты.
    static var all: [CatalogHome] { ShowcaseStep.allCases.map { CatalogHome.stage($0) } + [CatalogHome.tools] }

    /// Заголовок раздела (уже переведён): «Шаг 1 · Обмер» или «Инструменты».
    var heading: String {
        switch self {
        case .stage(let step): return String(format: "Шаг %lld · %@".tr, step.number, step.title.tr)
        case .tools: return "Инструменты".tr
        }
    }

    /// Подпись под заголовком (уже переведена).
    var lead: String {
        switch self {
        case .stage(let step): return step.lead.tr
        case .tools: return "Пригодятся на любом шаге".tr
        }
    }
}

/// Сколько стоит функция — для метки в каталоге.
enum CatalogPrice: Hashable {
    /// Ничего не тратит: считается на iPhone или по ценам города.
    case free
    /// Платная задача сервера (`BillingCenter.credits(for:)`); несколько — сумма (проверка сметы: разбор фото и цены).
    case kinds([String])
    /// Кадры рендера (`GeometryLockedRender`): 1 — визуализация, 6 — одна точка 360°.
    case frames(Int)
    /// Цена зависит от задачи — её покажет кнопка внутри функции; в каталоге метки нет.
    case unknown
}

/// Готовая метка цены: текст на чипе, текст для VoiceOver и вид чипа.
struct CatalogPriceLabel: Equatable {
    enum Style: Equatable { case free, credits, pack }
    let text: String
    let spoken: String
    let style: Style
}

/// Каталог функций: дом каждой функции, порядок разделов, цены и строка «N функций».
enum FeatureCatalog {
    /// Инструменты на любой шаг: в каталоге они живут не в шаге проекта, а в «Инструментах»
    /// (в ленте шага витрины — как раньше, по `ShowcaseItem.step`).
    static let toolIDs = ["calculators", "ar", "count", "photoScan", "helper", "siri"]

    /// Дом функции в каталоге.
    static func home(of item: ShowcaseItem) -> CatalogHome {
        toolIDs.contains(item.id) ? .tools : .stage(item.step)
    }

    /// Функции раздела по порядку: шаг — без инструментов, «Инструменты» — в порядке `toolIDs`.
    static func items(in home: CatalogHome) -> [ShowcaseItem] {
        switch home {
        case .stage(let step): return step.items.filter { !toolIDs.contains($0.id) }
        case .tools: return toolIDs.compactMap { id in ShowcaseItem.all.first { $0.id == id } }
        }
    }

    /// Цена функции витрины по её id. Платное — тот же вид задачи, что и у кнопки внутри функции (`PaidNote`).
    static func price(of id: String) -> CatalogPrice {
        switch id {
        case "scan", "ar", "photoScan", "parcel", "apartment", "houseRooms", "studio", "reel", "finish",
             "houseEstimate", "fullEstimate", "metal", "calculators", "roomMaterials", "purchase",
             "project", "lidarAcceptance", "siri", "engineering":
            return .free
        case "photoRoom", "materials", "count", "receipt", "acceptance": return .kinds(["vision"])
        case "house": return .kinds(["houseScan"])
        case "design", "facade": return .kinds(["imageEdit"])
        case "roomDesign": return .kinds(["json"])
        case "docs": return .kinds(["smeta"])
        case "market": return .kinds(["priceEstimate25"])
        case "quoteCheck": return .kinds(["vision", "priceEstimate25"])
        case "live360": return .frames(6)
        // «walk» — по числу кадров своей прогулки, «helper» — бесплатные вопросы в день: цену покажет сама функция.
        default: return .unknown
        }
    }

    /// Метка цены: «4 кр.», «≈ 4 кр.», «от 12 кр.», «Из пакета» или «бесплатно»; nil — цена ещё не пришла с сервера
    /// или зависит от задачи (тогда метки нет). Оплата выключена — всё «бесплатно», как в «Тарифах».
    @MainActor static func label(_ price: CatalogPrice, billing: BillingCenter) -> CatalogPriceLabel? {
        switch price {
        case .unknown:
            return nil
        case .free:
            return freeLabel
        case .frames(let frames):
            let top = GeometryLockedRender.credits(frames: frames) ?? (frames == 1 ? billing.credits(for: "imageEdit") : nil)
            switch StudioRenderPricing.price(frames: frames, credits: top) {
            case .loading: return nil
            case .free: return freeLabel
            case .pack: return packLabel
            case .credits(let credits):
                let approx = GeometryLockedRender.approxCredits(frames: frames)
                return creditsLabel(approx ?? credits, approx: approx != nil, from: frames > 1)
            }
        case .kinds(let kinds):
            guard let me = billing.me else { return StudioRenderPricing.billingUnavailable ? freeLabel : nil }
            guard me.enabled else { return freeLabel }
            if kinds.contains(where: { (me.packs?[BillingView.packKey($0)] ?? 0) > 0 }) { return packLabel }
            let known = kinds.compactMap { billing.credits(for: $0) }
            guard !known.isEmpty else { return nil }
            // Цены рынка — за лист до 25 позиций, смета по документам — по числу позиций: «от N».
            let from = kinds.contains("priceEstimate25") || (kinds.contains("smeta") && billing.smetaByContent)
            let approx = !from && kinds.contains { billing.isEstimate($0) }
            return creditsLabel(known.reduce(0, +), approx: approx, from: from)
        }
    }

    private static func creditsLabel(_ credits: Int, approx: Bool, from: Bool) -> CatalogPriceLabel {
        if from {
            let text = String(format: "от %lld кр.".tr, credits)
            return CatalogPriceLabel(text: text, spoken: text, style: .credits)
        }
        let exact = String(format: "%lld кр.".tr, credits)
        return CatalogPriceLabel(text: approx ? "≈ " + exact : exact,
                                 spoken: approx ? "≈ " + CreditsText.count(credits) : CreditsText.count(credits),
                                 style: .credits)
    }

    private static var freeLabel: CatalogPriceLabel {
        CatalogPriceLabel(text: "бесплатно".tr, spoken: "бесплатно".tr, style: .free)
    }

    private static var packLabel: CatalogPriceLabel {
        CatalogPriceLabel(text: "Из пакета".tr, spoken: "Из пакета".tr, style: .pack)
    }

    /// «33 функции — по шагам проекта. …»: русские формы по числу (1 функция, 3 функции, 25 функций);
    /// на других языках — строка из каталога переводов.
    static func countLine(_ count: Int) -> String {
        if AppLanguage.isRussian {
            return String(format: ShoppingText.plural(count,
                                                      "%lld функция — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую.",
                                                      "%lld функции — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую.",
                                                      "%lld функций — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую."), count)
        }
        return String(format: "%lld функций — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую.".tr, count)
    }
}

// MARK: - Каталог целиком

/// «Что умеет приложение» (без прокрутки и навигации): заголовок и счётчик, «Лучшее», функции по шагам проекта
/// и «Инструменты». Один и тот же на «Все функции» и в пустом поиске.
/// `only` — функции одного шага, как в его ленте витрины (без «Лучшего» и без «Инструментов»).
/// Нажатие и «Пример» решает экран: `onOpen` — открыть функцию, `onWatch` — посмотреть вживую.
struct FeatureCatalogContent: View {
    var only: ShowcaseStep? = nil
    let onOpen: (ShowcaseItem) -> Void
    let onWatch: (ShowcaseItem) -> Void

    private var homes: [CatalogHome] { only.map { [CatalogHome.stage($0)] } ?? CatalogHome.all }
    private var count: Int { only?.items.count ?? ShowcaseItem.all.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            header
            if only == nil { CatalogBestCarousel(onOpen: onOpen) }
            ForEach(homes) { home in
                VStack(alignment: .leading, spacing: 10) {
                    CatalogHomeHeader(home: home)
                    ForEach(items(home)) { item in
                        CatalogFeatureRow(item: item, onOpen: { onOpen(item) }, onWatch: { onWatch(item) })
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if only == nil {
                Text("Что умеет приложение").sectionTitleStyle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(FeatureCatalog.countLine(count)).font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Функции раздела: в ленте шага — все функции шага (как в витрине), в каталоге — по дому функции.
    private func items(_ home: CatalogHome) -> [ShowcaseItem] {
        if let only { return only.items }
        return FeatureCatalog.items(in: home)
    }
}

// MARK: - Раздел и строка функции

/// Заголовок раздела каталога: номер шага (или значок «Инструментов»), название и подпись.
struct CatalogHomeHeader: View {
    let home: CatalogHome

    var body: some View {
        HStack(spacing: 10) {
            mark
            VStack(alignment: .leading, spacing: 1) {
                Text(home.heading).font(.headline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(home.lead).font(.caption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var mark: some View {
        switch home {
        case .stage(let step):
            Text(verbatim: String(step.number)).font(.subheadline.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .frame(minWidth: 34, minHeight: 34)
                .background(step.palette.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
        case .tools:
            GradientIconTile("hammer.fill", palette: .slate, size: 34)
        }
    }
}

/// Функция в каталоге: объёмный значок, название (с меткой «НОВОЕ», «ХИТ»…), что даёт — в одну‑две строки;
/// справа — цена и подписанная кнопка «Пример» (посмотреть вживую). Нажатие на строку открывает функцию.
/// Шрифт крупнее обычного — цена и «Пример» уходят под описание: текст не сжимается в узкую колонку и не рвётся посреди слова.
struct CatalogFeatureRow: View {
    let item: ShowcaseItem
    let onOpen: () -> Void
    let onWatch: () -> Void
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let price = FeatureCatalog.label(FeatureCatalog.price(of: item.id), billing: billing)
        let stacked = typeSize > .large
        let row = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        let side = stacked ? AnyLayout(HStackLayout(alignment: .center, spacing: 10)) : AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
        row {
            Button(action: onOpen) {
                HStack(alignment: .center, spacing: 12) {
                    GradientIconTile(item.symbol, palette: item.palette, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            // Одно длинное слово («Металлоконструкции») — в строку с уменьшением, а не с переносом посреди слова.
                            Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                .lineLimit(item.name.tr.contains(" ") ? 2 : 1).minimumScaleFactor(0.8)
                                .fixedSize(horizontal: false, vertical: true)
                            if let badge { TileBadge(badge) }
                        }
                        Text(item.title.tr).font(.footnote).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TiltPressStyle(scale: 0.98, maxTilt: 3))
            .accessibilityValue(price?.spoken ?? "")
            side {
                if stacked { Spacer(minLength: 0) }
                if let price {
                    CatalogPriceChip(label: price).accessibilityHidden(true)
                } else {
                    // Цена зависит от задачи — функция покажет её сама, до запуска.
                    Text("цена — перед запуском").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                // Подписанная кнопка вместо безымянного ▶: «Пример» — посмотреть функцию вживую.
                Button(action: onWatch) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill").font(.caption2.weight(.bold)).accessibilityHidden(true)
                        Text("Пример")
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accentDeep)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .background(Theme.accentTint, in: Capsule())
                    .contentShape(Capsule())
                    .tapArea(3, .vertical)
                }
                .buttonStyle(PremiumPressStyle())
                .accessibilityLabel(String(format: "Посмотреть вживую: %@".tr, item.name.tr))
            }
        }
        .padding(12)
        .panelCard(Theme.Radius.card)
    }

    /// Метка у названия; «бесплатно» уже на ценнике — не повторяем.
    private var badge: String? {
        guard let tag = item.tag, tag != "бесплатно" else { return nil }
        return tag.tr.uppercased()
    }
}

/// Цена функции чипом: «4 кр.» (с монетой — на карточках «Лучшее»), «бесплатно» — с зелёным подарком, «Из пакета».
/// Текст — цветом чернил, чтобы читался в обеих темах; цвет несут значок и подложка.
struct CatalogPriceChip: View {
    let label: CatalogPriceLabel
    var coin = false

    var body: some View {
        HStack(spacing: 4) {
            switch label.style {
            case .free:
                Image(systemName: "gift.fill").font(.caption2.weight(.bold)).foregroundStyle(Theme.success)
            case .pack:
                Image(systemName: "shippingbox.fill").font(.caption2.weight(.bold)).foregroundStyle(Theme.accent)
            case .credits:
                if coin { CreditCoin(size: 14, shine: false) }
            }
            Text(label.text).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(fill, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.spoken)
    }

    private var fill: Color {
        switch label.style {
        case .free: return Theme.success.opacity(0.12)
        case .credits: return Theme.panelRaised
        case .pack: return Theme.accentTint
        }
    }
}

// MARK: - «Лучшее»: настоящие результаты

/// Карточка «Лучшее»: настоящий результат функции и как его получить.
struct CatalogBest: Identifiable {
    enum Visual {
        /// Картинка из приложения (`CarouselImages`: «имя» .jpg из ресурсов или «asset:Имя»), без сети.
        case bundled(String)
        /// «Было → стало» пополам: одна и та же комната до и после.
        case split(before: String, after: String)
        /// Кадр витрины этой функции (`ShowcaseItem.poster`): скачивается один раз и лежит в кэше.
        case poster
    }

    /// Id функции витрины (`ShowcaseItem.id`): её открывает тот же пульт, что и каталог.
    let id: String
    let title: String
    /// Обещание в строку; nil — заголовок функции витрины (`ShowcaseItem.title`).
    var promise: String? = nil
    let visual: Visual
    /// Цена результата на карточке: у визуализации — кадр рендера (сама студия бесплатна), у остальных — как в строке каталога.
    let price: CatalogPrice

    var item: ShowcaseItem? { ShowcaseItem.all.first { $0.id == id } }

    static let all: [CatalogBest] = [
        CatalogBest(id: "studio", title: "Визуализация", promise: "Ваш проект как на фото — до начала работ",
                    visual: .bundled("demo-house-0"), price: .frames(1)),
        CatalogBest(id: "design", title: "Дизайн по фото",
                    visual: .split(before: "carousel-design-before", after: "carousel-design-after"), price: FeatureCatalog.price(of: "design")),
        CatalogBest(id: "live360", title: "Прогулка 360°", visual: .bundled("demo-apt-4"), price: FeatureCatalog.price(of: "live360")),
        CatalogBest(id: "docs", title: "Смета по документам", visual: .bundled("carousel-docs"), price: FeatureCatalog.price(of: "docs")),
        CatalogBest(id: "count", title: "Счёт по фото", visual: .poster, price: FeatureCatalog.price(of: "count"))
    ]
}

/// «Лучшее» лентой: пять карточек с настоящими результатами; нажатие открывает функцию. Карточки одной высоты.
struct CatalogBestCarousel: View {
    let onOpen: (ShowcaseItem) -> Void
    /// Ширина карточки растёт с размером шрифта, но не шире 320 pt — соседняя карточка выглядывает справа.
    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 248

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            KickerLabel("Лучшее", icon: "star.fill")
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(CatalogBest.all) { best in
                        if let item = best.item {
                            Button { onOpen(item) } label: { CatalogBestCard(best: best, item: item) }
                                .buttonStyle(PremiumCardPressStyle())
                                .frame(width: min(cardWidth, 320))
                                .frame(maxHeight: .infinity)
                        }
                    }
                }
                // Высота ленты — по самой высокой карточке, остальные тянутся до неё.
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
            .padding(.horizontal, -20)
        }
    }
}

/// Карточка «Лучшее»: результат, название, обещание, цена и стрелка «открыть».
struct CatalogBestCard: View {
    let best: CatalogBest
    let item: ShowcaseItem
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        let price = FeatureCatalog.label(best.price, billing: billing)
        VStack(alignment: .leading, spacing: 0) {
            CatalogBestVisual(visual: best.visual, item: item)
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.card, topTrailingRadius: Theme.Radius.card, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(best.title.tr).font(.headline).foregroundStyle(Theme.ink)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                Text((best.promise ?? item.title).tr).font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                HStack(spacing: 8) {
                    if let price { CatalogPriceChip(label: price, coin: true) }
                    Spacer(minLength: 0)
                    // Подпись вместо безымянной стрелки: сразу понятно, что карточка открывает функцию.
                    HStack(spacing: 4) {
                        Text("Открыть")
                        Image(systemName: "arrow.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(Theme.accentGradient, in: Capsule())
                    .accessibilityHidden(true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .softCard()
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Картинка карточки «Лучшее»: из приложения (без сети), «было → стало» пополам или кадр витрины.
struct CatalogBestVisual: View {
    let visual: CatalogBest.Visual
    let item: ShowcaseItem

    var body: some View {
        switch visual {
        case .bundled(let name):
            CarouselPhoto(name: name, maxPixel: 900)
        case .split(let before, let after):
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    CarouselPhoto(name: after, maxPixel: 900)
                    CarouselPhoto(name: before, maxPixel: 900)
                        .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width / 2) }
                    Rectangle().fill(Theme.panel).frame(width: 2)
                        .offset(x: geo.size.width / 2 - 1)
                }
            }
            .accessibilityHidden(true)
        case .poster:
            CatalogPosterShot(name: item.poster, symbol: item.symbol, palette: item.palette)
        }
    }
}

/// Кадр витрины (`ShowcaseMedia`: тот же файл, что и в ленте; скачивается один раз и лежит в кэше).
/// Пока его нет (первый запуск без сети) — объёмный значок функции.
private struct CatalogPosterShot: View {
    let name: String
    let symbol: String
    let palette: IconPalette
    @State private var image: UIImage?

    var body: some View {
        Theme.panelRaised
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                } else {
                    GradientIconTile(symbol, palette: palette, size: 64)
                }
            }
            .clipped()
            .task(id: name) {
                let loaded = await ShowcaseMedia.image(name, maxPixel: 900)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { image = loaded }
            }
            .accessibilityHidden(true)
    }
}

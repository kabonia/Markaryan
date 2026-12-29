import SwiftUI

// MARK: - Детали «Дома», «Поиска» и «Всех функций»: полка, цена функции и ровные пары плиток — из одного каталога

extension Array where Element == MaketGlassFunction {
    /// Плитки полки по каталогу: имя — то же, что в заголовке экрана за ней, ролик — про эту же функцию. Серым — цена,
    /// если за функцией стоит платная работа.
    @MainActor static func shelf(_ spots: [AppPlace], open: OpenPlace) -> [MaketGlassFunction] {
        spots.compactMap { spot in
            guard let item = AppCatalog.function(spot) else { return nil }
            return MaketGlassFunction(id: "spot-" + spot.key, icon: item.clip ?? "magic", title: item.title, note: note(item)) { open(spot) }
        }
    }

    @MainActor private static func note(_ item: AppFunction) -> String {
        // Код на чеке читает сам iPhone; платный только разбор снимка без кода.
        if item.spot == .scanReceipt { return item.note }
        if item.isOff { return "временно не работает".tr }
        guard let work = item.work else { return "" }
        let price = BillingCenter.shared.price(work)
        switch price {
        case .credits, .pack: return price.text
        case .loading, .failed, .free, .atLaunch: return ""
        }
    }
}

extension AppFunction {
    /// Сервер сейчас выключил работу за этой функцией: вместо цены честно пишем, что она временно не работает.
    @MainActor var isOff: Bool {
        guard case .kinds(let kinds)? = work?.cost else { return false }
        return kinds.contains { !AIFeatures.shared.isEnabled($0 == "priceEstimate25" ? "priceEstimate" : $0) }
    }
}

/// Цена функции: чёрная метка «бесплатно», самоцвет с числом; точной ещё нет — серым «цена — перед запуском».
/// Прайс не пришёл — ничего: «бесплатно» по ошибке не пишем.
struct FunctionPriceTag: View {
    let item: AppFunction
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var features = AIFeatures.shared

    var body: some View {
        if item.isOff {
            Text("временно не работает").font(.footnote.weight(.semibold)).foregroundStyle(Theme.warning)
        } else if item.isPricedAtLaunch {
            Text("цена — перед запуском").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        } else if let work = item.work {
            tag(billing.price(work))
        } else {
            MaketPriceTag(credits: 0)
        }
    }

    @ViewBuilder private func tag(_ price: AIPrice) -> some View {
        switch price {
        case .free: MaketPriceTag(credits: 0)
        case .credits, .pack: MaketTag(price.text, kind: .action, price: true)
        case .loading, .failed, .atLaunch: EmptyView()
        }
    }
}

/// Плитки по две в ряд, ростом с соседку: верх и низ ровные, у какой бы имя ни заняло две строки. На самом крупном шрифте —
/// по одной.
struct TilePairs<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    @ViewBuilder let tile: (Item) -> Tile
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let perRow = typeSize.isBig ? 1 : 2
        VStack(spacing: 14) {
            ForEach(Array(stride(from: 0, to: items.count, by: perRow)), id: \.self) { start in
                row(Array(items[start..<min(start + perRow, items.count)]), perRow: perRow)
            }
        }
    }

    private func row(_ part: [Item], perRow: Int) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(part) { item in tile(item).frame(maxWidth: .infinity) }
            if part.count < perRow { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Картинка комнаты

/// Картинка комнаты во всю ширину места: «какой станет», иначе снимок её 3D‑модели; пока он готовится — чертёж линиями.
/// Чужой комнаты и пустого значка здесь не бывает.
struct MaketRoomPicture: View {
    let planID: UUID
    /// Снимок 3D‑модели целиком, а не обрезанный по рамке: на большом месте видно всю комнату. Рендер всегда во всё место.
    var whole = false
    /// То же в невысокой карточке: модель целиком на своём графите, без полей и размытых краёв.
    var card = false
    /// Сколько снизу закрывает карточка: модель целиком стоит над ней.
    var covered: CGFloat = 0
    /// Длинная сторона в точках экрана телефона: строке списка — маленькая.
    var maxPixel = RenderThumbnails.maxPixel
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?
    @State private var isModel = false

    var body: some View {
        let plan = store.floorPlans.first { $0.id == planID }
        Color.clear
            .frame(maxWidth: .infinity)
            .overlay {
                if let image {
                    if whole, isModel, scheme == .light {
                        // Светлая страница: графитовый снимок — карточкой, а не тёмным пятном с размытым краем.
                        Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
                            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                            .padding(.horizontal, 20).padding(.top, 64).padding(.bottom, covered).transition(.opacity)
                    } else if whole, isModel {
                        Image(uiImage: image).resizable().scaledToFit()
                            .mask {
                                // Края снимка уходят в страницу: рамки не видно.
                                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                                       .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                            }
                            .mask {
                                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                                                       .init(color: .black, location: 0.9), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
                            }
                            .padding(.top, 30).padding(.bottom, covered).transition(.opacity)
                    } else {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: card && isModel ? .fit : .fill).transition(.opacity)
                    }
                } else if let plan {
                    RoomSketch(plan: plan)
                }
            }
            .background(whole ? Color.clear : card && isModel ? RoomLookShots.ground : Theme.panelRaised)
            .clipped()
            .accessibilityHidden(true)
            .task(id: stamp(plan)) { await load(plan) }
    }

    /// Рендер выбранного варианта мог появиться и без правки комнаты.
    private func stamp(_ plan: FloorPlan?) -> String {
        guard let plan else { return "" }
        return plan.lookStamp + (store.roomPicture(plan)?.lastPathComponent ?? "")
    }

    private func load(_ plan: FloorPlan?) async {
        guard let plan else { return }
        let url = store.roomPicture(plan), maxPixel = maxPixel
        let ready = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            url.flatMap { RenderThumbnails.thumbnail($0, maxPixel: maxPixel) }
        }.value
        if let ready { show(ready, model: false); return }
        let made = await RoomLookShots.shared.picture(plan, plan.chosenProposal, maxPixel: maxPixel)
        if !Task.isCancelled, let made { show(made, model: true) }
    }

    private func show(_ picture: UIImage, model: Bool) {
        withAnimation(.easeOut(duration: 0.25)) { image = picture; isModel = model }
    }
}

/// Чертёж комнаты линиями: пол, стены, окна и двери — без подписей, виден сразу, в обеих темах.
struct RoomSketch: View {
    let plan: FloorPlan
    var margin: Double = 14

    var body: some View {
        Canvas { context, size in
            let outline = plan.outline
            guard outline.count >= 3, size.width > 1, size.height > 1 else { return }
            let viewport = PlanViewport(plan: plan, width: Double(size.width), height: Double(size.height), margin: margin)
            func at(_ point: PlanPoint) -> CGPoint { let s = viewport.screen(point); return CGPoint(x: s.x, y: s.y) }
            var floor = Path()
            floor.addLines(outline.map(at))
            floor.closeSubpath()
            context.fill(floor, with: .color(Theme.panel))
            context.stroke(floor, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 4, lineJoin: .miter))
            for opening in plan.doors + plan.windows { draw(opening, context, at) }
        }
        .accessibilityHidden(true)
    }

    /// Окно — просвет с тонкой линией, дверь — жёлтый просвет, как на макете.
    private func draw(_ opening: PlanSegment, _ context: GraphicsContext, _ at: (PlanPoint) -> CGPoint) {
        var gap = Path()
        gap.move(to: at(opening.start))
        gap.addLine(to: at(opening.end))
        let window = opening.kind == .window
        context.stroke(gap, with: .color(window ? Theme.panelRaised : Theme.fill), lineWidth: 5)
        if window { context.stroke(gap, with: .color(Theme.muted), lineWidth: 1.5) }
    }
}

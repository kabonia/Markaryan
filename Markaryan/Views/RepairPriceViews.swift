import SwiftUI

// MARK: - «Сколько стоит ремонт»: один вопрос «Что считаем?» и бесплатный расчёт квартиры или комнаты
// Считает Core/RepairQuote: комнаты объекта (с дизайном — по нему, без дизайна — обычная отделка) или просто площадь.

struct RepairPriceView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PriceChoices()
                MaketActionGroup {
                    PlaceRow(.calculators, "function", "Только материал", "плитка, краска, бетон", clip: "calc")
                    PlaceRow(.quoteCheck, "checkmark.shield", "Проверить готовую", "фото или файл сметы", clip: "quotecheck", price: "quoteCheck", last: true)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Что считаем?")
        .helperScreen("Сколько стоит ремонт", details: "Выбор: квартира или комната, дом, навес, по документам")
    }
}

/// Четыре ответа на «Что считаем?» плитками. Первым и на тёплой плашке — подходящий объекту. Те же плитки — на пустой «Смете».
struct PriceChoices: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let house = store.objectKind == .house
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize >= .xxxLarge ? 240 : 148), spacing: 10)], spacing: 10) {
            if house { houseTile(first: true) }
            // Со своей цепочкой: дизайн и готовая смета лягут поверх расчёта, «Назад» вернёт к нему.
            NavigationLink { PlaceStep { RepairQuoteView() } } label: {
                PriceChoiceTile(title: "Квартира или комната", detail: "по вашим комнатам или по площади", clip: "apartment", first: !house)
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            if !house { houseTile(first: false) }
            PlaceLink(place: .metalEstimate) { PriceChoiceTile(title: "Навес, ангар, забор", detail: "по размерам", clip: "metal") }
                .buttonStyle(PressScaleStyle(scale: 0.97))
            PlaceLink(place: .estimateDocs) { PriceChoiceTile(title: "По документам", detail: "чертежи или ТЗ, считает ИИ", clip: "docs", price: "smeta") }
                .buttonStyle(PressScaleStyle(scale: 0.97))
        }
    }

    private func houseTile(first: Bool) -> some View {
        PlaceLink(place: .houseEstimate) { PriceChoiceTile(title: "Дом", detail: "от фундамента до крыши", clip: "house", first: first) }
            .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

/// Плитка выбора: крупная живая картинка, под ней — что это и сколько стоит посчитать.
private struct PriceChoiceTile: View {
    /// Русские ключи.
    let title: String
    let detail: String
    let clip: String
    var first = false
    /// Вид услуги, если она платная.
    var price: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.aspectRatio(1.35, contentMode: .fit)
                .overlay { GeometryReader { box in MaketShelfClipIcon(name: clip, size: max(box.size.width, 1), playing: first, radius: 0).frame(height: box.size.height).clipped() } }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(8)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: detail.tr).font(.subheadline).foregroundStyle(Theme.muted).wholeWords(detail.tr)
                if let price { HubPriceCaption(kind: price) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 14)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(first ? Theme.accentTint : Theme.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - «Квартира или комната»

struct RepairQuoteView: View {
    /// Что считаем: все комнаты, одну комнату или просто площадь.
    enum Scope: Hashable {
        case whole
        case room(UUID)
        case area
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var scope: Scope?
    @State private var input = RepairQuote.Input()
    @State private var areaText = ""
    @State private var tier: WorkTier = .standard
    @State private var quotes: [RepairQuote] = []
    @State private var rooms: [RepairQuote.Room] = []
    /// Что сохранили и с какими ответами: поменяли — кнопка снова «Сохранить».
    @State private var kept: (id: String, key: String)?
    @State private var failed = false
    @State private var loaded = false
    @FocusState private var typing: Bool

    private var current: Scope {
        guard !store.floorPlans.isEmpty else { return .area }
        // Комнату успели удалить — снова считаем всё.
        if case .room(let id) = scope, !store.floorPlans.contains(where: { $0.id == id }) { return .whole }
        return scope ?? .whole
    }
    private var quote: RepairQuote? { quotes.first { $0.tier == tier } }
    private var problem: String? { current == .area ? input.place.problem(input.area) : nil }

    /// От чего зависит сумма: комнаты и настройки объекта или площадь.
    private var key: String { "\(store.quoteKey)|\(current)|" + (current == .area ? input.place.rawValue + "\(input.area ?? 0)" : "") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let quote, !quote.isEmpty, problem == nil { sum(quote) }
                if !store.floorPlans.isEmpty { scopeStrip }
                if current == .area { areaCard }
                if problem == nil { tierCards }
                PriceCityRow()
                if let quote, !quote.isEmpty, problem == nil {
                    QuoteSumCard(quote: quote)
                    refineButton
                    QuoteGroupsCard(quote: quote, scheme: current != .area && store.objectPriceSettings.networks != nil)
                    if current == .whole, quote.roomSums.count > 1 { RoomSumsCard(quote: quote) }
                }
                if store.floorPlans.isEmpty {
                    MaketActionGroup {
                        PlaceRow(.addRoom, "viewfinder", "Добавить комнату", "по обмеру будет точнее", clip: "scan", last: true)
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .maketPinned { bar }
        .screenBackground()
        .pageTitle("Квартира или комната")
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { typing = false } } }
        .helperScreen("Сколько стоит ремонт", details: helperDetails)
        .onAppear(perform: load)
        .onChange(of: areaText) { _, text in input.area = CalculationEngine.parse(text) }
        .task(id: key) { await count() }
    }

    private var helperDetails: String {
        guard let quote else { return "Сумма ещё не посчитана" }
        return "\(quote.title()): \(MoneyText.fromTo(quote.total.low, quote.total.high))"
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        input = RepairQuote.Input(store.lastInputs[RepairQuote.Input.key])
        areaText = input.area.map(CalculationEngine.inputText) ?? ""
        tier = store.floorPlans.isEmpty ? input.tier : (store.objectPriceSettings.tier ?? .standard)
    }

    /// По площади — с паузой после ввода: пока набирают «54», считать «5» незачем.
    private func count() async {
        failed = false
        if current == .area {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            rooms = problem == nil ? RepairQuote.rooms(input.place, area: input.area ?? 0) : []
        } else if case .room(let id) = current {
            rooms = store.quoteRooms(store.floorPlans.filter { $0.id == id })
        } else {
            rooms = store.quoteRooms()
        }
        let whole = current == .whole || (current == .area && input.place == .flat)
        let next = rooms.isEmpty ? [] : store.repairQuotes(rooms, whole: whole)
        guard next != quotes else { return }
        withAnimation(.snappy) { quotes = next }
    }

    // MARK: Что считаем

    private var scopeStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(store.wholeTitle.tr, .whole)
                ForEach(store.floorPlans) { plan in chip(plan.name.tr, .room(plan.id)) }
                chip("По площади".tr, .area)
            }
        }
        .scrollClipDisabled()
        .accessibilityLabel(Text("Что считаем?"))
    }

    private func chip(_ title: String, _ value: Scope) -> some View {
        GlassChip(title, selected: current == value) {
            typing = false
            withAnimation(.snappy) { scope = value }
        }
    }

    /// Сумма крупно по центру: меняется, пока ведут линейку.
    private func sum(_ quote: RepairQuote) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: MoneyText.short(quote.total.typical)).maketFont(50, .light, relativeTo: .largeTitle, digits: true).tracking(-2.2).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(value: quote.total.typical))
            Text(verbatim: [MoneyText.fromTo(quote.total.low, quote.total.high), quote.perM2 > 0 ? String(format: "≈ %@ за м²".tr, MoneyText.short((quote.perM2 / 100).rounded() * 100)) : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Линейка площади: пределы — те, при которых расчёт имеет смысл.
    private var areaRuler: some View {
        let limits = input.place.limits, high = min(limits.upperBound, input.place == .flat ? 300 : 80)
        let scale = RulerScale(low: limits.lowerBound, high: high, step: input.place == .flat ? 1 : 0.5, major: 10)
        return MaketRulerPicker(title: "Площадь", value: Binding(get: { scale.clamped(input.area ?? input.place.sample) }, set: { areaText = CalculationEngine.inputText($0) }),
                                scale: scale, text: { Units.area($0, digits: input.place == .flat ? 0 : 1) })
    }

    private var areaCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            areaRuler.padding(.horizontal, -16).padding(.top, -16)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(RepairQuote.Place.allCases) { place in
                    Button { Haptics.selection(); withAnimation(.snappy) { input.place = place } } label: {
                        Text(place.title.tr).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 48).padding(.horizontal, 8)
                            .maketChoice(input.place == place)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .accessibilityAddTraits(input.place == place ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Точнее — цифрами, м²").font(.subheadline).foregroundStyle(Theme.muted)
                TextField("", text: $areaText, prompt: Text(verbatim: CalculationEngine.inputText(input.place.sample)))
                    .keyboardType(.decimalPad).focused($typing)
                    .maketFont(24, .semibold, relativeTo: .title2, digits: true)
                    .padding(.horizontal, 14).frame(minHeight: 56).fieldSurface(14, focused: typing)
                    .accessibilityLabel(Text("Площадь, м²"))
                // Пустое поле — не ошибка: причину пишет закрытая кнопка внизу.
                if input.area != nil, let problem {
                    Label(problem, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Theme.danger)
                }
            }
        }
        .padding(16).softCard()
    }

    // MARK: Уровень

    /// Одна и та же комната в трёх ремонтах: выбирают глазами.
    private var tierCards: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ForEach(quotes, id: \.tier) { item in
                    Button { Haptics.selection(); withAnimation(.snappy) { tier = item.tier } } label: { tierFace(item) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        .accessibilityAddTraits(item.tier == tier ? .isSelected : [])
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            Text(tier.plainDetail.tr).captionStyle().fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tierFace(_ item: RepairQuote) -> some View {
        let on = item.tier == tier, shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(spacing: 0) {
            StylePicture(style: Self.style(item.tier)).frame(height: 112)
            VStack(spacing: 1) {
                Text(item.tier.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: MoneyText.short(item.total.typical)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 6).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.panel)
        .clipShape(shape)
        .overlay { if on { shape.strokeBorder(Theme.fill, lineWidth: 2.5) } }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    /// Чем показать уровень: простой — минимализм, обычный — тёплый, дорогой — неоклассика.
    private static func style(_ tier: WorkTier) -> DesignStyle {
        let id = tier == .economy ? "minimal" : (tier == .premium ? "neoclassic" : "contemporary")
        return DesignStyle.all.first { $0.id == id } ?? DesignStyle.all[0]
    }

    // MARK: Дальше

    /// Комната без дизайна — к её дизайну, у всех он есть — к ценам магазинов, комнат нет — ничего: ниже «Добавить комнату».
    @ViewBuilder private var refineButton: some View {
        if let place = refinePlace {
            MaketButton(title: "Уточнить по дизайну", icon: "wand.and.stars", primary: false, fill: true) { open(place) }
        }
    }

    private var refinePlace: AppPlace? {
        let plans = store.floorPlans
        guard current != .area, !plans.isEmpty else { return nil }
        if case .room(let id) = current { return store.floorPlans.first { $0.id == id }?.proposals.isEmpty == false ? .priceRoom(id) : .room(id, .design) }
        return plans.first { $0.proposals.isEmpty }.map { .room($0.id, .design) } ?? .designPrice
    }

    private var saveKey: String { key + tier.rawValue }

    @ViewBuilder private var bar: some View {
        VStack(spacing: 8) {
            if failed {
                Label("Смета не сохранилась: на iPhone нет места", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            if let kept, kept.key == saveKey {
                PrimaryButton(title: "Открыть смету", icon: "doc.text") { open(.savedEstimate(kept.id)) }
            } else {
                PrimaryButton(title: store.inObject ? "Сохранить в объект" : "Сохранить", icon: "square.and.arrow.down") { save() }
                    .maketDisabled(problem ?? blocked, dims: false)
            }
        }
    }

    /// Суммы нет: ещё считаем или у комнат нет размеров.
    private var blocked: String? {
        guard quote?.isEmpty != false else { return nil }
        let sized = rooms.isEmpty || quote == nil
        return (sized ? "Считаем…" : "У комнат нет размеров — обмерьте их или выберите «По площади»").tr
    }

    private func save() {
        typing = false
        guard let quote, !quote.isEmpty else { return }
        input.tier = tier
        guard let id = store.saveRepairQuote(quote, rooms: rooms, input: current == .area ? input : nil) else {
            failed = true
            return
        }
        failed = false
        Haptics.success()
        withAnimation(.snappy) { kept = (id, saveKey) }
        UndoCenter.shared.saved("Сохранено в «Мои сметы»", button: "Открыть") { AppNavigator.shared.open(.savedEstimate(id)) }
    }
}

// MARK: - Карточка суммы

/// «Под ключ: покраска, прочный ламинат…», работы и материалы полосами, чего в сумме нет. Сама сумма — крупно вверху страницы.
struct QuoteSumCard: View {
    let quote: RepairQuote

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text((quote.isTurnkey ? "Под ключ" : "Отделка").tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if !quote.finishText.isEmpty {
                    Text(quote.finishText).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            WorksMaterialsBars(works: quote.works, materials: quote.materials)
            VStack(alignment: .leading, spacing: 4) {
                if let missing = quote.missingText { line(missing) }
                if quote.isGuessed { line("Комнаты взяты обычные — точнее будет по скану".tr) }
                if !quote.isGuessed, quote.plainRooms > 0 {
                    line(String(format: "Без дизайна: %lld — посчитана обычная отделка".tr, quote.plainRooms))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).softCard()
        .accessibilityElement(children: .combine)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// Работы и материалы: доля полосой и «от — до» рядом. Цвета — те же, что в смете студии и в кольце готовой сметы.
struct WorksMaterialsBars: View {
    let works: MoneyRange
    let materials: MoneyRange

    var body: some View {
        let top = max(works.typical, materials.typical, 1)
        VStack(alignment: .leading, spacing: 10) {
            bar("Работы", works, StudioSplitBar.worksColor, top: top)
            bar("Материалы", materials, StudioSplitBar.materialsColor, top: top)
        }
    }

    private func bar(_ title: String, _ sum: MoneyRange, _ color: Color, top: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(MoneyText.span(sum.low, sum.high)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    MaketPlate(limit: 4).fill(Theme.track)
                    MaketPlate(limit: 4).fill(color).frame(width: max(8, geo.size.width * sum.typical / top))
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - «Что вошло» и комнаты

/// Виды работ с обычной ценой. «Электрика» и «Сантехника» — с пометкой, по схеме они посчитаны или по площади.
struct QuoteGroupsCard: View {
    let quote: RepairQuote
    /// Количество точек — из сохранённой схемы «Электрика и трубы».
    var scheme: Bool

    var body: some View {
        let groups = quote.groups.filter { $0.total > 0 }
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader("Что вошло", inCard: true)
            ForEach(Array(groups.enumerated()), id: \.element.group) { index, item in
                PriceRow(item.group, sum: item.total, mark: Self.mark(item.group, scheme: scheme), separator: index < groups.count - 1)
            }
        }
        .padding(16).softCard()
    }

    static func isNetwork(_ group: String) -> Bool { group == "Электрика" || group == "Сантехника" }
    static func mark(_ group: String, scheme: Bool) -> PriceMark? { isNetwork(group) ? (scheme ? .scheme : .rough) : nil }
}

/// «По комнатам»: касание — «Смета» этой комнаты.
struct RoomSumsCard: View {
    let quote: RepairQuote
    /// Комнаты, где уже куплены цены магазинов.
    var priced: Set<UUID> = []

    var body: some View {
        let sums = quote.roomSums
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader("По комнатам", inCard: true)
            ForEach(Array(sums.enumerated()), id: \.element.id) { index, room in
                let last = index == sums.count - 1
                if room.isShared {
                    PriceRow("Щит, подъём, вывоз мусора", text: "≈ " + MoneyText.short(room.total), separator: !last)
                } else {
                    PlaceLink(place: .room(room.id, .estimate)) {
                        PriceRow(room.name, text: "≈ " + MoneyText.short(room.total), mark: priced.contains(room.id) ? .city : nil, chevron: true, separator: !last)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
        }
        .padding(16).softCard()
    }
}

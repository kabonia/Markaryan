import SwiftUI

// MARK: - «Сколько стоит ремонт»: один вопрос «Что считаем?» и бесплатный расчёт квартиры или комнаты
// Считает Core/RepairQuote: комнаты объекта (с дизайном — по нему, без дизайна — обычная отделка) или просто площадь.

struct RepairPriceView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Что считаем?").screenTitleStyle().accessibilityAddTraits(.isHeader)
                    Text("бесплатный расчёт").captionStyle()
                }
                PriceChoices()
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Сколько стоит ремонт").navigationBarTitleDisplayMode(.inline)
        .helperScreen("Сколько стоит ремонт", details: "Выбор: квартира или комната, дом, навес, по документам")
    }
}

/// Четыре ответа на «Что считаем?». Первым — подходящий объекту. Тот же список — на пустой «Смете».
struct PriceChoices: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let house = store.objectKind == .house
        MaketActionGroup {
            if house { houseRow }
            // Со своей цепочкой: дизайн и готовая смета лягут поверх расчёта, «Назад» вернёт к нему.
            NavigationLink { PlaceStep { RepairQuoteView() } } label: {
                MaketActionRowLabel(symbol: "sofa.fill", title: "Квартира или комната", detail: "по вашим комнатам или по площади",
                                    separator: true, clip: "apartment")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            if !house { houseRow }
            PlaceRow(.metalEstimate, "square.stack.3d.up.fill", "Навес, ангар, забор", "по размерам", clip: "metal")
            PlaceRow(.estimateDocs, "doc.text.magnifyingglass", "По документам", "чертежи или ТЗ, считает ИИ", clip: "docs", price: "smeta", last: true)
        }
    }

    private var houseRow: some View {
        PlaceRow(.houseEstimate, "house.fill", "Дом", "от фундамента до крыши", clip: "house")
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
                if !store.floorPlans.isEmpty { scopeStrip }
                if current == .area { areaCard }
                PriceCityRow()
                if problem == nil { tierCards }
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
        .navigationTitle("Квартира или комната").navigationBarTitleDisplayMode(.inline)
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

    private var areaCard: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                Text("Площадь, м²").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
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

    private var tierCards: some View {
        VStack(spacing: 8) {
            ForEach(quotes, id: \.tier) { item in
                Button { Haptics.selection(); withAnimation(.snappy) { tier = item.tier } } label: { tierFace(item) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .accessibilityAddTraits(item.tier == tier ? .isSelected : [])
            }
        }
    }

    private func tierFace(_ item: RepairQuote) -> some View {
        let on = item.tier == tier
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.tier.title.tr).font(.headline.weight(.semibold))
                Text(item.tier.plainDetail.tr).font(.subheadline).foregroundStyle(on ? Theme.onAccent.opacity(0.8) : Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(MoneyText.short(item.total.typical)).font(.headline.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 64)
        .maketChoice(on, limit: Theme.Radius.card)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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

/// «Под ключ: покраска, прочный ламинат…», крупно «от 320 000 до 430 000 ₽», работы и материалы полосами, чего в сумме нет.
/// Одна на «Сколько стоит ремонт» и «Смету».
struct QuoteSumCard: View {
    let quote: RepairQuote
    /// Мелко над суммой вместо «Под ключ» («По комнатам сейчас»); русский ключ.
    var heading: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text((heading ?? (quote.isTurnkey ? "Под ключ" : "Отделка")).tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if !quote.finishText.isEmpty {
                    Text(quote.finishText).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            MoneyHeadline(low: quote.total.low, high: quote.total.high)
            WorksMaterialsBars(works: quote.works, materials: quote.materials)
            VStack(alignment: .leading, spacing: 4) {
                if quote.perM2 > 0 { line(String(format: "≈ %@ за м²".tr, MoneyText.short((quote.perM2 / 100).rounded() * 100))) }
                if let missing = quote.missingText { line(missing) }
                if quote.isGuessed { line("Комнаты взяты обычные — точнее будет по скану".tr) }
                if !quote.isGuessed, quote.plainRooms > 0 {
                    line(String(format: "Без дизайна: %lld — посчитана обычная отделка".tr, quote.plainRooms))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
        .accessibilityElement(children: .combine)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// «от 320 000 до 430 000 ₽»: слова мелко, суммы крупно; не помещается в строку — в две.
struct MoneyHeadline: View {
    let low: Double
    let high: Double

    var body: some View {
        let text = MoneyText.headline(low, high)
        ViewThatFits(in: .horizontal) {
            row(text, size: 32)
            row(text, size: 27)
            VStack(alignment: .leading, spacing: 0) {
                if !text.low.isEmpty { part("от", text.low, size: 30) }
                part(text.low.isEmpty ? "≈" : "до", text.high, size: 30)
            }
        }
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(MoneyText.fromTo(low, high)))
    }

    private func row(_ text: (low: String, high: String), size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if !text.low.isEmpty { part("от", text.low, size: size) }
            part(text.low.isEmpty ? "≈" : "до", text.high, size: size)
        }
        .fixedSize()
    }

    private func part(_ word: String, _ sum: String, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(word.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.muted)
            Text(sum).maketFont(size, .semibold, relativeTo: .title, digits: true).tracking(-1).lineLimit(1).minimumScaleFactor(0.6)
        }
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

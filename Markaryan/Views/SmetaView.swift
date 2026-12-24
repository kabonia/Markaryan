import SwiftUI

// MARK: - «Смета»: сколько стоит ремонт этого объекта
// Что показать, решает сам экран (`SmetaEntry`): последняя сохранённая смета → сумма по комнатам → «Что считаем?». Сюда ведут
// плитка на «Деньгах», «Дальше», комната, Siri и ссылки. Свои правки («Что вошло», свои работы) — сразу в сумме.

enum SmetaKind {
    static func symbol(_ own: OwnEstimate?) -> String {
        switch own {
        case .house: return "house.fill"
        case .metal: return "square.stack.3d.up.fill"
        case .repair: return "sofa.fill"
        case nil: return "doc.text.fill"
        }
    }

    static func clip(_ own: OwnEstimate?) -> String {
        switch own {
        case .house: return "house"
        case .metal: return "metal"
        case .repair: return "apartment"
        case nil: return "docs"
        }
    }
}

struct SmetaView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var center = DocEstimateCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    @Environment(\.openPlace) private var open
    @State private var quote: RepairQuote?
    @State private var rooms: [RepairQuote.Room] = []
    /// Комнаты, где уже куплены цены магазинов.
    @State private var priced: Set<UUID> = []
    @State private var step: Step?
    @State private var file: SharedFile?
    @State private var exportFailed = false
    @State private var saveFailed = false
    @State private var look = Look.rooms
    /// Комната, на которую нажали в башне; nil — самая дорогая.
    @State private var picked: UUID?

    /// Как смотреть на сумму: по комнатам, по этапам или кому платим.
    private enum Look: Hashable { case rooms, stages, pay }
    private enum Step: Hashable { case included, variants, forgotten, compare, schedule, openings }

    var body: some View {
        let entry = store.smetaEntry
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content(entry)
                if entry != .ask || !center.saved.isEmpty || !center.running.isEmpty { mySmetas }
                if entry != .ask { moreRows }
                if let quote, !quote.isEmpty { nextRows(quote) }
            }
            .padding(20)
            .readableWidth()
        }
        .maketPinned { bar(entry) }
        .screenBackground()
        .navigationTitle("Смета").pageTitleMode()
        .helperScreen("Смета", details: helperDetails(entry))
        .refreshable { if let text = await store.pullPrices() { UndoCenter.shared.saved(text) } }
        .task(id: store.quoteKey) { count() }
        .onAppear { center.resumeAll() }
        .navigationDestination(item: $step) { stepView($0) }
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
    }

    private func count() {
        rooms = store.quoteRooms()
        quote = store.objectQuote()
        let bought = store.floorPlans.filter { plan in plan.chosenProposal.map { MarketEstimateCache.load($0.id) != nil } ?? false }
        priced = Set(bought.map(\.id))
    }

    private func helperDetails(_ entry: SmetaEntry) -> String {
        switch entry {
        case .saved(let id, let total): return "Открыта сумма «\(center.saved.first { $0.id == id }?.title ?? "")»: \(CalculationEngine.money(total))"
        case .rooms: return quote.map { "По комнатам: \(MoneyText.fromTo($0.total.low, $0.total.high))" } ?? "Считается по комнатам"
        case .ask: return "Сметы ещё нет: выбор, что считать"
        }
    }

    // MARK: Сумма

    @ViewBuilder private func content(_ entry: SmetaEntry) -> some View {
        switch entry {
        case .saved(let id, let total):
            savedCard(id, total)
            if let quote, !quote.isEmpty { breakdown(quote) }
        case .rooms:
            if let object = store.activeProjectID { HostEstimateCard(object: object) }
            if let quote, !quote.isEmpty {
                MoneyBigSum(sum: MoneyText.short(quote.total.typical), note: sumNote(quote))
                missingRow(quote)
                breakdown(quote)
                ideas
                PriceCityRow()
            } else if quote != nil {
                MaketEmptyState(clip: "blank", title: "У комнат нет размеров", text: "Обмерьте комнату или впишите размеры — и сумма появится здесь.",
                                button: "Добавить комнату") { open(.addRoom) }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Считаем…").font(.body).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, minHeight: 120)
            }
        case .ask:
            if let object = store.activeProjectID { HostEstimateCard(object: object) }
            Text("Что считаем?").screenTitleStyle().accessibilityAddTraits(.isHeader)
            PriceChoices()
        }
    }

    /// «от 2,1 до 2,6 млн ₽ · 64 м²».
    private func sumNote(_ quote: RepairQuote) -> String {
        let area = store.floorPlans.reduce(0) { $0 + $1.area }
        return [MoneyText.fromTo(quote.total.low, quote.total.high), area >= 1 ? Units.area(area, digits: 0) : "", quote.missingText ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Одна сумма тремя способами: башня комнат, полосы этапов, работы и материалы.
    @ViewBuilder private func breakdown(_ quote: RepairQuote) -> some View {
        MaketSegments(selection: $look.animation(.snappy), items: [(.rooms, "Комнаты", nil), (.stages, "Этапы", nil), (.pay, "Кому платим", nil)], fill: true)
        switch look {
        case .rooms:
            let sums = quote.roomSums.filter { !$0.isShared }, chosen = sums.first { $0.id == picked } ?? sums.max { $0.total < $1.total }
            let layout = MaketLayout.cached(store.floorPlans)
            if layout.rooms.count > 1 {
                SmetaTower(layout: layout, sums: Dictionary(sums.map { ($0.id, $0.total) }, uniquingKeysWith: { a, _ in a }),
                           selected: Binding(get: { chosen?.id }, set: { picked = $0 }))
                    .frame(height: 280)
                if let chosen { roomCard(chosen) }
            }
            RoomSumsCard(quote: quote, priced: priced)
        case .stages:
            SmetaStageBars(quote: quote, scheme: store.objectPriceSettings.networks != nil)
        case .pay:
            VStack(alignment: .leading, spacing: 14) {
                WorksMaterialsBars(works: quote.works, materials: quote.materials)
                Text("Работы — мастерам, материалы — магазинам. Мебель и техника сюда не входят.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).softCard()
        }
    }

    private func roomCard(_ room: RepairQuote.RoomSum) -> some View {
        PlaceLink(place: .room(room.id, .estimate)) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: room.name).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: "≈ " + MoneyText.short(room.total)).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            .padding(16)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    /// Проверить чужую и уложиться в свою сумму — два дела, ради которых смету открывают второй раз.
    private var ideas: some View {
        HStack(spacing: 10) {
            idea("doc.text.magnifyingglass", "Проверить чужую", "найдём лишнее и забытое") { open(.quoteCheck) }
            idea("rublesign", "Дешевле и дороже", "простой, обычный, дорогой ремонт") { step = .variants }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func idea(_ symbol: String, _ title: String, _ note: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(Theme.accent).frame(height: 28)
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func savedCard(_ id: String, _ total: Double) -> some View {
        let item = center.saved.first { $0.id == id }
        return VStack(alignment: .leading, spacing: 8) {
            MoneyBigSum(sum: MoneyText.short(total), note: [(item?.title ?? "Смета").tr, item.map { Self.note($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
            if let quote, !quote.isEmpty, item?.own != .repair {
                Text(String(format: "По комнатам сейчас: ≈ %@".tr, MoneyText.short(quote.total.typical))).font(.subheadline).foregroundStyle(Theme.muted)
            } else if let quote, !quote.isEmpty, abs(quote.total.typical - total) > max(1_000, total * 0.01) {
                // Комнаты или цены поменялись после сохранения.
                Text(String(format: "По комнатам сейчас: ≈ %@".tr, MoneyText.short(quote.total.typical))).font(.subheadline).foregroundStyle(Theme.muted)
                Button("Сохранить новую сумму") { save(quote) }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// «23 дек. · Воронеж».
    static func note(_ item: SavedEstimate) -> String {
        [item.date.formatted(date: .abbreviated, time: .omitted), item.city.isEmpty ? "" : item.city.tr].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// «Не вошло: электрика, вывоз мусора · Добавить» — только то, что включается настройкой объекта.
    @ViewBuilder private func missingRow(_ quote: RepairQuote) -> some View {
        let items = quote.missing.filter { $0.setting != nil }
        if !items.isEmpty {
            HStack(spacing: 12) {
                Text(RepairQuote.missingText(items) ?? "").font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    let before = store.objectPriceSettings
                    var settings = before
                    RepairQuote.include(items, in: &settings)
                    store.objectPriceSettings = settings
                    Haptics.success()
                    UndoCenter.shared.offer("Добавлено в смету") { store.objectPriceSettings = before }
                } label: { Text("Добавить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.horizontal, 16).frame(minHeight: 44).quietPlate() }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            .padding(14).softCard()
        }
    }

    // MARK: Мои сметы

    @ViewBuilder private var mySmetas: some View {
        if !center.running.isEmpty || !center.saved.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Мои сметы", note: center.saved.isEmpty ? nil : "\(center.saved.count)")
                ForEach(center.running) { DocEstimateProgressCard(job: $0) }
                if !center.saved.isEmpty {
                    VStack(spacing: 0) { ForEach(center.saved) { smetaRow($0) } }.padding(.leading, 14).softCard()
                }
            }
        }
    }

    private func smetaRow(_ item: SavedEstimate) -> some View {
        let object = links.object(of: .docEstimate, id: item.id)
        return HStack(spacing: 0) {
            PlaceLink(place: .savedEstimate(item.id)) {
                HStack(spacing: 12) {
                    GradientIconTile(SmetaKind.symbol(item.own), size: 48, clip: SmetaKind.clip(item.own))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(MoneyText.short(item.total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        Text(Self.note(item)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            Menu {
                if let id = object {
                    Button { unlink(item, from: id) } label: { Label("Убрать из объекта", systemImage: "folder.badge.minus") }
                } else if let id = store.activeProjectID, store.inObject {
                    Button { link(item, to: id) } label: { Label("Положить в объект", systemImage: "folder.badge.plus") }
                }
                Button(role: .destructive) { center.deleteWithUndo(item.id) } label: { Label("Удалить", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 48, height: 60).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(String(format: "Ещё: %@".tr, item.title.tr)))
        }
        .overlay(alignment: .bottom) { if item.id != center.saved.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    private func link(_ item: SavedEstimate, to object: UUID) {
        links.link(.docEstimate, id: item.id, to: object, title: item.title, subtitle: CalculationEngine.money(item.total))
        Haptics.success()
    }

    private func unlink(_ item: SavedEstimate, from object: UUID) {
        links.unlink(.docEstimate, id: item.id)
        UndoCenter.shared.deleted("Смета убрана из объекта".tr) { link(item, to: object) }
    }

    // MARK: Строки

    private var moreRows: some View {
        let hasRooms = !store.floorPlans.isEmpty
        let lone = center.saved.count < 2
        return MaketActionGroup {
            PlaceRow(.price, "plus", "Посчитать ещё", "квартира, дом, навес или по документам")
            if hasRooms {
                MaketActionRow(symbol: "slider.horizontal.3", title: "Что вошло", detail: "электрика, черновые работы, свои работы", separator: true, clip: "smeta") { step = .included }
                MaketActionRow(symbol: "rectangle.split.3x1", title: "Сравнить варианты", detail: "простой, обычный и дорогой ремонт", separator: true, clip: "variants") { step = .variants }
                MaketActionRow(symbol: "checklist", title: "Забытые работы", detail: "гидроизоляция, откосы, вывоз мусора", separator: true) { step = .forgotten }
                openingsRow
            }
            MaketActionRow(symbol: "arrow.left.arrow.right", title: "Сравнить две сметы", detail: "что подорожало, что добавилось",
                           disabledReason: lone ? "Нужны две сметы" : nil) { step = .compare }
        }
    }

    @ViewBuilder private var openingsRow: some View {
        let tally = OpeningTally(store.floorPlans)
        if tally.total > 0 {
            let sum = store.openingLines().reduce(0) { $0 + $1.total }
            MaketActionRow(symbol: "window.vertical.closed", title: "Окна и двери",
                           detail: tally.untyped > 0 ? String(format: "без типа: %lld — выберите, и цена посчитается".tr, tally.untyped) : MoneyText.short(sum), separator: true) { open(.openings) }
        }
    }

    private func nextRows(_ quote: RepairQuote) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Дальше")
            MaketActionGroup {
                if store.inObject { BudgetPutRow(transfer: { store.budgetTransfer(quote.estimate) }) }
                if quote.estimate.works > 0 {
                    MaketActionRow(symbol: "calendar", title: "В график работ", detail: "что за чем и сколько дней", separator: true) { step = .schedule }
                }
                MaketActionRow(symbol: "paperplane", title: "Отправить по комнатам", detail: "файл PDF с ценами") { send(quote) }
            }
            if exportFailed { Text("Не удалось сохранить файл. Попробуйте ещё раз.").font(.subheadline).foregroundStyle(Theme.danger) }
        }
    }

    private func send(_ quote: RepairQuote) {
        let result = quote.document(title: quote.title(), city: store.priceCity.city, rooms: rooms)
        exportFailed = false
        if let url = DocEstimateExport.pdf(result) { file = SharedFile(url: url) } else { exportFailed = true }
    }

    // MARK: Кнопка

    @ViewBuilder private func bar(_ entry: SmetaEntry) -> some View {
        switch entry {
        case .saved(let id, _):
            PrimaryButton(title: "Открыть смету", icon: "doc.text") { open(.savedEstimate(id)) }
        case .rooms:
            VStack(spacing: 8) {
                if saveFailed { Text("Смета не сохранилась: на iPhone нет места").font(.subheadline).foregroundStyle(Theme.danger) }
                PrimaryButton(title: "Сохранить в объект", icon: "square.and.arrow.down") { if let quote { save(quote) } }
                    .maketDisabled(blocked, dims: false)
            }
        case .ask: EmptyView()
        }
    }

    /// Почему сохранять нечего.
    private var blocked: String? {
        guard let quote else { return "Считаем…".tr }
        return quote.isEmpty ? "У комнат нет размеров".tr : nil
    }

    private func save(_ quote: RepairQuote) {
        guard let id = store.saveRepairQuote(quote, rooms: rooms) else { saveFailed = true; return }
        saveFailed = false
        Haptics.success()
        UndoCenter.shared.saved("Сохранено в «Мои сметы»", button: "Открыть") { AppNavigator.shared.open(.savedEstimate(id)) }
    }

    // MARK: Шаги

    /// Комнаты с последним дизайном — как их считает смета студии.
    private var roomInputs: [(plan: FloorPlan, proposal: DesignProposal?)] { rooms.map { (plan: $0.plan, proposal: $0.design) } }

    @ViewBuilder private func stepView(_ step: Step) -> some View {
        switch step {
        case .included: SmetaIncludedView()
        case .variants:
            stepPage("Сравнить варианты") { TierCompareCard(rooms: roomInputs, startsOpen: true) }
        case .forgotten:
            stepPage("Забытые работы") {
                if let quote { ForgottenWorksCard(rooms: roomInputs, estimate: quote.estimate) }
            }
        case .compare: DocEstimateCompareView()
        case .schedule:
            if let quote { WorkScheduleView(estimate: quote.estimate, title: store.projectDisplayName, savesSettings: store.activeProjectID != nil) }
        case .openings: EmptyView()
        }
    }

    private func stepPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView { content().padding(20).readableWidth() }
            .screenBackground()
            .navigationTitle(title.tr).pageTitleMode()
            .helperScreen(title)
    }
}

/// Забытые работы; всё учтено — так и сказать, а не пустой экран.
private struct ForgottenWorksCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    let rooms: [(plan: FloorPlan, proposal: DesignProposal?)]
    let estimate: StudioEstimate

    var body: some View {
        if store.activeProjectID == nil || store.estimateHints(rooms, estimate: estimate).isEmpty {
            MaketEmptyState(symbol: "checkmark.seal", title: "Ничего не забыли", text: "Гидроизоляция, грунт, откосы, вывоз мусора — всё нужное уже в смете.")
        } else {
            EstimateHintsCard(rooms: rooms, estimate: estimate, openings: { open(.openings) })
        }
    }
}

// MARK: - «Что вошло»

/// Из чего складывается сумма по комнатам: уровень, группы работ с ценой и галочкой, вывоз мусора, свои работы.
/// Показываем то же, что посчитано (`RepairQuote.turnkey`); любая правка сохраняет весь набор — студия считает так же.
struct SmetaIncludedView: View {
    @EnvironmentObject private var store: AppStore
    @State private var quote: RepairQuote?
    @State private var adding = false
    /// Пришли из «Электрики и труб»: эти группы — первыми.
    var networks = false

    private var settings: ObjectPriceSettings { RepairQuote.turnkey(store.objectPriceSettings, tier: store.objectPriceSettings.tier ?? .standard) }
    private var inObject: Bool { store.activeProjectID != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let quote { sumLine(quote) }
                if inObject {
                    tierCard
                    if networks { networksCard; roughCard } else { roughCard; networksCard }
                    logisticsCard
                }
                if let quote { groupsCard(quote) }
                ownCard
                PriceCityRow()
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Что вошло").pageTitleMode()
        .helperScreen("Что вошло в смету")
        .task(id: store.quoteKey) { quote = store.objectQuote() }
        .sheet(isPresented: $adding) { AddOwnWorkSheet() }
    }

    private func change(_ edit: (inout ObjectPriceSettings) -> Void) {
        var next = settings
        edit(&next)
        store.objectPriceSettings = next
        Haptics.selection()
    }

    private func toggle(_ key: WritableKeyPath<ObjectPriceSettings, Bool?>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: key] ?? false }, set: { value in change { $0[keyPath: key] = value } })
    }

    private func sumLine(_ quote: RepairQuote) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Сейчас").font(.headline).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text(MoneyText.short(quote.total.typical)).maketFont(28, .semibold, relativeTo: .title, digits: true).foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: quote.total.typical))
        }
        .maketHero()
    }

    private var tierCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Какой ремонт", inCard: true)
            MaketSegments(selection: Binding(get: { settings.tier ?? .standard }, set: { tier in change { $0.tier = tier } }),
                          items: WorkTier.allCases.map { ($0, $0.title, nil) }, fill: true)
            note((settings.tier ?? .standard).plainDetail)
        }
        .padding(16).softCard()
    }

    private func note(_ text: String) -> some View {
        Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var roughCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Черновые работы", isOn: toggle(\.includeRough)).font(.body.weight(.semibold)).frame(minHeight: 44)
            note("Демонтаж, грунтовка, штукатурка, стяжка, гидроизоляция и шпаклёвка — по работам каждой комнаты.")
        }
        .padding(16).softCard()
    }

    /// Электрика и сантехника: по сохранённой схеме или примерно, по площади.
    private var networksCard: some View {
        let scheme = store.objectPriceSettings.networks != nil
        return VStack(alignment: .leading, spacing: 6) {
            Toggle("Электрика", isOn: toggle(\.includeElectrics)).font(.body.weight(.semibold)).frame(minHeight: 44)
            if settings.includeElectrics == true {
                Toggle("Отдельно штроба, кабель и подрозетник", isOn: toggle(\.electricItemized)).font(.subheadline).frame(minHeight: 44)
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            Toggle("Сантехника", isOn: toggle(\.includePlumbing)).font(.body.weight(.semibold)).frame(minHeight: 44)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PriceMarkTag(scheme ? .scheme : .rough)
                note(scheme ? "точки и трубы — как на ней" : Self.lightsNote(store))
            }
            PlaceLink(place: .networks) { Text("Электрика и трубы").font(.subheadline.weight(.semibold)).maketWordLink() }
                .frame(minHeight: 44)
        }
        .padding(16).softCard()
    }

    /// «Светильники: 14 — считаем по площади…»: откуда взялось количество, пока своей схемы нет.
    private static func lightsNote(_ store: AppStore) -> String {
        let lights = ElectricPlanner.lightsCount(store.floorPlans.map { ($0, $0.chosenProposal) })
        guard lights > 0 else { return "точки посчитаны по площади и мебели" }
        return String(format: "светильники: %lld — по площади. Свои — в «Электрике и трубах»".tr, lights)
    }

    private var logisticsCard: some View {
        let current = settings.logisticsSettings(floor: store.passport.floor)
        return VStack(alignment: .leading, spacing: 10) {
            Toggle("Подъём материалов и вывоз мусора", isOn: toggle(\.includeLogistics)).font(.body.weight(.semibold)).frame(minHeight: 44)
            if settings.includeLogistics == true {
                Stepper(value: Binding(get: { current.floor }, set: { floor in change { $0.floor = floor } }), in: 1...60) {
                    Text(String(format: "Этаж: %lld".tr, current.floor)).monospacedDigit()
                }
                Toggle("Грузовой лифт", isOn: Binding(get: { current.lift }, set: { on in change { $0.freightLift = on } }))
                Text("Чем вывозить мусор").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                MaketSegments(selection: Binding(get: { current.transport }, set: { way in change { $0.debrisTransport = way } }),
                              items: DebrisTransport.allCases.map { ($0, $0.title, nil) }, fill: true)
                note(EstimatePriceSettingsCard.transportNote(current.transport))
                Label(QuietHours.note(city: store.userRegion?.city, address: store.passport.address).tr, systemImage: "speaker.wave.2")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.subheadline)
        .padding(16).softCard()
    }

    private func groupsCard(_ quote: RepairQuote) -> some View {
        QuoteGroupsCard(quote: quote, scheme: store.objectPriceSettings.networks != nil)
    }

    // MARK: Свои работы

    private var ownCard: some View {
        let works = store.ownWorks
        return VStack(alignment: .leading, spacing: 6) {
            SectionHeader("Свои работы", inCard: true)
            if works.isEmpty { note("Чего не хватает — впишите: работа встанет в смету, график и бюджет.") }
            ForEach(works) { work in ownRow(work) }
            MaketButton(title: "Добавить свою работу", icon: "plus", primary: false, fill: true) { adding = true }.padding(.top, 6)
        }
        .padding(16).softCard()
    }

    private func ownRow(_ work: ObjectOwnWork) -> some View {
        let rate = work.code.flatMap { WorksPriceBook.rate($0) }
        let price = (rate?.typical ?? work.labor ?? 0) + (work.material ?? 0)
        let place = work.room.flatMap { id in store.floorPlans.first { $0.id == id }?.name.tr } ?? "Весь объект".tr
        return HStack(spacing: 0) {
            PriceRow(work.title, detail: place + " · " + CalculationEngine.format(work.quantity) + " " + work.unit.trUnit(work.quantity), sum: price * work.quantity, separator: false)
            Button {
                withAnimation(.snappy) { store.removeOwnWork(work.id) }
                UndoCenter.shared.deleted("Работа убрана из сметы".tr) { store.putOwnWork(work) }
            } label: { Image(systemName: "trash").font(.body.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 48).contentShape(Rectangle()) }
                .accessibilityLabel(Text(String(format: "Убрать: %@".tr, work.title.tr)))
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// «Добавить свою работу» в смету комнат: из прайса или новая, в комнату или на весь объект. `rate` — из строки прайса.
struct AddOwnWorkSheet: View {
    @EnvironmentObject private var store: AppStore
    var rate: WorkRate? = nil

    var body: some View {
        OwnWorkSheet(rooms: store.floorPlans, rate: rate) { rate, count, room in
            let work = ObjectOwnWork.priced(rate, quantity: count, room: room)
            guard store.putOwnWork(work) else { return false }
            UndoCenter.shared.offer("Добавлено в смету") { store.removeOwnWork(work.id) }
            return true
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers

// MARK: - «Откуда цены» и «Прайс работ»

/// Чьи цены в сметах — для мест, где экраны не меняются (студия): касание открывает «Откуда цены» окном.
struct PriceRegionChip: View {
    @EnvironmentObject private var store: AppStore
    @State private var explain = false

    var body: some View {
        Button { Haptics.tap(); explain = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse").font(.footnote.weight(.semibold))
                Text(store.priceCity.note).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 44)
            .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityHint(Text("Откуда цены"))
        .sheet(isPresented: $explain) { PlaceWindow(.priceSources) }
    }
}

/// «Откуда цены»: чей город, насколько работы дешевле московских, своя поправка, обновить, что подорожало и «Прайс работ».
struct PriceSourcesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var own = RegionPriceFactor.userOverride != nil
    @State private var value = RegionPriceFactor.userOverride ?? 1
    @State private var updating = false

    private var table: Double { RegionPriceFactor.pair(regionName: store.userRegion?.region, city: store.userRegion?.city).labor }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                cityCard
                if store.priceCity.isChosen { coverageCard }
                if let news = store.priceAlert {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader("Что подорожало", inCard: true)
                        Text(news.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        Button("Понятно") { withAnimation(.snappy) { store.priceAlert = nil } }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet).frame(minHeight: 44)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                }
                factorBlock
                MaketActionGroup { PlaceRow(.priceList, "list.bullet.rectangle", "Прайс работ", "все цены за работу и ваши", clip: "calc", last: true) }
                Text(RegionPriceFactor.explanation.tr).captionStyle()
            }
            .padding(20)
            .readableWidth()
        }
        .refreshable { await update() }
        .maketPinned { PrimaryButton(title: updating ? "Обновляем…" : "Обновить цены", icon: "arrow.clockwise") { Task { await update() } }.disabled(updating) }
        .screenBackground()
        .pageTitle("Откуда цены")
        .helperScreen("Откуда цены", details: store.priceCity.note)
        .onChange(of: own) { _, on in store.setRegionPriceOverride(on ? value : nil) }
        .onChange(of: value) { _, v in if own { store.setRegionPriceOverride(v) } }
    }

    private var cityCard: some View {
        PlaceLink(place: .city) {
            HStack(spacing: 12) {
                GradientIconTile("mappin.and.ellipse", size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.priceCity.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(store.priceCity.isChosen ? RegionPriceFactor.comparison(table) : "без города считаем по ценам Москвы".tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(store.priceCity.button.tr).font(.subheadline.weight(.semibold)).maketWordLink()
            }
            .padding(16).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .softCard()
    }

    /// Сколько цен работ — вашего города, а сколько пока средние: видно, насколько смете можно верить.
    private var coverageCard: some View {
        let found = WorksPriceBook.coverage(factor: store.objectLaborFactor, overrides: store.workPriceOverrides)
        return VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: String(format: "%lld из %lld цен — вашего города".tr, found.city, found.all)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if found.own > 0 { Text(verbatim: String(format: "Ваших цен: %lld".tr, found.own)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
            Text(found.city < found.all ? "Остальные — средние с поправкой на город." : "Все цены работ найдены в вашем городе.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            GeometryReader { box in
                Capsule().fill(Theme.track)
                Capsule().fill(Theme.fill).frame(width: found.share > 0 ? max(8, box.size.width * found.share) : 0)
            }
            .frame(height: 8).accessibilityHidden(true)
            PriceSourceNote()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    /// Линейка в процентах от московских цен. Сдвинули — поправка ваша; «Как в городе» возвращает таблицу.
    private var factorBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            MaketRulerPicker(title: "Поправка на работы", value: percent, scale: RulerScale(low: -50, high: 50, step: 1, major: 10), text: { PriceListText.percent($0) }, mark: { PriceListText.percent($0) })
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: (own ? "ваша".tr : (store.projectCityOrNil == nil ? "город не выбран" : "по вашему городу").tr) + ": " + RegionPriceFactor.comparison(own ? value : table)).font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if own { MaketLink("Как в городе") { withAnimation(.snappy) { own = false; value = table } } }
            }
            .padding(.horizontal, 4)
        }
    }

    private var percent: Binding<Double> {
        Binding(get: { (((own ? value : table) - 1) * 100).rounded() }, set: { value = 1 + $0 / 100; own = true })
    }

    private func update() async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        if let text = await store.pullPrices() { UndoCenter.shared.saved(text) }
    }
}

/// «Прайс работ»: цены за работу без материалов по этапам ремонта — обычная, города или ваша. Правка строки, своя работа,
/// «+10 % ко всем», поправка мастеров, таблица (Excel, Numbers).
struct WorksPriceListView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var overrides = WorkPriceOverrides.all
    @State private var custom = WorksPriceBook.customRates
    @State private var editing: WorkRate?
    @State private var importing = false
    @State private var exportFile: SharedFile?
    @State private var confirmReset = false
    /// Поправка ко всем ценам, %: пока не нажали «Применить», цены прежние.
    @State private var shift = 0.0
    @State private var message: String?
    @State private var adding = false
    /// «Добавить в смету» у своей работы.
    @State private var toEstimate: WorkRate?

    /// Коэффициент работ объекта: свой для объекта → свой на iPhone → таблица региона.
    private var factor: Double { store.objectLaborFactor }
    /// Цены — для того ремонта, который выбран в объекте: те же, что в смете.
    private var tier: WorkTier { store.objectPriceSettings.tier ?? .standard }
    private var materials: Double { RegionPriceFactor.materials(regionName: store.userRegion?.region, city: store.userRegion?.city) * tier.materialFactor }

    private var groups: [(stage: WorkStage, rates: [WorkRate])] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let rates = WorksPriceBook.base + custom
        let found = query.isEmpty ? rates : rates.filter { $0.title.tr.localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query) }
        return WorksPriceBook.grouped(found)
    }

    var body: some View {
        MaketList {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Цены за работу, без материалов").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Своя цена заменяет обычную во всех сметах. Нажмите на работу, чтобы вписать свою.")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    PriceCityRow(plain: true)
                    if tier != .standard {
                        Text((tier == .premium ? "Цены для дорогого ремонта" : "Цены для простого ремонта").tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                    if ownCount > 0 {
                        Text(String(format: "Ваших цен: %lld".tr, ownCount)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                }
                .padding(.vertical, 4)
                Button { adding = true } label: { Label("Добавить свою работу", systemImage: "plus").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
            }
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    MaketRulerPicker(title: "Все цены сразу", value: $shift, scale: RulerScale(low: -50, high: 100, step: 1, major: 10), text: { PriceListText.percent($0) }, mark: { PriceListText.percent($0) }, fill: .clear)
                        .padding(.horizontal, -16)
                    if shift != 0 {
                        MaketButton(title: String(format: "Применить: %@".tr, PriceListText.words(1 + shift / 100)), icon: "checkmark", primary: true, fill: true) {
                            scale(1 + shift / 100)
                            withAnimation(.snappy) { shift = 0 }
                        }
                    } else {
                        Text("Ваша бригада берёт дороже или дешевле обычного — сдвиньте линейку.").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 6)
            }
            ForEach(groups, id: \.stage) { group in
                Section {
                    ForEach(group.rates) { rate in
                        let price = WorksPriceBook.price(rate.id, tier: tier, factor: factor, overrides: overrides)
                        WorkRateRow(rate: rate, price: price, own: overrides[rate.id], materials: materials, objectOnly: store.objectPriceSettings.overrideMap[rate.id] != nil,
                                    edit: { Haptics.tap(); editing = rate }, nudge: { up in nudge(rate, from: price.value, up: up) })
                        if rate.custom == true {
                            Button { Haptics.tap(); toEstimate = rate } label: {
                                Label("Добавить в смету", systemImage: "plus.square.on.square").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .accessibilityLabel(Text(String(format: "Добавить в смету: %@".tr, rate.title.tr)))
                        }
                    }
                } header: {
                    Label(group.stage.title.tr, systemImage: group.stage.icon)
                }
            }
            if groups.isEmpty { MaketEmptyState.nothingFound(search) }
            Section {
                Text(WorksPriceBook.baseLabel.tr + " · " + "работа без материалов, «от и до» — от недорогих до дорогих мастеров.".tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Найти работу"))
        .pageTitle("Прайс работ")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { importing = true } label: { Label("Загрузить таблицу", systemImage: "square.and.arrow.down") }
                    Button { exportCSV() } label: { Label("Отправить таблицей", systemImage: "square.and.arrow.up") }
                    if overrides.keys.contains(where: { WorksPriceBook.rate($0) != nil }) {
                        Divider()
                        Button(role: .destructive) { confirmReset = true } label: { Label("Сбросить все мои цены", systemImage: "arrow.counterclockwise") }
                    }
                } label: { MaketMoreLabel() }
                .accessibilityLabel(Text("Действия с прайсом"))
            }
        }
        .sheet(item: $editing) { rate in WorkRateEditor(rate: rate, factor: factor, tier: tier) { reload() } }
        .sheet(isPresented: $adding, onDismiss: reload) { NewPriceWorkSheet() }
        .sheet(item: $toEstimate) { AddOwnWorkSheet(rate: $0) }
        .sheet(item: $exportFile) { file in ActivityShareSheet(items: [file.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in importCSV(result) }
        .confirmationDialog("Сбросить все ваши цены?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Сбросить все", role: .destructive) {
                let mine = WorkPriceOverrides.all, before = store.objectPriceSettings
                WorkPriceOverrides.removeAll()
                // Цены строк полной сметы («Своя цена» в смете дома) остаются: их сбрасывают в самой смете.
                var settings = store.objectPriceSettings
                let kept = (settings.overrides ?? []).filter { WorksPriceBook.rate($0.code) == nil }
                settings.overrides = kept.isEmpty ? nil : kept
                store.objectPriceSettings = settings
                store.objectWillChange.send()
                reload()
                Haptics.success()
                let store = store, object = store.activeProjectID
                UndoCenter.shared.offer("Свои цены сброшены") {
                    WorkPriceOverrides.all = mine
                    // Объект успели сменить — его цены не трогаем: у них свои настройки.
                    if store.activeProjectID == object { store.objectPriceSettings = before }
                    store.objectWillChange.send()
                    reload()
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Сметы снова посчитаются по обычным ценам и ценам города.")
        }
        .alert("Прайс работ", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Понятно") { message = nil }
        } message: { Text(message ?? "") }
        .onAppear { reload() }
    }

    /// Ваши цены: общие и поверх — цены этого объекта.
    private func reload() {
        overrides = store.workPriceOverrides
        custom = WorksPriceBook.customRates
    }

    private var ownCount: Int { overrides.keys.filter { WorksPriceBook.rate($0) != nil }.count }

    /// «−» и «+» в строке: цена становится вашей. Где цена задана только для этого объекта — меняется она.
    private func nudge(_ rate: WorkRate, from price: Double, up: Bool) {
        Haptics.selection()
        let object = store.objectPriceSettings.overrideMap[rate.id]
        var item = object ?? WorkPriceOverrides.all[rate.id] ?? WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil)
        item.labor = WorksPriceBook.nudged(price, up: up)
        item.share = nil
        store.setWorkPrice(item, objectOnly: object != nil)
        reload()
    }

    /// Все цены сразу — с «Отменить»: вернутся и те, что вы вписывали сами.
    private func scale(_ k: Double) {
        let old = WorkPriceOverrides.all
        WorkPriceOverrides.scaleAll(by: k)
        store.objectWillChange.send()
        reload()
        Haptics.success()
        let percent = Int(((k - 1) * 100).rounded())
        let text = percent > 0 ? String(format: "Цены подняты на %lld %%".tr, percent) : "Цены работ изменены".tr
        UndoCenter.shared.offer(text) {
            WorkPriceOverrides.all = old
            store.objectWillChange.send()
            reload()
        }
    }

    private func exportCSV() {
        let text = store.exportWorkPricesCSV()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(CSVTable.fileName("Прайс работ".tr) + ".csv")
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            exportFile = SharedFile(url: url)
        } catch {
            message = "Не удалось сохранить таблицу".tr
        }
    }

    private func importCSV(_ result: Result<URL, Error>) {
        guard let url = try? result.get() else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        NikaEyes.shared.saw(url)
        guard let data = try? Data(contentsOf: url), data.count < 25_000_000, let text = FileWords.words(data, ext: url.pathExtension.lowercased()) else {
            message = "Не удалось прочитать файл. Подойдут Excel (.xlsx), CSV или текст.".tr
            return
        }
        let applied = store.importWorkPrices(text)
        guard applied.prices + applied.added > 0 else {
            message = "В файле нет строк с ценой. Нужны колонки «код;работа;ед.;цена;заметка» или «работа;цена».".tr
            return
        }
        reload()
        Haptics.success()
        var text2 = String(format: "Цен из файла: %lld".tr, applied.prices)
        let added = applied.added
        if added > 0 {
            // По‑русски — с числом: «1 строка — добавлена как своя работа», «5 строк — добавлены как свои работы».
            let rows = ShoppingText.plural(added, "строка", "строки", "строк")
            let verb = ShoppingText.plural(added, "добавлена как своя работа", "добавлены как свои работы", "добавлены как свои работы")
            let notFound = AppLanguage.isRussian
                ? "Не найдено в справочнике: \(added) \(rows) — \(verb)"
                : String(format: "Не найдено в справочнике: %lld строк — добавлены как свои работы".tr, added)
            text2 += "\n" + notFound
        }
        message = text2
    }
}

/// Слова поправок: «+10 %», «на 10 % дороже».
enum PriceListText {
    static func percent(_ value: Double) -> String {
        let number = Int(value.rounded())
        return (number > 0 ? "+" : number < 0 ? "−" : "") + "\(abs(number))\u{00A0}%"
    }

    static func words(_ k: Double) -> String {
        let percent = Int(((k - 1) * 100).rounded())
        if percent == 0 { return "как сейчас".tr }
        return String(format: (percent > 0 ? "на %lld %% дороже" : "на %lld %% дешевле").tr, abs(percent))
    }
}

/// Строка прайса: работа, «от и до», справа цена между «−» и «+». Касание названия — вписать точную.
struct WorkRateRow: View {
    let rate: WorkRate
    let price: WorksPriceBook.Resolved
    let own: WorkPriceOverride?
    /// Поправка материалов: город и уровень ремонта.
    var materials = 1.0
    /// Своя цена задана только для этого объекта.
    var objectOnly = false
    let edit: () -> Void
    let nudge: (Bool) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rate.title.tr).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
                    if objectOnly && price.source == .user {
                        Text("цена этого объекта").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                    } else if price.source != .guide {
                        PriceMarkTag(price.source == .user ? .own : .city)
                    }
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Указать свою цену"))
            HStack(spacing: 0) {
                key("minus", "Дешевле") { nudge(false) }
                Button(action: edit) {
                    Text(verbatim: CalculationEngine.format(price.value.rounded())).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width: 60, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHidden(true)
                key("plus", "Дороже") { nudge(true) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func key(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.callout.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.88))
        .accessibilityLabel(Text(verbatim: label.tr + ": " + rate.title.tr))
        .accessibilityValue(Text(verbatim: MoneyText.full(price.value)))
    }

    private var detail: String {
        var parts = [rate.unitLabel.tr]
        if price.source != .user, price.high > price.low {
            parts.append(CalculationEngine.money(price.low) + " – " + CalculationEngine.money(price.high))
        }
        if let material = own?.material ?? rate.material.map({ $0 * (rate.custom == true ? 1 : materials) }), material > 0 {
            parts.append(String(format: "материалы ≈ %@".tr, CalculationEngine.money(material)))
        }
        return parts.joined(separator: " · ")
    }
}

/// Своя цена одной работы: работа и (если нужно) материалы за единицу, заметка; «Сбросить к рыночной».
struct WorkRateEditor: View {
    @EnvironmentObject private var store: AppStore
    let rate: WorkRate
    let factor: Double
    let tier: WorkTier
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var laborText = ""
    @State private var materialText = ""
    @State private var note = ""
    /// Цена только для этого объекта (поверх общих цен).
    @State private var objectOnly = false
    @State private var existing: WorkPriceOverride?
    @State private var loaded = false
    @FocusState private var focused: Bool

    init(rate: WorkRate, factor: Double, tier: WorkTier = .standard, changed: @escaping () -> Void = {}) {
        self.rate = rate
        self.factor = factor
        self.tier = tier
        self.changed = changed
    }

    /// Своя цена объекта важнее общих цен.
    private func load() {
        guard !loaded else { return }
        loaded = true
        let objectPrice = store.objectPriceSettings.overrideMap[rate.id]
        let own = objectPrice ?? WorkPriceOverrides.all[rate.id]
        existing = own
        objectOnly = objectPrice != nil
        laborText = own?.labor.map { CalculationEngine.inputText($0) } ?? ""
        materialText = own?.material.map { CalculationEngine.inputText($0) } ?? ""
        note = own?.note ?? ""
    }

    private var guide: WorksPriceBook.Resolved { WorksPriceBook.price(rate.id, tier: tier, factor: factor) }
    /// «+10 % ко всем» действует и на эту работу: цену с поправкой показываем в пустом поле.
    private var shifted: String? {
        guard let existing, existing.labor == nil, existing.share != nil else { return nil }
        return CalculationEngine.inputText(WorksPriceBook.price(rate.id, tier: tier, factor: factor, overrides: [rate.id: existing]).value.rounded())
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    LabeledContent("Обычная цена", value: CalculationEngine.money(guide.value) + " " + rate.unitLabel.tr)
                    if guide.high > guide.low {
                        LabeledContent("От и до", value: CalculationEngine.money(guide.low) + " – " + CalculationEngine.money(guide.high))
                    }
                } header: {
                    Text(rate.title.tr)
                } footer: {
                    Text(guide.source == .market ? "цены города".tr : WorksPriceBook.baseLabel.tr)
                }
                Section {
                    TextField("Ваша цена", text: $laborText, prompt: shifted.map { Text(verbatim: $0) }).keyboardType(.decimalPad).focused($focused)
                    TextField(String(format: "Материалы за ед., %@".tr, CalculationEngine.currencySymbol), text: $materialText).keyboardType(.decimalPad)
                    TextField("Заметка", text: $note)
                    if store.activeProjectID != nil { Toggle("Только для этого объекта", isOn: $objectOnly) }
                } header: {
                    Text(String(format: "Работа за ед., %@".tr, CalculationEngine.currencySymbol) + " · " + rate.unitLabel.tr)
                } footer: {
                    Text("Пустое поле — обычная цена или цена города.")
                }
                if existing != nil || rate.custom == true {
                    Section {
                        if existing != nil {
                            Button("Вернуть обычную цену", role: .destructive) {
                                // Убираем цену там, где она сохранена (а не по положению переключателя).
                                store.setWorkPrice(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil),
                                                   objectOnly: store.objectPriceSettings.overrideMap[rate.id] != nil)
                                changed()
                                dismiss()
                            }
                        }
                        if rate.custom == true {
                            Button("Удалить свою работу", role: .destructive) {
                                removeOwn()
                            }
                        }
                    }
                }
            }
            .pageTitle("Своя цена")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Сохранить") { save() } }
            }
            .onAppear { load(); focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    /// Своя работа уходит вместе с ценой — и возвращается с ней по «Отменить».
    private func removeOwn() {
        let store = self.store, changed = self.changed, rate = self.rate, rates = WorksPriceBook.customRates
        let place = rates.firstIndex { $0.id == rate.id } ?? rates.count
        let price = WorkPriceOverrides.all[rate.id], objectPrice = store.objectPriceSettings.overrideMap[rate.id]
        let empty = WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil)
        WorksPriceBook.customRates = rates.filter { $0.id != rate.id }
        store.setWorkPrice(empty, objectOnly: true)
        store.setWorkPrice(empty)
        changed()
        dismiss()
        UndoCenter.shared.deleted("Работа удалена".tr) {
            // Только она: новые цены и работы, вписанные с тех пор, остаются.
            var rates = WorksPriceBook.customRates
            if !rates.contains(where: { $0.id == rate.id }) { rates.insert(rate, at: min(place, rates.count)) }
            WorksPriceBook.customRates = rates
            if let price { store.setWorkPrice(price) }
            if let objectPrice { store.setWorkPrice(objectPrice, objectOnly: true) }
            store.objectWillChange.send()
            changed()
        }
    }

    private func save() {
        let labor = CalculationEngine.parse(laborText).flatMap { $0 >= 0 ? $0 : nil }
        let material = CalculationEngine.parse(materialText).flatMap { $0 >= 0 ? $0 : nil }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: labor, material: material, note: text.isEmpty ? nil : text,
                                     share: labor == nil ? existing?.share : nil)
        // «Для всех объектов» вместо цены объекта: цена объекта убирается, иначе перекрывала бы новую. Наоборот — общая
        // цена остаётся: ею считают другие объекты.
        if let existing, !objectOnly, store.objectPriceSettings.overrideMap[rate.id] != nil {
            store.setWorkPrice(WorkPriceOverride(code: existing.code, title: existing.title, unit: existing.unit, labor: nil, material: nil), objectOnly: true)
        }
        store.setWorkPrice(item, objectOnly: objectOnly)
        Haptics.success()
        changed()
        dismiss()
    }
}

/// «Добавить свою работу» в прайс: название, единица, цена.
struct NewPriceWorkSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var unit = "м²"
    @State private var priceText = ""
    @State private var failed = false
    @FocusState private var focused: String?

    private var price: Double { CalculationEngine.parse(priceText) ?? 0 }
    private var problem: String? {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Впишите название работы" : price > 0 ? nil : "Впишите цену"
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Например: монтаж тёплого плинтуса", text: $title, axis: .vertical).focused($focused, equals: "title")
                    Picker("Единица", selection: $unit) { ForEach(OwnWorkSheet.units, id: \.self) { Text($0.tr).tag($0) } }
                    TextField(String(format: "Цена за %@, ₽".tr, unit.tr), text: $priceText).keyboardType(.decimalPad).focused($focused, equals: "price")
                } footer: { Text(failed ? "Не получилось добавить. Проверьте название, цену и количество." : "Работа без материалов. Потом её можно добавить в смету комнаты или всего объекта.") }
            }
            .maketPinned {
                PrimaryButton(title: "Добавить", icon: "plus") {
                    if store.addPriceWork(title, unit: unit, price: price) != nil { Haptics.success(); dismiss() } else { failed = true }
                }
                .maketDisabled(problem, dims: false)
            }
            .pageTitle("Своя работа")
            .windowBar { dismiss() }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } }
            }
            .onAppear { focused = "title" }
        }
        .presentationDetents([.medium, .large])
    }
}

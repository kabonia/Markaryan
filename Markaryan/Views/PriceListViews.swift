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
                Image(systemName: "mappin.and.ellipse").font(.footnote.weight(.bold))
                Text(store.priceCity.note).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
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
                if store.priceCity.isChosen { PriceSourceNote().padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard() }
                if let news = store.priceAlert {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader("Что подорожало", inCard: true)
                        Text(news.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        Button("Понятно") { withAnimation(.snappy) { store.priceAlert = nil } }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet).frame(minHeight: 44)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                }
                factorCard
                MaketActionGroup { PlaceRow(.priceList, "list.bullet.rectangle", "Прайс работ", "все цены за работу и ваши", clip: "calc", last: true) }
                Text(RegionPriceFactor.explanation.tr).captionStyle()
            }
            .padding(20)
            .readableWidth()
        }
        .refreshable { await update() }
        .maketPinned { PrimaryButton(title: updating ? "Обновляем…" : "Обновить цены", icon: "arrow.clockwise") { Task { await update() } }.disabled(updating) }
        .screenBackground()
        .navigationTitle("Откуда цены").navigationBarTitleDisplayMode(.inline)
        .helperScreen("Откуда цены", details: store.priceCity.note)
        .onChange(of: own) { _, on in store.setRegionPriceOverride(on ? value : nil) }
        .onChange(of: value) { _, v in if own { store.setRegionPriceOverride(v) } }
    }

    private var cityCard: some View {
        PlaceLink(place: .city) {
            HStack(spacing: 12) {
                GradientIconTile("mappin.and.ellipse", size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.priceCity.title).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    Text(store.priceCity.isChosen ? RegionPriceFactor.comparison(table) : "без города считаем по ценам Москвы".tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(store.priceCity.button.tr).font(.subheadline.weight(.bold)).maketWordLink()
            }
            .padding(16).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .softCard()
    }

    private var factorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $own.animation(.snappy)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Своя поправка").font(.body.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("если мастера у вас берут дороже или дешевле").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            if own {
                Text(RegionPriceFactor.comparison(value)).font(.headline).foregroundStyle(Theme.ink)
                Slider(value: $value, in: 0.5...1.5, step: 0.05).tint(Theme.fill)
                    .accessibilityLabel(Text("Своя поправка")).accessibilityValue(Text(RegionPriceFactor.comparison(value)))
            }
        }
        .padding(16).softCard()
    }

    private func update() async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        if let text = await store.pullPrices() { UndoCenter.shared.saved(text) }
    }
}

/// «Прайс работ»: цены за работу без материалов по этапам ремонта — обычная, города или ваша. Правка строки, своя работа,
/// «+10 % ко всем», поправка бригады, таблица (Excel, Numbers).
struct WorksPriceListView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var overrides = WorkPriceOverrides.all
    @State private var custom = WorksPriceBook.customRates
    @State private var editing: WorkRate?
    @State private var importing = false
    @State private var exportFile: SharedFile?
    @State private var confirmReset = false
    @State private var crewSheet = false
    @State private var message: String?
    @State private var adding = false
    /// «Добавить в смету» у своей работы.
    @State private var toEstimate: WorkRate?

    /// Коэффициент работ объекта: свой для объекта → свой на iPhone → таблица региона.
    private var factor: Double { store.objectLaborFactor }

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
                    if !overrides.isEmpty {
                        Text(String(format: "Ваших цен: %lld".tr, overrides.keys.filter { WorksPriceBook.rate($0) != nil }.count)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                }
                .padding(.vertical, 4)
                Button { adding = true } label: { Label("Добавить свою работу", systemImage: "plus").font(.body.weight(.bold)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
                Button { scale(1.1) } label: { Label("+10 % ко всем", systemImage: "arrow.up.right").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
            }
            ForEach(groups, id: \.stage) { group in
                Section {
                    ForEach(group.rates) { rate in
                        Button { Haptics.tap(); editing = rate } label: {
                            WorkRateRow(rate: rate, price: WorksPriceBook.price(rate.id, factor: factor, overrides: overrides), own: overrides[rate.id],
                                        objectOnly: store.objectPriceSettings.overrideMap[rate.id] != nil)
                        }
                        .buttonStyle(.plain)
                        if rate.custom == true {
                            Button { Haptics.tap(); toEstimate = rate } label: {
                                Label("Добавить в смету", systemImage: "plus.square.on.square").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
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
        .searchable(text: $search, prompt: Text("Штукатурка, плитка, розетка…"))
        .navigationTitle("Прайс работ").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { crewSheet = true } label: { Label("Бригада дороже или дешевле", systemImage: "person.2") }
                    Divider()
                    Button { importing = true } label: { Label("Загрузить таблицу", systemImage: "square.and.arrow.down") }
                    Button { exportCSV() } label: { Label("Отправить таблицей", systemImage: "square.and.arrow.up") }
                    if overrides.keys.contains(where: { WorksPriceBook.rate($0) != nil }) {
                        Divider()
                        Button(role: .destructive) { confirmReset = true } label: { Label("Сбросить все мои цены", systemImage: "arrow.counterclockwise") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel(Text("Действия с прайсом"))
            }
        }
        .sheet(item: $editing) { rate in WorkRateEditor(rate: rate, factor: factor) { reload() } }
        .sheet(isPresented: $adding, onDismiss: reload) { NewPriceWorkSheet() }
        .sheet(item: $toEstimate) { AddOwnWorkSheet(rate: $0) }
        .sheet(isPresented: $crewSheet) { CrewFactorSheet { k in scale(k) } }
        .sheet(item: $exportFile) { file in ActivityShareSheet(items: [file.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in importCSV(result) }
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

    /// Все цены сразу — с «Отменить»: вернутся и те, что вы вписывали сами.
    private func scale(_ k: Double) {
        let old = WorkPriceOverrides.all
        WorkPriceOverrides.scaleAll(by: k, regionFactor: factor)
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
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) else {
            message = "Не удалось прочитать файл".tr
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

/// Строка прайса: работа, «от и до» и цена «за м²»; своя цена — с меткой «ваша цена».
struct WorkRateRow: View {
    let rate: WorkRate
    let price: WorksPriceBook.Resolved
    let own: WorkPriceOverride?
    /// Своя цена задана только для этого объекта.
    var objectOnly = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(rate.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(MoneyText.full(price.value)).font(.body.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                if objectOnly && price.source == .user {
                    Text("цена этого объекта").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                } else {
                    PriceMarkTag(price.source == .user ? .own : (price.source == .market ? .city : .guide))
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Указать свою цену"))
    }

    private var detail: String {
        var parts = [rate.unitLabel.tr]
        if price.source != .user, price.high > price.low {
            parts.append(CalculationEngine.money(price.low) + " – " + CalculationEngine.money(price.high))
        }
        if let material = own?.material ?? rate.material, material > 0 {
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

    init(rate: WorkRate, factor: Double, changed: @escaping () -> Void = {}) {
        self.rate = rate
        self.factor = factor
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

    private var guide: WorksPriceBook.Resolved { WorksPriceBook.price(rate.id, factor: factor) }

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
                    TextField("Ваша цена", text: $laborText).keyboardType(.decimalPad).focused($focused)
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
                                keepForUndo(rate)
                                WorksPriceBook.customRates = WorksPriceBook.customRates.filter { $0.id != rate.id }
                                store.setWorkPrice(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil), objectOnly: true)
                                store.setWorkPrice(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil))
                                changed()
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Своя цена").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() } }
            }
            .onAppear { load(); focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    /// До удаления своей работы: «Отменить» вернёт её вместе с ценами — общей и этого объекта.
    private func keepForUndo(_ rate: WorkRate) {
        let store = store, changed = changed, object = store.activeProjectID
        let common = WorkPriceOverrides.all[rate.id], local = store.objectPriceSettings.overrideMap[rate.id]
        UndoCenter.shared.deleted("Своя работа удалена".tr) {
            if !WorksPriceBook.customRates.contains(where: { $0.id == rate.id }) { WorksPriceBook.customRates += [rate] }
            if let common { store.setWorkPrice(common) }
            if let local, store.activeProjectID == object { store.setWorkPrice(local, objectOnly: true) }
            store.objectWillChange.send()
            changed()
        }
    }

    private func save() {
        let labor = CalculationEngine.parse(laborText).flatMap { $0 >= 0 ? $0 : nil }
        let material = CalculationEngine.parse(materialText).flatMap { $0 >= 0 ? $0 : nil }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: labor, material: material, note: text.isEmpty ? nil : text)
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

/// «Бригада дороже или дешевле»: одна поправка на все цены.
struct CrewFactorSheet: View {
    let apply: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value = 1.0

    /// «на 15 % дороже».
    static func words(_ k: Double) -> String {
        let percent = Int(((k - 1) * 100).rounded())
        if percent == 0 { return "как сейчас".tr }
        return String(format: (percent > 0 ? "на %lld %% дороже" : "на %lld %% дешевле").tr, abs(percent))
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    Text(Self.words(value)).font(.title2.weight(.heavy)).monospacedDigit().frame(maxWidth: .infinity)
                    Slider(value: $value, in: 0.5...2, step: 0.05).tint(Theme.fill)
                        .accessibilityLabel(Text("Бригада дороже или дешевле"))
                        .accessibilityValue(Text(Self.words(value)))
                } footer: {
                    Text("Все цены работ станут вашими — с этой поправкой. Например, бригада берёт на 15 % дороже обычного.")
                }
            }
            .navigationTitle("Бригада дороже или дешевле").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Применить") { apply(value); dismiss() }.disabled(abs(value - 1) < 0.001) }
            }
        }
        .presentationDetents([.medium])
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
            .navigationTitle("Своя работа").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } }
            }
            .onAppear { focused = "title" }
        }
        .presentationDetents([.medium, .large])
    }
}

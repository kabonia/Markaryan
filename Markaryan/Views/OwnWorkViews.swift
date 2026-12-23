import SwiftUI

// MARK: - «Добавить свою работу»: из «Прайса работ» или новая
// Один лист на смету комнат, готовую смету и прайс. Новая работа сразу записывается и в прайс — второй раз её не вписывать.

struct OwnWorkSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    /// Комнаты на выбор («Кухня / Весь объект»); пусто — не спрашиваем (готовая смета дома или по документам).
    var rooms: [FloorPlan] = []
    /// Работа уже выбрана — из строки прайса.
    var rate: WorkRate? = nil
    /// Добавить: работа, количество, комната (nil — весь объект). false — не добавилась.
    let add: (WorkRate, Double, UUID?) -> Bool

    @State private var chosen: WorkRate?
    @State private var isNew = false
    @State private var title = ""
    @State private var unit = "м²"
    @State private var priceText = ""
    @State private var countText = ""
    @State private var room: UUID?
    @State private var failed = false
    @FocusState private var focused: String?

    static let units = ["м²", "пог. м", "шт.", "точка", "компл.", "рейс"]

    private var price: Double { chosen?.typical ?? CalculationEngine.parse(priceText) ?? 0 }
    private var count: Double { CalculationEngine.parse(countText) ?? 0 }
    private var picked: Bool { chosen != nil || isNew }
    private var typed: Bool { !title.isEmpty || !priceText.isEmpty || !countText.isEmpty }

    private var problem: String? {
        if !picked { return "Выберите работу или впишите новую" }
        if isNew, title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Впишите название работы" }
        if price <= 0 { return "Впишите цену" }
        if count <= 0 { return "Впишите количество" }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let chosen { chosenCard(chosen) } else if isNew { newCard } else { list }
                    if picked { countCard }
                }
                .padding(20)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .maketPinned {
                VStack(spacing: 8) {
                    if failed { Text("Не получилось добавить. Проверьте название, цену и количество.").font(.subheadline).foregroundStyle(Theme.danger) }
                    PrimaryButton(title: "Добавить в смету", icon: "plus") { save() }.maketDisabled(problem, dims: false)
                }
            }
            .screenBackground()
            .navigationTitle("Добавить свою работу").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } }
            }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(typed)
        .holdsScreen(typed)
        .onAppear {
            if chosen == nil, let rate { chosen = rate }
            // Своих работ ещё нет — выбирать не из чего: сразу «Новая работа».
            if chosen == nil, WorksPriceBook.customRates.isEmpty { isNew = true }
        }
    }

    // MARK: Из прайса

    private var list: some View {
        let rates = WorksPriceBook.customRates
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader("Из прайса", inCard: true)
                ForEach(Array(rates.enumerated()), id: \.element.id) { index, rate in
                    Button { Haptics.tap(); withAnimation(.snappy) { chosen = rate } } label: {
                        PriceRow(rate.title, text: Self.price(rate.typical, unit: rate.unit), chevron: true, separator: index < rates.count - 1)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(16).softCard()
            MaketButton(title: "Новая работа", icon: "plus", primary: false, fill: true) { withAnimation(.snappy) { isNew = true } }
        }
    }

    /// «4 500 ₽ за м²».
    static func price(_ value: Double, unit: String) -> String {
        String(format: "%@ за %@".tr, MoneyText.full(value), unit.tr)
    }

    private func chosenCard(_ rate: WorkRate) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(rate.title.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text(Self.price(rate.typical, unit: rate.unit)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if self.rate == nil {
                Button("Другая") { withAnimation(.snappy) { chosen = nil } }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        }
        .padding(16).softCard()
    }

    // MARK: Новая

    private var newCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Новая работа", inCard: true)
            TextField("Например: монтаж тёплого плинтуса", text: $title, axis: .vertical).lineLimit(1...3).focused($focused, equals: "title")
                .padding(14).fieldSurface(14, focused: focused == "title")
                .accessibilityLabel(Text("Название работы"))
            HStack(spacing: 10) {
                Text("Единица").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Picker("Единица", selection: $unit) { ForEach(Self.units, id: \.self) { Text($0.tr).tag($0) } }
                    .labelsHidden().tint(Theme.accent)
            }
            .frame(minHeight: 44)
            NumberInputField(title: String(format: "Цена за %@, ₽".tr, unit.tr), text: $priceText, id: "price", focused: $focused)
            Text("Запишем и в «Прайс работ» — в следующий раз выберете из списка.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).softCard()
    }

    private var countCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            NumberInputField(title: String(format: "Количество, %@".tr, (chosen?.unit ?? unit).tr), text: $countText, id: "count", focused: $focused)
            if !rooms.isEmpty {
                HStack(spacing: 10) {
                    Text("Где").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Picker("Где", selection: $room) {
                        Text("Весь объект").tag(UUID?.none)
                        ForEach(rooms) { Text($0.name.tr).tag(UUID?.some($0.id)) }
                    }
                    .labelsHidden().tint(Theme.accent)
                }
                .frame(minHeight: 44)
            }
            if price * count > 0 {
                HStack {
                    Text("Итого").font(.headline).foregroundStyle(Theme.ink)
                    Spacer()
                    Text(MoneyText.full(price * count)).font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                }
            }
        }
        .padding(16).softCard()
    }

    private func save() {
        focused = nil
        failed = false
        guard let rate = chosen ?? store.addPriceWork(title, unit: unit, price: price) else { failed = true; return }
        // Новая работа уже в прайсе: не добавилась в смету — повтор возьмёт её же, а не заведёт вторую.
        chosen = rate
        guard add(rate, count, room) else { failed = true; return }
        Haptics.success()
        dismiss()
    }
}

/// Своя строка готовой сметы: поправить название и сумму, убрать.
struct OwnLineSheet: View {
    @Environment(\.dismiss) private var dismiss
    let line: SmetaOwnLine
    let save: (String, Double) -> Void
    let remove: () -> Void
    @State private var name: String
    @State private var sum: String
    @FocusState private var focused: String?

    init(line: SmetaOwnLine, save: @escaping (String, Double) -> Void, remove: @escaping () -> Void) {
        self.line = line
        self.save = save
        self.remove = remove
        _name = State(initialValue: line.name)
        _sum = State(initialValue: line.sum > 0 ? CalculationEngine.inputText(line.sum) : "")
    }

    private var amount: Double { CalculationEngine.parse(sum) ?? 0 }
    /// Строки ещё нет в смете: «Добавить» у замечания.
    private var isNew: Bool { line.sum <= 0 }
    private var problem: String? {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Впишите название работы" : amount > 0 ? nil : "Впишите сумму"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("Название работы", text: $name, axis: .vertical).lineLimit(1...3).focused($focused, equals: "name")
                        .padding(14).fieldSurface(14, focused: focused == "name")
                    NumberInputField(title: "Сколько это стоит, ₽", text: $sum, id: "sum", focused: $focused)
                    if !isNew {
                        Button(role: .destructive) { remove(); dismiss() } label: { MaketButtonFace(title: "Убрать из сметы", icon: "trash", kind: .danger) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                .padding(20)
            }
            .maketPinned {
                PrimaryButton(title: isNew ? "Добавить" : "Сохранить", icon: "checkmark") { save(name, amount); Haptics.success(); dismiss() }
                    .maketDisabled(problem, dims: false)
            }
            .screenBackground()
            .navigationTitle(isNew ? "Добавить в смету" : "Своя работа").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } }
            }
            .onAppear { if isNew { focused = "sum" } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

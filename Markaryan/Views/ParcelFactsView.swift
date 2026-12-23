import SwiftUI

// MARK: - «Данные из выписки»: категория, вид использования, площадь, номер
//
// Те же поля — и когда человек вписывает сам, и когда проверяет прочитанное (ParcelExtractView). Ничего не подставляем сами:
// не выбрано — так и написано, иначе «Можно ли строить» ответит о чужом участке.

/// Поля выписки; пустое — «не выбрано».
struct ParcelFactsForm: Equatable {
    var category = ""
    var use = ""
    var area = ""
    var number = ""
    var address = ""

    static let categories = ["Земли населённых пунктов", "Земли сельскохозяйственного назначения", "Земли промышленности", "Другое"]
    static let uses = ["Для индивидуального жилищного строительства", "Для ведения личного подсобного хозяйства", "Ведение садоводства",
                       "Ведение огородничества", "Для сельскохозяйственного производства", "Другое"]

    init(_ parcel: CadastralParcel) {
        category = parcel.category ?? ""
        use = parcel.permittedUse ?? ""
        area = parcel.areaDocument.map(Self.field) ?? ""
        number = parcel.number ?? ""
        address = parcel.address ?? ""
    }

    init(_ found: ParcelExtract) {
        category = found.category ?? ""
        use = found.use ?? ""
        area = found.area.map(Self.field) ?? ""
        number = found.number ?? ""
        address = found.address ?? ""
    }

    /// Без разделителя тысяч: «1,200» прочиталось бы как 1,2 м².
    private static func field(_ value: Double) -> String {
        value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    var areaValue: Double? { CalculationEngine.parse(area).flatMap { $0 > 0 && $0.isFinite ? $0 : nil } }
    /// Вписали, но это не число.
    var areaIsWrong: Bool { !Self.clean(area).isEmpty && areaValue == nil }

    static func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func write(_ parcel: inout CadastralParcel) {
        func value(_ text: String) -> String? { let text = Self.clean(text); return text.isEmpty ? nil : text }
        parcel.category = value(category)
        parcel.permittedUse = value(use)
        parcel.areaDocument = areaValue
        parcel.cadNumber = value(number) ?? CadastralParcel.noNumber
        parcel.address = value(address)
    }
}

struct ParcelFactsFields: View {
    @Binding var form: ParcelFactsForm
    @FocusState private var focus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            choice("Категория земли", $form.category, ParcelFactsForm.categories)
            choice("Вид использования", $form.use, ParcelFactsForm.uses)
            field("Площадь по выписке, м²", "например, 600", $form.area, id: "area", keyboard: .decimalPad)
            if form.areaIsWrong { MaketDisabledReason("Впишите площадь числом: 612 или 612,5") }
            field("Кадастровый номер", "можно не вводить", $form.number, id: "number", keyboard: .numbersAndPunctuation)
            field("Адрес участка", "можно не вводить", $form.address, id: "address", keyboard: .default)
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focus = nil } } }
    }

    private func label(_ title: String) -> some View { Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }

    /// Названия длинные — выбор меню; прочитанное в выписке дословно остаётся первой строкой.
    private func choice(_ title: String, _ value: Binding<String>, _ options: [String]) -> some View {
        let now = value.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            label(title)
            Menu {
                if !now.isEmpty, !options.contains(now) { Button { } label: { Label { Text(verbatim: now) } icon: { Image(systemName: "checkmark") } } }
                ForEach(options, id: \.self) { option in
                    Button { value.wrappedValue = option } label: {
                        if option == now { Label(option.tr, systemImage: "checkmark") } else { Text(option.tr) }
                    }
                }
                if !now.isEmpty {
                    Divider()
                    Button { value.wrappedValue = "" } label: { Label("Не выбрано", systemImage: "xmark") }
                }
            } label: {
                HStack(spacing: 10) {
                    Text(verbatim: now.isEmpty ? "Выберите".tr : now.tr)
                        .font(.body.weight(.semibold)).foregroundStyle(now.isEmpty ? Theme.muted : Theme.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .fieldSurface(14)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(title.tr))
            .accessibilityValue(Text(verbatim: now.isEmpty ? "Не выбрано".tr : now.tr))
        }
    }

    private func field(_ title: String, _ hint: String, _ text: Binding<String>, id: String, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(title)
            TextField(hint.tr, text: text)
                .keyboardType(keyboard).autocorrectionDisabled().focused($focus, equals: id)
                .font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 54)
                .fieldSurface(14, focused: focus == id)
                .accessibilityLabel(Text(title.tr))
        }
    }
}

/// Лист «Данные из выписки».
struct ParcelFactsView: View {
    @Environment(\.dismiss) private var dismiss
    let parcel: CadastralParcel
    let done: (CadastralParcel) -> Void
    @State private var form: ParcelFactsForm
    @State private var limit: String
    @State private var asksLeave = false

    init(parcel: CadastralParcel, done: @escaping (CadastralParcel) -> Void) {
        self.parcel = parcel
        self.done = done
        _form = State(initialValue: ParcelFactsForm(parcel))
        _limit = State(initialValue: Self.percent(parcel))
    }

    private static func percent(_ parcel: CadastralParcel) -> String { parcel.layout?.maxCoverage.map { ParcelRules.percent($0) } ?? "" }

    private var changed: Bool { form != ParcelFactsForm(parcel) || limit != Self.percent(parcel) }
    /// Пусто — обычные 30 %.
    private var share: Double? { CalculationEngine.parse(limit).flatMap { $0 >= 1 && $0 <= 100 ? $0 / 100 : nil } }
    private var limitIsWrong: Bool { !ParcelFactsForm.clean(limit).isEmpty && share == nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Данные из выписки").screenTitleStyle().accessibilityAddTraits(.isHeader)
                        Text("Они есть в выписке ЕГРН или в договоре на участок.").captionStyle()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    CircleGlassButton("xmark", label: "Закрыть") { if changed { asksLeave = true } else { dismiss() } }
                }
                .padding(.top, 18)
                ParcelFactsFields(form: $form)
                if parcel.layout != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Сколько можно застроить, %").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        TextField("обычно 30", text: $limit)
                            .keyboardType(.numberPad).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).frame(minHeight: 54).fieldSurface(14)
                        if limitIsWrong { MaketDisabledReason("Впишите число от 1 до 100") }
                        Text("Точное число — в местных правилах застройки (ПЗЗ).").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }.disabled(form.areaIsWrong || limitIsWrong) }
        .interactiveDismissDisabled(changed)
        .confirmationDialog("Данные не сохранены", isPresented: $asksLeave, titleVisibility: .visible) {
            Button("Выйти без сохранения", role: .destructive) { dismiss() }
            Button("Остаться", role: .cancel) {}
        }
    }

    private func save() {
        var edited = parcel
        form.write(&edited)
        // Предел не трогали — и план прежней версии не переписываем.
        if limit != Self.percent(parcel) {
            let share = share
            edited.edit { $0.maxCoverage = share }
        }
        Haptics.success()
        done(edited)
        dismiss()
    }
}

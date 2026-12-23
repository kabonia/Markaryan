import SwiftUI

// MARK: - «Вписать стороны»: рулетка → чертёж участка
//
// Сначала сколько углов, потом длины по порядку. Четырёхугольник из одних сторон «гуляет», поэтому ниже — прямые углы и
// диагонали: хватает одного такого размера. Чертёж меняется на ходу; решает форму Core/ParcelShape.swift.

struct ParcelSidesView: View {
    @Environment(\.dismiss) private var dismiss
    /// Площадь по выписке: сверяем на ходу.
    let document: Double?
    let done: (ParcelPlan) -> Void

    private let first: ParcelSides
    @State private var draft: ParcelSides
    @State private var texts: [String]
    /// Диагональ «0-2» → что вписали.
    @State private var across: [String: String]
    /// Диагонали, для которых открыто поле.
    @State private var shown: [ParcelDiagonal]
    @State private var result: ParcelSides.Result = .wrong(.empty(0))
    @State private var asksLeave = false
    @FocusState private var focus: String?

    private let words = ParcelWords.app

    init(entered: ParcelSides?, plan: ParcelPlan?, document: Double?, done: @escaping (ParcelPlan) -> Void) {
        self.document = document
        self.done = done
        // Границы уже есть — поля заполнены: поправить одну цифру, а не вводить всё.
        let start = (plan?.way == .sides ? entered : nil) ?? plan.flatMap { ParcelSides($0) } ?? ParcelSides(sides: [0, 0, 0, 0])
        first = start
        _draft = State(initialValue: start)
        _texts = State(initialValue: start.sides.map(Self.field))
        _shown = State(initialValue: Self.fields(start))
        _across = State(initialValue: Dictionary(start.diagonals.map { (Self.key($0), Self.field($0.length)) }, uniquingKeysWith: { a, _ in a }))
    }

    private static func field(_ value: Double) -> String { value > 0 ? CalculationEngine.inputText(value) : "" }
    private static func key(_ d: ParcelDiagonal) -> String { "\(d.from)-\(d.to)" }

    /// Какие поля диагоналей показать сразу: вписанные и одна от угла 1 — её обычно и хватает.
    private static func fields(_ sides: ParcelSides) -> [ParcelDiagonal] {
        if !sides.diagonals.isEmpty { return sides.diagonals }
        guard let one = sides.possibleDiagonals.first else { return [] }
        return [ParcelDiagonal(from: one.from, to: one.to, length: 0)]
    }

    private var count: Int { draft.sides.count }
    private func name(_ i: Int) -> String { "\(i + 1)–\((i + 1) % count + 1)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                picture
                corners
                sides
                if count > 3 {
                    rights
                    diagonals
                }
                mirror
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { bar }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Button("Дальше") { next() }; Spacer(); Button("Готово") { focus = nil } } }
        .interactiveDismissDisabled(draft != first)
        .confirmationDialog("Размеры не сохранены", isPresented: $asksLeave, titleVisibility: .visible) {
            Button("Выйти без сохранения", role: .destructive) { dismiss() }
            Button("Остаться", role: .cancel) {}
        }
        .task(id: draft) { await solve() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Стороны участка").screenTitleStyle().accessibilityAddTraits(.isHeader)
                Text("Идите вдоль забора от угла к углу и записывайте длины.").captionStyle()
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CircleGlassButton("xmark", label: "Закрыть") { if draft != first { asksLeave = true } else { dismiss() } }
        }
        .padding(.top, 18)
    }

    // MARK: Чертёж

    private var solved: ParcelPlan? {
        guard let corners = result.corners else { return nil }
        var plan = ParcelPlan(corners: corners, way: .sides)
        if case .loose = result { plan.rough = true }
        return plan
    }

    /// Пока цифр нет — просто фигура с номерами углов: видно, где сторона 1–2.
    private var sketch: ParcelPlan {
        let even = ParcelSides(sides: Array(repeating: 10, count: count), mirrored: draft.mirrored)
        var plan = ParcelPlan(corners: even.solve().corners ?? [], way: .sides)
        plan.rough = true
        return plan
    }

    private var picture: some View {
        let plan = solved
        var silent = words
        silent.length = { _ in "" }
        return VStack(spacing: 10) {
            ParcelPicture(plan: plan ?? sketch, options: .init(line: 15, corners: true), margin: 40, words: plan == nil ? silent : words)
                .frame(height: 230)
                .opacity(plan == nil ? 0.55 : 1)
            status
        }
        .padding(14).softCard()
    }

    @ViewBuilder private var status: some View {
        switch result {
        case .ready:
            if let plan = solved {
                let areas = words.areas(plan, document: document)
                note(words.text("Участок %@", words.area(plan.area)) + " · " + words.fence(plan), "checkmark.circle.fill", Theme.success)
                if let areas { note(areas.text, areas.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", areas.ok ? Theme.success : Theme.warning) }
            }
        case .loose(_, let missing):
            note(missing == 1 ? "Форма примерная: впишите диагональ или отметьте прямой угол.".tr
                 : words.text("Форма примерная. Не хватает размеров: %@ — диагонали или прямые углы.", String(missing)), "exclamationmark.triangle.fill", Theme.warning)
        case .wrong(let trouble):
            let empty = trouble.isEmpty
            note(words.trouble(trouble, sides: count), empty ? "ruler" : "exclamationmark.triangle.fill", empty ? Theme.muted : Theme.danger)
        }
    }

    private func note(_ text: String, _ symbol: String, _ ink: Color) -> some View {
        Label { Text(verbatim: text).foregroundStyle(Theme.ink) } icon: { Image(systemName: symbol).foregroundStyle(ink) }
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    // MARK: Поля

    private var corners: some View {
        HStack(spacing: 12) {
            Text("Сколько углов").font(.cardTitle).foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
            step("minus", "Меньше углов", count > ParcelSides.limit.lowerBound) { setCount(count - 1) }
            Text(verbatim: String(count)).maketFont(24, .black, relativeTo: .title2, digits: true).foregroundStyle(Theme.ink).frame(minWidth: 34)
            step("plus", "Больше углов", count < ParcelSides.limit.upperBound) { setCount(count + 1) }
        }
        .padding(14).softCard()
    }

    private func step(_ symbol: String, _ label: LocalizedStringKey, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Image(systemName: symbol).font(.headline.weight(.black)).foregroundStyle(on ? Theme.ink : Theme.faint).frame(width: 52, height: 48).quietPlate()
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .disabled(!on)
        .accessibilityLabel(Text(label))
    }

    private var sides: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Длины сторон, м").font(.cardTitle).foregroundStyle(Theme.ink)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(0..<count, id: \.self) { index in
                    field(name(index), id: "s\(index)", text: Binding(get: { texts.indices.contains(index) ? texts[index] : "" }, set: { setSide(index, $0) }))
                }
            }
        }
        .padding(14).softCard()
    }

    private func field(_ title: String, id: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: title).font(.subheadline.weight(.heavy)).foregroundStyle(Theme.muted).fixedSize()
            TextField("0", text: text)
                .keyboardType(.decimalPad).focused($focus, equals: id)
                .font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(Text(verbatim: words.text("Сторона %@, метры", title)))
        }
        .padding(.horizontal, 12).frame(minHeight: 54)
        .fieldSurface(14, focused: focus == id)
        .contentShape(Rectangle())
        .onTapGesture { focus = id }
    }

    private var rights: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Прямые углы").font(.cardTitle).foregroundStyle(Theme.ink)
            Text(count > 5 ? "Отметьте углы, где ровно 90°. Ещё касание — угол смотрит внутрь участка, как у буквы «Г»." : "Отметьте углы, где ровно 90°.").captionStyle()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(0..<count, id: \.self) { cornerChip($0) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).softCard()
    }

    private func cornerChip(_ index: Int) -> some View {
        let kind = draft.corners[index]
        return Button {
            Haptics.selection()
            switch kind {
            case nil: draft.corners[index] = .right
            case .right: draft.corners[index] = count > 5 ? .inner : nil
            case .inner: draft.corners[index] = nil
            }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: String(index + 1)).font(.headline.weight(.black))
                if kind != nil { Image(systemName: kind == .inner ? "arrow.turn.down.left" : "checkmark").font(.footnote.weight(.black)) }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .maketChoice(kind != nil)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(Text("Угол \(index + 1)"))
        .accessibilityValue(Text(kind == nil ? "любой" : kind == .inner ? "прямой, внутрь" : "прямой"))
    }

    private var diagonals: some View {
        let rest = draft.possibleDiagonals.filter { one in !shown.contains { $0.from == one.from && $0.to == one.to } }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Диагонали, м").font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Расстояние между углами через участок. Можно не вписывать, если есть прямой угол.").captionStyle()
            ForEach(shown, id: \.self) { one in
                field("\(one.from + 1)–\(one.to + 1)", id: "d" + Self.key(one),
                      text: Binding(get: { across[Self.key(one)] ?? "" }, set: { setDiagonal(one, $0) }))
            }
            if !rest.isEmpty {
                Menu {
                    ForEach(rest.indices, id: \.self) { index in
                        Button { shown.append(ParcelDiagonal(from: rest[index].from, to: rest[index].to, length: 0)) } label: { Text(verbatim: "\(rest[index].from + 1)–\(rest[index].to + 1)") }
                    }
                } label: {
                    Label("Ещё диагональ", systemImage: "plus").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 48).quietPlate()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).softCard()
    }

    private var mirror: some View {
        Button { Haptics.selection(); draft.mirrored.toggle() } label: {
            SecondaryActionLabel(title: "Чертёж зеркальный — отразить", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right")
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: Низ

    @ViewBuilder private var bar: some View {
        PrimaryButton(title: "Готово", icon: "checkmark") { save() }.disabled(solved == nil || shapeTrouble != nil)
        if solved == nil {
            MaketDisabledReason("Впишите все стороны — чертёж построится сам")
        } else if let shapeTrouble {
            MaketDisabledReason(words.trouble(shapeTrouble))
        }
    }

    private var shapeTrouble: ParcelShape.Trouble? { solved.flatMap { ParcelShape.trouble($0.corners) } }

    // MARK: Действия

    private func setCount(_ new: Int) {
        draft.setCount(new)
        while texts.count < draft.sides.count { texts.append("") }
        if texts.count > draft.sides.count { texts.removeLast(texts.count - draft.sides.count) }
        shown = Self.fields(draft)
        let left = Set(shown.map(Self.key))
        across = across.filter { left.contains($0.key) }
    }

    private func setSide(_ index: Int, _ text: String) {
        guard texts.indices.contains(index), draft.sides.indices.contains(index) else { return }
        texts[index] = text
        draft.sides[index] = Self.metres(text)
    }

    private func setDiagonal(_ one: ParcelDiagonal, _ text: String) {
        across[Self.key(one)] = text
        let length = Self.metres(text)
        draft.diagonals.removeAll { $0.from == one.from && $0.to == one.to }
        if length > 0 { draft.diagonals.append(ParcelDiagonal(from: one.from, to: one.to, length: length)) }
        draft.diagonals.sort { ($0.from, $0.to) < ($1.from, $1.to) }
    }

    /// Больше пяти километров — лишняя цифра.
    private static func metres(_ text: String) -> Double {
        guard let value = CalculationEngine.parse(text), value.isFinite, value > 0, value <= 5000 else { return 0 }
        return value
    }

    /// «Дальше» на клавиатуре: следующая сторона, потом диагонали.
    private func next() {
        let order = (0..<count).map { "s\($0)" } + (count > 3 ? shown.map { "d" + Self.key($0) } : [])
        guard let focus, let index = order.firstIndex(of: focus), index + 1 < order.count else { self.focus = nil; return }
        self.focus = order[index + 1]
    }

    private func solve() async {
        let draft = draft
        // Пока набирают цифру, форму не дёргаем.
        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return }
        let found = await Task.detached(priority: .userInitiated) { draft.solve() }.value
        guard !Task.isCancelled else { return }
        withAnimation(.snappy) { result = found }
    }

    private func save() {
        // Последнюю цифру вписали и сразу нажали: считаем по тому, что в полях, а не по прошлому чертежу.
        result = draft.solve()
        guard var plan = solved, ParcelShape.trouble(plan.corners) == nil else { Haptics.warning(); return }
        plan.entered = draft
        done(plan)
        dismiss()
    }
}

private extension ParcelSides.Trouble {
    var isEmpty: Bool { if case .empty = self { return true } else { return false } }
}

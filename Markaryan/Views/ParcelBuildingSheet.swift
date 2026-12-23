import SwiftUI

// MARK: - Постройка на участке: размеры, готовый дом, расстояния

struct ParcelBuildingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let building: ParcelBuilding
    let plan: ParcelPlan?
    /// Уже известные дома: снятый, из комнат, из сметы.
    let ready: [ParcelHouse.Ready]
    let isNew: Bool
    let done: (ParcelBuilding) -> Void
    let remove: (() -> Void)?

    @State private var draft: ParcelBuilding
    @State private var width: String
    @State private var length: String
    @FocusState private var focused: String?

    private let words = ParcelWords.app
    /// Больше сотни метров — опечатка, меньше полуметра — не постройка.
    private static let limits = 0.5...100

    init(building: ParcelBuilding, plan: ParcelPlan?, ready: [ParcelHouse.Ready], isNew: Bool, done: @escaping (ParcelBuilding) -> Void, remove: (() -> Void)?) {
        self.building = building; self.plan = plan; self.ready = ready; self.isNew = isNew; self.done = done; self.remove = remove
        // Дом уже известен — его размеры сразу и подставляем.
        var start = building
        if isNew, let known = ready.first?.building { start = Self.with(known, id: building.id) }
        _draft = State(initialValue: start)
        _width = State(initialValue: Self.text(start.width))
        _length = State(initialValue: Self.text(start.length))
    }

    private static func text(_ value: Double) -> String { CalculationEngine.inputText((value * 10).rounded() / 10) }
    private static func with(_ known: ParcelBuilding, id: UUID) -> ParcelBuilding { var copy = known; copy.id = id; return copy }

    private func value(_ text: String) -> Double? { CalculationEngine.parse(text).flatMap { Self.limits.contains($0) ? $0 : nil } }
    private var isReady: Bool { value(width) != nil && value(length) != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if !ready.isEmpty { known }
                sizes
                if !isNew, let plan { gaps(plan) }
                if building.kind == .house { limitsNote }
                if let remove {
                    Button { dismiss(); remove() } label: { Text("Убрать с участка").maketButtonPlate(.danger) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: isNew ? "Поставить на участок" : "Готово", icon: isNew ? "mappin.and.ellipse" : "checkmark") { save() }.disabled(!isReady)
            if !isReady { MaketDisabledReason("Впишите ширину и длину: от 0,5 до 100 м") }
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } } }
        .presentationDetents(isNew && ready.isEmpty ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(building.kind.title.tr).screenTitleStyle().accessibilityAddTraits(.isHeader)
                Text(isNew ? "Место найдём сами — потом подвинете пальцем." : "Поменяйте размеры или посмотрите расстояния.").captionStyle()
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
        }
        .padding(.top, 18)
    }

    private var known: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Какой дом ставим").font(.cardTitle).foregroundStyle(Theme.ink)
            ForEach(ready) { house in
                let size = ParcelWords.size(house.building)
                let on = size == ParcelWords.size(draft) && house.building.source == draft.source
                Button { pick(house.building) } label: {
                    HStack(spacing: 12) {
                        MaketCheckMark(on: on)
                        Text(house.title.tr).font(.body.weight(.bold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        Text(verbatim: words.text("%@ м", size)).font(.body.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 56).softCard()
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Text("Или впишите свои размеры ниже.").captionStyle()
        }
    }

    private var sizes: some View {
        HStack(alignment: .bottom, spacing: 10) {
            NumberInputField(title: "Ширина, м", text: $width, id: "width", focused: $focused)
            NumberInputField(title: "Длина, м", text: $length, id: "length", focused: $focused)
        }
        .padding(14).softCard()
    }

    private func gaps(_ plan: ParcelPlan) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Расстояния до границ").font(.cardTitle).foregroundStyle(Theme.ink)
            if ParcelRules.isInside(draft, plan) {
                ForEach(ParcelRules.gaps(draft, in: plan), id: \.side) { gap in
                    Label { Text(verbatim: words.gap(gap, in: plan)).foregroundStyle(gap.ok ? Theme.ink : Theme.danger) } icon: {
                        Image(systemName: gap.ok ? "checkmark" : "exclamationmark.triangle.fill").foregroundStyle(gap.ok ? Theme.success : Theme.danger)
                    }
                    .font(.subheadline.weight(gap.ok ? .regular : .bold))
                }
            } else {
                Text(verbatim: words.troubles(draft, in: plan).first ?? "").font(.subheadline.weight(.bold)).foregroundStyle(Theme.danger)
            }
            Text(verbatim: ParcelRules.setbackNorm).font(.footnote).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private var limitsNote: some View {
        Text("До домов соседей — от 6 до 15 м по пожарным нормам: кирпич и бетон ближе, дерево дальше. Проверьте на месте.")
            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func pick(_ known: ParcelBuilding) {
        Haptics.selection()
        focused = nil
        var next = Self.with(known, id: building.id)
        // Дом уже стоит на участке — меняем размер, а не место.
        if !isNew { next.center = building.center; next.angle = building.angle }
        withAnimation(.snappy) { draft = next }
        width = Self.text(next.width)
        length = Self.text(next.length)
    }

    private func save() {
        guard let w = value(width), let l = value(length) else { return }
        var out = draft
        // Поле показывает десятые: не меняли — контур снятого дома остаётся как есть.
        if Self.text(out.width) != width || Self.text(out.length) != length { out.resize(width: w, length: l) }
        done(out)
        dismiss()
    }
}

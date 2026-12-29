import SwiftUI

// MARK: - Электрика понятными словами: розетки по мебели и «Не выбьет ли»
// Считают Core/SocketAdvice и Core/LineLoad; щиток на фото — PanelPhotoView.swift.

/// «9 розеток по вашей мебели»: у чего стоят и две, которые обычно забывают.
struct SocketAdviceCard: View {
    let advice: SocketAdvice
    /// Показать комнату на плане.
    let onRoom: (UUID) -> Void
    /// Расставить мебель в комнате; nil — это пример.
    let onFurnish: ((UUID) -> Void)?
    @State private var open: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: String(format: (advice.byFurniture ? "Розеток по вашей мебели: %lld" : "Розеток по нормам: %lld").tr, advice.count))
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(advice.rooms) { room in
                    row(room)
                    if room.id != advice.rooms.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 18)
    }

    private var note: String {
        guard advice.byFurniture else { return "Расставьте мебель — розетки встанут у дивана, телевизора и лампы.".tr }
        return advice.hasForgotten ? "Две обычно забывают: у входа и у окна. Они уже стоят.".tr : "У каждой вещи — своя розетка.".tr
    }

    private func row(_ room: SocketAdvice.Room) -> some View {
        let shown = open == room.id
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                Haptics.selection()
                withAnimation(.snappy) { open = shown ? nil : room.id }
                if !shown { onRoom(room.id) }
            } label: {
                HStack(spacing: 10) {
                    Text(verbatim: room.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(verbatim: "\(room.count)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Image(systemName: shown ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if shown {
                Text(verbatim: words(room)).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if !room.furnished, let onFurnish {
                    MaketButton(title: "Расставить мебель", icon: "sofa", primary: false) { onFurnish(room.id) }.padding(.bottom, 6)
                }
            }
        }
        .padding(.bottom, shown ? 8 : 0)
    }

    /// «у дивана — 2, торшер, за телевизором — 2; у входа, у окна».
    private func words(_ room: SocketAdvice.Room) -> String {
        guard room.furnished else { return "Мебели здесь ещё нет: розетки стоят по нормам.".tr }
        var parts = room.items.map { $0.purpose.tr + ($0.count > 1 ? " — \($0.count)" : "") }
        parts += room.forgotten.map { $0.tr }
        return parts.isEmpty ? "По нормам, вдоль стен.".tr : parts.joined(separator: ", ")
    }
}

// MARK: - Не выбьет ли

struct LineLoadView: View {
    /// Щиток схемы; nil — комнат ещё нет, считаем одну линию.
    let panel: EngPanel?
    /// Нормы страны: от них напряжение в розетке и какие бывают автоматы.
    let standard: EngStandard
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picked: Set<String> = ["oven", "kettle", "dishwasher"]
    @State private var single: Bool
    @State private var breaker: Int

    init(panel: EngPanel?, standard: EngStandard = .ru) {
        self.panel = panel
        self.standard = panel?.standard ?? standard
        _single = State(initialValue: panel == nil)
        _breaker = State(initialValue: self.standard == .us ? 20 : 16)
    }

    private var load: LineLoad { LineLoad(HomeAppliance.all.filter { picked.contains($0.id) }, wiring: single ? .single(breaker) : .scheme, panel: panel, standard: standard) }

    var body: some View {
        let load = load
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: "Не выбьет ли?", note: "Отметьте, что включите вместе.")
                answer(load)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isBig ? 2 : 3), spacing: 8) {
                    ForEach(HomeAppliance.all) { tile($0) }
                }
                wiring
                Text("Мощность приборов — обычная. Точная написана на наклейке прибора.").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Ответ

    private func answer(_ load: LineLoad) -> some View {
        let line = load.worst ?? load.lines.first ?? load.main
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: headline(load)).maketFont(27, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(ink(load.state))
            if let line {
                Text(verbatim: String(format: "%@ из %@".tr, StudioNumber.decimal(line.used, digits: 1), EngText.power(line.limit)) + " · " + name(line))
                    .font(.headline).monospacedDigit().foregroundStyle(Theme.onHero)
                MaketRuler(progress: min(1, line.used / max(line.limit, 0.1)), over: line.state == .trips)
            }
            Text(verbatim: note(load)).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            if single, load.state != .fine, panel != nil {
                MaketButton(title: "Показать со своими линиями", icon: "bolt.square", primary: false) { withAnimation(.snappy) { single = false } }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
        .animation(.snappy, value: load.state)
        .accessibilityElement(children: .contain)
    }

    private func ink(_ state: LineLoad.State) -> Color {
        switch state {
        case .fine: return Theme.onHero
        case .edge: return Theme.sceneAccent
        case .trips: return Theme.sceneDanger
        }
    }

    private func headline(_ load: LineLoad) -> String {
        guard !picked.isEmpty else { return "Ничего не включено".tr }
        switch load.state {
        case .fine: return "Выдержит".tr
        case .edge: return "На пределе".tr
        case .trips: return "Вместе выбьет".tr
        }
    }

    private func name(_ line: LineLoad.Line) -> String {
        if line.id < 0 { return "весь дом вместе".tr }
        if line.id > 0, let circuit = panel?.circuits.first(where: { $0.number == line.id }) { return EngText.circuit(circuit) }
        return String(format: "автомат %lld А".tr, line.breaker)
    }

    private func note(_ load: LineLoad) -> String {
        guard let line = load.worst else {
            return picked.isEmpty ? "Отметьте приборы ниже.".tr : single ? "Все приборы на одной линии — и она держит.".tr : "У мощных приборов свои линии, поэтому они не мешают друг другу.".tr
        }
        if line.id < 0 { return "Больше, чем разрешено на весь дом. Включайте по очереди или попросите увеличить мощность.".tr }
        guard let extra = LineLoad.relief(line) else { return "Этому прибору нужна своя линия с автоматом покрупнее — её проведёт электрик.".tr }
        let held = line.used - extra.kilowatts <= line.limit + 1e-9
        return String(format: (held ? "Включите без этого — «%@» — и линия выдержит. Надёжнее — вынести его на свою линию." : "Начните с самого мощного: «%@» — на свою линию.").tr, extra.title.tr)
    }

    // MARK: Приборы и проводка

    private func tile(_ item: HomeAppliance) -> some View {
        let on = picked.contains(item.id)
        return Button { Haptics.selection(); withAnimation(.snappy) { _ = picked.formSymmetricDifference([item.id]) } } label: {
            VStack(spacing: 5) {
                Image(systemName: item.symbol).font(.title3.weight(.medium)).foregroundStyle(on ? Theme.onAccent : Theme.ink).frame(height: 26).accessibilityHidden(true)
                Text(item.title.tr).font(.footnote.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                Text(verbatim: EngText.power(item.kilowatts)).font(.footnote).monospacedDigit().opacity(0.75)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 6).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(on ? Theme.fill : Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var wiring: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Как проведено")
            if panel != nil {
                PillSegmented(selection: $single, segments: [PillSegment("По схеме", value: false), PillSegment("Всё на одной линии", value: true)], style: .neutral)
            }
            if single {
                Text(standard == .us ? "Какой автомат стоит? Число написано на его рычажке: «20»." : "Какой автомат стоит? Число написано на его корпусе: «C16».").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(standard == .us ? [15, 20, 30, 40, 50] : [10, 16, 20, 25, 32], id: \.self) { value in
                        Button { Haptics.selection(); withAnimation(.snappy) { breaker = value } } label: {
                            Text(verbatim: "\(value)").font(.subheadline.weight(.bold)).monospacedDigit().frame(maxWidth: .infinity, minHeight: 44).maketChoice(breaker == value)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityLabel(Text(String(format: "автомат %lld А".tr, value)))
                        .accessibilityAddTraits(breaker == value ? .isSelected : [])
                    }
                }
            }
        }
    }
}

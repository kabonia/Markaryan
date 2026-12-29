import SwiftUI

// MARK: - «Готовая комната»: спальни, гостиные, кухни, ванные и другие — с мебелью и отделкой.
// Вместо списка — сами комнаты в 3D. Выбрали похожую, поправили длину и ширину — мебель раздвинулась вместе со стенами, и это уже свой
// проект: размеры, мебель, материалы, 3D, прогулка и смета меняются как обычно.

struct RoomTemplatesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var group = RoomTemplate.groups[0]
    @State private var chosen: RoomTemplate?

    /// Планы для картинок в карточках — строятся один раз.
    private static let previews: [String: FloorPlan] = Dictionary(RoomTemplates.all.compactMap { template in
        template.make(floorHex: "#9B7B5E", floorEnglish: "").map { (template.id, $0) }
    }, uniquingKeysWith: { first, _ in first })

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Выберите похожую — размер поправите на следующем шаге.").captionStyle().fixedSize(horizontal: false, vertical: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(RoomTemplate.groups.enumerated()), id: \.element) { index, item in
                            GlassChip(item, icon: Self.groupIcon(item), palette: IconPalette.cycle(index), selected: group == item) {
                                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { group = item }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityLabel("Комнаты")
                TilePairs(items: RoomTemplates.all.filter { $0.group == group }) { template in
                    Button { Haptics.tap(); chosen = template } label: { card(template) }
                        .buttonStyle(PremiumCardPressStyle())
                        .accessibilityLabel(Text(verbatim: template.title.tr + ", " + Units.area(template.area)))
                }
                .id(group)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Готовая комната").helperScreen("Готовая комната")
        .sheet(item: $chosen) { template in RoomTemplateSizeSheet(template: template) { open($0, size: $1) } }
    }

    private func card(_ template: RoomTemplate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let plan = Self.previews[template.id] {
                    MaketModelView(layout: MaketLayout.cached([plan], level: nil), selected: .constant(nil), showChips: false, interactive: false,
                                   insets: EdgeInsets(top: 8, leading: 6, bottom: 6, trailing: 6))
                } else {
                    Theme.panelRaised
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 170)
            .background(Theme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(template.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Text(styleAndArea(template)).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                ForEach(template.palette, id: \.self) { hex in
                    Circle().fill(Color(hex: hex) ?? .gray).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 0.5))
                }
                Spacer(minLength: 4)
                // Видно, что карточка — кнопка: дальше размер, и комната своя.
                Text("Взять").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    .padding(.horizontal, 10).frame(minHeight: 32).quietPlate()
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .softCard(radius: Theme.Radius.card)
    }

    private func styleAndArea(_ template: RoomTemplate) -> String {
        template.style.tr + " · " + Units.area(template.area)
    }

    /// Значок группы комнат для чипа.
    private static func groupIcon(_ group: String) -> String {
        switch group {
        case "Спальни": return "bed.double.fill"
        case "Гостиные": return "sofa.fill"
        case "Кухни": return "fork.knife"
        case "Ванные": return "shower.fill"
        default: return "square.grid.2x2.fill"
        }
    }

    /// `size` — свои длина и ширина.
    private func open(_ template: RoomTemplate, size: (width: Double, depth: Double)) {
        let floor = FinishNames.floors[template.floor], room = template.resized(width: size.width, depth: size.depth)
        guard var plan = room.make(floorHex: floor?.hex ?? "#9B7B5E", floorEnglish: floor?.english ?? "wood plank floor") else { return }
        plan.name = MeasuredRoomNames.unique(template.purpose.tr, among: store.floorPlans.map(\.name))
        store.floorPlans.append(plan.measured(.sketch))
        store.track("room_template_opened")
        Haptics.success()
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            store.planToOpen = plan.id
        }
    }
}

/// Свой размер: комната крупно, под ней длина и ширина. Мебель раздвигается вместе со стенами на глазах.
private struct RoomTemplateSizeSheet: View {
    let template: RoomTemplate
    let take: (RoomTemplate, (width: Double, depth: Double)) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var width: Double
    @State private var depth: Double
    @State private var plan: FloorPlan?
    @State private var roomy = true
    @State private var selected: UUID?
    @State private var id = UUID()
    /// Лист закрывается: второе касание второй комнаты не заведёт.
    @State private var taken = false

    init(template: RoomTemplate, take: @escaping (RoomTemplate, (width: Double, depth: Double)) -> Void) {
        self.template = template
        self.take = take
        _width = State(initialValue: template.width)
        _depth = State(initialValue: template.depth)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: template.purpose)
                Group {
                    if let plan {
                        MaketModelView(layout: MaketLayout.cached([plan], level: nil), selected: $selected, showChips: false, insets: EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
                    } else { Color.clear }
                }
                .frame(height: 300)
                Text(verbatim: Units.area(width * depth, digits: 1)).maketFont(34, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1).foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: width * depth))
                VStack(spacing: 14) {
                    slider("Длина", $width, template.width)
                    slider("Ширина", $depth, template.depth)
                }
                .padding(16).softCard()
                if !roomy {
                    Label("Тесно: мебель мешает пройти. Её можно подвинуть в 3D.", systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accentDeep).fixedSize(horizontal: false, vertical: true)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: "Взять эту комнату", icon: "checkmark") {
                guard !taken else { return }
                taken = true
                dismiss()
                take(template, (width, depth))
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
        .onChange(of: [width, depth], initial: true) { _, _ in build() }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ usual: Double) -> some View {
        let range = ((usual * RoomTemplate.widths.lowerBound * 10).rounded(.up) / 10)...((usual * RoomTemplate.widths.upperBound * 10).rounded(.down) / 10)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                Text(verbatim: Units.length(value.wrappedValue)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { next in
                let step = (next * 10).rounded() / 10
                if step != value.wrappedValue { Haptics.selection(); value.wrappedValue = step }
            }), in: range)
            .tint(Theme.fill).frame(minHeight: 44)
            .accessibilityLabel(Text(title.tr)).accessibilityValue(Text(verbatim: Units.length(value.wrappedValue)))
        }
    }

    private func build() {
        let room = template.resized(width: width, depth: depth), floor = FinishNames.floors[template.floor]
        guard var made = room.make(floorHex: floor?.hex ?? "#9B7B5E", floorEnglish: floor?.english ?? "wood plank floor") else { return }
        made.id = id
        // Номер и время одни на размер: готовую сцену макет берёт из памяти, а не строит на каждое движение ползунка.
        made.editedAt = Date(timeIntervalSince1970: (width * 10).rounded() * 1000 + (depth * 10).rounded())
        plan = made
        roomy = room.isRoomy
    }
}

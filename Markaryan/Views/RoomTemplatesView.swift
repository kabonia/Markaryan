import SwiftUI

// MARK: - «Готовые комнаты»: спальни, гостиные, кухни, ванные и другие — с мебелью и отделкой.
// Выбрали — и это уже свой проект: размеры, мебель, материалы, 3D, прогулка и смета меняются как обычно.

struct RoomTemplatesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var group = RoomTemplate.groups[0]

    /// Планы для картинок в карточках — строятся один раз.
    private static let previews: [String: FloorPlan] = Dictionary(RoomTemplates.all.compactMap { template in
        template.make(floorHex: "#9B7B5E", floorEnglish: "").map { (template.id, $0) }
    }, uniquingKeysWith: { first, _ in first })

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Готовая комната с мебелью и отделкой: откройте и меняйте под себя — размеры, предметы, материалы. Бесплатно. Дальше 3D, прогулка и смета.")
                    .captionStyle().fixedSize(horizontal: false, vertical: true)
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
                LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 14) {
                    ForEach(Array(RoomTemplates.all.filter { $0.group == group }.enumerated()), id: \.element.id) { index, template in
                        Button { open(template) } label: { card(template) }
                            .buttonStyle(PremiumCardPressStyle())
                            .accessibilityLabel(template.title.tr)
                            .appearStagger(index: index)
                    }
                }
                .id(group)
                InfoNote(text: "Мебель расставлена с проходами 0,7 м, двери и окна свободны. Двигайте предметы в «Мебели», меняйте отделку в «Отделке».")
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Готовые комнаты").helperScreen("Готовые комнаты")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func card(_ template: RoomTemplate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let plan = Self.previews[template.id] {
                    FloorPlanCanvas(plan: plan, proposal: plan.proposals.first, showDimensions: false, compact: true)
                } else {
                    Theme.panelRaised
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .background(Theme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(template.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Text(styleAndArea(template)).font(.footnote).foregroundStyle(Theme.muted)
            HStack(spacing: 4) {
                ForEach(template.palette, id: \.self) { hex in
                    Circle().fill(Color(hex: hex) ?? .gray).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 0.5))
                }
                Spacer(minLength: 4)
                // Видно, что карточка — кнопка: касание создаёт свою комнату из образца.
                HStack(spacing: 3) {
                    Text("Открыть")
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                .lineLimit(1)
            }
        }
        .padding(10)
        .softCard(radius: Theme.Radius.card)
    }

    private func styleAndArea(_ template: RoomTemplate) -> String {
        let area: String = CalculationEngine.format(template.area) + " " + "м²".tr
        return template.style.tr + " · " + area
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

    private func open(_ template: RoomTemplate) {
        let floor = FinishNames.floors[template.floor]
        guard var plan = template.make(floorHex: floor?.hex ?? "#9B7B5E", floorEnglish: floor?.english ?? "wood plank floor") else { return }
        plan.name = template.title.tr
        store.floorPlans.append(plan)
        store.track("room_template_opened")
        Haptics.success()
        store.planToOpen = plan.id
        dismiss()
    }
}

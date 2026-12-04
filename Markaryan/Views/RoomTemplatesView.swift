import SwiftUI

// MARK: - «Готовые комнаты»: спальни, гостиные, кухни, ванные и другие — с мебелью и отделкой.
// Выбрали — и это уже свой проект: размеры, мебель, материалы, 3D, прогулка и смета меняются как обычно.

struct RoomTemplatesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var group = RoomTemplate.groups[0]

    /// Планы для картинок в карточках — строятся один раз.
    private static let previews: [String: FloorPlan] = Dictionary(uniqueKeysWithValues: RoomTemplates.all.compactMap { template in
        template.make(floorHex: "#9B7B5E", floorEnglish: "").map { (template.id, $0) }
    })

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Готовая комната с мебелью и отделкой: откройте и меняйте под себя — размеры, предметы, материалы. Дальше 3D, прогулка и смета.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                Picker("Комнаты", selection: $group) {
                    ForEach(RoomTemplate.groups, id: \.self) { Text($0.tr).tag($0) }
                }
                .pickerStyle(.segmented)
                LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                    ForEach(RoomTemplates.all.filter { $0.group == group }) { template in
                        Button { open(template) } label: { card(template) }
                            .buttonStyle(PremiumCardPressStyle())
                            .accessibilityLabel(template.title.tr)
                    }
                }
                InfoNote(text: "Мебель расставлена с проходами 0,7 м, двери и окна свободны. Двигайте предметы в «Мебели», меняйте отделку в «Отделке».")
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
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
            .frame(height: 130)
            .background(Theme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(template.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Text(template.style.tr + " · " + CalculationEngine.format(template.area) + " " + "м²".tr).font(.caption).foregroundStyle(Theme.muted)
            HStack(spacing: 4) {
                ForEach(template.palette, id: \.self) { hex in
                    Circle().fill(Color(hex: hex) ?? .gray).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                }
            }
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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

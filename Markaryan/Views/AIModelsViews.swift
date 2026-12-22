import SwiftUI
import QuickLook
import Photos

/// Owner only: one exact render of the room through every picture engine — to choose the engine on real scans.
struct EngineComparisonView: View {
    @Environment(\.dismiss) private var dismiss
    let comparison: FloorPlanDetailView.EngineComparison
    @State private var opened: FloorPlanDetailView.PhotoSheetItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Один и тот же кадр комнаты через каждый движок. «Совпадение» — насколько ИИ сохранил стены, проёмы и расстановку; в презентацию идут кадры от \(Int((GeometryCheck.threshold * 100).rounded())) %.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                ForEach(comparison.results) { result in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(result.title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(String(format: "%.0f с", result.seconds)).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
                        }
                        if let image = result.image {
                            Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .onTapGesture { opened = FloorPlanDetailView.PhotoSheetItem(image: image) }
                        }
                        if let score = result.score {
                            Label("Совпадение со сканом: \(Int((score * 100).rounded())) %", systemImage: score >= GeometryCheck.threshold ? "checkmark.seal.fill" : "xmark.seal")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(score >= GeometryCheck.threshold ? Theme.success : Theme.danger)
                        }
                        if let error = result.error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                    }
                    .padding(14)
                    .panelCard(Theme.Radius.card)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Сравнение движков").helperScreen("Сравнение движков")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
        .sheet(item: $opened) { item in NavigationStack { RenderResultView(image: item.image, title: "Сравнение движков") } }
    }
}

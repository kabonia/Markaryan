import SwiftUI
import QuickLook
import Photos

/// «Материалы и смета»: the room's finishing calculators with its sizes filled in.
/// One quiet line with the picked AI models; a tap opens `AIModelsView`.
struct AIModelsRow: View {
    let value: String
    var title = "Модели ИИ"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "cpu").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.orange)
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(value).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 12).panelCard(14)
        }
        .buttonStyle(PremiumPressStyle())
        .accessibilityLabel("\(title): \(value)")
    }
}

/// «Модели ИИ»: which AI designs and lays out the room, and which one turns the exact 3D model (or a photo) into
/// a photoreal picture. The pick is kept for the next designs and renders. `showsDesign: false` — pictures only
/// (design by photo has no layout to make).
struct AIModelsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var showsDesign = true

    var body: some View {
        let works = store.modelChoiceWorks
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if showsDesign {
                    section("Дизайн и расстановка", works: works.design) {
                        ForEach(DesignModel.allCases) { model in
                            row(model.title, model.note, selected: store.designModel == model) { store.designModel = model }
                        }
                    }
                }
                section(showsDesign ? "3D‑рендер" : "Картинка ИИ", works: works.render) {
                    ForEach(RenderModel.allCases) { model in
                        row(model.title, model.note, selected: store.renderModel == model) { store.renderModel = model }
                    }
                }
                if (showsDesign && !works.design) || !works.render {
                    Text(store.usesAIServer
                         ? "Сервер ИИ пока выбирает модели сам: выбор работает с ключом OpenRouter на обновлённом сервере приложения."
                         : "С ключом Anthropic работают только модели Claude, а модель рендера выбирается с ключом OpenRouter.")
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Text("Выбранная модель отвечает первой; если она не ответит, работу сделает следующая.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Модели ИИ").helperScreen("Модели ИИ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
    }

    private func section<Rows: View>(_ title: String, works: Bool, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr.uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.gold)
            VStack(spacing: 0) { rows() }.panelCard(18)
        }
        .opacity(works ? 1 : 0.6)
    }

    private func row(_ title: String, _ note: String, selected: Bool, pick: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); pick() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(note).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(selected ? Theme.orange : Theme.muted.opacity(0.6))
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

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
                            Text(result.title).font(.headline)
                            Spacer()
                            Text(String(format: "%.0f с", result.seconds)).font(.caption).foregroundStyle(Theme.muted).monospacedDigit()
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
                        if let error = result.error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                    }
                    .padding(14)
                    .panelCard(16)
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Сравнение движков").helperScreen("Сравнение движков")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
        .sheet(item: $opened) { item in NavigationStack { RenderResultView(image: item.image, title: "Сравнение движков") } }
    }
}

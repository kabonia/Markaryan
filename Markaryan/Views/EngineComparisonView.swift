import SwiftUI

// MARK: - Служебное: «Сравнение движков картинок»
// Один кадр комнаты — через каждый движок, чтобы выбрать лучший на настоящих комнатах. Открывает только владелец: «О приложении»,
// пять касаний по версии. Комнату выбирают здесь; дизайна ни в одной нет — берём комнату из примера «Дом в соснах».

struct EngineComparisonView: View {
    @EnvironmentObject private var store: AppStore
    @State private var roomID: UUID?
    @State private var running = false
    @State private var results: [EngineResult] = []
    @State private var opened: OpenedPicture?

    struct EngineResult: Identifiable {
        let id: String
        let title: String
        let image: UIImage?
        /// Доля линий кадра, которые нашлись в ответе; ниже порога — движок сдвинул стены или мебель.
        let score: Double?
        let seconds: Double
        let error: String?
    }

    private struct OpenedPicture: Identifiable { let id = UUID(); let image: UIImage }

    private var rooms: [FloorPlan] {
        let own = store.floorPlans.filter { $0.chosenProposal != nil }
        return own.isEmpty ? Self.sample : own
    }

    private static let sample = DemoVilla.rooms().filter { DemoVilla.showcase.contains($0.name) && $0.chosenProposal != nil }

    private var room: FloorPlan? { rooms.first { $0.id == roomID } ?? rooms.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Один и тот же кадр комнаты через каждый движок. «Совпадение» — насколько ИИ сохранил стены, проёмы и расстановку; в презентацию идут кадры от \(Int((GeometryCheck.threshold * 100).rounded())) %.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                picker
                launch
                ForEach(results) { card($0) }
            }
            .padding(16)
            .readableWidth(720)
        }
        .screenBackground()
        .navigationTitle(Text("Сравнение движков"))
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Сравнение движков")
        .holdsScreen(running)
        .task { await store.refreshAICapabilities() }
        .sheet(item: $opened) { item in NavigationStack { RenderResultView(image: item.image, title: "Сравнение движков") } }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Комната").font(.headline).foregroundStyle(Theme.ink)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(rooms) { plan in
                        GlassChip(plan.name, selected: plan.id == room?.id) { roomID = plan.id; results = [] }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .disabled(running)
        }
    }

    @ViewBuilder private var launch: some View {
        let engines = store.imageEngines
        if let room {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: engines.map(\.title).joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                AIGateBox(.render, frames: max(engines.count, 1), verb: "Сравнить", busyVerb: "Сравниваем…", place: AIPlace(title: room.name, planID: room.id),
                          blocked: engines.isEmpty ? "Сервер не прислал список движков." : nil) { _ in
                    try await compare(room, engines: engines)
                }
            }
            .padding(16).softCard()
        }
    }

    private func card(_ result: EngineResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: result.title).font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                Text(String(format: "%.0f с".tr, result.seconds)).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            }
            if let image = result.image {
                Button { opened = OpenedPicture(image: image) } label: {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Открыть картинку"))
            }
            if let score = result.score { scoreLine(score) }
            if let error = result.error {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.subheadline).foregroundStyle(Theme.danger)
            }
        }
        .padding(14).softCard()
    }

    private func scoreLine(_ score: Double) -> some View {
        let good = score >= GeometryCheck.threshold
        let percent = Int((score * 100).rounded())
        return Label("Совпадение со сканом: \(percent) %", systemImage: good ? "checkmark.seal.fill" : "xmark.seal")
            .font(.subheadline.weight(.semibold)).foregroundStyle(good ? Theme.success : Theme.danger)
    }

    // MARK: Работа

    private func compare(_ plan: FloorPlan, engines: [ImageEngine]) async throws {
        running = true
        results = []
        UIApplication.shared.isIdleTimerDisabled = true
        defer { running = false; UIApplication.shared.isIdleTimerDisabled = false }
        guard let proposal = plan.chosenProposal?.placed(in: plan),
              let shot = Room3DBuilder.interiorShots(plan: plan, proposal: proposal).first,
              let sketch = await LockedShots.roomAsync(plan: plan, proposal: proposal, shot: shot) else {
            throw ClaudeError.api("Не удалось построить кадр комнаты для сравнения.".tr)
        }
        // Рецепт тот же, что у презентации; каждый движок отвечает сам — без подмены и повторов, а сверяет их одна проверка.
        var recipe = RenderRecipe(feature: .design, view: .interior, fov: sketch.fov, aspect: "4:3")
        recipe.light = .day
        recipe.outside = .plain
        recipe.style = LockedShots.style(proposal)
        let facts = Room3DBuilder.facts(plan: plan, proposal: proposal), own = recipe
        await withTaskGroup(of: EngineResult.self) { group in
            for engine in engines {
                group.addTask { await render(engine, sketch: sketch, recipe: own, facts: facts) }
            }
            for await result in group {
                results.append(result)
                results.sort { a, b in order(a, in: engines) < order(b, in: engines) }
            }
        }
        store.track("engine_comparison")
        // Ни один не ответил — это сбой: блок запуска покажет его и повторит без второй оплаты.
        if !results.contains(where: { $0.image != nil }), let error = results.first?.error { throw ClaudeError.api(error) }
    }

    private func order(_ result: EngineResult, in engines: [ImageEngine]) -> Int { engines.firstIndex { $0.id == result.id } ?? engines.count }

    private func render(_ engine: ImageEngine, sketch: SketchPasses, recipe: RenderRecipe, facts: String) async -> EngineResult {
        let started = Date()
        do {
            let lines: [(role: RenderRole, image: UIImage)] = sketch.lines.map { [(role: RenderRole.lines, image: $0)] } ?? []
            let rendered = try await store.recipeRender(sketch.beauty, recipe: recipe, facts: facts, references: lines, engine: engine.id)
            let seconds = Date().timeIntervalSince(started)
            let scale = sketch.beauty.scale, points = sketch.beauty.size
            let size = CGSize(width: points.width * scale, height: points.height * scale)
            // Перерисовка ответа в размер эскиза, серая карта и проверка — вне главного потока (по кадру на каждый движок).
            let reference = sketch.reference, sketchGray = sketch.sketchGray, classes = sketch.classes, image = rendered.image
            let check = await Task.detached(priority: .userInitiated) { () -> RenderScore? in
                RenderSketch.gray(LockedShots.filled(image, size: size)).map {
                    RenderVerifier.score(reference: reference, sketch: sketchGray, candidate: $0, classes: classes, checkOutside: false)
                }
            }.value
            var title = engine.title
            var score: Double?
            if let check {
                let passed = RenderVerifier.passes(check)
                score = passed ? max(check.recall, GeometryCheck.threshold) : min(check.recall, GeometryCheck.threshold - 0.01)
                title += String(format: " · recall %.0f%% · invented %.1f%% · glare %.2f%%", check.recall * 100, check.invented * 100, check.glare * 100)
            }
            return EngineResult(id: engine.id, title: title, image: rendered.image, score: score, seconds: seconds, error: nil)
        } catch {
            return EngineResult(id: engine.id, title: engine.title, image: nil, score: nil, seconds: Date().timeIntervalSince(started), error: error.localizedDescription)
        }
    }
}

import SwiftUI
import ARKit

// MARK: - «План поверх комнаты»: поднял iPhone — стены и проёмы плана лежат на настоящих
// Зелёное сошлось, красное — нет. Комнату узнаёт `RoomFinder`, отклонения — из сравнения со сканом (точнее) или по самой камере
// (сантиметра два‑три, так и пишем). Навёл на красное — «Записать замечание»: стена, снимок и отклонение впишутся сами.

struct PlanOverlayView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let design: FloorPlan
    /// Сравнение со сканом, если оно уже есть.
    var report: AsBuiltReport?

    @StateObject private var stage = CameraStage()
    @StateObject private var finder = RoomFinder()
    @State private var overlay: PlanOverlay?
    @State private var aimed: String?
    @State private var trouble: String?
    @State private var busy = false
    @State private var written: Set<String> = []

    var body: some View {
        CameraStageScreen(stage: stage, title: "План поверх комнаты", hint: trouble ?? hint, icon: finder.corner == nil ? "viewfinder" : "scope", place: .comparePlan, close: { dismiss() }) {
            ZStack {
                CameraCanvas(stage: stage) { context, screen in draw(context, screen) }
                Aim(on: finder.corner != nil || aimed != nil)
            }
        } bottom: {
            VStack(spacing: 10) {
                if finder.corner != nil {
                    CornerMarkBar(finder: finder, stage: stage, trouble: $trouble)
                } else {
                    if let panel = overlay?.panels.first(where: { $0.id == aimed }) { card(panel) }
                    RoomFinderBar(finder: finder, detail: count)
                    if overlay != nil {
                        Text(report == nil ? "По камере, точность 2–3 см. Точнее — скан комнаты или рулетка." : "По вашему скану комнаты.")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.center)
                            .padding(.horizontal, 14).padding(.vertical, 8).background(Theme.darkGlass, in: Capsule())
                    }
                }
            }
        }
        .onAppear {
            finder.start([design], first: design.id, on: stage)
            stage.onTick = { frame in
                finder.tick(frame)
                look()
            }
        }
        .helperScreen("План поверх комнаты")
    }

    private var hint: String? {
        switch finder.corner {
        case .left?: return "Наведите прицел на левый угол стены у самого пола"
        case .right?: return "Теперь — на правый угол этой же стены"
        case nil: break
        }
        guard case .found = finder.phase else { return finder.needsHelp ? "Стены гладкие? Нажмите на комнату и покажите стену сами" : "Покажите камере две стены — она поймёт, где вы" }
        return aimed == nil ? "Наведите прицел на стену, дверь или окно" : nil
    }

    private var count: String? {
        guard let overlay else { return nil }
        let good = overlay.panels.filter { $0.tone == .good }.count, bad = overlay.bad.count
        guard good + bad > 0 else { return "сверяем…".tr }
        return bad == 0 ? String(format: "сошлось: %lld".tr, good) : String(format: "сошлось: %1$lld, нет: %2$lld".tr, good, bad)
    }

    // MARK: Кадр

    private func look() {
        guard let fit = finder.fit, finder.room == design.id || finder.room == nil else { if overlay != nil { overlay = nil; aimed = nil }; return }
        let next = PlanOverlay(finder.walls, fit: fit, floor: finder.floor, walls: known.walls, openings: known.openings)
        if next != overlay { overlay = next }
        let now = target(fit)
        if now != aimed { aimed = now }
    }

    /// На что смотрит прицел: сначала проём, потом сама стена.
    private func target(_ fit: PlanLocator.Fit) -> String? {
        guard finder.corner == nil, let hit = stage.ray(stage.middle),
              let spot = PlanLocator.spot(eye: hit.eye, ray: hit.ray, pose: fit.pose, floor: finder.floor, walls: finder.walls),
              let index = spot.wall, let wall = finder.walls.first(where: { $0.index == index }) else { return nil }
        let opening = wall.openings.first { item in
            let place = wall.fromLeft(item)
            return spot.along >= place.from && spot.along <= place.to && spot.up >= item.bottom && spot.up <= item.top
        }
        return opening?.id.uuidString ?? "wall-\(index)"
    }

    /// Отклонения из сравнения со сканом — по стенам и проёмам плана.
    private var known: (walls: [Int: PlanOverlay.Off], openings: [UUID: PlanOverlay.Off]) {
        guard let report else { return ([:], [:]) }
        let names = WallNames(design)
        var walls: [Int: PlanOverlay.Off] = [:], openings: [UUID: PlanOverlay.Off] = [:]
        for finding in report.findings {
            switch finding.kind {
            case .wall:
                guard let side = names.side(finding.number) else { continue }
                let off = PlanOverlay.Off(isBad: finding.status != .ok, mm: finding.value)
                // Сторона из нескольких кусков: показываем худший.
                if let old = walls[side], abs(old.mm) >= abs(off.mm) { continue }
                walls[side] = off
            case .opening, .openingKind, .openingMissing:
                let ends = finding.designShape
                guard ends.count == 2, let segment = design.segments.first(where: { $0.start.distance(to: ends[0]) < 0.02 && $0.end.distance(to: ends[1]) < 0.02 }) else { continue }
                let fault: PlanOverlay.Fault = finding.isMissing ? .missing : (finding.kind == .openingKind ? .otherKind : .size)
                openings[segment.id] = PlanOverlay.Off(isBad: finding.status != .ok, mm: finding.value, fault: fault)
            default: continue
            }
        }
        return (walls, openings)
    }

    // MARK: Рисунок

    private func tone(_ panel: PlanOverlay.Panel) -> Color {
        switch panel.tone {
        case .plain: return Theme.onScene
        case .good: return Theme.sceneGood
        case .bad: return Theme.sceneDanger
        }
    }

    private func draw(_ context: GraphicsContext, _ screen: ScreenView) {
        guard let overlay else { return }
        for panel in overlay.panels {
            let points = screen.polygon(panel.corners)
            guard points.count > 2, let first = points.first else { continue }
            var shape = Path()
            shape.move(to: first)
            for point in points.dropFirst() { shape.addLine(to: point) }
            shape.closeSubpath()
            let colour = tone(panel), on = panel.id == aimed
            if panel.tone != .plain || on { context.fill(shape, with: .color(colour.opacity(on ? 0.32 : 0.16))) }
            context.stroke(shape, with: .color(colour), style: StrokeStyle(lineWidth: panel.isOpening ? 4 : (on ? 5 : 3), lineJoin: .round, dash: panel.tone == .plain ? [10, 8] : []))
        }
        for panel in overlay.bad {
            guard let off = panel.off, let at = screen.point(panel.middle) else { continue }
            let note: String
            switch panel.fault {
            case .size: note = (off > 0 ? "+" : "−") + AcceptanceUnits.text(abs(off).rounded())
            case .missing: note = "нет проёма".tr
            case .otherKind: note = "другой тип проёма".tr
            }
            context.plate(note, at: at, fill: Theme.Day.danger)
        }
    }

    // MARK: Замечание

    private func name(_ panel: PlanOverlay.Panel) -> String {
        guard panel.isOpening, let wall = finder.walls.first(where: { $0.index == panel.wall }), let opening = wall.openings.first(where: { $0.id.uuidString == panel.id }) else { return MaketWalls.title(panel.wall) }
        return RoomWallText.title(opening.kind).tr + " · " + MaketWalls.title(panel.wall)
    }

    private func words(_ panel: PlanOverlay.Panel) -> String {
        guard panel.tone == .bad, let off = panel.off else { return (panel.tone == .good ? "по плану" : "ещё не сверили: покажите её камере целиком").tr }
        switch panel.fault {
        case .size: break
        case .missing: return "в комнате этого проёма нет".tr
        case .otherKind: return "в комнате другой тип проёма".tr
        }
        let size = AcceptanceUnits.text(abs(off).rounded())
        if panel.isOpening { return String(format: "расходится с планом на %@".tr, size) }
        return String(format: (off > 0 ? "дальше, чем по плану, на %@" : "ближе, чем по плану, на %@").tr, size)
    }

    private func card(_ panel: PlanOverlay.Panel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: panel.tone == .bad ? "exclamationmark" : (panel.tone == .good ? "checkmark" : "eye")).font(.headline)
                    .foregroundStyle(panel.tone == .bad ? Theme.onScene : Theme.onAccent)
                    .frame(width: 40, height: 40).background(panel.tone == .bad ? Theme.Day.danger : Theme.fill, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name(panel)).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    Text(verbatim: words(panel)).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.9))
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if panel.tone == .bad {
                MaketButton(title: written.contains(panel.id) ? "Замечание записано" : (busy ? "Сохраняем…" : "Записать замечание"), icon: written.contains(panel.id) ? "checkmark" : "plus", fill: true) { write(panel) }
                    .disabled(busy || written.contains(panel.id))
            }
        }
        .environment(\.colorScheme, .dark)
        .padding(14).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func write(_ panel: PlanOverlay.Panel) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            var draft = store.remarkDraft(in: store.acceptancePlace(design.id))
            draft.title = String(format: "%@ не по плану".tr, name(panel))
            draft.detail = words(panel) + ". " + (report == nil ? "Измерено камерой, точность 2–3 см." : "По скану комнаты.").tr
            draft.wall = panel.wall
            if let image = await stage.photo() {
                draft.photo = try? store.addProjectPhoto(image, caption: draft.title, roomID: design.id, wall: panel.wall, hidden: nil, takenAt: Date())
            }
            guard let remark = store.addRemark(draft) else { Haptics.warning(); return }
            Haptics.success()
            written.insert(panel.id)
            UndoCenter.shared.saved(String(format: "Замечание %lld записано".tr, remark.number), button: "Открыть") {
                dismiss()
                AppNavigator.shared.open(.remark(remark.id))
            }
        }
    }
}

// MARK: - «Что это меняет»

/// Дверь не встанет, шкаф короче, окно — по новому проёму: последствия отклонений словами.
struct BuiltImpactCard: View {
    let list: [BuiltImpact]
    /// Мебели в комнате ещё нет — про шкафы и кухню сказать нечего.
    let hasDesign: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Что это меняет").font(.cardTitle).foregroundStyle(Theme.ink)
            if list.isEmpty {
                Text("Двери, окна и мебель из дизайна войдут, как задумано.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            ForEach(list) { item in row(item) }
            if !hasDesign {
                Text("Выберите дизайн комнаты — проверим и мебель: шкаф, кухню, кровать.").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func title(_ thing: BuiltImpact.Thing) -> String {
        switch thing {
        case .door(let number): return String(format: "Дверь %d".tr, number)
        case .window(let number): return String(format: "Окно %d".tr, number)
        case .item(let name): return name.tr
        }
    }

    private func verdict(_ item: BuiltImpact) -> (words: String, symbol: String, ink: Color, tint: Color) {
        switch item.verdict {
        case .wontFit: return ("не встанет", "xmark", Theme.danger, Theme.dangerTint)
        case .order: return ("другой размер", "ruler", Theme.warning, Theme.accentTint)
        case .fits: return ("встанет", "checkmark", Theme.success, Theme.successTint)
        }
    }

    private func row(_ item: BuiltImpact) -> some View {
        let look = verdict(item)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: look.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(look.ink).frame(width: 34, height: 34)
                .background(look.tint, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title(item.thing) + " — " + look.words.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: item.text).font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            if let size = item.size {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: size).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Text("заказать").font(.footnote).foregroundStyle(Theme.muted)
                }
                .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

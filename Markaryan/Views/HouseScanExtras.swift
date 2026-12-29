import SwiftUI
import UIKit
import AVFoundation
import simd

/// Подсказки при обходе — текстом на экране. Голоса iPhone в приложении нет; понадобятся подсказки вслух — только голосом Ники
/// (`HumanVoice`), готовыми фразами. Звук телефона этот экран не трогает: раньше, закрываясь, он глушил звонок с Никой.
@MainActor final class HouseScanVoice: ObservableObject {
    func prepare() {}
    func say(_ hint: HouseScanHint) {}
    func speak(_ phrase: String) {}
    func stop() {}
}

/// Подсказки съёмки рукой: человек смотрит на стены и под ноги, а не в экран. Новое предупреждение — толчок, «можно
/// заканчивать» — двойной. То же самое ещё раз — не раньше чем через четыре секунды, любые два — не чаще раза в секунду.
@MainActor final class ScanBuzz: ObservableObject {
    private var last = ""
    private var at = Date.distantPast

    /// Звать, когда подсказка на экране сменилась. `warning` — что‑то не так, `done` — можно заканчивать.
    func feel(_ text: String, warning: Bool, done: Bool = false) {
        guard warning || done else { return }
        let now = Date(), gap = now.timeIntervalSince(at)
        guard gap > (text == last ? 4 : 1) else { return }
        last = text
        at = now
        if done { double() } else { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
    }

    private func double() {
        Haptics.success()
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            Haptics.success()
        }
    }
}

/// Мини‑карта сверху: точки стен, куда смотрела камера (контур дома проявляется по ходу), путь и где вы сейчас.
struct HouseScanMiniMap: View {
    let wallPoints: [SIMD2<Float>]
    let track: [SIMD2<Float>]
    let here: (position: SIMD2<Float>, heading: Float)?

    var body: some View {
        Canvas { context, size in
            let all = wallPoints + track + (here.map { [$0.position] } ?? [])
            guard let first = all.first else { return }
            var minP = first, maxP = first
            for p in all { minP = simd_min(minP, p); maxP = simd_max(maxP, p) }
            let span = max(maxP.x - minP.x, maxP.y - minP.y, 4)
            let scale = Float(min(size.width, size.height) - 16) / span
            let mid = (minP + maxP) / 2
            func point(_ p: SIMD2<Float>) -> CGPoint {
                CGPoint(x: size.width / 2 + CGFloat((p.x - mid.x) * scale), y: size.height / 2 + CGFloat((p.y - mid.y) * scale))
            }
            for p in wallPoints {
                let c = point(p)
                context.fill(Path(ellipseIn: CGRect(x: c.x - 1.3, y: c.y - 1.3, width: 2.6, height: 2.6)), with: .color(Theme.fill.opacity(0.9)))
            }
            if track.count > 1 {
                var path = Path()
                path.move(to: point(track[0]))
                for p in track.dropFirst() { path.addLine(to: point(p)) }
                context.stroke(path, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            if let here {
                let c = point(here.position)
                let a = CGFloat(here.heading)
                var arrow = Path()
                arrow.move(to: CGPoint(x: c.x + 9 * sin(a), y: c.y - 9 * cos(a)))
                arrow.addLine(to: CGPoint(x: c.x + 5 * sin(a + 2.5), y: c.y - 5 * cos(a + 2.5)))
                arrow.addLine(to: CGPoint(x: c.x + 5 * sin(a - 2.5), y: c.y - 5 * cos(a - 2.5)))
                arrow.closeSubpath()
                context.fill(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)), with: .color(Theme.fill.opacity(0.3)))
                context.fill(arrow, with: .color(Theme.fill))
                context.stroke(arrow, with: .color(.white), lineWidth: 1)
            }
        }
        // Подложка — тёмное стекло карточки HUD (ScanMapCard).
        .accessibilityLabel("Карта обхода")
    }
}

/// Расстояние до стены: зелёный — 3–6 м (так точнее всего), жёлтый — ближе или дальше, и сказано, куда идти.
struct HouseScanDistanceChip: View {
    let meters: Float?

    var body: some View {
        if let meters {
            let good = meters >= 3 && meters <= 6
            HStack(spacing: 5) {
                Image(systemName: "arrow.left.and.right").font(.caption2.weight(.semibold))
                Text(Units.length(Double(meters), digits: 1) + (good ? "" : " · " + (meters < 3 ? "отойдите" : "подойдите").tr))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(good ? Theme.onScene : Theme.onAccent)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(good ? Theme.Day.success : Theme.fill, in: MaketPlate())
            .accessibilityElement(children: .combine)
            .accessibilityHint("До стены")
        }
    }
}


/// Мини‑карта квартиры при скане комнат: контуры снятых комнат с номерами и где вы сейчас (вид сверху).
struct RoomScanMiniMap: View {
    struct Room: Identifiable {
        let id: UUID
        let number: Int
        let outline: [SIMD2<Float>]
        /// Комната, которую снимают сейчас: окна, двери и мебель появляются на карте, как только их нашли.
        var windows: [[SIMD2<Float>]] = []
        var doors: [[SIMD2<Float>]] = []
        var things: [[SIMD2<Float>]] = []
    }
    let rooms: [Room]
    let here: (position: SIMD2<Float>, heading: Float)?

    var body: some View {
        Canvas { context, size in
            let all = rooms.flatMap(\.outline) + (here.map { [$0.position] } ?? [])
            guard let first = all.first else { return }
            var minP = first, maxP = first
            for p in all { minP = simd_min(minP, p); maxP = simd_max(maxP, p) }
            let span = max(maxP.x - minP.x, maxP.y - minP.y, 3)
            let scale = Float(min(size.width, size.height) - 18) / span
            let mid = (minP + maxP) / 2
            func point(_ p: SIMD2<Float>) -> CGPoint {
                CGPoint(x: size.width / 2 + CGFloat((p.x - mid.x) * scale), y: size.height / 2 + CGFloat((p.y - mid.y) * scale))
            }
            for room in rooms where room.outline.count >= 3 {
                var path = Path()
                path.move(to: point(room.outline[0]))
                for p in room.outline.dropFirst() { path.addLine(to: point(p)) }
                path.closeSubpath()
                context.fill(path, with: .color(Theme.fill.opacity(0.22)))
                func shape(_ points: [SIMD2<Float>], closed: Bool) -> Path {
                    var path = Path()
                    path.addLines(points.map(point))
                    if closed { path.closeSubpath() }
                    return path
                }
                for thing in room.things where thing.count >= 3 {
                    context.fill(shape(thing, closed: true), with: .color(.white.opacity(0.45)))
                    context.stroke(shape(thing, closed: true), with: .color(.white.opacity(0.9)), lineWidth: 1)
                }
                context.stroke(path, with: .color(.white), lineWidth: 2)
                for window in room.windows { context.stroke(shape(window, closed: false), with: .color(Theme.rgb(0x7CC7FF)), style: StrokeStyle(lineWidth: 4, lineCap: .round)) }
                for door in room.doors { context.stroke(shape(door, closed: false), with: .color(Theme.fill), style: StrokeStyle(lineWidth: 4, lineCap: .round)) }
                // Мебель и так видно; номер поверх неё только мешал бы.
                guard room.things.isEmpty else { continue }
                let c = room.outline.reduce(SIMD2<Float>(0, 0), +) / Float(room.outline.count)
                context.draw(Text("\(room.number)").font(.caption2.weight(.semibold)).foregroundColor(.white), at: point(c))
            }
            if let here {
                let c = point(here.position)
                let a = CGFloat(here.heading)
                var arrow = Path()
                arrow.move(to: CGPoint(x: c.x + 9 * sin(a), y: c.y - 9 * cos(a)))
                arrow.addLine(to: CGPoint(x: c.x + 5 * sin(a + 2.5), y: c.y - 5 * cos(a + 2.5)))
                arrow.addLine(to: CGPoint(x: c.x + 5 * sin(a - 2.5), y: c.y - 5 * cos(a - 2.5)))
                arrow.closeSubpath()
                context.fill(Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)), with: .color(Theme.fill.opacity(0.3)))
                context.fill(arrow, with: .color(Theme.fill))
                context.stroke(arrow, with: .color(.white), lineWidth: 1)
            }
        }
        // Подложка — тёмное стекло карточки HUD (ScanMapCard).
        .accessibilityLabel("Карта комнат")
    }
}

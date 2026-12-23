import SwiftUI
import UIKit
import AVFoundation
import simd

/// Голосовые подсказки при обходе: человек смотрит на дом, а не в экран. Язык — как у приложения.
@MainActor final class HouseScanVoice: ObservableObject {
    /// Голосовые подсказки убраны: подсказки — только текстом на экране.
    let enabled = false
    private let synth = AVSpeechSynthesizer()
    private var lastText = ""
    private var lastTime = Date.distantPast

    private var voiceLanguage: String {
        let code = AppLanguage.code
        if code.hasPrefix("ru") { return "ru-RU" }
        if code.hasPrefix("es") { return "es-ES" }
        if code.hasPrefix("zh") { return "zh-CN" }
        return "en-US"
    }

    func prepare() {
        // Подсказки слышно и при беззвучном режиме; музыку приглушаем, а не останавливаем.
        // Голоса нет — звук и музыку на телефоне не трогаем.
    }

    func say(_ hint: HouseScanHint) {
        guard enabled else { return }
        let text = hint.text.tr
        let now = Date()
        // Новая подсказка — сразу (если прошлая договорена или прошло 3 с); «Идите дальше» — не чаще раза в 20 с.
        if text == lastText { return }
        if hint == .keepGoing && now.timeIntervalSince(lastTime) < 20 { return }
        if synth.isSpeaking && now.timeIntervalSince(lastTime) < 3 { return }
        lastText = text
        lastTime = now
        synth.stopSpeaking(at: .word)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: voiceLanguage)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synth.speak(utterance)
    }

    /// Любая фраза (подсказки скана комнаты RoomPlan): не повторяем ту же чаще раза в 6 с.
    func speak(_ phrase: String) {
        guard enabled else { return }
        let text = phrase.tr
        let now = Date()
        if text == lastText && now.timeIntervalSince(lastTime) < 6 { return }
        if synth.isSpeaking && now.timeIntervalSince(lastTime) < 2.5 { return }
        lastText = text
        lastTime = now
        synth.stopSpeaking(at: .word)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: voiceLanguage)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synth.speak(utterance)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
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
                Image(systemName: "arrow.left.and.right").font(.caption2.weight(.bold))
                Text(Units.length(Double(meters), digits: 1) + (good ? "" : " · " + (meters < 3 ? "отойдите" : "подойдите").tr))
                    .font(.subheadline.weight(.bold).monospacedDigit())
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
                context.stroke(path, with: .color(.white), lineWidth: 2)
                let c = room.outline.reduce(SIMD2<Float>(0, 0), +) / Float(room.outline.count)
                context.draw(Text("\(room.number)").font(.caption2.weight(.bold)).foregroundColor(.white), at: point(c))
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

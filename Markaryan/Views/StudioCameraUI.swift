import SwiftUI

// MARK: - Камера студии в 3D: ползунок высоты «Сверху … Глаза» и подсказка про щипок
// Ползунок следит за ригом (`StudioCameraRig` публикует высоту ~12 раз в секунду); места на экране выбирает хозяин.

/// Вертикальный ползунок высоты камеры у правого края (плашка у столбика справа): вверху — вид сверху, внизу — глаза.
/// Тянуть — камера плавно меняет высоту и наклон; касание подписи — сразу туда.
struct StudioHeightSlider: View {
    @ObservedObject var rig: StudioCameraRig
    /// Высота всего ползунка, pt.
    var length: CGFloat = 200

    /// Значение под пальцем; после отпускания — `pending`, пока камера не догонит (бегунок не прыгает назад).
    @State private var dragValue: Double?
    @State private var pending: Double?
    @State private var lastSent: Double?
    /// Палец на дорожке. Гаснет и тогда, когда жест перебила система и `onEnded` не пришёл.
    @GestureState private var held = false
    @ObservedObject private var prefs = StudioPrefs.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 64
    private static let labelHeight: CGFloat = 44
    private static let thumb: CGFloat = 28
    /// Подпись 13; с крупным шрифтом растёт до 16, как у столбика.
    @ScaledMetric(relativeTo: .footnote) private var labelSize: CGFloat = 13

    /// Что показывает бегунок: палец, затем выбранное, затем сама камера.
    private var shown: Double { dragValue ?? pending ?? rig.heightFraction }

    var body: some View {
        VStack(spacing: 0) {
            end("Сверху", value: 1)
            GeometryReader { geo in track(height: geo.size.height) }
            end("Глаза", value: 0)
        }
        .frame(width: Self.width, height: length)
        .glassSurface(in: MaketPlate())
        .onChange(of: rig.heightFraction) { _, value in
            if let p = pending, abs(value - p) < 0.02 { pending = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Высота камеры"))
        .accessibilityValue(Text(Self.heightText(rig.eyeHeightMeters, units: prefs.units)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: jump(to: min(1, shown + 0.1))
            case .decrement: jump(to: max(0, shown - 0.1))
            @unknown default: break
            }
        }
    }

    /// Подпись края: «Сверху» и «Глаза»; край, где камера сейчас, — жирнее и темнее.
    /// Касание — камера туда.
    private func end(_ title: LocalizedStringKey, value: Double) -> some View {
        let here = abs(shown - value) < 0.03
        return Button { jump(to: value) } label: {
            Text(title)
                .font(.system(size: min(labelSize, 16), weight: here ? .black : .bold))
                .foregroundStyle(here ? Theme.ink : Theme.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: Self.width, height: Self.labelHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Высота камеры в единицах студии, шагом 5 см: цифры не мелькают, пока камера плывёт.
    private static func heightText(_ meters: Double, units: StudioUnits) -> String {
        units.length((max(meters, 0) / 0.05).rounded() * 0.05)
    }

    private func track(height: CGFloat) -> some View {
        let travel = max(height - Self.thumb, 1)
        // Центр бегунка: 1 — вверху («сверху»), 0 — внизу («глаза»).
        let y = Self.thumb / 2 + CGFloat(1 - min(max(shown, 0), 1)) * travel
        return ZStack(alignment: .top) {
            // Ровная серая дорожка 4 pt, бегунок — жёлтый круг в белом ободке 3 pt.
            MaketPlate().fill(Theme.faint.opacity(0.5))
                .frame(width: 4, height: max(travel + 4, 0))
                .offset(y: Self.thumb / 2 - 2)
            Circle().fill(Theme.fill)
                .overlay(Circle().strokeBorder(Theme.panel, lineWidth: 3))
                .frame(width: Self.thumb, height: Self.thumb)
                .shadow(color: Theme.raisedShadow, radius: 5, x: 0, y: 2)
                .offset(y: y - Self.thumb / 2)
        }
        .frame(width: Self.width, height: height, alignment: .top)
        .contentShape(Rectangle())
        .animation(dragValue == nil && !reduceMotion ? .easeOut(duration: 0.15) : nil, value: shown)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($held) { _, on, _ in on = true }
                .onChanged { drag in
                    let value = 1 - Double((drag.location.y - Self.thumb / 2) / travel)
                    move(to: min(max(value, 0), 1))
                }
                .onEnded { _ in finish() }
        )
        .onChange(of: held) { _, on in if !on { DispatchQueue.main.async { if dragValue != nil { finish() } } } }
    }

    private func move(to value: Double) {
        let before = dragValue ?? shown
        if dragValue == nil { pending = nil }
        dragValue = value
        // Щелчок на краях: «сверху» и «глаза».
        if (value <= 0 && before > 0) || (value >= 1 && before < 1) { Haptics.selection() }
        if let last = lastSent, abs(last - value) < 0.004 { return }
        lastSent = value
        rig.setHeightFraction(value, animated: true)
    }

    private func finish() {
        if let value = dragValue {
            if lastSent != value { rig.setHeightFraction(value, animated: true) }
            settle(value)
        }
        dragValue = nil
        lastSent = nil
        rig.finishHeightChange()
    }

    /// Касание подписи или VoiceOver: сразу туда (от нынешней позы камеры).
    private func jump(to value: Double) {
        Haptics.selection()
        rig.finishHeightChange()
        rig.setHeightFraction(value, animated: true)
        rig.finishHeightChange()
        settle(value)
    }

    /// Бегунок стоит на выбранном, пока камера не догонит (не дольше 1,2 с).
    private func settle(_ value: Double) {
        pending = value
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if pending == value { pending = nil }
        }
    }
}

/// Тёмная подсказка в 3D, первые два раза: щипок опускает камеру к глазам. Касание — закрыть, сама уходит через 9 с.
struct StudioCameraHint: View {
    /// Сколько раз уже показана; после двух больше не мешает.
    @AppStorage("studio.cameraHint.count") private var count = 0
    @State private var visible = false
    @State private var started = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Текст подсказки (русский ключ). Камера опускается, когда пальцы расходятся (приближение).
    static let text = "Разведите пальцы — камера плавно опустится к глазам, как будто вы зашли в комнату"

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: 0, height: 0)
            if visible {
                Button(action: hide) { chip }
                    .buttonStyle(.pressScale)
                    .accessibilityHint(Text("Закрыть"))
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
            }
        }
        .onAppear(perform: appear)
    }

    private var chip: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "hand.draw.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.sceneAccent)
                .frame(width: 32, height: 32)
                .background(Theme.onScene.opacity(0.14), in: MaketPlate())
            Text(Self.text.tr)
                .maketFont(15, .semibold, relativeTo: .subheadline)
                .foregroundStyle(Theme.onScene)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.onScene.opacity(0.8))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 320, alignment: .leading)
        .background(Theme.bar, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func appear() {
        guard !started else { return }
        started = true
        guard count < 2 else { return }
        count += 1
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86).delay(0.6)) { visible = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            hide()
        }
    }

    private func hide() {
        guard visible else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { visible = false }
    }
}

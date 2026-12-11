import SwiftUI

// MARK: - Камера студии в 3D: ползунок высоты «Сверху … Глаза», подсказка про щипок, подпись «Камера 1,6 м · Гостиная»
// Все три следят за ригом (`StudioCameraRig` публикует высоту ~12 раз в секунду); места на экране выбирает хозяин.

/// Вертикальный ползунок высоты камеры у правого края (стеклянная капсула 44 pt): вверху — вид сверху, внизу — глаза.
/// Тянуть — камера плавно меняет высоту и наклон; касание подписи — сразу туда.
struct StudioHeightSlider: View {
    @ObservedObject var rig: StudioCameraRig
    /// Высота всего ползунка, pt.
    var length: CGFloat = 200

    /// Значение под пальцем; после отпускания — `pending`, пока камера не догонит (бегунок не прыгает назад).
    @State private var dragValue: Double?
    @State private var pending: Double?
    @State private var lastSent: Double?
    @ObservedObject private var prefs = StudioPrefs.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 44
    /// Подпись края; зона касания — 44 pt (по 5 pt сверху и снизу).
    private static let labelHeight: CGFloat = 34
    private static let thumb: CGFloat = 24

    /// Что показывает бегунок: палец, затем выбранное, затем сама камера.
    private var shown: Double { dragValue ?? pending ?? rig.heightFraction }

    var body: some View {
        VStack(spacing: 0) {
            end("Сверху", value: 1)
            GeometryReader { geo in track(height: geo.size.height) }
            end("Глаза", value: 0)
        }
        .frame(width: Self.width, height: length)
        .glassSurface(in: Capsule())
        .onChange(of: rig.heightFraction) { _, value in
            if let p = pending, abs(value - p) < 0.02 { pending = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Высота камеры"))
        .accessibilityValue(Text(StudioCameraChip.heightText(rig.eyeHeightMeters, units: prefs.units)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: jump(to: min(1, shown + 0.1))
            case .decrement: jump(to: max(0, shown - 0.1))
            @unknown default: break
            }
        }
    }

    /// Подпись края: «СВЕРХУ» — графитовая, «ГЛАЗА» — изумрудная; край, где камера сейчас, — жирнее и темнее.
    /// Касание — камера туда.
    private func end(_ title: LocalizedStringKey, value: Double) -> some View {
        let here = abs(shown - value) < 0.03
        let tint = value > 0.5 ? (here ? Theme.ink : Theme.inkSecondary) : Theme.accentDeep
        return Button { jump(to: value) } label: {
            Text(title)
                .font(.system(size: 10, weight: here ? .black : .heavy))
                .tracking(0.2)
                .textCase(.uppercase)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: Self.width, height: Self.labelHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tapArea(5, .vertical)
    }

    private func track(height: CGFloat) -> some View {
        let travel = max(height - Self.thumb, 1)
        // Центр бегунка: 1 — вверху («сверху»), 0 — внизу («глаза»).
        let y = Self.thumb / 2 + CGFloat(1 - min(max(shown, 0), 1)) * travel
        return ZStack(alignment: .top) {
            // Ровная серая дорожка 4 pt, бегунок — изумрудный круг 24 pt в белом ободке 3 pt.
            Capsule().fill(Theme.faint.opacity(0.5))
                .frame(width: 4, height: max(travel + 4, 0))
                .offset(y: Self.thumb / 2 - 2)
            Circle().fill(Theme.accent)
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
                .onChanged { drag in
                    let value = 1 - Double((drag.location.y - Self.thumb / 2) / travel)
                    move(to: min(max(value, 0), 1))
                }
                .onEnded { _ in finish() }
        )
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
    /// Подложка: #0F172A, как у меню над предметом.
    static let fill = Color(red: 0.059, green: 0.090, blue: 0.165)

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
            Image(systemName: "hand.pinch.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.mint)
                .frame(width: 32, height: 32)
                .background(Theme.onAccent.opacity(0.12), in: Circle())
            Text(Self.text.tr)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.onAccent.opacity(0.6))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 300, alignment: .leading)
        .background(Self.fill.opacity(0.94), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.black.opacity(0.22), radius: 12, x: 0, y: 6)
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

/// Подпись внизу слева: «Камера 160 см · Гостиная» — высота камеры над полом (в единицах «Вид и привязки», как
/// размеры предметов) и комната. Не шире `maxWidth`: длинное название комнаты обрезается с конца, высота — никогда.
struct StudioCameraChip: View {
    @ObservedObject var rig: StudioCameraRig
    /// Комната (русский ключ или готовое имя); nil — сама по камере, если дана студия.
    let roomName: String?
    /// Студия: комната под камерой — по мере движения камеры.
    var studio: ProStudioController? = nil
    /// Наибольшая ширина подписи (до «Отменить / Вернуть» в той же строке); nil — без предела.
    var maxWidth: CGFloat? = nil
    @ObservedObject private var prefs = StudioPrefs.shared

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: rig.heightFraction < 0.03 ? "eye.fill" : (rig.eyeHeightMeters > 3.2 ? "square.grid.3x3.topleft.filled" : "video.fill"))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.accent)
            Text(head)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            if let name {
                Text(verbatim: "· " + name.tr)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .glassSurface(in: Capsule())
        .frame(maxWidth: maxWidth, alignment: .leading)
        .opacity(rig.hasPose ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
    }

    /// Комната под камерой; nil — не известна.
    private var name: String? {
        guard let name = roomName ?? studio?.cameraRoomName, !name.isEmpty else { return nil }
        return name
    }

    /// Высоко над домом цифра «65 м» ничего не говорит — просто «Вид сверху».
    private var high: Bool { rig.eyeHeightMeters > 3.2 }

    private var head: String {
        high ? "Вид сверху".tr : String(format: "Камера %@".tr, Self.heightText(rig.eyeHeightMeters, units: prefs.units))
    }

    /// Для VoiceOver — целиком: «Камера 160 см · Гостиная».
    private var spoken: String {
        guard let name else { return head }
        if high { return String(format: "Вид сверху · %@".tr, name.tr) }
        return String(format: "Камера %@ · %@".tr, Self.heightText(rig.eyeHeightMeters, units: prefs.units), name.tr)
    }

    /// Высота камеры в единицах студии, шагом 5 см: цифры не мелькают, пока камера плывёт.
    static func heightText(_ meters: Double, units: StudioUnits) -> String {
        units.length((max(meters, 0) / 0.05).rounded() * 0.05)
    }
}

extension StudioCameraChip {
    /// Студия: высота и комната под камерой — сами. `maxWidth` — до кнопок в той же строке.
    init(studio: ProStudioController, maxWidth: CGFloat? = nil) {
        self.init(rig: studio.cameraRig, roomName: nil, studio: studio, maxWidth: maxWidth)
    }
}

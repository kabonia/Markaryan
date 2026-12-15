import SwiftUI

// MARK: - «Макет · Движение» (раздел 17): общие анимации для всех экранов.
//
// `.maketPress()` — сжатие 0,96 с пружиной при нажатии;
// `.maketAppear(i)` — блоки появляются по очереди: сдвиг 18 pt, 0,5 с, шаг 42 мс (при возврате «назад» — сразу);
// `MaketCountUp` — число набегает от нуля за 0,8 с; `.maketFill(progress:)` — кольца и полосы заполняются за 0,9 с;
// `.maketShine()` — блик на главной кнопке; `MaketSuccess` — зелёная галочка и короткое конфетти;
// `MaketMotion.push / .tab / .sheetIn / .sheetOut` — переходы. При «Уменьшении движения» всё — проявление за 0,2 с.

enum MaketMotion {
    /// Переход на экран.
    static let push = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.42)
    /// Смена вкладки.
    static let tab = Animation.easeInOut(duration: 0.22)
    /// Лист выезжает — пружина.
    static let sheetIn = Animation.spring(response: 0.52, dampingFraction: 0.84)
    /// Лист уходит.
    static let sheetOut = Animation.easeIn(duration: 0.28)
    /// Нажатие — пружина.
    static let press = Animation.spring(response: 0.28, dampingFraction: 0.62)
    /// Появление блока.
    static let appear = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.5)
    /// Шаг между блоками при появлении.
    static let appearStep: Double = 0.042
    /// Набегание чисел.
    static let countUp: Double = 0.8
    /// Заполнение колец и полос.
    static let fill = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.9)
    /// Вместо движения при «Уменьшении движения».
    static let reduced = Animation.easeInOut(duration: 0.2)

    /// Анимация с учётом «Уменьшения движения».
    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation { reduceMotion ? reduced : animation }

    /// Экран открыт возвратом «назад»: блоки показываются сразу. Ставится навигацией перед возвратом и сбрасывается сам.
    @MainActor static var returning = false
}

// MARK: Нажатие

struct MaketPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(MaketMotion.resolved(MaketMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

private struct MaketPressModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pressed = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
            .opacity(pressed && reduceMotion ? 0.7 : 1)
            .animation(MaketMotion.resolved(MaketMotion.press, reduceMotion: reduceMotion), value: pressed)
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
    }
}

extension View {
    /// Сжатие до 0,96 с пружиной при нажатии. На кнопке лучше `.buttonStyle(MaketPressStyle())`; модификатор — для любых
    /// нажимаемых карточек (не мешает касаниям и прокрутке).
    func maketPress() -> some View { modifier(MaketPressModifier()) }
}

// MARK: Появление по очереди

private struct MaketAppearModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 18)
            .onAppear {
                guard !shown else { return }
                if MaketMotion.returning {
                    shown = true
                    return
                }
                let delay = reduceMotion ? 0 : Double(max(0, index)) * MaketMotion.appearStep
                withAnimation(MaketMotion.resolved(MaketMotion.appear, reduceMotion: reduceMotion).delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// Блок появляется по очереди: снизу на 18 pt за 0,5 с, следующий — через 42 мс. При возврате «назад» — сразу.
    func maketAppear(_ index: Int) -> some View { modifier(MaketAppearModifier(index: index)) }
}

// MARK: Набегание числа

/// Число набегает от нуля до `value` за 0,8 с (при «Уменьшении движения» — сразу, с проявлением).
struct MaketCountUp: View {
    let value: Double
    let format: (Double) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    init(value: Double, format: @escaping (Double) -> String) {
        self.value = value
        self.format = format
    }

    var body: some View {
        Text(format(shown))
            .monospacedDigit()
            .contentTransition(.numericText(value: shown))
            .task(id: value) { await run() }
            .accessibilityLabel(Text(format(value)))
    }

    private func run() async {
        if reduceMotion {
            withAnimation(MaketMotion.reduced) { shown = value }
            return
        }
        let start = shown
        let steps = 24
        for step in 1...steps {
            try? await Task.sleep(for: .seconds(MaketMotion.countUp / Double(steps)))
            if Task.isCancelled { return }
            let t = Double(step) / Double(steps)
            let eased = 1 - pow(1 - t, 3)
            shown = start + (value - start) * eased
        }
        shown = value
    }
}

// MARK: Заполнение колец и полос

private struct MaketFillModifier: Animatable, ViewModifier {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.mask(alignment: .leading) {
            GeometryReader { proxy in
                Rectangle().frame(width: proxy.size.width * CGFloat(min(max(progress, 0), 1)))
            }
        }
    }
}

private struct MaketFillDriver: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let progress: Double
    @State private var shown: Double = 0

    func body(content: Content) -> some View {
        content
            .modifier(MaketFillModifier(progress: shown))
            .onAppear { withAnimation(MaketMotion.resolved(MaketMotion.fill, reduceMotion: reduceMotion)) { shown = progress } }
            .onChange(of: progress) { _, value in
                withAnimation(MaketMotion.resolved(MaketMotion.fill, reduceMotion: reduceMotion)) { shown = value }
            }
    }
}

extension View {
    /// Полоса (или любой вид) заполняется слева направо до `progress` (0…1) за 0,9 с.
    func maketFill(progress: Double) -> some View { modifier(MaketFillDriver(progress: progress)) }
}

extension Shape {
    /// Кольцо или дуга: `Circle().maketFill(progress:)` — обводка рисуется до `progress` за 0,9 с.
    func maketFill(progress: Double, lineWidth: CGFloat, color: Color = Theme.accent) -> some View {
        MaketRingFill(shape: self, progress: progress, lineWidth: lineWidth, color: color)
    }
}

private struct MaketRingFill<S: Shape>: View {
    let shape: S
    let progress: Double
    let lineWidth: CGFloat
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        shape.trim(from: 0, to: CGFloat(min(max(shown, 0), 1)))
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .onAppear { withAnimation(MaketMotion.resolved(MaketMotion.fill, reduceMotion: reduceMotion)) { shown = progress } }
            .onChange(of: progress) { _, value in
                withAnimation(MaketMotion.resolved(MaketMotion.fill, reduceMotion: reduceMotion)) { shown = value }
            }
    }
}

// MARK: Блик на главной кнопке

private struct MaketShineModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(colors: [.white.opacity(0), .white.opacity(0.38), .white.opacity(0)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: proxy.size.width * 0.45)
                            .rotationEffect(.degrees(18))
                            .offset(x: phase * proxy.size.width * 1.5)
                    }
                    .allowsHitTesting(false)
                    .mask { content }
                }
            }
            .task {
                guard !reduceMotion else { return }
                while !Task.isCancelled {
                    phase = -1
                    try? await Task.sleep(for: .milliseconds(900))
                    withAnimation(.easeInOut(duration: 1.1)) { phase = 1 }
                    try? await Task.sleep(for: .seconds(3.6))
                }
            }
    }
}

extension View {
    /// Мягкий блик пробегает по главной кнопке экрана раз в несколько секунд.
    func maketShine() -> some View { modifier(MaketShineModifier()) }
}

// MARK: Успех

/// Зелёная галочка и короткое конфетти поверх экрана; сама закрывается через ~1,4 с.
struct MaketSuccess: View {
    @Binding var isPresented: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pop = false
    @State private var burst = false

    init(isPresented: Binding<Bool>) { _isPresented = isPresented }

    private static let colors: [Color] = [Theme.accent, Theme.warning, Theme.assistant, Theme.sky, Theme.accentTint]

    var body: some View {
        ZStack {
            if isPresented {
                if !reduceMotion {
                    ForEach(0..<18, id: \.self) { index in
                        let angle = Double(index) / 18 * 2 * .pi
                        let distance: CGFloat = burst ? CGFloat(90 + (index % 3) * 28) : 0
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Self.colors[index % Self.colors.count])
                            .frame(width: 7, height: 12)
                            .rotationEffect(.degrees(burst ? Double(index * 47) : 0))
                            .offset(x: cos(angle) * distance, y: sin(angle) * distance + (burst ? 30 : 0))
                            .opacity(burst ? 0 : 1)
                    }
                }
                Image(systemName: "checkmark")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 92, height: 92)
                    .background(Theme.accent, in: Circle())
                    .shadow(color: Theme.accent.opacity(0.35), radius: 18, x: 0, y: 8)
                    .scaleEffect(pop || reduceMotion ? 1 : 0.4)
                    .opacity(pop || reduceMotion ? 1 : 0)
                    .accessibilityLabel(Text("Готово"))
            }
        }
        .allowsHitTesting(false)
        .onChange(of: isPresented) { _, shown in if shown { play() } }
        .onAppear { if isPresented { play() } }
    }

    private func play() {
        pop = false
        burst = false
        Haptics.success()
        if reduceMotion {
            withAnimation(MaketMotion.reduced) { pop = true }
        } else {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.58)) { pop = true }
            withAnimation(.easeOut(duration: 0.9)) { burst = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation(MaketMotion.resolved(MaketMotion.sheetOut, reduceMotion: reduceMotion)) { isPresented = false }
        }
    }
}

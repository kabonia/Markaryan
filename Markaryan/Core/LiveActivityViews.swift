import ActivityKit
import AppIntents
import SwiftUI

// MARK: - Долгий процесс в Dynamic Island и на экране блокировки (Live Activity): смета по документам, прогулка
// по рендеру, рендер в студии. Общий файл приложения и расширения LiveActivity: модель и виды. Все тексты
// приходят из приложения уже переведёнными — своих строк у расширения нет.
//
// Живые эффекты, которые iOS разрешает в Live Activity, собраны в фирменный вид «золотая рулетка на чертеже»:
// • рулетка с делениями сама ползёт к расчётному окончанию (ProgressView по времени) — даже когда приложение свёрнуто;
// • обратный отсчёт «≈ 0:42» тикает сам; проценты при обновлении прокручиваются цифрами;
// • шаги процесса — точки, текущая растягивается в золотую капсулу; значок меняется с анимацией символа;
// • в конце — золотая печать «готово» и кнопка «Открыть».

struct ProcessActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Что происходит сейчас: «Читаем листы», «Кадр 3 из 6 · Гостиная», «Смета готова».
        var stage: String
        /// Последний известный прогресс, 0…1.
        var progress: Double
        /// Текущий шаг (с 0) и короткие названия шагов («Чтение», «Объёмы», «Цены»…); пусто — без шагов.
        var step: Int
        var steps: [String]
        /// Начало «живой» рулетки и расчётное окончание: между обновлениями шкала и отсчёт идут сами.
        var startedAt: Date
        var estimatedEnd: Date?
        var finished: Bool
        var failed: Bool
        /// Подпись кнопки в конце: «Открыть смету», «Гулять», «Смотреть».
        var action: String
        /// Подпись «×» для VoiceOver — переведённая приложением (у расширения своих строк нет).
        var hide: String = "Скрыть"
        /// Настоящее начало процесса (не сдвигается): прошедшее время тикает само — «идёт 3:12».
        var began: Date? = nil
        /// «≈ ещё 4 мин» — по настоящей скорости (готовое за прошедшее время), переведено приложением.
        var remaining: String? = nil
    }

    /// Свой номер процесса (чтобы найти его и после перезапуска приложения).
    var id: String
    /// smeta | walk | render
    var kind: String
    var title: String
    var symbol: String

    static func url(_ kind: String) -> URL { URL(string: "smetapro://process/\(kind)") ?? URL(fileURLWithPath: "/") }
}

enum ProcessPalette {
    // Исторические имена: теперь это графит экрана загрузки (фон карточки и тёмный текст на золоте).
    static let emerald = Color(red: 0.102, green: 0.106, blue: 0.122)
    static let emeraldLight = Color(red: 0.18, green: 0.184, blue: 0.204)
    static let gold = Color(red: 0.96, green: 0.79, blue: 0.43)
    static let goldDeep = Color(red: 0.8, green: 0.6, blue: 0.28)
    static let danger = Color(red: 1, green: 0.47, blue: 0.4)
    static let goldGradient = LinearGradient(colors: [gold, goldDeep], startPoint: .leading, endPoint: .trailing)
}

// MARK: Рулетка: шкала с делениями, золотая заливка; с расчётным окончанием — ползёт сама

struct ProcessRuler: View {
    let state: ProcessActivityAttributes.ContentState
    var height: CGFloat = 12

    var body: some View {
        ZStack {
            Capsule().fill(.white.opacity(0.1))
            fill
            ticks
        }
        .frame(height: height)
        .clipShape(Capsule())
    }

    @ViewBuilder private var fill: some View {
        if state.finished {
            Capsule().fill(state.failed ? AnyShapeStyle(ProcessPalette.danger.opacity(0.7)) : AnyShapeStyle(ProcessPalette.goldGradient))
        } else if state.began == nil, let end = state.estimatedEnd, end > state.startedAt {
            // Процесс старой версии: шкала по расчётному времени.
            ProgressView(timerInterval: state.startedAt...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
                .tint(ProcessPalette.gold)
                .scaleEffect(x: 1, y: height / 4, anchor: .center)
        } else {
            // Настоящий ход: сколько готово на самом деле (комнаты, кадры, этапы), а не «ползёт по часам».
            GeometryReader { geo in
                Capsule().fill(ProcessPalette.goldGradient).frame(width: max(height, geo.size.width * CGFloat(min(1, max(0, state.progress)))))
            }
        }
    }

    /// Деления как на рулетке: каждое пятое длиннее.
    private var ticks: some View {
        Canvas { context, size in
            let count = 40
            for index in 1..<count {
                let x = size.width * CGFloat(index) / CGFloat(count)
                let long = index % 5 == 0
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height * (long ? 0.62 : 0.34)))
                context.stroke(path, with: .color(.black.opacity(long ? 0.28 : 0.16)), lineWidth: long ? 1 : 0.6)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Шаги: точки, текущая — золотая капсула

struct ProcessStepDots: View {
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(state.steps.enumerated()), id: \.offset) { index, _ in
                let done = state.finished || index < state.step
                let current = !state.finished && index == state.step
                Capsule()
                    .fill(current ? AnyShapeStyle(ProcessPalette.goldGradient) : AnyShapeStyle(done ? ProcessPalette.gold.opacity(0.75) : .white.opacity(0.22)))
                    .frame(width: current ? 22 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: state.step)
    }
}

/// «Шаг 3 из 6 · Цены».
struct ProcessStepCaption: View {
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        if !state.steps.isEmpty, !state.finished {
            let index = min(max(0, state.step), state.steps.count - 1)
            Text("\(index + 1)/\(state.steps.count) · \(state.steps[index])")
                .font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(ProcessPalette.gold)
                .contentTransition(.numericText(value: Double(index)))
        }
    }
}

// MARK: Значок процесса: в конце — печать «готово» или знак ошибки (замена символа с анимацией)

struct ProcessGlyph: View {
    let symbol: String
    let state: ProcessActivityAttributes.ContentState

    var name: String { state.finished ? (state.failed ? "exclamationmark.triangle.fill" : "checkmark.seal.fill") : symbol }

    var body: some View {
        Image(systemName: name)
            .foregroundStyle(state.failed ? ProcessPalette.danger : ProcessPalette.gold)
            .contentTransition(.symbolEffect(.replace))
    }
}

/// Значок в золотом кольце прогресса.
struct ProcessBadge: View {
    let symbol: String
    let state: ProcessActivityAttributes.ContentState
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 3)
            Circle().trim(from: 0, to: state.finished ? 1 : CGFloat(min(1, max(0.02, state.progress))))
                .stroke(state.failed ? AnyShapeStyle(ProcessPalette.danger) : AnyShapeStyle(ProcessPalette.goldGradient), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            ProcessGlyph(symbol: symbol, state: state).font(.system(size: size * 0.4, weight: .semibold))
        }
        .frame(width: size, height: size)
    }
}

/// Сколько осталось: «≈ 0:42» (тикает сам), иначе проценты; в конце — «готово».
struct ProcessTimeLabel: View {
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        if state.finished {
            Image(systemName: state.failed ? "xmark" : "checkmark").font(.headline).foregroundStyle(state.failed ? ProcessPalette.danger : ProcessPalette.gold)
        } else if let began = state.began {
            // Настоящее время: сколько идёт (тикает само) и сколько осталось по настоящей скорости.
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 3) {
                    Image(systemName: "clock").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.6))
                    Text(began, style: .timer)
                        .font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(ProcessPalette.gold)
                        .multilineTextAlignment(.trailing).frame(width: 64, alignment: .trailing)
                }
                if let remaining = state.remaining {
                    Text(remaining).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
        } else if let end = state.estimatedEnd, end > Date() {
            VStack(alignment: .trailing, spacing: 0) {
                Text("≈").font(.caption2).foregroundStyle(.white.opacity(0.6))
                Text(timerInterval: Date()...end, countsDown: true)
                    .font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(ProcessPalette.gold)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 70)
            }
        } else {
            Text("\(Int((state.progress * 100).rounded()))%")
                .font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(ProcessPalette.gold)
                .contentTransition(.numericText(value: state.progress))
        }
    }
}

/// Справа в свёрнутом острове: проценты (прокручиваются), «3/6» или галочка.
struct ProcessCompactValue: View {
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        if state.finished {
            Image(systemName: state.failed ? "exclamationmark" : "checkmark").foregroundStyle(state.failed ? ProcessPalette.danger : ProcessPalette.gold)
        } else if let began = state.began {
            // Сколько идёт — тикает само; ход — кольцо слева.
            Text(began, style: .timer).font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(ProcessPalette.gold)
                .multilineTextAlignment(.trailing).frame(width: 44, alignment: .trailing)
        } else if let end = state.estimatedEnd, end > state.startedAt {
            ProgressView(timerInterval: state.startedAt...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.circular).tint(ProcessPalette.gold).frame(width: 20, height: 20)
        } else {
            Text("\(Int((state.progress * 100).rounded()))%").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(ProcessPalette.gold)
                .contentTransition(.numericText(value: state.progress))
        }
    }
}

/// Самый маленький вид (рядом другой процесс): кольцо, которое заполняется само.
struct ProcessMinimal: View {
    let symbol: String
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        if !state.finished, state.began != nil {
            ProcessRing(symbol: symbol, state: state)
        } else if !state.finished, let end = state.estimatedEnd, end > state.startedAt {
            ProgressView(timerInterval: state.startedAt...end, countsDown: false) { EmptyView() } currentValueLabel: {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(ProcessPalette.gold)
            }
            .progressViewStyle(.circular).tint(ProcessPalette.gold)
        } else {
            ProcessGlyph(symbol: symbol, state: state)
        }
    }
}

/// Слева в свёрнутом острове: кольцо настоящего хода (готово на самом деле) со значком процесса.
struct ProcessRing: View {
    let symbol: String
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        if state.finished || state.began == nil {
            ProcessGlyph(symbol: symbol, state: state)
        } else {
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
                Circle().trim(from: 0, to: CGFloat(min(1, max(0.04, state.progress))))
                    .stroke(ProcessPalette.gold, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(ProcessPalette.gold)
            }
            .frame(width: 22, height: 22)
        }
    }
}

// MARK: Развёрнутый остров (низ) и экран блокировки

struct ProcessDetails: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.stage).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                    .contentTransition(.opacity)
                Spacer(minLength: 6)
                ProcessStepCaption(state: state)
            }
            ProcessRuler(state: state)
            if !state.finished, state.began != nil {
                // Под шкалой — сколько готово и сколько осталось (по настоящей скорости).
                HStack {
                    Text("\(Int((state.progress * 100).rounded())) %").font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(ProcessPalette.gold)
                        .contentTransition(.numericText(value: state.progress))
                    Spacer(minLength: 6)
                    if let remaining = state.remaining {
                        Text(remaining).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                }
            }
            if !state.steps.isEmpty, !state.finished { ProcessStepDots(state: state) }
            if state.finished, !state.failed {
                Link(destination: ProcessActivityAttributes.url(attributes.kind)) {
                    Label(state.action, systemImage: "arrow.up.forward.app.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(ProcessPalette.emerald)
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .background(ProcessPalette.goldGradient, in: Capsule())
                }
            }
        }
    }
}

/// «×» в Dynamic Island и на экране блокировки: карточка не нужна — убрать её. Сама работа продолжается,
/// результат будет в приложении (кадры и видео — ещё и в «Мои файлы»).
struct CloseProcessActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Скрыть"
    static let isDiscoverable = false
    @Parameter(title: "Процесс") var id: String

    init() {}
    init(id: String) { self.id = id }

    func perform() async throws -> some IntentResult {
        for activity in Activity<ProcessActivityAttributes>.activities where activity.attributes.id == id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}

struct ProcessCloseButton: View {
    let id: String
    let label: String

    var body: some View {
        Button(intent: CloseProcessActivityIntent(id: id)) {
            Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                .frame(width: 26, height: 26).background(.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

/// Тонкая чертёжная сетка — фон экрана блокировки.
struct ProcessBlueprint: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 14
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += step }
            var y: CGFloat = 0
            while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += step }
            context.stroke(path, with: .color(.white.opacity(0.05)), lineWidth: 0.5)
        }
    }
}

struct ProcessLockScreenView: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ProcessBadge(symbol: attributes.symbol, state: state, size: 52)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(attributes.title).font(.system(.headline, design: .default).weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 6)
                    ProcessTimeLabel(state: state)
                    ProcessCloseButton(id: attributes.id, label: state.hide)
                }
                ProcessDetails(attributes: attributes, state: state)
            }
        }
        .padding(16)
        .background(ProcessBlueprint())
    }
}

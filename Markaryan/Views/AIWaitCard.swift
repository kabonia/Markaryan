import SwiftUI

// MARK: - Карточка ожидания ИИ: одна на всё приложение
//
// Что делается сейчас, ход линейкой, сколько уже идёт и три ответа, которые нужны ждущему: сколько ещё, можно ли уйти и где
// искать результат, можно ли свернуть приложение. Слова — Core/AIWait.swift, своих на экранах не писать.
//
//   AIWaitCard(.roomDesign, stage: "Подбираем мебель и цвета", startedAt: started) { task.cancel() }
//   AIWaitCard(.photoDesign, startedAt: started, picture: фото)              — работаем со снимком человека: он и показан
//   AIWaitCard(.walkVideo, stage: stage, startedAt: started, expected: 720, progress: done, onHide: { dismiss() }, onCancel: stop)
//       .overScene()                                                         — поверх 3D, фото и камеры, во весь экран
//
// `progress` — настоящий ход, если экран его знает; без него линейка идёт по времени. `onHide` — «Спрятать этот экран»
// (задача останется на плашке внизу), `onCancel` — «Остановить». Работает сам iPhone, без ИИ, — `WaitCard` со своими словами.

struct AIWaitCard: View {
    let work: AIWait
    /// Что делается сейчас: русский ключ или уже переведённый этап.
    var stage: String? = nil
    var startedAt: Date? = nil
    /// Сколько секунд займёт именно эта задача, если экран знает.
    var expected: TimeInterval? = nil
    var progress: Double? = nil
    /// Второй ролик на том же экране не нужен (он уже есть в шапке) — false.
    var showsClip = true
    /// Снимок, с которым работает ИИ: крупно, вместо ролика.
    var picture: UIImage? = nil
    /// Где на этом экране будет результат, если не там, где обычно у этой работы.
    var place: AIWait.Place? = nil
    /// Про «свернуть приложение», когда экран знает точнее (прогулка: виды уже сняты).
    var app: String? = nil
    var onHide: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    init(_ work: AIWait, stage: String? = nil, startedAt: Date? = nil, expected: TimeInterval? = nil, progress: Double? = nil,
         showsClip: Bool = true, picture: UIImage? = nil, place: AIWait.Place? = nil, app: String? = nil,
         onHide: (() -> Void)? = nil, onCancel: (() -> Void)? = nil) {
        self.work = work
        self.stage = stage
        self.startedAt = startedAt
        self.expected = expected
        self.progress = progress
        self.showsClip = showsClip
        self.picture = picture
        self.place = place
        self.app = app
        self.onHide = onHide
        self.onCancel = onCancel
    }

    private var span: TimeInterval { expected.flatMap { $0 > 0 ? $0 : nil } ?? work.typical }

    private var lines: [WaitCard.Line] {
        let words = work.text(expected: expected, place: place, tr: { $0.tr })
        return [.init("clock", words.time), .init((place ?? work.place) == .here ? "hand.raised" : "arrow.turn.up.left", words.leave),
                .init("iphone", app?.tr ?? words.app)]
    }

    var body: some View {
        WaitCard(title: stage ?? work.title, clip: showsClip ? work.clip : nil, picture: picture, startedAt: startedAt, expected: span,
                 progress: progress, lines: lines, late: AIWait.late, onHide: onHide, onCancel: onCancel)
    }

    func overScene() -> some View { WaitScreen { self } }
}

// MARK: - Та же карточка с любыми словами (снимает или собирает сам iPhone)

struct WaitCard: View {
    struct Line: Identifiable {
        let symbol: String
        /// Русский ключ или уже переведённая строка.
        let text: String
        var id: String { symbol + text }
        init(_ symbol: String, _ text: String) { self.symbol = symbol; self.text = text }
    }

    let title: String
    var clip: String? = nil
    var picture: UIImage? = nil
    var startedAt: Date? = nil
    var expected: TimeInterval = 60
    var progress: Double? = nil
    var lines: [Line] = []
    /// Что сказать, когда ждут вдвое дольше обычного; nil — ничего.
    var late: String? = nil
    var onHide: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    /// Экран не сказал, когда начали, — считаем с появления карточки.
    @State private var appeared = Date()

    private var began: Date { startedAt ?? appeared }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let picture { WaitPicture(image: picture) }
            header
            TimelineView(.periodic(from: began, by: 1)) { context in ruler(context.date.timeIntervalSince(began)) }
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 9) { ForEach(lines) { line($0) } }
                    .accessibilityElement(children: .combine)
            }
            if onHide != nil || onCancel != nil { buttons }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .onAppear {
            let spoken = ([title] + lines.map(\.text)).map(\.tr).joined(separator: " ")
            UIAccessibility.post(notification: .announcement, argument: spoken)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            if let clip, picture == nil { MaketShelfClipIcon(name: clip, size: 64, playing: true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title.tr)
                    .font(.cardTitle).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if Date().timeIntervalSince(began) < 86_400 {
                        HStack(spacing: 4) {
                            Text("Идёт")
                            Text(began, style: .timer).monospacedDigit()
                        }
                    } else {
                        // Часы и секунды после суток ничего не говорят.
                        Text("Идёт больше суток")
                    }
                }
                .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func ruler(_ elapsed: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MaketRuler(progress: progress ?? AIWait.progress(elapsed: elapsed, expected: expected))
            if let late, AIWait.isLate(elapsed: elapsed, expected: expected) {
                Text(late.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func line(_ line: Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: line.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 22)
                .accessibilityHidden(true)
            Text(verbatim: line.text.tr).font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttons: some View {
        MaketButtonRow {
            if let onHide { button(AIWait.hideScreen, "chevron.down", onHide) }
            if let onCancel { button("Остановить", "stop.fill", onCancel) }
        }
    }

    private func button(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { MaketButtonFace(title: title, icon: icon, kind: .second) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    func overScene() -> some View { WaitScreen { self } }
}

// MARK: - Поверх 3D, фото и камеры

/// Карточка посередине, вокруг — затемнённый экран: касания под ней не проходят. Не помещается — прокручивается.
struct WaitScreen<Card: View>: View {
    @ViewBuilder let card: Card

    var body: some View {
        ZStack {
            Theme.scene.opacity(0.82).ignoresSafeArea()
                .contentShape(Rectangle())
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                placed
                ScrollView { placed }
            }
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }

    private var placed: some View {
        card.frame(maxWidth: 460).padding(.horizontal, 20).padding(.vertical, 16)
    }
}

/// Снимок человека, пока ИИ с ним работает: приглушён, по нему ходит жёлтая линия.
private struct WaitPicture: View {
    let image: UIImage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            ZStack {
                photo
                if !reduceMotion { sweep(context.date) }
            }
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .accessibilityHidden(true)
    }

    private var photo: some View {
        Color.clear
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipped()
            .saturation(0.25)
            .overlay(Theme.scene.opacity(0.4))
    }

    private func sweep(_ date: Date) -> some View {
        GeometryReader { geo in
            let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.8) / 2.8
            let part = phase < 0.5 ? phase * 2 : 2 - phase * 2
            Rectangle().fill(Theme.fill).frame(width: 3)
                .shadow(color: Theme.fill.opacity(0.8), radius: 10)
                .offset(x: CGFloat(part) * geo.size.width - 1.5)
        }
    }
}

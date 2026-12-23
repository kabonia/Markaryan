import SwiftUI

// MARK: - Карточка ожидания ИИ: одна на всё приложение
//
// Что делается сейчас, ход линейкой, сколько уже идёт и три ответа, которые нужны ждущему: сколько ещё, можно ли уйти и где
// искать результат, можно ли свернуть приложение. Слова — Core/AIWait.swift, своих на экранах не писать.
//
//   AIWaitCard(.roomDesign, stage: "Подбираем мебель и цвета", startedAt: started) { task.cancel() }
//   AIWaitCard(.walkVideo, stage: stage, startedAt: started, expected: 720, progress: done, onHide: { dismiss() }, onCancel: stop)
//
// `progress` — настоящий ход, если экран его знает; без него линейка идёт по времени. `onHide` — «Спрятать этот экран»
// (задача останется на плашке внизу), `onCancel` — «Остановить».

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
    var onHide: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    /// Экран не сказал, когда начали, — считаем с появления карточки.
    @State private var appeared = Date()

    init(_ work: AIWait, stage: String? = nil, startedAt: Date? = nil, expected: TimeInterval? = nil, progress: Double? = nil,
         showsClip: Bool = true, onHide: (() -> Void)? = nil, onCancel: (() -> Void)? = nil) {
        self.work = work
        self.stage = stage
        self.startedAt = startedAt
        self.expected = expected
        self.progress = progress
        self.showsClip = showsClip
        self.onHide = onHide
        self.onCancel = onCancel
    }

    private var began: Date { startedAt ?? appeared }
    private var words: AIWait.Text { work.text(expected: expected, tr: { $0.tr }) }
    private var span: TimeInterval { expected.flatMap { $0 > 0 ? $0 : nil } ?? work.typical }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            TimelineView(.periodic(from: began, by: 1)) { context in ruler(context.date.timeIntervalSince(began)) }
            VStack(alignment: .leading, spacing: 9) {
                line("clock", words.time)
                line(work.place == .here ? "hand.raised" : "arrow.turn.up.left", words.leave)
                line("iphone", words.app)
            }
            .accessibilityElement(children: .combine)
            if onHide != nil || onCancel != nil { buttons }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .onAppear { UIAccessibility.post(notification: .announcement, argument: words.spoken) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            if showsClip { MaketShelfClipIcon(name: work.clip, size: 64, playing: true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: (stage ?? work.title).tr)
                    .font(.cardTitle).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text("Идёт")
                    Text(began, style: .timer).monospacedDigit()
                }
                .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func ruler(_ elapsed: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MaketRuler(progress: progress ?? AIWait.progress(elapsed: elapsed, expected: span))
            if AIWait.isLate(elapsed: elapsed, expected: span) {
                Text(AIWait.late.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 22)
                .accessibilityHidden(true)
            Text(verbatim: text).font(.subheadline).foregroundStyle(Theme.muted)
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
}

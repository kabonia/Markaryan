import SwiftUI

#if DEBUG
/// Снимки раздела «Сообщения» (`-screenshotRoute notices-…`): всё, что появляется само и чего на обычном экране не дождёшься.
struct NoticesShots: View {
    let route: String

    var body: some View {
        switch route {
        case "notices-wait": list(waits)
        case "notices-photo": list(photo)
        case "notices-over": over
        case "notices-task": list(tasks)
        default: list(bars)
        }
    }

    private func list(_ content: some View) -> some View {
        ScrollView { VStack(spacing: 16) { content }.padding(20).readableWidth() }.screenBackground()
    }

    private func ago(_ seconds: TimeInterval) -> Date { Date().addingTimeInterval(-seconds) }

    @ViewBuilder private var waits: some View {
        AIWaitCard(.roomDesign, stage: "Подбираем мебель и цвета", startedAt: ago(35), onCancel: {})
        AIWaitCard(.smeta, stage: "Смета считается", startedAt: ago(1400))
        AIWaitCard(.receipt, startedAt: ago(8))
    }

    @ViewBuilder private var photo: some View {
        AIWaitCard(.photoDesign, stage: "Рисуем", startedAt: ago(12), picture: DemoRenders.image("demo-house-0"))
        WaitCard(title: "Собираем видео…", clip: "reel", progress: 0.4,
                 lines: [.init("iphone", "Собирает сам iPhone — бесплатно. Не сворачивайте приложение.")], onCancel: {})
    }

    private var over: some View {
        AIWaitCard(.walkVideo, stage: String(format: "Рисуем кадры видеоролика: %lld из %lld".tr, 4, 12), startedAt: ago(150), progress: 0.33,
                   app: FrameWait.film.now(prepared: true), onHide: {}, onCancel: {})
            .overScene()
    }

    @ViewBuilder private var bars: some View {
        AppToastView(toast: AppToast(kind: .deleted, text: "Комната удалена".tr, note: "Осталось в «Оплаченных»".tr, button: AppToast.undoTitle))
        AppToastView(toast: AppToast(kind: .deleted, text: String(format: "Удалено: %lld".tr, 3), button: AppToast.undoTitle))
        AppToastView(toast: AppToast(kind: .saved, text: "Сохранено в «Фото» и в «Фото и файлы».".tr, button: "Отправить"))
        VStack { HelperNoticeBanner() }
            .onAppear { HelperCenter.shared.failed(ClaudeError.badResponse, action: "Рендер", task: "notices-shot") {} }
    }

    private var tasks: some View {
        VStack(spacing: 16) {
            Color.clear.frame(height: 1)
            TaskPill()
            TaskProgressBar(id: Self.task)
        }
        .onAppear {
            TaskCenter.shared.start(Self.task, kind: "render", title: "Рендер комнаты", symbol: "sparkles", stage: "Рисуем рендер", total: 4,
                                    place: "Кухня", open: nil, stop: {})
        }
    }

    private static let task = "render-shot"
}
#endif

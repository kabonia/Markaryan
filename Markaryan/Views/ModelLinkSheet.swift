import SwiftUI

// MARK: - Окно «3D‑модель ссылкой»
//
// Открывается по кнопке «Отправить ссылку» и сразу берётся за дело: собирает модель, отправляет, копирует ссылку и
// предлагает, кому послать. Видно ход, можно остановить; связь пропала — «Повторить» продолжает с того же места.
// Что и в каком порядке уходит — Core/ModelLink.swift и Core/ModelShare.swift.
//
// Открыть: `.modelLink($goods)`, где `goods: ModelGoods?` — `ModelGoods(title:, plans:)` для комнат или
// `ModelGoods(title:, kind: .item, model: файлUSDZ, poster: снимок)` для предмета.

struct ModelLinkSheet: View {
    let title: String
    var onReady: () -> Void = {}
    @StateObject private var job: ModelLinkJob
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.openURL) private var openURL
    @State private var share: SharedFile?
    private let starts: Bool

    init(_ goods: ModelGoods, onReady: @escaping () -> Void = {}) {
        self.init(job: ModelLinkJob(goods), title: goods.title, starts: true, onReady: onReady)
    }

    private init(job: @autoclosure @escaping () -> ModelLinkJob, title: String, starts: Bool, onReady: @escaping () -> Void) {
        _job = StateObject(wrappedValue: job())
        self.title = title
        self.starts = starts
        self.onReady = onReady
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "3D‑модель ссылкой")
                cover
                state
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { bar }
        .presentationDetents([.large])
        .helperScreen("3D‑модель ссылкой")
        // Смахнуть окно посреди отправки легко нечаянно: пока идёт — «Остановить» или крестик.
        .interactiveDismissDisabled(job.isBusy)
        .holdsScreen(job.isBusy)
        .onAppear { if starts, job.phase == .idle { job.start() } }
        .onChange(of: job.phase) { _, phase in if case .ready(let made, _) = phase { deliver(made) } }
        .onDisappear { job.close() }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
    }

    /// Ссылка готова: в буфере обмена и сразу — кому послать.
    private func deliver(_ made: ModelLinkMade) {
        guard starts else { return }
        UIPasteboard.general.url = made.url
        UIAccessibility.post(notification: .announcement, argument: "Ссылка готова и скопирована".tr)
        store.track("model_link_ready")
        onReady()
        share = SharedFile(url: made.url)
    }

    // MARK: Картинка

    private var cover: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return Color.clear
            .frame(height: 200).frame(maxWidth: .infinity)
            .overlay {
                if let picture = job.picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else {
                    // Полочный ролик — 192 точки: на всю карточку он мылится.
                    MaketClipPicture(clip: "clip-studio")
                }
            }
            .clipShape(shape)
            .overlay(alignment: .bottomLeading) { MaketTag(title.isEmpty ? "3D‑модель" : title, kind: .photo).lineLimit(1).padding(10) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title.isEmpty ? "3D‑модель".tr : title.tr))
    }

    // MARK: Что происходит

    @ViewBuilder private var state: some View {
        switch job.phase {
        case .idle:
            promise
        case .building:
            progress("Собираем модель…", share: 0)
            promise
        case .sending(let share):
            progress("Отправляем модель…", share: share)
            promise
        case .failed(let text, let half):
            failure(text, half: half)
        case .ready(let made, let reach):
            ready(made, reach)
        }
    }

    /// Что получит человек по ссылке.
    private var promise: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Получатель откроет модель в браузере — приложение не нужно.").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            line("checkmark", "Можно поставить модель в комнату через камеру телефона.")
            line("checkmark", "Ссылка работает 30 дней, потом закроется сама.")
            line("eye.slash", "Цен и сметы по ссылке не видно.")
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(Theme.success).frame(width: 22).accessibilityHidden(true)
            Text(text.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func progress(_ words: String, share: Double) -> some View {
        let percent = Int((share * 100).rounded(.down))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(words.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                if share > 0 {
                    Text(verbatim: "\(percent) %").font(.cardTitle).monospacedDigit().foregroundStyle(Theme.ink)
                } else {
                    ProgressView()
                }
            }
            MaketRuler(progress: share)
            Text("Не закрывайте приложение, пока модель уходит.").captionStyle().fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).softCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(words.tr))
        .accessibilityValue(Text(verbatim: "\(percent) %"))
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func failure(_ text: String, half: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text("Не получилось").font(.cardTitle).foregroundStyle(Theme.ink) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
            }
            Text(verbatim: text).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            if half {
                Text("Можно отправить и так: на iPhone и iPad модель откроется целиком.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func ready(_ made: ModelLinkMade, _ reach: ModelLinkReach) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text("Ссылка готова и скопирована").font(.cardTitle).foregroundStyle(Theme.ink) } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
            }
            .accessibilityElement(children: .combine)
            Text(reach.text.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: life(made.until)).captionStyle().fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        MaketActionGroup {
            MaketActionRow(symbol: "eye", title: "Как увидит получатель", detail: "страница в браузере", separator: store.inObject) { look(made) }
            if store.inObject {
                MaketActionRow(symbol: "link", title: "Кто видит объект", detail: "все ссылки, закрыть раньше срока") { open(.whoSees) }
            }
        }
    }

    private func life(_ until: Date) -> String {
        let day = until.formatted(Date.FormatStyle(locale: Locale(identifier: AppLanguage.code)).day().month(.wide))
        return String(format: "Работает до %@.".tr, day)
    }

    /// Метка «#own» — чтобы хозяин, который смотрит сам, не попал в «открывали».
    private func look(_ made: ModelLinkMade) {
        guard let page = URL(string: made.url.absoluteString + "#own") else { return }
        openURL(page)
    }

    // MARK: Низ: одна главная кнопка

    @ViewBuilder private var bar: some View {
        switch job.phase {
        case .idle:
            PrimaryButton(title: "Сделать ссылку", icon: "link") { job.start() }
        case .building, .sending:
            second("Остановить", icon: "xmark") { job.stop() }
        case .failed(_, let half):
            PrimaryButton(title: "Повторить", icon: "arrow.clockwise") { job.start() }
            if half { second("Отправить как есть", icon: "link") { job.acceptHalf() } }
        case .ready(let made, _):
            PrimaryButton(title: "Отправить ссылку", icon: "square.and.arrow.up") { share = SharedFile(url: made.url) }
        }
    }

    private func second(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { SecondaryActionLabel(title: title, icon: icon) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Что отправить, для `.sheet(item:)`.
private struct ModelLinkItem: Identifiable {
    let id = UUID()
    let goods: ModelGoods
}

private struct ModelLinkPresenter: ViewModifier {
    @Binding var goods: ModelGoods?
    let onReady: () -> Void
    @State private var item: ModelLinkItem?

    func body(content: Content) -> some View {
        content
            .onChange(of: goods != nil) { _, wanted in
                guard wanted, let what = goods else { return }
                item = ModelLinkItem(goods: what)
                goods = nil
            }
            .sheet(item: $item) { item in ModelLinkSheet(item.goods, onReady: onReady) }
    }
}

extension View {
    /// Окно «3D‑модель ссылкой»: запишите в `goods`, что отправить, — окно откроется само.
    func modelLink(_ goods: Binding<ModelGoods?>, onReady: @escaping () -> Void = {}) -> some View {
        modifier(ModelLinkPresenter(goods: goods, onReady: onReady))
    }
}

#if DEBUG
// MARK: - Снимки экрана

extension ModelLinkSheet {
    /// «model-link» — отправка; «-build», «-idle», «-ready», «-apple», «-offline», «-half» — остальные состояния.
    /// Данные вымышленные, сервер не спрашиваем.
    static func shot(_ route: String) -> ModelLinkSheet {
        let name = "Гостиная".tr
        let goods = ModelGoods(title: name, kind: .room, model: URL(fileURLWithPath: "/dev/null"), poster: DemoRenders.image("demo-apt-3"))
        let answer = Data(#"{"id":"AbCdEfGh1234","url":"/m/AbCdEfGh1234","days":30,"accepts":["glb","poster"]}"#.utf8)
        let made = URL(string: "https://app.test").flatMap { ModelLinkMade(answer, host: $0) }
        var phase = ModelLinkJob.Phase.sending(0.64)
        switch route.dropFirst("model-link".count).drop(while: { $0 == "-" }) {
        case "build": phase = .building
        case "idle": phase = .idle
        case "ready": if let made { phase = .ready(made, .everyone) }
        case "apple": if let made { phase = .ready(made, .apple(.server)) }
        case "offline": phase = .failed(ModelLinkFailure.offline(made: false).localizedDescription, half: false)
        case "half": phase = .failed(ModelLinkFailure.offline(made: true).localizedDescription, half: true)
        default: break
        }
        return ModelLinkSheet(job: ModelLinkJob(shot: phase, goods: goods), title: name, starts: false, onReady: {})
    }
}
#endif

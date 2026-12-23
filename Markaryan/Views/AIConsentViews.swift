import SwiftUI
import UIKit

// MARK: - Согласие на обработку нейросетью: окно перед первым запросом и экран «Согласие на ИИ»
// (Профиль → Данные и аккаунт). Логика — Core/AIConsent.swift.
// Окно — в своём UIWindow поверх всего: над листами приложения и над панелью помощника (её окно — normal+50).
// Так показ не зависит от того, что сейчас открывается или закрывается (камера, выбор фото, «Файлы»), и чужой код,
// закрывающий листы приложения, окно согласия не уберёт.

extension View {
    /// Ставится один раз на корень приложения: окно согласия поверх любого экрана и ответ на сервер.
    func aiConsentSheet() -> some View {
        onAppear { AIConsentPresenter.install() }
    }
}

@MainActor enum AIConsentPresenter {
    /// Окно согласия на экране (nil — нет).
    private static var window: UIWindow?
    /// Окно приложения, которое было главным до окна согласия: вернуть ему клавиатуру и VoiceOver.
    private static weak var previousKey: UIWindow?

    static func install() {
        let consent = AIConsent.shared
        guard consent.present == nil else { return }
        consent.report = { send($0) }
        consent.present = { show($0) }
        consent.close = { close() }
    }

    private static func show(_ kind: AIConsentKind) {
        let id = AIConsent.shared.prompt
        if let scene = scene(.foregroundActive) {
            open(kind, prompt: id, in: scene)
            return
        }
        // Приложение не на экране (фон, Siri без открытия приложения) — спросить негде: запрос не уходит, но человек
        // не отказывался — без паузы после «Не сейчас».
        guard scene(.foregroundInactive) != nil else {
            AIConsent.shared.unshown(prompt: id)
            return
        }
        // На экране, но не в фокусе: Siri поверх приложения (окно оказалось бы под ней, а запрос Siri ждёт ответа),
        // Пункт управления, системный запрос. Подождать, пока приложение снова станет активным, недолго: Siri
        // получит отказ и сама откроет приложение, где окно видно.
        Task {
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(250))
                guard AIConsent.shared.asking != nil, AIConsent.shared.prompt == id else { return }
                if let scene = scene(.foregroundActive) {
                    open(kind, prompt: id, in: scene)
                    return
                }
            }
            AIConsent.shared.unshown(prompt: id)
        }
    }

    private static func open(_ kind: AIConsentKind, prompt id: Int, in scene: UIWindowScene) {
        let root = AIConsentRootController(kind: kind, prompt: id)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 100)
        window.backgroundColor = .clear
        // Та же тема, что у приложения.
        window.overrideUserInterfaceStyle = scene.windows.first { $0.windowLevel == .normal }?.overrideUserInterfaceStyle ?? .unspecified
        window.rootViewController = root
        previousKey = scene.windows.first { $0.isKeyWindow }
        window.makeKeyAndVisible()
        self.window = window
        // Сторож: лист так и не показался (приложение ушло в фон до показа) — не держать запросы.
        Task {
            try? await Task.sleep(for: .seconds(5))
            if root.presentedViewController == nil, AIConsent.shared.asking != nil, AIConsent.shared.prompt == id {
                AIConsent.shared.unshown(prompt: id)
            }
        }
    }

    /// Ответ получен (кнопка или согласие в настройках): убрать лист и окно, вернуть главное окно приложению.
    private static func close() {
        guard let window else { return }
        self.window = nil
        let restore = previousKey
        previousKey = nil
        let hide = {
            window.isHidden = true
            // Пока закрывалось, могло открыться новое окно согласия — тогда главным остаётся оно.
            if Self.window == nil { restore?.makeKey() }
        }
        if let sheet = window.rootViewController?.presentedViewController, !sheet.isBeingDismissed {
            sheet.dismiss(animated: true, completion: hide)
        } else {
            hide()
        }
    }

    private static func scene(_ state: UIScene.ActivationState) -> UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == state }
    }

    /// POST /v1/consent: подтверждение для сервера. Старый сервер (404), нет сети — молча и без повторов.
    nonisolated static func send(_ record: AIConsentRecord) {
        guard let base = AIServerConfig.baseURL,
              let body = try? JSONSerialization.data(withJSONObject: AIConsent.payload(record)) else { return }
        var request = AIServerConfig.request(base, "v1/consent", method: "POST", timeout: 15)
        request.httpBody = body
        Task.detached(priority: .utility) { _ = try? await URLSession.shared.data(for: request) }
    }
}

/// Прозрачный корень окна согласия: показывает лист, когда сам уже на экране (раньше UIKit лист не покажет).
private final class AIConsentRootController: UIViewController {
    private let kind: AIConsentKind
    private let prompt: Int
    private var shown = false

    init(kind: AIConsentKind, prompt: Int) {
        self.kind = kind
        self.prompt = prompt
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !shown else { return }
        shown = true
        let id = prompt
        let host = AIConsentHost(rootView: AnyView(AIConsentSheet(kind: kind) { granted in
            AIConsent.shared.answer(granted, prompt: id)
        }))
        host.prompt = id
        // Только кнопками: «Разрешить» или «Не сейчас» (смахнуть нельзя — ответ нужен запросу, который ждёт).
        host.isModalInPresentation = true
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.preferredCornerRadius = 28
        }
        present(host, animated: true)
    }
}

/// Лист согласия. Убрала система без ответа (закрылась сцена и т. п.) — запросы получают отказ, чтобы не висели,
/// но без паузы после «Не сейчас»: человек не отказывался.
private final class AIConsentHost: UIHostingController<AnyView> {
    var prompt = 0

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // После ответа кнопкой запросы уже отпущены — тогда это ничего не меняет.
        if presentingViewController == nil { AIConsent.shared.unshown(prompt: prompt) }
    }
}

// MARK: - Окно

struct AIConsentSheet: View {
    let kind: AIConsentKind
    let onAnswer: (Bool) -> Void
    @State private var details = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    GradientIconTile("hand.raised.fill", palette: .violet, size: 50)
                    Text("Обработка нейросетью").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                }
                .padding(.top, 8)
                // Коротко и простыми словами — до юридического текста.
                VStack(alignment: .leading, spacing: 12) {
                    Text("Коротко").font(.headline).foregroundStyle(Theme.ink)
                    plain("sparkles", "Функции с ИИ — дизайн, рендер, распознавание фото и документов, умная Ника — работают на внешних нейросетях.")
                    plain("arrow.up.doc", "Чтобы они сработали, мы отправим нейросети ваш запрос — фото, документ или вопрос — и данные объекта, с которым вы работаете.")
                    plain("hand.thumbsup", "Разрешаете один раз — для всех функций с ИИ. Передумаете — отзовите: Профиль → Данные и аккаунт.")
                    plain("checkmark.shield", "Без согласия работают калькуляторы, обычные сметы и проекты.")
                    // Первый разговор с Никой: одно окно — и человек знает, какие два вопроса будут следом.
                    if kind == .voice, AIConsent.shared.record == nil {
                        plain("mic.fill", "Дальше iPhone спросит про микрофон и распознавание речи.")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .softCard(fill: Theme.accentTint)
                Text("Полностью").font(.headline).foregroundStyle(Theme.ink).padding(.top, 4)
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(format: "Чтобы выполнить запрос, мы передадим %@ через наш сервер сторонним ИИ‑сервисам — OpenRouter, Anthropic, Google, OpenAI, DeepSeek и другим (весь список — в «Подробнее»). Большинство из них находится за пределами России: в США, Германии, Китае и Сингапуре.".tr, kind.what.tr))
                    Text("Вместе с запросом могут уйти последние реплики разговора и данные объекта или сметы, с которыми вы работаете, а от голосового помощника — ещё описание открытого экрана, краткая сводка ваших объектов и то, что он о вас запомнил. В них могут быть персональные данные — ваши или других людей. Мы передаём их только для выполнения запроса.")
                }
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard()
                InfoNote(text: "Согласие даётся один раз и действует для всех функций с ИИ — для фото, планов, документов, текста и голоса, — пока вы его не отзовёте: Профиль → Данные и аккаунт → Согласие на ИИ. Без согласия не работают чат с ИИ, дизайн и рендер, распознавание фото, планов и документов, смета по документам и макет дома снаружи, а голосовой помощник понимает только простые команды. Калькуляторы, обычные сметы с рыночными ценами и проекты работают как обычно.")
                Button { withAnimation(.snappy) { details.toggle() } } label: {
                    SecondaryActionLabel(title: details ? "Скрыть подробности" : "Подробнее", icon: details ? "chevron.up" : "list.bullet.rectangle")
                }
                .buttonStyle(PremiumPressStyle())
                if details {
                    AIConsentDetails()
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panelCard()
                }
            }
            .padding(24)
            .readableWidth(560)
        }
        // Ответы всегда видны, без прокрутки, и на маленьком экране, и с крупным шрифтом.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                PrimaryButton(title: "Разрешить", icon: "checkmark") { onAnswer(true) }
                Button { onAnswer(false) } label: {
                    Text("Не сейчас").font(.headline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).frame(minHeight: 44)
                }
                .buttonStyle(PremiumPressStyle())
                Text("«Не сейчас» — этот запрос не выполнится, остальное приложение работает.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .readableWidth(560)
            .frame(maxWidth: .infinity)
            .background(Theme.background)
        }
        .screenBackground(mesh: false)
    }

    /// Строка «Коротко»: значок и одна мысль.
    private func plain(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accentDeep)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Что, зачем, кому и как отозвать — в окне («Подробнее») и на экране «Согласие на ИИ».
struct AIConsentDetails: View {
    /// Открыто на самом экране «Согласие на ИИ»: отозвать — кнопкой ниже, а не по адресу.
    var here = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("Что передаётся", "Фото помещений и дома, кадры сканов, планы, документы (сметы, договоры, акты), текст вопросов и голосовых команд с последними репликами разговора, название и данные объекта или сметы, город и адрес объекта, если вы его указали. От голосового помощника — ещё описание открытого экрана, краткая сводка ваших объектов (названия, город, площадь, бюджет, задачи и этапы) и то, что он о вас запомнил: имя, обращение, тип объекта, вкусы.")
            row("Зачем", "Чтобы распознать, посчитать и нарисовать то, что вы просите: смету по документам, дизайн и рендер, ответ помощника.")
            row("Кому", "Через наш сервер — OpenRouter (США), а через него модели Anthropic, Google, OpenAI (США), DeepSeek, Black Forest Labs FLUX (Германия) и ByteDance Seedream (Китай, Сингапур), если вы выбрали Seedream; поиск цен в интернете — встроенный поиск Anthropic и Exa (США). Ответы помощника в чате и в «СтройПомощнике», перевод ваших пожеланий к дизайну, рендеру и правке плана на английский и разбор текста документов для сметы может готовить наш ИИ‑агент на модели DeepSeek (Китай). А также GigaChat (Сбер) и Яндекс (YandexGPT, YandexART) в России. Ответы голосового помощника озвучивают ElevenLabs и Microsoft (через OpenRouter) или Яндекс SpeechKit.")
            row("Без согласия", "Рыночные цены для обычной сметы ИИ ищет и без согласия: он получает только названия и количество работ и материалов и город — без фото и документов.")
            row("Как отозвать", here ? "Здесь же, кнопкой ниже." : "Профиль → Данные и аккаунт → Согласие на ИИ.")
            if let url = BillingView.privacyURL {
                Link("Политика конфиденциальности", destination: url).font(.subheadline.weight(.semibold)).maketWordLink()
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
            Text(text).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - «Согласие на ИИ» (Профиль → Данные и аккаунт)

struct AIConsentSettingsView: View {
    @ObservedObject private var consent = AIConsent.shared
    @State private var confirmRevoke = false

    var body: some View {
        MaketList {
            Section {
                HStack(spacing: 12) {
                    Label("Обработка нейросетью", systemImage: "hand.raised.fill").foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    StatusTag(consent.isGranted ? "Согласие дано" : "Нет согласия", kind: consent.isGranted ? .success : .neutral)
                }
                if let record = consent.record {
                    Text(String(format: Self.caption(record).tr, record.at.formatted(date: .abbreviated, time: .shortened)))
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            } footer: {
                Text("Фото, документы, планы, текст запросов и голосовых команд и то, что помощник о вас запомнил, уходят сторонним ИИ‑сервисам только с вашего согласия.")
            }
            Section { AIConsentDetails(here: true).padding(.vertical, 4) }
            if consent.isGranted {
                Section { Button("Отозвать согласие", role: .destructive) { confirmRevoke = true }.frame(minHeight: 44) }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .modifier(AIConsentGiveBar(shown: !consent.isGranted) { consent.grant(); Haptics.success() })
        .navigationTitle(Text("Согласие на ИИ"))
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Согласие на ИИ")
        .confirmationDialog("Отозвать согласие?", isPresented: $confirmRevoke, titleVisibility: .visible) {
            Button("Отозвать", role: .destructive) {
                consent.revoke()
                Haptics.success()
            }
        } message: {
            Text("Чат с ИИ, дизайн и рендер, распознавание фото, планов и документов, смета по документам и макет дома снаружи перестанут работать, пока вы снова не дадите согласие, а голосовой помощник будет понимать только простые команды. Калькуляторы, обычные сметы и проекты работают как обычно.")
        }
    }

    /// Подпись под статусом: согласие на прежний текст (после новой версии) — не «Дано», а «нужно новое».
    static func caption(_ record: AIConsentRecord) -> String {
        if !record.granted { return "Отозвано %@" }
        return record.version < AIConsent.version ? "Дано %@ на прежний текст — нужно новое согласие" : "Дано %@"
    }
}

/// «Дать согласие» — закреплено, пока согласия нет.
private struct AIConsentGiveBar: ViewModifier {
    let shown: Bool
    let give: () -> Void

    func body(content: Content) -> some View {
        if shown { content.maketPinned { PrimaryButton(title: "Дать согласие", icon: "checkmark", action: give) } } else { content }
    }
}

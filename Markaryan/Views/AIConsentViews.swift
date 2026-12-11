import SwiftUI
import UIKit

// MARK: - Согласие на обработку нейросетью: окно перед первым запросом и экран «Конфиденциальность»
// (Профиль → Голосовой помощник → Конфиденциальность). Логика — Core/AIConsent.swift.
// Окно открывается листом поверх верхнего экрана (как выбор контакта): ИИ часто зовут из уже открытого листа,
// а лист с корня поверх другого листа не показывается — запрос ждал бы ответа вечно.

extension View {
    /// Ставится один раз на корень приложения: окно согласия поверх любого экрана и ответ на сервер.
    func aiConsentSheet() -> some View {
        onAppear { AIConsentPresenter.install() }
    }
}

@MainActor enum AIConsentPresenter {
    static func install() {
        let consent = AIConsent.shared
        guard consent.present == nil else { return }
        consent.report = { send($0) }
        consent.present = { show($0) }
    }

    private static func show(_ kind: AIConsentKind) {
        guard let top = ContactActions.topController() else {
            AIConsent.shared.answer(false)
            return
        }
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.rootView = AnyView(AIConsentSheet(kind: kind) { [weak host] granted in
            AIConsent.shared.answer(granted)
            host?.dismiss(animated: true)
        })
        // Только кнопками: «Разрешить» или «Не сейчас» (смахнуть нельзя — ответ нужен запросу, который ждёт).
        host.isModalInPresentation = true
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.preferredCornerRadius = 28
        }
        top.present(host, animated: true)
        // Экран не дал показать лист (идёт другая анимация) — не держать запрос: «Не сейчас».
        Task {
            try? await Task.sleep(for: .seconds(2))
            if host.presentingViewController == nil, AIConsent.shared.asking != nil { AIConsent.shared.answer(false) }
        }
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
                Text(String(format: "Чтобы выполнить запрос, мы передадим %@ через наш сервер сторонним ИИ-сервисам. Часть из них находится за пределами России — в США, странах ЕС и Азии.".tr, kind.what.tr))
                    .foregroundStyle(Theme.ink)
                Text("ИИ-сервисы получают фото и видео помещений, планы, документы, текст запросов и голосовых команд. В них могут быть персональные данные — ваши или других людей. Мы передаём их только для выполнения запроса.")
                    .foregroundStyle(Theme.ink)
                Text("Согласие можно отозвать: Профиль → Голосовой помощник → Конфиденциальность. Без согласия ИИ-функции с фото, документами и голосом не работают, а сметы, калькуляторы и проекты работают как обычно.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if details { AIConsentDetails() }
                VStack(spacing: 10) {
                    Button { Haptics.success(); onAnswer(true) } label: {
                        Text("Разрешить").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    Button { withAnimation(.snappy) { details.toggle() } } label: {
                        Text(details ? "Скрыть подробности" : "Подробнее").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(Theme.accent)
                    Button { onAnswer(false) } label: {
                        Text("Не сейчас").frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .foregroundStyle(Theme.muted)
                }
                .padding(.top, 4)
            }
            .padding(24)
            .readableWidth(560)
        }
        .screenBackground(mesh: false)
    }
}

/// Что, зачем, кому и как отозвать — в окне («Подробнее») и на экране «Конфиденциальность».
struct AIConsentDetails: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("Что передаётся", "Фото и видео помещений, документы (сметы, договоры, акты), текст голосовых команд и вопросов, планы помещений и адрес объекта, если вы его указали.")
            row("Зачем", "Чтобы распознать, посчитать и нарисовать то, что вы просите: смету по документам, дизайн и рендер, ответ помощника.")
            row("Кому", "Через наш сервер — OpenRouter (США), а через него Anthropic, Google, OpenAI (США), Black Forest Labs FLUX (Германия) и ByteDance Seedream (Китай, Сингапур), если вы выбрали Seedream. А также GigaChat (Сбер) и Яндекс (YandexGPT, YandexART, SpeechKit) в России.")
            row("Как отозвать", "Профиль → Голосовой помощник → Конфиденциальность → «Отозвать согласие».")
            if let url = BillingView.privacyURL {
                Link("Политика конфиденциальности", destination: url).font(.subheadline.weight(.semibold))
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

// MARK: - Профиль → Голосовой помощник → Конфиденциальность

struct AIConsentSettingsView: View {
    @ObservedObject private var consent = AIConsent.shared
    @State private var confirmRevoke = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Label("Обработка нейросетью", systemImage: "hand.raised.fill").foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    StatusTag(consent.isGranted ? "Согласие дано" : "Нет согласия", kind: consent.isGranted ? .success : .neutral)
                }
                if let record = consent.record {
                    Text(String(format: (record.granted ? "Дано %@" : "Отозвано %@").tr,
                                record.at.formatted(date: .abbreviated, time: .shortened)))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            } footer: {
                Text("Фото, документы, планы, текст запросов и голосовых команд уходят сторонним ИИ-сервисам только с вашего согласия.")
            }
            Section { AIConsentDetails().padding(.vertical, 4) }
            Section {
                if consent.isGranted {
                    Button("Отозвать согласие", role: .destructive) { confirmRevoke = true }
                } else {
                    Button("Дать согласие") {
                        consent.grant()
                        Haptics.success()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Конфиденциальность")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Отозвать согласие?", isPresented: $confirmRevoke, titleVisibility: .visible) {
            Button("Отозвать", role: .destructive) {
                consent.revoke()
                Haptics.success()
            }
        } message: {
            Text("ИИ-функции с фото, документами и голосом перестанут работать, пока вы снова не дадите согласие. Сметы, калькуляторы и проекты работают как обычно.")
        }
    }
}

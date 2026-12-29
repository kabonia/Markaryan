import SwiftUI

// MARK: - «О приложении»: версия, отправить другу, оценить, как хранятся данные; в самом низу — скорость и служебное
// Пять касаний по «Версия» показывают служебный раздел владельцу: сравнение движков картинок, выбор ИИ и свой ключ, цены и
// синхронизация. Поиск, «Все функции» и Ника о нём не знают.

struct AboutAppView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("developerTools") private var developerTools = false
    @State private var taps = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                head
                MaketActionGroup {
                    ShareLink(item: AppLink.invite) {
                        MaketActionRowLabel(symbol: "square.and.arrow.up", title: "Отправить другу", detail: AppLink.store == nil ? "короткое сообщение о приложении" : "короткое сообщение со ссылкой", separator: true, clip: "send")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    // Окно с отзывом: просьбу изнутри приложения iOS показывает три раза в год, а кнопка должна работать всегда.
                    if let store = AppLink.store, let review = URL(string: store.absoluteString + "?action=write-review") {
                        MaketActionRow(symbol: "star.fill", title: "Оценить приложение", detail: "в App Store", separator: true) { UIApplication.shared.open(review) }
                    }
                    NavigationLink { DataFactsView() } label: {
                        MaketActionRowLabel(symbol: "lock.fill", title: "Как хранятся данные", detail: "что на iPhone, что на сервере", separator: true, clip: "shield")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    PlaceRow(.findMaster, "person.2.fill", "Найти мастера", "ваши мастера и магазины — их список там", clip: "crew", last: true)
                }
                MaketActionGroup {
                    NavigationLink { PerfTimingsView() } label: {
                        MaketActionRowLabel(symbol: "stopwatch", title: "Скорость рендеров", detail: "сколько шли задачи на этом iPhone", separator: true)
                    }
                    NavigationLink { AnswerSpeedView() } label: {
                        MaketActionRowLabel(symbol: "waveform", title: "Скорость ответа", detail: "как быстро отвечает Ника")
                    }
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                if developerTools { tools }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("О приложении"))
        .helperScreen("О приложении")
    }

    private var head: some View {
        VStack(spacing: 8) {
            AppMark(size: 84)
            Text(verbatim: Brand.name).screenTitleStyle()
            Text(Brand.tagline.tr).font(.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Text(verbatim: String(format: "Версия %@".tr, Brand.appVersion)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .frame(minHeight: 44).padding(.horizontal, 20).contentShape(Rectangle())
                .onTapGesture { tap() }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private func tap() {
        taps += 1
        guard taps >= 5 else { return }
        taps = 0
        withAnimation(.snappy) { developerTools.toggle() }
        Haptics.success()
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Служебное", note: syncNote)
            MaketActionGroup {
                NavigationLink { EngineComparisonView() } label: {
                    MaketActionRowLabel(symbol: "photo.stack", title: "Сравнение движков картинок", detail: "одна комната — все движки", separator: true, clip: "render")
                }
                NavigationLink { AIEngineSettingsView() } label: {
                    MaketActionRowLabel(symbol: "key.fill", title: "Выбор ИИ и свой ключ", detail: store.aiEngineTitle, separator: true)
                }
                NavigationLink { PriceServerSettingsView() } label: {
                    MaketActionRowLabel(symbol: "arrow.triangle.2.circlepath", title: "Цены и синхронизация", detail: "прайс, сервер, статистика")
                }
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            Text("Ещё пять касаний по версии — раздел спрячется.").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private var syncNote: String? {
        store.lastPriceSync.map { $0.formatted(date: .abbreviated, time: .shortened) }
    }
}

/// «Скорость ответа»: от конца вопроса до первого звука.
struct AnswerSpeedView: View {
    var body: some View {
        MaketList { AssistantLatencySection() }
            .pageTitle(Text("Скорость ответа"))
            .helperScreen("Скорость ответа")
    }
}

extension AppLink {
    /// Приглашение другу: два слова о приложении и ссылка, если оно уже в App Store.
    static var invite: String {
        guard let link = store else { return Brand.inviteText.tr }
        return Brand.inviteText.tr + "\n" + link.absoluteString
    }
}

import SwiftUI

// MARK: - «Ника»: всё, что она умеет, на одной странице
// Утро за 30 секунд, руки заняты, вопрос по фото, переписка и что сделала; ниже — голос, память и примеры фраз, Siri и виджеты.

struct NikaHomeView: View {
    @ObservedObject private var memory = AssistantMemory.shared
    @ObservedObject private var log = AIActionLog.shared
    @AppStorage(HumanVoice.voiceKey) private var gender = "female"
    @Environment(\.openPlace) private var open

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                morning
                MaketIconTiles {
                    tile("hand.raised", "Руки заняты") { open(.handsFree) }
                    tile("camera", "Фото") { talk { VoiceAssistantModel.shared.send(.chat); NikaPhotoPicker.shared.camera() } }
                    tile("bubble.left", "Чат") { talk { VoiceAssistantModel.shared.send(.chat) } }
                    tile("arrow.uturn.backward", "Сделано") { open(.nikaLog) }
                }
                MaketActionGroup {
                    PlaceRow(.nikaSettings, "waveform", "Голос Ники", settings)
                    NavigationLink { VoiceSkillsView() } label: {
                        MaketActionRowLabel(symbol: "text.bubble", title: "Что можно сказать", detail: "примеры по делам", separator: true)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    MaketActionRow(symbol: "clock.arrow.circlepath", title: "Прошлые разговоры", detail: "продолжить или удалить") { VoiceAssistantModel.shared.openConversations() }
                }
                SectionHeader("Без открытия приложения").padding(.top, 6)
                MaketActionGroup {
                    PlaceRow(.siri, "hand.tap", "Кнопка сбоку iPhone и Siri", "зажали, сказали — записано")
                    PlaceRow(.aiConsent, "hand.raised", "Согласие на ИИ", "что видит и как выключить", last: true)
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle(Text(verbatim: memory.name))
        .helperScreen("Ника")
    }

    /// «женский голос, помнит: 4».
    private var settings: String {
        let voice = (gender == "male" ? "мужской голос" : "женский голос").tr
        return memory.items.isEmpty ? voice : voice + ", " + String(format: "помнит: %lld".tr, memory.items.count)
    }

    private var morning: some View {
        Button { Haptics.tap(); open(.morning) } label: {
            HStack(spacing: 18) {
                NikaRing(size: 86, line: 0, big: true, alwaysGold: true).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Утро за 30 секунд").maketFont(22, .semibold, relativeTo: .title3).tracking(-0.6).foregroundStyle(Theme.ink)
                    Text("что сегодня, сколько платить, что решить вам").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func tile(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { MaketIconTile(symbol: symbol, title: title) }
    }

    /// Разговор — поверх приложения: сначала закрыть это окно.
    private func talk(_ action: @escaping () -> Void) {
        Task { @MainActor in
            guard await AppNavigator.shared.closeWindows() else { return }
            action()
        }
    }
}

// MARK: - «Что сделала Ника»

/// Журнал по дням: что сделано по вашей просьбе; неделю можно вернуть. Деньги, звонки и письма — только с вашего «да».
struct NikaLogView: View {
    @ObservedObject private var log = AIActionLog.shared
    /// Пробовали отменить, а запись с тех пор поправили руками.
    @State private var gone: Set<UUID> = []

    private var days: [(day: Date, items: [AIActionEntry])] {
        let calendar = Calendar.current
        return Dictionary(grouping: log.entries, by: { calendar.startOfDay(for: $0.at) }).map { ($0.key, $0.value.sorted { $0.at > $1.at }) }.sorted { $0.day > $1.day }
    }

    var body: some View {
        let days = self.days
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if days.isEmpty {
                    MaketEmptyState(symbol: "waveform", title: "Пока ничего", text: "Скажите: «запиши краску, пять четыреста» — запись появится здесь, её можно отменить.")
                }
                ForEach(days, id: \.day) { day in
                    SectionHeader(Calendar.current.isDateInToday(day.day) ? "Сегодня" : Calendar.current.isDateInYesterday(day.day) ? "Вчера" : day.day.formatted(.dateTime.day().month(.wide)))
                        .padding(.top, 4)
                    MaketActionGroup { ForEach(day.items) { row($0, last: $0.id == day.items.last?.id) } }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Без спроса — только мелочи").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Платное, звонки и письма — только когда вы скажете «да».").captionStyle()
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).softCard()
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("Что сделала Ника")
        .helperScreen("Что сделала Ника")
    }

    private func row(_ entry: AIActionEntry, last: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.ok ? entry.source.symbol : "exclamationmark.triangle").font(.headline).foregroundStyle(entry.ok ? Theme.accent : Theme.warning)
                .frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: entry.title).font(.headline.weight(.semibold)).foregroundStyle(entry.undone ? Theme.muted : Theme.ink).strikethrough(entry.undone)
                Text(verbatim: line(entry)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if log.canUndo(entry), !gone.contains(entry.id) {
                Button { undo(entry) } label: {
                    Text("Отменить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }

    private func line(_ entry: AIActionEntry) -> String {
        let time = entry.at.formatted(date: .omitted, time: .shortened)
        if gone.contains(entry.id) { return "Это уже поменяли — возвращать нечего".tr }
        if entry.undone { return time + ", " + "отменено".tr }
        return [time, entry.ok ? entry.said.map { "«\($0)»" } : entry.detail].compactMap { $0 }.joined(separator: ", ")
    }

    private func undo(_ entry: AIActionEntry) {
        if log.undo(entry.id) { Haptics.success() } else {
            Haptics.warning()
            withAnimation(.snappy) { _ = gone.insert(entry.id) }
        }
    }
}

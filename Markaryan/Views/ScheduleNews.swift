import SwiftUI

// MARK: - График сдвинулся: новая дата конца и «Предупредить мастеров»
// Перенесли одно — сдвинулось всё за ним. Здесь помним, как было, чтобы сразу показать новую дату, вернуть прежние дни и сказать каждому
// мастеру его новые. Сообщения отправляет человек: iPhone сам писать людям не даёт; у кого ссылка — страница обновится без него.

@MainActor final class ScheduleNews: ObservableObject {
    static let shared = ScheduleNews()

    struct Change: Equatable {
        let object: UUID?
        /// Уже переведено: «Плитка: позже на 3 дня».
        var title: String
        /// Как было до переноса и как стало сразу после него. Конец ремонта и письма — по нынешнему графику: его могли поправить и потом.
        let old: [WorkItem]
        var new: [WorkItem]

        /// Дни и сейчас другие — есть что сказать и что вернуть.
        func isLive(_ items: [WorkItem]) -> Bool {
            items.contains { item in item.status != .done && old.contains { $0.id == item.id && !ScheduleShift.sameDays($0, item) } }
        }
        /// На сколько дней сдвинулся конец ремонта.
        func days(_ items: [WorkItem]) -> Int {
            guard let was = ScheduleShift.finish(old), let now = ScheduleShift.finish(items) else { return 0 }
            let calendar = Calendar.current
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: was), to: calendar.startOfDay(for: now)).day ?? 0
        }
    }

    @Published private(set) var change: Change?

    /// Ещё один перенос подряд — то же сообщение: «как было» остаётся самым первым.
    func tell(_ title: String, old: [WorkItem], new: [WorkItem], object: UUID?) {
        guard old != new else { return }
        let first = change.flatMap { $0.object == object ? $0.old : nil } ?? old
        change = Change(object: object, title: title, old: first, new: new)
    }

    func clear() { change = nil }

    /// Прежние дни; отметки «Готово» и дни, поправленные после переноса, остаются.
    func restore(_ store: AppStore) {
        guard let change, change.object == store.activeProjectID else { return }
        self.change = nil
        store.updateWorks { book in
            for index in book.schedule.indices {
                let item = book.schedule[index]
                guard item.status != .done, let old = change.old.first(where: { $0.id == item.id }),
                      let new = change.new.first(where: { $0.id == item.id }), ScheduleShift.sameDays(new, item) else { continue }
                (book.schedule[index].start, book.schedule[index].end) = (old.start, old.end)
            }
        }
        Haptics.success()
    }
}

/// Закончили то, что сохнет, или поправили срок по мешку: следующие работы встают на первый сухой день сами. Зовёт
/// `AppStore.updateWorks` — откуда бы ни отметили.
@MainActor enum ScheduleDry {
    static func settle(_ book: inout ObjectWorks, from old: ObjectWorks?, object: UUID?) {
        let before = Dictionary((old?.schedule ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in book.schedule where item.status == .done {
            guard let was = before[item.id], was.status != .done || was.dryDays != item.dryDays, let until = Drying.ready(item) else { continue }
            let result = Drying.settle(book.schedule, after: item.id)
            guard result.days > 0 else { continue }
            let start = book.schedule
            book.schedule = result.items
            ScheduleNews.shared.tell(String(format: "%1$@: сохнет до %2$@".tr, item.title, WorksWaiting.day(until)), old: start, new: result.items, object: object)
        }
    }
}

// MARK: - Карточка в графике: одна, самая важная

/// Что сказать про график сейчас: только что сдвинули → опаздывает → мешает погода → перенесли доставку.
struct ScheduleNotice: View {
    let items: [WorkItem]
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var news = ScheduleNews.shared
    @ObservedObject private var weather = WeatherWatch.shared
    @State private var telling = false

    /// Карточка просит решения жёлтой кнопкой — «Добавить работу» внизу тогда вторая.
    static func asks(_ items: [WorkItem], store: AppStore) -> Bool {
        if let change = ScheduleNews.shared.change, change.object == store.activeProjectID, change.isLive(items) { return !ScheduleShift.notices(from: change.old, to: items).isEmpty }
        if late(items, store) != nil { return true }
        return WeatherWatch.shared.advice.map { advice in advice.to != nil && items.contains { $0.id == advice.work } } ?? false
    }

    var body: some View {
        Group {
            if let change = news.change, change.object == store.activeProjectID, change.isLive(items) { moved(change) }
            else if let late = Self.late(items, store) { behind(late.item, late.result) }
            else if let advice = weather.advice, items.contains(where: { $0.id == advice.work }) { sky(advice) }
        }
        .task { await weather.refresh(store) }
        .onChange(of: items) { _, _ in weather.recheck(store) }
        .sheet(isPresented: $telling) { WarnMastersSheet() }
    }

    private func moved(_ change: ScheduleNews.Change) -> some View {
        let people = ScheduleShift.notices(from: change.old, to: items), days = change.days(items)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: head(days)).font(.title3.weight(.semibold)).foregroundStyle(days > 0 ? Theme.danger : Theme.ink)
                    Text(verbatim: change.title).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { Haptics.tap(); withAnimation(.snappy) { news.clear() } } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                    .padding(.top, -12).padding(.trailing, -12).accessibilityLabel("Закрыть")
            }
            if !people.isEmpty { MaketButton(title: "Предупредить мастеров", icon: "paperplane", fill: true) { telling = true } }
            MaketLink("Вернуть прежние дни", chevron: false) { withAnimation(.snappy) { news.restore(store) } }
        }
        .padding(16).softCard()
        .accessibilityElement(children: .contain)
    }

    private func head(_ days: Int) -> String {
        guard let now = ScheduleShift.finish(items) else { return "График изменён".tr }
        let day = String(format: "Закончим %@".tr, WorksWaiting.day(now))
        if days == 0 { return day }
        return day + ", " + String(format: (days > 0 ? "плюс %@" : "раньше на %@").tr, ScheduleWords.days(abs(days)))
    }

    /// Опоздавшая держит других: сдвинуть их — одно касание.
    private static func late(_ items: [WorkItem], _ store: AppStore) -> (item: WorkItem, result: ScheduleShift.Result)? {
        let result = ScheduleShift.catchUp(items)
        guard result.days > 0, result.others > 0, let item = store.objectWorks.lateWorks().max(by: { ScheduleShift.lateness($0) < ScheduleShift.lateness($1) }) else { return nil }
        return (item, result)
    }

    private func behind(_ item: WorkItem, _ result: ScheduleShift.Result) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: String(format: "%1$@ опаздывает на %2$@".tr, item.title, ScheduleWords.days(ScheduleShift.lateness(item)))).font(.title3.weight(.semibold)).foregroundStyle(Theme.danger)
                Text(verbatim: ScheduleShift.finish(result.items).map { String(format: "Сдвинем всё, что за ней. Закончим %@".tr, WorksWaiting.day($0)) } ?? "").font(.subheadline).foregroundStyle(Theme.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            MaketButton(title: "Сдвинуть остальное", icon: "arrow.right.to.line", fill: true) {
                ScheduleMove.commit(result.items, title: String(format: "%1$@: позже на %2$@".tr, item.title, ScheduleWords.days(result.days)), store: store)
            }
        }
        .padding(16).softCard()
    }

    private func sky(_ advice: WorkWeather.Advice) -> some View {
        let head = String(format: advice.reason.title.tr, WeatherWatch.day(advice.bad))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: advice.reason == .rain ? "cloud.rain.fill" : advice.reason == .wind ? "wind" : "snowflake").font(.title2).foregroundStyle(Theme.sky).frame(width: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: head.prefix(1).uppercased() + head.dropFirst()).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: words(advice)).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            MaketButtonRow {
                if let to = advice.to {
                    MaketButton(title: String(format: "Перенести на %@".tr, WorksWaiting.day(to)), icon: "calendar") { ScheduleMove.apply(advice.work, advice.days, store: store) }
                }
                MaketButton(title: "Оставить", primary: false) { withAnimation(.snappy) { weather.skip(advice.id, store: store) } }
            }
        }
        .padding(16).softCard()
    }

    private func words(_ advice: WorkWeather.Advice) -> String {
        if let to = advice.to { return String(format: "«%1$@» лучше начать %2$@: по прогнозу будет сухо.".tr, advice.title, WorksWaiting.day(to)) }
        return items.first { $0.id == advice.work }?.status == .inProgress ? String(format: "«%@»: укройте место и материалы.".tr, advice.title)
            : String(format: "«%@»: подходящего дня в прогнозе на неделю нет.".tr, advice.title)
    }
}

// MARK: - «Предупредить мастеров»

/// Каждому — его новые дни готовым сообщением. У кого есть ссылка, у того страница уже новая.
struct WarnMastersSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var news = ScheduleNews.shared

    var body: some View {
        let people = news.change.map { ScheduleShift.notices(from: $0.old, to: store.objectWorks.schedule) } ?? []
        LettersSheet(title: "Предупредить мастеров", note: "Сообщение уже готово: выберите, куда отправить", letters: people.map(letter), close: { news.clear() })
    }

    private func letter(_ notice: ScheduleShift.Notice) -> PersonLetter {
        let member = store.projectTeam.first { $0.id == notice.member } ?? store.projectTeam.first { ContractorKit.same($0.name, notice.name) }
        let days = notice.works.map { $0.titleWithPlace + ": " + WorksWaiting.span($0.start, $0.end) }
        let first = notice.name.split(separator: " ").first.map(String.init) ?? notice.name
        let head = String(format: "Здравствуйте, %1$@! По объекту «%2$@» сдвинулись сроки:".tr, first, store.projectDisplayName)
        let text = ([head] + days.map { "• " + $0 } + ["Подтвердите, пожалуйста, что вам подходит.".tr]).joined(separator: "\n")
        return PersonLetter(member: member, name: notice.name, lines: days, text: text, linked: member.flatMap { CrewInbox.shared.own($0.id, in: store.activeWorkspace) } != nil)
    }
}

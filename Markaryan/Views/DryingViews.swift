import SwiftUI

// MARK: - «Сохнет, рано»: сколько ждать и почему следующую работу начинать нельзя
// Срок — обычный для этого материала; точный пишет мешок, поэтому дни поправляют тут же. Правила — Core/Drying.swift.

/// На странице сделанной работы: сколько ещё сохнет и когда можно дальше.
struct DryCard: View {
    let item: WorkItem
    let set: (Int) -> Void
    /// Срок с мешка, пока его выставляют; nil — не меняют. Записываем один раз: следом сдвигается график.
    @State private var days: Int?

    var body: some View {
        if let wait = Drying.wait(item) {
            VStack(spacing: 14) {
                ring(wait)
                Text(verbatim: String(format: "Можно дальше с %@".tr, WorksWaiting.day(wait.until))).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Напомним утром. Срок обычный: точный — на мешке или банке.").captionStyle().multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if let days {
                    Stepper(value: Binding(get: { days }, set: { self.days = $0; Haptics.selection() }), in: 0...60) {
                        Text(verbatim: String(format: "Сохнет всего: %@".tr, ScheduleWords.days(days))).font(.headline)
                    }
                    .frame(minHeight: 44)
                    MaketButton(title: "Готово", icon: "checkmark", fill: true) { withAnimation(.snappy) { keep() } }
                } else { MaketLink("На мешке другой срок", chevron: false) { withAnimation(.snappy) { days = Drying.rule(item)?.days ?? 0 } } }
            }
            .frame(maxWidth: .infinity)
            .padding(18).softCard()
            .onDisappear { keep() }
        } else if item.status == .done, item.dryDays == 0, let usual = Drying.usual(item) {
            MaketLink(String(format: "Отметили: уже сухо. Вернуть обычный срок, %@".tr, ScheduleWords.days(usual)), chevron: false) { set(usual) }
        }
    }

    private func keep() {
        guard let days else { return }
        self.days = nil
        if days != Drying.rule(item)?.days { set(days) }
    }

    private func ring(_ wait: Drying.Wait) -> some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 12)
            Circle().trim(from: 0, to: max(0.02, wait.share)).stroke(Theme.fill, style: StrokeStyle(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(verbatim: ScheduleWords.days(wait.left)).maketFont(26, .semibold, relativeTo: .title, digits: true).foregroundStyle(Theme.ink)
                Text(verbatim: String(format: "сохнет: %@".tr, wait.what.tr)).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            }
            .padding(22)
        }
        .frame(width: 176, height: 176)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(format: "сохнет: %@".tr, wait.what.tr) + ", " + ScheduleWords.days(wait.left)))
    }
}

/// На странице работы, которую начинать рано.
struct EarlyCard: View {
    let wait: Drying.Wait

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "hourglass").font(.title3.weight(.semibold)).foregroundStyle(Theme.warning).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: String(format: "Рано: сохнет %@".tr, wait.what.tr)).font(.headline).foregroundStyle(Theme.ink)
                Text(verbatim: String(format: "Можно с %1$@, ждать %2$@. Напомним утром.".tr, WorksWaiting.day(wait.until), ScheduleWords.days(wait.left))).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16).softCard(fill: Theme.warningTint)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// «Рано»: начать всё равно можно, но только сказав, что влажность проверили, — тогда сушку считаем законченной.
    func asksEarly(_ asking: Binding<WorkItem.Status?>, wait: Drying.Wait?, start: @escaping (WorkItem.Status) -> Void) -> some View {
        modifier(EarlyQuestion(asking: asking, wait: wait, start: start))
    }
}

private struct EarlyQuestion: ViewModifier {
    @Binding var asking: WorkItem.Status?
    let wait: Drying.Wait?
    let start: (WorkItem.Status) -> Void
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        content.confirmationDialog(wait.map { String(format: "Рано: сохнет %@".tr, $0.what.tr) } ?? "", isPresented: Binding { asking != nil && wait != nil } set: { if !$0 { asking = nil } },
                                   titleVisibility: .visible, presenting: asking) { status in
            Button("Влажность проверили, начать") { dry(); start(status) }
            Button("Подождать", role: .cancel) {}
        } message: { _ in Text(verbatim: wait.map { String(format: "По сроку можно с %@. На сыром пол вздуется, а краска и плитка отойдут.".tr, WorksWaiting.day($0.until)) } ?? "") }
    }

    /// Сушка закончилась сегодня: столько дней, сколько прошло на самом деле.
    private func dry() {
        guard let wait else { return }
        let calendar = Calendar.current, from = calendar.startOfDay(for: wait.work.doneAt ?? wait.work.end)
        let passed = max(0, calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: Date())).day ?? 0)
        store.updateWorks { book in
            if let index = book.schedule.firstIndex(where: { $0.id == wait.work.id }) { book.schedule[index].dryDays = passed }
        }
    }
}

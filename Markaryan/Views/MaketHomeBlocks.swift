import SwiftUI
import UIKit
import UserNotifications

// MARK: - Блоки главной «Стекло»
// Шапка‑карточка (аватар, приветствие с именем, кредиты), «Сейчас на объекте», подсказка Ники и 3D‑квартира на весь
// экран с выбором комнаты. LiveHomeView только вставляет их. Постоянных анимаций здесь нет: всё стоит, пока человек
// ничего не трогает.

/// Как к человеку обращаться на главной («Добрый вечер, Елена»). Хранится на этом iPhone; пусто — без имени.
enum MaketUserName {
    static let key = "maket.userName"
}

// MARK: «Сейчас на объекте»

// MARK: Подсказка Ники

/// Подсказка Ники на главной: ближайшее дело с исполнителем в ближайшую неделю — «Напомнить накануне?».
/// «Напомнить» ставит напоминание задаче на 10:00 накануне, «Не надо» — подсказка про это дело больше не появится.
/// ИИ выключен — подсказки нет. Шар здесь неподвижный (живой — у самой Ники).
struct MaketNikaHint: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var consent = AIConsent.shared
    @AppStorage("maket.nikaHint.closed") private var closedRaw = ""
    @State private var done: String?
    /// Уведомления запрещены в Настройках iPhone: напоминание не поставить.
    @State private var denied = false

    private var closed: Set<String> { Set(closedRaw.split(separator: ",").map(String.init)) }

    private var task: ProjectTask? {
        let now = Date()
        guard let limit = Calendar.current.date(byAdding: .day, value: 7, to: now) else { return nil }
        return store.projectTasks
            .filter { $0.status != .done && !$0.assignee.trimmingCharacters(in: .whitespaces).isEmpty && !closed.contains($0.id.uuidString) }
            .filter { ($0.dueDate ?? .distantFuture) > now && ($0.dueDate ?? .distantFuture) <= limit }
            // Как «Дальше»: сначала то, что ещё не начато (идущее — в «Сейчас на объекте»).
            .min { a, b in
                if (a.status == .inProgress) != (b.status == .inProgress) { return b.status == .inProgress }
                return (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture)
            }
    }

    var body: some View {
        if consent.record?.granted != false, let task, let due = task.dueDate {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Theme.fill)
                        .overlay(Circle().fill(Color.white.opacity(0.55)).frame(width: 7, height: 7).offset(x: -4, y: -4))
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                    Text(verbatim: "Ника").font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                    Spacer(minLength: 0)
                    Button { close(task) } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                            .tapArea(7)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Закрыть"))
                }
                if let done {
                    Label(done, systemImage: "checkmark.circle.fill")
                        .maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(String(format: "%@ — «%@». Напомнить вам накануне, чтобы %@ всё подготовил?".tr,
                                Self.capitalizedFirst(due.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))), task.title, task.assignee))
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { remind(task, due: due) } label: {
                            Label("Напомнить", systemImage: "bell").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 14).frame(height: 44)
                                .background(Theme.fill, in: MaketPlate())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                        Button { close(task) } label: {
                            Text("Не надо").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                                .padding(.horizontal, 14).frame(height: 44)
                                .background(Theme.track, in: MaketPlate())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                    }
                    if denied {
                        Text("Уведомления выключены — включите их в Настройках iPhone, и напоминание придёт.")
                            .font(.footnote).foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { MaketCamera.openSettings() } label: {
                            Text("Открыть настройки").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.quiet)
                    }
                }
            }
            .padding(14)
            .maketGlass(radius: 22)
        }
    }

    /// «пятница, 18 дек.» в начале фразы — с большой буквы.
    static func capitalizedFirst(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private func close(_ task: ProjectTask) {
        Haptics.tap()
        var set = closed
        set.insert(task.id.uuidString)
        closedRaw = set.sorted().suffix(60).joined(separator: ",")
    }

    /// Напомнить в 10:00 накануне срока (или через час, если «накануне» уже прошло). Час записываем в саму задачу: напоминание
    /// видно в ней, переедет вместе со сроком и придёт одно. У дела со своим часом напоминания уже есть — нужно только разрешение.
    private func remind(_ task: ProjectTask, due: Date) {
        Haptics.tap()
        let calendar = Calendar.current
        let eve = calendar.date(byAdding: .day, value: -1, to: due).flatMap { calendar.date(bySettingHour: 10, minute: 0, second: 0, of: $0) }
        let later = min(Date().addingTimeInterval(3600), due)
        let chosen = (eve ?? due) > Date() ? (eve ?? due) : later
        Task { @MainActor in
            // «Готово» — только когда напоминание и правда придёт; уведомления запрещены — говорим, где включить.
            guard await NotifyPermission.ask() else {
                Haptics.warning()
                withAnimation(.snappy) { denied = true }
                return
            }
            // Просит напомнить о деле — значит, «Сроки задач» ему нужны.
            if !NotifyPrefs.isOn(.tasks) { NotifyPrefs.set(.tasks, true) }
            let own = TaskMoments.list(due: due, remindAt: nil, timed: true, since: task.timeSetAt ?? task.createdAt, now: Date()).first?.date
            let moment = task.clock == nil ? chosen : own ?? chosen
            if task.clock == nil, let index = store.projectTasks.firstIndex(where: { $0.id == task.id }) { store.projectTasks[index].remindAt = chosen }
            finish(task, message: String(format: "Готово. Напомню %@".tr, moment.formatted(.dateTime.weekday(.wide).hour().minute())))
        }
    }

    /// Показать «Готово…» и через пару секунд убрать подсказку; следующее дело — снова с кнопками.
    private func finish(_ task: ProjectTask, message: String) {
        Haptics.success()
        withAnimation(.snappy) { denied = false; done = message }
        let id2 = task.id.uuidString
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            done = nil
            var set = closed
            set.insert(id2)
            withAnimation(.snappy) { closedRaw = set.sorted().suffix(60).joined(separator: ",") }
        }
    }
}

// MARK: 3D на весь экран

// MARK: - Шапка главной «Стеклянная карточка»

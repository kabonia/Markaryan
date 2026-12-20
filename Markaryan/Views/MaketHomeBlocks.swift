import SwiftUI
import UIKit
import UserNotifications

// MARK: - Блоки главной «Стекло»
// Приветствие с именем, «Сейчас на объекте», подсказка Ники и 3D‑квартира на весь экран с выбором комнаты.
// LiveHomeView только вставляет их. Постоянных анимаций здесь нет: всё стоит, пока человек ничего не трогает.

/// Как к человеку обращаться на главной («Добрый вечер, Елена»). Хранится на этом iPhone; пусто — без имени.
enum MaketUserName {
    static let key = "maket.userName"
}

/// «Добрый вечер, Елена». Касание — «Как к вам обращаться?» (имя можно поменять или стереть).
struct MaketGreeting: View {
    /// Русский ключ приветствия («Добрый вечер»).
    let text: String
    @AppStorage(MaketUserName.key) private var name = ""
    @State private var asking = false
    @State private var draft = ""

    private var shownName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Button { draft = shownName; asking = true } label: {
            Text(shownName.isEmpty ? text.tr : String(format: "%@, %@".tr, text.tr, shownName))
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Как к вам обращаться"))
        .alert("Как к вам обращаться?", isPresented: $asking) {
            TextField("Имя", text: $draft)
                .textContentType(.givenName)
            Button("Сохранить") { name = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Имя видно только на этом iPhone — в приветствии на главной.")
        }
    }
}

// MARK: «Сейчас на объекте»

/// Кто сейчас работает на объекте: задача «в работе» с исполнителем — его инициалы, что делает, кнопка звонка.
/// Никто не работает — строки нет.
struct MaketOnSiteRow: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    @State private var showTasks = false

    private var current: ProjectTask? {
        store.projectTasks
            .filter { $0.status == .inProgress && !$0.assignee.trimmingCharacters(in: .whitespaces).isEmpty }
            .min { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }

    /// Телефон исполнителя: из задачи, иначе из команды объекта по имени.
    private func phone(_ task: ProjectTask) -> String? {
        if let phone = task.assigneePhone, !phone.isEmpty { return phone }
        let name = task.assignee.lowercased()
        return store.projectTeam.first { $0.name.lowercased() == name || name.contains($0.name.lowercased()) }?.phone
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    var body: some View {
        if let task = current {
            let tel = phone(task)
            HStack(spacing: 12) {
                Button { Haptics.tap(); showTasks = true } label: {
                    HStack(spacing: 12) {
                        Text(Self.initials(task.assignee))
                            .font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.onAccent)
                            .frame(width: 44, height: 44)
                            .background(Theme.accentGradient, in: Circle())
                            .overlay(Circle().stroke(Theme.accent.opacity(0.45), lineWidth: 2).padding(-4))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                                Text("Сейчас на объекте").font(.caption.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                            }
                            Text(verbatim: task.assignee + " · " + task.title)
                                .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Theme.ink)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Задачи объекта"))
                if let tel, let url = URL(string: "tel:" + tel.filter { $0.isNumber || $0 == "+" }) {
                    Button { Haptics.tap(); openURL(url) } label: {
                        // «значок + слово»: сразу видно, что кнопка звонит.
                        VStack(spacing: 2) {
                            Image(systemName: "phone.fill").font(.subheadline.weight(.semibold))
                            Text("Позвонить").font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(Theme.accentDeep)
                        .frame(width: 66, height: 48)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .accessibilityLabel(Text(String(format: "Позвонить: %@".tr, task.assignee)))
                }
            }
            .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12)
            .maketGlass(radius: 24)
            .navigationDestination(isPresented: $showTasks) { ProjectTasksView() }
        }
    }

    static func initials(_ name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }
}

// MARK: Подсказка Ники

/// Подсказка Ники на главной: ближайшее дело с исполнителем в ближайшую неделю — «Напомнить накануне?».
/// «Напомнить» ставит уведомление на 10:00 накануне, «Не надо» — подсказка про это дело больше не появится.
/// ИИ выключен — подсказки нет. Шар здесь неподвижный (живой — у самой Ники).
struct MaketNikaHint: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var consent = AIConsent.shared
    @AppStorage("maket.nikaHint.closed") private var closedRaw = ""
    @State private var done: String?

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
                        .fill(LinearGradient(colors: [Theme.Glass.skyGlow, Theme.assistant], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Circle().fill(Color.white.opacity(0.55)).frame(width: 7, height: 7).offset(x: -4, y: -4))
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                    Text(verbatim: "Ника").font(.caption.weight(.bold)).foregroundStyle(Theme.assistant)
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
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(String(format: "%@ — «%@». Напомнить вам накануне, чтобы %@ всё подготовил?".tr,
                                Self.capitalizedFirst(due.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))), task.title, task.assignee))
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { remind(task, due: due) } label: {
                            Label("Напомнить", systemImage: "bell").font(.subheadline.weight(.semibold)).foregroundStyle(Color.white)
                                .padding(.horizontal, 14).frame(height: 44)
                                .background(Theme.assistant, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                        Button { close(task) } label: {
                            Text("Не надо").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                                .padding(.horizontal, 14).frame(height: 44)
                                .background(Theme.track, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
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

    /// Уведомление в 10:00 накануне срока (или через час, если «накануне» уже прошло).
    private func remind(_ task: ProjectTask, due: Date) {
        Haptics.success()
        let calendar = Calendar.current
        let eve = calendar.date(byAdding: .day, value: -1, to: due).flatMap { calendar.date(bySettingHour: 10, minute: 0, second: 0, of: $0) }
        let moment = (eve ?? due) > Date() ? (eve ?? due) : Date().addingTimeInterval(3600)
        let content = UNMutableNotificationContent()
        content.title = String(format: "Завтра: %@".tr, task.title)
        content.body = String(format: "Напомните %@ — пусть всё будет готово.".tr, task.assignee)
        content.sound = .default
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
        let id = "maket.nikaHint." + task.id.uuidString
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(UNNotificationRequest(identifier: id, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
        withAnimation(.snappy) {
            done = String(format: "Готово. Напомню %@".tr, moment.formatted(.dateTime.weekday(.wide).hour().minute()))
        }
        let id2 = task.id.uuidString
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            var set = closed
            set.insert(id2)
            withAnimation(.snappy) { closedRaw = set.sorted().suffix(60).joined(separator: ",") }
        }
    }
}

// MARK: 3D на весь экран

/// Квартира в 3D на весь экран: вращение пальцем, внизу — комнаты; выбранная подсвечивается на макете, под ней —
/// карточка комнаты: статус, площадь, «Открыть комнату», «Править в студии». Сверху — «Пройтись».
struct MaketHome3DView: View {
    var walk: () -> Void
    var studio: (UUID?) -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var room: UUID?

    var body: some View {
        let rooms = MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks)
        let layout = MaketLayout(plans: store.floorPlans)
        let path = MaketPath.active(store)
        NavigationStack {
            ZStack(alignment: .top) {
                MeshBackground(intensity: 0.7).ignoresSafeArea()
                if layout.isEmpty {
                    MaketEmptyPlot(size: 190).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    MaketModelView(layout: layout, rooms: rooms, threeD: true, selected: $selected,
                                   insets: EdgeInsets(top: 110, leading: 16, bottom: 240, trailing: 16))
                        .ignoresSafeArea(edges: .bottom)
                }
                topBar(path)
                    .padding(.horizontal, 16).padding(.top, 6)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 12) {
                    chips(rooms)
                    card(rooms, path: path)
                        .padding(.horizontal, 16)
                }
                .padding(.bottom, 12)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $room) { RoomScreenView(planID: $0) }
            .animation(.snappy, value: selected)
        }
    }

    private func topBar(_ path: MaketPath) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Label("Закрыть", systemImage: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44).glassSurface(in: Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            VStack(spacing: 1) {
                Text(store.projectDisplayName).font(.headline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(summary(path)).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Button {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { walk() }
            } label: {
                Label("Пройтись", systemImage: "figure.walk").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).frame(height: 44).glassSurface(in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .disabled(store.floorPlans.isEmpty)
            .opacity(store.floorPlans.isEmpty ? 0.5 : 1)
            .accessibilityHint(Text(store.floorPlans.isEmpty ? "Сначала снимите хотя бы одну комнату" : "Прогулка по дому от первого лица"))
        }
    }

    private func summary(_ path: MaketPath) -> String {
        var parts: [String] = []
        if path.area >= 0.5 { parts.append(Units.area(path.area, digits: 0)) }
        parts.append(String(format: "готово %lld %%".tr, Int((path.overall * 100).rounded())))
        return parts.joined(separator: " · ")
    }

    private func chips(_ rooms: [MaketRoomInfo]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(id: nil, title: "Вся квартира".tr, status: nil)
                    ForEach(rooms) { info in chip(id: info.id, title: info.name, status: info.status) }
                }
                .padding(.horizontal, 16)
            }
            .onChange(of: selected) { _, id in
                withAnimation(.snappy) { proxy.scrollTo(id.map { $0.uuidString } ?? "all", anchor: .center) }
            }
        }
    }

    private func chip(id: UUID?, title: String, status: MaketStatus?) -> some View {
        let on = selected == id
        return Button { Haptics.selection(); selected = id } label: {
            HStack(spacing: 6) {
                if let status { Circle().fill(status.fill).frame(width: 8, height: 8) }
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 14).frame(height: 38)
            .background {
                if on { Capsule().fill(Theme.accentGradient) } else { Capsule().fill(Color.clear).glassSurface(in: Capsule()) }
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .id(id.map { $0.uuidString } ?? "all")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func card(_ rooms: [MaketRoomInfo], path: MaketPath) -> some View {
        if let id = selected, let info = rooms.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.name).font(.title3.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(info.statusTitle.tr + " · " + Units.area(info.area, digits: 1))
                            .font(.subheadline).foregroundStyle(info.status.ink).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    MaketStatusDot(status: info.status, size: 26)
                }
                HStack(spacing: 10) {
                    MaketButton(title: "Открыть комнату", icon: "arrow.up.right", fill: true) { room = id }
                    MaketButton(title: "Править", icon: "pencil", primary: false) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { studio(id) }
                    }
                }
            }
            .padding(16)
            .maketGlass(radius: 26)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Вся квартира").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                        Text(roomsLine(rooms)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Text(verbatim: "\(Int((path.overall * 100).rounded())) %").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                }
                MaketSegmentBar(done: path.doneCount, current: path.current.map { path.progress($0) } ?? 0)
                if rooms.isEmpty {
                    // Пусто: что это и одна главная кнопка.
                    Text("Снимите комнаты — они появятся на макете. «Пройтись» заработает после первой комнаты.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    MaketButton(title: "Снять комнату", icon: "viewfinder", fill: true) { scanRoom() }
                } else {
                    Text("Выберите комнату — она подсветится на макете").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(16)
            .maketGlass(radius: 26)
            .transition(.opacity)
        }
    }

    /// Скан первой комнаты — тем же путём, что «Начать со скана» в знакомстве.
    private func scanRoom() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if MaketCamera.gate { HelperCenter.shared.pendingFeature = "maket.camera" } else { store.showRoomScan = true }
        }
    }

    /// «2 готовы · 2 в работе · 2 ждут».
    private func roomsLine(_ rooms: [MaketRoomInfo]) -> String {
        let done = rooms.filter { $0.status == .done }.count
        let work = rooms.filter { $0.status == .progress || $0.status == .problem }.count
        let wait = rooms.count - done - work
        var parts: [String] = []
        if done > 0 { parts.append(String(format: "готово: %lld".tr, done)) }
        if work > 0 { parts.append(String(format: "в работе: %lld".tr, work)) }
        if wait > 0 { parts.append(String(format: "ждут: %lld".tr, wait)) }
        return parts.isEmpty ? String(format: "комнат: %lld".tr, rooms.count) : parts.joined(separator: " · ")
    }
}

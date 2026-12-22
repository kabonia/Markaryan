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
                    if denied {
                        Text("Уведомления выключены — включите их в Настройках iPhone, и напоминание придёт.")
                            .font(.footnote).foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { MaketCamera.openSettings() } label: {
                            Text("Открыть настройки").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
        Haptics.tap()
        let calendar = Calendar.current
        let eve = calendar.date(byAdding: .day, value: -1, to: due).flatMap { calendar.date(bySettingHour: 10, minute: 0, second: 0, of: $0) }
        let moment = (eve ?? due) > Date() ? (eve ?? due) : Date().addingTimeInterval(3600)
        let content = UNMutableNotificationContent()
        // «Завтра» — только если напоминание и правда придёт накануне.
        content.title = calendar.isDate(due, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: moment) ?? due)
            ? String(format: "Завтра: %@".tr, task.title) : task.title
        content.body = String(format: "Напомните %@ — пусть всё будет готово.".tr, task.assignee)
        content.sound = .default
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
        let id = "maket.nikaHint." + task.id.uuidString
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if granted {
                center.add(UNNotificationRequest(identifier: id, content: content,
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
            // «Готово» — только когда уведомление поставлено; уведомления запрещены — говорим, где включить.
            Task { @MainActor in
                if granted {
                    finish(task, message: String(format: "Готово. Напомню %@".tr, moment.formatted(.dateTime.weekday(.wide).hour().minute())))
                } else {
                    Haptics.warning()
                    withAnimation(.snappy) { denied = true }
                }
            }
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

// MARK: - Шапка главной «Стеклянная карточка»

/// Сколько главная прокручена под шапкой. По этому числу шапка (`MaketHomeHeader`) сжимается в капсулу и остаётся
/// сверху, а под часами проявляется вуаль (`MaketHomeTopEdge`). LiveHomeView хранит модель, но не следит за ней:
/// при прокрутке перерисовываются только шапка и вуаль.
@MainActor final class MaketHeaderScroll: ObservableObject {
    /// Система координат прокрутки главной (ставится на ScrollView).
    static let space = "maket.home.scroll"

    /// Где верх ленты без прокрутки — низ метки `MaketHomeTopEdge`; nil — ещё не измерено.
    @Published private(set) var restY: CGFloat?
    /// Где сейчас место шапки в ленте: при прокрутке уезжает вверх; nil — ещё не измерено.
    @Published private(set) var slotY: CGFloat?
    /// Высота раскрытой карточки.
    @Published private(set) var expandedHeight: CGFloat = 0

    /// На сколько точек лента ушла вверх; меньше нуля — ленту тянут вниз (обновление).
    var scrolled: CGFloat {
        guard let restY, let slotY else { return 0 }
        return restY - slotY
    }

    func setRest(_ y: CGFloat) {
        if restY.map({ abs($0 - y) > 0.25 }) ?? true { restY = y }
    }

    func setSlot(_ frame: CGRect) {
        if slotY.map({ abs($0 - frame.minY) > 0.25 }) ?? true { slotY = frame.minY }
        if abs(expandedHeight - frame.height) > 0.5 { expandedHeight = frame.height }
    }
}

/// Рамка вида в системе координат прокрутки главной (`MaketHeaderScroll.space`).
private struct HomeSpaceFrameReader: View {
    let onChange: (CGRect) -> Void

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .named(MaketHeaderScroll.space))
            Color.clear
                .onAppear { onChange(frame) }
                .onChange(of: frame) { _, value in onChange(value) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Метка верха ленты главной — кладётся `.overlay(alignment: .top)` на ScrollView; по ней меряется прокрутка.
/// Пока лента прокручена, под часами мягкая вуаль: текст ленты не спорит с часами над капсулой шапки.
struct MaketHomeTopEdge: View {
    @ObservedObject var scroll: MaketHeaderScroll
    /// Отступ ленты сверху — там без прокрутки стоит шапка.
    var topPadding: CGFloat = 4

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: topPadding)
            .background(alignment: .bottom) {
                // Размытие и цвет страницы: плотно под часами, к капсуле сходит на нет.
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Theme.background.opacity(0.7)
                }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .ignoresSafeArea(edges: .top)
                .opacity(Double(min(max(scroll.scrolled / 24, 0), 1)))
            }
            .background { HomeSpaceFrameReader { scroll.setRest($0.maxY) } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Шапка главной «Стеклянная карточка»: аватар, «Добрый день» и имя, кредиты, «Добро пожаловать» и подсказка —
/// в одной стеклянной карточке. При прокрутке карточка остаётся сверху и сжимается в капсулу: аватар,
/// «Добро пожаловать», кредиты. Аватар — профиль (долгое нажатие: имя, оформление, настройки, «Как пользоваться»,
/// поддержка); кредиты — пополнить (долгое нажатие: на что хватит, история, способы оплаты); приветствие — как к вам
/// обращаться. Сжатие идёт за пальцем, без своих анимаций; постоянных анимаций нет.
struct MaketHomeHeader: View {
    @ObservedObject var scroll: MaketHeaderScroll
    /// Кредиты в шапке есть всегда, кроме сборки без сервера оплаты и выключенной оплаты.
    var showsCredits: Bool
    /// Баланс; nil — ещё загружается: монета и «…».
    var credits: Int?
    var openProfile: () -> Void
    var openCredits: () -> Void
    var openHistory: () -> Void
    var openPayments: () -> Void
    var openSettings: () -> Void
    var openHelp: () -> Void
    var openSupport: () -> Void

    @AppStorage(MaketUserName.key) private var name = ""
    @State private var askingName = false
    @State private var draftName = ""

    /// Высота капсулы после прокрутки.
    private static let capsule: CGFloat = 58

    private var shownName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let s = scroll.scrolled
        let full = max(scroll.expandedHeight, Self.capsule + 1)
        let travel = full - Self.capsule
        // 0 — раскрыта, 1 — капсула. Низ стекла едет вместе с лентой, пока карточка не станет капсулой.
        let p = min(max(s / travel, 0), 1)
        let glass = full - travel * p
        let shape = RoundedRectangle(cornerRadius: min(30, glass / 2), style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            topRow(p)
            title(p)
            subtitle(p)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mask(alignment: .top) { shape.frame(height: glass) }
        .background(alignment: .top) {
            // Заливка ловит касания пустого места карточки: сквозь капсулу не открываются плитки под ней.
            Color.clear
                .frame(height: glass)
                .glassSurface(in: shape)
                .overlay(shape.fill(Theme.panel.opacity(Double(0.3 + 0.15 * p))))
        }
        // Карточка стоит под часами, а её место в ленте уезжает вверх.
        .offset(y: max(s, 0))
        .background { HomeSpaceFrameReader { scroll.setSlot($0) } }
        .alert("Как к вам обращаться?", isPresented: $askingName) {
            TextField("Имя", text: $draftName)
                .textContentType(.givenName)
            Button("Сохранить") { name = String(draftName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Имя видно только на этом iPhone — в приветствии на главной.")
        }
    }

    /// Аватар, приветствие с именем и кредиты. В капсуле аватар 38, кредиты чуть меньше, приветствие гаснет.
    private func topRow(_ p: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 12) {
            MaketHomeAvatar(name: shownName, open: openProfile, askName: askName,
                            openSettings: openSettings, openHelp: openHelp, openSupport: openSupport)
                .scaleEffect(1 - 0.21 * p)
                .offset(x: -11 * p)
            greetingLabel
                .opacity(Double(1 - min(1, 2.2 * p)))
                .allowsHitTesting(p < 0.3)
            Spacer(minLength: 8)
            if showsCredits {
                MaketHeaderCredits(credits: credits, open: openCredits, openHistory: openHistory, openPayments: openPayments)
                    .scaleEffect(1 - 0.06 * p, anchor: .trailing)
                    .offset(x: 6 * p)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
            }
        }
        .frame(height: 48)
        .offset(y: -9 * p)
        .animation(.snappy, value: showsCredits)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// «Добро пожаловать»: 30 в карточке, 17 в капсуле — справа от аватара.
    private func title(_ p: CGFloat) -> some View {
        Text("Добро пожаловать")
            .font(.system(size: 30, weight: .heavy))
            .tracking(-0.9)
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .scaleEffect(1 - (1 - 17.0 / 30.0) * p, anchor: .leading)
            .offset(x: 42 * p, y: -63 * p)
            .accessibilityAddTraits(.isHeader)
    }

    private func subtitle(_ p: CGFloat) -> some View {
        Text("Начните со своей квартиры или дома — или откройте готовый пример.")
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(Double(1 - min(1, 3 * p)))
            .offset(y: -30 * p)
    }

    /// «Добрый вечер» и значок времени суток.
    private var greeting: (text: String, symbol: String) {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return ("Доброе утро", "sun.max")
        case 12..<17: return ("Добрый день", "sun.max")
        case 17..<23: return ("Добрый вечер", "moon")
        default: return ("Доброй ночи", "moon")
        }
    }

    /// «☀ Добрый день» и имя под ним (пунктир — можно поменять); имени нет — «Как к вам обращаться?».
    private var greetingLabel: some View {
        let hello = greeting
        return Button(action: askName) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Image(systemName: hello.symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.Glass.sandGlow)
                    Text(hello.text.tr)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                }
                if shownName.isEmpty {
                    Text("Как к вам обращаться?")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.accentDeep)
                } else {
                    Text(verbatim: shownName)
                        .underline(true, pattern: .dot, color: Theme.muted.opacity(0.45))
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(Theme.ink)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: shownName.isEmpty ? hello.text.tr : String(format: "%@, %@".tr, hello.text.tr, shownName)))
        .accessibilityHint(Text("Как к вам обращаться"))
    }

    private func askName() {
        draftName = shownName
        askingName = true
    }
}

/// Аватар в шапке главной: буква имени в мятном круге с ободком (шёлк — песок, мята, лаванда, крем; эспрессо — медь,
/// мята, корица, персик); красная цифра — новые ответы поддержки. Касание — профиль; долгое нажатие — как к вам
/// обращаться, оформление (Шёлк, Эспрессо, Авто), настройки, «Как пользоваться», поддержка.
private struct MaketHomeAvatar: View {
    /// Имя из приветствия; пусто — буква из «Реквизитов для КП».
    let name: String
    let open: () -> Void
    let askName: () -> Void
    let openSettings: () -> Void
    let openHelp: () -> Void
    let openSupport: () -> Void

    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var company = ProposalProfileStore.shared
    @ObservedObject private var appearance = AppearanceCenter.shared

    private static let ring: [Color] = [
        Theme.adaptive(UIColor(red: 0.910, green: 0.827, blue: 0.659, alpha: 1), UIColor(red: 0.627, green: 0.275, blue: 0.157, alpha: 1)), // #E8D3A8 / #A04628
        Theme.adaptive(UIColor(red: 0.804, green: 0.933, blue: 0.886, alpha: 1), UIColor(red: 0.494, green: 0.902, blue: 0.769, alpha: 1)), // #CDEEE2 / #7EE6C4
        Theme.adaptive(UIColor(red: 0.906, green: 0.882, blue: 0.969, alpha: 1), UIColor(red: 0.541, green: 0.290, blue: 0.133, alpha: 1)), // #E7E1F7 / #8A4A22
        Theme.adaptive(UIColor(red: 0.957, green: 0.902, blue: 0.827, alpha: 1), UIColor(red: 1.000, green: 0.706, blue: 0.549, alpha: 1)), // #F4E6D3 / #FFB48C
    ]

    var body: some View {
        let unread = support.unread
        Button {
            Haptics.tap()
            open()
        } label: {
            face
                .frame(width: 48, height: 48)
                .overlay(alignment: .topTrailing) {
                    if unread > 0 { badge(unread) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: unread)
        .contextMenu { menu }
        .accessibilityLabel(Text("Профиль"))
        .accessibilityValue(unread > 0 ? Text("Новых ответов поддержки: \(unread)") : Text(verbatim: ""))
        .accessibilityAction(named: Text("Как к вам обращаться"), askName)
        .accessibilityAction(named: Text("Настройки"), openSettings)
        .accessibilityAction(named: Text("Как пользоваться"), openHelp)
        .accessibilityAction(named: Text("Поддержка"), openSupport)
    }

    /// Первая буква: имя из приветствия, иначе подписант или компания из «Реквизитов для КП»; пусто — значок человека.
    private var initial: String {
        let profile = company.profile
        let signer = profile.signerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = name.isEmpty ? (signer.isEmpty ? profile.company : signer) : name
        guard let letter = source.first(where: { $0.isLetter }) else { return "" }
        return String(letter).uppercased()
    }

    private var face: some View {
        let letter = initial
        return ZStack {
            Circle().fill(AngularGradient(colors: Self.ring + [Self.ring[0]], center: .center))
            Circle().fill(Theme.panel).padding(2.5)
            Group {
                if letter.isEmpty {
                    Image(systemName: "person.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accentDeep)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.accentTint, in: Circle())
                } else {
                    Text(verbatim: letter)
                        .font(.system(size: 19, weight: .heavy))
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.accentGradient, in: Circle())
                }
            }
            .padding(4.5)
        }
        .shadow(color: Theme.accent.opacity(0.22), radius: 6, x: 0, y: 3)
    }

    private func badge(_ unread: Int) -> some View {
        Text(verbatim: unread > 99 ? "99+" : String(unread))
            .font(.caption2.weight(.heavy).monospacedDigit())
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Theme.danger, in: Capsule())
            .overlay(Capsule().stroke(Theme.panel, lineWidth: 1.5))
            .offset(x: 4, y: -3)
            .transition(.scale.combined(with: .opacity))
    }

    @ViewBuilder private var menu: some View {
        Button(action: askName) { Label("Как к вам обращаться", systemImage: "pencil") }
        Section("Оформление") {
            Picker("Оформление", selection: theme) {
                ForEach(AppearanceMode.allCases) { mode in
                    Label(mode.title.tr, systemImage: mode.icon).tag(mode)
                }
            }
            .pickerStyle(.inline)
        }
        Button(action: openSettings) { Label("Настройки", systemImage: "gearshape") }
        Button(action: openHelp) { Label("Как пользоваться", systemImage: "questionmark.circle") }
        Button(action: openSupport) { Label("Поддержка", systemImage: "headphones") }
    }

    /// Шёлк, Эспрессо или Авто — как переключатель в профиле.
    private var theme: Binding<AppearanceMode> {
        Binding(get: { appearance.mode }, set: { mode in
            guard mode != appearance.mode else { return }
            Haptics.selection()
            appearance.mode = mode
        })
    }
}

/// Кредиты в шапке главной: монета и баланс. Касание — «Кредиты» (пополнить); долгое нажатие — на что хватит,
/// на что ушли кредиты, все способы оплаты. Баланс вырос — монета делает оборот, слева на миг «+N».
private struct MaketHeaderCredits: View {
    /// nil — баланс ещё загружается: «…».
    let credits: Int?
    let open: () -> Void
    let openHistory: () -> Void
    let openPayments: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Сколько кредитов пришло — плашка «+N» слева на 1,8 с.
    @State private var gained: Int?
    @State private var turn: Double = 0

    var body: some View {
        Button {
            Haptics.tap()
            open()
        } label: {
            HStack(spacing: 6) {
                CreditCoin(size: 22, shine: false)
                    .rotation3DEffect(.degrees(turn), axis: (x: 0, y: 1, z: 0))
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(verbatim: credits?.formatted() ?? "…")
                        .font(.system(size: 16, weight: .heavy).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.numericText(value: Double(credits ?? 0)))
                    if credits != nil {
                        Text(verbatim: Self.unit)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.leading, 7)
            .padding(.trailing, 12)
            .frame(height: 36)
            .background(Theme.accentTint.opacity(0.9), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.2), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .animation(.snappy, value: credits)
        .overlay(alignment: .leading) { gainedPill }
        .contextMenu { menu }
        .onChange(of: credits) { old, new in
            // Первая загрузка баланса — не пополнение.
            guard let old, let new, new > old else { return }
            Haptics.success()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { gained = new - old }
            if !reduceMotion { withAnimation(.easeInOut(duration: 0.8)) { turn += 360 } }
        }
        .task(id: gained) {
            guard gained != nil else { return }
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { gained = nil }
        }
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .accessibilityAction(named: Text("На что ушли кредиты"), openHistory)
        .accessibilityAction(named: Text("Все способы оплаты"), openPayments)
    }

    /// «кр.» — ключ «%@ кр.» без числа: на других языках «cr.», «积分».
    private static var unit: String {
        "%@ кр.".tr.replacingOccurrences(of: "%@", with: "").trimmingCharacters(in: .whitespaces)
    }

    @ViewBuilder private var gainedPill: some View {
        if let gained {
            Text(verbatim: "+" + gained.formatted())
                .font(.system(size: 13, weight: .heavy).monospacedDigit())
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Theme.accent, in: Capsule())
                .fixedSize()
                .alignmentGuide(.leading) { $0[.trailing] + 8 }
                .transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var menu: some View {
        if let enough = enoughText {
            Section(enough) { menuButtons }
        } else {
            menuButtons
        }
    }

    @ViewBuilder private var menuButtons: some View {
        Button(action: open) { Label("Пополнить", systemImage: "plus.circle") }
        Button(action: openHistory) { Label("На что ушли кредиты", systemImage: "clock.arrow.circlepath") }
        Button(action: openPayments) { Label("Все способы оплаты", systemImage: "creditcard") }
    }

    /// «Хватит на 12 дизайнов по фото или 7 планов по фото» — по ценам сервера; цен нет или не хватает ни на что — nil.
    private var enoughText: String? {
        guard let credits, let design = MaketPrice.credits(.photoDesign), let plan = MaketPrice.credits(.planPhoto),
              design > 0, plan > 0 else { return nil }
        let designs = credits / design
        let plans = credits / plan
        guard designs > 0 || plans > 0 else { return nil }
        if AppLanguage.isRussian {
            let designWord = ShoppingText.plural(designs, "дизайн", "дизайна", "дизайнов")
            let planWord = ShoppingText.plural(plans, "план", "плана", "планов")
            return "Хватит на \(designs) \(designWord) по фото или \(plans) \(planWord) по фото"
        }
        return String(format: "Хватит на %lld дизайнов по фото или %lld планов по фото".tr, designs, plans)
    }

    /// «Баланс: 21 кредит. Пополнить» — русские формы по числу; на других языках — ключ каталога.
    private var accessibilityText: String {
        guard let credits else { return "Баланс загружается…".tr }
        if AppLanguage.isRussian { return "Баланс: " + CreditsText.count(credits) + ". Пополнить" }
        return String(format: "Баланс: %lld кредитов. Пополнить".tr, credits)
    }
}

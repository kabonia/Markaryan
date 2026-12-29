import SwiftUI

// MARK: - «Пригласить»: нажали «Мастер» — и уже настроено, что он видит
//
// Четыре плитки, под ними — три коротких ответа (видит ли деньги — всегда вторым), срок и одна кнопка. Семья входит по коду и видит
// всё; мастеру, подрядчику и дизайнеру уходит ссылка: что в ней есть, решает сервер, и денег мастера и дизайнера там не бывает.

struct InviteScreen: View {
    /// Кого выбрать сразу: ставит тот, кто открывает.
    static var wish: ObjectAccess?
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var access = ObjectAccessCenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var way = ObjectAccess.family
    @State private var master: UUID?
    @State private var term: AccessTerm.Choice?
    @State private var family = false
    @State private var adding = false
    @State private var busy = false
    @State private var problem: String?
    @State private var note: String?
    @State private var share: SharedText?

    private struct SharedText: Identifiable { let id = UUID(); let items: [Any] }

    var body: some View {
        page
            .maketHeader {
                MaketTopBar(title: "Пригласить".tr, subtitle: store.projectDisplayName, back: { dismiss() }) {
                    Button { open(.whoSees) } label: { Label("Кто видит объект", systemImage: "eye") }
                    Button { open(.joinByCode) } label: { Label("Открыть по коду", systemImage: "key") }
                }
            }
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .hidesFloatingTabBar()
            .helperScreen("Пригласить")
            .sheet(isPresented: $family) { if let object = store.activeProjectID { ObjectInviteSheet(object: object) } }
            .sheet(item: $share) { ActivityShareSheet(items: $0.items) }
            .addsMaster($adding) { member in master = member.id }
            .onAppear { if let wish = Self.wish { Self.wish = nil; way = wish } }
            .onAppear { CrewInbox.shared.start(store); if master == nil { master = store.masters.first?.id } }
            .onChange(of: way) { _, _ in problem = nil; note = nil; term = nil }
    }

    @ViewBuilder private var page: some View {
        if store.inObject {
            scroll.maketPinned { bar }
        } else {
            ScrollView {
                MaketEmptyState(clip: "apartment", title: "Сначала назовите объект", text: "Приглашают в объект: в нём комнаты, смета и работы.",
                                button: "Новый объект", icon: "plus") { open(.newObject) }
                    .padding(20)
            }
        }
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketIconTiles { ForEach(ObjectAccess.allCases) { tile($0) } }
                facts
                if way == .master { people }
                if way != .family { terms }
                if let note { Label(note, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success).fixedSize(horizontal: false, vertical: true) }
                if let object = store.activeProjectID { MaketActionGroup { WhoSeesRow(object: object) { open(.whoSees) } } }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
    }

    private func tile(_ item: ObjectAccess) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { way = item } } label: {
            MaketIconTile(symbol: symbol(item), title: item.title)
                .overlay { if way == item { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.fill, lineWidth: 3) } }
        }
        .accessibilityAddTraits(way == item ? .isSelected : [])
    }

    private func symbol(_ way: ObjectAccess) -> String {
        switch way {
        case .family: return "heart"
        case .contractor: return "building.2"
        case .master: return "hammer"
        case .designer: return "paintpalette"
        }
    }

    // MARK: Что увидит

    private var facts: some View {
        VStack(spacing: 0) {
            ForEach(Array(way.facts.enumerated()), id: \.offset) { index, fact in
                if index > 0 { MWDivider() }
                HStack(spacing: 12) {
                    Image(systemName: fact.yes ? "checkmark" : fact.answer == "только свои платежи" ? "minus" : "eye.slash").font(.headline).foregroundStyle(fact.yes ? Theme.success : Theme.muted)
                        .frame(width: 26).accessibilityHidden(true)
                    Text(fact.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(fact.answer.tr).font(.body).foregroundStyle(fact.yes ? Theme.ink : Theme.muted).multilineTextAlignment(.trailing)
                }
                .padding(.vertical, 13)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 16).softCard()
        .contentTransition(.opacity)
    }

    // MARK: Кому и на сколько

    @ViewBuilder private var people: some View {
        if store.masters.isEmpty {
            MaketButton(title: "Добавить мастера", icon: "person.badge.plus", primary: false, fill: true) { adding = true }
        } else {
            FlowLayout(spacing: 8) {
                ForEach(store.masters) { member in chip(member.name, on: master == member.id) { master = member.id } }
                chip("Другой…".tr, on: false) { adding = true }
            }
        }
    }

    /// Сводка живёт месяц и сама; ссылка мастеру — сколько скажут.
    private var choices: [AccessTerm.Choice] { AccessTerm.choices().filter { way == .master || $0.until != nil } }
    private var picked: AccessTerm.Choice? { term ?? choices.last }

    private var terms: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Доступ").font(.headline).foregroundStyle(Theme.ink)
            FlowLayout(spacing: 8) { ForEach(choices) { item in chip(item.title, on: picked == item) { term = item } } }
            if let until = picked?.until { Text(verbatim: AccessTerm.line(until)).captionStyle() }
        }
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { action() } } label: {
            Text(verbatim: title).font(.subheadline.weight(.semibold)).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Одна кнопка

    @ViewBuilder private var bar: some View {
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
        }
        PrimaryButton(title: title, icon: way == .family ? "key.fill" : "paperplane.fill") { send() }
            .disabled(busy || way == .master && who == nil)
        if way == .master, who == nil { MaketDisabledReason("Сначала добавьте мастера: ссылка — на его работы") }
    }

    private var who: ObjectTeamMember? { store.masters.first { $0.id == master } }

    private var title: String {
        if busy { return "Готовим ссылку…" }
        return way == .family ? "Дать код" : "Отправить ссылку"
    }

    private func send() {
        guard way != .family else { family = true; return }
        guard !busy, let object = store.activeProjectID else { return }
        busy = true
        problem = nil
        note = nil
        let until = picked?.until
        Task {
            defer { busy = false }
            do {
                if way == .master, let who { try await sendMaster(who, until: until, object: object) } else { try await sendPage(until: until) }
                Haptics.success()
            } catch {
                problem = (error as? CrewInbox.Problem)?.text ?? error.localizedDescription
                Haptics.warning()
            }
        }
    }

    /// Ссылка мастеру, а на ней — день: сервер закроет её сам, прежний — закроет этот iPhone.
    private func sendMaster(_ who: ObjectTeamMember, until: Date?, object: UUID) async throws {
        let link = try await CrewInbox.shared.create(for: who)
        func listed() -> OpenLink? { access.list(object)?.links.first { $0.url?.hasSuffix(link.key) == true } }
        if until != nil || listed()?.until != nil {
            await access.load(object, store: store)
            // Список уже читали, когда ссылки ещё не было: её увидит только следующий.
            if listed() == nil, access.trouble[object] == nil { await access.load(object, store: store) }
            guard let open = listed() else { throw ClaudeError.api("Срок не поставился, и ссылку мы не отправили. Попробуйте ещё раз или выберите «Без срока».".tr) }
            let result = try await access.limit(open, until: until, in: object)
            if result == .phone, until != nil { note = "Сервер пока не закрывает сам: в этот день доступ закроет ваш iPhone, когда откроете приложение.".tr }
        }
        share = SharedText(items: [link.invitation(object: store.projectDisplayName)])
    }

    private func sendPage(until: Date?) async throws {
        let designer = way == .designer
        let url = try await ObjectPageLink.create(title: store.projectDisplayName, text: ObjectKit.text(store: store, audience: designer ? .designer : .contractor),
                                                  images: try await ObjectKit.pictures(store: store), to: designer ? OpenLink.designer : OpenLink.contractor, until: until)
        share = SharedText(items: [url])
    }
}

// MARK: - Срок в строке человека и ссылки

/// «Без срока» · «Закроется сам: 2 января» — и меню, где его меняют одним касанием.
struct AccessTermMenu: View {
    let until: Date?
    var phoneOnly = false
    /// Дольше этого дня ссылка не живёт.
    var latest: Date?
    let set: (Date?) -> Void
    @State private var picking = false
    @State private var day = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if until != nil { Text(verbatim: AccessTerm.line(until)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink) }
            if phoneOnly { Text("Закроет этот iPhone, когда откроете приложение").font(.footnote).foregroundStyle(Theme.muted) }
            Menu {
                ForEach(AccessTerm.choices(latest: latest)) { choice in Button(choice.title) { set(choice.until) } }
                Button("Другой день…") { day = until ?? Date(); picking = true }
            } label: {
                Text(until == nil ? "Открыть на время" : "Продлить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $picking) {
            NavigationStack {
                DatePicker("До какого дня", selection: $day, in: Date()...max(Date(), min(latest ?? .distantFuture, Date().addingTimeInterval(360 * 86_400))), displayedComponents: .date)
                    .datePickerStyle(.graphical).padding(20)
                    .maketPinned { PrimaryButton(title: "Готово", icon: "checkmark") { picking = false; set(AccessTerm.end(of: day)) } }
                    .windowBar("Отмена") { picking = false }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

// MARK: - «Кто что делал»

/// По дням: кто заходил, что открывал и что поменял; правку возвращают тут же.
struct AccessFeedView: View {
    let object: UUID
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var log = SharedChangesLog.shared
    @ObservedObject private var access = ObjectAccessCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        let days = AccessFeed.days(AccessFeedView.items(object, store: store))
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let problem = problem ?? access.stuck[object].map({ Phrases.line(["Правки не уходят".tr, $0]) }) { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true) }
                if days.isEmpty { MaketEmptyState(symbol: "clock", title: "Пока тихо", text: "Когда близкие или мастера откроют объект и что‑то поменяют, это появится здесь.") }
                ForEach(days) { day in
                    SectionHeader(title(day.day)).padding(.top, 4)
                    MaketActionGroup { ForEach(day.items) { row($0, last: $0.id == day.items.last?.id) } }
                }
                if !days.isEmpty { Text("Вернуть можно то, что после этого никто не менял. Лента хранится месяц на этом iPhone.").captionStyle() }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .maketHeader { MaketTopBar(title: "Кто что делал".tr, subtitle: store.objectName(object) ?? "", back: { dismiss() }) { EmptyView() } }
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Кто что делал")
        .refreshable { await ObjectSync.refresh(store, object: object, force: true); await access.load(object, store: store) }
        .task { await ObjectSync.refresh(store, object: object) }
    }

    /// Правки и входы — из общего объекта, а сданное и присланное мастерами — из «Работ».
    @MainActor static func items(_ object: UUID, store: AppStore) -> [AccessFeed.Item] {
        var out = AccessFeed.items(changes: SharedChangesLog.shared.byObject[object] ?? [], list: ObjectAccessCenter.shared.list(object))
        guard let book = object == store.activeProjectID ? store.objectWorks : store.workspaceSnapshot(object)?.works else { return out }
        let edge = Date().addingTimeInterval(-SharedChangesLog.days * 86_400)
        for item in book.handovers where item.at > edge {
            let title = book.schedule.first { $0.id == item.id }?.titleWithPlace ?? store.projectTasks.first { $0.id == item.id }?.title ?? ""
            out.append(.init(id: "handed-" + item.id.uuidString, kind: .visit, who: item.worker.isEmpty ? "Мастер".tr : item.worker, what: title.isEmpty ? "Сдал работу".tr : String(format: "Сдал работу: %@".tr, title), at: item.at))
        }
        for report in book.reports where report.crew != nil && report.createdAt > edge {
            out.append(.init(id: "report-" + report.id.uuidString, kind: .visit, who: report.author, what: report.summary.isEmpty ? "Прислал отчёт".tr : String(format: "Прислал отчёт: %@".tr, report.summary), at: report.createdAt))
        }
        return out.sorted { $0.at > $1.at }
    }

    private func title(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Сегодня".tr }
        if Calendar.current.isDateInYesterday(day) { return "Вчера".tr }
        return day.formatted(.dateTime.day().month(.wide))
    }

    private func row(_ item: AccessFeed.Item, last: Bool) -> some View {
        HStack(spacing: 12) {
            MWAvatar(name: item.who, size: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.who).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: item.what).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                Text(verbatim: item.at.formatted(date: .omitted, time: .shortened)).font(.footnote).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if case .change(let id) = item.kind, item.canUndo {
                Button { undo(id) } label: { Text("Вернуть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "Вернуть, как было".tr + ": " + item.what))
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    private func undo(_ id: UUID) {
        problem = nil
        if log.revert(id, object: object, store: store) { Haptics.success() } else {
            Haptics.warning()
            problem = "Эту запись уже меняли после — вернуть прежнее нельзя.".tr
        }
    }
}

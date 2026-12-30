import SwiftUI
import UIKit

// MARK: - «Отправить файлы»: одно окно на всё приложение
// Кому → что уйдёт → одна жёлтая кнопка. От «Кому» зависит всё: какие файлы отмечены, какие листы чертежей уйдут и есть ли
// в них деньги (мастерам — никогда). Правила и слова — Core/SendKit, сборка — SendMaker, файлы для программ — SendPrograms.

struct ExportSendSheet: View {
    /// Прежнее имя формата — для экранов, которые ещё открывают окно по‑старому.
    typealias Format = SendFormat

    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var network = AppNetwork.shared
    @StateObject private var shelf = SendShelf()

    /// Комната, из которой открыли; nil — весь объект.
    let planID: UUID?
    /// Откуда открыли: из планов ждут чертежи, из сметы — смету.
    let place: SendPlace
    /// Сразу «Для программ (CAD)».
    let cad: Bool
    /// Человек из «Команды», которому отправляют: он выбран сразу.
    private let member: UUID?
    /// Окном каркаса (AppWindow) — стек уже есть; листом по‑старому — свой.
    private let embedded: Bool

    @State private var scope: SendScope
    @State private var recipient: SendRecipient?
    @State private var person: SendPerson?
    @State private var picked: Set<SendFormat> = []
    @State private var links: Set<SendLink> = []
    /// Галочки трогали руками: набор по умолчанию больше не подставляем.
    @State private var touched = false
    @State private var moreRecipients = false
    @State private var moreFormats = false
    @State private var programsOpen: Bool
    @State private var progress: SendProgress?
    @State private var failed: [Failure] = []
    @State private var task: Task<Void, Never>?
    @State private var started = false
    /// Смета по документам, привязанная к объекту (последняя с готовым результатом): читается с диска один раз.
    @State private var docEstimate: DocEstimateResult?

    /// Что не собралось: шаг и причина словами.
    private struct Failure: Identifiable {
        let step: SendStep
        let text: String
        var id: SendStep { step }
    }

    init(planID: UUID?, place: SendPlace = .object, recipient: SendRecipient? = nil, member: UUID? = nil, cad: Bool = false, embedded: Bool = false) {
        self.planID = planID
        self.place = place
        self.cad = cad
        self.member = member
        self.embedded = embedded
        _scope = State(initialValue: planID.map(SendScope.room) ?? .all)
        _recipient = State(initialValue: recipient ?? SendKit.recipient(from: place))
        var opened = cad
        if case .document(let format) = place, SendFormat.programs.contains(format) { opened = true }
        _programsOpen = State(initialValue: opened)
    }

    /// Прежний вход: какие файлы отметить. Один — ради него и открыли, несколько — обычный набор.
    init(planID: UUID?, formats: Set<SendFormat>, embedded: Bool = false) {
        let one = formats.count == 1 ? formats.first : nil
        self.init(planID: planID, place: one.map(SendPlace.document) ?? .object, embedded: embedded)
    }

    // MARK: Что выбрано

    private var plan: FloorPlan? { planID.flatMap { id in store.floorPlans.first { $0.id == id } } }
    private var plans: [FloorPlan] { store.floorPlans.filter { scope.includes(room: $0.id, level: $0.level ?? 0) } }
    private var part: Bool { scope != .all }
    private var scopes: [SendScope] { SendScope.options(levels: store.floorPlans.map { $0.level ?? 0 }, room: plan?.id) }

    /// Имя выбранного — в файлы и ссылки.
    private var name: String {
        switch scope {
        case .room: return plan?.name.tr ?? store.projectDisplayName
        case .level: return store.projectDisplayName + " · " + scope.title(store.objectKind, room: "")
        case .all: return store.projectDisplayName
        }
    }

    private var pictures: [URL] { shelf.pictures(rooms: part ? Set(plans.map(\.id)) : nil) }

    private var context: SendContext {
        let rooms = plans
        let ids = Set(rooms.map(\.id))
        var context = SendContext(rooms: rooms.count)
        context.hiddenPhotos = store.projectPhotos.filter { photo in photo.hidden == true && (!part || photo.roomID.map(ids.contains) ?? false) }.count
        context.docEstimate = docEstimate != nil
        context.budgetLines = store.budgetItems.filter { $0.included && $0.planned > 0 }.count
        context.renders = pictures.count
        context.walks = shelf.walks
        context.online = network.online
        context.part = part
        context.plumbing = SendKit.plumbing(rooms)
        return context
    }

    private var people: [SendPerson] {
        Self.people(store)
    }

    /// Все, кому на этом объекте можно отправить поимённо.
    static func people(_ store: AppStore) -> [SendPerson] {
        let team = store.projectTeam.filter { !["store", "supplier"].contains($0.role) }.map(entry)
        return SendPerson.list(team: team, assignees: store.projectTasks.map(\.assignee))
    }

    private static func entry(_ member: ObjectTeamMember) -> SendPerson.Member {
        let trades = member.contactID.flatMap { ContactsBook.shared.contact($0) }?.trades ?? []
        return SendPerson.Member(name: member.name, role: member.role, trades: trades, note: member.note)
    }

    private var kit: KitAudience { person?.kit ?? recipient?.kit ?? .master }

    // MARK: Экран

    var body: some View {
        SheetStack(on: !embedded) {
            let context = context
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if !scopes.isEmpty { scopeRow }
                    if cad { programs(context) }
                    whom(context)
                    if let recipient {
                        what(recipient, context)
                        byLink(recipient, context)
                    }
                    if !cad { programs(context) }
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
                .readableWidth()
                .disabled(progress != nil)
            }
            .scrollIndicators(.hidden)
            .screenBackground()
            .maketPinned { bottom(context) }
            .toolbar(.hidden, for: .navigationBar)
            .helperScreen("Отправить файлы")
            .onChange(of: context) { _, now in follow(now) }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .holdsScreen(progress != nil)
        .onAppear(perform: begin)
        .onReceive(StudioReel.bus) { word in
            if word == "send-master" { choose(.master, nil) }
            if word == "send-all" { scope = .all }
        }
        .task { await shelf.load(store) }
        .task(id: scope) { await shelf.look(plans) }
        .onDisappear { task?.cancel() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            WindowHeader(title: "Отправить файлы")
            Text(store.projectDisplayName).captionStyle().lineLimit(1)
        }
    }

    /// «Кухня · Вся квартира · 1 этаж» — есть из чего выбирать.
    @ViewBuilder private var scopeRow: some View {
        let kind = store.objectKind, room = plan?.name.tr ?? ""
        if scopes.count <= 3 && !typeSize.isBig {
            MaketSegments(selection: $scope, items: scopes.map { ($0, $0.title(kind, room: room), nil) }, fill: true)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(scopes, id: \.self) { item in
                        GlassChip(item.title(kind, room: room), selected: item == scope) { scope = item }
                    }
                }
            }
        }
    }

    // MARK: Кому

    private func whom(_ context: SendContext) -> some View {
        let people = people
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Кому отправить?")
            if !people.isEmpty { faces(people) }
            LazyVGrid(columns: recipientColumns, spacing: 8) {
                ForEach(shownRecipients) { item in recipientTile(item) }
                if !moreRecipients { moreTile }
            }
            if let recipient { about(recipient, context) }
        }
    }

    private var recipientColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isBig ? 1 : 3)
    }

    /// Выбранный из «Ещё» остаётся на виду.
    private var shownRecipients: [SendRecipient] {
        if moreRecipients { return SendRecipient.main + SendRecipient.more }
        guard person == nil, let recipient, SendRecipient.more.contains(recipient) else { return SendRecipient.main }
        return SendRecipient.main + [recipient]
    }

    private func faces(_ people: [SendPerson]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(people) { item in face(item) }
            }
        }
    }

    private func face(_ item: SendPerson) -> some View {
        let on = person == item
        return Button { choose(item.recipient, item) } label: {
            HStack(spacing: 10) {
                MWAvatar(name: item.name, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(item.recipient.name.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            .padding(.leading, 8).padding(.trailing, 14)
            .frame(minHeight: 64)
            .modifier(SendTilePlate(on: on))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func recipientTile(_ item: SendRecipient) -> some View {
        let on = person == nil && recipient == item
        return Button { choose(item, nil) } label: { tileFace(item.symbol, item.name, on: on).reelSpot("кому " + item.name) }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var moreTile: some View {
        Button { Haptics.tap(); withAnimation(.snappy) { moreRecipients = true } } label: { tileFace("ellipsis", "Ещё", on: false) }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .accessibilityHint(Text("Показать остальных получателей"))
    }

    private func tileFace(_ symbol: String, _ title: String, on: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(Theme.accent).frame(height: 26).accessibilityHidden(true)
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(title.tr.wordLines).minimumScaleFactor(0.8).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 6).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 82, maxHeight: .infinity)
        .modifier(SendTilePlate(on: on))
        .contentShape(Rectangle())
    }

    /// Что этот человек увидит про деньги; близкому — ещё и «Пригласить в объект».
    @ViewBuilder private func about(_ recipient: SendRecipient, _ context: SendContext) -> some View {
        Label(recipient.moneyNote(context).tr, systemImage: recipient.money == .all ? "eye" : "lock.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
        if picked.contains(.drawings), let warning = SendKit.sheets(for: recipient, from: place).warning {
            MaketDisabledReason(warning, symbol: "exclamationmark.triangle")
        }
        if recipient.invites {
            MaketActionGroup {
                MaketActionRow(symbol: "person.badge.plus", title: "Пригласить в объект", detail: "увидит план, дизайн, работы и деньги", clip: "team") { open(.invite) }
            }
        }
    }

    // MARK: Что уйдёт

    /// Готовое — первым; чего ещё нет — отдельно и с причиной, чтобы не мешало выбирать.
    private func what(_ recipient: SendRecipient, _ context: SendContext) -> some View {
        let all = SendFormat.everyday(context, for: recipient, from: place)
        let ready = all.filter { SendKit.problem($0, for: recipient, in: context) == nil }
        let later = all.filter { SendKit.problem($0, for: recipient, in: context) != nil }
        let shown = ready + (moreFormats || ready.isEmpty ? later : [])
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Что уйдёт")
            MaketActionGroup {
                ForEach(shown) { format in
                    SendCheckRow(symbol: format.symbol, title: format.title, note: format.note(context), reason: SendKit.problem(format, for: recipient, in: context),
                                 badge: format.badge, on: picked.contains(format), separator: format != shown.last) { toggle(format) }
                }
            }
            if !later.isEmpty && !ready.isEmpty {
                Button { withAnimation(.snappy) { moreFormats.toggle() } } label: {
                    Text(moreFormats ? "Скрыть то, чего ещё нет".tr : String(format: "Чего ещё нет: %lld".tr, later.count))
                }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
            if context.rooms > 0 { openDrawings }
        }
    }

    /// Листы — переходом внутри этого же окна: посмотрел и вернулся к отправке.
    private var openDrawings: some View {
        let target: AppPlace
        if case .room(let id) = scope { target = .drawingsRoom(id) } else { target = .drawings }
        return MaketActionGroup {
            NavigationLink { PlaceView(target) } label: {
                MaketActionRowLabel(symbol: "doc.on.doc", title: "Открыть чертежи", detail: "посмотреть листы и распечатать", clip: "draw")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func byLink(_ recipient: SendRecipient, _ context: SendContext) -> some View {
        let offered = SendLink.offered(to: recipient)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Ссылкой вместо файлов")
            MaketActionGroup {
                ForEach(offered) { link in
                    SendCheckRow(symbol: link.symbol, title: link.title, note: link.note(for: recipient, in: context), reason: link.problem(in: context),
                                 on: links.contains(link), separator: link != offered.last) {
                        touched = true
                        links.formSymmetricDifference([link])
                    }
                }
            }
            Text("Закрыть ссылку раньше можно в «Кто видит объект».").captionStyle()
        }
    }

    // MARK: Для программ

    private func programs(_ context: SendContext) -> some View {
        SendProgramsSection(open: $programsOpen, picked: $picked, plans: plans, name: name, context: context,
                            scope: programScope, object: store.activeProjectID) { touched = true }
    }

    private var programScope: CADScope {
        if case .room(let id) = scope { return .room(id) }
        return .object(store.activeProjectID)
    }

    // MARK: Низ: что уйдёт и кнопка

    @ViewBuilder private func bottom(_ context: SendContext) -> some View {
        if let progress {
            building(progress)
        } else {
            if !failed.isEmpty { failures }
            if let recipient, let text = SendKit.summary(picked, links: links, for: recipient, from: place, in: context) {
                Text(text).font(.headline).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            PrimaryButton(title: recipient?.button ?? "Отправить", icon: recipient == .me ? "arrow.down.doc" : "paperplane.fill") { send(picked, links) }
                .maketDisabled(reason, dims: false)
        }
    }

    private var reason: String? {
        if recipient == nil { return "Выберите, кому отправить" }
        return picked.isEmpty && links.isEmpty ? "Выберите, что отправить" : nil
    }

    private func building(_ progress: SendProgress) -> some View {
        VStack(spacing: 10) {
            Text(progress.title ?? "").font(.headline).foregroundStyle(Theme.ink).monospacedDigit()
            MaketRuler(progress: progress.fraction)
            MaketButton(title: "Остановить", icon: "stop.fill", primary: false, fill: true) { task?.cancel() }
        }
        .accessibilityElement(children: .contain)
    }

    private var failures: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(failed) { item in
                Text(item.step.title.tr + ": " + item.text).font(.subheadline).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Повторить") { retry() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Действия

    /// Смета по документам этого объекта; её же показывают «Документы».
    static func docEstimate(_ store: AppStore) -> DocEstimateResult? {
        guard let object = store.activeProjectID else { return nil }
        let items = ObjectLinks.shared.items(in: object, kind: .docEstimate).sorted { $0.addedAt > $1.addedAt }
        return items.lazy.compactMap { DocEstimateCenter.shared.chosenResult($0.itemID) }.first
    }

    private func begin() {
        guard !started else { return }
        started = true
        docEstimate = Self.docEstimate(store)
        if let member, let entry = store.projectTeam.first(where: { $0.id == member }).map(Self.entry) {
            let one = SendPerson.list(team: [entry], assignees: store.projectTasks.map(\.assignee)).first
            // Тот же человек в списке — чтобы он был отмечен; магазин в списке не стоит, но отправить ему можно.
            if let found = people.first(where: { $0.id == one?.id }) ?? one { set(found.recipient, found) }
        } else if let recipient {
            set(recipient, nil)
        }
    }

    private func choose(_ next: SendRecipient, _ who: SendPerson?) {
        Haptics.selection()
        withAnimation(.snappy) { set(next, who) }
    }

    private func set(_ next: SendRecipient, _ who: SendPerson?) {
        let context = context
        // Файлы для программ отметили раньше, чем выбрали человека, — за ними и пришли.
        if recipient == nil && touched && !picked.isEmpty {
            picked = picked.filter { SendKit.problem($0, for: next, in: context) == nil }
        } else {
            picked = SendKit.picks(picked, from: touched ? recipient : nil, to: next, place: place, in: context)
        }
        let offered = Set(SendLink.offered(to: next))
        links = touched ? links.intersection(offered) : SendKit.links(for: next, from: place, in: context)
        recipient = next
        person = who
        failed = []
        if !picked.isDisjoint(with: SendFormat.programs) { programsOpen = true }
    }

    /// Поменяли комнату, нашлись рендеры, пропала связь: набор — заново, а если его правили руками — без того, чего нет.
    private func follow(_ context: SendContext) {
        guard let recipient, progress == nil else { return }
        if touched {
            picked = picked.filter { SendKit.problem($0, for: recipient, in: context) == nil }
            links = links.filter { $0.problem(in: context) == nil }
        } else {
            picked = SendKit.defaults(for: recipient, from: place, in: context)
            links = SendKit.links(for: recipient, from: place, in: context)
        }
    }

    private func toggle(_ format: SendFormat) {
        touched = true
        picked.formSymmetricDifference([format])
    }

    private func retry() {
        var formats: Set<SendFormat> = [], again: Set<SendLink> = []
        for item in failed {
            switch item.step {
            case .file(let format): formats.insert(format)
            case .link(let link): again.insert(link)
            }
        }
        send(formats, again)
    }

    private func send(_ formats: Set<SendFormat>, _ wanted: Set<SendLink>) {
        guard let recipient, progress == nil, !(formats.isEmpty && wanted.isEmpty) else { return }
        failed = []
        progress = SendProgress(formats, links: wanted)
        let context = context, who = person?.name ?? "", place = place
        let maker = SendMaker(store: store, plans: plans, name: name, part: part, place: place, recipient: recipient, kit: kit, docEstimate: docEstimate, pictures: pictures)
        task = Task {
            defer { progress = nil }
            do {
                let result = try await SendRunner.run(formats, links: wanted, onStep: { step in progress = step },
                                                      make: { format in try await maker.files(format) }, link: { link in try await maker.link(link) })
                try Task.checkCancellation()
                failed = result.failed.map { Failure(step: $0.step, text: $0.error.localizedDescription) }
                let lost = Set(failed.map(\.step))
                let sent = formats.filter { !lost.contains(.file($0)) }
                var items = result.files.map(\.share)
                if let text = SendKit.message(sent, links: result.links, for: recipient, from: place, name: who, object: store.projectDisplayName, in: context), !(items.isEmpty && result.links.isEmpty) {
                    items.insert(text, at: 0)
                }
                guard !items.isEmpty else { return Haptics.warning() }
                Haptics.success()
                ContactActions.share(items)
            } catch {
                // Остановили или закрыли окно: ничего не ушло.
            }
        }
    }
}

/// Строка с галочкой: значок, название, что внутри. Недоступная — с причиной вместо пояснения.
struct SendCheckRow: View {
    let symbol: String
    /// Русские ключи.
    let title: String
    let note: String
    var reason: String? = nil
    /// Формат: «PDF».
    var badge = ""
    let on: Bool
    var separator = true
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.headline.weight(.semibold)).foregroundStyle(reason == nil ? Theme.ink : Theme.muted)
                    .frame(width: 44, height: 44)
                    .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(reason == nil ? Theme.ink : Theme.muted)
                    Text((reason ?? note).tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if reason == nil { MaketCheckMark(on: on) }
            }
            .padding(.vertical, 10)
            .frame(minHeight: 64)
            .overlay(alignment: .bottom) { if separator { Rectangle().fill(Theme.hairline).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(reason != nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Плитка получателя: тёмная плашка, выбранный — в жёлтой рамке, как открытый объект.
private struct SendTilePlate: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content.background(Theme.panel, in: shape).overlay { if on { shape.strokeBorder(Theme.fill, lineWidth: 2.5) } }
    }
}

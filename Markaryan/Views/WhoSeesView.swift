import SwiftUI
import UIKit

// MARK: - «Кто видит объект»: кто и что видит, и кнопка «Закрыть доступ» у каждого
//
// Сверху — ответ одной строкой: «Вы и ещё 2». Ниже люди, вошедшие по коду (видят и меняют всё, деньги тоже), и ссылки
// (только показывают): для кого, до какого дня, открывали ли. Хозяин закрывает любого и всех, участник видит тот же список
// и может выйти. «Закрыто» пишем, только когда подтвердил сервер. Правила и слова — Core/ObjectPeople.swift, сеть и
// очередь — `ObjectAccessCenter` (Core/ObjectSync.swift).

struct WhoSeesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var access = ObjectAccessCenter.shared
    @ObservedObject private var network = MaketNetwork.shared

    private let object: UUID?
    private let back: (() -> Void)?
    private let invite: (() -> Void)?

    /// О чём спрашиваем, прежде чем закрыть.
    private enum Question {
        case person(ObjectPerson), link(OpenLink)
        case everyone, code, leave, deleteCopy
    }

    @State private var question = Question.everyone
    @State private var asks = false
    @State private var inviting = false
    /// Окно «Что видно по коду».
    @State private var listing = false
    @State private var naming = false
    @State private var name = ""
    /// Что сделано только что: «Доступ закрыт: Анна».
    @State private var news: String?
    @State private var problem: String?
    @State private var changingCode = false

    /// `object` — чей список (nil — открытый объект); `back` — «Назад» (nil — закрыть экран); `invite` — открыть общее
    /// «Пригласить» (nil — своё окно с кодом).
    init(object: UUID? = nil, back: (() -> Void)? = nil, invite: (() -> Void)? = nil) {
        self.object = object
        self.back = back
        self.invite = invite
    }

    private var id: UUID { object ?? store.activeProjectID ?? AppStore.looseWorkID }
    private var objectName: String { store.objectName(id) ?? "Без объекта".tr }
    private var code: String? { access.code(id) }
    private var isOwner: Bool { access.owns(id) ?? true }

    var body: some View {
        screen
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .hidesFloatingTabBar()
            .helperScreen("Кто видит объект")
            .task(id: id) { await access.load(id, store: store) }
            .onDisappear { access.refused[id] = nil }
            .onChange(of: network.online) { _, online in if online { reload() } }
            .onChange(of: phase) { _, now in if now == .active { reload() } }
            .sheet(isPresented: $inviting) { ObjectInviteSheet(object: id) }
            .sheet(isPresented: $listing) { SharedObjectSheet(mine: isOwner) }
            .alert("Как вас подписать?", isPresented: $naming) { nameFields } message: {
                Text("Так вас видят остальные участники объекта. Можно оставить пустым.")
            }
            .confirmationDialog(questionTitle, isPresented: $asks, titleVisibility: .visible) { questionButtons } message: { Text(questionText) }
    }

    /// Кнопка «Пригласить» закреплена внизу; на пустом экране она стоит в самой карточке, участнику её не показываем. Пока
    /// список не загрузился, главная кнопка — «Повторить».
    @ViewBuilder private var screen: some View {
        if canInvite, known != nil, !isEmpty, access.lost(id) == nil {
            scroll.maketPinned { PrimaryButton(title: "Пригласить", icon: "person.badge.plus") { startInviting() } }
        } else {
            scroll
        }
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                messages
                content
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .maketHeader {
            header
        }
        .refreshable { await access.load(id, store: store) }
    }

    // MARK: Шапка и сообщения

    private var header: some View {
        MaketTopBar(title: "Кто видит объект".tr, subtitle: objectName, back: { goBack() }) {
            Button { reload() } label: { Label("Обновить список", systemImage: "arrow.clockwise") }
            if code != nil {
                if isOwner { Button { inviting = true } label: { Label("Показать код", systemImage: "key") } }
                if access.list(id)?.detailed != false {
                    Button { startNaming() } label: { Label("Изменить имя", systemImage: "pencil") }
                }
            }
        }
    }

    @ViewBuilder private var messages: some View {
        if let lost = access.lost(id) {
            WhoSeesLostCard(lost: lost, text: lost.text(object: objectName), again: { startInviting() }, keep: { access.keepCopy(id) },
                            delete: { ask(.deleteCopy) })
        }
        if let news { WhoSeesNote(text: news, symbol: "checkmark.circle.fill", tint: Theme.success) }
        if let text = problem ?? access.refused[id] {
            WhoSeesNote(text: text, symbol: "exclamationmark.triangle.fill", tint: Theme.danger)
        }
        if code != nil, let text = access.stuck[id] {
            WhoSeesNote(text: Phrases.line(["Правки не уходят".tr, text]), symbol: "exclamationmark.icloud.fill", tint: Theme.warning,
                        actionTitle: "Повторить", action: { Task { await ObjectSync.refresh(store, object: id, force: true) } })
        }
        if access.trouble[id] != nil, let list = known {
            let stale = network.online ? "Список не обновился. Показан прежний: %@." : "Нет связи. Показан прежний список: %@."
            WhoSeesNote(text: String(format: stale.tr, ObjectPeople.when(list.at)), symbol: "wifi.slash",
                        tint: Theme.warning, actionTitle: "Повторить", action: { reload() })
        }
    }

    // MARK: Содержимое

    /// Список, который можно показать. Объект без кода, а ссылки ещё не прочитаны — «видите только вы» говорить рано.
    private var known: AccessSnapshot? {
        guard let list = access.list(id), code != nil || list.linksKnown != nil else { return nil }
        return list
    }

    @ViewBuilder private var content: some View {
        if let list = known {
            if isEmpty { empty(list) } else { full(list) }
        } else if let text = access.trouble[id] {
            failed(text)
        } else {
            HStack(spacing: 12) {
                ProgressView()
                Text("Проверяем, кто видит объект…").font(.headline).foregroundStyle(Theme.ink)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
        }
    }

    private var isEmpty: Bool {
        guard let list = known else { return false }
        return code == nil && list.links.isEmpty
    }

    private var canInvite: Bool { isOwner && id != AppStore.looseWorkID }

    /// Видите только вы.
    @ViewBuilder private func empty(_ list: AccessSnapshot) -> some View {
        if access.lost(id) == nil {
            if canInvite {
                MaketEmptyState(clip: "team", title: "Объект видите только вы",
                                text: "Пригласите близкого по коду: он увидит и сможет менять всё. Мастеру хватит ссылки — он увидит только свои работы.",
                                button: "Пригласить", icon: "person.badge.plus") { startInviting() }
            } else {
                MaketEmptyState(clip: "team", title: "Объект видите только вы",
                                text: "Здесь работы без объекта, поделиться ими нельзя. Выберите или создайте объект — и пригласите близких в него.")
            }
        }
        closedToday
        notes(list)
    }

    /// Список не загрузился ни разу: говорим только то, что знаем.
    private func failed(_ text: String) -> some View {
        MaketEmptyState(symbol: "wifi.slash", title: "Список не загрузился",
                        text: code == nil ? "По коду объект никто не открывал. Ссылки проверим, когда появится связь."
                            : "Объект открыт по коду. Кто его видит, покажем, когда появится связь.",
                        button: "Повторить", icon: "arrow.clockwise") { reload() }
            .accessibilityHint(Text(text))
    }

    @ViewBuilder private func full(_ list: AccessSnapshot) -> some View {
        let links = list.links.filter(\.bound)
        let loose = list.links.filter { !$0.bound }
        hero(list, links: links.count)
        feed
        if code != nil {
            if isOwner { meCard(list) }
            people(list)
        }
        if !links.isEmpty {
            SectionHeader("По ссылкам только смотрят").padding(.top, 4)
            linkCard(links)
        }
        if !loose.isEmpty {
            SectionHeader("Ссылки без объекта").padding(.top, 4)
            Text("Их сделала прежняя версия приложения: к какому объекту они относятся, не записано.")
                .font(.subheadline).foregroundStyle(Theme.muted).padding(.horizontal, 2)
            linkCard(loose)
        }
        if knowsEverything(list), loose.isEmpty { nobodyElse }
        closedToday
        notes(list)
        actions(list)
    }

    /// Ответ на вопрос экрана — первой строкой.
    private func hero(_ list: AccessSnapshot, links: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Объект видят").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            Text(ObjectPeople.headline(others: code == nil ? 0 : list.othersCount))
                .maketFont(28, .semibold, relativeTo: .title).tracking(-0.9).foregroundStyle(Theme.ink)
            if links > 0 {
                Text(String(format: "Ссылок открыто: %lld".tr, links)).font(.subheadline).foregroundStyle(Theme.muted)
            } else if list.linksKnown == true {
                Text("Открытых ссылок нет").font(.subheadline).foregroundStyle(Theme.muted)
            }
            if code != nil, let at = ObjectSync.syncedAt(id) {
                Text(String(format: "Обновлено: %@".tr, ObjectPeople.when(at))).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .maketHero()
        .accessibilityElement(children: .combine)
    }

    /// «Кто что делал»: сколько событий сегодня — строкой, лента — за ней.
    @ViewBuilder private var feed: some View {
        let items = AccessFeedView.items(id, store: store)
        if !items.isEmpty {
            let today = items.filter { Calendar.current.isDateInToday($0.at) }.count
            MaketActionGroup {
                NavigationLink { AccessFeedView(object: id) } label: {
                    MaketActionRowLabel(symbol: "clock.arrow.circlepath", title: "Кто что делал",
                                        detail: today > 0 ? String(format: "сегодня: %lld".tr, today) : items[0].who + " · " + ObjectPeople.when(items[0].at))
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    /// Срок доступа: поставить, продлить, снять.
    private func limit(_ work: @escaping () async throws -> ObjectAccessCenter.TermResult, _ until: Date?) {
        forgetNotes()
        Task {
            do {
                switch try await work() {
                case .server(let real): news = AccessTerm.answer(real, asked: until)
                case .phone: news = until == nil ? "Доступ без срока".tr : "Сервер пока не закрывает сам: в этот день доступ закроет ваш iPhone, когда откроете приложение.".tr
                }
                Haptics.success()
            } catch {
                problem = String(format: "Срок не сменился: %@".tr, error.localizedDescription)
                Haptics.warning()
            }
        }
    }

    // MARK: Люди

    /// «Вы — хозяин» и как вас видят другие.
    private func meCard(_ list: AccessSnapshot) -> some View {
        let mine = list.me?.name ?? MemberName.answer ?? ""
        return HStack(alignment: .top, spacing: 12) {
            WhoSeesFace(name: mine)
            VStack(alignment: .leading, spacing: 2) {
                Text("Вы — хозяин").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Видите и меняете всё, закрываете доступ").font(.subheadline).foregroundStyle(Theme.inkSecondary)
                if list.detailed {
                    Text(mine.isEmpty ? "Вы без имени: другие видят «Хозяин»".tr : String(format: "Другие видят имя: %@".tr, mine))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    MaketLink("Изменить имя") { startNaming() }.padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .softCard()
    }

    @ViewBuilder private func people(_ list: AccessSnapshot) -> some View {
        SectionHeader("По коду видят и меняют всё").padding(.top, 4)
        if !list.detailed {
            WhoSeesCountCard(others: list.othersCount, owner: isOwner)
        } else if list.others.isEmpty {
            WhoSeesNobodyCard { inviting = true }
        } else {
            let shown = isOwner ? list.others : list.others.filter(\.owner) + list.people.filter(\.me) + list.others.filter { !$0.owner }
            VStack(spacing: 0) {
                ForEach(shown) { person in
                    if person.id != shown.first?.id { MWDivider() }
                    personRow(person)
                }
            }
            .padding(.horizontal, 14)
            .softCard()
            MaketLink("Что именно видно") { listing = true }.padding(.horizontal, 4)
        }
    }

    private func personRow(_ person: ObjectPerson) -> some View {
        let closing = access.book.waiting(person.id, object: id)
        return WhoSeesPersonRow(person: person, closing: closing, sending: closing.map(isSending) ?? false,
                                close: isOwner && !person.me ? { ask(.person(person)) } : nil,
                                keep: closing.flatMap(keeping),
                                rename: person.me ? { startNaming() } : nil,
                                until: person.until ?? access.localTerm(person.id), phoneOnly: access.localTerm(person.id) != nil,
                                limit: isOwner && !person.me ? { until in limit({ try await access.limit(person, until: until, in: id) }, until) } : nil)
    }

    // MARK: Ссылки

    private func linkCard(_ links: [OpenLink]) -> some View {
        VStack(spacing: 0) {
            ForEach(links) { link in
                if link.id != links.first?.id { MWDivider() }
                linkRow(link)
            }
        }
        .padding(.horizontal, 14)
        .softCard()
    }

    private func linkRow(_ link: OpenLink) -> some View {
        let closing = access.book.waiting(link.key, object: id)
        // Метка «#own» — чтобы хозяин, который смотрит сам, не попал в «открывали».
        let page = link.url.flatMap { URL(string: $0 + "#own") }
        return WhoSeesLinkRow(link: link, closing: closing, sending: closing.map(isSending) ?? false,
                              close: link.canClose ? { ask(.link(link)) } : nil,
                              keep: closing.flatMap(keeping),
                              open: page.map { url in { openURL(url) } },
                              phoneTerm: access.localTerm(link.key),
                              limit: link.canClose && link.kind != .prices ? { until in limit({ try await access.limit(link, until: until, in: id) }, until) } : nil)
    }

    /// «Не закрывать» — у того, что закрываем по одному; у «закрыть всем» она одна, внизу.
    private func keeping(_ closing: AccessClosing) -> (() -> Void)? {
        closing.kind == .everyone ? nil : { access.keepOpen(closing) }
    }

    /// Первая попытка ещё не кончилась — «Закрываем…», а не «когда появится связь».
    private func isSending(_ closing: AccessClosing) -> Bool { access.sending.contains(closing.id) || !closing.waited }

    // MARK: Больше никто, закрытое, пояснения

    /// Список полный и свежий: только тогда можно сказать «больше никто».
    private func knowsEverything(_ list: AccessSnapshot) -> Bool {
        access.trouble[id] == nil && list.detailed && list.linksKnown == true && list.unsignedUntil == nil
    }

    private var nobodyElse: some View {
        HStack(spacing: 10) {
            MaketCheckMark(on: true, size: 24)
            Text("Больше никто").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    /// Что закрыли за последние сутки — подтверждено сервером.
    @ViewBuilder private var closedToday: some View {
        let closed = access.book.closed.filter { $0.object == id && Date().timeIntervalSince($0.at) < 86_400 && $0.kind != .leave }.prefix(3)
        if !closed.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(closed)) { item in
                    Label { Text(closedLine(item)) } icon: { Image(systemName: "lock.fill") }
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func closedLine(_ item: ClosedAccess) -> String {
        let when = ObjectPeople.when(item.at)
        return item.kind == .everyone ? String(format: "Доступ закрыт всем: %@".tr, when) : String(format: "Доступ закрыт: %1$@, %2$@".tr, item.title, when)
    }

    /// Чего на экране нет и почему.
    @ViewBuilder private func notes(_ list: AccessSnapshot) -> some View {
        if list.linksKnown == false {
            quiet("Ссылки, которые вы отправляли, здесь не видны. Подрядчику и модель в 3D перестанут открываться через 30 дней, прогулка — через 60. У запроса цен срока нет.".tr)
        } else if let until = list.unsignedUntil {
            quiet(String(format: "Старые ссылки здесь не видны: чьи они, не записано. Они перестанут открываться сами — не позже %@.".tr, ObjectPeople.day(until)))
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    // MARK: Действия

    @ViewBuilder private func actions(_ list: AccessSnapshot) -> some View {
        if let waiting = access.book.waitingForAll(id) {
            WhoSeesWaiting(sending: isSending(waiting)) { access.keepOpen(waiting) }
                .padding(14)
                .softCard()
        } else if isOwner {
            MaketActionGroup {
                if code != nil, list.detailed {
                    MaketActionRow(symbol: "arrow.triangle.2.circlepath", title: "Сменить код",
                                   detail: changingCode ? "Меняем…" : "по старому больше никто не войдёт", enabled: !changingCode, chevron: false,
                                   separator: true) { ask(.code) }
                }
                MaketActionRow(symbol: "lock.fill", title: "Закрыть доступ всем", detail: "объект будете видеть только вы",
                               destructive: true, chevron: false) { ask(.everyone) }
            }
        } else {
            MaketActionGroup {
                MaketActionRow(symbol: "rectangle.portrait.and.arrow.right", title: "Выйти из объекта", detail: "копия останется на этом iPhone",
                               destructive: true, chevron: false) { ask(.leave) }
            }
            quiet("Закрыть доступ другим может только хозяин.".tr)
        }
    }

    /// Новое действие: сказанное о прежнем больше ни к чему.
    private func forgetNotes() {
        news = nil
        problem = nil
        access.refused[id] = nil
    }

    private func goBack() { if let back { back() } else { dismiss() } }
    private func reload() { Task { await access.load(id, store: store) } }
    private func startInviting() { if let invite { invite() } else { inviting = true } }
    private func startNaming() {
        name = access.list(id)?.me?.name ?? MemberName.suggested
        naming = true
    }

    // MARK: Имя

    @ViewBuilder private var nameFields: some View {
        TextField("Имя", text: $name).textContentType(.givenName)
        Button("Сохранить") { rename() }
        Button("Отмена", role: .cancel) {}
    }

    private func rename() {
        MemberName.save(name)
        problem = nil
        Task {
            do { try await access.rename(ObjectPeople.cleanName(name), in: id) } catch {
                problem = "Имя сохранили на этом iPhone. Другие увидят его, когда появится связь.".tr
            }
        }
    }

    // MARK: Вопросы

    private func ask(_ next: Question) {
        question = next
        asks = true
    }

    private var questionTitle: String {
        switch question {
        case .person(let person): return person.name.isEmpty ? "Закрыть доступ этому человеку?".tr : String(format: "Закрыть доступ: %@?".tr, person.shownName)
        case .link(let link): return String(format: "Закрыть ссылку: %@?".tr, link.name)
        case .everyone: return "Закрыть доступ всем?".tr
        case .code: return "Сменить код?".tr
        case .leave: return "Выйти из объекта?".tr
        case .deleteCopy: return "Удалить копию?".tr
        }
    }

    private var questionText: String {
        switch question {
        case .person: return "Изменения туда больше не придут, и правок оттуда больше не будет. Код объекта сменится сам. То, что уже сохранено в том телефоне, там и останется.".tr
        case .link(let link):
            if link.kind == .prices { return "Мастера больше не увидят список работ и не пришлют цены. Полученные предложения останутся у вас.".tr }
            return "Страница перестанет открываться сразу. Открыть её снова нельзя — можно сделать новую ссылку.".tr
        case .everyone: return "Объект будете видеть только вы: люди выйдут, ссылки перестанут открываться. То, что они уже сохранили, останется у них.".tr
        case .code: return "По старому коду больше никто не войдёт. Те, кто уже в объекте, останутся.".tr
        case .leave: return "Изменения больше не придут, и ваших правок другие не увидят. Копия останется на этом iPhone.".tr
        case .deleteCopy: return "Комнаты, сметы и фото этого объекта сотрутся с этого iPhone. У хозяина всё останется.".tr
        }
    }

    @ViewBuilder private var questionButtons: some View {
        switch question {
        case .person(let person): Button("Закрыть доступ", role: .destructive) { close(person) }
        case .link(let link): Button("Закрыть ссылку", role: .destructive) { close(link) }
        case .everyone: Button("Закрыть доступ всем", role: .destructive) { closeEveryone() }
        case .code: Button("Сменить код") { changeCode() }
        case .leave: Button("Выйти из объекта", role: .destructive) { leave() }
        case .deleteCopy: Button("Удалить копию", role: .destructive) { deleteCopy() }
        }
        Button("Отмена", role: .cancel) {}
    }

    private func close(_ person: ObjectPerson) {
        act({ await access.close(person, in: id) }, done: String(format: "Доступ закрыт: %@. Код сменился — старый больше никого не впустит.".tr, person.shownName))
    }

    private func close(_ link: OpenLink) {
        act({ await access.close(link, in: id) }, done: String(format: "Ссылка закрыта: %@".tr, link.name))
    }

    private func closeEveryone() {
        act({ await access.closeEveryone(id) }, done: "Доступ закрыт всем. Объект видите только вы.".tr)
    }

    private func leave() {
        act({ await access.closeEveryone(id) }, done: "Вы вышли из объекта. Копия осталась на этом iPhone.".tr)
    }

    /// «Закрыто» — только когда сервер подтвердил; иначе в списке уже стоит «Закроем, когда появится связь».
    private func act(_ work: @escaping () async -> ClosingResult, done text: String) {
        forgetNotes()
        Task {
            switch await work() {
            case .done:
                news = text
                Haptics.success()
                UIAccessibility.post(notification: .announcement, argument: text)
                await access.load(id, store: store)
            case .wait:
                Haptics.warning()
                UIAccessibility.post(notification: .announcement, argument: "Закроем, когда появится связь".tr)
            case .refused:
                Haptics.warning()
                await access.load(id, store: store)
            }
        }
    }

    private func changeCode() {
        forgetNotes()
        changingCode = true
        Task {
            defer { changingCode = false }
            do {
                try await access.renewCode(id)
                news = "Код сменился. Тем, кого зовёте, отправьте новый.".tr
                Haptics.success()
            } catch {
                problem = "Код не сменился: ".tr + error.localizedDescription
                Haptics.warning()
            }
        }
    }

    private func deleteCopy() {
        let copy = id
        goBack()
        store.deleteObject(copy)
    }
}

// MARK: - Строки

/// Лицо в списке: плитка с буквами имени; без имени — силуэт, а не выдуманные буквы.
private struct WhoSeesFace: View {
    let name: String

    var body: some View {
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            MWCircleIcon(symbol: "person.fill", tint: Theme.ink, size: 48)
        } else {
            MWAvatar(name: name, size: 48)
        }
    }
}

/// Человек: кто, что видит, когда был. Закрываем — на месте кнопки ход: «Закрываем…» или «Закроем, когда появится связь».
private struct WhoSeesPersonRow: View {
    let person: ObjectPerson
    let closing: AccessClosing?
    let sending: Bool
    let close: (() -> Void)?
    let keep: (() -> Void)?
    let rename: (() -> Void)?
    var until: Date?
    var phoneOnly = false
    var limit: ((Date?) -> Void)?

    private var title: String {
        guard person.me else { return person.owner && person.name.isEmpty ? "Хозяин".tr : person.shownName }
        return person.name.isEmpty ? "Вы".tr : String(format: "Вы — %@".tr, person.name)
    }

    private var sees: String {
        if person.me { return "Видите и меняете всё, деньги тоже" }
        return person.owner ? "Видит и меняет всё, закрывает доступ" : "Видит и меняет всё, деньги тоже"
    }

    var body: some View {
        let presence = person.me ? "" : ObjectPeople.presence(person)
        HStack(alignment: .top, spacing: 12) {
            WhoSeesFace(name: person.name)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        if person.owner, !person.name.isEmpty { StatusTag("хозяин", kind: .accent, icon: "key.fill") }
                    }
                    Text(sees.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    if !presence.isEmpty { Text(presence).font(.subheadline).foregroundStyle(Theme.muted) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if closing != nil {
                    WhoSeesWaiting(sending: sending, keep: keep)
                } else if let close {
                    if let limit { AccessTermMenu(until: until, phoneOnly: phoneOnly, set: limit) }
                    Button { Haptics.tap(); close() } label: { MaketButtonFace(title: "Закрыть доступ", kind: .second, wide: false) }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .accessibilityLabel(Text(String(format: "Закрыть доступ: %@".tr, title)))
                }
                if let rename { MaketLink("Изменить имя", action: rename) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
    }
}

/// Ссылка: для кого, что в ней видно, до какого дня и открывали ли.
private struct WhoSeesLinkRow: View {
    let link: OpenLink
    let closing: AccessClosing?
    let sending: Bool
    let close: (() -> Void)?
    let keep: (() -> Void)?
    let open: (() -> Void)?
    /// Срок, который соблюдает этот iPhone.
    var phoneTerm: Date?
    var limit: ((Date?) -> Void)?

    private var clip: String {
        switch link.kind {
        case .master, .crew: return "crew"
        case .walk: return "tour"
        case .vote: return "variants"
        case .model: return "photo3d"
        case .prices: return "quotecheck"
        case .proposal: return "smeta"
        case .estimate: return "smeta"
        case .contractor, .designer, .passport, .summary, .other: return "docs"
        }
    }

    /// Кто сделал чужую ссылку: «сделано: Анна», у бывшего участника — «сделано: Иван, доступ закрыт».
    private var maker: String {
        guard let by = link.by else { return "" }
        let who = by.isEmpty ? "Без имени".tr : by
        return " · " + String(format: (link.byGone ? "сделано: %@, уже не в объекте" : "сделано: %@").tr, who)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile("link", size: 48, clip: clip)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.name).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(link.sees).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    Text(ObjectPeople.life(link) + maker).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if closing != nil {
                    WhoSeesWaiting(sending: sending, keep: keep)
                } else {
                    // Общий срок вида (30 дней) уже написан выше: здесь — только если срок поставил хозяин или его нет.
                    if let limit { AccessTermMenu(until: phoneTerm, phoneOnly: phoneTerm != nil, latest: link.last, set: limit) }
                    buttons
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
    }

    @ViewBuilder private var buttons: some View {
        if close != nil || open != nil {
            HStack(spacing: 18) {
                if let close {
                    Button { Haptics.tap(); close() } label: { MaketButtonFace(title: "Закрыть", kind: .second, wide: false) }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .accessibilityLabel(Text(String(format: "Закрыть ссылку: %@".tr, link.name)))
                }
                if let open { MaketLink("Посмотреть", action: open) }
            }
        }
    }
}

/// Закрываем: сейчас — или когда вернётся связь. Пока сервер не ответил, «закрыто» не пишем и можно передумать.
private struct WhoSeesWaiting: View {
    let sending: Bool
    var keep: (() -> Void)?

    var body: some View {
        if sending {
            HStack(spacing: 10) {
                ProgressView()
                Text("Закрываем…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .frame(minHeight: 44)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label("Закроем, когда появится связь", systemImage: "clock")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                if let keep { MaketLink("Не закрывать", chevron: false, action: keep) }
            }
        }
    }
}

/// Прежний сервер людей не называет: только сколько их.
private struct WhoSeesCountCard: View {
    let others: Int
    let owner: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(String(format: "Вошли по коду: %lld".tr, others)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            if others > 0 {
                Text(owner ? "Кто именно, сейчас не видно. Закрыть доступ можно всем сразу." : "Кто именно, сейчас не видно.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .accessibilityElement(children: .combine)
    }
}

/// Код есть, а никто не вошёл.
private struct WhoSeesNobodyCard: View {
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Пока никто не вошёл").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Код создан. Отправьте его тому, кого зовёте.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            Button { Haptics.tap(); send() } label: { MaketButtonFace(title: "Показать код", icon: "key", kind: .second, wide: false) }
                .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

/// Сообщение строкой: сделано, не вышло, нет связи.
private struct WhoSeesNote: View {
    let text: String
    let symbol: String
    let tint: Color
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).font(.headline).foregroundStyle(tint).accessibilityHidden(true)
                Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action { MaketLink(actionTitle, action: action).padding(.leading, 30) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .accessibilityElement(children: .contain)
    }
}

/// «Хозяин закрыл доступ»: что стало с объектом и что делать с копией.
private struct WhoSeesLostCard: View {
    let lost: LostAccess
    let text: String
    let again: () -> Void
    let keep: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                MWCircleIcon(symbol: "lock.fill", tint: Theme.ink, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lost.title).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(ObjectPeople.when(lost.at)).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            Text(text).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if lost.owner {
                PrimaryButton(title: "Пригласить заново", icon: "person.badge.plus", action: again)
                secondary("Понятно", kind: .second, action: keep)
            } else {
                PrimaryButton(title: "Оставить копию себе", icon: "checkmark", action: keep)
                secondary("Удалить копию", kind: .danger, action: delete)
            }
        }
        .padding(16)
        .softCard()
    }

    private func secondary(_ title: String, kind: MaketButtonKind, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { MaketButtonFace(title: title, kind: kind) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Строка для других экранов

/// Строка «Кто видит объект» для «Команды» и «Данных и аккаунта»: сразу видно, сколько людей и ссылок.
struct WhoSeesRow: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var access = ObjectAccessCenter.shared
    let object: UUID
    var separator = false
    let action: () -> Void

    var body: some View {
        MaketActionRow(symbol: "eye", title: "Кто видит объект", detail: access.summary(object), separator: separator, clip: "team", action: action)
            .task(id: object) { await access.freshen(object, store: store) }
    }
}

// MARK: - Пригласить по коду

/// Окно «Пригласить по коду»: до кода — что увидит человек и как подписать себя, после — сам код и «Отправить».
struct ObjectInviteSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var access = ObjectAccessCenter.shared
    let object: UUID

    @State private var name = MemberName.suggested
    /// Спрашиваем имя один раз; поле не пропадает, пока окно открыто.
    @State private var asksName = !MemberName.asked
    @State private var busy = false
    @State private var copied = false
    @State private var problem: String?

    private var code: String? { access.code(object) }
    private var objectName: String { store.objectName(object) ?? "Мой объект".tr }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Пригласить по коду")
                if let code { ready(code) } else { before }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .maketPinned { mainButton }
        .screenBackground()
        .presentationDetents([.height(620), .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var mainButton: some View {
        if let code {
            ShareLink(item: ObjectCode.invitation(object: objectName, code: code, app: Brand.name)) {
                MaketButtonFace(title: "Отправить код", icon: "paperplane.fill")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            PrimaryButton(title: busy ? "Создаём…" : "Создать код", icon: "key.fill") { create() }.disabled(busy)
        }
    }

    // MARK: До кода

    @ViewBuilder private var before: some View {
        Text("По коду человек видит и меняет всё, деньги тоже. Зовите только близких.")
            .font(.subheadline).foregroundStyle(Theme.inkSecondary).padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
        if asksName { MemberNameField(name: $name).padding(14).softCard() }
        SharedObjectLists()
        Text("Мастеру и подрядчику код не нужен: дайте им ссылку, она только показывает.")
            .font(.subheadline).foregroundStyle(Theme.muted).padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Код готов

    @ViewBuilder private func ready(_ code: String) -> some View {
        VStack(spacing: 10) {
            Text("Код объекта").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            Text(verbatim: String(code.prefix(4)) + " " + String(code.dropFirst(4)))
                .font(.system(.largeTitle, design: .monospaced, weight: .semibold)).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
            MaketLink(copied ? "Скопировано" : "Скопировать", chevron: false) {
                UIPasteboard.general.string = code
                copied = true
                Haptics.success()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .softCard()
        Text("Кто введёт этот код, увидит и сможет менять всё, деньги тоже. Отправляйте только близким.")
            .font(.subheadline).foregroundStyle(Theme.inkSecondary).padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func create() {
        guard !busy else { return }
        busy = true
        problem = nil
        if asksName { MemberName.save(name) }
        Task {
            defer { busy = false }
            do {
                _ = try await ObjectSync.share(object, store: store)
                Haptics.success()
                await access.load(object, store: store)
            } catch {
                problem = error.localizedDescription
                Haptics.warning()
            }
        }
    }
}

/// «Как вас подписать?» — поле имени для участников: в «Пригласить по коду» и в «Открыть по коду». По желанию.
struct MemberNameField: View {
    @Binding var name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Как вас подписать?").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            TextField("Имя", text: $name)
                .textContentType(.givenName)
                .submitLabel(.done)
                .font(.headline)
                .padding(.horizontal, 14).frame(minHeight: 52)
                .background(Theme.panelRaised, in: MaketPlate(limit: 12))
                .overlay(MaketPlate(limit: 12).strokeBorder(Theme.stroke, lineWidth: 1.5))
            Text("По желанию. Так вас увидят другие участники объекта.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
// MARK: - Снимки экрана

/// «who-sees» — хозяин, люди и ссылки; «-empty», «-nobody», «-member», «-waiting», «-offline», «-old», «-lost», «-failed»,
/// «-invite» и «-code» — остальные состояния; «-list» — «Что видно по коду», «-parts» — чужая смета и подпись вместо фото.
/// Данные вымышленные, сервер не спрашиваем.
struct WhoSeesRoute: View {
    let route: String
    @EnvironmentObject private var store: AppStore
    @State private var object: UUID?

    private var state: String { String(route.dropFirst("who-sees".count).drop { $0 == "-" }) }

    var body: some View {
        Group {
            if let object {
                switch state {
                case "invite", "code": ObjectInviteSheet(object: object)
                case "list": SharedObjectSheet()
                case "parts": parts(object)
                default: WhoSeesView(object: object)
                }
            } else {
                Theme.background.ignoresSafeArea()
            }
        }
        .onAppear { seed() }
    }

    private func parts(_ object: UUID) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HostEstimateCard(object: object)
                MissingPhotoView(about: "замечание №3 «Скол плитки»").frame(height: 220).clipShape(MaketPlate())
                HStack(spacing: 14) {
                    MissingPhotoView().frame(width: 150, height: 110).clipShape(MaketPlate())
                    MissingPhotoView().frame(width: 64, height: 80).clipShape(MaketPlate())
                }
            }
            .padding(16)
        }
        .screenBackground()
    }

    private func seed() {
        guard object == nil else { return }
        let id = store.inObject ? (store.activeProjectID ?? store.createProject(name: "", address: "")) : store.createProject(name: "", address: "")
        store.passport.name = "Квартира на Лесной"
        UserDefaults.standard.set("Олег", forKey: MaketUserName.key)
        let failed = state == "failed" ? [id: AIErrorText.generic(0)] : state == "offline" || state == "waiting" ? [id: ""] : [:]
        ObjectAccessCenter.shared.show(Self.book(state, id), trouble: failed)
        object = id
    }

    private static func ago(_ hours: Double) -> Date { Date().addingTimeInterval(-hours * 3600) }

    private static func book(_ state: String, _ id: UUID) -> AccessBook {
        var book = AccessBook()
        if state == "failed" { return book }
        var list = AccessSnapshot(linksKnown: true, at: ago(3))
        let me = ObjectPerson(id: "me", name: "Олег", owner: true, me: true, joinedAt: ago(24 * 21), seenAt: Date())
        let anna = ObjectPerson(id: "anna", name: "Анна", joinedAt: ago(24 * 10), seenAt: ago(4))
        let guest = ObjectPerson(id: "guest", joinedAt: ago(24 * 6), seenAt: ago(24 * 5))
        let master = OpenLink(key: "k1", type: "summary", to: "Иван", createdAt: ago(48), until: ago(-24 * 28), opens: 2, openedAt: ago(26), url: "https://example.ru/s/k1")
        let walk = OpenLink(key: "k2", type: "walk", mine: false, by: "Анна", createdAt: ago(20), until: ago(-24 * 59), opens: 0)
        let prices = OpenLink(key: "k3", type: "prices", title: "Ванная", createdAt: ago(24 * 10), opens: 5, openedAt: ago(24 * 9), bids: 2, url: "https://example.ru/t/k3")
        list.code = "MBGAQ55P"
        list.people = [me, anna, guest]
        list.links = [master, walk, prices]
        switch state {
        case "empty", "invite":
            list = AccessSnapshot(linksKnown: true, unsignedUntil: state == "empty" ? ago(-24 * 58) : nil, at: Date())
        case "nobody", "code":
            list.people = [me]
            list.links = []
        case "member":
            list.owner = false
            list.people = [ObjectPerson(id: "boss", name: "Олег", owner: true, joinedAt: ago(24 * 21), seenAt: ago(6)),
                           ObjectPerson(id: "me", name: "Анна", me: true, joinedAt: ago(24 * 10), seenAt: Date()), guest]
            list.links = [OpenLink(key: "k4", type: "summary", to: OpenLink.contractor, mine: false, by: "Олег", canClose: false, until: ago(-24 * 28), opens: 0)]
        case "parts":
            book.estimates[id.uuidString] = EstimateNote(total: 1_214_000, at: ago(24 * 9), title: "Ремонт квартиры", by: "Олег", owner: true, mark: "example")
        case "waiting":
            book.closings = [AccessClosing(kind: .person, object: id, code: list.code, target: "anna", title: "Анна", waited: true),
                             AccessClosing(kind: .link, object: id, target: "k1", title: master.name)]
        case "old":
            list.detailed = false
            list.linksKnown = false
            list.people = []
            list.links = []
            list.count = 3
        case "lost":
            list = AccessSnapshot(linksKnown: true, at: Date())
            book.lost[id.uuidString] = LostAccess(reason: .removed, at: ago(2), code: "MBGAQ55P", told: true)
        default:
            book.closed = [ClosedAccess(kind: .link, object: id, title: "Модель в 3D", at: ago(5))]
        }
        book.lists[id.uuidString] = list
        return book
    }
}
#endif

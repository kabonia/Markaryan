import SwiftUI

// MARK: - «Ссылка мастеру»
//
// До создания — что мастер увидит и чего нет; потом — открывал ли, что сдал и прислал, «Принять» или «Ещё не готово»,
// обновить, закрыть. Правила — Core/CrewLink.swift, сеть — Core/CrewInbox.swift.
//
// Экран один для страницы и для окна: своего NavigationStack внутри нет, «Назад» — dismiss(). К чужим экранам ведут
// замыкания — их даёт тот, кто открывает.

struct CrewLinkView: View {
    private let member: UUID?
    private let open: ((WaitingItem.Target) -> Void)?
    private let addMember: (() -> Void)?

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var inbox = CrewInbox.shared
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: UUID?

    /// `member` — участник команды; nil — сначала спросим, кому ссылка. `open` — открыть отчёт, замечание, работу или
    /// задачу. `addMember` — «Добавить мастера».
    init(member: UUID? = nil, open: ((WaitingItem.Target) -> Void)? = nil, addMember: (() -> Void)? = nil) {
        self.member = member
        self.open = open
        self.addMember = addMember
    }

    var body: some View {
        Group {
            if !store.inObject {
                gone(title: "Сначала выберите объект", text: "Ссылка показывает мастеру работы одного объекта.")
            } else if let id = member ?? chosen {
                if let person = store.projectTeam.first(where: { $0.id == id }) {
                    CrewLinkPage(member: person, open: open, back: back)
                } else {
                    gone(title: "Этого мастера уже нет в команде", text: "Если у него была ссылка, она закроется сама.")
                }
            } else {
                CrewLinkPeople(choose: { chosen = $0 }, add: addMember, back: back)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Ссылка мастеру")
        // До первого кадра: иначе своя ссылка на миг показалась бы чужой.
        .onAppear { inbox.start(store) }
        .task {
            await inbox.checkSupport()
            await inbox.refresh()
        }
    }

    private func back() {
        // Мастера выбрали из списка здесь же — «Назад» ведёт к списку.
        if member == nil, chosen != nil { chosen = nil } else { dismiss() }
    }

    private func gone(title: String, text: String) -> some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            MaketEmptyState(symbol: "person.crop.circle.badge.questionmark", title: title, text: text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .readableWidth()
        .maketHeader { CrewBar(subtitle: "", back: back) }
        .screenBackground()
    }
}

/// Шапка без правой кнопки: пока ссылки нет, действие на экране одно — внизу.
private struct CrewBar: View {
    let subtitle: String
    let back: () -> Void

    var body: some View { MaketTopBar(title: "Ссылка мастеру".tr, subtitle: subtitle, back: back) { EmptyView() } }
}

// MARK: - Кому ссылка

private struct CrewLinkPeople: View {
    let choose: (UUID) -> Void
    let add: (() -> Void)?
    let back: () -> Void

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var inbox = CrewInbox.shared

    var body: some View {
        let masters = store.masters
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if masters.isEmpty {
                    MaketEmptyState(clip: "crew", title: "Мастера пока нет",
                                    text: "Добавьте мастера в команду — и отправьте ему ссылку: он пришлёт фото и отметит «Готово» прямо из браузера.",
                                    button: add == nil ? nil : "Добавить мастера", icon: "plus", action: add)
                } else {
                    SectionHeader("Кому отправить?")
                    MaketActionGroup {
                        ForEach(masters) { person in
                            MaketActionRow(symbol: "person", title: person.name, detail: store.crewLine(for: person.id), separator: person.id != masters.last?.id) { choose(person.id) }
                        }
                    }
                    if let add {
                        Button { Haptics.tap(); add() } label: { SecondaryActionLabel(title: "Добавить мастера", icon: "plus") }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .maketHeader { CrewBar(subtitle: store.projectDisplayName, back: back) }
        .screenBackground()
    }
}

// MARK: - Страница одного мастера

private struct CrewLinkPage: View {
    let member: ObjectTeamMember
    let open: ((WaitingItem.Target) -> Void)?
    let back: () -> Void

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var inbox = CrewInbox.shared

    /// Что отправить: слова и ссылка отдельно — Telegram просит их порознь.
    private struct Letter: Equatable { var words: String; var url: String; var text: String { words + "\n" + url } }

    @State private var making = false
    @State private var closing = false
    @State private var trouble: CrewInbox.Problem?
    @State private var letter: Letter?
    @State private var choosing = false
    @State private var askingClose = false
    @State private var closed = false
    /// Принятое и возвращённое сейчас — карточка остаётся на месте, чтобы можно было отменить.
    @State private var handled = Set<UUID>()

    private var link: CrewLink? { store.objectWorks.link(of: member.id) }

    var body: some View {
        screen
            .confirmationDialog("Как отправить?", isPresented: $choosing, titleVisibility: .visible) { ways } message: {
                Text("Сообщение уже готово: что это за ссылка и что с ней делать.")
            }
            .confirmationDialog("Закрыть ссылку?", isPresented: $askingClose, titleVisibility: .visible) {
                Button("Закрыть ссылку", role: .destructive) { if let link { Task { await close(link) } } }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Страница перестанет открываться. Всё, что мастер прислал, останется в объекте.")
            }
    }

    @ViewBuilder private var screen: some View {
        if let link {
            page { after(link) }.refreshable { await inbox.update(link) }
        } else {
            page { before }.maketPinned { sendBar }
        }
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let inside = content()
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) { inside }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 30)
                .readableWidth()
        }
        .maketHeader { header }
        .screenBackground()
    }

    /// «Обновить» — когда ссылка уже есть: до неё обновлять нечего.
    @ViewBuilder private var header: some View {
        if let link, inbox.memory[link.key] != nil {
            MaketTopBar(title: "Ссылка мастеру".tr, subtitle: member.name, trailingCaption: "Обновить",
                        trailingAction: { Task { await inbox.update(link) } }, back: back) { EmptyView() }
        } else {
            CrewBar(subtitle: member.name, back: back)
        }
    }

    // MARK: До создания

    @ViewBuilder private var before: some View {
        let old = inbox.support == .old
        if closed { CrewNotice(symbol: "checkmark", text: "Ссылка закрыта. Всё, что мастер прислал, осталось в объекте.", tint: Theme.success) }
        CrewHero(clip: "crew",
                 title: old ? "Мастер увидит свои работы в браузере" : "Мастер ответит прямо с телефона",
                 text: old ? "Прислать фото и отметить «Готово» по ссылке пока нельзя — это появится позже."
                           : "Откроет ссылку, пришлёт фото и отметит «Готово». Приложение и регистрация не нужны.")
        list("Мастер увидит", old ? ObjectAccess.master.sees : CrewContent.sees, symbol: "checkmark", tint: Theme.success, note: old ? "" : workload)
        list("Не увидит", old ? ObjectAccess.master.hides : CrewContent.hides, symbol: "eye.slash", tint: Theme.muted)
        if !old { privacy }
    }

    /// Сколько у мастера дел сейчас.
    private var workload: String {
        let duties = store.duties(of: member)
        let jobs = duties.works.count + duties.tasks.count
        guard jobs + duties.remarks.count > 0 else {
            return "Мастеру ещё ничего не поручено. Прислать фото он сможет сразу, а работы появятся на странице, когда вы их поручите.".tr
        }
        return String(format: "Сейчас работ: %lld, замечаний: %lld. Поменяете в объекте — поменяется и на странице мастера.".tr, jobs, duties.remarks.count)
    }

    private func list(_ title: String, _ items: [String], symbol: String, tint: Color, note: String = "") -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(tint).frame(width: 22).accessibilityHidden(true)
                    Text(item.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !note.isEmpty {
                Text(note).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private var privacy: some View {
        Text("Фото мастера приходят в объект. На сервере они хранятся ещё 7 дней, а закроете ссылку — удалятся сразу.")
            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
    }

    @ViewBuilder private var sendBar: some View {
        if let trouble { CrewNotice(symbol: "exclamationmark.triangle", text: trouble.text, tint: Theme.danger) }
        PrimaryButton(title: making ? "Готовим ссылку…" : "Отправить ссылку", icon: "paperplane.fill") { Task { await send() } }
            .disabled(making)
    }

    // MARK: После

    @ViewBuilder private func after(_ link: CrewLink) -> some View {
        let known = inbox.memory[link.key]
        let handed = handedNow
        let fixed = fixedNow
        let reports = store.objectWorks.reports.filter { $0.crew == link.id }.sorted { $0.date > $1.date }
        let first = handed.first { store.waitsForOwner($0) }?.id

        status(link, known, quiet: first != nil || !fixed.isEmpty)
        if known?.closing == true, !closing {
            CrewNotice(symbol: "wifi.slash", text: "Ссылка закроется, как только появится интернет.", tint: Theme.warning, button: "Не закрывать") { inbox.keepOpen(link) }
        } else if known != nil, let problem = inbox.problem, problem != .closed {
            CrewNotice(symbol: "exclamationmark.triangle", text: problem.text, tint: Theme.danger, button: "Повторить") { Task { await inbox.update(link) } }
        }
        if !handed.isEmpty || !fixed.isEmpty {
            SectionHeader("Проверьте")
            ForEach(handed) { item in
                CrewDoneCard(id: item.id, primary: item.id == first) { handled.insert(item.id) }
            }
            if !fixed.isEmpty {
                MaketActionGroup {
                    ForEach(fixed) { remark in
                        row(symbol: "exclamationmark.bubble", title: String(format: "Замечание %lld исправлено".tr, remark.number), detail: remark.title,
                            last: remark.id == fixed.last?.id, target: .remark(remark.id))
                    }
                }
            }
        }
        SectionHeader("Прислал мастер")
        sent(reports)
        SectionHeader("Ссылка")
        MaketActionGroup {
            if known != nil {
                MaketActionRow(symbol: "eye", title: "Посмотреть, как видит мастер", detail: "Откроется в браузере. Отметка «открывали» от этого не меняется.", separator: true) {
                    if let url = URL(string: link.previewURL) { ContactActions.open(url) }
                }
                MaketActionRow(symbol: "xmark.circle", title: closing ? "Закрываем…" : "Закрыть ссылку", detail: "Страница перестанет открываться, всё присланное останется в объекте.",
                               enabled: !closing, destructive: true, chevron: false) { askingClose = true }
            } else {
                MaketActionRow(symbol: "eye", title: "Посмотреть, как видит мастер", detail: "Откроется в браузере. Отметка «открывали» от этого не меняется.") {
                    if let url = URL(string: link.previewURL) { ContactActions.open(url) }
                }
            }
        }
        privacy
    }

    /// Сданное, что ждёт хозяина, и то, что он решил только что.
    private var handedNow: [Handover] {
        let mine = store.objectWorks.handovers.filter { item in
            guard item.workerID == member.id, store.handedTitle(item) != nil else { return false }
            return store.waitsForOwner(item) || handled.contains(item.id)
        }
        return mine.sorted { $0.at < $1.at }
    }

    /// Замечания этого мастера, которые он исправил.
    private var fixedNow: [Remark] {
        let mine = store.objectWorks.remarks.filter { remark in
            guard remark.awaitsCheck else { return false }
            guard let id = remark.assigneeID else { return ContractorKit.same(remark.assignee, member.name) }
            return id == member.id
        }
        return mine.sorted { $0.number < $1.number }
    }

    /// Главное: открывал ли мастер страницу. `quiet` — ниже есть что принять: жёлтая кнопка будет там.
    private func status(_ link: CrewLink, _ known: CrewMemory?, quiet: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: headline(known)).maketFont(22, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.onHero)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: explanation(known)).font(.subheadline).foregroundStyle(Theme.onHeroMuted).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            // Ссылку закрывают — отправлять её незачем.
            if known?.closing != true {
                Button { Haptics.tap(); offer(link) } label: {
                    MaketButtonFace(title: known?.openedAt == nil ? "Отправить ссылку" : "Отправить ещё раз", icon: "paperplane.fill",
                                    kind: known?.openedAt == nil && !quiet ? .primary : .second)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if let line = progress(link, known) {
                HStack(spacing: 8) {
                    if line.busy { ProgressView().controlSize(.small) }
                    Text(verbatim: line.text).font(.footnote).foregroundStyle(Theme.onHeroMuted)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .maketHero()
    }

    private func headline(_ known: CrewMemory?) -> String {
        guard let known else { return "Ссылку сделали на другом iPhone".tr }
        return known.openedAt.map { String(format: "Открывали: %@".tr, CrewTime.words($0)) } ?? "Страницу ещё не открывали".tr
    }

    private func explanation(_ known: CrewMemory?) -> String {
        guard let known else { return "Ответы мастера приходят на тот телефон, а сюда — через общий объект. Обновить и закрыть её тоже можно только там.".tr }
        return known.openedAt == nil ? "Отправьте ссылку. Работы и замечания на странице обновляются сами.".tr
            : "Работы и замечания на странице обновляются сами. Ответы придут сюда и в «Ждут вас».".tr
    }

    private func progress(_ link: CrewLink, _ known: CrewMemory?) -> (text: String, busy: Bool)? {
        guard let known else { return nil }
        if closing { return ("Забираем последнее и закрываем…".tr, true) }
        if !known.photos.isEmpty { return (String(format: "Загружаем фото: %lld".tr, known.photos.count), inbox.isChecking) }
        if inbox.isChecking { return ("Проверяем, что нового…".tr, true) }
        if inbox.sending.contains(link.key) { return ("Обновляем страницу мастера…".tr, true) }
        return known.checkedAt.map { (String(format: "Проверено: %@".tr, CrewTime.words($0)), false) }
    }

    @ViewBuilder private func sent(_ reports: [DailyReport]) -> some View {
        if reports.isEmpty {
            Text("Пока ничего. Фото и сообщения появятся здесь, в «Отчётах» и в фото объекта.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        } else {
            MaketActionGroup {
                ForEach(reports.prefix(5)) { report in
                    row(symbol: "doc.text", title: String(format: "Отчёт за %@".tr, WorksWaiting.day(report.date)), detail: report.summary,
                        value: report.awaitsAccept ? "новое" : nil, last: report.id == reports.prefix(5).last?.id, target: .report(report.id))
                }
            }
            if reports.count > 5 { Text("Остальные — в «Отчётах».").font(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, 2) }
        }
    }

    /// Строка, которая ведёт на чужой экран; вести некуда — просто строка.
    @ViewBuilder private func row(symbol: String, title: String, detail: String, value: String? = nil, last: Bool, target: WaitingItem.Target) -> some View {
        if let open {
            MaketActionRow(symbol: symbol, title: title, detail: detail, value: value, valueKind: .warning, separator: !last) { open(target) }
        } else {
            MaketActionRowLabel(symbol: symbol, title: title, detail: detail, value: value, valueKind: .warning, chevron: false, separator: !last)
        }
    }

    // MARK: Отправить

    private func send() async {
        guard !making else { return }
        making = true
        trouble = nil
        closed = false
        defer { making = false }
        do {
            if inbox.support == .old {
                let url = try await inbox.readOnlyLink(for: member.name, store: store)
                offer(Letter(words: String(format: "%@, здесь ваши работы, размеры и материалы по объекту «%@»:".tr, member.name, store.projectDisplayName), url: url.absoluteString))
            } else {
                offer(try await inbox.create(for: member))
            }
            Haptics.success()
        } catch {
            // Прежний сервер — тоже сюда: экран объяснит, что мастер сможет только смотреть, и нажмут ещё раз, если это подходит.
            trouble = (error as? CrewInbox.Problem) ?? .offline
            Haptics.warning()
        }
    }

    private func offer(_ link: CrewLink) { offer(Letter(words: link.words(object: store.projectDisplayName), url: link.url)) }

    private func offer(_ next: Letter) {
        letter = next
        choosing = true
    }

    /// Куда отправить: только то, что сработает с данными этого мастера, и общее «Другим способом».
    @ViewBuilder private var ways: some View {
        if let letter {
            let phone = (member.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !phone.isEmpty { Button("SMS") { soon { ContactActions.sms(phone: phone, body: letter.text) } } }
            Button("Telegram") { Self.visit("https://t.me/share/url", ["url": letter.url, "text": letter.words]) }
            Button("WhatsApp") {
                if let url = PhoneRU.whatsAppURL(phone, text: letter.text) { ContactActions.open(url) } else { Self.visit("https://wa.me/", ["text": letter.text]) }
            }
            Button("Скопировать сообщение") { ContactActions.copy(letter.text) }
            Button("Другим способом") { soon { ContactActions.share([letter.text]) } }
            Button("Отмена", role: .cancel) {}
        }
    }

    /// Окно поверх окна не откроется, пока это не закрылось.
    private func soon(_ action: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: action) }

    private static func visit(_ address: String, _ query: KeyValuePairs<String, String>) {
        var parts = URLComponents(string: address)
        parts?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        if let url = parts?.url { ContactActions.open(url) }
    }

    // MARK: Закрыть

    private func close(_ link: CrewLink) async {
        closing = true
        let done = await inbox.close(link)
        closing = false
        closed = done
        if done { Haptics.success() } else { Haptics.warning() }
    }
}

// MARK: - Детали

/// Тёмная карточка сверху: ролик и главное двумя фразами.
private struct CrewHero: View {
    let clip: String
    let title: String
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Очень крупный шрифт — слова под роликом, а не узким столбцом рядом.
        let layout = typeSize.isBig ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            MaketShelfClipIcon(name: clip, size: 84, playing: true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title.tr).maketFont(20, .semibold, relativeTo: .title3).tracking(-0.4).foregroundStyle(Theme.onHero)
                Text(text.tr).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .maketHero()
        .accessibilityElement(children: .combine)
    }
}

/// Сообщение на странице: что случилось и, если есть, что нажать.
private struct CrewNotice: View {
    let symbol: String
    let text: String
    let tint: Color
    var button: String? = nil
    var action: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true)
                Text(text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            if let button {
                Button(button.tr) { Haptics.tap(); action() }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet).padding(.top, 6)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

/// Работа или задача, которую мастер сдал по ссылке: что написал, фото, «Принять» и «Ещё не готово». Стоит на экране
/// ссылки и на странице самой работы (`titled: false` — название там уже есть). Сдавать нечего — места не занимает.
struct CrewDoneCard: View {
    let id: UUID
    var primary = true
    var titled = true
    /// Приняли или вернули.
    var onDone: () -> Void = {}

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var inbox = CrewInbox.shared
    @State private var asking = false
    @State private var note = ""
    @State private var undo: ObjectWorks.HandoverUndo?
    @State private var shown: ProjectPhoto?

    init(id: UUID, primary: Bool = true, titled: Bool = true, onDone: @escaping () -> Void = {}) {
        self.id = id
        self.primary = primary
        self.titled = titled
        self.onDone = onDone
    }

    var body: some View {
        if let item = store.objectWorks.handover(id), let title = store.handedTitle(item) {
            let from = [item.worker, CrewTime.words(item.at)].filter { !$0.isEmpty }.joined(separator: " · ")
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    tag(item)
                    if titled { Text(verbatim: title).font(.title3.weight(.semibold)).tracking(-0.3).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
                    Text(verbatim: from).font(.subheadline).foregroundStyle(Theme.muted)
                }
                if !item.note.isEmpty { Text(verbatim: item.note).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
                if let compared = compared(item, title) { RemarkCompare(remark: compared) }
                if !item.photos.isEmpty { strip(item.photos) }
                if store.waitsForOwner(item) { buttons } else { result(item) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
            .alert("Что поправить?", isPresented: $asking) {
                TextField("Например: пустой шов у порога", text: $note)
                Button((linked(item) ? "Вернуть мастеру" : "Вернуть в работу").tr) { settle(store.returnHandover(id, note: note)) }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text(verbatim: (linked(item) ? "Мастер увидит это на своей странице и сдаст работу снова." : "Ссылки у мастера сейчас нет: сам он этого не увидит. Напишите ему.").tr)
            }
            .sheet(item: $shown) { MaketPhotoViewer(photo: $0) }
        }
    }

    /// Страница мастера открыта и эта работа на ней есть: ссылку могли закрыть, а комнату — перенести в другой объект.
    private func linked(_ item: Handover) -> Bool { item.workerID.map { store.objectWorks.link(of: $0) != nil } ?? false }

    /// Ссылки нет — пишем сами: что поправить, уже в письме.
    @ViewBuilder private func tell(_ item: Handover) -> some View {
        let member = item.workerID.flatMap { id in store.projectTeam.first { $0.id == id } ?? store.projectWorkspaces.lazy.compactMap { $0.team?.first { $0.id == id } }.first }
        let text = (store.handedTitle(item) ?? "") + ": " + (item.returnNote.isEmpty ? "ещё не готово".tr : item.returnNote)
        if member?.phone?.isEmpty == false || member?.telegram?.isEmpty == false {
            WriteMenu(name: item.worker, phone: member?.phone, telegram: member?.telegram, text: text) { MaketButtonFace(title: "Написать мастеру", icon: "paperplane", kind: .second) }
        } else {
            MaketButton(title: "Написать мастеру", icon: "paperplane", primary: false, fill: true) { ContactActions.share([text]) }
        }
    }

    /// «Было» и «стало» одной шторкой: своё фото места и первое фото мастера.
    private func compared(_ item: Handover, _ title: String) -> Remark? {
        guard let before = store.beforePhoto(id), let after = item.photos.first, before != after, store.projectPhotos.contains(where: { $0.id == after }) else { return nil }
        var pair = Remark(number: 0, title: title)
        (pair.beforePhoto, pair.afterPhoto, pair.fixedAt) = (before, after, item.at)
        pair.createdAt = store.projectPhotos.first { $0.id == before }?.date ?? item.at
        return pair
    }

    @ViewBuilder private func tag(_ item: Handover) -> some View {
        if store.waitsForOwner(item) { StatusTag("Мастер закончил — проверьте", kind: .warning) }
        else if item.status == .returned { StatusTag("Вернули мастеру", kind: .neutral, icon: "arrow.uturn.backward") }
        else { StatusTag("Принято", kind: .success, icon: "checkmark") }
    }

    private var buttons: some View { MaketButtonRow { accept; giveBack } }

    private var accept: some View {
        Button { Haptics.success(); settle(store.acceptHandover(id)) } label: { MaketButtonFace(title: "Принять", icon: "checkmark", kind: primary ? .primary : .second) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var giveBack: some View {
        Button { Haptics.tap(); note = ""; asking = true } label: { MaketButtonFace(title: "Ещё не готово", kind: .second) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    @ViewBuilder private func result(_ item: Handover) -> some View {
        if item.status == .returned, !item.returnNote.isEmpty {
            Text(String(format: "Что поправить: %@".tr, item.returnNote)).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        if item.status == .returned, !linked(item) { tell(item) }
        if let undo {
            Button("Отменить") {
                store.undoHandover(undo)
                self.undo = nil
                Haptics.tap()
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
    }

    /// Фото, которые здесь или вот‑вот будут. У второго участника объекта фото мастера нет — так и говорим.
    @ViewBuilder private func strip(_ photos: [UUID]) -> some View {
        let here = Dictionary(store.projectPhotos.filter { photos.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = photos.filter { here[$0] != nil || inbox.isComing($0) }
        if !shown.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shown, id: \.self) { photo in
                        Button { self.shown = here[photo] } label: { CrewPhotoThumb(id: photo, ready: here[photo] != nil) }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                            .disabled(here[photo] == nil)
                            .accessibilityLabel(Text(here[photo] == nil ? "Фото загружается" : "Фото мастера"))
                    }
                }
            }
        }
        if shown.count < photos.count {
            Text(String(format: "Фото не на этом iPhone: %lld".tr, photos.count - shown.count)).font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private func settle(_ step: ObjectWorks.HandoverUndo?) {
        guard let step else { return }
        undo = step
        onDone()
    }
}

/// Фото мастера в ряду; ещё не скачалось — видно, что оно едет.
private struct CrewPhotoThumb: View {
    let id: UUID
    let ready: Bool

    var body: some View {
        ZStack {
            if ready { ProjectPhotoByID(id: id, maxPixel: 400) } else { Theme.panelRaised; ProgressView() }
        }
        .frame(width: 96, height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

#if DEBUG
// MARK: - Снимки

/// Состояния экрана для снимков: «crew-people», «crew-empty», «crew-new», «crew-first», «crew-sent», «crew-open»,
/// «crew-offline», «crew-closing», «crew-other», «crew-old», «crew-gone». Сеть выключена (`ScreenshotMode`).
struct CrewLinkShot: View {
    let state: String
    @EnvironmentObject private var store: AppStore
    @State private var member: UUID?
    @State private var ready = false

    var body: some View {
        Group {
            if ready { CrewLinkView(member: member, open: { _ in }, addMember: {}) } else { Theme.background.ignoresSafeArea() }
        }
        .onAppear(perform: seed)
    }

    private func seed() {
        guard !ready else { return }
        let id = store.inObject ? (store.activeProjectID ?? store.createProject(name: "Квартира на Лесной", address: "")) : store.createProject(name: "Квартира на Лесной", address: "")
        guard var workspace = store.workspaceSnapshot(id) else { return }
        let day: TimeInterval = 86_400, now = Date()
        let ivan = ObjectTeamMember(name: "Иван", role: "master", phone: "+79990000000"), petr = ObjectTeamMember(name: "Пётр", role: "master")
        workspace.passport.name = "Квартира на Лесной"
        workspace.floorPlans = ScreenshotRoute.sampleApartment().rooms
        workspace.team = state == "empty" ? [] : [ivan, petr]
        var book = ObjectWorks()
        let tile = WorkItem(title: "Плитка", place: "санузел", start: now - 4 * day, end: now, status: .inProgress, progress: 0.8, assigneeID: ivan.id, assignee: ivan.name)
        let paint = WorkItem(title: "Покраска стен", place: "гостиная", start: now + day, end: now + 4 * day, assigneeID: ivan.id, assignee: ivan.name)
        let grout = Remark(number: 3, title: "Нет затирки в углу", assigneeID: ivan.id, assignee: ivan.name, due: now + day)
        if state != "first" { book.schedule = [tile, paint]; book.remarks = [grout] }
        workspace.works = book
        workspace.projectPhotos = []
        store.replaceWorkspace(workspace)
        var link = CrewLink(key: "ShotShotShotShotShot22", url: "https://example.ru/b/ShotShotShotShotShot22", workerID: ivan.id, worker: ivan.name)
        var known = CrewMemory(object: id, worker: ivan.id)
        known.checkedAt = now
        let page = store.crewPage(link, in: workspace, materials: [])
        known.page = page
        known.pageAt = now - day
        if ["open", "people", "offline", "closing", "other"].contains(state) {
            known.openedAt = now - 3_600
            link.id = CrewLink.stableID("shot")
            store.updateWorks { $0.links = [link] }
            let shots = (1...4).map { _ in UUID() }
            let taken = store.takeCrew([
                CrewEvent(n: 1, kind: .report, at: now - day, text: "Затёр швы на стене\nПоставил порог", needs: "Затирка серая, 1 кг", photos: [shots[0], shots[1]]),
                CrewEvent(n: 2, kind: .done, at: now - 3_000, job: tile.id, text: "Швы сохнут до завтра", photos: [shots[2], shots[3]]),
                CrewEvent(n: 3, kind: .fixed, at: now - 2_000, fix: grout.id, text: "Затёр эпоксидной"),
            ], link: link.id, object: id)
            for (photo, name) in zip(taken.photos, ["demo-apt-1", "demo-apt-2", "demo-apt-3", "demo-apt-4"]) { place(photo, name, id) }
            if state == "open", let last = taken.photos.last { known.photos = [last]; store.projectPhotos.removeAll { $0.id == last.id } }
        } else if state == "sent" {
            store.updateWorks { $0.links = [link] }
        }
        if state == "closing" { known.closing = true }
        let mine = state == "other" || !store.objectWorks.links.contains { $0.key == link.key } ? [:] : [link.key: known]
        CrewInbox.shared.stage(store, support: state == "old" ? .old : .ready, memory: mine, checking: state == "open", problem: state == "offline" || state == "closing" ? .offline : nil)
        member = state == "people" || state == "empty" ? nil : (state == "gone" ? UUID() : ivan.id)
        ready = true
    }

    /// Картинка из примеров приложения вместо фото мастера.
    private func place(_ photo: CrewTaken.Photo, _ name: String, _ object: UUID) {
        guard let source = Bundle.main.url(forResource: name, withExtension: "jpg") ?? Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "DemoRenders") else { return }
        let filename = "project-\(photo.id.uuidString).jpg"
        let folder = UserDataPaths.base.appendingPathComponent("MarkaryanProjectPhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(filename))
        store.addCrewPhoto(photo, filename: filename, object: object)
    }
}
#endif

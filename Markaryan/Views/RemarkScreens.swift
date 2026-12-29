import SwiftUI
import UIKit
import PhotosUI

// MARK: - Замечания: список, «Снять замечание», экран замечания, «Отправить мастеру»
//
// Правила — в Core/RemarkFlow.swift: какая кнопка главная, когда замечание на самом деле у мастера, что ему уходит. Экраны
// только показывают их и зовут `store`.

// MARK: Отправить мастеру

/// Отправка замечаний: кому (если мастера ещё нет — спросим), чем (SMS с фото или другое приложение) и что в итоге. «У мастера»
/// замечание станет, только когда окно отправки скажет «отправлено».
@MainActor enum RemarkSender {
    /// `then` — ушло или нет; ничего не ушло — замечание остаётся «не отправлено» и ждёт в «Ждут вас».
    static func send(_ ids: [UUID], remind: Bool = false, store: AppStore, then: @escaping (Bool) -> Void = { _ in }) {
        let remarks = store.objectWorks.remarks.filter { ids.contains($0.id) }
        guard let first = remarks.first else { return }
        if let member = member(of: first, store: store) {
            deliver(ids, to: member, name: member.name, remind: remind, store: store, then: then)
        } else if !first.assignee.isEmpty {
            // Имя вписано словами, в команде такого нет: номера нет — отправим через любое приложение.
            deliver(ids, to: nil, name: first.assignee, remind: remind, store: store, then: then)
        } else {
            choose(ids, remind: remind, store: store, then: then)
        }
    }

    static func member(of remark: Remark, store: AppStore) -> ObjectTeamMember? {
        if let id = remark.assigneeID, let found = store.projectTeam.first(where: { $0.id == id }) { return found }
        guard !remark.assignee.isEmpty else { return nil }
        return store.projectTeam.first { ContractorKit.same($0.name, remark.assignee) }
    }

    /// «Выберите мастера»: люди команды и «Добавить мастера».
    private static func choose(_ ids: [UUID], remind: Bool, store: AppStore, then: @escaping (Bool) -> Void) {
        let masters = store.masters.isEmpty ? store.projectTeam : store.masters
        guard !masters.isEmpty else {
            add(ids, remind: remind, store: store, then: then)
            return
        }
        present(title: "Выберите мастера".tr, message: "Кому отправить замечание?".tr) { sheet in
            for member in masters.prefix(12) {
                sheet.addAction(UIAlertAction(title: member.name, style: .default) { _ in
                    deliver(ids, to: member, name: member.name, remind: remind, store: store, then: then)
                })
            }
            sheet.addAction(UIAlertAction(title: "Добавить мастера".tr, style: .default) { _ in add(ids, remind: remind, store: store, then: then) })
            sheet.addAction(UIAlertAction(title: "Отмена".tr, style: .cancel) { _ in then(false) })
        }
    }

    private static func add(_ ids: [UUID], remind: Bool, store: AppStore, then: @escaping (Bool) -> Void) {
        TopScreen.present {
            let editor = TeamMemberEditor(member: ObjectTeamMember(name: ""), isNew: true) { member in
                deliver(ids, to: member, name: member.name, remind: remind, store: store, then: then)
            }
            return UIHostingController(rootView: editor.environmentObject(store).tint(Theme.accent))
        }
    }

    /// Есть номер — «Сообщением» или другим способом; номера нет — сразу список приложений.
    private static func deliver(_ ids: [UUID], to member: ObjectTeamMember?, name: String, remind: Bool, store: AppStore, then: @escaping (Bool) -> Void) {
        let finish: (Bool) -> Void = { sent in
            if sent {
                store.remarksSent(ids, to: member)
                Haptics.success()
                UndoCenter.shared.saved(String(format: "Отправлено: %@".tr, name))
            }
            then(sent)
        }
        Task {
            let message = await store.remarkMessage(ids, remind: remind)
            let another = { onTop { ContactActions.share([message.text] + message.photos, done: finish) } }
            guard ContactActions.canMessage(member?.phone, photos: message.photos) else { another(); return }
            present(title: String(format: "Отправить: %@".tr, name), message: nil) { sheet in
                sheet.addAction(UIAlertAction(title: (message.photos.isEmpty ? "Сообщением" : "Сообщением с фото").tr, style: .default) { _ in
                    onTop { ContactActions.send(text: message.text, photos: message.photos, to: member?.phone, done: finish) }
                })
                sheet.addAction(UIAlertAction(title: "Telegram, WhatsApp, почта…".tr, style: .default) { _ in another() })
                sheet.addAction(UIAlertAction(title: "Отмена".tr, style: .cancel) { _ in finish(false) })
            }
        }
    }

    /// Системный лист снизу; на iPad — по центру экрана.
    private static func present(title: String, message: String?, _ fill: @escaping (UIAlertController) -> Void) {
        TopScreen.present {
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            let sheet = UIAlertController(title: title, message: message, preferredStyle: pad ? .alert : .actionSheet)
            fill(sheet)
            return sheet
        }
    }

    /// Прежнее окно ещё закрывается — подождать его.
    private static func onTop(_ show: @escaping () -> Void) {
        Task {
            for _ in 0..<40 {
                if let top = ContactActions.topController(), !(top is UIAlertController), !top.isBeingPresented { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            show()
        }
    }
}

// MARK: Список

extension Remark.Severity {
    /// Русский ключ.
    var title: String {
        switch self {
        case .minor: return "Мелочь"
        case .fix: return "Исправить"
        case .reject: return "Не принимать"
        }
    }

    /// Что это значит — под выбором в форме.
    var meaning: String {
        switch self {
        case .minor: return "Поправить при случае, на приёмку не влияет."
        case .fix: return "Работу примем, но с замечанием и сроком."
        case .reject: return "Пока не исправят, работу не принимаем."
        }
    }
}

extension Remark {
    /// Цвет состояния: просрочено и «Не принимать» — красным, ждёт хозяина — жёлтым.
    var maket: MaketStatus {
        if isClosed { return .done }
        if overdue { return .problem }
        if awaitsCheck { return .progress }
        return needsSending ? .idle : .progress
    }
}

struct RemarksListView: View {
    enum Filter: Hashable { case all, open, check, closed }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var filter: Filter = .all
    @State private var finding = false

    private var all: [Remark] { store.objectWorks.remarks.sorted { $0.number < $1.number } }

    var body: some View {
        let all = self.all
        let check = all.filter(\.awaitsCheck)
        let unsent = store.objectWorks.unsent()
        let atMaster = all.filter { !$0.isClosed && !$0.awaitsCheck && !$0.needsSending }
        let closed = Array(all.filter(\.isClosed).reversed())
        let left = all.count - closed.count
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if all.isEmpty {
                    MaketEmptyState(clip: "remarks", title: "Замечаний нет", text: "Сфотографируйте, что не так: замечание получит номер, мастера и срок.")
                } else {
                    chips(all: all.count, open: left - check.count, check: check.count, closed: closed.count)
                    if pinned > 0, RemarkCameraView.suits(store) {
                        MaketActionGroup {
                            MaketActionRow(symbol: "mappin.and.ellipse", title: "Найти метки камерой", detail: String(format: "поднимите телефон: меток на стенах %lld".tr, pinned)) { finding = true }
                        }
                    }
                    if filter == .all || filter == .check { section("Проверьте", note: "мастер исправил".tr, check) }
                    if filter == .all || filter == .open {
                        unsentSection(unsent)
                        section("У мастера", atMaster)
                    }
                    if filter == .all || filter == .closed { section("Закрыты", closed) }
                    if let nothing = nothing(check: check.isEmpty, open: unsent.isEmpty && atMaster.isEmpty, closed: closed.isEmpty) {
                        MaketEmptyState(symbol: "checkmark.circle", title: nothing, plain: true)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Замечания".tr, subtitle: all.isEmpty ? store.projectDisplayName : String(format: "Открыто: %lld из %lld".tr, left, all.count),
                        back: { dismiss() }) { menu(all.filter { !$0.isClosed }) }
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Снять замечание", icon: "camera.fill") { open(.newRemark(nil)) } }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Замечания")
        .fullScreenCover(isPresented: $finding) { RemarkFinderView() }
    }

    /// Выбрали отбор, в котором пусто.
    private func nothing(check: Bool, open: Bool, closed: Bool) -> String? {
        switch filter {
        case .check: return check ? "Проверять нечего" : nil
        case .open: return open ? "Открытых замечаний нет" : nil
        case .closed: return closed ? "Закрытых замечаний нет" : nil
        case .all: return nil
        }
    }

    @ViewBuilder private func menu(_ open: [Remark]) -> some View {
        Button { shareList(open) } label: { Label("Отправить список", systemImage: "square.and.arrow.up") }.disabled(open.isEmpty)
        Button { DefectListPDF.share(checks: store.objectWorks.checks, store: store) } label: { Label("Список замечаний (PDF)", systemImage: "doc.richtext") }
            .disabled(store.objectWorks.checks.isEmpty && store.objectWorks.remarks.isEmpty)
        Button { self.open(.acceptance) } label: { Label("Приёмка", systemImage: "checkmark.shield") }
    }

    /// Метки, которые видно камерой: открытые и со стеной.
    private var pinned: Int { all.filter { $0.wall != nil && !$0.isClosed && !$0.awaitsCheck }.count }

    private func chips(all: Int, open: Int, check: Int, closed: Int) -> some View {
        MWChips(selection: $filter, items: [(.all, String(format: "Все · %lld".tr, all)),
                                            (.open, String(format: "Открыты · %lld".tr, open)),
                                            (.check, String(format: "Проверить · %lld".tr, check)),
                                            (.closed, String(format: "Закрыты · %lld".tr, closed))])
    }

    @ViewBuilder private func section(_ title: String, note: String? = nil, _ remarks: [Remark]) -> some View {
        if !remarks.isEmpty {
            SectionHeader(title, note: note ?? "\(remarks.count)")
            RemarkTiles(remarks: remarks)
        }
    }

    /// Не отправлены — по мастерам: одним сообщением уходят все его замечания.
    @ViewBuilder private func unsentSection(_ groups: [(worker: RemarkWorker?, remarks: [Remark])]) -> some View {
        if !groups.isEmpty {
            SectionHeader("Не отправлены", note: "\(groups.reduce(0) { $0 + $1.remarks.count })")
            ForEach(groups, id: \.remarks.first?.id) { group in
                RemarkTiles(remarks: group.remarks)
                MaketButton(title: sendTitle(group), icon: "paperplane", primary: false, fill: true) {
                    RemarkSender.send(group.remarks.map(\.id), store: store)
                }
            }
        }
    }

    private func sendTitle(_ group: (worker: RemarkWorker?, remarks: [Remark])) -> String {
        guard let name = group.worker?.name, !name.isEmpty else { return String(format: "Отправить мастеру: %lld".tr, group.remarks.count) }
        return String(format: "Отправить %@: %lld".tr, name.shortName, group.remarks.count)
    }

    private func shareList(_ remarks: [Remark]) {
        Task {
            let message = await store.remarkMessage(remarks.map(\.id))
            ContactActions.share([message.text])
        }
    }
}

extension String {
    /// Имя без фамилии: на кнопке оно должно поместиться целиком.
    var shortName: String { split(separator: " ").first.map(String.init) ?? self }
}

/// Замечания снимками по два в ряд — в списке «Замечания»: снимок узнают быстрее, чем слова.
struct RemarkTiles: View {
    @EnvironmentObject private var store: AppStore
    let remarks: [Remark]

    var body: some View {
        TilePairs(items: remarks) { remark in
            PlaceLink(place: .remark(remark.id)) { tile(remark) }.buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func tile(_ remark: Remark) -> some View {
        let words = RemarkWords(remark, store)
        return VStack(alignment: .leading, spacing: 8) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { ProjectPhotoByID(id: remark.awaitsCheck ? remark.afterPhoto ?? remark.beforePhoto : remark.beforePhoto, maxPixel: 600) }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text(verbatim: "\(remark.number)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .frame(minWidth: 32, minHeight: 32).background(Theme.photoTag.opacity(0.8), in: Circle()).padding(10)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: remark.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                if !words.line.isEmpty { Text(verbatim: words.line).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2) }
                Text(verbatim: words.state).font(.footnote.weight(.semibold)).foregroundStyle(remark.awaitsCheck ? Theme.onAccent : words.ink).lineLimit(2)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(remark.awaitsCheck ? Theme.fill : Theme.panelRaised, in: Capsule())
                    .padding(.top, 5)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Где, у кого и в каком состоянии замечание — одними словами в плитке и в строке.
@MainActor private struct RemarkWords {
    let line: String
    let state: String
    let ink: Color

    init(_ remark: Remark, _ store: AppStore) {
        line = [store.roomName(of: remark), remark.place, remark.assignee].filter { !$0.isEmpty }.joined(separator: " · ")
        if remark.isClosed { ink = Theme.success } else if remark.overdue { ink = Theme.danger } else { ink = remark.awaitsCheck ? Theme.warning : Theme.inkSecondary }
        guard !remark.isClosed, let due = remark.due else { state = remark.stateTitle.tr; return }
        if remark.overdue {
            state = remark.stateTitle.tr + " · " + String(format: "срок был %@".tr, WorksWaiting.day(due))
        } else {
            state = remark.stateTitle.tr + (remark.awaitsCheck ? "" : " · " + String(format: "до %@".tr, WorksWaiting.day(due)))
        }
    }
}

/// Замечания карточкой со строками — в приёмке, у мастера и у работы.
struct RemarkRows: View {
    @EnvironmentObject private var store: AppStore
    let remarks: [Remark]

    var body: some View {
        MWListCard {
            ForEach(remarks) { remark in
                PlaceLink(place: .remark(remark.id)) { row(remark) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                if remark.id != remarks.last?.id { MWDivider() }
            }
        }
    }

    private func row(_ remark: Remark) -> some View {
        let words = RemarkWords(remark, store)
        return HStack(spacing: 12) {
            picture(remark)
            VStack(alignment: .leading, spacing: 3) {
                Text(remark.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(verbatim: words.line).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                Text(verbatim: words.state).font(.subheadline.weight(.semibold)).foregroundStyle(words.ink).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func picture(_ remark: Remark) -> some View {
        ProjectPhotoByID(id: remark.awaitsCheck ? remark.afterPhoto ?? remark.beforePhoto : remark.beforePhoto, maxPixel: 300)
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            .overlay(alignment: .topLeading) {
                Text(verbatim: "\(remark.number)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .padding(.horizontal, 7).frame(minWidth: 24, minHeight: 24).background(Theme.photoTag, in: MaketPlate()).padding(4)
            }
            .accessibilityLabel(Text(String(format: "Замечание %lld".tr, remark.number)))
    }
}

// MARK: Форма

/// Новое замечание и «Изменить замечание» — одна форма. Новое начинается с камеры: снял → что не так → где → кто исправит.
struct RemarkEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var roomID: UUID? = nil
    /// Стена, у которой поставили метку на макете комнаты.
    var wall: Int? = nil
    /// Окном каркаса (AppWindow): стек и «Закрыть» уже есть; листом — свой стек и «Отмена».
    var embedded = false
    /// Правим прежнее замечание.
    var editing: UUID? = nil
    /// Пункт чек‑листа приёмки, где нажали «Есть проблема».
    var point: AcceptancePoint? = nil
    /// Идёт проверка комнаты: найденное отправим в конце одним сообщением.
    var collects = false

    @StateObject private var voice = VoiceCommandRecognizer()
    @State private var draft = RemarkDraft()
    @State private var start = RemarkDraft()
    @State private var ready = false
    @State private var photo: PickedPhoto?
    /// Только что снято камерой: дата съёмки — сейчас.
    @State private var shot: UIImage?
    @State private var camera = false
    /// Камера, которая сама узнаёт комнату и стену.
    @State private var smartCamera = false
    /// Место записала камера: её слова человек ещё не менял.
    @State private var found = false
    @State private var adding = false
    /// Что было написано до диктовки: распознанное дописываем к нему.
    @State private var typed = ""
    @FocusState private var focused: Bool

    private var isNew: Bool { editing == nil }
    private var changed: Bool { photo != nil || draft != start }
    private var member: ObjectTeamMember? { draft.assigneeID.flatMap { id in store.projectTeam.first { $0.id == id } } }

    var body: some View {
        SheetStack(on: !embedded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    picture
                    what
                    place
                    weight
                    who
                    term
                }
                .padding(20)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .maketPinned { buttons }
            .pageTitle(Text(isNew ? "Новое замечание" : "Изменить замечание"))
            .windowBar("Отмена", shown: !embedded) { dismiss() }
            .onAppear(perform: load)
            .onDisappear { voice.stop() }
            // Уже что‑то ввели или сняли — ссылка или голос замечание не закроют.
            .holdsScreen(changed)
            .interactiveDismissDisabled(changed)
        }
        .fullScreenCover(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .fullScreenCover(isPresented: $smartCamera) { RemarkCameraView(room: draft.roomID, done: take) }
        .onChange(of: shot) { _, image in
            guard let image else { return }
            shot = nil
            photo = PickedPhoto(image: image, takenAt: Date())
        }
        .sheet(isPresented: $adding) {
            TeamMemberEditor(member: ObjectTeamMember(name: ""), isNew: true) { member in assign(member) }
        }
        .onChange(of: voice.text) { _, text in
            guard !text.isEmpty else { return }
            draft.title = typed.isEmpty ? text : typed + " " + text
        }
    }

    private func load() {
        guard !ready else { return }
        ready = true
        if let editing, let remark = store.objectWorks.remark(editing) {
            draft = RemarkDraft(remark)
        } else {
            let room = roomID ?? (point == nil && store.floorPlans.count == 1 ? store.floorPlans.first?.id : nil)
            draft = store.remarkDraft(in: room != nil || point != nil ? store.acceptancePlace(room) : nil, point: point)
            draft.wall = wall
            guard CameraAccess.ready else { start = draft; return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                if RemarkCameraView.suits(store) { smartCamera = true } else { camera = true }
            }
        }
        start = draft
    }

    /// Снимок с местом: комната, стена и сантиметры уже записаны — осталось сказать, что не так.
    private func take(_ shot: RemarkShot) {
        photo = PickedPhoto(image: shot.image, takenAt: Date())
        if let id = shot.room, let plan = store.floorPlans.first(where: { $0.id == id }) { room(id, plan.name.tr) }
        if let wall = shot.wall { draft.wall = wall }
        draft.spot = shot.spot
        if !shot.place.isEmpty {
            draft.place = shot.place
            found = true
        }
        guard VoiceCommandRecognizer.allowed else { return }
        // Камера ещё закрывается; говорить можно сразу, как видна форма.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if !voice.listening, draft.title == start.title { dictate() }
        }
    }

    // MARK: Фото

    private var picture: some View {
        PhotoPickMenu(pick: { photo = $0 }) {
            ZStack {
                if let photo {
                    Image(uiImage: photo.image).resizable().scaledToFill()
                } else if draft.photo != nil {
                    ProjectPhotoByID(id: draft.photo, maxPixel: 1200)
                } else {
                    Theme.panelRaised
                    VStack(spacing: 8) {
                        Image(systemName: "camera.fill").font(.largeTitle).foregroundStyle(Theme.accent)
                        Text("Сфотографировать").font(.headline).foregroundStyle(Theme.ink)
                        Text("или выбрать из галереи").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
            .frame(height: 220).frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if photo != nil || draft.photo != nil { MaketTag("Переснять", kind: .photo, icon: "camera").padding(10) }
            }
        }
    }

    // MARK: Что не так

    private var what: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Что не так")
            HStack(alignment: .top, spacing: 8) {
                TextField("Например: нет затирки в углу", text: $draft.title, axis: .vertical)
                    .font(.body).lineLimit(1...4).focused($focused)
                    .padding(14).frame(minHeight: 52).fieldSurface(focused: focused)
                Button { Haptics.tap(); dictate() } label: {
                    Image(systemName: voice.listening ? "stop.fill" : "mic.fill").font(.headline)
                        .foregroundStyle(voice.listening ? Theme.onStatus : Theme.ink)
                        .frame(width: 52, height: 52)
                        .background { if voice.listening { MaketPlate().fill(Theme.danger) } }
                        .quietPlate()
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(voice.listening ? "Остановить запись" : "Надиктовать")
            }
            if voice.listening { Text("Говорите, что не так…").font(.subheadline).foregroundStyle(Theme.muted) }
            if let problem = voice.problem { Text(problem).font(.subheadline).foregroundStyle(Theme.danger) }
            TextField("Подробнее для мастера, если нужно", text: $draft.detail, axis: .vertical)
                .font(.body).lineLimit(1...6).padding(14).frame(minHeight: 52).fieldSurface()
        }
    }

    private func dictate() {
        if voice.listening { voice.stop(); return }
        focused = false
        // «Плитка: есть замечание» — заготовка пункта: свои слова встают вместо неё, а не после.
        typed = point != nil && draft.title == start.title ? "" : draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await voice.start() }
    }

    // MARK: Где

    private var place: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Где")
            chips {
                ForEach(store.floorPlans) { plan in
                    chip(plan.name.tr, on: draft.roomID == plan.id) { room(plan.id, plan.name.tr) }
                }
                chip(store.acceptancePlace(nil).name, on: draft.roomID == nil) { room(nil, "") }
            }
            TextField("Место, например: пол у ванны", text: $draft.place).padding(14).frame(minHeight: 52).fieldSurface()
            if found, let wall = draft.wall {
                Label(String(format: "Записала камера: %@".tr, MaketWalls.title(wall)), systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    private func room(_ id: UUID?, _ name: String) {
        if draft.roomID != id { draft.wall = nil; draft.spot = nil }
        draft.roomID = id
        draft.room = name
        // Мастера ещё не выбрали — предложим того, кто работал в этой комнате.
        if isNew, draft.assignee.isEmpty, let worker = store.worker(at: store.acceptancePlace(id)) {
            (draft.assigneeID, draft.assignee) = (worker.id, worker.name)
        }
    }

    // MARK: Насколько важно, кто и когда

    private var weight: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Насколько важно")
            PillSegmented(selection: $draft.severity, segments: Remark.Severity.allCases.map { PillSegment($0.title, value: $0) }, style: .neutral)
            Text(draft.severity.meaning.tr).font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private var who: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Кто исправит")
            chips {
                ForEach(people) { member in
                    chip(member.name, on: draft.assigneeID == member.id) {
                        if draft.assigneeID == member.id { (draft.assigneeID, draft.assignee) = (nil, "") } else { assign(member) }
                    }
                }
                Button { Haptics.tap(); adding = true } label: {
                    Label("Добавить мастера", systemImage: "plus").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 15).frame(minHeight: 44).maketChoice(false)
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
            }
        }
    }

    /// Сначала мастера, потом остальные люди команды.
    private var people: [ObjectTeamMember] {
        let masters = store.masters
        return masters + store.projectTeam.filter { member in !masters.contains { $0.id == member.id } }
    }

    private func assign(_ member: ObjectTeamMember) { (draft.assigneeID, draft.assignee) = (member.id, member.name) }

    private var term: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: hasDue) { Text("Срок").font(.headline).foregroundStyle(Theme.ink) }
            if draft.due != nil {
                DatePicker("Исправить до", selection: due, in: min(draft.due ?? Date(), Calendar.current.startOfDay(for: Date()))..., displayedComponents: .date)
            }
        }
        .padding(16).softCard()
    }

    private var hasDue: Binding<Bool> {
        Binding(get: { draft.due != nil }, set: { on in
            withAnimation(.snappy) { draft.due = on ? Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: Date())) : nil }
        })
    }

    private var due: Binding<Date> { Binding(get: { draft.due ?? Date() }, set: { draft.due = $0 }) }

    // MARK: Низ

    @ViewBuilder private var buttons: some View {
        if isNew, !collects, member != nil {
            PrimaryButton(title: "Сохранить и отправить", icon: "paperplane.fill") { save(sends: true) }
                .disabled(draft.problem != nil)
            if draft.problem == nil {
                MaketLink("Только сохранить", chevron: false) { save(sends: false) }
            }
        } else {
            PrimaryButton(title: "Сохранить", icon: "checkmark") { save(sends: false) }
                .disabled(draft.problem != nil || !isNew && !changed)
        }
        if let problem = draft.problem { MaketDisabledReason(problem) }
    }

    private func save(sends: Bool) {
        voice.stop()
        var saved = draft
        if let photo {
            do {
                saved.photo = try store.addProjectPhoto(photo.image, caption: draft.cleanTitle, roomID: draft.roomID, wall: draft.wall, hidden: nil, takenAt: photo.takenAt)
            } catch {
                HelperCenter.shared.failed(error)
                return
            }
        }
        if let editing {
            store.editRemark(editing, with: saved)
            Haptics.success()
            dismiss()
            return
        }
        let remark = point.map { store.checkPoint($0, ok: false, in: store.acceptancePlace(roomID), draft: saved) } ?? store.addRemark(saved)
        guard let remark else { return }
        Haptics.success()
        dismiss()
        if sends {
            RemarkSender.send([remark.id], store: store)
        } else if !collects {
            UndoCenter.shared.saved(String(format: "Замечание %lld записано".tr, remark.number), button: "Открыть") { AppNavigator.shared.open(.remark(remark.id)) }
        }
    }

    // MARK: Детали

    private func label(_ text: String) -> some View {
        Text(text.tr).maketFont(19, .semibold, relativeTo: .title3).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
    }

    private func chips<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }.padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Экран замечания

/// Замечание: «было» и «стало» под шторкой, подробности, ответ мастера и путь. Снизу — одно главное дело (`Remark.steps`).
struct RemarkDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let remarkID: UUID
    @State private var note = ""
    @State private var editing = false
    @State private var returning: RemarkStep?
    @State private var closing = false
    @State private var closeCamera = false
    @State private var closeLibrary = false
    /// Найти место этого замечания камерой.
    @State private var finding = false
    @State private var closePhoto: UIImage?
    @State private var item: PhotosPickerItem?

    private var remark: Remark? { store.objectWorks.remark(remarkID) }

    var body: some View {
        if let remark {
            content(remark)
        } else {
            MaketEmptyState(symbol: "trash", title: "Замечание удалено", button: "Назад", page: true) { dismiss() }
        }
    }

    private func content(_ remark: Remark) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RemarkCompare(remark: remark)
                if remark.beforePhoto == nil && !remark.isClosed { addBefore(remark) }
                RemarkFixCard(remark: remark) { judged($0) }
                details(remark)
                answer(remark)
                path(remark)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: String(format: "Замечание %lld".tr, remark.number), subtitle: remark.stateTitle.tr, back: { dismiss() }) { menu(remark) }
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { footer(remark) }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Замечание")
        .sheet(isPresented: $editing) { RemarkEditor(editing: remarkID) }
        .sheet(item: $returning) { step in
            RemarkReturnSheet(remark: remark, step: step) { text, photo in giveBack(remark, step: step, note: text, photo: photo) }
        }
        .confirmationDialog("Добавить фото «стало»?", isPresented: $closing, titleVisibility: .visible) { closeButtons } message: {
            Text("Останется в истории замечания и в акте.")
        }
        .fullScreenCover(isPresented: $closeCamera) { CameraCaptureView(image: $closePhoto).ignoresSafeArea() }
        .fullScreenCover(isPresented: $finding) { RemarkFinderView(room: remark.roomID) }
        .photosPicker(isPresented: $closeLibrary, selection: $item, matching: .images)
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                if let photo = await PickedPhoto.load(picked) { close(photo: photo) }
                item = nil
            }
        }
        .onChange(of: closePhoto) { _, image in
            guard let image else { return }
            closePhoto = nil
            close(photo: PickedPhoto(image: image, takenAt: Date()))
        }
    }

    @ViewBuilder private func menu(_ remark: Remark) -> some View {
        Button { editing = true } label: { Label("Изменить", systemImage: "pencil") }
        if !remark.isClosed, !remark.awaitsCheck {
            Button { RemarkSender.send([remarkID], store: store) } label: {
                Label(remark.needsSending ? "Отправить мастеру" : "Отправить ещё раз", systemImage: "paperplane")
            }
            // Показал пальцем на объекте — отправлять незачем.
            if remark.needsSending {
                Button { store.remarksSent([remarkID]) } label: { Label("Мастер уже знает", systemImage: "person.fill.checkmark") }
            }
        }
        Button(role: .destructive) {
            dismiss()
            store.deleteRemark(remarkID)
        } label: { Label("Удалить замечание", systemImage: "trash") }
    }

    // MARK: Что не так

    private func details(_ remark: Remark) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(remark.title).maketFont(22, .semibold, relativeTo: .title2).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            if remark.severity != .fix {
                StatusTag(remark.severity.title, kind: remark.severity == .reject ? .danger : .neutral)
            }
            if !remark.detail.isEmpty {
                Text(remark.detail).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            let spot = [store.roomName(of: remark), remark.place].filter { !$0.isEmpty }.joined(separator: ", ")
            if !spot.isEmpty { fact("mappin.and.ellipse", spot) }
            if remark.wall != nil, remark.roomID != nil, !remark.isClosed, RemarkCameraView.suits(store) {
                Button("Показать место камерой") { finding = true }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
            fact("person", remark.assignee.isEmpty ? "Мастер не выбран".tr : remark.assignee)
            if let due = remark.due {
                fact("calendar", (remark.overdue ? String(format: "срок был %@".tr, due.mwShort) : String(format: "исправить до %@".tr, due.mwShort)), alarm: remark.overdue)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func fact(_ symbol: String, _ text: String, alarm: Bool = false) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol).frame(width: 22) }
            .font(.subheadline.weight(.medium)).foregroundStyle(alarm ? Theme.danger : Theme.muted)
    }

    private func addBefore(_ remark: Remark) -> some View {
        PhotoPickMenu(pick: { photo in
            guard let id = keep(photo, remark, words: "было") else { return }
            var draft = RemarkDraft(remark)
            draft.photo = id
            store.editRemark(remarkID, with: draft)
        }) { MaketButtonFace(title: "Добавить фото", icon: "camera", kind: .second) }
    }

    // MARK: Ответ мастера

    /// Мастер ответил сообщением или словами — ответ и его фото можно записать за него.
    @ViewBuilder private func answer(_ remark: Remark) -> some View {
        if remark.awaitsCheck || remark.isClosed {
            if !remark.fixNote.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(remark.assignee.isEmpty ? "Ответ мастера".tr : remark.assignee).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Text(remark.fixNote).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            }
        } else if !remark.assignee.isEmpty || remark.sentAt != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Мастер уже исправил?").font(.cardTitle).foregroundStyle(Theme.ink)
                Text("Запишите его ответ и фото — замечание перейдёт в «Проверьте».").captionStyle()
                TextField("Что сделал мастер — со слов или из сообщения", text: $note, axis: .vertical)
                    .font(.body).lineLimit(1...4).padding(14).frame(minHeight: 52).fieldSurface()
                MaketButtonRow {
                    PhotoPickMenu(pick: { photo in
                        guard let id = keep(photo, remark, words: "стало") else { return }
                        fixed(photo: id)
                    }) { MaketButtonFace(title: "Фото «стало»", icon: "camera", kind: .second, wide: false) }
                    if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        MaketButton(title: "Записать", primary: false) { fixed(photo: nil) }
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    private func fixed(photo: UUID?) {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        store.changeRemark(remarkID) { $0.fix(photo: photo, note: text) }
        note = ""
        Haptics.success()
    }

    private func keep(_ photo: PickedPhoto, _ remark: Remark, words: String) -> UUID? {
        do {
            return try store.addProjectPhoto(photo.image, caption: String(format: "Замечание %lld".tr, remark.number) + " — " + words.tr, roomID: remark.roomID,
                                             wall: nil, hidden: nil, takenAt: photo.takenAt)
        } catch {
            HelperCenter.shared.failed(error)
            return nil
        }
    }

    // MARK: Путь

    private func path(_ remark: Remark) -> some View {
        let steps = remark.path
        return VStack(alignment: .leading, spacing: 0) {
            Text("Как было").font(.cardTitle).foregroundStyle(Theme.ink).padding(.bottom, 10)
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                RemarkPathRow(step: step, last: index == steps.count - 1, about: about(remark))
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func about(_ remark: Remark) -> String { String(format: "замечание №%1$lld «%2$@»".tr, remark.number, remark.title) }

    // MARK: Кнопки

    @ViewBuilder private func footer(_ remark: Remark) -> some View {
        let steps = remark.steps
        if let main = steps.main { PrimaryButton(title: main.title, icon: icon(main)) { run(main) } }
        if let second = steps.second { MaketButton(title: second.title, icon: icon(second), primary: false, fill: true) { run(second) } }
    }

    private func icon(_ step: RemarkStep) -> String {
        switch step {
        case .send: return "paperplane.fill"
        case .remind: return "bell.fill"
        case .accept, .close: return "checkmark"
        case .giveBack, .reopen: return "arrow.uturn.backward"
        }
    }

    private func run(_ step: RemarkStep) {
        switch step {
        case .send: RemarkSender.send([remarkID], store: store)
        case .remind: RemarkSender.send([remarkID], remind: true, store: store)
        case .accept: accept()
        case .close: closing = true
        case .giveBack, .reopen: returning = step
        }
    }

    /// Два фото сравнили: точно исправлено — замечание закрылось само, «Отменить» вернёт на проверку.
    private func judged(_ verdict: FixVerdict) {
        var closed = false
        store.changeRemark(remarkID) { closed = $0.judge(verdict) }
        guard closed else { Haptics.warning(); return }
        Haptics.success()
        let id = remarkID, object = store.activeProjectID
        UndoCenter.shared.offer("Исправлено — замечание закрылось") { [store] in
            guard store.activeProjectID == object else { return }
            store.changeRemark(id) { $0.undoAccept() }
        }
    }

    /// `was` — каким замечание было до фото «стало»: «Отменить» вернёт его таким же, а не «исправлено, проверьте».
    private func accept(was: Remark? = nil) {
        store.changeRemark(remarkID) { $0.accept() }
        Haptics.success()
        let id = remarkID, object = store.activeProjectID
        UndoCenter.shared.offer("Замечание закрыто") { [store] in
            guard store.activeProjectID == object else { return }
            store.changeRemark(id) { now in
                guard now.isClosed else { return }
                if let was { now = was } else { now.undoAccept() }
            }
        }
    }

    @ViewBuilder private var closeButtons: some View {
        if CameraAccess.ready { Button("Снять «стало»") { closeCamera = true } }
        Button("Фото из галереи") { closeLibrary = true }
        Button("Закрыть без фото") { accept() }
        Button("Отмена", role: .cancel) {}
    }

    private func close(photo: PickedPhoto) {
        guard let remark, let id = keep(photo, remark, words: "стало") else { return }
        store.changeRemark(remarkID) { $0.fix(photo: id) }
        accept(was: remark)
    }

    private func giveBack(_ remark: Remark, step: RemarkStep, note: String, photo: PickedPhoto?) {
        let shot = photo.flatMap { keep($0, remark, words: "не принято") }
        store.changeRemark(remarkID) { $0.giveBack(note: note, photo: shot) }
        if step == .giveBack { RemarkSender.send([remarkID], store: store) } else { Haptics.success() }
    }
}

extension RemarkStep: Identifiable { var id: String { rawValue } }

/// Строка пути замечания: когда, что сказали и с какими фото — возвраты с их снимками не пропадают.
private struct RemarkPathRow: View {
    let step: Remark.PathStep
    let last: Bool
    let about: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle().fill(step.date == nil ? Color.clear : Theme.fill).frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(step.date == nil ? Theme.muted : Theme.fill, lineWidth: 2.5))
                if !last { Rectangle().fill(Theme.track).frame(width: 2).frame(maxHeight: .infinity) }
            }
            .padding(.top, 4)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(step.date == nil ? Theme.muted : Theme.ink)
                Text(step.date.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? "сейчас".tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
                if !step.note.isEmpty { Text(step.note).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true) }
                let photos = (step.photo.map { [$0] } ?? []) + step.more
                if !photos.isEmpty { WorksPhotos(ids: photos, columns: 4, height: 62, about: about).padding(.top, 2) }
            }
            .padding(.bottom, last ? 0 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// «Что снова не так»: слова и фото хозяина — «Вернуть и отправить».
private struct RemarkReturnSheet: View {
    @Environment(\.dismiss) private var dismiss
    let remark: Remark
    let step: RemarkStep
    let done: (String, PickedPhoto?) -> Void
    @State private var text = ""
    @State private var photo: PickedPhoto?

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: step == .giveBack ? "Вернуть мастеру" : "Вернуть в работу")
                Text("Что снова не так").font(.cardTitle).foregroundStyle(Theme.ink)
                TextField("Например: затирка опять отстаёт", text: $text, axis: .vertical)
                    .lineLimit(2...5).padding(14).fieldSurface()
                PhotoPickMenu(pick: { photo = $0 }) {
                    if let photo {
                        Image(uiImage: photo.image).resizable().scaledToFill().frame(height: 160).frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                    } else {
                        MaketButtonFace(title: "Добавить фото", icon: "camera", kind: .second)
                    }
                }
                PrimaryButton(title: step == .giveBack ? "Вернуть и отправить" : "Вернуть в работу", icon: "arrow.uturn.backward") {
                    dismiss()
                    done(clean, photo)
                }
                .disabled(clean.isEmpty && photo == nil)
                if clean.isEmpty && photo == nil { MaketDisabledReason("Напишите или снимите, что не так") }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .holdsScreen(!clean.isEmpty || photo != nil)
    }
}

// MARK: Было и стало

/// «Было» слева, «стало» справа: шторку двигают пальцем, «Во весь экран» — оба снимка рядом.
struct RemarkCompare: View {
    let remark: Remark
    @State private var split: CGFloat = 0.5
    @State private var full = false

    private var about: String { String(format: "замечание №%1$lld «%2$@»".tr, remark.number, remark.title) }

    var body: some View {
        if let before = remark.beforePhoto, let after = remark.afterPhoto {
            curtain(before, after)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Было и стало"))
                .accessibilityHint(Text("Во весь экран"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { full = true }
                .overlay(alignment: .bottomTrailing) {
                    Button { Haptics.tap(); full = true } label: {
                        Label("Во весь экран", systemImage: "arrow.up.left.and.arrow.down.right").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.onScene).padding(.horizontal, 14).frame(minHeight: 44)
                            .background(Theme.photoTag, in: MaketPlate())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .padding(10)
                }
                .fullScreenCover(isPresented: $full) { RemarkCompareScreen(before: before, after: after, about: about) }
        } else if let only = remark.beforePhoto ?? remark.afterPhoto {
            WorksPhotos(ids: [only], columns: 1, height: 280, about: about)
        }
    }

    private func curtain(_ before: UUID, _ after: UUID) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                ProjectPhotoByID(id: after, maxPixel: 1400, about: about).frame(width: width, height: proxy.size.height).clipped()
                ProjectPhotoByID(id: before, maxPixel: 1400, about: about).frame(width: width, height: proxy.size.height).clipped()
                    .mask(alignment: .leading) { Rectangle().frame(width: width * split) }
                Rectangle().fill(Theme.onScene).frame(width: 3).offset(x: width * split - 1.5)
                Image(systemName: "arrow.left.and.right").font(.headline.weight(.semibold)).foregroundStyle(Theme.Day.ink)
                    .frame(width: 48, height: 48).background(Theme.onScene, in: MaketPlate())
                    .offset(x: width * split - 24)
            }
            .overlay(alignment: .topLeading) { tag("Было", remark.createdAt) }
            .overlay(alignment: .topTrailing) { tag("Стало", remark.fixedAt) }
            .contentShape(Rectangle())
            // Только вбок: вертикальное движение листает экран.
            .gesture(DragGesture(minimumDistance: 8).onChanged { value in
                split = min(max(value.location.x / max(width, 1), 0.05), 0.95)
            })
        }
    }

    private func tag(_ word: String, _ date: Date?) -> some View {
        MaketTag([word.tr, date.map(WorksWaiting.day)].compactMap { $0 }.joined(separator: " · "), kind: .photo, large: true).padding(10)
    }
}

/// Два снимка сразу: щипок и движение — у обоих вместе, чтобы сравнивать одно и то же место.
private struct RemarkCompareScreen: View {
    @Environment(\.dismiss) private var dismiss
    let before: UUID
    let after: UUID
    let about: String
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var from: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { box in
                let wide = box.size.width > box.size.height
                let layout = wide ? AnyLayout(HStackLayout(spacing: 3)) : AnyLayout(VStackLayout(spacing: 3))
                layout {
                    side(before, "Было")
                    side(after, "Стало")
                }
            }
            .background(Color.black)
            .contentShape(Rectangle())
            .gesture(zoom.simultaneously(with: move))
            .onTapGesture(count: 2) { withAnimation(.snappy) { reset(scale > 1 ? 1 : 2.5) } }
            .ignoresSafeArea()
            // Крестик — внутри безопасной области: под «островком» его не нажать.
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }.padding(16)
        }
        .statusBarHidden()
    }

    private func side(_ id: UUID, _ word: String) -> some View {
        ProjectPhotoByID(id: id, maxPixel: 2400, about: about, fits: true)
            .scaleEffect(scale).offset(offset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(alignment: .bottomLeading) { MaketTag(word, kind: .photo, large: true).padding(16) }
    }

    private var zoom: some Gesture {
        MagnifyGesture().onChanged { scale = min(max(base * $0.magnification, 1), 6) }
            .onEnded { _ in base = scale; if scale <= 1 { withAnimation(.snappy) { reset(1) } } }
    }

    private var move: some Gesture {
        DragGesture().onChanged { value in
            guard scale > 1 else { return }
            offset = CGSize(width: from.width + value.translation.width, height: from.height + value.translation.height)
        }
        .onEnded { _ in from = offset }
    }

    private func reset(_ to: CGFloat) { scale = to; base = to; offset = .zero; from = .zero }
}

// MARK: - Снимки объекта

/// Фото объекта по id (фото появляется, когда файл записан).
struct ProjectPhotoByID: View {
    @EnvironmentObject private var store: AppStore
    let id: UUID?
    var maxPixel: CGFloat = 900
    /// О чём снимок: «замечание №3 «Скол плитки»» — для «Попросить прислать», когда снимок на другом iPhone.
    var about = ""
    /// Снимок целиком, а не обрезанный по рамке.
    var fits = false

    var body: some View {
        if let id, let photo = store.projectPhotos.first(where: { $0.id == id }) {
            if fits { WholePhoto(url: store.projectPhotoURL(photo), maxPixel: maxPixel) } else { LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: maxPixel) }
        } else if id != nil {
            MissingPhotoView(about: about)
        } else {
            ZStack {
                Theme.panelRaised
                Image(systemName: "photo").font(.title2).foregroundStyle(Theme.faint)
            }
        }
    }
}

/// Снимок целиком — для просмотра двух рядом.
private struct WholePhoto: View {
    let url: URL?
    let maxPixel: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit() } else { ProgressView().tint(Theme.onScene) }
        }
        .task(id: url) {
            guard let url else { return }
            let side = maxPixel
            image = await Task.detached { UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: WholePhoto.fit(url, side: side)) ?? UIImage(contentsOfFile: url.path) }.value
        }
    }

    nonisolated private static func fit(_ url: URL, side: CGFloat) -> CGSize {
        let size = UIImage(contentsOfFile: url.path)?.size ?? CGSize(width: side, height: side)
        let k = min(1, side / max(size.width, size.height, 1))
        return CGSize(width: size.width * k, height: size.height * k)
    }
}

/// Снимки рядом: касание любого — во весь экран, листать — по этому же набору. Не поместились — «+3» на последнем.
struct WorksPhotos: View {
    @EnvironmentObject private var store: AppStore
    let ids: [UUID]
    var columns = 4
    var height: CGFloat = 84
    /// nil — показать все.
    var limit: Int?
    var about = ""
    @State private var shown: PhotoOnScreen?

    var body: some View {
        let count = limit.map { min($0, ids.count) } ?? ids.count
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(Array(ids.prefix(count).enumerated()), id: \.offset) { index, id in
                cell(id, index: index, more: index == count - 1 ? ids.count - count : 0)
            }
        }
        .photoViewer($shown, among: ids)
    }

    @ViewBuilder private func cell(_ id: UUID, index: Int, more: Int) -> some View {
        let here = store.projectPhotos.contains { $0.id == id }
        let face = Color.clear.frame(maxWidth: .infinity).frame(height: height)
            .overlay { ProjectPhotoByID(id: id, maxPixel: columns == 1 ? 1400 : 500, about: columns == 1 ? about : "") }
            .overlay { if more > 0 { moreMark(more) } }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            .contentShape(Rectangle())
        if here {
            Button { Haptics.tap(); shown = PhotoOnScreen(id: id) } label: { face }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityLabel(Text(spoken(id, index: index)))
        } else {
            face
        }
    }

    private func moreMark(_ count: Int) -> some View {
        ZStack {
            Theme.darkGlass
            Text(verbatim: "+\(count)").font(.title3.weight(.semibold)).foregroundStyle(Theme.onScene)
        }
    }

    private func spoken(_ id: UUID, index: Int) -> String {
        let place = String(format: "Фото %lld из %lld".tr, index + 1, ids.count)
        let caption = store.projectPhotos.first { $0.id == id }?.caption ?? ""
        return caption.isEmpty ? place : place + ", " + caption
    }
}

struct PhotoOnScreen: Identifiable { let id: UUID }

extension View {
    /// Просмотр снимка раздела «Файлы» — с этим же набором.
    func photoViewer(_ shown: Binding<PhotoOnScreen?>, among ids: [UUID]) -> some View { modifier(WorksPhotoViewer(shown: shown, ids: ids)) }
}

private struct WorksPhotoViewer: ViewModifier {
    @Binding var shown: PhotoOnScreen?
    let ids: [UUID]

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $shown) { MaketPhotoViewer(photoID: $0.id, among: ids) }
    }
}

/// Камера есть и не запрещена: иначе вместо неё — форма, а не чёрный экран.
@MainActor enum CameraAccess {
    static var ready: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) && !MaketCamera.blocked }
}

/// «Настройки» iPhone: страница приложения (камера, геопозиция) или сразу его уведомления.
@MainActor enum PhoneSettings {
    static func app() { open(UIApplication.openSettingsURLString) }
    static func notifications() { open(UIApplication.openNotificationSettingsURLString) }

    private static func open(_ address: String) {
        if let url = URL(string: address) { UIApplication.shared.open(url) }
    }
}

extension PickedPhoto {
    /// Выбранное из галереи — с датой съёмки, если она в снимке есть; не открылось — скажем об этом.
    @MainActor static func load(_ item: PhotosPickerItem) async -> PickedPhoto? {
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw ProjectPhotoError.encoding }
            return PickedPhoto(image: image, takenAt: PhotoDate.of(data))
        } catch {
            HelperCenter.shared.failed(error)
            return nil
        }
    }
}

/// Кнопка своего вида с меню «Снять · Из галереи»: выбор снимка — общий (`SourcePicker.swift`), с подсказкой, если камера выключена.
struct PhotoPickMenu<Label: View>: View {
    var pick: (PickedPhoto) -> Void
    @ViewBuilder var label: () -> Label
    @State private var source: PhotoSource?

    var body: some View {
        Menu { PhotoSourceItems(source: $source) } label: { label() }
            .photoSource($source) { photos in
                if let first = photos.first { pick(first) }
            }
    }
}

import SwiftUI
import UIKit

// MARK: - Открыть результат: плашка готового, касание уведомления, карточка на экране блокировки
//
// Адрес (Core/ResultAddress.swift) → сам результат: эта смета, эта картинка, этот платёж. Если экран приложения свободен —
// обычным переходом или окном приложения; если поверх уже что‑то открыто (студия, прогулка) — окном над ним: закрыли —
// вернулись туда, где были. Показать нечего — false, и TaskCenter честно ведёт в раздел. Новый вид результата: место в
// ResultAddress.Place, строка в `exists` и в `ResultScreen`.

@MainActor enum ResultOpener {
    private static var store: AppStore { .main() }

    // MARK: Есть ли что открыть

    /// Файл не удалён, комната, платёж или задача на месте. Картинки не читает.
    static func exists(_ address: ResultAddress) -> Bool {
        let key = address.id ?? "", id = UUID(uuidString: key)
        switch address.place {
        case .estimate: return UserDataPaths.exists(.docEstimate, key: key)
        case .file: return UserDataPaths.exists(.myFile, key: key)
        case .render: return lastRender(key) != nil
        case .roomLook: return UserDataPaths.exists(.roomLook, key: key)
        case .presentation: return id.flatMap(presentation) != nil || presentationPicture(id) != nil
        case .design: return id.flatMap(owner(ofPlan:)) != nil
        case .film: return CineWalkStore.ready(key) || PhotoTourStore.exists(key)
        case .walk: return UserDataPaths.exists(.live360, key: key) && walk(key) != nil
        // Дом в 360° собирается заново только своим экраном: он открывается, пока приложение помнит, откуда запускали.
        case .house: return PhotoTourStore.exists(key)
        case .planImage: return address.object.map(PlanImageDraft.exists) ?? false
        case .answer: return PaidAnswers.shared.ticket(key)?.state == .answered
        case .payment, .shopping: return address.object == nil || workspace(address.object) != nil
        case .task: return id.flatMap(owner(ofTask:)) != nil
        case .work, .remark, .report, .act: return id.flatMap { owner(ofRecord: $0, address.place) } != nil
        case .photos: return address.object == nil || workspace(address.object) != nil
        case .houseScans, .ticket, .priceRequest, .process, .section: return true
        }
    }

    // MARK: Открыть

    /// false — результата больше нет.
    @discardableResult
    static func open(_ wanted: ResultAddress) -> Bool {
        guard exists(wanted) else { return false }
        // Вернулись по уведомлению, а нужный экран и так открыт: второй такой же поверх него не нужен.
        if ShownResults.isOnTop(wanted) { return true }
        var address = wanted
        // График переписали после того, как поставили напоминание: этого платежа нет — открываем все.
        if address.place == .payment, !hasStage(address) { address.id = nil }
        switch address.place {
        case .process: return address.id.map { TaskCenter.shared.showDetail($0) } ?? false
        case .section:
            TaskCenter.shared.openKind?(address.id ?? "")
            return true
        case .answer: return openAnswer(address.id ?? "")
        case .design where isRootFree:
            guard let plan = address.id.flatMap(UUID.init(uuidString:)), let object = owner(ofPlan: plan) else { return false }
            store.selectProject(object)
            store.planToOpen = plan
            return true
        case .shopping where isRootFree:
            select(address.object)
            MoneyHubSection.shopping.open(in: store)
            return true
        case .payment where isRootFree && address.id == nil:
            select(address.object)
            MoneyHubSection.payments.open(in: store)
            return true
        default: return present(address)
        }
    }

    /// Ответ, который ждёт своего экрана: открыть функцию, для которой его просили.
    private static func openAnswer(_ id: String) -> Bool {
        let features: [String: String] = ["quote": "quoteCheck", "receipt": "receipt", "room_size": "photoRoom", "count_result": "count",
                                          "defects": "acceptance"]
        guard let ticket = PaidAnswers.shared.ticket(id) else { return false }
        select(ticket.owner.object)
        if let feature = ticket.tool.flatMap({ features[$0] }) {
            HelperCenter.shared.openFeature(feature)
        } else if let plan = ticket.owner.plan, let object = owner(ofPlan: plan) {
            store.selectProject(object)
            store.planToOpen = plan
        } else {
            return false
        }
        return true
    }

    /// Поверх вкладок ничего не открыто.
    private static var isRootFree: Bool { AssistantOverlay.shared.appTopController()?.presentingViewController == nil }

    private static func hasStage(_ address: ResultAddress) -> Bool {
        workspace(address.object)?.paymentStages?.contains { $0.id.uuidString == address.id } ?? false
    }

    private static func select(_ object: UUID?) {
        if let object, workspace(object) != nil { store.selectProject(object) }
    }

    private static func present(_ address: ResultAddress) -> Bool {
        let before = store.activeProjectID
        select(home(address))
        if isRootFree {
            TaskCenter.shared.presented = .result(address)
            return true
        }
        let opened = store.activeProjectID
        TopScreen.present {
            let screen = ResultScreen(address: address).environmentObject(store).tint(Theme.accent).foregroundStyle(Theme.ink).appearanceRoot()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            let host = ResultHost(rootView: screen)
            host.modalPresentationStyle = .fullScreen
            host.overrideUserInterfaceStyle = AppearanceCenter.shared.interfaceStyle
            // Под окном — студия или прогулка прежнего объекта: закрыли — он снова открыт. Выбрали другой сами — его и оставляем.
            host.closed = { if let before, before != opened, store.activeProjectID == opened { store.selectProject(before) } }
            return host
        }
        return true
    }

    /// Самой вещи уже нет — раздел, где она была: «Работы» или место, где делают такое (`TaskCenter.openKind`).
    static func openSection(of address: ResultAddress) {
        switch address.place {
        case .work, .remark, .report, .act, .task, .photos:
            select(address.object)
            store.tab = 3
        case .estimate, .payment, .shopping: TaskCenter.shared.openKind?("smeta")
        default: TaskCenter.shared.openKind?("render")
        }
    }

    /// Не получилось — открывать нечего: вести туда, где это запускали и можно повторить (комната, «Сметы»).
    static func origin(_ address: ResultAddress) -> ResultAddress? {
        let id = address.id.flatMap(UUID.init(uuidString:))
        switch address.place {
        case .render, .presentation:
            let plan = allPlans.joined().first { plan in plan.proposals.contains { $0.id == id } }
            return plan.map { ResultAddress(.design, id: $0.id.uuidString) }
        case .roomLook: return ResultAddress(.design, id: address.id)
        case .estimate: return ResultAddress(.section, id: "smeta")
        case .film, .walk, .house, .file, .answer: return nil
        default: return address
        }
    }

    // MARK: Где лежит

    /// В чьём объекте открывать: платёж, задача, комната и записи «Работ» живут в своём, а их экран читает открытый.
    private static func home(_ address: ResultAddress) -> UUID? {
        guard let id = address.id.flatMap(UUID.init(uuidString:)) else { return address.object }
        switch address.place {
        case .task: return owner(ofTask: id)
        case .design: return owner(ofPlan: id)
        case .work, .remark, .report, .act: return owner(ofRecord: id, address.place)
        default: return address.object
        }
    }

    private static func workspace(_ id: UUID?) -> ProjectWorkspace? { store.projectWorkspaces.first { $0.id == id } }

    /// Объект, в котором эта комната (открытый — первым).
    static func owner(ofPlan id: UUID) -> UUID? {
        if let active = store.activeProjectID, store.floorPlans.contains(where: { $0.id == id }) { return active }
        return store.projectWorkspaces.first { $0.floorPlans.contains { $0.id == id } }?.id
    }

    private static func owner(ofTask id: UUID) -> UUID? {
        if let active = store.activeProjectID, store.projectTasks.contains(where: { $0.id == id }) { return active }
        return store.projectWorkspaces.first { $0.tasks.contains { $0.id == id } }?.id
    }

    private static func owner(ofRecord id: UUID, _ place: ResultAddress.Place) -> UUID? {
        func has(_ works: ObjectWorks?) -> Bool {
            guard let works else { return false }
            switch place {
            case .work: return works.schedule.contains { $0.id == id }
            case .remark: return works.remarks.contains { $0.id == id }
            case .report: return works.reports.contains { $0.id == id }
            default: return works.acts.contains { $0.id == id }
            }
        }
        return store.projectWorkspaces.first { has($0.works) }?.id
    }

    /// Все комнаты всех объектов: результат мог остаться в объекте, который сейчас не открыт.
    private static var allPlans: [[FloorPlan]] {
        [store.floorPlans] + store.projectWorkspaces.filter { $0.id != store.activeProjectID }.map(\.floorPlans)
    }

    static func file(_ key: String) -> MyFiles.Item? {
        guard let section = MyFiles.Section(rawValue: MyFileKey.section(key)), UserDataPaths.exists(.myFile, key: key),
              let url = UserDataPaths.paths(.myFile, key: key).first else { return nil }
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        return MyFiles.Item(url: url, section: section, date: date)
    }

    /// Последний рендер варианта (имена файлов — по времени).
    private static func lastRender(_ proposal: String) -> URL? {
        guard let folder = UserDataPaths.paths(.studioRender, key: proposal).first,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        return names.filter { $0.hasSuffix(".jpg") }.max().map { folder.appendingPathComponent($0) }
    }

    /// Картинка и название её комнаты.
    static func picture(_ address: ResultAddress) -> (image: UIImage, title: String)? {
        let key = address.id ?? "", id = UUID(uuidString: key)
        let url: URL?
        switch address.place {
        case .roomLook: url = UserDataPaths.paths(.roomLook, key: key).first
        case .presentation: url = presentationPicture(id)
        default: url = lastRender(key)
        }
        guard let url, let image = UIImage(contentsOfFile: url.path) else { return nil }
        let plan = allPlans.joined().first { plan in plan.id == id || plan.proposals.contains { $0.id == id } }
        return (image, plan?.name ?? "Рендер".tr)
    }

    static func presentation(_ proposal: UUID) -> (url: URL, title: String)? {
        for plan in allPlans.joined() {
            guard let saved = plan.proposals.first(where: { $0.id == proposal })?.presentation else { continue }
            return store.presentationFile(saved, saved.pdf).map { ($0, plan.name) }
        }
        return nil
    }

    /// PDF ещё не собран (или больше не собирается) — первая картинка варианта.
    private static func presentationPicture(_ proposal: UUID?) -> URL? {
        let saved = allPlans.joined().lazy.flatMap(\.proposals).first { $0.id == proposal }?.presentation
        return saved.flatMap { saved in saved.pictures.first.flatMap { store.presentationFile(saved, $0.file) } }
    }

    /// Прогулка по её ключу: ключ считается из комнат, поэтому ищем раскладку с таким же.
    static func walk(_ key: String) -> (map: WalkMap, title: String)? {
        for plans in allPlans {
            for layout in DataDeletionCenter.layouts(plans) where Live360Store.key(rooms: layout.rooms.map(\.plan)) == key {
                let first = layout.rooms.first
                let title = layout.rooms.count == 1 ? first?.name : first?.plan.apartmentName ?? first?.name
                return (WalkMap(layout: layout), title ?? "Прогулка".tr)
            }
        }
        return nil
    }
}

// MARK: - Окно поверх того, что открыто

/// Меню, вопрос или лист, из которого попросили окно, ещё закрывается, а пока экран занят, iOS новое молча не показывает: ждём.
@MainActor enum TopScreen {
    static func present(_ screen: @escaping @MainActor () -> UIViewController) {
        Task {
            for _ in 0..<60 {
                if let top = AssistantOverlay.shared.appTopController(), top.presentedViewController == nil, !top.isBeingPresented {
                    top.present(screen(), animated: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

/// Окно результата: сообщает, когда его закрыли, а не просто накрыли другим.
private final class ResultHost<Content: View>: UIHostingController<Content> {
    var closed: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed else { return }
        closed?()
        closed = nil
    }
}

// MARK: - Экран результата поверх приложения

/// Тот же экран, что в своём разделе, и кнопка «Закрыть», если своей у него нет.
struct ResultScreen: View {
    let address: ResultAddress
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: Loaded?

    /// Читается один раз при открытии, а не при каждой перерисовке.
    private enum Loaded {
        case file(MyFiles.Item)
        case picture(UIImage, String)
        case document(URL, String)
        case film(URL?, CineTrack?, [PhotoTourFrame], String)
        case walk(WalkMap, String)
        case page
        case gone
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if let loaded { content(loaded) } else { ProgressView() }
        }
        .onAppear { if loaded == nil { loaded = load() } }
        .showsResult(address)
    }

    private var key: String { address.id ?? "" }
    private var id: UUID { UUID(uuidString: key) ?? UUID() }

    private func load() -> Loaded {
        switch address.place {
        case .file: return ResultOpener.file(key).map { .file($0) } ?? .gone
        case .render, .roomLook: return ResultOpener.picture(address).map { .picture($0.image, $0.title) } ?? .gone
        case .presentation:
            if let file = ResultOpener.presentation(id) { return .document(file.url, file.title) }
            return ResultOpener.picture(address).map { .picture($0.image, $0.title) } ?? .gone
        case .walk: return ResultOpener.walk(key).map { .walk($0.map, $0.title) } ?? .gone
        case .film, .house:
            let frames = PhotoTourStore.load(key) ?? []
            let video = address.place == .film && CineWalkStore.ready(key) ? CineWalkStore.video(key) : nil
            guard video != nil || !frames.isEmpty else { return .gone }
            let title = PhotoTourStore.saved().first { $0.key == key }?.title
            return .film(video, CineWalkStore.track(key), frames, title ?? (address.place == .house ? "Дом" : "Прогулка").tr)
        case .estimate, .design, .planImage, .payment, .task, .shopping, .houseScans, .ticket, .work, .remark, .report, .act, .priceRequest,
             .photos: return .page
        case .answer, .process, .section: return .gone
        }
    }

    @ViewBuilder private func content(_ loaded: Loaded) -> some View {
        switch loaded {
        case .file(let item): MyFileViewer(item: item)
        case .picture(let image, let title): MaketImageViewer(image: image, title: title)
        case .document(let url, let title): document(url, title)
        case .film(let video, let track, let frames, let title):
            if let video {
                CineWalkScreen(video: video, track: track, map: nil, frames: frames, title: title, key: key, exterior: false)
            } else {
                PhotoTourScreen(frames: frames, map: nil, title: title)
            }
        case .walk(let map, let title): WalkthroughView(map: map, bodies: nil, title: title)
        case .page: page
        case .gone: closable { ContentUnavailableView("Результат удалён", systemImage: "trash") }
        }
    }

    @ViewBuilder private var page: some View {
        switch address.place {
        case .estimate: closable { DocEstimateResultLoader(id: key) }
        case .design: closable { FloorPlanDetailView(planID: id) }
        case .planImage: closable { PlanFromImageView() }
        case .payment: closable { if address.id == nil { PaymentsMaketView() } else { PaymentDetailView(stageID: id) } }
        case .shopping: closable { PurchaseMaketView() }
        case .houseScans: HouseScansView()
        case .ticket: closable { SupportTicketView(ticketID: key) }
        case .priceRequest: closable { TenderDetailView(tenderID: key) }
        case .photos: closable { ObjectMediaView() }
        case .work, .remark, .report, .act: closable { record }
        case .task: ResultTaskEditor(id: id)
        default: EmptyView()
        }
    }

    @ViewBuilder private var record: some View {
        switch address.place {
        case .work: WorkItemDetailView(itemID: id)
        case .remark: RemarkDetailView(remarkID: id)
        case .report: DailyReportView(reportID: id)
        default: AcceptanceActView(actID: id)
        }
    }

    private func document(_ url: URL, _ title: String) -> some View {
        closable {
            DrawingPDFView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(Text(verbatim: title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel(Text("Отправить"))
                    }
                }
        }
    }

    private func closable<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
    }
}

/// Задача, открытая из напоминания: тот же редактор, что в «Задачах».
private struct ResultTaskEditor: View {
    let id: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let task = store.projectTasks.first(where: { $0.id == id }) {
            ProjectTaskEditor(task: task, shared: store.activeProjectID.flatMap { ObjectSync.code($0) } != nil, objectName: store.projectDisplayName,
                              onSave: { save($0) }, onDelete: { store.deleteTask(id) })
        } else {
            NavigationStack {
                ContentUnavailableView("Задача удалена", systemImage: "trash")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            }
        }
    }

    private func save(_ task: ProjectTask) {
        guard let index = store.projectTasks.firstIndex(where: { $0.id == task.id }) else { return }
        store.projectTasks[index] = task
        Haptics.success()
    }
}

// MARK: - «Этот результат уже на экране»

extension View {
    /// Экран показывает этот результат сам: готовое не выносится на плашку, а уведомление о нём снимается. Считается, только
    /// пока экран правда виден: поверх открыли лист или студию — о готовом скажет плашка. Комната —
    /// `ResultAddress(.design, id: комната)`: ей засчитывается любой её вариант. nil — показывать пока нечего.
    func showsResult(_ address: ResultAddress?) -> some View {
        background { ResultMark(address: address).accessibilityHidden(true) }
    }
}

private struct ResultMark: UIViewRepresentable {
    let address: ResultAddress?

    func makeUIView(context: Context) -> ResultMarkView {
        let view = ResultMarkView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: ResultMarkView, context: Context) { uiView.address = address }
}

/// Метка на экране с результатом (как у кнопок, над которыми встаёт шар Ники).
final class ResultMarkView: UIView {
    var address: ResultAddress?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { ShownResults.remove(self) } else { ShownResults.add(self) }
    }
}

/// Какие результаты человек видит прямо сейчас.
@MainActor enum ShownResults {
    private struct Mark { weak var view: ResultMarkView? }
    private static var marks: [Mark] = []

    static func add(_ view: ResultMarkView) {
        remove(view)
        marks.append(Mark(view: view))
    }

    static func remove(_ view: ResultMarkView) { marks.removeAll { $0.view == nil || $0.view === view } }

    static func shows(_ address: ResultAddress?) -> Bool { UIApplication.shared.applicationState == .active && isOnTop(address) }

    /// Экран с этим результатом — верхний, даже если приложение только возвращается на экран.
    static func isOnTop(_ address: ResultAddress?) -> Bool {
        guard address != nil, !marks.isEmpty, let top = AssistantOverlay.shared.appTopController() else { return false }
        return marks.contains { mark in
            guard let view = mark.view, view.address?.covers(address) == true else { return false }
            return AssistantOrbRegistry.visibleFrame(view, in: top) != nil
        }
    }
}

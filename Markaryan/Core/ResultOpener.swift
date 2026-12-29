import SwiftUI
import UIKit

// MARK: - Открыть результат: плашка готового, касание уведомления, карточка на экране блокировки
//
// Адрес (Core/ResultAddress.swift) → сам результат: эта смета, эта комната, этот платёж. Есть своё место (AppPlace) — открывает
// навигатор: сам закроет лишнее и дождётся занятого экрана. Своего места нет (картинка, PDF, ролик, прогулка) — окном поверх
// того, что открыто: закрыли — вернулись туда, где были. Показать нечего — false, и TaskCenter честно ведёт в раздел. Новый
// вид результата: место в ResultAddress.Place, строка в `exists` и в `place` (или в `ResultScreen`).

@MainActor enum ResultOpener {
    private static var store: AppStore { .main() }

    // MARK: Есть ли что открыть

    /// Файл не удалён, комната, платёж или задача на месте. Картинки не читает.
    static func exists(_ address: ResultAddress) -> Bool {
        let key = address.id ?? "", id = UUID(uuidString: key)
        // Объект в «Удалённом»: открыли бы его — человек работал бы в том, что скоро сотрётся.
        if let object = home(address), MaketObjectArchive.shared.isTrashed(object) { return false }
        switch address.place {
        case .estimate: return UserDataPaths.exists(.docEstimate, key: key)
        case .file: return UserDataPaths.exists(.myFile, key: key)
        case .saved: return UserDataPaths.exists(UserDataKind(rawValue: String(key.prefix { $0 != ":" })) ?? .savedResult, key: String(key.drop { $0 != ":" }.dropFirst()))
        case .render: return lastRender(key) != nil
        case .roomLook: return id.flatMap { UserDataPaths.roomPicture($0) } != nil
        case .presentation: return id.flatMap(presentation) != nil || presentationPicture(id) != nil
        case .photoDesign: return id.flatMap(PhotoDesignLibrary.record) != nil
        case .design: return id.flatMap(owner(ofPlan:)) != nil
        case .film: return CineWalkStore.ready(key) || PhotoTourStore.exists(key)
        case .walk: return UserDataPaths.exists(.live360, key: key) && walk(key) != nil
        // Дом в 360° собирается заново только своим экраном: он открывается, пока приложение помнит, откуда запускали.
        case .house: return PhotoTourStore.exists(key)
        case .planImage: return address.object.map(PlanImageDraft.exists) ?? false
        case .answer: return PaidAnswers.shared.ticket(key)?.state == .answered
        case .payment, .shopping: return address.object == nil || workspace(address.object) != nil
        // Закупка есть и без объекта — у неё свой номер.
        case .shops: return address.object == nil || address.object == AppStore.looseWorkID || workspace(address.object) != nil
        case .task: return id.flatMap(owner(ofTask:)) != nil
        case .work, .remark, .report, .act: return id.flatMap { owner(ofRecord: $0, address.place) } != nil
        case .photos, .screen: return address.object == nil || workspace(address.object) != nil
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
        // В архиве правок не видно ни на одном экране: сначала вернуть его оттуда.
        if let object = home(address), object != store.activeProjectID, MaketObjectArchive.shared.contains(object) {
            AppNavigator.shared.go(.archive)
            return true
        }
        if let place = place(address) {
            go(place, object: home(address))
        } else if address.place == .photoDesign, let id = address.id.flatMap(UUID.init(uuidString:)) {
            PhotoDesignCenter.open(id)
        } else if address.place == .answer {
            return false
        } else {
            present(address)
        }
        return true
    }

    /// Место приложения, где лежит результат. nil — своего пока нет: окном поверх того, что открыто. Появится страница файла,
    /// задачи или списка домов — строка здесь, а из `ResultScreen` её убрать.
    private static func place(_ address: ResultAddress) -> AppPlace? {
        let key = address.id ?? "", id = UUID(uuidString: key)
        switch address.place {
        case .estimate: return .savedEstimate(key)
        case .design: return id.map { .room($0, .design) }
        case .planImage: return .planPhoto
        case .saved: return .file(key)
        case .payment: return id.map { .payment($0) } ?? .payments
        case .shopping: return .shopping
        case .shops: return .compareShops
        case .work: return id.map { .work($0) }
        case .remark: return id.map { .remark($0) }
        case .report: return id.map { .report($0) }
        case .act: return id.map { .act($0) }
        case .photos: return .files
        case .priceRequest: return .priceRequest(key)
        case .ticket: return .ticket(key)
        case .houseScans: return address.id.map { .house($0) } ?? .houseOutside
        case .process: return .process(key)
        case .screen: return address.screen
        case .section: return key == "smeta" ? .estimate : .pictures
        case .answer: return answerPlace(key)
        case .task: return id.map { .task($0) }
        case .file, .render, .roomLook, .presentation, .photoDesign, .film, .walk, .house: return nil
        }
    }

    /// Обратно: что показывает открытое место. Пока оно на экране, об этом же не говорят плашкой и уведомлением. Комната и «План
    /// по картинке» отмечаются сами — когда им уже есть что показать.
    static func address(of place: AppPlace?) -> ResultAddress? {
        let object = store.activeProjectID
        switch place {
        case .savedEstimate(let id): return ResultAddress(.estimate, id: id)
        case .file(let key): return ResultAddress(.saved, id: key)
        case .payment(let id): return ResultAddress(.payment, id: id.uuidString)
        case .payments: return ResultAddress(.payment, object: object)
        case .shopping: return ResultAddress(.shopping, object: object)
        case .compareShops: return ResultAddress(.shops, object: object)
        case .work(let id): return ResultAddress(.work, id: id.uuidString)
        case .remark(let id): return ResultAddress(.remark, id: id.uuidString)
        case .report(let id): return ResultAddress(.report, id: id.uuidString)
        case .act(let id): return ResultAddress(.act, id: id.uuidString)
        case .task(let id): return ResultAddress(.task, id: id.uuidString)
        case .files: return ResultAddress(.photos, object: object)
        case .priceRequest(let id): return ResultAddress(.priceRequest, id: id)
        case .ticket(let id): return ResultAddress(.ticket, id: id)
        case .house(let id): return ResultAddress(.houseScans, id: id)
        case .process(let id): return ResultAddress(.process, id: id)
        default: return nil
        }
    }

    /// Ответ, который ждёт своего экрана: функция, для которой его просили, или комната.
    private static func answerPlace(_ id: String) -> AppPlace? {
        guard let ticket = PaidAnswers.shared.ticket(id) else { return nil }
        switch ticket.tool {
        case "quote": return .quoteCheck
        case "receipt": return .scanReceipt
        case "room_size": return .roomByPhotos
        case "count_result": return .countPhoto
        case "defects": return .acceptance
        case "trouble": return .findMaster
        case "land_plot": return .parcel
        default: return ticket.owner.plan.map { .room($0, .estimate) }
        }
    }

    /// Просьба, которая ждёт занятый экран: новая заменяет прежнюю, как у навигатора.
    private static var asked: Task<Void, Never>?

    /// Открыть место в его объекте. Другой объект: на занятом экране (идёт скан, подписывают акт) его не меняем — просьба ждёт, а
    /// студию или прогулку прежнего сначала закрываем.
    private static func go(_ place: AppPlace, object: UUID?) {
        let nav = AppNavigator.shared
        asked?.cancel()
        guard let object, object != store.activeProjectID, workspace(object) != nil else { nav.go(place); return }
        asked = Task {
            while nav.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            _ = await nav.closeWindows()
            store.selectProject(object)
            // Навигатор узнаёт о смене объекта с ближайшей перерисовкой и начинает вкладки сначала.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            nav.go(place)
        }
    }

    private static func hasStage(_ address: ResultAddress) -> Bool {
        workspace(address.object)?.paymentStages?.contains { $0.id.uuidString == address.id } ?? false
    }

    /// Окном поверх всего. Картинки и прогулки объект не меняют, задачу читает открытый — на время окна открываем её объект.
    private static func present(_ address: ResultAddress) {
        TopScreen.present {
            let before = store.activeProjectID
            if let object = home(address), workspace(object) != nil { store.selectProject(object) }
            let opened = store.activeProjectID
            let screen = ResultScreen(address: address).environmentObject(store).tint(Theme.accent).foregroundStyle(Theme.ink).appearanceRoot()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            let host = ResultHost(rootView: screen)
            host.modalPresentationStyle = .fullScreen
            host.overrideUserInterfaceStyle = AppearanceCenter.shared.interfaceStyle
            // Под окном — студия или прогулка прежнего объекта: закрыли — он снова открыт. Выбрали другой сами — его и оставляем.
            host.closed = { if let before, before != opened, store.activeProjectID == opened { store.selectProject(before) } }
            return host
        }
    }

    /// Самой вещи уже нет — список, где она была.
    static func openSection(of address: ResultAddress) {
        let place: AppPlace
        switch address.place {
        case .estimate: place = .estimate
        case .payment: place = .payments
        case .shopping: place = .shopping
        case .shops: place = .compareShops
        case .task: place = .tasks
        case .work: place = .schedule
        case .remark: place = .remarks
        case .report: place = .reports
        case .act: place = .acceptance
        case .photos, .saved: place = .files
        case .priceRequest: place = .comparePrices
        case .ticket: place = .support
        case .screen: place = .tab(.objects)
        default: place = .pictures
        }
        let hidden = address.object.map { MaketObjectArchive.shared.contains($0) } ?? false
        go(place, object: hidden ? nil : address.object)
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
        case .roomLook: url = id.flatMap { UserDataPaths.roomPicture($0, finish: true) }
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
    static func walk(_ key: String) -> (map: WalkMap, title: String, house: WalkHouse?, level: Int)? {
        for plans in allPlans {
            for layout in DataDeletionCenter.layouts(plans) where Live360Store.key(rooms: layout.rooms.map(\.plan)) == key {
                let first = layout.rooms.first
                let title = layout.rooms.count == 1 ? first?.name : first?.plan.apartmentName ?? first?.name
                let home = first?.plan.apartmentID.flatMap { id in Apartment.group(plans).first { $0.id == id } }
                return (WalkMap(layout: layout), title ?? "Прогулка".tr, home.flatMap(WalkHouse.init(apartment:)), first?.plan.level ?? 0)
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

/// Результат, у которого нет своего места: картинка, PDF, ролик, прогулка — и кнопка «Закрыть», если своей у экрана нет.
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
        case walk(WalkMap, String, house: WalkHouse?, level: Int)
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
        case .walk: return ResultOpener.walk(key).map { .walk($0.map, $0.title, house: $0.house, level: $0.level) } ?? .gone
        case .film, .house:
            let frames = PhotoTourStore.load(key) ?? []
            let video = address.place == .film && CineWalkStore.ready(key) ? CineWalkStore.video(key) : nil
            guard video != nil || !frames.isEmpty else { return .gone }
            let title = PhotoTourStore.saved().first { $0.key == key }?.title
            return .film(video, CineWalkStore.track(key), frames, title ?? (address.place == .house ? "Дом" : "Прогулка").tr)
        default: return .gone
        }
    }

    @ViewBuilder private func content(_ loaded: Loaded) -> some View {
        switch loaded {
        case .file(let item): MyFileViewer(item: item)
        case .picture(let image, let title): RenderResultView(image: image, title: title)
        case .document(let url, let title): document(url, title)
        case .film(let video, let track, let frames, let title):
            if let video {
                CineWalkScreen(video: video, track: track, map: nil, frames: frames, title: title, key: key, exterior: false)
            } else {
                PhotoTourScreen(frames: frames, map: nil, title: title)
            }
        case .walk(let map, let title, let house, let level):
            if let house { WalkHouseView(house: house, title: title, level: level) } else { WalkthroughView(map: map, bodies: nil, title: title) }
        case .gone: closable { MaketEmptyState(symbol: "trash", title: "Результат удалён", page: true) }
        }
    }

    private func document(_ url: URL, _ title: String) -> some View {
        closable {
            DrawingPDFView(url: url)
                .ignoresSafeArea(edges: .bottom)
                .pageTitle(Text(verbatim: title))
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel(Text("Отправить"))
                    }
                }
        }
    }

    private func closable<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content().windowBar { dismiss() }
        }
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

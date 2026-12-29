import SwiftUI
import UIKit
import PhotosUI

// MARK: - «Приёмка»: один экран — «1. Проверьте» → «2. Подпишите акт»
//
// Раньше приёмок было три: чек‑лист с актами, проверка по нормам и сравнение с планом, и каждая о других не знала. Теперь
// сверху — что принимаем, посередине — чем проверить, внизу — одна жёлтая кнопка со следующим делом (`RoomAcceptance.action`).
// Правила и записи — Core/RoomAcceptance.swift.

struct AcceptanceScreen: View {
    /// Комната, с которой пришли; nil — откроем ту, где пора.
    var room: UUID? = nil

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var search = DefectSearch.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @State private var placeID: UUID?
    @State private var ready = false
    @State private var step: Step?
    @State private var photoSheet = false
    @State private var newRemark = false
    /// Принятые места, где начали новую приёмку: `AcceptancePlace.id` через запятую. Помним, пока не подпишут новый акт.
    @AppStorage("acceptance.renewed") private var renewedRaw = ""

    /// Шаги внутри приёмки — той же комнаты.
    enum Step: Hashable, Identifiable {
        case list, checks, level, compare
        case act(sign: Bool)
        case old(UUID)
        var id: Self { self }
    }

    private var place: AcceptancePlace { store.acceptancePlace(placeID) }
    private var renewed: Bool { RenewedAcceptance.has(place.id, in: renewedRaw) }

    var body: some View {
        let state = store.roomAcceptance(placeID, renewed: renewed)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PlaceStrip(selection: $placeID, renewed: renewedRaw)
                    title(state)
                    if store.floorPlans.isEmpty { noRooms }
                    MaketStep(1, title: "Проверьте", text: String(format: "Проверок: %lld. Готово: %lld.".tr, state.points.count, state.pointsDone)) { EmptyView() }
                    ForEach(search.jobs(in: place, of: store.activeProjectID)) { job in DefectSearchCard(job: job) { photoSheet = true } }
                    tools(state)
                    remarks(state)
                    MaketStep(2, title: "Подпишите акт", text: "Замечаний нет — примите работу. Есть — отправьте мастеру.") { EmptyView() }
                        .id("sign")
                    acts(state)
                    MaketActionGroup {
                        PlaceRow(.checklists, "checklist", "Что проверять по ходу ремонта", "списки по этапам, до приёмки", last: true)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .readableWidth()
            }
            .maketHeader {
                MaketTopBar(title: "Приёмка".tr, subtitle: store.projectDisplayName, back: { dismiss() }) { menu(state) }
            }
            .onAppear { start(proxy) }
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: state.action.title, icon: AcceptanceDeal.icon(state.action)) { run(state) } }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Приёмка")
        // Своя цепочка: что открыто из чек‑листа или акта, ложится поверх них, а не под ними.
        .navigationDestination(item: $step) { step in PlaceStep { screen(step) } }
        .sheet(isPresented: $photoSheet) { DefectPhotoSheet(place: place) }
        .sheet(isPresented: $newRemark) { RemarkEditor(roomID: placeID, collects: true) }
        .task { if billing.me == nil { await billing.refresh() } }
    }

    private func start(_ proxy: ScrollViewProxy) {
        guard !ready else { return }
        ready = true
        // Проверка по фото закончилась, пока приложение было закрыто, — показать, что она нашла.
        if let found = search.collect(store: store) { placeID = found.roomID; return }
        placeID = room ?? store.acceptanceToOpen.roomID
        // Акт уже начат или список пройден — человек пришёл за подписью.
        let state = store.roomAcceptance(placeID)
        guard room != nil, state.opensAtSign, state.act != nil || state.isListDone else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.snappy) { proxy.scrollTo("sign", anchor: .top) }
        }
    }

    @ViewBuilder private func screen(_ step: Step) -> some View {
        switch step {
        case .list: AcceptanceGuide(placeID: placeID, renewed: renewed)
        case .checks: AcceptanceChecks(placeID: placeID)
        case .level: WallFlatnessScreen(room: placeID, inside: true)
        case .compare: PlanCompareScreen(room: placeID)
        case .act(let sign): AcceptanceActView(room: placeID, renewed: renewed, signsAtOnce: sign)
        case .old(let id): AcceptanceActView(actID: id)
        }
    }

    // MARK: Шапка места

    private func title(_ state: RoomAcceptance) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.place.name).screenTitleStyle().accessibilityAddTraits(.isHeader)
            Text(state.line()).font(.subheadline.weight(.semibold)).foregroundStyle(AcceptanceLook.ink(state))
        }
    }

    private var noRooms: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Комнат пока нет: можно принять всё сразу или сначала добавить комнаты — тогда у каждой будет свой акт.").captionStyle()
            MaketButton(title: "Добавить комнату", icon: "plus", primary: false, fill: true) { open(.addRoom) }
        }
        .padding(16).softCard()
    }

    @ViewBuilder private func menu(_ state: RoomAcceptance) -> some View {
        Button { newRemark = true } label: { Label("Снять замечание", systemImage: "exclamationmark.bubble") }
        Button { open(.remarks) } label: { Label("Все замечания", systemImage: "list.bullet") }
        Button { DefectListPDF.share(checks: store.objectWorks.checks(in: state.place), remarks: store.objectWorks.remarks(in: state.place), store: store) } label: {
            Label("Список замечаний (PDF)", systemImage: "doc.richtext")
        }
        .disabled(!state.isChecked && state.open.isEmpty && state.toCheck.isEmpty)
        if state.state == .accepted {
            Button { renewedRaw = RenewedAcceptance.adding(state.place.id, to: renewedRaw) } label: { Label("Новая приёмка", systemImage: "arrow.clockwise") }
        }
    }

    // MARK: 1. Проверьте

    @ViewBuilder private func tools(_ state: RoomAcceptance) -> some View {
        let checks = store.objectWorks.checks(in: state.place).filter { $0.kind != .point }
        let scans = store.objectWorks.scans.filter { $0.roomID == placeID && placeID != nil }
        MaketActionGroup {
            MaketActionRow(symbol: "checklist", title: "Проверить по шагам", detail: "одна проверка на экране", value: value(state), valueKind: state.isListDone ? .success : .neutral,
                           separator: true, clip: "shield") { step = .list }
            MaketActionRow(symbol: "viewfinder", title: "Найти брак камерой", detail: "ведите по стене — сколы и кривые швы обведём", priceKind: "vision", separator: true, clip: "photo") { photoSheet = true }
            MaketActionRow(symbol: "ruler.fill", title: "Ровность стен", detail: HouseScanRecorder.hasLiDAR ? "камерой или рейкой, бесплатно" : "рейкой и уровнем, бесплатно",
                           separator: placeID != nil || !checks.isEmpty, clip: "ruler") { step = .level }
            if placeID != nil {
                MaketActionRow(symbol: "square.dashed", title: "Сравнить с планом", detail: compareLine(scans.count),
                               disabledReason: HouseScanRecorder.hasLiDAR || !scans.isEmpty ? nil : "Нужен iPhone Pro", separator: !checks.isEmpty, clip: "scan") { step = .compare }
            }
            if !checks.isEmpty {
                MaketActionRow(symbol: "clock.arrow.circlepath", title: String(format: "Проверки: %lld".tr, checks.count), detail: "замеры и фото: исправлено, удалить") { step = .checks }
            }
        }
    }

    private func value(_ state: RoomAcceptance) -> String {
        state.looked && state.pointsDone < state.points.count ? "осмотрено".tr : String(format: "%lld из %lld".tr, state.pointsDone, state.points.count)
    }

    private func compareLine(_ scans: Int) -> String {
        scans > 0 ? String(format: "Сканы после ремонта: %lld".tr, scans) : "камерой, бесплатно"
    }

    @ViewBuilder private func remarks(_ state: RoomAcceptance) -> some View {
        if !state.toCheck.isEmpty {
            SectionHeader("Мастер исправил — проверьте", note: "\(state.toCheck.count)")
            RemarkRows(remarks: state.toCheck)
        }
        if !state.open.isEmpty {
            SectionHeader("Замечания", note: "\(state.open.count)")
            RemarkRows(remarks: state.open)
        }
        MaketButton(title: "Снять замечание", icon: "camera", primary: false, fill: true) { newRemark = true }
    }

    // MARK: 2. Подпишите акт

    private func acts(_ state: RoomAcceptance) -> some View {
        let old = store.objectWorks.acts(of: state.place).filter { $0.id != state.act?.id && $0.isSigned }
        return MaketActionGroup {
            MaketActionRow(symbol: "signature", title: "Акт приёмки", detail: state.act?.executor ?? "вы и мастер распишетесь пальцем",
                           value: (state.act?.stateTitle ?? "не подписан").tr, valueKind: state.state == .accepted ? .success : .neutral,
                           separator: !old.isEmpty, clip: "docs") { step = .act(sign: false) }
            ForEach(old) { act in
                MaketActionRow(symbol: "doc.text", title: act.signedAt.map { String(format: "Акт от %@".tr, WorksWaiting.day($0)) } ?? "Акт приёмки", detail: act.stateTitle,
                               separator: act.id != old.last?.id) { step = .old(act.id) }
            }
        }
    }

    // MARK: Жёлтая кнопка

    private func run(_ state: RoomAcceptance) {
        AcceptanceDeal.run(state, store: store, open: open, list: { step = .list }, act: { step = .act(sign: $0) })
    }
}

/// Жёлтая кнопка приёмки — одна и та же на экране комнаты и в конце чек‑листа.
@MainActor enum AcceptanceDeal {
    static func icon(_ action: RoomAcceptance.Action) -> String {
        switch action {
        case .check: return "checklist"
        case .verify: return "eye"
        case .sendRemarks, .sendAct: return "paperplane.fill"
        case .sign, .askSign: return "signature"
        }
    }

    /// `act(true)` — открыть акт сразу с подписью.
    static func run(_ state: RoomAcceptance, store: AppStore, open: OpenPlace, list: () -> Void, act: (Bool) -> Void) {
        switch state.action {
        case .check: list()
        case .verify: if let first = state.toCheck.first { open(.remark(first.id)) }
        case .sendRemarks: send(state, store: store)
        case .sign, .askSign: act(state.action == .askSign)
        case .sendAct:
            if let signed = state.act { AcceptanceActPDF.share(signed, store: store) } else { act(false) }
        }
    }

    /// Замечания уходят каждому мастеру одним сообщением: первый — сейчас, кнопка останется для следующего.
    private static func send(_ state: RoomAcceptance, store: AppStore) {
        let unsent = state.open.filter(\.needsSending)
        guard let first = unsent.first else { return }
        let same = unsent.filter { $0.assigneeID == first.assigneeID && $0.assignee == first.assignee }
        RemarkSender.send(same.map(\.id), store: store)
    }
}

enum AcceptanceLook {
    static func ink(_ state: RoomAcceptance) -> Color {
        switch state.state {
        case .accepted: return Theme.success
        case .notChecked where state.toCheck.isEmpty: return Theme.muted
        case .remarks where state.toCheck.isEmpty: return Theme.danger
        case .clean: return Theme.success
        default: return Theme.warning
        }
    }
}

/// Где начали новую приёмку после подписанного акта.
enum RenewedAcceptance {
    static func has(_ id: String, in raw: String) -> Bool { raw.split(separator: ",").contains { $0 == id } }
    static func adding(_ id: String, to raw: String) -> String { has(id, in: raw) ? raw : (raw.isEmpty ? id : raw + "," + id) }
    static func removing(_ id: String, from raw: String) -> String { raw.split(separator: ",").filter { $0 != id }.joined(separator: ",") }
}

/// «Что принимаем?» — комнаты и объект целиком; точка — где комната на пути приёмки.
struct PlaceStrip: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selection: UUID?
    var renewed = ""
    /// Объект целиком — не всегда место: ровность и сравнение с планом бывают только у комнаты.
    var whole = true

    var body: some View {
        let places = store.acceptancePlaces.filter { whole || $0.roomID != nil }
        // Выбирать не из чего — одинокий чип только повторил бы заголовок.
        if places.count > 1 {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(places) { chip($0) } }.padding(.vertical, 2)
                }
                .scrollClipDisabled()
                .onAppear { proxy.scrollTo(selection?.uuidString ?? "whole", anchor: .center) }
                .onChange(of: selection) { _, id in withAnimation(.snappy) { proxy.scrollTo(id?.uuidString ?? "whole", anchor: .center) } }
            }
        }
    }

    private func chip(_ place: AcceptancePlace) -> some View {
        let on = place.roomID == selection
        let state = store.roomAcceptance(place.roomID, renewed: RenewedAcceptance.has(place.id, in: renewed))
        return Button { Haptics.selection(); selection = place.roomID } label: {
            HStack(spacing: 7) {
                if state.state == .accepted {
                    Image(systemName: "checkmark").font(.footnote.weight(.semibold))
                } else if state.state != .notChecked || !state.toCheck.isEmpty {
                    Circle().fill(on ? Theme.onChosen : AcceptanceLook.ink(state)).frame(width: 8, height: 8)
                }
                Text(place.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityLabel(Text(verbatim: place.name + ", " + state.line()))
        .accessibilityAddTraits(on ? .isSelected : [])
        .id(place.id)
    }
}

// MARK: - Чек‑лист

/// Пункты комнаты: что посмотреть и как. У каждого — «В порядке» и «Есть проблема»; проблема сразу становится замечанием.
struct AcceptanceChecklist: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    let placeID: UUID?
    var renewed = false
    /// Пришли из акта («Проверить комнату»): «Подписать» возвращает в него.
    var fromAct = false
    @State private var problem: AcceptancePoint?
    /// Открыт акт; true — сразу с подписью.
    @State private var act: Bool?

    private var place: AcceptancePlace { store.acceptancePlace(placeID) }

    var body: some View {
        let state = store.roomAcceptance(placeID, renewed: renewed)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(format: "Готово: %lld из %lld".tr, state.pointsDone, state.points.count)).font(.cardTitle).foregroundStyle(Theme.ink)
                        MaketRuler(progress: Double(state.pointsDone) / Double(max(1, state.points.count)))
                    }
                    .padding(16).softCard()
                    ForEach(state.points) { point in
                        row(point) { mark(point, proxy: proxy, state: state) }.id(point.id)
                    }
                    if !state.isListDone {
                        MaketButton(title: "Осмотрел сам, замечаний нет", icon: "eye", primary: false, fill: true) { looked() }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .readableWidth()
            }
            .maketHeader {
                MaketTopBar(title: "Чек‑лист".tr, subtitle: place.name, back: { dismiss() }) {
                    Button { looked() } label: { Label("Осмотрел сам, замечаний нет", systemImage: "eye") }
                }
            }
        }
        .screenBackground()
        .modifier(PinnedWhen(on: state.isListDone) { PrimaryButton(title: state.action.title, icon: AcceptanceDeal.icon(state.action)) { go(state) } })
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Чек‑лист")
        .sheet(item: $problem) { point in RemarkEditor(roomID: placeID, point: point, collects: true) }
        .navigationDestination(item: $act) { sign in
            PlaceStep { AcceptanceActView(room: placeID, renewed: renewed, signsAtOnce: sign, fromList: true) }
        }
    }

    private func go(_ state: RoomAcceptance) {
        AcceptanceDeal.run(state, store: store, open: open, list: {}, act: { sign in if fromAct { dismiss() } else { act = sign } })
    }

    private func row(_ item: RoomAcceptance.Point, ok: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.point.title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(item.point.how.tr).captionStyle().fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                switch item.state {
                case .ok: Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Theme.success).accessibilityLabel("В порядке")
                case .problem: Image(systemName: "exclamationmark.circle.fill").font(.title2).foregroundStyle(Theme.danger).accessibilityLabel("Есть проблема")
                case .empty: EmptyView()
                }
            }
            buttons(item, ok: ok)
        }
        .padding(16).softCard()
    }

    @ViewBuilder private func buttons(_ item: RoomAcceptance.Point, ok: @escaping () -> Void) -> some View {
        switch item.state {
        case .empty:
            MaketButtonRow {
                MaketButton(title: "В порядке", icon: "checkmark", primary: false, action: ok)
                MaketButton(title: "Есть проблема", icon: "camera", primary: false) { problem = item.point }
            }
        case .problem:
            if let id = item.remarkID {
                PlaceLink(place: .remark(id)) { MaketButtonFace(title: "Открыть замечание", icon: "exclamationmark.bubble", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            MaketLink("Исправлено, в порядке", chevron: false, action: ok)
        case .ok:
            HStack(spacing: 16) {
                if item.marked { MaketLink("Снять отметку", chevron: false) { store.uncheckPoint(item.point, in: place); Haptics.tap() } }
                MaketLink("Есть проблема", chevron: false) { problem = item.point }
            }
        }
    }

    private func mark(_ item: RoomAcceptance.Point, proxy: ScrollViewProxy, state: RoomAcceptance) {
        withAnimation(.snappy) { _ = store.checkPoint(item.point, ok: true, in: place) }
        Haptics.success()
        // Следующий неотвеченный пункт сам подъезжает под палец.
        let rest = state.points.drop { $0.id != item.id }.dropFirst()
        guard let next = rest.first(where: { $0.state == .empty }) else { return }
        withAnimation(.snappy) { proxy.scrollTo(next.id, anchor: .center) }
    }

    private func looked() {
        store.lookedAround(place)
        Haptics.success()
    }
}

/// Закреплённый низ — только когда есть что нажать.
struct PinnedWhen<Bar: View>: ViewModifier {
    let on: Bool
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if on { content.maketPinned { bar() } } else { content }
    }
}

// MARK: - Сделанные проверки

/// Замеры, фото и сравнения этой комнаты: что вышло, «Исправлено» и «Удалить».
struct AcceptanceChecks: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let placeID: UUID?

    var body: some View {
        let place = store.acceptancePlace(placeID)
        let checks = store.objectWorks.checks(in: place).filter { $0.kind != .point }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if checks.isEmpty { MaketEmptyState(clip: "shield", title: "Проверок пока нет", text: "Замеры и проверки по фото появятся здесь.") }
                ForEach(checks) { check in card(check) }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Проверки".tr, subtitle: place.name, trailingCaption: "Отправить",
                        trailingAction: { DefectListPDF.share(checks: checks, remarks: [], store: store) }, back: { dismiss() }) { EmptyView() }
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Проверки")
    }

    private func card(_ check: AcceptanceCheck) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: check.ok ? "checkmark.circle.fill" : check.fixed ? "checkmark.circle" : "exclamationmark.circle.fill")
                    .font(.title3).foregroundStyle(check.isOpen ? Theme.danger : Theme.success).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(check.title.tr).font(.headline).foregroundStyle(Theme.ink)
                    if let measure = check.measureText { Text(measure).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink) }
                    Text(line(check)).captionStyle()
                    if !check.norm.isEmpty { Text(check.norm.tr).font(.footnote).foregroundStyle(Theme.muted) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let photo = check.photoID { WorksPhotos(ids: [photo], columns: 1, height: 170, about: check.title.tr) }
            if let id = check.remarkID, store.objectWorks.remark(id) != nil {
                PlaceLink(place: .remark(id)) { MaketButtonFace(title: "Открыть замечание", icon: "exclamationmark.bubble", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            HStack(spacing: 16) {
                if !check.ok {
                    MaketLink(check.fixed ? "Не исправлено" : "Исправлено", chevron: false) {
                        store.updateWorks { $0.setFixed(check: check.id, !check.fixed) }
                        Haptics.success()
                    }
                }
                MaketLink("Удалить", chevron: false) { store.deleteCheck(check.id) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func line(_ check: AcceptanceCheck) -> String {
        [WorksWaiting.day(check.date), check.fixed ? "исправлено".tr : "", check.detail.tr].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - «Проверить по фото»

/// Поиск дефектов на снимке идёт сам по себе: ушли с экрана, открыли другую комнату или другой объект — найденное всё равно
/// запишется туда, где снимали, а о готовом скажет плашка. iOS закрыла приложение — оплаченный ответ заберёт `collect`, когда
/// «Приёмку» откроют снова.
@MainActor final class DefectSearch: ObservableObject {
    static let shared = DefectSearch()

    enum Phase: Equatable { case finding, found(Int), clean, failed(String) }
    struct Job: Identifiable {
        let id = UUID()
        var place: AcceptancePlace
        /// Чей снимок: «Весь дом» есть у каждого объекта, карточка и «Повторить» — только в своём.
        var object: UUID
        var photo: UIImage?
        /// Остальные кадры, если вели камерой.
        var more: [UIImage] = []
        var takenAt: Date?
        /// Кто работал в этой комнате: найденное — ему.
        var worker: RemarkWorker?
        /// Что записали: на экране «Согласны?».
        var remarks: [UUID] = []
        /// nil — ответ пришёл без приложения: повторять нечего.
        var launch: AILaunch?
        var phase = Phase.finding
        var startedAt = Date()
    }

    /// Можно искать сразу в двух комнатах: у каждой своя карточка.
    @Published private(set) var jobs: [Job] = []
    /// Карточки, которые сейчас на экране: ход и итог видно на них.
    var shown = Set<UUID>()

    func jobs(in place: AcceptancePlace, of object: UUID?) -> [Job] { jobs.filter { $0.place.id == place.id && $0.object == object } }
    func hide(_ id: UUID) { jobs.removeAll { $0.id == id && $0.phase != .finding } }

    func start(_ photo: PickedPhoto, more: [UIImage] = [], in place: AcceptancePlace, price: AIPrice, store: AppStore) {
        guard let object = store.activeProjectID, !ExampleHouse.shared.stops(.defects) else { return }
        let title = store.inObject ? place.name : ""
        let launch = AILaunch(.defects, price: price, place: AIPlace(title: title, planID: place.roomID, objectID: object))
        // Прежний итог этой комнаты уступает место новому поиску.
        jobs.removeAll { $0.place.id == place.id && $0.object == object && $0.phase != .finding }
        let job = Job(place: place, object: object, photo: photo.image, more: more, takenAt: photo.takenAt, worker: store.worker(at: place), launch: launch)
        jobs.append(job)
        run(job, store)
    }

    /// Тот же снимок: оборвалась связь — и тот же запуск, готовый ответ сервер отдаёт без второй оплаты.
    func again(_ id: UUID, store: AppStore) {
        guard let job = jobs.first(where: { $0.id == id }), job.launch != nil, job.phase != .finding else { return }
        edit(id) { $0.phase = .finding; $0.startedAt = Date() }
        run(job, store)
    }

    private func edit(_ id: UUID, _ change: (inout Job) -> Void) {
        if let index = jobs.firstIndex(where: { $0.id == id }) { change(&jobs[index]) }
    }

    private func run(_ job: Job, _ store: AppStore) {
        guard let launch = job.launch, let photo = job.photo else { return }
        Task {
            do {
                let shots = [photo] + job.more
                let reading = try await launch.run { try await DefectFinder.find(shots, room: job.place.name) }
                let count = record(reading, photos: shots, of: job, store: store)
                Haptics.success()
                guard !shown.contains(job.id) else { return }
                UndoCenter.shared.ready((count > 0 ? String(format: "Записали в замечания: %lld".tr, count) : "Замечаний на фото не видно".tr) + " · " + job.place.name) {
                    ResultOpener.open(ResultAddress(.screen, id: "acceptance", part: job.place.roomID?.uuidString, object: job.object))
                }
            } catch {
                edit(job.id) { $0.launch = launch.next(after: error); $0.phase = .failed(error.localizedDescription) }
                Haptics.warning()
                if shown.contains(job.id) { HelperCenter.shared.noted(error, action: "Проверить по фото") }
                else { HelperCenter.shared.failed(error, action: "Проверить по фото") { self.again(job.id, store: store) } }
            }
        }
    }

    /// Найденное — замечаниями, снимок — с рамками и номерами дефектов. Возвращает, сколько записали.
    @discardableResult
    private func record(_ reading: DefectReading, photos: [UIImage?], of job: Job, store: AppStore) -> Int {
        var added: [UUID] = []
        for (index, own) in reading.split(photos.count).enumerated() {
            // Чистый кадр из нескольких в замечания не пишем; один чистый снимок — тоже проверка: «дефектов не видно».
            if own.defects.isEmpty, index > 0 || !reading.defects.isEmpty { continue }
            let shot = photos[index].map { own.defects.isEmpty ? $0 : DefectFinder.marked($0, own.defects) }
            added += store.addDefects(own, photo: shot, takenAt: job.takenAt, in: job.place, object: job.object, worker: job.worker).map(\.id)
        }
        edit(job.id) { $0.remarks = added; $0.more = []; $0.phase = reading.defects.isEmpty ? .clean : .found(added.count) }
        return added.count
    }

    /// Ответ, который пришёл, пока приложение было закрыто: записать в ту комнату, которую снимали, и показать её.
    func collect(store: AppStore) -> AcceptancePlace? {
        guard let object = store.activeProjectID, let ticket = PaidAnswers.shared.ready(tool: "defects", object: object).last,
              let answer = PaidDelivery.take(tool: "defects", object: object),
              let reading = try? JSONDecoder().decode(DefectReading.self, from: answer.data) else { return nil }
        let place = store.acceptancePlace(ticket.owner.plan), photos = answer.images.compactMap(UIImage.init(data:))
        let job = Job(place: place, object: object, photo: photos.first, worker: store.worker(at: place))
        jobs.append(job)
        record(reading, photos: photos.isEmpty ? [nil] : photos, of: job, store: store)
        return place
    }
}

/// Ход и итог поиска по фото — под «1. Проверьте».
private struct DefectSearchCard: View {
    let job: DefectSearch.Job
    let another: () -> Void
    @EnvironmentObject private var store: AppStore
    @State private var reviewing = false

    private var search: DefectSearch { .shared }

    var body: some View {
        Group {
            if job.phase == .finding { AIWaitCard(.defects, startedAt: job.startedAt) } else { result }
        }
        .onAppear { search.shown.insert(job.id) }
        .onDisappear { search.shown.remove(job.id) }
        // Нашли при открытом экране — сразу показать, с чем согласиться.
        .onChange(of: job.remarks) { _, found in if !found.isEmpty { reviewing = true } }
        .sheet(isPresented: $reviewing) { DefectReviewSheet(remarks: job.remarks) }
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let photo = job.photo {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: head(job.phase)).font(.headline).foregroundStyle(Theme.ink)
                    Text(verbatim: text(job.phase)).captionStyle()
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if case .failed = job.phase {
                MaketButtonRow {
                    MaketButton(title: "Повторить", icon: "arrow.clockwise", primary: false) { search.again(job.id, store: store) }
                    MaketButton(title: "Другое фото", icon: "photo", primary: false, action: another)
                }
            } else {
                if case .found = job.phase { MaketButton(title: "Посмотреть и согласиться", icon: "eye", fill: true) { reviewing = true } }
                HStack(spacing: 16) {
                    MaketLink("Ещё раз", chevron: false, action: another)
                    MaketLink("Скрыть", chevron: false) { withAnimation(.snappy) { search.hide(job.id) } }
                }
            }
        }
        .padding(16).softCard()
        .accessibilityElement(children: .contain)
    }

    private func head(_ phase: DefectSearch.Phase) -> String {
        switch phase {
        case .finding: return ""
        case .found(let count): return String(format: "Нашлось мест: %lld".tr, count)
        case .clean: return "Замечаний на фото не видно".tr
        case .failed: return "Не получилось".tr
        }
    }

    private func text(_ phase: DefectSearch.Phase) -> String {
        switch phase {
        case .finding: return ""
        case .found: return "Уже в замечаниях. Посмотрите рамки: лишнее уберёте касанием.".tr
        case .clean: return "Снимите ближе и при хорошем свете, если сомневаетесь.".tr
        case .failed(let reason): return reason.tr
        }
    }
}

/// Что будет и сколько стоит — до камеры.
private struct DefectPhotoSheet: View {
    let place: AcceptancePlace
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @State private var camera = false
    @State private var library = false
    @State private var item: PhotosPickerItem?
    @State private var shot: UIImage?
    @State private var sweep = false

    var body: some View {
        let gate = billing.gate(.defects, online: network.online)
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Найти брак камерой")
                Text("Ведите телефоном вдоль стены: сколы, трещины и кривые швы обведём сами, вы только согласитесь. Пустоту под плиткой камера не видит — постучите по ней.").captionStyle()
                HStack(spacing: 8) {
                    HubPriceCaption(kind: "vision")
                    if let note = gate.note { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
                }
                buttons(gate)
                if gate.action == .run { Text(verbatim: AIWait.defects.text { $0.tr }.time + " " + "Не получится — кредиты вернутся.".tr).captionStyle() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .fullScreenCover(isPresented: $camera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .fullScreenCover(isPresented: $sweep) {
            DefectSweepView(price: "Найти брак".tr + " · " + MaketPriceTag.words(gate.price.credits)) { shots in
                guard let first = shots.first else { return }
                DefectSearch.shared.start(PickedPhoto(image: first, takenAt: Date()), more: Array(shots.dropFirst()), in: place, price: gate.price, store: store)
                dismiss()
            }
        }
        .photosPicker(isPresented: $library, selection: $item, matching: .images)
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                if let photo = await PickedPhoto.load(picked) { find(photo, gate.price) }
                item = nil
            }
        }
        .onChange(of: shot) { _, image in
            if let image { find(PickedPhoto(image: image, takenAt: Date()), gate.price) }
        }
    }

    private func find(_ photo: PickedPhoto, _ price: AIPrice) {
        DefectSearch.shared.start(photo, in: place, price: price, store: store)
        dismiss()
    }

    @ViewBuilder private func buttons(_ gate: AIGate) -> some View {
        switch gate.action {
        case .topUp:
            PrimaryButton(title: "Пополнить", icon: "plus") { AppNavigator.shared.open(.credits) }
        case .retry:
            PrimaryButton(title: "Повторить", icon: "arrow.clockwise") { Task { await billing.refresh() } }
        case .run, .wait:
            if CameraAccess.ready { PrimaryButton(title: "Провести камерой", icon: "viewfinder") { sweep = true }.disabled(!gate.enabled) }
            if CameraAccess.ready {
                MaketButtonRow {
                    MaketButton(title: "Одно фото", icon: "camera", primary: false) { camera = true }
                    MaketButton(title: "Из галереи", icon: "photo", primary: false) { library = true }
                }
                .disabled(!gate.enabled)
            } else {
                PrimaryButton(title: "Фото из галереи", icon: "photo") { library = true }.disabled(!gate.enabled)
            }
        }
    }
}

// MARK: - «Ровность стен»

/// Свой экран: с датчиком — камерой, рядом и без него — рейкой и уровнем. Итог сразу в приёмке этой комнаты.
struct WallFlatnessScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var room: UUID?
    @State private var scanning = false
    @State private var manual = false
    @State private var last: [AcceptanceCheck] = []

    /// Шаг приёмки: пункт «Приёмка» в «Ещё» открыл бы её второй раз.
    private let inside: Bool

    init(room: UUID? = nil, inside: Bool = false) {
        _room = State(initialValue: room)
        self.inside = inside
    }

    private var lidar: Bool { HouseScanRecorder.hasLiDAR }

    var body: some View {
        let place = store.acceptancePlace(room)
        let checks = store.objectWorks.checks(in: place).filter { $0.kind == .flatness }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !store.floorPlans.isEmpty { PlaceStrip(selection: $room) }
                if !last.isEmpty { result(place) }
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: (lidar ? "Наведите iPhone на стену, пол или потолок" : "Приложите к стене ровную рейку 2 метра").tr.held).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(lidar ? "Покажем горбы и ямы цветом и сравним с нормой. Точность — около 2 мм, спорное место проверьте рейкой."
                               : "Померьте самую большую щель под рейкой и впишите её — скажем, в норме ли она.").captionStyle()
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                MaketActionGroup {
                    if lidar {
                        MaketActionRow(symbol: "level.fill", title: "Рейкой или уровнем", detail: "впишите щель — сравним с нормой", separator: true) { manual = true }
                    }
                    MaketActionRow(symbol: "level", title: "Уровень", detail: "горизонт и вертикаль телефоном", separator: !lidar) { open(.bubbleLevel) }
                    if !lidar {
                        MaketActionRow(symbol: "camera.viewfinder", title: "Измерить камерой", detail: "карта горбов и ям", disabledReason: "Нужен iPhone Pro") {}
                    }
                }
                if !checks.isEmpty {
                    SectionHeader("Замеры", note: "\(checks.count)")
                    MWListCard { ForEach(checks) { check in row(check, last: check.id == checks.last?.id) } }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Ровность стен".tr, subtitle: store.projectDisplayName, back: { dismiss() }) { menu }
        }
        .screenBackground()
        .maketPinned {
            if lidar { PrimaryButton(title: "Измерить", icon: "camera.viewfinder") { scanning = true } }
            else { PrimaryButton(title: "Вписать замер", icon: "ruler") { manual = true } }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Ровность стен")
        .onChange(of: room) { last = [] }
        .fullScreenCover(isPresented: $scanning) {
            FlatnessScanView(room: place.name) { checks, image in save(checks, image, place) }.holdsScreen()
        }
        .sheet(isPresented: $manual) {
            NavigationStack { ManualMeasureSheet(room: place.name) { save([$0], nil, place) } }.presentationDetents([.large])
        }
    }

    @ViewBuilder private var menu: some View {
        if !inside { Button { open(room.map { .acceptRoom($0) } ?? .acceptance) } label: { Label("Приёмка", systemImage: "checkmark.shield") } }
        Button { open(.ruler) } label: { Label("Рулетка", systemImage: "ruler") }
    }

    private func save(_ checks: [AcceptanceCheck], _ image: UIImage?, _ place: AcceptancePlace) {
        store.addChecks(checks, photo: image, in: place)
        withAnimation(.snappy) { last = checks }
        Haptics.success()
    }

    /// Итог замера словами: в норме или уже в замечаниях.
    private func result(_ place: AcceptancePlace) -> some View {
        let bad = last.filter { !$0.ok }
        return VStack(alignment: .leading, spacing: 10) {
            Label(bad.isEmpty ? "В норме" : "Больше нормы", systemImage: bad.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.cardTitle).foregroundStyle(bad.isEmpty ? Theme.success : Theme.danger)
            ForEach(last) { check in if let text = check.measureText { Text((check.measureKind?.title.tr ?? "") + ": " + text).font(.subheadline).foregroundStyle(Theme.ink) } }
            if !bad.isEmpty {
                Text(String(format: "Записали в замечания: %lld".tr, bad.count)).captionStyle()
                MaketLink("Открыть замечания") { open(.remarks) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    @ViewBuilder private func row(_ check: AcceptanceCheck, last: Bool) -> some View {
        MWRow(title: check.measureKind?.title.tr ?? check.title.tr, subtitle: [check.measureText ?? "", WorksWaiting.day(check.date)].filter { !$0.isEmpty }.joined(separator: " · ")) {
            Image(systemName: check.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.title3).foregroundStyle(check.ok ? Theme.success : Theme.danger)
        } trailing: {
            Menu {
                if let id = check.remarkID { Button { open(.remark(id)) } label: { Label("Открыть замечание", systemImage: "exclamationmark.bubble") } }
                Button(role: .destructive) { store.deleteCheck(check.id) } label: { Label("Удалить", systemImage: "trash") }
            } label: { Image(systemName: "ellipsis").font(.headline).foregroundStyle(Theme.ink).frame(width: 44, height: 44) }
                .accessibilityLabel("Ещё")
        }
        if !last { MWDivider() }
    }
}

// MARK: - «Сравнить с планом»

/// Комната полоской, под ней — сравнение скана готовой комнаты с её планом. Комнат нет — пример.
struct PlanCompareScreen: View {
    @EnvironmentObject private var store: AppStore
    @State private var room: UUID?
    @State private var example = false

    init(room: UUID? = nil) { _room = State(initialValue: room) }

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == room } ?? store.floorPlans.first }

    var body: some View {
        Group {
            if let plan, !example {
                AsBuiltCheckView(design: plan, asBuilt: nil, room: Binding(get: { plan.id }, set: { room = $0 })) { example = true }.id(plan.id)
            } else {
                AsBuiltCheckView(design: AsBuiltSamples.design, asBuilt: AsBuiltSamples.asBuilt, isSample: true, back: plan == nil ? nil : { example = false })
            }
        }
        .helperScreen("Сравнить с планом")
    }
}

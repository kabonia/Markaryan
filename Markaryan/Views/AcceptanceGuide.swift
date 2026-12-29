import SwiftUI
import UIKit
import UserNotifications

// MARK: - Приёмка за руку: одна проверка на экране
// «Откройте воду» — сделали, нажали «Хорошо», следующая. Не так — «Есть проблема», и это сразу замечание с фото. Ответы — те же записи,
// что у списка (`store.checkPoint`): начали здесь, закончили в списке — ничего не теряется.

struct AcceptanceGuide: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    let placeID: UUID?
    var renewed = false
    /// Проверка на экране; nil — ещё не выбрали: первая без ответа.
    @State private var at: String?
    @State private var started = false
    @State private var problem: AcceptancePoint?
    @State private var list = false
    @State private var act: Bool?
    /// Засекли воду: когда можно смотреть.
    @State private var ends: Date?

    private var place: AcceptancePlace { store.acceptancePlace(placeID) }

    var body: some View {
        let state = store.roomAcceptance(placeID, renewed: renewed), now = state.points.first { $0.id == at }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let now { step(now, state) } else { summary(state) }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
            .id(at ?? "end").transition(.opacity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .maketHeader {
            MaketTopBar(title: place.name, subtitle: now == nil ? "" : String(format: "Проверка %1$lld из %2$lld".tr, number(now, state), state.points.count), trailingCaption: "Списком", trailingAction: { list = true }, back: { back(state) }) {
                Button { store.lookedAround(place); Haptics.success(); at = nil } label: { Label("Осмотрел сам, замечаний нет", systemImage: "eye") }
            }
        }
        .screenBackground()
        .maketPinned { if let now { answers(now, state) } else { PrimaryButton(title: state.action.title, icon: AcceptanceDeal.icon(state.action)) { finish(state) } } }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Приёмка по шагам")
        .onAppear {
            if !started { started = true; at = state.next(after: nil)?.id }
            stayAwake()
        }
        .onDisappear { ScreenAwake.release("acceptance") }
        // Дальше — только когда замечание записали: закрыли форму — проверка та же.
        .sheet(item: $problem) { point in RemarkEditor(roomID: placeID, point: point, collects: true, saved: { answered(point) }) }
        .navigationDestination(isPresented: $list) { PlaceStep { AcceptanceChecklist(placeID: placeID, renewed: renewed) } }
        .navigationDestination(item: $act) { sign in PlaceStep { AcceptanceActView(room: placeID, renewed: renewed, signsAtOnce: sign, fromList: true) } }
    }

    private func number(_ point: RoomAcceptance.Point?, _ state: RoomAcceptance) -> Int { (state.points.firstIndex { $0.id == point?.id } ?? 0) + 1 }

    // MARK: Проверка

    @ViewBuilder private func step(_ item: RoomAcceptance.Point, _ state: RoomAcceptance) -> some View {
        MaketRuler(progress: Double(state.pointsDone) / Double(max(1, state.points.count)), height: 14)
        picture(item.point)
        VStack(alignment: .leading, spacing: 8) {
            Text(item.point.ask.tr).maketFont(36, .semibold, relativeTo: .largeTitle).tracking(-1.2).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(item.point.how.tr).font(.title3).foregroundStyle(Theme.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        if item.point.seconds != nil { clock(item.point, here: true) } else { running(state) }
        if item.state == .problem { Label("Уже записано замечание", systemImage: "exclamationmark.bubble").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger) }
        if item.state == .ok { Label("Уже в порядке", systemImage: "checkmark.circle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success) }
    }

    @ViewBuilder private func picture(_ point: AcceptancePoint) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        Group {
            if let clip = point.clip { MaketClipPicture(clip: LiveClips.large("shelf-" + clip)) } else {
                Theme.panelRaised.overlay { Image(systemName: point.symbol).font(.system(size: 84, weight: .light)).foregroundStyle(Theme.accent) }
            }
        }
        .frame(maxWidth: .infinity).frame(height: 230).clipShape(shape).accessibilityHidden(true)
    }

    /// `here` — часы на своей проверке: касание засекает и останавливает. На другой касание ведёт обратно к ней.
    private func clock(_ point: AcceptancePoint, here: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let left = ends.map { max(0, Int($0.timeIntervalSince(time.date).rounded(.up))) }
            let words = left == nil ? String(format: "Засечь %@".tr, HandsFree.clock(point.seconds ?? 0)) : left == 0 ? "Время вышло: посмотрите".tr : String(format: "Осталось %@".tr, HandsFree.clock(left ?? 0))
            MaketButton(title: here ? words : point.title.tr + " · " + words, icon: "timer", primary: false, fill: true) {
                Haptics.tap()
                if !here { withAnimation(.easeInOut(duration: 0.25)) { at = point.id } } else { set(left == nil || left == 0 ? Date().addingTimeInterval(Double(point.seconds ?? 0)) : nil, point) }
            }
            .onChange(of: left == 0) { _, over in if over { Haptics.success(); stayAwake() } }
        }
    }

    /// Вода течёт, а проверяют уже другое: сколько осталось — видно и здесь.
    @ViewBuilder private func running(_ state: RoomAcceptance) -> some View {
        if ends != nil, let point = state.points.first(where: { $0.point.seconds != nil })?.point { clock(point, here: false) }
    }

    /// Засекли — экран не гаснет, а свернули приложение — позовёт уведомление. nil — остановили или уже посмотрели.
    private func set(_ date: Date?, _ point: AcceptancePoint) {
        ends = date
        stayAwake()
        let center = UNUserNotificationCenter.current(), id = "acceptance-clock"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        guard let date, !ScreenshotMode.active else { return }
        let content = UNMutableNotificationContent()
        content.title = String(format: "Время вышло: %@".tr, point.title.tr)
        content.body = point.how.tr
        // Человек сам засёк время: звучит в любой час.
        content.sound = .default
        content.userInfo = [ResultAddress.notificationKey: ResultAddress(.screen, id: "acceptance", part: placeID?.uuidString, object: store.activeProjectID).url.absoluteString]
        Task {
            guard await NotifyPermission.ask(), ends == date else { return }
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)))
        }
    }

    private func stayAwake() { ScreenAwake.hold("acceptance", ends.map { $0 > Date() } ?? false) }

    @ViewBuilder private func answers(_ item: RoomAcceptance.Point, _ state: RoomAcceptance) -> some View {
        if item.state == .problem {
            // Замечание закрывает только своя кнопка, а не «Дальше».
            PrimaryButton(title: "Дальше", icon: "arrow.right") { moveOn() }
            MaketButton(title: "Исправлено, в порядке", icon: "checkmark", primary: false, fill: true) { good(item) }
            MaketLink("Есть ещё проблема", chevron: false) { problem = item.point }.frame(maxWidth: .infinity)
        } else {
            PrimaryButton(title: "Хорошо", icon: "checkmark") { good(item) }
            MaketButton(title: "Есть проблема", icon: "camera", primary: false, fill: true) { problem = item.point }
            MaketLink("Пропустить", chevron: false) { moveOn() }.frame(maxWidth: .infinity)
        }
    }

    private func good(_ item: RoomAcceptance.Point) {
        if item.state != .ok { store.checkPoint(item.point, ok: true, in: place) }
        Haptics.success()
        answered(item.point)
    }

    private func answered(_ point: AcceptancePoint) {
        if point.seconds != nil, ends != nil { set(nil, point) }
        moveOn()
    }

    /// Следующая без ответа; пропустили последнюю — итог, а не круг по тем же.
    private func moveOn() {
        let state = store.roomAcceptance(placeID, renewed: renewed), index = state.points.firstIndex { $0.id == at } ?? -1
        stayAwake()
        withAnimation(.easeInOut(duration: 0.25)) { at = state.points.dropFirst(index + 1).first { $0.state == .empty }?.id }
    }

    /// «Назад» — к прошлой проверке, с первой — на экран приёмки.
    private func back(_ state: RoomAcceptance) {
        guard let index = state.points.firstIndex(where: { $0.id == at }) ?? (at == nil ? state.points.count : nil), index > 0 else { dismiss(); return }
        withAnimation(.easeInOut(duration: 0.25)) { at = state.points[index - 1].id }
    }

    // MARK: Итог

    @ViewBuilder private func summary(_ state: RoomAcceptance) -> some View {
        let remarks = state.toCheck + state.open, bad = state.points.filter { $0.state == .problem }
        // Осмотрели сами — по списку не идём и пропущенным не считаем.
        let skipped = state.looked ? [] : state.points.filter { $0.state == .empty }
        VStack(alignment: .leading, spacing: 6) {
            Text(bad.isEmpty && skipped.isEmpty && remarks.isEmpty ? "Всё в порядке" : "Проверка закончена").maketFont(36, .semibold, relativeTo: .largeTitle).tracking(-1.2).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Group {
                if !state.looked { Text(verbatim: String(format: "В порядке: %1$lld. Исправить: %2$lld.".tr, state.points.count - skipped.count - bad.count, bad.count)) }
                else if remarks.isEmpty { Text("Осмотрел сам, замечаний нет") }
            }
            .font(.title3).foregroundStyle(Theme.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        running(state)
        if !skipped.isEmpty {
            SectionHeader("Пропустили", note: "\(skipped.count)")
            MWListCard {
                ForEach(skipped) { point in
                    Button { Haptics.tap(); withAnimation(.easeInOut(duration: 0.25)) { at = point.id } } label: { MWRow(title: point.point.title.tr, subtitle: point.point.ask.tr) { MWCircleIcon(symbol: point.point.symbol) } trailing: { EmptyView() } }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    if point.id != skipped.last?.id { MWDivider() }
                }
            }
        }
        if !remarks.isEmpty {
            SectionHeader("Замечания", note: "\(remarks.count)")
            RemarkRows(remarks: remarks)
        }
    }

    private func finish(_ state: RoomAcceptance) {
        AcceptanceDeal.run(state, store: store, open: open, list: { at = state.next(after: nil)?.id }, act: { act = $0 })
    }
}

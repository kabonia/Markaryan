import SwiftUI
import UIKit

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
        .onAppear { if !started { started = true; at = state.next(after: nil)?.id } }
        .sheet(item: $problem, onDismiss: { moveOn() }) { RemarkEditor(roomID: placeID, point: $0, collects: true) }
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
        if item.point.seconds != nil { clock(item.point) }
        if item.state == .problem { Label("Уже записано замечание", systemImage: "exclamationmark.bubble").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger) }
        if item.state == .ok { Label("Уже в порядке", systemImage: "checkmark.circle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success) }
    }

    @ViewBuilder private func picture(_ point: AcceptancePoint) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        Group {
            if let clip = point.clip { MaketClipPicture(clip: clip) } else {
                Theme.panelRaised.overlay { Image(systemName: point.symbol).font(.system(size: 84, weight: .light)).foregroundStyle(Theme.accent) }
            }
        }
        .frame(maxWidth: .infinity).frame(height: 230).clipShape(shape).accessibilityHidden(true)
    }

    private func clock(_ point: AcceptancePoint) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let left = ends.map { max(0, Int($0.timeIntervalSince(time.date).rounded(.up))) }
            MaketButton(title: left == nil ? String(format: "Засечь %@".tr, HandsFree.clock(point.seconds ?? 0)) : left == 0 ? "Время вышло: посмотрите" : String(format: "Осталось %@".tr, HandsFree.clock(left ?? 0)),
                        icon: "timer", primary: false, fill: true) { Haptics.tap(); ends = left == nil || left == 0 ? Date().addingTimeInterval(Double(point.seconds ?? 0)) : nil }
                .onChange(of: left == 0) { _, over in if over { Haptics.success() } }
        }
    }

    @ViewBuilder private func answers(_ item: RoomAcceptance.Point, _ state: RoomAcceptance) -> some View {
        PrimaryButton(title: "Хорошо", icon: "checkmark") {
            if item.state != .ok { store.checkPoint(item.point, ok: true, in: place) }
            Haptics.success()
            moveOn()
        }
        MaketButton(title: "Есть проблема", icon: "camera", primary: false, fill: true) { problem = item.point }
        MaketLink("Пропустить", chevron: false) { moveOn() }.frame(maxWidth: .infinity)
    }

    /// Следующая без ответа; пропустили последнюю — итог, а не круг по тем же.
    private func moveOn() {
        let state = store.roomAcceptance(placeID, renewed: renewed), index = state.points.firstIndex { $0.id == at } ?? -1
        ends = nil
        withAnimation(.easeInOut(duration: 0.25)) { at = state.points.dropFirst(index + 1).first { $0.state == .empty }?.id }
    }

    /// «Назад» — к прошлой проверке, с первой — на экран приёмки.
    private func back(_ state: RoomAcceptance) {
        guard let index = state.points.firstIndex(where: { $0.id == at }) ?? (at == nil ? state.points.count : nil), index > 0 else { dismiss(); return }
        ends = nil
        withAnimation(.easeInOut(duration: 0.25)) { at = state.points[index - 1].id }
    }

    // MARK: Итог

    @ViewBuilder private func summary(_ state: RoomAcceptance) -> some View {
        let skipped = state.points.filter { $0.state == .empty }, bad = state.points.filter { $0.state == .problem }
        VStack(alignment: .leading, spacing: 6) {
            Text(bad.isEmpty && skipped.isEmpty ? "Всё в порядке" : "Проверка закончена").maketFont(36, .semibold, relativeTo: .largeTitle).tracking(-1.2).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(verbatim: String(format: "В порядке: %1$lld. Исправить: %2$lld.".tr, state.points.count - skipped.count - bad.count, bad.count)).font(.title3).foregroundStyle(Theme.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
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
        let remarks = (state.toCheck + state.open)
        if !remarks.isEmpty {
            SectionHeader("Замечания", note: "\(remarks.count)")
            RemarkRows(remarks: remarks)
        }
    }

    private func finish(_ state: RoomAcceptance) {
        AcceptanceDeal.run(state, store: store, open: open, list: { at = state.next(after: nil)?.id }, act: { act = $0 })
    }
}

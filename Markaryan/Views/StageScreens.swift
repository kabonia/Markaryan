import SwiftUI
import UIKit
import AVFoundation

// MARK: - «Путь ремонта» и страница этапа
//
// Шесть этапов: где объект сейчас и что дальше. Этап закрывается сам — по данным объекта; то, что делали не в приложении,
// отмечает человек: «Уже сделано», «Не нужно», «Мы уже здесь». Любую отметку можно вернуть.

/// Отметка этапа с «Отменить».
@MainActor enum StageMarks {
    static func run(_ offer: ObjectStagePath.Offer, _ stage: MaketStage, store: AppStore) {
        let target = ObjectStage.allCases[stage.rawValue]
        let object = store.activeProjectID
        let marks = store.objectWorks.stages, milestones = store.milestones
        Haptics.success()
        withAnimation(.snappy) {
            switch offer {
            case .done: store.markStage(target, .done)
            case .skip: store.markStage(target, .skipped)
            case .here: store.reachStage(target)
            case .undo: store.markStage(target, nil)
            }
        }
        UndoCenter.shared.offer(said(offer, stage)) {
            guard store.activeProjectID == object else { return }
            withAnimation(.snappy) { restore(marks, milestones, store: store) }
        }
    }

    private static func said(_ offer: ObjectStagePath.Offer, _ stage: MaketStage) -> String {
        switch offer {
        case .done: return String(format: "%@: уже сделано".tr, stage.title.tr)
        case .skip: return String(format: "%@: не нужно".tr, stage.title.tr)
        case .here: return String(format: "Сейчас этап «%@»".tr, stage.title.tr)
        case .undo: return String(format: "%@: отметка снята".tr, stage.title.tr)
        }
    }

    /// Вернуть, как было, — только то, что изменилось: за эти секунды отметить могли и другое.
    private static func restore(_ marks: [StageMark], _ milestones: [ProjectMilestone], store: AppStore) {
        for stage in ObjectStage.allCases {
            let old = marks.last { $0.stage == stage }?.state
            if old != store.objectWorks.stages.last(where: { $0.stage == stage })?.state { store.markStage(stage, old) }
        }
        for old in milestones where old.completed {
            guard let index = store.milestones.firstIndex(where: { $0.id == old.id }), !store.milestones[index].completed else { continue }
            store.milestones[index].completed = true
        }
    }

    /// Слова кнопки: «Дизайн не нужен» вместо общего «Не нужно».
    static func title(_ offer: ObjectStagePath.Offer, _ stage: MaketStage) -> String {
        offer == .skip ? ObjectStage.allCases[stage.rawValue].skipTitle ?? offer.title : offer.title
    }
}

/// Тихие кнопки отметок под главным делом этапа.
private struct StageOffers: View {
    let stage: MaketStage
    let offers: [ObjectStagePath.Offer]
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if !offers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                MaketButtonRow {
                    ForEach(offers, id: \.self) { offer in
                        Button { StageMarks.run(offer, stage, store: store) } label: { MaketButtonFace(title: StageMarks.title(offer, stage), kind: .second) }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                    }
                }
                if offers.contains(.here) {
                    Text("Предыдущие этапы останутся позади.").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}

/// «Путь ремонта» — шесть этапов: текущий крупно, с одной жёлтой кнопкой дела; остальные — строками.
struct RepairPathView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        let path = MaketPath.active(store)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: path.stepLine).maketFont(21, .black, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.onHero)
                    MaketRuler(progress: path.overall).accessibilityHidden(true)
                }
                .maketHero()
                if let stage = path.current { now(stage, path) }
                MaketActionGroup {
                    ForEach(MaketStage.allCases) { stage in
                        PlaceLink(place: .stage(stage.number)) { row(stage, path) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                ahead(path)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Путь ремонта")
        .navigationBarTitleDisplayMode(.inline)
        .task { await PurchaseFacts.shared.refresh(store) }
        .helperScreen("Путь ремонта")
    }

    private func now(_ stage: MaketStage, _ path: MaketPath) -> some View {
        let step = NextStep.stage(NextStep.Facts.active(store), at: stage)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(stage.symbol, size: 60, clip: stage.clip).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: stage.title.tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                    Text(verbatim: step.title).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    if !step.detail.isEmpty { Text(verbatim: step.detail).font(.subheadline).foregroundStyle(Theme.muted) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            PrimaryButton(title: step.button, icon: "arrow.right") { open(step.open) }
            StageOffers(stage: stage, offers: path.offers(stage))
        }
        .padding(16)
        .softCard()
    }

    private func row(_ stage: MaketStage, _ path: MaketPath) -> some View {
        let done = path.isDone(stage), now = path.current == stage
        return MaketActionRowLabel(symbol: stage.symbol, title: stage.title, detail: StageWords.detail(stage, path),
                                   value: done ? "Готово" : (now ? "Сейчас" : nil), valueKind: done ? .success : .accent,
                                   separator: stage != MaketStage.allCases.last, clip: stage.clip)
    }

    /// Ремонт давно идёт, а приложение только поставили: одним касанием — на свой этап.
    @ViewBuilder private func ahead(_ path: MaketPath) -> some View {
        let next = MaketStage.allCases.filter { path.offers($0).contains(.here) }
        if !next.isEmpty {
            Menu {
                ForEach(next) { stage in
                    Button(stage.title.tr, systemImage: stage.symbol) { StageMarks.run(.here, stage, store: store) }
                }
            } label: {
                MaketButtonFace(title: "Мы уже дальше", icon: "flag", kind: .second)
            }
            Text("Выберите, где вы сейчас. Предыдущие этапы останутся позади.").font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}

enum StageWords {
    /// Строка под этапом. Отметил сам человек — так и пишем: «Подберите стиль» под сделанным дизайном сбивало бы.
    static func detail(_ stage: MaketStage, _ path: MaketPath) -> String {
        path.isMarked(stage) && !path.isSkipped(stage) ? "отметили сами".tr : path.detail(stage)
    }
}

// MARK: - Страница этапа

struct StageScreenView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var network = MaketNetwork.shared
    @State var stage: MaketStage

    /// Одно дело этапа — жёлтая кнопка внизу.
    private struct Deal {
        let title: String
        let icon: String
        let place: AppPlace
    }

    var body: some View {
        let path = MaketPath.active(store)
        let blank = needsRoom(path)
        let deal = blank ? Deal(title: "Добавить комнату", icon: "plus", place: .addRoom) : main(path)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: stage.title.tr, subtitle: String(format: "Этап %lld из %lld".tr, stage.number, MaketStage.allCases.count),
                            back: { dismiss() }) {
                    Button { open(.repairPath) } label: { Label("Путь ремонта", systemImage: "list.number") }
                    Button { open(.send) } label: { Label("Отправить", systemImage: "square.and.arrow.up") }
                    Button { open(.files) } label: { Label("Фото и файлы", systemImage: "photo.on.rectangle") }
                }
                MaketStageDots(path: path, selected: $stage)
                    .padding(14)
                    .softCard()
                if !network.online { MaketOfflineBanner() }
                header(path)
                if blank {
                    noRooms
                } else {
                    model
                    summary(path)
                    more(path)
                }
                StageOffers(stage: stage, offers: path.offers(stage))
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: deal.title, icon: deal.icon) { open(deal.place) } }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .task { await PurchaseFacts.shared.refresh(store) }
        .helperScreen(stage.title)
    }

    /// Без комнаты этапу нечего показать. Смета, закупка и работы бывают и без обмера — если они уже есть, экран не пустой.
    private func needsRoom(_ path: MaketPath) -> Bool {
        guard store.floorPlans.isEmpty else { return false }
        switch stage {
        case .obmer: return false
        case .dizain: return !path.isDone(.dizain)
        case .smeta: return !path.isDone(.smeta)
        case .zakupka: return path.purchaseTotal == 0 && path.planned <= 0
        case .remont: return path.works == 0 && path.tasks == 0
        case .priemka: return path.works == 0 && path.tasks == 0 && store.objectWorks.acts.isEmpty
        }
    }

    // MARK: Главная кнопка

    private func main(_ path: MaketPath) -> Deal {
        let step = NextStep.stage(NextStep.Facts.active(store), at: stage)
        switch stage {
        case .obmer: return Deal(title: path.rooms == 0 ? "Добавить первую комнату" : "Добавить комнату", icon: "plus", place: .addRoom)
        case .dizain:
            let left = store.floorPlans.contains { $0.proposals.isEmpty }
            return left ? Deal(title: step.title, icon: "sparkles", place: step.open) : Deal(title: "Открыть дизайн", icon: "sofa", place: .tab(.design))
        case .smeta:
            return path.isDone(.smeta) ? Deal(title: "Открыть смету", icon: "doc.text", place: .estimate)
                : Deal(title: "Посчитать смету", icon: "plus.forwardslash.minus", place: .price)
        case .zakupka:
            return Deal(title: path.purchaseTotal > 0 ? "Открыть закупку" : "Составить закупку", icon: "cart", place: .shopping)
        case .remont, .priemka: return Deal(title: step.title, icon: stage == .remont ? "hammer" : "checkmark.shield", place: step.open)
        }
    }

    // MARK: Шапка этапа

    private func header(_ path: MaketPath) -> some View {
        HStack(spacing: 14) {
            GradientIconTile(stage.symbol, size: 64, clip: stage.clip).accessibilityHidden(true)
            Text(verbatim: StageWords.detail(stage, path)).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if path.isDone(stage) { StatusTag("Готово", kind: .success) } else if path.current == stage { StatusTag("Сейчас", kind: .accent) }
        }
        .accessibilityElement(children: .combine)
    }

    private var noRooms: some View {
        MaketEmptyState(clip: "scan", symbol: "viewfinder", title: "Сначала добавьте комнату",
                        text: "Камерой, по фото плана или размерами — дальше посчитаем по ней.")
    }

    /// Макет с подписями этапа: площадь, есть ли дизайн, доля сметы.
    @ViewBuilder private var model: some View {
        let layout = MaketLayout.cached(store.floorPlans)
        let words = captions
        if !layout.isEmpty, !words.isEmpty {
            MaketModelView(layout: layout, rooms: MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks), threeD: true,
                           selected: .constant(nil), captions: words, compactChips: true, interactive: false,
                           insets: EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                .frame(height: 220)
                .frame(maxWidth: .infinity)
                .softCard()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private var captions: [UUID: String] {
        var out: [UUID: String] = [:]
        switch stage {
        case .obmer: for plan in store.floorPlans { out[plan.id] = Units.area(plan.area, digits: 1) }
        case .dizain: for plan in store.floorPlans { out[plan.id] = (plan.proposals.isEmpty ? "без дизайна" : "дизайн готов").tr }
        default: break
        }
        return out
    }

    // MARK: Итог этапа

    @ViewBuilder private func summary(_ path: MaketPath) -> some View {
        switch stage {
        case .obmer: rooms(path)
        case .dizain: designs
        case .smeta: estimate(path)
        case .zakupka: purchase(path)
        case .remont: repair(path)
        case .priemka: acceptance
        }
    }

    private var plans: [FloorPlan] { store.floorPlans.sorted { $0.createdAt < $1.createdAt } }

    @ViewBuilder private func rooms(_ path: MaketPath) -> some View {
        if !plans.isEmpty {
            card("Комнаты и площади", value: Units.area(path.area, digits: 1)) {
                ForEach(plans) { plan in
                    PlaceLink(place: .room(plan.id)) { line(plan.name.tr, Units.area(plan.area, digits: 1), chevron: true) }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var designs: some View {
        if !plans.isEmpty {
            card("Дизайн по комнатам") {
                ForEach(plans) { plan in
                    PlaceLink(place: .room(plan.id, .design)) {
                        line(plan.name.tr, (plan.proposals.isEmpty ? "нет" : "готово").tr, done: !plan.proposals.isEmpty, chevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func estimate(_ path: MaketPath) -> some View {
        let items = store.budgetItems.filter { $0.included && $0.planned > 0 }.sorted { $0.planned > $1.planned }
        if !items.isEmpty {
            card("Итого по смете", value: MoneyText.short(path.planned)) {
                if path.spent > 0 {
                    Text(String(format: "потрачено %@".tr, MoneyText.short(path.spent))).font(.subheadline.weight(.semibold))
                        .foregroundStyle(path.spent > path.planned ? Theme.danger : Theme.muted)
                }
                ForEach(items.prefix(4)) { line($0.title.tr, MoneyText.short($0.planned)) }
                let rest = items.dropFirst(4).reduce(0) { $0 + $1.planned }
                if rest > 0 { line("Остальное".tr, MoneyText.short(rest)) }
            }
        }
    }

    /// Куплено — по списку закупки. Раньше «закупку» показывали статьями бюджета, хотя трата в статье — ещё не покупка.
    @ViewBuilder private func purchase(_ path: MaketPath) -> some View {
        if path.purchaseTotal > 0 {
            card("Закупка", value: String(format: "%lld из %lld".tr, path.purchaseBought, path.purchaseTotal)) {
                MaketRuler(progress: path.progress(.zakupka)).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func repair(_ path: MaketPath) -> some View {
        let tasks = Array(store.projectTasks.filter { $0.status != .done }
            .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }.prefix(4))
        if path.works > 0 || path.tasks > 0 {
            card("Ход ремонта", value: "\(Int((path.progress(.remont) * 100).rounded())) %") {
                MaketRuler(progress: path.progress(.remont)).accessibilityHidden(true)
                ForEach(tasks) { task in
                    PlaceLink(place: .task(task.id)) {
                        line(task.title, task.dueDate.map(NextStep.day) ?? "", late: task.isOverdue, chevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        payment
        photos
    }

    @ViewBuilder private var payment: some View {
        if let next = store.nextPayment {
            MaketActionGroup {
                PlaceRow(.payment(next.id), "banknote", next.stage.title,
                         next.due.map { String(format: "ближайший платёж · %@".tr, NextStep.day($0)) } ?? "ближайший платёж".tr, clip: "pay",
                         value: MoneyText.short(next.now), last: true)
            }
        }
    }

    @ViewBuilder private var photos: some View {
        let last = store.projectPhotos.sorted { ($0.takenAt ?? $0.createdAt) > ($1.takenAt ?? $1.createdAt) }.prefix(3).map(\.id)
        if !last.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Последние фото", actionTitle: "Все фото") { open(.files) }
                WorksPhotos(ids: Array(last), columns: 3, height: 96)
            }
        }
    }

    @ViewBuilder private var acceptance: some View {
        let states = RoomWorkState.all(plans: store.floorPlans, tasks: store.projectTasks, works: store.objectWorks)
        if !plans.isEmpty {
            let accepted = states.values.filter { $0 == .accepted }.count
            card("Приёмка по комнатам", value: String(format: "%lld из %lld".tr, accepted, plans.count)) {
                ForEach(plans) { plan in
                    let state = states[plan.id] ?? .notStarted
                    PlaceLink(place: .acceptRoom(plan.id)) { line(plan.name.tr, state.title.tr, done: state == .accepted, chevron: true) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Что ещё есть на этапе

    @ViewBuilder private func more(_ path: MaketPath) -> some View {
        MaketActionGroup {
            switch stage {
            case .obmer:
                PlaceRow(.roomBySize, "ruler", "Ввести размеры", "по рулетке, бесплатно", clip: "ruler")
                PlaceRow(.allRooms, "square.grid.2x2", "Все комнаты", "найти, сравнить, удалить", clip: "apartment", last: true)
            case .dizain:
                PlaceRow(.studio, "cube", "3D‑студия", "расставить мебель и отделку", clip: "studio")
                PlaceRow(.tryFinish, "paintbrush", "Примерить отделку", "на фото или на своей стене", clip: "finish", last: true)
            case .smeta:
                PlaceRow(.spending, "chart.bar", "Статьи и траты", "сколько посчитали и потратили", clip: "calc")
                PlaceRow(.sendFile("smeta"), "square.and.arrow.up", "Отправить смету", "файлом или ссылкой", clip: "send", last: true)
            case .zakupka:
                PlaceRow(.compareShops, "building.2", "Сравнить магазины", "где список дешевле", clip: "bag")
                PlaceRow(.scanReceipt, "qrcode.viewfinder", "Чек в траты", "снять или отсканировать", clip: "receipt", last: true)
            case .remont:
                PlaceRow(.schedule, "calendar", "График", "что и когда делают", clip: "cal")
                PlaceRow(.tasks, "checklist", "Задачи", "кому и к какому дню", clip: "crew", last: true)
            case .priemka:
                PlaceRow(.remarks, "exclamationmark.bubble", "Замечания", "что переделать", clip: "remarks")
                PlaceRow(.comparePlan, "viewfinder", "Сравнить с планом", "скан после ремонта", clip: "scan", last: true)
            }
        }
    }

    // MARK: Детали

    private func card<Content: View>(_ title: String, value: String? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            if let value { Text(verbatim: value).maketFont(30, .black, relativeTo: .largeTitle, digits: true).foregroundStyle(Theme.ink) }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func line(_ title: String, _ value: String, done: Bool = false, late: Bool = false, chevron: Bool = false) -> some View {
        HStack(spacing: 10) {
            if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success).accessibilityHidden(true) }
            Text(verbatim: title).font(.body).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            Text(verbatim: value).font(.subheadline.weight(.semibold)).foregroundStyle(late ? Theme.danger : Theme.inkSecondary).lineLimit(1)
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint).accessibilityHidden(true) }
        }
        .frame(minHeight: chevron ? 44 : 30)
        .contentShape(Rectangle())
    }
}

// MARK: - Восемь состояний экранов
// Пусто, загрузка, нет сети, цена ИИ, мало кредитов, ИИ выключен, нет доступа к камере, пример. На каждом — следующий шаг.

enum MaketStateKind {
    case empty, loading, offline, aiOff, camera

    var asset: String {
        switch self {
        case .empty: return "i3d_scan"
        case .loading: return "i3d_apartment"
        case .offline: return "i3d_box"
        case .aiOff: return "i3d_ai"
        case .camera: return "i3d_scan"
        }
    }

    /// Русские ключи: заголовок, текст, главная и запасная кнопки.
    var title: String {
        switch self {
        case .empty: return "Здесь будет ваша квартира"
        case .loading: return "Собираем макет…"
        case .offline: return "Нет сети"
        case .aiOff: return "ИИ выключен"
        case .camera: return "Нет доступа к камере"
        }
    }

    var text: String {
        switch self {
        case .empty: return "Снимите комнаты камерой — макет и план соберутся сами"
        case .loading: return "Стены, окна и двери встают на места. Обычно это меньше минуты."
        case .offline: return "Всё сохранено на iPhone. Обмер, смета и задачи работают и без интернета; ИИ и цены обновятся, когда связь вернётся."
        case .aiOff: return "Вы не дали согласия на передачу данных ИИ‑сервисам. Без ИИ работают обмер, смета, готовые стили и 3D‑студия."
        case .camera: return "Чтобы снять комнату, разрешите доступ к камере в Настройках. Или введите размеры рулеткой — это бесплатно."
        }
    }

    var primary: String {
        switch self {
        case .empty: return "Скан камерой"
        case .loading: return "Скрыть"
        case .offline: return "Повторить"
        case .aiOff: return "Включить ИИ"
        case .camera: return "Открыть Настройки"
        }
    }

    var secondary: String? {
        switch self {
        case .empty: return "Ввести размеры"
        case .loading: return nil
        case .offline: return "Работать без сети"
        case .aiOff: return "Готовые стили"
        case .camera: return "Ввести размеры"
        }
    }
}

/// Состояние экрана: иконка на гипсе, заголовок, пояснение, одна главная кнопка и одна запасная.
struct MaketStateView: View {
    let kind: MaketStateKind
    var primary: () -> Void
    var secondary: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                MaketIcon(asset: kind.asset, symbol: "square", size: 96)
                if kind == .loading { ProgressView().tint(Theme.accent).offset(y: 62) }
                if kind == .offline || kind == .camera || kind == .aiOff {
                    Image(systemName: kind == .offline ? "wifi.slash" : (kind == .camera ? "camera.fill" : "sparkles"))
                        .font(.footnote.weight(.bold)).foregroundStyle(kind == .aiOff ? Theme.onAccent : Theme.onStatus)
                        .frame(width: 30, height: 30)
                        .background(kind == .aiOff ? Theme.fill : Theme.danger, in: MaketPlate())
                        .offset(x: 40, y: -40)
                }
            }
            .padding(.bottom, kind == .loading ? 20 : 0)
            Text(kind.title.tr).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text(kind.text.tr).font(.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                MaketButton(title: kind.primary, fill: true, action: primary)
                if let second = kind.secondary { MaketButton(title: second, primary: false, fill: true, action: secondary) }
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .softCard(radius: 28)
    }
}

// MARK: Нет сети

/// Прежнее имя: связь теперь одна на приложение — Core/AppNetwork.swift, там же «вернулась» (`whenBack`).
typealias MaketNetwork = AppNetwork

/// Полоска «Нет сети»: что работает без интернета.
struct MaketOfflineBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash").font(.headline).foregroundStyle(Theme.warning)
                .frame(width: 40, height: 40).background(Theme.progressFill.opacity(0.14), in: MaketPlate())
            VStack(alignment: .leading, spacing: 2) {
                Text("Нет сети").font(.headline).foregroundStyle(Theme.ink)
                Text("Всё сохранится. ИИ и цены — когда связь вернётся.").font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .softCard(radius: 20)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Цена ИИ и мало кредитов

/// Лист перед платным действием ИИ: что сделает, цена до нажатия и остаток после; не хватает — «Пополнить»
/// и бесплатная замена. ИИ выключен — «Включить ИИ».
struct MaketAIPriceSheet: View {
    /// Русские ключи.
    let title: String
    let subtitle: String
    var asset = "i3d_ai"
    var rooms: [String] = []
    /// Ключ цены в BillingCenter (`credits(for:)`).
    var priceKind = "imageEdit"
    var run: () -> Void
    var free: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var consent = AIConsent.shared
    @State private var topUp = false
    @State private var settings = false

    private var price: Int? { billing.credits(for: priceKind) }
    private var balance: Int? { billing.me?.credits }
    private var aiOff: Bool { consent.record?.granted == false }
    private var short: Int? {
        guard let price, let balance, balance < price else { return nil }
        return price - balance
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        MaketIcon(asset: asset, symbol: "sparkles", size: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title.tr).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                            Text(subtitle.tr).font(.subheadline).foregroundStyle(Theme.muted)
                        }
                    }
                    if !rooms.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "square.split.2x2").foregroundStyle(Theme.ink)
                            Text(rooms.prefix(4).joined(separator: ", ")).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                        }
                        Divider().overlay(Theme.hairline)
                    }
                    if aiOff {
                        MaketStateView(kind: .aiOff) { settings = true } secondary: { dismiss(); free() }
                    } else {
                        priceBox
                        if short != nil {
                            Button { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { free() } } label: {
                                MaketRow(asset: "i3d_finish", symbol: "sofa", title: "Бесплатно: готовые стили".tr,
                                         subtitle: "без ИИ · сразу на вашем макете".tr) {
                                    Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                                }
                                .padding(.horizontal, 14).softCard(radius: 22)
                            }
                            .buttonStyle(PremiumCardPressStyle())
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "clock").foregroundStyle(Theme.muted)
                            Text((short != nil ? "После пополнения вернём сюда — выбор сохранится." : "Около минуты · с пометкой «Сделано ИИ»").tr)
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                if !aiOff {
                    MaketButtonRow {
                        if short != nil {
                            MaketButton(title: "Пополнить", icon: "plus", fill: true) { topUp = true }
                        } else {
                            MaketButton(title: runTitle, icon: "sparkles", fill: true) {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { run() }
                            }
                        }
                        MaketButton(title: "Отменить", primary: false) { dismiss() }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 8)
                }
            }
            .background { MeshBackground() }
            .navigationDestination(isPresented: $topUp) { BillingView() }
            .navigationDestination(isPresented: $settings) { AIConsentSettingsView() }
        }
        .task { await billing.refresh() }
    }

    private var runTitle: String {
        guard let price else { return "Сделать".tr }
        return String(format: "Сделать · %@".tr, CreditsText.count(price))
    }

    private var priceBox: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text((short != nil ? "Нужно" : "Цена").tr).font(.subheadline).foregroundStyle(Theme.muted)
                Text(MaketPriceTag.words(price))
                    .font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.assistant)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Rectangle().fill(Theme.stroke).frame(width: 1, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                if let balance {
                    Text(String(format: "У вас %@".tr, CreditsText.count(balance))).font(.headline).foregroundStyle(Theme.ink)
                    if let short {
                        Label(String(format: "не хватает %@".tr, CreditsText.count(short)), systemImage: "wallet.pass")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    } else if let price {
                        Text(String(format: "после — останется %lld".tr, balance - price)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                } else {
                    Text("Баланс загружается…").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

// MARK: Нет доступа к камере

@MainActor enum MaketCamera {
    /// Камера запрещена или ограничена — скан не откроется.
    static var blocked: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }

    /// Доступ ещё не спрашивали — сначала объясняем зачем (один раз, с обходом «Не сейчас»).
    static var needsPrimer: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined }
    /// Перед сканом нужен экран камеры: объяснение или «Камера выключена».
    static var gate: Bool { blocked || needsPrimer }

    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// Скан комнаты, а если камера запрещена — экран «Нужен доступ к камере» с настройками и вводом размеров.
/// Вернулись из Настроек с доступом — скан начинается сам.
struct MaketScanGate: ViewModifier {
    @Binding var blocked: Bool
    var manual: () -> Void
    var scan: () -> Void = {}

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $blocked) {
            MaketCameraView(close: { blocked = false }, manual: {
                blocked = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { manual() }
            }, granted: {
                blocked = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { scan() }
            })
        }
    }
}

/// «Нужен доступ к камере»: зачем камера, как включить в три касания, «Открыть настройки» и «Ввести размеры вручную».
struct MaketCameraView: View {
    var close: () -> Void
    var manual: () -> Void
    var granted: () -> Void

    @State private var primer = MaketCamera.needsPrimer

    var body: some View {
        if primer { primerBody } else { deniedBody }
    }

    /// «Камера — для скана и фото»: зачем, что будет со снимками; спрашиваем один раз.
    private var primerBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image("onb-room3d").resizable().scaledToFill()
                .frame(maxWidth: .infinity).frame(height: 260).clipped()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 6)
            Text("Камера — для скана и фото").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
            VStack(alignment: .leading, spacing: 12) {
                Label("Скан комнаты за 2 минуты", systemImage: "viewfinder")
                Label("Фото до и после — к этапам", systemImage: "camera")
                Label("Чеки по QR — в траты", systemImage: "doc.text")
            }
            .font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Text("Снимки остаются в вашем объекте. Спросим один раз.").font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            MaketButton(title: "Разрешить камеру", icon: "camera", fill: true) {
                AVCaptureDevice.requestAccess(for: .video) { ok in
                    DispatchQueue.main.async {
                        if ok { granted() } else { primer = false }
                    }
                }
            }
            Button("Не сейчас") { close() }
                .font(.headline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
        }
        .padding(20)
        .background { MeshBackground() }
    }

    private var deniedBody: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    Text("Скан комнаты").font(.headline).foregroundStyle(Theme.ink)
                    HStack {
                        CircleGlassButton("xmark", label: "Закрыть") { close() }
                        Spacer()
                    }
                }
                MaketIcon(asset: "i3d_scan", symbol: "viewfinder", size: 140)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "video.slash.fill").font(.title3.weight(.bold)).foregroundStyle(Theme.onStatus)
                            .frame(width: 54, height: 54).background(Theme.danger, in: MaketPlate())
                            .overlay(MaketPlate().strokeBorder(Theme.background, lineWidth: 4))
                            .offset(x: 14, y: 14)
                    }
                    .padding(.vertical, 10)
                Text("Нужен доступ к камере").font(.title.weight(.heavy)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                Text("Камера снимает комнату, а мы собираем из снимков 3D‑макет и план. Сейчас доступ выключен.")
                    .font(.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Как включить — 3 касания").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        .padding(.bottom, 6)
                    step(1, symbol: "gearshape.fill", title: "Настройки".tr)
                    Divider().overlay(Theme.hairline)
                    step(2, symbol: "app.fill", title: Brand.name)
                    Divider().overlay(Theme.hairline)
                    step(3, symbol: "camera.fill", title: "Камера".tr, toggle: true)
                }
                .padding(18)
                .softCard(radius: 26)
                Text("Вернётесь — скан начнётся сам").font(.subheadline).foregroundStyle(Theme.muted)
                MaketButton(title: "Открыть настройки", icon: "gearshape", fill: true) { MaketCamera.openSettings() }
                MaketButton(title: "Ввести размеры вручную", icon: "ruler", primary: false, fill: true, action: manual)
            }
            .padding(20)
        }
        .background { MeshBackground() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { granted() }
        }
    }

    private func step(_ number: Int, symbol: String, title: String, toggle: Bool = false) -> some View {
        HStack(spacing: 14) {
            Text(verbatim: "\(number)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                .frame(width: 30, height: 30).background(Theme.panelRaised, in: MaketPlate())
            Image(systemName: symbol).font(.headline).foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            Spacer()
            if toggle {
                MaketPlate().fill(Theme.success).frame(width: 52, height: 32)
                    .overlay(alignment: .trailing) { Circle().fill(Color.white).frame(width: 28, height: 28).padding(2) }
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Экран «Нужен доступ к камере» переходом (из этапов и объекта).
struct MaketCameraScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var manual = false

    var body: some View {
        MaketCameraView(close: { dismiss() }, manual: { manual = true }, granted: {
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { store.showRoomScan = true }
        })
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .navigationDestination(isPresented: $manual) { MaketManualRoomView() }
    }
}

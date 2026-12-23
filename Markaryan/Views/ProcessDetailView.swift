import SwiftUI

// MARK: - «Что сейчас происходит»: подробности долгого процесса (смета по документам, рендеры, дом и улица в 360°,
// видеоролик прогулки). Открывается касанием плашки задачи в приложении или карточки процесса в Dynamic Island / на экране
// блокировки. Сверху — что делается, крупные проценты, линейка и сколько осталось; под ними — можно ли уйти и где искать
// готовое; ниже шаги, кадры в работе и журнал. Внизу закреплено одно главное: готово — «Смотреть», не вышло — «Повторить»,
// идёт — «Остановить». Несколько задач — переключатель сверху и листание.

struct ProcessDetailView: View {
    /// С какого процесса начать; nil — с самого свежего.
    var startID: String?
    /// «Открыть» ведёт к экрану процесса. false — подробности открыты с самого экрана процесса (прогулка, дом):
    /// тогда показываем только этот процесс и без «Открыть».
    var opensScreen = true

    @ObservedObject private var center = TaskCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ""
    @State private var stopping: TaskCenter.Item?

    /// Процессы на экране: свежие первыми (как на плашке) и процесс, о котором знает только карточка Dynamic Island.
    private var list: [TaskCenter.Item] {
        var all = Array(center.items.reversed())
        if let startID, !all.contains(where: { $0.id == startID }), let orphan = center.item(startID) { all.insert(orphan, at: 0) }
        return opensScreen ? all : all.filter { $0.id == startID }
    }

    var body: some View {
        let items = list
        NavigationStack {
            Group {
                if items.isEmpty {
                    MaketEmptyState(clip: "ai", title: "Сейчас ничего не делается",
                                    text: "Запустите рендер, смету или прогулку — здесь будет видно, сколько осталось.", page: true)
                } else {
                    VStack(spacing: 0) {
                        if items.count > 1 { switcher(items) }
                        TabView(selection: $selection) {
                            ForEach(items) { item in
                                ProcessDetailPage(item: item, frames: center.frames(item.id), opensScreen: opensScreen,
                                                  orphan: !center.items.contains { $0.id == item.id },
                                                  open: { open(item) }, stop: { stopping = item },
                                                  retry: { retry(item) }, hide: { hide(item) })
                                    .tag(item.id)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                    }
                }
            }
            .screenBackground()
            .navigationTitle("Что сейчас происходит")
            .navigationBarTitleDisplayMode(.inline)
            // Не «Готово»: рядом с идущей задачей это слово читалось бы как её итог.
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .modifier(StopTaskConfirmation(item: $stopping))
            .onAppear { pick(items.map(\.id)) }
            .onChange(of: items.map(\.id)) { _, ids in if !ids.contains(selection) { selection = ids.first ?? "" } }
            .onChange(of: startID) { _, id in if let id, items.contains(where: { $0.id == id }) { selection = id } }
        }
        .presentationDragIndicator(.visible)
    }

    private func pick(_ ids: [String]) {
        if let startID, ids.contains(startID) { selection = startID } else if !ids.contains(selection) { selection = ids.first ?? "" }
    }

    /// Переключатель процессов: значок функции, название и проценты (готовый — галочка).
    private func switcher(_ items: [TaskCenter.Item]) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        let on = item.id == selection
                        let function = ProcessFunction.resolve(id: item.id, kind: item.kind)
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy) { selection = item.id }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: function.known ? function.function.glyph : item.symbol)
                                    .font(.caption.weight(.bold))
                                Text(item.title.tr).lineLimit(1)
                                Text(verbatim: item.finished ? (item.failed ? "!" : "✓") : "\(ProcessDetailPage.percent(item)) %")
                                    .monospacedDigit().opacity(0.8)
                            }
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .maketChoice(on)
                        }
                        .buttonStyle(PremiumPressStyle())
                        .id(item.id)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
            }
            .onChange(of: selection) { _, id in withAnimation(.snappy) { reader.scrollTo(id, anchor: .center) } }
        }
    }

    // MARK: Действия

    /// «Открыть»: сам результат. Что лежит поверх вкладок, навигатор закроет сам и дождётся занятого экрана.
    private func open(_ item: TaskCenter.Item) {
        let id = item.id, kind = item.kind
        dismiss()
        TaskCenter.shared.open(id, section: kind)
    }

    private func retry(_ item: TaskCenter.Item) {
        let id = item.id
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            TaskCenter.shared.retry(id)
        }
    }

    /// «Скрыть»: готовый процесс уходит с плашки; идущий продолжается — закрываем только подробности.
    private func hide(_ item: TaskCenter.Item) {
        if item.finished || !center.items.contains(where: { $0.id == item.id }) {
            center.dismiss(item.id)
            if list.isEmpty { dismiss() }
        } else {
            dismiss()
        }
    }
}

/// Один процесс: функция и где она, ход, что делается сейчас, шаги, кадры в работе, журнал, кнопки.
private struct ProcessDetailPage: View {
    let item: TaskCenter.Item
    let frames: [RenderBatch.Entry]
    let opensScreen: Bool
    /// Процесс известен только карточке Dynamic Island (приложение перезапускали): ход — последний, что она видела.
    let orphan: Bool
    let open: () -> Void
    let stop: () -> Void
    let retry: () -> Void
    let hide: () -> Void

    private var resolved: (function: ProcessFunction, known: Bool) { ProcessFunction.resolve(id: item.id, kind: item.kind) }
    private var function: ProcessFunction { resolved.function }

    static func percent(_ item: TaskCenter.Item) -> Int {
        let value = item.finished && !item.failed ? 1 : min(1, max(0, item.progress))
        return Int((value * 100).rounded())
    }

    private var fraction: Double { item.finished && !item.failed ? 1 : min(1, max(0, item.progress)) }

    var body: some View {
        // Нечего нажать (задача идёт, остановить нельзя, открыть нечего) — и полосы под кнопки нет.
        if item.finished || opensScreen || canStop { page.maketPinned { buttons } } else { page }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                progressCard
                if let work, !item.finished { waitCard(work) }
                if !frames.isEmpty && !item.finished { framesCard }
                if !item.steps.isEmpty { stepsCard }
                if item.log.count > 1 { logCard }
            }
            .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Что это и сколько осталось

    private var work: AIWait? { AIWait(task: item.id) }

    /// «Смета по документам» у сметы (её название — имя документа), у остальных — название задачи.
    private var titleText: String {
        function == .smeta && resolved.known ? function.displayName.tr : item.title.tr
    }

    /// Чьё это: документ, комната или объект.
    private var placeText: String? {
        let place = function == .smeta && resolved.known ? item.title : item.place?.tr
        guard let place, !place.isEmpty, place != titleText else { return nil }
        return place
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                GradientIconTile(resolved.known ? function.glyph : item.symbol, size: 60, clip: work?.clip)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: titleText).maketFont(21, .black, relativeTo: .title3).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let placeText {
                        Text(verbatim: placeText).font(.subheadline).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if item.finished { outcome } else { going }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private var going: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(Self.percent(item)) %")
                    .maketFont(46, .black, relativeTo: .largeTitle, digits: true)
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: fraction))
                    .animation(.snappy, value: fraction)
                Spacer(minLength: 8)
                if let remaining = item.remaining {
                    Text(verbatim: remaining).font(.cardTitle).foregroundStyle(Theme.ink).multilineTextAlignment(.trailing)
                }
            }
            MaketRuler(progress: fraction)
            Text(verbatim: (item.detail ?? item.stage).tr).font(.cardTitle).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if item.detail != nil {
                Text(verbatim: item.stage.tr).font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 5) {
                Image(systemName: "clock").imageScale(.small).accessibilityHidden(true)
                Text("Идёт")
                Text(item.startedAt, style: .timer).monospacedDigit()
            }
            .font(.subheadline).foregroundStyle(Theme.muted)
            if orphan {
                Text("Приложение перезапускалось: показываем последний известный ход. Когда придёт ответ, он появится сам.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var outcome: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(item.failed ? "Не получилось" : "Готово").maketFont(21, .black, relativeTo: .title3)
            } icon: {
                Image(systemName: item.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").font(.title3.weight(.bold))
            }
            .foregroundStyle(item.failed ? Theme.danger : Theme.success)
            // «Готово» уже сказано — этап повторяем, только если в нём есть подробность или причина.
            if item.failed || item.stage.tr != "Готово".tr {
                Text(verbatim: item.stage.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: advice).font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            let took = item.updatedAt.timeIntervalSince(item.startedAt)
            // У готового из прошлого запуска начало неизвестно — времени не показываем.
            if took >= 1 {
                Text(verbatim: String(format: "Заняло %@".tr, Self.duration(took))).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Что нажать дальше.
    private var advice: String {
        guard item.failed else { return String(format: "Нажмите «%@» внизу.".tr, openTitle.tr) }
        return (item.retryable ? "Готовое сохранено — «Повторить» продолжит с того же места." : "Откройте экран функции и запустите ещё раз.").tr
    }

    // MARK: Можно ли уйти и где искать

    private func waitCard(_ work: AIWait) -> some View {
        let words = work.text(tr: { $0.tr })
        return VStack(alignment: .leading, spacing: 10) {
            // Незнакомый номер (новая функция): своими словами её не описать, чужими — неправда.
            if resolved.known {
                Text(verbatim: function.about.tr).font(.subheadline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            waitLine("arrow.turn.up.left", words.leave)
            waitLine("iphone", words.app)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .accessibilityElement(children: .combine)
    }

    private func waitLine(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 22)
                .accessibilityHidden(true)
            Text(verbatim: text).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// «3:12» / «1:02:40».
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    // MARK: Шаги

    /// Текущий шаг: из процесса, иначе — по ходу.
    private var currentStep: Int {
        let count = item.steps.count
        if item.finished && !item.failed { return count }
        if let step = item.step { return min(max(0, step), count - 1) }
        return min(count - 1, Int(fraction * Double(count)))
    }

    private var stepsCard: some View {
        let current = currentStep
        return VStack(alignment: .leading, spacing: 4) {
            sectionTitle(Text("Шаги")).padding(.bottom, 4)
            ForEach(Array(item.steps.enumerated()), id: \.offset) { index, title in
                let done = index < current
                let now = index == current && !item.finished
                let failedHere = index == current && item.failed
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(done ? Theme.fill : (now ? Theme.accentTint : Theme.panelRaised))
                        if done {
                            Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
                        } else if failedHere {
                            Image(systemName: "exclamationmark").font(.footnote.weight(.heavy)).foregroundStyle(Theme.danger)
                        } else {
                            Text(verbatim: "\(index + 1)").font(.footnote.weight(.heavy).monospacedDigit())
                                .foregroundStyle(now ? Theme.accentDeep : Theme.faint)
                        }
                    }
                    .frame(width: 28, height: 28)
                    Text(verbatim: title)
                        .font(now ? Font.cardTitle : Font.body)
                        .foregroundStyle(done || now ? Theme.ink : Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if now {
                        Text("сейчас")
                            .font(.footnote.weight(.heavy)).foregroundStyle(Theme.accentDeep)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.accentTint, in: MaketPlate())
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(now ? Theme.panelRaised : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    // MARK: Кадры в работе

    private var framesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle(Text(verbatim: String(format: "В работе: %lld".tr, frames.count)))
            ForEach(Array(frames.enumerated()), id: \.offset) { _, frame in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Image(systemName: Self.icon(frame.step)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: frame.title.isEmpty ? "Картинка".tr : frame.title.tr)
                                .font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(verbatim: frame.step.title.tr)
                                .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(verbatim: "\(Int((frame.fraction * 100).rounded())) %")
                            .font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.ink)
                    }
                    MaketRuler(progress: max(0.02, frame.fraction), height: 14)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private static func icon(_ step: RenderStep) -> String {
        switch step {
        case .snapshot: return "cube.transparent"
        case .drawing: return "paintbrush.pointed.fill"
        case .waiting: return "pause.circle"
        case .retrying: return "arrow.clockwise"
        case .floor: return "square.bottomhalf.filled"
        case .saving: return "square.and.arrow.down"
        case .done: return "checkmark"
        case .checking: return "ruler"
        case .fixing: return "wrench.and.screwdriver"
        case .stitching: return "circle.hexagongrid"
        }
    }

    // MARK: Журнал

    /// Свёрнут: нужен, когда что‑то идёт не так, а не каждому.
    private var logCard: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(item.log.reversed())) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: entry.time.formatted(.dateTime.hour().minute().second()))
                            .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                            .frame(minWidth: 58, alignment: .leading)
                        Text(verbatim: entry.text).font(.footnote).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 10)
        } label: {
            sectionTitle(Text("Подробно по времени")).frame(minHeight: 44)
        }
        .tint(Theme.accent)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .softCard()
    }

    // MARK: Кнопки

    /// Кнопка называет то, что откроется: «Смотреть», «Открыть смету».
    private var openTitle: String { item.action ?? item.address?.button ?? "Открыть" }

    /// Одно главное дело: готово — открыть, не вышло — повторить. Пока идёт, главного нет — только «Открыть» и «Остановить».
    @ViewBuilder private var buttons: some View {
        if !item.finished {
            MaketButtonRow {
                if opensScreen { plain("Открыть", "arrow.up.forward", .second, open) }
                if canStop { plain("Остановить", "stop.fill", .danger, stop) }
            }
        } else if item.retryable && !orphan {
            PrimaryButton(title: "Повторить", icon: "arrow.clockwise") { retry() }
            if opensScreen { plain("Открыть", "arrow.up.forward", .second, open) }
            hideLink
        } else {
            if opensScreen { PrimaryButton(title: openTitle, icon: "arrow.up.forward") { open() } }
            hideLink
        }
    }

    private var canStop: Bool { item.stoppable && !orphan }

    private func plain(_ title: String, _ icon: String, _ kind: MaketButtonKind, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { MaketButtonFace(title: title, icon: icon, kind: kind) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    /// Убрать с плашки: сам результат остаётся на своём месте.
    private var hideLink: some View {
        Button { Haptics.tap(); hide() } label: {
            Text("Скрыть").font(.headline).foregroundStyle(Theme.inkSecondary)
                .frame(maxWidth: .infinity).frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PremiumPressStyle())
    }

    private func sectionTitle(_ title: Text) -> some View {
        title.sectionTitleStyle().accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Функция процесса: название, вкладка и что она делает (тексты приложения; у расширения своих строк нет)

extension ProcessFunction {
    /// Название функции (по‑русски; на экране — через перевод).
    var displayName: String {
        switch self {
        case .smeta: return "Смета по документам"
        case .render: return "Рендер"
        case .design: return "Дизайн‑презентация"
        case .house360: return "Дом в 360°"
        case .housephotos: return "Картинки дома"
        case .walk: return "Видеоролик прогулки"
        case .live360: return "Фото 360°"
        case .street360: return "Улица в 360°"
        }
    }

    /// Что функция делает — простыми словами.
    var about: String {
        switch self {
        case .smeta: return "ИИ читает листы проекта, считает объёмы, подбирает цены и проверяет итог второй раз."
        case .render: return "ИИ рисует картинку, похожую на фото, а iPhone сверяет, что стены и мебель на своих местах."
        case .design: return "ИИ рисует комнату с нескольких сторон — из картинок соберётся презентация."
        case .house360: return "ИИ рисует круговые картинки вокруг дома — из каждой точки можно осмотреться."
        case .housephotos: return "ИИ рисует дом снаружи по его макету — картинки, похожие на фото."
        case .walk: return "ИИ рисует прогулку по комнатам, а iPhone собирает из картинок видео."
        case .live360: return "ИИ рисует круговые картинки комнат — по ним можно ходить и осматриваться."
        case .street360: return "ИИ рисует улицу вокруг дома — вид из окон и с участка."
        }
    }
}

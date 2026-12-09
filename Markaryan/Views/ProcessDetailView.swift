import SwiftUI

// MARK: - «Что сейчас происходит»: подробности долгого процесса (смета по документам, рендеры, дом и улица в 360°,
// кино‑прогулка). Открывается касанием плашки задачи в приложении или карточки процесса в Dynamic Island / на экране
// блокировки. Видно, какая функция идёт и где она живёт (вкладка → функция · объект), крупные проценты и шкала, сколько
// идёт и сколько осталось, шаги с текущим, кадры в работе (у рендеров — каждый со своим этапом), журнал последних этапов
// и кнопки «Открыть», «Остановить», «Повторить», «Скрыть». Несколько процессов — переключатель сверху и листание.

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
                    ContentUnavailableView("Процессов нет", systemImage: "checkmark.circle",
                                           description: Text("Новые процессы появятся на плашке внизу экрана и в Dynamic Island."))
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
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Что сейчас происходит")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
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
                                Text(verbatim: item.title).lineLimit(1)
                                Text(verbatim: item.finished ? (item.failed ? "!" : "✓") : "\(ProcessDetailPage.percent(item)) %")
                                    .monospacedDigit().opacity(0.8)
                            }
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background {
                                if on {
                                    Capsule().fill(function.function.look.fill)
                                } else {
                                    Capsule().fill(Theme.panel)
                                }
                            }
                            .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: on ? 0 : 1))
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

    /// «Открыть»: лист закрывается, затем — экран процесса (или его вкладка, если приложение перезапускали).
    private func open(_ item: TaskCenter.Item) {
        let id = item.id, kind = item.kind
        let known = center.items.contains { $0.id == id }
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            if known { TaskCenter.shared.open(id) } else { TaskCenter.shared.openKind?(kind) }
        }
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
    private var look: ProcessLook { function.look }

    static func percent(_ item: TaskCenter.Item) -> Int {
        let value = item.finished && !item.failed ? 1 : min(1, max(0, item.progress))
        return Int((value * 100).rounded())
    }

    private var fraction: Double { item.finished && !item.failed ? 1 : min(1, max(0, item.progress)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                progressCard
                nowCard
                if !item.steps.isEmpty { stepsCard }
                if !frames.isEmpty && !item.finished { framesCard }
                if !item.log.isEmpty { logCard }
                buttons
            }
            .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 28)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Функция и где она

    /// «Смета по документам» у сметы (её название — имя документа), у остальных — название задачи.
    private var titleText: String {
        function == .smeta && resolved.known ? function.displayName.tr : item.title
    }

    /// «Вкладка «Дизайн» → Кино‑прогулка · Квартира на Ленина».
    private var whereText: String {
        let what: String
        let place: String?
        if function == .smeta && resolved.known {
            what = function.displayName.tr
            place = item.title
        } else {
            what = item.title
            place = item.place?.tr
        }
        var text = String(format: "Вкладка «%@»".tr, function.tabTitle.tr) + " → " + what
        if let place, !place.isEmpty, place != what { text += " · " + place }
        return text
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle().fill(look.sheen)
                Image(systemName: resolved.known ? function.glyph : item.symbol)
                    .font(.title3.weight(.bold)).foregroundStyle(Color.white)
            }
            .frame(width: 54, height: 54)
            .shadow(color: look.deep.opacity(0.35), radius: 10, x: 0, y: 5)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: titleText)
                    .font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Label {
                    Text(verbatim: whereText).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "mappin.and.ellipse")
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: Ход

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(Self.percent(item)) %")
                    .font(.system(size: 52, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(item.failed ? Theme.danger : Theme.ink)
                    .contentTransition(.numericText(value: fraction))
                    .animation(.snappy, value: fraction)
                Spacer(minLength: 8)
                status
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panelRaised)
                    Capsule().fill(item.failed ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(look.fill))
                        .frame(width: max(10, geo.size.width * CGFloat(fraction)))
                        .animation(.easeOut(duration: 0.5), value: fraction)
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            HStack(spacing: 6) {
                Image(systemName: "clock").imageScale(.small)
                if item.finished {
                    Text(verbatim: String(format: "Заняло %@".tr, Self.duration(item.updatedAt.timeIntervalSince(item.startedAt))))
                } else {
                    Text("Идёт")
                    Text(item.startedAt, style: .timer).monospacedDigit().fixedSize()
                }
                Spacer(minLength: 6)
                if !item.finished, let remaining = item.remaining {
                    Text(verbatim: remaining).lineLimit(1).fixedSize()
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.inkSecondary)
        }
        .padding(16)
        .softCard(radius: 22)
    }

    private var status: some View {
        let text: Text
        let color: Color
        if !item.finished {
            text = Text("Идёт"); color = look.deep
        } else if item.failed {
            text = Text("Не вышло"); color = Theme.danger
        } else {
            text = Text("Готово"); color = Theme.success
        }
        return text
            .font(.caption.weight(.heavy))
            .foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(color.opacity(0.12), in: Capsule())
    }

    /// «3:12» / «1:02:40».
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    // MARK: Сейчас

    private var nowCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(item.finished ? Text("Итог") : Text("Сейчас"), icon: item.finished ? "flag.checkered" : "waveform.path.ecg")
            Text(verbatim: item.detail ?? item.stage)
                .font(.headline).foregroundStyle(item.failed ? Theme.danger : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if item.detail != nil, !item.finished {
                Text(verbatim: item.stage)
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: explanation)
                .font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if orphan {
                Label("Приложение перезапускалось — показываем то, что видит карточка в Dynamic Island.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    /// Простыми словами: что делает функция (а в конце — что дальше).
    private var explanation: String {
        if item.finished {
            if item.failed { return (item.retryable ? "Готовое сохранено — «Повторить» продолжит с того же места." : "Откройте экран функции и запустите ещё раз.").tr }
            return "Готово — «Открыть» покажет результат.".tr
        }
        return function.about.tr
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
            sectionTitle(Text("Шаги"), icon: "list.number")
                .padding(.bottom, 4)
            ForEach(Array(item.steps.enumerated()), id: \.offset) { index, title in
                let done = index < current
                let now = index == current && !item.finished
                let failedHere = index == current && item.failed
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(done ? AnyShapeStyle(look.fill) : AnyShapeStyle(now ? look.mid.opacity(0.18) : Theme.panelRaised))
                        if done {
                            Image(systemName: "checkmark").font(.caption2.weight(.heavy)).foregroundStyle(Color.white)
                        } else if failedHere {
                            Image(systemName: "exclamationmark").font(.caption2.weight(.heavy)).foregroundStyle(Theme.danger)
                        } else {
                            Text(verbatim: "\(index + 1)").font(.caption2.weight(.heavy).monospacedDigit())
                                .foregroundStyle(now ? look.deep : Theme.faint)
                        }
                    }
                    .frame(width: 24, height: 24)
                    Text(verbatim: title)
                        .font(now ? Font.subheadline.weight(.bold) : Font.subheadline)
                        .foregroundStyle(done || now ? Theme.ink : Theme.muted)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    if now {
                        Text("сейчас")
                            .font(.caption2.weight(.heavy)).foregroundStyle(look.deep)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(look.mid.opacity(0.18), in: Capsule())
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(now ? look.mid.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    // MARK: Кадры в работе

    private var framesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(Text(verbatim: String(format: "В работе: %lld".tr, frames.count)), icon: "square.stack.3d.up")
            ForEach(Array(frames.enumerated()), id: \.offset) { _, frame in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: Self.icon(frame.step)).font(.footnote.weight(.bold)).foregroundStyle(look.deep)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: frame.title.isEmpty ? "Кадр".tr : frame.title.tr)
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(verbatim: frame.step.title.tr)
                                .font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(verbatim: "\(Int((frame.fraction * 100).rounded())) %")
                            .font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.panelRaised)
                            Capsule().fill(look.fill)
                                .frame(width: max(6, geo.size.width * CGFloat(min(1, max(0, frame.fraction)))))
                                .animation(.easeOut(duration: 0.4), value: frame.fraction)
                        }
                    }
                    .frame(height: 5)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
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

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(Text("Журнал"), icon: "clock.arrow.circlepath")
            let entries = Array(item.log.reversed())
            ForEach(entries) { entry in
                let latest = entry.id == entries.first?.id
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: entry.time.formatted(.dateTime.hour().minute().second()))
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                        .frame(minWidth: 58, alignment: .leading)
                    Text(verbatim: entry.text)
                        .font(latest ? Font.footnote.weight(.semibold) : Font.footnote)
                        .foregroundStyle(latest ? Theme.ink : Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    // MARK: Кнопки

    private var buttons: some View {
        VStack(spacing: 10) {
            if item.retryable && !orphan {
                PrimaryButton(title: "Повторить", icon: "arrow.clockwise") { retry() }
            }
            if opensScreen {
                if item.retryable && !orphan {
                    Button { Haptics.tap(); open() } label: { SecondaryActionLabel(title: "Открыть", icon: "arrow.up.forward.app") }
                        .buttonStyle(PremiumPressStyle())
                } else {
                    PrimaryButton(title: item.finished ? (item.action ?? "Открыть") : "Открыть", icon: "arrow.up.forward.app") { open() }
                }
            }
            if item.stoppable && !item.finished && !orphan {
                Button { Haptics.tap(); stop() } label: {
                    Label("Остановить", systemImage: "stop.fill")
                        .font(.headline).foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity).frame(minHeight: 50)
                        .background(Theme.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PremiumPressStyle())
            }
            Button { Haptics.tap(); hide() } label: {
                Text("Скрыть")
                    .font(.headline).foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity).frame(minHeight: 46)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PremiumPressStyle())
            if !item.finished && !orphan {
                Text("Процесс продолжится и после «Скрыть» — ход виден на плашке и в Dynamic Island.")
                    .font(.caption).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 4)
    }

    private func sectionTitle(_ title: Text, icon: String) -> some View {
        Label { title } icon: { Image(systemName: icon) }
            .font(.caption.weight(.heavy))
            .textCase(.uppercase)
            .foregroundStyle(Theme.muted)
    }
}

// MARK: - Функция процесса: название, вкладка и что она делает (тексты приложения; у расширения своих строк нет)

extension ProcessFunction {
    /// Название функции (по‑русски; на экране — через перевод).
    var displayName: String {
        switch self {
        case .smeta: return "Смета по документам"
        case .render: return "Рендер комнаты"
        case .design: return "Дизайн‑презентация"
        case .house360: return "Дом в 360°"
        case .housephotos: return "Фотореализм дома"
        case .walk: return "Кино‑прогулка"
        case .live360: return "Живой рендер 360°"
        case .street360: return "Улица в 360°"
        }
    }

    /// Вкладка, где функция живёт (та же, что открывает «Открыть» без своего экрана: смета → «Смета», остальное → «Дизайн»).
    var tabTitle: String { self == .smeta ? "Смета" : "Дизайн" }

    /// Что функция делает — простыми словами.
    var about: String {
        switch self {
        case .smeta: return "ИИ читает листы проекта, считает объёмы, подбирает нормы и рыночные цены, затем аудитор проверяет смету."
        case .render: return "ИИ рисует фотореалистичный кадр по точной 3D‑модели комнаты, а iPhone сверяет, что стены и мебель на своих местах."
        case .design: return "ИИ рисует фото комнаты с нескольких ракурсов по точной модели — из них собирается дизайн‑презентация."
        case .house360: return "ИИ рисует круговые панорамы вокруг дома — из каждой точки можно осмотреться на 360°."
        case .housephotos: return "ИИ превращает кадры 3D‑модели дома в фотореалистичные снимки фасада."
        case .walk: return "ИИ дорисовывает кадры прогулки по комнатам, затем iPhone снимает из них видео."
        case .live360: return "ИИ рисует панорамы 360° в точках прогулки — по ним можно ходить и осматриваться."
        case .street360: return "ИИ рисует панорамы улицы вокруг дома — вид из окон и с участка."
        }
    }
}

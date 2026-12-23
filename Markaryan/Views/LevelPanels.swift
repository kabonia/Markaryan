import SwiftUI

// MARK: - Уровень: точность и настройка, свой уклон, настройка в два положения
// Это не отдельные окна, а части того же экрана: они поворачиваются вместе с ним, когда телефон лежит на боку.

enum LevelPanel: Equatable { case accuracy, custom }

/// Карточка поверх инструмента: заголовок, крестик, содержимое; не поместилось — прокручивается.
struct LevelPanelCard<Content: View>: View {
    /// Русский ключ.
    let title: String
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(title.tr)
                    .maketFont(21, .black, relativeTo: .title3).tracking(-0.5)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                CircleGlassButton("xmark", label: "Закрыть", size: 46, action: close)
            }
            ViewThatFits(in: .vertical) {
                content()
                ScrollView { content() }
            }
        }
        .padding(16)
        .background(Theme.sheet, in: RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        .frame(maxWidth: 620)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }
}

// MARK: - Точность и настройка

struct LevelAccuracyPanel: View {
    @ObservedObject var model: LevelModel
    let onFlatness: (() -> Void)?
    let start: (LevelCalibrator.Surface) -> Void

    /// Жёлтая кнопка одна: у того положения, в котором телефон сейчас, если оно ещё не настроено.
    private var first: LevelCalibrator.Surface? {
        let now: LevelCalibrator.Surface = model.face.mode == .flat ? .flat : .edge
        if !isSet(now) { return now }
        let other: LevelCalibrator.Surface = now == .flat ? .edge : .flat
        return isSet(other) ? nil : other
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: "Телефон ошибается на 0,2–0,5° — это %@. Полку повесить хватит, принимать стены — нет.".tr, LevelWords.plainError))
                .font(.subheadline).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            block(.flat)
            block(.edge)
            if model.dropped != nil { undo }
            if let onFlatness {
                MaketActionGroup {
                    MaketActionRow(symbol: "square.grid.3x3.fill", title: "Ровность стен",
                                   detail: "Горбы, ямы и отклонение стены — камерой, для приёмки", clip: "shield", action: onFlatness)
                }
            }
        }
    }

    private func isSet(_ surface: LevelCalibrator.Surface) -> Bool {
        surface == .flat ? model.calibration.flat != nil : model.calibration.edge != nil
    }

    private func block(_ surface: LevelCalibrator.Surface) -> some View {
        let ready = isSet(surface)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                LevelModeIcon(mode: surface == .flat ? .flat : .horizon, size: 21)
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Theme.panelRaised, in: MaketPlate(limit: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text((surface == .flat ? "Плашмя: пол, стол, поддон" : "На ребре: полка, стена, труба").tr)
                        .font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    Text(ready ? status(surface) : why(surface))
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button { Haptics.tap(); start(surface) } label: {
                    MaketButtonFace(title: ready ? "Настроить ещё раз" : "Настроить", kind: first == surface ? .primary : .second)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                if ready {
                    Button { Haptics.tap(); model.reset(surface) } label: { MaketButtonFace(title: "Сбросить", kind: .danger) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
        }
        .padding(14)
        .softCard()
    }

    private func why(_ surface: LevelCalibrator.Surface) -> String {
        surface == .flat
            ? "Выпуклая камера не даёт телефону лечь ровно. Настройте один раз — или кладите его на край стола, чтобы камера свисала, либо в чехле.".tr
            : "Настройка уберёт ошибку самого датчика.".tr
    }

    private func status(_ surface: LevelCalibrator.Surface) -> String {
        let date = surface == .flat ? model.calibration.flatDate : model.calibration.edgeDate
        let size = surface == .flat ? model.calibration.flatDegrees : model.calibration.edge.map(abs)
        let day = date?.formatted(.dateTime.day().month(.abbreviated).locale(AcceptanceUnits.locale)) ?? ""
        return String(format: "Настроено %@, поправка %@. Надели или сняли чехол — настройте ещё раз.".tr, day, LevelWords.degrees(size ?? 0))
    }

    private var undo: some View {
        HStack(spacing: 10) {
            Text("Настройка сброшена").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { Haptics.tap(); model.undoReset() } label: {
                Text("Вернуть").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accentDeep)
                    .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 14).padding(.trailing, 2)
        .background(Theme.accentTint, in: MaketPlate())
    }
}

// MARK: - Свой уклон

struct LevelCustomPanel: View {
    /// Наклон прямо сейчас, % — чтобы повторить уклон уже лежащей трубы или пола.
    let current: Double
    let done: (Double) -> Void
    @State private var percent: Double
    @State private var unit = LevelUnit.percent

    init(start: Double, current: Double, done: @escaping (Double) -> Void) {
        self.current = current
        self.done = done
        _percent = State(initialValue: start)
    }

    private static let common = [1, 1.5, 2.5, 5, 8, 12]

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                step("minus", label: "Меньше", by: -1)
                Text(LevelWords.target(.custom(percent), unit))
                    .maketFont(46, .black, relativeTo: .largeTitle, digits: true).tracking(-1.5)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                step("plus", label: "Больше", by: 1)
            }
            PillSegmented(selection: $unit, segments: [PillSegment("Проценты", value: .percent), PillSegment(Units.imperial ? "На фут" : "На метр", value: .perMeter),
                                                       PillSegment("Градусы", value: .degrees)], style: .neutral)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.common, id: \.self) { value in
                        chip(LevelWords.percent(value, digits: 0...1), selected: abs(percent - value) < 0.001) { percent = value }
                    }
                }
            }
            if LevelSlope.customRange.contains(current) {
                Button { Haptics.selection(); percent = (current * 10).rounded() / 10 } label: {
                    MaketButtonFace(title: String(format: "Взять как сейчас: %@".tr, LevelWords.percent(current)), kind: .second)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            Button { Haptics.tap(); done(percent) } label: { MaketButtonFace(title: "Готово") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Text(title).font(.subheadline.weight(.bold)).padding(.horizontal, 15).frame(minHeight: 46).maketChoice(selected)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Держите — число бежит дальше само.
    private func step(_ symbol: String, label: String, by sign: Double) -> some View {
        Button { Haptics.selection(); change(by: sign) } label: {
            Image(systemName: symbol).font(.system(size: 24, weight: .black)).foregroundStyle(Theme.ink)
                .frame(width: 64, height: 64)
                .glassPanel(in: MaketPlate(), chip: true)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(Text(label.tr))
    }

    /// На один шаг в тех единицах, что на экране: 0,1 %, 1 мм на метр или 0,1°.
    private func change(by sign: Double) {
        let next: Double
        switch unit {
        case .percent: next = (percent * 10 + sign).rounded() / 10
        case .perMeter: next = (percent * 10 + sign).rounded() / 10
        case .degrees:
            let degrees = (LevelMath.degrees(percent: percent) * 10 + sign).rounded() / 10
            next = LevelMath.percent(max(degrees, 0))
        }
        percent = min(max(next, LevelSlope.customRange.lowerBound), LevelSlope.customRange.upperBound)
    }
}

// MARK: - Настройка в два положения

/// Телефон кладут, поворачивают на пол‑оборота и ждут толчка: нажимать ничего не нужно. На рисунке — стол сверху:
/// отметки стоят на столе, как настоящие, а телефон на рисунке лежит так же, как в жизни.
struct LevelTuningView: View {
    let tuning: LevelModel.Tuning
    let wide: Bool
    let retry: () -> Void
    let close: () -> Void

    private var isDone: Bool {
        if case .done = tuning.step { return true }
        return false
    }

    private var failed: LevelCalibrator.Trouble? {
        if case .failed(let trouble) = tuning.step { return trouble }
        return nil
    }

    private var still: Double {
        switch tuning.step {
        case .place(let still), .again(let still): return still
        case .turn, .done, .failed: return 0
        }
    }

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 18))
        layout {
            LevelTable(tuning: tuning, still: still)
                .frame(maxWidth: 420, maxHeight: 420)
                .overlay { if isDone { mark("checkmark") } else if failed != nil { mark("exclamationmark") } }
            VStack(spacing: 14) {
                words
                buttons
            }
            .frame(maxWidth: 460)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var words: some View {
        VStack(spacing: 8) {
            Text(title).maketFont(24, .black, relativeTo: .title2).tracking(-0.6).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail).maketFont(17, .medium, relativeTo: .body, digits: true).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var title: String {
        let flat = tuning.surface == .flat
        switch tuning.step {
        case .place: return (flat ? "1. Положите телефон на стол" : "1. Поставьте телефон на длинное ребро").tr
        case .turn: return (flat ? "2. Поверните на пол‑оборота" : "2. Поверните экраном от себя").tr
        case .again: return "Не трогайте секунду".tr
        case .done: return "Готово".tr
        case .failed: return "Не получилось".tr
        }
    }

    private var detail: String {
        let flat = tuning.surface == .flat
        switch tuning.step {
        case .place(let still):
            if still > 0 { return "Не трогайте — замеряем".tr }
            return (flat ? "Экраном вверх, и уберите руку. Стол может быть и не ровным." : "На стол, экраном к себе. Прислоните к коробке, чтобы стоял сам.").tr
        case .turn(let degrees):
            return flat ? String(format: "На том же месте, верхом к себе. Повёрнуто на %lld° из 180°.".tr, min(Int(abs(degrees)), 360))
                : "На том же месте и на том же ребре. Ждите сигнала — смотреть на экран не нужно.".tr
        case .again: return "Замеряем второй раз".tr
        case .done(let made):
            let size = flat ? made.flatDegrees : made.edge.map(abs)
            return String(format: "Поправка %@ — уровень уже её учитывает.".tr, LevelWords.degrees(size ?? 0))
        case .failed(.tooBig): return "Телефон сдвинулся или лёг в другое место. Начните сначала.".tr
        case .failed(.otherEdge): return "Телефон встал на другое ребро. Поворачивайте его вокруг, как карусель, не переворачивая.".tr
        }
    }

    @ViewBuilder private var buttons: some View {
        if failed != nil {
            Button { Haptics.tap(); retry() } label: { MaketButtonFace(title: "Начать сначала", icon: "arrow.counterclockwise") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        Button { Haptics.tap(); close() } label: { MaketButtonFace(title: isDone ? "Готово" : "Отмена", kind: isDone ? .primary : .second) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 46, weight: .black))
            .foregroundStyle(Theme.onStatus)
            .frame(width: 96, height: 96)
            .background(isDone ? Theme.success : Theme.danger, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: Theme.raisedShadow, radius: 12, x: 0, y: 6)
            .accessibilityHidden(true)
    }
}

/// Стол сверху и телефон на нём.
private struct LevelTable: View {
    let tuning: LevelModel.Tuning
    let still: Double

    /// Сколько повернули, градусы: > 0 — против часовой, если смотреть сверху.
    private var turned: Double {
        switch tuning.step {
        case .turn(let degrees): return degrees
        case .again, .done: return tuning.turned
        case .place, .failed: return 0
        }
    }

    var body: some View {
        GeometryReader { box in
            let side = min(box.size.width, box.size.height)
            ZStack {
                Canvas { context, _ in LevelArt.table(context, side: side, turned: turned) }
                    .frame(width: side, height: side)
                    .rotationEffect(.degrees(ring))
                Canvas { context, _ in LevelArt.phone(context, side: side, standing: tuning.surface == .edge) }
                    .frame(width: side, height: side)
                    .rotationEffect(.degrees(phone))
                Circle()
                    .trim(from: 0, to: still)
                    .stroke(Theme.success, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: side, height: side)
            }
            .frame(width: box.size.width, height: box.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// Плашмя экран едет вместе с телефоном, поэтому на нём поворачивается стол — а в жизни он стоит на месте.
    /// На ребре смотрим со стороны: стол стоит, поворачивается полоска телефона.
    private var ring: Double { tuning.surface == .flat ? turned - Double(tuning.facing.rawValue) : 0 }
    private var phone: Double { tuning.surface == .flat ? -Double(tuning.facing.rawValue) : -turned }
}

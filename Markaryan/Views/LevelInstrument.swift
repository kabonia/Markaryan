import SwiftUI

// MARK: - Уровень: инструмент на экране — рисунок (Views/LevelArt.swift), живой пузырёк, число и подсказка

/// Инструмент целиком. Касание — другие единицы.
struct LevelInstrument: View {
    let face: LevelModel.Face
    let text: LevelText
    let needle: LevelNeedle
    let paused: Bool
    /// Телефон на боку: число слева, что сделать — справа.
    let wide: Bool
    let onTap: () -> Void

    var body: some View {
        GeometryReader { box in
            let plan = LevelPlan(size: box.size, round: face.mode == .flat, wide: wide)
            Button(action: onTap) { picture(plan) }
                .buttonStyle(PressScaleStyle(scale: 0.985))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LevelWords.mode(face.mode)))
        .accessibilityValue(Text(text.voice))
        .accessibilityHint(Text("Касание меняет единицы: градусы, миллиметры на метр, проценты"))
        .accessibilityAddTraits([.isButton, .updatesFrequently])
        .accessibilityAction { onTap() }
    }

    private func picture(_ plan: LevelPlan) -> some View {
        ZStack(alignment: .topLeading) {
            LevelBody(plan: plan, lit: false)
            LevelBody(plan: plan, lit: true).opacity(face.isLevel ? 1 : 0)
            LevelFloat(plan: plan, needle: needle, paused: paused, points: face.fix != nil && !paused)
            LevelGlass(plan: plan)
            LevelReadout(plan: plan, text: text, lit: face.isLevel)
        }
        .animation(.easeOut(duration: 0.18), value: face.isLevel)
        .contentShape(Rectangle())
    }
}

// MARK: - Слои рисунка

/// Поле холста вокруг инструмента — иначе тень обрежется по его краю.
private let levelMargin: CGFloat = 34

/// Тело и дно колбы: рисуются один раз на размер.
private struct LevelBody: View, Equatable {
    let plan: LevelPlan
    let lit: Bool

    var body: some View {
        Canvas { context, _ in
            var art = context
            art.translateBy(x: levelMargin, y: levelMargin)
            LevelArt.body(art, plan, lit: lit)
            LevelArt.well(art, plan, lit: lit)
        }
        .padding(-levelMargin)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Риски и блик поверх пузырька.
private struct LevelGlass: View, Equatable {
    let plan: LevelPlan

    var body: some View {
        Canvas { context, _ in LevelArt.marks(context, plan) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Пузырёк: готовый рисунок, который каждый кадр только сдвигают, и стрелка на кольце глазка.
private struct LevelFloat: View {
    let plan: LevelPlan
    let needle: LevelNeedle
    let paused: Bool
    let points: Bool
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { timeline in
            frame(needle.advance(to: timeline.date.timeIntervalSinceReferenceDate, calm: calm))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func frame(_ bubble: LevelBubble) -> some View {
        let spot = plan.offset(bubble.place)
        // Вязкий: на ходу чуть вытягивается вдоль движения.
        let run = CGFloat(min(LevelMath.length(bubble.speed) * 0.045, 0.14))
        let course = plan.round ? atan2(-bubble.speed.y, bubble.speed.x) : 0
        return ZStack(alignment: .topLeading) {
            LevelBubbleArt(plan: plan)
                .rotationEffect(.radians(-course))
                .scaleEffect(x: 1 + run, y: 1 - run * 0.6)
                .rotationEffect(.radians(course))
                .position(x: plan.glass.midX + spot.width, y: plan.glass.midY + spot.height)
            if plan.round {
                LevelPointer(plan: plan)
                    .rotationEffect(.radians(atan2(bubble.place.y, -bubble.place.x)),
                                    anchor: UnitPoint(x: plan.glass.midX / plan.size.width, y: plan.glass.midY / plan.size.height))
                    .opacity(points ? 1 : 0)
            }
        }
    }
}

private struct LevelBubbleArt: View, Equatable {
    let plan: LevelPlan

    var body: some View {
        let margin = LevelArt.bubbleMargin
        Canvas { context, size in
            LevelArt.bubble(context, plan, center: CGPoint(x: size.width / 2, y: size.height / 2))
        }
        .frame(width: plan.bubble.width + margin * 2, height: plan.bubble.height + margin * 2)
    }
}

private struct LevelPointer: View, Equatable {
    let plan: LevelPlan

    var body: some View {
        Canvas { context, _ in LevelArt.pointer(context, plan) }
    }
}

// MARK: - Число и подсказка

private struct LevelReadout: View {
    let plan: LevelPlan
    let text: LevelText
    let lit: Bool

    private var ink: Color { lit ? .white : Theme.onAccent }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if plan.wide {
                place(plan.number) { VStack(spacing: 2) { number; caption(lines: 2) } }
                place(plan.note) { LevelNote(note: text.note, tall: true) }
            } else if plan.round {
                place(plan.number) { if lit { calm } else { pair } }
            } else {
                place(plan.number) {
                    VStack(spacing: 0) {
                        number
                        caption(lines: 1).padding(.bottom, 12)
                        note
                    }
                }
            }
        }
        .foregroundStyle(ink)
        // Инструмент и так крупный: дальше второго шага надписи росли бы друг на друга.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Под глазком тесно: число и подпись — в ряд, стык на трёх пятых ширины.
    private var pair: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                number.frame(width: plan.number.width * 0.58, alignment: .trailing)
                caption(lines: 2).frame(maxWidth: .infinity, alignment: .leading)
            }
            note
        }
    }

    /// Под глазком ровно: галочка рядом со словом.
    private var calm: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                LevelNote(note: .done, tall: false)
                number
            }
            if text.note == .held { note } else { caption(lines: 1) }
        }
    }

    private func place<Content: View>(_ rect: CGRect, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private var number: some View {
        Text(text.main)
            .font(.system(size: plan.digits * (lit ? 0.9 : 1), weight: .semibold).monospacedDigit())
            .tracking(-plan.digits * 0.035)
            .multilineTextAlignment(.center)
            // «Уклон верный» на боку — в две строки, иначе буквы станут мелкими.
            .lineLimit(plan.wide && lit ? 2 : 1)
            .minimumScaleFactor(0.3)
            // Поля строки у крупных цифр пустые — подпись стоит ближе.
            .padding(.vertical, -plan.digits * 0.1)
    }

    private func caption(lines: Int) -> some View {
        Text(text.caption)
            .maketFont(20, .semibold, relativeTo: .title3, digits: true)
            .tracking(-0.2)
            .multilineTextAlignment(lines == 2 && !plan.wide ? .leading : .center)
            .lineLimit(lines)
            .minimumScaleFactor(0.55)
    }

    private var note: some View {
        LevelNote(note: text.note, tall: false).frame(height: LevelPlan.pill)
    }
}

/// Плашка на инструменте: что поднять, «Задержано» или галочка.
private struct LevelNote: View {
    let note: LevelText.Note
    /// На боку — стрелка над словами, строк до трёх.
    let tall: Bool

    var body: some View {
        switch note {
        case .none:
            Color.clear
        case .fix(let words, let side):
            plate(words, symbol: LevelWords.arrow(side), after: LevelWords.isRight(side), ink: Theme.sceneAccent)
        case .pose(let words):
            plate(words, symbol: "iphone.gen3", after: false, ink: Theme.onScene)
        case .held:
            plate("Задержано".tr, symbol: "pause.fill", after: false, ink: Theme.onScene)
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.Day.success)
                .frame(width: 46, height: LevelPlan.pill)
                .background(Color.white, in: MaketPlate(limit: 12))
        }
    }

    @ViewBuilder private func plate(_ words: String, symbol: String, after: Bool, ink: Color) -> some View {
        let icon = Image(systemName: symbol).font(.system(size: tall ? 24 : 17, weight: .semibold))
        let label = Text(words)
            .maketFont(17, .semibold, relativeTo: .headline)
            .multilineTextAlignment(.center)
            .lineLimit(tall ? 3 : 1)
            .minimumScaleFactor(0.6)
        Group {
            if tall {
                VStack(spacing: 6) { icon; label }
                    .padding(.vertical, 12)
            } else {
                HStack(spacing: 8) {
                    if !after { icon }
                    label
                    if after { icon }
                }
                .frame(minHeight: LevelPlan.pill)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 14)
        .background(Theme.photoTag, in: MaketPlate(limit: 12))
    }
}

// MARK: - Слова

/// Надписи инструмента — уже переведённые.
struct LevelText: Equatable {
    enum Note: Equatable {
        case none, held, done
        /// Что поднять и с какой стороны.
        case fix(String, LevelSide)
        /// Телефон стоит не так, как нужно закреплённому режиму.
        case pose(String)
    }

    var main = "—"
    var caption = ""
    var note = Note.none

    init(face: LevelModel.Face, slope: LevelSlope, unit: LevelUnit, held: Bool, live: Bool) {
        guard live else { return }
        guard face.fits else {
            note = .pose((face.mode == .flat ? "Положите телефон экраном вверх" : "Поставьте телефон на ребро").tr)
            return
        }
        if face.isLevel {
            main = LevelWords.level(slope)
            let size = slope.isLevel ? LevelWords.degrees(face.off.degrees) : LevelWords.percent(face.now.percent)
            let drop = LevelWords.onMeter(slope.isLevel ? face.off.millimeters : face.now.millimeters)
            caption = "\(size) · \(drop)"
            note = held ? .held : .done
            return
        }
        // Круче 45° миллиметры и проценты уже ничего не говорят.
        let steep = face.now.degrees > LevelMath.steepest
        let unit = steep ? .degrees : unit
        main = LevelWords.value(face.off, unit)
        if !slope.isLevel {
            caption = String(format: "сейчас %@ из %@".tr, LevelWords.value(face.now, unit), LevelWords.target(slope, unit))
        } else if !steep {
            caption = unit == .perMeter ? String(format: (Units.imperial ? "на фут · %@" : "на метр · %@").tr, LevelWords.degrees(face.off.degrees))
                : LevelWords.onMeter(face.off.millimeters)
        }
        if held {
            note = .held
        } else if let fix = face.fix {
            note = .fix(LevelWords.fix(fix), fix.side)
        }
    }

    /// Для VoiceOver: число, единицы и что сделать — одной фразой.
    var voice: String {
        var parts = [main, caption]
        switch note {
        case .fix(let words, _), .pose(let words): parts.append(words)
        case .held: parts.append("Задержано".tr)
        case .none, .done: break
        }
        return parts.filter { !$0.isEmpty && $0 != "—" }.joined(separator: ", ")
    }
}

enum LevelWords {
    private static var locale: Locale { AcceptanceUnits.locale }

    static func number(_ value: Double, digits: ClosedRange<Int> = 1...1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    static func degrees(_ value: Double) -> String { number(value) + "°" }

    /// «1,4 %», «1.4%» — как принято в языке.
    static func percent(_ value: Double, digits: ClosedRange<Int> = 1...1) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(digits)).locale(locale))
    }

    /// Дюймов на фут в одном миллиметре на метр.
    private static let inches = 0.3048 / 25.4

    /// «7 мм» — на метр; в американских единицах «0,08″» — на фут.
    static func perMeter(_ millimeters: Double) -> String {
        if Units.imperial { return number(millimeters * inches, digits: 2...2) + "″" }
        return String(format: "%@ мм".tr, number(millimeters, digits: 0...0))
    }

    /// «7 мм на метр». Первый и последний пробелы — неразрывные: в две строки это «7 мм / на метр».
    static func onMeter(_ millimeters: Double) -> String {
        let text = Units.imperial ? String(format: "%@″ на фут".tr, number(millimeters * inches, digits: 2...2))
            : String(format: "%@ мм на метр".tr, number(millimeters, digits: 0...0))
        let parts = text.split(separator: " ").map(String.init)
        if parts.count == 3 { return "\(parts[0]) \(parts[1])\u{00A0}\(parts[2])" }
        guard parts.count > 3 else { return text }
        let middle = parts[1..<(parts.count - 1)].joined(separator: " ")
        return "\(parts[0])\u{00A0}\(middle)\u{00A0}\(parts[parts.count - 1])"
    }

    static func value(_ reading: LevelDial.Reading, _ unit: LevelUnit) -> String {
        switch unit {
        case .degrees: return degrees(reading.degrees)
        case .perMeter: return perMeter(reading.millimeters)
        case .percent: return percent(reading.percent)
        }
    }

    /// Нужный уклон в тех же единицах: «3 %», «30 мм», «1,7°».
    static func target(_ slope: LevelSlope, _ unit: LevelUnit) -> String {
        switch unit {
        case .degrees: return degrees(slope.degrees)
        case .perMeter: return perMeter(slope.percent * 10)
        case .percent: return percent(slope.percent, digits: 0...1)
        }
    }

    /// Насколько врёт ненастроенный телефон: 0,2–0,5° в мм на метр (или дюймах на фут).
    static var plainError: String {
        let from = LevelMath.millimeters(LevelAccuracy.plain.lowerBound), to = LevelMath.millimeters(LevelAccuracy.plain.upperBound)
        guard Units.imperial else { return "3–9 мм на метр".tr }
        let low = number(from * inches, digits: 2...2), high = number(to * inches, digits: 2...2)
        return String(format: "%@″ на фут".tr, "\(low)–\(high)")
    }

    /// «Точность телефона ±0,5°» — или ±0,2° после настройки.
    static func accuracy(isCalibrated: Bool) -> String {
        String(format: (isCalibrated ? "Телефон настроен, точность ±%@" : "Точность телефона ±%@").tr,
               degrees(isCalibrated ? LevelAccuracy.tuned : LevelAccuracy.plain.upperBound))
    }

    // Настройка в два положения: что сделать сейчас.

    static func tuningTitle(_ tuning: LevelModel.Tuning) -> String {
        let flat = tuning.surface == .flat
        switch tuning.step {
        case .place: return (flat ? "1. Положите телефон на стол" : "1. Поставьте телефон на длинное ребро").tr
        case .turn: return (flat ? "2. Поверните на пол‑оборота" : "2. Поверните экраном от себя").tr
        case .again: return "Не трогайте секунду".tr
        case .done: return "Готово".tr
        case .failed: return "Не получилось".tr
        }
    }

    static func tuningDetail(_ tuning: LevelModel.Tuning) -> String {
        let flat = tuning.surface == .flat
        switch tuning.step {
        case .place(let still):
            if still > 0 { return "Не трогайте — замеряем".tr }
            return (flat ? "Экраном вверх, и уберите руку. Стол может быть и не ровным." : "На стол, экраном к себе. Прислоните к коробке, чтобы стоял сам.").tr
        case .turn(let turned):
            return flat ? String(format: "На том же месте, верхом к себе. Повёрнуто на %lld° из 180°.".tr, min(Int(abs(turned)), 360))
                : "На том же месте и на том же ребре. Ждите сигнала — смотреть на экран не нужно.".tr
        case .again: return "Замеряем второй раз".tr
        case .done(let made):
            let size = flat ? made.flatDegrees : made.edge.map(abs)
            return String(format: "Поправка %@ — уровень уже её учитывает.".tr, degrees(size ?? 0))
        case .failed(.tooBig): return "Телефон сдвинулся или лёг в другое место. Начните сначала.".tr
        case .failed(.otherEdge): return "Телефон встал на другое ребро. Поворачивайте его вокруг, как карусель, не переворачивая.".tr
        }
    }

    /// Главное слово: «Ровно» или «Уклон верный».
    static func level(_ slope: LevelSlope) -> String { (slope.isLevel ? "Ровно" : "Уклон верный").tr }

    static func mode(_ mode: LevelMode) -> String {
        switch mode {
        case .flat: return "Плашмя".tr
        // «Горизонт» в каталоге занят панорамой («Horizon»): в переводах режим зовётся «Horizontal».
        case .horizon: return AppLanguage.isRussian ? "Горизонт" : "Горизонталь".tr
        case .plumb: return "Отвес".tr
        }
    }

    static func slope(_ slope: LevelSlope) -> String {
        switch slope {
        case .level: return "Ровно".tr
        case .shower: return "Душ 2 %".tr
        case .pipe50: return "Труба 50 мм — 3 %".tr
        case .pipe110: return "Труба 110 мм — 2 %".tr
        case .custom(let value): return String(format: "Свой: %@".tr, percent(value, digits: 0...1))
        }
    }

    static func fix(_ fix: LevelFix) -> String {
        switch fix {
        case .top(let side): return (isRight(side) ? "Сдвиньте верх вправо" : "Сдвиньте верх влево").tr
        case .lift(let side):
            switch side {
            case .left: return "Поднимите левый край".tr
            case .right: return "Поднимите правый край".tr
            case .far: return "Поднимите дальний край".tr
            case .near: return "Поднимите ближний край".tr
            case .farLeft: return "Поднимите дальний левый угол".tr
            case .farRight: return "Поднимите дальний правый угол".tr
            case .nearLeft: return "Поднимите ближний левый угол".tr
            case .nearRight: return "Поднимите ближний правый угол".tr
            }
        }
    }

    /// Стрелка к нужному краю.
    static func arrow(_ side: LevelSide) -> String {
        switch side {
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        case .far: return "arrow.up"
        case .near: return "arrow.down"
        case .farLeft: return "arrow.up.left"
        case .farRight: return "arrow.up.right"
        case .nearLeft: return "arrow.down.left"
        case .nearRight: return "arrow.down.right"
        }
    }

    static func isRight(_ side: LevelSide) -> Bool { side == .right || side == .farRight || side == .nearRight }
}

/// Значок режима: глазок, лежащий и стоящий уровень.
struct LevelModeIcon: View {
    let mode: LevelMode
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: mode == .flat ? "circle.circle" : "level.fill")
            .font(.system(size: size, weight: .semibold))
            .rotationEffect(.degrees(mode == .plumb ? 90 : 0))
            .frame(height: size * 1.2)
            .accessibilityHidden(true)
    }
}

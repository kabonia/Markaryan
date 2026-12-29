import SwiftUI

// MARK: - «Уровень»: телефон вместо строительного уровня
// Положили на пол или стол — круглый глазок, поставили ребром или торцом — трубка с пузырьком. Режим выбирается сам, его
// можно закрепить. Приложение на iPhone держит только портрет, поэтому, когда телефон лежит на боку, к человеку
// поворачивается вся страница. Инструмент — Views/LevelInstrument.swift, карточки и настройка — Views/LevelPanels.swift.

struct LevelView: View {
    /// «Ровность стен»: чем принимать стену, когда точности телефона мало. nil — строки нет.
    private let onFlatness: (() -> Void)?
    /// «Записать в приёмку»: показание уходит сюда. nil — кнопки нет.
    private let onRecord: ((LevelReading) -> Void)?
    /// Свой «Назад»; nil — просто закрыть экран.
    private let back: (() -> Void)?

    @StateObject private var model: LevelModel
    @State private var panel: LevelPanel?
    @State private var custom = LevelMemory.customPercent
    @State private var cameraTipSeen = LevelMemory.cameraTipSeen
    @State private var unitsTipSeen = LevelMemory.unitsTipSeen
    /// Показание задержали и пузырёк доплыл — кадры больше не нужны.
    @State private var isFrozen = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.colorScheme) private var scheme
    /// Навести на полку камерой, не прикладывая телефон.
    @State private var looking = false

    /// Ровно: зелёный весь экран — видно со стремянки и краем глаза.
    private var isGreen: Bool { model.face.isLevel && model.face.fits && model.sensor == .live && model.tuning == nil }

    /// `slope` — открыть сразу с нужным уклоном (труба, душ); без него — «Ровно».
    init(slope: LevelSlope = .level, onFlatness: (() -> Void)? = nil, onRecord: ((LevelReading) -> Void)? = nil,
         back: (() -> Void)? = nil, demo: LevelDemo? = nil) {
        self.onFlatness = onFlatness
        self.onRecord = onRecord
        self.back = back
        _model = StateObject(wrappedValue: LevelModel(slope: slope, demo: demo))
        _panel = State(initialValue: demo?.panel)
    }

    var body: some View {
        ZStack {
            Theme.Day.success.ignoresSafeArea().opacity(isGreen ? 1 : 0).accessibilityHidden(true)
            LevelTurned(turn: model.turn) { size in page(size) }
                .environment(\.colorScheme, isGreen ? .dark : scheme)
                .accessibilityHidden(panel != nil)
            if let panel { card(panel) }
        }
        .animation(calm ? nil : .easeOut(duration: 0.2), value: model.turn)
        .animation(calm ? nil : .easeOut(duration: 0.2), value: panel)
        .animation(.easeOut(duration: 0.18), value: isGreen)
        // Камера сама держит экран включённым: свой датчик будим, когда она уже закрылась.
        .fullScreenCover(isPresented: $looking, onDismiss: { model.setActive(true) }) { LevelCameraView() }
        .onChange(of: looking) { _, on in if on { model.setActive(false) } }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .hidesAssistantOrb()
        .helperScreen("Уровень")
        .onAppear { model.setActive(phase != .background) }
        .onDisappear { model.setActive(false) }
        .onChange(of: phase) { _, now in model.setActive(now != .background && !looking) }
        .onChange(of: panel) { _, now in model.isQuiet = now != nil }
        .task(id: model.isHeld) {
            isFrozen = false
            guard model.isHeld else { return }
            try? await Task.sleep(for: .milliseconds(700))
            isFrozen = !Task.isCancelled
        }
    }

    // MARK: Страница

    @ViewBuilder private func page(_ size: CGSize) -> some View {
        if let tuning = model.tuning {
            LevelTuningView(tuning: tuning, size: CGSize(width: size.width - 40, height: size.height - 28),
                            retry: { model.startTuning(tuning.surface) }, close: { model.stopTuning() })
                .padding(.horizontal, 20).padding(.vertical, 14)
        } else if model.sensor == .missing || model.sensor == .silent {
            noSensor
        } else if size.width > size.height {
            wide(size)
        } else {
            tall(size)
        }
    }

    private func tall(_ size: CGSize) -> some View {
        let roomy = size.height >= 690
        return VStack(spacing: 0) {
            topBar.padding(.horizontal, -4).padding(.bottom, 10)
            HStack(spacing: 8) { modes(row: false); soundButton }
                .padding(.bottom, 14)
            instrument(wide: false)
                .frame(maxWidth: 480, maxHeight: 700)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // На увеличенном экране SE подсказка отняла бы место у инструмента: там остаётся «Настроить» в шапке.
            if let tip, size.height >= 600 { tipPlate(tip).padding(.top, 10).padding(.bottom, 8) } else if roomy { accuracy } else { Color.clear.frame(height: 14) }
            slopes.padding(.horizontal, -20).padding(.bottom, 12)
            HStack(spacing: 10) { buttons }.frame(maxWidth: 620)
        }
        .padding(.horizontal, 20).padding(.bottom, 10)
        // iPad: «назад», режимы, прибор и кнопки — одной колонкой.
        .readableWidth(660)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func wide(_ size: CGSize) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                CircleGlassButton("chevron.left", label: "Назад", action: leave)
                modes(row: true)
                soundButton
                Button { Haptics.tap(); open(.accuracy) } label: {
                    Text("Настроить").font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).maketHeaderPill()
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            instrument(wide: true)
                .frame(maxWidth: 1000, maxHeight: 330)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) {
                slopes
                HStack(spacing: 10) { buttons }
                    .frame(width: onRecord == nil && !model.isHeld ? 190 : min(size.width * 0.5, 420))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func instrument(wide: Bool) -> some View {
        LevelInstrument(face: model.face,
                        text: LevelText(face: model.face, slope: model.slope, unit: model.unit, held: model.isHeld, live: model.sensor == .live),
                        needle: model.needle, paused: isFrozen || panel != nil, wide: wide) {
            Haptics.selection()
            model.nextUnit()
            forget(.units)
        }
    }

    // MARK: Шапка

    private var topBar: some View {
        MaketTopBar(title: "Уровень".tr, subtitle: (model.pinned == nil ? "режим выбирается сам" : "режим закреплён").tr,
                    trailingCaption: "Настроить", trailingAction: { open(.accuracy) }, back: leave) { EmptyView() }
    }

    private func leave() {
        if let back { back() } else { dismiss() }
    }

    /// Режимы: жёлтый — тот, что сейчас. Касание закрепляет его, ещё одно — снова выбирает сам телефон.
    private func modes(row: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(LevelMode.allCases, id: \.self) { mode in modeButton(mode, row: row) }
            if CameraStage.isSupported || model.isDemo { cameraButton(row: row) }
        }
        .padding(5)
        .frame(maxWidth: 620)
        .onDarkBar()
        .background(Theme.bar, in: MaketPlate(limit: 15))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Режим уровня"))
    }

    private func modeButton(_ mode: LevelMode, row: Bool) -> some View {
        let on = model.face.mode == mode, locked = model.pinned == mode
        let layout = row ? AnyLayout(HStackLayout(spacing: 7)) : AnyLayout(VStackLayout(spacing: 2))
        return Button { Haptics.selection(); model.pin(mode) } label: {
            layout {
                if locked {
                    Image(systemName: "lock.fill").font(.system(size: 17, weight: .semibold)).frame(height: 22).accessibilityHidden(true)
                } else {
                    LevelModeIcon(mode: mode, size: 18)
                }
                Text(LevelWords.mode(mode))
                    .font((row ? Font.subheadline : Font.footnote).weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.onBar)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: row ? 44 : 50)
            .background { if on { MaketPlate(limit: 11).fill(Theme.fill) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: locked ? "Закреплён".tr : ""))
        .accessibilityHint(Text(locked ? "Коснитесь, чтобы режим снова выбирался сам" : "Коснитесь, чтобы закрепить режим"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Полка уже висит, до неё не дотянуться: наклон покажет камера.
    private func cameraButton(row: Bool) -> some View {
        let layout = row ? AnyLayout(HStackLayout(spacing: 7)) : AnyLayout(VStackLayout(spacing: 2))
        return Button { Haptics.tap(); looking = true } label: {
            layout {
                Image(systemName: "camera.viewfinder").font(.system(size: 18, weight: .semibold)).frame(height: 22).accessibilityHidden(true)
                Text("Камерой").font((row ? Font.subheadline : Font.footnote).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Theme.onBar)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: row ? 44 : 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Уровень камерой"))
        .accessibilityHint(Text("Наведите на полку — покажет, какой край поднять"))
    }

    private var soundButton: some View {
        Button { Haptics.tap(); model.toggleSound() } label: {
            VStack(spacing: 2) {
                Image(systemName: model.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 18, weight: .semibold)).frame(height: 22).accessibilityHidden(true)
                Text("Звук").font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 66, minHeight: 54)
            .maketChoice(model.soundOn, limit: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .fixedSize()
        .accessibilityHint(Text("Чем ближе к ровному, тем чаще сигнал"))
        .accessibilityAddTraits(model.soundOn ? .isSelected : [])
    }

    // MARK: Точность

    /// Подсказки по одной и по одному разу.
    private enum Tip {
        /// Выпуклая камера не даёт телефону лечь ровно.
        case camera
        /// Касание меняет единицы.
        case units
    }

    private var tip: Tip? {
        guard model.sensor == .live, !model.isHeld else { return nil }
        if model.face.mode == .flat, model.calibration.flat == nil, !cameraTipSeen { return .camera }
        return unitsTipSeen ? nil : .units
    }

    private func forget(_ tip: Tip) {
        switch tip {
        case .camera:
            guard !cameraTipSeen else { return }
            cameraTipSeen = true
            LevelMemory.cameraTipSeen = true
        case .units:
            guard !unitsTipSeen else { return }
            unitsTipSeen = true
            LevelMemory.unitsTipSeen = true
        }
    }

    private func tipPlate(_ tip: Tip) -> some View {
        Button {
            Haptics.tap()
            if tip == .camera { open(.accuracy) } else { forget(.units) }
        } label: {
            HStack(spacing: 8) {
                Text(tip == .camera ? "Камера мешает лечь ровно" : "Коснитесь числа — сменятся единицы")
                    .font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Text(tip == .camera ? "Что делать" : "Понятно").font(.subheadline.weight(.semibold)).lineLimit(1)
                    if tip == .camera { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true) }
                }
            }
            .foregroundStyle(Theme.accentDeep)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Theme.accentTint, in: MaketPlate())
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var accuracy: some View {
        MaketLink(LevelWords.accuracy(isCalibrated: model.calibration.isSet(for: model.face.mode))) { open(.accuracy) }
            .frame(minHeight: 48)
    }

    private func open(_ new: LevelPanel) {
        if new == .accuracy { forget(.camera) }
        panel = new
    }

    // MARK: Нужный уклон

    private var slopes: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text("Нужный уклон").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.trailing, 2)
                    ForEach(LevelSlope.presets, id: \.self) { slope in
                        slopeChip(LevelWords.slope(slope), selected: model.slope == slope) { model.choose(slope) }.id(slope)
                    }
                    slopeChip(model.slope.isCustom ? LevelWords.slope(model.slope) : "Свой".tr, selected: model.slope.isCustom) {
                        custom = LevelMemory.customPercent
                        open(.custom)
                    }
                    .id(LevelSlope.custom(0))
                }
                .padding(.horizontal, 20).padding(.vertical, 1)
            }
            .onAppear { show(model.slope, in: reader) }
            .onChange(of: model.slope) { _, slope in
                withAnimation(calm ? nil : .easeOut(duration: 0.25)) { show(slope, in: reader) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Нужный уклон"))
    }

    /// Выбранный уклон всегда на виду — и после поворота телефона. Сдвигаем ряд, только если уклон за краем, и ровно на сколько нужно:
    /// иначе ряд открывался с обрезанного слова.
    private func show(_ slope: LevelSlope, in reader: ScrollViewProxy) {
        guard !slope.isLevel else { return }
        reader.scrollTo(slope.isCustom ? LevelSlope.custom(0) : slope)
    }

    private func slopeChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .maketChoice(selected)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Кнопки

    /// Жёлтая одна: пока меряем — «Задержать», задержали — «Записать в приёмку» или «Продолжить».
    @ViewBuilder private var buttons: some View {
        if model.isHeld {
            bigButton("Продолжить", icon: "play.fill", kind: onRecord == nil ? .primary : .second) { model.resume() }
            if onRecord != nil { bigButton("Записать в приёмку", icon: nil, kind: .primary, action: record) }
        } else {
            if onRecord != nil { bigButton("Записать в приёмку", icon: nil, kind: .second, action: record) }
            bigButton("Задержать", icon: "pause.fill", kind: .primary) { model.hold() }
        }
    }

    private func bigButton(_ title: String, icon: String?, kind: MaketButtonKind, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { MaketButtonFace(title: title, icon: icon, kind: kind) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(model.sensor != .live)
    }

    private func record() { onRecord?(model.reading()) }

    // MARK: Карточки и состояния

    private func card(_ panel: LevelPanel) -> some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .onTapGesture { self.panel = nil }
                .accessibilityHidden(true)
            LevelTurned(turn: model.turn) { _ in
                switch panel {
                case .accuracy:
                    LevelPanelCard(title: "Точность и настройка", close: { self.panel = nil }) {
                        LevelAccuracyPanel(model: model, onFlatness: onFlatness.map { go in { self.panel = nil; go() } }) { surface in
                            self.panel = nil
                            model.startTuning(surface)
                        }
                    }
                case .custom:
                    LevelPanelCard(title: "Свой уклон", close: { self.panel = nil }) {
                        LevelCustomPanel(percent: $custom, current: model.face.now.percent) {
                            self.panel = nil
                            model.choose(.custom(custom))
                        }
                    }
                }
            }
        }
        .transition(.opacity)
    }

    /// Датчика нет или он молчит: честно и с выходом.
    private var noSensor: some View {
        VStack(spacing: 14) {
            MaketTopBar(title: "Уровень".tr, subtitle: "", back: leave) { EmptyView() }
            if model.sensor == .missing {
                MaketEmptyState(symbol: "level.fill", title: "Здесь нет датчика наклона",
                                text: "Уровень работает на iPhone: он сам чувствует, как лежит. На этом устройстве такого датчика нет.",
                                button: "Назад", icon: "chevron.left", action: leave)
            } else {
                MaketEmptyState(symbol: "level.fill", title: "Датчик наклона не отвечает",
                                text: "Подвигайте телефон и попробуйте ещё раз. Не помогло — перезапустите iPhone.",
                                button: "Попробовать ещё раз", icon: "arrow.clockwise") { model.retry() }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 4)
        .readableWidth(620)
    }
}

/// Содержимое, повёрнутое к человеку: телефон лежит на боку — страница широкая, вверх ногами — перевёрнутая.
private struct LevelTurned<Content: View>: View {
    let turn: LevelTurn
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        GeometryReader { box in
            let size = turn.isSide ? CGSize(width: box.size.height, height: box.size.width) : box.size
            content(size)
                .frame(width: size.width, height: size.height)
                .rotationEffect(.degrees(Double(turn.rawValue)))
                .position(x: box.size.width / 2, y: box.size.height / 2)
                .id(turn)
                .transition(.opacity)
        }
    }
}

#if DEBUG
extension LevelView {
    /// Снимки экрана без датчика — маршруты «level», «level-…» (ScreenshotRoutes.swift).
    static func shot(_ name: String) -> LevelView {
        let tuned = LevelCalibration(flat: LevelMath.up(gravity: SIMD3(0.004, -0.021, -1)), flatDate: Date(timeIntervalSince1970: 1_798_000_000), edge: 0.3, edgeDate: Date(timeIntervalSince1970: 1_798_000_000))
        let demo: LevelDemo
        switch name {
        case "eye-level": demo = LevelDemo(x: 0.05, y: 0.04, calibration: tuned)
        case "plumb": demo = LevelDemo(mode: .plumb, x: 0.9)
        case "plumb-level": demo = LevelDemo(mode: .plumb, x: 0.06, sound: true)
        case "side": demo = LevelDemo(mode: .horizon, turn: .right, x: -0.4)
        case "side-level": demo = LevelDemo(mode: .horizon, turn: .left, x: 0.02, calibration: tuned)
        case "mm": demo = LevelDemo(mode: .plumb, x: -1.3, unit: .perMeter)
        case "pipe": demo = LevelDemo(mode: .horizon, turn: .right, x: 1.1, slope: .pipe50, unit: .percent)
        case "shower": demo = LevelDemo(x: 0.2, y: 0.7, slope: .shower, unit: .percent, calibration: tuned)
        case "held": demo = LevelDemo(x: -0.8, y: 0.2, held: true, calibration: tuned)
        case "held-side": demo = LevelDemo(mode: .horizon, turn: .right, x: 0.6, held: true)
        case "accuracy": demo = LevelDemo(x: 0.3, y: 1.9, panel: .accuracy)
        case "accuracy-tuned": demo = LevelDemo(x: 0.3, y: 0.4, calibration: tuned, panel: .accuracy)
        case "custom": demo = LevelDemo(x: 0.3, y: 1.4, panel: .custom)
        case "tune-place": demo = LevelDemo(tuning: .init(surface: .flat, step: .place(still: 0.6)))
        case "tune-turn": demo = LevelDemo(tuning: .init(surface: .flat, step: .turn(degrees: -70), turned: -70, facing: .left))
        case "tune-edge": demo = LevelDemo(mode: .horizon, turn: .right, tuning: .init(surface: .edge, step: .turn(degrees: 40), turned: 40))
        case "tune-done": demo = LevelDemo(calibration: tuned, tuning: .init(surface: .flat, step: .done(tuned), turned: 180, facing: .upsideDown))
        case "tune-failed": demo = LevelDemo(tuning: .init(surface: .flat, step: .failed(.tooBig)))
        case "no-sensor": demo = LevelDemo(sensor: .missing)
        case "silent": demo = LevelDemo(sensor: .silent)
        case "waiting": demo = LevelDemo(sensor: .waiting)
        case "pinned": demo = LevelDemo(mode: .flat, pinned: .plumb)
        default: demo = LevelDemo(x: 0.4, y: 0.5)
        }
        return LevelView(onFlatness: {}, onRecord: ["held", "side-level", "pipe"].contains(name) ? { _ in } : nil, demo: demo)
    }
}
#endif

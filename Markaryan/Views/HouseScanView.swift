import SwiftUI
import ARKit
import RealityKit
import AVFoundation

/// «Дом снаружи», съёмка: обход с подсказками и кольцом покрытия, контрольный размер и отправка. Дальше скан ведёт
/// HouseScanCenter — экран можно закрыть, готовый макет придёт уведомлением и ляжет к объекту.
struct HouseScanView: View {
    /// Каждый обход — со своей записью и папкой: новый обход не смешивается с неотправленным и не стирает его.
    @State private var walk = UUID()
    @State private var beginsAtOnce = false

    var body: some View {
        HouseScanWalkView(beginsAtOnce: beginsAtOnce) {
            beginsAtOnce = true
            walk = UUID()
        }
        .id(walk)
    }
}

/// Один обход: вступление, съёмка, контрольный размер, отправка.
private struct HouseScanWalkView: View {
    /// Начать съёмку сразу: «Начать скан дома» нажали после прошлого, уже сохранённого обхода.
    let beginsAtOnce: Bool
    let newWalk: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var recorder = HouseScanRecorder()
    @StateObject private var outline = HouseOutlineModel()
    @StateObject private var buzz = ScanBuzz()
    @ObservedObject private var center = HouseScanCenter.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var features = AIFeatures.shared
    @State private var phase: Phase = .intro
    @State private var didBegin = false
    @State private var controlText = ""
    @State private var blockedText = ""
    @State private var error: String?
    /// Номер отправленного скана: его ход показываем до готового макета.
    @State private var sentID: String?
    /// Обработка выключена на сервере: скан сохранён и уйдёт сам.
    @State private var savedForLater = false
    @State private var confirmCancel = false
    @State private var showParcel = false
    @State private var hasParcel = false
    /// Мало места, перегрев: свободное место iPhone считает не сразу — спрашиваем не при отрисовке.
    @State private var issues: [String] = []
    @State private var showIntro = false
    @State private var showUses = false
    /// Спрашиваем сервер, принимает ли он сканы: до прогулки вокруг дома, а не после.
    @State private var checking = false
    @State private var serverOff = false
    /// Доступ к камере запрещён — вместо чёрного экрана объясняем и даём «Открыть Настройки».
    @State private var cameraDenied = false
    /// Память iPhone почти заполнена во время обхода — запись на паузе.
    @State private var lowSpace = false
    /// Скан сохраняется (меш, manifest) — повторное «Отправить» не запускает второе сохранение.
    @State private var saving = false
    /// Кредитов на обработку не хватает — показываем цену, баланс и «Пополнить».
    @State private var showShort = false
    @State private var topUp = false
    @FocusState private var typing: Bool

    enum Phase { case intro, scanning, control, sending, sent }

    /// «Готово» без предупреждения — от 60 % покрытия.
    private var enoughCoverage: Bool { recorder.coverage.total >= 0.6 }

    /// Обход идёт или ещё не сохранён: ссылка и голос подождут, крестик спросит.
    private var busy: Bool { (phase == .scanning || phase == .control) && recorder.frameCount > 0 }

    var body: some View {
        windows(content.holdsScreen(busy))
            .onAppear { opened() }
            .onChange(of: phase) { _, value in keepAwake(value) }
            .onChange(of: scenePhase) { _, now in cameraBack(now) }
            .onDisappear { closed() }
            .task { await billing.refresh() }
    }

    // Окна — отдельно от остального: одной цепочкой это выражение компилятор Xcode не осиливает.
    private func windows(_ page: some View) -> some View {
        page
            .confirmationDialog("Прервать скан? Снятое сотрётся.", isPresented: $confirmCancel, titleVisibility: .visible) { cancelChoices }
            .sheet(isPresented: $showIntro) { FeatureIntroSheet(intro: .houseScan) }
            .sheet(isPresented: $topUp) { PlaceWindow(.credits) }
            .sheet(isPresented: $showParcel) { ParcelView() }
    }

    @ViewBuilder private var cancelChoices: some View {
        Button("Прервать", role: .destructive) { recorder.discard(); dismiss() }
        if phase == .control {
            Button("Вернуться", role: .cancel) {}
        } else {
            Button("Продолжить снимать", role: .cancel) {}
        }
    }

    private func opened() {
        center.reloadUnsent()
        if beginsAtOnce, !didBegin { didBegin = true; startRecording() }
        // Брошенные обходы (не дошли до сохранения) старше 7 дней — удаляем в фоне: это сотни МБ.
        let keep = recorder.folder
        DispatchQueue.global(qos: .utility).async { HouseScanStore.cleanupOrphans(olderThan: 7, keeping: keep) }
    }

    /// Вернулись из «Настроек» с доступом к камере — снова «Начать скан дома», а не «Открыть Настройки».
    private func cameraBack(_ now: ScenePhase) {
        guard now == .active, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        cameraDenied = false
    }

    /// Во время обхода и отправки экран не гаснет.
    private func keepAwake(_ value: Phase) {
        let isBusy: Bool = value == .scanning || value == .sending
        ScreenAwake.hold("house-scan", isBusy)
    }

    /// Обойти дом можно: у iPhone есть датчик глубины, и сервер принимает сканы.
    private var canWalk: Bool { HouseScanRecorder.canScanHouse && !isOff }

    /// Сервер сейчас не принимает сканы: видно сразу, а не после «Начать скан дома».
    private var isOff: Bool { serverOff || !features.isEnabled("houseScan") }

    private var showsCamera: Bool { phase == .scanning || phase == .control }

    private var content: some View {
        ZStack {
            if showsCamera {
                Color.black.ignoresSafeArea()
                HouseARContainer(recorder: recorder, outline: outline).ignoresSafeArea().hidesAssistantOrb()
            } else {
                MeshBackground()
            }
            phaseView
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .safeAreaInset(edge: .top, spacing: 0) { if !showsCamera { header } }
            if showsCamera, let message = recorder.sessionError {
                Color.black.opacity(0.55).ignoresSafeArea()
                sessionFailure(message)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.88), value: phase)
    }

    @ViewBuilder private var phaseView: some View {
        switch phase {
        case .intro: if canWalk { intro } else { otherWays }
        case .scanning: scanningOverlay
        case .control: controlStep
        case .sending: sending
        case .sent: sent
        }
    }

    private func closed() {
        ScreenAwake.release("house-scan")
        // Скан, который не дошёл до сохранения (закрыли до отправки), не оставляет файлов.
        if HouseScanStore.state(of: recorder.folder) == nil { recorder.discard() }
    }

    /// Шапка светлых шагов: крестик слева, название, «?» справа.
    private var header: some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть") { close() }
            Text(title.tr).maketFont(21, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            // Памятка — про обход с камерой: там, где снять нельзя, она ни к чему.
            if phase == .intro, canWalk {
                CircleGlassButton("questionmark", label: "Как пользоваться") { showIntro = true }
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var title: String {
        switch phase {
        case .intro, .scanning: return "Дом снаружи"
        case .control: return "Контрольный размер"
        case .sending: return "Отправляем скан"
        case .sent: return "Макет дома"
        }
    }

    private func close() {
        // На шаге «Контрольный размер» обход ещё не сохранён: крестик без вопроса стёр бы весь обход.
        if busy { confirmCancel = true } else { dismiss() }
    }

    /// Сбой камеры ARKit: понятный текст, перезапуск камеры или выход (вместо чёрного экрана).
    private func sessionFailure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message.tr, systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text("Снятое не потеряно. Перезапустите камеру и продолжайте.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Перезапустить камеру", icon: "arrow.clockwise") { recorder.restartSession() }
            if AVCaptureDevice.authorizationStatus(for: .video) != .authorized {
                Button { openSettings() } label: { SecondaryActionLabel(title: "Открыть Настройки", icon: "gear") }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            Button { close() } label: { SecondaryActionLabel(title: "Выйти", icon: "xmark") }.buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(20)
        .softCard()
        .padding(.horizontal, 20)
        .readableWidth(560)
    }

    private func openSettings() { MaketCamera.openSettings(from: .houseOutside) }

    // MARK: Перед съёмкой

    /// «Начать скан дома»: работает ли обработка, хватит ли кредитов и места, есть ли камера — и только потом съёмка.
    private func begin(anyway: Bool = false) {
        guard !checking else { return }
        error = nil
        checking = true
        Task {
            let accepts = await center.accepts()
            checking = false
            guard accepts else { withAnimation(.snappy) { serverOff = true }; return }
            start(anyway: anyway)
        }
    }

    private func start(anyway: Bool) {
        // Хватит ли кредитов на обработку — до прогулки вокруг дома, а не после.
        if !anyway, creditsShort != nil { withAnimation(.snappy) { showShort = true }; return }
        showShort = false
        if let free = HouseScanStore.freeBytes(), free < 500_000_000 {
            error = "Мало места на iPhone. Освободите хотя бы 0,5 ГБ, иначе обход оборвётся."
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraDenied = false
            startRecording()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { cameraDenied = false; startRecording() } else { cameraDenied = true }
                }
            }
        default:
            cameraDenied = true
        }
    }

    /// Цена обработки и баланс, если кредитов не хватает; nil — хватает, есть пакет, бесплатно или баланс не загрузился
    /// (тогда проверит сервер, а скан останется на iPhone).
    private var creditsShort: (need: Int, have: Int)? {
        guard let me = billing.me, me.enabled, (me.packs?[BillingView.packKey("houseScan")] ?? 0) <= 0,
              let need = billing.credits(for: "houseScan"), me.credits < need else { return nil }
        return (need, me.credits)
    }

    private func startRecording() {
        // Этот обход уже сохранён и ждёт отправки: новый — в свою папку.
        if HouseScanStore.state(of: recorder.folder) != nil { newWalk(); return }
        lowSpace = false
        recorder.parcel = ParcelStore.load(store.activeProjectID)
        recorder.start()
        phase = .scanning
        // Прошлый обход, уходя с экрана, разрешает iPhone гаснуть — после него запрещаем снова.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if phase == .scanning { ScreenAwake.hold("house-scan") }
        }
        store.track("house_scan_start")
    }

    /// Во время обхода: раз в 25 кадров — место в памяти; меньше 300 МБ — пауза, чтобы запись не оборвалась.
    private func checkSpaceWhileScanning(_ count: Int) {
        guard count > 0, count % 25 == 0, let free = HouseScanStore.freeBytes() else { return }
        if free < 300_000_000 {
            recorder.pause()
            lowSpace = true
            Haptics.warning()
        }
    }

    private static let steps = [
        "Днём, лучше без яркого солнца: резкие тени мешают.",
        "Первый круг — в 3–6 м от стен. Что снято, обводится золотом.",
        "Второй — подальше, камера на крышу.",
        "Третий — телефон к земле: рельеф, деревья, машины."
    ]

    private var intro: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Снятое ждёт отправки — это первое, за чем сюда пришли.
                if !center.unsent.isEmpty { HouseScansInline() }
                MaketClipPicture(clip: "clip-house").frame(height: 190).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .accessibilityHidden(true)
                Text("Обойдите дом с камерой — получите макет с размерами стен, окон и крыши.")
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                ForEach(issues, id: \.self) { issue in
                    Label(issue.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accentDeep)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                howTo
                MaketActionGroup {
                    MaketActionRow(symbol: "map", title: "Участок", detail: "по желанию: проверим, можно ли строить", value: hasParcel ? "есть" : nil,
                                   separator: true) { showParcel = true }
                    MaketActionRow(symbol: "questionmark.circle", title: "Что можно с макетом", detail: showUses ? "отделка, солнце, материалы, чертежи, смета" : "пять дел, каждое — без новой съёмки") {
                        withAnimation(.snappy) { showUses.toggle() }
                    }
                }
                if showUses { uses }
                if center.unsent.isEmpty { HouseScansInline() }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .maketPinned { startBar }
        // Отправили прошлый обход — места стало больше.
        .task(id: center.unsent.count) { issues = await Task.detached { HouseScanPrecheck.issues() }.value }
        .onChange(of: showParcel, initial: true) { _, open in if !open { hasParcel = ParcelStore.load(store.activeProjectID) != nil } }
    }

    private var howTo: some View {
        HouseCard("Как снимать") {
            ForEach(Self.steps.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "\(index + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 26, height: 26).background(Theme.fill, in: MaketPlate())
                    Text(Self.steps[index].tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Весь обход — 5–10 минут. Кольцо внизу покажет, что ещё не снято.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Что получится из одного обхода: по строке на каждый раздел страницы дома.
    private var uses: some View {
        HouseCard("Что можно с макетом") {
            use("Отделка и рендер", "Поменяйте крышу, фасад и рамы на своём доме до покупки.")
            use("Материалы и смета", "Сколько кровли и сайдинга купить и во сколько обойдётся дом.")
            use("Солнце и тени", "Где будет тень на террасе и грядках в любой час.")
            use("Энергия", "Что утеплить первым и окупятся ли солнечные панели.")
            use("Чертежи", "План, фасады и крыша в PDF — строителям или для продажи.")
        }
    }

    private func use(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Кнопка всегда на виду; что мешает начать — здесь же, с тем, что нажать.
    @ViewBuilder private var startBar: some View {
        if cameraDenied {
            MaketDisabledReason("Нет доступа к камере. Разрешите её в Настройках iPhone.", symbol: "camera.fill")
            PrimaryButton(title: "Открыть Настройки", icon: "gear") { openSettings() }
        } else if showShort, let short = creditsShort {
            MaketDisabledReason(error ?? String(format: "Макет стоит %@, а у вас %@.".tr, CreditsText.count(short.need), CreditsText.count(short.have)), symbol: "exclamationmark.triangle")
            PrimaryButton(title: "Пополнить", icon: "plus") { topUp = true }
            // Дом уже снят и ждёт отправки (`error`) — предлагать снять его ещё раз незачем.
            if error == nil { MaketButton(title: "Снять сейчас, оплатить потом", icon: nil, primary: false, fill: true) { begin(anyway: true) } }
        } else {
            if let error { MaketDisabledReason(error, symbol: "exclamationmark.triangle") }
            PrimaryButton(title: checking ? "Проверяем…" : "Начать скан дома", icon: "viewfinder") { begin() }.disabled(checking)
            PaidNote(kind: "houseScan")
        }
    }

    // MARK: Снять нельзя: обычный iPhone или обработка выключена

    private var otherWays: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !center.unsent.isEmpty { HouseScansInline() }
                MaketEmptyState(clip: "housescan", title: isOff ? "Сейчас не работает у нас" : "Нужен iPhone Pro",
                                text: isOff ? "Дело не в вашем iPhone. Попробуйте позже — или посчитайте дом без съёмки."
                                                : "Дом снаружи снимает датчик глубины — он есть в iPhone Pro, начиная с 12 Pro. На этом iPhone дом можно собрать иначе.")
                MaketActionGroup {
                    MaketActionRow(symbol: "square.on.square.dashed", title: "Дом из комнат", detail: "измерьте комнаты — соберём этажи, фасад и крышу", separator: true, clip: "apartment") { leave(.houseFromRooms) }
                    MaketActionRow(symbol: "rublesign.circle", title: "Смета дома", detail: "впишите размеры — посчитаем бесплатно", separator: true, clip: "smeta") { leave(.houseEstimate) }
                    MaketActionRow(symbol: "photo", title: "Фасад дома", detail: "новый фасад по одному фото", clip: "facade") { leave(.facade) }
                }
                if center.unsent.isEmpty { HouseScansInline() }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
    }

    private func leave(_ place: AppPlace) { AppNavigator.shared.go(place) }

    // MARK: Обход

    private var percent: Int { Int((recorder.coverage.total * 100).rounded()) }

    private var scanningOverlay: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: recorder.recording ? "Скан дома" : "Пауза", subtitle: String(format: "Снято %lld %%".tr, percent),
                          recording: recorder.recording, progress: recorder.coverage.total, onClose: { close() }) {
                CircleGlassButton("questionmark", label: "Как пользоваться", tone: .dark) { showIntro = true }
            }
            HStack(spacing: 8) {
                HouseScanDistanceChip(meters: recorder.distance)
                Spacer()
                TorchButton()
            }
            ScanCoachPill(text: recorder.hint.text, icon: recorder.hint.icon, warning: recorder.hint.isWarning)
                .onChange(of: recorder.hint) { _, hint in buzz.feel(hint.text, warning: hint.isWarning, done: hint == .done) }
                .padding(.horizontal, 6)
            Spacer()
            if let note { hudNote(note) }
            HStack(spacing: 8) {
                ScanPercentChip(title: "Стены", value: recorder.coverage.wallShare, icon: "square.grid.3x3.fill")
                ScanPercentChip(title: "Крыша", value: recorder.coverage.roofShare, icon: "house.fill")
                Spacer(minLength: 0)
            }
            HStack(alignment: .bottom, spacing: 12) {
                ScanMapCard {
                    HStack(spacing: 8) {
                        CoverageRing(coverage: recorder.coverage).frame(width: 84, height: 84)
                        HouseScanMiniMap(wallPoints: recorder.wallPoints, track: recorder.track, here: recorder.here)
                            .frame(width: 92, height: 92)
                    }
                }
                Spacer()
                ScanShutterButton(title: "Готово", dimmed: !enoughCoverage) { finishScan() }
                    .disabled(recorder.frameCount < 10)
            }
            HStack(spacing: 10) {
                ScanHUDButton(title: recorder.recording ? "Пауза" : "Продолжить", icon: recorder.recording ? "pause.fill" : "play.fill", highlighted: !recorder.recording) {
                    if recorder.recording { recorder.pause() } else { lowSpace = false; recorder.start() }
                }
                ScanHUDButton(title: "Сюда не пройти", icon: "hand.raised") { recorder.markBlocked() }
                    .disabled(recorder.coverage.current == nil)
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: recorder.hint)
        .onChange(of: recorder.frameCount) { _, count in checkSpaceWhileScanning(count) }
    }

    /// Одна заметка за раз — самая важная.
    private var note: String? {
        if recorder.interrupted { return "Камера прервалась. Продолжим, когда она снова найдёт дом." }
        if lowSpace { return "Место на iPhone кончается, запись на паузе. Нажмите «Готово» или освободите место." }
        if recorder.blockedLimitReached { return "Пропустить можно не больше трети дома — остальное нужно снять." }
        if recorder.frameCount < 10 { return "«Готово» включится, когда снимете первую стену." }
        if !enoughCoverage { return "Снято меньше 60 % — макет будет неполным." }
        return nil
    }

    private func hudNote(_ text: String) -> some View {
        Text(text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .glassSurface(in: MaketPlate(), tone: .dark)
    }

    private func finishScan() {
        recorder.pause()
        store.track("house_scan_finish")
        phase = .control
    }

    // MARK: Контрольный размер

    /// Итог обхода перед отправкой: что снято; если мало — «Доснять».
    private var scanSummary: some View {
        let walls = Int(recorder.coverage.wallShare * 100)
        let roof = Int(recorder.coverage.roofShare * 100)
        let short = walls < 85 || roof < 50
        return VStack(alignment: .leading, spacing: 10) {
            Label(String(format: "Снято: стены %lld %%, крыша %lld %%".tr, walls, roof), systemImage: short ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                .font(.headline.weight(.semibold)).foregroundStyle(short ? Theme.warning : Theme.success)
            if short {
                Text(walls < 85 ? "Часть стен не снята — макет будет неполным." : "Крыша снята мало — поднимите камеру на скаты и фронтоны.")
                    .font(.subheadline).foregroundStyle(Theme.ink)
                MaketButton(title: "Доснять", icon: "arrow.uturn.backward", primary: false, fill: true) { error = nil; recorder.start(); phase = .scanning }
            }
        }
    }

    private var controlStep: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: "Контрольный размер", subtitle: "по желанию".tr, recording: false, onClose: { close() })
                .padding(.horizontal, 14).padding(.top, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !outline.outline.isEmpty { HouseDraftCard(outline: outline.outline, draft: outline.draft) }
                    scanSummary
                    Text("Измерили стену рулеткой? Впишите — сверим масштаб.").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("Длина любой стены по низу, м", text: $controlText)
                        .keyboardType(.decimalPad).focused($typing).font(.body.monospacedDigit()).padding(14).fieldSurface(14, focused: !controlText.isEmpty)
                    if recorder.hasBlocked {
                        TextField("Длина стороны, куда не пройти, м", text: $blockedText)
                            .keyboardType(.decimalPad).focused($typing).padding(14).fieldSurface(14, focused: !blockedText.isEmpty)
                        Text("Возьмите из техпаспорта — сверим с достроенной стороной.").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    if let error { Label(error.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.medium)).foregroundStyle(Theme.danger) }
                    PaidButton(title: saving ? "Сохраняем…" : (controlText.isEmpty ? "Отправить без размера" : "Отправить"), icon: "icloud.and.arrow.up", work: .houseOutside,
                               primary: true, busy: saving) { Task { await sendScan() } }
                        .disabled(saving)
                }
                .padding(20)
                .softCard()
                .padding(.horizontal, 12).padding(.bottom, 8)
                .readableWidth(600)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { typing = false } } }
        }
    }

    private static func meters(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    private func sendScan() async {
        guard !saving else { return }
        error = nil
        typing = false
        var control: [HouseScanManifest.Control] = []
        if !controlText.trimmingCharacters(in: .whitespaces).isEmpty {
            // Опечатка в размере перекосила бы весь макет — просим поправить, а не выбрасываем молча.
            guard let wall = Self.meters(controlText), wall > 0.5, wall < 100 else { error = "Длина стены — от 0,5 до 100 м. Поправьте или сотрите размер."; return }
            control.append(HouseScanManifest.Control(kind: "wall_length", meters: wall, note: "рулетка"))
        }
        if recorder.hasBlocked, !blockedText.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let side = Self.meters(blockedText), side > 0.5, side < 100 else { error = "Длина стены — от 0,5 до 100 м. Поправьте или сотрите размер."; return }
            control.append(HouseScanManifest.Control(kind: "blocked_side_length", meters: side, note: "недоступная сторона: техпаспорт или замер"))
        }
        saving = true
        let folder: URL
        do {
            folder = try await recorder.finish(control: control)
        } catch {
            saving = false
            self.error = String(format: "Не удалось сохранить скан: %@".tr, error.localizedDescription)
            return
        }
        var state = HouseScanStore.State(frames: recorder.frameCount, bytes: recorder.bytesWritten)
        state.object = store.activeProjectID
        HouseScanStore.save(state, in: folder)
        saving = false
        await upload(folder, frames: recorder.frameCount)
    }

    // MARK: Отправка и ожидание

    private func upload(_ folder: URL, frames: Int) async {
        phase = .sending
        let object = store.activeProjectID
        let launch = AILaunch(.houseOutside, price: billing.price(.houseOutside), place: AIPlace(title: "Дом снаружи", objectID: object))
        switch await launch.run({ await center.send(folder, frames: frames, object: object) }) {
        case .sent(let scan):
            sentID = scan.id
            store.track("house_scan_uploaded")
            Haptics.success()
            phase = .sent
        case .later:
            savedForLater = true
            phase = .sent
        case .short:
            error = "Скан сохранён на iPhone. Пополните кредиты и нажмите «Отправить» ниже."
            showShort = true
            phase = .intro
        case .trouble(let words, _):
            error = words
            phase = .intro
        }
    }

    private var sending: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text((center.sending?.text ?? "Готовим скан…").tr).font(.headline.monospacedDigit()).foregroundStyle(Theme.onHero)
                    MaketRuler(progress: center.sending?.share ?? 0)
                    Text("Приложение не закрывайте до конца загрузки. Пропадёт связь — продолжим с того же места.")
                        .font(.subheadline).foregroundStyle(Theme.onHeroMuted).fixedSize(horizontal: false, vertical: true)
                }
                .maketHero()
                Button { dismiss() } label: { SecondaryActionLabel(title: "Спрятать этот экран", icon: "chevron.down") }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(20).readableWidth()
        }
    }

    private var sent: some View {
        let scan = sentID.flatMap { center.page($0)?.scan }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if savedForLater {
                    MaketEmptyState(clip: "housescan", title: "Скан сохранён", text: "Обработка сейчас выключена у нас. Отправим сами, когда заработает, — и пришлём уведомление.")
                } else if let scan, scan.isReady {
                    MaketEmptyState(clip: "house", title: "Макет дома готов", text: "Размеры, крыша, материалы и смета — на странице дома.", button: "Открыть дом", icon: "arrow.right") { leave(.house(scan.id)) }
                } else if let scan, scan.isFailed {
                    MaketEmptyState(clip: "housescan", title: "Макет не получился", text: HouseScanCenter.failure(scan), button: "Снять заново", icon: "arrow.clockwise") { newWalk() }
                } else if let scan {
                    HouseWaitCard(scan: scan)
                }
                Button { dismiss() } label: { SecondaryActionLabel(title: "Закрыть", icon: "xmark") }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(20).readableWidth()
        }
    }
}

/// Процент снятого (стены, крыша) на тёмном стекле HUD.
struct ScanPercentChip: View {
    let title: String
    let value: Double
    let icon: String

    var body: some View {
        let percent = Int((min(1, max(0, value)) * 100).rounded())
        HStack(spacing: 7) {
            Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 26, height: 26).background(Theme.accentGradient, in: MaketPlate())
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text("\(percent) %").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                .contentTransition(.numericText(value: Double(percent)))
        }
        .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 6)
        .glassSurface(in: MaketPlate(), tone: .dark)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: percent)
        .accessibilityElement(children: .combine)
    }
}

struct CoverageRing: View {
    let coverage: HouseCoverage

    var body: some View {
        Canvas { canvas, size in
            let context = canvas
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2
            let n = HouseCoverage.sectors
            let step = 2 * Double.pi / Double(n)
            func ring(_ values: [Int], outer: CGFloat, width: CGFloat, color: Color) {
                for i in 0..<n {
                    let start = Angle(radians: Double(i) * step + 0.03)
                    let end = Angle(radians: Double(i + 1) * step - 0.03)
                    var path = Path()
                    path.addArc(center: center, radius: outer - width / 2, startAngle: start, endAngle: end, clockwise: false)
                    context.stroke(path, with: .color(values[i] > 0 ? color : .white.opacity(0.18)), style: StrokeStyle(lineWidth: width, lineCap: .butt))
                }
            }
            ring(coverage.walls, outer: radius, width: radius * 0.22, color: Theme.fill)
            ring(coverage.roof, outer: radius * 0.74, width: radius * 0.16, color: Theme.sceneAccent.opacity(0.6))
            if let current = coverage.current {
                let angle = (Double(current) + 0.5) * step
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + cos(angle) * radius * 0.5, y: center.y + sin(angle) * radius * 0.5))
                tick.addLine(to: CGPoint(x: center.x + cos(angle) * radius * 1.02, y: center.y + sin(angle) * radius * 1.02))
                context.stroke(tick, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
        .overlay {
            Text("\(Int(coverage.total * 100))%").font(.system(.headline, design: .rounded).monospacedDigit()).foregroundStyle(.white)
        }
        .accessibilityElement()
        .accessibilityLabel(Text(String(format: "Снято %lld %%".tr, Int(coverage.total * 100))))
    }
}

/// Камера ARKit: стены, окна и скаты обводятся золотом (`HouseOutlineModel`) — сразу понятно, что уже снято.
struct HouseARContainer: UIViewRepresentable {
    let recorder: HouseScanRecorder
    let outline: HouseOutlineModel

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion, .disableHDR]
        if HouseScanRecorder.hasLiDAR { view.debugOptions.insert(.showSceneUnderstanding) }
        view.session.delegate = recorder
        recorder.session = view.session
        view.session.run(HouseScanRecorder.configuration(), options: [.resetTracking, .removeExistingAnchors])
        outline.attach(view, recorder)
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {}
    func makeCoordinator() -> HouseOutlineModel { outline }

    static func dismantleUIView(_ view: ARView, coordinator: HouseOutlineModel) {
        coordinator.detach()
        view.session.pause()
    }
}

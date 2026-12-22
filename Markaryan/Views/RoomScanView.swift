import SwiftUI
#if canImport(RoomPlan)
import RoomPlan
import ARKit
import RealityKit
import CoreImage
import ImageIO
#endif

/// What the scan should do next; a new `token` makes the capture view act once.
struct ScanCommand: Equatable {
    enum Action: Equatable {
        case run
        /// `keepSession`: the AR session goes on, so the next room is scanned in the same coordinates.
        case stop(keepSession: Bool)
    }
    var action: Action
    var token: Int
}

/// Что RoomPlan уже нашёл в комнате — для чипов HUD.
struct RoomScanCounts: Equatable {
    var walls = 0
    var doors = 0
    var windows = 0
}

/// Что ИИ уже разобрал по кадрам во время скана: находки и разобранные кадры (их после скана не шлём ещё раз).
struct ScanPhotoEarlier: Sendable {
    /// Находки ИИ без подсказки лидара (их место — по рамке на кадре).
    var items: [ScanDetailItem] = []
    var done: Set<String> = []
    /// Решения ИИ по находкам лидара и сами эти находки, как их видел лидар (координаты скана): после скана поиск
    /// по полной сетке находит их заново, решения переходят по месту (`ScanPairing.carried`).
    var verdicts: [UUID: ScanPairVerdict] = [:]
    var judged: [PlanFeature] = []
}

/// Что дал ИИ по кадрам скана: детали без подсказки лидара и решения по находкам лидара. `failure` — разбор
/// не удался, и ничего не разобрано (тогда — пояснение под списком деталей).
struct ScanPhotoResult {
    var items: [ScanDetailItem] = []
    var verdicts: [UUID: ScanPairVerdict] = [:]
    var failure: Error?
}

/// Предварительный план во время скана (из текущей модели RoomPlan): по нему находки ставятся на места,
/// `floorY` — уровень пола в координатах скана, `wallHeight` — самая высокая стена, `ceilingSeen` — потолок есть в сетке.
struct RoomScanLiveSnapshot: @unchecked Sendable {
    let plan: FloorPlan
    let floorY: Float
    let wallHeight: Float
    let ceilingSeen: Bool
}

/// LiDAR room scan (Apple RoomPlan): walls, doors, windows and furniture → 2D plan + 3D model.
/// Several rooms in one go make an apartment: the AR session keeps running between rooms, so they share the
/// scan's coordinates and stand in their places on the apartment plan. iPhones without LiDAR get the AR contour.
/// After each room: a short review — straightened corners, found columns and pilasters, the tape check (all optional).
struct RoomScanView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Скан открыт окном поверх другого экрана (не с «Дома») — тогда другие способы оттуда не открыть.
    @Environment(\.isPresented) private var isPresented
    @State private var phase: Phase = .intro
    @State private var showHelp = false
    @State private var command = ScanCommand(action: .run, token: 0)
    @State private var error: String?
    /// Set when the user goes on to a next room: every room of this scan shares it.
    @State private var apartmentID: UUID?
    @State private var apartmentName = ""
    /// Rooms saved in this scan, in order.
    @State private var saved: [FloorPlan.ID] = []
    /// The room being processed is followed by another one.
    @State private var continuing = false
    @StateObject private var voice = HouseScanVoice()
    /// Где человек сейчас (координаты скана x/z) и куда смотрит — для мини‑карты квартиры.
    @State private var here: (position: SIMD2<Float>, heading: Float)?
    /// Инструкция перед первым сканом — полная; потом — сокращённая.
    @AppStorage("scanGuideSeen") private var guideSeen = false
    /// Платный разбор мелких деталей ИИ по кадрам — только если человек включил его до скана (цена — рядом).
    @AppStorage(RoomScanLive.detailsKey) private var aiDetails = false
    @State private var counts = RoomScanCounts()
    @State private var coach: String?
    @State private var scanStarted = Date()
    /// Колонны, отмеченные во время скана: центр колонны под крестиком (координаты скана x/z).
    @State private var columnMarks: [SIMD2<Float>] = []
    @State private var review: ScanReviewModel?
    #if canImport(RoomPlan)
    @State private var mesh = RoomScanMeshSink()
    #endif
    /// Детали, найденные прямо во время скана (лидар каждые ~2,5 с, ИИ в паре с ним), вопросы о них и отметки человека.
    @StateObject private var live = RoomScanLive()
    /// «Отметить деталь»: крестик в центре и выбор вида (или колонна); 8 с без выбора — закрывается.
    @State private var aiming = false
    @State private var aimToken = 0
    /// Подпись на камере, которой коснулись: «Верно / Убрать / Выбрать другое»; `repicking` — выбор другого вида.
    @State private var picked: UUID?
    @State private var repicking = false
    /// «Отмечено: арка» с «Отменить» — 4 с.
    @State private var marked: RoomScanMarkToast?
    /// «Закрыть» во время скана, сборки или проверки: текущая комната ещё не сохранена — спросить.
    @State private var confirmClose = false
    /// Что снимать: только план — или план и цветную 3D‑модель комнаты как есть (выбор запоминается).
    @AppStorage(RoomScanVariant.key) private var variant = RoomScanVariant.plan.rawValue
    /// Этот скан снимает и 3D‑модель: выбор на первом экране, один на все комнаты скана.
    @State private var modelScan = false
    /// Съёмка 3D‑модели: кадры с глубиной, сетка лидара, живое покрытие и подсказки помощника.
    @StateObject private var capture3D = RoomScan3DCapture()
    /// Комната от RoomPlan готова, пока идёт досъёмка для 3D‑модели.
    @State private var prepared: PreparedRoom?
    /// «Готово» на досъёмке нажато раньше, чем RoomPlan собрал комнату.
    @State private var colorDone = false
    /// Снятое для 3D‑модели — ждёт проверки скана и сохранения плана.
    @State private var modelData: RoomScan3DData?
    /// «Готово» на досъёмке, когда в цвете снято не всё.
    @State private var confirmColorEarly = false
    /// Скан закрыт: опоздавший результат RoomPlan уже не нужен.
    @State private var closed = false
    /// «Без скана»: лист с другими способами получить комнату.
    @State private var showOtherWays = false
    @State private var cameraBlocked = false
    /// Вопрос с камеры скана: включить или выключить ИИ‑помощника прямо во время скана.
    @State private var showAIChoice = false
    /// «Переснять комнату N» между комнатами: сохранённая комната удаляется — сначала спросить.
    @State private var confirmRescanLast = false
    /// Подсказка «подписи на камере нажимаются» — один раз, при первой находке, не дольше 6 с.
    @AppStorage("scanLabelHintSeen") private var labelHintSeen = false
    @State private var labelHint = false

    /// `color` — досъёмка для 3D‑модели после скана RoomPlan (в той же AR‑сессии).
    enum Phase { case intro, scanning, color, processing, review, between }

    /// Комната, собранная RoomPlan: план, уровень пола в координатах скана и предметы с их высотами.
    struct PreparedRoom {
        var plan: FloorPlan
        var floorY: Float
        var objects: [RoomScan3DObject]
    }

    /// Есть ли LiDAR для RoomPlan — для гида по съёмке в «Помощи».
    static var lidarAvailable: Bool {
        #if canImport(RoomPlan)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }

    private var isSupported: Bool {
        #if canImport(RoomPlan)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }

    var body: some View {
        scanBody
            .sheet(isPresented: $showHelp) { ScanGuideHelpSheet(kind: .room, hasLiDAR: isSupported) }
            // Экран не гаснет посреди скана.
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .confirmationDialog("Закрыть скан? Текущая комната не сохранится.", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("Закрыть", role: .destructive) { closeNow() }
                Button("Продолжить", role: .cancel) {}
            } message: {
                // Комнаты квартиры, сохранённые раньше, остаются: после закрытия откроется их план.
                if !saved.isEmpty {
                    Text(String(format: "Уже сохранённые комнаты (%lld) останутся — после закрытия откроется их план.".tr, saved.count))
                }
            }
            // ИИ‑помощник с камеры: движок читает переключатель на каждом такте — включается и выключается сразу.
            .confirmationDialog("ИИ‑помощник", isPresented: $showAIChoice, titleVisibility: .visible) {
                if aiOn {
                    Button("Выключить ИИ") { aiDetails = false }
                    Button("Отмена", role: .cancel) {}
                } else if AIConsent.shared.isGranted {
                    Button("Включить ИИ (платно)") { aiDetails = true }
                    Button("Отмена", role: .cancel) {}
                } else {
                    Button("Понятно", role: .cancel) {}
                }
            } message: {
                Text(aiChoiceMessage)
            }
            // «Готово» на досъёмке ждало плана и подсчёта снятого — они готовы.
            .onChange(of: capture3D.measured) { _, ready in if ready, colorDone { finishColor() } }
            .confirmationDialog("В цвете снято не всё", isPresented: $confirmColorEarly, titleVisibility: .visible) {
                Button("Собрать модель как есть") { finishColor(force: true) }
                Button("Доснять", role: .cancel) {}
            } message: {
                Text(String(format: "Снято %lld %%. Неснятые места на 3D‑модели будут дорисованы по соседним и помечены.".tr,
                            Int((Double(capture3D.coverage.fraction) * 100).rounded())))
            }
    }

    @ViewBuilder private var scanBody: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            #if canImport(RoomPlan)
            if phase != .intro && isSupported {
                Group {
                    if modelScan {
                        // «План + 3D как есть»: камера с сеткой лидара, как при обходе дома; RoomPlan строит план в фоне.
                        RoomModelScanCamera(command: command, voice: voice, sink: mesh, live: live, capture: capture3D,
                                            marks: phase == .color ? capture3D.coverage.missing : [],
                                            marksToken: phase == .color ? capture3D.marksToken : -1, roomToWorld: capture3D.roomToWorld,
                                            onPosition: { here = $0 },
                                            onInstruction: { text in withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { coach = text } },
                                            onUpdate: { counts = $0 }) { room, captureError in
                            handle(room: room, error: captureError)
                        }
                    } else {
                        RoomCaptureRepresentable(command: command, voice: voice, sink: mesh, live: live,
                                                 onPosition: { here = $0 },
                                                 onInstruction: { text in withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { coach = text } },
                                                 onUpdate: { counts = $0 }) { room, captureError in
                            handle(room: room, error: captureError)
                        }
                    }
                }
                .ignoresSafeArea()
                // Касания картинки камеры во время скана ничего не делают — только наши кнопки и подписи.
                .allowsHitTesting(false)
            }
            #endif
            switch phase {
            case .intro: intro.transition(.opacity)
            // Камера скана — на весь экран: шар помощника не закрывает кнопки и подсказки (на проверке скана — снова виден).
            case .scanning:
                ZStack {
                    RoomScanLabelsLayer(labels: live.labels, selected: picked ?? live.question?.feature, aiming: aiming) { id in openLabel(id) }
                        .ignoresSafeArea()
                    scanningHUD
                }
                .hidesAssistantOrb().transition(.opacity)
            case .color: colorPhase.hidesAssistantOrb().transition(.opacity)
            case .processing: processing.hidesAssistantOrb().transition(.opacity)
            case .review:
                if let review {
                    ScanReviewView(model: review, onSave: { commit($0) }, onRescan: { rescanCurrent() }, onClose: { close() },
                                   rescanNote: aiOn ? "ИИ‑разбор этой комнаты оплачивается заново.".tr : nil, footnote: reviewFootnote)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            case .between: between.transition(.opacity)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.88), value: phase)
    }

    // MARK: Инструкция

    private var intro: some View {
        ScanGuideView(kind: .room, compact: guideSeen, hasLiDAR: isSupported,
                      startTitle: isSupported ? "Начать скан" : "Обвести пол камерой",
                      onClose: { close() },
                      onStart: { isSupported ? start() : openARContour() },
                      onManual: isSupported ? { showOtherWays = true } : nil,
                      title: introTitle,
                      showsGuide: isSupported, extrasFirst: true, startNote: startNote,
                      manualTitle: "Без скана", manualIcon: "square.grid.2x2") {
            introExtras
        }
        .sheet(isPresented: $showOtherWays) { otherWaysSheet }
        .modifier(MaketScanGate(blocked: $cameraBlocked, manual: { showOtherWays = true }, scan: { start() }))
    }

    private var introExtras: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isSupported {
                Text(LocalizedStringKey(modelAvailable ? "Выберите, что снять, — и начинайте. Скан бесплатный."
                                                       : "iPhone Pro снимает комнату: стены, окна, двери и мебель. Скан бесплатный."))
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if modelAvailable { variantPicker }
                if showsAICard { aiCard }
            } else {
                // Без датчика глубины инструкция скана не подходит — сразу способы, которые работают на этом iPhone.
                Text("Точный скан делает iPhone Pro (12 Pro и новее) — у него есть датчик глубины (LiDAR). На этом iPhone комнату можно получить так:")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                otherWaysList(inSheet: false)
            }
            // Скан комнаты (модель USDZ, кадры для деталей) — несколько сотен МБ, не 1,5 ГБ как у обхода дома.
            ForEach(HouseScanPrecheck.issues(need: 500_000_000, purpose: "для скана комнаты"), id: \.self) { issue in
                Label(issue.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.Day.ink)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 1, green: 0.95, blue: 0.85), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if let error { errorLabel(error) }
        }
    }

    /// Без датчика глубины экран не про скан, а про другие способы.
    private var introTitle: String? { isSupported ? nil : "Комната без iPhone Pro" }

    /// Карточка ИИ‑помощника есть, только если сервер прислал цену разбора.
    private var showsAICard: Bool { isSupported && BillingCenter.shared.credits(for: "vision") != nil }

    /// ИИ‑помощник работает: переключатель включён и согласие на ИИ дано.
    private var aiOn: Bool { aiDetails && AIConsent.shared.isGranted }

    /// Номера у карточек выбора — только когда на экране обе.
    private var numberedIntro: Bool { modelAvailable && showsAICard }

    /// Заголовок карточки выбора перед сканом: номер (если карточек две) и вопрос.
    private func introHeader(_ title: String, number: Int?) -> some View {
        HStack(spacing: 8) {
            if let number {
                Text(verbatim: String(number)).font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
                    .frame(width: 22, height: 22).background(Theme.accentGradient, in: MaketPlate())
            }
            Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Что выбрано перед стартом — строкой над «Начать скан» (только из того, что на экране есть).
    private var startNote: String? {
        guard isSupported, modelAvailable || showsAICard else { return nil }
        var parts: [String] = [modelAvailable && variant == RoomScanVariant.model.rawValue ? "план + 3D".tr : "план".tr]
        if showsAICard { parts.append(aiDetails ? "ИИ включён · платно".tr : "ИИ выключен".tr) }
        return String(format: "Снимаем: %@".tr, parts.joined(separator: " · "))
    }

    /// ИИ‑помощник — платный: цена и что он даёт — до начала скана, а не после списания.
    private var aiCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            introHeader("ИИ — по желанию", number: numberedIntro ? 2 : nil)
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $aiDetails) {
                    Label {
                        Text("ИИ‑помощник").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                    } icon: {
                        Image(systemName: "sparkles").foregroundStyle(Theme.assistant)
                    }
                }
                .tint(Theme.accent)
                // Согласие на ИИ — сейчас, до скана: иначе окно откроет первая пачка кадров посреди скана, поверх камеры.
                // И при открытии экрана, если переключатель включён с прошлого раза (до согласия или после его отзыва).
                // Включили сами — спросить и сразу после «Не сейчас» (иначе переключатель 10 с молча выключался).
                .onChange(of: aiDetails, initial: true) { _, on in
                    guard on, !AIConsent.shared.isGranted else { return }
                    Task { if !(await AIConsent.require(.photo, askAgain: true)) { aiDetails = false } }
                }
                HStack(spacing: 6) {
                    StatusTag("Платно", kind: .assistant, icon: "sparkles")
                    Text("Один разбор:").font(.footnote).foregroundStyle(Theme.muted)
                    PaidNote(kind: "vision")
                }
                aiLine("Что даёт: подписывает находки (арка, короб, балка, стояк) и находит то, что датчик iPhone пропустил.", icon: "text.viewfinder")
                aiLine("До 2 разборов на комнату: во время скана и после него. «Переснять» — разборы заново.", icon: "number.circle")
                aiLine(aiDetails ? "Включено: ИИ смотрит кадры во время скана и после него."
                                 : "Выключено — скан бесплатный, план и размеры получатся и без ИИ.",
                       icon: aiDetails ? "sparkles" : "checkmark.seal")
                Text("Работает вместе с датчиком глубины iPhone (раньше — «ИИ в паре с лидаром»).")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
        }
    }

    private func aiLine(_ text: String, icon: String) -> some View {
        Label {
            Text(text.tr).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon).font(.footnote.weight(.semibold)).foregroundStyle(Theme.assistant)
        }
    }

    // MARK: Другие способы получить комнату

    /// Способы без скана: на iPhone без датчика глубины — вместо инструкции, на iPhone Pro — листом «Без скана».
    /// Скан открыт не с «Дома» — способы с «Дома» видны, но с причиной (открыть их отсюда нельзя).
    private func otherWaysList(inSheet: Bool) -> some View {
        let away: String? = canLeave ? nil : "Этот способ — на «Доме»: закройте скан и выберите его там."
        return VStack(spacing: 10) {
            MaketChoiceCard(symbol: "dot.circle.viewfinder", title: "Обвести пол камерой",
                            detail: "Пройдите по углам пола и поставьте точку в каждом — получится план. Окна и двери добавите потом.",
                            badge: "бесплатно", badgeKind: .success, palette: .teal) {
                otherWay(inSheet) { openARContour() }
            }
            MaketChoiceCard(symbol: "ruler", title: "Ввести размеры",
                            detail: "Форма комнаты, длины стен, окна и двери — без камеры.",
                            badge: "бесплатно", badgeKind: .success, disabledReason: away, palette: .amber) {
                otherWay(inSheet) { leave(to: "maket.manual") }
            }
            MaketChoiceCard(symbol: "doc.viewfinder", title: "План по фото",
                            detail: "Есть план от застройщика, БТИ или от руки — ИИ найдёт на нём комнаты, стены, окна и двери.",
                            badge: "ИИ", badgeKind: .assistant, disabledReason: away, priceKind: planPhotoPrice, palette: .blue) {
                otherWay(inSheet) { leave(to: "maket.planPhoto") }
            }
            MaketChoiceCard(symbol: "camera.aperture", title: "Размеры по фото",
                            detail: "1–3 фото комнаты из угла — ИИ оценит длину, ширину и высоту. Получится прямоугольная комната, точность ±5–10 %.",
                            badge: "ИИ", badgeKind: .assistant, disabledReason: away, priceKind: "vision", palette: .violet) {
                otherWay(inSheet) { leave(to: "photoRoom") }
            }
        }
    }

    /// Лист «Без скана» на iPhone Pro: те же способы, что на iPhone без датчика.
    private var otherWaysSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Если сканировать неудобно — четыре других способа получить комнату:")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    otherWaysList(inSheet: true)
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .screenBackground()
            .navigationTitle("Комната без скана")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showOtherWays = false } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
        .helperScreen("Комната без скана")
    }

    /// Из листа — сначала закрыть его, потом идти дальше (иначе окно скана закрывается под открытым листом).
    private func otherWay(_ inSheet: Bool, _ action: @escaping () -> Void) {
        guard inSheet else { action(); return }
        showOtherWays = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            action()
        }
    }

    /// Способ открывает «Дом»: скан закрывается, функция открывается, когда окно уже закрыто.
    private func leave(to feature: String) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            // Функции «Дома» открываются с вкладки «Дом»: скан мог быть открыт с другой вкладки.
            store.tab = 0
            HelperCenter.shared.pendingFeature = feature
        }
    }

    /// Скан открыт с «Дома» (или показан сам по себе): способы «Дома» открываются отсюда.
    private var canLeave: Bool { store.showRoomScan || !isPresented }

    /// «План по фото» списывает цену `planPhoto`, а если её нет на сервере — `json`.
    private var planPhotoPrice: String { BillingCenter.shared.credits(for: "planPhoto") != nil ? "planPhoto" : "json" }

    private func errorLabel(_ text: String) -> some View {
        Label(text.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.danger)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(radius: 16)
    }

    private func start() {
        // Камеру ещё не разрешили или запретили: сначала объяснение и «Открыть настройки», а не чёрный экран.
        guard !MaketCamera.gate else { cameraBlocked = true; return }
        error = nil
        guideSeen = true
        closed = false
        modelScan = modelAvailable && variant == RoomScanVariant.model.rawValue
        // Скан с 3D‑моделью: предварительный план RoomPlan (раз в ~2,5 с) — для живых процентов и мини‑карты.
        if modelScan {
            let capture = capture3D
            live.onSnapshot = { [weak capture] snapshot in
                let plan = snapshot.plan
                let placement = plan.placement ?? .identity
                let outline: [SIMD2<Float>] = plan.outline.map { placement.apply($0) }.map { SIMD2(Float($0.x), Float($0.y)) }
                let worldToRoom = RoomModelRoom.worldToRoom(plan: plan, floor: snapshot.floorY)
                capture?.setLiveRoom(RoomModelRoom(plan: plan, worldToRoom: worldToRoom), outline: outline)
            }
        } else {
            live.onSnapshot = nil
        }
        beginModelRoom()
        command = ScanCommand(action: .run, token: command.token + 1)
        resetLive()
        phase = .scanning
        store.track(modelScan ? "room_scan_start_3d" : "room_scan_start")
    }

    /// 3D‑модель комнаты можно снять: лидар строит сетку.
    private var modelAvailable: Bool { isSupported && RoomScan3DSession.supported }

    /// Новая комната скана с 3D‑моделью: кадры и покрытие — с нуля.
    private func beginModelRoom() {
        prepared = nil
        colorDone = false
        modelData = nil
        if modelScan { capture3D.beginRoom() }
    }

    /// Что снять: «План и размеры» или «План + 3D как есть» — что получится, сколько стоит и сколько времени.
    private var variantPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            introHeader("Что снять", number: numberedIntro ? 1 : nil)
            MaketChoiceList(variantChoices, selection: $variant)
        }
    }

    private var variantChoices: [MaketChoice<String>] {
        [
            MaketChoice(id: RoomScanVariant.plan.rawValue, symbol: "square.dashed", title: "План и размеры",
                        detail: "Точный план сверху: стены, окна, двери, мебель. Хватит для сметы, отделки и дизайна. Около 2 минут на комнату.",
                        badge: "бесплатно", badgeKind: .success, palette: .slate),
            MaketChoice(id: RoomScanVariant.model.rawValue, symbol: "cube.transparent", title: "План + 3D как есть",
                        detail: "Тот же план и цветная 3D‑копия комнаты с мебелью — показать «до» или отдать дизайнеру. Дольше: нужно обвести камерой все стены, пол и потолок.",
                        badge: "бесплатно", badgeKind: .success, palette: .teal)
        ]
    }

    /// «Обвести пол камерой»: AR‑рулетка открывается сразу на замере площади — точки по углам пола дают план.
    private func openARContour() {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            store.arStartsWithArea = true
            store.showAR = true
        }
    }

    /// Closing after some rooms keeps them and opens what was scanned.
    private func close() {
        if phase == .scanning || phase == .color || phase == .processing || phase == .review { confirmClose = true } else { closeNow() }
    }

    private func closeNow() {
        closed = true
        // Скан с 3D‑моделью держит AR‑сессию для досъёмки — здесь она больше не нужна.
        if modelScan { capture3D.cancel(pause: true) }
        prepared = nil
        colorDone = false
        modelData = nil
        if saved.isEmpty { dismiss() } else { finish() }
    }

    private func resetLive() {
        counts = RoomScanCounts()
        coach = nil
        columnMarks = []
        scanStarted = Date()
        aiming = false
        picked = nil
        repicking = false
        marked = nil
        labelHint = false
        live.reset()
    }

    // MARK: HUD скана

    private var roomTitle: String {
        apartmentID == nil ? "Комната · скан".tr : String(format: "Комната %lld · скан".tr, saved.count + 1)
    }

    /// Что уже снято — одной строкой под названием (стены, двери, окна; колонны — если отмечены).
    private var countsLine: String {
        columnMarks.isEmpty
            ? String(format: "Стены %lld · двери %lld · окна %lld".tr, counts.walls, counts.doors, counts.windows)
            : String(format: "Стены %lld · двери %lld · окна %lld · колонны %lld".tr, counts.walls, counts.doors, counts.windows, columnMarks.count)
    }

    private var scanningHUD: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: roomTitle, subtitle: countsLine,
                          progress: modelScan && capture3D.measured ? Double(capture3D.coverage.fraction) : nil, onClose: { close() }) {
                CircleGlassButton("questionmark", label: "Как пользоваться", size: 48, tone: .dark) { showHelp = true }
            }
            // Что снимаем и включён ли ИИ — видно всё время; ИИ переключается прямо здесь.
            HStack(spacing: 8) {
                scanStatus
                Spacer(minLength: 0)
                TorchButton()
            }
            TimelineView(.periodic(from: scanStarted, by: 1)) { context in
                let elapsed = context.date.timeIntervalSince(scanStarted)
                let hint = modelScan ? modelHint(elapsed: elapsed) : coachHint(elapsed: elapsed)
                ScanCoachPill(text: hint.text, icon: hint.icon, warning: hint.warning)
            }
            .padding(.horizontal, 6)
            if !live.features.isEmpty {
                RoomScanLiveStrip(features: live.features, fresh: live.fresh)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if labelHint, live.question == nil, picked == nil, !aiming {
                ScanCoachPill(text: "Подписи на камере нажимаются: коснитесь, чтобы подтвердить, убрать или исправить.", icon: "hand.tap")
                    .padding(.horizontal, 6).transition(.opacity)
            }
            Spacer()
            if let marked {
                markToast(marked).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if aiming {
                aimPanel.transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let picked, let feature = live.features.first(where: { $0.id == picked }) {
                labelPanel(feature).transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                if let question = live.question {
                    questionCard(question).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                // С 3D‑моделью — как при обходе дома: сколько снято по стенам, полу и потолку, кольцо по сторонам и мини‑карта.
                if modelScan, capture3D.measured { modelChips.transition(.opacity) }
                // Мини‑карта — когда в квартире уже есть комнаты (в первой комнате она ничего не добавляет).
                if modelScan || !savedRooms.isEmpty {
                    HStack(alignment: .bottom, spacing: 12) {
                        if modelScan {
                            modelMap
                        } else {
                            ScanMapCard { RoomScanMiniMap(rooms: savedRooms, here: here).frame(width: 128, height: 104) }
                        }
                        Spacer()
                    }
                }
                // Панель как в макете: что снято → «Отметить деталь · Готово · Убрать последнюю» → «Следующая комната»
                // и чем она отличается от «Готово».
                VStack(spacing: 14) {
                    ScanProgressChips(walls: counts.walls, windows: counts.windows, doors: counts.doors)
                    HStack {
                        ScanSmallControl(title: "Отметить деталь", icon: "plus") { startAim() }
                        Spacer()
                        ScanShutterButton(title: "Готово", size: 60) { finishRoom(next: false) }
                        Spacer()
                        ScanSmallControl(title: "Убрать последнюю", icon: "delete.left", disabled: live.features.isEmpty) { removeLast() }
                    }
                    ScanHUDButton(title: "Следующая комната", icon: "arrow.right") { finishRoom(next: true) }
                    Text("Одна комната — «Готово». Квартира — «Следующая комната»: скан не закроется, комнаты сами встанут на общий план.")
                        .font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 14)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous), tone: .dark)
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
        // Пока открыт крестик, меню подписи или «Отмечено» — новых вопросов нет.
        .onChange(of: aiming || picked != nil || marked != nil, initial: true) { _, busy in live.questionsPaused = busy }
        // Первая находка — один раз подсказать, что её подпись на камере можно нажать.
        .onChange(of: live.features.isEmpty) { _, empty in
            if !empty, !labelHintSeen { labelHint = true }
        }
        .task(id: labelHint) {
            guard labelHint else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled {
                labelHint = false
                labelHintSeen = true
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: labelHint)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: aiming)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: picked)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: marked)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: live.question)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: live.features.isEmpty)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: capture3D.measured)
    }

    // MARK: Режим и ИИ над камерой

    /// «Снимаем: план» и «ИИ включён · платно» / «ИИ выключен · бесплатно»; на узком экране — короче.
    private var scanStatus: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                modeCapsule(short: false)
                aiCapsule(short: false)
            }
            HStack(spacing: 6) {
                modeCapsule(short: true)
                aiCapsule(short: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                modeCapsule(short: true)
                aiCapsule(short: true)
            }
        }
    }

    /// Что снимает этот скан — выбрано на первом экране, на ходу не меняется.
    private func modeCapsule(short: Bool) -> some View {
        let full = modelScan ? "Снимаем: план + 3D" : "Снимаем: план"
        let title = short ? (modelScan ? "План + 3D" : "План") : full
        return Label(title.tr, systemImage: modelScan ? "cube.transparent" : "square.dashed")
            .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 10).frame(minHeight: 32)
            .glassSurface(in: MaketPlate(), tone: .dark)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(full.tr))
    }

    /// ИИ‑помощник: включён ли сейчас и сколько стоит; касание — включить или выключить. Нет цены разбора — нет и капсулы.
    @ViewBuilder private func aiCapsule(short: Bool) -> some View {
        if BillingCenter.shared.credits(for: "vision") != nil {
            let on = aiOn
            let full = on ? "ИИ включён · платно" : "ИИ выключен · бесплатно"
            let title = short ? (on ? "ИИ · платно" : "Без ИИ") : full
            Button { Haptics.tap(); showAIChoice = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles").font(.caption.weight(.bold))
                    Text(title.tr).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).opacity(0.7)
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).frame(minHeight: 32)
                .background(on ? Theme.assistant.opacity(0.55) : Color.clear, in: MaketPlate())
                .glassSurface(in: MaketPlate(), tone: .dark)
                .contentShape(MaketPlate())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .tapArea(6)
            .accessibilityLabel(Text(full.tr))
            .accessibilityHint(Text("Включить или выключить ИИ‑помощника"))
        }
    }

    /// Пояснение в вопросе про ИИ: цена и что без ИИ; без согласия на ИИ — где его включить.
    private var aiChoiceMessage: String {
        let price = "Платно: до 2 разборов на комнату. Без ИИ скан бесплатный — план и размеры получатся.".tr
        // Цена разбора — до включения, как на первом экране.
            + (BillingCenter.shared.credits(for: "vision").map { "\n" + String(format: "Один разбор — %@".tr, CreditsText.count($0)) } ?? "")
        guard !aiOn, !AIConsent.shared.isGranted else { return price }
        return price + "\n" + "ИИ включается на первом экране скана — до «Начать скан».".tr
    }

    /// «Убрать последнюю»: последняя находка убирается, на камере видно, что именно.
    private func removeLast() {
        guard let last = live.features.last else { return }
        let name = last.displayTitle.lowercased()
        live.remove(last.id)
        marked = RoomScanMarkToast(id: last.id, text: String(format: "Убрано: %@".tr, name), removal: true)
    }

    // MARK: Вопрос о находке

    /// Лидар не уверен или ИИ с ним не согласен — вопрос о находке на камере (её подпись подсвечена). Скан не ждёт ответа:
    /// без ответа карточка закрывается сама, находка остаётся «проверить» на проверке скана.
    private func questionCard(_ q: ScanQuestion) -> some View {
        let sensorName = q.kind.title.tr.lowercased()
        let header: String
        var detail: String?
        switch q.reason {
        case .unsure:
            header = String(format: "Это %@ — верно?".tr, sensorName)
        case .furniture:
            header = String(format: "Это %@ — верно?".tr, sensorName)
            detail = "ИИ считает, что это мебель".tr
        case .disagree:
            header = "Что это?".tr
            // ИИ назвал не вид из списка («Встроенный шкаф») — кнопки для него нет, его версия — в пояснении.
            if q.alternative == nil, let aiName = q.aiTitle, !aiName.isEmpty {
                detail = String(format: "Датчик: %@, ИИ: «%@». Если прав ИИ — «Выбрать другое»".tr, sensorName, aiName)
            } else {
                detail = "Датчик и ИИ назвали по‑разному — выберите, что там на самом деле".tr
            }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: q.kind.symbol).font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 34, height: 34).background(Theme.accentGradient, in: MaketPlate())
                VStack(alignment: .leading, spacing: 2) {
                    Text(header).font(.subheadline.weight(.semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                CircleGlassButton("xmark", label: "Пропустить", size: 36, tone: .dark) { answer {} }
            }
            HStack(spacing: 8) {
                if q.reason == .disagree {
                    // Вид датчика или вид ИИ — одним касанием; на каждой кнопке — чья это версия, ни одна не выделена.
                    answerButton(q.kind.title.tr, icon: q.kind.symbol, caption: "так считает датчик") { answer { live.confirm(q.feature) } }
                    if let alternative = q.alternative {
                        answerButton(alternative.title.tr, icon: alternative.symbol, caption: "так считает ИИ") {
                            answer { live.change(q.feature, to: alternative) }
                        }
                    }
                } else {
                    answerButton("Да", icon: "checkmark", primary: true) { answer { live.confirm(q.feature) } }
                }
                answerButton("Убрать", icon: "trash") { answer { live.remove(q.feature) } }
                answerButton("Выбрать другое", icon: "arrow.triangle.2.circlepath") {
                    answer {
                        picked = q.feature
                        repicking = true
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text("Не ответите — пометим «проверить», решите после скана")
                .font(.footnote).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .glassCard(radius: 24, tone: .dark)
        .task(id: q.id) {
            try? await Task.sleep(for: .seconds(ScanQuestions.timeout))
            if !Task.isCancelled, live.question?.id == q.id { live.closeQuestion() }
        }
    }

    /// Ответ на вопрос: действие, затем вопрос закрывается (следующий — не раньше чем через `ScanQuestions.pause`).
    private func answer(_ action: () -> Void) {
        action()
        live.closeQuestion()
    }

    /// Кнопка ответа: значок над подписью — четыре в ряд помещаются и на узком экране. `caption` — чья это версия
    /// (русский ключ); кнопки ряда одной высоты.
    private func answerButton(_ title: String, icon: String, caption: String? = nil, primary: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.body.weight(.semibold))
                Text(title.tr).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.75)
                if let caption {
                    Text(caption.tr).font(.footnote).foregroundStyle(Color.white.opacity(0.7)).multilineTextAlignment(.center)
                        .lineLimit(2).minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(primary ? Theme.Day.accent : .white)
            .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity)
            .padding(.horizontal, 4)
            .background {
                if primary {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white)
                } else {
                    Color.clear.glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tone: .dark, interactive: true)
                }
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
    }

    // MARK: Отметка детали во время скана

    /// Виды для отметки одним касанием (крупные кнопки под крестиком и в «Выбрать другое»). Последний — «Прочее»,
    /// чтобы не совпадать с кнопкой «Выбрать другое».
    static let markKinds: [(title: String, kind: PlanFeature.Kind)] = [
        ("Арка", .arch), ("Ниша", .niche), ("Короб/выступ", .box), ("Балка", .beam), ("Ступень/подиум", .step),
        ("Карниз/молдинг", .cornice), ("Труба/стояк", .riser), ("Радиатор", .radiator), ("Прочее", .other)
    ]

    /// «Отметить деталь»: скан идёт дальше, в центре — крестик; отметка появится, только когда выбран вид (или «Колонна»).
    private func startAim() {
        picked = nil
        repicking = false
        aimToken += 1
        aiming = true
        store.track("room_scan_detail_aim")
    }

    private func place(_ kind: PlanFeature.Kind, title: String) {
        #if canImport(RoomPlan)
        guard let feature = live.mark(kind) else {
            Haptics.warning()
            return
        }
        Haptics.success()
        aiming = false
        marked = RoomScanMarkToast(id: feature.id, text: String(format: "Отмечено: %@".tr, title.tr.lowercased()))
        store.track("room_scan_detail_mark")
        #endif
    }

    private func openLabel(_ id: UUID) {
        guard !aiming else { return }
        Haptics.selection()
        // Подпись нажали — подсказка про подписи больше не нужна.
        labelHint = false
        labelHintSeen = true
        repicking = false
        picked = picked == id ? nil : id
    }

    private func closeLabel() {
        picked = nil
        repicking = false
    }

    private var aimPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Наведите крестик на деталь и выберите, что это", systemImage: "scope")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            kindGrid { kind, title in place(kind, title: title) }
            HStack(spacing: 8) {
                ScanHUDButton(title: "Колонна", icon: "rectangle.portrait") { markColumn() }
                ScanHUDButton(title: "Отмена", icon: "xmark") { aiming = false }
            }
            Text("Без выбора панель закроется сама через 8 секунд")
                .font(.footnote).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .glassCard(radius: 24, tone: .dark)
        // 8 с без выбора — крестик закрывается сам (новое нажатие «Отметить деталь» начинает отсчёт заново).
        .task(id: aimToken) {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { aiming = false }
        }
    }

    private func kindGrid(_ choose: @escaping (PlanFeature.Kind, String) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Self.markKinds.indices, id: \.self) { index in
                let entry = Self.markKinds[index]
                Button { choose(entry.kind, entry.title) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: entry.kind.symbol).font(.title3.weight(.semibold))
                        Text(entry.title.tr).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 66)
                    .padding(.horizontal, 4)
                    .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tone: .dark, interactive: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
            }
        }
    }

    /// Меню подписи на камере: ничего не меняется без второго выбора.
    private func labelPanel(_ feature: PlanFeature) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: feature.symbol).font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 34, height: 34).background(Theme.accentGradient, in: MaketPlate())
                VStack(alignment: .leading, spacing: 2) {
                    Text(feature.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    let sizes = PlanFeatureText.sizes(feature)
                    Text(sizes.isEmpty ? PlanFeatureText.source(feature.source) : sizes + " · " + PlanFeatureText.source(feature.source))
                        .font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if repicking {
                Text("Что это на самом деле?").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                kindGrid { kind, _ in
                    live.change(feature.id, to: kind)
                    Haptics.success()
                    closeLabel()
                }
            } else {
                HStack(spacing: 8) {
                    ScanHUDButton(title: "Верно", icon: "checkmark") {
                        live.confirm(feature.id)
                        closeLabel()
                    }
                    ScanHUDButton(title: "Убрать", icon: "trash") {
                        live.remove(feature.id)
                        closeLabel()
                    }
                    ScanHUDButton(title: "Выбрать другое", icon: "arrow.triangle.2.circlepath") { repicking = true }
                }
            }
            ScanHUDButton(title: "Отмена", icon: "xmark") { closeLabel() }
        }
        .padding(14)
        .glassCard(radius: 24, tone: .dark)
    }

    private func markToast(_ toast: RoomScanMarkToast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: toast.removal ? "trash.circle.fill" : "checkmark.circle.fill").font(.title3)
                .foregroundStyle(toast.removal ? Color.white.opacity(0.85) : Theme.sceneAccent)
            Text(toast.text).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            // Убранное отменить нельзя — только отметку.
            if !toast.removal {
                undoButton(toast)
            }
        }
        .padding(.leading, 14).padding(.trailing, toast.removal ? 14 : 6).padding(.vertical, toast.removal ? 12 : 6)
        .glassSurface(in: MaketPlate(), tone: .dark)
        .task(id: toast.id) {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, marked?.id == toast.id { marked = nil }
        }
    }

    /// «Отменить» у отметки: своя отметка или колонна убирается.
    private func undoButton(_ toast: RoomScanMarkToast) -> some View {
        Button {
            Haptics.tap()
            if toast.column {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { _ = columnMarks.popLast() }
            } else {
                live.undo(toast.id)
            }
            marked = nil
        } label: {
            Label("Отменить", systemImage: "arrow.uturn.backward").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.Day.ink)
                .padding(.horizontal, 12).frame(minHeight: 38)
                .background(Color.white, in: MaketPlate())
        }
        .buttonStyle(.pressScale)
    }

    /// Подсказка под шапкой: предупреждение RoomPlan; иначе через 8 с, пока не сняты потолок и пол, — провести
    /// камерой вдоль них (по этим кадрам ИИ найдёт балки, короба, ступени и мелочи); иначе — как обходить комнату.
    private func coachHint(elapsed: TimeInterval) -> (text: String, icon: String, warning: Bool) {
        if let coach { return (coach, "exclamationmark", true) }
        #if canImport(RoomPlan)
        let looks = mesh.keyframes.looks
        // Потолок выше дальности лидара: снять его с нескольких мест — детали выше найдутся по кадрам камеры.
        if live.highCeiling, looks.ceilings < 4 {
            return ("Потолок высокий: датчик iPhone достаёт до ~5 м. Снимите потолок с 2–3 мест — детали выше найду по камере", "arrow.up", false)
        }
        if elapsed > 8, !(looks.ceiling && looks.floor) {
            return ("Проведите камерой вдоль потолка и пола — найду балки, короба, ступени и мелкие детали", "arrow.up.and.down", false)
        }
        #endif
        return ("Медленно обходите помещение, наводя камеру на стены, углы, окна и двери.", "arrow.right", false)
    }

    /// Подсказка скана с 3D‑моделью: что мешает (RoomPlan, затем помощник: человек в кадре, смаз, темно), иначе — куда
    /// навести камеру по тому, что ещё не снято. Сетку RoomPlan не принял — честно: она и цвет будут сразу после плана.
    private func modelHint(elapsed: TimeInterval) -> (text: String, icon: String, warning: Bool) {
        if let coach { return (coach, "exclamationmark", true) }
        if capture3D.meshOn, let problem = capture3D.problem { return (colorProblem(problem), "exclamationmark", true) }
        #if canImport(RoomPlan)
        if live.highCeiling, mesh.keyframes.looks.ceilings < 4 {
            return ("Потолок высокий: датчик iPhone достаёт до ~5 м. Снимите потолок с 2–3 мест — детали выше найду по камере", "arrow.up", false)
        }
        #endif
        // Белые линии — что нашёл RoomPlan (стены, двери, окна, предметы); сетка лидара включается, как только он нашёл
        // первую стену. Не включилась — честно: сетка и цвет будут сразу после плана.
        guard capture3D.meshOn else {
            return elapsed < 6 ? ("Наведите камеру на стену: найденные стены, двери и окна появятся белыми линиями.", "arrow.right", false)
                               : ("Сначала снимаю план — белые линии. Цвет доснимем сразу после — подскажу, куда навести камеру.", "info.circle", false)
        }
        guard capture3D.measured, elapsed > 6 else {
            return ("Медленно обходите комнату: цветная сетка на стенах — уже снято, белые линии — найденные стены, двери и окна.", "arrow.right", false)
        }
        let guide = coverageGuide(marks: false)
        return (guide.text, guide.icon, false)
    }

    /// Сколько снято по стенам, полу и потолку; не помещаются в строку — короче, без значков.
    private var modelChips: some View {
        let parts: [(title: String, value: Float, icon: String)] = [("Стены", capture3D.coverage.walls, "square.grid.3x3.fill"),
                                                                     ("Пол", capture3D.coverage.floor, "arrow.down.to.line"),
                                                                     ("Потолок", capture3D.coverage.ceiling, "arrow.up.to.line")]
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(parts.indices, id: \.self) { i in
                    ScanPercentChip(title: parts[i].title, value: Double(parts[i].value), icon: parts[i].icon)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                ForEach(parts.indices, id: \.self) { i in
                    let percent = Int((min(1, max(0, Double(parts[i].value))) * 100).rounded())
                    Text(String(format: "%@ %lld %%".tr, parts[i].title.tr, percent))
                        .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .glassSurface(in: MaketPlate(), tone: .dark)
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Кольцо снятого по сторонам комнаты и мини‑карта: снятые комнаты, эта комната (как её видит RoomPlan) и где вы.
    private var modelMap: some View {
        var rooms = savedRooms
        if capture3D.liveOutline.count >= 3 {
            rooms.append(RoomScanMiniMap.Room(id: Self.liveRoomID, number: saved.count + 1, outline: capture3D.liveOutline))
        }
        return ScanMapCard {
            HStack(spacing: 8) {
                RoomCoverageRing(coverage: capture3D.coverage, measured: capture3D.measured).frame(width: 84, height: 84)
                RoomScanMiniMap(rooms: rooms, here: here).frame(width: 92, height: 92)
            }
        }
    }

    private static let liveRoomID = UUID()

    /// «Колонна» под крестиком: центр — в 20 см за точкой на её лицевой стороне. На проверке скана она станет колонной «?»,
    /// если сетка её не нашла.
    private func markColumn() {
        #if canImport(RoomPlan)
        guard let spot = live.columnSpot() else {
            Haptics.warning()
            return
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { columnMarks.append(spot) }
        Haptics.success()
        aiming = false
        marked = RoomScanMarkToast(id: UUID(), text: String(format: "Отмечено: %@".tr, "Колонна".tr.lowercased()), column: true)
        store.track("room_scan_column_mark")
        #endif
    }

    private var processing: some View {
        VStack {
            // Выход и здесь: если сборка зависла, человек не заперт на экране.
            HStack {
                Spacer()
                CircleGlassButton("xmark", label: "Закрыть", size: 48, tone: .dark) { close() }
            }
            .padding(.horizontal, 14).padding(.top, 6)
            Spacer()
            HStack(spacing: 12) {
                ProgressView().tint(Theme.accent)
                Text("Собираем стены, проёмы и мебель…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .glassSurface(in: MaketPlate())
            if let error { errorLabel(error).padding(.horizontal, 20) }
            Spacer().frame(height: 60)
        }
    }

    // MARK: Между комнатами

    private var between: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: apartmentName, subtitle: String(format: "Комнат: %lld".tr, saved.count), recording: false, onClose: { close() }) {
                CircleGlassButton("questionmark", label: "Как пользоваться", size: 48, tone: .dark) { showHelp = true }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                ScanMapCard { RoomScanMiniMap(rooms: savedRooms, here: nil).frame(maxWidth: .infinity).frame(height: 150) }
                roomTypePicker
                savedList
                Text("Комната \(saved.count) сохранена. Перейдите в следующую комнату, не закрывая скан, — комнаты встанут на свои места на общем плане.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: String(format: "Сканировать комнату %lld".tr, saved.count + 1), icon: "viewfinder") { nextRoom() }
                // Длинные подписи не влезают в ряд — кнопки встают столбиком.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { rescanLastButton; finishButton }
                    VStack(spacing: 10) { rescanLastButton; finishButton }
                }
                if let error { errorLabel(error) }
            }
            .padding(18)
            .glassCard(radius: 28)
            .readableWidth(560)
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
        .confirmationDialog(String(format: "Удалить комнату %lld и снять её заново?".tr, saved.count),
                            isPresented: $confirmRescanLast, titleVisibility: .visible) {
            Button("Удалить и переснять", role: .destructive) { rescanLast() }
            Button("Отмена", role: .cancel) {}
        }
    }

    /// «Переснять комнату N»: какую комнату — по номеру; сохранённая удаляется только после вопроса.
    private var rescanLastButton: some View {
        Button { Haptics.tap(); confirmRescanLast = true } label: {
            SecondaryActionLabel(title: String(format: "Переснять комнату %lld".tr, saved.count), icon: "arrow.counterclockwise")
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// «Закончить»: скан закрывается и открывается снятое — квартира или единственная комната.
    private var finishButton: some View {
        Button { finish() } label: {
            SecondaryActionLabel(title: saved.count >= 2 ? "Закончить и открыть квартиру" : "Закончить и открыть комнату", icon: "checkmark")
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// Что будет после сохранения на проверке скана: следующая комната, комната или квартира; 3D‑модель — в фоне.
    private var reviewFootnote: String {
        var text: String
        if continuing {
            text = "После сохранения — следующая комната.".tr
        } else if saved.isEmpty {
            text = "После сохранения откроется комната: план, дизайн, смета.".tr
        } else {
            text = "После сохранения откроется квартира со всеми комнатами.".tr
        }
        if modelData != nil {
            text += " " + "3D‑модель соберётся в фоне и появится на странице комнаты — не закрывайте приложение совсем, пока она не готова.".tr
        }
        return text
    }

    /// Снятые в этом скане комнаты — контуры в общих координатах скана и номер.
    private var savedRooms: [RoomScanMiniMap.Room] {
        saved.enumerated().compactMap { index, id in
            guard let plan = store.floorPlans.first(where: { $0.id == id }) else { return nil }
            let placement = plan.placement ?? .identity
            let points = plan.outline.map { placement.apply($0) }.map { SIMD2(Float($0.x), Float($0.y)) }
            return RoomScanMiniMap.Room(id: id, number: index + 1, outline: points)
        }
    }

    private static let roomTypes: [(String, String, IconPalette)] = [
        ("Комната", "square", .slate), ("Кухня", "fork.knife", .orange), ("Санузел", "drop", .teal), ("Спальня", "bed.double", .violet),
        ("Гостиная", "sofa", .green), ("Детская", "teddybear", .pink), ("Коридор", "arrow.left.and.right", .amber), ("Кабинет", "desktopcomputer", .blue)
    ]

    /// Тип последней комнаты одним касанием: от него зависят дизайн и набор работ в расчёте материалов.
    private var roomTypePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Что это за комната?").font(.captionMedium).foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.roomTypes.indices, id: \.self) { index in
                        let type = Self.roomTypes[index]
                        let current = lastPlan?.name.hasPrefix(type.0.tr) == true
                        GlassChip(type.0, icon: type.1, palette: current ? nil : type.2, selected: current) { rename(lastTo: type.0) }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var lastPlan: FloorPlan? { saved.last.flatMap { id in store.floorPlans.first { $0.id == id } } }

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(saved.enumerated()), id: \.element) { index, id in
                if let plan = store.floorPlans.first(where: { $0.id == id }) {
                    HStack(spacing: 10) {
                        Text("\(index + 1)").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
                            .frame(width: 22, height: 22).background(Theme.accentGradient, in: MaketPlate())
                        Text(plan.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(Units.area(plan.area)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
    }

    private func rename(lastTo type: String) {
        guard var plan = lastPlan else { return }
        let sameType = store.floorPlans.filter { $0.apartmentID == plan.apartmentID && $0.id != plan.id && $0.name.hasPrefix(type.tr) }.count
        plan.name = sameType > 0 ? "\(type.tr) \(sameType + 1)" : type.tr
        store.savePlan(plan)
        Haptics.tap()
    }

    /// «Переснять»: последняя комната удаляется и снимается заново в тех же координатах скана.
    private func rescanLast() {
        guard let plan = lastPlan else { return }
        store.deletePlan(plan)
        saved.removeLast()
        nextRoom()
    }

    /// Stops the scan of this room; `next` keeps the AR session for the next room of the apartment.
    private func finishRoom(next: Bool) {
        if next && apartmentID == nil {
            apartmentID = UUID()
            // «Квартира 2» / «Помещение 1» / у дома — «Дом», следующий скан — «Этаж 2».
            let number = store.apartments.count + 1
            apartmentName = store.objectKind.localizedGroupName(number, levels: number)
        }
        continuing = next
        aiming = false
        picked = nil
        live.stop()
        prepared = nil
        colorDone = false
        command = ScanCommand(action: .stop(keepSession: next), token: command.token + 1)
        if modelScan {
            // С 3D‑моделью RoomPlan собирает план, а AR‑сессия работает дальше. Снято почти всё — сразу к проверке скана
            // (как только план посчитан, проценты сверяются по нему); иначе — досъёмка на той же камере.
            let enough = capture3D.meshOn && capture3D.measured && capture3D.coverage.fraction >= 0.9
            colorDone = enough
            phase = enough ? .processing : .color
            store.track(enough ? "room_scan_3d_one_pass" : "room_scan_3d_color")
        } else {
            phase = .processing
        }
        Haptics.success()
    }

    private func nextRoom() {
        error = nil
        beginModelRoom()
        command = ScanCommand(action: .run, token: command.token + 1)
        resetLive()
        phase = .scanning
        store.track("room_scan_next")
    }

    /// С проверки скана: «Переснять» — эта комната не сохраняется и снимается заново в тех же координатах.
    private func rescanCurrent() {
        review = nil
        nextRoom()
    }

    // MARK: Досъёмка для 3D‑модели

    /// «Готово» на досъёмке. RoomPlan ещё собирает комнату или снятое по его плану ещё не посчитано — подождать;
    /// снято мало — спросить, собирать ли модель как есть.
    private func finishColor(force: Bool = false) {
        guard modelScan, phase == .color || (phase == .processing && colorDone) else { return }
        guard let room = prepared, force || capture3D.measured else {
            colorDone = true
            phase = .processing
            // План уже есть, ждём только подсчёт снятого.
            if prepared != nil { finishColorSoon() }
            return
        }
        if !force, capture3D.coverage.fraction < 0.85 {
            // Вернуться к камере: человек решает, доснять или собрать как есть.
            colorDone = false
            phase = .color
            confirmColorEarly = true
            return
        }
        completeColor(room)
    }

    /// «Готово» нажали раньше, чем посчитано снятое: если подсчёт так и не пришёл (AR‑сессия встала) — не ждать вечно.
    private func finishColorSoon() {
        Task {
            try? await Task.sleep(for: .seconds(4))
            if colorDone, phase == .processing, prepared != nil { finishColor(force: true) }
        }
    }

    /// Досъёмка закончена: кадры и сетка лидара — к проверке скана (сетка — ещё и для поиска деталей).
    private func completeColor(_ room: PreparedRoom) {
        #if canImport(RoomPlan)
        let taken = capture3D.finish(pause: !continuing)
        mesh.keep(taken.anchors)
        // Досъёмку закрыли сразу (кадров почти нет) — модели не будет, план сохраняется как обычно.
        modelData = taken.frames.count >= 6
            ? RoomScan3DData(frames: taken.frames, anchors: taken.anchors, objects: room.objects, floorY: room.floorY) : nil
        prepared = nil
        colorDone = false
        store.track("room_scan_3d_captured")
        openReview(room)
        #endif
    }

    /// Что мешает съёмке прямо сейчас — простыми словами.
    private func colorProblem(_ problem: RoomScan3DCapture.Problem) -> String {
        switch problem {
        case .tracking: return "Потеряно положение — наведите камеру туда, где уже снимали."
        case .fast: return "Медленнее — кадры смазываются."
        case .person: return "В кадре человек. Попросите отойти — это место досниму без него."
        case .dark: return "Темно — включите свет, цвет будет точнее."
        case .close: return "Слишком близко — отойдите на шаг."
        }
    }

    /// Куда смотреть дальше: по самому большому неснятому месту. `marks` — на камере видны отметки «доснять».
    private func coverageGuide(marks: Bool) -> (text: String, icon: String) {
        guard capture3D.measured else {
            // Сразу после «Готово»: объяснить, почему скан ещё не закончился.
            return ("Скан почти готов — для 3D‑модели доснимем цвет: медленно обведите камерой стены, пол, потолок и мебель.",
                    "arrow.triangle.2.circlepath")
        }
        if marks, capture3D.coverage.blockedByPerson > 0, capture3D.coverage.blockedByPerson * 2 >= capture3D.coverage.missing.count {
            return ("Красные места закрывал человек — снимите их ещё раз, когда он отойдёт.", "person.fill.xmark")
        }
        switch capture3D.coverage.hint {
        case .ceiling: return ("Поднимите камеру — потолок ещё не снят.", "arrow.up")
        case .floor: return ("Опустите камеру — пол ещё не снят.", "arrow.down")
        case .wallLeft: return ("Повернитесь налево — там стена ещё не снята.", "arrow.turn.up.left")
        case .wallRight: return ("Повернитесь направо — там стена ещё не снята.", "arrow.turn.up.right")
        case .wallBehind: return ("Обернитесь — стена позади ещё не снята.", "arrow.uturn.down")
        case .wallAhead:
            return marks ? ("Обведите камерой оранжевые места на стене перед вами.", "arrow.up.left.and.arrow.down.right")
                         : ("Обведите камерой стену перед вами — она снята не вся.", "arrow.up.left.and.arrow.down.right")
        case nil:
            if capture3D.complete { return ("Всё снято в цвете — нажмите «Готово».", "checkmark") }
            return marks ? ("Наведите камеру на оранжевые места — они ещё не сняты.", "viewfinder")
                         : ("Пройдите вдоль стен ещё раз — кольцо внизу покажет, какие стороны не сняты.", "arrow.triangle.2.circlepath")
        }
    }

    /// Досъёмка: та же камера с сеткой лидара (её показывает `RoomModelScanCamera` под экраном), оранжевые отметки
    /// на неснятом, проценты, кольцо по сторонам, мини‑карта и подсказки помощника.
    private var colorPhase: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: "3D‑модель: доснимаем цвет".tr,
                          subtitle: capture3D.measured
                            ? String(format: "В цвете снято %lld %% · кадров %lld".tr, Int((Double(capture3D.coverage.fraction) * 100).rounded()), capture3D.frameCount)
                            : "План комнаты собирается…".tr,
                          progress: capture3D.measured ? Double(capture3D.coverage.fraction) : nil, onClose: { close() }) {
                CircleGlassButton("questionmark", label: "Как пользоваться", size: 48, tone: .dark) { showHelp = true }
            }
            HStack(spacing: 8) {
                modeCapsule(short: false)
                Spacer(minLength: 0)
                TorchButton()
            }
            if let problem = capture3D.problem {
                ScanCoachPill(text: colorProblem(problem), icon: "exclamationmark", warning: true)
                    .padding(.horizontal, 6).transition(.opacity)
            } else {
                let guide = coverageGuide(marks: true)
                ScanCoachPill(text: guide.text, icon: guide.icon)
                    .padding(.horizontal, 6).transition(.opacity)
            }
            Spacer()
            Text("Оранжевое — ещё не снято, красное — закрывал человек. Людей и лишнее движение в модель не берём.")
                .font(.footnote).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tone: .dark)
                .frame(maxWidth: .infinity, alignment: .leading)
            if capture3D.measured { modelChips }
            HStack(alignment: .bottom, spacing: 12) {
                modelMap
                Spacer()
                ScanShutterButton(title: "Готово", dimmed: !capture3D.complete) { finishColor() }
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: capture3D.problem)
        .onChange(of: capture3D.complete) { _, done in if done { Haptics.success() } }
    }

    /// Opens what was scanned: the apartment, or the room when there is only one.
    private func finish() {
        closed = true
        if let apartmentID, saved.count < 2 { store.ungroupApartment(apartmentID) }
        let apartment = saved.count >= 2 ? apartmentID : nil
        let room = saved.first
        Haptics.success()
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if let apartment { store.apartmentToOpen = apartment } else if let room { store.planToOpen = room }
        }
    }

    /// Сохранить комнату после проверки (выровненную или как есть) и идти дальше, как раньше.
    private func commit(_ reviewed: FloorPlan) {
        var plan = reviewed
        // 3D‑модель собирается в фоне по сохранённому плану: ссылка на неё — уже сейчас, чтобы правки плана
        // (поворот, сдвиг) двигали и модель. Сверка с рулеткой растягивает план — модель растянется так же.
        if let data = modelData {
            plan.scan3D = RoomScan3D(folder: RoomScan3DStore.folderName(plan.id))
            RoomScan3DJobs.shared.start(plan: plan, data: data, scale: review?.scale ?? 1, center: review?.scaleCenter, store: store)
            modelData = nil
        }
        // Детали ещё ищутся (ИИ по кадрам) — план сохраняется сейчас, найденное допишется в него само.
        if let review, review.findingDetails {
            let store = store
            let committed = plan
            review.finishLater { id, features, survey in
                // Комната могла остаться в другом объекте — найденное всё равно допишется в неё.
                guard var saved = store.planInAnyObject(id) else { return }
                // Пока искались детали, план могли поправить (убрать стену, дверь): номера стен у найденного — как при
                // сохранении; переводятся в номера плана сейчас, у убранных стен — без номера, их замеры — долой.
                var found = saved
                found.features = features
                found.survey = survey
                found.proposals = []
                found = PlanEditor.renumbered(found, from: committed)
                saved.features = PlanFeatures.merge(saved.features, adding: found.features)
                if let survey = found.survey {
                    saved.survey = survey
                    // Высоту потолка после сохранения не меняли руками — она по сетке лидара.
                    if saved.ceilingHeight == committed.ceilingHeight { saved = saved.withScannedCeiling(survey.height) }
                }
                store.updatePlanInAnyObject(saved)
            }
        }
        store.savePlan(plan)
        saved.append(plan.id)
        store.track(apartmentID == nil ? "room_scan_saved" : "apartment_room_saved")
        if !plan.columns.isEmpty { store.track("room_scan_columns") }
        if !plan.features.isEmpty { store.track("room_scan_details") }
        review = nil
        Haptics.success()
        if continuing { phase = .between } else { finish() }
    }

    #if canImport(RoomPlan)
    private func handle(room: CapturedRoom?, error captureError: Error?) {
        // Скан уже закрыт (комнаты сохранены или брошены): опоздавший результат и ошибка не нужны.
        guard !closed else { return }
        guard let room, captureError == nil else {
            error = MaketCamera.blocked ? "Нет доступа к камере. Разрешите камеру для приложения в Настройках iPhone.".tr
                : String(format: "Скан не удался: %@. Попробуйте ещё раз при лучшем освещении.".tr, captureError?.localizedDescription ?? "нет данных".tr)
            failed()
            return
        }
        // Скан с 3D‑моделью: RoomPlan закончил сам, без «Готово», — дальше как после «Готово».
        if modelScan, phase == .scanning { finishRoom(next: false) }
        // «Закрыть» во время сборки: результат уже не нужен.
        guard phase == .processing || phase == .color else { return }
        let id = UUID()
        var modelName: String? = "room-\(id.uuidString).usdz"
        do {
            let url = try AppStore.planModelFolder().appendingPathComponent(modelName ?? "room.usdz")
            try room.export(to: url, exportOptions: .parametric)
        } catch { modelName = nil }
        let number = apartmentID == nil ? store.floorPlans.count + 1 : saved.count + 1
        var plan = FloorPlanBuilder.fromRoom(room, name: String(format: "Комната %lld".tr, number), modelFilename: modelName)
        plan.id = id
        plan.apartmentID = apartmentID
        plan.apartmentName = apartmentID == nil ? nil : apartmentName
        guard !plan.walls.isEmpty else {
            error = "Не удалось распознать стены. Обойдите комнату медленнее, захватывая углы."
            failed()
            return
        }
        let floorY = FloorPlanBuilder.floorLevel(of: room)
        let objects = room.objects.map { object in
            RoomScan3DObject(name: FloorPlanBuilder.objectName(object.category), transform: LidarScanModel.flat(object.transform),
                             size: SIMD3(object.dimensions.x, object.dimensions.y, object.dimensions.z))
        }
        let ready = PreparedRoom(plan: plan, floorY: floorY, objects: objects)
        if modelScan {
            // Идёт досъёмка для 3D‑модели: с планом считается, что уже снято в цвете. Проверка скана — после неё.
            prepared = ready
            let placement = plan.placement ?? .identity
            let outline = plan.outline.map { placement.apply($0) }.map { SIMD2(Float($0.x), Float($0.y)) }
            capture3D.setRoom(RoomModelRoom(plan: plan, worldToRoom: RoomModelRoom.worldToRoom(plan: plan, floor: floorY)), outline: outline)
            // «Готово» уже нажато: дальше — как только посчитается, сколько снято в цвете (`onChange` ниже).
            if colorDone { finishColorSoon() }
            return
        }
        openReview(ready)
    }

    /// Проверка скана: чистка углов и стен, поиск колонн по сетке лидара (в фоне), отметки колонн со скана.
    /// Детали: полный поиск по сетке и остаток кадров ИИ; что ИИ разобрал во время скана — не шлём ещё раз;
    /// отметки и решения человека со скана — в общий список (их поиск не перезаписывает).
    private func openReview(_ room: PreparedRoom) {
        let anchors = mesh.take()
        let frames = mesh.keyframes.take()
        let batches = live.photos
        let mine = live.personal
        review = ScanReviewModel(raw: room.plan, title: room.plan.name, floorY: room.floorY, marks: columnMarks,
                                 frames: aiDetails ? frames : [], photos: aiDetails, own: mine.own, removed: mine.removed,
                                 earlier: { await batches.settle() }, chunks: { anchors.map(LidarScanModel.chunk) })
        phase = .review
        Haptics.success()
    }

    /// A room that did not work: scan it again in the same session, or start over when nothing is saved yet.
    private func failed() {
        // Досъёмка для 3D‑модели не нужна; AR‑сессия остаётся только ради следующей комнаты.
        if modelScan { capture3D.cancel(pause: saved.isEmpty) }
        prepared = nil
        colorDone = false
        modelData = nil
        // Есть сохранённые комнаты — остаёмся между комнатами: там видна ошибка, можно переснять или закончить.
        phase = saved.isEmpty ? .intro : .between
    }
    #endif
}

/// Имя квартиры нового скана на языке приложения (в Core — русское: его проверяют тесты без каталога строк).
private extension ProjectKind {
    func localizedGroupName(_ number: Int, levels: Int) -> String {
        switch self {
        case .apartment: return String(format: "Квартира %lld".tr, number)
        case .premises: return String(format: "Помещение %lld".tr, number)
        case .house:
            if levels > 1 { return String(format: "Этаж %lld".tr, number) }
            return number <= 1 ? "Дом".tr : "Дом".tr + " \(number)"
        }
    }
}

// MARK: - Детали прямо во время скана

/// «Отмечено: арка» — и «Отменить» несколько секунд. `column` — отметка колонны (отменяется последняя).
struct RoomScanMarkToast: Equatable {
    let id: UUID
    let text: String
    var column = false
    /// «Убрано: …» после «Убрать последнюю» — без «Отменить».
    var removal = false
}

/// Что видно прямо во время скана: лидар (поиск по живой сетке раз в ~2,5 с), ИИ в паре с ним (что это за находки
/// лидара и чего лидар не видит) и отметки человека. Всё — в координатах скана (x/z, как у мини‑карты), высоты — от пола.
/// Одна и та же деталь сохраняет `id` между поисками (`PlanFeatures.merge`), поэтому подписи не мигают. Решения человека
/// («Верно», «Убрать», «Это другое», свои отметки, ответы на вопросы) поиск не перезаписывает. Где лидар не уверен
/// или ИИ с ним не согласен — вопрос о находке, которая сейчас на камере (`ScanQuestions`).
@MainActor final class RoomScanLive: ObservableObject {
    /// Что показывать: полоса «Вижу» и подписи на камере.
    @Published private(set) var features: [PlanFeature] = []
    /// Виды, появившиеся только что, — подсвечены в полосе «Вижу» пару секунд.
    @Published private(set) var fresh: Set<PlanFeature.Kind> = []
    /// Потолок выше дальности лидара (стены выше 4,5 м, или потолок снимали, а в сетке его нет).
    @Published private(set) var highCeiling = false
    let labels = RoomScanLabels()
    /// Последний предварительный план (с главного потока).
    private(set) var snapshot: RoomScanLiveSnapshot?
    /// Каждый новый предварительный план — скану с 3D‑моделью (живые проценты и мини‑карта).
    var onSnapshot: (@MainActor (RoomScanLiveSnapshot) -> Void)?
    /// Идёт скан этой комнаты.
    private(set) var active = false
    private var lidar: [PlanFeature] = []
    private var photo: [PlanFeature] = []
    /// Свои отметки и решения по находкам (с их `id`).
    private var own: [PlanFeature] = []
    private var removed: Set<UUID> = []
    private var seen: Set<PlanFeature.Kind> = []
    private var ticks = 0
    private var freshTask: Task<Void, Never>?
    /// Подписи на камере («Балка 20 см») — считаются, когда меняется список, а не 10 раз в секунду.
    private(set) var titles: [UUID: String] = [:]
    /// Решения ИИ по находкам лидара.
    private var verdicts: [UUID: ScanPairVerdict] = [:]
    /// Вопрос человеку о находке на камере (её подпись подсвечена); nil — вопросов нет.
    @Published private(set) var question: ScanQuestion?
    /// Пока открыт крестик, меню подписи или «Отмечено» — вопросов нет.
    var questionsPaused = false
    private var asked: Set<UUID> = []
    /// Сколько проверок подряд находки вопроса нет на камере.
    private var hidden = 0
    /// Когда находка появилась (секунды от начала скана комнаты) и когда был последний вопрос.
    private var firstSeen: [UUID: Double] = [:]
    private var lastQuestion = -100.0
    private var started = Date()
    #if canImport(RoomPlan)
    let worker = RoomScanLiveWorker()
    /// Пачки кадров для ИИ этой комнаты (у новой комнаты — свои).
    private(set) var photos = RoomScanPhotoBatches()
    weak var session: ARSession?
    var keyframes: RoomScanKeyframes?
    #endif

    /// Новая комната: всё с нуля.
    func reset() {
        features = []
        fresh = []
        highCeiling = false
        snapshot = nil
        titles = [:]
        lidar = []
        photo = []
        own = []
        removed = []
        seen = []
        ticks = 0
        verdicts = [:]
        question = nil
        questionsPaused = false
        asked = []
        hidden = 0
        firstSeen = [:]
        lastQuestion = -100
        started = Date()
        freshTask?.cancel()
        active = true
        labels.clear()
        #if canImport(RoomPlan)
        worker.reset()
        photos = RoomScanPhotoBatches()
        #endif
    }

    /// Скан комнаты закончен: новых поисков, подписей и вопросов нет (что не решено — «проверить» на проверке скана).
    func stop() {
        active = false
        question = nil
        labels.clear()
    }

    /// Свои отметки и решения — для проверки скана.
    var personal: (own: [PlanFeature], removed: Set<UUID>) { (own, removed) }

    /// Новый результат поиска по сетке (координаты скана).
    func apply(lidar found: [PlanFeature], snapshot: RoomScanLiveSnapshot, ceilingLooks: Int) {
        guard active else { return }
        self.snapshot = snapshot
        onSnapshot?(snapshot)
        lidar = PlanFeatures.merge(lidar, adding: found)
        let now = Date().timeIntervalSince(started)
        for f in lidar where firstSeen[f.id] == nil { firstSeen[f.id] = now }
        // Потолок высокий: стены выше дальности лидара, или потолок уже снимали с двух мест, а сетки на нём нет.
        let high = Double(snapshot.wallHeight) > ScanDetailsProjection.lidarReach || (!snapshot.ceilingSeen && ceilingLooks >= 2)
        if high && !highCeiling { highCeiling = true }
        publish()
    }

    /// Ответ ИИ: решения по находкам лидара и новые детали (уже на местах, координаты скана).
    func apply(verdicts judged: [UUID: ScanPairVerdict], photo found: [PlanFeature]) {
        guard active, !judged.isEmpty || !found.isEmpty else { return }
        verdicts.merge(judged) { _, new in new }
        if !found.isEmpty { photo = PlanFeatures.merge(photo, adding: found) }
        publish()
    }

    /// Раз в секунду: вопрос о находке, которая сейчас на камере, если лидар в ней не уверен или ИИ с ним не согласен
    /// (не чаще раза в `ScanQuestions.pause` с и не больше `ScanQuestions.most` за комнату). Находка пропала или человек
    /// решил сам — вопрос закрывается; ушла с камеры на 4 с — тоже, и его можно задать снова, когда она вернётся.
    func considerQuestion() {
        let now = Date().timeIntervalSince(started)
        if let current = question {
            let decided = removed.contains(current.feature) || own.contains { $0.id == current.feature }
            if decided || !features.contains(where: { $0.id == current.feature }) {
                closeQuestion()
            } else if labels.items.contains(where: { $0.id == current.feature }) {
                hidden = 0
            } else {
                hidden += 1
                if hidden >= 4 {
                    asked.remove(current.feature)
                    closeQuestion()
                }
            }
            return
        }
        guard active, !questionsPaused, asked.count < ScanQuestions.most, now - lastQuestion >= ScanQuestions.pause else { return }
        let decided = Set(own.map(\.id)).union(removed)
        let visible = Set(labels.items.map(\.id))
        guard let next = ScanQuestions.next(lidar, verdicts: verdicts, decided: decided, visible: visible, asked: asked,
                                            since: firstSeen, now: now) else { return }
        asked.insert(next.feature)
        lastQuestion = now
        hidden = 0
        question = next
    }

    /// Вопрос закрыт: ответили, пропустили или он закрылся сам (находка остаётся «проверить»).
    func closeQuestion() {
        question = nil
        lastQuestion = Date().timeIntervalSince(started)
    }

    /// Отметка удалена («Отменить»).
    func undo(_ id: UUID) {
        own.removeAll { $0.id == id }
        publish(quiet: true)
    }

    /// «Верно»: находка остаётся как есть (поиск её больше не меняет).
    func confirm(_ id: UUID) {
        guard var f = features.first(where: { $0.id == id }).map(decidedByPerson) else { return }
        f.confirmed = true
        if f.source == .lidar { f.needsCheck = false }
        if question?.feature == id { closeQuestion() }
        upsert(f)
        Haptics.success()
    }

    /// «Убрать»: своя отметка удаляется, находка больше не показывается (и не вернётся на этом месте).
    func remove(_ id: UUID) {
        guard var f = features.first(where: { $0.id == id }) else { return }
        if f.source == .manual {
            own.removeAll { $0.id == id }
        } else {
            f.confirmed = true
            upsert(f, publishing: false)
            removed.insert(id)
        }
        if question?.feature == id { closeQuestion() }
        publish(quiet: true)
        Haptics.tap()
    }

    /// «Это другое»: тот же предмет, но другой вид (размер стоит проверить).
    func change(_ id: UUID, to kind: PlanFeature.Kind) {
        guard var f = features.first(where: { $0.id == id }).map(decidedByPerson), f.kind != kind else { return }
        f.kind = kind
        f.title = nil
        f.confirmed = true
        f.needsCheck = true
        if question?.feature == id { closeQuestion() }
        upsert(f)
    }

    func add(_ feature: PlanFeature) {
        own.append(feature)
        publish(quiet: true)
    }

    /// Человек решил сам: пометка пары, ради которой спрашивали (название ИИ при несогласии, «похоже на мебель»), уже
    /// не нужна — заметка как у лидара.
    private func decidedByPerson(_ f: PlanFeature) -> PlanFeature {
        guard f.source == .lidar, let original = lidar.first(where: { $0.id == f.id }), let verdict = verdicts[f.id] else { return f }
        switch ScanPairing.reading(original.kind, verdict) {
        case .disagree, .furniture:
            var out = f
            out.note = original.note
            return out
        case .agree, .adopt, .keep:
            return f
        }
    }

    private func upsert(_ feature: PlanFeature, publishing: Bool = true) {
        if let index = own.firstIndex(where: { $0.id == feature.id }) { own[index] = feature } else { own.append(feature) }
        if publishing { publish(quiet: true) }
    }

    /// Список для экрана: свои — как есть; лидар и фото — без повторов; убранное и то, что на месте исправленного, —
    /// не показывается. Новый вид — лёгкий отклик и подсветка в полосе.
    private func publish(quiet: Bool = false) {
        let mine = Set(own.map(\.id))
        let paired = ScanPairing.applied(lidar, verdicts: verdicts)
        var list = PlanFeatures.merge(own, adding: paired.filter { !mine.contains($0.id) })
        list = PlanFeatures.merge(list, adding: photo.filter { !mine.contains($0.id) })
        let blocked = own.filter { removed.contains($0.id) || $0.source != .manual }
        list.removeAll { f in removed.contains(f.id) || (!mine.contains(f.id) && blocked.contains { ScanReviewModel.overlaps($0, f) }) }
        if list != features {
            features = list
            titles = Dictionary(list.map { ($0.id, RoomScanLabels.title($0)) }, uniquingKeysWith: { first, _ in first })
        }
        let kinds = Set(list.map(\.kind))
        let new = kinds.subtracting(seen)
        seen.formUnion(kinds)
        guard !new.isEmpty, !quiet else { return }
        Haptics.tap()
        fresh = new
        freshTask?.cancel()
        freshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.fresh = []
        }
    }
}

/// Подписи найденного прямо на картинке камеры (10 раз в секунду): центр детали → точка экрана; позади камеры
/// и за краем экрана — скрыты; ближние — первыми, не больше 24. У коробов, балок и выступов — тонкий контур.
@MainActor final class RoomScanLabels: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: UUID
        var title: String
        var point: CGPoint
        /// Отрезки контура парами точек (пусто — без контура).
        var outline: [CGPoint]
        var source: PlanFeature.Source
    }

    @Published private(set) var items: [Item] = []
    /// Размер картинки камеры, для которого посчитаны точки.
    @Published private(set) var viewport: CGSize = .zero

    func clear() {
        if !items.isEmpty { items = [] }
    }

    func show(_ items: [Item], viewport: CGSize) {
        if items != self.items { self.items = items }
        if viewport != self.viewport { self.viewport = viewport }
    }

    /// Виды с контуром.
    static let outlined: Set<PlanFeature.Kind> = [.box, .protrusion, .ledge, .beam, .crossbar, .ceilingBox, .radiatorBox, .step, .podium]

    /// Подпись: «Балка 20 см», «2 короба 30×25 см», «Арка».
    static func title(_ f: PlanFeature) -> String {
        let text = PlanFeatures.summary([f])
        guard let first = text.first else { return f.displayTitle }
        return first.uppercased() + text.dropFirst()
    }
}

/// Полоса «Вижу: арка · 2 короба · балка 20 см · ступень 12 см…» во время скана; находки ИИ по кадрам — отдельно,
/// «нашёл ИИ: …». Новый вид подсвечен.
struct RoomScanLiveStrip: View {
    let features: [PlanFeature]
    let fresh: Set<PlanFeature.Kind>

    private struct Found: Identifiable {
        let kind: PlanFeature.Kind
        let text: String
        let manual: Bool
        var id: PlanFeature.Kind { kind }
    }

    private var groups: [Found] {
        let seen = features.filter { $0.source != .photo }
        return PlanFeature.Kind.allCases.compactMap { kind in
            let items = seen.filter { $0.kind == kind }
            guard !items.isEmpty else { return nil }
            return Found(kind: kind, text: PlanFeatures.summary(items), manual: items.allSatisfy { $0.source == .manual })
        }
    }

    private var photoText: String { PlanFeatures.summary(features.filter { $0.source == .photo }) }

    var body: some View {
        let found = self.groups
        let photo = self.photoText
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "eye.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 26, height: 26).background(Theme.accentGradient, in: MaketPlate())
                Text("Вижу:").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                ForEach(found) { group in
                    let new = fresh.contains(group.kind)
                    HStack(spacing: 4) {
                        if group.manual { Image(systemName: "hand.point.up.left.fill").font(.caption2) }
                        Text(group.text).font(.footnote.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(new ? Theme.Day.ink : .white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(new ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.white.opacity(0.14)), in: MaketPlate())
                    .scaleEffect(new ? 1.06 : 1)
                }
                if !photo.isEmpty {
                    Label(String(format: "нашёл ИИ: %@".tr, photo), systemImage: "sparkles")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .overlay(MaketPlate().strokeBorder(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .glassSurface(in: MaketPlate(), tone: .dark)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: features)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: fresh)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(format: "Вижу: %@".tr, (found.map(\.text) + (photo.isEmpty ? [] : [String(format: "нашёл ИИ: %@".tr, photo)])).joined(separator: ", "))))
    }
}

/// Подписи найденного на картинке камеры (касание — меню «Верно / Убрать / Выбрать другое») и крестик отметки в центре.
/// Слой на весь экран, как камера; пустые места касаний не ловят.
struct RoomScanLabelsLayer: View {
    @ObservedObject var labels: RoomScanLabels
    var selected: UUID?
    var aiming = false
    let onTap: (UUID) -> Void

    var body: some View {
        GeometryReader { geo in
            let sx = labels.viewport.width > 0 ? geo.size.width / labels.viewport.width : 1
            let sy = labels.viewport.height > 0 ? geo.size.height / labels.viewport.height : 1
            ZStack {
                Canvas { context, _ in
                    for item in labels.items where item.outline.count >= 2 {
                        var path = Path()
                        for i in stride(from: 0, to: item.outline.count - 1, by: 2) {
                            path.move(to: CGPoint(x: item.outline[i].x * sx, y: item.outline[i].y * sy))
                            path.addLine(to: CGPoint(x: item.outline[i + 1].x * sx, y: item.outline[i + 1].y * sy))
                        }
                        let chosen = item.id == selected
                        context.stroke(path, with: .color(.white.opacity(chosen ? 0.95 : 0.5)), lineWidth: chosen ? 2 : 1)
                    }
                }
                .allowsHitTesting(false)
                ForEach(labels.items) { item in
                    Button { onTap(item.id) } label: { pill(item) }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                        .position(x: item.point.x * sx, y: item.point.y * sy)
                }
                if aiming {
                    crosshair.position(x: geo.size.width / 2, y: geo.size.height / 2).allowsHitTesting(false)
                }
            }
            .animation(.linear(duration: 0.1), value: labels.items)
        }
    }

    private func pill(_ item: RoomScanLabels.Item) -> some View {
        let chosen = item.id == selected
        return HStack(spacing: 4) {
            switch item.source {
            case .manual: Image(systemName: "hand.point.up.left.fill").font(.caption2)
            case .photo: Image(systemName: "sparkles").font(.caption2)
            case .lidar: EmptyView()
            }
            Text(item.title).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(chosen ? Theme.Day.ink : .white)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(chosen ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.black.opacity(0.55)), in: MaketPlate())
        .overlay(MaketPlate().strokeBorder(Color.white.opacity(chosen ? 0 : 0.35), lineWidth: 1))
        .padding(6)
        .contentShape(Rectangle())
    }

    private var crosshair: some View {
        ZStack {
            Circle().strokeBorder(Color.white, lineWidth: 2).frame(width: 44, height: 44)
            Rectangle().fill(Color.white).frame(width: 2, height: 14).offset(y: -29)
            Rectangle().fill(Color.white).frame(width: 2, height: 14).offset(y: 29)
            Rectangle().fill(Color.white).frame(width: 14, height: 2).offset(x: -29)
            Rectangle().fill(Color.white).frame(width: 14, height: 2).offset(x: 29)
            Circle().fill(Theme.fill).frame(width: 6, height: 6)
        }
        .shadow(color: .black.opacity(0.45), radius: 3)
        .accessibilityHidden(true)
    }
}

#if canImport(RoomPlan)
/// Куски сетки лидара из AR‑сессии RoomPlan, взятые перед остановкой скана комнаты: по ним ищутся колонны и пилоны,
/// короба, балки, ступени. И кадры камеры этой комнаты — для разбора мелких деталей ИИ.
final class RoomScanMeshSink {
    let keyframes = RoomScanKeyframes()
    private var anchors: [ARMeshAnchor] = []
    func keep(_ anchors: [ARMeshAnchor]) { self.anchors = anchors }
    func take() -> [ARMeshAnchor] {
        defer { anchors = [] }
        return anchors
    }
}

/// Кадры камеры для разбора мелких деталей (рейки, профили, плинтусы, карнизы, розетки, точки света…): не чаще раза
/// в 1,2 с, только когда камера заметно повернулась или сдвинулась, не смазанные; до 16 разных — и непременно взгляды
/// на потолок и на пол (при высоком потолке — больше взглядов вверх, с разных мест: детали выше лидара найдутся по ним).
/// Картинка — до 1024 точек, JPEG 0,6, сжимается не на главном потоке; с ней — положение камеры, оптика и размер кадра
/// датчика (по ним рамка детали переводится на план). Кадры, уже ушедшие ИИ во время скана, не вытесняются.
final class RoomScanKeyframes: @unchecked Sendable {
    static let limit = 16
    /// Взглядов вверх и вниз — не меньше стольких (вытесняют самые похожие кадры стен); вверх при высоком потолке — 5.
    static let reserved = 3
    static let reservedHigh = 5
    private let lock = NSLock()
    private var frames: [ScanKeyframe] = []
    /// Ушли ИИ во время скана (или уходят сейчас).
    private var sent: Set<String> = []
    private var high = false
    private var active = false
    private var busy = false
    private var generation = 0
    private var counter = 0
    private var lastTaken: TimeInterval = 0
    private var lastTick: (time: TimeInterval, forward: SIMD3<Float>)?
    private static let queue = DispatchQueue(label: "room-scan.keyframes", qos: .utility)
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Новая комната: кадры с нуля.
    func start() {
        lock.withLock {
            frames = []
            sent = []
            high = false
            active = true
            busy = false
            generation += 1
            counter = 0
            lastTaken = 0
            lastTick = nil
        }
    }

    func stop() { lock.withLock { active = false } }

    /// Кадры снятой комнаты (и забыть их).
    func take() -> [ScanKeyframe] {
        lock.withLock {
            let out = frames
            frames = []
            return out
        }
    }

    /// Есть ли уже взгляд на потолок и на пол — для подсказки во время скана; `ceilings` — сколько взглядов вверх.
    var looks: (ceiling: Bool, floor: Bool, ceilings: Int) {
        lock.withLock {
            let up = frames.filter { $0.look == .ceiling }.count
            return (up > 0, frames.contains { $0.look == .floor }, up)
        }
    }

    /// Высокий потолок (выше дальности лидара): взглядов вверх нужно больше.
    var highCeiling: Bool {
        get { lock.withLock { high } }
        set { lock.withLock { high = newValue } }
    }

    /// Кадры, ещё не отправленные ИИ, — по порядку съёмки.
    func unsent() -> [ScanKeyframe] { lock.withLock { frames.filter { !sent.contains($0.id) } } }

    /// Кадры ушли ИИ (их больше не вытеснять) — или вернулись, если запрос не удался.
    func markSent(_ ids: [String], _ value: Bool = true) {
        lock.withLock {
            if value { sent.formUnion(ids) } else { sent.subtract(ids) }
        }
    }

    private struct Pending: @unchecked Sendable {
        let image: CIImage
        let width: Int
        let height: Int
        let id: String
        let generation: Int
        let look: ScanKeyframe.Look
        let turn: Int
        let transform: [Double]
        let fx: Double, fy: Double, cx: Double, cy: Double
    }

    /// С главного потока (таймер скана), с текущим кадром AR‑сессии.
    func consider(_ frame: ARFrame) {
        let now = frame.timestamp
        guard case .normal = frame.camera.trackingState else {
            lock.withLock { lastTick = nil }
            return
        }
        let t = frame.camera.transform
        let forward = simd_normalize(-SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        let position = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let look: ScanKeyframe.Look = forward.y > 0.6 ? .ceiling : (forward.y < -0.6 ? .floor : .wall)
        let ticket: (id: String, generation: Int)? = lock.withLock {
            defer { lastTick = (now, forward) }
            guard active, !busy, now - lastTaken >= 1.2, let tick = lastTick, now > tick.time else { return nil }
            // Смазанный кадр (камеру быстро поворачивали) не берём.
            let turning = acos(max(-1, min(1, simd_dot(tick.forward, forward)))) / Float(now - tick.time)
            guard turning < 0.6 else { return nil }
            // Похожий на уже взятые (тот же взгляд с того же места) не нужен.
            let novel = frames.allSatisfy { kept in
                let pose = Self.pose(kept)
                let angle = acos(max(-1, min(1, simd_dot(pose.forward, forward))))
                return angle > 0.45 || simd_distance(pose.position, position) > 0.9
            }
            guard novel else { return nil }
            let reserved = look == .ceiling && high ? Self.reservedHigh : Self.reserved
            guard frames.count < Self.limit || (look != .wall && frames.filter { $0.look == look }.count < reserved) else { return nil }
            busy = true
            lastTaken = now
            counter += 1
            return ("f\(counter)", generation)
        }
        guard let ticket else { return }
        let buffer = frame.capturedImage
        let k = frame.camera.intrinsics
        let pending = Pending(image: CIImage(cvPixelBuffer: buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                              id: ticket.id, generation: ticket.generation, look: look, turn: Self.turn(t), transform: Self.flat(t),
                              fx: Double(k[0][0]), fy: Double(k[1][1]), cx: Double(k[2][0]), cy: Double(k[2][1]))
        Self.queue.async { [self] in
            let jpeg = Self.encode(pending.image, turn: pending.turn, width: pending.width, height: pending.height)
            lock.withLock {
                guard pending.generation == generation else { return }
                busy = false
                guard let jpeg else { return }
                let keyframe = ScanKeyframe(id: pending.id, jpeg: jpeg, cameraToWorld: pending.transform,
                                            fx: pending.fx, fy: pending.fy, cx: pending.cx, cy: pending.cy,
                                            imageWidth: Double(pending.width), imageHeight: Double(pending.height),
                                            turn: pending.turn, look: pending.look)
                if frames.count < Self.limit {
                    frames.append(keyframe)
                } else if let index = Self.mostRedundantWall(frames, keeping: sent) {
                    frames[index] = keyframe
                }
            }
        }
    }

    private static func pose(_ frame: ScanKeyframe) -> (forward: SIMD3<Float>, position: SIMD3<Float>) {
        let m = frame.cameraToWorld.map { Float($0) }
        guard m.count == 16 else { return (SIMD3(0, 0, -1), SIMD3(0, 0, 0)) }
        let forward = SIMD3(-m[8], -m[9], -m[10])
        return (simd_length(forward) > 1e-6 ? simd_normalize(forward) : SIMD3(0, 0, -1), SIMD3(m[12], m[13], m[14]))
    }

    /// Кадр стены, ближе всех похожий на другие, — его место займёт взгляд на потолок или пол (ушедшие ИИ — не трогать).
    private static func mostRedundantWall(_ frames: [ScanKeyframe], keeping sent: Set<String>) -> Int? {
        var best: (index: Int, angle: Float)?
        for (i, frame) in frames.enumerated() where frame.look == .wall && !sent.contains(frame.id) {
            let a = pose(frame)
            var nearest = Float.pi
            for (j, other) in frames.enumerated() where j != i {
                nearest = min(nearest, acos(max(-1, min(1, simd_dot(a.forward, pose(other).forward)))))
            }
            if nearest < (best?.angle ?? .infinity) { best = (i, nearest) }
        }
        return best?.index
    }

    static func flat(_ m: simd_float4x4) -> [Double] {
        [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [Double($0.x), Double($0.y), Double($0.z), Double($0.w)] }
    }

    /// Как повернуть кадр датчика, чтобы верх был вверху: по тому, куда в кадре смотрит «вверх» мира.
    /// Телефон вертикально — 1 (на 90° по часовой); взгляд прямо в потолок или в пол — как держат, вертикально.
    static func turn(_ t: simd_float4x4) -> Int {
        let ux = t.columns.0.y, uy = -t.columns.1.y
        guard max(abs(ux), abs(uy)) > 0.25 else { return 1 }
        if abs(ux) > abs(uy) { return ux < 0 ? 1 : 3 }
        return uy < 0 ? 0 : 2
    }

    private static func orientation(_ turn: Int) -> CGImagePropertyOrientation {
        switch turn {
        case 1: return .right
        case 2: return .down
        case 3: return .left
        default: return .up
        }
    }

    /// JPEG до 1024 точек, качество 0,6; больше 330 КБ — 800 точек и 0,45 (сервер берёт до 450 КБ).
    private static func encode(_ image: CIImage, turn: Int, width: Int, height: Int) -> Data? {
        let longest = CGFloat(max(width, height))
        guard longest > 0 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        func jpeg(_ side: CGFloat, _ quality: CGFloat) -> Data? {
            let scale = min(1, side / longest)
            let upright = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).oriented(orientation(turn))
            return context.jpegRepresentation(of: upright, colorSpace: space,
                                              options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality])
        }
        if let data = jpeg(1024, 0.6), data.count <= 330_000 { return data }
        return jpeg(800, 0.45)
    }
}

/// Живой поиск деталей во время скана: раз в ~2,5 с, если сетка лидара или модель RoomPlan изменились и прошлый поиск
/// закончен, — в фоне предварительный план из текущей модели (`FloorPlanBuilder.fromRoom`) и ScanFeatureFinder по сетке
/// (до 80 000 точек). Куски сетки, которые не менялись, не перечитываются. Находки — в координатах скана.
final class RoomScanLiveWorker: @unchecked Sendable {
    struct Result: @unchecked Sendable {
        let features: [PlanFeature]
        let snapshot: RoomScanLiveSnapshot
    }

    private struct Job: @unchecked Sendable {
        let room: CapturedRoom
        let anchors: [ARMeshAnchor]
        let generation: Int
    }

    private struct Cached {
        let vertices: Int
        let faces: Int
        let chunk: LidarChunk
    }

    private let lock = NSLock()
    private var room: CapturedRoom?
    private var version = 0
    private var ranVersion = -1
    private var ranSignature = -1
    private var busy = false
    private var generation = 0
    private var cache: [UUID: Cached] = [:]
    private static let queue = DispatchQueue(label: "room-scan.live", qos: .utility)

    func reset() {
        lock.withLock {
            room = nil
            version = 0
            ranVersion = -1
            ranSignature = -1
            busy = false
            generation += 1
        }
    }

    /// Новая модель комнаты от RoomPlan (с любого потока).
    func update(_ room: CapturedRoom) {
        lock.withLock {
            self.room = room
            version += 1
        }
    }

    /// С главного потока: куски сетки из текущего кадра. Готовый результат — в `done` (с фона).
    func run(_ anchors: [ARMeshAnchor], done: @escaping @Sendable (Result) -> Void) {
        var signature = anchors.count
        for anchor in anchors { signature = signature &* 31 &+ anchor.geometry.vertices.count }
        let job: Job? = lock.withLock {
            guard !busy, let room, !room.walls.isEmpty, version != ranVersion || signature != ranSignature else { return nil }
            busy = true
            ranVersion = version
            ranSignature = signature
            return Job(room: room, anchors: anchors, generation: generation)
        }
        guard let job else { return }
        Self.queue.async { [self] in
            let result = compute(job)
            let current: Bool = lock.withLock {
                guard job.generation == generation else { return false }
                busy = false
                return true
            }
            if current, let result { done(result) }
        }
    }

    private func compute(_ job: Job) -> Result? {
        let plan = FloorPlanBuilder.fromRoom(job.room, name: "live", modelFilename: nil)
        guard !plan.walls.isEmpty else { return nil }
        let floorY = FloorPlanBuilder.floorLevel(of: job.room)
        let old = lock.withLock { cache }
        var kept: [UUID: Cached] = [:]
        var chunks: [LidarChunk] = []
        for anchor in job.anchors {
            let vertices = anchor.geometry.vertices.count, faces = anchor.geometry.faces.count
            if let cached = old[anchor.identifier], cached.vertices == vertices, cached.faces == faces {
                kept[anchor.identifier] = cached
                chunks.append(cached.chunk)
            } else {
                let chunk = LidarScanModel.chunk(anchor)
                kept[anchor.identifier] = Cached(vertices: vertices, faces: faces, chunk: chunk)
                chunks.append(chunk)
            }
        }
        lock.withLock { cache = kept }
        let found = chunks.isEmpty ? [] : ScanFeatureFinder.find(chunks: chunks, plan: plan, floorY: floorY, pointLimit: 80_000)
        let placement = plan.placement ?? .identity
        let wallHeight = job.room.walls.map(\.dimensions.y).max() ?? 0
        let seen = Self.ceilingSeen(chunks, floorY: floorY, above: max(1.9, wallHeight - 0.6))
        return Result(features: found.map { $0.mapped({ placement.apply($0) }, turn: placement.rotation) },
                      snapshot: RoomScanLiveSnapshot(plan: plan, floorY: floorY, wallHeight: wallHeight, ceilingSeen: seen))
    }

    /// Есть ли в сетке потолок: точки с нормалью вниз выше `above` м от пола (хотя бы 40; каждая четвёртая вершина).
    static func ceilingSeen(_ chunks: [LidarChunk], floorY: Float, above: Float) -> Bool {
        var count = 0
        for chunk in chunks where chunk.transform.count == 16 && chunk.normals.count == chunk.vertices.count {
            let t = chunk.transform
            for i in stride(from: 0, to: chunk.vertices.count, by: 4) {
                let v = chunk.vertices[i]
                guard t[1] * v.x + t[5] * v.y + t[9] * v.z + t[13] - floorY > above else { continue }
                let n = chunk.normals[i]
                guard t[1] * n.x + t[5] * n.y + t[9] * n.z < -0.7 else { continue }
                count += 1
                if count >= 40 { return true }
            }
        }
        return false
    }
}

/// ИИ в паре с лидаром прямо во время скана: как набралось 6 новых кадров, они уходят одним разбором вместе с тем,
/// что лидар на них видит (`ScanPairing.hints`): ИИ говорит, что это за находки лидара, и находит то, чего лидар
/// не видит. Во время скана — один разбор на комнату, остаток кадров — одним разбором после (до 2 разборов на комнату).
/// Не удалось (нет сети, сервера, кредитов) — кадры уйдут после скана.
final class RoomScanPhotoBatches: @unchecked Sendable {
    static let size = 6
    static let most = 1
    private let lock = NSLock()
    private var items: [ScanDetailItem] = []
    private var done: Set<String> = []
    private var verdicts: [UUID: ScanPairVerdict] = [:]
    private var judged: [PlanFeature] = []
    private var batches = 0
    private var inFlight = false
    private var stopped = false
    private var running: Task<Void, Never>?

    /// С главного потока (таймер скана). `lidar` — находки лидара сейчас (координаты скана). `deliver` — с фона:
    /// решения ИИ по находкам лидара и новые детали (уже на местах, координаты скана).
    func consider(_ keyframes: RoomScanKeyframes, snapshot: RoomScanLiveSnapshot?, lidar: [PlanFeature],
                  deliver: @escaping @Sendable ([UUID: ScanPairVerdict], [PlanFeature]) -> Void) {
        guard let snapshot else { return }
        let batch: [ScanKeyframe]? = lock.withLock {
            guard !stopped, !inFlight, batches < Self.most else { return nil }
            let unsent = keyframes.unsent()
            guard unsent.count >= Self.size else { return nil }
            inFlight = true
            batches += 1
            return Array(unsent.prefix(ScanDetailsRequest.maxFrames))
        }
        guard let batch else { return }
        let ids = batch.map(\.id)
        keyframes.markSent(ids)
        let plan = snapshot.plan
        let room = ScanDetailsRoom(name: "Комната", ceilingHeight: plan.ceilingHeight, walls: PlanWalls.numbered(plan).count)
        let floorY = Double(snapshot.floorY)
        let box = ScanPlanBox(plan: plan)
        let found = ScanPlanFeatures(list: lidar)
        let task = Task.detached(priority: .utility) { [self] in
            let hints = ScanPairing.hints(found.list, frames: batch, floorY: floorY, ceiling: box.plan.ceilingHeight)
            do {
                let reply = try await ScanDetailsClient.analyze(frames: batch, room: room, floorY: floorY, hints: hints)
                let paired = ScanPairing.verdicts(reply, hints: hints)
                lock.withLock {
                    items += paired.unpaired
                    done.formUnion(ids)
                    verdicts.merge(paired.verdicts) { _, new in new }
                    judged += found.list.filter { paired.verdicts[$0.id] != nil }
                }
                let placement = box.plan.placement ?? .identity
                let placed = ScanDetailsProjection.features(paired.unpaired, frames: batch, plan: box.plan, floorY: floorY)
                deliver(paired.verdicts, placed.map { $0.mapped({ placement.apply($0) }, turn: placement.rotation) })
            } catch {
                keyframes.markSent(ids, false)
                lock.withLock { stopped = true }
            }
            lock.withLock { inFlight = false }
        }
        lock.withLock { running = task }
    }

    /// После скана: дождаться разбора, что ещё идёт, — что разобрано, какие кадры и решения по находкам лидара.
    func settle() async -> ScanPhotoEarlier {
        let task = lock.withLock { running }
        await task?.value
        return lock.withLock { ScanPhotoEarlier(items: items, done: done, verdicts: verdicts, judged: judged) }
    }
}

/// Находки лидара — в фоновую задачу (как `ScanPlanBox` для плана).
struct ScanPlanFeatures: @unchecked Sendable {
    let list: [PlanFeature]
}

extension RoomScanLive {
    /// Включил ли человек платный разбор деталей ИИ (переключатель перед сканом).
    nonisolated static let detailsKey = "scanDetailsAI"

    /// С таймера скана (4 раза в секунду): кадры для ИИ (вместе с находками лидара на них); раз в секунду — вопрос
    /// о находке на камере; раз в ~2,5 с — поиск по живой сетке.
    func tick(_ frame: ARFrame) {
        guard active else { return }
        ticks += 1
        // Без согласия на ИИ кадры во время скана не уходят (окно посреди скана мешает); остаток спросит после скана.
        if let keyframes, UserDefaults.standard.bool(forKey: Self.detailsKey), AIConsent.shared.isGranted {
            photos.consider(keyframes, snapshot: snapshot, lidar: lidar) { [weak self] judged, found in
                guard let self else { return }
                Task { @MainActor in self.apply(verdicts: judged, photo: found) }
            }
        }
        if ticks % 4 == 0 { considerQuestion() }
        guard ticks % 10 == 0 else { return }
        let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        worker.run(anchors) { [weak self] result in
            guard let self else { return }
            Task { @MainActor in
                self.apply(lidar: result.features, snapshot: result.snapshot, ceilingLooks: self.keyframes?.looks.ceilings ?? 0)
                self.keyframes?.highCeiling = self.highCeiling
            }
        }
    }

    /// Отметка «вручную» в точку под крестиком (центр экрана): размеров нет, место — куда смотрит крестик.
    func mark(_ kind: PlanFeature.Kind) -> PlanFeature? {
        guard active, let frame = session?.currentFrame else { return nil }
        let camera = frame.camera.transform
        let floorY = snapshot?.floorY ?? (camera.columns.3.y - 1.4)
        let point = aimPoint(frame)
        let spec = PlanFeatureShape.spec(kind)
        var f = PlanFeature(kind: kind, center: PlanPoint(x: Double(point.x), y: Double(point.z)), source: .manual, confidence: 1,
                            needsCheck: true, confirmed: true)
        let height = max(0, Double(point.y - floorY))
        if spec.mount == .floor {
            f.bottom = 0
        } else if spec.mount == .wall, kind != .arch, let size = spec.height {
            f.bottom = max(0, height - size / 2)
        }
        // У стены — спиной к ней (номер стены уточнится по готовому плану).
        if let plan = snapshot?.plan, let center = f.center {
            let placement = plan.placement ?? .identity
            if let wall = PlanFeatureShape.nearestWall(placement.unapply(center), walls: PlanWalls.numbered(plan), within: 0.8) {
                f.wall = wall.number
                f.rotation = PlanFeatureShape.rotation(facing: wall) + placement.rotation
            }
        }
        add(f)
        return f
    }

    /// Колонна под крестиком (координаты скана x/z): точка на её лицевой стороне, отодвинутая на 20 см вглубь —
    /// центр колонны 40 × 40, какой она встанет в план, если сетка её не найдёт.
    func columnSpot() -> SIMD2<Float>? {
        guard active, let frame = session?.currentFrame else { return nil }
        let camera = frame.camera.transform
        let point = aimPoint(frame)
        let forward = SIMD2(-camera.columns.2.x, -camera.columns.2.z)
        let length = simd_length(forward)
        let deeper = length > 0.2 ? forward / length * 0.2 : SIMD2<Float>(0, 0)
        return SIMD2(point.x, point.z) + deeper
    }

    /// Куда смотрит крестик: луч ARKit до сетки или плоскости (не дальше 12 м); нет — луч до стен, пола и потолка
    /// предварительного плана (стены — до 8 м); нет и его — 1,5 м перед телефоном.
    private func aimPoint(_ frame: ARFrame) -> SIMD3<Float> {
        let camera = frame.camera.transform
        let eye = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        let forward = simd_normalize(-SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z))
        if let session {
            for target in [ARRaycastQuery.Target.existingPlaneGeometry, .estimatedPlane] {
                let query = frame.raycastQuery(from: CGPoint(x: 0.5, y: 0.5), allowing: target, alignment: .any)
                if let hit = session.raycast(query).first {
                    let p = hit.worldTransform.columns.3
                    let point = SIMD3(p.x, p.y, p.z)
                    if simd_distance(point, eye) < 12 { return point }
                }
            }
        }
        if let snapshot, let hit = ScanDetailsProjection.hit(origin: [Double(eye.x), Double(eye.y), Double(eye.z)],
                                                             direction: [Double(forward.x), Double(forward.y), Double(forward.z)],
                                                             plan: snapshot.plan, walls: PlanWalls.numbered(snapshot.plan),
                                                             floorY: Double(snapshot.floorY)) {
            let p = (snapshot.plan.placement ?? .identity).apply(hit.point)
            return SIMD3(Float(p.x), snapshot.floorY + Float(hit.height), Float(p.y))
        }
        return eye + forward * 1.5
    }

    /// Подписи на камере (10 раз в секунду).
    func updateLabels(_ frame: ARFrame, viewport: CGSize, orientation: UIInterfaceOrientation) {
        guard active, !features.isEmpty, viewport.width > 0, viewport.height > 0 else {
            labels.clear()
            return
        }
        let floorY = snapshot?.floorY ?? (frame.camera.transform.columns.3.y - 1.4)
        let ceiling = max(snapshot?.plan.ceilingHeight ?? 2.7, 2.2)
        labels.update(frame, viewport: viewport, orientation: orientation, features: features, titles: titles, floorY: floorY, ceiling: ceiling)
    }
}

extension RoomScanLabels {
    func update(_ frame: ARFrame, viewport: CGSize, orientation: UIInterfaceOrientation, features: [PlanFeature], titles: [UUID: String],
                floorY: Float, ceiling: Double) {
        let camera = frame.camera
        let toCamera = camera.transform.inverse
        let eye = SIMD3(camera.transform.columns.3.x, camera.transform.columns.3.y, camera.transform.columns.3.z)
        func project(_ p: SIMD3<Float>) -> CGPoint? {
            guard (toCamera * SIMD4(p, 1)).z < -0.15 else { return nil }
            return camera.projectPoint(p, orientation: orientation, viewportSize: viewport)
        }
        var found: [(distance: Float, item: Item)] = []
        for f in features {
            guard let center = f.center else { continue }
            let span = PlanFeatureShape.span(f, ceiling: max(ceiling, (f.bottom ?? 0) + (f.height ?? 0)))
            let middle = SIMD3(Float(center.x), floorY + Float((span.bottom + span.top) / 2), Float(center.y))
            guard let point = project(middle), point.x > -30, point.x < viewport.width + 30, point.y > -30, point.y < viewport.height + 30
            else { continue }
            var outline: [CGPoint] = []
            if f.source != .manual, Self.outlined.contains(f.kind), let rect = PlanFeatureShape.rect(f) {
                let low = floorY + Float(span.bottom), high = floorY + Float(max(span.top, span.bottom + 0.02))
                let corners = rect.corners.map { SIMD2(Float($0.x), Float($0.y)) }
                let box = corners.map { SIMD3($0.x, low, $0.y) } + corners.map { SIMD3($0.x, high, $0.y) }
                let points = box.compactMap(project)
                if points.count == 8 {
                    for k in 0..<4 {
                        let n = (k + 1) % 4
                        outline += [points[k], points[n], points[k + 4], points[n + 4], points[k], points[k + 4]]
                    }
                }
            }
            let item = Item(id: f.id, title: titles[f.id] ?? f.displayTitle, point: point, outline: outline, source: f.source)
            found.append((simd_distance(middle, eye), item))
        }
        show(found.sorted { $0.distance < $1.distance }.prefix(24).map { $0.item }, viewport: viewport)
    }
}

/// Wraps Apple's RoomCaptureView (live scan UI with the growing 3D model).
struct RoomCaptureRepresentable: UIViewRepresentable {
    let command: ScanCommand
    let voice: HouseScanVoice
    var sink: RoomScanMeshSink? = nil
    /// Живой поиск деталей и подписи на камере.
    var live: RoomScanLive? = nil
    var onPosition: ((position: SIMD2<Float>, heading: Float)) -> Void = { _ in }
    /// Подсказка RoomPlan простыми словами; nil — всё хорошо.
    var onInstruction: (String?) -> Void = { _ in }
    /// Сколько стен, дверей и окон уже найдено.
    var onUpdate: (RoomScanCounts) -> Void = { _ in }
    let onResult: (CapturedRoom?, Error?) -> Void

    func makeCoordinator() -> RoomScanCoordinator { RoomScanCoordinator() }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        context.coordinator.onResult = onResult
        context.coordinator.onInstruction = onInstruction
        context.coordinator.onUpdate = onUpdate
        context.coordinator.voice = voice
        voice.prepare()
        view.delegate = context.coordinator
        view.captureSession.delegate = context.coordinator
        // Положение для мини‑карты — 4 раза в секунду из AR‑сессии RoomPlan (те же координаты, что у комнат).
        // Там же — кадры камеры для разбора мелких деталей (сами решают, брать ли кадр).
        // Живой поиск деталей — там же, раз в ~2,5 с (сам решает, пора ли); подписи на камере — 10 раз в секунду.
        let session = view.captureSession.arSession
        let report = onPosition
        let keyframes = sink?.keyframes
        let live = live
        live?.session = session
        live?.keyframes = keyframes
        context.coordinator.live = live?.worker
        context.coordinator.positionTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard let frame = session.currentFrame else { return }
            let transform = frame.camera.transform
            let p = transform.columns.3
            let forward = -transform.columns.2
            report((SIMD2(p.x, p.z), atan2(forward.x, -forward.z)))
            keyframes?.consider(frame)
            if let live { MainActor.assumeIsolated { live.tick(frame) } }
        }
        context.coordinator.labelTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak view] _ in
            guard let live, let frame = session.currentFrame else { return }
            MainActor.assumeIsolated {
                guard let view else { return }
                live.updateLabels(frame, viewport: view.bounds.size, orientation: view.window?.windowScene?.interfaceOrientation ?? .portrait)
            }
        }
        sink?.keyframes.start()
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        context.coordinator.token = command.token
        context.coordinator.stopped = false
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {
        context.coordinator.onResult = onResult
        context.coordinator.onInstruction = onInstruction
        context.coordinator.onUpdate = onUpdate
        guard command.token != context.coordinator.token else { return }
        context.coordinator.token = command.token
        switch command.action {
        case .run:
            context.coordinator.stopped = false
            sink?.keyframes.start()
            view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        case .stop(let keepSession):
            guard !context.coordinator.stopped else { return }
            context.coordinator.stopped = true
            // Сетка лидара до остановки — для поиска колонн (если сессия RoomPlan её строит; нет — колонны ищутся по стенам).
            let anchors = view.captureSession.arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
            sink?.keep(anchors)
            sink?.keyframes.stop()
            // Keeping the AR session puts the next room in the same coordinates (RoomPlan, iOS 17).
            view.captureSession.stop(pauseARSession: !keepSession)
        }
    }

    static func dismantleUIView(_ view: RoomCaptureView, coordinator: RoomScanCoordinator) {
        if !coordinator.stopped { view.captureSession.stop() }
        coordinator.positionTimer?.invalidate()
        coordinator.labelTimer?.invalidate()
        Task { @MainActor in coordinator.voice?.stop() }
    }
}

/// «План + 3D как есть»: камера с растущей сеткой лидара, как при обходе дома. План строит RoomPlan, но без своего
/// экрана — в той же AR‑сессии (те же координаты: комнаты квартиры встают на свои места); готовую комнату собирает
/// RoomBuilder. Там же — сетка лидара с классами, кадры для цвета и маска людей (`RoomScan3DCapture`); на досъёмке
/// на стенах видны отметки «доснять».
struct RoomModelScanCamera: UIViewRepresentable {
    let command: ScanCommand
    let voice: HouseScanVoice
    let sink: RoomScanMeshSink
    /// Живой поиск деталей и подписи на камере.
    let live: RoomScanLive
    let capture: RoomScan3DCapture
    /// Отметки «доснять» (пусто — не показывать); `marksToken` меняется, когда они сменились.
    var marks: [RoomModelCoverage.Cell] = []
    var marksToken = -1
    var roomToWorld: [Float] = LidarMesher.identity
    var onPosition: ((position: SIMD2<Float>, heading: Float)) -> Void = { _ in }
    /// Подсказка RoomPlan простыми словами; nil — всё хорошо.
    var onInstruction: (String?) -> Void = { _ in }
    /// Сколько стен, дверей и окон уже найдено.
    var onUpdate: (RoomScanCounts) -> Void = { _ in }
    let onResult: (CapturedRoom?, Error?) -> Void

    func makeCoordinator() -> RoomScanCoordinator { RoomScanCoordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion, .disableHDR]
        // Сетка лидара поверх камеры: видно, что уже снято (как при обходе дома).
        view.debugOptions.insert(.showSceneUnderstanding)
        let coordinator = context.coordinator
        coordinator.onResult = onResult
        coordinator.onInstruction = onInstruction
        coordinator.onUpdate = onUpdate
        coordinator.voice = voice
        // Линии найденного RoomPlan (стены, двери, окна, предметы) — на этой камере.
        coordinator.arView = view
        voice.prepare()
        let session = view.session
        let room = RoomCaptureSession(arSession: session)
        room.delegate = coordinator
        coordinator.roomSession = room
        // Положение для мини‑карты, кадры для ИИ, живой поиск деталей и съёмка модели — 4 раза в секунду из той же
        // AR‑сессии; подписи на камере — 10 раз в секунду.
        let report = onPosition
        let keyframes = sink.keyframes
        let live = live
        live.session = session
        live.keyframes = keyframes
        coordinator.live = live.worker
        let capture = capture
        capture.session = session
        coordinator.capture = capture
        coordinator.positionTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            guard let frame = session.currentFrame else { return }
            let transform = frame.camera.transform
            let p = transform.columns.3
            let forward = -transform.columns.2
            report((SIMD2(p.x, p.z), atan2(forward.x, -forward.z)))
            keyframes.consider(frame)
            MainActor.assumeIsolated {
                live.tick(frame)
                capture.tick(frame)
            }
        }
        coordinator.labelTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak view] _ in
            guard let frame = session.currentFrame else { return }
            MainActor.assumeIsolated {
                guard let view else { return }
                live.updateLabels(frame, viewport: view.bounds.size, orientation: view.window?.windowScene?.interfaceOrientation ?? .portrait)
            }
        }
        keyframes.start()
        room.run(configuration: RoomCaptureSession.Configuration())
        coordinator.token = command.token
        coordinator.stopped = false
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onResult = onResult
        coordinator.onInstruction = onInstruction
        coordinator.onUpdate = onUpdate
        // Отметки «доснять» — когда сменились (раз в секунду на досъёмке) или их убрали.
        if marksToken != coordinator.marksToken {
            coordinator.marksToken = marksToken
            RoomScan3DMarks.update(view, anchor: &coordinator.marksAnchor, cells: marks, roomToWorld: roomToWorld)
        }
        guard command.token != coordinator.token, let room = coordinator.roomSession else { return }
        coordinator.token = command.token
        switch command.action {
        case .run:
            coordinator.stopped = false
            sink.keyframes.start()
            room.run(configuration: RoomCaptureSession.Configuration())
        case .stop:
            guard !coordinator.stopped else { return }
            coordinator.stopped = true
            // Линии RoomPlan — только пока идёт скан: на досъёмке на стенах отметки «доснять».
            RoomPlanLines.update(view, anchor: &coordinator.linesAnchor, segments: [])
            // Сетка лидара до остановки — для поиска колонн и проверки, была ли она во время скана.
            let anchors = view.session.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
            sink.keep(anchors)
            sink.keyframes.stop()
            // AR‑сессия работает дальше: досъёмка и следующая комната — в тех же координатах.
            room.stop(pauseARSession: false)
            // Не посреди обновления экрана: досъёмка меняет то, что экран показывает.
            let meshFound = anchors.count >= 3
            let capture = capture
            Task { @MainActor in capture.beginColor(meshFound: meshFound) }
        }
    }

    static func dismantleUIView(_ view: ARView, coordinator: RoomScanCoordinator) {
        RoomPlanLines.update(view, anchor: &coordinator.linesAnchor, segments: [])
        if !coordinator.stopped { coordinator.roomSession?.stop() }
        view.session.pause()
        coordinator.positionTimer?.invalidate()
        coordinator.labelTimer?.invalidate()
        Task { @MainActor in coordinator.voice?.stop() }
    }
}

final class RoomScanCoordinator: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    var onResult: ((CapturedRoom?, Error?) -> Void)?
    var onInstruction: ((String?) -> Void)?
    var onUpdate: ((RoomScanCounts) -> Void)?
    /// Голос: подсказки RoomPlan проговариваются — смотрите на комнату, а не в экран.
    var voice: HouseScanVoice?
    var positionTimer: Timer?
    var labelTimer: Timer?
    /// Живой поиск деталей: ему — каждая новая модель комнаты от RoomPlan.
    var live: RoomScanLiveWorker?
    /// Скан с 3D‑моделью: ему — старт скана RoomPlan и знак, что RoomPlan работает.
    var capture: RoomScan3DCapture?
    /// Скан с 3D‑моделью: RoomPlan без своего экрана (камеру с сеткой показывает ARView); готовую комнату собирает RoomBuilder.
    var roomSession: RoomCaptureSession?
    /// Отметки «доснять» на камере и их версия.
    var marksAnchor: AnchorEntity?
    var marksToken = -1
    /// Скан с 3D‑моделью: камера, на которой рисуются линии найденного RoomPlan, и сами линии.
    weak var arView: ARView?
    var linesAnchor: AnchorEntity?
    private var lastLines = Date.distantPast
    private var lastAlive = Date.distantPast
    private var lastPhrase: String?
    private var lastCounts = RoomScanCounts()

    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) {
        guard let capture else { return }
        Task { @MainActor in capture.sessionStarted() }
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        let phrase: String?
        switch instruction {
        case .moveCloseToWall: phrase = "Подойдите ближе к стене"
        case .moveAwayFromWall: phrase = "Отойдите от стены"
        case .slowDown: phrase = "Медленнее"
        case .turnOnLight: phrase = "Включите свет — темно"
        case .lowTexture: phrase = "Мало деталей — наведите камеру на стену с предметами"
        case .normal: phrase = nil
        @unknown default: phrase = nil
        }
        if phrase != lastPhrase {
            lastPhrase = phrase
            let callback = onInstruction
            DispatchQueue.main.async { callback?(phrase) }
        }
        guard let phrase else { return }
        let voice = voice
        Task { @MainActor in voice?.speak(phrase) }
    }

    /// Скан без экрана RoomPlan закончен: комнату собирает RoomBuilder (у скана с экраном это делает сам экран).
    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        guard let roomSession, session === roomSession else { return }
        let callback = onResult
        if let error {
            // RoomPlan закончил сам, с ошибкой. Если из‑за сетки лидара — тот же скан комнаты заново без неё.
            let watching = stopped ? nil : capture
            Task { @MainActor in
                if let watching, watching.roomFailed() {
                    roomSession.run(configuration: RoomCaptureSession.Configuration())
                } else {
                    callback?(nil, error)
                }
            }
            return
        }
        Task {
            do {
                let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                DispatchQueue.main.async { callback?(room, nil) }
            } catch {
                DispatchQueue.main.async { callback?(nil, error) }
            }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        live?.update(room)
        // Что найдено — линиями на камере, два раза в секунду.
        if let view = arView, !stopped, Date().timeIntervalSince(lastLines) > 0.5 {
            lastLines = Date()
            let segments = RoomPlanLines.segments(room)
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
                RoomPlanLines.update(view, anchor: &self.linesAnchor, segments: segments)
            }
        }
        if let capture, Date().timeIntervalSince(lastAlive) > 1 {
            lastAlive = Date()
            Task { @MainActor in capture.roomUpdated() }
        }
        let counts = RoomScanCounts(walls: room.walls.count, doors: room.doors.count, windows: room.windows.count)
        guard counts != lastCounts else { return }
        lastCounts = counts
        let callback = onUpdate
        DispatchQueue.main.async { callback?(counts) }
    }

    var stopped = false
    /// The last command acted on.
    var token = 0

    override init() { super.init() }
    required init?(coder: NSCoder) { super.init() }
    func encode(with coder: NSCoder) {}

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool { true }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        let callback = onResult
        DispatchQueue.main.async { callback?(processedResult, error) }
    }
}

// MARK: - Линии найденного RoomPlan

/// Что RoomPlan уже нашёл — линиями на камере, как на его собственном экране (у скана «План + 3D как есть» его экрана
/// нет): стены, двери, окна и проёмы — рамками, предметы — рёбрами коробок. Координаты — мира AR‑сессии.
enum RoomPlanLines {
    struct Segment: Sendable {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        /// Стена, дверь, окно, проём; иначе — предмет (бледнее).
        var strong: Bool
    }

    static func segments(_ room: CapturedRoom) -> [Segment] {
        var out: [Segment] = []
        func frame(_ t: simd_float4x4, _ d: simd_float3) {
            let hx = d.x / 2, hy = d.y / 2
            let corners = [SIMD4<Float>(-hx, -hy, 0, 1), SIMD4(hx, -hy, 0, 1), SIMD4(hx, hy, 0, 1), SIMD4(-hx, hy, 0, 1)].map { t * $0 }
            for i in 0..<4 {
                let p = corners[i], q = corners[(i + 1) % 4]
                out.append(Segment(a: SIMD3(p.x, p.y, p.z), b: SIMD3(q.x, q.y, q.z), strong: true))
            }
        }
        for surface in room.walls + room.doors + room.windows + room.openings { frame(surface.transform, surface.dimensions) }
        for object in room.objects {
            let h = object.dimensions / 2
            let c: [SIMD3<Float>] = (0..<8).map { i in
                let p = object.transform * SIMD4(i & 1 == 0 ? -h.x : h.x, i & 2 == 0 ? -h.y : h.y, i & 4 == 0 ? -h.z : h.z, 1)
                return SIMD3(p.x, p.y, p.z)
            }
            for (i, j) in [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)] {
                out.append(Segment(a: c[i], b: c[j], strong: false))
            }
        }
        return out
    }

    /// Заменить линии на камере (пусто — убрать).
    @MainActor static func update(_ view: ARView, anchor: inout AnchorEntity?, segments: [Segment]) {
        if let old = anchor { view.scene.removeAnchor(old) }
        anchor = nil
        guard !segments.isEmpty else { return }
        let placed = AnchorEntity(world: matrix_identity_float4x4)
        if let entity = bars(segments.filter(\.strong), opacity: 0.9) { placed.addChild(entity) }
        if let entity = bars(segments.filter { !$0.strong }, opacity: 0.5) { placed.addChild(entity) }
        view.scene.addAnchor(placed)
        anchor = placed
    }

    /// Отрезки — тонкими брусками 1,2 см (видны с любой стороны) одним куском.
    @MainActor private static func bars(_ segments: [Segment], opacity: Float) -> ModelEntity? {
        guard !segments.isEmpty else { return nil }
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(segments.count * 8)
        indices.reserveCapacity(segments.count * 48)
        let w: Float = 0.006
        for segment in segments {
            let d = segment.b - segment.a
            let length = simd_length(d)
            guard length > 0.01, length.isFinite else { continue }
            let axis = d / length
            let helper: SIMD3<Float> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let p1 = simd_normalize(simd_cross(axis, helper)) * w, p2 = simd_normalize(simd_cross(axis, p1)) * w
            let base = UInt32(positions.count)
            for end in [segment.a, segment.b] {
                positions += [end - p1 - p2, end + p1 - p2, end + p1 + p2, end - p1 + p2]
            }
            // Четыре грани бруска, каждая с двух сторон.
            for k: UInt32 in 0..<4 {
                let a0 = base + k, a1 = base + (k + 1) % 4, b0 = base + 4 + k, b1 = base + 4 + (k + 1) % 4
                indices += [a0, a1, b1, a0, b1, b0, a0, b1, a1, a0, b0, b1]
            }
        }
        guard !indices.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "room-lines")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        var material = UnlitMaterial(color: .white)
        material.blending = .transparent(opacity: .init(scale: opacity))
        return ModelEntity(mesh: mesh, materials: [material])
    }
}
#endif

// MARK: - Проверка скана: выровненный контур, колонны и пилоны, сверка с рулеткой

/// План между главным потоком и фоном (FloorPlan не помечен Sendable).
private struct ScanPlanBox: @unchecked Sendable { let plan: FloorPlan }

/// Проверка комнаты после скана. Всё необязательно: «Сохранить без правок» сохраняет план без чистки.
@MainActor final class ScanReviewModel: ObservableObject {
    /// Чистка контура → колонны → детали (сетка лидара и кадры камеры одновременно) → готово.
    enum Stage: Equatable { case cleaning, columns, details, ready }

    /// План сразу после скана (normalize), без чистки.
    let raw: FloorPlan
    let title: String
    @Published var plan: FloorPlan
    @Published var report = PlanCleanup.Report()
    @Published var stage: Stage = .cleaning
    @Published var selected: UUID?
    /// Ошибка правки колонны или сверки (текст из Core).
    @Published var message: String?
    /// Итог сверки с рулеткой: на сколько процентов поправлен масштаб.
    @Published var calibrationNote: String?
    @Published var foundColumns = 0
    /// Окна и проходы, поправленные по откосам, и зеркала, которые RoomPlan принял за проёмы (сетка лидара).
    @Published var openings = ScanOpenings.Report()
    /// Высота потолка по сетке лидара, если она поправила высоту плана (по стенам RoomPlan), м.
    @Published var measuredCeiling: Double?
    /// Сколько деталей нашли скан и ИИ (короба, балки, плинтусы, розетки…).
    @Published var foundDetails = 0
    /// Мелкие детали по кадрам не разобраны (нет сети, сервера, кредитов) — пояснение под списком деталей.
    @Published var detailsNote: String?
    /// План уже сохранён, пока искались детали: найденное и геометрия помещения уходят сюда (в сохранённый план).
    private var late: ((FloorPlan.ID, [PlanFeature], RoomSurvey?) -> Void)?
    /// «Сохранить без правок»: детали этого скана не нужны.
    private var detailsCancelled = false
    /// Сверка с рулеткой: во сколько раз план растянут по горизонтали и вокруг какой точки — 3D‑модель комнаты
    /// (сетка лидара в масштабе скана) растягивается так же.
    private(set) var scale = 1.0
    private(set) var scaleCenter: PlanPoint?
    /// Отметки и решения человека во время скана (координаты скана): свои детали, подтверждённые и исправленные
    /// находки; `removed` — убранные (на их месте поиск после скана ничего не ставит).
    private let own: [PlanFeature]
    private let removed: Set<UUID>

    /// `frames` — кадры камеры для разбора мелких деталей ИИ; `photos` — разбор ожидается (скан с камерой), без кадров
    /// или без ответа — пояснение «мелкие детали не разобраны». `earlier` — что ИИ разобрал во время скана (ждёт пачку,
    /// которая ещё идёт); эти кадры не шлются ещё раз. `own`/`removed` — отметки человека со скана.
    /// `seed` — готовые детали (пример для снимков экрана).
    init(raw: FloorPlan, title: String, floorY: Float = 0, marks: [SIMD2<Float>] = [], frames: [ScanKeyframe] = [], photos: Bool = false,
         own: [PlanFeature] = [], removed: Set<UUID> = [], earlier: (@Sendable () async -> ScanPhotoEarlier)? = nil,
         seed: (@Sendable (FloorPlan) -> [PlanFeature])? = nil, chunks: @escaping () -> [LidarChunk] = { [] }) {
        self.raw = raw
        self.title = title
        self.plan = raw
        self.own = own
        self.removed = removed
        run(floorY: floorY, marks: marks, frames: frames, photos: photos, earlier: earlier, seed: seed, chunks: chunks)
    }

    /// Всё — не на главном потоке: сначала выровненный контур, затем колонны, затем детали: сетка лидара
    /// (ScanFeatureFinder, полная точность), потом ИИ в паре с ней — кадры, не разобранные во время скана (не больше 12
    /// в запросе), вместе с находками лидара на них (`ScanPairing.hints`). Решения ИИ во время скана переходят на находки
    /// по полной сетке по месту. Ошибка ИИ скан не останавливает.
    /// Модель живёт, пока ищутся детали (даже если план уже сохранили), — найденное не теряется.
    private func run(floorY: Float, marks: [SIMD2<Float>], frames: [ScanKeyframe], photos: Bool,
                     earlier: (@Sendable () async -> ScanPhotoEarlier)?,
                     seed: (@Sendable (FloorPlan) -> [PlanFeature])?, chunks: @escaping () -> [LidarChunk]) {
        let raw = raw
        let title = title
        Task.detached(priority: .userInitiated) { [self] in
            let cleaned = PlanCleanup.clean(raw)
            await MainActor.run {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
                    self.plan = cleaned.plan
                    self.report = cleaned.report
                    self.stage = .columns
                }
            }
            let mesh = chunks()
            let surface = ScanFeatureFinder.meshPoints(mesh)
            // Окна и проходы — точно по откосам; зеркало, которое RoomPlan принял за окно или проём, — не проём.
            let opened = ScanOpenings.refine(cleaned.plan, mesh: surface, floorY: floorY)
            let refined = await MainActor.run { () -> ScanPlanBox in
                if !opened.report.isEmpty {
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
                        self.plan = opened.applied(to: self.plan)
                        self.openings = opened.report
                    }
                }
                return ScanPlanBox(plan: self.plan)
            }.plan
            let points = ColumnFinder.surfacePoints(mesh)
            let found = ColumnFinder.find(in: points, plan: refined, floorY: floorY)
            let snapshot = await MainActor.run {
                self.finishColumns(found, marks: marks)
                return ScanPlanBox(plan: self.plan)
            }.plan
            // Разбор ИИ во время скана, если ещё идёт, — пусть заканчивается, пока здесь считается геометрия сетки.
            let room = ScanDetailsRoom(name: title, ceilingHeight: snapshot.ceilingHeight, walls: PlanWalls.numbered(snapshot).count)
            let beforeTask = Task<ScanPhotoEarlier, Never> { await earlier?() ?? ScanPhotoEarlier() }
            // Детали и геометрия помещения (неровности, уклоны, завал стен, углы, высота) — одним разбором сетки.
            let analysis = ScanFeatureFinder.analyze(in: surface, plan: snapshot, floorY: floorY)
            let before = await beforeTask.value
            // ИИ в паре с лидаром: остаток кадров — с находками по полной сетке на них (кадры — в координатах скана).
            let placement = snapshot.placement ?? .identity
            let inScan = analysis.features.map { $0.mapped({ placement.apply($0) }, turn: placement.rotation) }
            let judged = before.judged.map { $0.mapped({ placement.unapply($0) }, turn: -placement.rotation) }
            var photo = ScanPhotoResult(items: before.items, verdicts: ScanPairing.carried(before.verdicts, from: judged, to: analysis.features))
            let rest = frames.filter { !before.done.contains($0.id) }
            let size = ScanDetailsRequest.maxFrames
            for start in stride(from: 0, to: rest.count, by: size) {
                let chunk = Array(rest[start..<min(rest.count, start + size)])
                let hints = ScanPairing.hints(inScan, frames: chunk, floorY: Double(floorY), ceiling: snapshot.ceilingHeight)
                do {
                    let reply = try await ScanDetailsClient.analyze(frames: chunk, room: room, floorY: Double(floorY), hints: hints)
                    let paired = ScanPairing.verdicts(reply, hints: hints)
                    photo.items += paired.unpaired
                    photo.verdicts.merge(paired.verdicts) { _, new in new }
                } catch {
                    // Что-то уже разобрано (во время скана или первым запросом) — показываем его без пояснения.
                    if photo.items.isEmpty && photo.verdicts.isEmpty { photo.failure = error }
                    break
                }
            }
            let lidar = analysis.features + (seed?(snapshot) ?? [])
            let result = photo
            await MainActor.run {
                self.finishDetails(lidar: lidar, survey: analysis.survey, photo: result, frames: frames, photos: photos, floorY: floorY)
            }
        }
    }

    /// Найденные детали — в план: лидар с решениями ИИ (что это за находки), затем находки ИИ без подсказки (повторы
    /// сливает `PlanFeatures.merge`). Рамки с кадров переводятся на план, каким он стал сейчас.
    private func finishDetails(lidar: [PlanFeature], survey: RoomSurvey?, photo: ScanPhotoResult, frames: [ScanKeyframe],
                               photos: Bool, floorY: Float) {
        var fromPhotos: [PlanFeature] = []
        if let error = photo.failure {
            detailsNote = (error as? ClaudeError)?.needsTopUp == true
                ? "Мелкие детали не разобраны: не хватает кредитов. Можно добавить вручную."
                : "Мелкие детали не разобраны — можно добавить вручную."
        } else {
            fromPhotos = ScanDetailsProjection.features(photo.items, frames: frames, plan: plan, floorY: Double(floorY))
            detailsNote = photos && frames.isEmpty ? "Мелкие детали не разобраны — можно добавить вручную." : nil
        }
        let mine = personal(in: plan)
        let paired = ScanPairing.applied(lidar, verdicts: photo.verdicts)
        let found = PlanFeatures.merge(PlanFeatures.merge([], adding: paired), adding: fromPhotos)
            .filter { f in !mine.blocked.contains { Self.overlaps($0, f) } }
        let added = PlanFeatures.merge(mine.keep, adding: found)
        if detailsCancelled { return }
        if let late {
            late(plan.id, added, survey)
            self.late = nil
        }
        if let survey {
            plan.survey = survey
            // Высота потолка — по сетке лидара (точнее стен RoomPlan); стены до потолка — до неё же.
            let measured = plan.withScannedCeiling(survey.height)
            if measured.ceilingHeight != plan.ceilingHeight {
                plan = measured
                measuredCeiling = measured.ceilingHeight
            }
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            plan.features = PlanFeatures.merge(plan.features, adding: added)
            foundDetails = added.count
            stage = .ready
        }
        if !added.isEmpty { Haptics.success() }
    }

    /// Отметки и решения человека со скана → в координаты плана (через `placement`; номера стен — по этому плану).
    /// Отметка у стены (арка, ниша, короб, карниз…) встаёт к стене спиной. `keep` — в список; `blocked` — убранные
    /// и исправленные находки: то, что поиск после скана нашёл на их месте, не добавляется.
    private func personal(in plan: FloorPlan) -> (keep: [PlanFeature], blocked: [PlanFeature]) {
        guard !own.isEmpty else { return ([], []) }
        let placement = plan.placement ?? .identity
        let walls = PlanWalls.numbered(plan)
        let mapped = own.map { feature -> PlanFeature in
            var f = feature.mapped({ placement.unapply($0) }, turn: -placement.rotation)
            let spec = PlanFeatureShape.spec(f.kind)
            if f.source == .manual, spec.mount == .wall || f.kind == .arch || f.kind == .cornice, let center = f.center,
               let wall = PlanFeatureShape.nearestWall(center, walls: walls, within: 0.8) {
                f = PlanFeatureShape.place(f, on: wall)
            } else if f.wall != nil, let center = f.center {
                // Номер стены предварительного плана — по готовому: по месту и направлению детали.
                f.wall = PlanFeatures.wallNumber(at: center, facing: PlanPoint(x: -sin(f.rotation), y: cos(f.rotation)), walls: walls)
            }
            return f
        }
        let keep = mapped.filter { !removed.contains($0.id) }
        let blocked = mapped.filter { removed.contains($0.id) || $0.source != .manual }
        return (keep, blocked)
    }

    /// Места двух деталей на плане пересекаются (с запасом 5 см). Скаты — только тот же скат: соседние (у конька,
    /// излома мансарды) всегда касаются, и отметка одного не должна убирать другой.
    nonisolated static func overlaps(_ a: PlanFeature, _ b: PlanFeature) -> Bool {
        if a.kind == .slopedCeiling, b.kind == .slopedCeiling { return PlanFeatures.sameSlope(a, b) }
        guard let ra = a.planRect, let rb = b.planRect else { return false }
        return ra.grown(by: 0.05).overlaps(rb.grown(by: 0.05))
    }

    /// «Сохранить без правок»: план без чистки, колонн и найденного, но с отметками человека со скана.
    var asIs: FloorPlan {
        var saved = raw
        let mine = personal(in: raw).keep
        if !mine.isEmpty { saved.features = PlanFeatures.merge(saved.features, adding: mine) }
        return saved
    }

    /// Детали ещё ищутся (их можно дописать в уже сохранённый план).
    var findingDetails: Bool { (stage == .columns || stage == .details) && !detailsCancelled }

    /// План сохраняют, пока ищутся детали: найденное — в сохранённый план, когда будет готово.
    func finishLater(_ deliver: @escaping (FloorPlan.ID, [PlanFeature], RoomSurvey?) -> Void) {
        guard findingDetails else { return }
        late = deliver
    }

    /// «Сохранить без правок» — без чистки, колонн и деталей (и без сверки с рулеткой: план — как снят).
    func cancelDetails() {
        detailsCancelled = true
        late = nil
        scale = 1
        scaleCenter = nil
    }

    /// Правка списка деталей на проверке скана.
    func setFeatures(_ features: [PlanFeature]) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { plan.features = features }
    }

    private func finishColumns(_ found: [PlanColumn], marks: [SIMD2<Float>]) {
        var edited = plan
        var added = 0
        for column in found {
            if let next = try? PlanEditor.addColumn(edited, column) { edited = next; added += 1 }
        }
        // Отметки со скана, которых сетка не подтвердила, — колонны 40 × 40 с «?»: размер стоит сверить.
        for mark in marks {
            let scanPoint = PlanPoint(x: Double(mark.x), y: Double(mark.y))
            let point = edited.placement?.unapply(scanPoint) ?? scanPoint
            let near = edited.columns.contains { ($0.center - point).dot($0.center - point) < 0.7 * 0.7 }
            guard !near else { continue }
            let column = PlanColumn(center: point, width: 0.4, depth: 0.4, source: .manual, needsCheck: true)
            if let next = try? PlanEditor.addColumn(edited, column) { edited = next; added += 1 }
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            plan = edited
            foundColumns = added
            stage = .details
        }
        if added > 0 { Haptics.success() }
    }

    var columnsInPlan: [PlanColumn] { plan.columns }
    var needsCheckCount: Int { plan.columns.filter(\.needsCheck).count }

    func select(_ id: UUID?) {
        Haptics.selection()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selected = selected == id ? nil : id }
    }

    func confirm(_ id: UUID) {
        guard var column = plan.columns.first(where: { $0.id == id }) else { return }
        column.needsCheck = false
        update(column)
        Haptics.success()
    }

    func resize(_ id: UUID, width: Double? = nil, depth: Double? = nil) {
        guard var column = plan.columns.first(where: { $0.id == id }) else { return }
        if let width { column.width = width }
        if let depth { column.depth = column.shape == .round ? column.width : depth }
        column.needsCheck = false
        update(column)
    }

    private func update(_ column: PlanColumn) {
        do {
            let next = try PlanEditor.updateColumn(plan, column)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { plan = next }
            message = nil
        } catch {
            message = error.localizedDescription
            Haptics.warning()
        }
    }

    func delete(_ id: UUID) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            plan = PlanEditor.removeColumn(plan, id: id)
            if selected == id { selected = nil }
        }
        Haptics.tap()
    }

    /// «+ Колонна» — 40 × 40 в середине комнаты; «+ Пилон» — 40 × 20 у ближайшей стены.
    func add(pilaster: Bool) {
        let b = plan.bounds
        let shift = Double(plan.columns.count % 4) * 0.35
        var column = PlanColumn(center: PlanPoint(x: (b.minX + b.maxX) / 2 + shift, y: (b.minY + b.maxY) / 2 + shift),
                                width: 0.4, depth: pilaster ? 0.2 : 0.4, attached: pilaster, source: .manual)
        if pilaster { column = PlanEditor.snapToWall(column, in: plan) }
        do {
            let next = try PlanEditor.addColumn(plan, column)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                plan = next
                selected = next.columns.last?.id
            }
            message = nil
            Haptics.success()
        } catch {
            message = error.localizedDescription
            Haptics.warning()
        }
    }

    var walls: [WallSide] { PlanWalls.numbered(plan) }

    /// Сверка с рулеткой: стена `number` на самом деле `measured` м. Больше 5 % — текст предупреждения из Core.
    func calibrate(wall number: Int, measured: Double) {
        do {
            let result = try PlanEditor.calibrated(plan, wall: number, measured: measured)
            // Для 3D‑модели комнаты: план растянут вокруг середины своих границ (она при этом остаётся на месте).
            if scaleCenter == nil {
                let b = plan.bounds
                scaleCenter = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
            }
            scale *= result.factor
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { plan = result.plan }
            let percent = (result.factor - 1) * 100
            calibrationNote = abs(percent) < 0.05
                ? "Скан совпал с рулеткой — план и так точный.".tr
                : String(format: "Масштаб плана поправлен на %@ %%".tr, String(format: "%+.1f", percent))
            message = nil
            Haptics.success()
        } catch {
            calibrationNote = nil
            message = error.localizedDescription
            Haptics.warning()
        }
    }

    static func columnName(_ column: PlanColumn) -> String {
        let size = column.shape == .round
            ? String(format: "⌀ %lld см".tr, Int((column.width * 100).rounded()))
            : String(format: "%lld × %lld см".tr, Int((column.width * 100).rounded()), Int((column.depth * 100).rounded()))
        return (column.attached ? "Пилон".tr : "Колонна".tr) + " " + size
    }
}

/// Экран «Проверка скана» (макет out-v2-review): контур скана пунктиром и выровненный план, колонны с «?», инструменты
/// «+ Колонна / + Пилон (у стены)», «Сверить с рулеткой». «Сохранить план» или «Сохранить без правок» (с вопросом).
struct ScanReviewView: View {
    @ObservedObject var model: ScanReviewModel
    let onSave: (FloorPlan) -> Void
    var onRescan: (() -> Void)? = nil
    /// Крестик справа в шапке: закрыть скан (вопрос задаёт хозяин экрана).
    var onClose: (() -> Void)? = nil
    /// Что ещё сказать в вопросе «Переснять комнату?» (например, что ИИ‑разбор оплачивается заново). Уже переведено.
    var rescanNote: String? = nil
    /// Что будет после сохранения — строка над кнопками. Уже переведено.
    var footnote: String? = nil
    @State private var showTape = false
    @State private var tapeWall = 1
    @State private var tapeText = ""
    @State private var confirmRescan = false
    @State private var confirmAsIs = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                planCard.appearStagger(index: 1)
                fixesRow.appearStagger(index: 2)
                columnsCard.appearStagger(index: 3)
                detailsCard.appearStagger(index: 4)
                tapeCard.appearStagger(index: 5)
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.danger)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
            .readableWidth(680)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .screenBackground()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.message)
        // «Переснять» выбрасывает этот скан — сначала спросить.
        .confirmationDialog("Переснять комнату? Этот скан не сохранится.", isPresented: $confirmRescan, titleVisibility: .visible) {
            Button("Переснять", role: .destructive) { onRescan?() }
            Button("Остаться", role: .cancel) {}
        } message: {
            if let rescanNote { Text(rescanNote) }
        }
        .confirmationDialog("Сохранить без правок? Выравнивание, колонны и найденные детали пропадут.",
                            isPresented: $confirmAsIs, titleVisibility: .visible) {
            Button("Сохранить без правок") {
                model.cancelDetails()
                onSave(model.asIs)
            }
            Button("Отмена", role: .cancel) {}
        }
    }

    // MARK: Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                // «Переснять» — не «назад»: круговая стрелка и вопрос перед тем, как выбросить скан.
                if onRescan != nil {
                    Button { Haptics.tap(); confirmRescan = true } label: {
                        Label("Переснять", systemImage: "arrow.counterclockwise").font(.headline).foregroundStyle(Theme.accent)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.pressScale)
                }
                Spacer()
                KickerLabel(model.title, icon: "viewfinder")
                if let onClose {
                    CircleGlassButton("xmark", label: "Закрыть") { onClose() }
                }
            }
            Text("Проверка скана").screenTitleStyle()
            Text(summary).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
    }

    private var summary: String {
        switch model.stage {
        case .cleaning: return "Выпрямляем углы и стыкуем стены…".tr
        case .columns: return "Углы выровнены. Ищем колонны и выступы у стен…".tr
        case .details, .ready:
            let openings = model.openings
            let base = !model.report.isEmpty ? "Выпрямили углы и состыковали стены.".tr : openings.isEmpty ? "Скан ровный — править нечего.".tr : ""
            var parts = base.isEmpty ? [] : [base]
            // Окна и проходы по откосам, зеркала — не проёмы (сетка лидара).
            if openings.resized > 0 {
                parts.append(String(format: "Окна и проходы по откосам: %lld (поправка до %lld см).".tr,
                                    openings.resized, max(2, Int((openings.largest * 100).rounded()))))
            }
            if openings.mirrors > 0 { parts.append(String(format: "Зеркала — не проёмы: убрано %lld.".tr, openings.mirrors)) }
            if openings.swings > 0 {
                parts.append(String(format: "Двери по открытому полотну — петли и сторона открывания: %lld.".tr, openings.swings))
            }
            if let height = model.measuredCeiling { parts.append(String(format: "Высота потолка по скану: %@.".tr, Units.length(height))) }
            let count = model.columnsInPlan.count
            parts.append(count == 0 ? "Колонн не нашли — добавьте их, если они есть.".tr
                                    : String(format: "Колонн и пилонов: %lld — проверьте, всё ли верно.".tr, count))
            var text = parts.joined(separator: " ")
            if model.stage == .details {
                text += " " + "Ищем короба, балки, ступени и мелкие детали…".tr
            } else if !model.plan.features.isEmpty {
                text += " " + String(format: "Деталей помещения: %lld.".tr, model.plan.features.count)
            }
            return text
        }
    }

    // MARK: План

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScanReviewPlan(plan: model.plan, rawOutline: model.report.rawOutline, selected: model.selected,
                           highlightWall: showTape ? tapeWall : nil) { id in model.select(id) }
                .frame(height: 320)
                // Стены рисуются и выпрямляются, на углах — галочки, колонны «выпрыгивают» (≤ 0,9 с).
                .overlay { WowScanReveal(plan: model.plan, rawOutline: model.report.rawOutline, ready: model.stage != .cleaning) }
                .overlay(alignment: .topTrailing) {
                    if model.stage != .ready {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(Theme.accent)
                            Text(model.stage == .cleaning ? "Выравниваем…" : (model.stage == .columns ? "Ищем колонны…" : "Ищем детали…"))
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .glassSurface(in: MaketPlate())
                        .transition(.scale.combined(with: .opacity))
                    }
                }
            HStack(spacing: 16) {
                legend(dashed: true, title: "как снял iPhone")
                legend(dashed: false, title: "после выравнивания")
                Spacer(minLength: 0)
                Text(String(format: "%@ · без колонн %@".tr, Units.area(model.plan.area), Units.area(model.plan.netFloorArea)))
                    .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(16)
        .softCard(radius: 30, raised: true)
    }

    private func legend(dashed: Bool, title: String) -> some View {
        HStack(spacing: 6) {
            Path { p in p.move(to: CGPoint(x: 0, y: 2)); p.addLine(to: CGPoint(x: 18, y: 2)) }
                .stroke(dashed ? ScanReviewPlan.rawColor : Theme.ink, style: StrokeStyle(lineWidth: dashed ? 2 : 4, dash: dashed ? [4, 3] : []))
                .frame(width: 18, height: 4)
            Text(title.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }

    private var fixesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                fix(String(format: "Углы выпрямлены: %lld".tr, model.report.squaredCorners))
                fix(String(format: "Стены состыкованы: %lld".tr, model.report.joinedCorners))
                fix(String(format: "Мелкие неровности убраны: %lld".tr, model.report.removedJitter))
                if model.report.columnsFromWalls > 0 { fix(String(format: "Колонны из стен: %lld".tr, model.report.columnsFromWalls)) }
            }
            .padding(.vertical, 4)
        }
        .opacity(model.stage == .cleaning ? 0.4 : 1)
    }

    private func fix(_ title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .frame(width: 24, height: 24).background(Theme.accentGradient, in: MaketPlate())
            Text(title).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
        }
        .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
        .softCard(radius: 20)
    }

    // MARK: Колонны

    private var columnsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Колонны и пилоны").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Колонна стоит отдельно, пилон — выступ у стены.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if model.needsCheckCount > 0 {
                    StatusTag(String(format: "Сверить: %lld".tr, model.needsCheckCount), kind: .warning, icon: "questionmark")
                }
            }
            .padding(16)
            ForEach(Array(model.columnsInPlan.enumerated()), id: \.element.id) { index, column in
                Divider().overlay(Theme.hairline).padding(.leading, 82)
                columnRow(column).appearStagger(index: index)
            }
            if model.stage == .cleaning || model.stage == .columns {
                Divider().overlay(Theme.hairline)
                HStack(spacing: 14) {
                    SkeletonBlock(height: 44, width: 44, radius: 14)
                    VStack(alignment: .leading, spacing: 6) { SkeletonBlock(height: 14, width: 160); SkeletonBlock(height: 10, width: 110) }
                }
                .padding(16)
            }
            Divider().overlay(Theme.hairline)
            HStack(spacing: 10) {
                GlassChip("Колонна", icon: "plus") { model.add(pilaster: false) }
                GlassChip("Пилон (у стены)", icon: "plus") { model.add(pilaster: true) }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .softCard(radius: 26)
    }

    // MARK: Детали помещения

    /// «Перечисли»: все выступы, короба, балки, арки, ступени, плинтусы, рейки, розетки… — по группам, с размерами
    /// и откуда взялись (лидар / по фото / вручную); правка, «Верно», удалить, «Добавить деталь».
    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Детали помещения").font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                let check = model.plan.features.filter { $0.needsCheck && !$0.confirmed }.count
                if check > 0 {
                    StatusTag(String(format: "Проверить: %lld".tr, check), kind: .warning, icon: "questionmark")
                } else if model.stage == .details {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                }
            }
            .padding(16)
            PlanFeaturesList(plan: model.plan,
                             features: Binding(get: { model.plan.features }, set: { model.setFeatures($0) }),
                             loading: model.stage == .details || model.stage == .columns || model.stage == .cleaning,
                             note: model.detailsNote)
        }
        .softCard(radius: 26)
    }

    private func columnRow(_ column: PlanColumn) -> some View {
        let isSelected = model.selected == column.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Button { model.select(column.id) } label: {
                    HStack(spacing: 14) {
                        GradientIconTile(column.attached ? "rectangle.leadinghalf.filled" : "rectangle.portrait.fill",
                                         palette: column.needsCheck ? .amber : .slate, size: 46, selected: isSelected)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ScanReviewModel.columnName(column)).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                                .contentTransition(.numericText())
                            Text(columnSubtitle(column)).font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            // Строка раскрывается: без подсказки правку размера и удаление не найти.
                            if !isSelected {
                                Text("Коснитесь, чтобы поправить размер или удалить").font(.footnote).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                            .rotationEffect(.degrees(isSelected ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Поправить размер или удалить"))
                if column.needsCheck {
                    Button { model.confirm(column.id) } label: {
                        Text("Верно").font(.footnote.weight(.bold)).foregroundStyle(Color(red: 0.6, green: 0.38, blue: 0))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color(red: 1, green: 0.93, blue: 0.78), in: MaketPlate())
                    }
                    .buttonStyle(.pressScale)
                } else {
                    Image(systemName: "checkmark").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accent)
                        .frame(width: 34, height: 34).background(Theme.accentTint, in: MaketPlate())
                        .transition(.scale.combined(with: .opacity))
                }
            }
            if isSelected { columnEditor(column).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(isSelected ? Theme.accentTint.opacity(0.5) : Color.clear)
    }

    private func columnSubtitle(_ column: PlanColumn) -> String {
        let source = column.source == .scan ? "нашёл скан".tr : "добавлено вручную".tr
        return column.needsCheck ? source + " · " + "сверьте размер рулеткой".tr : source
    }

    private func columnEditor(_ column: PlanColumn) -> some View {
        VStack(spacing: 10) {
            sizeStepper(column.attached ? "Вдоль стены" : "Ширина", value: column.width) { model.resize(column.id, width: $0) }
            if column.shape != .round {
                sizeStepper(column.attached ? "От стены" : "Глубина", value: column.depth) { model.resize(column.id, depth: $0) }
            }
            Button(role: .destructive) { model.delete(column.id) } label: {
                Label("Удалить", systemImage: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.pressScale)
        }
        .padding(.leading, 60)
    }

    private func sizeStepper(_ title: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        let cm = Int((value * 100).rounded())
        return HStack {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink)
            Spacer()
            Text(String(format: "%lld см".tr, cm)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: Double(cm)))
            Stepper("", value: Binding(get: { cm }, set: { set(Double($0) / 100) }), in: 5...200, step: 5).labelsHidden()
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .fieldSurface(14)
    }

    // MARK: Рулетка

    private var tapeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.selection()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showTape.toggle() }
                if let first = model.walls.first, !model.walls.contains(where: { $0.number == tapeWall }) { tapeWall = first.number }
            } label: {
                HStack(spacing: 14) {
                    GradientIconTile("ruler", palette: .blue, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Сверить с рулеткой").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                        Text(model.calibrationNote ?? "Измерьте одну стену — план подгонится по ней".tr)
                            .font(.footnote).foregroundStyle(model.calibrationNote == nil ? Theme.muted : Theme.success)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(showTape ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showTape { tapeForm.transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .padding(16)
        .softCard(radius: 26)
    }

    private var measured: Double? {
        Double(tapeText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    private var tapeForm: some View {
        let walls = model.walls
        let side = walls.first { $0.number == tapeWall }
        return VStack(alignment: .leading, spacing: 10) {
            Menu {
                ForEach(walls, id: \.number) { wall in
                    Button(String(format: "Стена %lld · %@".tr, wall.number, Units.length(wall.length))) { tapeWall = wall.number }
                }
            } label: {
                HStack {
                    Text(side.map { String(format: "Стена %lld · %@".tr, $0.number, Units.length($0.length)) } ?? "Выберите стену".tr)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .padding(14).fieldSurface(14)
            }
            TextField("По рулетке, м — например, 4,82", text: $tapeText)
                .keyboardType(.decimalPad)
                .font(.body.monospacedDigit())
                .padding(14).fieldSurface(14, focused: !tapeText.isEmpty)
            if let side, let measured, measured > 0 {
                let percent = (measured / max(0.01, side.length) - 1) * 100
                Label(String(format: "Разница со сканом: %@ %%".tr, String(format: "%+.1f", percent)),
                      systemImage: abs(percent) <= 5 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(abs(percent) <= 5 ? Theme.success : Theme.danger)
                    .contentTransition(.numericText(value: percent))
            }
            Button {
                guard let measured else { return }
                model.calibrate(wall: tapeWall, measured: measured)
            } label: {
                SecondaryActionLabel(title: "Подогнать план", icon: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(PremiumPressStyle())
            // Пока ищутся детали, масштаб не трогаем: их места считаются по нынешнему плану.
            .disabled(measured == nil || side == nil || model.stage != .ready)
            .opacity(measured == nil || side == nil || model.stage != .ready ? 0.5 : 1)
            // Почему «Подогнать план» не нажимается.
            if model.stage != .ready {
                MaketDisabledReason("Ищем детали — подгонка включится через несколько секунд.")
            } else if measured == nil || side == nil {
                MaketDisabledReason("Введите длину этой стены по рулетке, в метрах.")
            }
        }
    }

    // MARK: Низ

    private var bottomBar: some View {
        VStack(spacing: 6) {
            // Что будет после сохранения — до нажатия.
            if let footnote {
                Text(footnote).font(.footnote).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
            }
            if model.stage == .columns {
                // Колонны и точные проёмы меняют сам план: сохранить раньше — потерять их.
                MaketDisabledReason("Сверяем колонны и проёмы — сохранить можно через несколько секунд.")
            } else if model.findingDetails {
                Text("Детали ещё ищутся — можно сохранять, они допишутся в план сами.").font(.footnote).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
            }
            PrimaryButton(title: "Сохранить план", icon: "checkmark.circle") { onSave(model.plan) }
                .disabled(model.stage == .cleaning || model.stage == .columns)
            // Второй способ — сырой скан: что пропадёт, написано под названием, и ещё раз — в вопросе.
            Button { Haptics.tap(); confirmAsIs = true } label: {
                VStack(spacing: 2) {
                    Text("Сохранить без правок").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text("Как снял iPhone: углы не выровнены, колонны и найденные детали не сохранятся.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressScale)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 6)
        .readableWidth(680)
        .background {
            LinearGradient(colors: [Theme.meshBase.opacity(0), Theme.meshBase.opacity(0.94), Theme.meshBase], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}

/// Рисунок плана для проверки: пол «паркетом», выровненные стены, пунктир скана, проёмы, колонны с «?», номера стен.
struct ScanReviewPlan: View {
    let plan: FloorPlan
    let rawOutline: [PlanPoint]
    var selected: UUID? = nil
    var highlightWall: Int? = nil
    var onTap: (UUID) -> Void = { _ in }

    static let rawColor = Color(red: 0.95, green: 0.55, blue: 0.16)
    private static let floor = Color(red: 0.925, green: 0.835, blue: 0.69)
    private static let plank = Color(red: 0.85, green: 0.74, blue: 0.58)

    /// Вписывание плана в рисунок (метры → точки), общее для Canvas и кнопок колонн.
    struct Fit {
        let k: Double
        let minX: Double
        let minY: Double
        let dx: Double
        let dy: Double
        init(points: [PlanPoint], size: CGSize, pad: Double = 34) {
            let xs = points.map(\.x), ys = points.map(\.y)
            let minX = xs.min() ?? 0, maxX = xs.max() ?? 1, minY = ys.min() ?? 0, maxY = ys.max() ?? 1
            let w = max(0.5, maxX - minX), h = max(0.5, maxY - minY)
            let k = min((Double(size.width) - pad * 2) / w, (Double(size.height) - pad * 2) / h)
            self.k = max(1, k)
            self.minX = minX
            self.minY = minY
            dx = (Double(size.width) - w * self.k) / 2
            dy = (Double(size.height) - h * self.k) / 2
        }
        func callAsFunction(_ p: PlanPoint) -> CGPoint { CGPoint(x: dx + (p.x - minX) * k, y: dy + (p.y - minY) * k) }
        func path(_ points: [PlanPoint], closed: Bool = true) -> Path {
            var path = Path()
            guard let first = points.first else { return path }
            path.move(to: self(first))
            for p in points.dropFirst() { path.addLine(to: self(p)) }
            if closed { path.closeSubpath() }
            return path
        }
    }

    var body: some View {
        GeometryReader { geo in
            let outline = plan.outline
            let fit = Fit(points: outline + rawOutline + plan.columns.flatMap(\.footprint), size: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(&context, fit: fit, outline: outline) }
                ForEach(plan.columns) { column in
                    let c = fit(column.center)
                    Button { onTap(column.id) } label: {
                        ZStack {
                            Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                            if column.needsCheck {
                                Text("?").font(.footnote.weight(.heavy)).foregroundStyle(Theme.Day.ink)
                                    .frame(width: 22, height: 22)
                                    .background(Color(red: 1, green: 0.78, blue: 0.2), in: Circle())
                                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                                    .offset(x: 16, y: -16)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .position(c)
                    .accessibilityLabel(Text(ScanReviewModel.columnName(column)))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func draw(_ context: inout GraphicsContext, fit: Fit, outline: [PlanPoint]) {
        guard outline.count >= 3 else { return }
        let floorPath = fit.path(outline)
        context.fill(floorPath, with: .color(Self.floor))
        var planks = context
        planks.clip(to: floorPath)
        let rect = floorPath.boundingRect
        var lines = Path()
        var y = rect.minY + 11
        while y < rect.maxY { lines.move(to: CGPoint(x: rect.minX, y: y)); lines.addLine(to: CGPoint(x: rect.maxX, y: y)); y += 11 }
        planks.stroke(lines, with: .color(Self.plank.opacity(0.6)), lineWidth: 0.7)
        // Пунктир скана до чистки.
        if rawOutline.count >= 3 {
            context.stroke(fit.path(rawOutline), with: .color(Self.rawColor), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: [6, 4]))
        }
        // Выровненные стены.
        context.stroke(floorPath, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 7, lineJoin: .miter))
        // Окна и двери поверх стен.
        for segment in plan.segments where segment.kind != .wall {
            var path = Path(); path.move(to: fit(segment.start)); path.addLine(to: fit(segment.end))
            switch segment.kind {
            case .window:
                context.stroke(path, with: .color(.white), lineWidth: 7)
                context.stroke(path, with: .color(Theme.sky.opacity(0.75)), lineWidth: 3)
            case .door, .opening:
                context.stroke(path, with: .color(Self.floor), lineWidth: 8)
                context.stroke(path, with: .color(Theme.muted), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            case .wall: break
            }
        }
        // Колонны и пилоны.
        for column in plan.columns {
            let path = fit.path(column.footprint)
            context.fill(path, with: .color(Theme.ink))
            if column.id == selected {
                context.stroke(path, with: .color(Theme.fill), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
                context.stroke(path, with: .color(.white), lineWidth: 1.5)
            }
            let label = String(format: "%lld×%lld", Int((column.width * 100).rounded()), Int((column.depth * 100).rounded()))
            context.draw(Text(label).font(.system(size: 10, weight: .bold)).foregroundColor(Theme.ink),
                         at: CGPoint(x: fit(column.center).x, y: path.boundingRect.maxY + 9))
        }
        // Детали помещения: короба, балки, ступени, трубы, точки света… — в настоящем размере.
        if !plan.features.isEmpty {
            PlanFeatureMarks.draw(context, features: plan.features, walls: PlanWalls.numbered(plan), scale: fit.k, color: Theme.ink) { fit($0) }
        }
        // Номера и длины стен.
        for wall in PlanWalls.numbered(plan) {
            let mid = fit(wall.point(wall.length / 2, offset: 0.28))
            let on = wall.number == highlightWall
            if on {
                var path = Path(); path.move(to: fit(wall.start)); path.addLine(to: fit(wall.end))
                context.stroke(path, with: .color(Theme.fill), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            }
            let r: CGFloat = 9
            context.fill(Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2)), with: .color(on ? Theme.fill : .white))
            context.draw(Text("\(wall.number)").font(.system(size: 10, weight: .heavy)).foregroundColor(on ? Theme.onAccent : Theme.Day.ink), at: mid)
        }
        let b = plan.bounds
        context.draw(Text(Units.length(b.maxX - b.minX)).font(.system(size: 12, weight: .bold)).foregroundColor(Theme.ink),
                     at: CGPoint(x: (fit(PlanPoint(x: b.minX, y: b.maxY)).x + fit(PlanPoint(x: b.maxX, y: b.maxY)).x) / 2,
                                 y: fit(PlanPoint(x: b.minX, y: b.maxY)).y + 18))
    }
}

extension ScanReviewModel {
    /// Пример для снимков экрана: гостиная 6,2 × 5,2 м со слегка кривым сканом, два окна, дверь, колонна и пилон с «?».
    static func sample() -> ScanReviewModel {
        let corners = [PlanPoint(x: 0, y: 0.02), PlanPoint(x: 6.21, y: -0.03), PlanPoint(x: 6.18, y: 5.2), PlanPoint(x: 0.03, y: 5.22)]
        var segments: [PlanSegment] = corners.indices.map { i in
            PlanSegment(kind: .wall, start: corners[i], end: corners[(i + 1) % corners.count], height: 2.7)
        }
        segments.append(PlanSegment(kind: .window, start: PlanPoint(x: 1.2, y: 0.01), end: PlanPoint(x: 2.6, y: -0.01), height: 1.5))
        segments.append(PlanSegment(kind: .window, start: PlanPoint(x: 3.6, y: -0.01), end: PlanPoint(x: 5.0, y: -0.02), height: 1.5))
        segments.append(PlanSegment(kind: .door, start: PlanPoint(x: 6.19, y: 3.6), end: PlanPoint(x: 6.18, y: 4.5), height: 2.1))
        var plan = FloorPlan(name: "Гостиная", source: .lidar, segments: segments, objects: [], floorPolygon: corners, ceilingHeight: 2.7, modelFilename: nil)
        plan.columns = [
            PlanColumn(center: PlanPoint(x: 3.9, y: 2.6), width: 0.4, depth: 0.4, source: .scan),
            PlanColumn(center: PlanPoint(x: 0.1, y: 3.9), width: 0.3, depth: 0.15, rotation: .pi / 2, attached: true, source: .scan, needsCheck: true)
        ]
        return ScanReviewModel(raw: FloorPlanBuilder.normalize(plan), title: "Гостиная", seed: { sampleFeatures($0) })
    }

    /// Детали примера: короб под стояк в углу, балка над колонной, подоконник и радиатор, розетки, точки света, плинтус.
    nonisolated private static func sampleFeatures(_ plan: FloorPlan) -> [PlanFeature] {
        let walls = PlanWalls.numbered(plan)
        let b = plan.bounds
        func at(_ u: Double, _ v: Double) -> PlanPoint { PlanPoint(x: b.minX + (b.maxX - b.minX) * u, y: b.minY + (b.maxY - b.minY) * v) }
        func onWall(_ f: PlanFeature, near point: PlanPoint) -> PlanFeature? {
            guard let wall = PlanFeatureShape.nearestWall(point, walls: walls, within: 1) else { return nil }
            return PlanFeatureShape.place(f, on: wall, along: wall.project(point).along)
        }
        let ceiling = plan.ceilingHeight
        var out: [PlanFeature] = []
        if let box = onWall(PlanFeature(kind: .box, width: 0.35, depth: 0.28, height: ceiling, bottom: 0, source: .lidar, confidence: 0.93),
                            near: at(0, 0.06)) { out.append(box) }
        let beamCenter = PlanPoint(x: plan.columns.first?.center.x ?? at(0.63, 0.5).x, y: at(0.5, 0.5).y)
        out.append(PlanFeature(kind: .beam, center: beamCenter, rotation: .pi / 2, width: b.maxY - b.minY, depth: 0.3, height: 0.25,
                               length: b.maxY - b.minY, bottom: ceiling - 0.25, source: .lidar, confidence: 0.88))
        if let sill = onWall(PlanFeature(kind: .windowSill, width: 1.6, depth: 0.25, height: 0.04, bottom: 0.86, source: .photo, confidence: 0.9),
                             near: at(0.31, 0)) { out.append(sill) }
        if let radiator = onWall(PlanFeature(kind: .radiator, width: 1.0, depth: 0.1, height: 0.5, bottom: 0.15, source: .photo, confidence: 0.86),
                                 near: at(0.69, 0)) { out.append(radiator) }
        if let sockets = onWall(PlanFeature(kind: .socket, width: 0.08, depth: 0.012, height: 0.08, bottom: 0.3, count: 2, source: .photo,
                                            confidence: 0.7, needsCheck: true), near: at(0.5, 1)) { out.append(sockets) }
        out.append(PlanFeature(kind: .spotlight, center: at(0.3, 0.5), width: 0.08, depth: 0.08, height: 0.01, bottom: ceiling - 0.01,
                               count: 6, source: .photo, confidence: 0.9))
        out.append(PlanFeature(kind: .skirting, depth: 0.015, height: 0.08, length: plan.perimeter, bottom: 0, source: .photo, confidence: 0.9))
        return out
    }
}

/// Проверка скана на примере — для снимков экрана и показа без лидара: шапка и низ — как в настоящем скане одной комнаты.
struct ScanReviewDemoView: View {
    @StateObject private var model = ScanReviewModel.sample()
    var body: some View {
        ScanReviewView(model: model, onSave: { _ in }, onRescan: {}, onClose: {},
                       footnote: "После сохранения откроется комната: план, дизайн, смета.".tr)
    }
}

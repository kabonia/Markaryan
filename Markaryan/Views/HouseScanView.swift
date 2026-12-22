import SwiftUI
import ARKit
import RealityKit
import AVFoundation

/// «Дом снаружи» → «Скан дома»: обход с подсказками и кольцом покрытия, запись кадров, глубины и поз ARKit,
/// упаковка и загрузка на сервер. Обработка в макет — на GPU (этап 1b), сюда придёт статус.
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
    /// Начать съёмку сразу: «Начать обход» нажали после прошлого, уже сохранённого обхода.
    let beginsAtOnce: Bool
    let newWalk: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = HouseScanRecorder()
    @StateObject private var voice = HouseScanVoice()
    @State private var phase: Phase = .intro
    @State private var didBegin = false
    @State private var controlText = ""
    @State private var uploadShare = 0.0
    @State private var uploadText = ""
    @State private var resultText: String?
    @State private var error: String?
    @State private var pending: [HouseScanStore.Pending] = []
    @State private var confirmCancel = false
    @State private var showParcel = false
    @State private var showScans = false
    @State private var showIntro = false
    @State private var blockedText = ""
    /// Доступ к камере запрещён — вместо чёрного экрана объясняем и даём «Открыть Настройки».
    @State private var cameraDenied = false
    /// Память iPhone почти заполнена во время обхода — запись на паузе.
    @State private var lowSpace = false
    /// Скан сохраняется (меш, manifest) — повторное «Отправить» не запускает второе сохранение.
    @State private var saving = false
    @ObservedObject private var billing = BillingCenter.shared
    /// Кредитов на обработку не хватает — показываем цену, баланс и «Пополнить».
    @State private var showShort = false
    @State private var topUp = false

    enum Phase { case intro, scanning, control, uploading, sent }

    /// «Готово» без предупреждения — от 60 % покрытия.
    private var enoughCoverage: Bool { recorder.coverage.total >= 0.6 }

    /// Обход идёт или ещё не сохранён: ссылка и голос подождут, крестик спросит.
    private var busy: Bool { (phase == .scanning || phase == .control) && recorder.frameCount > 0 }

    var body: some View {
        content
            .holdsScreen(busy || phase == .uploading)
            .onAppear {
                pending = HouseScanStore.pending()
                if beginsAtOnce, !didBegin { didBegin = true; startRecording() }
                // Брошенные обходы (не дошли до сохранения) старше 7 дней — удаляем в фоне: это сотни МБ.
                let keep = recorder.folder
                DispatchQueue.global(qos: .utility).async { HouseScanStore.cleanupOrphans(olderThan: 7, keeping: keep) }
            }
            .onChange(of: phase) { _, value in phaseChanged(value) }
            .onDisappear { closed() }
            .confirmationDialog("Прервать скан? Снятые кадры удалятся.", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Прервать", role: .destructive) { abandon() }
                if phase == .control {
                    Button("Вернуться", role: .cancel) {}
                } else {
                    Button("Продолжить снимать", role: .cancel) {}
                }
            }
    }

    private var showsCamera: Bool { phase == .scanning || phase == .control }

    private var content: some View {
        ZStack {
            if showsCamera {
                Color.black.ignoresSafeArea()
                HouseARContainer(recorder: recorder).ignoresSafeArea().hidesAssistantOrb()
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
        // На уровне всего экрана: «Мои сканы» открываются и со вступления, и после отправки.
        .sheet(isPresented: $showScans) { HouseScansView() }
        .sheet(isPresented: $showIntro) { FeatureIntroSheet(intro: .houseScan) }
        .task { await autoIntro() }
        .task { await billing.refresh() }
        .sheet(isPresented: $topUp) { NavigationStack { BillingView() } }
    }

    /// Инструкция с анимацией — один раз, при первом входе (как у остальных функций); потом — кнопкой «?».
    @MainActor private func autoIntro() async {
        let intro = FeatureIntro.houseScan
        guard intro.mayAutoShow else { return }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled, intro.mayAutoShow else { return }
        FeatureIntro.seenThisLaunch.insert(intro.rawValue)
        showIntro = true
    }

    @ViewBuilder private var phaseView: some View {
        switch phase {
        case .intro: intro
        case .scanning: scanningOverlay
        case .control: controlStep
        case .uploading: uploading
        case .sent: sent
        }
    }

    private func phaseChanged(_ value: Phase) {
        let busy: Bool = value == .scanning || value == .uploading
        UIApplication.shared.isIdleTimerDisabled = busy
    }

    private func abandon() {
        recorder.discard()
        dismiss()
    }

    private func closed() {
        UIApplication.shared.isIdleTimerDisabled = false
        // Скан, который не дошёл до сохранения (закрыли до отправки), не оставляет файлов.
        let saved: Bool = HouseScanStore.state(of: recorder.folder) != nil
        if !saved { recorder.discard() }
    }

    /// Шапка светлых шагов (вступление, отправка): название капсом и стеклянные кнопки.
    private var header: some View {
        HStack(spacing: 10) {
            KickerLabel(title, icon: "house.fill")
            Spacer()
            if phase == .intro {
                CircleGlassButton("questionmark", label: "Как пользоваться") { showIntro = true }
            }
            CircleGlassButton("xmark", label: "Закрыть") { close() }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 4)
    }

    private func close() {
        // На шаге «Контрольный размер» обход ещё не сохранён: крестик без вопроса стёр бы весь обход.
        if busy { confirmCancel = true } else { dismiss() }
    }

    /// Сбой камеры ARKit: понятный текст, перезапуск камеры или выход (вместо чёрного экрана).
    private func sessionFailure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message.tr, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text("Снятые кадры не потеряны. Перезапустите камеру и продолжайте обход или выйдите.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Перезапустить камеру", icon: "arrow.clockwise") { recorder.restartSession() }
            if AVCaptureDevice.authorizationStatus(for: .video) != .authorized {
                Button { openSettings() } label: { SecondaryActionLabel(title: "Открыть Настройки", icon: "gear") }
                    .buttonStyle(PremiumPressStyle())
            }
            Button { close() } label: { SecondaryActionLabel(title: "Выйти", icon: "xmark") }
                .buttonStyle(PremiumPressStyle())
        }
        .padding(20)
        .glassCard(radius: 28)
        .padding(.horizontal, 16)
        .readableWidth(560)
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    /// «Начать обход»: место в памяти, доступ к камере — и только потом камера.
    private func beginScan(anyway: Bool = false) {
        error = nil
        // Хватит ли кредитов на обработку — до прогулки вокруг дома, а не после.
        if !anyway, creditsShort != nil { showShort = true; return }
        showShort = false
        if let free = HouseScanStore.freeBytes(), free < 500_000_000 {
            error = "Мало места в памяти iPhone. Освободите хотя бы 0,5 ГБ (лучше 1,5 ГБ), иначе обход оборвётся."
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

    @ViewBuilder private var shortCard: some View {
        if showShort, let short = creditsShort {
            VStack(alignment: .leading, spacing: 10) {
                Label(String(format: "Обработка обхода — %@, у вас %lld. Пополните баланс до прогулки вокруг дома.".tr, CreditsText.count(short.need), short.have),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: "Пополнить", icon: "plus.circle") { topUp = true }
                Button { beginScan(anyway: true) } label: { SecondaryActionLabel(title: "Снять сейчас, оплатить потом", icon: "viewfinder") }
                    .buttonStyle(PremiumPressStyle())
                Text("Скан сохранится на iPhone — отправите его, когда пополните баланс.").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).softCard(radius: 20)
        }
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
            if phase == .scanning { UIApplication.shared.isIdleTimerDisabled = true }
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

    private var title: String {
        switch phase {
        case .intro: return "Макет дома снаружи"
        case .scanning: return "Обход дома"
        case .control: return "Контрольный размер"
        case .uploading: return "Отправка"
        case .sent: return "Скан отправлен"
        }
    }

    // MARK: Интро

    private var intro: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Макет дома снаружи").screenTitleStyle().appearStagger(index: 0)
                HeroImageCard(image: Image("DemoPinesHero"), title: "Обойдите дом с iPhone",
                              subtitle: "Точный 3D‑макет: стены, окна и крыша с размерами", tag: "Пример: «Дом в соснах»", height: 250)
                    .appearStagger(index: 1)
                StepsBar(steps: ["Участок", "Обход дома", "Макет"], current: 0, hint: "по желанию впишите участок — затем «Начать обход»")
                    .padding(14).softCard(radius: 22)
                FeatureGuideCard(.houseScan)
                usesCard.appearStagger(index: 2)
                if HouseScanRecorder.canScanHouse { accuracyNote.appearStagger(index: 3) }
                ForEach(HouseScanPrecheck.issues(), id: \.self) { issue in
                    Label(issue.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.accentDeep)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                walkSteps.appearStagger(index: 4)
                parcelCard.appearStagger(index: 5)
                if HouseScanRecorder.canScanHouse {
                    PaidNote(kind: "houseScan")
                    PrimaryButton(title: "Начать обход", icon: "viewfinder") { beginScan() }
                    shortCard
                    if cameraDenied {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Нет доступа к камере — без неё обход не снять. Разрешите камеру для приложения в Настройках iPhone.", systemImage: "camera.fill")
                                .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                            Button { openSettings() } label: { SecondaryActionLabel(title: "Открыть Настройки", icon: "gear") }
                                .buttonStyle(PremiumPressStyle())
                        }
                        .padding(14).softCard(radius: 20)
                    }
                } else if HouseScanRecorder.isSupported {
                    // Без LiDAR макет не собрать (сервер откажет): не даём 10 минут ходить и грузить сотни МБ впустую.
                    InfoNote(text: "Чтобы снять макет дома снаружи, нужен iPhone с LiDAR (модели Pro, начиная с iPhone 12 Pro). На этом iPhone размеры дома можно ввести вручную в «Смете дома».")
                } else {
                    InfoNote(text: "На этом устройстве нет AR‑камеры. Дом снимается на iPhone XS и новее.")
                }
                if !pending.isEmpty { pendingList }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.danger) }
                HouseScansInline()
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
    }

    /// Что получится из одного обхода и зачем это в жизни: по строке на каждую функцию макета.
    private static let uses: [(icon: String, palette: IconPalette, title: String, text: String)] = [
        ("cube.fill", .blue, "3D‑макет дома с размерами", "Длины стен, высоты, окна, двери и площадь крыши — без рулетки и лестницы."),
        ("paintbrush.pointed.fill", .violet, "Примерка отделки", "Поменяйте кровлю, фасад и окна на своём доме и посмотрите результат до покупки."),
        ("list.bullet.clipboard.fill", .orange, "Ведомость материалов и смета", "Сколько кровли, сайдинга и водостока купить и сколько это стоит. Можно разослать подрядчикам и сравнить цены."),
        ("sun.max.fill", .amber, "Солнце, тени и тепло", "Где будет тень на террасе и грядках по часам, что утеплить в первую очередь, окупятся ли солнечные панели."),
        ("pencil.and.ruler.fill", .teal, "Чертежи в PDF", "План, фасады и кровля — отдать строителям, приложить к согласованию или к объявлению о продаже.")
    ]

    private var usesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Что получится и зачем").font(.cardTitle).foregroundStyle(Theme.ink)
            ForEach(Self.uses.indices, id: \.self) { index in
                let use = Self.uses[index]
                HStack(alignment: .top, spacing: 14) {
                    GradientIconTile(use.icon, palette: use.palette, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(use.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(use.text.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    private static let walkTips: [(String, String, IconPalette)] = [
        ("Днём, лучше в пасмурную погоду — без резких теней", "sun.haze.fill", .amber),
        ("Обойдите дом по кругу в 4–8 м от стен", "figure.walk.circle.fill", .blue),
        ("Второй круг — дальше, с поднятой камерой: крыша и фронтоны", "house.fill", .violet),
        ("Третий круг — телефон к земле: рельеф, машины, деревья", "mountain.2.fill", .green),
        ("Идите медленно, 5–10 минут. Кольцо вверху покажет, что осталось", "circle.dashed", .teal)
    ]

    private var walkSteps: some View {
        VStack(spacing: 0) {
            ForEach(Self.walkTips.indices, id: \.self) { index in
                let tip = Self.walkTips[index]
                if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 76) }
                HStack(spacing: 14) {
                    GradientIconTile(tip.1, palette: tip.2, size: 46)
                    Text(tip.0.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 11)
            }
        }
        .softCard(radius: 26)
    }

    /// Участок по выписке ЕГРН — до скана: проверим категорию земли и вид использования.
    private var parcelCard: some View {
        Button { showParcel = true } label: {
            HStack(spacing: 14) {
                GradientIconTile("map.fill", palette: .green, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(parcelTitle).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                    Text("Площадь, категория земли и вид использования — проверим, можно ли строить").font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(16).softCard(radius: 22)
        }
        .buttonStyle(PremiumCardPressStyle())
        .sheet(isPresented: $showParcel) { ParcelView() }
    }

    private var parcelTitle: String {
        guard let parcel = ParcelStore.load(store.activeProjectID) else { return "Участок (по выписке ЕГРН)".tr }
        return "Участок".tr + " " + parcel.cadNumber.tr
    }

    private var accuracyNote: some View {
        let lidar = HouseScanRecorder.hasLiDAR
        return HStack(alignment: .top, spacing: 14) {
            GradientIconTile(lidar ? "scope" : "ruler", palette: lidar ? .blue : .amber, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(lidar ? "iPhone Pro: точность до сантиметров" : "Обычный iPhone: точность ±2–5 %").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                Text(lidar ? "Стены и проёмы меряет iPhone Pro, крышу — по фото и геометрии стен."
                           : "После обхода измерьте рулеткой одну стену — макет подгонится под этот размер.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    private var pendingList: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Неотправленные и в обработке")
            ForEach(pending) { item in
                HStack(spacing: 14) {
                    GradientIconTile(item.state.status == "failed" ? "exclamationmark.triangle.fill" : "icloud.and.arrow.up.fill",
                                     palette: item.state.status == "failed" ? .pink : .slate, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.state.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(statusText(item.state).tr).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    if item.state.status == "local" || item.state.status == "uploading" {
                        Button("Отправить") { Task { await upload(folder: item.folder, frames: item.state.frames) } }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 12).padding(.vertical, 7).background(Theme.accentTint, in: MaketPlate())
                    }
                }
                .padding(14).softCard(radius: 20)
                .contextMenu {
                    Button(role: .destructive) {
                        try? FileManager.default.removeItem(at: item.folder)
                        pending = HouseScanStore.pending()
                    } label: { Label("Удалить скан с iPhone", systemImage: "trash") }
                }
            }
        }
    }

    private func statusText(_ state: HouseScanStore.State) -> String {
        switch state.status {
        case "local": return String(format: "%lld кадров · не отправлен".tr, state.frames)
        case "uploading": return "Загрузка прервалась — продолжим с того же места"
        case "queued": return "Ждёт обработки на GPU"
        case "processing": return "Собираем макет…"
        case "failed": return state.message ?? "Ошибка обработки"
        default: return state.message ?? state.status
        }
    }

    // MARK: Обход

    private var scanningOverlay: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: "Обход дома",
                          subtitle: String(format: "%lld кадров · %@".tr, recorder.frameCount, HouseScanUploader.mb(recorder.bytesWritten)),
                          recording: recorder.recording, progress: recorder.coverage.total, onClose: { close() }) {
                CircleGlassButton("questionmark", label: "Как пользоваться", size: 48, tone: .dark) { showIntro = true }
            }
            HStack(spacing: 8) {
                HouseScanDistanceChip(meters: recorder.distance)
                Spacer()
                TorchButton()
            }
            ScanCoachPill(text: recorder.hint.text, icon: recorder.hint.icon)
                .onChange(of: recorder.hint) { _, hint in voice.say(hint) }
                .onAppear { voice.prepare(); voice.say(recorder.hint) }
                .onDisappear { voice.stop() }
                .padding(.horizontal, 6)
            Spacer()
            if recorder.blockedLimitReached {
                hudNote("Недоступной может быть не больше трети дома — остальное нужно снять.")
            }
            if recorder.interrupted {
                hudNote("Запись на паузе: камера была прервана. Продолжим, когда камера снова найдёт дом.")
            }
            if lowSpace {
                hudNote("Память iPhone почти заполнена — запись на паузе. Нажмите «Готово» или освободите место.")
            }
            if !enoughCoverage && recorder.frameCount >= 10 {
                hudNote("Снято меньше 60 % — макет будет неполным")
            }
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
                ScanHUDButton(title: recorder.recording ? "Пауза" : "Дальше", icon: recorder.recording ? "pause.fill" : "play.fill") {
                    if recorder.recording { recorder.pause() } else { lowSpace = false; recorder.start() }
                }
                ScanHUDButton(title: "Сторона недоступна", icon: "hand.raised") { recorder.markBlocked() }
                    .disabled(recorder.coverage.current == nil)
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: recorder.hint)
        .onChange(of: recorder.frameCount) { _, count in checkSpaceWhileScanning(count) }
    }

    private func hudNote(_ text: String) -> some View {
        Text(text.tr).font(.footnote.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .glassSurface(in: MaketPlate(), tone: .dark)
    }

    private var controlHint: String {
        HouseScanRecorder.hasLiDAR
            ? "Длина любой стены дома по низу, в метрах. Это проверит масштаб макета."
            : "Длина любой стены дома по низу, в метрах. Это проверит масштаб макета и подгонит его."
    }

    private func finishScan() {
        recorder.pause()
        Haptics.success()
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
            HStack(spacing: 12) {
                GradientIconTile(short ? "exclamationmark.triangle.fill" : "checkmark.seal.fill", palette: short ? .amber : .green, size: 42)
                Text(String(format: "Снято: стены %lld %%, крыша %lld %%".tr, walls, roof)).font(.cardTitleSmall).foregroundStyle(Theme.ink)
            }
            Text(String(format: "Кадров: %lld · снимков крыши: %lld · смазанных отброшено: %lld".tr, recorder.frameCount, recorder.stillCount, recorder.rejectedBlurry))
                .font(.footnote).foregroundStyle(Theme.muted)
            if short {
                Text(walls < 85 ? "Часть стен не снята — макет будет неполным. Лучше доснять." : "Крыша снята мало — поднимите камеру на скаты и фронтоны.")
                    .font(.footnote).foregroundStyle(Theme.ink)
                Button { resumeScan() } label: { SecondaryActionLabel(title: "Доснять", icon: "arrow.uturn.backward") }
                    .buttonStyle(PremiumPressStyle())
            }
        }
        .padding(14).softCard(radius: 20)
    }

    private func resumeScan() {
        error = nil
        recorder.start()
        phase = .scanning
    }

    private var controlStep: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: "Контрольный размер", subtitle: String(format: "%lld кадров · %@".tr, recorder.frameCount, HouseScanUploader.mb(recorder.bytesWritten)), recording: false, onClose: { close() })
                .padding(.horizontal, 14).padding(.top, 6)
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                scanSummary
                HStack(spacing: 12) {
                    GradientIconTile("ruler", palette: .blue, size: 42)
                    Text(HouseScanRecorder.hasLiDAR ? "Контрольный размер (по желанию)" : "Измерьте рулеткой одну стену")
                        .font(.cardTitle).foregroundStyle(Theme.ink)
                }
                Text(controlHint).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                TextField("Например, 9,42", text: $controlText)
                    .keyboardType(.decimalPad).font(.body.monospacedDigit()).padding(14).fieldSurface(14, focused: !controlText.isEmpty)
                if recorder.hasBlocked {
                    Text("Недоступная сторона: если знаете её длину (техпаспорт, замер изнутри + толщина стен) — впишите, сверим с достроенной.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    TextField("Длина недоступной стороны, м (необязательно)", text: $blockedText)
                        .keyboardType(.decimalPad).padding(14).fieldSurface(14, focused: !blockedText.isEmpty)
                }
                PrimaryButton(title: "Отправить на обработку", icon: "icloud.and.arrow.up") { Task { await sendScan() } }
                    .disabled(saving)
                if HouseScanRecorder.hasLiDAR {
                    Button("Без размера") { controlText = ""; Task { await sendScan() } }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(maxWidth: .infinity, minHeight: 36)
                }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(Theme.danger) }
            }
            .padding(20)
            .glassCard(radius: 30)
            .padding(.horizontal, 12).padding(.bottom, 8)
            .readableWidth(600)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func sendScan() async {
        guard !saving else { return }
        error = nil
        let meters = Double(controlText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        if !HouseScanRecorder.hasLiDAR && !(meters.map { $0 > 0.5 && $0 < 100 } ?? false) {
            error = "Введите длину стены в метрах — без неё размеры будут неточными."
            return
        }
        var control = meters.flatMap { $0 > 0.5 && $0 < 100 ? [HouseScanManifest.Control(kind: "wall_length", meters: $0, note: "рулетка")] : nil } ?? []
        if let side = Double(blockedText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)), side > 0.5, side < 100 {
            control.append(HouseScanManifest.Control(kind: "blocked_side_length", meters: side, note: "недоступная сторона: техпаспорт или замер"))
        }
        saving = true
        defer { saving = false }
        do {
            let folder = try await recorder.finish(control: control)
            var state = HouseScanStore.State(frames: recorder.frameCount, bytes: recorder.bytesWritten)
            state.status = "local"
            HouseScanStore.save(state, in: folder)
            await upload(folder: folder, frames: recorder.frameCount)
        } catch {
            self.error = String(format: "Не удалось сохранить скан: %@".tr, error.localizedDescription)
        }
    }

    // MARK: Загрузка

    private func upload(folder: URL, frames: Int) async {
        guard let uploader = HouseScanUploader() else {
            error = "Сервер ИИ не настроен — скан сохранён в телефоне, отправим позже."
            phase = .intro; pending = HouseScanStore.pending()
            return
        }
        phase = .uploading
        uploadShare = 0
        uploadText = "Готовим скан…"
        do {
            let remote = try await uploader.upload(folder: folder, frames: frames, lidar: HouseScanRecorder.hasLiDAR) { share, text in
                uploadShare = share; uploadText = text
            }
            resultText = remote.message
            store.track("house_scan_uploaded")
            Haptics.success()
            phase = .sent
        } catch {
            // Сервер окончательно отказал (скан не принят, кредиты возвращены) — без совета «нажмите Отправить».
            if HouseScanStore.state(of: folder)?.status == "failed" {
                self.error = error.localizedDescription
            } else if (error as? ClaudeError)?.needsTopUp == true {
                // Не связь, а кредиты: что делать — и окно «Пополнить».
                self.error = "Не хватает кредитов на обработку. Скан сохранён — пополните баланс и нажмите «Отправить»."
                HelperCenter.shared.offerTopUp(error)
            } else {
                self.error = String(format: "Загрузка прервалась: %@. Скан сохранён — нажмите «Отправить», когда будет связь.".tr, error.localizedDescription)
            }
            pending = HouseScanStore.pending()
            phase = .intro
        }
    }

    private var uploading: some View {
        VStack(spacing: 18) {
            Spacer()
            ProgressRing(progress: uploadShare, size: 132, lineWidth: 9, caption: "загрузка")
            Text(uploadText.tr).font(.headline.monospacedDigit()).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .contentTransition(.numericText())
            Text("Не закрывайте приложение до конца загрузки. Если связь пропадёт — продолжим с того же места.")
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.horizontal, 30)
            Spacer()
        }
        .padding(24)
    }

    private var sent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GradientIconTile("checkmark.seal.fill", palette: .green, size: 72)
                    .symbolEffect(.bounce, value: phase)
                    .padding(.top, 20)
                Text("Скан на обработке").screenTitleStyle()
                Text(resultText ?? "Макет будет готов через несколько минут.").font(.body).foregroundStyle(Theme.muted)
                Text("Можно не уходить: как только макет будет готов, он откроется здесь — с размерами, сметой и визуализацией.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HouseScansInline()
                Button { dismiss() } label: { SecondaryActionLabel(title: "Закрыть", icon: "xmark") }
                    .buttonStyle(PremiumPressStyle())
            }
            .padding(24)
            .readableWidth()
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
            Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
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
            ring(coverage.walls, outer: radius, width: radius * 0.22, color: Theme.mint)
            ring(coverage.roof, outer: radius * 0.74, width: radius * 0.16, color: Theme.goldLight)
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
        .accessibilityLabel("Снято \(Int(coverage.total * 100)) процентов")
    }
}

/// Камера ARKit; с лидаром поверх видна растущая сетка — сразу понятно, что уже снято.
struct HouseARContainer: UIViewRepresentable {
    let recorder: HouseScanRecorder

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion, .disableHDR]
        if HouseScanRecorder.hasLiDAR { view.debugOptions.insert(.showSceneUnderstanding) }
        view.session.delegate = recorder
        recorder.session = view.session
        view.session.run(HouseScanRecorder.configuration(), options: [.resetTracking, .removeExistingAnchors])
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {}

    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}

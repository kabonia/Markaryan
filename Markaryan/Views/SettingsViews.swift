import AVFoundation
import CoreLocation
import Photos
import Speech
import SwiftUI
import UserNotifications

// MARK: - «Настройки», «Уведомления», «Разрешения»
// Что присылать и когда со звуком — Core/NotifyPrefs.swift, «Без подробностей» и фон — NotifyExtras.swift, что просим у iPhone и зачем — `PhoneAccess` (Core/DataFacts.swift).

/// Страница приложения в «Настройках» iPhone.
@MainActor func openPhoneSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}

struct MaketSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var appearance = AppearanceCenter.shared
    @State private var imperial = Units.imperial
    @State private var showTextSize = false

    private var language: String { (Locale.current.localizedString(forLanguageCode: AppLanguage.code) ?? AppLanguage.code).capitalized }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketActionGroup {
                    PlaceRow(.city, "mappin.and.ellipse", "Город", store.priceCity.title)
                    unitsRow
                    MaketActionRow(symbol: "globe", title: "Язык", detail: String(format: "%@ · меняется в настройках iPhone".tr, language)) { openPhoneSettings() }
                }
                look
                MaketActionGroup {
                    PlaceRow(.nikaHome, "waveform", "Ника", "утро, голос, память и что сделала", clip: "nika")
                    PlaceRow(.notifications, "bell", "Уведомления", "что присылать и когда молчать")
                    NavigationLink { MaketPermissionsView() } label: {
                        MaketActionRowLabel(symbol: "hand.raised", title: "Разрешения", detail: "камера, фото, микрофон")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Настройки"))
        .helperScreen("Настройки")
        .sheet(isPresented: $showTextSize) { TextSizeHint() }
        .onChange(of: imperial) { _, value in Units.imperial = value; Haptics.selection() }
    }

    private var unitsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { unitsLabel; Spacer(minLength: 0); unitsPick }
            VStack(alignment: .leading, spacing: 10) { unitsLabel; unitsPick }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var unitsLabel: some View {
        HStack(spacing: 12) {
            GradientIconTile("ruler", size: 48)
            Text("Единицы").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize()
        }
    }

    private var unitsPick: some View {
        PillSegmented(selection: $imperial, segments: [PillSegment("Метры", value: false), PillSegment("Футы", value: true)]).fixedSize()
    }

    /// «Оформление» и «Крупный текст» — как выглядит экран.
    private var look: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Оформление", inCard: true)
            MaketThemeChooser(mode: $appearance.mode)
            Text("«Авто» — днём светлая, вечером тёмная").font(.subheadline).foregroundStyle(Theme.muted)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            MaketActionRow(symbol: "textformat.size", title: "Крупный текст", detail: "где включить на iPhone") { showTextSize = true }
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 2)
        .softCard(radius: 22)
    }
}

/// Размер текста живёт в самом iPhone: показываем путь, а не открываем страницу, где его нет.
private struct TextSizeHint: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MaketFitSheet(guess: 380) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Крупный текст")
                VStack(alignment: .leading, spacing: 10) {
                    Text("Настройки iPhone → Экран и яркость → Размер текста").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Приложение подстроится само. Ещё крупнее — в разделе «Универсальный доступ».").font(.body).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .softCard()
                PrimaryButton(title: "Понятно", icon: "checkmark") { dismiss() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }
}

// MARK: - Уведомления

struct MaketNotificationsView: View {
    @State private var states: [NotifyKind: Bool] = [:]
    @State private var quiet = NotifyPrefs.quiet
    @State private var allowed: UNAuthorizationStatus = .authorized

    /// «Тихое» разрешение — без звука и без вопроса: настоящего ответа человек ещё не давал.
    private var asked: Bool { allowed != .notDetermined && (allowed != .provisional || NotifyPermission.isAnswered) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if allowed == .denied { denied }
                MaketActionGroup {
                    ForEach(NotifyKind.shown) { kind in row(kind) }
                }
                .opacity(allowed == .denied ? 0.65 : 1)
                quietCard
                NotifyExtras()
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .modifier(NotifyAskBar(shown: !asked) { ask() })
        .pageTitle(Text("Уведомления"))
        .helperScreen("Уведомления")
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Task { await reload() } }
        .onChange(of: quiet) { _, value in NotifyPrefs.quiet = value; Haptics.selection() }
    }

    private var denied: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Уведомления выключены в настройках iPhone", systemImage: "bell.slash.fill")
                .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Открыть Настройки", icon: "gearshape") { openPhoneSettings() }
        }
        .padding(16).softCard()
    }

    private func row(_ kind: NotifyKind) -> some View {
        Toggle(isOn: Binding(get: { states[kind] ?? NotifyPrefs.isOn(kind) }, set: { set(kind, $0) })) {
            HStack(spacing: 12) {
                GradientIconTile(kind.symbol, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(kind.detail.tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 68)
        .overlay(alignment: .bottom) {
            if kind != NotifyKind.shown.last { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
    }

    private var quietCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $quiet) {
                HStack(spacing: 12) {
                    GradientIconTile("moon", size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Не беспокоить").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("22:00–8:00 — без звука").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
            Text("кроме закупки: её час вы выбираете сами").font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(14).softCard(radius: 22)
    }

    /// Напоминания пересоберутся сами (`NotifyPrefs.changed`); включили вид, а iPhone ещё не спрашивал — спросит.
    private func set(_ kind: NotifyKind, _ on: Bool) {
        states[kind] = on
        NotifyPrefs.set(kind, on)
        Haptics.selection()
    }

    private func reload() async { allowed = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }

    private func ask() {
        Task {
            if await NotifyPermission.ask() { Haptics.success() }
            await reload()
        }
    }
}

/// «Включить уведомления» — пока iPhone ещё не спрашивал.
private struct NotifyAskBar: ViewModifier {
    let shown: Bool
    let ask: () -> Void

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            if shown {
                PrimaryButton(title: "Включить уведомления", icon: "bell", action: ask)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .readableWidth(720)
                    .background(Theme.background)
            }
        }
    }
}

// MARK: - Разрешения

/// Что приложение может на этом iPhone — весь список `PhoneAccess`, и чего не просит.
struct MaketPermissionsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var states: [PhoneAccess: Bool?] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketActionGroup { ForEach(PhoneAccess.allCases) { access in row(access) } }
                SectionHeader("Не просим").padding(.top, 4)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(PhoneAccess.never, id: \.self) { line in
                        Label { Text(line.tr).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.shield.fill") }
                            .font(.body).foregroundStyle(Theme.ink)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                Text(verbatim: "Спрашиваем один раз — когда функция понадобилась. Передумали — измените в «Настройках» iPhone.".tr)
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .wholeWords("Спрашиваем один раз — когда функция понадобилась. Передумали — измените в «Настройках» iPhone.".tr)
                    .fixedSize(horizontal: false, vertical: true)
                MaketButton(title: "Открыть Настройки", icon: "gearshape", primary: false, fill: true) { openPhoneSettings() }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Разрешения"))
        .helperScreen("Разрешения")
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Task { await reload() } }
    }

    private func row(_ access: PhoneAccess) -> some View {
        // Крупный шрифт: кнопка — под текстом, рядом ей не хватает ширины.
        let stacked = typeSize >= .xxxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 12) {
            GradientIconTile(access.symbol, size: 44)
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(access.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(access.note.tr).font(.subheadline).foregroundStyle(Theme.muted).wholeWords(access.note.tr)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: stacked ? .infinity : nil, alignment: .leading)
                if !stacked { Spacer(minLength: 6) }
                status(access)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 68)
        .overlay(alignment: .bottom) {
            if access != PhoneAccess.allCases.last { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .accessibilityElement(children: .combine)
    }

    /// Есть · выключено (в «Настройки») · ещё не спрашивали — «Включить». Геопозицию просим только кнопкой, где она нужна.
    @ViewBuilder private func status(_ access: PhoneAccess) -> some View {
        switch states[access] ?? nil {
        case true?: StatusTag("есть", kind: .success, icon: "checkmark")
        case false?: small("Настройки") { openPhoneSettings() }
        case nil:
            if access == .location { StatusTag("по кнопке", kind: .neutral) } else { small("Включить") { request(access) } }
        }
    }

    private func small(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 44).quietPlate()
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    // MARK: Состояние и запрос

    /// true — разрешено, false — запрещено, nil — ещё не спрашивали.
    private func reload() async {
        var fresh: [PhoneAccess: Bool?] = [:]
        fresh[.camera] = Self.media(.video)
        fresh[.microphone] = Self.media(.audio)
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited: fresh[.photos] = true
        case .denied, .restricted: fresh[.photos] = false
        default: fresh[.photos] = .some(nil)
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: fresh[.speech] = true
        case .denied, .restricted: fresh[.speech] = false
        default: fresh[.speech] = .some(nil)
        }
        switch CLLocationManager().authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: fresh[.location] = true
        case .denied, .restricted: fresh[.location] = false
        default: fresh[.location] = .some(nil)
        }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .ephemeral: fresh[.notifications] = true
        case .provisional: fresh[.notifications] = NotifyPermission.isAnswered ? true : .some(nil)
        case .denied: fresh[.notifications] = false
        default: fresh[.notifications] = .some(nil)
        }
        states = fresh
    }

    private static func media(_ type: AVMediaType) -> Bool? {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .denied, .restricted: return false
        default: return nil
        }
    }

    private func request(_ access: PhoneAccess) {
        func done() { Task { @MainActor in await reload() } }
        switch access {
        case .camera: AVCaptureDevice.requestAccess(for: .video) { _ in done() }
        case .microphone: AVCaptureDevice.requestAccess(for: .audio) { _ in done() }
        // Только «добавлять снимки»: ко всей фототеке доступа не просим.
        case .photos: PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in done() }
        case .speech: SFSpeechRecognizer.requestAuthorization { _ in done() }
        case .notifications: Task { await NotifyPermission.ask(); await reload() }
        case .location: break
        }
    }
}

import SwiftUI

// MARK: - «Виды прогулки» и вопрос перед оплатой
// Вход один — «Прогулка». Чем отличаются виды, сколько стоят и сколько ждать — в одном листе; перед каждой оплатой — тоже один
// лист: пример картинки, крупно цена и время, что получите и что с приложением, пока рисуется.

/// Сколько рисовать, сколько это стоит и сколько ждать. Считается один раз (файлы на диске), одинаково в обоих листах.
struct WalkPrice: Equatable {
    /// Точек обзора или кадров.
    var count = 0
    /// Цена по прайсу сервера: больше неё не спишется.
    var pay: AIPrice = .loading
    var approx: Int?
    /// Потолок одного кадра: сервер спрашивает согласие на каждый, и дороже этого не спишет.
    var frame: Int?
    var minutes = 1
    /// Уже нарисовано — смотреть бесплатно.
    var ready = false

    /// Цена `frames` картинок сейчас: пакет, бесплатно, «до N» — как у остальных платных кнопок.
    @MainActor static func of(_ frames: Int, count: Int, minutes: Int, ready: Bool = false) -> WalkPrice {
        let billing = BillingCenter.shared
        return WalkPrice(count: count, pay: billing.price(.render, frames: frames), approx: billing.me?.framesApprox(frames),
                         frame: billing.me?.framesCredits(1)?.top, minutes: minutes, ready: ready)
    }

    /// «≈ 30 кредитов, не больше 36».
    var line: String {
        if ready { return "Готово — смотреть бесплатно".tr }
        switch pay {
        case .credits(let top, _): return CreditsText.estimate(approx: approx, max: top)
        case .free: return "Бесплатно".tr
        case .pack: return "Из пакета".tr
        default: return pay.text
        }
    }

    /// «≈ 30 кредитов» — на кнопку.
    var short: String? {
        guard !ready else { return nil }
        switch pay {
        case .credits(let top, _):
            guard let approx, approx < top else { return CreditsText.count(top) }
            return "≈ " + CreditsText.count(approx)
        case .free, .pack: return pay.text
        default: return nil
        }
    }

    /// Запуск по этой цене: кадр дороже показанного сервер не нарисует, а спросит.
    func launch(_ work: AIWork, place: AIPlace?) -> AILaunch {
        AILaunch(work, price: frame.map { AIPrice.credits($0) }, place: place)
    }

    var wait: String { String(format: "около %lld мин".tr, max(1, minutes)) }
}

/// Что рисует ИИ за кредиты из прогулки.
enum WalkPaid: String, Identifiable {
    case film, rooms, street, shot
    var id: String { rawValue }
}

/// Лист перед оплатой: один и тот же для ролика, фото 360° и рендера этого вида.
struct WalkPaySheet: View {
    let kind: WalkPaid
    let price: WalkPrice
    /// У дома в цену комнат входит и улица.
    var withStreet = false
    /// Прогулка по примеру: ИИ нарисует пример, а не свой дом.
    var demo = false
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @State private var topUp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: title)
                picture
                cost
                if demo {
                    Label("Это пример — ИИ нарисует его, а не ваш дом.", systemImage: "info.circle.fill").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 10) { ForEach(gets, id: \.self) { line in get(line) } }
                if let wait { Text(wait.tr).captionStyle().fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned {
            VStack(spacing: 6) {
                if let note = gate.note {
                    Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { press() } label: { MaketButtonFace(title: button, icon: icon) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .disabled(!gate.enabled)
                Button("Не сейчас") { Haptics.tap(); dismiss() }.font(.headline).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity).frame(minHeight: 44).contentShape(Rectangle()).buttonStyle(.plain)
            }
        }
        .presentationDetents([.large])
        .task { if billing.me == nil { await billing.refreshBalance() } }
        .sheet(isPresented: $topUp) { CreditsWindow(missing: gate.missing) }
        .helperScreen("Прогулка: перед оплатой")
    }

    /// Те же правила, что у остальных платных кнопок: нет сети, цена не пришла, не хватает кредитов.
    private var gate: AIGate {
        AIGate(price: price.ready ? .free : price.pay, balance: billing.me?.enabled == true ? billing.me?.credits : nil, online: network.online)
    }

    private func press() {
        Haptics.tap()
        switch gate.action {
        case .run: dismiss(); start()
        case .topUp: topUp = true
        case .retry: Task { await billing.refreshBalance() }
        case .wait: break
        }
    }

    private var title: String {
        switch kind {
        case .film: "Видеоролик прогулки"
        case .rooms: withStreet ? "Фото 360°: комнаты и улица" : "Фото 360° комнат"
        case .street: "Фото 360°: только улица"
        case .shot: "Рендер этого вида"
        }
    }

    private var button: String {
        switch gate.action {
        case .topUp: return "Пополнить".tr
        case .retry: return "Повторить".tr
        case .run, .wait: return ["Сделать".tr, price.short].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var icon: String {
        switch gate.action {
        case .topUp: return "plus"
        case .retry: return "arrow.clockwise"
        case .run, .wait: return "sparkles"
        }
    }

    @ViewBuilder private var picture: some View {
        if let image = DemoRenders.image(sample) {
            Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
                .frame(height: 200).frame(maxWidth: .infinity).clipped()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(alignment: .topLeading) { MaketTag("Пример", kind: .photo).padding(12) }
                .accessibilityHidden(true)
        }
    }

    private var sample: String {
        switch kind {
        case .film: "demo-apt-1"
        case .rooms: "demo-apt-3"
        case .street: "demo-house-0"
        case .shot: "demo-apt-5"
        }
    }

    /// Цена — самой крупной строкой, под ней время и число кадров.
    private var cost: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: price.line).font(.title2.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: price.wait + " · " + amount).font(.headline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private var amount: String {
        switch kind {
        case .film, .shot: WalkthroughView.framesText(price.count)
        case .rooms, .street: WalkWaysSheet.points(price.count)
        }
    }

    private var gets: [String] {
        switch kind {
        case .film: ["Фильм: камера сама проходит по комнатам с вашим дизайном. Показать семье или клиенту, на телевизоре, в объявлении.",
                     price.pay == .free ? "Смотреть, сохранять и отправлять ссылкой — тоже бесплатно."
                         : "Оплата один раз: смотреть, сохранять и отправлять ссылкой — бесплатно. Вертикальное видео для телефона — тоже."]
        case .rooms, .street: ["Стоите в точке и смотрите вокруг, как на фото. Джойстиком идёте от точки к точке.",
                               price.pay == .free ? "Потом открывается сразу — тоже бесплатно." : "Оплата один раз: потом открывается сразу и бесплатно."]
        case .shot: ["ИИ нарисует то, что вы сейчас видите, как фотографию — по вашей 3D‑модели.",
                     "Картинка сохранится в «Фото и файлы»."]
        }
    }

    private var wait: String? {
        switch kind {
        case .film: FrameWait.film.before
        case .rooms, .street: FrameWait.photo360.before
        case .shot: "Побудьте на этом экране: картинка откроется сама."
        }
    }

    private func get(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success).accessibilityHidden(true)
            Text(text.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// «Виды прогулки»: чем отличаются, сколько стоят, сколько ждать, и кнопка, которая включает. Само действие выполняет прогулка,
/// когда лист закрылся.
struct WalkWaysSheet: View {
    /// Цены: комнаты (у дома вместе с улицей), только улица (nil — улицы нет), ролик.
    let rooms: WalkPrice
    let street: WalkPrice?
    let film: WalkPrice
    /// Сейчас показано фото 360° (иначе — 3D).
    var in360 = false
    /// Есть готовые фото 360° этого места.
    var has360 = false
    var busy360 = false
    var filmBusy = false
    /// Свет в 3D; nil — менять нечего (фото 360° нарисованы днём).
    var evening: Binding<Bool>? = nil
    var onModel: (() -> Void)? = nil
    var onOpen360: (() -> Void)? = nil
    var onRooms360: (() -> Void)? = nil
    var onStreet360: (() -> Void)? = nil
    var onVideo: (() -> Void)? = nil
    /// Взгляд поворачивается вместе с телефоном.
    var gaze: Binding<Bool>? = nil
    var onBare: (() -> Void)? = nil
    var onTogether: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    /// «8 точек обзора».
    static func points(_ n: Int) -> String {
        AppLanguage.isRussian ? String(format: ShoppingText.plural(n, "%lld точка обзора", "%lld точки обзора", "%lld точек обзора"), n)
            : String(format: "%lld точек обзора".tr, n)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Виды прогулки")
                walk
                if let onBare {
                    card("На месте", active: false) {
                        priceLine("Бесплатно", "")
                        Text("Стоите в голом бетоне — дом встаёт на настоящие стены. Ходите по нему ногами.").captionStyle()
                        action("Поставить дом на место", "arkit", main: false) { onBare() }
                    }
                }
                if let onTogether {
                    card("Гулять вместе", active: false) {
                        priceLine("Бесплатно", "")
                        Text("Близкие, мастер или дизайнер ходят по дому со своих телефонов. Видно и слышно друг друга.").captionStyle()
                        action("Позвать", "person.2.fill", main: false) { onTogether() }
                    }
                }
                photo360
                video
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
        .helperScreen("Виды прогулки")
    }

    private var walk: some View {
        card("Ходить по 3D", active: !in360) {
            priceLine("Бесплатно", "сразу".tr)
            Text("Идёте куда угодно. Картинка — как в игре.").captionStyle()
            if let evening, !in360 {
                PillSegmented(selection: evening, segments: [PillSegment("День", value: false, icon: "sun.max.fill"), PillSegment("Вечер", value: true, icon: "moon.stars.fill")], style: .neutral)
            }
            if let gaze {
                Toggle(isOn: gaze) { Text("Поворачиваю телефон — поворачивается взгляд").font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
                    .tint(Theme.fill)
            }
            if in360, let onModel { action("Перейти в 3D", "cube", main: false) { onModel() } }
        }
    }

    private var photo360: some View {
        card("Фото 360°", active: in360) {
            Text("Стоите в точке и смотрите вокруг, как на фото. Дальше — от точки к точке.").captionStyle()
            if has360, !in360, let onOpen360 { action("Открыть фото 360°", "rotate.3d", main: rooms.ready) { onOpen360() } }
            if busy360 {
                busy("Уже рисуем — ход внизу экрана")
            } else {
                if !rooms.ready, let onRooms360 {
                    offer(street == nil || street?.ready == true ? "Комнаты" : "Комнаты и улица вместе", rooms, main: true, run: onRooms360)
                }
                if let street, !street.ready, let onStreet360 { offer("Только улица", street, main: false, run: onStreet360) }
                if rooms.ready, !has360 { priceLine(rooms.line, "") }
            }
        }
    }

    private var video: some View {
        card("Видеоролик прогулки", active: false) {
            Text("Готовый фильм: ходить в нём нельзя, зато легко отправить.").captionStyle()
            if filmBusy {
                busy("Уже снимаем — ход внизу экрана")
            } else {
                priceLine(film.line, film.ready ? "" : film.wait + " · " + "оплата один раз".tr)
                if let onVideo { action(film.ready ? "Смотреть видеоролик" : "Сделать видеоролик", film.ready ? "play.fill" : "film", main: rooms.ready && (in360 || !has360)) { onVideo() } }
            }
        }
    }

    // MARK: Детали

    /// Одна покупка: что, крупно цена, мельче — точки, срок, «один раз», и кнопка.
    private func offer(_ title: String, _ price: WalkPrice, main: Bool, run: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
            priceLine(price.line, [price.wait, Self.points(price.count), "оплата один раз".tr].joined(separator: " · "))
            action("Сделать фото 360°", "sparkles", main: main, run: run)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
    }

    private func priceLine(_ price: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(price.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty { Text(verbatim: detail).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .monospacedDigit()
    }

    private func busy(_ text: String) -> some View {
        Label(text.tr, systemImage: "hourglass").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
    }

    private func action(_ title: String, _ icon: String, main: Bool, run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run(); dismiss() } label: { MaketButtonFace(title: title, icon: icon, kind: main ? .primary : .second) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func card<Content: View>(_ title: String, active: Bool, @ViewBuilder content: () -> Content) -> some View {
        let inside = content()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if active { StatusTag("Сейчас", kind: .success, icon: "checkmark") }
            }
            inside
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

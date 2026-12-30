import SwiftUI
import SceneKit
import Metal

// MARK: - «Рендер этого вида»: рендер от ИИ (цена на кнопке) и «Картинка 3D» — бесплатно, сразу
//
// Здесь — всё для рендера из студии: карточка под живым 3D (`StudioRenderCard`), рамка выбранной пропорции над 3D
// (`StudioAspectFrame`), плашка хода (`StudioRenderProgress`), экран готового кадра (`StudioRenderResult`), цены с кнопок
// (`StudioRenderPricing`), сам запрос (`StudioRenderRun`), бесплатная перерисовка (`StudioRedraw`). Где что стоит на экране и когда открывается — решает ProStudio.swift.

/// Пропорция снимка: 4:3, 16:9, 9:16.
enum StudioRenderAspect: String, CaseIterable, Identifiable {
    case standard, wide, tall
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "4:3"
        case .wide: return "16:9"
        case .tall: return "9:16"
        }
    }

    /// Для чего эта форма — русский ключ: строка под чипами «Форма кадра».
    var purpose: String {
        switch self {
        case .standard: return "Обычное фото"
        case .wide: return "Широкий кадр — для телевизора и ноутбука"
        case .tall: return "Вертикальный кадр — для телефона и сторис"
        }
    }

    /// Ширина к высоте.
    var ratio: CGFloat {
        switch self {
        case .standard: return 4.0 / 3.0
        case .wide: return 16.0 / 9.0
        case .tall: return 9.0 / 16.0
        }
    }

    /// Пропорция для рецепта ИИ — ровно выбранная («9:16» рисуется вертикальным 9:16, а не 3:4).
    var recipe: String { title }

    /// Пропорция из голоса или текста: «4:3», «16:9», «9:16» (и «4×3», «16 на 9»).
    static func parse(_ text: String) -> StudioRenderAspect? {
        let digits = text.split { !$0.isNumber }.map(String.init)
        guard digits.count >= 2 else { return allCases.first { $0.title == text } }
        return allCases.first { $0.title == digits[0] + ":" + digits[1] }
    }

    /// Размер кадра в этой пропорции, длинная сторона — `long` пикселей.
    func size(long: CGFloat) -> CGSize {
        ratio >= 1 ? CGSize(width: long, height: (long / ratio).rounded()) : CGSize(width: (long * ratio).rounded(), height: long)
    }

    /// Середина кадра в этой пропорции: лишнее срезается с краёв. Только запасной путь — кадр снимается сразу в пропорции
    /// (`StudioRenderRun.draft` / `capture`).
    func cropped(_ image: UIImage) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixels.width > 1, pixels.height > 1 else { return image }
        let current = pixels.width / pixels.height
        guard abs(current - ratio) > 0.01 else { return image }
        let target = current > ratio
            ? CGSize(width: (pixels.height * ratio).rounded(), height: pixels.height)
            : CGSize(width: pixels.width, height: (pixels.width / ratio).rounded())
        return LockedShots.filled(image, size: target)
    }
}

// MARK: - Цена на кнопке

/// Цена действия до запуска: «4 кредита», «бесплатно», «Из пакета»; пока баланс не пришёл с сервера — «…».
enum StudioPrice: Equatable {
    case loading, free, credits(Int), pack

    var text: String {
        switch self {
        case .loading: return "…"
        case .free: return "бесплатно".tr
        case .credits(let n): return CreditsText.count(n)
        case .pack: return "Из пакета".tr
        }
    }

    var credits: Int? {
        if case .credits(let n) = self { return n }
        return nil
    }

    var isLoading: Bool { self == .loading }

    /// Та же цена для запуска (`AILaunch`): дороже, чем на кнопке, сервер не спишет, а спросит.
    var launch: AIPrice {
        switch self {
        case .loading: return .loading
        case .free: return .free
        case .credits(let n): return .credits(n)
        case .pack: return .pack(after: 0)
        }
    }
}

/// Цена кадра на кнопке — из того же источника, что и сам рендер (`GeometryLockedRender.credits`, по движку сервера). Пакет
/// функции — «Из пакета»; оплата выключена — «бесплатно». Видео и фото 360° показывают цену у себя, до запуска.
@MainActor enum StudioRenderPricing {
    /// «Рендер HD»: один кадр.
    static func hd() -> StudioPrice {
        StudioReel.on ? .credits(2) : price(frames: 1, credits: GeometryLockedRender.credits(frames: 1) ?? BillingCenter.shared.credits(for: "imageEdit"))
    }

    /// Баланс в кредитах (nil — оплата выключена или ещё не пришла).
    static var balance: Int? {
        guard let me = BillingCenter.shared.me, me.enabled else { return nil }
        return me.credits
    }

    /// Сервера оплаты нет вовсе (сборка без сервера): кредиты не списываются — «бесплатно», а не вечное «…».
    static var billingUnavailable: Bool { BillingCenter.shared.me == nil && AIServerConfig.marketURL == nil }

    /// Цена `frames` кадров: пакет покрывает их все — «Из пакета»; иначе кредиты (`credits`), без них — бесплатно.
    static func price(frames: Int, credits: Int?) -> StudioPrice {
        guard let me = BillingCenter.shared.me else { return billingUnavailable ? .free : .loading }
        guard me.enabled else { return .free }
        let pack = me.packs?[BillingView.packKey("imageEdit")] ?? 0
        if pack >= max(1, frames) { return .pack }
        guard let credits, credits > 0 else { return .free }
        return .credits(credits)
    }

    /// Не хватает кредитов на цену `price` (nil — хватает, пакет или бесплатно).
    static func shortfall(_ price: StudioPrice, balance: Int?) -> Int? {
        guard case .credits(let need) = price, let balance, balance < need else { return nil }
        return need
    }
}

// MARK: - Карточка «Рендер этого вида»

/// Карточка внизу под живым 3D (не системный лист: 3D, ползунок высоты и голос остаются доступны): «Рендер» и «Картинка 3D» с
/// образцом у каждого, форма кадра и одна жёлтая кнопка с ценой. Карточка низкая — рамка кадра над ней крупнее. Ролик и фото
/// 360° снимают не этот вид, поэтому живут в «Прогулке». Действия выполняет студия.
/// `floating` — на iPad карточка плавает (все углы скруглены); `onHeight` — высота карточки для раскладки хрома.
struct StudioRenderCard: View {
    @Binding var aspect: StudioRenderAspect
    let hd: StudioPrice
    let balance: Int?
    let busy: Bool
    let draft: () -> Void
    let makeHD: () -> Void
    let topUp: () -> Void
    let close: () -> Void
    /// Что сейчас в 3D — картинка у «Картинки 3D».
    let sample: UIImage?
    /// «Четыре угла разом»: сколько видов у комнаты, цена всех и запуск; nil — комнаты нет в своём проекте или нет мебели.
    var corners: (count: Int, price: StudioPrice, make: () -> Void)? = nil
    var floating = false
    var onHeight: ((CGFloat) -> Void)? = nil

    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pull: CGFloat = 0

    // MARK: Цены на экране

    /// Цена HD: студия передала «…», а баланс уже пришёл (или сервера оплаты нет) — своя, свежая.
    private var hdPrice: StudioPrice { hd == .loading ? StudioRenderPricing.hd() : hd }
    private var shownBalance: Int? { balance ?? StudioRenderPricing.balance }
    /// Не хватает на HD: сколько нужно (кнопка зовёт «Пополнить»).
    private var hdShortfall: Int? { StudioRenderPricing.shortfall(hdPrice, balance: shownBalance) }
    private var cornersShortfall: Int? { corners.flatMap { StudioRenderPricing.shortfall($0.price, balance: shownBalance) } }
    /// Сервер предлагает и быстрый, и качественный движок — «Максимум качества» что‑то меняет.
    private var qualityChoice: Bool { RenderSpeed.hasChoice(offered: store.offeredRenderEngines) }
    /// HD нарисует быстрый движок (Nano Banana 3): 15–30 с с проверкой геометрии, а не около минуты.
    private var fastHD: Bool { RenderSpeed.fast(maxQuality: maxQuality, offered: store.offeredRenderEngines) }
    /// Бесплатная перерисовка, обещанная внизу, есть на самом деле (сервер её даёт или оплата выключена).
    private var redrawPromised: Bool { StudioRedraw.supported || StudioRenderPricing.billingUnavailable }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            VStack(spacing: 8) {
                optionRow(.hd, title: "Рендер", detail: fastHD ? "картинка, похожая на фото · 15–30 с" : "картинка, похожая на фото · около минуты",
                          picture: DemoRenders.image("demo-apt-0"), price: hdPrice.isLoading ? "цена…".tr : hdPrice.text)
                if let corners {
                    optionRow(.corners, title: "Со всех сторон", detail: String(format: "лучшие виды комнаты: %lld, мебель одна и та же".tr, corners.count),
                              picture: DemoRenders.image("demo-apt-4"), price: corners.price.isLoading ? "цена…".tr : corners.price.text)
                }
                optionRow(.draft, title: "Картинка 3D", detail: "то, что на экране, сразу", picture: sample, price: StudioPrice.free.text)
            }
            // Переключатель — только когда сервер предлагает оба движка: иначе он ничего бы не менял.
            if qualityChoice, option != .draft {
                Toggle(isOn: $maxQuality) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Максимум качества").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                        Text("медленнее · 30–60 с на кадр").maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            makeButton
            if option == .hd { footer }
            if option == .corners { Text("Рисуются по очереди — студию можно закрыть. Не вышло — кредиты вернутся.").captionStyle() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, floating ? 16 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { cardShape }
        .background {
            GeometryReader { box in
                Color.clear
                    .onAppear { onHeight?(box.size.height) }
                    .onChange(of: box.size.height) { _, height in onHeight?(height) }
            }
        }
        .offset(y: reduceMotion ? 0 : max(0, pull))
        .gesture(
            DragGesture(minimumDistance: 14)
                .updating($pull) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    if value.translation.height > 70 || value.predictedEndTranslation.height > 160 { close() }
                }
        )
        .task { await billing.refresh() }
        .onReceive(StudioReel.bus) { word in
            if word == "photo-draft" { withAnimation(.snappy(duration: 0.2)) { option = .draft } }
            if word == "photo-make" { run() }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var cardShape: some View {
        if floating {
            RoundedRectangle(cornerRadius: StudioChromeMetrics.cardRadius, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: Theme.raisedShadow, radius: 24, x: 0, y: 8)
        } else {
            UnevenRoundedRectangle(topLeadingRadius: StudioChromeMetrics.cardRadius, bottomLeadingRadius: 0,
                                   bottomTrailingRadius: 0, topTrailingRadius: StudioChromeMetrics.cardRadius, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: Theme.cardShadow, radius: 24, x: 0, y: -6)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    // MARK: Способы

    private enum Option: Hashable { case draft, hd, corners }
    @State private var option: Option = .hd
    /// «Максимум качества»: Nano Banana Pro первым; выключено — быстрый Nano Banana 3 (`RenderSpeed`).
    @AppStorage(RenderSpeed.maxQualityKey) private var maxQuality = false
    @EnvironmentObject private var store: AppStore

    /// Пояснение — у выбранного: остальные строки низкие, рамке кадра над карточкой нужно место.
    private func optionRow(_ value: Option, title: String, detail: String, picture: UIImage?, price: String) -> some View {
        let on = option == value
        return Button {
            guard option != value else { return }
            Haptics.selection()
            if reduceMotion { option = value } else { withAnimation(.snappy(duration: 0.2)) { option = value } }
        } label: {
            HStack(spacing: 12) {
                // Образец того, что получится: рендер — как фото, картинка 3D — ровно этот вид.
                Group {
                    if let picture { Image(uiImage: picture).resizable().scaledToFill() } else { Theme.panelRaised }
                }
                .frame(width: on ? 48 : 36, height: on ? 48 : 36)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.tr).maketFont(17, .semibold).foregroundStyle(Theme.ink)
                    if on {
                        Text(detail.tr).maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(price).maketFont(15, .semibold, relativeTo: .subheadline).monospacedDigit()
                    .foregroundStyle(Theme.ink).lineLimit(1).layoutPriority(1)
                MaketCheckMark(on: on)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, on ? 7 : 6)
            .frame(minHeight: on ? 62 : 48)
            .reelSpot("ряд " + title)
            .background(on ? Theme.accentTint : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.fill : Color.clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(on ? "" : detail.tr))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// «Сделать · цена» — цена выбранного способа на самой кнопке, до запуска.
    private var makeButton: some View {
        let label: String
        switch option {
        case .draft:
            label = String(format: "Сделать · %@".tr, StudioPrice.free.text)
        case .corners:
            if let short = cornersShortfall {
                label = "Пополнить".tr + " · " + String(format: "нужно %@".tr, CreditsText.count(short))
            } else {
                label = String(format: "Сделать · %@".tr, corners.map { $0.price.isLoading ? "цена…".tr : $0.price.text } ?? "")
            }
        case .hd:
            if busy {
                label = "Рисуем…".tr
            } else if let short = hdShortfall {
                label = "Пополнить".tr + " · " + String(format: "нужно %@".tr, CreditsText.count(short))
            } else {
                label = String(format: "Сделать · %@".tr, hdPrice.isLoading ? "цена…".tr : hdPrice.text)
            }
        }
        // Картинка 3D снимается и пока рисуется рендер.
        let isEnabled = option != .hd || !busy
        return Button { run() } label: {
            HStack(spacing: 8) {
                if busy && option == .hd { ProgressView().controlSize(.small).tint(Theme.muted) }
                Text(label).maketFont(19, .semibold).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 14)
            .maketButtonPlate(.primary)
            .reelSpot("Сделать")
        }
        .buttonStyle(.pressScale)
        .disabled(!isEnabled)
    }

    private func run() {
        Haptics.tap()
        switch option {
        case .draft:
            draft()
        case .corners:
            guard let corners else { return }
            if corners.price.isLoading { Task { await billing.refresh() } } else if cornersShortfall != nil { topUp() } else { corners.make() }
        case .hd:
            if hdPrice.isLoading {
                Task { await billing.refresh() }
            } else if hdShortfall != nil {
                topUp()
            } else {
                makeHD()
            }
        }
    }

    // MARK: Заголовок и пропорции

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Рендер")
                .maketFont(21, .semibold, relativeTo: .title3).tracking(-0.4)
                .foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            // «Со всех сторон» снимает лучшие виды сама — форма кадра там своя.
            if option != .corners { aspectChips }
            Button {
                Haptics.tap()
                close()
            } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .quietPlate(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
    }

    /// Форма кадра: три чипа в серой дорожке; выбранный — жёлтый.
    private var aspectChips: some View {
        HStack(spacing: 0) {
            ForEach(StudioRenderAspect.allCases) { option in
                let on = option == aspect
                Button {
                    guard option != aspect else { return }
                    Haptics.selection()
                    if reduceMotion { aspect = option } else { withAnimation(.snappy(duration: 0.22)) { aspect = option } }
                } label: {
                    Text(option.title)
                        .maketFont(15, on ? .bold : .semibold, relativeTo: .subheadline)
                        .monospacedDigit()
                        .foregroundStyle(on ? Theme.onChosen : Theme.segmentLabel)
                        .frame(minWidth: 48, minHeight: 38)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.chosen)
                            }
                        }
                        .tapArea(3, .vertical)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(option.title))
                .accessibilityHint(Text(LocalizedStringKey(option.purpose)))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Форма кадра"))
    }

    // MARK: Низ карточки

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label((redrawPromised ? "Не понравится — перерисуем бесплатно" : "Цена всегда на кнопке, до запуска.").tr,
                  systemImage: redrawPromised ? "arrow.clockwise" : "info.circle")
                .maketFont(13, .medium, relativeTo: .footnote)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if hdShortfall != nil, let shownBalance {
                Text(String(format: "У вас %@".tr, CreditsText.count(shownBalance)))
                    .maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
            }
        }
    }
}

// MARK: - Рамка пропорции над 3D

/// Рамка выбранной пропорции над живым 3D: вне рамки — притемнено. Что в рамке, то и в кадре — рендера и картинки 3D
/// (`StudioRenderRun` снимает ровно её). Ставится во весь экран поверх 3D (там же, где сам 3D‑вид, без полей
/// безопасной зоны), `insets` — места, закрытые хромом (как `studio.stageInsets`): рамка встаёт в свободное.
struct StudioAspectFrame: View {
    let aspect: StudioRenderAspect
    let insets: EdgeInsets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(aspect: StudioRenderAspect, insets: EdgeInsets) {
        self.aspect = aspect
        self.insets = insets
    }

    /// Рамка кадра в пропорции `aspect`: наибольшая, что помещается в свободную часть экрана `size` (за вычетом `insets`
    /// и поля), посередине свободного. Одна и та же для рамки на экране и для снимка.
    static func rect(aspect: StudioRenderAspect, in size: CGSize, insets: EdgeInsets, margin: CGFloat = 10) -> CGRect {
        guard size.width > 1, size.height > 1 else { return .zero }
        var free = CGRect(x: insets.leading, y: insets.top,
                          width: size.width - insets.leading - insets.trailing,
                          height: size.height - insets.top - insets.bottom)
        if free.width < 80 || free.height < 80 { free = CGRect(origin: .zero, size: size) }
        let inner = free.insetBy(dx: margin, dy: margin)
        if inner.width > 40, inner.height > 40 { free = inner }
        var width = free.width
        var height = width / aspect.ratio
        if height > free.height {
            height = free.height
            width = height * aspect.ratio
        }
        return CGRect(x: free.midX - width / 2, y: free.midY - height / 2, width: width, height: height)
    }

    /// То же по `UIEdgeInsets` (поле `studio.stageInsets`).
    static func rect(aspect: StudioRenderAspect, in size: CGSize, insets: UIEdgeInsets) -> CGRect {
        rect(aspect: aspect, in: size, insets: EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right))
    }

    var body: some View {
        GeometryReader { geo in
            let frame = Self.rect(aspect: aspect, in: geo.size, insets: insets)
            ZStack(alignment: .topLeading) {
                Theme.photoTag.opacity(0.42)
                    .mask {
                        ZStack {
                            Rectangle()
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .frame(width: frame.width, height: frame.height)
                                .position(x: frame.midX, y: frame.midY)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                    }
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.onScene, lineWidth: 3)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .shadow(color: Theme.photoTag.opacity(0.35), radius: 3)
                Text(aspect.title)
                    .maketFont(13, .semibold, relativeTo: .footnote).monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Theme.panel.opacity(0.92), in: MaketPlate())
                    .position(x: frame.minX + 26, y: frame.minY + 16)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: frame)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Ход рендера

/// Маленькая стеклянная плашка хода рендера HD (не закрывает студию): этап кадра — снимаем 3D, ИИ рисует, проверяем
/// геометрию, перерисовываем точнее — время и «Остановить».
struct StudioRenderProgress: View {
    @ObservedObject private var job: RenderJobState
    private let stop: () -> Void
    @State private var started = Date()
    @State private var stopping = false
    @State private var asking = false

    init(job: RenderJobState, stop: @escaping () -> Void) {
        _job = ObservedObject(wrappedValue: job)
        self.stop = stop
    }

    private var stage: String {
        guard let step = job.step else { return "Снимаем 3D…".tr }
        return step.title.tr
    }

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Рендер").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                TimelineView(.periodic(from: started, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(started)))
                    Text(stage + " · " + String(format: "%lld:%02lld", seconds / 60, seconds % 60))
                        .maketFont(13, .semibold, relativeTo: .footnote).monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                asking = true
            } label: {
                Text("Остановить")
                    .maketFont(15, .semibold, relativeTo: .subheadline)
                    .foregroundStyle(stopping ? Theme.faint : Theme.danger)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(stopping)
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 52)
        .frame(maxWidth: 380)
        .glassSurface(in: MaketPlate())
        .confirmationDialog("Остановить рендер?", isPresented: $asking, titleVisibility: .visible) {
            Button("Остановить", role: .destructive) {
                stopping = true
                stop()
            }
            Button("Продолжить", role: .cancel) {}
        } message: {
            Text("Кадр, который уже рисуется, будет оплачен. Новый запуск — по цене на кнопке.")
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Готовый кадр

/// Готовый кадр во весь экран (сверху место под строку студии с голосом): кадр можно приблизить двумя пальцами.
/// Картинка 3D → «Рендер · цена» того же вида; рендер → «Отправить», «Перерисовать бесплатно» (пока есть) или
/// «Ещё вариант · цена»; ИИ исказил геометрию → точный 3D с пометкой и бесплатная перерисовка.
/// `before` — точный 3D‑кадр того же вида (сравнение «3D / рендер»), `diary` — сохранить в фото‑дневник (true — сохранено).
struct StudioRenderResult: View {
    enum Kind: Equatable { case draft, hd, fallback }

    let image: UIImage
    let kind: Kind
    let hdPrice: StudioPrice
    let busy: Bool
    let makeHD: () -> Void
    let redraw: (() -> Void)?
    let share: () -> Void
    let close: () -> Void
    let before: UIImage?
    let diary: (() -> Bool)?
    let topInset: CGFloat
    /// Кредиты, которые сервер вернул за точный 3D‑кадр (`LockedRenderResult.refundedCredits`); 0 — строки нет.
    let refunded: Int
    /// Списано за кадр по чеку сервера (`LockedRenderResult.chargedCredits`): «Списано: N» под кадром; nil — строки нет.
    let charged: Int?
    /// Сколько шёл кадр (`LockedRenderResult.seconds`): «Готово за 58 с» под кадром; nil — строки нет.
    let seconds: Double?
    /// «Сохранено · Открыть «Фото и файлы»».
    let openFiles: (() -> Void)?
    @State private var alive: AlivePicture?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero
    @State private var comparing = false
    @State private var saved = false

    init(image: UIImage, kind: Kind, hdPrice: StudioPrice, busy: Bool,
         makeHD: @escaping () -> Void, redraw: (() -> Void)?, share: @escaping () -> Void, close: @escaping () -> Void,
         before: UIImage? = nil, diary: (() -> Bool)? = nil, topInset: CGFloat = StudioChromeMetrics.topReserve,
         refunded: Int = 0, charged: Int? = nil, seconds: Double? = nil, openFiles: (() -> Void)? = nil) {
        self.openFiles = openFiles
        self.image = image
        self.kind = kind
        self.hdPrice = hdPrice
        self.busy = busy
        self.makeHD = makeHD
        self.redraw = redraw
        self.share = share
        self.close = close
        self.before = before
        self.diary = diary
        self.topInset = topInset
        self.refunded = refunded
        self.charged = charged
        self.seconds = seconds
        // Готово — и ваша 3D‑комната на глазах становится фотографией: шторка открывается сама, дальше её ведут пальцем.
        _comparing = State(initialValue: kind == .hd && before != nil)
    }

    private var caption: String {
        switch kind {
        case .draft: return "Картинка 3D".tr
        case .hd: return ["Рендер".tr, RenderCharge.note(charged: charged, refunded: 0),
                          seconds.map { PerfText.done($0) }].compactMap { $0 }.joined(separator: "\n")
        case .fallback: return [GeometryLockedRender.fallbackNote.tr, RenderRefund.note(refunded),
                                RenderCharge.note(charged: charged, refunded: refunded), seconds.map { PerfText.done($0) }].compactMap { $0 }.joined(separator: "\n")
        }
    }

    private var price: StudioPrice { hdPrice == .loading ? StudioRenderPricing.hd() : hdPrice }

    var body: some View {
        ZStack {
            Theme.photoTag.ignoresSafeArea()
            VStack(spacing: 12) {
                picture
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                VStack(spacing: 2) {
                    Text(caption)
                        .maketFont(15, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(kind == .fallback ? Theme.sceneAccent : Theme.onScene)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let openFiles {
                        Button { Haptics.tap(); openFiles() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                                Text("Сохранено · Открыть «Фото и файлы»").maketFont(15, .semibold, relativeTo: .subheadline)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(Theme.sceneAccent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                actions
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            .padding(.top, topInset)
        }
        .sheet(item: $alive) { PhotoAliveSheet(image: $0.image, title: $0.title) }
        .transition(.opacity)
        // Кадр сменился на том же экране («Рендер» после «Картинки 3D», «Ещё вариант»): он ещё не в объекте, шторка — снова сама.
        .onChange(of: image) { _, _ in
            saved = false
            zoom = 1
            pinch = 1
            offset = .zero
            dragStart = .zero
            comparing = kind == .hd && before != nil
        }
    }

    // MARK: Кадр

    @ViewBuilder private var picture: some View {
        if comparing, let before {
            BeforeAfterSlider(before: before, after: image, madeByAI: kind != .draft, opensItself: kind == .hd, tags: ("3D", "Фото"))
                .id(ObjectIdentifier(image))
                .aspectRatio(image.size.width / max(1, image.size.height), contentMode: .fit)
                .padding(.horizontal, 8)
        } else {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(zoom * pinch)
                .offset(offset)
                .gesture(magnify)
                .simultaneousGesture(panWhenZoomed)
                .onTapGesture(count: 2) { toggleZoom() }
                .accessibilityLabel(Text((kind == .draft ? "Картинка 3D" : "Рендер").tr))
                .overlay(alignment: .bottomLeading) {
                    if kind != .draft { MadeByAIBadge().padding(10) }
                }
                .accessibilityAddTraits(.isImage)
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in pinch = value.magnification }
            .onEnded { value in
                zoom = min(4, max(1, zoom * value.magnification))
                pinch = 1
                if zoom <= 1.01 { settle() }
            }
    }

    private var panWhenZoomed: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard zoom > 1.01 else { return }
                offset = CGSize(width: dragStart.width + value.translation.width, height: dragStart.height + value.translation.height)
            }
            .onEnded { _ in dragStart = offset }
    }

    private func toggleZoom() {
        let target: CGFloat = zoom > 1.01 ? 1 : 2
        if reduceMotion {
            zoom = target
            if target == 1 { offset = .zero; dragStart = .zero }
        } else {
            withAnimation(.snappy(duration: 0.25)) {
                zoom = target
                if target == 1 { offset = .zero; dragStart = .zero }
            }
        }
    }

    private func settle() {
        if reduceMotion {
            zoom = 1; offset = .zero; dragStart = .zero
        } else {
            withAnimation(.snappy(duration: 0.25)) { zoom = 1; offset = .zero; dragStart = .zero }
        }
    }

    // MARK: Кнопки

    @ViewBuilder private var actions: some View {
        VStack(spacing: 8) {
            primary
            HStack(spacing: 8) {
                switch kind {
                case .draft, .fallback:
                    secondary("Отправить", icon: "square.and.arrow.up") { share() }
                case .hd:
                    if busy {
                        // Перерисовка идёт: видно, что работа есть (кнопка лишь гасла — казалось, что всё зависло).
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Перерисовываем…").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.onScene)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    } else if let redraw {
                        secondary("Перерисовать бесплатно", icon: "arrow.triangle.2.circlepath", enabled: !busy) { redraw() }
                    } else {
                        secondary(hdLine("Ещё вариант", mark: "\n"), icon: "sparkles", enabled: !busy && !price.isLoading) { makeHD() }
                    }
                }
                secondary("В студию", icon: "chevron.backward") { close() }
            }
            extras
        }
    }

    /// Главная кнопка: после картинки 3D — рендер этого же вида; после рендера — «Отправить»; после точного 3D — перерисовка.
    @ViewBuilder private var primary: some View {
        switch kind {
        case .draft:
            primaryButton(busy ? "Рисуем…".tr : hdLine("Рендер"), icon: "sparkles", enabled: !busy && !price.isLoading) { makeHD() }
        case .hd:
            HStack(spacing: 8) {
                primaryButton("Отправить".tr, icon: "square.and.arrow.up", enabled: true) { share() }
                secondary("Оживить", icon: "livephoto") { alive = AlivePicture(image: image, title: "Рендер") }.frame(maxWidth: 150)
            }
        case .fallback:
            if let redraw {
                primaryButton(busy ? "Рисуем…".tr : "Перерисовать бесплатно".tr, icon: "arrow.triangle.2.circlepath", enabled: !busy) { redraw() }
            } else {
                primaryButton(busy ? "Рисуем…".tr : hdLine("Рендер"), icon: "sparkles", enabled: !busy && !price.isLoading) { makeHD() }
            }
        }
    }

    /// «Рендер · 4 кредита»: цена на кнопке.
    /// `mark` — перенос строки на узкой кнопке: «·» в начале строки читается как ошибка.
    private func hdLine(_ title: String, mark: String = " · ") -> String {
        title.tr + mark + (price.isLoading ? "цена…".tr : price.text)
    }

    private func primaryButton(_ title: String, icon: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                if busy, kind != .hd {
                    ProgressView().controlSize(.small).tint(enabled ? Theme.onAccent : Theme.muted)
                } else {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                }
                Text(title).maketFont(19, .semibold).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 14)
            .maketButtonPlate(.primary)
        }
        .buttonStyle(.pressScale)
        .disabled(!enabled)
    }

    private func secondary(_ title: String, icon: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title.tr).maketFont(15, .semibold, relativeTo: .subheadline).monospacedDigit()
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
            .foregroundStyle(enabled ? Theme.ink : Theme.faint)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Theme.panelRaised, in: MaketPlate())
            .contentShape(MaketPlate())
        }
        .buttonStyle(.pressScale)
        .disabled(!enabled)
    }

    /// Третий ряд: «Сравнить с 3D» (ползунок «3D / рендер») и «Сохранить в объект» — видны сразу, если доступны.
    @ViewBuilder private var extras: some View {
        if before != nil || diary != nil {
            HStack(spacing: 8) {
                if before != nil {
                    secondary(comparing ? "Без шторки" : "Сравнить с 3D", icon: comparing ? "arrow.up.left.and.arrow.down.right" : "rectangle.split.2x1") {
                        if reduceMotion { comparing.toggle() } else { withAnimation(.snappy(duration: 0.25)) { comparing.toggle() } }
                    }
                }
                if let diary {
                    secondary(saved ? "Сохранено в объект" : "Сохранить в объект", icon: saved ? "checkmark" : "book.pages",
                              enabled: !saved) {
                        saved = diary()
                        if saved { Haptics.success() } else { Haptics.warning() }
                    }
                }
            }
        }
    }
}

// MARK: - Запрос рендера HD

/// Всё, что нужно, чтобы нарисовать (и повторить) HD этого вида: эскиз из 3D ровно в рамке пропорции, рецепт, факты
/// сцены, фото товаров, ключ задачи и облик. Снимается сразу (`capture`) — дальше студию можно править, кадр не сдвинется.
struct StudioRenderRun {
    enum Shot: Equatable { case cutaway, eyeLevel, outside }

    let sketch: SketchPasses
    let recipe: RenderRecipe
    let facts: String
    let products: [MaterialReference]
    /// Ключ задачи «render:studio-<номер>:0» (перерисовка — «…:r1»): этапы на плашке, «Остановить», повтор без второй оплаты.
    let requestKey: String
    /// Ключ облика (`RenderJobState.shared`): движок и зерно проекта для этого вида съёмки.
    let look: String
    /// Подпись в «Мои файлы» и на плашке задачи — название проекта.
    let title: String
    let aspect: StudioRenderAspect
    let shot: Shot
    /// Когда начат оплаченный кадр: бесплатная перерисовка — пока сервер его помнит (3 часа).
    let startedAt: Date
    /// Это уже бесплатная перерисовка (вторую сервер не даёт).
    var redrawn = false
    /// «Ещё вариант»: какой по счёту — у каждого своё зерно, иначе ИИ нарисовал бы почти то же самое.
    var variant = 0

    /// Задача на плашке («studio-1A2B3C4D»).
    var jobID: String { RenderJobKey.job(requestKey: requestKey) ?? "studio" }
    /// Номер плашки задачи и Dynamic Island.
    var liveID: String { "render-" + jobID }
    /// Точный 3D‑кадр этого вида — то, что видно в рамке (для сравнения «3D / рендер»).
    var exact: UIImage { sketch.beauty }

    @MainActor var job: RenderJobState { RenderJobState.shared(look) }

    /// Остановить рисование (кнопка «Остановить» на плашке хода).
    @MainActor func stop() { RenderJobs.stop(jobID) }

    /// Разрез «кукольный домик» сверху: ИИ превращает его в фото того же разреза на сером фоне.
    static let cutawayPrompt = "The first image is an exact 3D render of this apartment from the 3D model: a cutaway \"dollhouse\" view from above at an angle, with the walls cut at waist height. Turn it into a photorealistic high-end architectural visualization of exactly this cutaway: real materials and textures in exactly the colours of the 3D render (floors, walls, every piece of furniture), soft natural daylight, soft shadows and global illumination, the same plain light grey background around the apartment. Keep exactly the same camera, perspective and framing; every wall, opening, room and piece of furniture must stay at exactly the same pixel position with the same outline and size; the walls stay cut at the same height; do not add, remove, move, resize or reshape anything; no people, no text, no watermark."

    // MARK: Съёмка

    /// Эскиз и рецепт HD «этого вида». Камера снимается до первого ожидания (ровно то, что на экране; ждём только комнаты,
    /// которые ещё собираются), разбор 2K‑эскиза — вне главного потока. Кадр — ровно рамка `StudioAspectFrame` над 3D. Вид съёмки:
    /// снаружи — дом (рецепт дома, закат); камера на уровне глаз в комнате — интерьер этой комнаты (как «Рендер комнаты»:
    /// факты комнаты, стиль концепции, её мебель); иначе — разрез «кукольный домик» сверху на сером фоне.
    @MainActor static func capture(studio: ProStudioController, aspect: StudioRenderAspect, title: String? = nil) async -> StudioRenderRun? {
        let jobID = "studio-" + String(UUID().uuidString.prefix(8))
        let key = "render:\(jobID):0"
        let project = studio.rooms.first.map { ($0.plan.apartmentID ?? $0.plan.id).uuidString } ?? studio.title
        let name = title ?? studio.title
        let started = Date()

        if studio.mode == .outside, let twin = studio.twin {
            guard let sketch = await outsideSketch(twin, studio: studio, aspect: aspect) else { return nil }
            var recipe = RenderRecipe(feature: .studio, view: .exterior, fov: sketch.fov, aspect: aspect.recipe)
            recipe.light = .golden
            recipe.outside = .sketch
            return StudioRenderRun(sketch: sketch, recipe: recipe, facts: twin.houseFacts, products: [], requestKey: key,
                                   look: "studio-outside-" + project, title: name, aspect: aspect, shot: .outside, startedAt: started)
        }

        // Рецепт разреза просит светло‑серый фон — эскиз снимаем на нём и в вечерней теме.
        let dark = studio.dark
        studio.dark = false
        defer { studio.dark = dark }

        await studio.roomsSettled()
        if let index = eyeRoom(studio) {
            let room = studio.rooms[index]
            guard let sketch = await insideSketch(studio, aspect: aspect, interior: true) else { return nil }
            var facts = Room3DBuilder.facts(plan: room.plan, proposal: room.proposal)
            let context = studio.setting.promptContextEnglish
            if !context.isEmpty { facts += (facts.isEmpty ? "" : " ") + context }
            if studio.evening { facts += " Evening: warm interior lamps are on, dark blue dusk outside." }
            var recipe = RenderRecipe(feature: .studio, view: .interior, fov: sketch.fov, aspect: aspect.recipe)
            recipe.light = studio.evening ? .evening : .day
            recipe.outside = .plain
            recipe.style = LockedShots.style(room.proposal)
            return StudioRenderRun(sketch: sketch, recipe: recipe, facts: facts, products: FurniturePhotos.references(for: room.furniture),
                                   requestKey: key, look: "studio-eye-" + project, title: name, aspect: aspect, shot: .eyeLevel,
                                   startedAt: started)
        }

        guard let sketch = await insideSketch(studio, aspect: aspect, interior: false) else { return nil }
        var facts = cutawayPrompt
        // Тип объекта: у дома — этаж частного дома, у квартиры — квартира в многоэтажке (без сада за окнами).
        // Разрез стоит на сером фоне — вида из окна в нём нет: только тип объекта и запрет дорисовывать сад вокруг.
        if studio.setting.kind.hasExterior {
            let what = studio.wholeHouse ? "this private house" : "this floor of a private house"
            facts = facts.replacingOccurrences(of: "this apartment", with: what)
                .replacingOccurrences(of: "around the apartment", with: "around the house")
        } else {
            if studio.setting.kind == .premises {
                facts = facts.replacingOccurrences(of: "this apartment", with: "these commercial premises")
                    .replacingOccurrences(of: "around the apartment", with: "around the premises")
            }
            facts += " " + studio.setting.promptContextEnglish + " Never add a garden, lawn, plot, terrace or street around it."
        }
        if studio.evening { facts += " Evening: warm interior lamps are on, dark blue dusk outside." }
        var recipe = RenderRecipe(feature: .studio, view: .interior, fov: sketch.fov, aspect: aspect.recipe)
        recipe.light = studio.evening ? .evening : .day
        recipe.outside = .none
        return StudioRenderRun(sketch: sketch, recipe: recipe, facts: facts,
                               products: FurniturePhotos.references(for: studio.rooms.flatMap(\.furniture)), requestKey: key,
                               look: "studio-cutaway-" + project, title: name, aspect: aspect, shot: .cutaway, startedAt: started)
    }

    /// «Картинка 3D»: кадр этого вида без ИИ ровно в рамке пропорции (метка выбора и компас спрятаны) — бесплатно, сразу.
    @MainActor static func draft(studio: ProStudioController, aspect: StudioRenderAspect) -> UIImage? {
        if studio.mode == .outside, let twin = studio.twin {
            let screen = twin.cameraRig.view?.bounds.size ?? studio.view?.bounds.size ?? .zero
            guard screen.width > 1, screen.height > 1 else { return nil }
            let frame = StudioAspectFrame.rect(aspect: aspect, in: screen, insets: studio.stageInsets)
            return shot(scene: twin.scene, camera: twin.cameraNode, screen: screen, frame: frame, long: 2048, hidden: [twin.compass],
                        defaultLighting: twin.cameraRig.view?.autoenablesDefaultLighting ?? false)
        }
        guard let view = studio.view, let camera = view.pointOfView, view.bounds.width > 1, view.bounds.height > 1 else {
            return studio.snapshot().map { aspect.cropped($0) }
        }
        let frame = StudioAspectFrame.rect(aspect: aspect, in: view.bounds.size, insets: studio.stageInsets)
        if let image = shot(scene: view.scene ?? studio.scene, camera: camera, screen: view.bounds.size, frame: frame, long: 2048,
                            hidden: [studio.marker], defaultLighting: view.autoenablesDefaultLighting) {
            return image
        }
        return studio.snapshot().map { aspect.cropped($0) }
    }

    /// Камера стоит на уровне глаз в комнате (или ракурс «От двери»): номер комнаты; иначе nil (вид сверху, снаружи).
    @MainActor static func eyeRoom(_ studio: ProStudioController) -> Int? {
        guard studio.mode == .inside, !(studio.wholeHouse && studio.housePreset == .outside), !studio.rooms.isEmpty else { return nil }
        let node = studio.view?.pointOfView ?? studio.camera
        let eye = node.simdWorldPosition
        let low = studio.cameraRig.heightFraction < 0.1 || studio.cameraPreset == .door
        guard low, eye.y < 2.4 else { return nil }
        return studio.room(at: PlanPoint(x: Double(eye.x), y: Double(eye.z)))
    }

    /// Комнаты: точные проходы с камеры вида в рамке пропорции, 2048 px по длинной стороне (метка выбора спрятана).
    /// Камера «Сверху» (ортогональная) или нет Metal — эскиз только по картинке (кадр экрана в рамке).
    @MainActor private static func insideSketch(_ studio: ProStudioController, aspect: StudioRenderAspect, interior: Bool) async -> SketchPasses? {
        guard let view = studio.view, let camera = view.pointOfView, view.bounds.width > 1, view.bounds.height > 1 else {
            return studio.snapshot().map { SketchPasses(image: aspect.cropped($0)) }
        }
        let screen = view.bounds.size
        let frame = StudioAspectFrame.rect(aspect: aspect, in: screen, insets: studio.stageInsets)
        let shooter = frameCamera(camera, screen: screen, frame: frame)
        if let lens = shooter.camera { StudioLook.plain(lens) }
        // Эскиз — в ровном свете: по нему ИИ видит форму и цвет, а солнце и отражения рисует сам.
        studio.sketching = true
        defer { studio.sketching = false }
        if camera.camera?.usesOrthographicProjection != true, let device = view.device ?? MTLCreateSystemDefaultDevice(),
           let passes = await LockedShots.captureAsync(rig: SketchRig(scene: studio.scene, device: device), scene: studio.scene,
                                                       from: shooter,
                                                       size: aspect.size(long: 2048), interior: interior, hidden: [studio.marker],
                                                       taken: { studio.sketching = false }) {
            return passes
        }
        let hidden = studio.marker.isHidden
        studio.marker.isHidden = true
        defer { studio.marker.isHidden = hidden }
        guard let full = LockedShots.snapshot(view) else { return nil }
        let cut = crop(full, to: frame, of: screen)
        return SketchPasses(image: LockedShots.filled(cut, size: aspect.size(long: 2048)))
    }

    /// Дом снаружи: точные проходы с камеры вида в рамке пропорции (компас спрятан: ИИ превращает его в предмет).
    @MainActor private static func outsideSketch(_ twin: TwinSceneController, studio: ProStudioController, aspect: StudioRenderAspect) async -> SketchPasses? {
        // Кадр для ИИ — с небом и травой участка, а не с бетоном вокруг макета.
        twin.shootsPhoto = true; defer { twin.shootsPhoto = false }
        let screen = twin.cameraRig.view?.bounds.size ?? studio.view?.bounds.size ?? CGSize(width: 3, height: 4)
        let frame = StudioAspectFrame.rect(aspect: aspect, in: screen, insets: studio.stageInsets)
        if let device = MTLCreateSystemDefaultDevice(),
           let passes = await LockedShots.captureAsync(rig: SketchRig(scene: twin.scene, device: device), scene: twin.scene,
                                                       from: frameCamera(twin.cameraNode, screen: screen, frame: frame),
                                                       size: aspect.size(long: 2048), interior: false, hidden: [twin.compass],
                                                       taken: { twin.shootsPhoto = false }) {
            return passes
        }
        twin.shootsPhoto = true
        return shot(scene: twin.scene, camera: twin.cameraNode, screen: screen, frame: frame, long: 1536, hidden: [twin.compass])
            .map { SketchPasses(image: $0) }
    }

    /// Камера кадра рамки `frame` (точки экрана размера `screen`) с той же точки: смотрит в середину рамки, угол обзора —
    /// ровно её ширина. Что в рамке на экране, то и в кадре. Узел не в сцене (снимки берут у него камеру и положение).
    static func frameCamera(_ camera: SCNNode, screen: CGSize, frame: CGRect) -> SCNNode {
        let node = SCNNode()
        let lens = (camera.camera?.copy() as? SCNCamera) ?? SCNCamera()
        let width = Double(screen.width), height = Double(screen.height)
        node.camera = lens
        node.simdTransform = camera.simdWorldTransform
        guard width > 1, height > 1, frame.width > 1, frame.height > 1, !lens.usesOrthographicProjection else { return node }
        let halfAcross = tan(RenderSketch.horizontalFOV(lens, aspect: width / height) * Double.pi / 360)
        let halfUp = halfAcross * height / width
        // Направление на точку экрана в осях камеры (смотрит вдоль −Z, X — вправо, Y — вверх).
        func ray(_ x: CGFloat, _ y: CGFloat) -> SIMD3<Double> {
            SIMD3<Double>((2 * Double(x) / width - 1) * halfAcross, (1 - 2 * Double(y) / height) * halfUp, -1)
        }
        let middle = ray(frame.midX, frame.midY)
        let yaw = -atan(middle.x)
        let pitch = atan2(middle.y, (1 + middle.x * middle.x).squareRoot())
        let turn = simd_quatf(angle: Float(yaw), axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: Float(pitch), axis: SIMD3<Float>(1, 0, 0))
        let left = simd_normalize(ray(frame.minX, frame.midY)), right = simd_normalize(ray(frame.maxX, frame.midY))
        let across = acos(max(-1, min(1, simd_dot(left, right))))
        lens.projectionDirection = .horizontal
        lens.fieldOfView = CGFloat(min(170, max(1, across * 180 / Double.pi)))
        node.simdTransform = camera.simdWorldTransform * simd_float4x4(turn)
        return node
    }

    /// Кадр рамки `frame` сразу в её пропорции (длинная сторона — `long` px); `hidden` на время снимка спрятаны.
    /// Ортогональная камера — кадр всего экрана, вырезанная рамка.
    @MainActor static func shot(scene: SCNScene, camera: SCNNode, screen: CGSize, frame: CGRect, long: CGFloat,
                                hidden: [SCNNode], defaultLighting: Bool = false) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice(), screen.width > 1, screen.height > 1, frame.width > 1, frame.height > 1 else { return nil }
        let ortho = camera.camera?.usesOrthographicProjection == true
        let shooter: SCNNode
        if ortho {
            shooter = SCNNode()
            shooter.camera = camera.camera?.copy() as? SCNCamera
            shooter.simdTransform = camera.simdWorldTransform
        } else {
            shooter = frameCamera(camera, screen: screen, frame: frame)
        }
        scene.rootNode.addChildNode(shooter)
        defer { shooter.removeFromParentNode() }
        let was = hidden.map(\.isHidden)
        hidden.forEach { $0.isHidden = true }
        defer { for (node, state) in zip(hidden, was) { node.isHidden = state } }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = shooter
        renderer.autoenablesDefaultLighting = defaultLighting
        let ratio = frame.width / frame.height
        if ortho {
            let k = long / max(screen.width, screen.height)
            let full = renderer.snapshot(atTime: 0, with: CGSize(width: (screen.width * k).rounded(), height: (screen.height * k).rounded()),
                                         antialiasingMode: .multisampling4X)
            return crop(full, to: frame, of: screen)
        }
        let size = ratio >= 1 ? CGSize(width: long, height: (long / ratio).rounded()) : CGSize(width: (long * ratio).rounded(), height: long)
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }

    /// Часть `rect` (точки экрана размера `screen`) картинки всего экрана.
    static func crop(_ image: UIImage, to rect: CGRect, of screen: CGSize) -> UIImage {
        guard let cg = image.cgImage, screen.width > 0, screen.height > 0 else { return image }
        let kx = CGFloat(cg.width) / screen.width, ky = CGFloat(cg.height) / screen.height
        let pixels = CGRect(x: rect.minX * kx, y: rect.minY * ky, width: rect.width * kx, height: rect.height * ky).integral
            .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard pixels.width > 1, pixels.height > 1, let part = cg.cropping(to: pixels) else { return image }
        return UIImage(cgImage: part, scale: 1, orientation: image.imageOrientation)
    }

    // MARK: Рисование

    /// Нарисовать HD по этому запросу через общий конвейер (проверка геометрии, перерисовка точнее, точный 3D вместо
    /// искажённого). Плашка задачи и Dynamic Island: «Рендер HD», этапы, «Остановить»; готовое — в «Мои файлы» с названием
    /// проекта. Каждое нажатие — свой запуск (движок и зерно облика проекта сохраняются, запас перерисовок — новый).
    @MainActor static func render(_ run: StudioRenderRun, store: AppStore, seedOffset: Int = 0,
                                  job given: RenderJobState? = nil) async throws -> LockedRenderResult {
        let job = given ?? run.job
        let started = job.begin(frames: 1)
        job.report(nil)
        RenderJobs.clear(run.jobID)
        let title = (run.redrawn ? "Перерисовка" : "Рендер").tr
        LiveProgress.shared.start(run.liveID, kind: "render", title: title, symbol: "sparkles",
                                  stage: "Рисуем рендер этого вида…".tr, place: run.title,
                                  expected: RenderSpeed.hdSeconds(fast: store.renderFast),
                                  stop: { RenderJobs.stop(run.jobID) },
                                  // «Повторить» — тот же ключ кадра: дорисованный за время обрыва сервер отдаёт готовым.
                                  retry: { Task { _ = try? await render(run, store: store, seedOffset: seedOffset, job: given) } })
        var request = LockedRenderRequest(sketch: run.sketch, recipe: run.recipe, facts: run.facts)
        request.products = run.products
        request.requestKey = run.requestKey
        request.library = .renders
        request.libraryTitle = run.title.isEmpty ? nil : run.title
        // Отделку и мебель в студии меняют между рендерами: опорный кадр прошлого рендера тянул бы ИИ к старым материалам.
        request.useAnchor = false
        // Повторы проверки идут зерном +0…+2, перерисовка — +7: варианты шагают через них.
        request.seedOffset = seedOffset + run.variant * 20
        request.run = started
        do {
            let result = try await GeometryLockedRender.render(request, job: job, store: store)
            LiveProgress.shared.finish(run.liveID, stage: result.doneMessage(), action: "Смотреть".tr)
            if result.fallback { Haptics.warning() } else { Haptics.success() }
            store.track(run.redrawn ? "studio_redraw" : "studio_hd")
            return result
        } catch {
            job.report(nil)
            LiveProgress.shared.finish(run.liveID, stage: isStop(error) ? "Остановлено".tr : error.localizedDescription, failed: true)
            throw error
        }
    }

    /// Остановили сами (плашка, «Остановить»): не ошибка для человека.
    static func isStop(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let stop = error as? RenderStop, stop == .cancelled { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        return false
    }

    /// «Ещё вариант» того же вида — новый оплаченный кадр: студию могли уже повернуть или поправить, а просят этот.
    func another() -> StudioRenderRun {
        let key = "render:studio-" + String(UUID().uuidString.prefix(8)) + ":0"
        return StudioRenderRun(sketch: sketch, recipe: recipe, facts: facts, products: products, requestKey: key, look: look,
                               title: title, aspect: aspect, shot: shot, startedAt: Date(), variant: variant + 1)
    }

    /// Тот же кадр как бесплатная перерисовка: ключ «<кадр>:r1» (сервер даёт её один раз в пределах 3 часов).
    func redrawRequest() -> StudioRenderRun {
        StudioRenderRun(sketch: sketch, recipe: recipe, facts: facts, products: products, requestKey: requestKey + ":r1", look: look,
                        title: title, aspect: aspect, shot: shot, startedAt: startedAt, redrawn: true, variant: variant)
    }
}

// MARK: - Бесплатная перерисовка

/// «Не понравился рендер — перерисовка бесплатно»: тот же эскиз и рецепт, новое зерно, ключ «<кадр>:r1». Сервер рисует
/// её за свой счёт, если оплаченный кадр «<кадр>:a1» готов не больше 3 часов назад, и один раз на кадр (таблица цен
/// версии 3 и выше). Оплата выключена — перерисовка просто ещё один бесплатный кадр.
@MainActor enum StudioRedraw {
    /// Сколько после оплаты кадра перерисовка ещё бесплатна (с запасом к 3 часам кэша сервера).
    static let window: TimeInterval = 3 * 3600 - 10 * 60
    /// Сдвиг зерна перерисовки: за пределами повторов проверки (они идут зерном +0…+2).
    static let seedOffset = 7
    /// Ключи кадров, у которых бесплатная перерисовка уже была (на время работы приложения).
    private static var used: Set<String> = []
    /// Ответ сервера, что бесплатной у кадра больше нет, — слово в слово.
    private static let refused = "Бесплатная перерисовка этого рендера уже использована или прошло больше 3 часов. Новый рендер — по цене на кнопке."

    /// Сервер даёт бесплатную перерисовку (или оплата выключена).
    static var supported: Bool {
        guard let me = BillingCenter.shared.me else { return false }
        guard me.enabled else { return true }
        guard let pricing = me.pricing else { return false }
        return pricing.version >= 3 && pricing.redrawsFree == true
    }

    /// Можно ли сейчас перерисовать этот кадр бесплатно: не перерисовка сама, ещё не перерисовывали, не позже окна.
    static func available(_ run: StudioRenderRun?) -> Bool {
        guard let run, !run.redrawn, !used.contains(run.requestKey), supported else { return false }
        return Date().timeIntervalSince(run.startedAt) < window
    }

    /// Бесплатная перерисовка `previous` (ход — на плашке задачи и в `job`). После неё бесплатной перерисовки у этого
    /// кадра больше нет: кнопка показывает обычную цену.
    static func run(_ previous: StudioRenderRun, job: RenderJobState, store: AppStore) async throws -> LockedRenderResult {
        do {
            let result = try await StudioRenderRun.render(previous.redrawRequest(), store: store, seedOffset: seedOffset, job: job)
            used.insert(previous.requestKey)
            return result
        } catch {
            // Остановили, оборвалась связь, сервер занят или ИИ не ответил — перерисовки не было: бесплатная остаётся (тот же
            // ключ сервер нарисует или отдаст готовую из кэша). Больше её нет, только когда об этом сказал сервер.
            if case ClaudeError.api(let text) = error, text == refused.tr { used.insert(previous.requestKey) }
            throw error
        }
    }
}

import SwiftUI
import SceneKit
import Metal

// MARK: - «Снимок этого вида»: черновик (бесплатно, сразу), рендер HD (цена на кнопке), 360° здесь и кино‑прогулка
//
// Здесь — всё для рендера из студии: карточка под живым 3D (`StudioRenderCard`), рамка выбранной пропорции над 3D
// (`StudioAspectFrame`), маленькая плашка хода (`StudioRenderProgress`), экран готового кадра (`StudioRenderResult`),
// цены с кнопок (`StudioRenderPricing`), сам запрос HD (`StudioRenderRun`), бесплатная перерисовка (`StudioRedraw`)
// и «360° здесь» (`StudioLive360`). Где что стоит на экране и когда открывается — решает ProStudio.swift.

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

    /// Короткая цена в строку кнопки («360° здесь · 24»): число кредитов без слова, остальное — как `text`.
    var short: String {
        if case .credits(let n) = self { return "\(n)" }
        return text
    }

    var credits: Int? {
        if case .credits(let n) = self { return n }
        return nil
    }

    var isLoading: Bool { self == .loading }
}

/// Цены кнопок «Снимка этого вида» — из тех же источников, что и сами функции: кадр HD — `GeometryLockedRender.credits`
/// (одна цена кадра по движку сервера), 360° точки — `Live360V2.price`, кино‑прогулка — `CineWalkPipeline.price`
/// по карте той прогулки, что откроет студия. Пакет функции — «Из пакета»; оплата выключена — «бесплатно».
@MainActor enum StudioRenderPricing {
    /// «Рендер HD»: один кадр.
    static func hd() -> StudioPrice {
        price(frames: 1, credits: GeometryLockedRender.credits(frames: 1) ?? BillingCenter.shared.credits(for: "imageEdit"))
    }

    /// «360° здесь»: одна точка — шесть кадров. С `studio` — по точке, которую снимет прогулка: уже нарисована —
    /// «бесплатно» (откроется готовая); nil — снять негде (камера не у комнаты).
    static func live360(studio: ProStudioController? = nil) -> StudioPrice? {
        if let studio {
            guard let spot = StudioLive360.spot(studio) else { return nil }
            if spot.ready { return .free }
        }
        return price(frames: 6, credits: Live360V2.price(points: 1))
    }

    /// «Кино‑прогулка»: недостающие кадры по карте прогулки студии (готовые оплачены — 0 → «бесплатно»).
    /// Без `studio` карты нет — цену покажет прогулка (nil).
    static func cine(studio: ProStudioController? = nil) -> StudioPrice? {
        guard let studio, let frames = StudioLive360.cineFrames(studio) else { return nil }
        guard frames > 0 else { return BillingCenter.shared.me == nil && !billingUnavailable ? .loading : .free }
        return price(frames: frames, credits: StudioLive360.cineCredits(studio))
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

// MARK: - Карточка «Снимок этого вида»

/// Карточка внизу под живым 3D (не системный лист: 3D, ползунок высоты и голос остаются доступны): заголовок
/// и пропорции 4:3 | 16:9 | 9:16, «Черновик — бесплатно, сразу» и «Рендер HD — цена» рядом, «360° здесь · цена»
/// и «Кино‑прогулка · цена», внизу — обещание про перерисовку и цену. Действия выполняет студия.
/// `studio` — посчитать цены 360° и кино по месту камеры и подготовить «360° здесь» (точка прогулки);
/// `floating` — на iPad карточка плавает (все углы скруглены); `onHeight` — высота карточки для раскладки хрома.
struct StudioRenderCard: View {
    @Binding var aspect: StudioRenderAspect
    let hd: StudioPrice
    let live360: StudioPrice?
    let cine: StudioPrice?
    let balance: Int?
    let busy: Bool
    let showsWalks: Bool
    let draft: () -> Void
    let makeHD: () -> Void
    let live360Here: () -> Void
    let cineWalk: () -> Void
    let topUp: () -> Void
    let close: () -> Void
    let studio: ProStudioController?
    let floating: Bool
    let onHeight: ((CGFloat) -> Void)?

    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pull: CGFloat = 0
    /// Цены 360° и кино по месту камеры (считаются при открытии карточки).
    @State private var walk: WalkInfo?
    @State private var note: String?
    @State private var refreshing = false

    private struct WalkInfo: Equatable {
        var live360: StudioPrice?
        var hereReady: Bool
        var cine: StudioPrice?
    }

    init(aspect: Binding<StudioRenderAspect>, hd: StudioPrice, live360: StudioPrice?, cine: StudioPrice?, balance: Int?, busy: Bool,
         showsWalks: Bool, draft: @escaping () -> Void, makeHD: @escaping () -> Void, live360Here: @escaping () -> Void,
         cineWalk: @escaping () -> Void, topUp: @escaping () -> Void, close: @escaping () -> Void,
         studio: ProStudioController? = nil, floating: Bool = false, onHeight: ((CGFloat) -> Void)? = nil) {
        _aspect = aspect
        self.hd = hd
        self.live360 = live360
        self.cine = cine
        self.balance = balance
        self.busy = busy
        self.showsWalks = showsWalks
        self.draft = draft
        self.makeHD = makeHD
        self.live360Here = live360Here
        self.cineWalk = cineWalk
        self.topUp = topUp
        self.close = close
        self.studio = studio
        self.floating = floating
        self.onHeight = onHeight
    }

    // MARK: Цены на экране

    /// Цена HD: студия передала «…», а баланс уже пришёл (или сервера оплаты нет) — своя, свежая.
    private var hdPrice: StudioPrice { hd == .loading ? StudioRenderPricing.hd() : hd }
    private var shownBalance: Int? { balance ?? StudioRenderPricing.balance }
    /// Не хватает на HD: сколько нужно (кнопка зовёт «Пополнить»).
    private var hdShortfall: Int? { StudioRenderPricing.shortfall(hdPrice, balance: shownBalance) }
    private var live360Price: StudioPrice? {
        guard let walk else { return live360 }
        return walk.live360
    }
    private var cinePrice: StudioPrice? { walk?.cine ?? cine }
    /// Бесплатная перерисовка, обещанная внизу, есть на самом деле (сервер её даёт или оплата выключена).
    private var redrawPromised: Bool { StudioRedraw.supported || StudioRenderPricing.billingUnavailable }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(spacing: 10) {
                draftButton
                hdButton
            }
            if showsWalks {
                HStack(spacing: 8) {
                    walkButton(live360Title, enabled: live360Enabled, accessibility: live360Accessibility) { tap360() }
                    walkButton(cineTitle, enabled: cinePrice?.isLoading != true, accessibility: cineAccessibility) {
                        Haptics.tap()
                        cineWalk()
                    }
                }
            }
            footer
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
        .task {
            if studio != nil {
                await Task.yield()
                updateWalk()
            }
            refreshing = true
            await billing.refresh()
            refreshing = false
            if studio != nil { updateWalk() }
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

    // MARK: Заголовок и пропорции

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Снимок этого вида")
                .font(.system(size: 17, weight: .heavy)).tracking(-0.3)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            aspectChips
            Button {
                Haptics.tap()
                close()
            } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(Theme.panelRaised, in: Circle())
                    .tapArea(7)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
    }

    /// Три чипа 52 × 36 в серой дорожке; выбранный — белый.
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
                        .font(.system(size: 13, weight: on ? .bold : .semibold))
                        .monospacedDigit()
                        .foregroundStyle(on ? Theme.ink : Theme.segmentLabel)
                        .frame(width: 52, height: 36)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel)
                                    .shadow(color: Theme.cardShadowTight, radius: 2, x: 0, y: 1)
                            }
                        }
                        .tapArea(4, .vertical)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(option.title))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Черновик и HD

    /// «Черновик — бесплатно, сразу»: кадр этого вида без ИИ.
    private var draftButton: some View {
        Button {
            Haptics.tap()
            draft()
        } label: {
            VStack(spacing: 2) {
                Text("Черновик").font(.system(size: 15, weight: .heavy)).foregroundStyle(Theme.accentDeep)
                Text("бесплатно, сразу").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressScale)
    }

    /// «Рендер HD — 4 кредита»: цена на самой кнопке. Не хватает кредитов — «Пополнить · нужно 4 кредита».
    private var hdButton: some View {
        let price = hdPrice
        let short = hdShortfall
        return Button {
            Haptics.tap()
            if price.isLoading {
                Task {
                    refreshing = true
                    await billing.refresh()
                    refreshing = false
                }
            } else if short != nil {
                topUp()
            } else {
                makeHD()
            }
        } label: {
            VStack(spacing: 2) {
                if busy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(Theme.onAccent)
                        Text("Рисуем…").font(.system(size: 15, weight: .heavy))
                    }
                } else {
                    Text((short != nil ? "Пополнить" : "Рендер HD").tr).font(.system(size: 15, weight: .heavy))
                }
                Group {
                    if let short {
                        Text(String(format: "нужно %@".tr, CreditsText.count(short)))
                    } else if price.isLoading {
                        HStack(spacing: 4) {
                            if refreshing { ProgressView().controlSize(.mini).tint(Theme.onAccent) }
                            Text("цена…")
                        }
                    } else {
                        Text(price.text).monospacedDigit()
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .opacity(0.92)
            }
            .foregroundStyle(Theme.onAccent)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(busy ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .disabled(busy)
        .accessibilityLabel(Text(hdAccessibility(price, short: short)))
    }

    private func hdAccessibility(_ price: StudioPrice, short: Int?) -> String {
        if busy { return "Рендер HD".tr + ", " + "Рисуем…".tr }
        if let short { return "Пополнить".tr + ", " + String(format: "нужно %@".tr, CreditsText.count(short)) }
        return "Рендер HD".tr + ", " + (price.isLoading ? "цена…".tr : price.text)
    }

    // MARK: 360° здесь и кино‑прогулка

    private var live360Title: String {
        let title = "360° здесь".tr
        if walk?.hereReady == true { return title + " · " + "смотреть".tr }
        guard let price = live360Price else { return title }
        return title + " · " + price.short
    }

    private var live360Enabled: Bool {
        if walk != nil, walk?.live360 == nil { return false }
        return live360Price?.isLoading != true
    }

    private var live360Accessibility: String {
        if walk?.hereReady == true { return "360° здесь".tr + ", " + "смотреть".tr }
        guard let price = live360Price else { return "360° здесь".tr }
        return "360° здесь".tr + ", " + price.text
    }

    private var cineTitle: String {
        let title = "Кино‑прогулка".tr
        guard let price = cinePrice else { return title }
        if price == .free, billing.me?.enabled == true { return title + " · " + "смотреть".tr }
        return title + " · " + price.short
    }

    private var cineAccessibility: String {
        guard let price = cinePrice else { return "Кино‑прогулка".tr }
        return "Кино‑прогулка".tr + ", " + price.text
    }

    private func walkButton(_ title: String, enabled: Bool, accessibility: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(enabled ? Theme.ink : Theme.faint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .disabled(!enabled)
        .accessibilityLabel(Text(accessibility))
    }

    /// «360° здесь»: прогулка встанет туда, где камера студии, и снимет (или сразу откроет) 360° этой точки.
    private func tap360() {
        Haptics.tap()
        if let studio {
            guard StudioLive360.prepare(studio, shownReady: walk?.hereReady) else {
                note = "Повернитесь к комнате — 360° снимается внутри неё".tr
                return
            }
        }
        live360Here()
    }

    private func updateWalk() {
        guard let studio, showsWalks else { return }
        let spot = StudioLive360.spot(studio)
        let point: StudioPrice? = spot.map { $0.ready ? .free : StudioRenderPricing.live360() ?? .loading }
        walk = WalkInfo(live360: point, hereReady: spot?.ready == true, cine: StudioRenderPricing.cine(studio: studio))
    }

    // MARK: Низ карточки

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let note {
                Text(note)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text((redrawPromised ? "Не понравился рендер — перерисовка бесплатно. Цена всегда на кнопке, до запуска."
                                 : "Цена всегда на кнопке, до запуска.").tr)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if hdShortfall != nil, let shownBalance {
                Button {
                    Haptics.tap()
                    topUp()
                } label: {
                    HStack(spacing: 4) {
                        Text(String(format: "На счёте: %@".tr, CreditsText.count(shownBalance)))
                            .foregroundStyle(Theme.inkSecondary)
                        Text("Пополнить").foregroundStyle(Theme.accentDeep)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accentDeep)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .frame(minHeight: 32)
                    .tapArea(6, .vertical)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Рамка пропорции над 3D

/// Рамка выбранной пропорции над живым 3D: вне рамки — притемнено. Что в рамке, то и в кадре черновика и HD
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
                Color.black.opacity(0.32)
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
                    .strokeBorder(Color.white.opacity(0.95), lineWidth: 2)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .shadow(color: .black.opacity(0.25), radius: 3)
                Text(aspect.title)
                    .font(.system(size: 11, weight: .heavy)).monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.white.opacity(0.92), in: Capsule())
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
                Text("Рендер HD").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.ink)
                TimelineView(.periodic(from: started, by: 1)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(started)))
                    Text(stage + " · " + String(format: "%lld:%02lld", seconds / 60, seconds % 60))
                        .font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                stopping = true
                stop()
            } label: {
                Text("Остановить")
                    .font(.system(size: 13, weight: .bold))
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
        .frame(minHeight: 48)
        .frame(maxWidth: 360)
        .glassSurface(in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - Готовый кадр

/// Готовый кадр во весь экран (сверху место под строку студии с голосом): кадр можно приблизить двумя пальцами.
/// Черновик → «Рендер HD · цена» того же вида; HD → «Поделиться», «Перерисовать бесплатно» (пока есть) или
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero
    @State private var comparing = false
    @State private var saved = false

    init(image: UIImage, kind: Kind, hdPrice: StudioPrice, busy: Bool,
         makeHD: @escaping () -> Void, redraw: (() -> Void)?, share: @escaping () -> Void, close: @escaping () -> Void,
         before: UIImage? = nil, diary: (() -> Bool)? = nil, topInset: CGFloat = StudioChromeMetrics.topReserve) {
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
    }

    private var caption: String {
        switch kind {
        case .draft: return "Черновик этого вида · сохранён в «Мои файлы»".tr
        case .hd: return "Рендер HD · сохранён в «Мои файлы»".tr
        case .fallback: return GeometryLockedRender.fallbackNote.tr
        }
    }

    private var price: StudioPrice { hdPrice == .loading ? StudioRenderPricing.hd() : hdPrice }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                picture
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                Text(caption)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(kind == .fallback ? Theme.ink : Theme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(kind == .fallback ? Color(red: 1, green: 0.93, blue: 0.82) : Color.white.opacity(0.92), in: Capsule())
                    .padding(.horizontal, 20)
                actions
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            .padding(.top, topInset)
        }
        .transition(.opacity)
    }

    // MARK: Кадр

    @ViewBuilder private var picture: some View {
        if comparing, let before {
            BeforeAfterSlider(before: before, after: image)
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
                .accessibilityLabel(Text((kind == .draft ? "Черновик" : "Рендер HD").tr))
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
                    secondary("Поделиться", icon: "square.and.arrow.up") { share() }
                case .hd:
                    if let redraw {
                        secondary("Перерисовать бесплатно", icon: "arrow.triangle.2.circlepath", enabled: !busy) { redraw() }
                    } else {
                        secondary(hdLine("Ещё вариант"), icon: "sparkles", enabled: !busy && !price.isLoading) { makeHD() }
                    }
                }
                secondary("К 3D", icon: "cube") { close() }
                more
            }
        }
    }

    /// Главная кнопка: после черновика — HD этого же вида; после HD — «Поделиться»; после точного 3D — перерисовка.
    @ViewBuilder private var primary: some View {
        switch kind {
        case .draft:
            primaryButton(busy ? "Рисуем…".tr : hdLine("Рендер HD"), icon: "sparkles", enabled: !busy && !price.isLoading) { makeHD() }
        case .hd:
            primaryButton("Поделиться".tr, icon: "square.and.arrow.up", enabled: true) { share() }
        case .fallback:
            if let redraw {
                primaryButton(busy ? "Рисуем…".tr : "Перерисовать бесплатно".tr, icon: "arrow.triangle.2.circlepath", enabled: !busy) { redraw() }
            } else {
                primaryButton(busy ? "Рисуем…".tr : hdLine("Рендер HD"), icon: "sparkles", enabled: !busy && !price.isLoading) { makeHD() }
            }
        }
    }

    /// «Рендер HD · 4 кредита»: цена на кнопке.
    private func hdLine(_ title: String) -> String {
        title.tr + " · " + (price.isLoading ? "цена…".tr : price.text)
    }

    private func primaryButton(_ title: String, icon: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                if busy, kind != .hd {
                    ProgressView().controlSize(.small).tint(Theme.onAccent)
                } else {
                    Image(systemName: icon).font(.system(size: 15, weight: .bold))
                }
                Text(title).font(.system(size: 15.5, weight: .heavy)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.accent, in: Capsule())
            .opacity(enabled ? 1 : 0.6)
            .contentShape(Capsule())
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
                Image(systemName: icon).font(.system(size: 13, weight: .bold))
                Text(title.tr).font(.system(size: 13.5, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(enabled ? Theme.paperInk : Theme.faint)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.white, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.pressScale)
        .disabled(!enabled)
    }

    /// Редкое — под «⋯»: сравнить с 3D, в фото‑дневник проекта.
    @ViewBuilder private var more: some View {
        if before != nil || diary != nil {
            Menu {
                if before != nil {
                    Button {
                        if reduceMotion { comparing.toggle() } else { withAnimation(.snappy(duration: 0.25)) { comparing.toggle() } }
                    } label: {
                        Label((comparing ? "Только рендер" : "Сравнить с 3D").tr, systemImage: "rectangle.split.2x1")
                    }
                }
                if let diary {
                    Button {
                        saved = diary()
                        if saved { Haptics.success() } else { Haptics.warning() }
                    } label: {
                        Label((saved ? "Сохранено в фото‑дневник" : "В фото‑дневник проекта").tr, systemImage: saved ? "checkmark" : "book.pages")
                    }
                    .disabled(saved)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.paperInk)
                    .frame(width: 44, height: 44)
                    .background(Color.white, in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel(Text("Ещё"))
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

    /// Эскиз и рецепт HD «этого вида». Камера снимается до первого ожидания (ровно то, что на экране), разбор 2K‑эскиза —
    /// вне главного потока. Кадр — ровно рамка `StudioAspectFrame` над 3D. Вид съёмки:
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

    /// «Черновик»: кадр этого вида без ИИ ровно в рамке пропорции (метка выбора и компас спрятаны) — бесплатно, сразу.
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
        if camera.camera?.usesOrthographicProjection != true, let device = view.device ?? MTLCreateSystemDefaultDevice(),
           let passes = await LockedShots.captureAsync(rig: SketchRig(scene: studio.scene, device: device), scene: studio.scene,
                                                       from: frameCamera(camera, screen: screen, frame: frame),
                                                       size: aspect.size(long: 2048), interior: interior, hidden: [studio.marker]) {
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
        let screen = twin.cameraRig.view?.bounds.size ?? studio.view?.bounds.size ?? CGSize(width: 3, height: 4)
        let frame = StudioAspectFrame.rect(aspect: aspect, in: screen, insets: studio.stageInsets)
        if let device = MTLCreateSystemDefaultDevice(),
           let passes = await LockedShots.captureAsync(rig: SketchRig(scene: twin.scene, device: device), scene: twin.scene,
                                                       from: frameCamera(twin.cameraNode, screen: screen, frame: frame),
                                                       size: aspect.size(long: 2048), interior: false, hidden: [twin.compass]) {
            return passes
        }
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
        let title = (run.redrawn ? "Перерисовка" : "Рендер HD").tr
        LiveProgress.shared.start(run.liveID, kind: "render", title: title, symbol: "sparkles",
                                  stage: "Рисуем фотореалистичный рендер этого вида…".tr, place: run.title, expected: 45,
                                  stop: { RenderJobs.stop(run.jobID) })
        var request = LockedRenderRequest(sketch: run.sketch, recipe: run.recipe, facts: run.facts)
        request.products = run.products
        request.requestKey = run.requestKey
        request.library = .renders
        request.libraryTitle = run.title.isEmpty ? nil : run.title
        // Отделку и мебель в студии меняют между рендерами: опорный кадр прошлого рендера тянул бы ИИ к старым материалам.
        request.useAnchor = false
        request.seedOffset = seedOffset
        request.run = started
        do {
            let result = try await GeometryLockedRender.render(request, job: job, store: store)
            LiveProgress.shared.finish(run.liveID, stage: result.fallback ? GeometryLockedRender.fallbackNote.tr : "Рендер готов".tr,
                                       action: "Смотреть".tr)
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

    /// Ошибка рендера к человеку: понятный текст помощника, а не кончились кредиты — с кнопкой «Пополнить».
    /// Остановку сами не показываем.
    @MainActor static func failed(_ error: Error) {
        guard !isStop(error) else { return }
        HelperCenter.shared.failed(error, action: "Рендер HD".tr)
        Haptics.warning()
    }

    /// Тот же кадр как бесплатная перерисовка: ключ «<кадр>:r1» (сервер даёт её один раз в пределах 3 часов).
    func redrawRequest() -> StudioRenderRun {
        StudioRenderRun(sketch: sketch, recipe: recipe, facts: facts, products: products, requestKey: requestKey + ":r1", look: look,
                        title: title, aspect: aspect, shot: shot, startedAt: startedAt, redrawn: true)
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
        used.insert(previous.requestKey)
        return try await StudioRenderRun.render(previous.redrawRequest(), store: store, seedOffset: seedOffset, job: job)
    }
}

// MARK: - «360° здесь»

/// «360° здесь» из студии: та же прогулка, что открывает студия, встаёт туда, где камера студии, и снимает 360° ближайшей
/// точки съёмки этой комнаты (шесть кадров, один раз; готовая точка открывается сразу и бесплатно).
@MainActor enum StudioLive360 {
    /// Точка прогулки для «360° здесь»: где встать (координаты карты прогулки, комната — номер в ней), какую точку снимать,
    /// готова ли она уже и как называется комната.
    struct Spot: Equatable {
        let eye: StudioEyePosition
        let point: CapturePoint
        let ready: Bool
        let room: String
    }

    /// Карта прогулки, которую откроет студия (`ProStudioView.openWalk`): этаж дома, квартира или одна комната,
    /// и проёмы лестниц в полу этажа (над ними точек съёмки нет).
    private struct Walk {
        let map: WalkMap
        let holes: [[PlanPoint]]
        let key: String
        let points: [CapturePoint]
    }

    /// Карта и точки — по правке студии (`revision`) и этажу: собираются один раз, а не на каждой перерисовке.
    private static var cache: (studio: ObjectIdentifier, revision: Int, level: Int, rooms: Int, walk: Walk)?
    private static var cineCache: (studio: ObjectIdentifier, revision: Int, level: Int, at: Date, frames: Int, credits: Int?)?

    private static func walk(_ studio: ProStudioController) -> Walk? {
        guard !studio.rooms.isEmpty else { return nil }
        let id = ObjectIdentifier(studio)
        if let cache, cache.studio == id, cache.revision == studio.revision, cache.level == studio.level, cache.rooms == studio.rooms.count {
            return cache.walk
        }
        let plans: [FloorPlan] = studio.rooms.map { room in
            var plan = room.plan
            if let proposal = room.proposal { plan.proposals = [proposal] }
            return plan
        }
        var map: WalkMap?
        var holes: [[PlanPoint]] = []
        // Дом в несколько этажей: прогулка по всему дому с открытого этажа (как `openWalk`).
        if studio.levels.count > 1, let first = studio.plans.first {
            var all = studio.plans
            for plan in plans { if let i = all.firstIndex(where: { $0.id == plan.id }) { all[i] = plan } }
            let apartment = Apartment(id: first.apartmentID ?? first.id, name: studio.title, rooms: all)
            if let house = WalkHouse(apartment: apartment) {
                let floor = house.floor(studio.level) ?? house.floors[0]
                map = floor.map
                holes = house.cuts(level: floor.level).values.flatMap(\.floorHoles)
            }
        }
        if map == nil {
            if plans.count > 1 {
                map = WalkMap(layout: Apartment(id: plans[0].apartmentID ?? plans[0].id, name: studio.title, rooms: plans).layout)
            } else {
                map = WalkMap(layout: Apartment(id: plans[0].id, name: plans[0].name, rooms: [plans[0]]).layout)
            }
        }
        guard let map else { return nil }
        let walk = Walk(map: map, holes: holes, key: Live360Store.key(rooms: map.rooms.map(\.plan)),
                        points: CapturePoints.rooms(map: map, holes: holes))
        cache = (id, studio.revision, studio.level, studio.rooms.count, walk)
        return walk
    }

    /// Точка «360° здесь»: комната, где стоит камера (иначе та, что видна), и ближайшая к камере точка съёмки в ней.
    static func spot(_ studio: ProStudioController) -> Spot? {
        guard studio.mode != .outside, let walk = walk(studio) else { return nil }
        let eye = studio.eyePosition()
        let index = eye.map(\.room) ?? studio.visibleRoom()
        guard studio.rooms.indices.contains(index) else { return nil }
        let room = studio.rooms[index]
        guard let target = walk.map.rooms.firstIndex(where: { $0.id == room.plan.id }) else { return nil }
        let walkRoom = walk.map.rooms[target]
        // Студия держит комнату в своих координатах квартиры, прогулка — в своих: перевод по контуру комнаты.
        let (turn, shift) = StudioRoom.transform(from: room.plan.floorPolygon, to: walkRoom.plan.floorPolygon)
        let c = cos(turn), s = sin(turn)
        func toWalk(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + shift.x, y: p.x * s + p.y * c + shift.y) }
        var here = walkRoom.label
        var yaw = 0.0
        // Камера студии — в координатах своей комнаты (`StudioEyePosition`): в прогулку — тем же переводом по контуру.
        if let eye {
            let inside = toWalk(eye.point)
            if walkRoom.plan.contains(inside) { here = inside }
            yaw = eye.yaw + turn
        }
        let candidates = walk.points.filter { $0.room == target && !$0.exterior }
        guard let best = candidates.min(by: { $0.point.distance(to: here) < $1.point.distance(to: here) }) else { return nil }
        return Spot(eye: StudioEyePosition(room: target, point: here, yaw: yaw), point: best,
                    ready: !WalkthroughModel.needs360(best, key: walk.key), room: walkRoom.name)
    }

    /// Подготовить прогулку к «360° здесь» (`WalkthroughView.start360Spot` — уже в координатах прогулки; он главнее
    /// `start360At`, который студия может поставить следом): после этого студия открывает прогулку как обычно.
    /// `shownReady` — на кнопке было «смотреть» (точка готова): если всё же надо рисовать, прогулка сначала спросит цену.
    /// false — снять негде (нет комнаты с местом для точки).
    @discardableResult static func prepare(_ studio: ProStudioController, shownReady: Bool? = nil) -> Bool {
        guard let spot = spot(studio) else { return false }
        WalkthroughView.start360Spot = spot.eye
        WalkthroughView.start360Ask = shownReady ?? spot.ready
        return true
    }

    /// Сколько опорных кадров нарисует кино‑прогулка (0 — все готовы). nil — комнат нет.
    static func cineFrames(_ studio: ProStudioController) -> Int? {
        cine(studio)?.frames
    }

    /// Цена кино‑прогулки в кредитах (`CineWalkPipeline.price`; nil — оплата выключена).
    static func cineCredits(_ studio: ProStudioController) -> Int? {
        cine(studio)?.credits
    }

    /// Кадры кино считаются по файлам на диске — заново не чаще раза в 20 секунд и после каждой правки.
    private static func cine(_ studio: ProStudioController) -> (frames: Int, credits: Int?)? {
        guard let walk = walk(studio) else { return nil }
        let id = ObjectIdentifier(studio)
        if let cached = cineCache, cached.studio == id, cached.revision == studio.revision, cached.level == studio.level,
           Date().timeIntervalSince(cached.at) < 20 {
            return (cached.frames, cached.credits)
        }
        let frames = CineWalkPipeline.redrawCount(map: walk.map)
        let credits = CineWalkPipeline.price(map: walk.map)
        cineCache = (id, studio.revision, studio.level, Date(), frames, credits)
        return (frames, credits)
    }
}

// MARK: - Прежний лист (для старых вызовов)

/// Прежний системный лист «Снимок этого вида». Студия показывает `StudioRenderCard`; лист оставлен для совместимости.
struct StudioRenderSheet: View {
    @Binding var aspect: StudioRenderAspect
    /// Цена рендера: «120 кредитов», «Из пакета»; nil — бесплатно.
    let hdPrice: String?
    /// Рендер уже рисуется.
    let busy: Bool
    /// Строки «360° здесь» и «Кино‑прогулка» (у комнат; снаружи их нет).
    let showsWalks: Bool
    let draft: () -> Void
    let hd: () -> Void
    let live360: () -> Void
    let cine: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StudioRenderCard(aspect: $aspect, hd: hdPrice.map { _ in StudioRenderPricing.hd() } ?? .free,
                         live360: StudioRenderPricing.live360(), cine: nil, balance: StudioRenderPricing.balance, busy: busy,
                         showsWalks: showsWalks, draft: draft, makeHD: hd, live360Here: live360, cineWalk: cine,
                         topUp: { dismiss() }, close: { dismiss() })
            .padding(.top, 8)
            .presentationDetents([.height(320), .medium])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(StudioChromeMetrics.cardRadius)
    }
}

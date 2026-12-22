import SwiftUI
import AVFoundation
import Photos
import UserNotifications

// MARK: - «Макет · Знакомство»: живой 3D‑макет, путь из шести шагов, студия, прогулка, дизайн по фото, Ника,
// работы и приёмка, «С чего начнём?». Цены ИИ — из прайса сервера (`MaketPrice`). Плюс «Вход и разрешения» (M29):
// разрешения объясняем до запроса и спрашиваем один раз.

struct MaketOnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onFinish: () -> Void

    @State private var page = 0
    @State private var build: Double = 0
    @State private var stage: MaketStage = .obmer
    @State private var floor = 0
    @State private var notifications: Bool?
    private let count = 8

    init(initialStep: Int = 0, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        _page = State(initialValue: min(max(initialStep, 0), 7))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Brand.name).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    // Сколько шагов и где мы: «Шаг 3 из 8».
                    Text(String(format: "Шаг %lld из %lld".tr, page + 1, count))
                        .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
                        .contentTransition(.numericText())
                }
                Spacer()
                if page < count - 1 {
                    // Пропустить можно в любой момент.
                    Button {
                        finish(nil)
                    } label: {
                        Label("Пропустить", systemImage: "forward.end")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(Theme.panelRaised, in: MaketPlate())
                            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
                            .contentShape(MaketPlate())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityHint(Text("Закрыть знакомство и перейти на главную"))
                }
            }
            .padding(.horizontal, 20).padding(.top, 8)
            TabView(selection: $page) {
                welcome.tag(0)
                path.tag(1)
                studio.tag(2)
                walk.tag(3)
                design.tag(4)
                nika.tag(5)
                works.tag(6)
                start.tag(7)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: page)
            bottomBar
        }
        .background { MeshBackground() }
        .task { await animateBuild() }
        .onAppear { QAPerf.firstFrame("onboarding") }
    }

    // MARK: Низ: точки, «Сначала», «Дальше»

    private var bottomBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { index in
                    MaketPlate().fill(index == page ? Theme.fill : Theme.track)
                        .frame(width: index == page ? 22 : 7, height: 7)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: page)
            HStack(spacing: 10) {
                if page > 0 {
                    MaketButton(title: "Назад", icon: "chevron.left", primary: false) { withAnimation { page -= 1 } }
                }
                if page == count - 1 {
                    MaketButton(title: "Начать со скана", icon: "viewfinder", fill: true) { finish(.scan) }
                } else {
                    MaketButton(title: "Дальше", icon: "arrow.right", fill: true) { withAnimation { page += 1 } }
                }
            }
            if page == count - 1 {
                // Последний шаг: можно ничего не выбирать — откроется пустая главная.
                Button { finish(nil) } label: {
                    Text("Начать без выбора").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    // MARK: Страницы

    private func pageLayout<Visual: View>(kicker: String, title: String, text: String, @ViewBuilder visual: () -> Visual) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                visual()
                Text(kicker.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                Text(title.tr).font(.title.weight(.heavy)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text(text.tr).font(.body).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
    }

    private var welcome: some View {
        pageLayout(kicker: String(format: "Добро пожаловать в %@".tr, Brand.name), title: "Ваш дом — живой 3D‑макет",
                   text: "Сканируйте комнату телефоном — за 2 минуты соберём макет. На нём всё: этапы, деньги, сроки и что делать дальше.") {
            VStack(spacing: 10) {
                Image("onb-maket").resizable().scaledToFit()
                    .opacity(0.25 + 0.75 * build)
                    .scaleEffect(0.94 + 0.06 * build)
                    .frame(maxWidth: .infinity)
                HStack {
                    Text((build < 1 ? "Собираем 3D‑макет" : "Макет готов").tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Text(verbatim: build < 1 ? "\(Int(build * 100)) %" : Units.area(74, digits: 0) + " · 6 " + "комнат".tr).font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(build < 1 ? Theme.muted : Theme.accent)
                }
                ProgressView(value: build)
                Text("Окна и двери найдутся сами. Можно закрыть экран — пришлём уведомление, когда макет будет готов.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(16)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 6)
        }
    }

    private struct StageDemo {
        let status: String
        let line: String
        let detail: String
        let chips: [String]
    }

    private func demo(_ stage: MaketStage) -> StageDemo {
        let plan = MaketPrice.label(MaketPrice.credits(.planPhoto))
        let design = MaketPrice.label(MaketPrice.credits(.photoDesign))
        switch stage {
        case .obmer: return StageDemo(status: "Готово", line: "Скан 12 ноя · 74 м² · 6 комнат", detail: "Потолки 2,7 м · точность ±1 см",
                                      chips: ["Скан · бесплатно".tr, "По фото".tr + " · " + plan])
        case .dizain: return StageDemo(status: "Готово", line: "Japandi · утвердили 28 ноя", detail: "молоко, дуб, шалфей, орех, графит",
                                       chips: ["Дизайн по фото".tr + " · " + design, "3D‑студия · бесплатно".tr])
        case .smeta: return StageDemo(status: "Готово", line: "4,8 млн ₽ · 214 позиций", detail: "Запас 320 000 ₽ · 7 % · цены сверены",
                                      chips: ["По чертежам".tr, "Проверка сметы".tr])
        case .zakupka: return StageDemo(status: "В работе", line: "148 из 180 · на 1,4 млн ₽", detail: "82 % куплено",
                                        chips: ["Сравнить цены".tr, "Чек → в бюджет".tr])
        case .remont: return StageDemo(status: "В работе", line: "5 из 10 работ · сдача 26 дек", detail: "Сейчас на объекте Олег К. — затирка швов",
                                       chips: ["График и отчёты".tr, "Мастеру — ссылка".tr])
        case .priemka: return StageDemo(status: "3 замечания", line: "Санузел · 9 из 12 пунктов", detail: "Перепад у двери 2 мм — допуск 1 мм",
                                        chips: ["Акт с подписью".tr, "Дефекты по фото".tr])
        }
    }

    private func image(_ stage: MaketStage) -> String {
        switch stage {
        case .obmer: "onb-obmer"
        case .dizain: "onb-dizain"
        case .smeta: "onb-smeta"
        case .zakupka: "onb-zakupka"
        case .remont: "onb-remont"
        case .priemka: "onb-priemka"
        }
    }

    private var path: some View {
        let info = demo(stage)
        return pageLayout(kicker: "Путь объекта · 6 шагов", title: "От обмера до приёмки — на одном макете",
                          text: "Нажмите на шаг: макет покажет, что готово, что в работе и где проблема. Цвет всегда со значком и словом.") {
            VStack(alignment: .leading, spacing: 12) {
                Image(image(stage)).resizable().scaledToFit().frame(maxWidth: .infinity)
                    .id(stage).transition(.opacity)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(MaketStage.allCases) { item in
                            Button { Haptics.selection(); withAnimation(.easeInOut(duration: 0.25)) { stage = item } } label: {
                                Text(item.title.tr).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(item == stage ? Theme.onSelectedChip : Theme.ink)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(item == stage ? Theme.selectedChip : Theme.panelRaised, in: MaketPlate())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(String(format: "Шаг %lld из 6 · %@".tr, stage.number, stage.title.tr)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        Spacer()
                        MaketStatusPill(title: info.status, status: info.status == "Готово" ? .done : (info.status == "В работе" ? .progress : .problem))
                    }
                    Text(info.line.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(info.detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                    HStack(spacing: 6) {
                        ForEach(info.chips, id: \.self) { chip in
                            Text(chip).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.panelRaised, in: MaketPlate())
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
        }
    }

    private static let floors: [(name: String, price: Double)] = [("Дуб светлый", 4100), ("Микроцемент", 5200), ("Керамогранит", 3600)]

    private var studio: some View {
        let item = Self.floors[floor]
        let total = 48 * item.price
        let delta = total - 48 * Self.floors[0].price
        return pageLayout(kicker: "3D‑студия · бесплатно", title: "Двигайте, красьте, включайте свет",
                          text: "2D и 3D в одно касание. Мебель встаёт к стенам с шагом 10 см, а смета пересчитывается сразу — смените пол и проверьте.") {
            VStack(alignment: .leading, spacing: 10) {
                Image("onb-studio").resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: 220).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                HStack(spacing: 6) {
                    ForEach(Self.floors.indices, id: \.self) { index in
                        Button { Haptics.selection(); withAnimation { floor = index } } label: {
                            Text(Self.floors[index].name.tr).font(.footnote.weight(.semibold))
                                .foregroundStyle(index == floor ? Theme.onSelectedChip : Theme.ink)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(index == floor ? Theme.selectedChip : Theme.panelRaised, in: MaketPlate())
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "Пол · %@".tr, item.name.tr)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        Text(verbatim: Units.area(48) + " · " + CalculationEngine.money(item.price) + "/" + "м²".tr).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(CalculationEngine.money(total)).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                            .contentTransition(.numericText(value: total))
                        if abs(delta) > 0 {
                            Text((delta > 0 ? "+" : "−") + CalculationEngine.money(abs(delta))).font(.footnote.weight(.semibold))
                                .foregroundStyle(delta > 0 ? Theme.warning : Theme.accent)
                        }
                    }
                }
                .padding(12)
                .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private var walk: some View {
        pageLayout(kicker: "Прогулка · бесплатно", title: "Пройдитесь по дому до ремонта",
                   text: "Сведите пальцы — камера опустится к глазам. Ведите пальцем — обзор 360°. Кино‑прогулку отправьте семье или заказчику.") {
            VStack(alignment: .leading, spacing: 10) {
                Image("onb-walk").resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: 240).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Text("Глаза · 1,6 м").font(.footnote.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5).glassSurface(in: MaketPlate(), tone: .dark).padding(10)
                    }
                HStack(spacing: 6) {
                    chip("Прогулка · бесплатно".tr)
                    chip("Фото 360°".tr + " · " + MaketPrice.label(MaketPrice.credits(.renderHD)))
                    chip("Кино‑прогулка".tr + " · " + MaketPrice.label(MaketPrice.cine(frames: 48)))
                }
            }
        }
    }

    private var design: some View {
        let before = Bundle.main.url(forResource: "carousel-design-before", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path) }
        let after = Bundle.main.url(forResource: "carousel-design-after", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path) }
        return pageLayout(kicker: "Дизайн по фото · ИИ", title: "Сфотографируйте — покажем, как станет",
                          text: "Выберите стиль: ИИ подберёт отделку и мебель и сразу посчитает. Цена видна до нажатия, «Отменить» — всегда рядом.") {
            VStack(alignment: .leading, spacing: 10) {
                if let before, let after {
                    BeforeAfterSlider(before: before, after: after)
                        .frame(height: 250)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                } else {
                    Image("onb-dizain").resizable().scaledToFit().frame(maxWidth: .infinity)
                }
                Image("onb-styles").resizable().scaledToFit().frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                chip(String(format: "ИИ · %@ — цена до нажатия".tr, MaketPrice.label(MaketPrice.credits(.photoDesign))))
            }
        }
    }

    private var nika: some View {
        pageLayout(kicker: "Ника · помощник", title: "Скажите — Ника сделает",
                   text: "Меняет дом, смету и покупки по вашей просьбе. Сначала покажет план и цену, сделанное можно отменить. Вопросы — 20 в день бесплатно.") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Spacer(minLength: 40)
                    Text("Сделай гостевую в тёплом дереве").font(.subheadline).foregroundStyle(Theme.onAccent)
                        .padding(12).background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        VoiceOrb(size: 26, listening: false, level: 0)
                        Text("План от Ники · 3 шага, сначала план").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    }
                    Text("1  " + "Пример — как станет".tr).font(.footnote).foregroundStyle(Theme.ink)
                    Text("2  " + "Пол — дуб светлый, 27,5 м²".tr).font(.footnote).foregroundStyle(Theme.ink)
                    Text("3  " + "Смета и покупки обновятся бесплатно".tr).font(.footnote).foregroundStyle(Theme.ink)
                    HStack(spacing: 8) {
                        chip("Не надо".tr)
                        Text(String(format: "Сделать · %@".tr, MaketPrice.label(MaketPrice.credits(.photoDesignStyle))))
                            .font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10).padding(.vertical, 6).background(Theme.fill, in: MaketPlate())
                    }
                }
                .padding(14)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                Text("«Посчитай плитку на ванную» · «Сдвинь диван к окну»").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }

    private var works: some View {
        pageLayout(kicker: "Работы и приёмка", title: "Ремонт — как на ладони",
                   text: "Видно, кто на объекте и что ждёт вас. Замечания — на макете, стены снимем до плитки, акт подпишете пальцем.") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image("onb-wall").resizable().scaledToFill().frame(width: 110, height: 150).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Сейчас на объекте · с 9:00").font(.footnote).foregroundStyle(Theme.muted)
                        Text("Олег К. · затирка швов").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        Text("5 из 10 работ · сдача 26 дек").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                Text("Ждут вас · 3").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).padding(.top, 4)
                waiting("viewfinder", "Снимите стены Б и В", "кухня · до плитки, чт 18 дек")
                waiting("banknote", "Платёж Олегу · 180 000 ₽", "этап «Плитка» · пн, 15 дек")
                waiting("checkmark.shield", "Приёмка санузла", "пт, 19 дек · 3 замечания")
            }
        }
    }

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Всё готово").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                Text("С чего начнём?").font(.title.weight(.heavy)).foregroundStyle(Theme.ink)
                Text("Начните со своей квартиры или дома — или откройте пример, Ника всё покажет. Нет сети? Всё сохраним и отправим сами.")
                    .font(.body).foregroundStyle(Theme.muted)
                option("i3d_scan", "viewfinder", "Скан комнаты", "LiDAR · 2 минуты", recommended: true) { finish(.scan) }
                option("i3d_plan_image", "doc.viewfinder", "План по фото", String(format: "ИИ читает план · %@".tr, MaketPrice.label(MaketPrice.credits(.planPhoto)))) { finish(.planPhoto) }
                option("i3d_tape", "ruler", "По размерам", "Вручную · бесплатно") { finish(.manual) }
                option("i3d_photo_design", "sparkles", "Дизайн по фото",
                       String(format: "ИИ · %@ за вариант".tr, MaketPrice.label(MaketPrice.credits(.photoDesign)))) { finish(.design) }
                option("i3d_house", "house", "Дом в соснах", "Пример · 2 этажа · 19 комнат · 432 м²") { finish(.demo) }
                notificationsRow
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
    }

    /// «Только важное»: платежи, приёмка и доставки со звуком — спросим один раз, можно «Позже».
    private var notificationsRow: some View {
        Button { askNotifications() } label: {
            HStack(spacing: 12) {
                Image(systemName: notifications == true ? "bell.badge.fill" : "bell").font(.headline).foregroundStyle(Theme.accent)
                    .frame(width: 40, height: 40).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text((notifications == true ? "Уведомления включены" : "Только важное").tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("Платежи, приёмка и доставки — со звуком. Фото дня — одним уведомлением вечером. Рекламы нет.")
                        .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if notifications == true { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .padding(12)
            .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(notifications != nil)
    }

    // MARK: Детали

    private func chip(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10).padding(.vertical, 6).background(Theme.panelRaised, in: MaketPlate())
    }

    private func waiting(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.subheadline).foregroundStyle(Theme.ink)
                .frame(width: 32, height: 32).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer()
        }
        .padding(10)
        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func option(_ asset: String, _ symbol: String, _ title: String, _ detail: String, recommended: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                MaketIcon(asset: asset, symbol: symbol, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    MaketTitleBadge(title: title, badge: recommended ? "Советуем" : nil, font: .body.weight(.bold), filled: true)
                    Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(12)
            .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(recommended ? Theme.accent : Theme.hairline, lineWidth: recommended ? 2 : 0.75)
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    /// «Собираем 3D‑макет 0 % → 100 %», затем «Макет готов».
    private func animateBuild() async {
        guard build == 0 else { return }
        if reduceMotion { build = 1; return }
        for step in 1...25 {
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation(.easeOut(duration: 0.1)) { build = Double(step) / 25 }
        }
    }

    private func askNotifications() {
        Haptics.tap()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { withAnimation { notifications = granted } }
        }
    }

    enum Start: String { case scan, planPhoto, manual, design, demo }

    /// Закрыть знакомство и открыть первое дело на главной (через `HelperCenter.pendingFeature`).
    private func finish(_ start: Start?) {
        if UserDefaults.standard.string(forKey: OnboardingGoal.key) == nil {
            UserDefaults.standard.set(OnboardingGoal.apartment.rawValue, forKey: OnboardingGoal.key)
        }
        store.track("onboarding_done_\(start?.rawValue ?? "skip")")
        Haptics.success()
        onFinish()
        guard let start else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            store.tab = 0
            switch start {
            case .scan:
                if MaketCamera.gate { HelperCenter.shared.pendingFeature = "maket.camera" } else { store.showRoomScan = true }
            case .planPhoto: HelperCenter.shared.pendingFeature = "maket.planPhoto"
            case .manual: HelperCenter.shared.pendingFeature = "maket.manual"
            case .design: HelperCenter.shared.pendingFeature = "design"
            case .demo: HelperCenter.shared.pendingFeature = "maket.demo"
            }
        }
    }
}

// MARK: - «Разрешения»: что приложение может и что не просит

struct MaketPermissionsView: View {
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var photos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var notifications: UNAuthorizationStatus = .notDetermined

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                card {
                    row("camera", "Камера", "скан, фото работ, чеки", state(camera)) { request(.video) }
                    row("bell", "Уведомления", "платежи, приёмка, доставки", notificationState) { askNotifications() }
                    row("photo", "Фото", "только выбранные снимки", photosState) { requestPhotos() }
                    row("mic", "Микрофон", "чтобы говорить с Никой", state(microphone)) { request(.audio) }
                }
                Text("Не просим").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                card {
                    row("location", "Геопозиция", "регион цен выбираете сами", "только по кнопке «Определить город»", action: nil)
                    row("person.2", "Контакты", "мастеров зовём ссылкой", "не нужны", action: nil)
                }
                Label(String(format: "Поменять можно в «Настройки» → %@. Приложение не просит одно и то же дважды.".tr, Brand.name), systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(16)
        }
        .background { MeshBackground() }
        .navigationTitle(Text("Разрешения"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Task { await reload() } }
    }

    private var notificationState: String {
        switch notifications {
        case .authorized, .provisional, .ephemeral: "есть"
        case .denied: "выключено"
        default: "Включить"
        }
    }

    private var photosState: String {
        switch photos {
        case .authorized: "все"
        case .limited: "выбранные"
        case .denied, .restricted: "выключено"
        default: "Включить"
        }
    }

    private func state(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "есть"
        case .denied, .restricted: "выключено"
        default: "Включить"
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, _ value: String, action: (() -> Void)?) -> some View {
        Button {
            if value == "выключено" {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } else if value == "Включить" {
                action?()
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.body).foregroundStyle(Theme.ink)
                    .frame(width: 34, height: 34).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 6)
                HStack(spacing: 3) {
                    if value == "есть" { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                    Text(value.tr).font(.subheadline.weight(.semibold)).multilineTextAlignment(.trailing)
                }
                .foregroundStyle(value == "есть" || value == "Включить" ? Theme.accent : (value == "выключено" ? Theme.danger : Theme.muted))
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil && value != "выключено")
    }

    private func reload() async {
        camera = AVCaptureDevice.authorizationStatus(for: .video)
        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        photos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func request(_ media: AVMediaType) {
        AVCaptureDevice.requestAccess(for: media) { _ in Task { @MainActor in await reload() } }
    }

    private func requestPhotos() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in Task { @MainActor in await reload() } }
    }

    private func askNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            Task { @MainActor in await reload() }
        }
    }
}

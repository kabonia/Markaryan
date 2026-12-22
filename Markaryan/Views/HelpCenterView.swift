import SwiftUI

// MARK: - Помощь: видеоуроки, помощник, пошаговые инструкции, частые вопросы, поддержка

/// Центр помощи (из Профиля). Видео — те же ролики «Как это работает», что в живой витрине; инструкции — шаги
/// функций витрины; «Попробовать» открывает функцию на Главной (HelperCenter.pendingFeature). «Спросить помощника» —
/// «Помощник поддержки» (текстовый, как в «Поддержке»): здесь спрашивают, как пользоваться, а не командуют голосом.
struct HelpCenterView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var support = SupportCenter.shared
    @State private var query = ""
    /// Вопрос «Помощнику поддержки» ("" — просто открыть чат).
    @State private var askSupport: String?
    @State private var lesson: ShowcaseItem?
    @State private var showAll = false
    @State private var openFAQ: String?
    @State private var scanHelp = false

    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private func hit(_ texts: String...) -> Bool {
        needle.isEmpty || texts.contains { $0.lowercased().contains(needle) || $0.tr.lowercased().contains(needle) }
    }

    private var lessons: [ShowcaseItem] {
        HelpGuide.lessonIDs.compactMap { id in ShowcaseItem.all.first { $0.id == id } }.filter { hit($0.name, $0.why) }
    }
    private var guides: [HelpGuide] { HelpGuide.all.filter { hit($0.title, $0.item?.name ?? "", $0.item?.why ?? "") } }
    private var faq: [HelpFAQ] { HelpFAQ.all.filter { hit($0.question, $0.answer) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                searchField.appearStagger(index: 0)
                if !lessons.isEmpty { videoSection.appearStagger(index: 1) }
                if needle.isEmpty { assistantCard.appearStagger(index: 2) }
                if !guides.isEmpty { guideSection.appearStagger(index: 3) }
                if !faq.isEmpty { faqSection.appearStagger(index: 4) }
                if lessons.isEmpty && guides.isEmpty && faq.isEmpty {
                    ContentUnavailableView.search(text: query)
                    // Не нашлось в уроках и инструкциях — один понятный следующий шаг: спросить своими словами.
                    MaketChoiceCard(symbol: "sparkles", title: "Спросить помощника",
                                    detail: "Опишите вопрос своими словами — ответит сразу, а если не справится, позовёт оператора.",
                                    badge: "бесплатно", badgeKind: .success, palette: .violet) {
                        askAssistant(query)
                    }
                }
                supportCard.appearStagger(index: 5)
                if needle.isEmpty { perfCard.appearStagger(index: 6) }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .navigationTitle("Помощь").helperScreen("Помощь")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SupportView() } label: {
                    Label("Поддержка", systemImage: "bubble.left").labelStyle(.titleAndIcon)
                }
            }
        }
        .navigationDestination(isPresented: $showAll) { AllFeaturesView() }
        .navigationDestination(item: $askSupport) { question in SupportAssistantChat(question: question.isEmpty ? nil : question) }
        .fullScreenCover(item: $lesson) { item in
            ShowcaseHowto(item: item) {
                lesson = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { HelperCenter.shared.openFeature(item.id) }
            }
        }
    }

    // MARK: Поиск

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.body.weight(.semibold)).foregroundStyle(Theme.muted)
            TextField("Колонна, смета, экспорт PDF…", text: $query)
                .submitLabel(.search)
                .foregroundStyle(Theme.ink)
            if !query.isEmpty {
                Button { withAnimation(.snappy) { query = "" } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint)
                }
                .accessibilityLabel("Очистить")
            }
        }
        .padding(.horizontal, 16).frame(height: 52)
        .softCard(radius: 18)
    }

    // MARK: Видеоуроки

    private var videoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Видеоуроки", actionTitle: "Все функции") { showAll = true }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(lessons) { item in
                        Button { Haptics.tap(); lesson = item } label: { HelpLessonCard(item: item) }
                            .buttonStyle(PremiumCardPressStyle())
                            .accessibilityLabel(String(format: "Видеоурок: %@".tr, item.name.tr))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .padding(.horizontal, -20)
        }
    }

    // MARK: Помощник

    /// Вопросы «как в приложении…» — на них отвечает помощник поддержки (считать и командовать — голосом, шар внизу).
    private static let examples = ["Как сделать смету по чертежам?", "Как снять колонну?", "Почему выросла смета?"]

    private var assistantCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.title3.weight(.bold)).symbolEffect(.pulse)
                Text("Спросить помощника").font(.title3.weight(.heavy)).tracking(-0.4)
            }
            .foregroundStyle(Color.white)
            Text("Ответит сразу: как пользоваться приложением, где что найти и что делать, если что‑то не работает. Не справится — позовёт оператора.")
                .font(.subheadline).foregroundStyle(Color.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
            Button { askAssistant(nil) } label: {
                HStack {
                    Text("Опишите вопрос или проблему…").font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 38, height: 38).background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.leading, 16).padding(.trailing, 6).frame(height: 50)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.pressScale)
            .accessibilityLabel("Спросить помощника")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.examples, id: \.self) { text in
                        Button { askAssistant(text.tr) } label: {
                            Text(text.tr).font(.footnote.weight(.semibold)).foregroundStyle(Color.white)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Color.white.opacity(0.16), in: MaketPlate())
                                .overlay(MaketPlate().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                        }
                        .buttonStyle(.pressScale)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [IconPalette.violet.deep, Theme.sky, Theme.orangeSoft],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        )
        .shadow(color: Theme.sky.opacity(0.3), radius: 22, y: 14)
    }

    /// «Помощник поддержки» переходом здесь же, в «Помощи» (профиль остаётся открытым); подсказка — сразу вопрос.
    private func askAssistant(_ question: String?) {
        Haptics.tap()
        askSupport = question ?? ""
    }

    // MARK: Инструкции

    /// «Как снять комнату» — живой гид по съёмке (тот же, что перед сканом); остальное — текстовые инструкции.
    @ViewBuilder private func guideLink(_ guide: HelpGuide) -> some View {
        if guide.id == "room" {
            Button { scanHelp = true } label: { guideRow(guide) }
                .buttonStyle(.plain)
                .sheet(isPresented: $scanHelp) { ScanGuideHelpSheet(kind: .room, hasLiDAR: RoomScanView.lidarAvailable) }
        } else {
            NavigationLink { HelpGuideView(guide: guide) } label: { guideRow(guide) }
                .buttonStyle(.plain)
        }
    }

    private var guideSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Инструкции")
            VStack(spacing: 0) {
                ForEach(Array(guides.enumerated()), id: \.element.id) { index, guide in
                    guideLink(guide)
                    if index < guides.count - 1 {
                        Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 76)
                    }
                }
            }
            .softCard()
        }
    }

    private func guideRow(_ guide: HelpGuide) -> some View {
        HStack(spacing: 14) {
            GradientIconTile(guide.icon, palette: guide.palette, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(guide.title.tr).font(.cardTitle).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                Text(String(format: "Шагов: %lld · около минуты".tr, guide.item?.steps.count ?? 0))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    // MARK: Частые вопросы

    private var faqSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Частые вопросы")
            VStack(spacing: 10) {
                ForEach(faq) { item in
                    let isOpen = openFAQ == item.id
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { openFAQ = isOpen ? nil : item.id }
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 12) {
                                Text(item.question.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                            }
                            if isOpen {
                                Text(item.answer.tr).font(.subheadline).foregroundStyle(Theme.muted)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .softCard(radius: 18)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text(isOpen ? "Свернуть" : "Показать ответ"))
                }
            }
        }
    }

    // MARK: Скорость рендеров

    /// Сколько идут рендеры, чертежи и ответ голоса на этом iPhone (журнал `PerfLog`).
    private var perfCard: some View {
        NavigationLink { PerfTimingsView() } label: {
            HStack(spacing: 14) {
                GradientIconTile("stopwatch.fill", palette: .blue, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Скорость рендеров").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Сколько шёл каждый рендер, чертёж и ответ голоса").font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(16)
            .softCard()
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    // MARK: Поддержка

    private var supportCard: some View {
        NavigationLink { SupportView() } label: {
            HStack(spacing: 14) {
                GradientIconTile("bubble.left.and.bubble.right.fill", palette: .green, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Написать в поддержку").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Обычно отвечаем в течение часа в рабочее время").font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if support.unread > 0 {
                    Text(verbatim: String(support.unread)).font(.footnote.weight(.heavy).monospacedDigit()).foregroundStyle(Theme.onStatus)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Theme.danger, in: MaketPlate())
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(16)
            .softCard()
        }
        .buttonStyle(PremiumCardPressStyle())
    }
}

// MARK: - Карточка видеоурока

private struct HelpLessonCard: View {
    let item: ShowcaseItem
    @State private var poster: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Theme.panelRaised
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill().transition(.opacity)
                } else {
                    SkeletonBlock(height: 150, radius: 22)
                }
                LinearGradient(colors: [Color.clear, Theme.heroShade.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                Image(systemName: "play.fill").font(.title3.weight(.bold)).foregroundStyle(Theme.paperInk)
                    .frame(width: 52, height: 52)
                    .background(Color.white, in: MaketPlate())
                    .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
            }
            .frame(width: 236, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(alignment: .topLeading) {
                Text(item.step.title.tr).font(.footnote.weight(.bold)).foregroundStyle(Color.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .glassSurface(in: MaketPlate(), tone: .photo)
                    .padding(10)
            }
            .overlay(alignment: .bottomTrailing) {
                Text(String(format: "Шагов: %lld".tr, item.steps.count)).font(.footnote.weight(.bold)).foregroundStyle(Color.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .glassSurface(in: MaketPlate(), tone: .dark)
                    .padding(10)
            }
            .shadow(color: Theme.cardShadow, radius: 12, y: 8)
            Text(item.name.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(1)
            Text(item.why.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .frame(width: 236, alignment: .leading)
        .task(id: item.howto) {
            let loaded = await ShowcaseMedia.image(item.howto + ".jpg", maxPixel: 720)
            withAnimation(.easeOut(duration: 0.3)) { poster = loaded }
        }
    }
}

// MARK: - Пошаговая инструкция

/// Инструкция: что даёт функция, шаги таймлайном, «Смотреть видео» и «Попробовать».
struct HelpGuideView: View {
    let guide: HelpGuide
    @ObservedObject private var billing = BillingCenter.shared
    @State private var lesson: ShowcaseItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    GradientIconTile(guide.icon, palette: guide.palette, size: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        if let item = guide.item { KickerLabel(item.step.title) }
                        Text(guide.title.tr).font(.title2.weight(.heavy)).tracking(-0.6).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .appearStagger(index: 0)
                if let item = guide.item {
                    Text(item.title.tr).font(.body).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .appearStagger(index: 1)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(item.steps.enumerated()), id: \.offset) { index, step in
                            stepRow(index: index, text: step, last: index == item.steps.count - 1)
                                .appearStagger(index: index + 2)
                        }
                    }
                    .padding(18)
                    .softCard()
                    if let price = FeatureCatalog.label(FeatureCatalog.price(of: item.id), billing: billing) {
                        HStack(spacing: 8) {
                            Text("Стоимость").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                            CatalogPriceChip(label: price)
                            Spacer(minLength: 0)
                        }
                    }
                    // Главная кнопка — сразу попробовать; видео — запасной путь под ней.
                    // Через помощника: на iPhone сначала уходит лист профиля, функция открывается после него
                    // (сразу два показа SwiftUI не делает — Главная открывалась, а функция нет).
                    PrimaryButton(title: item.tryTitle, icon: "arrow.right") {
                        HelperCenter.shared.openFeature(item.id)
                    }
                    Button { Haptics.tap(); lesson = item } label: {
                        SecondaryActionLabel(title: "Смотреть видео", icon: "play.fill")
                    }
                    .buttonStyle(PremiumPressStyle())
                    InfoNote(text: item.why)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle(guide.title.tr)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $lesson) { item in
            ShowcaseHowto(item: item) {
                lesson = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { HelperCenter.shared.openFeature(item.id) }
            }
        }
    }

    private func stepRow(index: Int, text: String, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(index + 1)").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .frame(width: 32, height: 32)
                .background(Theme.accentGradient, in: MaketPlate())
                .shadow(color: Theme.cardShadow, radius: 6, y: 3)
            Text(text.tr).font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            Spacer(minLength: 0)
        }
        .padding(.bottom, last ? 0 : 18)
        .background(alignment: .topLeading) {
            if !last {
                MaketPlate().fill(Theme.accentTint).frame(width: 2)
                    .padding(.top, 36).padding(.leading, 15)
            }
        }
    }
}

// MARK: - Данные помощи

struct HelpGuide: Identifiable, Hashable {
    let id: String
    let icon: String
    let palette: IconPalette
    let title: String
    /// Функция витрины: её шаги «как это работает», видео и «Попробовать».
    let featureID: String

    var item: ShowcaseItem? { ShowcaseItem.all.first { $0.id == featureID } }

    /// Видеоуроки — по одному на основной сценарий.
    static let lessonIDs = ["scan", "house", "roomDesign", "studio", "docs", "walk"]

    static let all: [HelpGuide] = [
        HelpGuide(id: "room", icon: "viewfinder", palette: .blue, title: "Как снять комнату", featureID: "scan"),
        HelpGuide(id: "house", icon: "house.lodge.fill", palette: .green, title: "Как снять дом", featureID: "house"),
        HelpGuide(id: "houseRooms", icon: "square.on.square.dashed", palette: .violet, title: "Как собрать дом из комнат", featureID: "houseRooms"),
        HelpGuide(id: "design", icon: "sparkles", palette: .violet, title: "Как сделать дизайн", featureID: "roomDesign"),
        HelpGuide(id: "estimate", icon: "rublesign", palette: .orange, title: "Как посчитать смету", featureID: "docs"),
        HelpGuide(id: "walk", icon: "figure.walk", palette: .teal, title: "Как пройтись по проекту", featureID: "live360"),
        HelpGuide(id: "studio", icon: "cube.transparent", palette: .pink, title: "Как работать в студии", featureID: "studio"),
        HelpGuide(id: "voice", icon: "waveform", palette: .violet, title: "Как говорить с помощником", featureID: "helper"),
        HelpGuide(id: "asbuilt", icon: "checkmark.seal", palette: .green, title: "Как принять ремонт по LiDAR", featureID: "lidarAcceptance"),
        HelpGuide(id: "purchase", icon: "cart.fill", palette: .orange, title: "Как закупать по списку", featureID: "purchase"),
        HelpGuide(id: "reel", icon: "film.stack.fill", palette: .pink, title: "Как сделать видео для клиента", featureID: "reel"),
        HelpGuide(id: "siri", icon: "mic.badge.plus", palette: .blue, title: "Как настроить Siri и виджеты", featureID: "siri")
    ]
}

struct HelpFAQ: Identifiable {
    let id: String
    let question: String
    let answer: String

    static let all: [HelpFAQ] = [
        HelpFAQ(id: "lidar", question: "Нужен ли iPhone с лидаром?",
                answer: "Нет. Комнату можно ввести по размерам или снять по фото. Лидар в iPhone Pro делает план точнее и быстрее."),
        HelpFAQ(id: "data", question: "Где хранятся мои проекты?",
                answer: "Планы, бюджет и дневник хранятся на этом iPhone. Объект можно открыть вместе с супругом или прорабом по коду."),
        HelpFAQ(id: "price", question: "Что бесплатно, а что за кредиты?",
                answer: "Цена каждой функции видна до запуска. Подробно — в «Тарифы и баланс» в профиле."),
        HelpFAQ(id: "region", question: "Как поменять город и цены?",
                answer: "Профиль → «Регион и цены». Сметы считаются по ценам выбранного города."),
        HelpFAQ(id: "kind", question: "Квартира или дом — на что влияет?",
                answer: "Тип объекта меняет прогулку и рендеры: у квартиры за окнами — вид с вашего этажа, без участка и фасада; у дома — улица, фасад и кровля. Поменять: Проект → Паспорт → Тип объекта, или скажите «это квартира на 7 этаже»."),
        HelpFAQ(id: "voice", question: "Как выключить ответы голосом?",
                answer: "Профиль → «Голосовой помощник» → «Отвечать голосом». Ответы останутся на экране, без звука."),
        HelpFAQ(id: "paid", question: "Оплатил, но не получил результат",
                answer: "Напишите в поддержку: менеджер видит списания и вернёт кредиты, если функция не сработала.")
    ]
}

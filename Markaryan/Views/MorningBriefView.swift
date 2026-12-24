import SwiftUI

// MARK: - «Утро за 30 секунд»
// Четыре страницы, как истории: что за день, что на объекте, что платить, что решить вам. Ника читает их вслух, если «Отвечать
// голосом» включено; касание справа — дальше, слева — назад. Что сказать, решает Core/MorningBrief.swift.

struct MorningBriefView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @StateObject private var weather = SiteWeatherModel()
    @ObservedObject private var voice = HumanVoice.shared
    @State private var slides: [MorningBrief.Slide] = []
    @State private var page = 0
    @State private var progress = 0.0
    @State private var paused = false
    @State private var daily = NotifyPrefs.isOn(.morning)

    /// Сколько стоит страница, если вслух не говорим, с.
    private static let still = 6.0

    var body: some View {
        ZStack {
            background
            if slides.indices.contains(page) { words(slides[page]).id(page).transition(.opacity) }
            touch
            VStack(spacing: 0) {
                bars
                HStack {
                    CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
                    Spacer()
                    if paused { CircleGlassButton("play.fill", label: "Играть", tone: .dark) { paused = false } }
                }
                .padding(.top, 12)
                Spacer(minLength: 0)
                bottom
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
            .readableWidth(720)
        }
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Утро за 30 секунд")
        .task { await load() }
        .task(id: "\(page)-\(slides.count)-\(paused)") { await play() }
        .onDisappear { voice.stop() }
    }

    private var background: some View {
        ZStack {
            Theme.scene
            if let object = store.activeWorkspace { ObjectCover(object: object) } else { Image("home-bare").resizable().scaledToFill() }
            LinearGradient(stops: [.init(color: Color.black.opacity(0.55), location: 0), .init(color: Color.black.opacity(0.2), location: 0.3), .init(color: Color.black.opacity(0.92), location: 0.78)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var bars: some View {
        HStack(spacing: 5) {
            ForEach(slides.indices, id: \.self) { index in
                GeometryReader { box in
                    Capsule().fill(Theme.onScene.opacity(0.35))
                        .overlay(alignment: .leading) { Capsule().fill(Theme.onScene).frame(width: box.size.width * (index < page ? 1 : index == page ? progress : 0)) }
                }
                .frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }

    private func words(_ slide: MorningBrief.Slide) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)
            NikaRing(size: 86, line: 0, big: true, alwaysGold: true).padding(.bottom, 8).accessibilityHidden(true)
            Text(verbatim: slide.kicker).font(.headline).foregroundStyle(Theme.sceneAccent)
            Text(verbatim: slide.text).maketFont(30, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.onScene)
                .minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24).padding(.bottom, 170)
        .readableWidth(720)
        .accessibilityElement(children: .combine)
    }

    /// Левая треть — назад, остальное — дальше; держите — пауза.
    private var touch: some View {
        GeometryReader { box in
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).frame(width: box.size.width * 0.33).onTapGesture { turn(-1) }
                Color.clear.contentShape(Rectangle()).onTapGesture { turn(1) }
            }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in Haptics.tap(); paused = true })
        }
        .padding(.bottom, 160)
        .accessibilityHidden(true)
    }

    private var bottom: some View {
        VStack(spacing: 10) {
            if let place { MaketButton(title: place.title, icon: "arrow.right", fill: true) { voice.stop(); open(place.place) } }
            Button { toggle() } label: {
                Label(daily ? "Каждое утро в 8:00 — включено" : "Каждое утро в 8:00", systemImage: daily ? "bell.fill" : "bell")
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 54).background(Theme.onScene.opacity(0.14), in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityAddTraits(daily ? .isSelected : [])
        }
    }

    /// Куда ведёт страница.
    private var place: (title: String, place: AppPlace)? {
        guard slides.indices.contains(page) else { return nil }
        switch slides[page].kind {
        case .day: return nil
        case .works: return ("Открыть график", .schedule)
        case .money: return ("Открыть платежи", .payments)
        case .waiting: return store.waiting().isEmpty ? nil : ("Решить сейчас", .inbox)
        }
    }

    private func toggle() {
        Haptics.selection()
        daily.toggle()
        NotifyPrefs.set(.morning, daily)
    }

    private func turn(_ by: Int) {
        guard slides.indices.contains(page + by) else { if by > 0 { dismiss() }; return }
        Haptics.selection()
        voice.stop()
        progress = 0
        paused = false
        withAnimation(.easeInOut(duration: 0.25)) { page += by }
    }

    private func play() async {
        guard !paused, slides.indices.contains(page) else { return }
        let slide = slides[page], started = Date()
        withAnimation(.linear(duration: Self.still)) { progress = 1 }
        // Вслух читает VoiceOver сам.
        if !voiceOver { await voice.say(slide.spoken) }
        let rest = Self.still - Date().timeIntervalSince(started)
        if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
        guard !Task.isCancelled, !voiceOver, page < slides.count - 1 else { return }
        progress = 0
        withAnimation(.easeInOut(duration: 0.25)) { page += 1 }
    }

    /// Погоду ждём недолго: без неё утро тоже полное.
    private func load() async {
        if let place = store.weatherPlace {
            let ask = Task { await weather.load(place) }
            let deadline = Task { try? await Task.sleep(for: .seconds(2.5)); ask.cancel() }
            await ask.value
            deadline.cancel()
        }
        slides = MorningBrief(store: store, day: weather.days.first { Calendar.current.isDateInToday($0.date) })
            .slides(tr: { $0.tr }, money: { CalculationEngine.money($0) }, date: { $0.formatted(.dateTime.weekday(.wide).day().month(.wide)) },
                    day: { NextStep.day($0) })
    }
}

extension MorningBrief {
    /// Из записанного в открытом объекте.
    @MainActor init(store: AppStore, day: SiteWeatherDay?) {
        weather = day.map { Weather(low: Int($0.minTemp.rounded()), high: Int($0.maxTemp.rounded()), advice: $0.verdict == .good ? nil : $0.advice) }
        works = store.objectWorks.schedule.map { Work(title: $0.title, place: $0.place, start: $0.start, end: $0.end, done: $0.status == .done) }
        let stages = store.paymentStages
        for (stage, amount) in zip(stages, PaymentStage.amounts(stages, total: store.paymentContractSum)) where store.paymentPaid(stage) == nil {
            payments.append(Payment(title: stage.title, amount: amount, due: stage.due))
        }
        let budget = store.budgetLimit(for: store.activeProjectID)
        left = budget > 0 ? budget - store.budgetActual : nil
        waiting = store.waiting().map(\.title)
    }
}

extension AppStore {
    /// Точка для прогноза: адрес объекта, иначе город; нет ни того ни другого — nil.
    var weatherPlace: SiteWeatherPlace? {
        if let latitude = passport.latitude, let longitude = passport.longitude {
            return SiteWeatherPlace(latitude: latitude, longitude: longitude, name: projectDisplayName)
        }
        if let region = userRegion, let latitude = region.latitude, let longitude = region.longitude {
            return SiteWeatherPlace(latitude: latitude, longitude: longitude, name: region.city.tr)
        }
        return nil
    }
}

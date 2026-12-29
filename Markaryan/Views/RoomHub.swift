import SwiftUI

// MARK: - Комната целиком: макет, одно дело и шесть дверей
// С этого начинается любая комната: сверху она сама — как сейчас и какой станет, под ней что с ней и одна жёлтая кнопка, ниже размеры, дизайн,
// смета, работы, фото и время. Каждая плитка — своя страница (RoomPage.swift). Что с комнатой и какая кнопка — Core/RoomSteps.swift.

struct RoomHub<Bar: View>: View {
    @Environment(\.colorScheme) private var scheme
    let plan: FloorPlan
    let facts: RoomFacts
    let pins: [RoomMaketView.Pin]
    /// Что сейчас делают в комнате: работа графика или задача — и до какого числа.
    let going: (title: String, until: Date?)?
    /// Почему жёлтая кнопка сейчас не платит: ИИ ещё работает.
    let startedAt: Date?
    let openWall: (Int) -> Void
    let openPin: (RoomMaketView.Pin) -> Void
    let hold: (Int) -> Void
    let press: (RoomButton) -> Void
    let open: (RoomTab) -> Void
    let openTime: () -> Void
    let bar: Bar

    @EnvironmentObject private var store: AppStore
    @State private var future = false
    @State private var quote: RepairQuote?
    @State private var cardHeight: CGFloat = 440

    var body: some View {
        VStack(spacing: 0) {
            bar.padding(.horizontal, 16).readableWidth()
            GeometryReader { box in
                // Макету — всё, что осталось от карточки, но не меньше двух пятых экрана; карточка не помещается — прокручивается сама.
                let model = max(box.size.height * 0.42, box.size.height - cardHeight + 26)
                ZStack(alignment: .top) {
                    scene.frame(width: box.size.width, height: model)
                    ScrollView {
                        card.background(ScreenFrameReader { if abs($0.height - cardHeight) > 1 { cardHeight = $0.height } })
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    .frame(height: min(cardHeight, box.size.height - model + 26))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .task(id: store.quoteKey) {
            let next = await store.roomQuoteLater(plan.id)
            if !Task.isCancelled { quote = next }
        }
    }

    // MARK: Макет: «Сейчас» и «Как станет»

    @ViewBuilder private var scene: some View {
        let picture = plan.chosenProposal != nil
        ZStack(alignment: .top) {
            if future, picture {
                MaketRoomPicture(planID: plan.id, whole: true)
                    .overlay {
                        // В светлой теме снимок — своя карточка: в страницу он не растворяется.
                        if scheme == .dark {
                            LinearGradient(stops: [.init(color: Theme.background, location: 0), .init(color: Theme.background.opacity(0), location: 0.25),
                                                   .init(color: Theme.background.opacity(0), location: 0.75), .init(color: Theme.background, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .transition(.opacity)
            } else {
                RoomMaketView(plan: plan, pins: pins, detailed: true, openWall: openWall, openPin: openPin, hold: hold)
                    .padding(.top, picture ? 62 : 0).padding(.bottom, marked ? 22 : 44)
                    .overlay(alignment: .bottom) { if !marked { hint } }
                    .transition(.opacity)
            }
            if picture {
                MaketSegments(selection: $future.animation(.easeInOut(duration: 0.3)), items: [(false, "Сейчас", nil), (true, "Как станет", nil)])
                    .padding(.top, 6)
            }
        }
    }

    /// Метку уже ставили — подсказка больше не нужна.
    private var marked: Bool { pins.contains { if case .photos = $0.face { return false } else { return true } } }

    private var hint: some View {
        Label("Подержите стену, чтобы поставить метку", systemImage: "hand.tap")
            .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 20).padding(.bottom, 32)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Карточка

    private var card: some View {
        var button = RoomButton.hub(facts)
        // Прикидка уже есть: её проверяют и сохраняют, а не считают заново.
        if button.action == .openEstimate, let quote, !quote.isEmpty { button = RoomButton(action: .openEstimate, title: "Проверить смету") }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: going?.title ?? RoomStep.state(facts).tr).maketFont(24, .semibold, relativeTo: .title2).tracking(-0.7).foregroundStyle(Theme.ink)
                        .lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                    Text(verbatim: line).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let quote, !quote.isEmpty {
                    Text(verbatim: sum(quote)).maketFont(19, .semibold, relativeTo: .headline, digits: true).foregroundStyle(Theme.ink)
                        .lineLimit(1).fixedSize()
                        .accessibilityLabel(Text(verbatim: "Смета".tr + " " + sum(quote)))
                }
            }
            MaketRuler(progress: facts.progress, height: 16)
            if button.action == .wait {
                RoomWaitBar(title: button.title, work: facts.designing ? .roomDesign : .render, startedAt: startedAt) { open(.design) }
            } else {
                RoomPriceButton(button: button, icon: button.action.symbol) { press(button) }
            }
            doors
        }
        .padding(18)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        .padding(.horizontal, 8).padding(.bottom, 8)
        .readableWidth(720)
    }

    /// Смету ещё не сохранили — это прикидка.
    private func sum(_ quote: RepairQuote) -> String { (facts.hasEstimate ? "" : "≈ ") + MoneyText.short(quote.total.typical) }

    private var line: String {
        if let until = going?.until { return String(format: "до %@".tr, NextStep.day(until)) }
        return RoomStep.next(facts).hint.tr
    }

    // MARK: Шесть дверей

    private struct Door: Identifiable {
        let id: Int
        let symbol: String, title: String, note: String
        let action: () -> Void
    }

    private var doors: some View {
        let photos = store.roomPhotos(plan.id).count
        let style = plan.chosenProposal?.style ?? ""
        let list = [
            Door(id: 0, symbol: "ruler", title: "Размеры", note: Units.area(plan.area, digits: 1)) { open(.dims) },
            Door(id: 1, symbol: "wand.and.stars", title: "Дизайн", note: style.isEmpty ? "пока нет".tr : style.tr) { open(.design) },
            Door(id: 2, symbol: "rublesign", title: "Смета", note: quote.map { $0.isEmpty ? "пока нет".tr : sum($0) } ?? "…") { open(.estimate) },
            Door(id: 3, symbol: "checkmark", title: "Работы", note: facts.tasks == 0 ? "пока нет".tr : String(format: "%lld из %lld".tr, facts.tasksDone, facts.tasks)) { open(.works) },
            Door(id: 4, symbol: "photo", title: "Фото", note: photos == 0 ? "пока нет".tr : String(format: "снимков: %lld".tr, photos)) { open(.photos) },
            Door(id: 5, symbol: "clock", title: "Время", note: "было и станет".tr, action: openTime),
        ]
        return RoomDoorGrid { ForEach(list) { door in face(door) } }
    }

    private func face(_ door: Door) -> some View {
        Button { Haptics.tap(); door.action() } label: {
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: door.symbol).font(.title3.weight(.medium)).foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 26, alignment: .leading)
                Spacer(minLength: 8)
                Text(door.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                // Пояснения одного размера на всех плитках: длинное встаёт в две строки, а не мельчает.
                Text(verbatim: door.note).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading).wholeWords(door.note)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

/// Плитки по три в ряд, на крупном шрифте — по две.
private struct RoomDoorGrid<Content: View>: View {
    let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: typeSize > .xLarge ? 2 : 3), spacing: 9) { content }
    }
}

extension RoomButton.Action {
    var symbol: String {
        switch self {
        case .makeDesign: return "wand.and.stars"
        case .makeRenders: return "photo"
        case .open3D: return "cube"
        case .openEstimate: return "doc.text"
        case .materials: return "shippingbox"
        case .addWork: return "plus"
        case .photo: return "camera"
        case .gallery: return "photo.on.rectangle"
        case .wait: return "clock"
        case .startWork, .checkRemarks, .sendRemarks, .openRemarks: return "arrow.right"
        case .startCheck: return "checkmark"
        case .signAct, .openAct: return "signature"
        }
    }
}

// MARK: - «Время»: комната по датам, от первого снимка до дизайна

/// Снимки одной комнаты лентой: листаешь — видно, как менялась; последним — какой станет.
struct RoomTimeView: View {
    let plan: FloorPlan
    /// Снять сегодня: страница закроется, камеру откроет комната.
    let photo: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @State private var index: Int?
    /// Ролик: снимки сменяются сами от первого до последнего.
    @State private var playing = false
    @State private var lens = false
    @State private var twoPhotos = false
    /// Весь ролик — секунд десять, но не дольше трёх на снимок.
    private static let film = 10.0

    private enum Shot: Identifiable {
        case photo(ProjectPhoto), future
        var id: String { if case .photo(let photo) = self { return photo.id.uuidString } else { return "future" } }
    }

    private var shots: [Shot] {
        store.roomPhotos(plan.id).sorted { $0.date < $1.date }.map { Shot.photo($0) } + (plan.chosenProposal == nil ? [] : [.future])
    }

    var body: some View {
        let shots = self.shots
        let now = min(index ?? max(shots.count - 1, 0), max(shots.count - 1, 0))
        Group {
            if shots.isEmpty {
                VStack {
                    MaketEmptyState(clip: "photo", title: "Здесь появится история комнаты", text: "Снимайте с одной точки: до ремонта, в работе и после — и увидите, как она менялась.",
                                    button: "Снять фото", icon: "camera", page: true) { leave() }
                }
            } else {
                MaketOverPicture {
                    GeometryReader { box in
                        picture(shots[now], wide: width == .regular).frame(width: box.size.width, height: box.size.height).clipped()
                            .overlay {
                                LinearGradient(stops: [.init(color: Color.black.opacity(0.45), location: 0), .init(color: Color.black.opacity(0), location: 0.25)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                            .id(shots[now].id).transition(.opacity)
                    }
                    .ignoresSafeArea(edges: .top)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 20).onEnded { drag in
                        step(drag.translation.width < 0 ? 1 : -1, from: now, of: shots.count)
                    })
                } card: {
                    card(shots, now)
                }
            }
        }
        .overlay(alignment: .top) { top(shots, now) }
        .background { Theme.background.ignoresSafeArea() }
        .task(id: playing) { await play(shots.count) }
        .fullScreenCover(isPresented: $lens) {
            let opened = store.openWallPhotos(plan.id), pair = store.wallLens(plan.id)
            // Стоим у стены — лупа прямо на ней; два снимка — если камеры нет или смотрят издалека.
            if CameraStage.isSupported, !twoPhotos, !opened.isEmpty { WallLensLive(photos: opened, pair: pair == nil ? nil : { reopen() }) }
            else if let pair { RoomWallLens(room: plan.name.tr, opened: pair.open, now: pair.now) }
        }
    }

    /// Лупу на стене закрыли ради двух снимков: их окно — когда уйдёт первое.
    private func reopen() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            twoPhotos = true
            lens = true
        }
    }

    private func play(_ count: Int) async {
        guard playing, count > 1 else { return }
        index = 0
        for next in 1..<count {
            try? await Task.sleep(for: .seconds(min(3, Self.film / Double(count))))
            guard !Task.isCancelled, playing else { return }
            withAnimation(.easeInOut(duration: 0.6)) { index = next }
        }
        playing = false
    }

    private func top(_ shots: [Shot], _ now: Int) -> some View {
        HStack {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            Spacer()
            if shots.indices.contains(now) {
                Text(verbatim: title(shots[now])).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .padding(.horizontal, 14).frame(minHeight: 40).background(Theme.photoTag.opacity(0.75), in: Capsule())
            }
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    @ViewBuilder private func picture(_ shot: Shot, wide: Bool = false) -> some View {
        switch shot {
        case .photo(let photo): Color.clear.overlay { ProjectPhotoByID(id: photo.id, maxPixel: 1600) }
        case .future: MaketRoomPicture(planID: plan.id, whole: wide, covered: wide ? 240 : 0)
        }
    }

    private func title(_ shot: Shot) -> String {
        switch shot {
        case .photo(let photo): return NextStep.day(photo.date)
        case .future: return "Как станет".tr
        }
    }

    private func card(_ shots: [Shot], _ now: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: plan.name.tr).maketFont(24, .semibold, relativeTo: .title2).tracking(-0.7).foregroundStyle(Theme.ink)
            ScrollViewReader { strip in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(shots.enumerated()), id: \.element.id) { number, shot in
                            Button { Haptics.selection(); playing = false; withAnimation(.easeInOut(duration: 0.3)) { index = number } } label: {
                                picture(shot).frame(width: 66, height: 66)
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(number == now ? Theme.fill : Color.clear, lineWidth: 3) }
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.95))
                            .accessibilityLabel(Text(verbatim: title(shot)))
                            .accessibilityAddTraits(number == now ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: now, initial: true) { _, value in withAnimation { strip.scrollTo(shots[value].id, anchor: .center) } }
            }
            Text(shots.count < 3 ? "Снимайте с одной точки — будет видно, как комната меняется." : "Листайте снимки пальцем. Последний — ваш дизайн.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if shots.count > 1 {
                MaketButtonRow {
                    if store.wallLens(plan.id) != nil || (CameraStage.isSupported && !store.openWallPhotos(plan.id).isEmpty) {
                        MaketButton(title: "Заглянуть в стену", icon: "magnifyingglass", primary: false, fill: true) { playing = false; twoPhotos = false; lens = true }
                    }
                    MaketButton(title: playing ? "Стоп" : "Ролик", icon: playing ? "stop.fill" : "play.fill", primary: false, fill: true) { playing.toggle() }
                }
            }
            Button { Haptics.tap(); leave() } label: { MaketButtonFace(title: "Снять комнату сегодня", icon: "camera", kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 18, y: -4)
        .padding(.horizontal, 8).padding(.top, -26).padding(.bottom, 8)
        .readableWidth(720)
    }

    private func step(_ by: Int, from now: Int, of count: Int) {
        playing = false
        guard (0..<count).contains(now + by) else { return }
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.3)) { index = now + by }
    }

    private func leave() {
        dismiss()
        photo()
    }
}

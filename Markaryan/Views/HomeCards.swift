import SwiftUI

// MARK: - Карточки «Дома»: слова под снимком, три первых дела, «Дальше», этап, «Часто берёте», «Простой вид»
// Что показать, решает HomeRoot.swift и чистая логика Core/HomeHouse.swift, Core/NextStep.swift.

/// Слова по центру под снимком.
struct HomeWords: View {
    /// Русские ключи.
    let title: String
    let note: String

    var body: some View {
        VStack(spacing: 6) {
            Text(verbatim: title.tr.held).maketFont(29, .semibold, relativeTo: .title).tracking(-0.9).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: note.tr.held).font(.body).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 6)
    }
}

// MARK: - «Три дела на первый вечер»

struct HomeSteps: View {
    let evening: FirstEvening
    /// Все три сделаны — «к моему дому»: карточка уходит навсегда.
    var finish: () -> Void = {}
    let open: (FirstEvening.Step) -> Void
    @Environment(\.openPlace) private var place

    init(evening: FirstEvening, finish: @escaping () -> Void = {}, open: @escaping (FirstEvening.Step) -> Void) {
        self.evening = evening
        self.finish = finish
        self.open = open
    }

    var body: some View {
        VStack(spacing: 4) {
            MaketRuler(progress: Double(evening.done) / 3, marks: 3, height: 18).padding(.horizontal, 10).padding(.bottom, 6)
            ForEach(FirstEvening.Step.allCases) { row($0) }
            button.padding(.top, 8)
        }
        .padding(.horizontal, 10).padding(.top, 16).padding(.bottom, 10)
        .softCard()
    }

    private func row(_ step: FirstEvening.Step) -> some View {
        let done = step.rawValue < evening.done, now = step.rawValue == evening.done
        return HStack(spacing: 13) {
            ZStack {
                Circle().fill(done || now ? Theme.fill : Theme.panelRaised)
                if done {
                    Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                } else {
                    Text(verbatim: "\(step.rawValue + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(now ? Theme.onAccent : Theme.ink)
                }
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title.tr).font(.headline.weight(.semibold)).foregroundStyle(done ? Theme.inkSecondary : Theme.ink)
                Text((done ? step.done : step.note).tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            MaketShelfClipIcon(name: step.clip, size: 48, playing: now, radius: 15)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .opacity(done || now ? 1 : 0.55)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(done ? "готово" : ""))
    }

    @ViewBuilder private var button: some View {
        if let step = evening.step {
            Button { Haptics.tap(); open(step) } label: { MaketButtonFace(title: step.button, kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            VStack(spacing: 8) {
                Button { Haptics.success(); withAnimation(.snappy) { finish() } } label: { MaketButtonFace(title: "Дальше, к моему дому", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                Button { Haptics.tap(); place(.addRoom) } label: { MaketButtonFace(title: "Снять ещё комнату", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }
}

// MARK: - «Дальше»: одно дело

struct HomeNextCard: View {
    let choice: NextStep.Choice
    /// Стены ещё открыты, а труб и проводов на снимках нет.
    let pipes: Bool
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize

    private var step: NextStep { choice.step }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                // Карточка целиком ведёт туда же, куда жёлтая кнопка: в перчатке по кнопке можно и не попасть.
                Button { Haptics.tap(); open(step.open) } label: { deal }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .accessibilityElement(children: .combine)
                links
            }
            .padding(10)
            .softCard()
            if pipes {
                MaketActionGroup {
                    MaketActionRow(symbol: "camera", title: HiddenWorksHint.text, detail: "Скрытые работы", clip: "photo") { open(.files) }
                }
            }
        }
    }

    private var deal: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                if !typeSize.isAccessibilitySize { MaketShelfClipIcon(name: step.clip, size: 92, playing: true, radius: 20) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: kicker).font(.subheadline.weight(.semibold)).foregroundStyle(step.isLate ? Theme.danger : Theme.accent)
                    Text(verbatim: step.title).maketFont(20, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.ink).lineLimit(3)
                    if !step.detail.isEmpty {
                        Text(verbatim: step.detail).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            MaketButtonFace(title: step.button, kind: .primary)
        }
        .contentShape(Rectangle())
    }

    /// Срочных несколько — «Первое из 3»; просрочку прячем нельзя.
    private var kicker: String {
        choice.more > 0 && !step.isLate ? String(format: "Первое из %lld".tr, choice.more + 1) : step.kicker
    }

    @ViewBuilder private var links: some View {
        if let stage = step.stage {
            MaketLink("Уже сделано или не нужно", chevron: false) { open(.stage(stage.number)) }.padding(.top, 4)
        } else if choice.more > 0 {
            MaketLink(String(format: "ещё срочного: %lld".tr, choice.more)) { open(.inbox) }.padding(.top, 4)
        }
    }
}

// MARK: - Дом готов

struct HomeFinished: View {
    @Environment(\.openPlace) private var open

    var body: some View {
        VStack(spacing: 10) {
            Button { Haptics.tap(); open(.movie) } label: { MaketButtonFace(title: "Собрать ролик на память", kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            Button { Haptics.tap(); open(.newObject) } label: { MaketButtonFace(title: "Начать новый объект", kind: .second) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }
}

// MARK: - Этап ремонта

struct HomeStage: View {
    let readiness: ObjectReadiness
    @Environment(\.openPlace) private var open

    var body: some View {
        Button { Haptics.tap(); open(.repairPath) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 0); note }
                    VStack(alignment: .leading, spacing: 2) { title; note }
                }
                MaketRuler(progress: readiness.ruler).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityHint(Text("Путь ремонта"))
        .padding(.horizontal, 2)
    }

    private var title: some View {
        Text(verbatim: readiness.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            .lineLimit(2).multilineTextAlignment(.leading)
    }

    /// Срок или «работ сделано 40 %»; сказать нечего — куда ведёт касание.
    private var note: some View {
        HStack(spacing: 4) {
            Text(verbatim: readiness.note() ?? "Путь ремонта".tr).lineLimit(1)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
        .font(.subheadline).foregroundStyle(readiness.isLate() ? Theme.danger : Theme.muted)
    }
}

// MARK: - «Пока вас не было»: новости мастеров

struct HomeStories: View {
    let object: UUID?
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.scenePhase) private var phase
    /// Что уже смотрели — номера новостей через запятую, последние шестьдесят.
    @AppStorage("home.storiesSeen") private var saved = ""
    /// Что было просмотрено к началу этого захода: просмотренное сейчас остаётся в ряду с серым кольцом.
    @State private var before: Set<String>?
    @State private var opened: Opened?

    private struct Opened: Identifiable { let id: Int }
    /// Старше трёх дней — уже не новость: сданные работы и так ждут в «Дальше».
    private static let span: TimeInterval = 3 * 86_400

    private var seen: Set<String> { Set(saved.split(separator: ",").map(String.init)) }
    private var stories: [HomeStory] {
        let old = before ?? seen
        return HomeStory.list(store.objectWorks, tasks: store.projectTasks, since: Date().addingTimeInterval(-Self.span)).filter { !old.contains($0.id) }
    }

    var body: some View {
        let list = stories
        Group {
            if !list.isEmpty { HomeStoriesRow(stories: list, seen: seen) { opened = Opened(id: $0) }.padding(.top, 6) }
        }
        .onAppear {
            if before == nil { before = seen }
            #if DEBUG
            if HomeDemo.sheet == "story", !list.isEmpty { HomeDemo.sheet = nil; opened = Opened(id: 0) }
            #endif
        }
        .onChange(of: phase) { _, now in if now == .background { before = seen } }
        .fullScreenCover(item: $opened) { item in
            HomeStoryView(stories: list, start: item.id, onSeen: mark) { place in
                opened = nil
                guard let place else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(420))
                    open(place)
                }
            }
        }
    }

    private func mark(_ id: String) {
        guard !seen.contains(id) else { return }
        saved = (saved.split(separator: ",").map(String.init) + [id]).suffix(60).joined(separator: ",")
    }
}

// MARK: - «Часто берёте»

struct HomePicksRow: View {
    @AppStorage(HomePicks.key) private var saved = ""
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var choosing = false

    var body: some View {
        let perRow = typeSize > .xLarge ? 2 : HomePicks.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Часто берёте").font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { Haptics.tap(); choosing = true } label: {
                    Text("Изменить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).frame(minHeight: 30).contentShape(Rectangle()).tapArea(8)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: perRow), spacing: 12) {
                ForEach(HomePicks.read(saved), id: \.key) { spot in
                    Button { Haptics.tap(); open(spot) } label: { HomePickFace(spot: spot) }.buttonStyle(PressScaleStyle(scale: 0.95))
                }
            }
        }
        .padding(.horizontal, 2)
        .sheet(isPresented: $choosing) { HomePicksSheet(saved: $saved) }
        #if DEBUG
        .onAppear { if HomeDemo.sheet == "picks" { HomeDemo.sheet = nil; choosing = true } }
        #endif
    }
}

/// Кружок с роликом функции и её имя; `number` — место в ряду на листе выбора.
private struct HomePickFace: View {
    let spot: AppSpot
    var number: Int?
    var dimmed = false

    var body: some View {
        let item = AppCatalog.function(spot)
        VStack(spacing: 7) {
            MaketShelfClipFace(name: item?.clip ?? "magic")
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 74)
                .clipShape(Circle())
                .padding(number == nil ? 0 : 3)
                .overlay { if number != nil { Circle().strokeBorder(Theme.fill, lineWidth: 2.5) } }
                .overlay(alignment: .topTrailing) {
                    if let number {
                        Text(verbatim: "\(number)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                            .frame(width: 24, height: 24).background(Theme.fill, in: Circle())
                    }
                }
            Text((item?.title ?? "").tr).font(.footnote.weight(.semibold)).foregroundStyle(dimmed ? Theme.muted : Theme.ink)
                .lineLimit((item?.title ?? "").tr.wordLines).minimumScaleFactor(0.65).multilineTextAlignment(.center).wholeWords((item?.title ?? "").tr)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct HomePicksSheet: View {
    @Binding var saved: String
    @State private var picked: [AppSpot] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 18) {
                WindowHeader(title: "Часто берёте", note: "Выберите четыре. Порядок — по очереди нажатий")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: UIDevice.current.userInterfaceIdiom == .pad ? 4 : 3), spacing: 18) {
                    ForEach(HomePicks.choices, id: \.key) { spot in
                        let place = picked.firstIndex(of: spot)
                        Button { Haptics.selection(); withAnimation(.snappy(duration: 0.2)) { picked = HomePicks.toggled(spot, in: picked) } } label: {
                            HomePickFace(spot: spot, number: place.map { $0 + 1 }, dimmed: place == nil)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                        .accessibilityAddTraits(place == nil ? [] : .isSelected)
                    }
                }
                Button { Haptics.success(); saved = HomePicks.write(picked); dismiss() } label: { MaketButtonFace(title: "Готово", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .disabled(picked.count != HomePicks.count)
            }
            .padding(20)
        }
        .presentationDragIndicator(.visible)
        .onAppear { picked = HomePicks.read(saved) }
    }
}

// MARK: - Комнаты: последняя плитка

struct HomeAddRoomTile: View {
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 10) {
                Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Theme.accent)
                Text("Добавить комнату").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            }
            .padding(12)
            .frame(maxWidth: .infinity).frame(height: 164)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

// MARK: - «Простой вид»

/// Крупно: одно дело, четыре кнопки и голос. Для тех, кому на «Доме» тесно.
struct HomeSimple: View {
    let choice: NextStep.Choice
    /// Вернуть обычный вид.
    let back: () -> Void
    @Environment(\.openPlace) private var open

    static let key = "home.simple"

    private struct Big: Identifiable {
        let id: Int
        let spot: AppPlace
        let title: String
        let clip: String
    }

    private static let buttons = [
        Big(id: 0, spot: .scanReceipt, title: "Снять чек", clip: "receipt"), Big(id: 1, spot: .spending, title: "Траты", clip: "pay"),
        Big(id: 2, spot: .team, title: "Кто работает", clip: "team"), Big(id: 3, spot: .allRooms, title: "Комнаты", clip: "apartment"),
    ]

    var body: some View {
        let step = choice.step
        VStack(spacing: 14) {
            Color.clear.aspectRatio(1.9, contentMode: .fit)
                .overlay { MaketClipPicture(clip: "home-living") }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(verbatim: step.title).maketFont(32, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: step.detail.isEmpty ? step.kicker : step.detail).font(.title3).foregroundStyle(step.isLate ? Theme.danger : Theme.muted)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
            Button { Haptics.tap(); open(step.open) } label: {
                Text(step.button.tr).font(.title2.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 68).maketActionPlate(true)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            TilePairs(items: Self.buttons) { item in big(item) }
            Button { Haptics.tap(); open(.nika) } label: {
                Label("Спросить Нику голосом", systemImage: "mic.fill").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(Theme.panelRaised, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            MaketLink("Вернуть обычный вид", chevron: false, action: back).padding(.top, 6)
        }
    }

    private func big(_ item: Big) -> some View {
        Button { Haptics.tap(); open(item.spot) } label: {
            HStack(spacing: 12) {
                MaketShelfClipIcon(name: item.clip, size: 58, radius: 18)
                Text(item.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(item.title.tr.wordLines).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
                    .wholeWords(item.title.tr)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 78, maxHeight: .infinity)
            .softCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

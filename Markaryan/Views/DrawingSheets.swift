import SwiftUI

// MARK: - «Чертежи»: страница и её окна
// Что на листах, список листов, «Настроить листы» и лист во весь экран. Сам экран — DrawingSetView.

/// «Чертежи» открытого объекта: квартира одним комплектом или комната. Комнат нет — что сделать.
struct DrawingsPage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var picked: DrawingChoice.Target?
    /// Запрос держим, пока не выбрали другое: пересчитывать его при каждой перерисовке — пересобирать листы.
    @State private var shown: Shown?
    @State private var ready = false
    private let recipient: SendRecipient
    private let sections: Set<String>?

    private struct Shown {
        let request: DrawingRequest
        let choices: DrawingChoices
    }

    /// `roomID` — открыть её листы; nil — всего объекта. Другую комнату выбирают в заголовке.
    init(roomID: UUID? = nil, recipient: SendRecipient = .me, sections: Set<String>? = nil) {
        self.recipient = recipient
        self.sections = sections
        _picked = State(initialValue: roomID.map(DrawingChoice.Target.room))
    }

    var body: some View {
        Group {
            if let shown {
                DrawingSetView(source: shown.request.source, objectName: shown.request.name, address: shown.request.address, engineering: shown.request.engineering,
                               recipient: recipient, sections: sections, version: shown.request.id, choices: shown.choices, crew: crew(shown), embedded: true) { target in
                    picked = target
                    load()
                }
            } else if ready {
                MaketEmptyState(clip: "draw", title: "Сначала нужна комната", text: "Чертежи соберутся сами по размерам комнаты.",
                                button: "Добавить комнату", icon: "plus", page: true) { open(.addRoom) }
                    .pageTitle(Text("Чертежи"))
            } else {
                Color.clear.screenBackground()
            }
        }
        .hidesFloatingTabBar(shown != nil)
        .helperScreen("Чертежи")
        .onAppear { if shown == nil { load() } }
        .onChange(of: store.floorPlans.map(Mark.init)) { load() }
    }

    /// Что в комнате могло поменяться, пока экран открыт.
    private struct Mark: Equatable {
        let id: UUID
        let name: String
        let edited: Date?
        let design: UUID?

        init(_ plan: FloorPlan) {
            id = plan.id
            name = plan.name
            edited = plan.editedAt
            design = plan.chosenProposal?.id
        }
    }

    /// Мастера этого объекта: им раздают листы и по ним видно, у кого старые.
    private func crew(_ shown: Shown) -> DrawingCrew {
        let target: String
        switch shown.choices.current.target {
        case .apartment(let id): target = "home-" + id.uuidString
        case .room(let id): target = "room-" + id.uuidString
        }
        return DrawingCrew(object: store.activeProjectID, target: target, people: ExportSendSheet.people(store))
    }

    private func load() {
        ready = true
        guard let choices = DrawingChoices(store.floorPlans, picked: picked), let request = DrawingRequest.forObject(store, picked: picked) else { return shown = nil }
        shown = Shown(request: request, choices: choices)
    }
}

// MARK: - Окна

/// «Чертежи · Кухня ⌄»: квартира целиком или одна комната.
struct DrawingChoiceSheet: View {
    let choices: DrawingChoices
    let onPick: (DrawingChoice.Target) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Что на чертежах?")
                MaketChoiceList(choices.list.map(Self.row), selection: Binding(get: { choices.current.target }, set: { _ in })) { target in
                    dismiss()
                    if target != choices.current.target { onPick(target) }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }

    private static func row(_ choice: DrawingChoice) -> MaketChoice<DrawingChoice.Target> {
        let area = Units.area(choice.area)
        var parts = [area]
        if choice.rooms > 1 { parts.insert(String(format: "комнат: %lld".tr, choice.rooms), at: 0) }
        if choice.levels > 1 { parts.append(String(format: "этажей: %lld".tr, choice.levels)) }
        let whole = choice.rooms > 1
        return MaketChoice(id: choice.target, symbol: whole ? "square.split.bottomrightquarter" : "square.dashed", title: choice.name.tr, detail: parts.joined(separator: " · "))
    }
}

/// «Все листы»: по разделам, открытый — с галочкой.
struct DrawingListSheet: View {
    let index: DrawingIndex
    let standard: DrawingStandard
    let page: Int
    let onPick: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    WindowHeader(title: "Все листы")
                    ForEach(index.groups, id: \.section) { group in
                        SectionHeader(group.section.label(standard), note: String(group.entries.count))
                        MaketActionGroup {
                            ForEach(group.entries) { entry in row(entry, last: entry == group.entries.last) }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
                .readableWidth()
            }
            .onAppear { if let id = index.entry(page)?.id { reader.scrollTo(id, anchor: .center) } }
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func row(_ entry: DrawingSheetEntry, last: Bool) -> some View {
        let on = entry.page == page
        return Button { Haptics.selection(); onPick(entry.page); dismiss() } label: {
            HStack(spacing: 12) {
                Text(verbatim: String(entry.page + 1)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
                    .frame(minWidth: 28, alignment: .leading)
                Text(entry.title).font(.headline).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if on { MaketCheckMark(on: true) } else {
                    Text(verbatim: entry.paper).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(.vertical, 8).frame(minHeight: 52)
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .id(entry.id)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// «Настроить листы»: разделы, что скрыть, оформление по стране, стадия и шифр. Меняется черновик — листы пересоберутся
/// один раз, когда окно закроют.
struct DrawingOptionsSheet: View {
    @Binding var options: DrawingSheetOptions
    let audience: DrawingAudience
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DrawingSheetOptions
    @State private var oneLeft = false

    init(options: Binding<DrawingSheetOptions>, audience: DrawingAudience) {
        _options = options
        self.audience = audience
        _draft = State(initialValue: options.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                if audience.sections.count > 1 { sections }
                layers
                standard
                stamp
            }
            .pageTitle(Text("Настроить листы"))
            .windowBar { dismiss() }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear(perform: apply)
    }

    private func apply() {
        guard draft != options else { return }
        draft.settings.save()
        options = draft
    }

    private var sections: some View {
        Section {
            ForEach(DrawingSection.allCases.filter(audience.sections.contains)) { section in
                Toggle(isOn: Binding(get: { draft.chosen(audience).contains(section) }, set: { _ in oneLeft = !draft.toggle(section, in: audience) })) {
                    Label(section.label(draft.settings.resolvedStandard()), systemImage: section.symbol)
                }
            }
        } header: { Text("Какие листы нужны") } footer: {
            if oneLeft { Text("Нужен хотя бы один раздел").foregroundStyle(Theme.warning) }
        }
    }

    private var layers: some View {
        Section {
            ForEach(DrawingLayerGroup.allCases) { group in
                Toggle(group.title.tr, isOn: Binding(get: { !draft.hidden.contains(group) }, set: { on in
                    if on { draft.hidden.remove(group) } else { draft.hidden.insert(group) }
                }))
            }
        } header: { Text("Что показать на листах") }
    }

    private var standard: some View {
        Section {
            Picker("Стандарт оформления", selection: $draft.settings.standard) {
                Text("Авто — по стране и языку").tag(DrawingStandardKind?.none)
                ForEach(DrawingStandardKind.allCases) { kind in Text(kind.title.tr).tag(Optional(kind)) }
            }
        } footer: {
            Text("Если не уверены — оставьте «Авто»: рамка и подписи будут как принято в вашей стране.")
        }
    }

    private var stamp: some View {
        Section {
            Picker("Стадия", selection: $draft.settings.stage) {
                Text("Не указывать").tag("")
                Text("П — проектная").tag("П")
                Text("Р — рабочая").tag("Р")
            }
            TextField("Шифр объекта (необязательно)", text: $draft.settings.code)
            NavigationLink { PlaceView(.requisites) } label: { Text("Организация и исполнитель в штампе") }
        } footer: {
            Text("Стадия и шифр нужны только для официального проекта — можно не заполнять.")
        }
    }
}

// MARK: - Лист во весь экран

/// Чертёж широкий, а телефон держат стоя: лист лежит вдоль экрана — в полтора раза крупнее. iPad и так широкий.
struct DrawingFullScreen: View {
    let url: URL
    let index: DrawingIndex
    @Binding var page: Int
    var live = DrawingLive([], floors: [])
    /// Файл одного листа — «Отправить этот лист».
    let file: (DrawingSheetEntry) async throws -> URL

    @Environment(\.dismiss) private var dismiss
    @AppStorage("hint.drawings.pinch") private var pinchSeen = false
    @State private var hint = false
    @State private var sending: Task<Void, Never>?
    @State private var note: String?
    /// Линейка включена и что намеряли последним.
    @State private var measuring = false
    @State private var size: DrawingRuler.Size?
    @State private var alive = false

    private var ruler: DrawingRuler? { live.ruler(page) }

    var body: some View {
        GeometryReader { box in
            DrawingPDFView(url: url, page: $page, sideways: box.size.height > box.size.width * 1.2, strip: false,
                           ruler: measuring ? ruler : nil, measured: { size = $0 })
        }
        .overlay(alignment: .top) { if hint, !measuring { pinch } }
        .overlay(alignment: .bottom) { tools }
        .screenBackground()
        .maketPinned {
            if let note { Text(note).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
            caption
            MaketButtonRow {
                MaketButton(title: "Закрыть", icon: "xmark", primary: false) { dismiss() }
                MaketButton(title: "Отправить этот лист", icon: "paperplane.fill") { send() }.disabled(sending != nil)
            }
        }
        .onAppear {
            hint = !pinchSeen
            pinchSeen = true
        }
        .task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            withAnimation { hint = false }
        }
        .onDisappear { sending?.cancel() }
        .onChange(of: page) { _, _ in size = nil }
        .fullScreenCover(isPresented: $alive) { model }
    }

    @ViewBuilder private var caption: some View {
        if measuring, ruler != nil {
            Text(verbatim: size.map(SheetRulerWords.text) ?? "Проведите пальцем от стены до стены".tr)
                .font(size == nil ? .subheadline.weight(.semibold) : .title2.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            // Не дотянул до стены: число есть, но верить ему можно только примерно.
            if size?.exact == false { Text("Примерно: конец не попал на стену").font(.footnote).foregroundStyle(Theme.muted) }
        } else {
            Text(index.header(page)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.center)
        }
    }

    /// «Размер» — померить пальцем; «Оживить» — лист на столе через камеру.
    private var tools: some View {
        HStack(spacing: 10) {
            if ruler != nil {
                GlassChip("Размер", icon: "ruler", selected: measuring) {
                    size = nil
                    withAnimation(.snappy) { measuring.toggle() }
                }
            }
            if live.stages[page] != nil { GlassChip("Оживить", icon: "cube.transparent") { alive = true } }
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private var model: some View {
        if let stage = live.stage(page), live.floors.indices.contains(stage.level) {
            SheetARView(stage: stage, title: index.entry(stage.page)?.title ?? "", floor: live.floors[stage.level], pdf: url)
        }
    }

    private var pinch: some View {
        Label("Разведите пальцы — станет крупнее", systemImage: "arrow.up.left.and.arrow.down.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 16).frame(minHeight: 48)
            .glassPanel(in: MaketPlate(), chip: true)
            .padding(.top, 12)
            .onTapGesture { withAnimation { hint = false } }
            .transition(.opacity)
    }

    private func send() {
        guard sending == nil, let entry = index.entry(page) else { return }
        note = nil
        sending = Task {
            defer { sending = nil }
            do {
                let url = try await file(entry)
                guard !Task.isCancelled else { return }
                ContactActions.share([url])
            } catch {
                guard !Task.isCancelled else { return }
                note = "Не удалось собрать файл. Попробуйте ещё раз.".tr
            }
        }
    }
}

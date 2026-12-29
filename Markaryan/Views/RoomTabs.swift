import SwiftUI

// MARK: - Вкладки страницы комнаты: «Размеры», «Смета», «Работы», «Фото»
// «Дизайн» — в RoomDesignTab.swift. Жёлтую кнопку ставит страница, здесь её второй раз нет.

// MARK: Размеры

/// Площадь, периметр, высота, окна и двери; чем мерили и что сверить; ниже — всё, что делают с размерами.
struct RoomDimsTab: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var ceiling = false

    var body: some View {
        numbers
        RoomTapeRow(report: MeasureReport(plan)) { open(.wall(plan.id, $0)) }
        RoomNotesCard(plan: plan)
        MaketActionGroup {
            MaketActionRow(symbol: "pencil.and.ruler", title: "Подвинуть стены", detail: "пальцем, прямо на плане", separator: true) {
                AppNavigator.shared.studio(plan.id, mode: .plan)
            }
            MaketActionRow(symbol: "ruler", title: "Измерить рулеткой", detail: "камерой, бесплатно", separator: true) { open(.ruler) }
            MaketActionRow(symbol: "viewfinder", title: "Переснять", detail: "размеры станут новыми, а дизайн, фото и задачи останутся") {
                RoomRetaking.shared.start(plan.id)
            }
        }
        MaketActionGroup {
            NavigationLink { PlaceStep { PlanMeasurementsView(plan: plan) } } label: {
                MaketActionRowLabel(symbol: "list.bullet.rectangle", title: "Все размеры", detail: "по стенам: посмотреть, изменить, отправить", separator: true)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            NavigationLink { OpeningsListView(plans: [plan], embedded: true) } label: {
                MaketActionRowLabel(symbol: "door.left.hand.closed", title: "Окна и двери", detail: RoomOpeningsText.line(plan, store), separator: true, clip: "facade")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            NavigationLink { PlanFeaturesScreen(planID: plan.id) } label: {
                MaketActionRowLabel(symbol: "square.stack.3d.down.right", title: "Детали комнаты", detail: details, separator: true)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            PlaceRow(.networksRoom(plan.id), "bolt.horizontal", "Электрика и трубы", "розетки, свет, вода — по строительным нормам", clip: "rebar", last: plan.scan3D == nil)
            if plan.scan3D != nil { RoomAsTakenRow(plan: plan) }
        }
        .sheet(isPresented: $ceiling) {
            MaketNumberSheet(title: "Высота потолка".tr, hint: "от пола до потолка", initial: plan.ceilingHeight) { value in
                guard let updated = MaketWallEdit.setCeiling(plan, to: value) else { return false }
                store.savePlan(updated)
                return true
            }
        }
    }

    /// Что уже нашли: «Проверить: 1 · 2 короба, балка»; деталей нет — ровные ли пол и стены; скана не было — что сюда вписать.
    private var details: String {
        guard !plan.features.isEmpty else { return evenness ?? "короба, балки, розетки, неровности" }
        let check = plan.features.filter { $0.needsCheck && !$0.confirmed }.count
        let found = PlanFeatures.summary(plan.features)
        return check > 0 ? String(format: "Проверить: %lld".tr, check) + " · " + found : found
    }

    /// Самое неровное по скану: «Пол: перепад 12 мм».
    private var evenness: String? {
        let lines = (plan.survey?.lines(in: plan) ?? []).filter { $0.id != "height" }
        guard !lines.isEmpty else { return nil }
        let rough = lines.filter { $0.grade != .good }.sorted { $0.grade > $1.grade }
        return rough.isEmpty ? "Скан: пол, стены и углы ровные" : rough.prefix(2).map { $0.title + ": " + $0.value }.joined(separator: " · ")
    }

    private var perimeter: Double { RoomWalls.list(plan).reduce(0) { $0 + $1.length } }

    private var numbers: some View {
        let windows = plan.windowsOnly.count, doors = plan.doorLeaves.count
        let guessed = plan.measure?.ceilingGuessed == true
        return RoomNumbers(items: [
            .init(value: Units.number(area: plan.area), label: Units.areaUnitTitle("площадь"), spoken: "площадь".tr + " " + Units.area(plan.area)),
            .init(value: Units.number(length: perimeter), label: Units.lengthUnitTitle("периметр"), spoken: "периметр".tr + " " + Units.length(perimeter)),
            .init(value: (guessed ? "≈" : "") + Units.number(length: plan.ceilingHeight), label: Units.lengthUnitTitle("высота"),
                  spoken: "высота".tr + " " + Units.length(plan.ceilingHeight), action: { ceiling = true }),
            .init(value: String(format: "%lld и %lld".tr, windows, doors), label: "окна и двери".tr, spoken: RoomOpeningsText.count(windows: windows, doors: doors)),
        ])
    }
}

/// Числа комнаты в ряд; у высоты — карандаш: касание вписывает её. Крупный шрифт — по два в ряд.
struct RoomNumbers: View {
    struct Item: Identifiable {
        let value: String
        /// Уже переведено, с единицей: «площадь, м²».
        let label: String
        let spoken: String
        var action: (() -> Void)? = nil
        var id: String { label }
    }

    let items: [Item]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let perRow = type.isBig ? 2 : 4
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: perRow), spacing: 14) {
            ForEach(items) { cell($0) }
        }
        .padding(.vertical, 14).padding(.horizontal, 4)
        .softCard()
    }

    @ViewBuilder private func cell(_ item: Item) -> some View {
        if let action = item.action {
            Button { Haptics.tap(); action() } label: { face(item, pencil: true) }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text(verbatim: item.spoken))
                .accessibilityHint(Text("Вписать высоту"))
        } else {
            face(item, pencil: false).accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: item.spoken))
        }
    }

    private func face(_ item: Item, pencil: Bool) -> some View {
        VStack(spacing: 1) {
            // Карандаш — у числа: рядом с подписью ей не хватало ширины («высота…»).
            HStack(spacing: 3) {
                Text(verbatim: item.value).maketFont(23, .semibold, relativeTo: .title2, digits: true).tracking(-0.8).foregroundStyle(Theme.ink)
                if pencil { Image(systemName: "pencil").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true) }
            }
            Text(verbatim: item.label).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }
}

enum RoomOpeningsText {
    /// «2 окна, 1 дверь».
    static func count(windows: Int, doors: Int) -> String {
        var counts: [String] = []
        if windows > 0 {
            counts.append(AppLanguage.isRussian ? "\(windows) " + CraftText.plural(windows, "окно", "окна", "окон") : String(format: "Окна: %lld".tr, windows))
        }
        if doors > 0 {
            counts.append(AppLanguage.isRussian ? "\(doors) " + CraftText.plural(doors, "дверь", "двери", "дверей") : String(format: "Двери: %lld".tr, doors))
        }
        return counts.isEmpty ? "без окон и дверей".tr : counts.joined(separator: ", ")
    }

    /// «2 окна, 1 дверь · примерно 106 тыс. ₽ с монтажом» — теми же строками цены, что в смете.
    @MainActor static func line(_ plan: FloorPlan, _ store: AppStore) -> String {
        let words = count(windows: plan.windowsOnly.count, doors: plan.doorLeaves.count)
        let total = store.openingLines([plan]).reduce(0) { $0 + $1.total }
        guard total > 0 else { return words }
        return words + " · " + String(format: "примерно %@ с монтажом".tr, MoneyText.short(total))
    }
}

/// «Как снято, в 3D»: цветная модель съёмки «План + 3D». Собирается — видно ход, не сохранилась — снять заново или убрать строку.
private struct RoomAsTakenRow: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var jobs = RoomScan3DJobs.shared
    @State private var viewing = false
    @State private var asking = false

    var body: some View {
        if let link = plan.scan3D {
            if let progress = store.modelProgress(plan.id) {
                VStack(alignment: .leading, spacing: 0) {
                    MaketActionRowLabel(symbol: "cube.transparent", title: "Как снято, в 3D", detail: "модель собирается, приложением можно пользоваться",
                                        value: "\(Int((progress * 100).rounded())) %", chevron: false)
                    MaketRuler(progress: progress, height: 14).padding(.bottom, 12)
                }
            } else if RoomScan3DStore.ready(link.folder) {
                MaketActionRow(symbol: "cube.transparent", title: "Как снято, в 3D", detail: "комната в цвете; мебель можно скрыть") { viewing = true }
                    .fullScreenCover(isPresented: $viewing) { RoomScan3DViewer(plan: plan) }
            } else {
                MaketActionRow(symbol: "cube.transparent", title: "Как снято, в 3D", detail: "модель не сохранилась — снять заново или убрать") { asking = true }
                    .confirmationDialog("3D‑модель не сохранилась", isPresented: $asking, titleVisibility: .visible) {
                        Button("Переснять эту комнату") { RoomRetaking.shared.start(plan.id, model: true) }
                        Button("Убрать", role: .destructive) { forget(link) }
                        Button("Отмена", role: .cancel) {}
                    } message: {
                        Text("Приложение закрыли, пока модель собиралась, или её файлов нет на этом устройстве. Переснимите эту комнату — дизайн, фото и записи останутся.")
                    }
            }
        }
    }

    /// Убираем только ссылку на модель, которой нет: размеры и дизайн комнаты те же.
    private func forget(_ link: RoomScan3D) {
        guard var fresh = store.floorPlans.first(where: { $0.id == plan.id }) else { return }
        RoomScan3DStore.remove(link.folder)
        fresh.scan3D = nil
        store.savePlan(fresh)
    }
}

// MARK: Смета

/// Во сколько обойдётся комната и что на неё купить. Смета объекта складывается из комнат сама.
struct RoomEstimateTab: View {
    let plan: FloorPlan
    let makeDesign: () -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var quote: RepairQuote?
    @State private var counted = false

    var body: some View {
        card
            .task(id: store.quoteKey) {
                let next = await store.roomQuoteLater(plan.id)
                guard !Task.isCancelled else { return }
                quote = next
                counted = true
            }
        if let quote, !quote.isEmpty { RoomPriceTags(plan: plan, tags: RoomPriceTag.list(quote.estimate, room: plan.id)) }
        MaketActionGroup {
            if let quote, !quote.isEmpty {
                NavigationLink { RoomItemsPage(planID: plan.id) } label: {
                    MaketActionRowLabel(symbol: "list.bullet.rectangle", title: "Все позиции", detail: "работы и материалы по видам", separator: true, clip: "smeta")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            if plan.chosenProposal != nil {
                DesignPriceRow(plan: plan)
            } else {
                MaketActionRow(symbol: "wand.and.stars", title: "Сделать дизайн", detail: "сумма станет точнее: по вашей отделке и мебели", clip: "magic", action: makeDesign)
            }
        }
        MaketLink("Смета всего объекта") { open(.estimate) }
    }

    @ViewBuilder private var card: some View {
        if let quote, !quote.isEmpty {
            sums(quote)
        } else if counted {
            MaketEmptyState(clip: "smeta", title: "Пока нечего считать", text: "Проверьте размеры комнаты — по ним посчитаем работы и материалы.")
        } else {
            HStack(spacing: 12) {
                ProgressView()
                Text("Считаем комнату…").font(.headline).foregroundStyle(Theme.onHero)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 84).maketHero()
        }
    }

    private func sums(_ quote: RepairQuote) -> some View {
        let total = MoneyText.fromTo(quote.total.low, quote.total.high)
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: String(format: (quote.isTurnkey ? "%@ под ключ" : "%@: отделка").tr, plan.name.tr)).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            Text(verbatim: total).maketFont(30, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1).foregroundStyle(Theme.onHero)
                .lineLimit(2).minimumScaleFactor(0.6)
            ViewThatFits(in: .horizontal) {
                HStack { part("Работы", quote.works); Spacer(minLength: 12); part("Материалы", quote.materials) }
                VStack(alignment: .leading, spacing: 2) { part("Работы", quote.works); part("Материалы", quote.materials) }
            }
            if quote.plainRooms > 0 {
                Text("Посчитана обычная отделка: дизайна у комнаты ещё нет.").font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            }
            if let missing = RepairQuote.missingText(quote.missing) {
                Text(verbatim: missing).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
        .accessibilityElement(children: .combine)
    }

    private func part(_ title: String, _ money: MoneyRange) -> some View {
        Text(verbatim: title.tr + " " + MoneyText.short(money.typical)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).fixedSize()
    }
}

/// «Все позиции» комнаты: виды работ с обычной ценой — та же сумма, что на вкладке.
struct RoomItemsPage: View {
    let planID: UUID
    @EnvironmentObject private var store: AppStore
    @State private var quote: RepairQuote?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let quote, !quote.isEmpty {
                    QuoteGroupsCard(quote: quote, scheme: store.objectPriceSettings.networks != nil)
                    PriceRow("Итого", text: MoneyText.fromTo(quote.total.low, quote.total.high), separator: false).padding(.horizontal, 16).softCard()
                    PriceCityRow()
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Все позиции").helperScreen("Все позиции")
        .task(id: store.quoteKey) {
            let next = await store.roomQuoteLater(planID)
            if !Task.isCancelled { quote = next }
        }
    }
}

// MARK: Работы

/// Приёмка и замечания комнаты, ниже — её задачи и работы графика.
struct RoomWorksTab: View {
    let plan: FloorPlan
    let addWork: () -> Void
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let deals = store.roomDeals(plan.id)
        let remarks = store.roomRemarks(plan.id), open = remarks.filter { !$0.isClosed }.sorted { $0.number < $1.number }
        MaketActionGroup {
            PlaceRow(.acceptRoom(plan.id), "checkmark.shield", "Приёмка", "чек‑лист и акт", clip: "shield")
            // Общий список — всего объекта; открытые этой комнаты стоят ниже, на этой же странице.
            if !remarks.isEmpty, open.isEmpty {
                PlaceRow(.remarks, "exclamationmark.bubble", "Замечания", "все исправлены", clip: "remarks")
            }
            PlaceRow(.newRemark(plan.id), "camera", "Снять замечание", "снимите, что исправить", clip: "photo", last: true)
        }
        if !open.isEmpty {
            SectionHeader("Замечания", note: "\(open.count)")
            RemarkRows(remarks: open)
        }
        let count = deals.tasks.count + deals.jobs.count
        if count == 0 {
            MaketEmptyState(clip: "crew", title: "Работ в этой комнате пока нет", text: "Запишите, что сделать: плитку, покраску, розетки. Появятся здесь и в «Мастера» → «Задачи».")
        } else {
            SectionHeader(String(format: "Работы: %lld".tr, count))
            MaketActionGroup {
                ForEach(deals.jobs) { job in PlaceLink(place: .work(job.id)) { row(job) }.buttonStyle(PressScaleStyle(scale: 0.98)) }
                ForEach(deals.tasks) { task in PlaceLink(place: .task(task.id)) { row(task) }.buttonStyle(PressScaleStyle(scale: 0.98)) }
                MaketActionRow(symbol: "plus", title: String(format: "Добавить работу в «%@»".tr, plan.name.tr), chevron: false, action: addWork)
            }
        }
    }

    private func row(_ job: WorkItem) -> some View {
        let status: MaketStatus = job.status == .done ? .done : (job.status == .inProgress ? .progress : .idle)
        let dates = WorksWaiting.span(job.start, job.end)
        return RoomDealRow(title: job.title, note: [dates, job.assignee].filter { !$0.isEmpty }.joined(separator: " · "), status: status)
    }

    private func row(_ task: ProjectTask) -> some View {
        let status: MaketStatus = task.status == .done ? .done : (task.status == .inProgress ? .progress : .idle)
        let due = task.dueDate.map { String(format: "до %@".tr, $0.formatted(.dateTime.day().month(.abbreviated))) } ?? ""
        return RoomDealRow(title: task.title, note: [due, task.assignee].filter { !$0.isEmpty }.joined(separator: " · "), status: status)
    }
}

/// Дело комнаты: состояние, что сделать, когда и кто.
private struct RoomDealRow: View {
    let title: String
    /// Уже переведено.
    let note: String
    let status: MaketStatus

    private var word: String {
        switch status {
        case .done: return "готово"
        case .progress: return "в работе"
        case .problem, .idle, .ai: return "не начато"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().strokeBorder(Theme.stroke, lineWidth: status == .idle ? 2 : 0)
                if status != .idle { MaketStatusDot(status: status, size: 26) }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: [word.tr, note].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(.vertical, 10).frame(minHeight: 62)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: Фото

/// Снимки комнаты и рендеры её вариантов. «Снять» и «Из галереи» — внизу страницы.
struct RoomPhotosTab: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @State private var viewing: ProjectPhoto?
    @State private var shown: RoomRender?

    var body: some View {
        let photos = store.roomPhotos(plan.id)
        let made = RoomRender.all(plan, store)
        if photos.isEmpty && made.isEmpty {
            MaketEmptyState(clip: "photo", title: "Фото пока нет", text: "Снимите комнату до ремонта и стены до закрытия: потом будет видно, где трубы и провода.")
        }
        if !photos.isEmpty {
            if !made.isEmpty { SectionHeader("Снимки", note: "\(photos.count)") }
            MaketPhotoGrid(photos: photos) { viewing = $0 }
                .fullScreenCover(item: $viewing) { MaketPhotoViewer(photoID: $0.id, among: photos.map(\.id)) }
        }
        if !made.isEmpty {
            SectionHeader("Рендеры", note: "\(made.count)")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(made) { render in
                    Button { Haptics.tap(); shown = render } label: { RoomRenderTile(render: render) }.buttonStyle(PressScaleStyle(scale: 0.97))
                }
            }
            .fullScreenCover(item: $shown) { render in
                RoomRenderViewer(plan: plan, render: render) { store.floorPlans.first { $0.id == plan.id }.map { RoomRender.all($0, store) } ?? [] }
            }
        }
    }
}

// MARK: - Новая работа

/// «Добавить работу»: одна строка, частое — касанием. Кто и когда — на странице задачи.
struct RoomWorkSheet: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @FocusState private var writing: Bool

    private static let common = ["Демонтаж", "Стяжка пола", "Штукатурка стен", "Электрика", "Сантехника", "Плитка", "Покраска", "Обои", "Ламинат", "Установка дверей"]
    private var clean: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        MaketFitSheet(guess: 460) {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Добавить работу")
                Text(verbatim: String(format: "Комната: %@".tr, plan.name.tr)).captionStyle()
                TextField("Например: плитка на пол", text: $title, axis: .vertical).lineLimit(1...3)
                    .font(.headline).padding(14).fieldSurface().focused($writing).submitLabel(.done)
                FlowLayout(spacing: 8) {
                    ForEach(Self.common, id: \.self) { word in
                        Button { Haptics.selection(); title = word.tr; writing = false } label: {
                            Text(word.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(clean == word.tr)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityAddTraits(clean == word.tr ? .isSelected : [])
                    }
                }
                PrimaryButton(title: "Добавить", icon: "plus") { save() }
                    .maketDisabled(clean.isEmpty ? "Напишите или выберите, что сделать." : nil, dims: false)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func save() {
        guard !clean.isEmpty else { return }
        store.addProjectTask(title: clean, assignee: "", dueDate: nil, notes: "", roomID: plan.id)
        Haptics.success()
        dismiss()
    }
}

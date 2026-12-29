import SwiftUI

// MARK: - График работ по смете

/// «График работ»: этапы ремонта по смете на календаре — даты, рабочие дни бригады, ожидание высыхания, общий срок
/// и цена «если платить по дням». Бригада, начало и субботы — настройки открытого объекта (для чужой сметы — только
/// на этом экране). «Добавить в календарь» — файл .ics через «Поделиться»: доступ к календарю не нужен.
struct WorkScheduleView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let estimate: StudioEstimate
    /// Название объекта: заголовок экрана и событий в календаре.
    let title: String
    /// Вариант из сравнения («Эконом», «Премиум»); nil — смета как есть.
    var subtitle: String? = nil
    /// Смета открытого объекта: бригада, начало и субботы сохраняются в его настройках.
    var savesSettings = true
    /// Открыт листом: «Готово» в углу.
    var showsClose = false
    /// «Не вошло: электрика» — каких работ в сроке нет (уже переведено).
    var missing: String? = nil

    @State private var crew = 2
    @State private var start = Date()
    @State private var saturdays = false
    @State private var shareFile: SharedFile?
    @State private var exportFailed = false

    /// День мастера: московский ориентир × коэффициент региона (свой коэффициент объекта — если задан).
    private var dayRate: Double { (WorkSchedule.moscowDayRate * store.objectLaborFactor).rounded() }

    private var schedule: WorkSchedule {
        WorkSchedule.make(estimate, crewSize: crew, start: start, workSaturdays: saturdays, dayRate: dayRate)
    }

    var body: some View {
        let plan = schedule
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                WorkScheduleSummaryCard(schedule: plan, works: estimate.works)
                settingsCard
                if plan.stages.isEmpty {
                    emptyState
                } else {
                    WorkScheduleStagesCard(schedule: plan)
                    calendarButton(plan)
                }
                InfoNote(text: "Ориентир 2026: выработка мастеров по нормам и паузы на высыхание штукатурки, стяжки и наливного пола. Праздники и переносы выходных не учтены — сверьте даты с мастером.")
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .pageTitle("График работ")
        .toolbar { if showsClose { Button("Готово") { dismiss() } } }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .onAppear(perform: load)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.weight(.semibold)).tracking(-0.6).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text(subtitle.map { String(format: "Вариант «%@»".tr, $0) } ?? "Этапы ремонта по смете: что за чем и сколько ждать".tr)
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if let missing {
                Text(verbatim: missing).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Бригада, начало и субботы: правка — сразу в график (и в настройки объекта).
    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper(value: Binding(get: { crew }, set: { value in crew = value; update { $0.crewSize = value } }), in: 1...6) {
                Text(String(format: "Бригада: %lld чел.".tr, crew)).monospacedDigit()
            }
            DatePicker("Начало работ", selection: Binding(get: { start }, set: { value in start = value; update { $0.startDate = value } }),
                       displayedComponents: .date)
            Toggle("Работать по субботам", isOn: Binding(get: { saturdays }, set: { value in saturdays = value; update { $0.workSaturdays = value } }))
            if saturdays {
                Text("Шумные работы в субботу во многих регионах ограничены — уточните правила дома и региона.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Text("Электрик и сантехник работают параллельно, остальные этапы — всей командой по очереди.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            GradientIconTile("calendar", palette: .slate, size: 46)
            Text("В смете пока нет работ").font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Подберите отделку или включите черновые работы, электрику и сантехнику — график посчитается сам.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    @ViewBuilder private func calendarButton(_ plan: WorkSchedule) -> some View {
        Button { exportCalendar(plan) } label: {
            SecondaryActionLabel(title: "Добавить в календарь", icon: "calendar.badge.plus")
        }
        .buttonStyle(PremiumPressStyle())
        .accessibilityHint(Text("Файл календаря с этапами — откройте его в «Календаре» или отправьте"))
        if exportFailed {
            Text("Не удалось сохранить файл. Попробуйте ещё раз.").font(.footnote).foregroundStyle(Theme.danger)
        }
    }

    private func load() {
        let settings = store.objectPriceSettings
        guard savesSettings, store.activeProjectID != nil else { return }
        crew = settings.crew
        if let saved = settings.startDate { start = saved }
        saturdays = settings.workSaturdays ?? false
    }

    /// Правка человека — в настройки открытого объекта (начало, бригада, субботы); чужая смета — только на экране.
    private func update(_ change: (inout ObjectPriceSettings) -> Void) {
        guard savesSettings, store.activeProjectID != nil else { return }
        var settings = store.objectPriceSettings
        change(&settings)
        store.objectPriceSettings = settings
    }

    /// Этапы на весь день — файлом .ics: «Календарь» добавит их без доступа приложения к календарю.
    private func exportCalendar(_ plan: WorkSchedule) {
        let name = CSVTable.fileName(String(format: "График работ — %@".tr, title))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".ics")
        do {
            try Data(plan.ics(title: title).utf8).write(to: url, options: .atomic)
            exportFailed = false
            shareFile = SharedFile(url: url)
            Haptics.success()
        } catch {
            exportFailed = true
            Haptics.warning()
        }
    }

    /// «12 мая — 3 июля 2026».
    static func range(_ from: Date, _ to: Date) -> String {
        from.formatted(.dateTime.day().month(.wide)) + " — " + to.formatted(.dateTime.day().month(.wide).year())
    }
}

/// Итог графика: срок, даты, бригада и человеко-дни; цена «если платить по дням» рядом с расценками сметы.
struct WorkScheduleSummaryCard: View {
    let schedule: WorkSchedule
    /// Работы по расценкам сметы, ₽ — для сравнения с оплатой по дням.
    let works: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Срок ремонта по смете".tr).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            Text(String(format: "%lld–%lld нед.".tr, schedule.weeks, schedule.weeksLate)).maketFont(40, .semibold, relativeTo: .largeTitle).tracking(-1)
                .foregroundStyle(.white).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(String(format: "Готово: %@".tr, WorkScheduleView.range(schedule.end, schedule.endLate))).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
            HStack {
                Text(String(format: "Бригада: %lld чел.".tr, schedule.crewSize))
                Spacer(minLength: 8)
                Text(String(format: "Человеко-дней: %@".tr, CalculationEngine.format((schedule.crewDays * 10).rounded() / 10)))
            }
            .font(.footnote).monospacedDigit().foregroundStyle(.white.opacity(0.85))
            Rectangle().fill(Color.white.opacity(0.22)).frame(height: 1).padding(.vertical, 2)
            Text(String(format: "Если платить по дням: %@".tr, CalculationEngine.money(schedule.dayRateCost)))
                .font(.headline).monospacedDigit().foregroundStyle(.white)
            Text(String(format: "День мастера ≈ %@ — ориентир 2026 для вашего региона".tr, CalculationEngine.money(schedule.dayRate)))
                .font(.footnote).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            if works > 0 {
                Text(String(format: "По расценкам сметы работы — %@".tr, CalculationEngine.money(works)))
                    .font(.footnote).monospacedDigit().foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
        .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
        .accessibilityElement(children: .combine)
    }
}

/// Этапы графика: значок, даты, рабочие дни, ожидание высыхания и полоса на общей шкале.
struct WorkScheduleStagesCard: View {
    let schedule: WorkSchedule

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Этапы")
            VStack(spacing: 0) {
                ForEach(Array(schedule.stages.enumerated()), id: \.element.id) { index, stage in
                    WorkScheduleStageRow(stage: stage, schedule: schedule)
                    if index < schedule.stages.count - 1 { Divider().padding(.leading, 62) }
                }
            }
            .softCard(radius: 22)
        }
    }
}

struct WorkScheduleStageRow: View {
    let stage: WorkSchedule.Stage
    let schedule: WorkSchedule

    private var dates: String {
        let day = Calendar.current.isDate(stage.start, inSameDayAs: stage.end)
        let from = stage.start.formatted(.dateTime.day().month(.abbreviated))
        return day ? from : from + " — " + stage.end.formatted(.dateTime.day().month(.abbreviated))
    }

    var body: some View {
        let style = StudioPalette.group(stage.stage.group)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                GradientIconTile(style.0, palette: style.1, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(stage.stage.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(dates + " · " + String(format: "%lld раб. дн.".tr, stage.days)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
                    if stage.waitDays > 0 {
                        Label(String(format: "Ожидание высыхания: %lld дн.".tr, stage.waitDays), systemImage: "hourglass")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            WorkScheduleBar(stage: stage, schedule: schedule, palette: style.1).padding(.leading, 48)
        }
        .padding(.vertical, 11).padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
    }
}

/// Полоса этапа на шкале всего ремонта: работа — цветом этапа, ожидание высыхания — светлее.
struct WorkScheduleBar: View {
    let stage: WorkSchedule.Stage
    let schedule: WorkSchedule
    let palette: IconPalette

    var body: some View {
        GeometryReader { proxy in
            let total = Double(max(1, days(schedule.start, schedule.end) + 1))
            let from = min(1, Double(days(schedule.start, stage.start)) / total)
            let work = Double(days(stage.start, stage.end) + 1) / total
            let wait = Double(stage.waitDays) / total
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                MaketPlate().fill(Theme.panelRaised)
                if stage.waitDays > 0 {
                    MaketPlate().fill(palette.light.opacity(0.45))
                        .frame(width: max(6, width * min(1 - from, work + wait)))
                        .offset(x: width * from)
                }
                MaketPlate().fill(palette.gradient)
                    .frame(width: max(6, width * min(1 - from, work)))
                    .offset(x: width * from)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    /// Календарных дней между датами (не меньше 0).
    private func days(_ a: Date, _ b: Date) -> Int { max(0, Int((b.timeIntervalSince(a) / 86_400).rounded())) }
}

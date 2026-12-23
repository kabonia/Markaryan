import SwiftUI
import PhotosUI
import MapKit

extension View {
    /// Fades and lifts the dashboard blocks in one after another on the first appearance.
    func reveal(_ shown: Bool, delay: Double) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .animation(.spring(response: 0.55, dampingFraction: 0.86).delay(delay), value: shown)
    }
}

struct PriceAlertBanner: View {
    let text: String
    let onClose: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").font(.title3).foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 5) { Text("Цены обновились").font(.headline); Text(text.tr).font(.footnote).foregroundStyle(Theme.muted) }
            Spacer()
            Button(action: onClose) { Image(systemName: "xmark").foregroundStyle(Theme.muted).padding(4).tapArea(10) }.accessibilityLabel("Скрыть")
        }
        .padding(16).background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct ObjectPassportView: View {
    @EnvironmentObject private var store: AppStore
    private var stages: [String] { store.objectKind.stages(keeping: store.passport.stage) }
    /// Объект в совместном доступе: паспорт, чек‑листы и дневник уходят участникам через сервер.
    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }
    var body: some View {
        MaketForm {
            Section("Объект") {
                TextField("Название объекта", text: $store.passport.name)
                TextField("Площадь, м²", text: $store.passport.area).keyboardType(.decimalPad)
                Picker("Текущий этап", selection: $store.passport.stage) { ForEach(stages, id: \.self) { Text($0.tr).tag($0) } }
            }
            PassportAddressSection()
            ObjectKindPassportSection()
            Section("Заметка") { TextEditor(text: $store.passport.notes).frame(minHeight: 110) }
            Section("Рабочие инструменты") {
                NavigationLink { ChecklistView() } label: { Label("Чек‑листы контроля", systemImage: "checklist") }
                NavigationLink { ProjectBudgetTrackerView() } label: { Label("Бюджет по этапам", systemImage: "rublesign.circle") }
                NavigationLink { ConstructionDiaryView() } label: { Label("Журнал решений", systemImage: "book.closed") }
            }
            Section {
                Text((shared ? "Совместный доступ включён: паспорт, чек‑листы и дневник видят участники объекта через сервер приложения. Фото остаются на этом iPhone."
                             : "Паспорт, чек-листы и дневник хранятся только на этом iPhone.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }.navigationTitle("Паспорт объекта").helperScreen("Паспорт объекта")
    }
}

/// Подсказки адреса от Apple Карт (на iPhone, без ключей): до 5 вариантов, ближе к городу пользователя.
@MainActor final class AddressCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    private var completer: MKLocalSearchCompleter?

    func update(_ query: String, near center: CLLocationCoordinate2D?) {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 3 else { clear(); return }
        let completer = self.completer ?? makeCompleter()
        if let center { completer.region = MKCoordinateRegion(center: center, latitudinalMeters: 80_000, longitudinalMeters: 80_000) }
        completer.queryFragment = clean
    }

    func clear() {
        completer?.cancel()
        results = []
    }

    private func makeCompleter() -> MKLocalSearchCompleter {
        let completer = MKLocalSearchCompleter()
        completer.resultTypes = .address
        completer.delegate = self
        self.completer = completer
        return completer
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let found = Array(completer.results.prefix(5))
        Task { @MainActor in self.results = found }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.results = [] }
    }
}

/// Адрес объекта: подсказки при вводе, точка на карте (для погоды и маршрута), «Маршрут» и «Отправить адрес».
private struct PassportAddressSection: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    @StateObject private var completer = AddressCompleter()
    @FocusState private var focused: Bool
    @State private var resolving = false
    @State private var notFound = false
    /// Адрес, к которому найдена точка: пока текст тот же, координаты верны.
    @State private var located: String?

    private var address: String { store.passport.address.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var coordinate: CLLocationCoordinate2D? {
        guard let lat = store.passport.latitude, let lon = store.passport.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
    private var regionCenter: CLLocationCoordinate2D? {
        guard let lat = store.userRegion?.latitude, let lon = store.userRegion?.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var body: some View {
        Section {
            TextField("Начните вводить адрес", text: $store.passport.address)
                .focused($focused)
                .textContentType(.fullStreetAddress)
                .submitLabel(.done)
                .onChange(of: store.passport.address) { _, text in edited(text) }
                // Ушли из поля, не выбрав подсказку, — ищем точку по набранному тексту.
                .onChange(of: focused) { _, now in
                    if !now, located != store.passport.address { Task { await locateTyped() } }
                }
            if focused {
                ForEach(completer.results, id: \.self) { result in
                    Button { pick(result) } label: { suggestion(result) }
                }
            }
            if resolving { ProgressView().frame(maxWidth: .infinity) }
            if notFound {
                Label("Адрес не найден — проверьте написание", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            if !address.isEmpty {
                routeMenu
                ShareLink(item: shareText) { Label("Отправить адрес", systemImage: "square.and.arrow.up") }
            }
        } header: {
            Text("Адрес объекта")
        }
    }

    private func suggestion(_ result: MKLocalSearchCompletion) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "mappin.circle.fill").foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.subheadline).foregroundStyle(Theme.ink)
                if !result.subtitle.isEmpty { Text(result.subtitle).font(.footnote).foregroundStyle(Theme.muted) }
            }
        }
    }

    private var routeMenu: some View {
        Menu {
            Button { open(appleRoute) } label: { Label("Apple Карты", systemImage: "map") }
            Button { open(yandexRoute) } label: { Label("Яндекс Карты", systemImage: "map") }
            Button { open(twoGisRoute) } label: { Label("2ГИС", systemImage: "map") }
        } label: {
            Label("Маршрут", systemImage: "arrow.triangle.turn.up.right.diamond")
        }
    }

    // MARK: Ссылки: по точке, если она есть, иначе — поиск по тексту адреса.

    private static func number(_ value: Double) -> String { String(format: "%.6f", value) }

    private static func query(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func pathPart(_ text: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private var appleRoute: URL? {
        if let c = coordinate { return URL(string: "https://maps.apple.com/?daddr=\(Self.number(c.latitude)),\(Self.number(c.longitude))&dirflg=d") }
        return URL(string: "https://maps.apple.com/?daddr=\(Self.query(address))&dirflg=d")
    }

    private var yandexRoute: URL? {
        if let c = coordinate { return URL(string: "https://yandex.ru/maps/?rtext=~\(Self.number(c.latitude)),\(Self.number(c.longitude))&rtt=auto") }
        return URL(string: "https://yandex.ru/maps/?text=\(Self.query(address))")
    }

    private var twoGisRoute: URL? {
        if let c = coordinate { return URL(string: "https://2gis.ru/routeSearch/rsType/car/to/\(Self.number(c.longitude)),\(Self.number(c.latitude))") }
        return URL(string: "https://2gis.ru/search/\(Self.pathPart(address))")
    }

    private var shareText: String {
        let link: String
        if let c = coordinate {
            link = "https://maps.apple.com/?ll=\(Self.number(c.latitude)),\(Self.number(c.longitude))&q=\(Self.query(store.projectDisplayName))"
        } else {
            link = "https://maps.apple.com/?q=\(Self.query(address))"
        }
        return String(format: "Адрес объекта: %@".tr, address) + "\n" + link
    }

    private func open(_ url: URL?) {
        guard let url else { return }
        Haptics.tap()
        openURL(url)
    }

    // MARK: Поиск точки

    /// Правка рукой: подсказки по новому тексту, старая точка больше не соответствует адресу.
    private func edited(_ text: String) {
        guard focused else { return }
        notFound = false
        if text != located, store.passport.latitude != nil {
            store.passport.latitude = nil
            store.passport.longitude = nil
        }
        completer.update(text, near: regionCenter)
    }

    private func pick(_ result: MKLocalSearchCompletion) {
        let full = result.subtitle.isEmpty ? result.title : result.title + ", " + result.subtitle
        located = full
        store.passport.address = full
        focused = false
        completer.clear()
        Haptics.selection()
        Task { await locate(MKLocalSearch.Request(completion: result), text: full) }
    }

    /// Ищем точку по набранному адресу (без выбранной подсказки).
    private func locateTyped() async {
        completer.clear()
        let text = address
        guard !text.isEmpty, coordinate == nil, !resolving else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = .address
        if let center = regionCenter { request.region = MKCoordinateRegion(center: center, latitudinalMeters: 200_000, longitudinalMeters: 200_000) }
        await locate(request, text: store.passport.address)
    }

    private func locate(_ request: MKLocalSearch.Request, text: String) async {
        resolving = true
        defer { resolving = false }
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            notFound = store.passport.address == text
            return
        }
        // Пока искали, адрес могли поменять — точку не ставим.
        guard store.passport.address == text else { return }
        let point = item.placemark.coordinate
        located = text
        notFound = false
        store.passport.latitude = point.latitude
        store.passport.longitude = point.longitude
    }
}

/// Чек‑листы контроля: пункты по типу объекта (дом — участок и фундамент, квартира — УК, соседи и согласования).
struct ChecklistView: View {
    @EnvironmentObject private var store: AppStore
    private var groups: [ControlChecklistGroup] { store.objectKind.checklist }
    private var allIDs: [String] { groups.flatMap { $0.items.map(\.key) } }
    var done: Int { allIDs.filter { store.checklistDone.contains($0) }.count }
    /// Часы шумных работ по закону Москвы № 42 показываем только для Москвы.
    private var inMoscow: Bool {
        let text = (store.userRegion?.city ?? "") + " " + store.passport.address
        return text.contains("Москва") || text.localizedCaseInsensitiveContains("Moscow")
    }
    var body: some View {
        MaketList {
            Section { VStack(alignment: .leading, spacing: 8) { Text("\(done) из \(allIDs.count) пунктов").font(.title3.bold()); ProgressView(value: Double(done), total: Double(max(1, allIDs.count))) }.padding(.vertical, 4) }
            ForEach(groups, id: \.title) { group in
                Section(group.title.tr) {
                    ForEach(group.items, id: \.key) { item in row(item) }
                }
            }
            Section { Text("Это личный список контроля. Он не заменяет проект, технадзор и условия договора.").font(.footnote).foregroundStyle(Theme.muted) }
        }.navigationTitle("Чек‑листы контроля").helperScreen("Чек-листы")
    }

    private func row(_ item: ControlChecklistItem) -> some View {
        let checked = store.checklistDone.contains(item.key)
        return Button { Haptics.tap(); store.toggleChecklist(item.key) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(checked ? Theme.orange : Theme.muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title.tr).foregroundStyle(checked ? Theme.muted : Theme.ink).strikethrough(checked, color: Theme.muted)
                    if item.isNoiseRule {
                        Text("Проверьте правила вашего региона").font(.footnote).foregroundStyle(Theme.muted)
                        if inMoscow {
                            Text("В Москве шумный ремонт — 9:00–19:00 с перерывом 13:00–15:00, в воскресенье и праздники — нельзя (закон № 42).")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

struct ConstructionDiaryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var entry = ""
    var body: some View {
        MaketList {
            Section("Новая запись") {
                TextEditor(text: $entry).frame(minHeight: 100)
                Button("Сохранить запись") { store.addDiary(entry); entry = ""; Haptics.success() }.disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section("История") {
                if store.diary.isEmpty { Text("Добавьте первую запись: встреча, решение или выполненный этап.").foregroundStyle(Theme.muted) }
                else {
                    ForEach(store.diary) { item in
                        VStack(alignment: .leading, spacing: 6) { Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Theme.orange); Text(item.text).textSelection(.enabled) }
                            .swipeActions { Button(role: .destructive) { delete(item.id) } label: { Label("Удалить", systemImage: "trash") } }
                    }
                }
            }
        }.navigationTitle("Журнал решений").helperScreen("Журнал решений")
        .toolbar { if !store.diary.isEmpty { ShareLink(item: diaryText) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Поделиться") } }
    }
    private var diaryText: String {
        (["Журнал решений · \(store.projectDisplayName)", ""] + store.diary.map { "\($0.date.formatted(date: .numeric, time: .shortened)) — \($0.text)" } + ["", Brand.shareFooter]).joined(separator: "\n")
    }

    /// Удалить запись и 5 секунд дать «Отменить» — она вернётся на своё место.
    private func delete(_ id: UUID) {
        guard let index = store.diary.firstIndex(where: { $0.id == id }) else { return }
        let object = store.activeProjectID
        let removed = store.diary[index]
        withAnimation(.snappy) { _ = store.diary.remove(at: index) }
        UndoCenter.shared.deleted("Запись удалена".tr) {
            guard store.activeProjectID == object, !store.diary.contains(where: { $0.id == removed.id }) else { return }
            withAnimation(.snappy) { store.diary.insert(removed, at: min(index, store.diary.count)) }
        }
    }
}
struct AboutAppView: View {
    var body: some View {
        MaketList {
            Section { Text(Brand.name).font(.title2.bold()); Text(Brand.tagline) }
            Section("Ваши данные") {
                Text("Расчёты, сметы, объекты, планировки, фото и журнал хранятся на вашем iPhone. Удаление приложения удаляет их.")
                Text("Если включить «Совместный доступ» для объекта, его паспорт, задачи, бюджет, чек‑листы и журнал (без фото) передаются участникам через сервер приложения.")
                Text("Контакты мастеров и магазинов хранятся только на этом iPhone. Удалить их все можно в «Профиль → Мои мастера и магазины».")
                Text("Город нужен, чтобы подставлять рыночные цены вашего региона. Определяется по геопозиции только с вашего разрешения или выбирается вручную; точные координаты не сохраняются.")
                Text("Камера используется для AR‑замеров, скана помещения и съёмки. Фото уходит на сервер ИИ только после нажатия кнопки — для одного ответа или одной картинки.")
                Text("Вопросы ИИ‑помощнику и прикреплённые фото передаются через сервер приложения поставщику модели только для ответа.")
                Text("Анонимные технические события (открытие экранов, ошибки) помогают нам исправлять проблемы и не содержат личных данных.")
            }.font(.footnote)
            Section { Text("Версия \(Brand.appVersion)").foregroundStyle(Theme.muted) }
        }.navigationTitle("О приложении").helperScreen("О приложении")
    }
}

struct ProjectHubView: View {
    @EnvironmentObject private var store: AppStore
    private var complete: Int { store.milestones.filter(\.completed).count }
    private var projectReport: String {
        var lines = ["ОТЧЁТ ПО ОБЪЕКТУ · \(store.projectDisplayName.uppercased())"]
        if !store.passport.address.isEmpty { lines.append("Адрес: \(store.passport.address)") }
        if !store.passport.area.isEmpty { lines.append("Площадь: \(store.passport.area) м²") }
        lines += ["Этап: \(store.passport.stage) · готовность \(Int(store.projectProgress * 100))%", "", "ДОРОЖНАЯ КАРТА"]
        lines += store.milestones.map { "\($0.completed ? "✓" : "○") \($0.title)" }
        let budget = store.budgetItems.filter { $0.included && ($0.planned > 0 || $0.actual > 0) }
        if !budget.isEmpty {
            lines += ["", "БЮДЖЕТ (план / факт)"] + budget.map { "\($0.title): \(CalculationEngine.money($0.planned)) / \(CalculationEngine.money($0.actual))" }
            lines.append("Итого: \(CalculationEngine.money(store.budgetPlanned)) / \(CalculationEngine.money(store.budgetActual))")
        }
        if let last = store.diary.first { lines += ["", "Последнее решение (\(last.date.formatted(date: .numeric, time: .omitted))): \(last.text)"] }
        lines += ["", Brand.shareFooter]
        return lines.joined(separator: "\n")
    }
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) {
            SectionTitle(eyebrow: "Личный кабинет объекта", title: store.projectDisplayName)
            SmetaSiriTipCard()
            Text(store.passport.address.isEmpty ? "Добавьте район или адрес — он попадёт в PDF‑сметы и чертежи." : store.passport.address).font(.subheadline).foregroundStyle(Theme.muted)
            VStack(alignment: .leading, spacing: 14) {
                HStack { VStack(alignment: .leading, spacing: 4) { Text("Готовность проекта").font(.footnote).foregroundStyle(Theme.muted); Text("\(complete) из \(store.milestones.count) этапов").font(.title3.bold()) }; Spacer(); Text("\(Int(store.projectProgress * 100))%").font(.title.bold()).monospacedDigit().foregroundStyle(Theme.orange).contentTransition(.numericText()) }
                ProgressView(value: store.projectProgress)
                Text(store.nextMilestone.map { "Следующий шаг: \($0.title)" } ?? "Все этапы закрыты — поздравляем!").font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
            }.padding(20).panelCard(22)
            if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }
            HStack(spacing: 12) {
                ProjectMetric(value: CalculationEngine.money(store.budgetPlanned), title: "План")
                ProjectMetric(value: CalculationEngine.money(store.budgetActual), title: "Потрачено", alert: store.budgetActual > store.budgetPlanned && store.budgetPlanned > 0)
            }
            NavigationLink { ProjectPlanView() } label: { ProjectHubRow(icon: "checklist.checked", title: "План стройки", subtitle: "Этапы, контрольные точки и готовность") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ProjectTasksView() } label: {
                ProjectHubRow(icon: "checklist", title: "Задачи команды", subtitle: store.projectTasks.isEmpty ? "Поставьте задачу и укажите ответственного" : "Открыто: \(store.projectTasks.filter { $0.status != .done }.count) · готово: \(store.projectTasks.filter { $0.status == .done }.count)")
            }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ProjectBudgetTrackerView() } label: { ProjectHubRow(icon: "chart.line.uptrend.xyaxis", title: "Бюджет объекта", subtitle: "План, факт и остаток по каждому этапу") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ProjectPhotoDiaryView() } label: { ProjectHubRow(icon: "photo.stack", title: "Фото‑дневник", subtitle: store.projectPhotos.isEmpty ? "Фиксируйте этапы и скрытые работы" : "Фото на объекте: \(store.projectPhotos.count)") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ObjectPassportView() } label: { ProjectHubRow(icon: "house.and.flag", title: "Данные объекта", subtitle: "Название, район, площадь и текущий этап") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ConstructionDiaryView() } label: { ProjectHubRow(icon: "text.book.closed", title: "Журнал решений", subtitle: store.diary.isEmpty ? "Договорённости, даты, комментарии" : "Записей: \(store.diary.count)") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ChecklistView() } label: { ProjectHubRow(icon: "checkmark.shield", title: "Чек‑листы контроля", subtitle: "Перед стартом, во время работ и при приёмке") }.buttonStyle(PremiumCardPressStyle())
            ShareLink(item: projectReport, subject: Text("Отчёт по объекту")) { SecondaryActionLabel(title: "Поделиться отчётом по объекту", icon: "square.and.arrow.up") }
            InfoNote(text: "Проект, бюджет и фото хранятся на этом iPhone. Они отправляются исполнителям только после вашего действия.")
        }.padding(20) }.background { MeshBackground() }.navigationTitle("Мой проект").helperScreen("Мой проект").navigationBarTitleDisplayMode(.inline)
    }
}

struct ProjectMetric: View {
    let value: String
    let title: String
    var alert = false
    var body: some View { VStack(alignment: .leading, spacing: 6) { Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted); Text(value).font(.headline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(alert ? Theme.danger : Theme.ink) }.frame(maxWidth: .infinity, alignment: .leading).padding(16).panelCard(18) }
}
struct ProjectHubRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var body: some View { HStack(spacing: 14) { Image(systemName: icon).font(.title3).foregroundStyle(Theme.orange).frame(width: 32); VStack(alignment: .leading, spacing: 4) { Text(title.tr).font(.headline).foregroundStyle(Theme.ink); Text(subtitle.tr).font(.footnote).foregroundStyle(Theme.muted) }; Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted) }.padding(18).panelCard(18) }
}

struct ProjectPlanView: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        MaketList {
            Section { Text("Отмечайте закрытые этапы. Карточка «Мой проект» покажет общий прогресс и поможет не потерять следующий шаг.").font(.footnote).foregroundStyle(Theme.muted) }
            Section("Дорожная карта") { ForEach(rows: $store.milestones) { $milestone in
                Button { Haptics.tap(); withAnimation(.snappy) { milestone.completed.toggle() } } label: { HStack(spacing: 14) { Image(systemName: milestone.completed ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(milestone.completed ? Theme.orange : Theme.muted); VStack(alignment: .leading, spacing: 4) { Text(milestone.title.tr).foregroundStyle(Theme.ink); Text(milestone.subtitle.tr).font(.footnote).foregroundStyle(Theme.muted) }; Spacer() }.contentShape(Rectangle()) }.buttonStyle(.plain)
            } }
        }.navigationTitle("План стройки").helperScreen("План стройки")
    }
}

struct ProjectBudgetTrackerView: View {
    @EnvironmentObject private var store: AppStore
    @State private var newTitle = ""
    private var remaining: Double { store.budgetPlanned - store.budgetActual }
    var body: some View {
        MaketList {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("План"); Spacer(); Text(CalculationEngine.money(store.budgetPlanned)).monospacedDigit() }
                    HStack { Text("Потрачено"); Spacer(); Text(CalculationEngine.money(store.budgetActual)).monospacedDigit().foregroundStyle(Theme.orange) }
                    if store.budgetPlanned > 0 { MaketRuler(progress: store.budgetActual / store.budgetPlanned, over: remaining < 0, height: 14) }
                    HStack {
                        Text(remaining < 0 ? "Перерасход" : "Остаток").fontWeight(.semibold)
                        Spacer()
                        Text(CalculationEngine.money(abs(remaining))).fontWeight(.bold).monospacedDigit().foregroundStyle(remaining < 0 ? Theme.danger : Theme.ink)
                    }
                }.font(.subheadline)
            }
            Section("Этапы") {
                ForEach(store.budgetItems) { item in budgetRow(item) }
                    .onDelete { offsets in delete(offsets.compactMap { store.budgetItems.indices.contains($0) ? store.budgetItems[$0].id : nil }) }
                HStack {
                    TextField("Новая статья, например «Забор»", text: $newTitle)
                    Button { addItem() } label: { Image(systemName: "plus.circle.fill").accessibilityLabel("Добавить").font(.title3).tapArea(10) }.disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                Text("Совет: в смете нажмите «В бюджет объекта» — плановые суммы заполнятся автоматически.").font(.footnote).foregroundStyle(Theme.muted)
                Text((shared ? "Совместный доступ включён: бюджет, включая фактические суммы, видят участники объекта."
                             : "Суммы бюджета хранятся на этом iPhone.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }.navigationTitle("Бюджет").helperScreen("Бюджет")
        .scrollDismissesKeyboard(.interactively)
    }

    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }
    /// Встроенные статьи переводим, названия пользователя показываем как есть.
    private static let builtInTitles = Set(ProjectKind.allCases.flatMap(\.budgetTitles))
    private func displayTitle(_ item: ProjectBudgetItem) -> String {
        Self.builtInTitles.contains(item.title) ? item.title.tr : item.title
    }

    /// Строка статьи читает и пишет данные по id: после удаления или синхронизации старый индекс не уронит приложение.
    private func budgetRow(_ item: ProjectBudgetItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: binding(item.id, \.included, fallback: false)) { Text(displayTitle(item)) }
            if item.included {
                HStack {
                    budgetField(String(format: "План, %@".tr, CalculationEngine.currencySymbol), id: item.id, keyPath: \.planned)
                    budgetField(String(format: "Факт, %@".tr, CalculationEngine.currencySymbol), id: item.id, keyPath: \.actual)
                }
                if item.actual > item.planned && item.planned > 0 {
                    Text("Перерасход \(CalculationEngine.money(item.actual - item.planned))").font(.footnote).foregroundStyle(Theme.danger)
                }
            }
        }
    }

    private func binding<Value>(_ id: String, _ keyPath: WritableKeyPath<ProjectBudgetItem, Value>, fallback: Value) -> Binding<Value> {
        Binding(
            get: { store.budgetItems.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback },
            set: { value in
                guard let index = store.budgetItems.firstIndex(where: { $0.id == id }) else { return }
                store.budgetItems[index][keyPath: keyPath] = value
            })
    }

    private func addItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        store.budgetItems.append(ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: title))
        newTitle = ""
        Haptics.success()
    }

    /// Удалить статьи вместе с их тратами; «Отменить» вернёт всё на свои места.
    private func delete(_ ids: [String]) {
        store.changeMoney(undo: "Статья удалена") { book in for id in ids { book.removeItem(id) } }
    }

    /// Целые рубли: разделители групп («12,500», «12.500» в английском и испанском) — не дробная часть; не больше 12 цифр.
    /// Whole rubles only: avoids the broken decimal-comma editing of the previous version.
    private func budgetField(_ title: String, id: String, keyPath: WritableKeyPath<ProjectBudgetItem, Double>) -> some View {
        TextField(title, text: Binding(
            get: {
                guard let value = store.budgetItems.first(where: { $0.id == id })?[keyPath: keyPath] else { return "" }
                return value == 0 ? "" : CalculationEngine.format(value.rounded())
            },
            set: { text in
                guard let index = store.budgetItems.firstIndex(where: { $0.id == id }) else { return }
                store.budgetItems[index][keyPath: keyPath] = Double(String(text.filter { $0.isASCII && $0.isNumber }.prefix(12))) ?? 0
            }))
            .keyboardType(.numberPad)
            .padding(10).background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ProjectPhotoDiaryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var item: PhotosPickerItem?
    @State private var caption = ""
    @State private var error: String?
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var pendingDelete: ProjectPhoto?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionTitle(eyebrow: "Объект в динамике", title: "Фото‑дневник")
                Text("Добавляйте фото выполненных этапов, скрытых работ и согласованных решений. Они останутся на вашем iPhone.").font(.subheadline).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Подпись к фото, например: армирование плиты", text: $caption).padding(14).panelCard(14)
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $item, matching: .images) { Label("Из галереи", systemImage: "photo.badge.plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(15).foregroundStyle(Theme.onAccent).background(Theme.fill, in: RoundedRectangle(cornerRadius: 15, style: .continuous)) }.buttonStyle(.plain)
                        Button { showCamera = true } label: { Label("Снять", systemImage: "camera.fill").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(15).foregroundStyle(Theme.ink).panelCard(15, fill: Theme.panelRaised) }
                            .buttonStyle(.plain)
                            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    }
                }
                if let error { Label(error.tr, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Theme.danger) }
                if store.projectPhotos.isEmpty { MaketEmptyState(clip: "photo", title: "Пока нет фото", text: "Сохраните первый этап, чтобы вести историю объекта.") }
                else {
                    LazyVStack(spacing: 16) {
                        ForEach(store.projectPhotos) { photo in
                            VStack(alignment: .leading, spacing: 10) {
                                LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 1000)
                                    .frame(height: 220).frame(maxWidth: .infinity).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) { Text(photo.caption.isEmpty ? "Этап строительства" : photo.caption).font(.headline); Text(photo.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Theme.muted) }
                                    Spacer()
                                    if let url = store.projectPhotoURL(photo) { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.padding(.trailing, 6) }
                                    Button(role: .destructive) { pendingDelete = photo } label: { Image(systemName: "trash").tapArea(12) }.accessibilityLabel("Удалить фото")
                                }
                            }.padding(12).panelCard(20)
                        }
                    }
                }
            }.padding(20)
            .readableWidth()
        }.background { MeshBackground() }.navigationTitle("Фото‑дневник").helperScreen("Фото‑дневник").navigationBarTitleDisplayMode(.inline)
            .onChange(of: item) { _, selected in Task { await importPhoto(selected) } }
            .sheet(isPresented: $showCamera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
            .onChange(of: cameraImage) { _, image in
                guard let image else { return }
                save(image); cameraImage = nil
            }
            .confirmationDialog("Удалить фото из дневника?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let photo = pendingDelete, let index = store.projectPhotos.firstIndex(where: { $0.id == photo.id }) { store.deleteProjectPhotos(at: IndexSet(integer: index)) }
                    pendingDelete = nil
                }
            }
    }
    private func save(_ image: UIImage) {
        do { try store.addProjectPhoto(image, caption: caption); caption = ""; error = nil; Haptics.success() }
        catch { self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Добавить фото") }
    }
    private func importPhoto(_ selected: PhotosPickerItem?) async {
        guard let selected else { return }
        do {
            guard let data = try await selected.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw ProjectPhotoError.encoding }
            save(image); item = nil
        } catch { self.error = error.localizedDescription; HelperCenter.shared.noted(error, action: "Добавить фото") }
    }
}

// MARK: - Витрина‑карусель на главной: функции листаются сами (раз в 7 с; свайп перезапускает отсчёт) и пальцем.
// Играет только видимый слайд — остальные стоят (батарея и плавность). С «Уменьшением движения» и VoiceOver сама не листает.

/// Что открыть по «Живому рендеру 360°» с главной: последняя квартира с дизайном, иначе комната с дизайном, иначе пример.
struct HomeLiveWalk: Identifiable {
    let id = UUID()
    var apartment: Apartment
    var plan: FloorPlan?
    /// Открываем не своё, а образец: своих комнат с дизайном ещё нет.
    var isDemo = false

    /// Своих комнат с дизайном нет — «Живой рендер 360°» и «3D‑студия» покажут пример (без сборки самого примера).
    @MainActor static func usesDemo(_ store: AppStore) -> Bool {
        if store.apartments.contains(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) { return false }
        if store.floorPlans.contains(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) { return false }
        return true
    }

    @MainActor static func latest(_ store: AppStore) -> HomeLiveWalk {
        if let apartment = store.apartments.first(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) {
            return HomeLiveWalk(apartment: apartment, plan: nil)
        }
        if let plan = store.floorPlans.first(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) {
            return HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
        // Пример — весь «Дом в соснах»: прогулка идёт по обоим этажам, через проём лестницы.
        return HomeLiveWalk(apartment: DemoContent.villa(), plan: nil, isDemo: true)
    }
}

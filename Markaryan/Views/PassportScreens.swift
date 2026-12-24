import SwiftUI
import UIKit
import MapKit

// MARK: - «Паспорт объекта», «Дневник» и «Что проверять по ходу ремонта»
//
// Паспорт — всё, что об объекте надо знать один раз: название, адрес с точкой на карте, что это и на каком этаже. Ниже —
// то, что с ним живёт: дневник, участок у дома, погода, гарантия и копия.

struct ObjectPassportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @FocusState private var typing: Bool

    private var stages: [String] { store.objectKind.stages(keeping: store.passport.stage) }
    /// Объект в совместном доступе: паспорт, проверки и дневник уходят участникам через сервер.
    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }
    /// Площадь по обмеру: предлагаем вписать, пока поле пустое.
    private var measured: String? {
        let area = store.floorPlans.reduce(0) { $0 + $1.area }
        guard area >= 1, store.passport.area.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return CalculationEngine.format((area * 10).rounded() / 10)
    }

    var body: some View {
        MaketForm {
            if let object = store.activeWorkspace {
                Section { ObjectCard(object: object, full: false) }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                TextField("Название объекта", text: $store.passport.name).font(.headline).focused($typing)
                LabeledContent("Площадь, м²") {
                    TextField("впишите", text: $store.passport.area).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($typing)
                        .accessibilityLabel(Text("Площадь, м²"))
                }
                if let measured {
                    Button { Haptics.selection(); store.passport.area = measured } label: {
                        Label(String(format: "Вписать по обмеру: %@ м²".tr, measured), systemImage: "ruler")
                    }
                }
                Picker("Что сейчас делают", selection: $store.passport.stage) { ForEach(stages, id: \.self) { Text($0.tr).tag($0) } }
            } header: {
                MaketFormHeader("Объект")
            }
            PassportAddressSection()
            ObjectKindPassportSection()
            Section { rows }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowSeparator(.hidden)
            Section { SiteWeatherCard() }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section {
                TextEditor(text: $store.passport.notes).frame(minHeight: 110).focused($typing)
                    .accessibilityLabel(Text("Заметка"))
            } header: {
                MaketFormHeader("Заметка")
            }
            if store.inObject {
                Section { ObjectBackupCard() }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                Text((shared ? "Объект открыт другим: паспорт, списки проверок и дневник видят его участники через сервер приложения. Фото остаются на этом iPhone."
                             : "Паспорт, списки проверок и дневник хранятся только на этом iPhone.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .navigationTitle("Паспорт объекта")
        .pageTitleMode()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { typing = false }
            }
        }
        .helperScreen("Паспорт объекта")
    }

    @ViewBuilder private var rows: some View {
        let path = MaketPath.active(store)
        PlaceRow(.repairPath, "point.topleft.down.to.point.bottomright.curvepath", "Путь ремонта", path.stepLine, clip: "hammer")
        PlaceRow(.diary, "book.closed", "Дневник", diaryLine, clip: "docs")
        if store.objectKind == .house {
            PlaceRow(.parcel, "map", "Участок", "границы и можно ли строить", clip: "facadesite")
        }
        PlaceRow(.checklists, "checklist", "Что проверять по ходу ремонта", "списки по этапам", clip: "shield")
        PlaceRow(.sendFile("report"), "square.and.arrow.up", "Отправить отчёт по объекту", "что готово и что дальше — текстом", clip: "send", last: warranty == nil)
        if let warranty {
            MaketActionRowLabel(symbol: "checkmark.seal", title: warranty, detail: "срок назвал мастер, счёт — с приёмки", chevron: false, clip: "shield")
                .accessibilityElement(children: .combine)
        }
    }

    private var diaryLine: String {
        store.diary.isEmpty ? "о чём договорились, с датой" : String(format: "Записей: %lld".tr, store.diary.count)
    }

    private var warranty: String? {
        store.warrantyUntil.map { String(format: "Гарантия до %@".tr, $0.formatted(.dateTime.day().month(.abbreviated).year())) }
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
            MaketFormHeader("Адрес")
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
            // Нет сети — адрес ни при чём.
            notFound = store.passport.address == text && AppNetwork.shared.online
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

// MARK: - Что проверять по ходу ремонта

/// Списки по этапам: пункты зависят от того, что это — дом (участок и фундамент) или квартира (управляющая компания,
/// соседи и согласования). Отметки остаются в объекте.
struct ChecklistView: View {
    @EnvironmentObject private var store: AppStore

    private var groups: [ControlChecklistGroup] { store.objectKind.checklist }
    private var keys: [String] { groups.flatMap { $0.items.map(\.key) } }
    private var done: Int { keys.filter { store.checklistDone.contains($0) }.count }
    /// Часы шумных работ по закону Москвы № 42 — только для Москвы.
    private var inMoscow: Bool {
        let text = (store.userRegion?.city ?? "") + " " + store.passport.address
        return text.contains("Москва") || text.localizedCaseInsensitiveContains("Moscow")
    }

    var body: some View {
        MaketList {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(String(format: "Проверено: %lld из %lld".tr, done, keys.count)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    MaketRuler(progress: Double(done) / Double(max(1, keys.count)))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 6)
            }
            ForEach(groups, id: \.title) { group in
                Section(group.title.tr) {
                    ForEach(group.items, id: \.key) { item in row(item) }
                }
            }
            Section {
                Text("Это ваш личный список. Он не заменяет проект, технадзор и условия договора.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .navigationTitle("Что проверять")
        .pageTitleMode()
        .helperScreen("Что проверять по ходу ремонта")
    }

    private func row(_ item: ControlChecklistItem) -> some View {
        let checked = store.checklistDone.contains(item.key)
        return Button { Haptics.tap(); store.toggleChecklist(item.key) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(checked ? Theme.success : Theme.faint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title.tr).font(.body).foregroundStyle(checked ? Theme.muted : Theme.ink)
                    if item.isNoiseRule { noise }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    @ViewBuilder private var noise: some View {
        Text("Проверьте правила вашего региона").font(.footnote).foregroundStyle(Theme.muted)
        if inMoscow {
            Text("В Москве шумный ремонт — 9:00–19:00 с перерывом 13:00–15:00, в воскресенье и праздники — нельзя (закон № 42).")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}

// MARK: - Дневник

/// Что решили и о чём договорились — с датой. Касание записи — поправить слова и день.
struct ConstructionDiaryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var editing: DiaryDraft?

    var body: some View {
        Group {
            if store.diary.isEmpty {
                MaketEmptyState(clip: "docs", symbol: "book.closed", title: "Записей пока нет",
                                text: "Записывайте, о чём договорились с мастером: слова и дата остаются в объекте.",
                                button: "Записать", icon: "square.and.pencil", page: true) { add() }
            } else {
                list.maketPinned { PrimaryButton(title: "Записать", icon: "square.and.pencil") { add() } }
            }
        }
        .navigationTitle("Дневник")
        .pageTitleMode()
        .toolbar {
            if !store.diary.isEmpty {
                ShareLink(item: text) { Label("Отправить", systemImage: "square.and.arrow.up") }
            }
        }
        .sheet(item: $editing) { DiaryEditor(draft: $0) }
        .helperScreen("Дневник")
    }

    private var list: some View {
        MaketList {
            Section {
                ForEach(store.diary) { item in
                    Button { Haptics.tap(); editing = DiaryDraft(item) } label: { row(item) }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text("Изменить запись"))
                        .swipeActions { Button(role: .destructive) { store.deleteDiary(item.id) } label: { Label("Удалить", systemImage: "trash") } }
                }
            } footer: {
                Text("Нажмите на запись, чтобы поправить её.")
            }
        }
    }

    private func row(_ item: DiaryEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                Text(item.text).font(.body).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "pencil").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func add() { Haptics.tap(); editing = DiaryDraft() }

    private var text: String {
        let head = String(format: "Дневник · %@".tr, store.projectDisplayName)
        let lines = store.diary.map { "\($0.date.formatted(date: .numeric, time: .shortened)) — \($0.text)" }
        return ([head, ""] + lines + ["", Brand.shareFooter]).joined(separator: "\n")
    }
}

/// Что правим в окне записи.
struct DiaryDraft: Identifiable {
    let id = UUID()
    /// nil — новая запись.
    var entry: UUID?
    var text = ""
    var date = Date()

    init() {}
    init(_ item: DiaryEntry) {
        entry = item.id
        text = item.text
        date = item.date
    }
}

private struct DiaryEditor: View {
    let draft: DiaryDraft
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var date: Date
    @FocusState private var typing: Bool

    init(draft: DiaryDraft) {
        self.draft = draft
        _text = State(initialValue: draft.text)
        _date = State(initialValue: draft.date)
    }

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section("Что решили") {
                    TextField("Например: плитку в ванной кладём до потолка", text: $text, axis: .vertical)
                        .lineLimit(4...12).focused($typing)
                }
                Section { DatePicker("Когда это было", selection: $date, in: ...Date()) }
                if let id = draft.entry {
                    Section {
                        Button(role: .destructive) { dismiss(); store.deleteDiary(id) } label: { Label("Удалить запись", systemImage: "trash") }
                    }
                }
            }
            .maketPinned {
                PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }.disabled(clean.isEmpty)
            }
            .navigationTitle(draft.entry == nil ? "Новая запись" : "Изменить запись")
            .windowBar("Отменить") { dismiss() }
            .interactiveDismissDisabled(clean != draft.text)
            .onAppear { if draft.entry == nil { typing = true } }
        }
        .holdsScreen(clean != draft.text)
    }

    private func save() {
        if let id = draft.entry { store.editDiary(id, text: clean, date: date) } else { store.addDiary(clean, date: date) }
        Haptics.success()
        dismiss()
    }
}

extension AppStore {
    /// Удалить запись дневника; «Отменить» вернёт её на своё место.
    func deleteDiary(_ id: UUID) {
        guard let index = diary.firstIndex(where: { $0.id == id }) else { return }
        let object = activeProjectID, removed = diary[index]
        withAnimation(.snappy) { _ = diary.remove(at: index) }
        UndoCenter.shared.deleted("Запись удалена".tr) { [weak self] in
            guard let self, self.activeProjectID == object, !self.diary.contains(where: { $0.id == removed.id }) else { return }
            withAnimation(.snappy) { self.diary.insert(removed, at: min(index, self.diary.count)) }
        }
    }
}

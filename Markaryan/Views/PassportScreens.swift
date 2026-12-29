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
    private var measured: Double? {
        let area = store.floorPlans.reduce(0) { $0 + $1.area }
        guard area >= 1, store.passport.area.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return (area * 10).rounded() / 10
    }
    /// В паспорте площадь всегда в м²; в футах — только поле ввода.
    private var area: Binding<String> {
        guard Units.imperial else { return $store.passport.area }
        return Binding(get: { CalculationEngine.parse(store.passport.area).map(MaketMeasureText.area) ?? "" },
                       set: { store.passport.area = MaketMeasureText.parseArea($0).map { CalculationEngine.inputText(($0 * 100).rounded() / 100) } ?? "" })
    }

    var body: some View {
        MaketForm {
            if let object = store.activeWorkspace {
                Section { ObjectCard(object: object, full: false, stage: false) }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                DraftText(text: $store.passport.name) { TextField("Название объекта", text: $0).font(.headline).focused($typing) }
                LabeledContent("Площадь".tr + ", " + MaketMeasureText.areaUnit) {
                    DraftText(text: area) {
                        TextField("впишите", text: $0).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($typing)
                            .accessibilityLabel(Text(verbatim: "Площадь".tr + ", " + MaketMeasureText.areaUnit))
                    }
                }
                if let measured {
                    Button { Haptics.selection(); store.passport.area = CalculationEngine.format(measured) } label: {
                        Label(String(format: "Вписать по обмеру: %@".tr, Units.area(measured)).held, systemImage: "ruler")
                    }
                }
                Picker("Что сейчас делают", selection: $store.passport.stage) { ForEach(stages, id: \.self) { Text($0.tr).tag($0) } }
            } header: {
                MaketFormHeader("Объект")
            }
            PassportAddressSection()
            PassportEntrySection()
            ObjectKindPassportSection()
            Section { rows }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowSeparator(.hidden)
            Section { SiteWeatherCard() }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section {
                DraftText(text: $store.passport.notes) {
                    TextEditor(text: $0).frame(minHeight: 110).focused($typing)
                        .accessibilityLabel(Text("Заметка"))
                }
            } header: {
                MaketFormHeader("Заметка")
            }
            if store.inObject {
                Section { ObjectBackupCard() }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                Text((shared ? "Объект открыт другим: паспорт, списки проверок и дневник видят его участники через сервер приложения. Фото остаются на этом iPhone."
                             : ObjectKeeper.shared.on ? "Паспорт, списки проверок и дневник — на этом iPhone и в вашем аккаунте. Код домофона и фото — только на iPhone."
                             : "Паспорт, списки проверок и дневник хранятся только на этом iPhone.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .pageTitle("Паспорт объекта")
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
        PlaceRow(.wallSticker, "qrcode", "Наклейка на щиток", "код на дверцу: что внутри стен", clip: "template")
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

/// Поле с черновиком: каждая буква остаётся в самом поле, а в объект текст ложится, когда печатать перестали, ушли с экрана или
/// свернули приложение, — иначе объект целиком записывался бы на каждую букву.
struct DraftText<Field: View>: View {
    @Binding var text: String
    @ViewBuilder let field: (Binding<String>) -> Field
    @Environment(\.scenePhase) private var phase
    /// nil — в поле то же, что в объекте.
    @State private var draft: String?

    var body: some View {
        field(Binding(get: { draft ?? text }, set: { new in if new != draft ?? text { draft = new } }))
            .task(id: draft) {
                guard draft != nil else { return }
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { keep() }
            }
            .onChange(of: phase) { _, now in if now != .active { keep() } }
            .onSubmit(keep)
            .onDisappear(perform: keep)
    }

    private func keep() {
        guard let draft else { return }
        if draft != text { text = draft }
        self.draft = nil
    }
}

/// «Как попасть»: домофон, ключи, часы шума и лифт — и всё это мастеру одним сообщением.
private struct PassportEntrySection: View {
    @EnvironmentObject private var store: AppStore

    private var entry: ObjectEntry { store.passport.entry ?? ObjectEntry() }

    private func field(_ key: WritableKeyPath<ObjectEntry, String>) -> Binding<String> {
        Binding(get: { entry[keyPath: key] }, set: { text in
            var next = entry
            next[keyPath: key] = text
            store.passport.entry = next.isEmpty ? nil : next
        })
    }

    var body: some View {
        Section {
            row("lock", "Код домофона", "47К1289", \.code)
            row("key", "Ключи", "у кого лежат", \.keys)
            row("speaker.wave.2", "Шуметь можно", "с 9 до 13 и с 15 до 19", \.quiet)
            row("arrow.up.arrow.down", "Лифт", "грузовой до 21:00", \.lift)
            if !entry.isEmpty, let text = entry.message(address: store.passport.address, floor: store.passport.floor, { $0.tr }) {
                ShareLink(item: text) { Label("Отправить мастеру", systemImage: "paperplane") }
            }
        } header: {
            MaketFormHeader("Как попасть")
        } footer: {
            Text("Код и ключи видны только на этом iPhone и в файле копии объекта: не отправляйте его чужим. Часы шума в каждом городе и доме свои — спросите управляющую компанию.")
        }
    }

    private func row(_ symbol: String, _ title: String, _ prompt: String, _ key: WritableKeyPath<ObjectEntry, String>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(Theme.accent).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
                DraftText(text: field(key)) {
                    TextField(prompt.tr, text: $0).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).autocorrectionDisabled().submitLabel(.done)
                        .accessibilityLabel(Text(title.tr))
                }
            }
        }
        .padding(.vertical, 2)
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
    /// Что набрали и ещё не положили в объект: как у `DraftText`, а точку ищем по нему, когда ушли из поля.
    @State private var draft: String?
    @Environment(\.scenePhase) private var phase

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
            TextField("Начните вводить адрес", text: Binding(get: { draft ?? store.passport.address }, set: { if $0 != draft ?? store.passport.address { draft = $0 } }))
                .focused($focused)
                .textContentType(.fullStreetAddress)
                .submitLabel(.done)
                .onChange(of: draft) { _, text in if let text { edited(text) } }
                .task(id: draft) {
                    guard draft != nil else { return }
                    try? await Task.sleep(for: .milliseconds(500))
                    if !Task.isCancelled { keep() }
                }
                .onChange(of: phase) { _, now in if now != .active { keep() } }
                .onDisappear(perform: keep)
                // Ушли из поля, не выбрав подсказку, — ищем точку по набранному тексту.
                .onChange(of: focused) { _, now in
                    guard !now else { return }
                    keep()
                    if located != store.passport.address { Task { await locateTyped() } }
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

    private func keep() {
        guard let draft else { return }
        if draft != store.passport.address { store.passport.address = draft }
        self.draft = nil
    }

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
        draft = nil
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

    /// Открытый этап; nil — первый, где ещё есть что проверить.
    @State private var picked: String?
    private var current: ControlChecklistGroup? {
        groups.first { $0.title == picked } ?? groups.first { left($0) > 0 } ?? groups.last
    }

    private func left(_ group: ControlChecklistGroup) -> Int { group.items.filter { !store.checklistDone.contains($0.key) }.count }

    /// Сначала этап, который идёт сейчас: остальные — строками, открываются касанием.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: String(format: "Проверено: %lld из %lld".tr, done, keys.count)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    MaketRuler(progress: Double(done) / Double(max(1, keys.count))).accessibilityHidden(true)
                }
                .padding(16).softCard()
                if let current { stage(current) }
                let rest = groups.filter { $0.title != current?.title }
                if !rest.isEmpty {
                    SectionHeader("Другие этапы").padding(.top, 4)
                    MaketActionGroup {
                        ForEach(rest, id: \.title) { group in
                            MaketActionRow(symbol: left(group) == 0 ? "checkmark.circle" : "list.bullet", title: group.title, detail: words(group), separator: group.title != rest.last?.title) {
                                withAnimation(.snappy) { picked = group.title }
                            }
                        }
                    }
                }
                Text("Это ваш личный список. Он не заменяет проект, технадзор и условия договора.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("Что проверять по ходу ремонта")
        .helperScreen("Что проверять по ходу ремонта")
    }

    private func words(_ group: ControlChecklistGroup) -> String {
        left(group) == 0 ? "всё проверено".tr : String(format: "осталось: %lld".tr, left(group))
    }

    private func stage(_ group: ControlChecklistGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text(verbatim: words(group)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentTint)
            ForEach(group.items, id: \.key) { item in
                row(item).padding(.horizontal, 16).padding(.vertical, 8)
                if item.key != group.items.last?.key { MWDivider().padding(.leading, 58) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .softCard()
    }

    private func row(_ item: ControlChecklistItem) -> some View {
        let checked = store.checklistDone.contains(item.key)
        return Button { Haptics.tap(); store.toggleChecklist(item.key) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.title2)
                    .symbolRenderingMode(checked ? .palette : .monochrome)
                    .foregroundStyle(checked ? Theme.onAccent : Theme.faint, Theme.fill)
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
    @State private var query = ""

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
        .pageTitle("Дневник")
        .toolbar {
            if !store.diary.isEmpty {
                ShareLink(item: text) { Label("Отправить", systemImage: "square.and.arrow.up") }
            }
        }
        .sheet(item: $editing) { DiaryEditor(draft: $0) }
        .helperScreen("Дневник")
    }

    /// Дни, новые сверху; сверху — поиск: «кто обещал дверь?» находит и «привезёт двери 28‑го».
    private var list: some View {
        let days = DiarySearch.days(DiarySearch.find(query, in: store.diary))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
                    TextField("Кто обещал дверь?", text: $query).submitLabel(.search).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                            .accessibilityLabel(Text("Очистить"))
                    }
                }
                .padding(.leading, 16).padding(.trailing, query.isEmpty ? 16 : 2).frame(minHeight: 52).fieldSurface(18)
                if days.isEmpty {
                    MaketEmptyState.nothingFound(query)
                }
                ForEach(days) { day in
                    Text(verbatim: Self.name(day.date)).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).padding(.top, 8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(day.entries) { item in
                        Button { Haptics.tap(); editing = DiaryDraft(item) } label: { row(item) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                            .accessibilityHint(Text("Изменить запись"))
                            .contextMenu { Button(role: .destructive) { store.deleteDiary(item.id) } label: { Label("Удалить", systemImage: "trash") } }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .screenBackground()
    }

    /// «Сегодня», «Вчера», «18 декабря».
    private static func name(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Сегодня".tr }
        if Calendar.current.isDateInYesterday(day) { return "Вчера".tr }
        let sameYear = Calendar.current.isDate(day, equalTo: Date(), toGranularity: .year)
        return day.formatted(sameYear ? .dateTime.day().month(.wide) : .dateTime.day().month(.wide).year())
    }

    private func row(_ item: DiaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.text).font(.body.weight(.medium)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
            Text(verbatim: item.date.formatted(date: .omitted, time: .shortened)).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
            .pageTitle(draft.entry == nil ? "Новая запись" : "Изменить запись")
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

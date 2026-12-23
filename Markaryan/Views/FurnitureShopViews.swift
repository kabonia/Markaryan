import SwiftUI
import PhotosUI
import UIKit

// MARK: - Настоящая мебель: «Подобрать товар» и «Мебель к покупке»
//
// Для предмета из дизайна — поиск на маркетплейсах и в сетях с готовым запросом (размер, цвет, материал), магазины рядом
// на карте и «Я выбрал товар»: ссылка, название, магазин, цена, размеры и фото. Размеры встают в план после проверки
// места, фото — в рендеры. Товаров, цен и отзывов приложение не выдумывает: всё — со слов пользователя и с сайта магазина.

/// Поля «Я выбрал товар» как ввёл пользователь; числа разбираются при сохранении.
private struct FurnitureProductDraft: Equatable {
    var url = ""
    var title = ""
    var store = ""
    var price = ""
    var width = ""
    var depth = ""
    var height = ""
    var note = ""

    init() {}

    init(_ product: FurnitureProduct) {
        url = product.url ?? ""
        title = product.title
        store = product.store ?? ""
        price = product.price.map { Self.number($0) } ?? ""
        width = product.widthCm.map { Self.number($0) } ?? ""
        depth = product.depthCm.map { Self.number($0) } ?? ""
        height = product.heightCm.map { Self.number($0) } ?? ""
        note = product.note ?? ""
    }

    /// «240», «92,5».
    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if abs(value - value.rounded()) < 0.05, abs(value) < 1e12 { return String(Int(value.rounded())) }
        return String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    var link: URL? {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let found = FurnitureShop.firstURL(in: text) { return found }
        // Адрес любого магазина, набранный без «https://» («mebel-shop.ru/divan»): одно слово с точкой в имени сайта.
        guard !text.contains(where: { $0.isWhitespace }), !text.contains("@"), let url = URL(string: "https://" + text),
              let host = url.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return url
    }
    var priceValue: Double? { CalculationEngine.parse(price).flatMap { $0 > 0 ? $0 : nil } }
    private func centimetres(_ text: String) -> Double? { CalculationEngine.parse(text).flatMap { $0 >= 1 && $0 <= 800 ? $0 : nil } }
    var widthCm: Double? { centimetres(width) }
    var depthCm: Double? { centimetres(depth) }
    var heightCm: Double? { centimetres(height) }
    var hasSize: Bool { widthCm != nil && depthCm != nil }
    var hasProduct: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || link != nil }
}

/// Подписи товара: «Ozon · 54 990 ₽ · 240 × 95 × 85 см».
private enum FurnitureProductText {
    static func detail(_ product: FurnitureProduct) -> String? {
        var parts: [String] = []
        if let store = product.store, !store.isEmpty { parts.append(store) }
        if let price = product.price { parts.append(CalculationEngine.money(price)) }
        if let size = size(product) { parts.append(size) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func size(_ product: FurnitureProduct) -> String? {
        guard let width = product.widthCm, let depth = product.depthCm else { return nil }
        var values = [width, depth]
        if let height = product.heightCm { values.append(height) }
        return values.map { FurnitureProductDraft.number($0) }.joined(separator: " × ") + " " + "см".tr
    }

    /// Размер предмета в плане: «240 × 95 × 85 см».
    static func size(_ item: DesignFurniture) -> String {
        let cm = { (metres: Double) in String(Int((metres * 100).rounded())) }
        return cm(item.width) + " × " + cm(item.depth) + " × " + cm(item.estimatedHeight) + " " + "см".tr
    }

    static func photo(_ key: String?) -> UIImage? {
        guard let key, !key.isEmpty else { return nil }
        return UIImage(contentsOfFile: FurniturePhotos.folder.appendingPathComponent(key + ".jpg").path)
    }
}

// MARK: - Подобрать товар

/// Товар для одного предмета: поиск в магазинах, магазины рядом, «Я выбрал товар», размеры в план, фото в рендер.
/// Пишет в `item` только по кнопкам «Сохранить» / «Подставить размеры» / «Убрать выбор» (один шаг «Отменить» в студии).
struct FurnitureShopSheet: View {
    @Binding private var item: DesignFurniture
    private let roomName: String
    private let roomKind: String?
    private let context: FurnitureFitContext?
    private let onApply: ((DesignFurniture) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    @State private var draft = FurnitureProductDraft()
    @State private var loaded = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var fit: FurnitureFit?
    @State private var askApply = false
    @State private var askRemove = false

    /// `roomKind` — `RoomKind` raw value (уточняет запрос); `context` — где стоит предмет (проверка «поместится ли»);
    /// `onApply` — после каждой записи в `item`.
    init(item: Binding<DesignFurniture>, roomName: String, roomKind: String? = nil, context: FurnitureFitContext? = nil,
         onApply: ((DesignFurniture) -> Void)? = nil) {
        _item = item
        self.roomName = roomName
        self.roomKind = roomKind
        self.context = context
        self.onApply = onApply
    }

    private var suggested: String { FurnitureShop.query(for: item, roomKind: roomKind) }
    private var fitKey: String { draft.width + "|" + draft.depth + "|" + draft.height }

    var body: some View {
        NavigationStack {
            MaketForm {
                header
                searchSection
                nearbySection
                productSection
                sizeSection
                photoSection
                actionSection
            }
            .navigationTitle("Подобрать товар")
            .navigationBarTitleDisplayMode(.inline)
            .maketPinned {
                PrimaryButton(title: "Сохранить", icon: "checkmark") { save(applySize: false) }
                    .maketDisabled(draft.hasProduct || photo != nil ? nil : "Вставьте ссылку, название или фото товара.", dims: false)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .onAppear(perform: load)
            .onChange(of: pickerItem) { _, value in loadPhoto(value) }
            .onChange(of: draft.url) { _, _ in guessStore() }
            .task(id: fitKey) { await checkFit() }
            .confirmationDialog("Товар не помещается на это место", isPresented: $askApply, titleVisibility: .visible) {
                Button("Подставить всё равно") { save(applySize: true) }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text(fitProblemText)
            }
            .confirmationDialog("Убрать выбранный товар?", isPresented: $askRemove, titleVisibility: .visible) {
                Button("Убрать товар", role: .destructive) { remove(withPhoto: false) }
                if item.photo != nil {
                    Button("Убрать товар и его фото", role: .destructive) { remove(withPhoto: true) }
                }
                Button("Отмена", role: .cancel) {}
            }
        }
    }

    // MARK: Шапка

    private var header: some View {
        Section {
            HStack(spacing: 12) {
                thumbnail
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(FurnitureProductText.size(item)).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                    if !roomName.isEmpty {
                        Text(roomName.tr).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if let product = item.product {
                FurnitureChosenRow(product: product)
            }
        }
    }

    @ViewBuilder private var thumbnail: some View {
        if let image = photo ?? FurnitureProductText.photo(item.photo) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
        } else {
            GradientIconTile(ProStudioView.icon(item.kind, name: item.name), palette: .slate, size: 56)
                .accessibilityHidden(true)
        }
    }

    // MARK: Маркетплейсы

    private var searchSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
                TextField("Что искать", text: $query)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if query != suggested {
                    Button { query = suggested } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Вернуть запрос"))
                }
            }
            ForEach(FurnitureShop.stores(for: item)) { store in
                Button { search(store) } label: { FurnitureStoreRow(store: store) }
                    .accessibilityLabel(Text(String(format: "Искать: %@".tr, store.name.tr)))
                    .accessibilityHint(Text(store.note.tr))
            }
        } header: {
            Text("Искать на маркетплейсах")
        } footer: {
            Text("Откроется поиск магазина с этим запросом. Цены, наличие и отзывы — на сайте магазина. Понравился товар — скопируйте ссылку и вставьте ниже.")
        }
    }

    private func search(_ store: FurnitureShop.Store) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = FurnitureShop.searchURL(store: store, query: text.isEmpty ? suggested : text) else { return }
        Haptics.tap()
        openURL(url)
    }

    // MARK: Рядом

    private var nearbySection: some View {
        let nearby = FurnitureShop.nearby(for: item)
        return Section {
            NearbyStoresButton(query: nearby.query, title: nearby.title.tr)
            ForEach(FurnitureShop.mapLinks(query: nearby.query)) { link in
                Button { Haptics.tap(); openURL(link.url) } label: {
                    Label(link.title.tr, systemImage: "map")
                }
            }
        } header: {
            Text("Рядом с вами")
        } footer: {
            Text("Мебель можно посмотреть вживую: адреса, телефоны и часы работы — на карте.")
        }
    }

    // MARK: Я выбрал товар

    private var productSection: some View {
        Section {
            HStack(spacing: 8) {
                TextField("Ссылка на товар", text: $draft.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                PasteButton(payloadType: String.self) { strings in
                    guard let text = strings.first else { return }
                    Task { @MainActor in pasted(text) }
                }
                .labelStyle(.iconOnly)
                .tint(Theme.accent)
            }
            labeled("Название") { TextField("Диван Осло", text: $draft.title) }
            labeled("Магазин") { TextField("Где продаётся", text: $draft.store) }
            labeled("Цена") {
                HStack(spacing: 6) {
                    TextField("0", text: $draft.price).keyboardType(.decimalPad)
                    Text(CalculationEngine.currencySymbol).foregroundStyle(Theme.muted)
                }
            }
            labeled("Заметка") { TextField("Цвет, артикул, доставка", text: $draft.note) }
        } header: {
            Text("Я выбрал товар")
        } footer: {
            Text("В приложении магазина нажмите «Поделиться», потом «Копировать ссылку» и вставьте её сюда.")
        }
    }

    /// Подпись поля слева — остаётся на месте, когда поле заполнено.
    private func labeled<Field: View>(_ title: String, @ViewBuilder _ field: () -> Field) -> some View {
        LabeledContent { field().multilineTextAlignment(.trailing).foregroundStyle(Theme.ink) } label: { Text(title.tr).foregroundStyle(Theme.muted) }
    }

    private func pasted(_ text: String) {
        if let url = FurnitureShop.firstURL(in: text) {
            draft.url = url.absoluteString
            if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let title = FurnitureShop.title(fromShared: text) {
                draft.title = title
            }
        } else if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let title = FurnitureShop.title(fromShared: text) {
            draft.title = title
        }
        guessStore()
        Haptics.success()
    }

    /// Магазин по ссылке, если поле ещё пустое.
    private func guessStore() {
        guard draft.store.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let url = draft.link,
              let store = FurnitureShop.store(for: url) else { return }
        draft.store = store.name.tr
    }

    // MARK: Размеры

    private var sizeSection: some View {
        Section {
            HStack(spacing: 10) {
                sizeField("Ширина", text: $draft.width)
                sizeField("Глубина", text: $draft.depth)
                sizeField("Высота", text: $draft.height)
            }
            if let fit {
                FurnitureFitRow(fit: fit)
            }
        } header: {
            Text("Размеры товара")
        } footer: {
            Text(String(format: "Сейчас в плане: %@".tr, FurnitureProductText.size(item)))
        }
    }

    /// Подпись над полем видна всегда: ширину с глубиной не перепутать и после ввода.
    private func sizeField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 4) {
                TextField("0", text: text).keyboardType(.decimalPad).font(.headline).monospacedDigit()
                Text("см").font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10).frame(minHeight: 48).fieldSurface(12)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title.tr + ", " + "см".tr))
    }

    /// Проверка места — через полсекунды после ввода (расстановка проверяется целиком).
    private func checkFit() async {
        guard let context, let width = draft.widthCm, let depth = draft.depthCm else { fit = nil; return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        fit = FurnitureShop.fit(widthCm: width, depthCm: depth, heightCm: draft.heightCm, context: context)
    }

    private var fitProblemText: String {
        guard let fit else { return "" }
        var lines = fit.problems.prefix(3).map { $0.tr }
        if fit.biggerThanRoom { lines.insert("Товар больше самой комнаты.".tr, at: 0) }
        return lines.joined(separator: "\n")
    }

    // MARK: Фото

    private var photoSection: some View {
        Section {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label((photo == nil ? "Фото или скриншот товара" : "Другое фото товара").tr, systemImage: "photo.badge.plus")
            }
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel(Text("Фото товара"))
            }
        } footer: {
            Text("С фото рендеры и прогулка нарисуют именно этот товар.")
        }
    }

    private func loadPhoto(_ value: PhotosPickerItem?) {
        guard let value else { return }
        pickerItem = nil
        Task {
            if let data = try? await value.loadTransferable(type: Data.self), let image = UIImage(data: data) { photo = image }
        }
    }

    // MARK: Действия

    private var actionSection: some View {
        Section {
            Button { requestApplySize() } label: {
                Label("Подставить размеры в план", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .disabled(!draft.hasSize)
            if let url = draft.link ?? item.product?.url.flatMap({ URL(string: $0) }) {
                Button { openURL(url) } label: { Label("Открыть товар", systemImage: "safari") }
                ShareLink(item: url) { Label("Отправить ссылку", systemImage: "paperplane") }
            }
            if item.product != nil {
                Button(role: .destructive) { askRemove = true } label: { Label("Убрать выбор", systemImage: "trash") }
            }
        } footer: {
            Text("Размеры товара встанут в план, 3D и смету; у стены предмет останется спиной к ней.")
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        query = suggested
        if let product = item.product { draft = FurnitureProductDraft(product) }
    }

    private func requestApplySize() {
        guard let width = draft.widthCm, let depth = draft.depthCm else { return }
        if let context, let result = FurnitureShop.fit(widthCm: width, depthCm: depth, heightCm: draft.heightCm, context: context), !result.fits {
            fit = result
            Haptics.warning()
            askApply = true
            return
        }
        save(applySize: true)
    }

    /// Товар (если введён), новое фото и, по желанию, размеры — в предмет одной записью.
    private func save(applySize: Bool) {
        var updated = item
        if draft.hasProduct {
            let link = draft.link
            let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let shop = draft.store.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
            var product = FurnitureProduct(title: title.isEmpty ? item.name.tr : title)
            product.url = link?.absoluteString
            product.store = shop.isEmpty ? link.flatMap { FurnitureShop.store(for: $0) }.map { $0.name.tr } : shop
            product.price = draft.priceValue
            product.widthCm = draft.widthCm
            product.depthCm = draft.depthCm
            product.heightCm = draft.heightCm
            product.note = note.isEmpty ? nil : note
            product.chosenAt = Date()
            updated.product = product
        }
        if let photo {
            let title = updated.product?.title ?? item.name
            if let key = FurniturePhotos.save(photo, title: title, english: FurnitureShop.english(for: updated)) { updated.photo = key }
        }
        if applySize, let width = draft.widthCm, let depth = draft.depthCm {
            if let context, let result = FurnitureShop.fit(widthCm: width, depthCm: depth, heightCm: draft.heightCm, context: context) {
                updated.x = result.item.x
                updated.y = result.item.y
                updated.width = result.item.width
                updated.depth = result.item.depth
                updated.height = result.item.height
            } else {
                updated.width = min(8, width / 100)
                updated.depth = min(8, depth / 100)
                if let height = draft.heightCm { updated.height = min(6, height / 100) }
            }
        }
        item = updated
        onApply?(updated)
        Haptics.success()
        dismiss()
    }

    private func remove(withPhoto: Bool) {
        var updated = item
        updated.product = nil
        if withPhoto { updated.photo = nil }
        item = updated
        onApply?(updated)
        Haptics.success()
        dismiss()
    }
}

// MARK: - Строки

/// Магазин в списке поиска: буква‑значок, название, подпись, «открыть».
private struct FurnitureStoreRow: View {
    let store: FurnitureShop.Store

    var body: some View {
        HStack(spacing: 12) {
            Text(String(store.name.tr.prefix(1)))
                .maketFont(16, .heavy)
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(store.note.tr).font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.right.square").foregroundStyle(Theme.accent).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// Выбранный товар: название, магазин · цена · размер, ссылка.
private struct FurnitureChosenRow: View {
    let product: FurnitureProduct
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.success).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(product.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                if let detail = FurnitureProductText.detail(product) {
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 6)
            if let url = product.url.flatMap({ URL(string: $0) }) {
                Button { openURL(url) } label: {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Открыть товар"))
            }
        }
    }
}

/// Итог проверки места: поместится или что помешает.
private struct FurnitureFitRow: View {
    let fit: FurnitureFit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label((fit.fits ? "Поместится на это место" : "Не помещается на это место").tr,
                  systemImage: fit.fits ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(fit.fits ? Theme.success : Theme.danger)
            if let change = Self.changeText(fit) {
                Text(change).font(.footnote).foregroundStyle(Theme.muted)
            }
            if fit.biggerThanRoom {
                Text("Товар больше самой комнаты.").font(.footnote).foregroundStyle(Theme.inkSecondary)
            }
            ForEach(Array(fit.problems.prefix(3)), id: \.self) { problem in
                Text(problem.tr).font(.footnote).foregroundStyle(Theme.inkSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func changeText(_ fit: FurnitureFit) -> String? {
        func part(_ title: String, _ metres: Double) -> String? {
            let cm = Int((metres * 100).rounded())
            guard cm != 0 else { return nil }
            return title.tr + " " + (cm > 0 ? "+" : "−") + String(abs(cm)) + " " + "см".tr
        }
        let parts = [part("Ширина", fit.widthChange), part("Глубина", fit.depthChange)].compactMap { $0 }
        return parts.isEmpty ? nil : String(format: "По сравнению с планом: %@".tr, parts.joined(separator: ", "))
    }
}

// MARK: - Мебель к покупке

/// Все выбранные товары по комнатам: ссылки, сумма, «Добавить в бюджет», «В список покупок», «Отправить список».
/// Предмет без товара — «Подобрать» (тот же лист). `update` — запись правки в план (комната, номер предмета, предмет).
struct FurnitureShoppingListView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    @State private var rooms: [FurnitureShopRoom]
    private let persist: Bool
    private let update: ((UUID, Int, DesignFurniture) -> Void)?
    @State private var editing: Target?
    @State private var question: BudgetQuestion?

    private struct Target: Identifiable {
        let id = UUID()
        let room: Int
        let item: Int
    }

    private struct Chosen {
        let item: DesignFurniture
        let product: FurnitureProduct
    }

    /// Строка бюджета и источник списка покупок: у каждого этажа дома — свои, иначе список второго этажа
    /// перезаписал бы сумму первого и убрал его строки из покупок.
    private let key: String
    private let title: String

    /// `persist: false` — пример или демо: без бюджета и списка покупок объекта. `key` и `title` — строка бюджета
    /// и источник покупок; nil — по этажу комнат: квартира и первый этаж — прежняя «Мебель к покупке»,
    /// другой этаж — «Мебель к покупке · Этаж N».
    init(rooms: [FurnitureShopRoom], persist: Bool = true, key: String? = nil, title: String? = nil,
         update: ((UUID, Int, DesignFurniture) -> Void)? = nil) {
        _rooms = State(initialValue: rooms.filter { !$0.furniture.isEmpty })
        self.persist = persist
        self.update = update
        let level = Self.storey(of: rooms)
        self.key = key ?? (level > 0 ? "furniture-shop-\(level)" : "furniture-shop")
        self.title = title ?? (level > 0 ? "Мебель к покупке".tr + " · " + String(format: "Этаж %lld".tr, level + 1) : "Мебель к покупке".tr)
    }

    /// Этаж комнат списка (0 — первый); комнаты без этажа или с разных этажей — 0.
    private static func storey(of rooms: [FurnitureShopRoom]) -> Int {
        let levels = Set(rooms.map { $0.plan?.level ?? 0 })
        guard levels.count == 1, let level = levels.first else { return 0 }
        return max(0, level)
    }

    private var chosen: [Chosen] {
        rooms.flatMap { room in room.furniture.compactMap { item in item.product.map { Chosen(item: item, product: $0) } } }
    }
    private var total: Double { chosen.compactMap { $0.product.price }.reduce(0, +) }
    private var itemCount: Int { rooms.reduce(0) { $0 + $1.furniture.count } }

    var body: some View {
        MaketList {
            if !rooms.isEmpty { summary }
            ForEach(rooms.indices, id: \.self) { index in
                roomSection(index)
            }
            if !chosen.isEmpty { actions }
        }
        .navigationTitle("Мебель к покупке")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if rooms.isEmpty {
                MaketEmptyState(clip: "studio", title: "Мебели пока нет",
                                text: "Расставьте её в 3D — здесь соберётся список к покупке.")
                    .padding(20)
            }
        }
        .sheet(item: $editing) { target in editor(target) }
    }

    private var summary: some View {
        let picked = chosen
        let missing = picked.filter { $0.product.price == nil }.count
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(String(format: "Выбрано товаров: %lld из %lld".tr, picked.count, itemCount))
                    .font(.headline).foregroundStyle(Theme.ink)
                if total > 0 {
                    Text(CalculationEngine.money(total))
                        .maketFont(28, .heavy, relativeTo: .title).tracking(-0.5).foregroundStyle(Theme.accent).monospacedDigit()
                }
                if missing > 0 {
                    Text(String(format: "Без цены: %lld — впишите цену в товаре".tr, missing)).font(.footnote).foregroundStyle(Theme.muted)
                }
                Text("Цены — те, что вы вписали из магазина; проверьте их перед покупкой.").font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private func roomSection(_ index: Int) -> some View {
        let room = rooms[index]
        let subtotal = room.furniture.compactMap { $0.product?.price }.reduce(0, +)
        return Section {
            ForEach(Array(room.furniture.enumerated()), id: \.offset) { offset, item in
                row(room: index, index: offset, item: item)
            }
        } header: {
            Text(room.name.tr)
        } footer: {
            if subtotal > 0 {
                Text(String(format: "По комнате: %@".tr, CalculationEngine.money(subtotal)))
            }
        }
    }

    private func row(room: Int, index: Int, item: DesignFurniture) -> some View {
        HStack(spacing: 10) {
            Button { Haptics.tap(); editing = Target(room: room, item: index) } label: {
                HStack(spacing: 12) {
                    GradientIconTile(ProStudioView.icon(item.kind, name: item.name), palette: .slate, size: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        if let product = item.product {
                            Text(product.title).font(.footnote).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                            if let detail = FurnitureProductText.detail(product) {
                                Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                            }
                        } else {
                            Text("Товар не выбран").font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    Spacer(minLength: 6)
                    if item.product == nil {
                        Text("Подобрать").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accentDeep)
                            .padding(.horizontal, 12).frame(minHeight: 36)
                            .background(Theme.accentTint, in: MaketPlate())
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let url = item.product?.url.flatMap({ URL(string: $0) }) {
                Button { openURL(url) } label: {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Открыть товар"))
            }
        }
    }

    private var actions: some View {
        Section {
            if persist {
                let button = store.budgetButton(transfer)
                Button { toBudget() } label: { Label(button.text, systemImage: button.isDone ? "checkmark" : "chart.pie") }
                    .disabled(total <= 0 || button.isDone)
                    .confirmationDialog(Text(verbatim: question?.title ?? ""), isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible, presenting: question) { ask in
                        Button(ask.button(.add)) { put(.add) }
                        Button(ask.button(.replace)) { put(.replace) }
                    }
                NavigationLink {
                    ShoppingListView(importing: .estimate(key: key, title: title, lines: shoppingLines))
                } label: {
                    Label("В закупку", systemImage: "cart.badge.plus")
                }
            }
            ShareLink(item: shareText) {
                Label("Отправить список", systemImage: "paperplane")
            }
        } footer: {
            if persist {
                if !store.inObject {
                    Text("Сейчас без объекта — бюджет и задачи попадут в «Без объекта». Выберите объект на главной.")
                }
            }
        }
    }

    // MARK: Правка из списка

    @ViewBuilder private func editor(_ target: Target) -> some View {
        if rooms.indices.contains(target.room), rooms[target.room].furniture.indices.contains(target.item) {
            let room = rooms[target.room]
            FurnitureShopSheet(item: binding(target), roomName: room.name, roomKind: room.kind,
                               context: room.plan.map { FurnitureFitContext(plan: $0, furniture: room.furniture, index: target.item) })
        }
    }

    private func binding(_ target: Target) -> Binding<DesignFurniture> {
        let fallback = rooms[target.room].furniture[target.item]
        return Binding(get: {
            guard rooms.indices.contains(target.room), rooms[target.room].furniture.indices.contains(target.item) else { return fallback }
            return rooms[target.room].furniture[target.item]
        }, set: { value in
            guard rooms.indices.contains(target.room), rooms[target.room].furniture.indices.contains(target.item) else { return }
            rooms[target.room].furniture[target.item] = value
            update?(rooms[target.room].id, target.item, value)
        })
    }

    // MARK: Бюджет, покупки, отправка

    /// Мебель каждой комнаты заменяет в плане мебель сметы; повтор обновляет сумму, а не прибавляет.
    private var transfer: BudgetTransfer {
        let sums = rooms.map { room in (room: room.id, sum: room.furniture.reduce(0) { $0 + ($1.product?.price ?? 0) }) }
        return store.furnitureTransfer(key: key, rooms: sums)
    }

    private func toBudget() {
        if let ask = store.budgetQuestion(transfer) { question = ask } else { put(nil) }
    }

    private func put(_ answer: BudgetAnswer?) {
        store.putToBudget(transfer, answer: answer)
        Haptics.success()
    }

    /// Выбранные товары — строками списка покупок (одинаковые складываются: два одинаковых стула — 2 шт).
    /// Мебель берут поштучно: общий запас списка к ней не прибавляется (иначе 1 шт + 5 % → 2 шт).
    private var shoppingLines: [ShoppingSourceLine] {
        chosen.map { entry -> ShoppingSourceLine in
            var line = ShoppingSourceLine(name: entry.product.title.isEmpty ? entry.item.name.tr : entry.product.title, quantity: 1, unit: "шт",
                                          unitPrice: entry.product.price, stageHint: .finish)
            line.reserveIncluded = true
            return line
        }
    }

    private var shareText: String {
        var lines: [String] = [title]
        for room in rooms {
            let picked = room.furniture.compactMap { $0.product }
            guard !picked.isEmpty else { continue }
            lines.append("")
            lines.append(room.name.tr + ":")
            for product in picked {
                var line = "• " + product.title
                if let detail = FurnitureProductText.detail(product) { line += " — " + detail }
                lines.append(line)
                if let url = product.url { lines.append("  " + url) }
            }
        }
        if total > 0 {
            lines.append("")
            lines.append(String(format: "Итого: %@".tr, CalculationEngine.money(total)))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Место «Мебель»

/// «Мебель»: каталог в 3D и список к покупке по дизайну комнат.
struct FurniturePage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    private var rooms: [FurnitureShopRoom] {
        store.floorPlans.compactMap { plan in
            guard let design = plan.proposals.last, !design.furniture.isEmpty else { return nil }
            return FurnitureShopRoom(id: plan.id, name: plan.name, kind: design.roomKind, plan: plan, furniture: design.furniture)
        }
    }

    var body: some View {
        content
            .maketPinned { PrimaryButton(title: "Каталог в 3D", icon: "sofa") { open(.studio) } }
            .navigationTitle("Мебель")
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var content: some View {
        if rooms.isEmpty {
            MaketEmptyState(clip: "studio", title: "Расставьте мебель в 3D",
                            text: "Выберите предметы в каталоге — здесь соберётся список к покупке со ссылками и суммой.", page: true)
        } else {
            FurnitureShoppingListView(rooms: rooms) { roomID, index, item in save(roomID, index, item) }
        }
    }

    /// Выбранный товар — в последний вариант дизайна комнаты.
    private func save(_ roomID: UUID, _ index: Int, _ item: DesignFurniture) {
        guard let room = store.floorPlans.firstIndex(where: { $0.id == roomID }),
              let last = store.floorPlans[room].proposals.indices.last,
              store.floorPlans[room].proposals[last].furniture.indices.contains(index) else { return }
        store.floorPlans[room].proposals[last].furniture[index] = item
    }
}

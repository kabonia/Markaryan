import SwiftUI

// MARK: - Общее у экранов «Проверить смету мастера», «Посчитать штуки», «Размеры по фото», «План по фото», «Сколько купить»

/// Закреплённый низ, который бывает не всегда: пустой плашки не остаётся.
struct PinnedBar<Bar: View>: ViewModifier {
    let shown: Bool
    let bar: Bar

    init(shown: Bool, @ViewBuilder _ bar: () -> Bar) {
        self.shown = shown
        self.bar = bar()
    }

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if shown {
                VStack(spacing: 8) { bar }
                    .nikaOrbAvoids()
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .readableWidth()
                    .background { Theme.background.ignoresSafeArea(edges: .bottom) }
                    .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
    }
}

/// Что не вышло — рядом с делом: текст и, если не хватило кредитов, «Пополнить».
struct FailureNote: View {
    let failure: SavedFailure
    @Environment(\.openPlace) private var open

    init(_ failure: SavedFailure) { self.failure = failure }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger).accessibilityHidden(true)
                Text(verbatim: failure.text).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if failure.needsTopUp { MaketButton(title: "Пополнить", icon: "plus", primary: false, fill: true) { open(.credits) } }
        }
        .padding(14)
        .background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// Выбранные снимки в ряд; `remove` — крестик на каждом.
struct PageStrip: View {
    let images: [UIImage]
    var remove: ((Int) -> Void)?

    var body: some View {
        if !images.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(images.indices, id: \.self) { index in page(index) }
                }
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
        }
    }

    private func page(_ index: Int) -> some View {
        Image(uiImage: images[index]).resizable().scaledToFill().frame(width: 104, height: 138)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            .accessibilityLabel(Text(verbatim: String(format: "Фото %lld из %lld".tr, index + 1, images.count)))
            .overlay(alignment: .topTrailing) {
                if let remove {
                    Button { Haptics.tap(); remove(index) } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                            .frame(width: 28, height: 28).background(Theme.darkGlass, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text("Убрать страницу"))
                }
            }
    }
}

/// Прошлые проверки, счета и размеры: что вышло и когда; «Ещё» — удалить с «Отменить».
struct SavedList: View {
    struct Item: Identifiable {
        let id: UUID
        let title: String
        let note: String
        let date: Date
        var picture: URL?
        /// Сейчас считается.
        var busy = false
    }

    let items: [Item]
    let open: (UUID) -> Void
    let remove: (UUID) -> Void
    @State private var all = false

    var body: some View {
        let shown = all ? items : Array(items.prefix(5))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { item in row(item, last: item.id == shown.last?.id) }
            if items.count > shown.count {
                MaketLink(String(format: "Показать все: %lld".tr, items.count)) { withAnimation(.snappy) { all = true } }.padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 2)
        .softCard()
    }

    private func row(_ item: Item, last: Bool) -> some View {
        HStack(spacing: 4) {
            Button { Haptics.tap(); withAnimation(.snappy) { open(item.id) } } label: {
                HStack(spacing: 12) {
                    LocalThumbnail(url: item.picture, maxPixel: 200).frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay { if item.busy { ProgressView().tint(Theme.onScene).frame(width: 52, height: 52).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 12, style: .continuous)) } }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
                        Text(verbatim: item.note).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                        Text(verbatim: item.date.formatted(date: .abbreviated, time: .omitted)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityElement(children: .combine)
            Menu {
                Button(role: .destructive) { withAnimation(.snappy) { remove(item.id) } } label: { Label("Удалить", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + item.title))
        }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 64) } }
    }
}

/// Удалить проверку, счёт или размеры: пропадает сразу, «Отменить» возвращает; оплаченное потом лежит в «Удалённых».
@MainActor enum SavedRemoval {
    /// `now` — удалить насовсем: так, если запись ещё не легла на диск и возвращать нечего.
    static func remove(_ kind: SavedResultKind, _ id: UUID, title: String, now: () -> Void) {
        let key = kind.key(id), name = title == kind.title.tr ? title : kind.title.tr + " · " + title
        let kept = !UserDataPaths.paidFiles(.savedResult, key: key).isEmpty
        guard let files = UndoTrash.put(DeletionTarget(kind: .savedResult, key: key, title: name)) else { now(); return }
        DataDeletionCenter.announce()
        UndoCenter.shared.deleted(String(format: "«%@» удалено".tr, title), note: kept ? "Осталось в «Оплаченных»".tr : nil, files: [files]) {}
    }
}

/// «Цены от 12 мая · Воронеж»: купленное показываем, а обновить — по желанию, с ценой до запуска.
struct PriceAgeCard: View {
    let since: Date
    let city: String
    /// Сколько позиций уйдёт в новый поиск.
    let items: Int
    let refresh: () -> Void
    @EnvironmentObject private var store: AppStore
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "clock").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(verbatim: line).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if items > 0 { MaketLink(asking ? "Скрыть" : "Обновить", chevron: false) { withAnimation(.snappy) { asking.toggle() } } }
            }
            if asking, items > 0 {
                AIGateBox(.materialPrices, items: items, verb: "Обновить цены", blocked: store.projectCityOrNil == nil ? "Выберите город: цены ищем в нём" : nil,
                          secondary: true) { _ in
                    asking = false
                    refresh()
                }
            }
        }
        .padding(14).softCard()
    }

    private var line: String {
        let date = String(format: "Цены от %@".tr, since.formatted(date: .abbreviated, time: .omitted))
        return city.isEmpty ? date : date + " · " + city
    }
}

#if DEBUG
/// Готовые записи для снимков экранов (`tools/mac-shots.sh quote-result count-result photo-room-result`).
@MainActor enum FilesDemo {
    static func quote() -> UUID {
        var record = QuoteCheckRecord(object: AppStore.main().activeProjectID)
        let lines = [
            QuoteLine(name: "Штукатурка стен", kind: "work", unit: "м²", quantity: 46, price: 1_150),
            QuoteLine(name: "Грунтовка стен", kind: "work", unit: "м²", quantity: 46, price: 120),
            QuoteLine(name: "Грунтовка под штукатурку", kind: "work", unit: "м²", quantity: 46, price: 120),
            QuoteLine(name: "Стяжка", kind: "work", unit: "м²", quantity: 18, price: 1_100),
            QuoteLine(name: "Укладка паркета", kind: "work", unit: "м²", quantity: 18, price: 2_600),
            QuoteLine(name: "Покраска стен, 2 слоя", kind: "work", unit: "м²", quantity: 46, price: 560),
            QuoteLine(name: "Монтаж двери", kind: "work", unit: "шт", quantity: 1, price: 9_000),
            QuoteLine(name: "Уборка", kind: "work", unit: "раз", quantity: 1, price: 12_000)
        ]
        record.reading = QuoteReading(contractor: "Мастер Олег", total: lines.reduce(0) { $0 + $1.total }, lines: lines, possiblyMissing: ["Вывоз мусора", "Защита окон и дверей"])
        let usual: [String: Double] = ["Штукатурка стен": 780, "Грунтовка стен": 120, "Грунтовка под штукатурку": 120, "Стяжка": 1_050,
                                       "Укладка паркета": 1_450, "Покраска стен, 2 слоя": 540, "Монтаж двери": 8_800]
        // Спрашиваем с самых дорогих строк, поэтому и отвечаем в том же порядке.
        let batch = record.nextBatch()
        let rows = batch.map { ask -> MarketEstimateRow in
            let price = usual[ask.name]
            return MarketEstimateRow(name: ask.name, kind: ask.kind, unit: ask.unit, quantity: ask.quantity, low: price.map { $0 * 0.85 }, typical: price,
                                     high: price.map { $0 * 1.2 }, example: nil, sources: nil, missing: price == nil ? true : nil)
        }
        record.merge(batch, MarketEstimate(city: "Воронеж", updatedAt: "", items: rows))
        if let page = sheet("Смета. Мастер Олег", lines).jpegData(compressionQuality: 0.85), SavedResults.write(page, name: "page-1.jpg", .quote, record.id) { record.pages = ["page-1.jpg"] }
        SavedResults.save(record)
        return record.id
    }

    /// Та же смета «на бумаге»: на снимке приложение само находит и красит дорогие строки.
    private static func sheet(_ title: String, _ lines: [QuoteLine]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1100), format: format).image { context in
            UIColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1100))
            func write(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor(white: 0.12, alpha: 1)])
            }
            write(title, 80, 70, 48)
            for (index, line) in lines.enumerated() {
                let y = CGFloat(190 + index * 96)
                write(line.name, 80, y, 32)
                write(CalculationEngine.format(line.quantity) + " " + line.unit, 640, y, 32)
                write(CalculationEngine.format(line.price), 800, y, 32)
                write(CalculationEngine.format(line.total), 980, y, 32)
            }
        }
    }

    static func count() -> UUID {
        let id = UUID(), part = UUID()
        var marks: [Double] = []
        for row in 0..<6 { for column in 0..<9 { marks += [0.1 + Double(column) * 0.1, 0.18 + Double(row) * 0.13] } }
        if let photo = DemoRenders.image("carousel-pile")?.jpegData(compressionQuality: 0.85) {
            _ = SavedResults.write(photo, name: CountPart.photoName(part), .count, id)
        }
        let doubts = Array(marks.suffix(4))
        marks.removeLast(4)
        let saved = PhotoCountRecord.Part(id: part, photo: CountPart.photoName(part), marks: marks, doubts: doubts, counted: true)
        SavedResults.save(PhotoCountRecord(id: id, object: AppStore.main().activeProjectID, material: .pipe, detectedName: "Трубы",
                                           sizes: .init(diameter: "57", length: "6", price: "260", shell: "3,5", ordered: "56"), parts: [saved]))
        return id
    }

    static func sizes() -> UUID {
        var record = RoomSizesRecord(object: AppStore.main().activeProjectID)
        record.fill(PhotoRoomReading(room: "Гостиная", length: 5.2, width: 3.6, height: 2.7, windows: 1, doors: 1))
        SavedResults.save(record)
        return record.id
    }
}
#endif

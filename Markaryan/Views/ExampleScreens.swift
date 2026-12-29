import SwiftUI

// MARK: - Готовые экраны примера
// Функции, которым у себя нужны камера, ИИ или сервер. Где у экрана есть показ с готовым ответом — он сам; где нет — короткая страница, на
// которой результат можно потрогать.

@MainActor enum ExampleScreens {
    /// nil — у места обычный экран: он работает на данных дома.
    static func view(_ place: AppPlace) -> AnyView? {
        switch place {
        case .planPhoto: return AnyView(ExamplePlan())
        case .roomByPhotos: return AnyView(PhotoRoomView(open: ExampleAnswers.sizes()))
        case .item3D: return AnyView(PhotoModelView(item: PhotoScanStore.sampleItem()))
        case .pile: return AnyView(PileView(shot: ExampleAnswers.pile, bill: PileBill(isOn: true, ordered: 5, price: 1_800, line: "Песок речной 5 м³ 1 800 9 000")))
        case .designPhoto: return AnyView(ExamplePictures(title: "Дизайн по фото", set: .styles))
        case .tryFinish: return AnyView(FinishTryOnView(initialSource: UIImage(named: "room-clean"), autoTryOn: true))
        case .movie: return AnyView(ReelMakerView(demo: true))
        case .facade: return AnyView(FacadeView(demo: true))
        case .houseOutside: return AnyView(ExampleOutside())
        case .parcel: return AnyView(ParcelView(demo: .make("parcel")))
        case .networks, .networksRoom: return AnyView(EngineeringScreen(demo: DemoContent.apartment().rooms, demoKind: .house))
        case .drawings, .drawingsRoom: return AnyView(DrawingSetView(source: .apartment(DemoContent.villa(), house: true), objectName: DemoVilla.name.tr))
        case .quoteCheck: return AnyView(QuoteCheckView(open: ExampleAnswers.quote()))
        case .estimateDocs: return AnyView(DocEstimateResultView(result: .pinesPreview))
        case .comparePrices: return AnyView(ExampleRows(title: "Сравнить цены мастеров", head: "Плитка в ванной", rows: ExampleAnswers.bids))
        case .scanReceipt: return AnyView(ReceiptScreen(demo: ExampleAnswers.receipt, shop: "Строймаркет"))
        case .shopping: return AnyView(ShoppingListView(demo: ExampleAnswers.shopping))
        case .compareShops: return AnyView(ShopCompareView(demo: .make("shops")))
        case .barcode: return AnyView(ExampleRows(title: "Штрихкод", head: "Навели — и сразу ясно", rows: ExampleAnswers.codes))
        case .countPhoto: return AnyView(PhotoCountView(open: ExampleAnswers.count()))
        case .findMaster: return AnyView(ExampleRows(title: "Найти мастера", head: "Плиточники рядом", rows: ExampleAnswers.masters))
        case .comparePlan: return AnyView(AsBuiltCheckView(design: AsBuiltSamples.design, asBuilt: AsBuiltSamples.asBuilt, isSample: true))
        case .nika: return AnyView(ExampleTalk())
        case .files: return AnyView(ExamplePhotos())
        case .wallLens: return AnyView(ExampleLens())
        case .proposal: return AnyView(ExampleProposal())
        case .whoSees: return AnyView(ExampleRows(title: "Кто видит объект", head: "Каждый видит своё", rows: ExampleAnswers.people))
        default: return nil
        }
    }
}

// MARK: - Готовые ответы

@MainActor enum ExampleAnswers {
    /// Смета мастера, проверенная по рынку: штукатурка и паркет дороже обычного.
    static func quote() -> UUID {
        var record = QuoteCheckRecord(id: ExampleData.quote, object: ExampleData.id)
        let lines: [(String, String, Double, Double, Double?)] = [
            ("Штукатурка стен", "м²", 46, 1_150, 780), ("Грунтовка стен", "м²", 46, 120, 120), ("Стяжка", "м²", 18, 1_100, 1_050),
            ("Укладка паркета", "м²", 18, 2_600, 1_450), ("Покраска стен, 2 слоя", "м²", 46, 560, 540), ("Монтаж двери", "шт", 1, 9_000, 8_800),
        ]
        let read = lines.map { QuoteLine(name: $0.0.tr, kind: "work", unit: $0.1, quantity: $0.2, price: $0.3) }
        record.reading = QuoteReading(contractor: "Мастер Олег", total: read.reduce(0) { $0 + $1.total }, lines: read, possiblyMissing: ["Вывоз мусора".tr, "Защита окон и дверей".tr])
        let usual = Dictionary(uniqueKeysWithValues: lines.map { ($0.0.tr, $0.4) })
        let batch = record.nextBatch()
        record.merge(batch, MarketEstimate(city: "Москва", updatedAt: "", items: batch.map { ask in
            let price = usual[ask.name] ?? nil
            return MarketEstimateRow(name: ask.name, kind: ask.kind, unit: ask.unit, quantity: ask.quantity, low: price.map { $0 * 0.85 }, typical: price, high: price.map { $0 * 1.2 },
                                     example: nil, sources: nil, missing: price == nil ? true : nil)
        }))
        if let page = QuotePaper.draw("Смета. Мастер Олег".tr, read).jpegData(compressionQuality: 0.85), SavedResults.write(page, name: "page-1.jpg", .quote, record.id) { record.pages = ["page-1.jpg"] }
        SavedResults.save(record)
        return record.id
    }

    /// Штабель труб: 52 точно, 2 под вопросом — сквозь них видно двор.
    static func count() -> UUID {
        let id = ExampleData.count, part = ExampleData.id(610)
        var marks: [Double] = [], doubts: [Double] = []
        for (row, y) in [0.141, 0.289, 0.434, 0.579, 0.721, 0.864].enumerated() {
            let left = 0.1133 + Double(row) * 0.0018, right = 0.8844 - Double(row) * 0.0011
            for column in 0..<9 {
                let spot = [left + (right - left) * Double(column) / 8, y]
                if row < 2, column == 4 { doubts += spot } else { marks += spot }
            }
        }
        if let photo = DemoRenders.image("pipes")?.jpegData(compressionQuality: 0.85) { _ = SavedResults.write(photo, name: CountPart.photoName(part), .count, id) }
        SavedResults.save(PhotoCountRecord(id: id, object: ExampleData.id, material: .pipe, detectedName: "Трубы".tr, sizes: .init(diameter: "57", length: "6", price: "260", shell: "3,5", ordered: "56"),
                                           parts: [.init(id: part, photo: CountPart.photoName(part), marks: marks, doubts: doubts, counted: true)]))
        return id
    }

    static func sizes() -> UUID {
        var record = RoomSizesRecord(id: ExampleData.sizes, object: ExampleData.id)
        record.fill(PhotoRoomReading(room: "Спальня".tr, length: 4.2, width: 3.6, height: 2.7, windows: 1, doors: 1))
        SavedResults.save(record)
        return record.id
    }

    static var pile: PileCount {
        let ring = (0..<24).map { P2(x: 2.1 * cos(Double($0) / 12 * .pi), z: 2 * sin(Double($0) / 12 * .pi)) }
        return .shot(toe: ring, volume: 4.2, height: 1.3, pit: false) ?? .start(.round)
    }

    static var shopping: ShoppingList {
        var list = ShoppingList.sample(projectKey: ExampleData.id.uuidString)
        list.title = DemoVilla.name.tr
        return list
    }

    static let receipt = [ReceiptItem(name: "Плитка настенная", sum: 3_160, count: 2, unit: "уп"), ReceiptItem(name: "Плиточный клей 25 кг", sum: 1_220, count: 2, unit: "шт"),
                          ReceiptItem(name: "Шоколад", sum: 118)]

    static let bids = [ExampleRow(symbol: "checkmark.seal.fill", title: "Николай", note: "6 дней, гарантия 2 года. Всё по списку", value: "119 030 ₽", good: true),
                       ExampleRow(symbol: "exclamationmark.triangle.fill", title: "Рашид", note: "Дешевле всех, но без затирки и вывоза мусора", value: "67 800 ₽"),
                       ExampleRow(symbol: "person.fill", title: "Ильдар", note: "5 дней, гарантия год", value: "146 980 ₽")]
    static let codes = [ExampleRow(symbol: "checkmark.circle.fill", title: "Плиточный клей", note: "Ваш, нужно 5 мешков. В «Базе» дешевле на 90 ₽", value: "700 ₽", good: true),
                        ExampleRow(symbol: "xmark.circle.fill", title: "Клей для обоев", note: "Такого в вашем списке нет", value: ""),
                        ExampleRow(symbol: "exclamationmark.triangle.fill", title: "Гипсовый клей", note: "Для ванной не подойдёт: боится воды", value: "")]
    static let masters = [ExampleRow(symbol: "phone.fill", title: "Рустам", note: "Плитка, 12 лет. Свободен с понедельника", value: "2 400 ₽/м²", good: true),
                          ExampleRow(symbol: "phone.fill", title: "Николай", note: "Плитка и затирка, есть фото работ", value: "2 500 ₽/м²"),
                          ExampleRow(symbol: "phone.fill", title: "Ильдар", note: "Большой формат, мозаика", value: "2 900 ₽/м²"),
                          ExampleRow(symbol: "phone.fill", title: "Сергей", note: "Санузлы под ключ", value: "3 100 ₽/м²"),
                          ExampleRow(symbol: "paperplane.fill", title: "Задание готово", note: "21 м² стен, 5,7 м² пола, фото и план", value: "")]
    static let people = [ExampleRow(symbol: "crown.fill", title: "Вы", note: "Всё и можете закрыть любой доступ", value: "", good: true),
                         ExampleRow(symbol: "heart.fill", title: "Мария", note: "Всё, кроме ваших чеков", value: "вчера"),
                         ExampleRow(symbol: "hammer.fill", title: "Олег", note: "План, дела и замечания. Денег не видит", value: "сегодня")]
}

/// Смета мастера «на бумаге»: приложение само находит и красит дорогие строки.
enum QuotePaper {
    static func draw(_ title: String, _ lines: [QuoteLine]) -> UIImage {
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
                write(CalculationEngine.format(line.quantity) + " " + line.unit, 560, y, 32)
                write(CalculationEngine.format(line.price), 710, y, 32)
                write(CalculationEngine.format(line.total), 860, y, 32)
            }
        }
    }
}

// MARK: - Короткие страницы

/// Бумажный план, а под ним — комнаты, которые из него вышли: каждая открывается.
private struct ExamplePlan: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Color.clear.frame(height: 230).overlay { Image("home-plan").resizable().scaledToFill() }.clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(alignment: .bottomLeading) { MaketTag("Лист, который сняли", kind: .photo).padding(12) }
                    .accessibilityHidden(true)
                SectionHeader("Что получилось")
                MaketActionGroup {
                    let rooms = store.floorPlans.filter { ($0.level ?? 0) == 0 }
                    ForEach(rooms) { room in
                        PlaceRow(.room(room.id, .dims), "square.split.bottomrightquarter", room.name, "", value: Units.area(room.area), last: room.id == rooms.last?.id)
                    }
                }
                MaketButton(title: "Весь дом на плане", icon: "square.grid.2x2", primary: false, fill: true) { open(.objectMap) }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 32)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("План по фото")
    }
}

/// Картинки одна поверх другой: круглый образец справа меняет комнату.
private struct ExamplePictures: View {
    let title: String
    let set: StorySet

    var body: some View {
        StoryPictures(set: set, active: true) {}
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            .padding(.horizontal, 12).padding(.bottom, 12)
            .background(Theme.background.ignoresSafeArea())
            .pageTitle(title)
    }
}

/// «Дом в соснах» снаружи: тот же, что внутри.
private struct ExampleOutside: View {
    @State private var house: HouseResult?

    var body: some View {
        Group {
            if let house { HouseTwinEntry(result: house) } else { ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity).screenBackground() }
        }
        .task { house = await StudioHouseSource.demoHouse() ?? DemoContent.house() }
    }
}

/// Лупа по стене гостиной: внутри круга — кабель и трубы с фото до отделки.
private struct ExampleLens: View {
    var body: some View {
        WallLensDemo(active: true, lowest: 0.84)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            .overlay(alignment: .bottom) { MaketTag("Ведите лупу пальцем", kind: .photo).padding(18) }
            .padding(.horizontal, 12).padding(.bottom, 12)
            .background(Theme.background.ignoresSafeArea())
            .pageTitle("Что внутри стены")
    }
}

/// Предложение, как его видит заказчик.
private struct ExampleProposal: View {
    private var maker: ProposalProfile {
        var out = ProposalProfile()
        (out.company, out.phone) = ("Мастер Олег".tr, "+7 900 000-00-01")
        return out
    }
    private var details: ProposalDetails {
        var out = ProposalDetails(number: "7")
        (out.client, out.address) = ("Мария".tr, "посёлок Сосновый, 14".tr)
        return out
    }

    var body: some View {
        ScrollView {
            ProposalPaper(result: .pinesPreview, details: details, profile: maker, logo: nil)
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 32)
                .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("Предложение заказчику")
    }
}

/// Спросили Нику — ответила.
private struct ExampleTalk: View {
    var body: some View {
        StoryTalk(clip: "home-nika", lines: StoryTalk.nika, active: true)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
            .padding(.horizontal, 12).padding(.bottom, 12)
            .background(Theme.background.ignoresSafeArea())
            .pageTitle("Ника")
    }
}

struct ExampleRow: Identifiable, Sendable {
    let symbol: String
    /// Русские ключи.
    let title: String, note: String, value: String
    var good = false
    var id: String { title }
}

/// Список готовых ответов: нажали строку — она раскрылась крупно.
private struct ExampleRows: View {
    let title: String
    let head: String
    let rows: [ExampleRow]
    @State private var picked: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(head.tr).maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                ForEach(rows) { row in
                    let on = picked == row.id
                    Button { Haptics.selection(); withAnimation(.snappy) { picked = on ? nil : row.id } } label: { card(row, on: on) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 32)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle(title)
        .onAppear { picked = picked ?? rows.first?.id }
    }

    private func card(_ row: ExampleRow, on: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: row.symbol).font(.title3.weight(.semibold)).foregroundStyle(row.good ? Theme.onAccent : Theme.ink)
                .frame(width: 46, height: 46).background(row.good ? Theme.fill : Theme.panelRaised, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(row.value.tr).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(row.good ? Theme.accent : Theme.ink)
                }
                Text(verbatim: row.note.tr.held).font(on ? .body : .subheadline).foregroundStyle(on ? Theme.ink : Theme.muted)
                    .lineLimit(on ? nil : 1).fixedSize(horizontal: false, vertical: on)
            }
            .multilineTextAlignment(.leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Фото дома: ищутся по слову на них и под ними.
private struct ExamplePhotos: View {
    @EnvironmentObject private var store: AppStore
    @State private var query = ""
    @State private var opened: ProjectPhoto?

    private var found: [ProjectPhoto] {
        let word = query.trimmingCharacters(in: .whitespaces)
        return word.isEmpty ? store.projectPhotos : store.projectPhotos.filter { $0.caption.tr.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted).accessibilityHidden(true)
                    TextField("Например, трубы", text: $query).font(.body).foregroundStyle(Theme.ink).submitLabel(.search).autocorrectionDisabled()
                }
                .padding(.horizontal, 15).frame(minHeight: 52).fieldSurface()
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(found) { photo in
                        Button { Haptics.tap(); opened = photo } label: { tile(photo) }.buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                if found.isEmpty { Text("Ничего не нашлось").font(.body).foregroundStyle(Theme.muted) }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 32)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .screenBackground()
        .pageTitle("Фото и файлы")
        .fullScreenCover(item: $opened) { MaketPhotoViewer(photoID: $0.id, among: found.map(\.id)) }
    }

    private func tile(_ photo: ProjectPhoto) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.frame(height: 130)
                .overlay { if let url = store.projectPhotoURL(photo), let image = UIImage(contentsOfFile: url.path) { Image(uiImage: image).resizable().scaledToFill() } }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            Text(photo.caption.tr).font(.subheadline).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

import SwiftUI
import PhotosUI
import PDFKit
import UniformTypeIdentifiers

// MARK: - Проверка сметы подрядчика: фото или PDF чужой сметы → сверка с рынком, переплата, чего не хватает

struct QuoteLine: Codable, Identifiable, Hashable {
    var name: String
    var kind: String
    var unit: String
    var quantity: Double
    var price: Double
    var id: String { name + "|" + unit }
    var total: Double { quantity * price }
}

struct QuoteReading: Codable {
    var contractor: String?
    var total: Double?
    var lines: [QuoteLine]
    var possiblyMissing: [String]?
    var notes: String?
}

/// Вердикт по строке: цена подрядчика против рынка города.
struct QuoteVerdict: Identifiable {
    enum Level { case over, fair, cheap, unknown }
    let line: QuoteLine
    let market: MarketEstimateRow?
    var id: String { line.id }
    var marketUnit: Double? { (market?.hasPrice == true) ? market?.typical : nil }
    var level: Level {
        guard let typical = marketUnit, typical > 0, line.price > 0 else { return .unknown }
        let high = market?.high ?? typical * 1.2, low = market?.low ?? typical * 0.85
        if line.price > high * 1.1 { return .over }
        if line.price < low * 0.75 { return .cheap }
        return .fair
    }
    /// Сколько переплата по строке против обычной цены рынка.
    var overpay: Double { level == .over ? max(0, (line.price - (marketUnit ?? line.price)) * line.quantity) : 0 }
    var percent: Int { guard let m = marketUnit, m > 0 else { return 0 }; return Int(((line.price / m) - 1) * 100) }
}

struct QuoteCheckView: View {
    @EnvironmentObject private var store: AppStore
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var pages: [UIImage] = []
    @State private var importingPDF = false
    @State private var stage: String?
    @State private var error: String?
    @State private var reading: QuoteReading?
    @State private var verdicts: [QuoteVerdict] = []
    /// Прочитанная смета этих страниц: сверка с рынком может не удаться отдельно.
    @State private var kept: (pages: [UIImage], reading: QuoteReading)?
    @State private var city = ""

    private var quoteTotal: Double { reading?.total ?? verdicts.reduce(0) { $0 + $1.line.total } }
    private var marketTotal: Double { verdicts.reduce(0) { $0 + (($1.marketUnit ?? $1.line.price) * $1.line.quantity) } }
    private var overpay: Double { verdicts.reduce(0) { $0 + $1.overpay } }
    /// Строки, для которых нашлась цена рынка.
    private var checkedCount: Int { verdicts.filter { $0.level != .unknown }.count }

    private var stepIndex: Int {
        if reading != nil { return 2 }
        return pages.isEmpty ? 0 : 1
    }
    private var stepHint: String {
        switch stepIndex {
        case 0: return "сфотографируйте смету подрядчика или загрузите PDF"
        case 1: return "нажмите «Проверить смету» — сверим цены с рынком вашего города"
        default: return "красным отмечены завышенные строки — обсудите их с подрядчиком"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                KillerHeader(symbol: "checkmark.shield.fill", palette: .blue, kicker: "ПРОВЕРКА СМЕТЫ", title: "Не переплачивайте подрядчику",
                             text: "Сфотографируйте смету или загрузите PDF. Сверим каждую строку с ценами вашего города — со ссылками на предложения — и покажем, где завышено и что забыли.")

                StepsBar(steps: ["Смета подрядчика", "Проверка цен", "Результат"], current: stepIndex, hint: stepHint)
                if reading == nil { inputCard }
                if let stage {
                    HStack(spacing: 10) { ProgressView(); Text(stage).font(.subheadline).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity).padding(14)
                }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                if let reading { resultView(reading) }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Проверка сметы").navigationBarTitleDisplayMode(.inline).featureIntro(.quoteCheck)
        .onChange(of: pickerItems) { _, items in Task { await loadPhotos(items) } }
        .fileImporter(isPresented: $importingPDF, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result { loadPDF(url) }
        }
    }

    /// Откуда взять смету — строки с пояснением; после выбора страниц — что получится, цена и главная кнопка.
    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !pages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pages.indices, id: \.self) { i in
                            Image(uiImage: pages[i]).resizable().scaledToFill().frame(width: 80, height: 110).clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(alignment: .topTrailing) {
                                    Button { if pages.indices.contains(i) { pages.remove(at: i) } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.onAccent, Theme.danger).tapArea(14) }.padding(3)
                                        .accessibilityLabel("Убрать страницу")
                                }
                        }
                    }
                }
            }
            MaketActionGroup {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 4, matching: .images) {
                    MaketActionRowLabel(symbol: "camera.fill", title: pages.isEmpty ? "Фото сметы" : "Добавить страницы",
                                        detail: "до 4 страниц — ровно и при хорошем свете", palette: .blue, separator: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketActionRow(symbol: "doc.fill", title: "Файл PDF", detail: "возьмём первые 4 страницы", palette: .teal) {
                    importingPDF = true
                }
            }
            QuoteCheckOutcome()
            PrimaryButton(title: "Проверить смету", icon: "checkmark.shield") { Task { await check() } }
                .disabled(pages.isEmpty || stage != nil)
                .maketDisabled(pages.isEmpty ? "Сначала добавьте фото или PDF сметы" : nil, dims: false)
        }
        .padding(16).softCard(radius: 20)
    }

    @ViewBuilder private func resultView(_ reading: QuoteReading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(reading.contractor.map { "СМЕТА · \($0.uppercased())" } ?? "СМЕТА ПОДРЯДЧИКА").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            HStack {
                PlanStat(value: CalculationEngine.money(quoteTotal), title: "У подрядчика")
                PlanStat(value: CalculationEngine.money(marketTotal), title: "По рынку \(city)")
            }
            if overpay > 0 {
                Label("Переплата ≈ \(CalculationEngine.money(overpay)) (\(Int(overpay / max(1, quoteTotal) * 100)) %) — по \(verdicts.filter { $0.level == .over }.count) позициям", systemImage: "exclamationmark.octagon.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
            } else if checkedCount == 0 {
                Label("Рыночных цен по этим строкам не нашли — сравнить не с чем", systemImage: "questionmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            } else {
                Label("Цены в рынке — переплаты не нашли", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success)
            }
            if checkedCount > 0, checkedCount < verdicts.count {
                Text(String(format: "Сверено с рынком строк: %lld из %lld".tr, checkedCount, verdicts.count)).font(.caption).foregroundStyle(Theme.muted)
            }
            let cheap = verdicts.filter { $0.level == .cheap }.count
            if cheap > 0 { Label("Подозрительно дёшево: \(cheap) поз. — уточните, что входит (материалы, вывоз, гарантия)", systemImage: "questionmark.circle.fill").font(.caption).foregroundStyle(Theme.gold) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)

        ForEach(verdicts.sorted { $0.overpay > $1.overpay }) { v in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Text(v.line.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    badge(v)
                }
                Text("\(CalculationEngine.format(v.line.quantity)) \(v.line.unit) × \(CalculationEngine.money(v.line.price))" + (v.marketUnit.map { " · рынок \(CalculationEngine.money($0))" } ?? ""))
                    .font(.caption).foregroundStyle(Theme.muted)
                if v.overpay > 0 { Text("Переплата \(CalculationEngine.money(v.overpay))").font(.caption.weight(.semibold)).foregroundStyle(Theme.danger) }
                PriceSourceLinks(sources: v.market?.sources ?? [], hasPrice: v.marketUnit != nil)
            }
            .padding(14).panelCard(16)
        }

        if let missing = reading.possiblyMissing, !missing.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("ВОЗМОЖНО, ЗАБЫЛИ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                ForEach(missing, id: \.self) { Label($0, systemImage: "plus.circle").font(.footnote) }
                Text("Спросите подрядчика: входит ли это в цену или будет доплатой потом.").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).panelCard(16)
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("Что дальше").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            MaketActionGroup {
                ShareLink(item: report(reading)) {
                    MaketActionRowLabel(symbol: "square.and.arrow.up", title: "Отправить разбор подрядчику",
                                        detail: "завышенные строки со ссылками на цены — повод обсудить скидку", palette: .green,
                                        separator: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketActionRow(symbol: "arrow.counterclockwise", title: "Проверить другую смету",
                               detail: "этот разбор закроется — сначала отправьте его", palette: .blue) {
                    self.reading = nil; verdicts = []; pages = []; pickerItems = []
                }
            }
        }
        Text("Сверка — ориентир по открытым предложениям магазинов и мастеров. Цена бригады зависит от сложности, сроков и гарантии.").font(.caption2).foregroundStyle(Theme.muted)
    }

    private func badge(_ v: QuoteVerdict) -> some View {
        let (text, color): (String, Color) = switch v.level {
        case .over: ("+\(v.percent) %", Theme.danger)
        case .fair: ("в рынке", Theme.success)
        case .cheap: ("\(v.percent) %", Theme.gold)
        case .unknown: ("нет данных", Theme.muted)
        }
        return Text(text.tr).font(.caption2.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.14), in: Capsule()).foregroundStyle(color)
    }

    private func report(_ reading: QuoteReading) -> String {
        var out = ["ПРОВЕРКА СМЕТЫ\(reading.contractor.map { " · " + $0 } ?? "")",
                   "У подрядчика: \(CalculationEngine.money(quoteTotal)) · по рынку (\(city)): \(CalculationEngine.money(marketTotal))",
                   overpay > 0 ? "Переплата ≈ \(CalculationEngine.money(overpay))" : "Переплаты не нашли", ""]
        for v in verdicts.sorted(by: { $0.overpay > $1.overpay }) {
            let mark = v.level == .over ? "▲ +\(v.percent) %" : v.level == .cheap ? "▼ \(v.percent) %" : v.level == .fair ? "✓" : "?"
            out.append("\(mark) \(v.line.name): \(CalculationEngine.money(v.line.price))/\(v.line.unit)" + (v.marketUnit.map { ", рынок \(CalculationEngine.money($0))" } ?? "") + (v.market?.sources?.first.map { " — \($0.url)" } ?? ""))
        }
        if let missing = reading.possiblyMissing, !missing.isEmpty { out += ["", "Возможно, забыли:"] + missing.map { "• " + $0 } }
        out += ["", Brand.shareFooter]
        return out.joined(separator: "\n")
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        var loaded: [UIImage] = []
        for item in items { if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { loaded.append(image) } }
        pages = Array((pages + loaded).prefix(4))
        // Выбор сбрасываем: «Добавить страницы» не добавит прежние ещё раз.
        if !items.isEmpty { pickerItems = [] }
    }

    private func loadPDF(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: url) else { error = "Не получилось открыть PDF."; return }
        var images: [UIImage] = []
        for index in 0..<min(4, document.pageCount) {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let scale = 1600 / max(bounds.width, bounds.height)
            images.append(page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox))
        }
        pages = Array((pages + images).prefix(4))
    }

    private func check() async {
        guard let base = AIServerConfig.baseURL, let market = AIServerConfig.marketURL else { error = "Проверка работает через сервер приложения."; return }
        error = nil
        city = store.projectCity
        stage = "Читаем смету…".tr
        defer { stage = nil }
        let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{
          "contractor":{"type":"string"},
          "total":{"type":"number"},
          "lines":{"type":"array","items":{"type":"object","properties":{
            "name":{"type":"string"},"kind":{"type":"string","enum":["work","material"]},
            "unit":{"type":"string"},"quantity":{"type":"number"},"price":{"type":"number"}},
            "required":["name","kind","unit","quantity","price"]}},
          "possiblyMissing":{"type":"array","items":{"type":"string"}},
          "notes":{"type":"string"}},"required":["lines","possiblyMissing"]}
        """#.utf8))) as? [String: Any] ?? [:]
        let system = """
        Ты — опытный сметчик. На фото — смета или коммерческое предложение подрядчика (ремонт, стройка). Перепиши каждую строку:
        название работы или материала, вид (work/material), единицу (м², м, шт, м³, т, компл.), количество и цену за единицу в рублях.
        Если указана только сумма — цена = сумма / количество. Итог сметы — в total, название фирмы — в contractor.
        В possiblyMissing перечисли 3–8 обычных для такого объёма работ позиций, которых нет в смете (грунтовка, вывоз мусора, расходники, демонтаж…).
        Ничего не выдумывай: нечитаемую строку пропусти. Ответ — на языке пользователя.
        """
        do {
            // Чтение оплачено, а сверка цен не удалась — «повторить» сверяет уже прочитанное и второй раз за чтение не платит.
            let parsed: QuoteReading
            if let kept, kept.pages == pages {
                parsed = kept.reading
            } else {
                var turns = pages.map { ClaudeTurn(role: .user, text: "Страница сметы", image: $0) }
                turns.append(ClaudeTurn(role: .user, text: "Перепиши смету по схеме."))
                let data = try await ServerAIClient(base: base).structured(system: system, turns: turns, toolName: "quote", toolDescription: "Строки сметы подрядчика", schema: schema, maxTokens: 8000)
                parsed = try JSONDecoder().decode(QuoteReading.self, from: data)
                if !parsed.lines.isEmpty { kept = (pages, parsed) }
            }
            guard !parsed.lines.isEmpty else { error = "Не нашли строк сметы на фото — снимите ровнее и ближе."; return }
            let count = parsed.lines.count
            stage = AppLanguage.isRussian
                ? "Сверяем \(count) \(ShoppingText.plural(count, "позицию", "позиции", "позиций")) с рынком \(city)…"
                : String(format: "Сверяем %lld позиций с рынком %@…".tr, count, city)
            let items = parsed.lines.prefix(40).map { MarketEstimateRequestItem(name: $0.name, kind: $0.kind, unit: $0.unit, quantity: $0.quantity) }
            let estimate = try await ServerAIClient(base: market).priceEstimate(city: city, items: Array(items))
            verdicts = parsed.lines.map { line in
                QuoteVerdict(line: line, market: estimate.items.first { $0.name.lowercased() == line.name.lowercased() } ?? estimate.items.first { $0.name.lowercased().hasPrefix(String(line.name.lowercased().prefix(18))) })
            }
            reading = parsed
            Haptics.success()
            store.track("quote_check")
        } catch {
            self.error = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Проверка сметы")
        }
    }
}

// MARK: - Чек → в бюджет: фото чека, сумма сама в факт нужной статьи

struct ReceiptReading: Codable {
    var store: String?
    var date: String?
    var total: Double
    var items: [Item]?
    var category: String?
    struct Item: Codable, Hashable { var name: String; var sum: Double }
}

struct ReceiptScanView: View {
    /// Чек к оплате этапа договора: этап уже отмечен оплаченным — чек только прикладывается, без второй траты; ещё нет — чек
    /// и отмечает оплату.
    var payment: PaymentStage? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var showCamera = false
    @State private var reading: ReceiptReading?
    @State private var category = ""
    @State private var busy = false
    @State private var error: String?
    @State private var added = false
    /// Сумма к записи: ИИ мог ошибиться в цифре — человек правит её до добавления.
    @State private var totalText = ""
    /// Последняя запись — для «Отменить»: статья, сумма, создана ли статья заново, запись дневника.
    @State private var last: (itemID: String, amount: Double, created: Bool, diary: UUID?)?
    /// QR кассового чека на фото (сумма, дата, ФН, ФД, ФП) — читается бесплатно, без ИИ.
    @State private var fiscal: FiscalQR?
    /// Запись чека в объекте — для «Отменить».
    @State private var lastReceipt: UUID?
    /// Оплату этапа отметил этот чек — «Отменить» снимет и отметку.
    @State private var markedPayment = false

    private var amount: Double? {
        let clean = totalText.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." }
        guard let value = Double(clean), value > 0, value < 100_000_000 else { return nil }
        return value
    }

    /// Чек возврата (в QR признак «2»): деньги вернули — сумма вычитается из потраченного.
    private var isRefund: Bool { fiscal?.kind == 2 }

    private var stepIndex: Int {
        if photo == nil { return 0 }
        return reading == nil ? 1 : 2
    }
    private var stepHint: String {
        switch stepIndex {
        case 0: return "снимите чек целиком, чтобы была видна итоговая сумма"
        case 1: return "нажмите «Прочитать чек» — ИИ найдёт магазин и сумму"
        default: return "проверьте сумму, выберите статью и добавьте в «Потрачено»"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                KillerHeader(symbol: "receipt.fill", palette: .orange, kicker: "ЧЕК → В БЮДЖЕТ", title: "Фото чека — и трата записана",
                             text: "Сфотографируйте чек из магазина — сумма сама попадёт в «Потрачено» нужной статьи бюджета объекта. Перерасход будет виден сразу.")
                StepsBar(steps: ["Фото чека", "Чтение чека", "В бюджет"], current: stepIndex, hint: stepHint)
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Theme.cardShadow, radius: 14, y: 8)
                        .frame(maxWidth: .infinity)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                if !added {
                    HStack(spacing: 10) {
                        Button { showCamera = true } label: { SecondaryActionLabel(title: photo == nil ? "Снять чек" : "Переснять", icon: "camera.fill") }
                        PhotosPicker(selection: $pickerItem, matching: .images) { SecondaryActionLabel(title: "Из фото", icon: "photo") }
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                if photo == nil { receiptPriceInfo }
                if busy { HStack(spacing: 10) { ProgressView(); Text("Читаем чек…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity) }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                if let reading { resultCard(reading) }
                if reading == nil && photo != nil && !busy {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("QR‑кода на чеке не нашли — прочитаем фото ИИ: магазин, сумму и покупки. Сумму проверите до записи.")
                            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        ReceiptAIPriceNote()
                    }
                    PrimaryButton(title: "Прочитать чек", icon: "text.viewfinder") { Task { await read() } }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Чек → в бюджет").navigationBarTitleDisplayMode(.inline).featureIntro(.receipt)
        .onChange(of: pickerItem) { _, item in Task { if let data = try? await item?.loadTransferable(type: Data.self) { photo = UIImage(data: data); reading = nil; added = false } } }
        .fullScreenCover(isPresented: $showCamera) { CameraCaptureView(image: $photo).ignoresSafeArea() }
        .onChange(of: photo) { _, image in
            reading = nil; added = false; fiscal = nil
            if let image { Task { await readQR(image) } }
        }
    }

    /// До фото: что будет с чеком и сколько стоит — с QR бесплатно, без QR читает ИИ.
    private var receiptPriceInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Чек с QR‑кодом — бесплатно: сумму и дату возьмём из кода", systemImage: "qrcode")
                .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Label("Без QR‑кода чек прочитает ИИ — магазин, сумму и покупки", systemImage: "text.viewfinder")
                .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            ReceiptAIPriceNote()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).panelCard(16)
    }

    private func resultCard(_ r: ReceiptReading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text((r.store ?? "ЧЕК").uppercased() + (r.date.map { " · \($0)" } ?? "")).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("Сумма", text: $totalText).keyboardType(.decimalPad)
                    .font(.system(.title, design: .default, weight: .bold)).monospacedDigit()
                    .disabled(added)
                Text(CalculationEngine.currencySymbol).font(.title2.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            if let fiscal {
                Label(String(format: "QR чека: ФН %@ · ФД %@ · ФП %@".tr, fiscal.fn, fiscal.fd, fiscal.fp), systemImage: "qrcode")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(2)
            }
            if let amount, abs(amount - r.total) >= 0.5 {
                Text("ИИ прочитал \(CalculationEngine.money(r.total)) — записываем вашу сумму").font(.caption).foregroundStyle(Theme.muted)
            }
            ForEach((r.items ?? []).prefix(8), id: \.self) { item in
                HStack { Text(item.name.tr).font(.caption).lineLimit(1); Spacer(); Text(CalculationEngine.money(item.sum)).font(.caption.monospacedDigit()) }
            }
            if payment != nil {
                Text("Чек к оплате этапа: сумма попадёт в «Потрачено» один раз, как оплата этапа.").font(.caption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Куда записать").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                Picker("Статья бюджета", selection: $category) {
                    ForEach(store.budgetItems.map(\.title), id: \.self) { Text($0.tr).tag($0) }
                }
                .pickerStyle(.menu)
                .disabled(added)
            }
            if added {
                Label(payment != nil ? "Чек приложен к оплате".tr
                      : isRefund ? String(format: "Возврат учтён в «%@»".tr, category.tr)
                      : String(format: "Добавлено в «%@» · %@".tr, category.tr, store.projectDisplayName), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success).font(.subheadline.weight(.semibold))
                MaketNextSteps([
                    MaketNextStep(symbol: "checkmark", title: "Готово", detail: "трата уже видна в «Деньги» → «Потрачено»") { dismiss() },
                    MaketNextStep(symbol: "camera.fill", title: "Снять ещё чек", detail: "следующая покупка — так же быстро") { showCamera = true }
                ])
                MaketActionGroup {
                    MaketActionRow(symbol: "arrow.uturn.backward", title: "Отменить запись",
                                   detail: "сумма уйдёт из статьи, фото чека удалим", destructive: true, chevron: false) { undo() }
                }
            } else {
                if isRefund, payment == nil {
                    Label("Это чек возврата — сумма вычтется из статьи.", systemImage: "arrow.uturn.backward.circle").font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                let reason = refusal
                PrimaryButton(title: payment != nil ? "Приложить к оплате" : isRefund ? "Вычесть из «Потрачено»" : "Добавить в «Потрачено»",
                              icon: isRefund && payment == nil ? "minus.circle" : "plus.circle") { add(r) }
                    .disabled(reason != nil)
                    .maketDisabled(reason, dims: false)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
    }

    /// Почему чек нельзя записать: нет суммы, возврат прикладывают к оплате или такой чек (ФН, ФД, ФП) в объекте уже есть.
    private var refusal: String? {
        if let fiscal {
            if fiscal.kind == 2, payment != nil { return "Это чек возврата — к оплате этапа он не подходит" }
            if !fiscal.fd.isEmpty, store.objectMoney.receipts.contains(where: { $0.fn == fiscal.fn && $0.fd == fiscal.fd && $0.fp == fiscal.fp }) {
                return "Этот чек уже записан в объекте"
            }
        }
        return amount == nil ? "Впишите сумму с чека — тогда можно записать" : nil
    }

    /// Дата, прочитанная ИИ: «ДД.ММ.ГГГГ».
    private static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd.MM.yyyy"
        guard let date = formatter.date(from: String(text.trimmingCharacters(in: .whitespaces).prefix(10))), date <= Date(),
              date > Date().addingTimeInterval(-10 * 365 * 86_400) else { return nil }
        return date
    }

    private func add(_ r: ReceiptReading) {
        guard let amount, !added, refusal == nil else { return }
        let sum = isRefund ? -amount.rounded() : amount.rounded()
        let itemID: String, created: Bool
        /// На сколько изменилась статья (возврат не уводит её ниже нуля) — столько вернёт «Отменить». Чек к оплате этапа
        /// статью не трогает: сумму записывает сама оплата.
        var applied = max(sum, 0)
        if let payment {
            itemID = ProjectWorkspace.paymentBudgetID(payment); created = false
            markedPayment = store.paymentPaid(payment) == nil
            if markedPayment { store.markPaymentPaid(payment, amount: sum) }
            applied = 0
        } else if let i = store.budgetItems.firstIndex(where: { $0.title == category }) {
            let before = store.budgetItems[i].actual
            store.budgetItems[i].actual = max(0, before + sum)
            applied = store.budgetItems[i].actual - before
            itemID = store.budgetItems[i].id; created = false
        } else {
            var item = ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: category.isEmpty ? "Отделка" : category)
            item.actual = applied
            store.budgetItems.append(item)
            itemID = item.id; created = true
        }
        let shop = ["Чек".tr, r.store ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        store.addDiary(shop + ": " + CalculationEngine.money(sum) + " → «" + (payment?.title ?? category).tr + "»")
        // Фото чека и его данные — в объект («Деньги» → «Чеки»).
        let photoID = photo.flatMap { try? store.addProjectPhoto($0, caption: "Чек".tr + " · " + CalculationEngine.money(sum), roomID: nil, wall: nil, hidden: nil) }
        let record = ReceiptRecord(photoID: photoID, total: sum, date: fiscal?.date ?? Self.date(r.date) ?? Date(), storeName: r.store ?? "",
                                   fn: fiscal?.fn ?? "", fd: fiscal?.fd ?? "", fp: fiscal?.fp ?? "", budgetItemID: itemID)
        store.updateMoney { $0.receipts.append(record) }
        lastReceipt = record.id
        last = (itemID, applied, created, store.diary.first?.id)
        added = true
        Haptics.success()
    }

    /// Отменить запись чека: сумма уходит из статьи (новая пустая статья удаляется), запись дневника — тоже.
    private func undo() {
        guard let last else { return }
        if markedPayment, let payment { store.unmarkPaymentPaid(payment) }
        markedPayment = false
        if let i = store.budgetItems.firstIndex(where: { $0.id == last.itemID }) {
            store.budgetItems[i].actual = max(0, store.budgetItems[i].actual - last.amount)
            if last.created, store.budgetItems[i].actual == 0, store.budgetItems[i].planned == 0 { store.budgetItems.remove(at: i) }
        }
        if let diary = last.diary { store.diary.removeAll { $0.id == diary } }
        if let photoID = lastReceipt.flatMap({ id in store.objectMoney.receipts.first { $0.id == id }?.photoID }),
           let index = store.projectPhotos.firstIndex(where: { $0.id == photoID }) {
            store.deleteProjectPhotos(at: IndexSet(integer: index))
        }
        if let receipt = lastReceipt { store.updateMoney { $0.receipts.removeAll { $0.id == receipt } } }
        lastReceipt = nil
        self.last = nil
        added = false
        Haptics.tap()
    }

    /// QR кассового чека: нашли — сумма и дата готовы без ИИ (ФН, ФД и ФП — в чек объекта).
    private func readQR(_ image: UIImage) async {
        guard let qr = await FiscalQRReader.read(image), photo === image else { return }
        fiscal = qr
        reading = ReceiptReading(store: nil, date: qr.date?.formatted(date: .numeric, time: .omitted), total: qr.sum, items: nil, category: nil)
        totalText = Int(exactly: qr.sum).map(String.init) ?? String(format: "%.2f", qr.sum)
        if category.isEmpty { category = store.budgetItems.first?.title ?? "Отделка" }
        Haptics.success()
    }

    private func read() async {
        guard let base = AIServerConfig.baseURL, let photo else { error = "Чтение чеков работает через сервер приложения."; return }
        busy = true; error = nil
        defer { busy = false }
        let titles = store.budgetItems.map(\.title).joined(separator: ", ")
        let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{"store":{"type":"string"},"date":{"type":"string"},"total":{"type":"number"},
          "category":{"type":"string"},
          "items":{"type":"array","items":{"type":"object","properties":{"name":{"type":"string"},"sum":{"type":"number"}},"required":["name","sum"]}}},
          "required":["total"]}
        """#.utf8))) as? [String: Any] ?? [:]
        let system = "На фото — кассовый чек или накладная строительного магазина. Верни магазин, дату (ДД.ММ.ГГГГ), итоговую сумму в рублях, позиции с суммами и одну статью бюджета из списка, к которой относится покупка: \(titles)."
        do {
            let data = try await ServerAIClient(base: base).structured(system: system, turns: [ClaudeTurn(role: .user, text: "Прочитай чек.", image: photo)], toolName: "receipt", toolDescription: "Данные чека", schema: schema, maxTokens: 3000)
            let r = try JSONDecoder().decode(ReceiptReading.self, from: data)
            guard r.total > 0, r.total.isFinite, r.total < 1e12 else { error = "Не нашли итог на чеке — снимите ровнее, чтобы была видна сумма."; return }
            reading = r
            totalText = Int(exactly: r.total).map(String.init) ?? String(format: "%.2f", r.total)
            category = store.budgetItems.first { $0.title == r.category }?.title ?? store.budgetItems.first?.title ?? "Отделка"
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Ремонт по фото: без лидара — размеры комнаты по снимку, дальше материалы, цены и визуализация

struct PhotoRoomReading: Codable {
    var room: String?
    var length: Double
    var width: Double
    var height: Double
    var windows: Int?
    var doors: Int?
    var confidence: String?
    var notes: String?
}

struct PhotoRoomView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var photos: [UIImage]
    @State private var reading: PhotoRoomReading?
    @State private var length = ""
    @State private var width = ""
    @State private var height = ""
    @State private var name = "Комната"
    @State private var busy = false
    @State private var error: String?

    init(initialPhotos: [UIImage] = []) { _photos = State(initialValue: initialPhotos) }

    private var stepIndex: Int {
        if photos.isEmpty { return 0 }
        return reading == nil ? 1 : 2
    }
    private var stepHint: String {
        switch stepIndex {
        case 0: return "выберите 1–3 фото комнаты из угла: пол, потолок и дверь в кадре"
        case 1: return "нажмите «Оценить размеры» — ИИ прикинет длину, ширину и высоту"
        default: return "поправьте цифры и нажмите «Создать комнату и посчитать»"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                KillerHeader(symbol: "camera.aperture", palette: .violet, kicker: "РАЗМЕРЫ ПО ФОТО", title: "Нет iPhone Pro? Размеры по фото",
                             text: "Нет iPhone Pro — не беда. Сфотографируйте комнату из угла (1–3 фото, чтобы были видны пол, потолок и дверь). ИИ оценит размеры по двери и потолку, вы поправите цифры — и получите материалы, цены и визуализацию.")
                StepsBar(steps: ["Фото комнаты", "Размеры", "Комната и смета"], current: stepIndex, hint: stepHint)
                if !photos.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(photos.indices, id: \.self) { Image(uiImage: photos[$0]).resizable().scaledToFill().frame(width: 110, height: 140).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)) } }
                    }
                }
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 3, matching: .images) { SecondaryActionLabel(title: photos.isEmpty ? "Выбрать фото комнаты" : "Другие фото", icon: "photo.on.rectangle") }
                    .buttonStyle(PremiumPressStyle())
                if photos.isEmpty {
                    HStack(spacing: 6) {
                        Text("Оценка размеров ИИ").font(.caption).foregroundStyle(Theme.muted)
                        HubPriceCaption(kind: "vision")
                    }
                }
                if busy { HStack(spacing: 10) { ProgressView(); Text("Оцениваем размеры…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity) }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                if reading == nil && !photos.isEmpty && !busy {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Получите длину, ширину и высоту комнаты, число окон и дверей. Цифры можно поправить до создания комнаты.")
                            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        PaidNote(kind: "vision")
                    }
                    PrimaryButton(title: "Оценить размеры", icon: "ruler") { Task { await read() } }
                }
                if let reading { sizesCard(reading) }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Размеры по фото").navigationBarTitleDisplayMode(.inline).featureIntro(.photoRoom)
        .onChange(of: pickerItems) { _, items in
            Task {
                var loaded: [UIImage] = []
                for item in items { if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { loaded.append(image) } }
                photos = loaded; reading = nil
            }
        }
    }

    private func sizesCard(_ r: PhotoRoomReading) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("РАЗМЕРЫ ПО ФОТО").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            TextField("Название", text: $name).padding(10).fieldSurface(12)
            HStack(spacing: 10) {
                field("Длина, м", $length); field("Ширина, м", $width); field("Высота, м", $height)
            }
            Text("Окон: \(r.windows ?? 0) · дверей: \(r.doors ?? 1)" + (r.confidence.map { " · точность: \($0)" } ?? "")).font(.caption).foregroundStyle(Theme.muted)
            if let notes = r.notes, !notes.isEmpty { Text(notes).font(.caption).foregroundStyle(Theme.muted) }
            Label("Это оценка ±5–10 %. Для точной закупки измерьте рулеткой одну стену и поправьте цифру.", systemImage: "ruler").font(.caption).foregroundStyle(Theme.gold)
            Text("Дальше: откроем новую комнату — там материалы, цены и визуализация.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Создать комнату и посчитать", icon: "arrow.right.circle") { create() }
                .disabled(sizesInvalid)
                .maketDisabled(sizesInvalid ? "Проверьте цифры: длина и ширина — от 0,8 м, высота — от 1,8 до 8 м" : nil, dims: false)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 20)
    }

    private var sizesInvalid: Bool { value(length) < 0.8 || value(width) < 0.8 || value(height) < 1.8 || value(height) > 8 }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.caption2).foregroundStyle(Theme.muted)
            TextField("0", text: text).keyboardType(.decimalPad).font(.headline.monospacedDigit())
                .padding(10).fieldSurface(12)
        }
    }

    private func value(_ text: String) -> Double { CalculationEngine.parse(text) ?? 0 }

    private func create() {
        let l = Float(value(length)), w = Float(value(width))
        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(l, 0, 0), SIMD3(l, 0, w), SIMD3(0, 0, w)]
        guard let plan = FloorPlanBuilder.fromContour(points, name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "Комната" : name, ceilingHeight: value(height)) else { return }
        // Размеры — оценка по фото: в «Обмере» комната ждёт проверки рулеткой.
        MaketMeasureLog.set(.photo, for: plan.id)
        store.floorPlans.append(plan)
        store.track("photo_room_created")
        Haptics.success()
        store.planToOpen = plan.id
        store.tab = 2
        dismiss()
    }

    private func read() async {
        guard let base = AIServerConfig.baseURL else { error = "Работает через сервер приложения."; return }
        busy = true; error = nil
        defer { busy = false }
        let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{"room":{"type":"string"},"length":{"type":"number"},"width":{"type":"number"},"height":{"type":"number"},
          "windows":{"type":"integer"},"doors":{"type":"integer"},"confidence":{"type":"string"},"notes":{"type":"string"}},
          "required":["length","width","height"]}
        """#.utf8))) as? [String: Any] ?? [:]
        let system = """
        Ты — замерщик. По фото комнаты оцени её размеры в метрах: длину (большая сторона), ширину и высоту потолка.
        Опоры масштаба: межкомнатная дверь 2,0–2,1 м высотой и 0,8 м шириной, розетка 0,3 м от пола, подоконник 0,8–0,9 м,
        плитка 60×60 или 30×30 см, ламинат — доска 19–20 см шириной, типовой потолок 2,5–2,8 м. Сосчитай окна и двери.
        room — тип помещения по‑русски (кухня, санузел, спальня…). confidence — «высокая», «средняя» или «низкая». notes — что мешало, одним предложением.
        """
        do {
            var turns = photos.map { ClaudeTurn(role: .user, text: "Фото комнаты", image: $0) }
            turns.append(ClaudeTurn(role: .user, text: "Оцени размеры комнаты."))
            let data = try await ServerAIClient(base: base).structured(system: system, turns: turns, toolName: "room_size", toolDescription: "Размеры комнаты по фото", schema: schema, maxTokens: 2000)
            let r = try JSONDecoder().decode(PhotoRoomReading.self, from: data)
            reading = r
            length = CalculationEngine.format((r.length * 10).rounded() / 10)
            width = CalculationEngine.format((r.width * 10).rounded() / 10)
            height = CalculationEngine.format((r.height * 100).rounded() / 100)
            if let room = r.room, !room.isEmpty { name = room.prefix(1).uppercased() + room.dropFirst() }
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Проверка сметы до запуска: что получится и сколько стоит — чтение страниц ИИ и сверка с ценами города.
private struct QuoteCheckOutcome: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Что получите").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                point("list.bullet.rectangle", "Каждую строку сметы — с ценой рынка вашего города")
                point("exclamationmark.octagon", "Где завышено и на сколько рублей")
                point("plus.circle", "Что подрядчик мог забыть включить")
            }
            Divider()
            Text("Сколько стоит").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            priceLine("Прочитать смету (ИИ)", kind: "vision")
            priceLine("Сверить с ценами города", kind: "priceEstimate25")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(16)
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote).foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func priceLine(_ title: LocalizedStringKey, kind: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.footnote).foregroundStyle(Theme.muted)
            Spacer(minLength: 6)
            HubPriceCaption(kind: kind)
        }
    }
}

/// Шапка экрана функции: объёмная плитка, надпись капсом, крупный заголовок и польза — на белой карточке.
private struct KillerHeader: View {
    let symbol: String
    let palette: IconPalette
    let kicker: String
    let title: String
    let text: String
    @State private var bounce = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                GradientIconTile(symbol, palette: palette, size: 52)
                    .symbolEffect(.bounce, value: bounce)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kicker.tr).font(.caption.weight(.heavy)).tracking(1.1).foregroundStyle(palette.deep)
                    Text(title.tr).font(.title3.weight(.heavy)).tracking(-0.5).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(text.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: Theme.Radius.card)
        .onAppear { bounce.toggle() }
    }
}

/// Цена чтения чека без QR — до запуска. С QR чек читается бесплатно.
struct ReceiptAIPriceNote: View {
    @ObservedObject private var billing = BillingCenter.shared
    /// TODO: серверная цена чека без QR (`credits(for: "receipt")`); пока её нет — 3 кредита, как решил дизайнер.
    static let fallbackCredits = 3

    var body: some View {
        if billing.credits(for: "receipt") != nil || billing.credits(for: "vision") != nil {
            PaidNote(kind: billing.credits(for: "receipt") != nil ? "receipt" : "vision")
        } else {
            HStack(spacing: 6) {
                Text("Стоит").font(.caption).foregroundStyle(Theme.muted)
                CreditTag(credits: Self.fallbackCredits)
            }
        }
    }
}

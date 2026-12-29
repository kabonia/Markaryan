import SwiftUI
import UIKit
import Vision

// MARK: - «Чек сам разложился»: строки с комнатой и статьёй, пачка чеков на одном снимке
// Буквы читает сам iPhone, бесплатно; верим, только когда строки сходятся с суммой (Core/ReceiptText.swift). Экран — ReceiptScreen.swift.

/// Чтение снимка на самом iPhone: все QR‑коды и строки чеков.
enum ReceiptEyes {
    /// Прочитанный чек: код, итог и покупки (пусто — строки не сошлись с суммой).
    struct Paper: Identifiable {
        let id = UUID()
        var qr: FiscalQR?
        var total: Double
        var date: Date?
        var store = ""
        var items: [ReceiptItem] = []
        var category: String?
        /// Где на снимке; nil — читал ИИ.
        var box: CGRect?
        var isRefund: Bool { qr?.kind == 2 }
    }

    /// Все коды чеков на снимке.
    static func codes(_ image: UIImage) async -> [ReceiptBatch.Code] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) { () -> [ReceiptBatch.Code] in
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            try? VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:]).perform([request])
            return (request.results ?? []).compactMap { found in
                found.payloadStringValue.flatMap(FiscalQR.parse).map { ReceiptBatch.Code(qr: $0, box: found.boundingBox) }
            }
        }.value
    }

    /// Строки чека в этой части снимка (доли, начало — внизу слева); nil — весь снимок.
    static func rows(_ image: UIImage, in part: CGRect? = nil) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) { () -> [String] in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["ru-RU", "en-US"]
            // Слова на чеке сокращают: «исправлять» их нельзя.
            request.usesLanguageCorrection = false
            if let part { request.regionOfInterest = part.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
            try? VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:]).perform([request])
            let pieces = (request.results ?? []).compactMap { line in line.topCandidates(1).first.map { ReceiptText.Piece(text: $0.string, box: line.boundingBox) } }
            return ReceiptText.rows(pieces)
        }.value
    }

    /// Магазин с чека: знакомая сеть в первых строках; незнакомый не угадываем — его впишут.
    static func store(_ rows: [String]) -> String {
        rows.prefix(8).lazy.compactMap { row in ShopNames.shop(row).flatMap { shop in ShopNames.siteToAsk(shop) == nil ? nil : shop.title } }.first ?? ""
    }

    /// Чек без кода: итог — строкой «ИТОГ», и покупки обязаны с ним сойтись. nil — прочитать не вышло.
    static func paper(_ image: UIImage) async -> Paper? {
        let rows = await rows(image)
        guard let total = ReceiptText.total(rows), let items = ReceiptText.items(rows, total: total) else { return nil }
        return Paper(total: total, store: store(rows), items: items)
    }

    /// Пачка: у каждого кода — своя бумажка на снимке.
    static func papers(_ image: UIImage, _ codes: [ReceiptBatch.Code], all: [ReceiptBatch.Code]) async -> [Paper] {
        let boxes = ReceiptBatch.papers(all.map(\.box))
        var out: [Paper] = []
        for code in codes {
            let part = all.firstIndex(of: code).map { boxes[$0] }
            let rows = await rows(image, in: part)
            out.append(Paper(qr: code.qr, total: code.qr.sum, date: code.qr.date, store: store(rows), items: ReceiptText.items(rows, total: code.qr.sum) ?? [], box: code.box))
        }
        return out
    }
}

// MARK: - Строки чека: куда легла каждая

/// «Клей плиточный — Ванная · Отделка»: место подобрано само, касание — поменять. Галочка снята — «не в ремонт».
struct ReceiptPlacesCard: View {
    @EnvironmentObject private var store: AppStore
    let items: [ReceiptItem]
    @Binding var places: [ReceiptPlace]
    /// Снятые строки; nil — чек возврата, снимать нечего.
    let skipped: Binding<Set<Int>>?
    /// Статья для строк, которых не поняли.
    let rest: String
    /// Строки, которые стоит проверить: сумма не сошлась с итогом.
    var doubts: Set<Int> = []
    @State private var showsAll = false
    private static let short = 8

    var body: some View {
        let count = showsAll || doubts.contains { $0 >= Self.short } ? items.count : min(items.count, Self.short)
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in row(index, separator: index + 1 < count || items.count > count) }
            if items.count > count {
                MaketLink("Все покупки", chevron: false) { withAnimation(.snappy) { showsAll = true } }.frame(maxWidth: .infinity, minHeight: 48)
            }
        }
        .padding(.horizontal, 14).softCard()
    }

    private func isOn(_ index: Int) -> Bool { skipped?.wrappedValue.contains(index) != true }

    private func row(_ index: Int, separator: Bool) -> some View {
        let item = items[index], on = isOn(index)
        return HStack(alignment: .top, spacing: 10) {
            if skipped != nil, items.count > 1 {
                Button { toggle(index) } label: { MaketCheckMark(on: on).frame(width: 36, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: item.name + ", " + (on ? "в ремонт" : "не в ремонт").tr))
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: item.name).font(.callout.weight(.semibold)).foregroundStyle(on ? Theme.ink : Theme.muted)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: CalculationEngine.money(item.sum)).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(on ? Theme.ink : Theme.muted)
                        .strikethrough(!on).lineLimit(1).fixedSize()
                }
                .padding(.top, 11)
                if on, doubts.contains(index) { Text("проверьте сумму").font(.footnote.weight(.semibold)).foregroundStyle(Theme.warning) }
                if on { placeMenu(index) } else { Text("не в ремонт").font(.footnote).foregroundStyle(Theme.muted).frame(minHeight: 32) }
            }
        }
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) { if separator { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    private func placeMenu(_ index: Int) -> some View {
        let place = places.indices.contains(index) ? places[index] : ReceiptPlace()
        let title = PurchaseArticle.builtIn.contains(place.article ?? rest) ? (place.article ?? rest).tr : place.article ?? rest
        let room = place.room.flatMap { id in store.floorPlans.first { $0.id == id }?.name }
        let words = [room, title].compactMap { $0 }.joined(separator: " · ")
        return Menu {
            Picker("Комната", selection: Binding(get: { place.room }, set: { set(index, \.room, $0) })) {
                Text("Весь объект").tag(UUID?.none)
                ForEach(store.floorPlans) { Text(verbatim: $0.name).tag(UUID?.some($0.id)) }
            }
            Picker("Статья расходов", selection: Binding(get: { place.article ?? rest }, set: { set(index, \.article, $0) })) {
                ForEach(titles(place), id: \.self) { Text(verbatim: PurchaseArticle.builtIn.contains($0) ? $0.tr : $0).tag($0) }
            }
        } label: {
            HStack(spacing: 5) {
                if items[index].looksPersonal { Text("это в ремонт?").foregroundStyle(Theme.warning) }
                Text(verbatim: words).foregroundStyle(Theme.muted)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
        }
        .accessibilityHint(Text("Поменять комнату или статью"))
    }

    private func titles(_ place: ReceiptPlace) -> [String] {
        let own = store.articleChoices().map(\.title)
        return own + [place.article, rest].compactMap { $0 }.reduce(into: []) { if !own.contains($1), !$0.contains($1) { $0.append($1) } }
    }

    private func set<T>(_ index: Int, _ key: WritableKeyPath<ReceiptPlace, T>, _ value: T) {
        guard places.indices.contains(index) else { return }
        places[index][keyPath: key] = value
        Haptics.selection()
    }

    private func toggle(_ index: Int) {
        guard let skipped else { return }
        Haptics.selection()
        var next = skipped.wrappedValue
        if next.contains(index) { next.remove(index) } else if next.count + 1 < items.count { next.insert(index) }
        skipped.wrappedValue = next
    }
}

// MARK: - Пачка чеков

/// «Чеков найдено: 7 · повтор убран»: каждый строкой, снять галочку — не записывать. Внизу экрана — «Записать все».
struct ReceiptBatchCard: View {
    let papers: [ReceiptEyes.Paper]
    let repeats: Int
    let recorded: Int
    @Binding var skipped: Set<UUID>
    /// Статья для чеков, на которых покупки не прочитались.
    let rest: String
    let restChoices: [String]
    let chooseRest: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: String(format: "Чеков найдено: %lld".tr, papers.count + repeats + recorded)).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if !gone.isEmpty { Text(verbatim: gone).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success) }
            }
            VStack(spacing: 0) {
                ForEach(papers) { paper in row(paper, separator: paper.id != papers.last?.id) }
            }
            .padding(.horizontal, 14).softCard()
            if papers.contains(where: { $0.items.isEmpty }) { restRow }
        }
    }

    private var gone: String {
        [repeats > 0 ? String(format: "повторов убрано: %lld".tr, repeats) : "", recorded > 0 ? String(format: "уже записаны раньше: %lld".tr, recorded) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func row(_ paper: ReceiptEyes.Paper, separator: Bool) -> some View {
        let on = !skipped.contains(paper.id)
        let title = paper.store.isEmpty ? (paper.items.isEmpty ? "Чек".tr : AppStore.purchaseText(paper.items.map(\.name))) : paper.store
        let about = [paper.date.map { $0.moneyDay } ?? "", paper.items.isEmpty ? "" : String(format: "покупок: %lld".tr, paper.items.count), paper.isRefund ? "возврат".tr : ""].filter { !$0.isEmpty }
        return Button {
            Haptics.selection()
            if on { skipped.insert(paper.id) } else { skipped.remove(paper.id) }
        } label: {
            HStack(spacing: 12) {
                MaketCheckMark(on: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.callout.weight(.semibold)).foregroundStyle(on ? Theme.ink : Theme.muted).lineLimit(2)
                    if !about.isEmpty { Text(verbatim: about.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.muted) }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: CalculationEngine.money(paper.isRefund ? -paper.total : paper.total)).font(.callout.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(on ? Theme.ink : Theme.muted).strikethrough(!on).lineLimit(1).fixedSize()
            }
            .padding(.vertical, 10).frame(minHeight: 56)
            .overlay(alignment: .bottom) { if separator { Rectangle().fill(Theme.hairline).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var restRow: some View {
        Menu {
            ForEach(restChoices, id: \.self) { title in Button(shown(title)) { chooseRest(title) } }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: String(format: "Где покупки не прочитались — в «%@»".tr, shown(rest))).multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
    }

    private func shown(_ title: String) -> String { PurchaseArticle.builtIn.contains(title) ? title.tr : title }
}

/// Рамки найденных чеков поверх снимка.
struct ReceiptBoxes: View {
    let boxes: [CGRect]

    var body: some View {
        GeometryReader { frame in
            ForEach(boxes.indices, id: \.self) { index in
                let box = boxes[index]
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.sceneAccent, lineWidth: 2.5)
                    .frame(width: box.width * frame.size.width, height: box.height * frame.size.height)
                    .position(x: box.midX * frame.size.width, y: (1 - box.midY) * frame.size.height)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

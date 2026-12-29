import SwiftUI

// MARK: - «Чеки»: список, поиск и сам чек
// Чек находят по магазину, товару или сумме — номеров ФН и ФД на экране нет. Счёт и подписи — Core/MoneyLedger+App.swift.

struct ReceiptsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""

    /// Меньше восьми чеков видно и так.
    private static let searchFrom = 8

    var body: some View {
        let rows = store.receiptRows
        let found = query.trimmingCharacters(in: .whitespaces).isEmpty ? rows : rows.filter { $0.receipt.matches(query) }
        MoneyPage("Чеки", subtitle: rows.isEmpty ? store.projectDisplayName : CalculationEngine.money(store.objectMoney.receiptsTotal)) {
            if rows.isEmpty {
                MaketEmptyState(clip: "receipt", title: "Чеков пока нет", text: "Снимите чек из магазина — сумма сама попадёт в «Потрачено».")
            } else {
                if rows.count >= Self.searchFrom { search }
                if found.isEmpty {
                    MaketEmptyState.nothingFound(query)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) { ForEach(found) { paper($0) } }
                    if found.contains(where: { $0.recorded == 0 && $0.receipt.stageID == nil }) {
                        Label { Text("С точкой — ещё не записан в «Потрачено»") } icon: { Circle().fill(Theme.fill).frame(width: 7, height: 7) }
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                MaketActionGroup { PlaceRow(.warranties, "checkmark.shield", "Гарантии", "чек не потеряется", last: true) }
            }
        }
        .maketPinned {
            PrimaryButton(title: "Снять чек", icon: "camera") { open(.scanReceipt) }
            HStack(spacing: 8) {
                Text("С QR‑кодом — бесплатно, без него прочитает ИИ").font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HubPriceCaption(kind: "vision")
            }
        }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.body.weight(.semibold)).foregroundStyle(Theme.muted).accessibilityHidden(true)
            TextField("Поиск по чекам", text: $query).font(.body).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.body).foregroundStyle(Theme.faint).frame(width: 44, height: 44) }
                    .accessibilityLabel(Text("Очистить"))
            }
        }
        .padding(.leading, 14).frame(minHeight: 50)
        .fieldSurface(14)
    }

    /// На телефоне три бумажки в ряд, с крупным шрифтом — две.
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: typeSize >= .xxLarge ? 150 : 100), spacing: 10, alignment: .top)] }

    /// Чек — бумажкой: снимок, под ним сумма. Не записан в «Потрачено» — с жёлтой точкой.
    private func paper(_ row: ReceiptRow) -> some View {
        let loose = row.recorded == 0 && row.receipt.stageID == nil
        return NavigationLink { ReceiptPage(id: row.id) } label: {
            VStack(alignment: .leading, spacing: 7) {
                VStack(spacing: 0) {
                    Color.clear.aspectRatio(0.98, contentMode: .fit)
                        .overlay {
                            if row.receipt.photoID != nil { ProjectPhotoByID(id: row.receipt.photoID, maxPixel: 420) } else { ReceiptLines() }
                        }
                        .clipped()
                    Text(verbatim: CalculationEngine.money(row.receipt.total)).maketFont(16, .bold, relativeTo: .callout, digits: true).foregroundStyle(Theme.rgb(0x1B1C1F))
                        .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.vertical, 8)
                }
                .background(Theme.rgb(0xF7F3E9))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 14, bottomTrailingRadius: 14, topTrailingRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if loose { Circle().fill(Theme.fill).frame(width: 7, height: 7).accessibilityLabel(Text("не записан в «Потрачено»")) }
                        Text(verbatim: row.title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    }
                    Text(verbatim: row.date.formatted(.dateTime.day().month(.abbreviated))).font(.footnote).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: row.subtitle))
    }
}

/// Чек без снимка — строчками, как настоящий.
private struct ReceiptLines: View {
    var body: some View {
        GeometryReader { box in
            VStack(alignment: .leading, spacing: box.size.height * 0.075) {
                ForEach(Array([0.82, 0.6, 0.74, 0.48, 0.66].enumerated()), id: \.offset) { _, share in
                    Capsule().fill(Theme.rgb(0xD8D2C4)).frame(width: box.size.width * share * 0.86, height: 5)
                }
            }
            .padding(.leading, 10).padding(.top, 14)
        }
        .background(Theme.rgb(0xF7F3E9))
        .accessibilityHidden(true)
    }
}

// MARK: - Один чек

struct ReceiptPage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    let id: UUID
    @State private var shop = ""
    @State private var loaded = false
    @State private var viewing = false
    @State private var asksDelete = false
    @State private var filing = false
    @State private var sharing = false
    @State private var shared: [Any] = []

    var body: some View {
        if let row = store.receiptRows.first(where: { $0.id == id }) {
            page(row)
        } else {
            MaketEmptyState(symbol: "trash", title: "Чек удалён", page: true)
        }
    }

    private func isLoose(_ row: ReceiptRow) -> Bool { row.recorded == 0 && row.receipt.stageID == nil }

    private func page(_ row: ReceiptRow) -> some View {
        let receipt = row.receipt
        return MoneyPage("Чек", subtitle: row.date.formatted(.dateTime.day().month(.wide).year())) {
            Button { share(row) } label: { Label("Отправить", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { asksDelete = true } label: { Label("Удалить", systemImage: "trash") }
        } content: {
            photo(row)
            facts(row)
            ReceiptItemsCard(items: receipt.items)
            MarkBoughtRow(receipt: receipt)
            if let stage = receipt.stageID, store.paymentStages.contains(where: { $0.id == stage }) {
                MaketActionGroup { MaketActionRow(symbol: "banknote", title: "Открыть платёж", detail: "к нему приложен этот чек", clip: "pay") { open(.payment(stage)) } }
            }
        }
        .modifier(PinnedWhen(on: isLoose(row)) { PrimaryButton(title: "Записать в «Потрачено»", icon: "plus.circle") { filing = true } })
        .onAppear { if !loaded { loaded = true; shop = receipt.storeName } }
        .onDisappear { keep(receipt) }
        .fullScreenCover(isPresented: $viewing) { if let photo = receipt.photoID { MaketPhotoViewer(photoID: photo) } }
        .sheet(isPresented: $sharing) { ActivityShareSheet(items: shared) }
        .sheet(isPresented: $filing) { ReceiptFileSheet(receipt: receipt) }
        .confirmationDialog(receipt.stageID == nil && row.recorded != 0 ? "Убрать и сумму из «Потрачено»?" : "Удалить чек?", isPresented: $asksDelete, titleVisibility: .visible) {
            if receipt.stageID == nil, row.recorded != 0 {
                Button("Убрать чек и сумму", role: .destructive) { remove(keepSpend: false) }
            }
            Button("Убрать только чек", role: row.recorded == 0 ? .destructive : nil) { remove(keepSpend: true) }
        } message: {
            if receipt.stageID != nil { Text("Сумма платежа останется") }
        }
    }

    @ViewBuilder private func photo(_ row: ReceiptRow) -> some View {
        if let photo = row.receipt.photoID {
            let face = ProjectPhotoByID(id: photo, maxPixel: 1200, about: String(format: "чек за %@".tr, row.date.moneyDay))
                .frame(maxWidth: .infinity).frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            if store.projectPhotos.contains(where: { $0.id == photo }) {
                Button { viewing = true } label: { face }
                    .buttonStyle(PressScaleStyle(scale: 0.99))
                    .accessibilityLabel(Text("Фото чека"))
            } else {
                // Снимка на этом iPhone нет — внутри своя кнопка «Попросить прислать».
                face
            }
        }
    }

    private func facts(_ row: ReceiptRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: CalculationEngine.money(row.receipt.total)).maketFont(38, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.4).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            if row.receipt.total < 0 { Text("Возврат").captionStyle() }
            Text(verbatim: row.articles.isEmpty ? place(row) : row.articles.joined(separator: ", "))
                .font(.subheadline.weight(.semibold)).foregroundStyle(isLoose(row) ? Theme.warning : Theme.muted).padding(.bottom, 12)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Магазин или что купили").font(.subheadline).foregroundStyle(Theme.muted)
                TextField("Подпишите, чтобы найти через год", text: $shop).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).submitLabel(.done)
                    .onSubmit { keep(row.receipt) }
                    .accessibilityLabel(Text("Магазин или что купили"))
            }
            .padding(.vertical, 10).frame(minHeight: 64)
            if !row.receipt.what.isEmpty, row.receipt.items.isEmpty { Text(verbatim: row.receipt.what).captionStyle().padding(.bottom, 10) }
        }
        .padding(.horizontal, 16).padding(.top, 14).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func place(_ row: ReceiptRow) -> String {
        row.receipt.stageID == nil ? "Не записан в «Потрачено»".tr : "К платежу по договору".tr
    }

    /// Подпись сохраняется сама: по «Готово» на клавиатуре и когда ушли с экрана.
    private func keep(_ receipt: ReceiptRecord) {
        let clean = shop.trimmingCharacters(in: .whitespacesAndNewlines)
        guard loaded, let now = store.ledger.receipt(id), clean != now.storeName else { return }
        store.changeMoney { $0.describe(id, storeName: clean, what: now.what) }
    }

    private func remove(keepSpend: Bool) {
        loaded = false
        store.removeReceipt(id, keepSpend: keepSpend)
        dismiss()
    }

    private func share(_ row: ReceiptRow) {
        let text = [row.title, row.date.formatted(date: .abbreviated, time: .omitted), CalculationEngine.money(row.receipt.total)].joined(separator: " · ")
        var out: [Any] = [text]
        if let photo = store.projectPhotos.first(where: { $0.id == row.receipt.photoID }), let url = store.projectPhotoURL(photo) { out.insert(url, at: 0) }
        shared = out
        sharing = true
    }
}

/// Чек лежал незаписанным: выбрать статью — или приложить к покупке, которую уже записали без него.
private struct ReceiptFileSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let receipt: ReceiptRecord
    @State private var article: String?
    @State private var isSame = false
    @State private var isOther = false

    private var twin: SpendPurchase? { receipt.total > 0 ? store.recordedPurchase(total: receipt.total, date: receipt.date, items: receipt.items) : nil }

    private var target: MoneyLedger.ReceiptTarget? {
        if isSame, let twin { return .purchase(twin.id) }
        return article.map { .item($0) }
    }

    private var reason: String? {
        if twin != nil, !isSame, !isOther { return "Ответьте выше: та же покупка или другая" }
        return target == nil ? "Выберите статью" : nil
    }

    var body: some View {
        MaketFitSheet {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Куда записать")
                Text(verbatim: CalculationEngine.money(receipt.total)).maketFont(34, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.2).foregroundStyle(Theme.ink)
                if let twin { ReceiptTwinCard(twin: twin, isSame: $isSame, isOther: $isOther) }
                if twin == nil || isOther {
                    let words = receipt.items.isEmpty ? receipt.storeName + " " + receipt.what : receipt.items.map(\.name).joined(separator: " ")
                    ArticleChips(selected: $article, suggested: store.ledger.article(for: words))
                }
                MoneySaveBar(title: isSame ? "Приложить чек" : "Записать", reason: reason) { save() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private func save() {
        guard let target else { return }
        store.fileReceipt(receipt.id, to: target)
        Haptics.success()
        dismiss()
    }
}

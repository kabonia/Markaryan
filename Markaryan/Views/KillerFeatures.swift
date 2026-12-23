import SwiftUI
import PhotosUI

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
                KillerHeader(symbol: "doc.text.viewfinder", palette: .orange, kicker: "Чек → в бюджет", title: "Фото чека — и трата записана",
                             text: "Сфотографируйте чек из магазина — сумма сама попадёт в «Потрачено» нужной статьи бюджета объекта. Перерасход будет виден сразу.")
                StepsBar(steps: ["Фото чека", "Чтение чека", "В бюджет"], current: stepIndex, hint: stepHint)
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Theme.cardShadow, radius: 14, y: 8)
                        .frame(maxWidth: .infinity)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                if !added {
                    MaketButtonRow {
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
            Text((r.store ?? "Чек") + (r.date.map { " · \($0)" } ?? "")).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("Сумма", text: $totalText).keyboardType(.decimalPad)
                    .font(.system(.title, design: .default, weight: .bold)).monospacedDigit()
                    .disabled(added)
                Text(CalculationEngine.currencySymbol).font(.title2.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            if let fiscal {
                Label(String(format: "QR чека: ФН %@ · ФД %@ · ФП %@".tr, fiscal.fn, fiscal.fd, fiscal.fp), systemImage: "qrcode")
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(2)
            }
            if let amount, abs(amount - r.total) >= 0.5 {
                Text("ИИ прочитал \(CalculationEngine.money(r.total)) — записываем вашу сумму").font(.footnote).foregroundStyle(Theme.muted)
            }
            ForEach((r.items ?? []).prefix(8), id: \.self) { item in
                HStack { Text(item.name.tr).font(.footnote).lineLimit(1); Spacer(); Text(CalculationEngine.money(item.sum)).font(.footnote.monospacedDigit()) }
            }
            if payment != nil {
                Text("Чек к оплате этапа: сумма попадёт в «Потрачено» один раз, как оплата этапа.").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Куда записать").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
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
                    Text(kicker.tr).font(.footnote.weight(.heavy)).foregroundStyle(Theme.muted)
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
                Text("Стоит").font(.footnote).foregroundStyle(Theme.muted)
                CreditTag(credits: Self.fallbackCredits)
            }
        }
    }
}

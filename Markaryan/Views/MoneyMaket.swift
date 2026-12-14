import SwiftUI
import UIKit
import Vision
import UserNotifications

// MARK: - «Деньги» в стиле «Макет»: сводка, ближайший платёж, чеки, закупка по макету

// MARK: Напоминания об оплате

/// Локальные уведомления по этапам оплаты с датой: накануне в 10:00 и в день оплаты в 9:00.
enum PaymentReminders {
    static func ids(object: UUID, stage: UUID) -> [String] {
        ["payment-\(object.uuidString)-\(stage.uuidString)-eve", "payment-\(object.uuidString)-\(stage.uuidString)-day"]
    }

    /// Перепланировать напоминания объекта: старые снимаются, ставятся для этапов с датой и «напомнить».
    static func sync(object: UUID, name: String, stages: [PaymentStage], amounts: [Double]) {
        let center = UNUserNotificationCenter.current()
        let prefix = "payment-\(object.uuidString)-"
        center.getPendingNotificationRequests { pending in
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
            let wanted = stages.enumerated().filter { $0.element.remind && $0.element.due != nil }
            guard !wanted.isEmpty else { return }
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                guard granted else { return }
                let calendar = Calendar.current
                for (index, stage) in wanted {
                    guard let due = stage.due else { continue }
                    let amount = index < amounts.count && amounts[index] > 0 ? " — " + CalculationEngine.money(amounts[index]) : ""
                    let who = stage.payee.isEmpty ? "" : " · " + stage.payee
                    let ids = Self.ids(object: object, stage: stage.id)
                    let moments: [(String, Date?)] = [
                        (ids[0], calendar.date(bySettingHour: 10, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: -1, to: due) ?? due)),
                        (ids[1], calendar.date(bySettingHour: 9, minute: 0, second: 0, of: due))
                    ]
                    for (id, moment) in moments {
                        guard let moment, moment > Date() else { continue }
                        let content = UNMutableNotificationContent()
                        content.title = String(format: "Оплата: %@".tr, stage.title.tr)
                        content.body = name + who + amount
                        guard NotifyPrefs.configure(content, .payments, at: moment) else { continue }
                        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
                        center.add(UNNotificationRequest(identifier: id, content: content,
                                                         trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                    }
                }
            }
        }
    }
}

// MARK: Чтение QR чека

enum FiscalQRReader {
    /// Найти QR кассового чека на фото (Vision) и разобрать его.
    static func read(_ image: UIImage) async -> FiscalQR? {
        guard let cg = image.cgImage else { return nil }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) { () -> FiscalQR? in
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
            try? handler.perform([request])
            for result in request.results ?? [] {
                if let text = result.payloadStringValue, let qr = FiscalQR.parse(text) { return qr }
            }
            return nil
        }.value
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: Сводка «Деньги»

/// Верх вкладки «Деньги»: потрачено из сметы и идём ли по плану, разбивка по крупным статьям, четыре плитки
/// (смета, закупка, чеки, платежи) и «Ближайшее» — платежи по датам.
struct MoneyMaketHeader: View {
    @EnvironmentObject private var store: AppStore
    @State private var opened: PaymentStage?

    var body: some View {
        let planned = store.budgetPlanned
        let spent = store.budgetActual
        let over = planned > 0 && spent > planned
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Потрачено").font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    if planned > 0 {
                        MaketStatusPill(title: over ? "перерасход" : "укладываемся", status: over ? .problem : .done)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(spent > 0 ? LiveHomeMoney.short(spent) : "—").font(.largeTitle.weight(.heavy))
                        .foregroundStyle(over ? Theme.danger : Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                    if planned > 0 {
                        Text(String(format: "из %@".tr, LiveHomeMoney.short(planned))).font(.title3).foregroundStyle(Theme.muted)
                    }
                }
                if planned > 0 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.track)
                            Capsule().fill(over ? Theme.danger : Theme.accent)
                                .frame(width: proxy.size.width * CGFloat(min(spent / planned, 1)))
                        }
                    }
                    .frame(height: 10)
                    breakdown
                }
            }
            .padding(18).softCard(radius: 26)
            tiles
            nearest
        }
        .navigationDestination(item: $opened) { PaymentDetailView(stageID: $0.id) }
    }

    /// Три крупные статьи: потрачено из плана.
    private var breakdown: some View {
        let items = store.budgetItems.filter { $0.included && $0.planned > 0 }.sorted { $0.planned > $1.planned }.prefix(3)
        return HStack(alignment: .top, spacing: 12) {
            ForEach(Array(items)) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                    Text(LiveHomeMoney.short(item.actual)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.track)
                            Capsule().fill(item.actual > item.planned ? Theme.danger : Theme.accent.opacity(0.7))
                                .frame(width: proxy.size.width * CGFloat(min(item.actual / item.planned, 1)))
                        }
                    }
                    .frame(height: 5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 4)
    }

    private var tiles: some View {
        let stages = store.paymentStages
        let paid = stages.filter { store.paymentPaid($0) != nil }.count
        let list = store.activeProjectID.flatMap { ShoppingListStore().load($0.uuidString) }
        let bought = list?.items.filter { $0.status == .bought }.count ?? 0
        return HStack(spacing: 8) {
            Button { MoneyHubSection.estimate.open(in: store) } label: {
                tile("Смета", value: store.budgetPlanned > 0 ? LiveHomeMoney.short(store.budgetPlanned) : "—", symbol: "doc.text")
            }
            NavigationLink { PurchaseMaketView() } label: {
                tile("Закупка", value: (list?.items.isEmpty ?? true) ? "—" : String(format: "%lld из %lld".tr, bought, list?.items.count ?? 0), symbol: "bag")
            }
            NavigationLink { ReceiptsMaketView() } label: {
                tile("Чеки", value: "\(store.objectMoney.receipts.count)", symbol: "doc.plaintext")
            }
            Button { MoneyHubSection.payments.open(in: store) } label: {
                tile("Платежи", value: stages.isEmpty ? "—" : String(format: "%lld из %lld".tr, paid, stages.count), symbol: "banknote")
            }
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    private func tile(_ title: String, value: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.headline).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40).background(Theme.accentTint, in: Circle())
            Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.caption).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.vertical, 12).frame(maxWidth: .infinity).softCard(radius: 22)
    }

    /// Ближайшие неоплаченные этапы: с датой — по дате, без даты — после.
    @ViewBuilder private var nearest: some View {
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let open = stages.enumerated().filter { store.paymentPaid($0.element) == nil }
            .sorted { ($0.element.due ?? .distantFuture) < ($1.element.due ?? .distantFuture) }.prefix(3)
        if !open.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Ближайшее").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                    Spacer()
                    Button("Все платежи") { MoneyHubSection.payments.open(in: store) }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                VStack(spacing: 0) {
                    ForEach(Array(open), id: \.element.id) { index, stage in
                        Button { opened = stage } label: {
                            HStack(spacing: 12) {
                                Text(String((stage.payee.isEmpty ? "₽" : stage.payee).prefix(2)).uppercased())
                                    .font(.subheadline.weight(.bold)).foregroundStyle(Color.white)
                                    .frame(width: 48, height: 48).background(Theme.sky, in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((stage.payee.isEmpty ? "" : stage.payee + " · ") + stage.title.tr)
                                        .font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                                    Text(PaymentStagesCard.whenLine(stage)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                if index < amounts.count, amounts[index] > 0 {
                                    Text(CalculationEngine.money(amounts[index])).font(.headline.monospacedDigit()).foregroundStyle(Theme.ink)
                                }
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PremiumPressStyle())
                    }
                }
                .padding(.horizontal, 16).softCard(radius: 24)
            }
        }
    }
}

/// Платёж по этапу: кому и сколько к переводу сейчас, акт приёмки, удержание до исправления, как перевести.
/// Деньги переводит банк человека — приложение их не хранит.
struct PaymentDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let stageID: UUID
    @State private var when = false
    @State private var copied = false

    private var stage: PaymentStage? { store.paymentStages.first { $0.id == stageID } }

    var body: some View {
        if let stage { content(stage) } else { Text("Этап удалён").foregroundStyle(Theme.muted) }
    }

    private func content(_ stage: PaymentStage) -> some View {
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let index = stages.firstIndex { $0.id == stageID } ?? 0
        let full = index < amounts.count ? amounts[index] : 0
        let held = (full * stage.hold / 100).rounded()
        let now = full - held
        let member = stage.payeeID.flatMap { id in store.projectTeam.first { $0.id == id } }
        let act = store.objectWorks.acts.first { $0.signedByBoth } ?? store.objectWorks.acts.first
        let paid = store.paymentPaid(stage)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: stage.payee.isEmpty ? stage.title.tr : String(format: "Платёж: %@".tr, stage.payee),
                            subtitle: PaymentStagesCard.whenLine(stage), back: { dismiss() }) {
                    Button { when = true } label: { Label("Когда и кому", systemImage: "calendar") }
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Text(String((stage.payee.isEmpty ? "₽" : stage.payee).prefix(2)).uppercased()).font(.headline.weight(.bold)).foregroundStyle(Color.white)
                            .frame(width: 56, height: 56).background(Theme.sky, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stage.payee.isEmpty ? "Получатель не указан".tr : stage.payee).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                            Text(String(format: "этап «%@» · по договору".tr, stage.title.tr)).font(.subheadline).foregroundStyle(Theme.muted)
                        }
                    }
                    Divider().overlay(Theme.hairline)
                    Text(paid == nil ? "К переводу сейчас" : "Оплачено").font(.subheadline).foregroundStyle(Theme.muted)
                    Text(CalculationEngine.money(paid ?? now)).font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
                    if held > 0 && paid == nil {
                        Text(String(format: "из %@ за этап".tr, CalculationEngine.money(full))).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                .padding(18).softCard(radius: 26)
                if let act {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield").font(.headline).foregroundStyle(Color.white)
                            .frame(width: 44, height: 44).background(act.signedByBoth ? Theme.accent : Theme.progressFill, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(act.signedByBoth ? "Акт подписан обоими" : "Акт ещё не подписан").font(.headline)
                                .foregroundStyle(act.signedByBoth ? Theme.accent : Theme.warning)
                            Text(act.room).font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background((act.signedByBoth ? Theme.accentTint : Theme.progressFill.opacity(0.14)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                Toggle(isOn: Binding(get: { stage.hold > 0 }, set: { on in update { $0.hold = on ? 10 : 0 } })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Оставить 10 % до исправления").font(.headline).foregroundStyle(Theme.ink)
                        Text(held > 0 ? String(format: "%@ — когда исправят замечания".tr, CalculationEngine.money(held)) : "Если по акту остались замечания".tr)
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                .tint(Theme.accent)
                .padding(16).softCard(radius: 24)
                .disabled(paid != nil)
                Text("Как перевести").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                VStack(spacing: 0) {
                    Button {
                        if let phone = member?.phone, !phone.isEmpty { ContactActions.copy(phone); copied = true; Haptics.success() }
                    } label: {
                        MaketRow(asset: "i3d_estimate", symbol: "building.columns", title: "Через ваш банк · СБП".tr,
                                 subtitle: member?.phone.map { copied ? "Номер скопирован — вставьте его в приложении банка".tr : String(format: "по номеру %@ — скопировать".tr, $0) }
                                    ?? "Добавьте телефон получателя в «Команду»".tr) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc").foregroundStyle(Theme.accent)
                        }
                    }
                    .buttonStyle(PremiumPressStyle())
                    Divider().padding(.leading, 82)
                    NavigationLink { ReceiptScanView() } label: {
                        MaketRow(asset: "i3d_receipt", symbol: "doc.plaintext", title: "Квитанция".tr, subtitle: "приложите фото после перевода".tr) {
                            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                        }
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                .padding(.horizontal, 14).softCard(radius: 24)
                Label("Деньги переводит ваш банк — приложение их не хранит", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { Theme.background.ignoresSafeArea() }
        .overlay(alignment: .bottom) {
            HStack(alignment: .bottom) {
                Button {
                    if paid == nil { store.markPaymentPaid(stage, amount: now) } else { store.unmarkPaymentPaid(stage) }
                    Haptics.success()
                } label: {
                    Label(paid == nil ? "Уже оплачено" : "Снять отметку оплаты", systemImage: paid == nil ? "checkmark" : "arrow.uturn.backward")
                        .font(.headline).foregroundStyle(paid == nil ? Theme.onAccent : Theme.ink)
                        .padding(.horizontal, 22).frame(minHeight: 52)
                        .background { if paid == nil { Capsule().fill(Theme.accentGradient) } else { Capsule().fill(Theme.panel) } }
                }
                Spacer(minLength: 8)
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Платёж")
        .sheet(isPresented: $when) { PaymentWhenSheet(stage: stage) }
    }

    private func update(_ change: (inout PaymentStage) -> Void) {
        let stages = store.paymentStages.map { item -> PaymentStage in
            guard item.id == stageID else { return item }
            var copy = item
            change(&copy)
            return copy
        }
        store.setPaymentStages(stages)
    }
}

/// Этап оплаты: когда платить, кому, и напомнить ли (накануне и в день оплаты).
struct PaymentWhenSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var stage: PaymentStage
    @State private var hasDate = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Дата оплаты", isOn: $hasDate).tint(Theme.accent)
                    if hasDate {
                        DatePicker("Когда", selection: Binding(get: { stage.due ?? Date() }, set: { stage.due = $0 }), displayedComponents: .date)
                    }
                }
                Section {
                    Picker("Кому", selection: $stage.payeeID) {
                        Text("Указать вручную").tag(UUID?.none)
                        ForEach(store.projectTeam) { member in Text(member.name).tag(Optional(member.id)) }
                    }
                    if stage.payeeID == nil {
                        TextField("Имя или компания", text: $stage.payee)
                    }
                }
                Section {
                    Toggle("Напомнить накануне и в день оплаты", isOn: $stage.remind).tint(Theme.accent)
                        .disabled(!hasDate)
                } footer: {
                    Text("Напоминание придёт уведомлением на этот iPhone.")
                }
            }
            .navigationTitle(Text(stage.title.tr))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        var saved = stage
        if !hasDate { saved.due = nil; saved.remind = false }
        else if saved.due == nil { saved.due = Date() }
        if let id = saved.payeeID, let member = store.projectTeam.first(where: { $0.id == id }) { saved.payee = member.name }
        let stages = store.paymentStages.map { $0.id == saved.id ? saved : $0 }
        store.setPaymentStages(stages)
        Haptics.success()
        dismiss()
    }
}

// MARK: - Чеки объекта

struct ReceiptsMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let receipts = store.objectMoney.receipts.sorted { ($0.date ?? $0.createdAt) > ($1.date ?? $1.createdAt) }
        let total = receipts.reduce(0) { $0 + $1.total }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: "Чеки".tr, subtitle: store.projectDisplayName + (total > 0 ? " · " + LiveHomeMoney.short(total) : ""),
                            trailingSymbol: "plus", back: { dismiss() }) {
                    NavigationLink { ReceiptScanView() } label: { Label("Добавить чек", systemImage: "qrcode.viewfinder") }
                }
                NavigationLink { ReceiptScanView() } label: {
                    MaketRow(asset: "i3d_receipt", symbol: "qrcode", title: "Добавить чек".tr,
                             subtitle: "QR чека — сумма, дата, ФН и ФД бесплатно; без QR — чтение ИИ".tr) {
                        Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 14).softCard(radius: 22)
                }
                .buttonStyle(PremiumCardPressStyle())
                if receipts.isEmpty {
                    Text("Чеков пока нет. Фото чека и его данные хранятся в объекте — их видят участники объекта.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
                ForEach(receipts) { receipt in
                    HStack(spacing: 12) {
                        ProjectPhotoByID(id: receipt.photoID, maxPixel: 300)
                            .frame(width: 64, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(CalculationEngine.money(receipt.total)).font(.headline).foregroundStyle(Theme.ink)
                            Text([receipt.storeName, receipt.date.map { $0.formatted(date: .abbreviated, time: .shortened) }]
                                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                            if !receipt.fn.isEmpty {
                                Text(verbatim: "ФН \(receipt.fn) · ФД \(receipt.fd) · ФП \(receipt.fp)")
                                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.faint).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12).softCard(radius: 20)
                    .contextMenu {
                        Button(role: .destructive) {
                            store.updateMoney { $0.receipts.removeAll { $0.id == receipt.id } }
                        } label: { Label("Убрать чек из списка", systemImage: "trash") }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 30)
            .readableWidth()
        }
        .background { Theme.background.ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Чеки")
    }
}

// MARK: - Закупка по макету

/// Закупка по комнатам: на макете — сколько куплено в каждой комнате (по источникам списка покупок), ниже — список.
struct PurchaseMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var list: ShoppingList?
    @State private var selected: UUID?

    private struct RoomBuy: Identifiable {
        let id: UUID
        let name: String
        let total: Int
        let bought: Int
    }

    private func rooms(_ list: ShoppingList?) -> [RoomBuy] {
        guard let list else { return [] }
        return store.floorPlans.map { plan in
            let name = plan.name.lowercased()
            let keys = Set(list.sources.filter { $0.title.lowercased().contains(name) }.map(\.key))
            let items = list.items.filter { item in item.contributions.keys.contains { keys.contains($0) } }
            return RoomBuy(id: plan.id, name: plan.name.tr, total: items.count, bought: items.filter { $0.status == .bought }.count)
        }
    }

    private func count(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
            Text(caption.tr).font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 18)
    }

    var body: some View {
        let rooms = rooms(list)
        let all = list?.items ?? []
        let bought = all.filter { $0.status == .bought }.count
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Theme.background.ignoresSafeArea()
                MaketModelView(layout: MaketLayout(plans: store.floorPlans), threeD: true, selected: $selected,
                               captions: Dictionary(uniqueKeysWithValues: rooms.filter { $0.total > 0 }
                                    .map { ($0.id, String(format: "%lld из %lld".tr, $0.bought, $0.total)) }),
                               compactChips: true,
                               insets: EdgeInsets(top: 90, leading: 12, bottom: geo.size.height * 0.5, trailing: 12))
                    .ignoresSafeArea(edges: .bottom)
                MaketTopBar(title: "Закупка".tr, subtitle: all.isEmpty ? store.projectDisplayName : String(format: "Куплено: %lld из %lld".tr, bought, all.count),
                            back: { dismiss() }) {
                    NavigationLink { ShoppingListView() } label: { Label("Список покупок", systemImage: "cart") }
                }
                .padding(.horizontal, 16).padding(.top, 4)
            }
            .overlay(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if all.isEmpty {
                            Text("Списка покупок пока нет — соберите его из сметы: материалы по мешкам и коробкам.")
                                .font(.subheadline).foregroundStyle(Theme.muted)
                        } else {
                            let needed = all.filter { $0.status == .needed }
                            let inCart = all.filter { $0.status == .inCart }
                            HStack(spacing: 8) {
                                count("\(needed.count)", "купить")
                                count("\(inCart.count)", "в корзине")
                                count("\(bought)", "куплено")
                            }
                            if let stage = needed.map(\.stage).first {
                                let now = needed.filter { $0.stage == stage }
                                let reserve = list?.reservePercent ?? 0
                                let sum = now.reduce(0.0) { $0 + ($1.plannedPrice ?? 0) * $1.buyCount(reserve: reserve) }
                                VStack(alignment: .leading, spacing: 8) {
                                    Label(String(format: "Купить сейчас · %@".tr, stage.title.tr), systemImage: "clock")
                                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.warning)
                                    ForEach(now.prefix(6)) { item in
                                        HStack {
                                            Circle().strokeBorder(Theme.track, lineWidth: 2).frame(width: 24, height: 24)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(item.name).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                                                Text(item.buyText(reserve: reserve)).font(.caption).foregroundStyle(Theme.muted)
                                            }
                                            Spacer()
                                            if let price = item.plannedPrice, price > 0 {
                                                Text(CalculationEngine.money(price * item.buyCount(reserve: reserve))).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.ink)
                                            }
                                        }
                                    }
                                    if sum > 0 {
                                        HStack { Text("Итого").foregroundStyle(Theme.muted); Spacer(); Text(CalculationEngine.money(sum)).font(.headline) }
                                    }
                                }
                                .padding(14).softCard(radius: 22)
                            }
                            ForEach(rooms.filter { selected == nil || $0.id == selected }) { room in
                                HStack {
                                    MaketStatusDot(status: room.total > 0 && room.bought == room.total ? .done : (room.bought > 0 ? .progress : .idle), size: 22)
                                    Text(room.name).font(.headline).foregroundStyle(Theme.ink)
                                    Spacer()
                                    Text(room.total > 0 ? String(format: "%lld из %lld".tr, room.bought, room.total) : "—")
                                        .font(.subheadline).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        HStack(spacing: 10) {
                            NavigationLink { ShoppingListView() } label: {
                                Label("Список покупок", systemImage: "cart").font(.headline).foregroundStyle(Theme.onAccent)
                                    .frame(maxWidth: .infinity, minHeight: 52).background(Theme.accentGradient, in: Capsule())
                            }
                            VStack(spacing: 1) {
                                Text("Сравнить цены").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                                Text("бесплатно · скоро").font(.caption).foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: 52).background(Theme.panelRaised, in: Capsule())
                        }
                        Label("Список — на этом iPhone. Синхронизация списка между телефонами — скоро.", systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .padding(16)
                }
                .frame(height: geo.size.height * 0.46)
                .maketSheet()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Закупка")
        .task(id: store.activeProjectID) {
            guard let id = store.activeProjectID else { return }
            list = ShoppingListStore().load(id.uuidString)
        }
    }
}

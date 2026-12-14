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
                        content.sound = .default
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

/// Верх вкладки «Деньги»: потрачено из сметы полоской, ближайший платёж с датой и получателем, чеки, закупка по макету.
struct MoneyMaketHeader: View {
    @EnvironmentObject private var store: AppStore
    @State private var when: PaymentStage?

    var body: some View {
        let planned = store.budgetPlanned
        let spent = store.budgetActual
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Потрачено").font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    if planned > 0 {
                        Text(String(format: "из %@".tr, LiveHomeMoney.short(planned))).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                Text(spent > 0 ? LiveHomeMoney.short(spent) : "—").font(.largeTitle.weight(.heavy)).foregroundStyle(spent > planned && planned > 0 ? Theme.danger : Theme.ink)
                if planned > 0 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.track)
                            Capsule().fill(spent > planned ? Theme.danger : Theme.accent)
                                .frame(width: proxy.size.width * CGFloat(min(spent / planned, 1)))
                        }
                    }
                    .frame(height: 10)
                }
            }
            .padding(18).softCard(radius: 26)
            if let next = nextPayment {
                nextCard(next.stage, amount: next.amount)
            }
            HStack(spacing: 10) {
                NavigationLink { ReceiptsMaketView() } label: {
                    tile("Чеки", subtitle: store.objectMoney.receipts.isEmpty ? "QR и фото — в объекте".tr
                            : String(format: "Чеков: %lld".tr, store.objectMoney.receipts.count), asset: "i3d_receipt")
                }
                NavigationLink { PurchaseMaketView() } label: {
                    tile("Закупка", subtitle: "по макету квартиры".tr, asset: "i3d_cart")
                }
            }
            .buttonStyle(PremiumCardPressStyle())
        }
        .sheet(item: $when) { PaymentWhenSheet(stage: $0) }
    }

    /// Ближайший неоплаченный этап: с датой — самый ранний, иначе первый по порядку.
    private var nextPayment: (stage: PaymentStage, amount: Double)? {
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let open = stages.enumerated().filter { store.paymentPaid($0.element) == nil }
        guard let pick = open.min(by: { ($0.element.due ?? .distantFuture) < ($1.element.due ?? .distantFuture) }) else { return nil }
        return (pick.element, pick.offset < amounts.count ? amounts[pick.offset] : 0)
    }

    private func nextCard(_ stage: PaymentStage, amount: Double) -> some View {
        HStack(spacing: 12) {
            MaketIcon(asset: "i3d_estimate", symbol: "banknote", size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Label(stage.due.map { String(format: "Платёж · %@".tr, $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) }
                        ?? "Следующий платёж".tr, systemImage: "clock")
                    .font(.footnote.weight(.bold)).foregroundStyle(Theme.warning)
                Text(stage.title.tr + (stage.payee.isEmpty ? "" : " · " + stage.payee)).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                if amount > 0 { Text(CalculationEngine.money(amount)).font(.subheadline).foregroundStyle(Theme.muted) }
            }
            Spacer(minLength: 6)
            MaketButton(title: stage.due == nil ? "Когда" : "Изменить", primary: false) { when = stage }
        }
        .padding(14).softCard(radius: 24)
    }

    private func tile(_ title: String, subtitle: String, asset: String) -> some View {
        HStack(spacing: 10) {
            MaketIcon(asset: asset, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
                Text(subtitle).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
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
                            MaketSegmentBar(done: 0, current: Double(bought) / Double(max(all.count, 1)), count: 1)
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
                        NavigationLink { ShoppingListView() } label: {
                            Label("Открыть список покупок", systemImage: "cart").font(.headline).foregroundStyle(Theme.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 52).background(Theme.accentGradient, in: Capsule())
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

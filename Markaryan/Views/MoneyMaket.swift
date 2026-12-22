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
    /// «Платежи» выключили в «Уведомлениях»: снять то, что уже поставлено.
    static func cancelAll() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix("payment-") })
        }
    }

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
                    // С удержанием к дате платят меньше: остаток — после исправления замечаний.
                    let now = index < amounts.count ? amounts[index] - (amounts[index] * stage.hold / 100).rounded() : 0
                    let amount = now > 0 ? " — " + CalculationEngine.money(now) : ""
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

/// Верх вкладки «Деньги» по макету: «Потрачено» из сметы с отметкой плана на сегодня и тремя крупными статьями,
/// четыре плитки (смета, закупка, чеки, платежи) и «Ближайшее» — платежи по датам и что купить.
struct MoneyMaketHeader: View {
    @EnvironmentObject private var store: AppStore
    @Binding var route: MoneyRoute?
    @State private var list: ShoppingList?

    /// Сколько по плану должно быть потрачено к сегодняшнему дню: этапы оплаты с датой до сегодня включительно.
    private var planToDate: Double? {
        let stages = store.paymentStages
        guard stages.contains(where: { $0.due != nil }) else { return nil }
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let today = Calendar.current.startOfDay(for: Date())
        let sum = stages.enumerated().reduce(0.0) { total, pair in
            guard let due = pair.element.due, Calendar.current.startOfDay(for: due) <= today, pair.offset < amounts.count else { return total }
            return total + amounts[pair.offset]
        }
        return sum > 0 ? sum : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero.maketAppear(1)
            tiles.maketAppear(2)
            nearest.maketAppear(3)
        }
        .task(id: store.activeProjectID) {
            guard let id = store.activeProjectID else { list = nil; return }
            list = ShoppingListStore().load(id.uuidString)
        }
    }

    // MARK: Потрачено

    private var hero: some View {
        let planned = store.budgetPlanned
        let spent = store.budgetActual
        let over = planned > 0 && spent > planned
        let plan = planToDate
        let ahead = plan.map { spent > $0 * 1.05 } ?? false
        return Button { route = .smeta(.positions) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Text("Потрачено").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Spacer(minLength: 6)
                    if planned > 0 {
                        MaketStatusPill(title: over ? "перерасход" : (ahead ? "быстрее плана" : "укладываемся · запас цел"),
                                        status: over ? .problem : (ahead ? .progress : .done))
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    MaketCountUp(value: spent, format: { $0 > 0 ? LiveHomeMoney.short($0) : "0 ₽" }).maketFont(34, .heavy, relativeTo: .largeTitle).tracking(-0.8)
                        .foregroundStyle(over ? Theme.danger : Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
                    if planned > 0 {
                        Text(String(format: "из %@".tr, LiveHomeMoney.short(planned))).font(.title3.weight(.medium))
                            .foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                if planned > 0 {
                    HStack(spacing: 10) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                MaketPlate().fill(Theme.track)
                                MaketPlate().fill(over ? Theme.danger : Theme.fill)
                                    .frame(width: proxy.size.width * CGFloat(min(spent / planned, 1)))
                                    .maketFill(progress: 1)
                                if let plan {
                                    RoundedRectangle(cornerRadius: 1.5).fill(Theme.ink).frame(width: 3, height: 20)
                                        .offset(x: max(0, proxy.size.width * CGFloat(min(plan / planned, 1)) - 1.5))
                                }
                            }
                        }
                        .frame(height: 10)
                        if let plan {
                            Text("| " + String(format: "план %@".tr, LiveHomeMoney.short(plan)))
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                        }
                    }
                    breakdown
                } else {
                    Text("Добавьте смету или статьи бюджета — здесь будет видно, идём ли по плану.")
                        .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                    // Пусто — одна явная кнопка «что сделать» (вся карточка и так ведёт в смету, но это не было видно).
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill").accessibilityHidden(true)
                        Text("Заполнить смету")
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Theme.accentTint, in: MaketPlate())
                }
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 26)
        }
        .buttonStyle(MaketPressStyle())
    }

    /// Три крупные статьи: потрачено из плана.
    private var breakdown: some View {
        let items = store.budgetItems.filter { $0.included && $0.planned > 0 }.sorted { $0.planned > $1.planned }.prefix(3)
        return VStack(spacing: 10) {
            Divider().overlay(Theme.hairline)
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(items)) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            MaketCountUp(value: item.actual, format: { LiveHomeMoney.short($0) }).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                            Text(String(format: "из %@".tr, LiveHomeMoney.short(item.planned))).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6)
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                MaketPlate().fill(Theme.track)
                                MaketPlate().fill(item.actual > item.planned ? Theme.danger : Theme.fill)
                                    .frame(width: proxy.size.width * CGFloat(min(item.actual / item.planned, 1)))
                                    .maketFill(progress: 1)
                            }
                        }
                        .frame(height: 5)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: Четыре входа

    private var tiles: some View {
        let stages = store.paymentStages
        let paid = stages.filter { store.paymentPaid($0) != nil }.count
        let items = list?.items ?? []
        let bought = items.filter { $0.status == .bought }.count
        let positions = store.budgetItems.filter(\.included).count
        return HStack(spacing: 7) {
            tile("Смета", value: positions == 0 ? "—" : String(format: "статей: %lld".tr, positions), symbol: "doc.text", glass: "glass-smeta") { route = .smeta(.positions) }
            tile("Закупка", value: items.isEmpty ? "—" : String(format: "%lld из %lld".tr, bought, items.count), symbol: "bag", glass: "glass-cart") { route = .shopping }
            tile("Чеки", value: "\(store.objectMoney.receipts.count)", symbol: "list.bullet.rectangle.portrait", glass: "glass-receipt") { route = .receipts }
            tile("Платежи", value: stages.isEmpty ? "—" : String(format: "%lld из %lld".tr, paid, stages.count), symbol: "banknote", glass: "glass-pay") { route = .payments }
        }
    }

    /// Вход: стеклянный значок «Стекла» (`glass`), без стиля или без картинки — символ в зелёном круге.
    private func tile(_ title: String, value: String, symbol: String, glass: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 5) {
                if let name = GlassIcon.name(forAsset: glass) {
                    GlassIconImage(name: name, size: 44, radius: 13)
                } else {
                    Image(systemName: symbol).font(.headline).foregroundStyle(Theme.accent)
                        .frame(width: 38, height: 38).background(Theme.accentTint, in: MaketPlate())
                }
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(value).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.vertical, 11).padding(.horizontal, 4).frame(maxWidth: .infinity).softCard(radius: 20)
        }
        .buttonStyle(MaketPressStyle())
    }

    // MARK: Ближайшее

    private enum Next: Identifiable {
        case payment(PaymentStage, Double)
        case buy(String, Int, Double)

        var id: String {
            switch self {
            case .payment(let stage, _): return stage.id.uuidString
            case .buy: return "buy"
            }
        }
    }

    private var nextItems: [Next] {
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let open = stages.enumerated().compactMap { pair -> (stage: PaymentStage, amount: Double)? in
            let full = pair.offset < amounts.count ? amounts[pair.offset] : 0
            if store.paymentPaid(pair.element) == nil { return (stage: pair.element, amount: full) }
            // Удержано до исправления замечаний — ещё не заплачено.
            let left = store.paymentLeft(pair.element, full: full)
            return left > 0 ? (stage: pair.element, amount: left) : nil
        }
            .sorted { ($0.stage.due ?? .distantFuture) < ($1.stage.due ?? .distantFuture) }
            .map { Next.payment($0.stage, $0.amount) }
        var out = Array(open.prefix(3))
        if let list {
            let needed = list.items.filter { $0.status == .needed }
            if let stage = needed.map(\.stage).first {
                let now = needed.filter { $0.stage == stage }
                let sum = now.reduce(0.0) { $0 + ($1.plannedPrice ?? 0) * $1.buyCount(reserve: list.reservePercent) }
                out.insert(.buy(stage.title.tr, now.count, sum), at: min(1, out.count))
            }
        }
        return Array(out.prefix(3))
    }

    @ViewBuilder private var nearest: some View {
        let items = nextItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                MWGroupHeader(title: "Ближайшее".tr, trailing: "Все платежи".tr) { route = .payments }
                MWListCard {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { MWDivider() }
                        row(item)
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: Next) -> some View {
        switch item {
        case .payment(let stage, let amount):
            Button { route = .payment(stage.id) } label: {
                MWRow(title: (stage.payee.isEmpty ? "" : stage.payee + " · ") + stage.title.tr, subtitle: paymentLine(stage)) {
                    MWAvatar(name: stage.payee.isEmpty ? stage.title : stage.payee, size: 40)
                } trailing: {
                    MWAmount(value: amount > 0 ? CalculationEngine.money(amount) : "", muted: stage.due.map { $0 > Date().addingTimeInterval(7 * 86_400) } ?? true)
                }
            }
            .buttonStyle(MaketPressStyle(scale: 0.98))
        case .buy(let stage, let count, let sum):
            Button { route = .shopping } label: {
                MWRow(title: String(format: "Купить · %@".tr, stage), subtitle: String(format: "позиций: %lld".tr, count)) {
                    MWCircleIcon(symbol: "bag", tint: Theme.warning, size: 40)
                } trailing: {
                    MWAmount(value: sum > 0 ? CalculationEngine.money(sum) : "")
                }
            }
            .buttonStyle(MaketPressStyle(scale: 0.98))
        }
    }

    private func paymentLine(_ stage: PaymentStage) -> String {
        let signed = store.objectWorks.acts.contains { $0.signedByBoth }
        let when = stage.due?.mwShort ?? PaymentStagesCard.conditionLine(stage)
        return [when, signed && stage.due.map({ $0 <= Date().addingTimeInterval(7 * 86_400) }) == true ? "акт подписан".tr : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Платёж по этапу по макету: кому и сколько к переводу сейчас, акт приёмки, удержание до исправления, когда и кому,
/// как перевести. Деньги переводит банк человека — приложение их не хранит.
struct PaymentDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let stageID: UUID
    @State private var when = false
    @State private var copied = false
    @State private var openAct: UUID?
    @State private var receipt = false
    @State private var transferHint = false
    @State private var success = false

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
        let left = store.paymentLeft(stage, full: full)
        let phone = member?.phone.flatMap { $0.isEmpty ? nil : $0 }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                MaketTopBar(title: stage.payee.isEmpty ? stage.title.tr : String(format: "Платёж: %@".tr, stage.payee),
                            subtitle: stage.title.tr + (stage.due.map { " · " + $0.mwShort } ?? ""),
                            trailingSymbol: "calendar", trailingCaption: "Когда",
                            trailingAction: { when = true }, back: { dismiss() }) {
                    EmptyView()
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        MWAvatar(name: stage.payee.isEmpty ? stage.title : stage.payee, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stage.payee.isEmpty ? "Получатель не указан".tr
                                 : stage.payee + (member.flatMap { ContactRole(rawValue: $0.role)?.title.tr.lowercased() }.map { " · " + $0 } ?? ""))
                                .font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(String(format: "этап «%@» · по договору".tr, stage.title.tr)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                        }
                    }
                    Divider().overlay(Theme.hairline)
                    VStack(alignment: .leading, spacing: 2) {
                        if let paid {
                            Label("Оплачено", systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                            MaketCountUp(value: paid, format: { CalculationEngine.money($0) }).maketFont(34, .heavy, relativeTo: .largeTitle).tracking(-0.8).foregroundStyle(Theme.ink)
                        } else {
                            Text("К переводу сейчас").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                            MaketCountUp(value: now, format: { CalculationEngine.money($0) }).maketFont(34, .heavy, relativeTo: .largeTitle).tracking(-0.8).foregroundStyle(Theme.ink)
                                .lineLimit(1).minimumScaleFactor(0.6)
                        }
                        if held > 0, paid == nil || left > 0 {
                            Text(paid == nil ? String(format: "из %@ за этап".tr, CalculationEngine.money(full))
                                 : String(format: "ещё %@ — после исправления".tr, CalculationEngine.money(paid == nil ? held : left)))
                                .font(.subheadline).foregroundStyle(Theme.muted)
                        }
                    }
                    if left > 0 {
                        Button { store.markPaymentPaid(stage, amount: full); success = true } label: {
                            SecondaryActionLabel(title: String(format: "Остаток %@ оплачен".tr, CalculationEngine.money(left)), icon: "checkmark.circle")
                        }
                        .buttonStyle(PremiumPressStyle())
                    }
                }
                .padding(16).softCard(radius: 26)
                if let act {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.shield").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .frame(width: 34, height: 34).background(act.signedByBoth ? Theme.fill : Theme.progressFill, in: MaketPlate())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(act.signedByBoth ? "Акт подписан обоими" : "Акт ещё не подписан").font(.subheadline.weight(.bold))
                                .foregroundStyle(act.signedByBoth ? Theme.accent : Theme.warning)
                            Text(act.room).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Button("Акт") { openAct = act.id }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .padding(12)
                    .background((act.signedByBoth ? Theme.accentTint : Theme.progressFill.opacity(0.14)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                Toggle(isOn: Binding(get: { stage.hold > 0 }, set: { on in update { $0.hold = on ? 10 : 0 } })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Оставить 10 % до исправления").font(.headline).foregroundStyle(Theme.ink)
                        Text(held > 0 ? String(format: "%@ — когда исправят замечания. До этого сумма видна во «Впереди».".tr, CalculationEngine.money(held))
                             : "Если по акту остались замечания".tr)
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                .tint(Theme.accent)
                .padding(16).softCard(radius: 24)
                .disabled(paid != nil)
                MWGroupHeader(title: "Когда и кому".tr)
                MWListCard {
                    Button { when = true } label: {
                        MWRow(title: stage.due.map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide)) } ?? "Дата не указана".tr,
                              subtitle: stage.remind && stage.due != nil ? "напомним накануне и в день оплаты".tr : "без напоминания — включите".tr) {
                            MWCircleIcon(symbol: "calendar", size: 34)
                        } trailing: { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
                    }
                    .buttonStyle(MaketPressStyle(scale: 0.98))
                    MWDivider()
                    Button { when = true } label: {
                        MWRow(title: stage.payee.isEmpty ? "Кому — выберите из команды".tr : stage.payee,
                              subtitle: PaymentStagesCard.conditionLine(stage)) {
                            MWCircleIcon(symbol: "person", size: 34)
                        } trailing: { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
                    }
                    .buttonStyle(MaketPressStyle(scale: 0.98))
                }
                MWGroupHeader(title: "Как перевести".tr)
                MWListCard {
                    Button { copyPhone(phone) } label: {
                        MWRow(title: "Через ваш банк · СБП".tr,
                              subtitle: phone.map { copied ? "Номер скопирован — вставьте его в приложении банка".tr : String(format: "по номеру %@ — скопировать".tr, $0) }
                                ?? "Добавьте телефон получателя в «Команду»".tr) {
                            MWCircleIcon(symbol: "building.columns", size: 34)
                        } trailing: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc").foregroundStyle(Theme.accent)
                        }
                    }
                    .buttonStyle(MaketPressStyle(scale: 0.98))
                    MWDivider()
                    Button { receipt = true } label: {
                        MWRow(title: "Квитанция".tr, subtitle: "приложите фото после перевода".tr) {
                            MWCircleIcon(symbol: "list.bullet.rectangle.portrait", size: 34)
                        } trailing: { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
                    }
                    .buttonStyle(MaketPressStyle(scale: 0.98))
                }
                MWNote(text: "Деньги переводит ваш банк — приложение их не хранит".tr, symbol: "lock")
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            if paid == nil {
                MWFooterBar(primary: "Перевести".tr, primaryIcon: "paperplane.fill", primaryAction: {
                    copyPhone(phone)
                    transferHint = true
                }, secondary: "Уже оплачено".tr, secondaryAction: {
                    store.markPaymentPaid(stage, amount: now)
                    success = true
                })
            } else {
                MWFooterBar(primary: "Квитанция".tr, primaryIcon: "list.bullet.rectangle.portrait", primaryAction: { receipt = true },
                            secondary: "Снять отметку".tr, secondaryIcon: "arrow.uturn.backward", secondaryAction: {
                    store.unmarkPaymentPaid(stage)
                    Haptics.success()
                })
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Платёж")
        .overlay { MaketSuccess(isPresented: $success) }
        .sheet(isPresented: $when) { PaymentWhenSheet(stage: stage) }
        .navigationDestination(item: $openAct) { AcceptanceActView(actID: $0) }
        .navigationDestination(isPresented: $receipt) { ReceiptScanView(payment: stage) }
        .alert("Перевод через банк", isPresented: $transferHint) {
            Button("Уже оплачено") { store.markPaymentPaid(stage, amount: now); success = true }
            Button("Позже", role: .cancel) {}
        } message: {
            Text(phone == nil ? String(format: "Переведите %@ в приложении банка и отметьте оплату.".tr, CalculationEngine.money(now))
                 : String(format: "Номер скопирован. Переведите %@ по СБП в приложении банка и отметьте оплату.".tr, CalculationEngine.money(now)))
        }
    }

    private func copyPhone(_ phone: String?) {
        guard let phone else { return }
        ContactActions.copy(phone)
        copied = true
        Haptics.success()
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
    @State private var stage: PaymentStage
    @State private var hasDate: Bool

    /// Даты у этапа нет — она не появляется сама, когда выбирают только «Кому».
    init(stage: PaymentStage) {
        _stage = State(initialValue: stage)
        _hasDate = State(initialValue: stage.due != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Дата оплаты", isOn: $hasDate)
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
                    Toggle("Напомнить накануне и в день оплаты", isOn: $stage.remind)
                        .disabled(!hasDate)
                } footer: {
                    Text("Напоминание придёт уведомлением на этот iPhone.")
                }
            }
            .maketForm()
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
    /// «+ Чек» в верхней строке — сразу к скану чека (раньше — меню с одним пунктом).
    @State private var addReceipt = false

    var body: some View {
        let receipts = store.objectMoney.receipts.sorted { ($0.date ?? $0.createdAt) > ($1.date ?? $1.createdAt) }
        let total = receipts.reduce(0) { $0 + $1.total }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: "Чеки".tr, subtitle: store.projectDisplayName + (total > 0 ? " · " + LiveHomeMoney.short(total) : ""),
                            trailingSymbol: "plus", trailingCaption: "Чек",
                            trailingAction: { addReceipt = true }, back: { dismiss() }) {
                    EmptyView()
                }
                HStack(spacing: 10) {
                    NavigationLink { ReceiptScanView() } label: {
                        addTile(symbol: "qrcode.viewfinder", title: "Чек с QR", subtitle: "сумма, дата, ФН и ФД — бесплатно") {
                            Text("бесплатно").font(.footnote.weight(.bold)).foregroundStyle(Theme.success)
                        }
                    }
                    NavigationLink { ReceiptScanView() } label: {
                        addTile(symbol: "doc.text.viewfinder", title: "Чек без QR", subtitle: "фото чека прочтёт ИИ") {
                            ReceiptAIPriceNote()
                        }
                    }
                }
                .buttonStyle(MaketPressStyle())
                if receipts.isEmpty {
                    Text("Чеков пока нет. Выберите выше, какой у вас чек. Данные чека хранятся в объекте, а фото — только на этом iPhone.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    MaketHint("Чтобы убрать чек из списка, нажмите на него и подержите.", key: "receipts.remove")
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
                                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.faint).lineLimit(1).minimumScaleFactor(0.7)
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
        .background { MeshBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Чеки")
        .navigationDestination(isPresented: $addReceipt) { ReceiptScanView() }
    }

    private func addTile<Price: View>(symbol: String, title: String, subtitle: String, @ViewBuilder price: () -> Price) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MWCircleIcon(symbol: symbol, size: 40)
            Text(title.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
            Text(subtitle.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            price()
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading).softCard(radius: 22)
    }
}

// MARK: - Закупка по макету

/// Закупка по макету: что купить сейчас (к ближайшему этапу работ), что в корзине, что позже — по этапам, и что
/// уже куплено; итоги плана и трат; «Купить» ведёт в список покупок, «Сравнить» — в магазины рядом.
struct PurchaseMaketView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var list: ShoppingList?
    @State private var openList = false
    @State private var stores = false

    var body: some View {
        let all = list?.items ?? []
        let reserve = list?.reservePercent ?? 0
        let needed = all.filter { $0.status == .needed }
        let nowStage = needed.map(\.stage).first
        let now = needed.filter { $0.stage == nowStage }
        let later = needed.filter { $0.stage != nowStage }
        let inCart = all.filter { $0.status == .inCart }
        let bought = all.filter { $0.status == .bought }
        let nowSum = now.reduce(0.0) { $0 + ($1.plannedPrice ?? 0) * $1.buyCount(reserve: reserve) }
        let totals = list?.totals()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                MaketTopBar(title: "Закупка".tr,
                            subtitle: all.isEmpty ? store.projectDisplayName
                                : String(format: "Куплено: %lld из %lld".tr, bought.count, all.count)
                                    + (totals.map { $0.planned > 0 ? " · " + LiveHomeMoney.short($0.planned) : "" } ?? ""),
                            trailingSymbol: "cart", trailingCaption: "Список",
                            trailingAction: { openList = true }, back: { dismiss() }) {
                    EmptyView()
                }
                if all.isEmpty {
                    VStack(spacing: 12) {
                        MaketIcon(asset: "i3d_cart", symbol: "cart", size: 84)
                        Text("Списка покупок пока нет").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                        Text("Соберите его из сметы: материалы по мешкам и коробкам — или добавьте вручную. Кнопка «Список покупок» — внизу.")
                            .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }
                    .padding(22).frame(maxWidth: .infinity).softCard(radius: 28)
                } else {
                    MWKpiRow(items: [("\(now.count)", nowStage.map { String(format: "сейчас · %@".tr, $0.shortTitle.tr) } ?? "сейчас"),
                                     ("\(inCart.count)", "в корзине"), ("\(later.count)", "позже")],
                             numbers: [Double(now.count), Double(inCart.count), Double(later.count)], format: { "\(Int($0.rounded()))" })
                    if let nowStage, !now.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Label(String(format: "Купить сейчас · %@".tr, nowStage.title.tr), systemImage: "clock")
                                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.warning).padding(.top, 12)
                            ForEach(now.prefix(8)) { item in
                                Button { openList = true } label: { itemRow(item, reserve: reserve, done: false) }
                                    .buttonStyle(MaketPressStyle(scale: 0.98))
                                MWDivider()
                            }
                            if now.count > 8 {
                                Text(String(format: "и ещё %lld".tr, now.count - 8)).font(.subheadline).foregroundStyle(Theme.muted).padding(.vertical, 8)
                                MWDivider()
                            }
                            HStack {
                                Text("по плановым ценам").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                                Spacer()
                                Text(nowSum > 0 ? CalculationEngine.money(nowSum) : "—").font(.headline.monospacedDigit()).foregroundStyle(Theme.ink)
                            }
                            .padding(.vertical, 10)
                        }
                        .padding(.horizontal, 14).softCard(radius: 24)
                    }
                    if !inCart.isEmpty {
                        MWGroupHeader(title: String(format: "В корзине · %lld".tr, inCart.count))
                        MWListCard {
                            ForEach(Array(inCart.prefix(6).enumerated()), id: \.element.id) { index, item in
                                if index > 0 { MWDivider() }
                                Button { openList = true } label: {
                                    MWRow(title: item.name, subtitle: item.buyText(reserve: reserve)) {
                                        MWCircleIcon(symbol: "cart", tint: Theme.warning, size: 34)
                                    } trailing: { MWWhen(title: "в корзине".tr) }
                                }
                                .buttonStyle(MaketPressStyle(scale: 0.98))
                            }
                        }
                    }
                    if !later.isEmpty {
                        MWGroupHeader(title: String(format: "Позже · %lld".tr, later.count), trailing: "по этапам работ".tr)
                        MWListCard {
                            let stages = ShoppingStage.allCases.filter { stage in later.contains { $0.stage == stage } }
                            ForEach(Array(stages.enumerated()), id: \.element) { index, stage in
                                let items = later.filter { $0.stage == stage }
                                let sum = items.reduce(0.0) { $0 + ($1.plannedPrice ?? 0) * $1.buyCount(reserve: reserve) }
                                if index > 0 { MWDivider() }
                                Button { openList = true } label: {
                                    MWRow(title: stage.title.tr, subtitle: String(format: "позиций: %lld".tr, items.count)) {
                                        MWCircleIcon(symbol: "calendar", size: 34)
                                    } trailing: { MWAmount(value: sum > 0 ? CalculationEngine.money(sum) : "") }
                                }
                                .buttonStyle(MaketPressStyle(scale: 0.98))
                            }
                        }
                    }
                    if !bought.isEmpty {
                        MWGroupHeader(title: String(format: "Куплено · %lld".tr, bought.count), trailing: "Все".tr) { openList = true }
                        MWListCard {
                            ForEach(Array(bought.prefix(3).enumerated()), id: \.element.id) { index, item in
                                if index > 0 { MWDivider() }
                                itemRow(item, reserve: reserve, done: true)
                            }
                        }
                    }
                    if let totals, totals.planned > 0 {
                        VStack(spacing: 8) {
                            amountRow("План", totals.planned)
                            amountRow("Потрачено", totals.spent)
                            amountRow("Остаток", totals.remaining)
                        }
                        .padding(16).softCard(radius: 22)
                    }
                }
                NearbyStoresButton()
                MWNote(text: "Список хранится на этом iPhone.".tr)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            MWFooterBar(primary: nowSum > 0 ? String(format: "Купить · %@".tr, CalculationEngine.money(nowSum)) : "Список покупок".tr,
                        primaryIcon: nowSum > 0 ? nil : "cart", primaryAction: { openList = true },
                        secondary: "Сравнить".tr, secondaryIcon: "mappin.and.ellipse", secondaryAction: { stores = true })
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Закупка")
        .navigationDestination(isPresented: $openList) { ShoppingListView() }
        .sheet(isPresented: $stores) {
            NearbyStoresSheet(query: "строительный магазин",
                              shareText: needed.isEmpty ? nil : needed.map { "• " + $0.name + " — " + $0.buyText(reserve: reserve) }.joined(separator: "\n"))
        }
        .onAppear(perform: load)
        .onChange(of: openList) { if !openList { load() } }
        .onChange(of: store.activeProjectID) { load() }
    }

    private func load() {
        guard let id = store.activeProjectID else { list = nil; return }
        list = ShoppingListStore().load(id.uuidString)
    }

    private func itemRow(_ item: ShoppingItem, reserve: Double, done: Bool) -> some View {
        let price = (done ? item.actualPrice ?? item.plannedPrice : item.plannedPrice).map { $0 * item.buyCount(reserve: reserve) }
        return MWRow(title: item.name, subtitle: item.buyText(reserve: reserve)) {
            if done {
                MaketStatusDot(status: .done, size: 26)
            } else {
                Circle().strokeBorder(Theme.track, lineWidth: 2).frame(width: 26, height: 26)
            }
        } trailing: {
            MWAmount(value: price.map { $0 > 0 ? CalculationEngine.money($0) : "" } ?? "")
        }
    }

    private func amountRow(_ title: String, _ value: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(CalculationEngine.money(value)).font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

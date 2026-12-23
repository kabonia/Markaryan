import Foundation

// MARK: - «Дальше» из общего списка «Ждут вас»
// Срочное считает раздел «Работы» (WorksWaiting) — один список на «Дом» и «Работы»; «Дальше» берёт первую строку и
// добавляет от себя только следующий этап.

extension NextStep {
    init(_ item: WaitingItem) {
        // Дело держит другого человека — над ним «Ждёт вас», а не «Сегодня».
        let waits = [.remarkCheck, .remarkSend, .act, .report, .offers].contains(item.kind)
        let kind: Kind = item.urgency == .overdue ? .overdue : (waits ? .waiting : .today)
        self.init(kind: kind, id: item.id, title: item.title, detail: item.subtitle, button: item.button, open: Self.place(item.target),
                  due: item.date, symbol: item.kind.symbol, clip: item.kind.clip)
    }

    private static func place(_ target: WaitingItem.Target) -> AppSpot {
        switch target {
        case .remark(let id): return .remark(id)
        case .remarks: return .remarks
        case .report(let id): return .report(id)
        case .act(let id): return .act(id)
        case .acceptance(let room): return room.map { .acceptRoom($0) } ?? .acceptance
        case .payment(let id): return .payment(id)
        case .task(let id): return .task(id)
        case .work(let id): return .work(id)
        case .schedule: return .schedule
        case .offers(let id): return .priceRequest(id)
        case .purchase: return .shopping
        }
    }
}

import Foundation

// MARK: - «Дальше» из общего списка «Ждут вас»
// Срочное считает раздел «Работы» (WorksWaiting) — один список на «Дом» и «Работы»; «Дальше» берёт первую строку и
// добавляет от себя только следующий этап.

extension NextStep {
    init(_ item: WaitingItem) {
        // Дело держит другого человека — над ним «Ждёт вас», а не «Сегодня».
        let waits = [.remarkCheck, .remarkSend, .workCheck, .act, .contract, .report, .offers].contains(item.kind)
        let kind: Kind = item.urgency == .overdue ? .overdue : (waits ? .waiting : .today)
        self.init(kind: kind, id: item.id, title: item.title, detail: item.subtitle, button: item.button, open: AppPlace(item.target),
                  due: item.date, symbol: item.kind.symbol, clip: item.kind.clip)
    }
}

extension AppPlace {
    /// Куда ведёт строка «Ждут вас» и новость от мастера.
    init(_ target: WaitingItem.Target) {
        switch target {
        case .remark(let id): self = .remark(id)
        case .remarks: self = .remarks
        case .report(let id): self = .report(id)
        case .act(let id): self = .act(id)
        case .contract(let id): self = .contract(id)
        case .acceptance(let room): self = room.map { .acceptRoom($0) } ?? .acceptance
        case .payment(let id): self = .payment(id)
        case .task(let id): self = .task(id)
        case .work(let id): self = .work(id)
        case .schedule: self = .schedule
        case .offers(let id): self = .priceRequest(id)
        case .purchase: self = .shopping
        }
    }
}

extension ProjectWorkspace {
    /// Платежи для «Ждут вас»: сумма — сколько отдать сейчас, без удержанного. Оплачен — есть трата по этому платежу, в какую бы
    /// статью она ни легла: иначе оплаченный так и висел бы «просрочен».
    var waitingPayments: [WaitingSource.Payment] {
        ledger.payments(paymentStages ?? [], contract: paymentContractSum ?? 0).map { line in
            let sum = line.isOpen ? line.now : line.full
            return WaitingSource.Payment(id: line.id, name: line.stage.payee.isEmpty ? line.stage.title.tr : line.stage.payee,
                                         amount: sum > 0 ? CalculationEngine.money(sum) : "", due: line.stage.due, paid: line.isPaid || !line.isOpen)
        }
    }
}

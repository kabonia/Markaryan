import Foundation

// MARK: - Записи объекта, которые Ника меняет сама: задачи, замечания, закупка, оплаты
// Дело (`NikaDeed`) выполняется здесь — на копии данных, без экранов: что получится, что спросить и как вернуть. В приложении
// копию берёт из объекта и записывает обратно `NikaDesk`. Только Foundation; проверка — Tests/NikaBook.

struct NikaBook {
    struct Room: Equatable { var id: UUID; var name: String }
    /// Этап графика платежей: `amount` — сколько положено, `paid` — сколько уже отмечено.
    struct Payment: Equatable { var id: UUID; var title: String; var amount = 0.0; var paid: Double? = nil; var due: Date? = nil }
    /// Кому поручить: имя и связь — из команды объекта.
    struct Person: Equatable { var name: String; var phone: String? = nil; var telegram: String? = nil }

    var tasks: [ProjectTask] = []
    var works = ObjectWorks()
    var list = ShoppingList(projectKey: "", title: "")
    var payments: [Payment] = []
    var rooms: [Room] = []

    /// Слова на языке приложения.
    struct Words {
        var tr: (String) -> String
        /// «25 декабря» и «40 000 ₽».
        var date: (Date) -> String
        var money: (Double) -> String
        var now = Date()
        var calendar = Calendar.current
    }

    // MARK: Что именно сделать

    struct Option: Equatable { var title: String; var deed: NikaDeed }
    enum Ready: Equatable {
        /// Всё ясно. `payment` — перед деньгами спросить: «Отметить оплату: Аванс, 40 000 ₽?».
        case go(NikaDeed, payment: Double?)
        /// Подходят несколько — вопрос и готовое дело на каждый ответ.
        case ask(String, [Option])
        case no(String)
    }

    /// Незакрытое: открытые задачи, некупленное, неоплаченное.
    var things: [NikaThing] {
        var out = tasks.filter { $0.status != .done }.map { NikaThing(id: $0.id, kind: .task, title: $0.title) }
        for item in list.items where !item.isBought { out.append(NikaThing(id: item.id, kind: .purchase, title: item.name)) }
        for stage in payments where stage.paid == nil { out.append(NikaThing(id: stage.id, kind: .payment, title: stage.title, amount: stage.amount)) }
        return out
    }
    private var closed: [NikaThing] {
        var out = tasks.filter { $0.status == .done }.map { NikaThing(id: $0.id, kind: .task, title: $0.title) }
        for item in list.items where item.isBought { out.append(NikaThing(id: item.id, kind: .purchase, title: item.name)) }
        for stage in payments where stage.paid != nil { out.append(NikaThing(id: stage.id, kind: .payment, title: stage.title)) }
        return out
    }

    func ready(_ deed: NikaDeed, _ words: Words) -> Ready {
        let mark: NikaMark, again: (NikaMark) -> NikaDeed
        switch deed {
        case .mark(let m): mark = m; again = { .mark($0) }
        case .move(let m, let to): mark = m; again = { .move($0, to: to) }
        default: return .go(deed, payment: nil)
        }
        func chosen(_ thing: NikaThing) -> NikaMark { NikaMark(name: thing.title, kind: thing.kind, id: thing.id, amount: mark.amount ?? thing.amount) }
        switch NikaThing.find(mark, in: things.map { thing in var thing = thing; thing.title = words.tr(thing.title); return thing }) {
        case .one(let thing):
            let one = chosen(thing)
            guard case .mark = deed, thing.kind == .payment else { return .go(again(one), payment: nil) }
            guard let amount = one.amount, amount > 0 else { return .no(String(format: words.tr("Сколько заплатили за «%@»?"), thing.title)) }
            return .go(again(one), payment: amount)
        case .several(let found):
            let names = found.map { "«" + $0.title + "»" }
            let line = String(format: words.tr("%@ или %@"), names.dropLast().joined(separator: ", "), names[names.count - 1])
            return .ask(String(format: words.tr("Что из этого: %@?"), line), found.map { Option(title: $0.title, deed: again(chosen($0))) })
        case .none:
            // Уже отмечено — так и сказать, а не «нет такой задачи».
            if case .mark = deed, let name = mark.name, case .one(let thing) = NikaThing.find(NikaMark(name: name, kind: mark.kind), in: closed) {
                return .no(String(format: words.tr("Уже отмечено: %@"), words.tr(thing.title)))
            }
            let name = mark.name ?? ""
            switch mark.kind {
            case .task: return .no(name.isEmpty ? words.tr("Открытых задач нет") : String(format: words.tr("Нет такой задачи: %@"), name))
            case .purchase: return .no(String(format: words.tr("В списке нет: %@"), name))
            case .payment: return .no(payments.isEmpty ? words.tr("Графика платежей ещё нет") : name.isEmpty ? words.tr("Всё уже оплачено") : String(format: words.tr("Нет такого этапа: %@"), name))
            case nil: return .no(String(format: words.tr("«%@» нет среди задач, покупок и платежей"), name))
            }
        }
    }

    /// Ответ на «Что из этого?»: по имени («аванс») или по счёту («первый», «второе»).
    static func pick(_ reply: String, from options: [Option]) -> Option? {
        let titles = options.map(\.title), hits = AssistantNames.best(reply, in: titles)
        if hits.count == 1 { return options[hits[0]] }
        let order = [["перв", "1", "first", "primer", "第一", "一"], ["втор", "2", "second", "segund", "第二", "二"], ["трет", "3", "third", "tercer", "第三", "三"], ["четверт", "4", "fourth", "cuart", "第四", "四"]]
        let words = AssistantVocabulary.words(reply)
        return order.firstIndex { stems in words.contains { word in stems.contains { word.hasPrefix($0) } } }.flatMap { options.indices.contains($0) ? options[$0] : nil }
    }

    // MARK: Сделать

    struct Done: Equatable { var title: String; var detail: String? = nil; var undo: NikaUndo }

    /// Записать. nil — делать нечего: вещи уже нет или отметка стоит.
    mutating func make(_ deed: NikaDeed, person: Person? = nil, _ words: Words) -> Done? {
        switch deed {
        case .task(let title, let when, let who):
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let task = ProjectTask(title: clean, assignee: person?.name ?? who.map(NikaPeople.title) ?? "", dueDate: when?.due(words.calendar), assigneePhone: person?.phone, assigneeTelegram: person?.telegram)
            tasks.insert(task, at: 0)
            let said = when.map { String(format: words.tr("Задача на %@: %@"), NikaDeed.when($0, now: words.now, calendar: words.calendar, tr: words.tr, date: words.date), clean) }
            return Done(title: said ?? String(format: words.tr("Задача: %@"), clean), detail: task.assignee.isEmpty ? nil : task.assignee, undo: NikaUndo([.task(task.id)]))
        case .move(let mark, let when):
            let date = when.due(words.calendar), said = NikaDeed.when(when, now: words.now, calendar: words.calendar, tr: words.tr, date: words.date)
            if mark.kind == .payment {
                guard let i = payments.firstIndex(where: { $0.id == mark.id }), payments[i].paid == nil, payments[i].due != when.day else { return nil }
                let before = payments[i].due
                payments[i].due = when.day
                return Done(title: String(format: words.tr("Новый срок — %@: %@"), said, words.tr(payments[i].title)), undo: NikaUndo([.due(payments[i].id, before, when.day)]))
            }
            guard let i = tasks.firstIndex(where: { $0.id == mark.id }), tasks[i].dueDate != date else { return nil }
            let before = tasks[i]
            tasks[i].dueDate = date
            return Done(title: String(format: words.tr("Новый срок — %@: %@"), said, before.title), undo: NikaUndo([.oldTask(before, tasks[i])]))
        case .mark(let mark):
            switch mark.kind {
            case .task:
                guard let i = tasks.firstIndex(where: { $0.id == mark.id }), tasks[i].status != .done else { return nil }
                let before = tasks[i]
                tasks[i].status = .done
                return Done(title: String(format: words.tr("Выполнено: %@"), before.title), undo: NikaUndo([.oldTask(before, tasks[i])]))
            case .purchase:
                guard let id = mark.id, let before = list.item(id), !before.isBought else { return nil }
                if let amount = mark.amount, amount > 0, before.effectivePrice == nil, case let count = before.buyCount(reserve: list.reserve), count > 0 {
                    // Назвали, сколько отдали за всё, — цена штуки, чтобы трату можно было записать из списка.
                    var priced = before
                    priced.actualPrice = amount / count
                    list.update(priced)
                }
                list.setStatus(.bought, of: id, now: words.now)
                guard let after = list.item(id) else { return nil }
                return Done(title: String(format: words.tr("Куплено: %@"), words.tr(before.name)), detail: after.effectivePrice == nil ? words.tr("Укажите цену — запишем в траты") : nil, undo: NikaUndo([.oldItem(before, after)]))
            case .payment:
                guard let i = payments.firstIndex(where: { $0.id == mark.id }), payments[i].paid == nil, let amount = mark.amount ?? (payments[i].amount > 0 ? payments[i].amount : nil), amount > 0, amount < 1e12 else { return nil }
                payments[i].paid = amount
                return Done(title: String(format: words.tr("Оплачено: %@"), words.tr(payments[i].title)), detail: words.money(amount), undo: NikaUndo([.paid(payments[i].id, amount)]))
            case nil: return nil
            }
        case .remark(let text, let name):
            let room = name.flatMap { name in AssistantNames.best(name, in: rooms.map(\.name)).first.map { rooms[$0] } }
            let remark = Remark(number: works.nextRemarkNumber, title: text, roomID: room?.id, place: room == nil ? name ?? "" : "")
            works.remarks.append(remark)
            return Done(title: String(format: words.tr("Замечание %lld: %@"), remark.number, text), detail: room?.name ?? name, undo: NikaUndo([.remark(remark.id)]))
        case .buy(let wanted):
            var steps: [NikaUndo.Step] = [], said: [String] = []
            for one in wanted {
                let before = list.items
                guard let id = list.addCustom(name: one.name, unit: one.unit ?? "шт", count: one.count ?? 1, now: words.now), let item = list.item(id) else { continue }
                steps.append(before.first { $0.id == id }.map { .oldItem($0, item) } ?? .item(id))
                said.append(words.tr(item.name) + " — " + item.buyText(reserve: list.reserve))
            }
            return steps.isEmpty ? nil : Done(title: String(format: words.tr("В списке: %@"), said.joined(separator: ", ")), undo: NikaUndo(steps))
        case .reach: return nil
        }
    }

    // MARK: Вернуть

    /// Вернуть как было — всё или ничего. false — возвращать нечего: запись удалили, поменяли руками или замечание уже ушло мастеру.
    mutating func revert(_ undo: NikaUndo) -> Bool {
        var book = self
        for step in undo.steps.reversed() {
            switch step {
            case .task(let id):
                guard let i = book.tasks.firstIndex(where: { $0.id == id }) else { return false }
                book.tasks.remove(at: i)
            case .oldTask(let before, let after):
                guard let i = book.tasks.firstIndex(where: { $0.id == before.id }), book.tasks[i] == after else { return false }
                book.tasks[i] = before
            case .remark(let id):
                guard let i = book.works.remarks.firstIndex(where: { $0.id == id }), book.works.remarks[i].status == .open else { return false }
                book.works.remarks.remove(at: i)
            case .item(let id):
                guard book.list.item(id) != nil else { return false }
                book.list.items.removeAll { $0.id == id }
            case .oldItem(let before, let after):
                guard book.list.item(before.id) == after else { return false }
                book.list.update(before)
            case .paid(let id, let amount):
                guard let i = book.payments.firstIndex(where: { $0.id == id }), let paid = book.payments[i].paid, abs(paid - amount) < 0.01 else { return false }
                book.payments[i].paid = nil
            case .due(let id, let before, let after):
                guard let i = book.payments.firstIndex(where: { $0.id == id }), book.payments[i].due == after else { return false }
                book.payments[i].due = before
            }
        }
        self = book
        return true
    }
}

/// Как вернуть дело Ники: что убрать и что сделать прежним. Живёт в журнале «Что делал ИИ» — работает и после перезапуска.
struct NikaUndo: Codable, Equatable {
    enum Step: Codable, Equatable {
        /// Новая запись — убрать.
        case task(UUID), remark(UUID), item(UUID)
        /// Было → стало: возвращаем, только если с тех пор не меняли.
        case oldTask(ProjectTask, ProjectTask)
        case oldItem(ShoppingItem, ShoppingItem)
        /// Отметка оплаты и её сумма.
        case paid(UUID, Double)
        /// Срок платежа: был → стал.
        case due(UUID, Date?, Date)
    }

    var steps: [Step]
    init(_ steps: [Step]) { self.steps = steps }
}

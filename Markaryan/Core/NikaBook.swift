import Foundation

// MARK: - Записи объекта, которые Ника меняет сама: задачи, замечания, закупка, оплаты
// Дело (`NikaDeed`) выполняется здесь — на копии данных, без экранов: что получится, что спросить и как вернуть. В приложении
// копию берёт из объекта и записывает обратно `NikaDesk`. Только Foundation; проверка — Tests/NikaBook.

struct NikaBook {
    /// `look` — отделка выбранного дизайна; nil — дизайна у комнаты ещё нет.
    struct Room: Equatable { var id: UUID; var name: String; var look: FinishLook? = nil }
    /// Этап графика платежей: `amount` — сколько платить сейчас (у удержанного остатка — он), `paid` — сколько заплачено, когда платить
    /// больше нечего; `before` — сколько заплачено раньше по ещё открытому этапу.
    struct Payment: Equatable {
        var id: UUID
        var title: String
        var amount = 0.0
        var paid: Double? = nil
        var due: Date? = nil
        var before = 0.0
        var total: Double { paid ?? before }
    }
    /// Кому поручить: имя и связь — из команды объекта.
    struct Person: Equatable { var name: String; var phone: String? = nil; var telegram: String? = nil }

    var tasks: [ProjectTask] = []
    var works = ObjectWorks()
    var list = ShoppingList(projectKey: "", title: "")
    var payments: [Payment] = []
    var rooms: [Room] = []
    /// Заготовка замечания: мастер, который там работал, и срок — как в форме замечания (`store.remarkDraft`).
    var draft: (Room?) -> RemarkDraft = { RemarkDraft(roomID: $0?.id, room: $0?.name ?? "") }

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
        case .like(let from, let name, let surfaces):
            func found(_ name: String) -> Room? { AssistantNames.best(name, in: rooms.map { words.tr($0.name) }).first.map { rooms[$0] } }
            guard let sample = found(from) else { return .no(String(format: words.tr("Нет комнаты «%@»"), from)) }
            guard let look = sample.look, !look.isEmpty else { return .no(String(format: words.tr("В комнате «%@» отделка ещё не выбрана"), words.tr(sample.name))) }
            let others = rooms.filter { $0.id != sample.id }
            let target = name.flatMap(found) ?? (name == nil && others.count == 1 ? others[0] : nil)
            guard let target, target.id != sample.id else {
                let options = others.prefix(4).map { Option(title: words.tr($0.name), deed: .like(from, room: words.tr($0.name), surfaces: surfaces)) }
                return options.isEmpty ? .no(words.tr("Комната пока одна: повторять отделку негде")) : .ask(words.tr("В какой комнате сделать?"), Array(options))
            }
            return .go(.like(words.tr(sample.name), room: words.tr(target.name), surfaces: surfaces), payment: nil)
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
        func has(_ stems: [String], in words: [String]) -> Bool {
            words.contains { word in stems.contains { $0.count == 1 ? word == $0 : word.hasPrefix($0) && !word.hasPrefix("вторник") } }
        }
        // Длинная фраза — уже новая просьба: «напомни во вторник», «задача на 15 января», «нет, на втором этаже».
        let words = AssistantVocabulary.words(reply)
        guard words.count <= 4, !words.contains(where: ["не", "на", "в", "во", "к", "not", "on", "in"].contains), let place = order.firstIndex(where: { has($0, in: words) }) else { return nil }
        // «Второй» при «Втором этапе» и «Третьем этапе» — название, а не место в списке.
        let named = options.indices.filter { has(order[place].filter { $0.count > 1 }, in: AssistantVocabulary.words(titles[$0])) }
        return named.count == 1 ? options[named[0]] : options.indices.contains(place) ? options[place] : nil
    }

    // MARK: Сделать

    struct Done: Equatable { var title: String; var detail: String? = nil; var undo: NikaUndo }

    /// Записать. nil — делать нечего: вещи уже нет или отметка стоит.
    mutating func make(_ deed: NikaDeed, person: Person? = nil, _ words: Words) -> Done? {
        switch deed {
        case .task(let title, let when, let who):
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            var task = ProjectTask(title: clean, assignee: person?.name ?? who.map(NikaPeople.title) ?? "", dueDate: when?.due(words.calendar), createdAt: words.now, assigneePhone: person?.phone, assigneeTelegram: person?.telegram)
            // Назвали час — он важен и в сроке, и в напоминании.
            if let moment = when?.moment(words.calendar) { task = task.reminding(at: moment, timed: true) }
            tasks.insert(task, at: 0)
            let said = when.map { String(format: words.tr(Self.reminds(task, words) ? "Напомню %@: %@" : "Задача на %@: %@"), NikaDeed.when($0, now: words.now, calendar: words.calendar, tr: words.tr, date: words.date), clean) }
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
            let before = tasks[i], clock = before.clock.map { words.calendar.dateComponents([.hour, .minute], from: $0) }
            tasks[i].dueDate = date
            if let moment = when.moment(words.calendar) {
                tasks[i] = tasks[i].reminding(at: moment, timed: true)
            } else if let clock, let moment = words.calendar.date(byAdding: .minute, value: (clock.hour ?? 0) * 60 + (clock.minute ?? 0), to: when.day) {
                // «Перенеси на пятницу»: час приезда остаётся прежним.
                tasks[i].dueDate = moment
            }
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
                let earlier = payments[i].before
                payments[i].paid = earlier + amount
                payments[i].before = 0
                return Done(title: String(format: words.tr("Оплачено: %@"), words.tr(payments[i].title)), detail: words.money(amount), undo: NikaUndo([.paid(payments[i].id, amount)], earlier: earlier > 0 ? [payments[i].id: earlier] : nil))
            case nil: return nil
            }
        case .remark(let text, let name):
            let room = name.flatMap { name in AssistantNames.best(name, in: rooms.map(\.name)).first.map { rooms[$0] } }
            var form = draft(room)
            form.title = text
            if room == nil { form.place = name ?? "" }
            let remark = works.add(form, at: words.now)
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
        case .work(let title, let name, let start, let days, let who):
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let room = name.flatMap { name in AssistantNames.best(name, in: rooms.map { words.tr($0.name) }).first.map { rooms[$0] } }
            let place = room?.name ?? name ?? ""
            // День не назвали — после последней работы в этой комнате, а если их нет — завтра.
            let tomorrow = words.calendar.date(byAdding: .day, value: 1, to: words.calendar.startOfDay(for: words.now)) ?? words.now
            let last = works.schedule.filter { $0.kind == .work && $0.status != .done && !place.isEmpty && $0.place == place }.map(\.end).max()
            let after = last.flatMap { words.calendar.date(byAdding: .day, value: 1, to: words.calendar.startOfDay(for: $0)) }
            let from = start?.day ?? max(after ?? tomorrow, tomorrow)
            let end = words.calendar.date(byAdding: .day, value: max(1, days ?? 1) - 1, to: from) ?? from
            var work = WorkItem(title: clean, place: place, start: from, end: end)
            work.assignee = person?.name ?? who.map(NikaPeople.title) ?? ""
            works.schedule.append(work)
            let span = from == end ? words.date(from) : words.date(from) + " — " + words.date(end)
            let detail = [place.isEmpty ? "" : words.tr(place), span, work.assignee].filter { !$0.isEmpty }.joined(separator: ", ")
            return Done(title: String(format: words.tr("В графике: %@"), clean), detail: detail, undo: NikaUndo([.work(work.id)]))
        case .like(let from, let name, let surfaces):
            func index(_ name: String?) -> Int? { name.flatMap { AssistantNames.best($0, in: rooms.map { words.tr($0.name) }).first } }
            guard let sample = index(from), let target = index(name), sample != target, let look = rooms[sample].look else { return nil }
            let before = rooms[target].look, after = (before ?? FinishLook()).taking(look, surfaces: surfaces)
            guard after != before else { return nil }
            rooms[target].look = after
            let title = String(format: words.tr("Как в «%@»: %@"), words.tr(rooms[sample].name), words.tr(rooms[target].name))
            return Done(title: title, detail: look.line(surfaces, tr: words.tr), undo: NikaUndo([.look(rooms[target].id, before, after)]))
        case .reach, .photo, .recall: return nil
        }
    }

    /// Напоминание и правда придёт в этот день, а не накануне: тогда честно «Напомню завтра в 9:00».
    private static func reminds(_ task: ProjectTask, _ words: Words) -> Bool {
        guard let due = task.dueDate else { return false }
        let moments = TaskMoments.list(due: due, remindAt: task.remindAt, timed: task.timed == true, since: words.now, now: words.now, calendar: words.calendar)
        return moments.first.map { words.calendar.isDate($0.date, inSameDayAs: due) } ?? false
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
                // `amount` — эта оплата; раньше заплаченное по этапу остаётся.
                let was = undo.earlier?[id] ?? 0
                guard let i = book.payments.firstIndex(where: { $0.id == id }), abs(book.payments[i].total - was - amount) < 0.01 else { return false }
                book.payments[i].paid = nil
                book.payments[i].before = was
            case .work(let id):
                guard let i = book.works.schedule.firstIndex(where: { $0.id == id }), book.works.schedule[i].status == .waiting else { return false }
                book.works.schedule.remove(at: i)
            case .look(let id, let before, let after):
                guard let i = book.rooms.firstIndex(where: { $0.id == id }), book.rooms[i].look == after else { return false }
                book.rooms[i].look = before
            case .due(let id, let before, let after):
                guard let i = book.payments.firstIndex(where: { $0.id == id }), book.payments[i].due == after else { return false }
                book.payments[i].due = before
            }
        }
        self = book
        return true
    }
}

extension NikaBook {
    /// Ответ по снимку — замечанием: первое предложение — «что не так» (не длиннее 90), остальное — подробности. Разметка ответа
    /// («**», «#», «- ») в замечание не попадает.
    static func remarkWords(_ answer: String) -> (title: String, rest: String) {
        let lines = answer.replacingOccurrences(of: "**", with: "").components(separatedBy: .newlines).map { line -> String in
            var line = line.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "#-•*".contains(first) { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
            return line
        }.filter { !$0.isEmpty }
        guard let first = lines.first else { return ("", "") }
        var title = first, rest = lines.dropFirst().joined(separator: "\n")
        // Конец предложения — точка перед пробелом или китайская: «0.5 мм» и «т.е.» не режем посередине числа.
        if let end = first.range(of: #"[.!?](?= )|[。！？]"#, options: .regularExpression), end.upperBound < first.endIndex {
            title = String(first[..<end.lowerBound])
            rest = first[end.upperBound...].trimmingCharacters(in: .whitespaces) + (rest.isEmpty ? "" : "\n" + rest)
        }
        while let last = title.last, ".:。：".contains(last) { title.removeLast() }
        guard title.count > 90 else { return (title, rest) }
        // Длинное — до целого слова; полный текст остаётся в подробностях.
        let cut = String(title.prefix(89)), space = cut.lastIndex(of: " ")
        return ((space.map { String(cut[..<$0]) } ?? cut) + "…", [title, rest].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

/// Отделка комнаты — то, что повторяют «как в спальне»: стены, пол, потолок. Мебель остаётся своя.
struct FinishLook: Codable, Equatable {
    var walls = DesignFinish(), floor = DesignFinish(), ceiling = DesignFinish()
    var skirting: String?

    var isEmpty: Bool { [walls, floor, ceiling].allSatisfy { $0.isEmpty && $0.color.isEmpty && $0.pattern.isEmpty } }

    /// Поверхности образца; пусто — все, которые у него выбраны.
    func taking(_ sample: FinishLook, surfaces: [AssistantSurface]) -> FinishLook {
        var out = self
        func take(_ surface: AssistantSurface, _ finish: DesignFinish, _ path: WritableKeyPath<FinishLook, DesignFinish>) {
            guard surfaces.isEmpty || surfaces.contains(surface), !finish.isEmpty || !finish.color.isEmpty || !finish.pattern.isEmpty else { return }
            out[keyPath: path] = finish
        }
        take(.walls, sample.walls, \.walls)
        take(.floor, sample.floor, \.floor)
        take(.ceiling, sample.ceiling, \.ceiling)
        if surfaces.isEmpty || surfaces.contains(.floor), let skirting = sample.skirting { out.skirting = skirting }
        return out
    }

    /// «стены — шалфей, матовая; пол — дуб».
    func line(_ surfaces: [AssistantSurface] = [], tr: (String) -> String) -> String {
        let parts: [(AssistantSurface, String, DesignFinish)] = [(.walls, "стены", walls), (.floor, "пол", floor), (.ceiling, "потолок", ceiling)]
        return parts.filter { surfaces.isEmpty || surfaces.contains($0.0) }.compactMap { _, name, finish in
            let words = finish.material.isEmpty ? finish.details : finish.material
            return words.isEmpty ? nil : tr(name) + " — " + words
        }.joined(separator: "; ")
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
        /// Новая работа графика — убрать, пока её не начали.
        case work(UUID)
        /// Отделка комнаты: была (nil — дизайна не было) → стала.
        case look(UUID, FinishLook?, FinishLook)
    }

    var steps: [Step]
    /// Сколько по этапу заплатили до этой отметки (удержанный остаток отдают отдельно).
    var earlier: [UUID: Double]?
    init(_ steps: [Step], earlier: [UUID: Double]? = nil) {
        self.steps = steps
        self.earlier = earlier
    }
}

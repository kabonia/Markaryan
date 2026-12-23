import Foundation
#if canImport(UIKit)
import UIKit

// MARK: - Дело Ники на данных открытого объекта
// `ready` говорит, всё ли ясно (о какой вещи речь, какая сумма), `perform` записывает и возвращает, как отменить. Одинаково для
// голоса, чата и Siri: экраны только показывают ответ. Правила и отмена — `NikaBook` (проверяется без приложения).

@MainActor enum NikaDesk {
    struct Done {
        /// Что сказать: «Задача на завтра, 9:00: Позвонить плиточнику».
        var title: String
        var detail: String?
        /// Место карты с кнопкой «Показать» (`AppGuide.open`).
        var place: String?
        var undo: NikaUndo
    }

    /// Всё ли ясно: сделать, спросить «Что из этого?» или сказать, почему не выйдет.
    static func ready(_ deed: NikaDeed, store: AppStore) -> NikaBook.Ready {
        if case .remark = deed, !store.inObject || store.activeProjectID == nil { return .no("Замечания живут в объекте: откройте или создайте его".tr) }
        return book(store).ready(deed, words)
    }

    /// Вопрос перед деньгами — тем же языком, что у остальных действий: «Отметить оплату: Аванс, 40 000 ₽?».
    static func risk(_ ready: NikaBook.Ready) -> AssistantRisk? {
        guard case .go(.mark(let mark), let amount?) = ready else { return nil }
        return .payStage(mark.name ?? "", amount: amount)
    }

    /// Записать то, что подтвердил `ready`. nil — делать нечего: вещи уже нет или отметка стоит.
    static func perform(_ deed: NikaDeed, store: AppStore) -> Done? {
        let before = book(store)
        var after = before
        guard let done = after.make(deed, person: person(deed, store: store), words) else { return nil }
        write(after, over: before, store: store)
        store.track("nika_" + name(deed))
        return Done(title: done.title, detail: done.detail, place: deed.place, undo: done.undo)
    }

    /// Вернуть как было. false — уже поменяли, удалили или замечание ушло мастеру.
    static func revert(_ undo: NikaUndo, store: AppStore) -> Bool {
        let before = book(store)
        var after = before
        guard after.revert(undo) else { return false }
        write(after, over: before, store: store)
        return true
    }

    // MARK: Кому позвонить и написать

    /// Люди по имени, роли или специальности: сначала команда объекта, потом «Мои мастера». Имя назвали — только они.
    static func people(_ reach: NikaReach, store: AppStore) -> [VoiceContactCandidate] {
        let team = store.projectTeam, book = ContactsBook.shared.contacts
        guard let name = reach.name, !name.isEmpty else { return VoiceContactMatcher.candidates(role: reach.role, trade: reach.trade, team: team, book: book) }
        var out: [VoiceContactCandidate] = [], seen = Set<String>()
        for i in NikaPeople.find(name, in: team.map(\.name)) {
            let one = team[i], linked = one.contactID.flatMap { id in book.first { $0.id == id } }
            let phone = one.phone ?? linked?.phone
            seen.insert(phone.flatMap(PhoneRU.normalize) ?? one.name)
            out.append(VoiceContactCandidate(id: "team-" + one.id.uuidString, name: one.name, detail: ContactRole(rawValue: one.role)?.title.tr ?? one.role, phone: phone,
                                             telegram: one.telegram ?? linked?.telegram, fromTeam: true))
        }
        for i in NikaPeople.find(name, in: book.map(\.name)) where seen.insert(book[i].phone.flatMap(PhoneRU.normalize) ?? book[i].name).inserted {
            out.append(VoiceContactCandidate(id: "book-" + book[i].id.uuidString, name: book[i].name, detail: book[i].subtitle, phone: book[i].phone, telegram: book[i].telegram, fromTeam: false))
        }
        return out
    }

    // MARK: Журнал «Что делал ИИ»

    static let undoKind = "nika"

    /// Строка журнала с «Отменить»: что вернуть и в каком объекте.
    static func journal(_ undo: NikaUndo, project: UUID?) -> AIUndo? {
        guard let data = try? JSONEncoder().encode(undo), let steps = String(data: data, encoding: .utf8) else { return nil }
        var values = ["steps": steps]
        if let project { values["project"] = project.uuidString }
        return AIUndo(kind: undoKind, values: values)
    }

    private static var installed = false
    /// Кнопка «Отменить» в журнале — и после перезапуска. Звать при запуске и перед первой записью.
    static func installJournalUndo() {
        guard !installed else { return }
        installed = true
        AIActionLog.shared.handleUndo(undoKind) { undo in
            // Журнал зовёт отмену на том же потоке, что и кнопку, — главном.
            MainActor.assumeIsolated {
                guard let steps = undo["steps"], let change = try? JSONDecoder().decode(NikaUndo.self, from: Data(steps.utf8)) else { return false }
                let store = SmetaIntentStore.store()
                guard let project = undo.uuid("project"), project != store.activeProjectID else { return revert(change, store: store) }
                guard store.projectWorkspaces.contains(where: { $0.id == project }) else { return false }
                return SmetaIntentStore.within(project, store: store) { revert(change, store: store) }
            }
        }
    }

    static func name(_ deed: NikaDeed) -> String {
        switch deed {
        case .task: return "task"
        case .move: return "move"
        case .mark: return "mark"
        case .remark: return "remark"
        case .buy: return "buy"
        case .reach: return "reach"
        }
    }

    // MARK: Данные объекта

    private static var words: NikaBook.Words {
        NikaBook.Words(tr: { $0.tr }, date: { $0.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: AppLanguage.code))) }, money: { CalculationEngine.money($0) })
    }
    private static func listKey(_ store: AppStore) -> String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }

    private static func book(_ store: AppStore) -> NikaBook {
        let stages = store.paymentStages, amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        // Список собирается так же, как на экране «Закупка»: посчитанное в объекте — уже в нём.
        var list = ShoppingListStore().load(listKey(store)) ?? ShoppingList(projectKey: listKey(store), title: store.projectDisplayName)
        list.dropMissingRooms(existing: Set(store.floorPlans.map(\.id)))
        for payload in ShoppingImportPayload.project(store: store) { list.merge(payload.lines, from: payload.source, automatic: true) }
        var payments: [NikaBook.Payment] = []
        for (i, stage) in stages.enumerated() {
            let amount = i < amounts.count ? amounts[i] : 0
            payments.append(NikaBook.Payment(id: stage.id, title: stage.title, amount: amount, paid: store.paymentPaid(stage), due: stage.due))
        }
        let rooms = store.floorPlans.map { NikaBook.Room(id: $0.id, name: $0.name.tr) }
        return NikaBook(tasks: store.projectTasks, works: store.objectWorks, list: list, payments: payments, rooms: rooms)
    }

    /// Записать только то, что поменялось, и теми же функциями, что у экранов.
    private static func write(_ after: NikaBook, over before: NikaBook, store: AppStore) {
        if after.tasks != before.tasks { store.projectTasks = after.tasks }
        if after.works != before.works { store.updateWorks { $0 = after.works } }
        if after.list != before.list { try? ShoppingListStore().save(after.list) }
        for (new, old) in zip(after.payments, before.payments) {
            guard new != old, let stage = store.paymentStages.first(where: { $0.id == new.id }) else { continue }
            if new.due != old.due { store.setPaymentStages(store.paymentStages.map { var one = $0; if one.id == new.id { one.due = new.due }; return one }) }
            if new.paid != old.paid { if let paid = new.paid { store.markPaymentPaid(stage, amount: paid) } else { store.unmarkPaymentPaid(stage) } }
        }
    }

    /// Кому задача: человек из команды или «Моих мастеров», иначе роль словом: «плиточник».
    private static func person(_ deed: NikaDeed, store: AppStore) -> NikaBook.Person? {
        guard case .task(_, _, let who?) = deed else { return nil }
        var reach = NikaReach(name: who)
        if people(reach, store: store).isEmpty { reach = NikaReach(role: AssistantVocabulary.contactRole(who), trade: AssistantVocabulary.contactTrade(who)) }
        if let one = people(reach, store: store).first { return NikaBook.Person(name: one.name, phone: one.phone, telegram: one.telegram) }
        guard reach.role != nil || reach.trade != nil else { return nil }
        return NikaBook.Person(name: VoiceContactMatcher.whoText(role: reach.role, trade: reach.trade))
    }
}
#endif

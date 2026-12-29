import Foundation

// MARK: - Что видят другие участники, а что остаётся на этом iPhone
//
// По коду уходит сам объект (ProjectWorkspace), а рядом с ним на iPhone живут файлы: фото, рендеры, сметы по документам,
// макет дома. Одна таблица — и на обещание до приглашения, и на саму отправку (ObjectSync.payload вырезает ровно то, что
// здесь помечено «не уходит»). Новое поле объекта без строки в таблице не проходит тест (Tests/ObjectPeople).
// Только Foundation.

enum SharedObject {
    /// Строка обещания и то, о чём она.
    struct Part: Equatable {
        /// Русский ключ.
        let title: String
        /// Поля ProjectWorkspace, где это лежит; «works.contracts» — поле внутри «Работ».
        var fields: [String] = []
        /// Что лежит рядом с объектом своими файлами (виды — UserDataKind) или вырезается перед отправкой.
        var files: [String] = []
        /// false — поле в объекте есть, но в отправку не идёт.
        var sent = true
    }

    static let parts: [Part] = [
        Part(title: "Комнаты, размеры и расстановка мебели", fields: ["floorPlans"]),
        Part(title: "Материалы и цены объекта", fields: ["roomWorks", "priceSettings"]),
        Part(title: "Бюджет, траты и чеки", fields: ["budgetItems", "budgetLimit", "money"]),
        Part(title: "Сумма последней сметы", fields: [EstimateNote.field]),
        Part(title: "Платежи по договору", fields: ["paymentStages", "paymentContractSum"]),
        Part(title: "Договоры с мастерами", fields: ["works.contracts"]),
        Part(title: "График, задачи и отчёты", fields: ["works", "tasks", "milestones"]),
        Part(title: "Замечания, приёмка и акты", fields: ["works", "checklistDone"]),
        Part(title: "Закупка", fields: ["shopping"], files: ["shopping"]),
        Part(title: "Паспорт объекта и журнал решений", fields: ["passport", "diary"]),
        Part(title: "Люди, которых вы отметили «Видно участникам объекта»", fields: ["team"]),

        Part(title: "Фото объекта", fields: ["projectPhotos"], files: ["projectPhoto"], sent: false),
        Part(title: "Рендеры, прогулки и панорамы",
             files: ["walk", "live360", "myFile", "studioRender", "presentation", "roomLook", "objectPicture", "panorama", "photoDesign"]),
        Part(title: "Сметы по документам и расчёты", files: ["docEstimate", "calculation", "marketEstimate", "savedResult"]),
        Part(title: "Макет дома, участок, сканы и свои 3D‑модели", files: ["houseScan", "roomScan", "photoScan", "parcel", "importedModel"]),
        Part(title: "Правки электрики и воды", files: ["engineering"]),
        Part(title: "Заметки о людях и скрытые телефоны", files: ["team.note", "team.private"])
    ]

    /// Поля без строки в обещании: номер объекта, отметки правок и удалений — по ним сливаются изменения.
    static let service: Set<String> = ["id", "stamps", "deletedIDs"]

    /// Поля, которые отправка добавляет к объекту сама.
    static let added: Set<String> = [EstimateNote.field]

    /// Что вырезать перед отправкой.
    static var kept: Set<String> { Set(parts.filter { !$0.sent }.flatMap(\.fields)) }

    /// Увидит и сможет менять. `fields` — поля, которые есть у объекта на самом деле: чего нет, того не обещаем.
    static func sees(_ fields: Set<String>) -> [String] {
        let there = fields.union(added)
        return parts.filter { $0.sent && !there.isDisjoint(with: $0.fields) }.map(\.title)
    }

    /// Останется только на этом iPhone.
    static func stays(_ fields: Set<String>) -> [String] {
        let there = fields.union(added)
        return parts.filter { !$0.files.isEmpty && (!$0.sent || there.isDisjoint(with: $0.fields)) }.map(\.title)
    }

    /// Поля объекта, про которые таблица молчит: для теста.
    static func unlisted(_ fields: Set<String>) -> Set<String> {
        fields.subtracting(service).subtracting(parts.flatMap(\.fields))
    }

    // MARK: Смета у другого участника

    /// Что записать в объект о смете: своя новее чужой — своя; своей больше нет — убираем только свою запись, чужую не
    /// трогаем (её iPhone уберёт её сам).
    static func estimate(mine: EstimateNote?, known: EstimateNote?, mark: String, now: Date = Date()) -> EstimateNote? {
        guard let mine else {
            guard var old = known, old.mark == mark, old.total > 0 else { return known }
            old.total = 0
            old.at = now
            return old
        }
        if let known, known.mark != mark, known.total > 0, known.at > mine.at { return known }
        return mine
    }

    // MARK: Слова

    /// Вместо снимка, которого на этом iPhone нет. `shared` — объект общий или был общим; иначе снимок просто стёрли.
    static func missingPhoto(shared: Bool, author: String = "") -> String {
        guard shared else { return "Этого фото нет на iPhone".tr }
        let name = author.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Фото на iPhone того, кто снял".tr : String(format: "Фото на iPhone: %@".tr, name)
    }

    /// Сообщение «Попросить прислать»: о чём снимок и какой это объект.
    static func photoRequest(about: String, object: String) -> String {
        String(format: "Пришлите, пожалуйста, фото: %1$@. Объект «%2$@».".tr, about, object)
    }

    /// Сообщение «Попросить файл»: смета сама по коду не передаётся.
    static func estimateRequest(_ note: EstimateNote, sum: String, object: String) -> String {
        String(format: "Пришлите, пожалуйста, смету файлом: %1$@, %2$@. Объект «%3$@».".tr, note.title.isEmpty ? "смета".tr : note.title, sum, object)
    }
}

/// Кому предназначена копия объекта на сервере.
enum ObjectCopyKind: String {
    /// Себе, на свои телефоны: команда целиком, с личными людьми и заметками.
    case account
    /// Тем, у кого есть код.
    case code

    /// Ключ рядом с полями объекта; прежние версии его не ставят.
    static let field = "copyKind"
    static func read(_ workspace: Any?) -> ObjectCopyKind? {
        ((workspace as? [String: Any])?[field] as? String).flatMap(ObjectCopyKind.init)
    }
}

/// Последняя смета объекта на iPhone того, у кого лежит её файл: сумма и дата уходят вместе с объектом, сама смета — нет.
struct EstimateNote: Codable, Equatable {
    /// Ключ рядом с полями объекта. Прежние версии приложения его не знают и просто пропускают.
    static let field = "estimateNote"

    /// 0 — смету убрали.
    var total: Double
    var at: Date
    var title: String = ""
    /// Чья: как участник подписал себя (пусто — никак) и хозяин ли он.
    var by: String = ""
    var owner = false
    /// Метка iPhone, который сделал запись: менять и убирать её может только он.
    var mark: String

    /// «Смета у хозяина объекта» · «Смета у участника: Анна».
    var heading: String {
        if owner { return "Смета у хозяина объекта".tr }
        return by.isEmpty ? "Смета у другого участника".tr : String(format: "Смета у участника: %@".tr, by)
    }

    /// Из объекта, каким его прислал сервер; nil — записи нет.
    static func read(_ workspace: Any?) -> EstimateNote? {
        guard let object = (workspace as? [String: Any])?[field], JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(EstimateNote.self, from: data)
    }

    /// Для отправки.
    var json: Any? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}

import Foundation

// MARK: - «Удалить с сервера»: что сервер хранит об этой установке и удаление одним запросом
// GET /v1/account/data — список со счётом, POST /v1/account/delete {"confirm": true} — удалить (server/src/erase.js). Названия — свои,
// по ключу раздела: сервер отвечает по‑русски. Незнакомый ключ (сервер новее) показываем его словами. Только Foundation —
// Tests/FirstRun; запросы — ServerAccount+App.swift.

struct ServerAccount: Decodable, Equatable, Sendable {
    struct Item: Decodable, Equatable, Identifiable, Sendable {
        var key: String
        var title: String?
        var count: Int?
        var id: String { key }

        /// «Общие объекты» — русский ключ, экран переводит `.tr`.
        var name: String { ServerAccount.names[key] ?? title ?? key }
        /// «Общие объекты · 2» — уже переведено.
        var line: String {
            guard let count, count > 0 else { return name.tr }
            return name.tr + " · " + String(count)
        }
    }

    struct Subscription: Decodable, Equatable, Sendable { var until: String? }

    /// Что удалится (`deleted` — то же в ответе на удаление).
    var items: [Item]?
    var deleted: [Item]?
    /// Что останется и почему.
    var kept: [Item]?
    var credits: Int?
    /// Подписка App Store: её отменяет сам человек.
    var subscription: Subscription?

    var stored: [Item] { items ?? [] }
    /// На сервере ничего своего: ни вещей, ни кредитов.
    var isEmpty: Bool { stored.isEmpty && (credits ?? 0) <= 0 }

    private static let names: [String: String] = [
        "objects": "Объекты, открытые по коду", "links": "Ссылки, которые вы отправляли", "crew": "Ссылки мастерам и их ответы",
        "prices": "Запросы цен мастерам", "support": "Сообщения оператору", "estimates": "Сметы по документам",
        "houses": "Сканы дома снаружи", "items": "Предметы и участки в 3D", "videos": "Видеоролики и улучшенные картинки",
        "account": "Аккаунт: имя и способы входа", "drawings": "Файлы для программ: IFC и STEP", "vacancies": "Заявки на сайтах с работой",
        "payments": "Операции с кредитами и покупками — для учёта, без связи с вами", "gift": "Отметка, что подарок новичку уже был",
        "common": "Общие цены и нормы — в них нет, чьи они",
    ]

    /// Что пишем в вопросе перед удалением: одна‑две строки, уже переведено.
    var question: String {
        var parts: [String] = []
        if !stored.isEmpty { parts.append("Удалится".tr + ": " + stored.map(\.line).joined(separator: ", ") + ".") }
        if let credits, credits > 0 { parts.append(String(format: "Сгорит на балансе: %@.".tr, CreditsText.count(credits))) }
        if subscription != nil { parts.append("Подписку отмените в настройках App Store.".tr) }
        parts.append("Вернуть будет нельзя. Объекты и файлы на этом iPhone останутся.".tr)
        return parts.joined(separator: "\n")
    }
}

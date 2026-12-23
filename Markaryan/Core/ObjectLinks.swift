import SwiftUI

/// Что из сделанного вне плана комнаты принадлежит какому объекту: обмеры дома, сметы, расчёты, картинки.
/// Привязка по желанию: результат живёт и без объекта, «В объект» добавляет его туда одним нажатием.
@MainActor final class ObjectLinks: ObservableObject {
    static let shared = ObjectLinks()

    enum Kind: String, CaseIterable {
        case houseScan, docEstimate, calculation, picture, photoScan
        var title: String {
            switch self {
            case .houseScan: "Макеты дома снаружи"
            case .docEstimate: "Сметы"
            case .calculation: "Расчёты"
            case .picture: "Визуализации"
            case .photoScan: "3D‑модели предметов и участка"
            }
        }
        var icon: String {
            switch self {
            case .houseScan: "house.lodge.fill"
            case .docEstimate: "doc.text.fill"
            case .calculation: "function"
            case .picture: "photo.fill"
            case .photoScan: "rotate.3d"
            }
        }
    }

    struct Link: Codable, Equatable, Identifiable {
        var kind: String
        var itemID: String
        var object: UUID
        var title: String
        var subtitle: String?
        var addedAt = Date()
        var id: String { kind + ":" + itemID }
    }

    @Published private(set) var links: [Link] = []
    private let key = "objectLinks.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode([Link].self, from: data) { links = saved }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(links) { UserDefaults.standard.set(data, forKey: key) }
    }

    func object(of kind: Kind, id: String) -> UUID? { links.first { $0.kind == kind.rawValue && $0.itemID == id }?.object }

    func link(_ kind: Kind, id: String, to object: UUID, title: String, subtitle: String? = nil) {
        links.removeAll { $0.kind == kind.rawValue && $0.itemID == id }
        if object != AppStore.looseWorkID {
            links.insert(Link(kind: kind.rawValue, itemID: id, object: object, title: title, subtitle: subtitle), at: 0)
        }
        save()
        guard kind == .docEstimate else { return }
        // Журнал удаления знает, чья теперь смета: прежний объект удалят — смета, которую из него переложили, останется.
        if object != AppStore.looseWorkID { DataLedger.record(.docEstimate, key: id, project: object) } else { DataLedger.forget(.docEstimate, key: id) }
    }

    /// Подпись уже сохранённого (сумма сметы после выбора состава); место в списке и дата не меняются.
    func setSubtitle(_ kind: Kind, id: String, _ subtitle: String) {
        guard let index = links.firstIndex(where: { $0.kind == kind.rawValue && $0.itemID == id }), links[index].subtitle != subtitle else { return }
        links[index].subtitle = subtitle
        save()
    }

    func unlink(_ kind: Kind, id: String) {
        links.removeAll { $0.kind == kind.rawValue && $0.itemID == id }
        save()
        // Смету убрали из объекта — она больше не его: сама в него не вернётся и вместе с ним не удалится.
        if kind == .docEstimate { DataLedger.forget(.docEstimate, key: id) }
    }

    /// Снять связь и запомнить её для «Отменить»: `putBack` вернёт на то же место, с той же датой.
    func take(_ kind: Kind, id: String) -> (link: Link, index: Int)? {
        guard let index = links.firstIndex(where: { $0.kind == kind.rawValue && $0.itemID == id }) else { return nil }
        let link = links[index]
        unlink(kind, id: id)
        return (link, index)
    }

    func putBack(_ taken: (link: Link, index: Int)?) {
        guard let taken else { return }
        links.putBack(taken.link, at: taken.index)
        save()
        if taken.link.kind == Kind.docEstimate.rawValue { DataLedger.record(.docEstimate, key: taken.link.itemID, project: taken.link.object) }
    }

    func items(in object: UUID, kind: Kind) -> [Link] { links.filter { $0.object == object && $0.kind == kind.rawValue } }
    func count(in object: UUID) -> Int { links.filter { $0.object == object }.count }

    func removeAll(object: UUID) {
        links.removeAll { $0.object == object }
        save()
    }

    /// Новый результат: если человек сейчас работает в объекте — сразу туда. Смета — только в объект, для которого её считали:
    /// открыли старую смету или дом, посчитанный из квартиры, — «Сметой» этого объекта они не становятся.
    func autoLink(_ kind: Kind, id: String, title: String, subtitle: String? = nil, store: AppStore) {
        guard store.inObject, let active = store.activeProjectID, object(of: kind, id: id) == nil else { return }
        if kind == .docEstimate, DataLedger.project(of: .docEstimate, key: id) != active { return }
        link(kind, id: id, to: active, title: title, subtitle: subtitle)
    }
}

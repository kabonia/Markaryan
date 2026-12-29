import UIKit

// MARK: - «Моя мебель»: предметы, которые ИИ узнал по фото
//
// Узнали — сразу на диск: за это заплатили. Поставить в комнату можно потом, и в несколько комнат. Фото предмета лежит в
// FurniturePhotos (его же берут рендеры), здесь — список: Application Support/UserFurniture/list.json.

struct UserFurniture: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var english: String
    /// Вид 3D‑модели (`FixtureModel`).
    var kind: String
    var width: Double
    var depth: Double
    var height: Double
    var color: String?
    var material: String?
    /// Ключ фото в FurniturePhotos.
    var photo: String?
    /// Отпечаток снимка: то же фото ещё раз — без второй оплаты.
    var source: String?
    var createdAt = Date()

    /// Предмет для плана комнаты.
    var piece: DesignFurniture {
        var piece = DesignFurniture(name: name, kind: kind, x: 0, y: 0, width: width, depth: depth, rotation: 0, height: height)
        piece.color = color
        piece.material = material
        piece.photo = photo
        return piece
    }
}

@MainActor final class UserFurnitureStore: ObservableObject {
    static let shared = UserFurnitureStore()
    @Published private(set) var items: [UserFurniture]

    private static let list: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("UserFurniture", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("list.json")
    }()

    private init() {
        items = StoreFiles.list(UserFurniture.self, at: Self.list)
    }

    private func save() { if let data = try? JSONEncoder().encode(items) { try? data.write(to: Self.list, options: .atomic) } }

    func found(_ source: String) -> UserFurniture? { items.first { $0.source == source } }

    @discardableResult
    func add(_ item: PhotoItem, source: String) -> UserFurniture {
        let saved = UserFurniture(name: item.title, english: item.english, kind: item.kind, width: item.width, depth: item.depth, height: item.height,
                                  color: item.color, material: item.furnitureMaterial,
                                  photo: FurniturePhotos.save(item.image, title: item.title, english: item.english), source: source)
        items.insert(saved, at: 0)
        save()
        return saved
    }

    /// Предмет, который человек описал сам: вид из каталога, свой размер, цвет и фото. Бесплатно.
    @discardableResult
    func add(name: String, kind: String, width: Double, depth: Double, height: Double, color: String?, photo: UIImage?) -> UserFurniture {
        let saved = UserFurniture(name: name, english: "", kind: kind, width: width, depth: depth, height: height, color: color, material: nil,
                                  photo: photo.flatMap { FurniturePhotos.save($0, title: name, english: "") }, source: nil)
        items.insert(saved, at: 0)
        save()
        return saved
    }

    /// Убрать из списка; в комнатах, где предмет уже стоит, он остаётся. Возвращает место — для «Отменить».
    func remove(_ id: UUID) -> Int? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        items.remove(at: index)
        save()
        return index
    }

    func restore(_ item: UserFurniture, at index: Int) {
        items.insert(item, at: min(max(0, index), items.count))
        save()
    }
}

extension AppStore {
    /// Поставить предмет в комнату — в выбранный вариант дизайна, на свободное место. false — у комнаты ещё нет дизайна.
    @discardableResult
    func placeFurniture(_ piece: DesignFurniture, in planID: UUID) -> Bool {
        guard var plan = floorPlans.first(where: { $0.id == planID }), let last = plan.proposals.indices.last else { return false }
        plan.proposals[last].furniture.append(FurnitureEditor.placeNew(piece, plan: plan, furniture: plan.proposals[last].furniture))
        plan.proposals[last].editedAt = Date()
        savePlan(plan)
        return true
    }
}

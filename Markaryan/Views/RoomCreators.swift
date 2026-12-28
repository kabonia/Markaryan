import SwiftUI
import PhotosUI

// MARK: - Шаги функции: «1 Фото → 2 Отделка → 3 Результат» — где вы сейчас и что дальше.

/// Вкладки студии: значок и подпись, золотая «таблетка» переезжает под выбранную.
struct StudioTab<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let icon: String
    var id: Value { value }

    init(_ value: Value, _ title: String, _ icon: String) {
        self.value = value
        self.title = title
        self.icon = icon
    }
}

/// Одноразовая подсказка поверх 3D: жесты, что где лежит и «Понятно».
struct StudioCoachRow: Identifiable {
    let icon: String
    let text: String
    var id: String { text }

    init(_ icon: String, _ text: String) {
        self.icon = icon
        self.text = text
    }
}

struct StudioCoach: View {
    @Binding var shown: Bool
    let title: String
    let rows: [StudioCoachRow]

    var body: some View {
        if shown {
            VStack(alignment: .leading, spacing: 12) {
                Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 10) {
                        GradientIconTile(row.icon, palette: .green, size: 28)
                        Text(row.text.tr).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { shown = false }
                } label: {
                    Text("Понятно").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity).padding(.vertical, 11).background(Theme.accentGradient, in: MaketPlate())
                }
                .buttonStyle(.plain)
            }
            .padding(16).frame(maxWidth: 330)
            .glassCard(radius: 22)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
    }
}

/// Прочитанные ИИ листы плана (оплаченные) до «Создать квартиру»: лежат на iPhone у своего объекта и открываются снова.
/// Чтение доходит до конца и без экрана: вышли раньше — ответ всё равно сохранится сюда.
@MainActor final class PlanImageDraft: ObservableObject {
    static let shared = PlanImageDraft()

    /// Прочитанный лист: что на нём и сам снимок.
    struct Sheet: Identifiable {
        /// Номер файла; порядок — как снимали.
        let index: Int
        var reading: PlanReading
        let image: UIImage?
        var id: Int { index }
    }

    /// Объекты, чей план ИИ читает прямо сейчас, и сколько листов уже готово.
    @Published private(set) var reading: Set<UUID> = []
    @Published var progress: [UUID: (done: Int, of: Int)] = [:]
    /// Чем закончилось неудачное чтение.
    @Published var failures: [UUID: SavedFailure] = [:]
    /// Ключ чтения каждого листа: повтор той же картинки после обрыва — тем же ключом, без второй оплаты.
    private var keys: [String: String] = [:]
    func key(_ object: UUID, _ sheet: UUID) -> String {
        let name = object.uuidString + sheet.uuidString, key = keys[name] ?? UUID().uuidString
        keys[name] = key
        return key
    }
    /// Ответ пришёл — следующее чтение уже новое.
    func dropKey(_ object: UUID, _ sheet: UUID) { keys[object.uuidString + sheet.uuidString] = nil }

    private static func folder(_ object: UUID) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PlanFromImage/" + object.uuidString, isDirectory: true)
    }
    /// Первый лист — в тех же файлах, что и у прежних версий: их черновик открывается.
    private static func answerURL(_ object: UUID, _ index: Int = 0) -> URL { folder(object).appendingPathComponent(index == 0 ? "answer.json" : "answer-\(index).json") }
    private static func imageURL(_ object: UUID, _ index: Int = 0) -> URL { folder(object).appendingPathComponent(index == 0 ? "plan.jpg" : "plan-\(index).jpg") }

    static func exists(_ object: UUID) -> Bool { !indices(object).isEmpty }

    private static func indices(_ object: UUID) -> [Int] {
        // Убранный лист номер не освобождает — номера растут, поэтому смотрим с запасом: прочитанное за деньги не теряем.
        (0..<100).filter { FileManager.default.fileExists(atPath: answerURL(object, $0).path) }
    }

    static func load(_ object: UUID) -> [Sheet] {
        indices(object).compactMap { index in
            guard let data = try? Data(contentsOf: answerURL(object, index)), let reading = try? JSONDecoder().decode(PlanReading.self, from: data),
                  !PlanFromImage.plans(reading, apartment: "").isEmpty else { return nil }
            return Sheet(index: index, reading: reading, image: (try? Data(contentsOf: imageURL(object, index))).flatMap { UIImage(data: $0) })
        }
    }

    /// Ещё один прочитанный лист. Тот же ответ, дошедший второй раз, вторым листом не станет.
    static func save(answer: Data, image: UIImage, object: UUID) {
        let known = load(object)
        if let new = try? JSONDecoder().decode(PlanReading.self, from: answer),
           known.contains(where: { $0.reading.rooms.map(\.polygon) == new.rooms.map(\.polygon) }) { return }
        let index = (indices(object).max() ?? -1) + 1
        try? FileManager.default.createDirectory(at: folder(object), withIntermediateDirectories: true)
        try? image.jpegData(compressionQuality: 0.8)?.write(to: imageURL(object, index), options: .atomic)
        try? answer.write(to: answerURL(object, index), options: .atomic)
    }

    /// Человек ответил на вопрос или сменил этаж: лист помнит это.
    static func update(_ reading: PlanReading, index: Int, object: UUID) {
        guard let data = try? JSONEncoder().encode(reading) else { return }
        try? data.write(to: answerURL(object, index), options: .atomic)
    }

    static func remove(index: Int, object: UUID) -> UndoTrash.Entry? { UndoTrash.put(files: [answerURL(object, index), imageURL(object, index)]) }

    static func clear(_ object: UUID) { try? FileManager.default.removeItem(at: folder(object)) }
    /// Убрать черновик так, чтобы «Отменить» его вернуло.
    static func trash(_ object: UUID) -> UndoTrash.Entry? { UndoTrash.put(files: [folder(object)]) }

    func begin(_ object: UUID, sheets: Int = 1) { failures[object] = nil; progress[object] = (0, sheets); reading.insert(object) }
    func step(_ object: UUID) { if let now = progress[object] { progress[object] = (now.done + 1, now.of) } }
    /// Сколько экранов «План по картинке» открыто.
    var watching = 0
    func end(_ object: UUID, failure: SavedFailure? = nil) { failures[object] = failure; progress[object] = nil; reading.remove(object) }
}

// MARK: - Отделка дизайна руками: цвет стен, пол и потолок — для 3D, прогулки и фотореализма.

enum FinishNames {
    /// Пол: цвет для 3D и описание для картинок ИИ.
    static let floors: [String: (hex: String, english: String)] = [
        "oak-light": ("#9B7B5E", "light natural oak engineered wood plank floor"),
        "oak": ("#83603F", "natural oak wood plank floor"),
        "walnut": ("#6C4313", "dark walnut wood plank floor"),
        "aged": ("#5C4B39", "aged reclaimed wood plank floor"),
        "loft": ("#664625", "rustic solid loft wood plank floor"),
        "marble": ("#ACAEB6", "polished light grey marble tile floor"),
        "microcement": ("#B8B8B8", "seamless light grey microcement floor"),
        "concrete": ("#777D78", "polished concrete floor"),
        "tile-white": ("#F8F8F8", "large white porcelain tile floor"),
        "tile-checker": ("#554B44", "black and white checkerboard tile floor"),
        "tile-azulejo": ("#BBBADB", "blue and white patterned azulejo tile floor"),
    ]
}

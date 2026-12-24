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

// MARK: - «План по картинке»: фото или скриншот плана квартиры → ИИ читает комнаты с размерами → квартира в 3D.

struct PlanReading: Decodable {
    struct Room: Decodable {
        var name: String
        var polygon: [[Double]]
        var doors: [[Double]]?
        var windows: [[Double]]?
    }
    var apartment: String?
    var ceilingHeight: Double?
    var rooms: [Room]
}

enum PlanFromImage {
    static let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
    {"type":"object","properties":{
      "apartment":{"type":"string"},
      "ceilingHeight":{"type":"number"},
      "rooms":{"type":"array","items":{"type":"object","properties":{
        "name":{"type":"string"},
        "polygon":{"type":"array","items":{"type":"array","items":{"type":"number"}}},
        "doors":{"type":"array","items":{"type":"array","items":{"type":"number"}}},
        "windows":{"type":"array","items":{"type":"array","items":{"type":"number"}}}
      },"required":["name","polygon"]}}
    },"required":["rooms"]}
    """#.utf8))) as? [String: Any] ?? [:]

    static let system = """
    Ты читаешь план квартиры или дома (план БТИ, планировка застройщика, эскиз от руки). Верни помещения как многоугольники \
    в МЕТРАХ в одной общей системе координат: x — вправо, y — вниз, начало — левый верхний угол плана. Масштаб определи по \
    размерным цепочкам или по подписанным площадям: площадь каждого многоугольника должна совпасть с подписанной площадью \
    комнаты (±3 %). Контур — по внутренним граням стен. Двери и окна — отрезки [x1, y1, x2, y2] на стенах этой комнаты. \
    Мебель, сантехнику и размерные линии не возвращай. Названия комнат — по‑русски, как на плане («Кухня», «Спальня», «С/у»). \
    Высота потолка — если указана, иначе не заполняй.
    """

    /// Комнаты квартиры: стены по контуру, двери и окна — на ближайшей стене.
    static func plans(_ reading: PlanReading, apartment: String) -> [FloorPlan] {
        let apartmentID = UUID()
        let height = min(8, max(2.2, reading.ceilingHeight ?? 2.7))
        var result: [FloorPlan] = []
        for (index, room) in reading.rooms.enumerated() {
            let polygon = room.polygon.compactMap { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite ? PlanPoint(x: $0[0], y: $0[1]) : nil }
            guard polygon.count >= 3 else { continue }
            let area = abs(PlanMath.signedArea2(polygon)) / 2
            guard area >= 0.8, area <= 300 else { continue }
            var segments: [PlanSegment] = []
            for i in polygon.indices {
                segments.append(PlanSegment(kind: .wall, start: polygon[i], end: polygon[(i + 1) % polygon.count], height: height))
            }
            func snapped(_ line: [Double], kind: PlanSegment.Kind) -> PlanSegment? {
                guard line.count >= 4, line.allSatisfy(\.isFinite) else { return nil }
                let a = PlanPoint(x: line[0], y: line[1]), b = PlanPoint(x: line[2], y: line[3])
                let middle = (a + b) * 0.5
                // Ближайшая стена комнаты: проём ложится точно на неё.
                guard let wall = segments.filter({ $0.kind == .wall }).min(by: { distance(middle, $0) < distance(middle, $1) }),
                      distance(middle, wall) < 0.6 else { return nil }
                let d = wall.end - wall.start
                let length = max(1e-6, d.length)
                let unit = d * (1 / length)
                func project(_ p: PlanPoint) -> Double { min(length, max(0, (p - wall.start).dot(unit))) }
                let t1 = project(a), t2 = project(b)
                guard abs(t2 - t1) >= 0.4 else { return nil }
                var segment = PlanSegment(kind: kind, start: wall.start + unit * min(t1, t2), end: wall.start + unit * max(t1, t2),
                                          height: kind == .window ? min(1.5, height - 0.95) : min(2.1, height - 0.05))
                segment.elevation = kind == .window ? 0.85 : 0
                return segment
            }
            segments += (room.doors ?? []).compactMap { snapped($0, kind: .door) }
            segments += (room.windows ?? []).compactMap { snapped($0, kind: .window) }
            let name = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
            var plan = FloorPlanBuilder.normalize(FloorPlan(name: name.isEmpty ? String(format: "Комната %lld".tr, index + 1) : name, source: .contour,
                                                            segments: segments, objects: [], floorPolygon: polygon, ceilingHeight: height, modelFilename: nil))
            plan.apartmentID = apartmentID
            plan.apartmentName = apartment
            plan.createdAt = Date().addingTimeInterval(Double(index) * 0.001)
            result.append(plan)
        }
        return result
    }

    /// Расстояние от точки до стены (отрезка).
    static func distance(_ p: PlanPoint, _ s: PlanSegment) -> Double {
        let d = s.end - s.start
        let length2 = max(1e-12, d.dot(d))
        let t = min(1, max(0, (p - s.start).dot(d) / length2))
        return (p - (s.start + d * t)).length
    }
}

/// Прочитанный ИИ план (оплаченный) до «Создать квартиру»: лежит на iPhone у своего объекта и открывается снова.
/// Чтение доходит до конца и без экрана: вышли раньше — ответ всё равно сохранится сюда.
@MainActor final class PlanImageDraft: ObservableObject {
    static let shared = PlanImageDraft()
    /// Объекты, чей план ИИ читает прямо сейчас.
    @Published private(set) var reading: Set<UUID> = []
    /// Чем закончилось неудачное чтение.
    @Published var failures: [UUID: SavedFailure] = [:]
    /// Ключ чтения: повтор той же картинки после обрыва — тем же ключом, без второй оплаты.
    private var keys: [UUID: String] = [:]
    func key(_ object: UUID) -> String {
        let key = keys[object] ?? UUID().uuidString
        keys[object] = key
        return key
    }
    /// Ответ пришёл — следующее чтение уже новое.
    func dropKey(_ object: UUID) { keys[object] = nil }

    private static func folder(_ object: UUID) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PlanFromImage/" + object.uuidString, isDirectory: true)
    }
    private static func answerURL(_ object: UUID) -> URL { folder(object).appendingPathComponent("answer.json") }
    private static func imageURL(_ object: UUID) -> URL { folder(object).appendingPathComponent("plan.jpg") }

    static func exists(_ object: UUID) -> Bool { FileManager.default.fileExists(atPath: answerURL(object).path) }

    static func load(_ object: UUID) -> (reading: PlanReading, image: UIImage?)? {
        guard let data = try? Data(contentsOf: answerURL(object)), let reading = try? JSONDecoder().decode(PlanReading.self, from: data) else { return nil }
        return (reading, (try? Data(contentsOf: imageURL(object))).flatMap { UIImage(data: $0) })
    }

    static func save(answer: Data, image: UIImage, object: UUID) {
        try? FileManager.default.createDirectory(at: folder(object), withIntermediateDirectories: true)
        try? image.jpegData(compressionQuality: 0.8)?.write(to: imageURL(object), options: .atomic)
        try? answer.write(to: answerURL(object), options: .atomic)
    }

    static func clear(_ object: UUID) { try? FileManager.default.removeItem(at: folder(object)) }
    /// Убрать черновик так, чтобы «Отменить» его вернуло.
    static func trash(_ object: UUID) -> UndoTrash.Entry? { UndoTrash.put(files: [folder(object)]) }

    func begin(_ object: UUID) { failures[object] = nil; reading.insert(object) }
    /// Сколько экранов «План по картинке» открыто.
    var watching = 0
    func end(_ object: UUID, failure: SavedFailure? = nil) { failures[object] = failure; reading.remove(object) }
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

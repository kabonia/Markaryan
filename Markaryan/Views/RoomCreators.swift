import SwiftUI
import PhotosUI

// MARK: - Шаги функции: «1 Фото → 2 Отделка → 3 Результат» — где вы сейчас и что дальше.

struct StepsBar: View {
    let steps: [String]
    let current: Int
    /// Что сделать сейчас — строкой под шагами: «Шаг 2 из 3: выберите стиль».
    var hint: String? = nil

    var body: some View {
        let safe = min(max(current, 0), max(steps.count - 1, 0))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "Шаг %lld из %lld".tr, safe + 1, steps.count))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                Spacer(minLength: 8)
                if safe < steps.count - 1 {
                    Text(String(format: "Дальше: %@".tr, steps[safe + 1].tr))
                        .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            if steps.indices.contains(safe) {
                Text(steps[safe].tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 5) {
                ForEach(steps.indices, id: \.self) { index in
                    MaketPlate().fill(index < safe ? Theme.success : (index == safe ? Theme.fill : Theme.track))
                        .frame(height: 5)
                }
            }
            if let hint {
                Text(hint.tr.prefix(1).uppercased() + hint.tr.dropFirst())
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Шаг %lld из %lld: %@".tr, current + 1, steps.count, steps.indices.contains(current) ? steps[current].tr : ""))
    }
}

/// Кнопка инструмента: значок над подписью — для панелей студии и редакторов.
struct ToolTileLabel: View {
    let title: String
    let icon: String
    /// Цвет объёмной плитки; nil — по названию (у одного инструмента всегда один цвет).
    var palette: IconPalette? = nil

    private var tone: IconPalette {
        if let palette { return palette }
        let sum = title.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return IconPalette.cycle(sum)
    }

    var body: some View {
        VStack(spacing: 8) {
            GradientIconTile(icon, palette: tone, size: 40)
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 4)
        .softCard(radius: 18)
        .contentShape(Rectangle())
    }
}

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

struct StudioTabs<Value: Hashable>: View {
    private let tabs: [StudioTab<Value>]
    @Binding private var selection: Value
    /// Поверх 3D‑сцены — стекло; на странице — панель.
    private let glass: Bool
    /// По ширине содержимого, а не во всю ширину.
    private let compact: Bool
    /// Значок над подписью — когда вкладок четыре и больше.
    private let vertical: Bool
    @Namespace private var pill

    init(_ tabs: [StudioTab<Value>], selection: Binding<Value>, glass: Bool = false, compact: Bool = false, vertical: Bool = false) {
        self.tabs = tabs
        self._selection = selection
        self.glass = glass
        self.compact = compact
        self.vertical = vertical
    }

    private var radius: CGFloat { vertical ? 16 : 100 }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                button(tab)
            }
        }
        .padding(4)
        .background(backdrop)
        .overlay(RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
            .strokeBorder(glass ? Theme.glassStroke : Theme.stroke, lineWidth: 1))
    }

    @ViewBuilder private var backdrop: some View {
        let shape = RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
        shape.fill(Theme.panel)
    }

    private func button(_ tab: StudioTab<Value>) -> some View {
        let on = tab.value == selection
        return Button {
            guard !on else { return }
            Haptics.tap()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) { selection = tab.value }
        } label: {
            label(tab, on: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title.tr)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func label(_ tab: StudioTab<Value>, on: Bool) -> some View {
        let layout: AnyLayout = vertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
        let font: Font = vertical ? .footnote.weight(.semibold) : .subheadline.weight(.semibold)
        let ink: Color = on ? Theme.onAccent : Theme.ink.opacity(0.88)
        return layout {
            Image(systemName: tab.icon).font(.subheadline.weight(.semibold))
            Text(tab.title.tr).font(font).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(ink)
        .frame(maxWidth: compact ? nil : .infinity)
        .padding(.horizontal, compact ? 14 : 6).padding(.vertical, vertical ? 8 : 9)
        .background {
            if on {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.accentGradient)
                    .matchedGeometryEffect(id: "pill", in: pill)
            }
        }
        .contentShape(Rectangle())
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
                    Text("Понятно").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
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

/// Нумерованный блок шага на экране функции.
struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("\(number)").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.onAccent)
                    .frame(width: 28, height: 28).background(Theme.accentGradient, in: MaketPlate())
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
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


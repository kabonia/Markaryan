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
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                Spacer(minLength: 8)
                if safe < steps.count - 1 {
                    Text(String(format: "Дальше: %@".tr, steps[safe + 1].tr))
                        .font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            if steps.indices.contains(safe) {
                Text(steps[safe].tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 5) {
                ForEach(steps.indices, id: \.self) { index in
                    Capsule().fill(index < safe ? Theme.success : (index == safe ? Theme.accent : Theme.panelRaised))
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
            Text(title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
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
        if glass { shape.fill(.ultraThinMaterial) } else { shape.fill(Theme.panel) }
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
        let font: Font = vertical ? .caption2.weight(.semibold) : .subheadline.weight(.semibold)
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
                        .frame(maxWidth: .infinity).padding(.vertical, 11).background(Theme.accentGradient, in: Capsule())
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
                    .frame(width: 28, height: 28).background(Theme.accentGradient, in: Circle())
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

// MARK: - «Комната по размерам»: без скана и без фото — форма, размеры, двери и окна.

struct ManualRoomView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Комната".tr
    @State private var lShape = false
    @State private var width = "4"
    @State private var depth = "3,5"
    @State private var cutWidth = "1,5"
    @State private var cutDepth = "1,2"
    /// Высота потолка обычно одна на весь объект — подставляем последнюю введённую.
    @State private var height = UserDefaults.standard.string(forKey: ManualRoomView.heightKey) ?? "2,7"
    private static let heightKey = "manualRoom.height"
    @State private var door = true
    @State private var window = true

    private func value(_ text: String) -> Double { CalculationEngine.parse(text) ?? 0 }

    /// Вырез Г‑образной комнаты не помещается — говорим об этом, а не молча делаем прямоугольник.
    private var cutInvalid: Bool {
        lShape && !(value(cutWidth) >= 0.3 && value(cutDepth) >= 0.3 && value(cutWidth) <= value(width) - 0.6 && value(cutDepth) <= value(depth) - 0.6)
    }

    private var plan: FloorPlan? {
        if cutInvalid { return nil }
        return FloorPlanBuilder.manual(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "Комната".tr : name,
                                width: value(width), depth: value(depth),
                                cutWidth: lShape ? value(cutWidth) : 0, cutDepth: lShape ? value(cutDepth) : 0,
                                ceilingHeight: value(height), door: door, window: window)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StepsBar(steps: ["Форма", "Размеры", "Двери и окна"], current: plan == nil ? 1 : 2,
                         hint: plan == nil ? "впишите ширину, длину и высоту потолка" : "отметьте дверь и окно — затем «Создать комнату»")
                Text("Без скана: задайте размеры рулеткой или из плана — получите план, 3D, дизайн и расчёт материалов.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                NavigationLink { PlanSketchView() } label: {
                    Label("Сложная форма или вся квартира? Нарисуйте пальцем", systemImage: "scribble.variable")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                StepCard(number: 1, title: "Форма комнаты") {
                    TextField("Название, например «Спальня»", text: $name)
                        .padding(12).fieldSurface()
                    PillSegmented(selection: $lShape, segments: [
                        PillSegment("Прямоугольная", value: false, icon: "rectangle"),
                        PillSegment("Г‑образная", value: true, icon: "square.split.bottomrightquarter"),
                    ], style: .neutral)
                }
                StepCard(number: 2, title: "Размеры, м") {
                    HStack(spacing: 10) {
                        field("Ширина", $width)
                        field("Длина", $depth)
                        field("Потолок", $height)
                    }
                    if lShape {
                        Text("Вырезанный угол (справа внизу на плане):").font(.caption).foregroundStyle(Theme.muted)
                        HStack(spacing: 10) {
                            field("Ширина выреза", $cutWidth)
                            field("Длина выреза", $cutDepth)
                        }
                    }
                }
                StepCard(number: 3, title: "Двери и окна") {
                    Toggle("Дверь посередине левой стены", isOn: $door).tint(Theme.accent)
                    Toggle("Окно посередине верхней стены", isOn: $window).tint(Theme.accent)
                    Text("Точное место двери и окна — потом в «Исправить план».").font(.caption).foregroundStyle(Theme.muted)
                }
                if let plan {
                    FloorPlanCanvas(plan: plan, proposal: nil, wallNumbers: true)
                        .aspectRatio(max(0.7, min(1.6, plan.width / max(0.5, plan.depth))), contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(10)
                        .softCard()
                        .overlay(alignment: .topTrailing) {
                            Text("\(CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)) м²")
                                .font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                                .contentTransition(.numericText(value: plan.netFloorArea))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .glassSurface(in: Capsule()).padding(18)
                        }
                        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: plan.netFloorArea)
                    PrimaryButton(title: "Создать комнату", icon: "checkmark.circle") { create(plan) }
                } else {
                    Label((cutInvalid ? "Вырез — от 0,3 м и минимум на 0,6 м меньше стороны комнаты." : "Размеры — от 0,8 до 50 м, потолок — от 1,8 до 8 м.").tr, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.danger)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Комната по размерам").navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.caption2).foregroundStyle(Theme.muted)
            TextField("0", text: text).keyboardType(.decimalPad).font(.headline.monospacedDigit())
                .padding(11).fieldSurface(12)
        }
    }

    private func create(_ plan: FloorPlan) {
        store.floorPlans.append(plan)
        UserDefaults.standard.set(height, forKey: Self.heightKey)
        store.track("manual_room_created")
        Haptics.success()
        store.planToOpen = plan.id
        dismiss()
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
    /// Чем закончилось неудачное чтение (уже переведено).
    @Published var failures: [UUID: String] = [:]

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

    func begin(_ object: UUID) { failures[object] = nil; reading.insert(object) }
    func end(_ object: UUID, failure: String? = nil) { failures[object] = failure; reading.remove(object) }
}

struct PlanFromImageView: View {
    @ObservedObject private var drafts = PlanImageDraft.shared
    /// Объект, для которого читали план: результат — его.
    @State private var object: UUID?
    /// Показан сохранённый результат прошлого чтения.
    @State private var restored = false
    @State private var confirmRestart = false
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var plans: [FloorPlan] = []
    @State private var name = "Моя квартира".tr
    @State private var error: String?

    private var busy: Bool { object.map { drafts.reading.contains($0) } ?? false }
    private var step: Int { plans.isEmpty ? (image == nil ? 0 : 1) : 2 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StepsBar(steps: ["Картинка плана", "ИИ читает", "Проверьте"], current: step,
                         hint: step == 0 ? "сфотографируйте план или выберите скриншот — затем «Прочитать план»" : (step == 1 ? "ждите 20–40 секунд" : "проверьте комнаты и размеры — затем «Создать квартиру»"))
                HStack(alignment: .top, spacing: 14) {
                    GradientIconTile("doc.viewfinder", palette: .violet, size: 52)
                    Text("Сфотографируйте или выберите план квартиры: от застройщика, БТИ или нарисованный от руки с размерами. ИИ найдёт комнаты, стены, двери и окна — получится квартира для дизайна, 3D и сметы.")
                        .captionStyle().fixedSize(horizontal: false, vertical: true)
                }
                StepCard(number: 1, title: "Картинка плана") {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity).frame(maxHeight: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        SecondaryActionLabel(title: image == nil ? "Выбрать план из Фото" : "Другая картинка", icon: "photo.on.rectangle")
                    }
                    .buttonStyle(PremiumPressStyle())
                    // Пока ИИ читает этот план, картинку не меняем: ответ придёт про неё. Готовый результат — сначала «Начать заново».
                    .disabled(busy || !plans.isEmpty).opacity(busy || !plans.isEmpty ? 0.5 : 1)
                    Text("Лучше всего — ровный снимок сверху, где видны размеры или площади комнат.").font(.caption).foregroundStyle(Theme.muted)
                }
                if (image != nil || busy) && plans.isEmpty {
                    StepCard(number: 2, title: "ИИ читает план") {
                        if busy {
                            HStack(spacing: 10) {
                                Image(systemName: "wand.and.stars").foregroundStyle(Theme.accent).symbolEffect(.pulse, isActive: busy)
                                Text("Находим комнаты и размеры… 20–60 секунд").foregroundStyle(Theme.muted)
                            }
                            SkeletonBlock(height: 14)
                            SkeletonBlock(height: 14, width: 180)
                        } else {
                            PrimaryButton(title: "Прочитать план", icon: "wand.and.stars") { Task { await read() } }
                            PaidNote(kind: "json")
                        }
                    }
                }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                if !plans.isEmpty {
                    StepCard(number: 3, title: "Проверьте комнаты") {
                        Text(restored ? "Это сохранённый результат прошлого чтения — платить второй раз не нужно."
                                      : "Результат сохранён: можно выйти и вернуться к нему позже.")
                            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        TextField("Название квартиры", text: $name)
                            .padding(12).fieldSurface()
                        ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in
                            HStack(spacing: 12) {
                                GradientIconTile("square.dashed", palette: IconPalette.cycle(index), size: 34)
                                Text(plan.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                Spacer()
                                Text(Units.area(plan.netFloorArea)).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                            }
                            .appearStagger(index: index)
                        }
                        Text(String(format: "Всего: %@. Сверьте с площадью на плане — если не совпадает, поправьте стены в «Исправить план» каждой комнаты.".tr,
                                    Units.area(plans.reduce(0) { $0 + $1.netFloorArea })))
                            .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        PrimaryButton(title: "Создать квартиру", icon: "checkmark.circle") { create() }
                        Button { confirmRestart = true } label: { SecondaryActionLabel(title: "Начать заново", icon: "arrow.counterclockwise") }
                            .buttonStyle(PremiumPressStyle())
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("План по картинке").navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
        .onAppear {
            if object == nil { object = store.activeProjectID ?? AppStore.looseWorkID }
            restore()
        }
        // Чтение, начатое до выхода с экрана, закончилось — показываем его результат или ошибку.
        .onChange(of: busy) { _, now in if !now { restore() } }
        .confirmationDialog("Удалить прочитанный план? Новое чтение — снова платно.", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Удалить и начать заново", role: .destructive) { restart() }
            Button("Отмена", role: .cancel) {}
        }
        .onChange(of: pickerItem) { _, item in
            Task {
                guard let item else { return }
                guard let data = try? await item.loadTransferable(type: Data.self), let picked = UIImage(data: data) else {
                    error = "Не удалось открыть фото. Проверьте интернет (снимок может быть в iCloud) или выберите другое."
                    return
                }
                guard !busy else { return }
                image = picked
                plans = []
                error = nil
            }
        }
    }

    private func restore() {
        guard let object, plans.isEmpty, !busy else { return }
        if let failure = drafts.failures[object] { error = failure; drafts.failures[object] = nil }
        guard let draft = PlanImageDraft.load(object) else { return }
        let apartment = draft.reading.apartment.flatMap { $0.isEmpty ? nil : $0 } ?? name
        let made = PlanFromImage.plans(draft.reading, apartment: apartment)
        guard !made.isEmpty else { return }
        name = apartment
        if let saved = draft.image { image = saved }
        restored = true
        error = nil
        withAnimation(.snappy) { plans = made }
    }

    private func restart() {
        if let object { PlanImageDraft.clear(object) }
        withAnimation(.snappy) { plans = []; image = nil; pickerItem = nil }
        restored = false
        error = nil
    }

    private func read() async {
        guard let image, let object, !busy else { return }
        guard let engine = store.claudeClient else { error = "ИИ сейчас недоступен — проверьте интернет.".tr; return }
        error = nil
        drafts.begin(object)
        do {
            let answer = try await engine.structuredAnswer(system: PlanFromImage.system,
                                                           turns: [ClaudeTurn(role: .user, text: "Прочитай этот план: все помещения с размерами, двери и окна.", image: image)],
                                                           toolName: "floor_plan", toolDescription: "Помещения плана в метрах: контуры, двери, окна",
                                                           schema: PlanFromImage.schema, maxTokens: 8000)
            let reading = try JSONDecoder().decode(PlanReading.self, from: answer.data)
            if let apartment = reading.apartment, !apartment.isEmpty { name = apartment }
            let made = PlanFromImage.plans(reading, apartment: name)
            guard !made.isEmpty else { error = "На картинке не удалось найти комнаты. Снимите план ровнее и крупнее.".tr; drafts.end(object, failure: error); return }
            // Оплаченный ответ — сразу на диск: выход с экрана, звонок или закрытие приложения его не теряют.
            PlanImageDraft.save(answer: answer.data, image: image, object: object)
            withAnimation(.snappy) { plans = made }
            drafts.end(object)
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
            drafts.end(object, failure: error.localizedDescription)
            HelperCenter.shared.failed(error, action: "План по картинке")
        }
    }

    private func create() {
        let apartment = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Моя квартира".tr : name
        let rooms = plans.map { plan -> FloorPlan in var p = plan; p.apartmentName = apartment; return p }
        for room in rooms { MaketMeasureLog.set(.photo, for: room.id) }
        store.floorPlans.append(contentsOf: rooms)
        if let object { PlanImageDraft.clear(object) }
        store.track("plan_from_image")
        Haptics.success()
        if let id = rooms.first?.apartmentID { store.apartmentToOpen = id }
        dismiss()
    }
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

struct DesignFinishPicker: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: FloorPlan.ID
    let proposalID: UUID
    @State private var wall: FinishSwatch?
    @State private var floor: FinishFloor?
    @State private var ceiling: FinishSwatch?
    /// Обои, плитка, рейки, кирпич, камень; nil — покраска.
    @State private var wallPattern: WallFinish?
    @State private var paintChosen = false
    @ObservedObject private var materials = UserMaterialStore.shared
    @State private var adding: UserMaterial.Use?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    GradientIconTile("paintbrush.pointed.fill", palette: .pink, size: 48)
                    Text("Выберите отделку сами — 3D, прогулка, фотореализм и смета материалов возьмут её.")
                        .captionStyle().fixedSize(horizontal: false, vertical: true)
                }
                StepCard(number: 1, title: "Стены") {
                    Text("Цвет").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    chips(FinishCatalog.walls, selected: wall) { wall = $0 }
                    if let wall { Text(wall.name.tr).font(.caption).foregroundStyle(Theme.muted) }
                    Text("Отделка: краска, обои, плитка, рейки, кирпич, камень").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            patternTile(nil)
                            ForEach(WallFinishCatalog.all) { patternTile($0) }
                            ForEach(materials.items(for: .wall)) { material in
                                if let finish = WallFinishCatalog.finish(material.key) { patternTile(finish) }
                            }
                            Button { adding = .wall } label: { AddUserMaterialTile() }.buttonStyle(.plain)
                        }
                        .padding(6)
                    }
                }
                StepCard(number: 2, title: "Пол") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(FinishCatalog.floors + materials.items(for: .floor).map { FinishFloor(id: $0.key, name: $0.name) }) { item in
                                Button { Haptics.tap(); floor = item } label: {
                                    Group {
                                        if let image = item.image { Image(uiImage: image).resizable().scaledToFill() } else { Theme.panelRaised }
                                    }
                                    .frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
                                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(floor == item ? Theme.accent : .clear, lineWidth: 3).padding(-4))
                                    .scaleEffect(floor == item ? 1.04 : 1)
                                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: floor == item)
                                }
                                .buttonStyle(.plain).accessibilityLabel(item.name.tr)
                            }
                        }
                        .padding(6)
                    }
                    if let floor { Text(floor.name.tr).font(.caption).foregroundStyle(Theme.muted) }
                    Button { adding = .floor } label: { Label("Свой материал пола: фото плитки или ламината", systemImage: "plus.circle").font(.caption.weight(.semibold)) }
                        .foregroundStyle(Theme.accent)
                }
                costs
                StepCard(number: 3, title: "Потолок") {
                    chips(FinishCatalog.ceilings, selected: ceiling) { ceiling = $0 }
                }
                PrimaryButton(title: "Применить отделку", icon: "checkmark.circle") { apply() }
                    .maketDisabled(wall == nil && floor == nil && ceiling == nil && wallPattern == nil && !paintChosen
                                   ? "Выберите хотя бы что‑то одно: цвет или отделку стен, пол или потолок." : nil, dims: false)
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
        .sheet(item: $adding) { use in
            UserMaterialEditor(use: use) { material in
                if use == .floor { floor = FinishFloor(id: material.key, name: material.name) }
                else { wallPattern = WallFinishCatalog.finish(material.key); paintChosen = false }
            }
        }
        .navigationTitle("Отделка").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        .onAppear {
            // Уже выбранная отделка стен — подсвечена.
            let current = store.floorPlans.first { $0.id == planID }?.proposals.first { $0.id == proposalID }
            if wallPattern == nil { wallPattern = WallFinishCatalog.finish(current?.walls.pattern) }
        }
    }

    /// Сколько своего материала нужно на комнату и сколько это стоит (если указана цена), с запасом 10 %.
    @ViewBuilder private var costs: some View {
        if let plan = store.floorPlans.first(where: { $0.id == planID }) {
            let surfaces = RoomMaterials.surfaces(plan)
            let lines: [(String, Double, UserMaterial)] = [
                wallPattern.flatMap { UserMaterialFiles.material($0.id) }.map { ("Стены".tr, surfaces.wallsNet * 1.1, $0) },
                floor.flatMap { UserMaterialFiles.material($0.id) }.map { ("Пол".tr, surfaces.floor * 1.1, $0) },
            ].compactMap { $0 }
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    KickerLabel("Свои материалы на комнату", icon: "shippingbox")
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        let amount = String(format: "%@: %@ — %@ м² с запасом 10 %%".tr, line.0, line.2.name, CalculationEngine.format((line.1 * 10).rounded() / 10))
                        Text(line.2.pricePerM2.map { amount + " × " + CalculationEngine.money($0) + " = " + CalculationEngine.money(line.1 * $0) } ?? amount)
                            .font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16).softCard(radius: 18)
            }
        }
    }

    /// Отделка, которую 3D красит цветом стены, — то же правило, что в Room3DView: обои, белёный кирпич и мрамор.
    private static func tintedByWall(_ finish: WallFinish) -> Bool {
        finish.kind == .wallpaper || ["brick-white", "tile-marble", "marble"].contains(finish.id)
    }

    /// Образец отделки стен: картинка в цвете выбранной краски (обои, белёный кирпич, мрамор) и название.
    private func patternTile(_ finish: WallFinish?) -> some View {
        let chosen = finish == nil ? paintChosen && wallPattern == nil : wallPattern?.id == finish?.id
        let tinted = finish.map(Self.tintedByWall) ?? false
        return Button {
            Haptics.tap()
            wallPattern = finish
            paintChosen = finish == nil
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let finish {
                        Image(uiImage: WallFinishCatalog.texture(finish, base: tinted ? wall.flatMap { UIColor(hexString: $0.hex) } : nil))
                            .resizable().scaledToFill()
                    } else {
                        wall?.color ?? Color(white: 0.93)
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(chosen ? Theme.accent : Theme.stroke, lineWidth: chosen ? 3 : 1))
                .scaleEffect(chosen ? 1.04 : 1)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: chosen)
                Text((finish?.name ?? "Покраска").tr).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(2).multilineTextAlignment(.center).frame(width: 72)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel((finish?.name ?? "Покраска").tr)
    }

    private func chips(_ items: [FinishSwatch], selected: FinishSwatch?, pick: @escaping (FinishSwatch) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(items) { item in
                    Button { Haptics.tap(); pick(item) } label: {
                        Circle().fill(item.color).frame(width: 48, height: 48)
                            .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
                            .overlay(Circle().strokeBorder(selected == item ? Theme.accent : .clear, lineWidth: 3).padding(-4))
                            .scaleEffect(selected == item ? 1.06 : 1)
                            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selected == item)
                    }
                    .buttonStyle(.plain).accessibilityLabel(item.name.tr)
                }
            }
            .padding(6)
        }
    }

    private func apply() {
        guard var plan = store.floorPlans.first(where: { $0.id == planID }),
              let index = plan.proposals.firstIndex(where: { $0.id == proposalID }) else { dismiss(); return }
        if let pattern = wallPattern {
            // Обои, белёный кирпич и мрамор — в цвете выбранной краски (как в 3D); плитка, рейки, кирпич, камень — свои.
            let tinted = Self.tintedByWall(pattern)
            let hex = tinted ? (wall?.hex ?? pattern.hex) : pattern.hex
            plan.proposals[index].walls.pattern = pattern.id
            plan.proposals[index].walls.material = pattern.name
            plan.proposals[index].walls.color = hex
            plan.proposals[index].walls.english = tinted && wall != nil ? "\(pattern.english) in \(hex) colour" : pattern.english
        } else if let wall {
            plan.proposals[index].walls.pattern = ""
            plan.proposals[index].walls.material = "Краска: \(wall.name)"
            plan.proposals[index].walls.color = wall.hex
            plan.proposals[index].walls.english = "smooth matte painted walls in \(wall.hex) colour"
        } else if paintChosen {
            plan.proposals[index].walls.pattern = ""
        }
        if let floor, let info = FinishNames.floors[floor.id] {
            plan.proposals[index].floor.material = floor.name
            plan.proposals[index].floor.color = info.hex
            plan.proposals[index].floor.english = info.english
            plan.proposals[index].floor.pattern = floor.id
        } else if let floor, let user = UserMaterialFiles.material(floor.id) {
            plan.proposals[index].floor.material = user.name
            plan.proposals[index].floor.color = UserMaterialFiles.averageHex(floor.id)
            plan.proposals[index].floor.english = "custom floor finish from a product photo (\(user.sizeText))"
            plan.proposals[index].floor.pattern = floor.id
        }
        if let ceiling {
            plan.proposals[index].ceiling.material = "Потолок: \(ceiling.name)"
            plan.proposals[index].ceiling.color = ceiling.hex
            plan.proposals[index].ceiling.english = "smooth matte ceiling in \(ceiling.hex) colour"
        }
        plan.proposals[index].editedAt = Date()
        store.savePlan(plan)
        store.track("finishes_set")
        Haptics.success()
        dismiss()
    }
}

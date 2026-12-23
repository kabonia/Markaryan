import SwiftUI
import PhotosUI
import UIKit

// MARK: - «План пальцем»: панели выбранного, обход по точкам, «По размерам», настройки, подсказка первого раза.

/// Названия комнат для чипов (русские ключи; на экране и в плане — на языке приложения).
enum SketchRoomNames {
    static let all = ["Гостиная", "Кухня", "Спальня", "Детская", "Кабинет", "Прихожая", "Коридор", "Санузел", "Ванная",
                      "Туалет", "Гардероб", "Кладовая", "Балкон", "Лоджия", "Столовая", "Холл", "Котельная", "Гараж", "Терраса"]
}

/// Чипы названий: нажали — комната так и называется.
struct SketchNameChips: View {
    let current: String
    let pick: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(SketchRoomNames.all, id: \.self) { key in
                    let title = key.tr
                    Button { Haptics.selection(); pick(title) } label: {
                        Text(title).font(.subheadline.weight(.bold))
                            .padding(.horizontal, 13).frame(minHeight: 44)
                            .maketChoice(current == title)
                    }
                    .buttonStyle(PremiumPressStyle())
                }
            }
            .padding(.horizontal, 2)
        }
    }
}

/// Карточка внизу экрана — общий вид панелей.
private struct SketchCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

/// Кнопка действия в панели: значок и подпись.
private struct SketchAction: View {
    let title: String
    let icon: String
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.75)
            }
            .foregroundStyle(role == .destructive ? Theme.danger : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PremiumPressStyle())
    }
}

/// Поле размера с кнопкой «Задать»: метры («3,45», «345 см») или футы и дюймы.
private struct SketchLengthField: View {
    let title: String
    @Binding var text: String
    let imperial: Bool
    let apply: (Double) -> Void
    let invalid: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
                TextField(imperial ? "12' 6\"" : "3,45", text: $text)
                    .keyboardType(.numbersAndPunctuation)
                    .font(.headline.monospacedDigit())
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(commit)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .fieldSurface(12, focused: focused)
            Button { commit() } label: {
                Text("Задать").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).frame(minHeight: 48)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
        }
    }

    private func commit() {
        focused = false
        if let value = Sketch.parseLength(text, imperial: imperial), value.isFinite, value > 0 { apply(value) } else { invalid() }
    }
}

// MARK: - По точкам

struct SketchPointsPanel: View {
    @Binding var points: [PlanPoint]
    let imperial: Bool
    let onClose: () -> Void
    let onError: (String) -> Void
    @State private var length = ""

    var body: some View {
        SketchCard {
            HStack {
                Label(String(format: "Углов: %d".tr, points.count), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                if points.count >= 2 {
                    Text(Units.length(points[points.count - 2].distance(to: points[points.count - 1])))
                        .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.accent)
                }
            }
            if points.count >= 2 {
                SketchLengthField(title: "Точная длина последней стены", text: $length, imperial: imperial, apply: { value in
                    let a = points[points.count - 2], b = points[points.count - 1]
                    let d = b - a
                    guard d.length > 1e-6 else { return }
                    points[points.count - 1] = a + d * (value / d.length)
                    length = ""
                    Haptics.success()
                }, invalid: { onError("Впишите длину числом, например 3,45.") })
            }
            HStack(spacing: 8) {
                SketchAction(title: "Убрать точку", icon: "arrow.uturn.backward") { _ = points.popLast() }
                SketchAction(title: "Сбросить", icon: "xmark", role: .destructive) { points = [] }
                if points.count >= 3 {
                    SketchAction(title: "Замкнуть", icon: "checkmark.circle") { onClose() }
                }
            }
        }
    }
}

// MARK: - Выбранное: комната, стена, дверь или окно

struct SketchSelectionPanel: View {
    let selection: SketchSelection
    let room: SketchRoom
    let sketch: PlanSketch
    let edit: (_ change: (inout PlanSketch) throws -> Void) -> Bool
    /// Название комнаты — сразу при наборе (экран склеивает набранное в один шаг отмены).
    let rename: (UUID, String) -> Void
    let select: (SketchSelection?) -> Void
    let message: (String) -> Void
    let attach: ([PlanPoint], String?) -> Void

    @State private var name = ""
    @State private var length = ""
    @State private var askCeiling = false
    @State private var ceiling = ""
    @State private var askDepth = false
    @State private var depth = "3"
    private var imperial: Bool { Units.imperial }

    var body: some View {
        SketchCard {
            switch selection {
            case .room: roomPanel
            case .wall(_, let segment): wallPanel(segment)
            case .opening(_, let segment): openingPanel(segment)
            }
        }
        .onAppear { name = room.plan.name }
        // Набранное название сразу в комнате (на рисунке и при сохранении); отмена вернула старое — поле тоже.
        .onChange(of: name) { _, typed in if case .room = selection { rename(room.id, typed) } }
        .onChange(of: room.plan.name) { _, latest in
            if name.trimmingCharacters(in: .whitespacesAndNewlines) != latest { name = latest }
        }
        .alert("Высота потолка", isPresented: $askCeiling) {
            TextField(imperial ? "9'" : "2,70", text: $ceiling).keyboardType(.numbersAndPunctuation)
            Button("Задать") { setCeiling() }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Глубина новой комнаты", isPresented: $askDepth) {
            TextField(imperial ? "10'" : "3,0", text: $depth).keyboardType(.numbersAndPunctuation)
            Button("Пристроить") { attachRoom() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Сколько от этой стены до дальней стены новой комнаты. Ширина — во всю стену, её потом можно поправить.")
        }
    }

    // MARK: Комната

    private var roomPanel: some View {
        let polygon = room.plan.floorPolygon
        let area = abs(PlanMath.signedArea2(polygon)) / 2
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Название", text: $name)
                    .font(.headline)
                    .submitLabel(.done)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .fieldSurface(12)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Units.area(area)).font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
                    Text(String(format: "Стен: %d · потолок %@".tr, polygon.count, Units.length(room.plan.ceilingHeight)))
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            SketchNameChips(current: room.plan.name) { title in name = title }
            Text("Нажмите на стену на рисунке — впишете её точную длину, пристроите к ней комнату или поставите дверь.")
                .font(.footnote).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                SketchAction(title: "Повернуть", icon: "rotate.right") { rotate() }
                SketchAction(title: "Прямые углы", icon: "angle") { straighten() }
                SketchAction(title: "Копия", icon: "plus.square.on.square") { duplicate() }
                SketchAction(title: "Потолок", icon: "arrow.up.to.line") {
                    ceiling = Sketch.lengthText(room.plan.ceilingHeight, imperial: imperial); askCeiling = true
                }
                SketchAction(title: "Удалить", icon: "trash", role: .destructive) {
                    if edit({ s in s.remove(room.id) }) { select(nil); Haptics.warning() }
                }
            }
        }
    }

    private func rotate() {
        let turned = Sketch.moved(room.plan, shift: PlanPoint(x: 0, y: 0), turn: .pi / 2)
        if edit({ s in s.update(turned) }) {
            Haptics.tap()
            if Sketch.overlapping(sketchAfter(turned)).contains(room.id) { message("Комната наложилась на соседнюю — передвиньте её инструментом «Двигать».") }
        }
    }

    private func sketchAfter(_ plan: FloorPlan) -> [SketchRoom] {
        sketch.rooms.map { $0.id == plan.id ? SketchRoom(plan: plan, level: $0.level) : $0 }
    }

    private func straighten() {
        do {
            let result = try PlanEditor.straightened(room.plan)
            guard result.corners > 0 else { message("Углы уже прямые."); return }
            if edit({ s in s.update(result.plan) }) {
                Haptics.success()
                message(String(format: "Выпрямлено углов: %d.".tr, result.corners))
            }
        } catch {
            message((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func duplicate() {
        let xs = room.plan.floorPolygon.map(\.x)
        let width = (xs.max() ?? 0) - (xs.min() ?? 0)
        var copy = Sketch.moved(room.plan, shift: PlanPoint(x: width + sketch.wallThickness, y: 0))
        copy.id = UUID()
        copy.createdAt = Date()
        copy.segments = copy.segments.map { segment in var s = segment; s.id = UUID(); return s }
        copy.name = room.plan.name
        if edit({ s in s.rooms.append(SketchRoom(plan: copy, level: room.level)) }) {
            select(.room(copy.id))
            Haptics.success()
            message("Копия справа — перетащите её на место инструментом «Двигать».")
        }
    }

    private func setCeiling() {
        guard let value = Sketch.parseLength(ceiling, imperial: imperial) else { message("Впишите высоту числом, например 2,7."); return }
        if edit({ s in s.update(try PlanEditor.setCeilingHeight(room.plan, to: value)) }) { Haptics.success() }
    }

    // MARK: Стена

    private func wallSide(_ segment: UUID) -> WallSide? {
        PlanWalls.numbered(room.plan).first { $0.segment.id == segment && !$0.isPartition }
    }

    @ViewBuilder private func wallPanel(_ segment: UUID) -> some View {
        if let side = wallSide(segment) {
            let names = WallNames(room.plan)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(names.side(side.number).map(MaketWalls.title) ?? "Перегородка".tr, systemImage: "line.diagonal")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer()
                    Text(Units.length(side.length)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.accent)
                }
                SketchLengthField(title: "Точная длина (рулеткой)", text: $length, imperial: imperial, apply: { value in
                    guard let number = wallSide(segment)?.number else { return }
                    if edit({ s in s.update(try PlanEditor.setWallLength(room.plan, wall: number, to: value)) }) {
                        Haptics.success()
                        message("Длина задана: дальняя часть комнаты сдвинулась, прямые углы на месте.")
                    }
                }, invalid: { message("Впишите длину числом, например 3,45.") })
                .onAppear { length = Sketch.lengthText(side.length, imperial: imperial) }
                HStack(spacing: 6) {
                    SketchAction(title: "Пристроить комнату", icon: "rectangle.righthalf.inset.filled.arrow.right") { depth = imperial ? "10'" : "3"; askDepth = true }
                    SketchAction(title: "Дверь", icon: "door.left.hand.open") { addOpening(.door, side) }
                    SketchAction(title: "Окно", icon: "window.vertical.closed") { addOpening(.window, side) }
                    SketchAction(title: "Вся комната", icon: "square.dashed") { select(.room(room.id)) }
                }
            }
        } else {
            Text("Стены уже нет на рисунке.").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private func addOpening(_ kind: PlanSegment.Kind, _ side: WallSide) {
        var id: UUID?
        let middle = side.point(side.length / 2)
        if edit({ s in id = try s.addOpening(kind, room: room.id, at: middle) }), let id {
            select(.opening(room: room.id, segment: id))
            Haptics.success()
        }
    }

    private func attachRoom() {
        guard case .wall(_, let segment) = selection, let side = wallSide(segment) else { return }
        guard let value = Sketch.parseLength(depth, imperial: imperial), value >= 0.5,
              let corners = Sketch.attached(to: room.plan, wall: side.number, depth: value, thickness: sketch.wallThickness) else {
            message("Глубина — от 0,5 м."); return
        }
        attach(corners, nil)
    }

    // MARK: Дверь, проём, окно

    @ViewBuilder private func openingPanel(_ id: UUID) -> some View {
        if let segment = room.plan.segments.first(where: { $0.id == id }) {
            let width = segment.start.distance(to: segment.end)
            let title = segment.kind == .window ? "Окно" : (segment.kind == .door ? "Дверь" : "Проём")
            let twin = Sketch.twin(of: id, in: room.id, rooms: sketch.rooms, maxGap: sketch.twinGap) != nil
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(title.tr, systemImage: segment.kind == .window ? "window.vertical.closed" : "door.left.hand.open")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Text(Units.length(width)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.accent)
                }
                if twin {
                    Text("Между двумя комнатами: правка и удаление — сразу в обеих.").font(.footnote).foregroundStyle(Theme.muted)
                }
                SketchLengthField(title: "Ширина", text: $length, imperial: imperial, apply: { value in
                    if edit({ s in try s.resizeOpening(id, in: room.id, width: value) }) { Haptics.success() }
                }, invalid: { message("Впишите ширину числом, например 0,8.") })
                .onAppear { length = Sketch.lengthText(width, imperial: imperial) }
                HStack(spacing: 6) {
                    if segment.kind == .door {
                        SketchAction(title: "Открывать в другую сторону", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                            if edit({ s in try s.resizeOpening(id, in: room.id, width: width, flip: true) }) { Haptics.tap() }
                        }
                    }
                    SketchAction(title: "Удалить", icon: "trash", role: .destructive) {
                        if edit({ s in s.removeOpening(id, in: room.id) }) { select(.room(room.id)); Haptics.warning() }
                    }
                }
                Text("Тип двери или окна, высоту и подоконник уточните потом в плане — для сметы.")
                    .font(.footnote).foregroundStyle(Theme.faint)
            }
        } else {
            Text("Этого проёма уже нет на рисунке.").font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}

// MARK: - По размерам: прямоугольник или стена за стеной

struct SketchDimensionsSheet: View {
    let names: [String]
    let imperial: Bool
    let onAdd: ([PlanPoint], String) -> Void
    @Environment(\.dismiss) private var dismiss

    private struct Row: Identifiable {
        let id = UUID()
        var length = ""
        var angle: Double
    }

    @State private var chain = false
    @State private var name = "Комната".tr
    @State private var width = ""
    @State private var depth = ""
    @State private var rows: [Row] = [Row(angle: 0), Row(angle: 90), Row(angle: 180), Row(angle: 270)]

    private struct Direction: Identifiable {
        let angle: Double
        let icon: String
        let title: String
        var id: Double { angle }
    }

    private static let directions: [Direction] = [
        Direction(angle: 0, icon: "arrow.right", title: "Вправо"), Direction(angle: 45, icon: "arrow.down.right", title: "Вправо‑вниз"),
        Direction(angle: 90, icon: "arrow.down", title: "Вниз"), Direction(angle: 135, icon: "arrow.down.left", title: "Влево‑вниз"),
        Direction(angle: 180, icon: "arrow.left", title: "Влево"), Direction(angle: 225, icon: "arrow.up.left", title: "Влево‑вверх"),
        Direction(angle: 270, icon: "arrow.up", title: "Вверх"), Direction(angle: 315, icon: "arrow.up.right", title: "Вправо‑вверх"),
    ]

    private func value(_ text: String) -> Double? { Sketch.parseLength(text, imperial: imperial) }

    /// Стена без длины, после которой длины уже есть (или вписано не число).
    private var skipped: Int? {
        guard let filled = rows.lastIndex(where: { value($0.length) != nil }) else { return nil }
        return rows.indices.first { value(rows[$0].length) == nil && ($0 < filled || !rows[$0].length.isEmpty) }
    }

    /// Почему «Добавить на рисунок» недоступна; уже переведено.
    private var reason: String? {
        guard result == nil else { return nil }
        guard chain else { return "Впишите ширину и длину — от 0,5 м".tr }
        if let skipped { return String(format: "%@: впишите длину числом".tr, MaketWalls.title(skipped)) }
        return rows.filter { value($0.length) != nil }.count < 2 ? "Впишите длины хотя бы двух стен".tr : "Так стены не сходятся — проверьте размер".tr
    }

    private var result: (corners: [PlanPoint], gap: Double)? {
        if chain {
            // Пропущенная стена посередине дала бы другую комнату: пустой может остаться только последняя.
            guard skipped == nil else { return nil }
            let steps = rows.compactMap { row in value(row.length).map { Sketch.Step(length: $0, angle: row.angle) } }
            return Sketch.chain(steps)
        }
        guard let w = value(width), let d = value(depth), w >= 0.5, d >= 0.5, w <= 100, d <= 100 else { return nil }
        return ([PlanPoint(x: 0, y: 0), PlanPoint(x: w, y: 0), PlanPoint(x: w, y: d), PlanPoint(x: 0, y: d)], 0)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Знаете размеры по рулетке или по плану БТИ — впишите их, комната встанет на рисунок рядом с остальными.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    TextField("Название", text: $name).font(.headline).padding(12).fieldSurface()
                    SketchNameChips(current: name) { name = $0 }
                    PillSegmented(selection: $chain, segments: [
                        PillSegment("Прямоугольник", value: false, icon: "rectangle"),
                        PillSegment("Стена за стеной", value: true, icon: "point.topleft.down.to.point.bottomright.curvepath"),
                    ], style: .neutral)
                    if chain { chainEditor } else { rectangleEditor }
                    preview
                    PrimaryButton(title: "Добавить на рисунок", icon: "checkmark.circle") {
                        guard let result else { return }
                        onAdd(result.corners, name.trimmingCharacters(in: .whitespaces).isEmpty ? "Комната".tr : name)
                        dismiss()
                    }
                    .disabled(result == nil)
                    if let reason { MaketDisabledReason(reason) }
                }
                .padding(20)
            }
            .screenBackground(mesh: false)
            .navigationTitle("По размерам").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        }
    }

    private var rectangleEditor: some View {
        HStack(spacing: 10) {
            field("Ширина", $width)
            field("Длина", $depth)
        }
    }

    private var chainEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Идите вдоль стен по кругу: длина каждой стены и куда она идёт. Последняя стена замкнётся сама.")
                .font(.footnote).foregroundStyle(Theme.muted)
            ForEach(rows: $rows) { $row in
                HStack(spacing: 8) {
                    Text(MaketWalls.title(rows.firstIndex { $0.id == row.id } ?? 0))
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary).frame(width: 64, alignment: .leading)
                    Menu {
                        ForEach(Self.directions) { direction in
                            Button { row.angle = direction.angle } label: { Label(direction.title.tr, systemImage: direction.icon) }
                        }
                    } label: {
                        Image(systemName: Self.directions.first { $0.angle == row.angle }?.icon ?? "arrow.right")
                            .font(.headline).foregroundStyle(Theme.accent)
                            .frame(width: 44, height: 44)
                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .accessibilityLabel(Text("Направление"))
                    TextField(imperial ? "12' 6\"" : "3,45", text: $row.length)
                        .keyboardType(.numbersAndPunctuation).font(.headline.monospacedDigit())
                        .padding(11).fieldSurface(12)
                    if rows.count > 3 {
                        Button { rows.removeAll { $0.id == row.id } } label: {
                            Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(Theme.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                            .accessibilityLabel(Text("Убрать стену"))
                    }
                }
            }
            Button {
                let next = ((rows.last?.angle ?? 270) + 90).truncatingRemainder(dividingBy: 360)
                rows.append(Row(angle: next))
            } label: { Label("Ещё стена", systemImage: "plus.circle") }
            .font(.subheadline.weight(.semibold)).tint(Theme.accent)
            // Последнюю стену не вписали нарочно — она замкнётся сама, это не ошибка.
            if let result, result.gap > 0.005, rows.allSatisfy({ value($0.length) != nil }) {
                Label(String(format: "Обход не сходится на %@ — последняя стена дорисована до начала.".tr, Units.length(result.gap)),
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
            TextField(imperial ? "12'" : "4,0", text: text).keyboardType(.numbersAndPunctuation).font(.headline.monospacedDigit())
                .padding(11).fieldSurface(12)
        }
    }

    private var preview: some View {
        Canvas { context, size in
            guard let polygon = result?.corners, polygon.count >= 3 else { return }
            let xs = polygon.map(\.x), ys = polygon.map(\.y)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let k = min((size.width - 40) / CGFloat(max(0.5, maxX - minX)), (size.height - 40) / CGFloat(max(0.5, maxY - minY)))
            let ox = (size.width - CGFloat(maxX - minX) * k) / 2, oy = (size.height - CGFloat(maxY - minY) * k) / 2
            func pt(_ p: PlanPoint) -> CGPoint { CGPoint(x: ox + CGFloat(p.x - minX) * k, y: oy + CGFloat(p.y - minY) * k) }
            var path = Path()
            path.move(to: pt(polygon[0]))
            for p in polygon.dropFirst() { path.addLine(to: pt(p)) }
            path.closeSubpath()
            context.fill(path, with: .color(Theme.accentTint))
            context.stroke(path, with: .color(Theme.ink), lineWidth: 3)
            let area = abs(PlanMath.signedArea2(polygon)) / 2
            context.draw(Text(Units.area(area)).font(.headline.monospacedDigit()).foregroundColor(Theme.ink), at: CGPoint(x: size.width / 2, y: size.height / 2))
        }
        .frame(height: 180)
        .frame(maxWidth: .infinity)
        .softCard()
        .accessibilityHidden(true)
    }
}

// MARK: - Настройки рисунка

/// Все правки здесь — через `edit` экрана: каждая отменяется стрелкой, как правка комнаты.
struct SketchSettingsSheet: View {
    let sketch: PlanSketch
    /// Чей черновик: картинка подложки лежит рядом с ним.
    let object: UUID
    let edit: (_ coalesce: String?, _ change: (inout PlanSketch) throws -> Void) -> Bool
    let onCalibrate: () -> Void
    let onRestart: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var ceiling = ""
    @State private var ceilingNote: String?
    @State private var ceilingFailed = false
    @State private var photo: PhotosPickerItem?
    @State private var confirmRestart = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("Объект") {
                        TextField("Название квартиры или дома", text: $name)
                            .font(.headline).padding(12).fieldSurface()
                            .onChange(of: name) { _, typed in
                                if typed != sketch.name { _ = edit("sketch-name") { s in s.name = typed } }
                            }
                        Text("Несколько комнат сохранятся одной квартирой (домом — если есть этажи) с этим названием.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    section("Высота потолка") {
                        TextField(Units.imperial ? "9'" : "2,70", text: $ceiling)
                            .keyboardType(.numbersAndPunctuation).font(.headline.monospacedDigit())
                            .padding(.horizontal, 12).frame(minHeight: 48).fieldSurface(12)
                        HStack(spacing: 8) {
                            chip("Для новых комнат", icon: "plus.square") { setCeiling(all: false) }
                            chip("Для всех", icon: "square.grid.2x2") { setCeiling(all: true) }
                        }
                        if let ceilingNote {
                            Text(ceilingNote).font(.footnote.weight(.semibold))
                                .foregroundStyle(ceilingFailed ? Theme.danger : Theme.accent)
                        }
                    }
                    section("Толщина стен между комнатами") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Sketch.wallThicknesses, id: \.self) { t in
                                    let on = abs(sketch.wallThickness - t) < 1e-9
                                    Button { _ = edit(nil) { s in s.wallThickness = t }; Haptics.selection() } label: {
                                        Text(thicknessTitle(t)).font(.subheadline.weight(.bold)).monospacedDigit()
                                            .padding(.horizontal, 14).frame(minHeight: 44)
                                            .maketChoice(on)
                                    }
                                    .buttonStyle(PremiumPressStyle())
                                    .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                        Text("Пристроенные и примагниченные комнаты встают через такую стену; дверь между ними — одна на обе.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    section("Обвести план с фото") {
                        Text("Сфотографируйте план БТИ, эвакуационную схему или рисунок от руки — он ляжет под рисунок, обводите поверх.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        PhotosPicker(selection: $photo, matching: .images) {
                            SecondaryActionLabel(title: sketch.underlay == nil ? "Выбрать фото плана" : "Другое фото", icon: "photo")
                        }
                        if sketch.underlay != nil {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Прозрачность").font(.footnote).foregroundStyle(Theme.muted)
                                Slider(value: Binding(get: { sketch.underlay?.opacity ?? 0.45 },
                                                      set: { value in _ = edit("opacity") { s in s.underlay?.opacity = value } }),
                                       in: 0.1...0.9)
                                .tint(Theme.fill)
                            }
                            HStack(spacing: 8) {
                                chip("Задать масштаб", icon: "ruler") { onCalibrate() }
                                chip("Убрать фото", icon: "trash", danger: true) { removePhoto() }
                            }
                            Text("Масштаб: проведите пальцем по стене на фото и впишите её настоящую длину.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    if !sketch.rooms.isEmpty || sketch.underlay != nil {
                        Button { confirmRestart = true } label: { MaketButtonFace(title: "Начать заново", icon: "trash", kind: .danger) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                .padding(20)
            }
            .screenBackground(mesh: false)
            .navigationTitle("Настройки рисунка").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
            .onAppear {
                name = sketch.name
                ceiling = Sketch.lengthText(sketch.ceilingHeight, imperial: Units.imperial)
            }
            .onChange(of: photo) { _, item in if let item { load(item) } }
            .confirmationDialog("Стереть весь рисунок?", isPresented: $confirmRestart, titleVisibility: .visible) {
                Button("Стереть", role: .destructive) { onRestart(); dismiss() }
                Button("Отмена", role: .cancel) {}
            }
        }
    }

    private func chip(_ title: String, icon: String, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: icon).font(.subheadline.weight(.bold)).foregroundStyle(danger ? Theme.danger : Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.8)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 48)
                .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    /// «12 см» или дюймы.
    private func thicknessTitle(_ t: Double) -> String {
        Units.imperial ? Units.length(t) : String(format: "%d см".tr, Int((t * 100).rounded()))
    }

    private func setCeiling(all: Bool) {
        guard let value = Sketch.parseLength(ceiling, imperial: Units.imperial), (1.8...8).contains(value) else {
            ceilingFailed = true
            ceilingNote = String(format: "Высота потолка — от %@ до %@.".tr, Units.length(1.8), Units.length(8))
            Haptics.warning()
            return
        }
        // Одним шагом отмены: высота для новых комнат и (по кнопке «Для всех») у всех нарисованных.
        let done = edit(nil) { s in
            s.ceilingHeight = value
            if all { for i in s.rooms.indices { s.rooms[i].plan = try PlanEditor.setCeilingHeight(s.rooms[i].plan, to: value) } }
        }
        guard done else { return }
        ceilingFailed = false
        ceilingNote = String(format: (all ? "Потолок %@ — у всех комнат." : "Потолок %@ — у новых комнат.").tr, Units.length(value))
        Haptics.success()
    }

    private func load(_ item: PhotosPickerItem) {
        Task { @MainActor in
            guard let data = try? await item.loadTransferable(type: Data.self), let picked = UIImage(data: data) else { return }
            guard let underlay = SketchUnderlayPhoto.save(picked, object: object) else { return }
            _ = edit(nil) { s in s.underlay = underlay }
            Haptics.success()
        }
    }

    /// Картинка остаётся на диске до сохранения рисунка: «Отменить» вернёт подложку.
    private func removePhoto() {
        _ = edit(nil) { s in s.underlay = nil }
    }
}

// MARK: - Фото плана под рисунком

@MainActor enum SketchUnderlayPhoto {
    /// Картинка — рядом с черновиком, до 2400 точек по длинной стороне: память и скорость холста. Своё имя файла у каждого фото:
    /// отмена вернёт прежнюю подложку вместе с её картинкой. nil — не записалась.
    static func save(_ picked: UIImage, object: UUID) -> SketchUnderlay? {
        let longest = max(picked.size.width, picked.size.height)
        let k = min(1, 2400 / max(1, longest))
        let size = CGSize(width: (picked.size.width * k).rounded(), height: (picked.size.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in picked.draw(in: CGRect(origin: .zero, size: size)) }
        // Пока без масштаба: фото шириной 10 м от начала рисунка.
        let underlay = SketchUnderlay(origin: PlanPoint(x: 0, y: 0), metersPerPixel: 10 / Double(max(1, size.width)),
                                      opacity: 0.45, file: SketchDraft.newUnderlayFile())
        guard let url = SketchDraft.underlayURL(underlay, object: object), let jpeg = resized.jpegData(compressionQuality: 0.85) else { return nil }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jpeg.write(to: url, options: .atomic)
        } catch { return nil }
        return underlay
    }
}

// MARK: - Подсказка первого раза

struct SketchCoach: View {
    let done: () -> Void

    var body: some View {
        ZStack {
            Theme.heroShade.opacity(0.5).ignoresSafeArea().onTapGesture(perform: done)
            VStack(alignment: .leading, spacing: 14) {
                Text("Рисуйте, как на бумаге").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                row("scribble.variable", "Обведите комнату пальцем", "Стены выпрямятся, углы станут прямыми. Не страшно, если криво.")
                row("ruler", "Впишите точный размер", "Нажмите на стену и впишите длину по рулетке — план подстроится.")
                row("rectangle.righthalf.inset.filled.arrow.right", "Квартира и дом", "Рисуйте следующую комнату рядом — она примагнитится через стену. Этажи — кнопкой сверху.")
                row("hand.pinch", "Два пальца", "Сдвиг и масштаб. Отмена — стрелкой сверху.")
                PrimaryButton(title: "Понятно, рисую", icon: "pencil.tip", action: done)
            }
            .padding(20)
            .frame(maxWidth: 420)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .padding(20)
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.headline).foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Text(text.tr).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }
}

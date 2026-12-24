import SwiftUI

// MARK: - «Пронесём?»: пройдёт ли вещь в двери этой квартиры и повернёт ли в коридоре
// Счёт — Core/CarryCheck.swift, двери — с планов комнат. Планов нет — ширину двери ставят линейкой.

struct CarryView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var item = CarryItem.all[0]
    /// Дверь, которую вписали сами.
    @State private var width = 0.8

    /// Двери всех комнат; общая дверь двух комнат — один раз.
    private var doors: [CarryDoor] {
        var out: [CarryDoor] = [], seen: Set<String> = []
        for plan in store.floorPlans {
            for door in plan.doors where door.length >= 0.4 {
                let id = [plan.id.uuidString, "\(Int(door.length * 100))", "\(Int((door.start.x + door.end.x) * 50))", "\(Int((door.start.y + door.end.y) * 50))"].joined(separator: "-")
                guard seen.insert(id).inserted else { continue }
                out.append(CarryDoor(id: id, room: plan.name.tr, width: door.length, height: door.height > 1.5 ? door.height : 2.05))
            }
        }
        return out
    }

    var body: some View {
        let own = doors, all = own.isEmpty ? [CarryDoor(id: "own", room: "Дверь".tr, width: width, height: 2.05)] : own
        let check = CarryCheck(item, doors: all)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let worst = check.worst {
                    CarryPicture(item: item, line: worst).frame(height: 250)
                    answer(check, worst)
                }
                things
                if own.isEmpty {
                    MaketRulerPicker(title: "Ширина двери", value: $width, scale: RulerScale(low: 0.5, high: 2, step: 0.01), text: Self.size, mark: { CalculationEngine.format($0 * 100) })
                }
                sizes
                turn(check)
                if !own.isEmpty { list(check) }
                Text("Это расчёт по размерам. Перед покупкой измерьте дверь рулеткой: наличник и петли съедают сантиметры.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Измерить дверь рулеткой", icon: "ruler") { open(.ruler) } }
        .pageTitle(Text("Пронесём?"))
        .hidesFloatingTabBar()
        .helperScreen("Пронесём?")
    }

    /// «90 см», «2,3 м».
    private static func size(_ value: Double) -> String {
        guard !Units.imperial else { return Units.length(value) }
        return value < 1 ? String(format: "%lld см".tr, Int((value * 100).rounded())) : String(format: "%@ м".tr, CalculationEngine.format((value * 100).rounded() / 100))
    }

    private func answer(_ check: CarryCheck, _ worst: CarryCheck.Line) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: Self.words(worst.way)).maketFont(30, .semibold, relativeTo: .title).tracking(-0.9)
                .foregroundStyle(worst.way.passes ? Theme.ink : Theme.danger).accessibilityAddTraits(.isHeader)
            Text(verbatim: note(worst)).font(.body).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    static func words(_ way: CarryCheck.Way) -> String {
        switch way {
        case .upright: return "Пройдёт как есть".tr
        case .side: return "Пройдёт на боку".tr
        case .noLegs: return "Пройдёт без ножек".tr
        case .no(let short): return String(format: "Не пройдёт: мало на %@".tr, size(short))
        }
    }

    private func note(_ line: CarryCheck.Line) -> String {
        let door = String(format: "%1$@, дверь %2$@".tr, line.door.room, Self.size(line.door.width))
        return line.way.passes ? door + " · " + String(format: "запас %@".tr, Self.size(line.spare)) : door
    }

    private var things: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CarryItem.all) { thing in
                    GlassChip(thing.title, selected: thing.id == item.id) { withAnimation(.snappy) { item = thing } }
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    private var sizes: some View {
        VStack(spacing: 8) {
            ruler("Длина", \.length)
            ruler("Глубина", \.depth)
            ruler("Высота", \.height)
        }
    }

    private func ruler(_ title: String, _ key: WritableKeyPath<CarryItem, Double>) -> some View {
        MaketRulerPicker(title: title, value: Binding(get: { item[keyPath: key] }, set: { item[keyPath: key] = $0 }), scale: RulerScale(low: 0.1, high: 3.5, step: 0.01),
                         text: { Units.imperial ? Units.length($0) : String(format: "%lld см".tr, Int(($0 * 100).rounded())) }, mark: { CalculationEngine.format($0 * 100) })
    }

    private func turn(_ check: CarryCheck) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "arrow.turn.up.right").font(.title3.weight(.medium)).foregroundStyle(Theme.accent).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: String(format: "Для поворота нужен коридор %@".tr, Self.size(check.turn))).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Угол 90° между двумя одинаковыми коридорами").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func list(_ check: CarryCheck) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Двери", note: "\(check.lines.count)")
            MaketActionGroup {
                ForEach(check.lines) { line in
                    HStack(spacing: 12) {
                        Image(systemName: line.way.passes ? "checkmark" : "xmark").font(.subheadline.weight(.semibold))
                            .foregroundStyle(line.way.passes ? Theme.onAccent : Theme.danger)
                            .frame(width: 30, height: 30).background(line.way.passes ? Theme.fill : Theme.dangerTint, in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: line.door.room).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(verbatim: Self.words(line.way)).font(.subheadline).foregroundStyle(line.way.passes ? Theme.muted : Theme.danger)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: Self.size(line.door.width)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { if line.id != check.lines.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 6)
    }
}

/// Дверь спереди, в проёме — вещь тем боком, которым её несут.
private struct CarryPicture: View {
    let item: CarryItem
    let line: CarryCheck.Line

    /// Чем вещь смотрит в проём: ширина и высота, м.
    private var face: (width: Double, height: Double) {
        let front = min(item.length, item.depth)
        switch line.way {
        case .upright: return (front, item.height)
        case .no where !item.tilts: return (front, item.height)
        case .side: return pair(item.height)
        case .noLegs, .no: return pair(max(item.height - item.legs, 0.05))
        }
    }

    private func pair(_ height: Double) -> (width: Double, height: Double) {
        let sides = [item.length, item.depth, height].sorted()
        return (sides[0], sides[1])
    }

    var body: some View {
        let face = self.face
        Canvas { context, size in
            let k = size.height * 0.92 / max(line.door.height, face.height, 2.05), middle = size.width / 2, floor = size.height * 0.96
            let door = CGRect(x: middle - line.door.width * k / 2, y: floor - line.door.height * k, width: line.door.width * k, height: line.door.height * k)
            let thing = CGRect(x: middle - face.width * k / 2, y: floor - face.height * k, width: face.width * k, height: face.height * k)
            var wall = Path()
            wall.move(to: CGPoint(x: 0, y: floor)); wall.addLine(to: CGPoint(x: size.width, y: floor))
            context.stroke(wall, with: .color(Theme.faint), lineWidth: 2)
            context.fill(Path(door), with: .color(Theme.panelRaised))
            var frame = Path()
            frame.move(to: CGPoint(x: door.minX, y: floor)); frame.addLine(to: CGPoint(x: door.minX, y: door.minY))
            frame.addLine(to: CGPoint(x: door.maxX, y: door.minY)); frame.addLine(to: CGPoint(x: door.maxX, y: floor))
            context.stroke(frame, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 6, lineJoin: .miter))
            let box = Path(roundedRect: thing, cornerRadius: 7)
            context.fill(box, with: .color((line.way.passes ? Theme.fill : Theme.danger).opacity(0.85)))
        }
        .animation(.snappy, value: item)
        .accessibilityHidden(true)
    }
}

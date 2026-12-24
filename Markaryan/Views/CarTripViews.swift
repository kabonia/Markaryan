import SwiftUI

// MARK: - «Одна поездка»: машина с покупками, вес и что взять сейчас

/// Карточка над списком покупок: увезёте ли всё за раз.
struct CarTripCard: View {
    let trip: CarTrip
    let open: () -> Void

    var body: some View {
        Button { Haptics.tap(); open() } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Одна поездка").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(trip.fits ? "Увезёте за раз" : "За раз не увезти").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: TripWords.line(trip)).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                TripCarPicture(cargo: trip.cargo).frame(width: 112, height: 72)
            }
            .padding(14)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

enum TripWords {
    static func weight(_ kilograms: Double) -> String {
        kilograms >= 1_000 ? ShoppingText.number((kilograms / 100).rounded() / 10, digits: 1) + " " + "т".tr : "\(Int(kilograms.rounded())) " + "кг".tr
    }

    /// «426 кг, легковая увезёт около 350».
    static func line(_ trip: CarTrip) -> String {
        let real = trip.unknown > 0 ? String(format: "от %@".tr, weight(trip.weight)) : weight(trip.weight)
        return real + ", " + String(format: "%@ увезёт около %@".tr, trip.car.title.tr.lowercased(), weight(trip.car.limit))
    }
}

/// Что положить в машину сейчас: сняли галочку — вес пересчитался.
struct CarTripSheet: View {
    let title: String
    let cargo: [TripCargo]
    /// «Доставка»: заявка в магазин.
    let deliver: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shopping.car") private var carName = TripCar.sedan.rawValue
    @State private var left: Set<UUID> = []

    private var car: TripCar { TripCar(rawValue: carName) ?? .sedan }
    private var trip: CarTrip { CarTrip(cargo: cargo.filter { !left.contains($0.id) }, car: car) }

    var body: some View {
        let trip = self.trip
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: "Одна поездка")
                TripCarPicture(cargo: trip.cargo).frame(height: 190).frame(maxWidth: .infinity)
                    .animation(.snappy, value: left)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: TripWords.weight(trip.weight)).maketFont(42, .light, relativeTo: .largeTitle, digits: true).tracking(-1.8)
                            .foregroundStyle(trip.fits ? Theme.ink : Theme.danger).contentTransition(.numericText(value: trip.weight))
                        Text(verbatim: String(format: "машина увезёт около %@".tr, TripWords.weight(car.limit))).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    GeometryReader { box in
                        Capsule().fill(Theme.track)
                            .overlay(alignment: .leading) {
                                Capsule().fill(trip.fits ? Theme.fill : Theme.danger).frame(width: box.size.width * CGFloat(min(1, trip.share)))
                            }
                    }
                    .frame(height: 10).accessibilityHidden(true)
                }
                MaketSegments(selection: Binding(get: { car }, set: { carName = $0.rawValue }), items: TripCar.allCases.map { ($0, $0.title, nil) })
                advice(trip)
                list
                if trip.unknown > 0 {
                    MWNote(text: String(format: "Веса не знаем у вещей: %lld. Итог без них".tr, trip.unknown))
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned {
            MaketButtonRow {
                MaketButton(title: "Доставка", icon: "shippingbox", primary: false) { dismiss(); deliver() }
                ShareLink(item: text(trip)) { MaketButtonFace(title: "Отправить", icon: "paperplane", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .disabled(trip.cargo.isEmpty)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private func advice(_ trip: CarTrip) -> some View {
        let long = trip.tooLong
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: head(trip)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: long.isEmpty ? (trip.fits ? "Тяжёлое кладите вниз и к спинкам сидений".tr : "Снимите галочку с тяжёлого или закажите доставку".tr)
                 : String(format: "Длинное не войдёт: %@".tr, ScreenText.list(long.prefix(2).map { $0.name.tr }))).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(trip.fits && long.isEmpty ? Theme.accentTint : Theme.dangerTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func head(_ trip: CarTrip) -> String {
        if trip.cargo.isEmpty { return "Отметьте, что берёте".tr }
        if trip.fits { return "Увезёте за раз".tr }
        return String(format: "Понадобится поездок: %lld".tr, trip.trips)
    }

    private var list: some View {
        MWListCard {
            ForEach(cargo) { item in
                let on = !left.contains(item.id)
                Button {
                    Haptics.selection()
                    withAnimation(.snappy) { if on { left.insert(item.id) } else { left.remove(item.id) } }
                } label: {
                    HStack(spacing: 12) {
                        MaketCheckMark(on: on)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name.tr).font(.headline).foregroundStyle(on ? Theme.ink : Theme.muted)
                            Text(verbatim: item.count).font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(verbatim: item.weight.map(TripWords.weight) ?? "—").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    .frame(minHeight: 60).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                if item.id != cargo.last?.id { MWDivider() }
            }
        }
    }

    private func text(_ trip: CarTrip) -> String {
        ([title] + trip.cargo.map { "• " + $0.name.tr + " — " + $0.count }).joined(separator: "\n")
    }
}

/// Машина сбоку: внутри коробки, крупнее — тяжелее.
struct TripCarPicture: View {
    let cargo: [TripCargo]

    private static let paints: [Color] = [Color(red: 0.80, green: 0.56, blue: 0.35), Color(red: 0.55, green: 0.72, blue: 0.88), Color(red: 0.62, green: 0.77, blue: 0.68),
                                          Color(red: 0.93, green: 0.72, blue: 0.36), Color(red: 0.80, green: 0.75, blue: 0.68)]

    var body: some View {
        Canvas { context, size in draw(context, size) }
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        // Рисунок задуман в поле 220 × 130 и растягивается целиком.
        let scale = min(size.width / 220, size.height / 130)
        var c = context
        c.translateBy(x: (size.width - 220 * scale) / 2, y: (size.height - 130 * scale) / 2)
        c.scaleBy(x: scale, y: scale)
        var body = Path()
        body.move(to: CGPoint(x: 4, y: 108))
        body.addLine(to: CGPoint(x: 4, y: 78))
        body.addQuadCurve(to: CGPoint(x: 16, y: 62), control: CGPoint(x: 6, y: 66))
        body.addLine(to: CGPoint(x: 40, y: 20))
        body.addQuadCurve(to: CGPoint(x: 54, y: 12), control: CGPoint(x: 45, y: 12))
        body.addLine(to: CGPoint(x: 206, y: 12))
        body.addQuadCurve(to: CGPoint(x: 216, y: 22), control: CGPoint(x: 216, y: 12))
        body.addLine(to: CGPoint(x: 216, y: 108))
        body.closeSubpath()
        c.fill(body, with: .color(Theme.sceneCar))
        var hold = Path()
        hold.addRoundedRect(in: CGRect(x: 62, y: 20, width: 146, height: 82), cornerSize: CGSize(width: 5, height: 5))
        c.fill(hold, with: .color(Theme.sceneCarHold))
        var window = Path()
        window.move(to: CGPoint(x: 24, y: 60)); window.addLine(to: CGPoint(x: 44, y: 24)); window.addLine(to: CGPoint(x: 56, y: 24)); window.addLine(to: CGPoint(x: 56, y: 60))
        window.closeSubpath()
        c.fill(window, with: .color(Theme.sceneCarHold))
        c.fill(Path(roundedRect: CGRect(x: 212, y: 70, width: 6, height: 14), cornerRadius: 2), with: .color(Theme.sceneDanger))
        for (index, box) in boxes().enumerated() {
            let shape = Path(roundedRect: box, cornerRadius: 2.5)
            c.fill(shape, with: .color(Self.paints[index % Self.paints.count]))
            c.stroke(shape, with: .color(.black.opacity(0.25)), lineWidth: 0.8)
        }
        for x in [40.0, 176.0] {
            c.fill(Path(ellipseIn: CGRect(x: x - 17, y: 91, width: 34, height: 34)), with: .color(Theme.sceneCarTyre))
            c.fill(Path(ellipseIn: CGRect(x: x - 9, y: 99, width: 18, height: 18)), with: .color(Theme.sceneCarHub))
        }
    }

    /// Коробки рядами от пола: ширина и высота — от веса.
    private func boxes() -> [CGRect] {
        let heavy = cargo.map { max(4, $0.weight ?? 6) }.sorted(by: >).prefix(9)
        guard let most = heavy.first else { return [] }
        var out: [CGRect] = []
        var x = 66.0, floor = 100.0, row = 0.0
        for weight in heavy {
            let side = (weight / most).squareRoot()
            let width = max(16, 74 * side), height = max(9, 36 * side)
            if x + width > 204 {
                x = 66 + Double(out.count % 2) * 6
                floor -= row + 1.5
                row = 0
            }
            guard floor - height > 22 else { break }
            out.append(CGRect(x: x, y: floor - height, width: width, height: height))
            x += width + 2
            row = max(row, height)
        }
        return out
    }
}

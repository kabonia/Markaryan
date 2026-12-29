import SwiftUI

// MARK: - «Сколько кубов в куче»: обойти, вписать длину — кубы, тонны, машины и сверка с накладной
// Счёт — Core/PileCount.swift. Работает на любом iPhone; на iPhone Pro кучу ещё и снимают камерой — точнее (PhotoScanViews.swift).

struct PileView: View {
    @State private var pile = PileCount.start(.round)
    /// Размеры каждой формы помним, пока экран открыт.
    @State private var drafts: [PileCount.Shape: PileCount] = [:]
    @State private var bill: PileBill
    @State private var live = false
    /// До съёмки камерой — чтобы вернуть одним касанием.
    @State private var typed: PileCount?
    @State private var guide: ShootKind?
    @State private var shooting = false
    @State private var shot: PhotoScanItem?
    @AppStorage("photoScan.material") private var materialIndex = 0
    @AppStorage("photoScan.tripPrice") private var tripPrice = 0.0

    init(shape: PileCount.Shape = .round, checking: Bool = false) {
        _pile = State(initialValue: .start(shape))
        _bill = State(initialValue: PileBill(isOn: checking))
    }

    /// Куча, снятая камерой, и накладная рядом: пример «Дом в соснах».
    init(shot: PileCount, bill: PileBill) {
        _pile = State(initialValue: shot)
        _bill = State(initialValue: bill)
    }

    private var material: PileMaterial { PileMaterial.at(materialIndex) }
    private var shape: Binding<PileCount.Shape> {
        Binding(get: { pile.shape }, set: { next in
            drafts[pile.shape] = pile
            typed = nil
            withAnimation(.snappy) { pile = drafts[next] ?? .start(next) }
        })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PillSegmented(selection: shape, segments: PileCount.Shape.allCases.map { PillSegment($0.title, value: $0, icon: $0.symbol) }, style: .neutral, tall: true)
                PilePicture(pile: pile, material: material).frame(height: 236)
                answer
                if pile.isShot { shotCard } else {
                    camera
                    how
                    sizes
                }
                materials
                if pile.shape == .pit { PitCard(pile: pile, material: material) }
                PileHaul(volume: pile.hauled(material), loosened: pile.shape == .pit)
                if pile.shape != .pit { PileBillCard(bill: $bill, counted: pile.volume(material), tolerance: pile.tolerance, material: material) }
                model
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .maketPinned { send }
        .pageTitle("Сколько кубов в куче")
        .hidesFloatingTabBar()
        .helperScreen("Сколько кубов в куче")
        .onChange(of: material) { old, new in bill.retake(old, new) }
        .fullScreenCover(isPresented: $live) {
            PileLiveView(material: material, pit: pile.shape == .pit) { made in
                if typed == nil { typed = pile }
                withAnimation(.snappy) { pile = made }
            }
        }
        .shootGuide($guide) { _ in shooting = true }
        .fullScreenCover(isPresented: $shooting) { PhotoCaptureView(area: false, heap: true) { shot = $0 } }
        .navigationDestination(item: $shot) { PhotoModelView(item: $0, initialTool: .volume) }
    }

    // MARK: Ответ

    private var answer: some View {
        VStack(spacing: 4) {
            Text(verbatim: "≈ " + Units.volume(pile.volume(material))).maketFont(38, .semibold, relativeTo: .largeTitle).tracking(-1.2)
                .monospacedDigit().contentTransition(.numericText()).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(verbatim: Units.weight(pile.tons(material)) + " · " + String(format: "точность ±%lld %%".tr, Int(pile.tolerance * 100))).font(.body).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: pile)
    }

    private var how: some View {
        Text(pile.shape.how.tr.held).font(.subheadline).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Размеры

    @ViewBuilder private var sizes: some View {
        VStack(spacing: 8) {
            switch pile.shape {
            case .round:
                ruler("Обойти вокруг", $pile.around, RulerScale(low: 2, high: 80, step: 0.1), steps: true)
                known
            case .long:
                ruler("Длина", $pile.length, RulerScale(low: 1, high: 60, step: 0.1), steps: true)
                ruler("Ширина", $pile.width, RulerScale(low: 1, high: 20, step: 0.1), steps: true)
                known
            case .truck:
                ruler("Длина кузова", $pile.length, RulerScale(low: 1, high: 14, step: 0.05))
                ruler("Ширина кузова", $pile.width, RulerScale(low: 1, high: 3, step: 0.05))
                ruler("Насыпано по высоте", rise, RulerScale(low: 0.1, high: 3, step: 0.05))
            case .pit:
                ruler("Длина", $pile.length, RulerScale(low: 0.5, high: 60, step: 0.1))
                ruler("Ширина", $pile.width, RulerScale(low: 0.3, high: 30, step: 0.1))
                ruler("Глубина", rise, RulerScale(low: 0.1, high: 8, step: 0.05))
            }
        }
    }

    private var rise: Binding<Double> { Binding(get: { pile.rise(material) }, set: { pile.height = $0 }) }

    /// Высоту меряют редко: по умолчанию она выходит сама.
    @ViewBuilder private var known: some View {
        let on = Binding(get: { pile.height != nil }, set: { on in
            withAnimation(.snappy) { pile.height = on ? RulerScale(low: 0.2, high: 12, step: 0.05).snapped(pile.natural(material)) : nil }
        })
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: on) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Вписать высоту").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: pile.height == nil ? natural : "измерили от земли до верхушки".tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            if pile.height != nil {
                MaketRulerPicker(title: "Высота", value: rise, scale: RulerScale(low: 0.2, high: 12, step: 0.05), text: { Units.length($0) })
            }
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// «сейчас 1,29 м: песок сам ложится под углом 34°».
    private var natural: String {
        String(format: "сейчас %1$@: материал сам ложится под углом %2$lld°".tr, Units.length(pile.natural(material)), Int(material.angle)).held
    }

    private func ruler(_ title: String, _ value: Binding<Double>, _ scale: RulerScale, steps: Bool = false) -> some View {
        MaketRulerPicker(title: title, value: value, scale: scale, text: { metres in
            let size = Units.length(metres)
            guard steps else { return size }
            return size + " · " + String(format: "≈ %lld шагов".tr, PileCount.steps(metres)).replacingOccurrences(of: " ", with: "\u{00A0}")
        })
    }

    private var materials: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PileMaterial.all.indices, id: \.self) { index in
                    GlassChip(PileMaterial.all[index].title, selected: index == materialIndex) { withAnimation(.snappy) { materialIndex = index } }
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollClipDisabled()
        .padding(.horizontal, -20)
    }

    // MARK: Камерой точнее

    @ViewBuilder private var camera: some View {
        if pile.shape != .truck, CameraStage.isSupported {
            MaketActionGroup {
                MaketActionRow(symbol: "camera.viewfinder", title: "Посчитать камерой", detail: (CameraStage.hasMesh ? "обойдите с iPhone — кубы растут прямо на экране" : "поставьте точки по низу — кубы сразу на экране").tr, value: "бесплатно", clip: "pile") { live = true }
            }
        }
    }

    /// Сняли камерой: размеры уже не вписывают, но к ним можно вернуться.
    private var shotCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "camera.viewfinder").font(.headline).foregroundStyle(Theme.onAccent).frame(width: 40, height: 40)
                    .background(Theme.fill, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Снято камерой").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: shotFacts).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                MaketButton(title: "Снять ещё раз", icon: "arrow.clockwise", primary: false, fill: true) { live = true }
                MaketButton(title: "Вписать размеры", icon: "ruler", primary: false, fill: true) { withAnimation(.snappy) { pile = typed ?? .start(pile.shape) }; typed = nil }
            }
        }
        .padding(16).softCard()
    }

    private var shotFacts: String {
        let size = (pile.shape == .long || pile.shape == .pit ? [pile.length, pile.width] : [pile.span, pile.span]).map { Units.length($0, digits: 1) }.joined(separator: " × ")
        return size + ", " + (pile.shape == .pit ? "глубина" : "высота").tr + " " + Units.length(pile.rise(material), digits: 1)
    }

    /// Модель кучи — когда нужен не только счёт: покрутить, измерить, отправить.
    @ViewBuilder private var model: some View {
        if pile.shape != .truck {
            if PhotoScanStore.captureSupported {
                MaketActionGroup {
                    MaketActionRow(symbol: "rotate.3d", title: "Снять 3D‑модель", detail: "минут пять: модель можно покрутить и отправить", value: "бесплатно") {
                        if ShootKind.heap.explained { shooting = true } else { guide = .heap }
                    }
                }
            }
            if !pile.isShot {
                Text(verbatim: (PhotoScanStore.captureSupported ? "По размерам — плюс‑минус 15 %. Съёмка камерой точнее: границу и уклон земли она видит сама."
                                : "По размерам — плюс‑минус 15 %. На iPhone Pro кучу можно снять камерой — выйдет точнее.").tr.held)
                    .captionStyle().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Отправить

    /// Не довезли — главное теперь это, а не расчёт.
    @ViewBuilder private var send: some View {
        let counted = pile.volume(material)
        if pile.shape != .pit, let gap = bill.shortage(counted: counted, tolerance: pile.tolerance) {
            HStack(spacing: 10) {
                ShareLink(item: bill.letter(gap, material: material, counted: counted, byCamera: pile.scanned != nil, inTruck: pile.shape == .truck)) {
                    MaketButtonFace(title: "Написать продавцу", icon: "paperplane", kind: .primary)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                ShareLink(item: letter) { MaketButtonFace(title: "Расчёт", icon: nil, kind: .second) }.buttonStyle(PressScaleStyle(scale: 0.98)).fixedSize()
            }
        } else {
            ShareLink(item: letter) { MaketButtonFace(title: "Отправить расчёт", icon: "paperplane", kind: .primary) }.buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private var letter: String {
        let volume = pile.volume(material), hauled = pile.hauled(material)
        var lines = [material.title.tr + ": ≈ " + Units.volume(volume) + " · " + Units.weight(pile.tons(material))]
        if pile.isShot {
            lines.append("Снято камерой".tr + ": " + shotFacts)
        } else {
            switch pile.shape {
            case .round: lines.append("Обойти вокруг".tr + ": " + Units.length(pile.around) + ", " + "высота".tr + " " + Units.length(pile.rise(material)))
            case .long, .truck: lines.append([pile.length, pile.width, pile.rise(material)].map { Units.length($0) }.joined(separator: " × "))
            case .pit: lines.append("Яма".tr + ": " + [pile.length, pile.width, pile.rise(material)].map { Units.length($0) }.joined(separator: " × "))
            }
        }
        lines.append(PileHaul.words(hauled, price: tripPrice))
        if pile.shape == .pit { lines.append("Засыпать".tr + ": ≈ " + Units.volume(pile.fill(material))) }
        if bill.isOn, pile.shape != .pit {
            lines.append("В накладной".tr + ": " + Units.volume(bill.ordered))
            if let gap = bill.shortage(counted: volume, tolerance: pile.tolerance) {
                lines.append(String(format: "Не хватает %@".tr, Units.volume(gap.cubes)) + (gap.money.map { " · " + CalculationEngine.money($0) } ?? ""))
            }
        }
        lines.append("Посчитано в".tr + " " + Brand.name)
        return lines.joined(separator: "\n")
    }
}

/// Яма: сколько вынули и сколько привезти, чтобы засыпать.
private struct PitCard: View {
    let pile: PileCount
    let material: PileMaterial

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                side("Вынули", pile.volume(material), "земля ещё в яме")
                side("Засыпать", pile.fill(material), "с утрамбовкой")
            }
            Text(verbatim: String(format: "Для засыпки: %1$@, ≈ %2$@ — %3$@.".tr, material.title.tr.lowercased(), Units.weight(pile.fill(material) * material.density),
                                  "\(MeshMeasure.trucks(pile.fill(material), body: PileHaul.truckSmall)) × " + PileHaul.truckLabel(small: true)).held)
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func side(_ title: String, _ cubes: Double, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
            Text(verbatim: "≈ " + Units.volume(cubes)).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension PileCount.Shape {
    /// Русские ключи.
    var title: String {
        switch self {
        case .round: return "Круглая"
        case .long: return "Длинная"
        case .truck: return "В кузове"
        case .pit: return "Яма"
        }
    }
    var symbol: String {
        switch self {
        case .round: return "mountain.2"
        case .long: return "arrow.left.and.right"
        case .truck: return "truck.box"
        case .pit: return "arrow.down.to.line"
        }
    }
    /// Что измерить — под ответом.
    var how: String {
        switch self {
        case .round: return "Обойдите кучу по самому низу и впишите, сколько вышло. Рулетки нет — считайте шаги: взрослый шаг около 70 см."
        case .long: return "Измерьте длину и ширину по самому низу. Рулетки нет — считайте шаги: взрослый шаг около 70 см."
        case .truck: return "Измерьте кузов внутри и докуда насыпано. Так сразу видно, сколько привезли, — ещё до выгрузки."
        case .pit: return "Измерьте длину, ширину и глубину. В кузове грунт рыхлее, поэтому вывозить придётся больше, чем сама яма."
        }
    }
}

// MARK: - Сколько машин и почём вывоз

/// Карточка машин — одна и для счёта по размерам, и для кучи, снятой камерой.
struct PileHaul: View {
    /// Столько повезут, м³.
    let volume: Double
    /// Грунт из ямы: объём уже с разрыхлением.
    let loosened: Bool
    @AppStorage("photoScan.tripPrice") private var tripPrice = 0.0
    @FocusState private var editing: Bool

    /// Кузов самосвала: 10 и 20 м³ (КамАЗ, Shacman) или 10 и 20 yd³ в США.
    static var truckSmall: Double { Units.imperial ? 10 / 1.30795 : 10 }
    static var truckBig: Double { Units.imperial ? 20 / 1.30795 : 20 }
    static func truckLabel(small: Bool) -> String { Units.imperial ? (small ? "10 yd³" : "20 yd³") : (small ? "10 " : "20 ") + "м³".tr }

    /// «Вывоз: 2 × 10 м³ ≈ 12 000 ₽» — в письмо.
    static func words(_ volume: Double, price: Double) -> String {
        let trips = MeshMeasure.trucks(volume, body: truckSmall)
        let truck: String = "\(trips) × " + truckLabel(small: true)
        return "Вывоз".tr + ": " + truck + (price > 0 ? " ≈ " + CalculationEngine.money(Double(trips) * price) : "")
    }

    var body: some View {
        let small = MeshMeasure.trucks(volume, body: Self.truckSmall), big = MeshMeasure.trucks(volume, body: Self.truckBig)
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Сколько машин", inCard: true)
            HStack(spacing: 10) {
                truck(small: true, small)
                truck(small: false, big)
            }
            HStack {
                Text(verbatim: "Рейс".tr + " " + Self.truckLabel(small: true)).font(.subheadline).foregroundStyle(Theme.muted)
                TextField("Цена", value: $tripPrice, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).focused($editing)
                    .font(.headline.weight(.semibold)).padding(.horizontal, 12).frame(maxWidth: 120, minHeight: 44).fieldSurface(12)
                Text(CalculationEngine.currencySymbol).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(verbatim: "≈ " + CalculationEngine.money(Double(small) * tripPrice)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            if loosened {
                Text(verbatim: String(format: "В кузове грунт рыхлее: повезут ≈ %@.".tr, Units.volume(volume)).held).font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .toolbar { ToolbarItemGroup(placement: .keyboard) { if editing { Spacer(); Button("Готово") { editing = false } } } }
        .onAppear { if tripPrice == 0 { tripPrice = CalculationEngine.currencySymbol == "₽" ? 6000 : 450 } }
    }

    private func truck(small: Bool, _ trips: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "truck.box").font(small ? .body : .title3).foregroundStyle(Theme.ink).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "\(trips) × " + Self.truckLabel(small: small)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                Text("с запасом").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

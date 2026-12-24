import SwiftUI

/// «Навес с раскроем»: форма (свод, двускатный, односкатный, плоский) и размеры → сервер (FreeCAD) считает стойки,
/// фермы, прогоны и раскрой по хлыстам → IFC, STEP и раскрой CSV. Открывается из «Площади по форме» (свод, полукруглый
/// свод, прямоугольник) с уже введёнными размерами. Ввод — в метрах или футах (Units); расчёт — в метрах.
/// Только компоненты и токены дизайн-системы.
struct CADCanopySheet: View {
    let title: String
    @State private var canopy: CADCanopy
    @State private var texts: [String: String] = [:]
    @FocusState private var focused: String?
    @StateObject private var runner = CADJobRunner()
    /// Параметры, для которых показана цена: изменили размеры — цену нужно посчитать заново.
    @State private var quoted: CADCanopy?

    init(canopy: CADCanopy = CADCanopy(), title: String) {
        self.title = title
        _canopy = State(initialValue: canopy)
    }

    private let imperial = Units.imperial
    private static let foot = 0.3048

    private struct Field: Identifiable {
        let id: String
        let title: String
        let keyPath: WritableKeyPath<CADCanopy, Double>
    }

    private var fields: [Field] {
        var list = [Field(id: "span", title: "Пролёт (ширина)", keyPath: \.span),
                    Field(id: "length", title: "Длина навеса", keyPath: \.length)]
        if canopy.shape.hasRise { list.append(Field(id: "rise", title: canopy.shape == .vault ? "Подъём дуги" : "Подъём ската", keyPath: \.rise)) }
        list += [Field(id: "height", title: "Высота стоек", keyPath: \.height),
                 Field(id: "frameSpacing", title: "Шаг рам", keyPath: \.frameSpacing)]
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: "Раскрой для цеха")
                Text("Стойки, фермы и прогоны навеса: сколько металла, как резать хлысты по 6 м, и модель для цеха (IFC, STEP).")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ParamCard("Форма", icon: canopy.shape.icon, palette: .teal) {
                    OptionChips(CADCanopy.Shape.allCases.map { ($0.rawValue, $0.title) },
                                selection: Binding(get: { canopy.shape.rawValue },
                                                   set: { canopy.shape = CADCanopy.Shape(rawValue: $0) ?? .vault }))
                    ForEach(fields) { field in
                        NumberInputField(title: "\(field.title.tr), \(imperial ? "ft" : "м".tr)", text: binding(field), id: field.id, focused: $focused)
                    }
                }
                ParamCard("Профили, мм", icon: "square.dashed", palette: .slate) {
                    profileField("Стойки", \.post)
                    profileField("Пояса ферм", \.chord)
                    profileField("Решётка ферм", \.web)
                    profileField("Прогоны", \.purlin)
                }
                if quoted == canopy {
                    // Цена и задача — только для тех размеров, для которых посчитаны; поменяли размеры — «Посчитать цену».
                    if let quote = runner.quote {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(String(format: "Рам: %lld · площадь %@".tr, quote.summary.frames ?? 0, Units.area(quote.summary.area ?? 0)))
                                .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                            MWDivider()
                            CADPriceRow(credits: quote.credits)
                        }
                        .padding(16)
                        .softCard()
                    }
                    if let cutting = runner.job?.cutting { cuttingCard(cutting) }
                    CADJobControls(runner: runner)
                } else {
                    PrimaryButton(title: "Посчитать цену", icon: "function") {
                        focused = nil
                        let snapshot = canopy
                        quoted = snapshot
                        let object = ObjectSync.currentObject.flatMap(UUID.init(uuidString:))
                        Task {
                            await runner.prepare(payload: snapshot.json(name: title), formats: ["ifc", "step", "csv"], title: title, scope: .canopy, object: object)
                        }
                    }
                    .maketDisabled(runner.working ? "Дождитесь готового файла — он собирается" : nil, dims: false)
                    .disabled(runner.loading)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear { runner.close() }
    }

    /// Итоги раскроя по профилям: метры, хлысты, отход, масса.
    private func cuttingCard(_ cutting: CADExport.Cutting) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Раскрой").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(String(format: "%@ кг".tr, CalculationEngine.format(cutting.kg))).font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
            }
            ForEach(cutting.totals) { total in
                let waste = min(100, max(0, total.wastePct)) / 100
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: total.profile).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text(verbatim: String(format: "хлыстов: %lld".tr, total.bars) + " · " + Units.run(total.meters)).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    // Хлыст целиком: жёлтое — в дело, полосатое — обрезки.
                    GeometryReader { box in
                        HStack(spacing: 2) {
                            Rectangle().fill(Theme.fill).frame(width: max(0, (box.size.width - 2) * (1 - waste)))
                            CuttingWaste()
                        }
                    }
                    .frame(height: 22).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text(verbatim: String(format: "в отходы %@ %%".tr, CalculationEngine.format((total.wastePct * 10).rounded() / 10))).font(.footnote).foregroundStyle(Theme.muted)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .softCard()
    }

    private func profileField(_ title: String, _ keyPath: WritableKeyPath<CADCanopy, String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
            TextField("40x40x2", text: Binding(get: { canopy[keyPath: keyPath] }, set: { canopy[keyPath: keyPath] = $0 }))
                .font(.body.monospacedDigit()).foregroundStyle(Theme.ink).padding(12).fieldSurface(14)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    /// Поле в единицах человека (м или ft); в модели — метры.
    private func binding(_ field: Field) -> Binding<String> {
        Binding(
            get: {
                if let text = texts[field.id] { return text }
                let meters = canopy[keyPath: field.keyPath]
                return CalculationEngine.format(((imperial ? meters / Self.foot : meters) * 100).rounded() / 100)
            },
            set: { text in
                texts[field.id] = text
                if let value = CalculationEngine.parse(text) {
                    canopy[keyPath: field.keyPath] = imperial ? value * Self.foot : value
                }
            })
    }
}

/// Обрезки хлыста — косой штрих.
private struct CuttingWaste: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.track))
            for x in stride(from: -size.height, to: size.width, by: 7) {
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height)); path.addLine(to: CGPoint(x: x + size.height, y: 0))
                context.stroke(path, with: .color(Theme.faint.opacity(0.6)), lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

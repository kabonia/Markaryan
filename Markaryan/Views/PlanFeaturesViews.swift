import SwiftUI

// MARK: - Детали помещения: список «перечисли», карточка, экран и знаки на плане
// Выступы, короба, балки, арки, ступени, плинтусы, рейки, профили, розетки, точки света… (`PlanFeature`).
// Нашёл лидар (геометрия скана), ИИ по кадрам скана («по фото») или добавил человек («вручную»).

/// Тексты деталей: группы, источник, размеры, список для голосового помощника.
enum PlanFeatureText {
    static func groupTitle(_ group: PlanFeature.Group) -> String {
        switch group {
        case .walls: return "Стены".tr
        case .ceiling: return "Потолок".tr
        case .openings: return "Проёмы".tr
        case .floor: return "Пол".tr
        case .trim: return "Отделка".tr
        case .engineering: return "Инженерия".tr
        case .other: return "Другое".tr
        }
    }

    static func palette(_ group: PlanFeature.Group) -> IconPalette {
        switch group {
        case .walls: return .slate
        case .ceiling: return .blue
        case .openings: return .teal
        case .floor: return .amber
        case .trim: return .pink
        case .engineering: return .orange
        case .other: return .violet
        }
    }

    static func source(_ source: PlanFeature.Source) -> String {
        switch source {
        case .lidar: return "скан".tr
        case .photo: return "по фото".tr
        case .manual: return "вручную".tr
        }
    }

    /// «40 см» (американские единицы — дюймами).
    static func cm(_ meters: Double) -> String {
        Units.imperial ? Units.length(meters) : String(format: "%lld см".tr, Int((meters * 100).rounded()))
    }

    /// До метра — сантиметрами, дальше — метрами.
    static func size(_ meters: Double) -> String { meters < 1 ? cm(meters) : Units.length(meters) }

    /// «40 × 30 см».
    static func pair(_ a: Double, _ b: Double) -> String {
        if Units.imperial { return Units.length(a) + " × " + Units.length(b) }
        return String(format: "%lld × %lld см".tr, Int((a * 100).rounded()), Int((b * 100).rounded()))
    }

    /// Размеры детали одной строкой: «40 × 30 см · высота 2,70 м», «3,20 м · 25 × 20 см», «⌀ 11 см».
    static func sizes(_ f: PlanFeature) -> String {
        let spec = PlanFeatureShape.spec(f.kind)
        var parts: [String] = []
        if f.kind == .arch {
            // Высота арки — подъём дуги над пятой; без пяты (из команды) — высота всего проёма.
            if let w = f.width { parts.append(cm(w)) }
            if let h = f.height {
                parts.append((f.bottom ?? 0) >= 0.3 ? String(format: "подъём %@".tr, size(h)) : String(format: "высота %@".tr, size(h)))
            }
            return parts.joined(separator: " · ")
        }
        if f.kind == .slopedCeiling {
            // Скат: ширина вдоль нижнего края, уклон и высота нижнего края от пола (как в Core `sizeText`).
            if let w = f.width { parts.append(size(w)) }
            if let angle = f.slopeAngle { parts.append(String(format: "уклон %@°".tr, "\(Int(angle.rounded()))")) }
            if let b = f.bottom, b.isFinite, b > 0 { parts.append(String(format: "низ %@".tr, size(b))) }
            return parts.joined(separator: " · ")
        }
        let sunken = f.kind == .step && (f.bottom ?? 0) < -0.005
        let levels = f.kind == .threshold && (f.note ?? "").hasPrefix("за проёмом пол")
        if sunken || levels, let h = f.height {
            // Утопленная зона пола и перепад уровней в проёме (по лидару): не «высота» — так читается как подъём.
            if let w = f.width, let d = f.depth { parts.append(pair(w, d)) } else if let w = f.width ?? f.length { parts.append(cm(w)) }
            parts.append(sunken ? String(format: "ниже пола на %@".tr, size(h)) : String(format: "перепад %@".tr, size(h)))
            return parts.joined(separator: " · ")
        }
        if spec.mark == .round {
            if let w = f.width { parts.append("⌀ " + cm(w)) }
            if let h = f.height ?? f.length { parts.append(String(format: "высота %@".tr, size(h))) }
        } else if spec.vertical {
            if let w = f.width { parts.append(cm(w)) }
            if let l = f.length ?? f.height { parts.append(String(format: "длина %@".tr, size(l))) }
        } else if spec.linear {
            if let l = f.length { parts.append(Units.length(l)) }
            let cross = [f.depth, f.height].compactMap { $0 }
            if cross.count == 2 { parts.append(pair(cross[0], cross[1])) } else if let one = cross.first { parts.append(cm(one)) }
        } else {
            if let w = f.width, let d = f.depth { parts.append(pair(w, d)) }
            else if let w = f.width ?? f.length { parts.append(cm(w)) }
            else if let d = f.depth { parts.append(String(format: "выступ %@".tr, cm(d))) }
            if let h = f.height { parts.append(String(format: "высота %@".tr, size(h))) }
        }
        if spec.mount == .wall, !spec.vertical, spec.mark != .round, let b = f.bottom, b > 0.02 {
            parts.append(String(format: "от пола %@".tr, size(b)))
        }
        return parts.joined(separator: " · ")
    }

    /// Подпись строки: «стена 2 · 40 × 30 см · × 6 · 0,2 м³» (объём — если известна высота потолка `ceiling`).
    static func subtitle(_ f: PlanFeature, ceiling: Double? = nil, names: WallNames? = nil) -> String {
        var parts: [String] = []
        if let wall = f.wall { parts.append(names?.name(wall) ?? String(format: "стена %lld".tr, wall)) }
        let sizes = sizes(f)
        if !sizes.isEmpty { parts.append(sizes) }
        if f.count > 1 { parts.append("× \(f.count)") }
        if let ceiling, let volume = f.volume(ceiling: ceiling), volume >= 0.005 { parts.append(cubic(volume)) }
        return parts.joined(separator: " · ")
    }

    /// Объём, м³: до 1 м³ — две цифры после запятой, дальше — одна. В американских единицах — кубические футы, как
    /// «sq ft» у площади (`Units.volume` даёт ярды с одной цифрой: короб трубы 0,03 м³ вышел бы «0.0 yd³»).
    static func cubic(_ volume: Double) -> String {
        let feet = volume * 35.3147
        let text = Units.imperial ? String(format: feet < 100 ? "%.1f" : "%.0f", feet) : String(format: volume < 1 ? "%.2f" : "%.1f", volume)
        return (FeatureText.decimalComma ? text.replacingOccurrences(of: ".", with: ",") : text) + " " + (Units.imperial ? "cu ft" : "м³".tr)
    }

    /// Все детали списком — для голосового помощника (`helperScreen(details:)`) и чтобы отправить текстом.
    static func listing(_ features: [PlanFeature], limit: Int = 3000) -> String {
        guard !features.isEmpty else { return "Деталей помещения пока нет.".tr }
        var lines = [String(format: "Детали помещения: %lld".tr, features.count)]
        for group in PlanFeature.Group.allCases {
            let items = features.filter { $0.group == group }
            guard !items.isEmpty else { continue }
            lines.append(groupTitle(group) + ":")
            for f in items {
                var line = "— " + f.displayTitle
                let sub = subtitle(f)
                if !sub.isEmpty { line += " (" + sub + ")" }
                line += ", " + source(f.source)
                if f.needsCheck && !f.confirmed { line += ", " + "проверить".tr }
                lines.append(line)
            }
        }
        let text = lines.joined(separator: "\n")
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}

// MARK: - Знаки на плане

/// Детали на 2D‑плане в настоящем размере и на своём месте: короба и выступы — контуром с крестом, балки, короба
/// потолка, ниши и карнизы — пунктиром (выше или за плоскостью разреза), ступени и подиумы — штриховкой, трубы и
/// стояки — кружком, точки света — кружком с крестом, плинтус, рейки, розетки — тонкой заливкой.
enum PlanFeatureMarks {
    /// `walls` — стены плана (`PlanWalls.numbered`): деталь у стены без поворота (из голосовой команды) — вдоль своей стены.
    static func draw(_ context: GraphicsContext, features: [PlanFeature], walls: [WallSide] = [], scale: Double, color: Color,
                     compact: Bool = false, highlight: UUID? = nil, screen: (PlanPoint) -> CGPoint) {
        for item in features {
            let feature = PlanFeatureShape.oriented(item, walls: walls)
            guard let rect = PlanFeatureShape.rect(feature) else { continue }
            let spec = PlanFeatureShape.spec(feature.kind)
            let tint = feature.id == highlight ? Theme.accent : color
            var outline = Path()
            outline.addLines(rect.corners.map(screen))
            outline.closeSubpath()
            let line: CGFloat = compact ? 0.8 : 1.2
            if feature.kind == .arch {
                // Арка: пунктир проёма и дуга в комнату — верх проёма скруглён.
                context.stroke(outline, with: .color(tint.opacity(0.5)), style: StrokeStyle(lineWidth: line * 0.7, dash: [3, 3]))
                let half = rect.axisX * (rect.width / 2)
                let a = rect.center - half, b = rect.center + half
                var arc = Path()
                arc.move(to: screen(a))
                arc.addQuadCurve(to: screen(b), control: screen(rect.center + rect.axisY * min(0.6, rect.width * 0.55)))
                context.stroke(arc, with: .color(tint), style: StrokeStyle(lineWidth: line, dash: [4, 3]))
                continue
            }
            if feature.kind == .box, feature.shape?.isBevel == true {
                // Скошенный короб в углу: треугольник — катеты по стенам, гипотенуза в комнату.
                var triangle = Path()
                triangle.addLines(PlanFeatureShape.bevelTriangle(rect, shape: feature.shape).map(screen))
                triangle.closeSubpath()
                context.fill(triangle, with: .color(tint.opacity(0.16)))
                context.stroke(triangle, with: .color(tint), lineWidth: line)
                continue
            }
            if feature.kind == .slopedCeiling {
                // Скат: пунктир и стрелка вниз по скату (к нижнему краю — −y детали).
                context.stroke(outline, with: .color(tint), style: StrokeStyle(lineWidth: line, dash: [4, 3]))
                let tip = rect.center - rect.axisY * (rect.depth * 0.3), tail = rect.center + rect.axisY * (rect.depth * 0.3)
                let side = rect.axisX * min(0.15, rect.width * 0.1), back = rect.axisY * min(0.15, rect.depth * 0.12)
                var arrow = Path()
                arrow.move(to: screen(tail)); arrow.addLine(to: screen(tip))
                arrow.move(to: screen(tip + back + side)); arrow.addLine(to: screen(tip)); arrow.addLine(to: screen(tip + back - side))
                context.stroke(arrow, with: .color(tint), lineWidth: line)
                continue
            }
            switch spec.mark {
            case .box:
                context.fill(outline, with: .color(tint.opacity(0.16)))
                context.stroke(outline, with: .color(tint), lineWidth: line)
                let c = rect.corners.map(screen)
                var cross = Path()
                cross.move(to: c[0]); cross.addLine(to: c[2])
                cross.move(to: c[1]); cross.addLine(to: c[3])
                context.stroke(cross, with: .color(tint.opacity(0.7)), lineWidth: line * 0.6)
            case .outline:
                context.fill(outline, with: .color(tint.opacity(0.08)))
                context.stroke(outline, with: .color(tint), lineWidth: line)
            case .dashed:
                context.stroke(outline, with: .color(tint), style: StrokeStyle(lineWidth: line, dash: [4, 3]))
            case .hatch:
                context.fill(outline, with: .color(tint.opacity(0.08)))
                var hatch = context
                hatch.clip(to: outline)
                let box = outline.boundingRect
                var lines = Path()
                var x = box.minX - box.height
                while x < box.maxX {
                    lines.move(to: CGPoint(x: x, y: box.maxY)); lines.addLine(to: CGPoint(x: x + box.height, y: box.minY))
                    x += compact ? 3 : 4.5
                }
                hatch.stroke(lines, with: .color(tint.opacity(0.55)), lineWidth: 0.6)
                context.stroke(outline, with: .color(tint), lineWidth: line)
            case .round:
                let radius = max(1.8, rect.width / 2 * scale)
                for point in PlanFeatureShape.points(feature) {
                    let c = screen(point)
                    let circle = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
                    context.fill(circle, with: .color(tint.opacity(0.85)))
                    context.stroke(circle, with: .color(.white.opacity(0.8)), lineWidth: 0.6)
                }
            case .light:
                let radius = max(2.5, rect.width / 2 * scale)
                for point in PlanFeatureShape.points(feature) {
                    let c = screen(point)
                    let circle = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
                    context.fill(circle, with: .color(Color(red: 1, green: 0.86, blue: 0.45).opacity(0.85)))
                    context.stroke(circle, with: .color(tint), lineWidth: 0.7)
                    var cross = Path()
                    cross.move(to: CGPoint(x: c.x - radius * 1.5, y: c.y)); cross.addLine(to: CGPoint(x: c.x + radius * 1.5, y: c.y))
                    cross.move(to: CGPoint(x: c.x, y: c.y - radius * 1.5)); cross.addLine(to: CGPoint(x: c.x, y: c.y + radius * 1.5))
                    context.stroke(cross, with: .color(tint), lineWidth: 0.6)
                }
            case .line:
                let a = screen(rect.center - rect.axisX * (rect.width / 2)), b = screen(rect.center + rect.axisX * (rect.width / 2))
                var path = Path(); path.move(to: a); path.addLine(to: b)
                context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: line, dash: [6, 2, 1, 2]))
            case .solid:
                let thickness = max(1.2, CGFloat(rect.depth * scale))
                for point in PlanFeatureShape.points(feature) {
                    let half = rect.axisX * (rect.width / 2)
                    var path = Path(); path.move(to: screen(point - half)); path.addLine(to: screen(point + half))
                    context.stroke(path, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: thickness, lineCap: .butt))
                }
            case .none:
                break
            }
        }
    }
}

// MARK: - Список «Детали помещения»

/// Все детали помещения по группам (Стены, Потолок, Проёмы, Пол, Отделка, Инженерия, Другое): значок, название,
/// стена, размеры, сколько штук, откуда («лидар», «по фото», «вручную») и «проверить». Касание — правка размеров
/// в сантиметрах, «Верно», удалить; внизу — «Добавить деталь».
struct PlanFeaturesList: View {
    let plan: FloorPlan
    @Binding var features: [PlanFeature]
    /// Детали ещё ищутся (проверка скана).
    var loading = false
    /// Пояснение под списком («мелкие детали не разобраны — можно добавить вручную»).
    var note: String? = nil
    /// Выбранная деталь общая с планом над списком; nil — список сам по себе.
    var picked: Binding<UUID?>? = nil
    @State private var own: UUID?

    private var selection: Binding<UUID?> { picked ?? $own }
    private var selected: UUID? {
        get { selection.wrappedValue }
        nonmutating set { selection.wrappedValue = newValue }
    }
    private var walls: [WallSide] { PlanWalls.numbered(plan) }
    /// Стены — буквами, как на чертеже этого же экрана.
    private var names: WallNames { WallNames(plan) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if features.isEmpty && !loading {
                Text("Выступы, короба, балки, арки, ступени, плинтусы, рейки, розетки — добавьте, если они есть, и они появятся на плане и в 3D.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            }
            ForEach(PlanFeature.Group.allCases, id: \.self) { group in
                let items = features.filter { $0.group == group }
                if !items.isEmpty {
                    groupHeader(group, count: items.reduce(0) { $0 + $1.count })
                    ForEach(items) { feature in
                        Divider().overlay(Theme.hairline).padding(.leading, 70)
                        row(feature)
                    }
                }
            }
            if loading {
                Divider().overlay(Theme.hairline)
                HStack(spacing: 14) {
                    SkeletonBlock(height: 40, width: 40, radius: 13)
                    VStack(alignment: .leading, spacing: 6) { SkeletonBlock(height: 14, width: 170); SkeletonBlock(height: 10, width: 120) }
                }
                .padding(16)
            }
            if let note {
                Label(note.tr, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.medium)).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.accentTint)
            }
            Divider().overlay(Theme.hairline)
            if PlanFeatures.unchecked(features) > 1 {
                Button {
                    features = PlanFeatures.confirmRest(features)
                    Haptics.success()
                } label: { SecondaryActionLabel(title: "Остальное верно", icon: "checkmark") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .padding(.horizontal, 14).padding(.top, 14)
            }
            addMenu.padding(14)
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: features)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: selected)
    }

    private func groupHeader(_ group: PlanFeature.Group, count: Int) -> some View {
        HStack {
            Text(PlanFeatureText.groupTitle(group)).font(.footnote.weight(.heavy)).foregroundStyle(Theme.muted)
            Spacer()
            Text("\(count)").font(.footnote.weight(.bold).monospacedDigit()).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ feature: PlanFeature) -> some View {
        let isSelected = selected == feature.id
        let check = feature.needsCheck && !feature.confirmed
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    Haptics.selection()
                    selected = isSelected ? nil : feature.id
                } label: {
                    HStack(spacing: 12) {
                        GradientIconTile(feature.symbol, palette: check ? .amber : PlanFeatureText.palette(feature.group), size: 42, selected: isSelected)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(feature.displayTitle).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            let sub = PlanFeatureText.subtitle(feature, ceiling: plan.ceilingHeight, names: names)
                            if !sub.isEmpty {
                                Text(sub).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: 6) {
                                StatusTag(PlanFeatureText.source(feature.source), kind: sourceKind(feature.source))
                                if check { StatusTag("проверить", kind: .warning, icon: "questionmark") }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Изменить размеры"))
                if check {
                    Button { confirm(feature.id) } label: {
                        Text("Верно").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accentDeep)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(Theme.accentTint, in: MaketPlate())
                    }
                    .buttonStyle(.pressScale)
                } else {
                    Image(systemName: "checkmark").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accentDeep)
                        .frame(width: 32, height: 32).background(Theme.accentTint, in: MaketPlate())
                        .accessibilityLabel(Text("Проверено"))
                }
            }
            if isSelected { editor(feature).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(isSelected ? Theme.accentTint.opacity(0.45) : Color.clear)
    }

    private func sourceKind(_ source: PlanFeature.Source) -> StatusTag.Kind {
        switch source {
        case .lidar: return .success
        case .photo: return .info
        case .manual: return .neutral
        }
    }

    // MARK: Правка

    private struct Field {
        let title: String
        let key: WritableKeyPath<PlanFeature, Double?>
        let fallback: Double
        let range: ClosedRange<Int>
    }

    private func fields(_ f: PlanFeature) -> [Field] {
        let spec = PlanFeatureShape.spec(f.kind)
        let size = PlanFeatureShape.extent(f)
        let ceiling = plan.ceilingHeight
        let span = PlanFeatureShape.span(f, ceiling: ceiling)
        var list: [Field] = []
        if f.kind == .slopedCeiling {
            // Скат: вдоль нижнего края, заложение (по плану), подъём и высота нижнего края над полом.
            list.append(Field(title: "Вдоль нижнего края", key: \.width, fallback: size.along, range: 20...2000))
            list.append(Field(title: "Заложение", key: \.depth, fallback: size.across, range: 10...1000))
            list.append(Field(title: "Подъём", key: \.height, fallback: spec.height ?? 1.2, range: 5...800))
            list.append(Field(title: "Нижний край от пола", key: \.bottom, fallback: span.bottom, range: 0...800))
            return list
        }
        if spec.mark == .round {
            list.append(Field(title: "Диаметр", key: \.width, fallback: size.along, range: 1...80))
        } else if spec.vertical {
            list.append(Field(title: "Ширина", key: \.width, fallback: size.along, range: 1...60))
            list.append(Field(title: "Длина", key: \.length, fallback: span.top - span.bottom, range: 5...800))
        } else if spec.linear {
            list.append(Field(title: "Длина", key: \.length, fallback: size.along, range: 5...3000))
            list.append(Field(title: spec.mount == .ceiling ? "Ширина" : "Толщина", key: \.depth, fallback: size.across, range: 1...200))
            list.append(Field(title: spec.mount == .ceiling ? "Опускается на" : "Высота", key: \.height, fallback: spec.height ?? 0.1, range: 1...150))
        } else {
            list.append(Field(title: spec.mount == .wall ? "Вдоль стены" : "Длина", key: \.width, fallback: size.along, range: 2...2000))
            list.append(Field(title: spec.recessed ? "Глубина" : (spec.mount == .wall ? "Выступ от стены" : "Ширина"), key: \.depth,
                              fallback: size.across, range: 1...1000))
            list.append(Field(title: spec.mount == .ceiling ? "Опускается на" : "Высота", key: \.height,
                              fallback: span.top - span.bottom, range: 1...800))
        }
        if spec.mount == .wall, !spec.vertical, spec.mark != .round, spec.bottom != 0 {
            list.append(Field(title: "От пола", key: \.bottom, fallback: span.bottom, range: 0...800))
        }
        return list
    }

    private func editor(_ f: PlanFeature) -> some View {
        let spec = PlanFeatureShape.spec(f.kind)
        return VStack(spacing: 10) {
            if RiserPurpose.of(f) != nil || f.kind == .pipe { purposePicker(f) }
            if !walls.isEmpty && (spec.mount == .wall || spec.linear || f.kind == .slopedCeiling) { wallPicker(f) }
            if let wall = wall(of: f), let spot = PlanFeatureShape.spot(f, on: wall) { cornerRow(f, wall, spot) }
            ForEach(fields(f), id: \.title) { field in
                FeatureSizeRow(title: field.title, meters: f[keyPath: field.key] ?? field.fallback, range: field.range) { value in
                    update(f.id) { $0[keyPath: field.key] = value }
                }
            }
            if spec.countable {
                HStack {
                    Text("Штук").font(.subheadline).foregroundStyle(Theme.ink)
                    Spacer()
                    Text("\(f.count)").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                        .contentTransition(.numericText(value: Double(f.count)))
                    Stepper("", value: Binding(get: { f.count }, set: { value in update(f.id) { $0.count = value } }), in: 1...200).labelsHidden()
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .fieldSurface(14)
            }
            Button(role: .destructive) { delete(f.id) } label: {
                Label("Удалить", systemImage: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.pressScale)
        }
        .padding(.leading, 54)
    }

    private func wall(of f: PlanFeature) -> WallSide? { f.wall.flatMap { number in walls.first { $0.number == number } } }

    /// «От угла, см» — первое, что меряет мастер; угол отмечен на плане.
    private func cornerRow(_ f: PlanFeature, _ wall: WallSide, _ spot: PlanFeatureShape.Spot) -> some View {
        let low = Int((spot.range.lowerBound * 100).rounded(.up)), high = max(low, Int((spot.range.upperBound * 100).rounded(.down)))
        return FeatureSizeRow(title: spot.title, meters: spot.fromCorner, range: low...high) { value in
            guard let index = features.firstIndex(where: { $0.id == f.id }) else { return }
            var moved = PlanFeatureShape.place(features[index], on: wall, fromCorner: value)
            moved.needsCheck = false
            features[index] = moved
        }
    }

    /// «Что в стояке?»: от ответа зависит, какие трубы пойдут от него и где нельзя ставить розетки.
    private func purposePicker(_ f: PlanFeature) -> some View {
        Menu {
            ForEach(RiserPurpose.allCases) { purpose in
                Button(purpose.title.tr) { update(f.id) { $0.title = purpose.featureTitle } }
            }
        } label: {
            HStack {
                Text(f.kind == .riser ? "Что в стояке?" : "Что в трубе?").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text((RiserPurpose.of(f)?.title ?? "Не указано").tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .fieldSurface(14)
        }
    }

    private func wallPicker(_ f: PlanFeature) -> some View {
        Menu {
            ForEach(walls, id: \.number) { wall in
                Button(names.title(wall)) {
                    toWall(f, wall)
                }
            }
            Button("Не у стены") { update(f.id) { $0.wall = nil } }
        } label: {
            HStack {
                Text(f.wall.map(names.name) ?? "Не у стены".tr)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .fieldSurface(14)
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(PlanFeature.Group.allCases, id: \.self) { group in
                let kinds = PlanFeature.Kind.allCases.filter { PlanFeature(kind: $0).group == group }
                if !kinds.isEmpty {
                    Section(PlanFeatureText.groupTitle(group)) {
                        ForEach(kinds, id: \.self) { kind in
                            let sample = PlanFeature(kind: kind)
                            Button { add(kind) } label: { Label(sample.displayTitle, systemImage: sample.symbol) }
                        }
                    }
                }
            }
        } label: {
            Label("Добавить деталь", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityHint(Text("Выберите, что есть в комнате: короб, балку, ступень, плинтус…"))
    }

    // MARK: Действия

    /// Размер или число штук поменяли — «От угла» то же: деталь растёт от угла, а не от середины. Руками проверено.
    private func update(_ id: UUID, _ change: (inout PlanFeature) -> Void) {
        guard let index = features.firstIndex(where: { $0.id == id }) else { return }
        var feature = features[index]
        let spec = PlanFeatureShape.spec(feature.kind)
        // Скат — нижним краем на своей стене («колено»): иначе правка заложения уводила его край от стены.
        let onWall = spec.mount == .wall || (spec.linear && !spec.vertical) || feature.kind == .slopedCeiling
        if let wall = wall(of: feature), feature.center != nil, onWall {
            feature = PlanFeatureShape.resize(feature, on: wall, change)
        } else {
            change(&feature)
        }
        feature.needsCheck = false
        features[index] = feature
    }

    /// На другую стену — то же расстояние от угла, а не середина.
    private func toWall(_ f: PlanFeature, _ next: WallSide) {
        guard f.wall != next.number, let index = features.firstIndex(where: { $0.id == f.id }) else { return }
        let spot = wall(of: f).flatMap { PlanFeatureShape.spot(f, on: $0) }
        var moved = spot.map { PlanFeatureShape.place(features[index], on: next, fromCorner: $0.fromCorner) }
            ?? PlanFeatureShape.place(features[index], on: next, along: next.length / 2)
        moved.needsCheck = false
        features[index] = moved
    }

    private func confirm(_ id: UUID) {
        guard let index = features.firstIndex(where: { $0.id == id }) else { return }
        features[index].needsCheck = false
        features[index].confirmed = true
        Haptics.success()
    }

    private func delete(_ id: UUID) {
        features.removeAll { $0.id == id }
        if selected == id { selected = nil }
        Haptics.tap()
    }

    private func add(_ kind: PlanFeature.Kind) {
        let feature = PlanFeatureShape.make(kind, plan: plan, wall: walls.first)
        features.append(feature)
        selected = feature.id
        Haptics.success()
    }
}

/// Размер в сантиметрах: поле для ввода и «− / +» (до метра — по 1 см, дальше — по 5 см).
private struct FeatureSizeRow: View {
    let title: String
    let meters: Double
    let range: ClosedRange<Int>
    let set: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private var cm: Int { min(range.upperBound, max(range.lowerBound, Int((meters * 100).rounded()))) }

    var body: some View {
        HStack(spacing: 8) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            TextField("", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .frame(width: 58)
                .focused($focused)
                .onSubmit(commit)
                .accessibilityLabel(Text(title.tr))
            Text("см").font(.subheadline).foregroundStyle(Theme.muted)
            Stepper("", value: Binding(get: { cm }, set: { set(Double($0) / 100) }), in: range, step: cm >= 100 ? 5 : 1).labelsHidden()
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .fieldSurface(14, focused: focused)
        .onAppear { text = "\(cm)" }
        .onChange(of: cm) { _, value in if !focused { text = "\(value)" } }
        .onChange(of: focused) { _, now in if !now { commit() } }
    }

    private func commit() {
        let digits = text.filter(\.isNumber)
        guard let value = Int(digits) else { text = "\(cm)"; return }
        let clamped = min(range.upperBound, max(range.lowerBound, value))
        text = "\(clamped)"
        if clamped != cm { set(Double(clamped) / 100) }
    }
}

// MARK: - Карточка и экран

extension RoomSurvey {
    /// Строки сводки; стены — теми же буквами, что на чертеже комнаты.
    func lines(in plan: FloorPlan) -> [Line] {
        let names = WallNames(plan)
        return lines().map { line in
            guard line.id.hasPrefix("wall"), let number = Int(line.id.dropFirst(4)) else { return line }
            var named = line
            named.title = names.name(number)
            return named
        }
    }
}

/// Карточка на странице комнаты: что нашли («2 короба, балка, арка, ступень 12 см…») и «Все детали (N)».
struct PlanFeaturesCard: View {
    let features: [PlanFeature]
    /// Геометрия помещения по лидару — строкой под деталями (неровности, завал, углы).
    var survey: RoomSurvey? = nil
    /// План комнаты — чтобы стены в строке назвать буквами.
    var plan: FloorPlan? = nil

    /// «Пол: перепад 12 мм · Стена 2: завал 9 мм» — что заметно неровно (до двух пунктов), или «всё ровно».
    private var surveyText: String? {
        guard let survey else { return nil }
        let lines = (plan.map { survey.lines(in: $0) } ?? survey.lines()).filter { $0.id != "height" }
        guard !lines.isEmpty else { return nil }
        let rough = lines.filter { $0.grade != .good }.sorted { $0.grade > $1.grade }
        if rough.isEmpty { return "Скан: пол, стены и углы ровные".tr }
        return rough.prefix(2).map { $0.title + ": " + $0.value }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile("square.3.layers.3d", palette: .teal, size: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text("Детали помещения").font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                Text(features.isEmpty ? "Короба, балки, арки, ступени, плинтусы — добавьте, если они есть".tr : PlanFeatures.summary(features))
                    .font(.subheadline).foregroundStyle(features.isEmpty ? Theme.muted : Theme.inkSecondary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .lineLimit(4)
                if let surveyText {
                    Label(surveyText, systemImage: "ruler").font(.footnote).foregroundStyle(Theme.muted)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(features.isEmpty ? "Добавить детали".tr : String(format: "Все детали (%lld)".tr, features.count))
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                    let check = features.filter { $0.needsCheck && !$0.confirmed }.count
                    if check > 0 { StatusTag(String(format: "Проверить: %lld".tr, check), kind: .warning, icon: "questionmark") }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
        }
        .padding(14)
        .softCard()
        .accessibilityElement(children: .combine)
    }
}

/// «Детали помещения» комнаты: план со знаками деталей и полный список с правкой. Правки сохраняются в план.
struct PlanFeaturesScreen: View {
    @EnvironmentObject private var store: AppStore
    let planID: FloorPlan.ID
    @State private var selected: UUID?

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == planID } }

    var body: some View {
        Group {
            if let plan {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PlanFeaturesPlanView(plan: plan, features: binding, selected: $selected)
                            .aspectRatio(max(0.7, min(1.6, plan.width / max(0.5, plan.depth))), contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .padding(8)
                            .softCard(radius: 24)
                        if !plan.features.isEmpty {
                            Text("Нажмите деталь на плане и ведите пальцем вдоль стены.").captionStyle()
                        }
                        PlanFeaturesList(plan: plan, features: binding, picked: $selected)
                            .softCard(radius: 26)
                        if let survey = plan.survey {
                            RoomSurveySection(plan: plan, survey: survey)
                                .padding(16)
                                .softCard(radius: 26)
                        }
                        InfoNote(text: "Детали видны на плане, в 3D, в прогулке и в студии. Размеры по фото — ориентир: сверьте рулеткой то, что отмечено «проверить».")
                        if !plan.features.isEmpty {
                            ShareLink(item: PlanFeatureText.listing(plan.features, limit: 20_000)) {
                                SecondaryActionLabel(title: "Отправить список", icon: "square.and.arrow.up")
                            }
                            .buttonStyle(PremiumPressStyle())
                        }
                    }
                    .padding(20)
                    .readableWidth(680)
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                MaketEmptyState(symbol: "trash", title: "План удалён", page: true)
            }
        }
        .screenBackground(mesh: false)
        .navigationTitle("Детали помещения")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Детали помещения", details: plan.map { PlanFeatureText.listing($0.features) } ?? "")
    }

    private var binding: Binding<[PlanFeature]> {
        Binding(get: { plan?.features ?? [] }, set: { features in
            guard var edited = plan else { return }
            // Подтверждение без правки размеров не делает рендеры устаревшими.
            if Self.shape(edited.features) != Self.shape(features) { edited.editedAt = Date() }
            edited.features = features
            store.savePlan(edited)
        })
    }

    /// Только геометрия деталей: без отметок «проверено», источника и уверенности.
    static func shape(_ list: [PlanFeature]) -> [PlanFeature] {
        list.map { feature in
            var plain = feature
            plain.needsCheck = false
            plain.confirmed = false
            plain.confidence = 1
            plain.source = .manual
            plain.note = nil
            return plain
        }
    }
}

/// План со знаками деталей: касание выбирает деталь, палец ведёт её вдоль стены; угол, от которого мерить, отмечен.
struct PlanFeaturesPlanView: View {
    let plan: FloorPlan
    @Binding var features: [PlanFeature]
    @Binding var selected: UUID?
    /// Деталь под пальцем: в план она ложится, когда палец отпустили.
    @State private var draft: PlanFeature?

    private var walls: [WallSide] { PlanWalls.numbered(plan) }

    /// План с деталью там, где палец.
    private var shown: FloorPlan {
        guard let draft, let index = plan.features.firstIndex(where: { $0.id == draft.id }) else { return plan }
        var moved = plan
        moved.features[index] = draft
        return moved
    }

    var body: some View {
        let shown = shown
        FloorPlanCanvas(plan: shown, wallLetters: true)
            .overlay {
                GeometryReader { box in
                    let viewport = PlanViewport(plan: plan, width: Double(box.size.width), height: Double(box.size.height), margin: FloorPlanCanvas.margin(compact: false))
                    Canvas { context, _ in highlight(shown.features, viewport, context) }
                        // Ловим только у деталей: мимо них экран листается как обычно.
                        .contentShape(touch(shown.features, viewport))
                        .onTapGesture { point in tap(point, viewport) }
                        .gesture(drag(viewport))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("План комнаты с деталями"))
            .accessibilityHint(Text("Место каждой детали — в списке ниже"))
    }

    private func screen(_ point: PlanPoint, _ viewport: PlanViewport) -> CGPoint {
        let s = viewport.screen(point)
        return CGPoint(x: s.x, y: s.y)
    }

    private func touch(_ features: [PlanFeature], _ viewport: PlanViewport) -> Path {
        var path = Path()
        for feature in features {
            guard let center = feature.center else { continue }
            let c = screen(center, viewport)
            path.addEllipse(in: CGRect(x: c.x - 26, y: c.y - 26, width: 52, height: 52))
        }
        return path
    }

    private func nearest(_ point: CGPoint, _ viewport: PlanViewport) -> PlanFeature? {
        func gap(_ f: PlanFeature) -> CGFloat {
            guard let center = f.center else { return .infinity }
            let c = screen(center, viewport)
            // Рядом две детали — выбранная важнее.
            return hypot(c.x - point.x, c.y - point.y) - (f.id == selected ? 12 : 0)
        }
        return features.min { gap($0) < gap($1) }.flatMap { gap($0) < 30 ? $0 : nil }
    }

    private func tap(_ point: CGPoint, _ viewport: PlanViewport) {
        guard let hit = nearest(point, viewport) else { return }
        Haptics.selection()
        withAnimation(.snappy) { selected = selected == hit.id ? nil : hit.id }
    }

    private func drag(_ viewport: PlanViewport) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard let feature = draft ?? nearest(value.startLocation, viewport) else { return }
                if draft == nil { selected = feature.id }
                draft = PlanFeatureShape.drag(feature, to: viewport.plan(x: Double(value.location.x), y: Double(value.location.y)), walls: walls)
            }
            .onEnded { _ in
                guard var moved = draft else { return }
                draft = nil
                guard let index = features.firstIndex(where: { $0.id == moved.id }), features[index].center != moved.center || features[index].wall != moved.wall else { return }
                moved.needsCheck = false
                features[index] = moved
                Haptics.success()
            }
    }

    /// Выбранная деталь — обводкой, от угла до неё — линия с точкой в углу.
    private func highlight(_ features: [PlanFeature], _ viewport: PlanViewport, _ context: GraphicsContext) {
        guard let feature = features.first(where: { $0.id == selected }), let center = feature.center else { return }
        let c = screen(center, viewport)
        let ring = Path(ellipseIn: CGRect(x: c.x - 16, y: c.y - 16, width: 32, height: 32))
        context.stroke(ring, with: .color(Theme.Day.ink), lineWidth: 2)
        guard let number = feature.wall, let wall = walls.first(where: { $0.number == number }), let spot = PlanFeatureShape.spot(feature, on: wall) else { return }
        let corner = screen(spot.corner, viewport)
        var line = Path()
        line.move(to: corner); line.addLine(to: c)
        context.stroke(line, with: .color(Theme.Day.ink), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        context.fill(Path(ellipseIn: CGRect(x: corner.x - 6, y: corner.y - 6, width: 12, height: 12)), with: .color(Theme.fill))
        context.stroke(Path(ellipseIn: CGRect(x: corner.x - 6, y: corner.y - 6, width: 12, height: 12)), with: .color(Theme.Day.ink), lineWidth: 1.5)
    }
}

// MARK: - Геометрия помещения по лидару

/// Насколько ровно и прямо помещение по скану: сводка (пол, потолок, высота, стены, углы) с оценкой, объём воздуха и
/// карта отклонений выбранной поверхности — выступает в комнату красным, впадина синим, ровно серым (два цвета и серая
/// середина, по модулю до наибольшего отклонения); нажатие на клетку — её отклонение. Пустые клетки сетка не видела.
struct RoomSurveySection: View {
    let plan: FloorPlan
    let survey: RoomSurvey
    @State private var surface = "floor"
    @State private var cell: SurveyHeatMap.Cell?

    private struct Map: Identifiable {
        var id: String
        var title: String
        var grid: RoomSurvey.Grid
        var wall: Bool
    }

    private var maps: [Map] {
        var out: [Map] = []
        if let grid = survey.floor?.grid { out.append(Map(id: "floor", title: "Пол".tr, grid: grid, wall: false)) }
        if let grid = survey.ceiling?.grid { out.append(Map(id: "ceiling", title: "Потолок".tr, grid: grid, wall: false)) }
        let names = WallNames(plan)
        for wall in survey.walls {
            if let grid = wall.grid { out.append(Map(id: "wall\(wall.number)", title: names.name(wall.number), grid: grid, wall: true)) }
        }
        return out
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                GradientIconTile("ruler", palette: .blue, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ровность по скану").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                    Text(String(format: "Объём воздуха %@".tr, PlanFeatureText.cubic(plan.airVolume)))
                        .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                }
            }
            ForEach(survey.lines(in: plan)) { line in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(line.value).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = line.detail {
                            Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if line.id != "height" { grade(line.grade) }
                }
                .accessibilityElement(children: .combine)
            }
            let available = maps
            if let current = available.first(where: { $0.id == surface }) ?? available.first {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(available) { map in
                            GlassChip(map.title, selected: map.id == current.id) {
                                surface = map.id
                                cell = nil
                            }
                        }
                    }
                }
                SurveyHeatMap(grid: current.grid, wall: current.wall, picked: $cell)
                    .frame(maxWidth: .infinity)
                legend(current)
            }
        }
    }

    private func grade(_ grade: RoomSurvey.Grade) -> some View {
        switch grade {
        case .good: return StatusTag("ровно".tr, kind: .success, icon: "checkmark")
        case .fair: return StatusTag("заметно".tr, kind: .warning, icon: "exclamationmark")
        case .poor: return StatusTag("сильно".tr, kind: .danger, icon: "exclamationmark.2")
        }
    }

    /// «1,3 м от начала стены, 0,9 м от пола: +6 мм (выступает)» (в американских единицах — футы и дюймы).
    private static func cellText(place: String, value: Double) -> String {
        let mm = Int((value * 1000).rounded())
        let sign = mm > 0 ? "+" : (mm < 0 ? "−" : "")
        let meaning: String = mm > 0 ? "(выступает)".tr : (mm < 0 ? "(впадина)".tr : "")
        return place + ": " + sign + FeatureText.fine(Double(abs(mm)) / 1000) + (meaning.isEmpty ? "" : " " + meaning)
    }

    @ViewBuilder private func legend(_ map: Map) -> some View {
        let scale = FeatureText.fine(Double(SurveyHeatMap.scale(map.grid)) / 1000)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("−" + scale).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                LinearGradient(colors: [SurveyHeatMap.low, SurveyHeatMap.middle, SurveyHeatMap.high], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 8)
                    .clipShape(MaketPlate())
                Text("+" + scale).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            .accessibilityHidden(true)
            if let cell, let value = map.grid.value(cell.i, cell.j) {
                let place = map.wall
                    ? String(format: "%@ от начала стены, %@ от пола".tr, FeatureText.span(map.grid.alongCell * (Double(cell.i) + 0.5)),
                             FeatureText.span(map.grid.cell * (Double(cell.j) + 0.5)))
                    : String(format: "клетка %lld × %lld".tr, cell.i + 1, cell.j + 1)
                Text(Self.cellText(place: place, value: value))
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.inkSecondary)
            } else {
                Text(map.wall ? "Красное — бугор, синее — яма; низ карты — пол. Нажмите на клетку.".tr
                              : "Красное — горб (у потолка — провис), синее — яма. Ковёр и вещи на полу тоже видны горбом. Нажмите на клетку.".tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }
}

/// Карта отклонений клетками: «+» (выступает в комнату) — красным, «−» — синим, ноль — светлой подложкой; невидимые
/// клетки пустые. У стены строка 0 — внизу (у пола). Клетки с просветом 1 pt.
struct SurveyHeatMap: View {
    struct Cell: Equatable { var i: Int; var j: Int }

    let grid: RoomSurvey.Grid
    let wall: Bool
    @Binding var picked: Cell?

    /// Цвета темы: синее — впадина, нейтральная подложка — ноль, красное — выступ (пара проверена на дальтонизм).
    static let low = Theme.sky
    static let middle = Theme.panelRaised
    static let high = Theme.danger

    /// Шкала, мм: наибольшее отклонение (без 2 % крайних), не меньше 3 мм.
    static func scale(_ grid: RoomSurvey.Grid) -> Int {
        let values = grid.known.map { abs($0) }.sorted()
        guard !values.isEmpty else { return 3 }
        let top = values[min(values.count - 1, Int(Double(values.count - 1) * 0.98))]
        return max(3, Int((top * 1000).rounded(.up)))
    }

    /// Полюс и его доля для отклонения `t` (−1…1, доля шкалы): клетка — подложка `middle`, сверху полюс с этой прозрачностью.
    static func tint(_ t: Double) -> (pole: Color, amount: Double) {
        let t = t.isFinite ? min(1, max(-1, t)) : 0
        return (t >= 0 ? high : low, abs(t))
    }

    var body: some View {
        let columns = max(1, grid.columns), rows = max(1, grid.rows)
        let scale = Double(Self.scale(grid)) / 1000
        GeometryReader { geometry in
            let side = min(geometry.size.width / CGFloat(columns), 22)
            let width = side * CGFloat(columns)
            Canvas { context, _ in
                for j in 0..<rows {
                    for i in 0..<columns {
                        guard let value = grid.value(i, j) else { continue }
                        let y = wall ? CGFloat(rows - 1 - j) * side : CGFloat(j) * side
                        let rect = CGRect(x: CGFloat(i) * side + 0.5, y: y + 0.5, width: side - 1, height: side - 1)
                        let shape = Path(roundedRect: rect, cornerRadius: min(2, side / 5)), tint = Self.tint(value / scale)
                        context.fill(shape, with: .color(Self.middle))
                        if tint.amount > 0 { context.fill(shape, with: .color(tint.pole.opacity(tint.amount))) }
                        if picked == Cell(i: i, j: j) {
                            context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: min(2, side / 5)), with: .color(Theme.ink),
                                           lineWidth: 1.5)
                        }
                    }
                }
            }
            .frame(width: width, height: side * CGFloat(rows))
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                let i = Int(tap.location.x / side), row = Int(tap.location.y / side)
                let j = wall ? rows - 1 - row : row
                guard i >= 0, i < columns, j >= 0, j < rows, grid.value(i, j) != nil else { picked = nil; return }
                Haptics.selection()
                picked = picked == Cell(i: i, j: j) ? nil : Cell(i: i, j: j)
            })
            .frame(maxWidth: .infinity)
        }
        .aspectRatio(CGFloat(columns) / CGFloat(rows), contentMode: .fit)
        .frame(maxHeight: 320)
        .accessibilityElement()
        .accessibilityLabel(Text("Карта отклонений".tr))
        .accessibilityValue(Text(String(format: "до %lld мм".tr, Self.scale(grid))))
    }
}

import SwiftUI
import SceneKit

// MARK: - «Участок»: все отступы, границы с чертежом, «Что добавить»

/// Каждая постройка — сколько до ближайшей границы и сколько нужно; ниже — соседство, застройка, забор и закон.
struct ParcelGapsPage: View {
    let parcel: CadastralParcel
    let plan: ParcelPlan
    let back: () -> Void
    /// Открыть постройку на участке.
    let open: (UUID) -> Void
    let fence: () -> Void
    let facts: () -> Void
    let send: () -> Void

    private let words = ParcelWords.app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if plan.buildings.isEmpty {
                    MaketEmptyState(clip: "facadesite", title: "Построек ещё нет", text: "Поставьте дом — проверим расстояния до соседей и улицы.", button: "На участок", icon: "arrow.left", page: false, action: back)
                } else {
                    rows
                    clashes
                }
                coverage
                MaketActionGroup {
                    MaketActionRow(symbol: "rectangle.split.3x1", title: words.fence(plan), detail: plan.perimeter > MetalParams.longestFence ? "посчитать цену — за раз до 1000 м" : "посчитать столбы, листы и цену", clip: "metal", action: fence)
                }
                ParcelLawCard(parcel: parcel, change: facts)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Это обычные нормы").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("СП 53.13330 и СП 42.13330. В вашем районе могут быть свои: перед стройкой спросите в администрации. План не заменяет межевание.").captionStyle()
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader { MaketTopBar(title: "Отступы".tr, subtitle: "", back: back) { EmptyView() } }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .maketPinned {
            MaketButtonRow {
                MaketButton(title: "Отправить план", icon: "paperplane", primary: false, fill: true, action: send)
                MaketButton(title: "На участок", icon: nil, primary: true, fill: true, action: back)
            }
        }
    }

    private struct Line: Identifiable {
        let id: UUID
        let title: String, need: String, value: String
        let ok: Bool
    }

    /// Самое тесное расстояние каждой постройки.
    private var lines: [Line] {
        plan.buildings.map { building in
            let name = words.tr(building.kind.title)
            guard ParcelRules.isInside(building, plan), let gap = ParcelRules.gaps(building, in: plan).min(by: { $0.distance - $0.need < $1.distance - $1.need }) else {
                return Line(id: building.id, title: name, need: words.text("%@ выходит за границу участка", building.kind.title), value: "", ok: false)
            }
            let title = gap.kind == .neighbor ? "%@: до забора" : gap.kind == .street ? "%@: до улицы" : "%@: до проезда"
            return Line(id: building.id, title: String(format: title.tr, name), need: words.text("нужно %@", words.length(gap.need)), value: words.length(gap.distance), ok: gap.ok)
        }
    }

    private var rows: some View {
        let lines = lines
        return MaketActionGroup {
            ForEach(lines) { line in
                Button { Haptics.tap(); open(line.id) } label: { face(title: line.title, note: line.need, value: line.value, ok: line.ok, last: line.id == lines.last?.id) }
                    .buttonStyle(PressScaleStyle(scale: 0.99))
            }
        }
    }

    private func face(title: String, note: String, value: String, ok: Bool, warns: Bool = false, last: Bool) -> some View {
        let ink = ok ? Theme.success : warns ? Theme.warning : Theme.danger, back = ok ? Theme.successTint : warns ? Theme.warningTint : Theme.dangerTint
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: ok ? "checkmark" : "exclamationmark.triangle.fill").font(.footnote.weight(.semibold)).foregroundStyle(ink)
                    .frame(width: 32, height: 32).background(back, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    if !note.isEmpty { Text(verbatim: note).font(.footnote).foregroundStyle(Theme.muted) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(verbatim: value).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(ok ? Theme.ink : ink).fixedSize()
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .contentShape(Rectangle())
            if !last { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 58) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(ok ? Text("Хорошо") : Text("Близко"))
    }

    @ViewBuilder private var clashes: some View {
        let list = ParcelRules.clashes(plan)
        if !list.isEmpty {
            SectionHeader("Между постройками")
            MaketActionGroup {
                ForEach(list.indices, id: \.self) { index in
                    let clash = list[index]
                    face(title: String(format: "%1$@ и %2$@".tr, clash.first.title.tr, clash.second.title.tr),
                         note: clash.need == 0 ? "налезают друг на друга".tr : words.text("советуют %@", words.length(clash.need)),
                         value: clash.need == 0 ? "" : words.length(clash.distance), ok: false, warns: clash.need > 0, last: index == list.count - 1)
                }
            }
            Text(verbatim: "Это совет, а не запрет.".tr + " " + ParcelRules.betweenNorm).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var coverage: some View {
        if plan.coverage > 0 {
            let limit = plan.maxCoverage ?? ParcelRules.usualCoverage
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: words.coverage(plan)).font(.cardTitle).foregroundStyle(plan.coverage > limit ? Theme.danger : Theme.ink)
                MaketRuler(progress: limit > 0 ? plan.coverage / limit : 1, over: plan.coverage > limit).accessibilityHidden(true)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }
}

/// Границы: чертёж, на котором вертят постройки и говорят, что за забором, и три способа их уточнить.
struct ParcelBordersPage: View {
    let parcel: CadastralParcel
    let plan: ParcelPlan
    @Binding var selected: UUID?
    let back: () -> Void
    let commit: (ParcelBuilding) -> Void
    let setSide: (Int, ParcelSideKind) -> Void
    let step: (ParcelStep) -> Void
    let cover: (ParcelCover) -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass

    private let words = ParcelWords.app
    private var broad: Bool { sizeClass == .regular }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    ParcelCanvas(plan: plan, selected: $selected, commit: commit, setSide: setSide)
                        .frame(height: canvasHeight)
                        .overlay(alignment: .topTrailing) { if plan.anchor != nil { ParcelNorth().padding(2) } }
                    Text("Коснитесь границы и скажите, что за ней: сосед, улица или проезд.").captionStyle().fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).softCard()
                numbers
                if plan.rough { line("Форма примерная: впишите диагональ или отметьте прямой угол.", ok: false) }
                if let areas = words.areas(plan, document: parcel.areaDocument) { line(areas.text, ok: areas.ok) }
                SectionHeader("Уточнить границы")
                MaketActionGroup {
                    MaketActionRow(symbol: "doc.text", title: "По выписке", detail: "PDF с Госуслуг или фото листа", value: "точно", separator: true, clip: "docs") { step(.extract) }
                    if plan.anchor == nil {
                        MaketActionRow(symbol: "map", title: "Поставить на карту", detail: "станет видно, где север и что вокруг", separator: true, clip: "facadesite") { cover(.place) }
                    } else {
                        MaketActionRow(symbol: "map", title: "Поправить на карте", detail: "подвинуть, добавить или убрать угол", separator: true, clip: "facadesite") { cover(.corners) }
                    }
                    MaketActionRow(symbol: "ruler", title: plan.way == .sides ? "Изменить стороны" : "Вписать стороны", detail: sides, clip: "ruler") { step(.sides) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
            .readableWidth()
        }
        .maketHeader { MaketTopBar(title: "Границы участка".tr, subtitle: parcel.number ?? "", back: back) { EmptyView() } }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .maketPinned { PrimaryButton(title: "Готово", icon: "checkmark", action: back) }
    }

    /// Вытянутому участку — выше, широкому — ниже: чертёж занимает карточку, а не висит в пустоте.
    private var canvasHeight: CGFloat {
        let xs = plan.corners.map(\.x), ys = plan.corners.map(\.y)
        let wide = max(1, (xs.max() ?? 1) - (xs.min() ?? 0)), tall = max(1, (ys.max() ?? 1) - (ys.min() ?? 0))
        // На широком экране чертёж растёт вместе с карточкой.
        return broad ? min(640, max(340, 92 + 460 * tall / wide)) : min(440, max(280, 92 + 250 * tall / wide))
    }

    private var numbers: some View {
        HStack(spacing: 8) {
            if AppLanguage.isRussian { number(CalculationEngine.format((plan.area / 10).rounded() / 10), "соток") } else { number(words.area(plan.area), "площадь") }
            number(words.length(plan.perimeter.rounded()), "забор")
            number(String(plan.corners.count), "углов")
        }
    }

    private func number(_ value: String, _ title: String) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .softCard()
        .accessibilityElement(children: .combine)
    }

    private var sides: String {
        plan.sideLengths.prefix(6).map { ParcelWords.metres($0) }.joined(separator: " · ") + (plan.corners.count > 6 ? "…" : "")
    }

    private func line(_ text: String, ok: Bool) -> some View {
        Label { Text(text.tr).foregroundStyle(Theme.ink) } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok ? Theme.success : Theme.warning)
        }
        .font(.subheadline.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}

/// Можно ли строить: ответ по категории земли и виду использования.
struct ParcelLawCard: View {
    let parcel: CadastralParcel
    let change: () -> Void
    private let words = ParcelWords.app

    var body: some View {
        let verdict = ParcelRules.verdict(category: parcel.category, use: parcel.permittedUse)
        let look = Self.look(verdict.answer)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: look.0).font(.title2.weight(.semibold)).foregroundStyle(look.1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: verdict.title.render(words.tr)).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(verbatim: verdict.detail.render(words.tr)).captionStyle()
                    if let norm = verdict.norm { Text(verbatim: norm).font(.footnote).foregroundStyle(Theme.muted) }
                }
            }
            ForEach(facts, id: \.0) { fact in
                VStack(alignment: .leading, spacing: 1) {
                    Text(fact.0.tr).font(.footnote).foregroundStyle(Theme.muted)
                    Text(verbatim: fact.1).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                }
                .accessibilityElement(children: .combine)
            }
            MaketButton(title: verdict.answer == .ask ? "Выбрать" : "Изменить данные", icon: nil, primary: false, fill: true, action: change)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private static func look(_ answer: ParcelVerdict.Answer) -> (String, Color) {
        switch answer {
        case .ask: return ("questionmark.circle.fill", Theme.muted)
        case .yes: return ("checkmark.circle.fill", Theme.success)
        case .maybe: return ("exclamationmark.triangle.fill", Theme.warning)
        case .no: return ("xmark.octagon.fill", Theme.danger)
        }
    }

    private var facts: [(String, String)] {
        var list: [(String, String)] = []
        if let category = parcel.category, !category.isEmpty { list.append(("Категория земли", category.tr)) }
        if let use = parcel.permittedUse, !use.isEmpty { list.append(("Вид использования", use.tr)) }
        if let area = parcel.areaDocument { list.append(("Площадь по выписке", words.area(area))) }
        if let address = parcel.address, !address.isEmpty { list.append(("Адрес", address)) }
        return list
    }
}

// MARK: - Что добавить

/// Постройки картинками: те же модели, что встанут на участок.
struct ParcelKindsSheet: View {
    let choose: (SiteBuilding.Kind) -> Void
    @State private var pictures: [SiteBuilding.Kind: UIImage] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Чаще всего ставят это; остальное — ниже.
    static let order: [SiteBuilding.Kind] = [.house, .bathhouse, .garage, .greenhouse, .gazebo, .carport, .outbuilding, .tree, .pool, .playground, .septic, .well, .toilet, .compost, .animals]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: "Что добавить?", note: "Встанет туда, где лучше, и скажем почему. Потом подвинете пальцем.")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isBig ? 2 : 3), spacing: 8) {
                    ForEach(Self.order, id: \.self) { kind in
                        Button { Haptics.tap(); choose(kind) } label: { tile(kind) }.buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            pictures = ParcelKindPicture.kept
            guard Self.order.contains(where: { pictures[$0] == nil }) else { return }
            // Сначала пусть выедет лист.
            try? await Task.sleep(for: .milliseconds(400))
            for kind in Self.order where pictures[kind] == nil {
                if Task.isCancelled { return }
                pictures[kind] = await ParcelKindPicture.image(kind)
            }
        }
    }

    private func tile(_ kind: SiteBuilding.Kind) -> some View {
        VStack(spacing: 4) {
            ZStack {
                if let picture = pictures[kind] { Image(uiImage: picture).resizable().scaledToFit() }
            }
            .frame(height: 74).frame(maxWidth: .infinity)
            Text(kind.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                .frame(minHeight: 36)
            Text(verbatim: ParcelWords.app.text("%@ м", ParcelWords.size(ParcelBuilding(kind)))).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 6).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Снимок модели постройки: рисуется один раз, в фоне, и лежит в памяти.
@MainActor enum ParcelKindPicture {
    private(set) static var kept: [SiteBuilding.Kind: UIImage] = [:]
    private static let studio = Studio()

    /// Один рисовальщик на все постройки, снимки — по одному.
    private actor Studio {
        private lazy var renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)

        func shot(_ box: HouseBuildBox<(SCNScene, SCNNode)>) -> UIImage {
            renderer.scene = box.value.0
            renderer.pointOfView = box.value.1
            defer { renderer.scene = nil }
            return renderer.snapshot(atTime: 0, with: CGSize(width: 330, height: 240), antialiasingMode: .multisampling4X)
        }
    }

    static func image(_ kind: SiteBuilding.Kind) async -> UIImage? {
        if let ready = kept[kind] { return ready }
        let scene = SCNScene(), node = ParcelModels.node(ParcelBuilding(kind))
        scene.rootNode.addChildNode(node)
        let sphere = node.boundingSphere, low = node.boundingBox.min, high = node.boundingBox.max
        let middle = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2), far = max(1, sphere.radius)
        let lens = SCNCamera()
        lens.usesOrthographicProjection = true
        lens.orthographicScale = Double(far) * 0.82
        lens.zNear = 0.1
        lens.zFar = Double(far) * 20
        let camera = SCNNode()
        camera.camera = lens
        camera.position = SCNVector3(middle.x + far * 4, middle.y + far * 3.2, middle.z + far * 5)
        camera.aim(at: middle)
        scene.rootNode.addChildNode(camera)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1000
        sun.position = SCNVector3(-3, 8, 6)
        sun.aim(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(sun)
        let soft = SCNNode()
        soft.light = SCNLight()
        soft.light?.type = .ambient
        soft.light?.intensity = 560
        scene.rootNode.addChildNode(soft)
        SCNTransaction.flush()
        let picture = await studio.shot(HouseBuildBox(value: (scene, camera)))
        kept[kind] = picture
        return picture
    }
}

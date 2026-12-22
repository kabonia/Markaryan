import SwiftUI
import SceneKit

/// Снимок 3D‑модели дома с текущего ракурса — основа для визуализации.
final class SceneSnapshotter {
    weak var view: SCNView?
    func image() -> UIImage? { view?.snapshot() }

    /// Эскиз для геометрически точного рендера: кадр с того же ракурса не меньше 2048 px (свет — как на экране).
    /// Сцена скана без имён поверхностей и со светом по умолчанию — поэтому проверка по линиям самого кадра.
    @MainActor func sketch() -> SketchPasses? {
        guard let view, let full = LockedShots.snapshot(view) else { return nil }
        let aspect = Double(full.size.width / max(1, full.size.height))
        let lens = view.pointOfView?.camera.map { RenderSketch.horizontalFOV($0, aspect: aspect) } ?? 74
        // Эскиз — ровно в пропорции рецепта: кадр ИИ ложится на него без растяжения.
        let (image, fov) = LockedShots.standard(full, fov: lens)
        return SketchPasses(image: image, fov: fov)
    }
}

extension HouseParams {
    /// Смета по размерам обмера: длина, ширина, этажность по высоте карниза, крыша и покрытие с фото.
    static func from(_ result: HouseResult) -> HouseParams {
        var p = HouseParams()
        if let length = result.footprint?.length?.value, let width = result.footprint?.gableWidth?.value {
            p.length = max(length, width).rounded(toPlaces: 1)
            p.width = min(length, width).rounded(toPlaces: 1)
        }
        if let eave = result.eaveHeight?.value {
            p.floors = min(3, max(1, Int((eave / 2.9).rounded())))
            let h = (min(8, max(2.2, eave / Double(p.floors))) * 10).rounded() / 10
            p.floorHeights = [h, h, h]
        }
        switch result.roof?.type {
        case "hip": p.setRoof("hip")
        case "half_hip": p.setRoof("half_hip")
        case "flat": p.setRoof("flat")
        default: p.setRoof("gable")
        }
        if let pitch = result.roof?.pitchDeg?.value { p.pitch = min(60, max(10, (pitch / 5).rounded() * 5)) }
        let covering = (result.roof?.byPhoto?.covering ?? "").lowercased()
        if !p.flatRoof {
            if covering.contains("гибк") || covering.contains("мягк") || covering.contains("shingle") { p.roofCover = "softroof" }
            else if covering.contains("профн") || covering.contains("корруг") { p.roofCover = "profroof" }
            else if covering.contains("фальц") || covering.contains("seam") { p.roofCover = "seamroof" }
            else if covering.contains("керамич") || covering.contains("ceramic") || covering.contains("clay") { p.roofCover = "ceramic" }
            else if covering.contains("цемент") || covering.contains("concrete") { p.roofCover = "cement" }
            else if covering.contains("композит") || covering.contains("composite") { p.roofCover = "composite" }
            else if covering.contains("ондулин") || covering.contains("ondulin") { p.roofCover = "ondulin" }
            else { p.roofCover = "metaltile" }
        }
        let facade = (result.roof?.byPhoto?.facade ?? "").lowercased()
        if facade.contains("клинкер") || facade.contains("clinker") { p.facade = "clinker" }
        else if facade.contains("кирпич") || facade.contains("brick") { p.facade = "facing" }
        else if facade.contains("металлосайдинг") || facade.contains("metal siding") { p.facade = "metal_siding" }
        else if facade.contains("сайдинг") || facade.contains("siding") { p.facade = "siding" }
        else if facade.contains("керамогранит") || facade.contains("porcelain") { p.facade = "porcelain" }
        else if facade.contains("фиброцемент") || facade.contains("fibre") || facade.contains("fiber") { p.facade = "fibrocement" }
        else if facade.contains("планкен") || facade.contains("дерев") || facade.contains("wood") { p.facade = "planken" }
        else if facade.contains("краск") || facade.contains("окраш") || facade.contains("paint") { p.facade = "paint" }
        else if facade.contains("штукатур") || facade.contains("plaster") { p.facade = "bark" }
        return p
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double { let f = pow(10, Double(places)); return (self * f).rounded() / f }
}

/// Цвета для картинки дома — простые варианты.
struct HouseLook: Equatable {
    var wallColor = "white"
    var roofColor = "graphite"
    static let wallColors = [("white", "Белые"), ("beige", "Бежевые"), ("grey", "Серые"), ("brick", "Кирпич"), ("dark", "Тёмные")]
    static let roofColors = [("graphite", "Графит"), ("brown", "Коричневая"), ("red", "Красная"), ("green", "Зелёная")]

    /// Wall finish in words: facade material in the chosen colour.
    private func facade(_ p: HouseParams) -> String {
        let wall = ["white": "warm white", "beige": "soft beige", "grey": "light grey", "brick": "red-brown", "dark": "dark graphite"][wallColor] ?? "white"
        return ["bark": "\(wall) textured bark-beetle facade plaster", "stone": "\(wall) fine textured mineral facade plaster", "paint": "\(wall) smooth painted facade",
                "facing": "\(wall) facing brick", "clinker": "\(wall) clinker brick slips", "siding": "\(wall) horizontal vinyl siding", "metal_siding": "\(wall) metal siding",
                "fibrocement": "\(wall) fibre cement facade panels", "porcelain": "\(wall) large-format porcelain facade slabs", "planken": "natural wood planken boards with \(wall) accents",
                "none": "\(wall) aerated concrete blocks"][p.facade] ?? "\(wall) facade"
    }

    /// Roof covering in the chosen colour (nil for a flat roof: its membrane is not seen from the ground).
    private func covering(_ p: HouseParams) -> String? {
        guard !p.flatRoof else { return nil }
        let color = ["graphite": "graphite grey", "brown": "chocolate brown", "red": "terracotta red", "green": "moss green"][roofColor] ?? "graphite"
        let cover = ["metaltile": "metal roof tiles", "softroof": "asphalt shingles", "profroof": "corrugated metal sheets", "seamroof": "standing seam metal roofing",
                     "ceramic": "ceramic clay roof tiles", "cement": "concrete roof tiles", "composite": "stone-coated metal roof tiles", "ondulin": "corrugated bitumen sheets"][p.roofCover] ?? "metal roof"
        return "\(color) \(cover)"
    }

    /// Roof in words: covering and shape as built in the model.
    private func roof(_ p: HouseParams) -> String {
        let shape = ["gable": "gable", "hip": "hip", "half_hip": "half-hipped", "tent": "pyramid hip", "shed": "single-pitch shed", "mansard": "mansard (gambrel)", "cross": "cross-gabled"][p.roof] ?? "gable"
        guard let covering = covering(p) else { return "flat roof with a neat parapet" }
        return "\(covering), \(shape) roof"
    }

    /// Scene facts for the geometry-locked render of the 3D model: only what the model already has — wall finish, roof
    /// and the plinth's cladding. No windows, lawn, shrubs or frames the model does not have (the server's exterior rules
    /// forbid adding them, and the line check would count them as invented).
    func facts(_ p: HouseParams) -> String {
        let plinth = p.basement ? " Plinth: the lower part of the walls is clad in natural stone." : ""
        return "Walls: \(facade(p)). Roof: \(roof(p)).\(plinth)"
    }

    /// The finish look for `RenderRecipe.style`: materials and colours only, never geometry.
    func style(_ p: HouseParams) -> String {
        var parts = ["walls in \(facade(p))"]
        if let covering = covering(p) { parts.append("roof covering in \(covering)") }
        if p.basement { parts.append("natural stone plinth cladding") }
        return parts.joined(separator: "; ")
    }

    /// Free-form text-to-image prompt — only for a picture by the house's sizes when there is no 3D model to lock to.
    func prompt(_ p: HouseParams) -> String {
        let plinth = p.basement ? " A visible basement level with a stone-clad plinth and small basement windows." : ""
        return "Photorealistic exterior photograph of this exact house. Keep the shape, proportions, roof shape and pitch, and the positions of windows and doors exactly as in the image; do not add floors or extensions. Walls: \(facade(p)). Roof: \(roof(p)).\(plinth) White window frames, neat entrance, green lawn and a few shrubs, soft daylight, realistic architectural photography."
    }
}

/// Под макетом дома: смета по этим размерам, картинка с выбранной отделкой и «Отправить» — без переходов.
struct HouseNextSteps: View {
    @EnvironmentObject private var store: AppStore
    let result: HouseResult
    let snapshotter: SceneSnapshotter
    let hasModel: Bool
    /// Единицы на экране макета: сменились — текст «Отправить размеры» пересобирается, а смета и картинка остаются.
    let imperial: Bool
    @State private var params: HouseParams
    @State private var estimate: DocEstimateResult?
    @State private var estimating = false
    @State private var estimateError: String?

    init(result: HouseResult, snapshotter: SceneSnapshotter, hasModel: Bool, imperial: Bool) {
        self.imperial = imperial
        self.result = result
        self.snapshotter = snapshotter
        self.hasModel = hasModel
        _params = State(initialValue: HouseParams.from(result))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            estimateCard
            HouseVisualCard(params: params, snapshotter: snapshotter, hasModel: hasModel)
            ShareLink(item: shareText) { SecondaryActionLabel(title: estimate == nil ? "Отправить размеры" : "Отправить размеры и смету", icon: "square.and.arrow.up") }
                .buttonStyle(PremiumPressStyle())
        }
        .onChange(of: params) { _, _ in estimate = nil }
    }

    // MARK: Смета

    private var estimateCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader("rublesign.circle.fill", .amber, "СМЕТА ПО ЭТИМ РАЗМЕРАМ")
            Text("Дом \(CalculationEngine.format(params.length)) × \(CalculationEngine.format(params.width)) м, \(params.floors) эт., кровля \(Int(params.pitch))° — из макета дома. Выберите материалы:")
                .font(.caption).foregroundStyle(Theme.muted)
            OptionChips(HouseOptions.walls, selection: Binding(get: { params.walls }, set: { params.walls = $0; params.wallThick = 0 }), title: "Стены")
            OptionChips(HouseOptions.facadeInsulation, selection: $params.facadeInsulation, title: "Утепление фасада")
            OptionChips(HouseOptions.facade, selection: $params.facade, title: "Фасад")
            OptionChips(params.flatRoof ? HouseOptions.flatCover : HouseOptions.roofCover, selection: $params.roofCover, title: "Кровля")
            VStack(alignment: .leading, spacing: 6) {
                Text("Фундамент".tr).font(.caption).foregroundStyle(Theme.muted)
                MultiOptionChips(HouseOptions.foundation, selected: params.foundations) { params.toggleFoundation($0) }
            }
            Toggle("Цокольный этаж", isOn: $params.basement).font(.subheadline).tint(Theme.accent)
            OptionChips(HouseOptions.finish, selection: $params.finish, title: "Готовность")
            Stepper("Этажей: \(params.floors)", value: $params.floors, in: 1...3).font(.subheadline)
            if params.needsRigidBase {
                Label("Винтовые сваи и столбы не держат тяжёлые стены — добавьте плиту или ленту, выберите буронабивные сваи или лёгкие стены.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Theme.danger)
            }
            if let estimate {
                estimateSummary(estimate)
            } else if estimating {
                HStack(spacing: 10) { ProgressView(); Text("Считаем объёмы и цены…").font(.subheadline).foregroundStyle(Theme.muted) }
                    .frame(maxWidth: .infinity).padding(10)
            } else {
                PrimaryButton(title: "Посчитать смету", icon: "rublesign.circle") { Task { await calculate() } }
                    .disabled(params.needsRigidBase)
            }
            if let estimateError { Label(estimateError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func estimateSummary(_ r: DocEstimateResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CalculationEngine.money(r.totals.typical.total)).font(.system(size: 34, weight: .heavy)).tracking(-1).monospacedDigit()
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: r.totals.typical.total))
            Text("Диапазон рынка: \(CalculationEngine.money(r.totals.low.total)) – \(CalculationEngine.money(r.totals.high.total))")
                .font(.caption).foregroundStyle(Theme.muted)
            HStack {
                PlanStat(value: CalculationEngine.money(r.totals.typical.materials), title: "Материалы")
                PlanStat(value: CalculationEngine.money(r.totals.typical.works + r.totals.typical.machines), title: "Работа и техника")
            }
            sourcesBlock(r)
            VariantsRow(low: r.totals.low.total, typical: r.totals.typical.total, high: r.totals.high.total)
            EstimateToObjectButtons(result: r)
            NavigationLink { DocEstimateResultView(result: r) } label: { SecondaryActionLabel(title: "Подробная смета по позициям", icon: "list.bullet.rectangle") }
                .buttonStyle(PremiumPressStyle())
        }
    }

    /// Откуда цены: сколько позиций со ссылками на реальные предложения и сами сайты.
    private func sourcesBlock(_ r: DocEstimateResult) -> some View {
        let prices = r.sections.flatMap(\.items).compactMap(\.price) + r.materials.compactMap(\.price)
        let priced = prices.filter(\.hasPrice)
        let linked = priced.filter { !($0.sources ?? []).isEmpty }
        var seen = Set<String>()
        let sites = linked.flatMap { $0.sources ?? [] }.compactMap { source -> (String, URL)? in
            guard let url = URL(string: source.url), let host = url.host?.replacingOccurrences(of: "www.", with: ""), seen.insert(host).inserted else { return nil }
            return (host, url)
        }
        return VStack(alignment: .leading, spacing: 6) {
            Label("Цены: \(linked.count) из \(priced.count) позиций — реальные предложения \(r.city), остальные — ориентир", systemImage: "link")
                .font(.caption).foregroundStyle(Theme.muted)
            if !sites.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(sites.prefix(6), id: \.0) { site in
                            Link(destination: site.1) {
                                Text(site.0).font(.caption2.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(Theme.accentTint, in: Capsule()).foregroundStyle(Theme.orange)
                            }
                        }
                    }
                }
            }
        }
    }

    private func cardHeader(_ symbol: String, _ palette: IconPalette, _ title: String) -> some View {
        HStack(spacing: 10) {
            GradientIconTile(symbol, palette: palette, size: 32)
            Text(title.tr).font(.caption.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.muted)
        }
    }

    private func calculate() async {
        estimating = true; estimateError = nil
        defer { estimating = false }
        do {
            estimate = try await HouseEstimateAPI.estimate(params, city: store.projectCity, region: store.userRegion)
            Haptics.success()
        } catch {
            estimateError = error.localizedDescription
        }
    }

    // MARK: Отправить

    private var shareText: String {
        var lines = ["МАКЕТ ДОМА СНАРУЖИ".tr]
        if let l = result.footprint?.length?.value, let w = result.footprint?.gableWidth?.value { lines.append(String(format: "Размеры: %@ × %@".tr, Units.length(l), Units.length(w))) }
        if let e = result.eaveHeight?.value { lines.append("Высота до карниза".tr + ": " + Units.length(e)) }
        if let r = result.roof?.ridgeHeight?.value { lines.append("Высота конька".tr + ": " + Units.length(r)) }
        if let p = result.roof?.pitchDeg?.value { lines.append("Уклон крыши".tr + ": \(Int(p.rounded()))°") }
        if let a = result.footprintArea { lines.append("Пятно застройки".tr + ": " + Units.area(a)) }
        if let a = result.roofArea { lines.append("Кровля".tr + ": " + Units.area(a)) }
        if let a = result.facadeNetArea ?? result.facadeArea { lines.append("Фасады".tr + ": " + Units.area(a)) }
        if let s = result.openingsSummary { lines.append(String(format: "Окон: %lld, дверей: %lld".tr, s.windows ?? 0, s.doors ?? 0)) }
        if let r = estimate {
            lines += ["", String(format: "СМЕТА · %@".tr, r.city),
                      String(format: "Итого: %@ (рынок %@ – %@)".tr, CalculationEngine.money(r.totals.typical.total),
                             CalculationEngine.money(r.totals.low.total), CalculationEngine.money(r.totals.high.total)),
                      "Материалы".tr + ": " + CalculationEngine.money(r.totals.typical.materials),
                      "Работа и техника".tr + ": " + CalculationEngine.money(r.totals.typical.works + r.totals.typical.machines),
                      "Цены — реальные предложения магазинов и подрядчиков города; ссылки — в подробной смете.".tr]
        }
        lines += ["", Brand.shareFooter]
        return lines.joined(separator: "\n")
    }
}


/// «Дом с этой отделкой»: картинка по 3D‑модели (или по размерам) с фасадом и кровлей из сметы.
struct HouseVisualCard: View {
    @EnvironmentObject private var store: AppStore
    let params: HouseParams
    var snapshotter: SceneSnapshotter? = nil
    var hasModel = false
    @State private var look = HouseLook()
    @State private var picture: UIImage?
    @State private var drawing = false
    @State private var pictureError: String?
    /// «Готово за 52 с» под домом (только что нарисованным).
    @State private var pictureTime: String?
    @State private var openedPicture = false
    @State private var before: UIImage?

    var body: some View {
        visualCard
            .sheet(isPresented: $openedPicture) {
                if let picture { NavigationStack { RenderResultView(image: picture, title: "Дом") } }
            }
    }


    private var visualCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                GradientIconTile("wand.and.stars", palette: .violet, size: 32)
                Text("ДОМ С ЭТОЙ ОТДЕЛКОЙ").font(.caption.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.muted)
            }
            Text(hasModel ? "Нарисуем ваш дом по 3D‑модели — с фасадом и кровлей из сметы. Поверните модель выше, чтобы выбрать ракурс."
                          : "Нарисуем дом по вашим размерам — с фасадом и кровлей из сметы.")
                .font(.caption).foregroundStyle(Theme.muted)
            OptionChips(HouseLook.wallColors, selection: $look.wallColor, title: "Цвет стен")
            if params.roof != "flat" { OptionChips(HouseLook.roofColors, selection: $look.roofColor, title: "Цвет кровли") }
            if let picture {
                if let before {
                    BeforeAfterSlider(before: before, after: picture).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    Button("Открыть картинку") { openedPicture = true }.font(.caption.weight(.semibold))
                } else {
                    Button { openedPicture = true } label: {
                        Image(uiImage: picture).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                            .overlay(alignment: .topLeading) { HeroTag(title: "Фотореализм").padding(10) }
                            .overlay(alignment: .bottomLeading) { MadeByAIBadge().padding(10) }
                    }
                    .buttonStyle(PremiumCardPressStyle())
                }
                ShareLink(item: Image(uiImage: picture), preview: SharePreview("Дом", image: Image(uiImage: picture))) {
                    SecondaryActionLabel(title: "Отправить картинку", icon: "square.and.arrow.up")
                }
                .buttonStyle(PremiumPressStyle())
                if let pictureTime { PerfDoneLabel(text: pictureTime) }
                SavePictureToObjectButton(image: picture, title: "Дом с отделкой")
            }
            if drawing {
                VStack(spacing: 10) {
                    SkeletonBlock(height: 180, radius: Theme.Radius.card)
                    HStack(spacing: 10) { ProgressView().tint(Theme.accent); Text("Рисуем дом… около 1–2 минут").font(.subheadline).foregroundStyle(Theme.muted) }
                }
                .frame(maxWidth: .infinity)
            } else {
                PrimaryButton(title: picture == nil ? "Показать дом с этой отделкой" : "Нарисовать заново", icon: "wand.and.stars") { Task { await draw() } }
                LockedPriceNote(frames: 1)
            }
            if let pictureError { Label(pictureError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func draw() async {
        drawing = true; pictureError = nil; pictureTime = nil
        defer { drawing = false }
        do {
            if let sketch = snapshotter?.sketch() {
                // Общий геометрически точный конвейер: рецепт на сервере, проверка линий на iPhone, повтор с поправкой.
                // Факты — только то, что есть в модели (фасад, кровля, облицовка цоколя); цвета и материалы — стилем.
                var recipe = RenderRecipe(feature: .housePhotos, view: .exterior, fov: sketch.fov, aspect: LockedShots.aspect(of: sketch.beauty))
                recipe.outside = .sketch
                recipe.style = look.style(params)
                // Свой «почерк» (движок и зерно) у каждого дома, а не один на все дома.
                let job = RenderJobState.shared("house-result-\(params.length)x\(params.width)-\(params.floors)")
                job.begin(frames: 1)
                // Свой ключ на каждое нажатие: повтор после обрыва связи или возврата из фона присоединяется к рисующемуся
                // кадру (или берёт готовый из кэша) и не оплачивается второй раз; «Нарисовать заново» — новый вариант.
                let requestKey = "render:house-result:\(UUID().uuidString.prefix(8))"
                let result = try await LockedShots.render(sketch, recipe: recipe, facts: look.facts(params), requestKey: requestKey, library: .renders,
                                                          useAnchor: false, job: job, store: store)
                picture = result.image
                pictureTime = result.seconds.map { PerfText.done($0) }
                // Точный 3D‑кадр вместо искажённого: шторка «до/после» сравнивала бы один и тот же кадр.
                before = result.fallback ? nil : sketch.beauty
                if result.fallback { pictureError = result.fallbackMessage(" ") }
            } else {
                let size = "A \(params.floors)-storey house \(CalculationEngine.format(params.length)) by \(CalculationEngine.format(params.width)) m. "
                picture = try await store.pictureByDescription(size + look.prompt(params))
            }
            Haptics.success()
        } catch {
            pictureError = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Визуализация дома")
        }
    }

}

/// «Мои макеты дома» прямо на странице обмера: статус обработки, готовый макет открывается здесь же.
struct HouseScansInline: View {
    @State private var scans: [HouseScanUploader.Remote] = []
    @State private var opened: HouseScanUploader.Remote?
    @State private var loaded = false
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !scans.isEmpty {
                HStack {
                    Text("МОИ МАКЕТЫ ДОМА").font(.caption.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.muted)
                    Spacer()
                    // Список открыт всегда: только там можно удалить макет и увидеть ошибку.
                    Button("Все") { showAll = true }.font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                ForEach(Array(scans.prefix(3).enumerated()), id: \.element.id) { index, scan in
                    Group {
                        if scan.status == "ready", scan.result != nil {
                            Button { opened = scan } label: { HouseScanRow(scan: scan) }.buttonStyle(PremiumCardPressStyle())
                        } else {
                            HouseScanRow(scan: scan)
                        }
                    }
                    .appearStagger(index: index)
                }
            }
        }
        .sheet(item: $opened) { scan in
            NavigationStack {
                HouseResultView(scan: scan)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { opened = nil } } }
            }
        }
        .sheet(isPresented: $showAll) { HouseScansView() }
        .task {
            while !Task.isCancelled {
                await refresh()
                let busy = scans.contains { $0.status == "queued" || $0.status == "processing" }
                try? await Task.sleep(for: .seconds(busy ? 8 : 60))
            }
        }
    }

    private func refresh() async {
        guard let uploader = HouseScanUploader(), let all = try? await uploader.list() else { loaded = true; return }
        // Удалённые человеком (вместе с объектом или с главной) — не показываем.
        let hidden = DataLedger.hiddenKeys(.houseScan)
        let fresh = all.filter { !hidden.contains($0.id) }
        let wasBusy = Set(scans.filter { $0.status == "queued" || $0.status == "processing" }.map(\.id))
        withAnimation { scans = fresh }
        if let ready = fresh.first(where: { wasBusy.contains($0.id) && $0.status == "ready" && $0.result != nil }) {
            Haptics.success()
            opened = ready
        }
        loaded = true
    }
}

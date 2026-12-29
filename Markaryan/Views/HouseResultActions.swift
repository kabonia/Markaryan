import SwiftUI
import SceneKit
import QuickLook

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
    /// Анкета сметы по обмеру (`init(measured:)`) с отделкой, которую человек выбрал у дома: она важнее той, что на фото.
    static func from(_ result: HouseResult, finish: HouseFinish? = nil) -> HouseParams {
        var p = HouseParams(measured: result)
        if let finish {
            p.facade = finish.estimateFacade
            if !p.flatRoof { p.roofCover = finish.estimateCovering }
        }
        return p
    }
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

// MARK: - «Посчитать»: смета дома по размерам скана

/// Раздел «Посчитать»: какие размеры и отделка уйдут в смету и последняя сумма.
struct HouseCountSection: View {
    let result: HouseResult?
    let page: HouseScanBook.Page?
    let look: TwinLook
    let changeFinish: () -> Void
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var estimates = DocEstimateCenter.shared

    var body: some View {
        if let kept = page.flatMap({ store.houseEstimate($0.scan.id) }) {
            MaketActionGroup {
                PlaceRow(.savedEstimate(kept.id), "doc.text", "Открыть смету",
                         MoneyText.full(kept.total) + " · " + kept.date.formatted(.dateTime.day().month(.wide)), clip: "smeta", last: true)
            }
        }
        if let result {
            let p = HouseParams.from(result, finish: look.finish)
            HouseCard("Смета дома") {
                Text("Размеры возьмём из макета — вписывать их не нужно.").font(.subheadline).foregroundStyle(Theme.muted)
                HouseFact("Размеры", Units.length(p.length) + " × " + Units.length(p.width))
                HouseFact("Этажей", "\(p.floors)")
                HouseFact("Уклон крыши", "\(Int(p.pitch))°")
                HouseFact("Крыша", look.covering.title.tr)
                HouseFact("Фасад", look.facade.title.tr)
                Button("Изменить отделку", action: changeFinish).font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                Text("Фундамент, стены и инженерию выберете на следующем шаге. Бесплатно, по ценам вашего города.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            MaketEmptyState(clip: "smeta", title: "Смета дома", text: "Впишите размеры — посчитаем фундамент, стены, крышу и инженерию.")
        }
    }
}

/// Вход в «Смету дома» с размерами и отделкой этого дома: посчитанная сумма вернётся на его страницу. Считают ещё раз — фундамент,
/// стены, инженерия и свои цены остаются из прошлой сметы дома.
struct HouseEstimateDoor: View {
    let result: HouseResult?
    var finish: HouseFinish? = nil
    var page: HouseScanBook.Page? = nil
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let kept = page.flatMap { store.houseEstimate($0.scan.id) }
        HouseEstimateParamsView(prefill: answers(kept), house: page?.scan.id, date: page?.scan.date, from: kept?.id)
    }

    private func answers(_ kept: SavedEstimate?) -> HouseParams? {
        guard let result else { return nil }
        let measured = HouseParams.from(result, finish: finish)
        guard let old = OwnEstimate.form(HouseParams.self, from: kept?.answers) else { return measured }
        return measured.keepingAnswers(of: old)
    }
}

// MARK: - «Отправить» и остальные окна страницы

/// Что отдать из дома: размеры, чертежи, список материалов и 3D‑файл. Всё бесплатно.
struct HouseSendSheet: View {
    let scene: TwinSceneController
    let result: HouseResult?
    let lines: [TakeoffLine]
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var file: SharedFile?
    @State private var problem: String?
    /// Какой файл сейчас собирается (название строки).
    @State private var making: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    MaketActionGroup {
                        if let result {
                            ShareLink(item: HouseTexts.sizes(result)) { label("ruler", "Размеры", "текстом, в любое сообщение", clip: "ruler") }.buttonStyle(PressScaleStyle(scale: 0.98))
                        }
                        ShareLink(item: HouseTexts.materials(lines, prices: nil, object: store.projectDisplayName)) { label("shippingbox", "Материалы", "список с количеством", clip: "mats") }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                        row("doc.richtext", "Чертежи", "план, фасады и крыша, PDF", clip: "docs") {
                            await HouseDrawings.pdf(scene.twin, title: store.inObject ? store.projectDisplayName : "Дом", address: store.passport.address)
                        }
                        row("arkit", "3D‑модель для iPhone и Mac", "файл USDZ", clip: "house") { await scene.usdz(scale: 1) }
                        row("cube", "3D‑модель для программ и сайтов", "файл GLB", clip: "box", last: true) { await scene.glb() }
                    }
                    if let problem { MaketDisabledReason(problem, symbol: "exclamationmark.triangle") }
                }
                .padding(20).readableWidth()
            }
            .screenBackground()
            .pageTitle("Отправить дом")
            .windowBar { dismiss() }
            .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
        }
        .presentationDetents([.medium, .large])
    }

    private func label(_ symbol: String, _ title: String, _ detail: String, clip: String, last: Bool = false) -> some View {
        MaketActionRowLabel(symbol: symbol, title: title, detail: detail, separator: !last, clip: clip)
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, clip: String, last: Bool = false, _ make: @escaping @MainActor () async -> URL?) -> some View {
        Button {
            guard making == nil else { return }
            Haptics.tap()
            making = title
            problem = nil
            Task {
                let url = await make()
                making = nil
                if let url { file = SharedFile(url: url) } else { problem = "Файл не собрался. Проверьте свободное место и попробуйте ещё раз." }
            }
        } label: {
            label(symbol, title, making == title ? "Готовим файл…" : detail, clip: clip, last: last)
                .overlay(alignment: .trailing) { if making == title { ProgressView().padding(.trailing, 16) } }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(making != nil && making != title)
    }
}

/// Окна страницы дома — отдельным модификатором: иначе тело страницы компилятору не по силам.
struct HouseWindows: ViewModifier {
    @Binding var shareFile: SharedFile?
    @Binding var arURL: URL?
    @Binding var sending: Bool
    @Binding var asScanned: Bool
    @Binding var picking: Bool
    @Binding var confirmDelete: Bool
    @Binding var helping: Bool
    @Binding var problem: String?
    let page: HouseScanBook.Page?
    let scene: TwinSceneController
    let result: HouseResult?
    /// Ведомость считается, когда её открыли, а не на каждую перерисовку страницы.
    let lines: () -> [TakeoffLine]
    let onDelete: () -> Void
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        content
            .sheet(item: $shareFile) { ActivityShareSheet(items: [$0.url]) }
            .quickLookPreview($arURL)
            .sheet(isPresented: $sending) { HouseSendSheet(scene: scene, result: result, lines: lines()) }
            .sheet(isPresented: $asScanned) { if let page { HouseAsScanned(id: page.scan.id) } }
            .sheet(isPresented: $helping) { FeatureIntroSheet(intro: .houseTwin) }
            .sheet(isPresented: $picking) { if let page { picker(page.scan) } }
            .confirmationDialog("Удалить макет дома? Размеры и 3D‑модель сотрутся.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive, action: onDelete)
                Button("Отмена", role: .cancel) {}
            } message: { Text("Оплаченный макет останется в «Оплаченных».") }
            .alert("Не получилось", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("Понятно", role: .cancel) {}
            } message: { Text(verbatim: problem ?? "") }
    }

    private func picker(_ scan: HouseScanRemote) -> some View {
        NavigationStack {
            ObjectPickerSheet(title: "В какой объект", current: ObjectLinks.shared.object(of: .houseScan, id: scan.id), linkKind: .houseScan) { target in
                ObjectLinks.shared.link(.houseScan, id: scan.id, to: target, title: "Дом снаружи".tr)
                if target == store.activeProjectID { store.scheduleKindRefresh() }
            }
        }
        .presentationDetents([.medium, .large])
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
    /// Рисунок по словам: связь оборвалась — следующее касание заберёт готовый, а не заплатит за новый.
    @State private var attempt = UUID()

    var body: some View {
        visualCard
            .sheet(isPresented: $openedPicture) {
                if let picture { NavigationStack { RenderResultView(image: picture, title: "Дом") } }
            }
    }


    private var visualCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                GradientIconTile("wand.and.stars", size: 32)
                Text("Дом с этой отделкой").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            Text(hasModel ? "Нарисуем ваш дом по 3D‑модели — с фасадом и кровлей из сметы. Поверните модель выше, чтобы выбрать ракурс."
                          : "Нарисуем дом по вашим размерам — с фасадом и кровлей из сметы.")
                .font(.footnote).foregroundStyle(Theme.muted)
            OptionChips(HouseLook.wallColors, selection: $look.wallColor, title: "Цвет стен")
            if params.roof != "flat" { OptionChips(HouseLook.roofColors, selection: $look.roofColor, title: "Цвет кровли") }
            if let picture {
                if let before {
                    BeforeAfterSlider(before: before, after: picture).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    Button("Открыть картинку") { openedPicture = true }.font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                } else {
                    Button { openedPicture = true } label: {
                        Image(uiImage: picture).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                            .overlay(alignment: .topLeading) { HeroTag(title: "Рендер").padding(10) }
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
                AIWaitCard(.render, stage: "Рисуем дом", place: .here)
            } else {
                // Без 3D‑модели картинка рисуется по словам — это другая работа со своей ценой.
                HouseAIButton(work: snapshotter == nil ? .picture : .render, verb: picture == nil ? "Сделать рендер" : "Сделать ещё раз") { launch in
                    Task { await launch.run { await draw() } }
                }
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
                let words = "A \(params.floors)-storey house \(CalculationEngine.format(params.length)) by \(CalculationEngine.format(params.width)) m. " + look.prompt(params)
                picture = try await store.pictureByDescription(words, requestKey: "house-words:\(attempt.uuidString.prefix(8)):" + AILaunch.mark([words]))
                attempt = UUID()
            }
            Haptics.success()
        } catch {
            if !(error is URLError) { attempt = UUID() }
            pictureError = error.localizedDescription
            HelperCenter.shared.noted(error, action: "Рендер")
        }
    }

}

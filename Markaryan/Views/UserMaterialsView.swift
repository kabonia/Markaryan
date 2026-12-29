import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CryptoKit

// MARK: - «Материалы»: свои образцы, мебель и 3D‑модели. Одно хранилище на всё: «Отделка» студии, «Примерить отделку»,
// «На моей стене» и рендеры берут отсюда. Добавляют — в `AddOwnSheet`.

/// Плитка «+ Свой материал» в рядах образцов.
struct AddUserMaterialTile: View {
    var size: CGFloat = 54
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: size, height: size)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            Text("Свой материал").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.center).frame(width: size + 12)
        }
        .accessibilityLabel("Добавить свой материал")
    }
}

/// Отпечаток снимка: то же фото ещё раз не узнаём заново и не платим.
func pictureMark(_ data: Data) -> String { SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined() }

/// Поправить сохранённый материал: название, для чего он, размер куска и цена. Новый добавляют в `AddOwnSheet`.
struct UserMaterialEditor: View {
    let editing: UserMaterial
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = UserMaterialStore.shared
    @State private var name = ""
    @State private var uses: Set<UserMaterial.Use> = []
    @State private var width = ""
    @State private var height = ""
    @State private var price = ""
    @State private var pack = ""
    @State private var loaded = false

    private func number(_ text: String) -> Double? { AddOwnSheet.number(text) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let image = UserMaterialFiles.image(editing.key) {
                        Color.clear.frame(height: 200).overlay { Image(uiImage: image).resizable().scaledToFill() }
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)).accessibilityHidden(true)
                    }
                    fields
                }
                .padding(20)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .maketPinned { PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }.maketDisabled(reason, dims: false) }
            .pageTitle("Изменить материал")
            .windowBar { dismiss() }
            .onAppear(perform: load)
        }
    }

    @ViewBuilder private var fields: some View {
        DesignBlock(title: "Название") { TextField("Плитка Kerama 30×60", text: $name).font(.headline).padding(14).fieldSurface() }
        DesignBlock(title: "Для чего", asks: uses.isEmpty) {
            FlowLayout(spacing: 8) {
                ForEach(UserMaterial.Use.allCases) { option in
                    let on = uses.contains(option)
                    GlassChip(option.title, icon: on ? "checkmark" : nil, selected: on) { if on { uses.remove(option) } else { uses.insert(option) } }
                }
            }
        }
        if editing.paint != true {
            DesignBlock(title: "Размер одного куска") {
                Text("Плитки, доски или повтора рисунка. В 3D он будет настоящим.").captionStyle()
                HStack(spacing: 12) { field("Ширина, см", $width); field("Высота, см", $height) }
            }
        }
        DesignBlock(title: "Цена", value: "по желанию") {
            HStack(spacing: 12) {
                field(String(format: "За м², %@".tr, CalculationEngine.currencySymbol), $price)
                field("В упаковке, м²", $pack)
            }
            Text("С ценой посчитаем, сколько нужно на комнату и во что обойдётся.").captionStyle()
        }
    }

    /// Подпись над полем видна всегда — и когда число уже вписано.
    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            TextField("0", text: text).keyboardType(.decimalPad).font(.headline).monospacedDigit().padding(.horizontal, 14).frame(minHeight: 50).fieldSurface()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title.tr))
    }

    private var reason: String? {
        if uses.isEmpty { return "Отметьте, для чего материал." }
        if editing.paint != true, (number(width) ?? 0) <= 0 || (number(height) ?? 0) <= 0 { return "Впишите размер куска." }
        return nil
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        name = editing.name
        uses = Set(editing.uses)
        width = UserMaterial.format(editing.widthCM)
        height = UserMaterial.format(editing.heightCM)
        price = editing.pricePerM2.map { UserMaterial.format($0) } ?? ""
        pack = editing.packM2.map { UserMaterial.format($0) } ?? ""
    }

    private func save() {
        guard reason == nil else { return }
        var item = editing
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { item.name = title }
        item.uses = UserMaterial.Use.allCases.filter { uses.contains($0) }
        item.widthCM = min(10_000, max(1, number(width) ?? item.widthCM))
        item.heightCM = min(10_000, max(1, number(height) ?? item.heightCM))
        item.pricePerM2 = number(price).flatMap { $0 > 0 ? min($0, 9_999_999) : nil }
        item.packM2 = number(pack).flatMap { $0 > 0 ? min(10_000, max(0.01, $0)) : nil }
        store.update(item)
        Haptics.success()
        dismiss()
    }
}

/// «Материалы»: свои образцы, своя мебель и 3D‑модели.
struct UserMaterialsView: View {
    @EnvironmentObject private var app: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var store = UserMaterialStore.shared
    @ObservedObject private var furniture = UserFurnitureStore.shared
    @State private var models: [ImportedModels.Meta] = []
    @State private var adding = false
    @State private var editing: UserMaterial?
    @State private var confirmModel: ImportedModels.Meta?
    /// Материал, который лежит в комнатах, удаляем после вопроса.
    @State private var confirmMaterial: UserMaterial?
    // Мебель по фото
    @State private var picked: PhotosPickerItem?
    @State private var asksPhoto = false
    @State private var showGallery = false
    @State private var showCamera = false
    @State private var shot: UIImage?
    @State private var recognizing: Date?
    @State private var photo: UIImage?
    /// Запуски, ответ на которые не дошёл, — по отпечатку снимка: повтор без второй оплаты.
    @State private var launches: [String: AILaunch] = [:]
    // Модель из файла
    @State private var showFiles = false
    @State private var importing: ModelDraft?
    /// Что поставить в комнату.
    @State private var placing: Placing?
    @State private var problem: String?

    private struct ModelDraft: Identifiable { let id = UUID(); let url: URL }
    private struct Placing: Identifiable { let id = UUID(); let piece: DesignFurniture }

    private var isEmpty: Bool { store.items.isEmpty && furniture.items.isEmpty && models.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let recognizing { AIWaitCard(.ownMaterial, stage: "Узнаём предмет", startedAt: recognizing, picture: photo) }
                if let problem { DesignFailureCard(text: problem) }
                if isEmpty {
                    MaketEmptyState(clip: "mats", title: "Ваши обои, пол и мебель в 3D",
                                    text: "Сфотографируйте образец и выберите размер: он встанет в комнату таким, какой он в жизни.")
                }
                if !store.items.isEmpty {
                    LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) { ForEach(store.items) { item in card(item) } }
                    MaketActionGroup {
                        PlaceRow(.tryFinish, "paintbrush", "Примерить отделку", "на фото или на своей стене", clip: "roller", last: true)
                    }
                }
                if !furniture.items.isEmpty || !models.isEmpty { SectionHeader("Мебель и модели").padding(.top, 8) }
                ForEach(furniture.items) { item in
                    pieceRow(url: item.photo.map { FurniturePhotos.folder.appendingPathComponent($0 + ".jpg") }, name: item.name,
                             size: Self.size(item.width, item.depth, item.height), place: { placing = Placing(piece: item.piece) }, delete: { remove(item) })
                }
                ForEach(models) { meta in
                    pieceRow(image: ImportedModels.thumbnail(meta.key), name: meta.name, size: Self.size(meta.width, meta.depth, meta.height),
                             place: { placing = Placing(piece: Self.piece(meta)) }, delete: { confirmModel = meta })
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Добавить своё", icon: "plus") { adding = true } }
        .pageTitle("Материалы").helperScreen("Материалы")
        .onAppear { store.adoptWallPhotos(); models = ImportedModels.all() }
        .sheet(isPresented: $adding) { AddOwnSheet(start: .any, saveOnly: true) { added($0) } }
        .sheet(item: $editing) { item in UserMaterialEditor(editing: item) }
        .photosPicker(isPresented: $showGallery, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in Task { await recognize(item) } }
        .confirmationDialog("Сфотографировать предмет", isPresented: $asksPhoto) {
            Button("Снять") { showCamera = true }
            Button("Из галереи") { showGallery = true }
        }
        .fullScreenCover(isPresented: $showCamera) { CameraCaptureView(image: $shot).ignoresSafeArea() }
        .onChange(of: shot) { _, image in
            guard let image, let data = image.jpegData(compressionQuality: 0.9) else { return }
            shot = nil
            Task { await recognize(image, mark: pictureMark(data)) }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in openFiles(result) }
        .sheet(item: $importing, onDismiss: { models = ImportedModels.all() }) { draft in
            NavigationStack { ModelImportSheet(url: draft.url) { meta in models = ImportedModels.all(); importing = nil; placing = Placing(piece: Self.piece(meta)) } }
        }
        .sheet(item: $placing) { item in RoomForPieceSheet(piece: item.piece) { plan in open(.studioRoom(plan)) } }
        .confirmationDialog(Text(verbatim: String(format: "Он лежит в комнатах: %lld. Там будет обычная отделка.".tr, confirmMaterial.map(rooms(with:)) ?? 0)),
                            isPresented: Binding(get: { confirmMaterial != nil }, set: { if !$0 { confirmMaterial = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let item = confirmMaterial { remove(item) }; confirmMaterial = nil }
        }
        .confirmationDialog("Удалить модель? В комнатах на её месте будет обычный предмет.", isPresented: Binding(get: { confirmModel != nil }, set: { if !$0 { confirmModel = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let meta = confirmModel { UndoCenter.shared.deleteOwnModel(meta) { withAnimation(.snappy) { models = ImportedModels.all() } } }
                confirmModel = nil
            }
        }
    }

    /// В скольких комнатах этот материал лежит на полу, на стенах или на мебели.
    private func rooms(with item: UserMaterial) -> Int {
        let plans = app.floorPlans + app.projectWorkspaces.filter { $0.id != app.activeProjectID }.flatMap(\.floorPlans)
        return plans.filter { plan in
            plan.proposals.contains { design in design.floor.pattern == item.key || design.walls.pattern == item.key || design.furniture.contains { $0.material == item.key } }
        }.count
    }

    // MARK: Карточки

    private func card(_ item: UserMaterial) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let image = UserMaterialFiles.image(item.key) { Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped() } else { Theme.panelRaised }
            }
            .frame(height: 130).frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            Text(item.name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
            Text(verbatim: [item.paint == true ? "краска".tr : item.sizeText, item.uses.map { $0.title.tr }.joined(separator: ", ")].joined(separator: " · "))
                .font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
            if let price = item.pricePerM2 { Text(verbatim: CalculationEngine.money(price) + " / " + "м²".tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink) }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button { Haptics.tap(); editing = item } label: {
                    ViewThatFits(in: .horizontal) {
                        Text("Изменить").lineLimit(1)
                        Image(systemName: "pencil").accessibilityLabel(Text("Изменить"))
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.horizontal, 6).frame(maxWidth: .infinity).frame(minHeight: 44).quietPlate()
                }
                Button { if rooms(with: item) > 0 { confirmMaterial = item } else { remove(item) } } label: {
                    Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).frame(width: 44, height: 44).quietPlate()
                }
                .accessibilityLabel(Text(verbatim: "Удалить".tr + ": " + item.name.tr))
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        .padding(10).frame(maxHeight: .infinity, alignment: .top).softCard()
    }

    private func pieceRow(image: UIImage? = nil, url: URL? = nil, name: String, size: String, place: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else if let url { LocalThumbnail(url: url, maxPixel: 180) } else { Image(systemName: "cube").font(.title3).foregroundStyle(Theme.muted) }
            }
            .frame(width: 60, height: 60).background(Theme.panelRaised).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: size).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            }
            Spacer(minLength: 6)
            Button("В комнату") { Haptics.tap(); place() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            Button { Haptics.tap(); delete() } label: { Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).frame(width: 44, height: 44) }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(Text(verbatim: "Удалить".tr + ": " + name.tr))
        }
        .padding(12).softCard()
    }

    private static func size(_ width: Double, _ depth: Double, _ height: Double) -> String {
        [width, depth, height].map { String(Int(($0 * 100).rounded())) }.joined(separator: " × ") + " " + "см".tr
    }

    private static func piece(_ meta: ImportedModels.Meta) -> DesignFurniture {
        var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth, rotation: 0, height: meta.height)
        piece.asset = meta.key
        switch meta.mount {
        case .wall: piece.elevation = max(0.05, 1.5 - meta.height / 2)
        case .ceiling: piece.elevation = max(0.05, 2.65 - meta.height)
        case .floor, .flat: break
        }
        return piece
    }

    // MARK: Действия

    private func added(_ result: OwnResult) {
        switch result {
        case .material(let item, _): UndoCenter.shared.saved(String(format: "«%@» — в «Отделке» студии".tr, item.name))
        case .paint(let paint): UndoCenter.shared.saved(String(format: "«%@» — в «Отделке» студии".tr, paint.name))
        case .piece(let piece): placing = Placing(piece: piece)
        case .photo: if PhotoSource.hasCamera { asksPhoto = true } else { showGallery = true }
        case .file: showFiles = true
        }
    }

    private func remove(_ item: UserMaterial) {
        guard let index = store.items.firstIndex(where: { $0.id == item.id }), let data = try? Data(contentsOf: UserMaterialFiles.imageURL(item.id)) else {
            store.delete(item.id)
            return
        }
        Haptics.tap()
        withAnimation(.snappy) { store.delete(item.id) }
        UndoCenter.shared.deleted(String(format: "«%@» удалён".tr, item.name.tr)) { withAnimation(.snappy) { store.restore(item, image: data, at: index) } }
    }

    private func remove(_ item: UserFurniture) {
        var index: Int?
        withAnimation(.snappy) { index = furniture.remove(item.id) }
        UndoCenter.shared.deleted(String(format: "«%@» удалён".tr, item.name.tr)) { withAnimation(.snappy) { furniture.restore(item, at: index ?? 0) } }
    }

    private func recognize(_ item: PhotosPickerItem?) async {
        guard let item, recognizing == nil else { return }
        picked = nil
        problem = nil
        guard let data = await item.seenByNika(), let image = PhotoQuality.downsample(data, maxPixel: 1600) ?? UIImage(data: data) else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        await recognize(image, mark: pictureMark(data))
    }

    private func recognize(_ image: UIImage, mark: String) async {
        guard recognizing == nil else { return }
        problem = nil
        // То же фото ещё раз — готовый ответ, без второй оплаты.
        if let known = furniture.found(mark) { placing = Placing(piece: known.piece); return }
        if let known = store.found(mark) { editing = known; return }
        guard !ExampleHouse.shared.stops(.ownMaterial) else { return }
        // Цена — та, что написана у этой кнопки: дороже сервер не спишет, а спросит.
        let launch = launches[mark] ?? AILaunch(.ownMaterial, price: BillingCenter.shared.price(.ownMaterial))
        launches[mark] = launch
        photo = image
        recognizing = Date()
        defer { recognizing = nil }
        do {
            let found = try await launch.run { try await MaterialRecognizer.identifyItem(image, room: "") }
            if found.isFinish {
                // На фото — отделка: ей место среди образцов.
                let order: [UserMaterial.Use] = found.use == "both" ? [.wall, .floor] : [found.use == "floor" ? .floor : .wall]
                guard var material = store.add(image: image, name: found.title, uses: order, width: found.tileWidthCM, height: found.tileHeightCM, price: nil) else {
                    problem = "Не хватает места на iPhone. Освободите немного и попробуйте ещё раз."
                    return
                }
                material.source = mark
                store.update(material)
            } else {
                placing = Placing(piece: furniture.add(found, source: mark).piece)
            }
            launches[mark] = nil
            Haptics.success()
        } catch {
            launches[mark] = launch.next(after: error)
            problem = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
        }
    }

    private func openFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, !urls.isEmpty else { return }
        problem = nil
        do {
            switch try ImportedModels.read(urls) {
            case .model(let url): importing = ModelDraft(url: url)
            case .image: problem = "Это картинка, а не 3D‑модель. Для неё — «Добавить своё» → «Мебель и свет»."
            }
        } catch { problem = error.localizedDescription }
    }
}

/// «В какую комнату?» — и предмет стоит в её дизайне.
private struct RoomForPieceSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    let piece: DesignFurniture
    let done: (UUID) -> Void

    var body: some View {
        let ready = store.floorPlans.filter { !$0.proposals.isEmpty }, rest = store.floorPlans.filter { $0.proposals.isEmpty }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "В какую комнату?")
                Text(verbatim: piece.name.tr).captionStyle()
                if store.floorPlans.isEmpty {
                    MaketEmptyState(clip: "scan", title: "Комнат пока нет", text: "Предмет сохранён в «Материалах». Добавьте комнату и поставьте его потом.",
                                    button: "Добавить комнату", icon: "plus") { dismiss(); open(.addRoom) }
                }
                if !ready.isEmpty {
                    MaketActionGroup {
                        ForEach(ready) { plan in
                            MaketActionRow(symbol: "square.split.bottomrightquarter", title: plan.name.tr, detail: Units.area(plan.area, digits: 1),
                                           separator: plan.id != ready.last?.id) {
                                store.placeFurniture(piece, in: plan.id)
                                Haptics.success()
                                dismiss()
                                done(plan.id)
                            }
                        }
                    }
                }
                if !rest.isEmpty {
                    SectionHeader("Сначала нужен дизайн")
                    MaketActionGroup {
                        ForEach(rest) { plan in
                            MaketActionRow(symbol: "wand.and.stars", title: plan.name.tr, detail: "сделать дизайн, потом поставить предмет", separator: plan.id != rest.last?.id) {
                                dismiss(); open(.room(plan.id, .design))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .screenBackground()
        .presentationDetents([.medium, .large])
    }
}

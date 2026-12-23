import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CryptoKit

// MARK: - «Материалы»: свои образцы, мебель по фото и 3D‑модели. Одно хранилище на всё: «Отделка» студии, «Примерить отделку»,
// «На моей стене» и рендеры берут отсюда.

/// Образец материала: картинка и подпись.
struct UserMaterialTile: View {
    let material: UserMaterial
    var selected = false
    var size: CGFloat = 54

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image = UserMaterialFiles.image(material.key) { Image(uiImage: image).resizable().scaledToFill() } else { Theme.panelRaised }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.accent : Theme.stroke, lineWidth: selected ? 3 : 1))
            .scaleEffect(selected ? 1.04 : 1)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selected)
            Text(material.name.tr).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.center).frame(width: size + 12)
        }
        .accessibilityLabel(material.name)
    }
}

/// Плитка «+ Свой материал» в рядах образцов.
struct AddUserMaterialTile: View {
    var size: CGFloat = 54
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "plus").font(.title3.weight(.bold)).foregroundStyle(Theme.accent)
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
private func pictureMark(_ data: Data) -> String { SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined() }

/// Свой материал: фото → название и размер → сохранить. По желанию название и размер узнаёт ИИ — и сразу сохраняет: за это
/// заплачено. `editing` — исправить сохранённый.
struct UserMaterialEditor: View {
    var use: UserMaterial.Use
    var editing: UserMaterial? = nil
    var onSaved: (UserMaterial) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = UserMaterialStore.shared
    @State private var image: UIImage?
    /// Фото новое — переписать картинку образца.
    @State private var replaced = false
    @State private var picked: PhotosPickerItem?
    @State private var showGallery = false
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var name = ""
    @State private var uses: Set<UserMaterial.Use> = []
    @State private var width = "30"
    @State private var height = "30"
    @State private var price = ""
    @State private var pack = ""
    @State private var paint = false
    @State private var mark: String?
    /// Уже лежит в «Материалах»: ИИ узнал и сохранил, или открыли исправить.
    @State private var saved: UserMaterial?
    @State private var recognizing: Date?
    @State private var problem: String?
    @State private var loaded = false

    private struct Preset: Hashable { let title: String; let w: Double; let h: Double }
    private var presets: [Preset] {
        var list: [Preset] = []
        if uses.contains(.floor) {
            list += [Preset(title: "Плитка 30×30", w: 30, h: 30), Preset(title: "Керамогранит 60×60", w: 60, h: 60),
                     Preset(title: "Ламинат 19×128", w: 19, h: 128), Preset(title: "Паркет 7×42", w: 7, h: 42)]
        }
        if uses.contains(.wall) {
            list += [Preset(title: "Плитка 20×30", w: 20, h: 30), Preset(title: "Плитка 30×60", w: 30, h: 60),
                     Preset(title: "Обои 53 см", w: 53, h: 53), Preset(title: "Панель 25×270", w: 25, h: 270)]
        }
        if uses.contains(.furniture) { list += [Preset(title: "Ткань 50×50", w: 50, h: 50), Preset(title: "Шпон 30×30", w: 30, h: 30)] }
        var seen = Set<Preset>()
        return list.filter { seen.insert($0).inserted }
    }

    private static let thing = "Это предмет, а не отделка: %@. Он уже сохранён в «Мебель и модели» — поставьте его в комнату оттуда."

    private func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let image { photo(image) } else { empty }
                    if let problem { DesignFailureCard(text: problem) }
                    if image != nil { fields }
                }
                .padding(20)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .maketPinned { bar }
            .navigationTitle((editing == nil ? "Свой материал" : "Изменить материал").tr).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { close() } } }
            .onAppear(perform: load)
            .photosPicker(isPresented: $showGallery, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in Task { await open(item) } }
            .onChange(of: cameraImage) { _, shot in
                guard let shot else { return }
                cameraImage = nil
                take(shot, data: shot.jpegData(compressionQuality: 0.9))
            }
            .fullScreenCover(isPresented: $showCamera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
        }
    }

    private var empty: some View {
        MaketEmptyState(clip: "mats", title: "Сфотографируйте образец",
                        text: "Плитку, обои, ламинат или ткань — прямо, при ровном свете, чтобы в кадре был только материал. Подойдёт и картинка с сайта магазина.")
    }

    private func photo(_ image: UIImage) -> some View {
        Group {
            if let recognizing {
                AIWaitCard(.ownMaterial, stage: "Узнаём материал", startedAt: recognizing, picture: image)
            } else {
                SourcePhotoCard(image: image, tag: "Ваш образец", camera: { showCamera = true }, gallery: { showGallery = true })
            }
        }
    }

    @ViewBuilder private var fields: some View {
        if saved == nil, recognizing == nil {
            Button { Haptics.tap(); Task { await recognize() } } label: {
                SecondaryActionLabel(title: "Узнать по фото".tr + " · " + MaketPrice.label(MaketPrice.credits(.ownMaterial)), icon: "sparkles")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            Text("ИИ впишет название и размер. Или впишите сами — бесплатно.").captionStyle()
        }
        DesignBlock(title: "Название") { TextField("Плитка Kerama 30×60", text: $name).font(.headline).padding(14).fieldSurface() }
        DesignBlock(title: "Для чего", asks: uses.isEmpty) {
            FlowLayout(spacing: 8) {
                ForEach(UserMaterial.Use.allCases) { option in
                    let on = uses.contains(option)
                    GlassChip(option.title, icon: on ? "checkmark" : nil, selected: on) { if on { uses.remove(option) } else { uses.insert(option) } }
                }
            }
        }
        if !paint {
            DesignBlock(title: "Размер одного куска") {
                Text("Плитки, доски или повтора рисунка. В 3D он будет настоящим.").captionStyle()
                FlowLayout(spacing: 8) {
                    ForEach(presets, id: \.self) { preset in
                        let on = number(width) == preset.w && number(height) == preset.h
                        GlassChip(preset.title, selected: on) { width = UserMaterial.format(preset.w); height = UserMaterial.format(preset.h) }
                    }
                }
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

    @ViewBuilder private var bar: some View {
        if image == nil {
            PhotoStartBar(title: "Сфотографировать", camera: { showCamera = true }, gallery: { showGallery = true })
        } else {
            PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }
                .maketDisabled(reason, dims: false)
                .disabled(recognizing != nil)
        }
    }

    private var reason: String? {
        if uses.isEmpty { return "Отметьте, для чего материал." }
        if !paint, (number(width) ?? 0) <= 0 || (number(height) ?? 0) <= 0 { return "Впишите размер куска." }
        return nil
    }

    // MARK: Действия

    private func load() {
        guard !loaded else { return }
        loaded = true
        uses = [use]
        if let editing { fill(editing) }
    }

    private func fill(_ item: UserMaterial) {
        saved = item
        image = UserMaterialFiles.image(item.key)
        name = item.name
        uses = Set(item.uses)
        width = UserMaterial.format(item.widthCM)
        height = UserMaterial.format(item.heightCM)
        price = item.pricePerM2.map { UserMaterial.format($0) } ?? ""
        pack = item.packM2.map { UserMaterial.format($0) } ?? ""
        paint = item.paint == true
        mark = item.source
    }

    private func open(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        picked = nil
        guard let data = try? await item.loadTransferable(type: Data.self), let loaded = PhotoQuality.downsample(data, maxPixel: 1600) ?? UIImage(data: data) else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        take(loaded, data: data)
    }

    private func take(_ shot: UIImage, data: Data?) {
        problem = nil
        let key = data.map(pictureMark)
        // Это фото уже узнавали: берём готовое, второй раз не платим.
        if editing == nil, let key, let known = store.found(key) { fill(known); return }
        image = UserMaterialStore.prepare(shot) ?? shot
        replaced = true
        mark = key
    }

    /// ИИ узнаёт материал — и он сразу в «Материалах»: закроют лист, а оплаченное останется.
    private func recognize() async {
        guard let image, recognizing == nil else { return }
        // Это фото уже узнали как предмет — он в «Мебель и модели», второй раз не платим.
        if let mark, let known = UserFurnitureStore.shared.found(mark) {
            problem = String(format: Self.thing.tr, known.name.tr)
            return
        }
        recognizing = Date()
        problem = nil
        defer { recognizing = nil }
        do {
            // Цена — та, что написана у этой кнопки: дороже сервер не спишет, а спросит.
            let launch = AILaunch(.ownMaterial, price: BillingCenter.shared.price(.ownMaterial))
            let found = try await launch.run { try await MaterialRecognizer.identifyItem(image, room: "") }
            guard found.isFinish || found.finish == "paint" else {
                UserFurnitureStore.shared.add(found, source: mark ?? UUID().uuidString)
                problem = String(format: Self.thing.tr, found.title.tr)
                return
            }
            let order: [UserMaterial.Use] = found.use == "both" ? [.wall, .floor] : [found.use == "floor" ? .floor : .wall]
            guard var item = store.add(image: image, name: found.title, uses: order, width: found.tileWidthCM, height: found.tileHeightCM, price: number(price)) else {
                problem = "Не хватает места на iPhone. Освободите немного и попробуйте ещё раз."
                return
            }
            item.source = mark
            item.paint = found.finish == "paint" ? true : nil
            store.update(item)
            fill(item)
            replaced = false
            Haptics.success()
            onSaved(item)
        } catch {
            problem = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
        }
    }

    private func save() {
        guard reason == nil, let image else { return }
        let order = UserMaterial.Use.allCases.filter { uses.contains($0) }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var item = saved ?? store.add(image: image, name: title, uses: order, width: number(width) ?? 30, height: number(height) ?? 30, price: number(price)) else {
            problem = "Не хватает места на iPhone. Освободите немного и попробуйте ещё раз."
            return
        }
        if !title.isEmpty { item.name = title }
        item.uses = order
        item.widthCM = min(10_000, max(1, number(width) ?? item.widthCM))
        item.heightCM = min(10_000, max(1, number(height) ?? item.heightCM))
        item.pricePerM2 = number(price).flatMap { $0 > 0 ? $0 : nil }
        item.packM2 = number(pack).flatMap { $0 > 0 ? $0 : nil }
        item.source = mark ?? item.source
        store.update(item, image: replaced ? image : nil)
        Haptics.success()
        onSaved(item)
        dismiss()
    }

    private func close() { dismiss() }
}

/// «Материалы»: свои образцы, своя мебель и 3D‑модели.
struct UserMaterialsView: View {
    @Environment(\.openPlace) private var open
    @ObservedObject private var store = UserMaterialStore.shared
    @ObservedObject private var furniture = UserFurnitureStore.shared
    @State private var models: [ImportedModels.Meta] = []
    @State private var adding = false
    @State private var editing: UserMaterial?
    @State private var confirmModel: ImportedModels.Meta?
    // Мебель по фото
    @State private var picked: PhotosPickerItem?
    @State private var showGallery = false
    @State private var recognizing: Date?
    @State private var photo: UIImage?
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
                    MaketEmptyState(clip: "mats", title: "Ваша плитка и ваш диван — в рендере",
                                    text: "Добавьте образец из магазина: он встанет в 3D в настоящем размере, а с ценой посчитаем, сколько купить.")
                }
                if !store.items.isEmpty {
                    LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) { ForEach(store.items) { item in card(item) } }
                    MaketActionGroup {
                        PlaceRow(.tryFinish, "paintbrush", "Примерить отделку", "на фото или на своей стене", clip: "roller", last: true)
                    }
                }
                SectionHeader("Мебель и модели").padding(.top, 8)
                MaketActionGroup {
                    MaketActionRow(symbol: "camera", title: "Мебель или светильник по фото", detail: "ИИ узнает предмет и его размер", priceKind: "material", separator: true, clip: "dphoto") { showGallery = true }
                    MaketActionRow(symbol: "cube", title: "3D‑модель из файла", detail: "USDZ, GLB, OBJ, STL или PLY — бесплатно", clip: "photo3d") { showFiles = true }
                }
                ForEach(furniture.items) { item in
                    pieceRow(image: item.photo.flatMap { UIImage(contentsOfFile: FurniturePhotos.folder.appendingPathComponent($0 + ".jpg").path) }, name: item.name,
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
        .maketPinned { PrimaryButton(title: "Добавить материал", icon: "plus") { adding = true } }
        .navigationTitle("Материалы").helperScreen("Материалы")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.adoptWallPhotos(); models = ImportedModels.all() }
        .sheet(isPresented: $adding) { UserMaterialEditor(use: .wall) }
        .sheet(item: $editing) { item in UserMaterialEditor(use: item.uses.first ?? .wall, editing: item) }
        .photosPicker(isPresented: $showGallery, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in Task { await recognize(item) } }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in openFiles(result) }
        .sheet(item: $importing, onDismiss: { models = ImportedModels.all() }) { draft in
            NavigationStack { ModelImportSheet(url: draft.url) { meta in models = ImportedModels.all(); importing = nil; placing = Placing(piece: Self.piece(meta)) } }
        }
        .sheet(item: $placing) { item in RoomForPieceSheet(piece: item.piece) { plan in open(.studioRoom(plan)) } }
        .confirmationDialog("Удалить модель? В комнатах на её месте будет обычный предмет.", isPresented: Binding(get: { confirmModel != nil }, set: { if !$0 { confirmModel = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let meta = confirmModel { UndoCenter.shared.deleteOwnModel(meta) { withAnimation(.snappy) { models = ImportedModels.all() } } }
                confirmModel = nil
            }
        }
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
            if let price = item.pricePerM2 { Text(verbatim: CalculationEngine.money(price) + " / " + "м²".tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink) }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button { Haptics.tap(); editing = item } label: {
                    Text("Изменить").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity).frame(minHeight: 44).quietPlate()
                }
                Button { remove(item) } label: {
                    Image(systemName: "trash").font(.subheadline.weight(.bold)).foregroundStyle(Theme.danger).frame(width: 44, height: 44).quietPlate()
                }
                .accessibilityLabel(Text(verbatim: "Удалить".tr + ": " + item.name.tr))
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        .padding(10).frame(maxHeight: .infinity, alignment: .top).softCard()
    }

    private func pieceRow(image: UIImage?, name: String, size: String, place: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "cube").font(.title3).foregroundStyle(Theme.muted) }
            }
            .frame(width: 60, height: 60).background(Theme.panelRaised).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: size).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            }
            Spacer(minLength: 6)
            Button("В комнату") { Haptics.tap(); place() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            Button { Haptics.tap(); delete() } label: { Image(systemName: "trash").font(.subheadline.weight(.bold)).foregroundStyle(Theme.danger).frame(width: 44, height: 44) }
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
        guard let data = try? await item.loadTransferable(type: Data.self), let image = PhotoQuality.downsample(data, maxPixel: 1600) ?? UIImage(data: data) else {
            problem = "Это фото не открылось. Выберите другое."
            return
        }
        let mark = pictureMark(data)
        // То же фото ещё раз — готовый ответ, без второй оплаты.
        if let known = furniture.found(mark) { placing = Placing(piece: known.piece); return }
        if let known = store.found(mark) { editing = known; return }
        photo = image
        recognizing = Date()
        defer { recognizing = nil }
        do {
            // Цена — та, что написана у этой кнопки: дороже сервер не спишет, а спросит.
            let launch = AILaunch(.ownMaterial, price: BillingCenter.shared.price(.ownMaterial))
            let found = try await launch.run { try await MaterialRecognizer.identifyItem(image, room: "") }
            Haptics.success()
            if found.isFinish {
                // На фото — отделка: ей место среди образцов.
                let order: [UserMaterial.Use] = found.use == "both" ? [.wall, .floor] : [found.use == "floor" ? .floor : .wall]
                if var material = store.add(image: image, name: found.title, uses: order, width: found.tileWidthCM, height: found.tileHeightCM, price: nil) {
                    material.source = mark
                    store.update(material)
                }
                problem = nil
            } else {
                placing = Placing(piece: furniture.add(found, source: mark).piece)
            }
        } catch {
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
            case .image: problem = "Это картинка, а не 3D‑модель. Для неё — «Мебель или светильник по фото»."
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

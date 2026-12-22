import SwiftUI
import PhotosUI

// MARK: - «Мои материалы»: библиотека образцов и добавление по шагам (фото → размер → готово).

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
            .overlay(alignment: .topTrailing) {
                Image(systemName: "person.crop.square.fill").font(.system(size: 11)).foregroundStyle(Theme.onAccent)
                    .padding(3).background(Theme.accentGradient, in: MaketPlate()).offset(x: 4, y: -4)
            }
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

/// Добавление материала: 1 — фото образца, 2 — название, для чего и размер одного куска, 3 — сохранить.
struct UserMaterialEditor: View {
    var use: UserMaterial.Use
    var onSaved: (UserMaterial) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = UserMaterialStore.shared
    @State private var image: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var name = ""
    @State private var uses: Set<UserMaterial.Use> = []
    @State private var width = "30"
    @State private var height = "30"
    @State private var price = ""
    @State private var failed = false
    @FocusState private var typing: Bool

    private struct Preset: Hashable { let title: String; let w: Double; let h: Double }
    private var presets: [Preset] {
        var list: [Preset] = []
        if uses.contains(.floor) {
            list += [Preset(title: "Плитка 30×30", w: 30, h: 30), Preset(title: "Керамогранит 60×60", w: 60, h: 60),
                     Preset(title: "Ламинат 19×128", w: 19, h: 128), Preset(title: "Паркет 7×42", w: 7, h: 42)]
        }
        if uses.contains(.wall) {
            list += [Preset(title: "Плитка 20×30", w: 20, h: 30), Preset(title: "Плитка 30×60", w: 30, h: 60),
                     Preset(title: "Обои: раппорт 53 см", w: 53, h: 53), Preset(title: "Панель 25×270", w: 25, h: 270)]
        }
        if uses.contains(.furniture) { list += [Preset(title: "Ткань: рисунок 50 см", w: 50, h: 50), Preset(title: "Шпон 30×30", w: 30, h: 30)] }
        var seen = Set<Preset>()
        return list.filter { seen.insert($0).inserted }
    }

    private func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    StepsBar(steps: ["Фото", "Размер", "Готово"], current: image == nil ? 0 : 1,
                             hint: image == nil ? "снимите образец прямо или выберите фото" : "назовите материал и укажите размер одного куска")
                    StepCard(number: 1, title: "Фото образца") {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFit()
                                .frame(maxWidth: 240).frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .shadow(color: Theme.raisedShadow, radius: 16, y: 10)
                                .transition(.scale(scale: 0.95).combined(with: .opacity))
                            Text("Возьмём квадрат из середины кадра.").font(.footnote).foregroundStyle(Theme.muted)
                        } else {
                            Text("Плитка, обои, ламинат, ткань — снимите прямо, при ровном свете, без бликов; в кадре — только материал. Подойдёт и картинка с сайта магазина.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        HStack(spacing: 10) {
                            PhotosPicker(selection: $picked, matching: .images) { SecondaryActionLabel(title: image == nil ? "Из фото" : "Другое фото", icon: "photo") }
                            Button { showCamera = true } label: { SecondaryActionLabel(title: "Камера", icon: "camera") }
                                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                        }
                        .buttonStyle(PremiumPressStyle())
                    }
                    if image != nil {
                        StepCard(number: 2, title: "Название и размер") {
                            TextField("Название, например «Плитка Kerama 30×60»", text: $name)
                                .focused($typing).padding(12).fieldSurface(14, focused: typing)
                            Text("Для чего").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            HStack(spacing: 8) {
                                ForEach(UserMaterial.Use.allCases) { option in
                                    let on = uses.contains(option)
                                    Button { Haptics.tap(); if on { uses.remove(option) } else { uses.insert(option) } } label: {
                                        Label(option.title.tr, systemImage: on ? "checkmark.circle.fill" : "circle").font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 12).padding(.vertical, 8)
                                            .background(on ? Theme.accentTint : Theme.panelRaised, in: MaketPlate())
                                            .overlay(MaketPlate().strokeBorder(on ? Theme.accent : .clear, lineWidth: 1.5))
                                            .contentTransition(.symbolEffect(.replace))
                                    }
                                    .buttonStyle(.pressScale).foregroundStyle(on ? Theme.accent : Theme.ink)
                                }
                            }
                            Text("Размер одного куска (плитки, доски) или повтора рисунка, см").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(presets, id: \.self) { preset in
                                        Button { width = UserMaterial.format(preset.w); height = UserMaterial.format(preset.h) } label: {
                                            Text(preset.title.tr).font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 7).tapArea(7, .vertical)
                                                .background(Theme.panelRaised, in: MaketPlate())
                                        }
                                        .buttonStyle(.pressScale).foregroundStyle(Theme.ink)
                                    }
                                }
                            }
                            HStack(spacing: 10) {
                                field("Ширина, см", $width)
                                Text("×").foregroundStyle(Theme.muted)
                                field("Высота, см", $height)
                            }
                            field("Цена за м², ₽ — по желанию", $price)
                            Text("С ценой приложение сразу посчитает, сколько материала нужно на комнату и сколько это стоит.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        if failed { Label("Не получилось сохранить фото — попробуйте другое.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                        PrimaryButton(title: "Сохранить материал", icon: "checkmark.circle") { save() }
                            .disabled(uses.isEmpty || (number(width) ?? 0) <= 0 || (number(height) ?? 0) <= 0)
                    }
                }
                .padding(20)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground(mesh: false)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: image != nil)
            .navigationTitle("Свой материал").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .onAppear { if uses.isEmpty { uses = [use] } }
            .onChange(of: picked) { _, item in
                Task {
                    if let data = try? await item?.loadTransferable(type: Data.self), let loaded = PhotoQuality.downsample(data, maxPixel: 1600) ?? UIImage(data: data) { image = UserMaterialStore.prepare(loaded) ?? loaded }
                }
            }
            .onChange(of: cameraImage) { _, shot in if let shot { image = UserMaterialStore.prepare(shot) ?? shot } }
            .fullScreenCover(isPresented: $showCamera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        TextField(title, text: text).keyboardType(.decimalPad).focused($typing)
            .padding(12).fieldSurface()
    }

    private func save() {
        guard let image, let w = number(width), let h = number(height) else { return }
        typing = false
        let order = UserMaterial.Use.allCases.filter { uses.contains($0) }
        guard let material = store.add(image: image, name: name, uses: order, width: w, height: h, price: number(price)) else { failed = true; return }
        Haptics.success()
        onSaved(material)
        dismiss()
    }
}

/// Библиотека: все свои материалы, добавить, удалить.
struct UserMaterialsView: View {
    /// Пустая библиотека: плитка, обои, ламинат, ткань — объёмными значками.
    private static let emptyTiles: [(String, IconPalette)] = [
        ("square.grid.3x3.fill", .amber), ("rectangle.split.3x1.fill", .pink), ("square.stack.3d.up.fill", .teal), ("sofa.fill", .violet),
    ]
    @ObservedObject private var store = UserMaterialStore.shared
    @State private var adding = false
    @State private var confirmDelete: UserMaterial?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StepsBar(steps: ["Добавьте образец", "Выберите в «Отделке»", "Смотрите в 3D"], current: store.items.isEmpty ? 0 : 1,
                         hint: store.items.isEmpty ? "сфотографируйте плитку, обои или ламинат" : "откройте комнату → «Отделка» или «Мебель» — ваши материалы там")
                PrimaryButton(title: "Добавить материал: фото или камера", icon: "plus.circle.fill") { adding = true }
                if store.items.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(Array(Self.emptyTiles.enumerated()), id: \.offset) { index, item in
                            GradientIconTile(item.0, palette: item.1, size: 56)
                                .frame(maxWidth: .infinity)
                                .appearStagger(index: index, step: 0.06)
                        }
                    }
                    .padding(.vertical, 8)
                    .accessibilityHidden(true)
                    InfoNote(text: "Свои материалы — это образцы, которые вы выбрали в магазине: плитка, обои, ламинат, ткань. Укажите размер куска — в 3D он будет настоящего размера; с ценой — посчитаем стоимость на комнату.")
                } else {
                    LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                        ForEach(Array(store.items.enumerated()), id: \.element.id) { index, material in
                            VStack(alignment: .leading, spacing: 6) {
                                Group {
                                    if let image = UserMaterialFiles.image(material.key) { Image(uiImage: image).resizable().scaledToFill() } else { Theme.panelRaised }
                                }
                                .frame(height: 150).frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                Text(material.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                                Text(material.sizeText + " · " + material.uses.map { $0.title.tr }.joined(separator: ", "))
                                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                                if let price = material.pricePerM2 {
                                    Text(CalculationEngine.money(price) + " / " + "м²".tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                                }
                            }
                            .padding(10)
                            .softCard(radius: Theme.Radius.card)
                            .appearStagger(index: index)
                            .contextMenu {
                                Button(role: .destructive) { confirmDelete = material } label: { Label("Удалить", systemImage: "trash") }
                            }
                        }
                    }
                    Text("Удерживайте образец, чтобы удалить.").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Мои материалы").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) { UserMaterialEditor(use: .wall) }
        .confirmationDialog("Удалить материал? В комнатах, где он выбран, будет обычная отделка.", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { if let material = confirmDelete { store.delete(material.id) }; confirmDelete = nil }
        }
    }
}

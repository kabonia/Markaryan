import SwiftUI
import UIKit
import PhotosUI

// MARK: - «Фото и файлы» объекта
// Все фото объекта в одном месте: по дням, с фильтрами «Все / Фото / Скрытые работы» и по комнатам. Фото скрытых работ
// привязаны к комнате и стене — по ним видно, где идут трассы. Снизу — «Снять» и «Добавить» (сразу с привязкой).

struct ObjectMediaView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum Filter: Hashable { case all, photos, hidden }

    @State private var filter: Filter = .all
    @State private var room: UUID?
    @State private var viewing: ProjectPhoto?
    @State private var pickerItem: PhotosPickerItem?
    @State private var camera = false
    @State private var cameraImage: UIImage?
    @State private var tagging: TaggedImage?
    @State private var export = false

    private var all: [ProjectPhoto] { store.projectPhotos }
    private var shown: [ProjectPhoto] {
        all.filter { photo in
            let kind: Bool
            switch filter {
            case .all: kind = true
            case .photos: kind = photo.hidden != true
            case .hidden: kind = photo.hidden == true
            }
            return kind && (room == nil || photo.roomID == room)
        }
    }

    struct Day: Identifiable {
        let id: Date
        let photos: [ProjectPhoto]
    }

    /// По дням, свежие сверху.
    private var days: [Day] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: shown) { calendar.startOfDay(for: $0.createdAt) }
        return groups.keys.sorted(by: >).map { key in Day(id: key, photos: (groups[key] ?? []).sorted { $0.createdAt > $1.createdAt }) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MaketTopBar(title: "Фото и файлы".tr, subtitle: store.projectDisplayName + " · \(all.count)",
                            trailingSymbol: "square.and.arrow.up", back: { dismiss() }) {
                    Button { export = true } label: { Label("Экспорт и отправка", systemImage: "square.and.arrow.up") }
                }
                filters
                roomMenu
                if shown.isEmpty {
                    emptyState
                }
                ForEach(days) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(dayTitle(group.id, photos: group.photos)).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 6)
                            Text(roomsLine(group.photos)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        MaketPhotoGrid(photos: group.photos) { viewing = $0 }
                    }
                }
                documents
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 110)
            .readableWidth()
        }
        .background { Theme.background.ignoresSafeArea() }
        .overlay(alignment: .bottom) {
            HStack(alignment: .bottom) {
                addBar
                Spacer(minLength: 8)
                NikaOrbButton().padding(.bottom, 12)
            }
            .padding(.horizontal, 16)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Фото и файлы")
        .sheet(item: $viewing) { MaketPhotoViewer(photo: $0) }
        .sheet(isPresented: $export) { ExportSendSheet(planID: nil) }
        .sheet(isPresented: $camera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
        .sheet(item: $tagging) { item in
            MaketPhotoTagSheet(image: item.image, room: room, hidden: filter == .hidden)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: cameraImage) { _, image in
            guard let image else { return }
            cameraImage = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { tagging = TaggedImage(image) }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { tagging = TaggedImage(image) }
                pickerItem = nil
            }
        }
    }

    private var filters: some View {
        let hidden = all.filter { $0.hidden == true }.count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Все", count: all.count, on: filter == .all) { filter = .all }
                chip("Фото", count: all.count - hidden, on: filter == .photos) { filter = .photos }
                chip("Скрытые работы", count: hidden, on: filter == .hidden) { filter = .hidden }
            }
            .padding(.vertical, 4)
        }
    }

    private func chip(_ title: String, count: Int, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { action() } } label: {
            HStack(spacing: 6) {
                if on { Image(systemName: "checkmark").font(.footnote.weight(.heavy)) }
                Text(title.tr).font(.subheadline.weight(.bold))
                Text(verbatim: "\(count)").font(.subheadline).opacity(0.6)
            }
            .foregroundStyle(on ? Theme.onSelectedChip : Theme.ink)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(on ? Theme.selectedChip : Theme.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var roomMenu: some View {
        Menu {
            Button("Все комнаты") { room = nil }
            ForEach(store.floorPlans) { plan in
                Button(plan.name.tr) { room = plan.id }
            }
        } label: {
            HStack(spacing: 6) {
                Text(room.flatMap { id in store.floorPlans.first { $0.id == id }?.name.tr } ?? "Все комнаты".tr)
                    .font(.headline).foregroundStyle(Theme.ink)
                Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            MaketIcon(asset: "i3d_photo_diary", symbol: "camera", size: 84)
            Text((filter == .hidden ? "Скрытых работ пока нет" : "Пока нет фото").tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
            Text("Снимайте трассы, гидроизоляцию и армирование до закрытия — с привязкой к комнате и стене.")
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .softCard(radius: 26)
    }

    private var documents: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Документы").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
            Button { export = true } label: {
                MaketRow(asset: "i3d_docs", symbol: "doc.text", title: "Экспорт и отправка".tr,
                         subtitle: "Смета, чертежи, план DXF, 3D‑модель, акт скрытых работ".tr) {
                    Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 14).softCard(radius: 22)
            }
            .buttonStyle(PremiumCardPressStyle())
        }
    }

    private var addBar: some View {
        HStack(spacing: 6) {
            Button { camera = true } label: {
                Label("Снять", systemImage: "camera").font(.headline).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 22).frame(minHeight: 52)
                    .background(Theme.accentGradient, in: Capsule())
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Добавить", systemImage: "plus").font(.headline).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 22).frame(minHeight: 52)
            }
        }
        .padding(6)
        .background(Theme.panel, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
        .shadow(color: Theme.raisedShadow, radius: 16, x: 0, y: 8)
        .padding(.bottom, 12)
    }

    private func dayTitle(_ day: Date, photos: [ProjectPhoto]) -> String {
        let date = Calendar.current.isDateInToday(day) ? "Сегодня".tr + " · " + day.formatted(.dateTime.day().month(.abbreviated))
            : day.formatted(.dateTime.day().month(.abbreviated))
        return photos.allSatisfy({ $0.hidden == true }) ? date + " · " + "до закрытия стен".tr : date
    }

    private func roomsLine(_ photos: [ProjectPhoto]) -> String {
        let ids = Array(Set(photos.compactMap(\.roomID)))
        let names = ids.compactMap { id in store.floorPlans.first { $0.id == id }?.name.tr.lowercased() }
        return names.prefix(3).joined(separator: ", ")
    }

    struct TaggedImage: Identifiable {
        let id = UUID()
        let image: UIImage
        init(_ image: UIImage) { self.image = image }
    }
}

/// Сетка фото: три в ряд; у скрытых работ — стена или «Пол», у остальных — подпись коротко.
struct MaketPhotoGrid: View {
    @EnvironmentObject private var store: AppStore
    let photos: [ProjectPhoto]
    var open: (ProjectPhoto) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(photos) { photo in
                Button { open(photo) } label: {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 500) }
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(alignment: .bottomLeading) { tag(photo) }
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityLabel(Text(photo.caption.isEmpty ? "Фото".tr : photo.caption))
            }
        }
    }

    @ViewBuilder private func tag(_ photo: ProjectPhoto) -> some View {
        if photo.hidden == true {
            Label(photo.wall.map(MaketWalls.title) ?? "Пол".tr, systemImage: "square.3.layers.3d")
                .font(.caption.weight(.bold)).foregroundStyle(Color.white)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Theme.heroShade, in: Capsule())
                .padding(6)
        } else if photo.caption.hasPrefix("Визуализация") || photo.caption.hasPrefix("Дизайн по фото") {
            Text("Сделано ИИ").font(.caption.weight(.bold)).foregroundStyle(Color.white)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Theme.assistant, in: Capsule())
                .padding(6)
        }
    }
}

/// Фото комнаты (экран комнаты): сетка и «Добавить» сразу с привязкой к этой комнате.
struct RoomPhotoGrid: View {
    @EnvironmentObject private var store: AppStore
    let planID: UUID
    @State private var viewing: ProjectPhoto?
    @State private var pickerItem: PhotosPickerItem?
    @State private var tagging: UIImage?

    var body: some View {
        let photos = store.projectPhotos.filter { $0.roomID == planID }
        VStack(alignment: .leading, spacing: 12) {
            if photos.isEmpty {
                Text("Фото этой комнаты пока нет. Снимите скрытые работы до закрытия — с привязкой к стене.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            } else {
                MaketPhotoGrid(photos: photos) { viewing = $0 }
            }
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Добавить фото комнаты", systemImage: "plus").font(.headline).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.panelRaised, in: Capsule())
            }
        }
        .sheet(item: $viewing) { MaketPhotoViewer(photo: $0) }
        .sheet(isPresented: Binding(get: { tagging != nil }, set: { if !$0 { tagging = nil } })) {
            if let tagging {
                MaketPhotoTagSheet(image: tagging, room: planID, hidden: false).presentationDetents([.medium, .large])
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { tagging = image }
                pickerItem = nil
            }
        }
    }
}

/// Куда привязать новое фото: комната, стена, «скрытые работы», подпись.
struct MaketPhotoTagSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    @State var room: UUID?
    @State var hidden: Bool
    @State private var wall: Int?
    @State private var caption = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Image(uiImage: image).resizable().scaledToFill().frame(height: 160).frame(maxWidth: .infinity).clipped()
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    TextField("Подпись, например: трассы за раковиной", text: $caption)
                    Picker("Комната", selection: $room) {
                        Text("Весь объект").tag(UUID?.none)
                        ForEach(store.floorPlans) { plan in Text(plan.name.tr).tag(Optional(plan.id)) }
                    }
                    if let plan = room.flatMap({ id in store.floorPlans.first { $0.id == id } }) {
                        Picker("Стена", selection: $wall) {
                            Text("Комната целиком").tag(Int?.none)
                            ForEach(Array(MaketWalls.sides(plan).enumerated()), id: \.offset) { index, side in
                                Text(MaketWalls.title(index) + " · " + Units.length(side.length)).tag(Optional(index))
                            }
                        }
                    }
                    Toggle("Скрытые работы (до закрытия)", isOn: $hidden).tint(Theme.accent)
                }
            }
            .scrollContentBackground(.hidden)
            .background { Theme.background.ignoresSafeArea() }
            .navigationTitle(Text("Куда привязать фото"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        if (try? store.addProjectPhoto(image, caption: caption, roomID: room, wall: room == nil ? nil : wall,
                                                       hidden: hidden ? true : nil)) != nil { Haptics.success() }
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Просмотр фото: картинка, где снято, перепривязка, поделиться, удалить.
struct MaketPhotoViewer: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let photo: ProjectPhoto
    @State private var room: UUID?
    @State private var wall: Int?
    @State private var hidden = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 1600)
                        .frame(height: 320).frame(maxWidth: .infinity).clipped()
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    if !photo.caption.isEmpty { Text(photo.caption).foregroundStyle(Theme.ink) }
                    Text(photo.createdAt.formatted(date: .long, time: .shortened)).foregroundStyle(Theme.muted)
                }
                Section {
                    Picker("Комната", selection: $room) {
                        Text("Весь объект").tag(UUID?.none)
                        ForEach(store.floorPlans) { plan in Text(plan.name.tr).tag(Optional(plan.id)) }
                    }
                    if let plan = room.flatMap({ id in store.floorPlans.first { $0.id == id } }) {
                        Picker("Стена", selection: $wall) {
                            Text("Комната целиком").tag(Int?.none)
                            ForEach(Array(MaketWalls.sides(plan).enumerated()), id: \.offset) { index, side in
                                Text(MaketWalls.title(index) + " · " + Units.length(side.length)).tag(Optional(index))
                            }
                        }
                    }
                    Toggle("Скрытые работы (до закрытия)", isOn: $hidden).tint(Theme.accent)
                } header: {
                    Text("Где снято")
                }
                Section {
                    if let url = store.projectPhotoURL(photo) {
                        ShareLink(item: url) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить фото", systemImage: "trash") }
                }
            }
            .scrollContentBackground(.hidden)
            .background { Theme.background.ignoresSafeArea() }
            .navigationTitle(Text("Фото"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        store.updateProjectPhoto(photo.id, roomID: room, wall: room == nil ? nil : wall, hidden: hidden ? true : nil)
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Удалить фото из дневника?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let index = store.projectPhotos.firstIndex(where: { $0.id == photo.id }) {
                        store.deleteProjectPhotos(at: IndexSet(integer: index))
                    }
                    dismiss()
                }
            }
        }
        .onAppear {
            room = photo.roomID
            wall = photo.wall
            hidden = photo.hidden == true
        }
    }
}

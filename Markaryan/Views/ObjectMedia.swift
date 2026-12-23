import SwiftUI
import UIKit

// MARK: - Детали экрана файлов: плитки и строки, скрытые работы по стенам, «Куда привязать фото», фото комнаты
// Сам экран — FilesView.swift.

/// Вещи одного дня или одной комнаты: картинки — плитками по три, прогулки — во всю ширину, остальное — строками.
struct FileGroup<Actions: View>: View {
    let entries: [FileEntry]
    /// Чьё — в списке «Все»; nil — и так понятно.
    let ownerName: ((FileEntry) -> String)?
    /// Режим «Выбрать»: отмеченные; nil — обычный список.
    let selected: Set<String>?
    let open: (FileEntry) -> Void
    @ViewBuilder let actions: (FileEntry) -> Actions

    @Environment(\.dynamicTypeSize) private var type

    private var tiles: [FileEntry] { entries.filter { $0.shelf != .checks && $0.kind != .walk && ($0.preview != nil || $0.isVideo) } }
    private var walks: [FileEntry] { entries.filter { $0.kind == .walk } }
    private var rows: [FileEntry] { entries.filter { $0.shelf == .checks || ($0.kind != .walk && $0.preview == nil && !$0.isVideo) } }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: type.isAccessibilitySize ? 2 : 3) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(walks) { entry in wide(entry) }
            if !tiles.isEmpty {
                LazyVGrid(columns: columns, spacing: 8) { ForEach(tiles) { entry in tile(entry) } }
            }
            if !rows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(rows) { entry in row(entry, last: entry.id == rows.last?.id) }
                }
                .padding(.horizontal, 14).padding(.vertical, 2)
                .softCard()
            }
        }
    }

    // MARK: Плитка

    private func tile(_ entry: FileEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { open(entry) } label: { face(entry) }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityLabel(Text(verbatim: spoken(entry)))
                .accessibilityAddTraits(isOn(entry) ? .isSelected : [])
                .overlay(alignment: .topTrailing) { corner(entry, onPicture: true) }
                .contextMenu { if selected == nil { actions(entry) } }
            if let ownerName {
                Text(verbatim: ownerName(entry)).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1).accessibilityHidden(true)
            }
        }
    }

    private func face(_ entry: FileEntry) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { picture(entry, pixel: 500) }
            .overlay { if entry.isVideo { FilePlayMark() } }
            .overlay(alignment: .bottomLeading) { tag(entry).padding(6) }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay { frame(entry) }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }

    @ViewBuilder private func picture(_ entry: FileEntry, pixel: CGFloat) -> some View {
        if entry.preview == nil, entry.isVideo, let url = entry.file { VideoThumbnail(url: url) } else { LocalThumbnail(url: entry.preview, maxPixel: pixel) }
    }

    @ViewBuilder private func tag(_ entry: FileEntry) -> some View {
        if entry.kind == .hidden {
            MaketTag(entry.note.isEmpty ? "Скрытые работы" : entry.note, kind: .photo)
        } else if entry.ai, !entry.isVideo {
            MaketTag("Сделано ИИ", kind: .photo)
        }
    }

    @ViewBuilder private func frame(_ entry: FileEntry) -> some View {
        if isOn(entry) { RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.fill, lineWidth: 4) }
    }

    private func isOn(_ entry: FileEntry) -> Bool { selected?.contains(entry.id) == true }

    /// «Ещё» видно на каждой вещи; в режиме «Выбрать» на том же месте — отметка.
    @ViewBuilder private func corner(_ entry: FileEntry, onPicture: Bool) -> some View {
        if selected != nil {
            Image(systemName: isOn(entry) ? "checkmark.circle.fill" : "circle")
                .font(.title2.weight(.bold))
                .foregroundStyle(isOn(entry) ? Theme.onAccent : onPicture ? Theme.onScene : Theme.muted, isOn(entry) ? Theme.fill : Theme.darkGlass)
                .frame(width: 44, height: 44)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            Menu { actions(entry) } label: {
                Image(systemName: "ellipsis").font(.subheadline.weight(.black))
                    .foregroundStyle(onPicture ? Theme.onScene : Theme.ink)
                    .frame(width: 30, height: 30)
                    .background { if onPicture { Circle().fill(Theme.darkGlass) } }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + entry.title))
        }
    }

    // MARK: Прогулка

    private func wide(_ entry: FileEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open(entry) } label: {
                Color.clear
                    .frame(height: 190).frame(maxWidth: .infinity)
                    .overlay { picture(entry, pixel: 1000) }
                    .overlay { FilePlayMark(large: true) }
                    .clipped()
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityLabel(Text(verbatim: spoken(entry)))
            .overlay(alignment: .topTrailing) { if selected != nil { corner(entry, onPicture: true) } }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.title).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(verbatim: about(entry)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
                if selected == nil { corner(entry, onPicture: false) }
            }
            .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 10)
            .accessibilityElement(children: .combine)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softCard()
        .overlay { if isOn(entry) { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.fill, lineWidth: 4) } }
    }

    // MARK: Строка

    private func row(_ entry: FileEntry, last: Bool) -> some View {
        HStack(spacing: 6) {
            Button { open(entry) } label: {
                HStack(spacing: 12) {
                    if entry.preview != nil {
                        LocalThumbnail(url: entry.preview, maxPixel: 200).frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        GradientIconTile(entry.shelf.symbol, size: 52)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: entry.title).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(2)
                        Text(verbatim: about(entry)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(3)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10).frame(minHeight: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityLabel(Text(verbatim: spoken(entry)))
            corner(entry, onPicture: false)
        }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 64) } }
    }

    // MARK: Слова

    private func about(_ entry: FileEntry) -> String {
        var parts = [entry.note]
        if entry.date > Date(timeIntervalSince1970: 0) { parts.append(entry.date.formatted(date: .abbreviated, time: .omitted)) }
        if let ownerName { parts.append(ownerName(entry)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func spoken(_ entry: FileEntry) -> String { [entry.title, about(entry)].filter { !$0.isEmpty }.joined(separator: ", ") }
}

/// ▶ на ролике.
struct FilePlayMark: View {
    var large = false
    var body: some View {
        Image(systemName: "play.fill").font(large ? .title2 : .headline).foregroundStyle(Theme.onAccent)
            .frame(width: large ? 60 : 40, height: large ? 60 : 40)
            .background(Theme.fill, in: Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - «Скрытые работы» по стенам

/// По комнатам и стенам; у каких стен нет фото — видно сразу, и можно доснять: снимок ляжет на эту стену.
struct HiddenWorkRooms: View {
    let plans: [FloorPlan]
    let entries: [FileEntry]
    /// Снимки без комнаты — только когда смотрят весь объект.
    let showLoose: Bool
    let shoot: (UUID, Int) -> Void
    let show: (FileEntry) -> Void
    @EnvironmentObject private var store: AppStore

    private func photo(_ entry: FileEntry) -> ProjectPhoto? { entry.photo.flatMap { id in store.projectPhotos.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(plans) { plan in room(plan) }
            let known = Set(store.floorPlans.map(\.id))
            let loose = entries.filter { entry in entry.room.map { !known.contains($0) } ?? true }
            if !loose.isEmpty, showLoose {
                SectionHeader("Без комнаты", inCard: true)
                grid(loose)
            }
        }
    }

    private func room(_ plan: FloorPlan) -> some View {
        let sides = MaketWalls.sides(plan)
        let photos = entries.filter { $0.room == plan.id }
        let walls = Dictionary(grouping: photos) { photo($0)?.wall ?? -1 }
        let missing = sides.indices.filter { walls[$0] == nil }
        // Номер стены, которой у комнаты нет (фото перенесли, комнату пересняли), — со всей комнатой.
        let whole = photos.filter { entry in !sides.indices.contains(photo(entry)?.wall ?? -1) }
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(plan.name.tr, note: String(format: "%lld фото".tr, photos.count), inCard: true)
            if let first = missing.first { reminder(plan, missing, first) }
            VStack(spacing: 0) {
                ForEach(Array(sides.indices), id: \.self) { index in wall(plan, index, walls[index] ?? [], last: index == sides.count - 1 && whole.isEmpty) }
                if !whole.isEmpty { grid(whole).padding(.vertical, 12) }
            }
            .padding(.horizontal, 14).padding(.vertical, 2)
            .softCard()
        }
    }

    private func reminder(_ plan: FloorPlan, _ missing: [Int], _ first: Int) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "Снимите стены: %@".tr, missing.map(MaketWalls.letter).joined(separator: ", "))).font(.cardTitle).foregroundStyle(Theme.ink)
                Text("трубы и кабель — пока их видно").font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            MaketButton(title: "Снять", primary: false) { shoot(plan.id, first) }
        }
        .padding(14)
        .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private func wall(_ plan: FloorPlan, _ index: Int, _ photos: [FileEntry], last: Bool) -> some View {
        PlaceLink(place: .wall(plan.id, index)) {
            HStack(spacing: 12) {
                Text(MaketWalls.letter(index)).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    .frame(width: 40, height: 40)
                    .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(MaketWalls.title(index)).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(photos.isEmpty ? "нет фото".tr : String(format: "%lld фото".tr, photos.count))
                        .font(.subheadline).foregroundStyle(photos.isEmpty ? Theme.warning : Theme.muted)
                }
                Spacer(minLength: 6)
                HStack(spacing: -8) {
                    ForEach(photos.prefix(2)) { entry in
                        LocalThumbnail(url: entry.preview, maxPixel: 200).frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.panel, lineWidth: 2))
                    }
                }
                Image(systemName: "chevron.right").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.faint)
            }
            .padding(.vertical, 9).frame(minHeight: 60)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 52) } }
        }
    }

    private func grid(_ list: [FileEntry]) -> some View { MaketPhotoGrid(photos: list.compactMap(photo)) { picked in if let entry = list.first(where: { $0.photo == picked.id }) { show(entry) } } }
}

/// Сетка фото: три в ряд; у скрытых работ — стена или «Пол», у картинок ИИ — пометка.
struct MaketPhotoGrid: View {
    @EnvironmentObject private var store: AppStore
    let photos: [ProjectPhoto]
    /// Режим «Выбрать»: отмеченные фото; nil — обычный просмотр.
    var selected: Set<UUID>? = nil
    var open: (ProjectPhoto) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(photos) { photo in
                Button { open(photo) } label: { face(photo) }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .accessibilityLabel(Text(photo.caption.isEmpty ? "Фото".tr : photo.caption))
            }
        }
    }

    private func face(_ photo: ProjectPhoto) -> some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 500) }
            .overlay(alignment: .bottomLeading) { tag(photo).padding(6) }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if let selected {
                    let on = selected.contains(photo.id)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2.weight(.bold))
                        .foregroundStyle(on ? Theme.onAccent : Theme.onScene, on ? Theme.fill : Theme.darkGlass)
                        .padding(8)
                }
            }
    }

    @ViewBuilder private func tag(_ photo: ProjectPhoto) -> some View {
        if photo.hidden == true {
            MaketTag(photo.wall.map(MaketWalls.title) ?? "Пол", kind: .photo)
        } else if photo.madeByAI {
            MaketTag("Сделано ИИ", kind: .photo)
        }
    }
}

// MARK: - Фото комнаты

/// Комната → «Фото»: снимки и рендеры этой комнаты и «Снять», «Из галереи» — сразу с привязкой к ней.
struct RoomPhotoGrid: View {
    @EnvironmentObject private var store: AppStore
    let planID: UUID
    @StateObject private var files = FilesCenter()
    @State private var cover: FileCover?
    @State private var source: PhotoSource?
    @State private var adding: PhotoBatch?

    var body: some View {
        let list = FilesLibrary.sorted(FilesLibrary.list(files.entries, scope: .all, room: planID)).filter { $0.preview != nil && $0.shelf != .checks }
        VStack(alignment: .leading, spacing: 12) {
            if list.isEmpty, files.loaded {
                MaketEmptyState(symbol: "camera", title: "Фото пока нет", text: "Снимите комнату до ремонта и стены до закрытия: потом будет видно, где трубы и провода.")
            } else {
                FileGroup(entries: list, ownerName: nil, selected: nil, open: { show($0, in: list) }) { entry in
                    Button(role: .destructive) { files.remove(entry) } label: { Label("Удалить", systemImage: "trash") }
                }
            }
            MaketButtonRow {
                if PhotoSource.hasCamera { MaketButton(title: "Снять", icon: "camera", primary: false) { source = .camera } }
                MaketButton(title: "Из галереи", icon: "photo", primary: false) { source = .gallery }
            }
        }
        .task { files.load(store) }
        .photoSource($source, limit: 10) { adding = PhotoBatch(photos: $0, spot: PhotoSpot(room: planID)) }
        .sheet(item: $adding) { PhotoTagSheet(batch: $0) }
        .fullScreenCover(item: $cover) { FileCoverView(cover: $0, files: files) }
    }

    private func show(_ entry: FileEntry, in list: [FileEntry]) {
        if let photo = entry.photo, entry.kind == .photo || entry.kind == .hidden {
            cover = .photo(photo, list.filter { $0.kind == .photo || $0.kind == .hidden }.compactMap(\.photo))
        } else {
            cover = entry.kind == .presentation ? .entry(entry) : .files(entry.id, FileCover.pictures(list, with: entry))
        }
    }
}

// MARK: - Куда привязать новое фото

struct PhotoSpot: Equatable {
    var room: UUID?
    var wall: Int?
    var hidden = false
}

/// Только что снятые или выбранные: одна подпись и одно место на все.
struct PhotoBatch: Identifiable {
    let id = UUID()
    let photos: [PickedPhoto]
    var spot = PhotoSpot()
}

/// Комната, стена, «скрытые работы», подпись и когда снято — если этого не знает сам снимок.
struct PhotoTagSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let batch: PhotoBatch
    @State private var room: UUID?
    @State private var wall: Int?
    @State private var hidden: Bool
    @State private var caption = ""
    @State private var date = Date()
    /// Дату выбрал человек; не трогал — она остаётся неизвестной («добавлено …»).
    @State private var dated = false
    @State private var saving = false

    init(batch: PhotoBatch) {
        self.batch = batch
        _room = State(initialValue: batch.spot.room)
        _wall = State(initialValue: batch.spot.wall)
        _hidden = State(initialValue: batch.spot.hidden)
    }

    private var undated: Bool { batch.photos.contains { $0.takenAt == nil } }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section { preview.listRowInsets(EdgeInsets()) }
                Section {
                    TextField("Подпись, например: трассы за раковиной", text: $caption)
                    PhotoPlaceFields(room: $room, wall: $wall, hidden: $hidden)
                }
                if undated {
                    Section {
                        DatePicker("Когда снято", selection: Binding(get: { date }, set: { date = $0; dated = true }), in: ...Date(), displayedComponents: .date)
                    } footer: {
                        Text("В снимке даты нет. Снято раньше — поставьте день: он попадёт в список и в акт.")
                    }
                }
            }
            .maketPinned { PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }.disabled(saving) }
            .navigationTitle(batch.photos.count > 1 ? Text(verbatim: String(format: "%lld фото".tr, batch.photos.count)) : Text("Куда привязать фото"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(!caption.isEmpty)
    }

    @ViewBuilder private var preview: some View {
        if batch.photos.count == 1, let photo = batch.photos.first {
            Image(uiImage: photo.image).resizable().scaledToFill().frame(height: 170).frame(maxWidth: .infinity).clipped()
                .accessibilityLabel(Text("Фото"))
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(batch.photos) { photo in
                        Image(uiImage: photo.image).resizable().scaledToFill().frame(width: 110, height: 110)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(12)
            }
            .accessibilityLabel(Text(verbatim: String(format: "%lld фото".tr, batch.photos.count)))
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        do {
            for photo in batch.photos {
                try store.addProjectPhoto(photo.image, caption: caption, roomID: room, wall: room == nil ? nil : wall, hidden: hidden ? true : nil,
                                          takenAt: photo.takenAt ?? (dated ? date : nil))
            }
            Haptics.success()
            dismiss()
        } catch {
            saving = false
            HelperCenter.shared.failed(error, action: "Фото")
        }
    }
}

/// Одно готовое фото — тем же листом.
struct MaketPhotoTagSheet: View {
    let image: UIImage
    let room: UUID?
    /// Снимали со страницы стены — она уже отмечена.
    var wall: Int? = nil
    let hidden: Bool
    var body: some View {
        PhotoTagSheet(batch: PhotoBatch(photos: [PickedPhoto(image: image, takenAt: Date())], spot: PhotoSpot(room: room, wall: wall, hidden: hidden)))
    }
}

import SwiftUI
import UIKit
import PhotosUI

// MARK: - «Фото и файлы» объекта
// Все фото объекта в одном месте: по дням, с фильтрами «Все / Документы / Фото / Скрытые работы / Как станет» и по комнатам. Фото скрытых работ
// привязаны к комнате и стене — по ним видно, где идут трассы. Снизу — «Снять» и «Добавить» (сразу с привязкой).

struct ObjectMediaView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum Filter: Hashable { case all, photos, hidden, after, docs }

    @State private var filter: Filter = .all

    /// `filter` — с какого фильтра открыть (с главной «Документы» — сразу документы).
    init(filter: Filter = .all) { _filter = State(initialValue: filter) }
    @State private var room: UUID?
    @State private var viewing: ProjectPhoto?
    @State private var pickerItem: PhotosPickerItem?
    @State private var camera = false
    @State private var cameraImage: UIImage?
    @State private var tagging: TaggedImage?
    /// Лист «Выгрузка»: что отметить сразу; nil — лист закрыт.
    @State private var export: Set<ExportSendSheet.Format>? = nil
    /// Просмотр листов чертежей объекта.
    @State private var drawings: DrawingRequest? = nil
    /// Картинка «как станет», открытая крупно.
    @State private var lookShown: Look? = nil
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var looks: [Look] = []

    struct Look: Identifiable {
        let id: UUID
        let image: UIImage
    }
    @State private var openedWall: WallRef?

    struct WallRef: Identifiable, Hashable {
        let plan: UUID
        let wall: Int
        var id: String { plan.uuidString + "-\(wall)" }
    }

    /// Картинки ИИ: визуализации и дизайн по фото.
    static func isAI(_ photo: ProjectPhoto) -> Bool {
        ["Визуализация", "Дизайн по фото", "Рендер HD", "Черновик", "Фасад и участок", "Примерка отделки"].contains {
            photo.caption.hasPrefix($0) || photo.caption.hasPrefix($0.tr)
        }
    }

    private var all: [ProjectPhoto] { store.projectPhotos }
    private var shown: [ProjectPhoto] {
        all.filter { photo in
            let kind: Bool
            switch filter {
            case .all: kind = true
            case .photos: kind = photo.hidden != true && !Self.isAI(photo)
            case .hidden: kind = photo.hidden == true
            case .after: kind = Self.isAI(photo)
            case .docs: kind = false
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
                // Справа — прямой вход в «Выгрузку» с подписью: пункт один, прятать его в меню незачем.
                MaketTopBar(title: "Фото и файлы".tr, subtitle: store.projectDisplayName + " · \(all.count)",
                            trailingSymbol: "arrow.down.doc", trailingCaption: "Выгрузка",
                            trailingAction: { export = [.smeta, .act] }, back: { dismiss() }) {
                    EmptyView()
                }
                filters
                if filter == .hidden {
                    MWNote(text: "Скрытые работы — трубы, провода и гидроизоляция, которые потом закроют плиткой и штукатуркой. Снимите их, пока видно.".tr,
                           symbol: "info.circle")
                }
                HStack {
                    roomMenu
                    Spacer()
                    if filter != .docs && filter != .hidden {
                        Button {
                            Haptics.selection()
                            withAnimation(.snappy) { selecting.toggle(); selected = [] }
                        } label: {
                            Text(selecting ? "Отмена" : "Выбрать").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 14).frame(minHeight: 36)
                                .background(Theme.accentTint, in: MaketPlate())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                    }
                }
                if filter == .hidden {
                    hiddenByRoom
                }
                if filter == .after && !looks.isEmpty {
                    afterLooks
                }
                if shown.isEmpty && filter != .docs && filter != .hidden && !(filter == .after && !looks.isEmpty) {
                    emptyState
                }
                if filter != .hidden { ForEach(days) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(dayTitle(group.id, photos: group.photos)).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 6)
                            Text(roomsLine(group.photos)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        MaketPhotoGrid(photos: group.photos, selected: selecting ? selected : nil) { photo in
                            if selecting {
                                Haptics.selection()
                                if selected.contains(photo.id) { selected.remove(photo.id) } else { selected.insert(photo.id) }
                            } else {
                                viewing = photo
                            }
                        }
                    }
                } }
                if filter == .all || filter == .docs { documents }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 110)
            .readableWidth()
        }
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            HStack(alignment: .bottom) {
                if selecting { selectBar } else { addBar }
                Spacer(minLength: 8)
                NikaOrbButton().padding(.bottom, 12)
            }
            .padding(.horizontal, 16)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Фото и файлы")
        .sheet(item: $viewing) { MaketPhotoViewer(photo: $0) }
        .sheet(item: $lookShown) { look in
            MaketImageViewer(image: look.image, title: store.floorPlans.first(where: { $0.id == look.id })?.name.tr ?? "Как станет".tr)
        }
        .fullScreenCover(item: $drawings) { request in
            DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering)
        }
        .navigationDestination(item: $openedWall) { ref in WallUnderTileView(planID: ref.plan, wall: ref.wall) }
        .task {
            var found: [Look] = []
            for plan in store.floorPlans {
                if let image = RoomLookStore.load(plan.id) { found.append(Look(id: plan.id, image: image)) }
            }
            looks = found
        }
        .sheet(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } })) {
            ExportSendSheet(planID: nil, formats: export ?? [.smeta, .act])
        }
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
        let ai = all.filter { Self.isAI($0) }.count
        let plain = all.filter { $0.hidden != true && !Self.isAI($0) }.count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // «Документы» — вторым: иначе чип уезжает за край экрана и выгрузку не видно.
                chip("Все", count: all.count, on: filter == .all) { filter = .all }
                chip("Документы", count: DocKind.allCases.count, on: filter == .docs) { filter = .docs }
                chip("Фото", count: plain, on: filter == .photos) { filter = .photos }
                chip("Скрытые работы", count: hidden, on: filter == .hidden) { filter = .hidden }
                chip("Как станет", count: ai + looks.count, on: filter == .after) { filter = .after }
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
            .background(on ? Theme.selectedChip : Theme.panel, in: MaketPlate())
            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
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
            MaketIcon(asset: "i3d_photo_diary", symbol: filter == .after ? "wand.and.stars" : "camera", size: 84)
            Text(emptyTitle.tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text(emptyText.tr)
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .softCard(radius: 26)
    }

    /// Пустой экран — по фильтру (русские ключи).
    private var emptyTitle: String {
        switch filter {
        case .hidden: return "Скрытых работ пока нет"
        case .after: return "Картинок «как станет» пока нет"
        default: return "Пока нет фото"
        }
    }

    private var emptyText: String {
        switch filter {
        case .hidden: return "Снимайте трубы, провода и гидроизоляцию, пока их не закрыли, — с привязкой к комнате и стене."
        case .after: return "Сделайте дизайн комнаты — картинки появятся здесь."
        default: return "Снимайте ход работ кнопкой «Снять» внизу — фото лягут по дням и комнатам."
        }
    }

    /// Документы объекта: собираются из данных сразу. «Чертежи» открывают просмотр листов, остальные — лист «Выгрузка»
    /// с этим документом, уже отмеченным.
    enum DocKind: CaseIterable {
        case estimate, drawings, dxf, act

        var badge: String {
            switch self {
            case .estimate, .drawings, .act: return "PDF"
            case .dxf: return "DXF"
            }
        }

        /// Русские ключи.
        var title: String {
            switch self {
            case .estimate: return "Смета"
            case .drawings: return "Чертежи"
            case .dxf: return "Чертёж для AutoCAD (DXF)"
            case .act: return "Акт скрытых работ"
            }
        }
    }

    private var documents: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Документы").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Spacer()
                Text(String(format: "%lld · все".tr, DocKind.allCases.count)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(DocKind.allCases, id: \.self) { kind in
                    let noRooms = kind != .estimate && kind != .act && store.floorPlans.isEmpty
                    Button { open(kind) } label: {
                        HStack(spacing: 10) {
                            Text(verbatim: kind.badge).font(.footnote.weight(.heavy)).foregroundStyle(Theme.accent)
                                .frame(width: 38, height: 44)
                                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind.title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                                    .lineLimit(2).minimumScaleFactor(0.85)
                                Text(docNote(kind, noRooms: noRooms).tr).font(.footnote).foregroundStyle(Theme.muted)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .disabled(noRooms)
                    .opacity(noRooms ? 0.5 : 1)
                }
            }
            Button { export = [.smeta, .act] } label: {
                MaketRow(asset: "i3d_docs", symbol: "arrow.down.doc", title: "Выгрузка".tr,
                         subtitle: "чертежи, смета, 3D‑модель, акт — себе или мастеру".tr) {
                    Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 14).softCard(radius: 22)
            }
            .buttonStyle(PremiumCardPressStyle())
        }
    }

    /// Плитка документа: «Чертежи» — просмотр листов, остальное — «Выгрузка» с одним отмеченным документом.
    private func open(_ kind: DocKind) {
        switch kind {
        case .drawings: drawings = DrawingRequest.forObject(store)
        case .estimate: export = [.smeta]
        case .dxf: export = [.dxf]
        case .act: export = [.act]
        }
    }

    /// Строка под названием документа: что будет по нажатию или почему недоступно (русский ключ).
    private func docNote(_ kind: DocKind, noRooms: Bool) -> String {
        if noRooms { return "появятся, когда будет хотя бы одна комната" }
        return kind == .drawings ? "посмотреть и распечатать" : "нажмите — сохранить или отправить"
    }

    /// «Как станет»: картинки комнат из 3D‑студии (сделаны ИИ); нажатие — крупно, с увеличением и «Поделиться».
    private var afterLooks: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(looks) { look in
                Button { Haptics.tap(); lookShown = look } label: { lookTile(look) }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .accessibilityLabel(Text(store.floorPlans.first(where: { $0.id == look.id })?.name.tr ?? "Как станет".tr))
                    .accessibilityHint(Text("Открыть крупно"))
            }
        }
    }

    private func lookTile(_ look: Look) -> some View {
        Color.clear
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay { Image(uiImage: look.image).resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 6) {
                    Text("Сделано ИИ").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Theme.fill, in: MaketPlate())
                    if let name = store.floorPlans.first(where: { $0.id == look.id })?.name {
                        Text(name.tr).font(.footnote.weight(.bold)).foregroundStyle(Color.white)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Theme.heroShade, in: MaketPlate())
                    }
                }
                .padding(6)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// «Скрытые работы»: по комнатам и стенам; у каких стен нет фото — видно сразу, и можно доснять.
    private var hiddenByRoom: some View {
        let plans = store.floorPlans.filter { room == nil || $0.id == room }
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(plans) { plan in
                let sides = MaketWalls.sides(plan)
                let photos = all.filter { $0.hidden == true && $0.roomID == plan.id }
                let missing = sides.indices.filter { index in !photos.contains { $0.wall == index } }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(plan.name.tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(String(format: "%lld фото".tr, photos.count)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    if !missing.isEmpty && !sides.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: "camera").font(.headline).foregroundStyle(Theme.warning)
                                .frame(width: 40, height: 40).background(Theme.warning.opacity(0.14), in: MaketPlate())
                            VStack(alignment: .leading, spacing: 1) {
                                Text(String(format: "Снимите стены: %@".tr, missing.map(MaketWalls.letter).joined(separator: ", ")))
                                    .font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text("трубы и кабель — пока их видно").font(.footnote).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 4)
                            Button { if let first = missing.first { openedWall = WallRef(plan: plan.id, wall: first) } } label: {
                                Text("Снять").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                                    .padding(.horizontal, 14).frame(minHeight: 44)
                                    .background(Theme.fill, in: MaketPlate())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.95))
                        }
                        .padding(12)
                        .background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(sides.indices), id: \.self) { index in
                            let wallPhotos = photos.filter { $0.wall == index }
                            Button { openedWall = WallRef(plan: plan.id, wall: index) } label: {
                                HStack(spacing: 12) {
                                    Text(MaketWalls.letter(index)).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                                        .frame(width: 34, height: 34)
                                        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(MaketWalls.title(index)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                                        Text(wallPhotos.isEmpty ? "нет фото".tr : String(format: "%lld фото".tr, wallPhotos.count))
                                            .font(.footnote).foregroundStyle(wallPhotos.isEmpty ? Theme.warning : Theme.muted)
                                    }
                                    Spacer(minLength: 6)
                                    HStack(spacing: -8) {
                                        ForEach(wallPhotos.prefix(2)) { photo in
                                            LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 200)
                                                .frame(width: 30, height: 30)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.panel, lineWidth: 2))
                                        }
                                    }
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        // Номер стены, которой у комнаты нет (фото перенесли из другой комнаты), — показываем со всей комнатой.
                        let floor = photos.filter { photo in photo.wall.map { !sides.indices.contains($0) } ?? true }
                        if !floor.isEmpty {
                            MaketPhotoGrid(photos: floor) { viewing = $0 }.padding(12)
                        }
                    }
                    .padding(.vertical, 4)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
            }
            let known = Set(store.floorPlans.map(\.id))
            let loose = all.filter { photo in photo.hidden == true && (photo.roomID.map { !known.contains($0) } ?? true) }
            if !loose.isEmpty && room == nil {
                Text("Без комнаты").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                MaketPhotoGrid(photos: loose) { viewing = $0 }
            }
            if plans.isEmpty && loose.isEmpty { emptyState }
        }
    }

    private var selectBar: some View {
        let urls = all.filter { selected.contains($0.id) }.compactMap { store.projectPhotoURL($0) }
        return HStack(spacing: 6) {
            ShareLink(items: urls) {
                Label(String(format: "Поделиться · %lld".tr, urls.count), systemImage: "square.and.arrow.up")
                    .font(.headline).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 22).frame(minHeight: 52)
                    .background(Theme.accentGradient, in: MaketPlate())
            }
            .disabled(urls.isEmpty)
            Button { withAnimation(.snappy) { selecting = false; selected = [] } } label: {
                Text("Отмена").font(.headline).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 22).frame(minHeight: 52)
            }
        }
        .padding(6)
        .glassPanel(in: MaketPlate(), chip: true)
        .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
        .shadow(color: Theme.raisedShadow, radius: 16, x: 0, y: 8)
        .padding(.bottom, 12)
    }

    private var addBar: some View {
        HStack(spacing: 6) {
            Button { camera = true } label: {
                Label("Снять", systemImage: "camera").font(.headline).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 22).frame(minHeight: 52)
                    .background(Theme.accentGradient, in: MaketPlate())
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Добавить", systemImage: "plus").font(.headline).foregroundStyle(Theme.ink)
                    .padding(.horizontal, filter == .hidden ? 12 : 22).frame(minHeight: 52)
            }
            if filter == .hidden {
                Button { export = [.act] } label: {
                    Label("Акт · PDF", systemImage: "doc.text").font(.headline).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(minHeight: 52)
                }
            }
        }
        .padding(6)
        .glassPanel(in: MaketPlate(), chip: true)
        .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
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
    /// Режим «Выбрать»: отмеченные фото; nil — обычный просмотр.
    var selected: Set<UUID>? = nil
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
                        .overlay(alignment: .topTrailing) {
                            if let selected {
                                let on = selected.contains(photo.id)
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(on ? Theme.fill : Color.white)
                                    .background(Circle().fill(on ? Theme.photoTag : Theme.heroShade))
                                    .padding(6)
                            }
                        }
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityLabel(Text(photo.caption.isEmpty ? "Фото".tr : photo.caption))
            }
        }
    }

    @ViewBuilder private func tag(_ photo: ProjectPhoto) -> some View {
        if photo.hidden == true {
            Label(photo.wall.map(MaketWalls.title) ?? "Пол".tr, systemImage: "square.3.layers.3d")
                .font(.footnote.weight(.bold)).foregroundStyle(Color.white)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Theme.heroShade, in: MaketPlate())
                .padding(6)
        } else if ObjectMediaView.isAI(photo) {
            Text("Сделано ИИ").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Theme.fill, in: MaketPlate())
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
                    .background(Theme.panelRaised, in: MaketPlate())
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
                    Toggle("Скрытые работы — снято до закрытия стен", isOn: $hidden)
                }
            }
            .scrollContentBackground(.hidden)
            .background { MeshBackground() }
            // Стена — номер в своей комнате: сменили комнату — стену выбирают заново.
            .onChange(of: room) { _, _ in wall = nil }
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
    @State private var openWall = false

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
                    if photo.roomID != nil, let index = photo.wall {
                        Button { openWall = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "square.3.layers.3d").foregroundStyle(Theme.ink)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(String(format: "%@ в макете".tr, MaketWalls.title(index))).foregroundStyle(Theme.ink)
                                    Text("где трубы и где можно сверлить").font(.footnote).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    }
                }
                Section {
                    HStack(spacing: 0) {
                        if let url = store.projectPhotoURL(photo) {
                            ShareLink(item: url) { action("square.and.arrow.up", "Поделиться") }
                                .buttonStyle(.plain)
                        }
                        // Подпись — что сделает нажатие, а не состояние: «спрятать фото» здесь не при чём.
                        Button { hidden.toggle(); Haptics.selection() } label: {
                            action(hidden ? "minus.circle" : "square.3.layers.3d", hidden ? "Убрать из скрытых" : "В скрытые работы")
                        }
                        .buttonStyle(.plain)
                        Button { confirmDelete = true } label: { action("trash", "Удалить") }
                            .buttonStyle(.plain)
                    }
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
                    Toggle("Скрытые работы — снято до закрытия стен", isOn: $hidden)
                } header: {
                    Text("Где снято")
                }
            }
            .scrollContentBackground(.hidden)
            .background { MeshBackground() }
            .navigationTitle(Text("Фото"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $openWall) {
                if let room = photo.roomID, let index = photo.wall { WallUnderTileView(planID: room, wall: index) }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        saveIfChanged()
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
        // Сменили комнату — номер стены прежней комнаты к новой не относится.
        .onChange(of: room) { _, now in wall = now == photo.roomID ? photo.wall : nil }
        // Закрыли лист смахиванием — привязка всё равно сохраняется, как по «Готово».
        .onDisappear { saveIfChanged() }
    }

    /// Пишет комнату, стену и «скрытые работы», только если они изменились и фото не удалено.
    private func saveIfChanged() {
        guard let current = store.projectPhotos.first(where: { $0.id == photo.id }) else { return }
        let newWall: Int? = room == nil ? nil : wall
        let newHidden: Bool? = hidden ? true : nil
        let oldHidden: Bool? = current.hidden == true ? true : nil
        guard current.roomID != room || current.wall != newWall || oldHidden != newHidden else { return }
        store.updateProjectPhoto(photo.id, roomID: room, wall: newWall, hidden: newHidden)
    }

    private func action(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
    }
}

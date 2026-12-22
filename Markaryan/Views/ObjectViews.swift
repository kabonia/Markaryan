import SwiftUI

/// Выбор объекта: «Сохранить в объект» из любого места; можно сразу создать новый.
struct ObjectPickerSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    var current: UUID? = nil
    /// Что сохраняем: обмер дома подсказывает объект «Дом».
    var linkKind: ObjectLinks.Kind? = nil
    let onPick: (UUID) -> Void
    @State private var newName = ""

    var body: some View {
        List {
            if linkKind == .houseScan {
                Section {
                    HStack(spacing: 12) {
                        GradientIconTile(ProjectKind.house.symbolFill, palette: ProjectKind.house.palette, size: 34)
                        Text("Макет дома — создать объект «Дом»?").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        Button("Создать") {
                            let id = store.addObject(name: "Дом", kind: .house)
                            onPick(id); Haptics.success(); dismiss()
                        }
                        .font(.subheadline.weight(.bold))
                    }
                }
            }
            Section {
                HStack {
                    TextField("Новый объект, например «Дача»", text: $newName)
                    Button("Создать") {
                        let id = store.addObject(name: newName, kind: linkKind == .houseScan ? .house : nil)
                        onPick(id); Haptics.success(); dismiss()
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if !store.objects.isEmpty {
                Section("Мои объекты") {
                    ForEach(store.objects) { object in
                        Button {
                            onPick(object.id); Haptics.success(); dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                GradientIconTile(object.kind.symbolFill, palette: object.id == current ? object.kind.palette : .slate, size: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((object.passport.name.isEmpty || object.passport.name == "Мой объект") ? "Мой объект".tr : object.passport.name).foregroundStyle(Theme.ink)
                                    HStack(spacing: 6) {
                                        ObjectKindBadge(kind: object.kind)
                                        if !object.passport.address.isEmpty { Text(object.passport.address).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                                    }
                                }
                                Spacer()
                                if object.id == current { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.accent) }
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { MeshBackground() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
    }
}

/// Кнопка «В объект» / «В объекте «Дача»» для результата вне плана комнаты.
struct SaveToObjectButton: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    let kind: ObjectLinks.Kind
    let id: String
    let title: String
    var subtitle: String? = nil
    @State private var picking = false

    var body: some View {
        let current = links.object(of: kind, id: id)
        Button { picking = true } label: {
            SecondaryActionLabel(title: store.objectName(current).map { String(format: "В объекте «%@»".tr, $0) } ?? "Сохранить в объект", icon: current == nil ? "folder.badge.plus" : "folder.fill")
        }
        .buttonStyle(PremiumPressStyle())
        .sheet(isPresented: $picking) {
            NavigationStack {
                ObjectPickerSheet(title: "В какой объект", current: current, linkKind: kind) { object in
                    links.link(kind, id: id, to: object, title: title, subtitle: subtitle)
                    // Обмер дома в объекте с распознанным типом — пересчитать (выбор человека не трогаем).
                    if object == store.activeProjectID { store.scheduleKindRefresh() }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear {
            links.autoLink(kind, id: id, title: title, subtitle: subtitle, store: store)
            if kind == .houseScan { store.scheduleKindRefresh() }
        }
    }
}

/// На главной: где сейчас сохраняется работа — в объекте или «без объекта»; переключение одним нажатием.
struct ObjectContextChip: View {
    @EnvironmentObject private var store: AppStore
    @State private var newObject = false
    @State private var newName = ""

    var body: some View {
        Menu {
            Button { store.workWithoutObject() } label: {
                Label("Без объекта", systemImage: store.inObject ? "tray" : "checkmark")
            }
            ForEach(store.objects) { object in
                Button { store.selectProject(object.id) } label: {
                    Label((object.passport.name.isEmpty || object.passport.name == "Мой объект") ? "Мой объект".tr : object.passport.name,
                          systemImage: object.id == store.activeProjectID ? "checkmark" : "building.2")
                }
            }
            Divider()
            Button { newObject = true } label: { Label("Новый объект", systemImage: "plus") }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: store.inObject ? "building.2.fill" : "tray.fill").font(.caption)
                Text(store.inObject ? store.projectDisplayName : "Без объекта".tr).font(.caption.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(store.inObject ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(store.inObject ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panel), in: Capsule())
            .overlay(Capsule().strokeBorder(store.inObject ? Color.white.opacity(0.3) : Theme.hairline, lineWidth: 1))
            .shadow(color: store.inObject ? Theme.accent.opacity(0.25) : Theme.cardShadow, radius: 8, y: 4)
        }
        .accessibilityLabel(store.inObject ? "Объект: \(store.projectDisplayName)" : "Работа без объекта")
        .alert("Новый объект", isPresented: $newObject) {
            TextField("Например, дача", text: $newName)
            Button("Создать") { store.createProject(name: newName, address: ""); newName = "" }
            Button("Отмена", role: .cancel) { newName = "" }
        } message: { Text("Всё, что вы сделаете дальше, сохранится в этот объект.") }
    }
}

/// В объекте: всё, что к нему добавлено — обмеры дома, сметы, расчёты, картинки. Долгое нажатие — убрать из объекта.
struct ObjectLinkedItems: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @State private var openedScan: HouseScanUploader.Remote?
    @State private var loadingScan = false
    @State private var scanProblem: String?

    var body: some View {
        if let object = store.activeProjectID, store.inObject, links.count(in: object) > 0 {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Добавлено в объект")
                ForEach(ObjectLinks.Kind.allCases, id: \.self) { kind in
                    let items = links.items(in: object, kind: kind)
                    if !items.isEmpty {
                        Text(kind.title.tr).font(.captionMedium).foregroundStyle(Theme.muted).padding(.top, 4).padding(.leading, 2)
                        ForEach(items) { item in row(item, kind: kind) }
                    }
                }
            }
            .alert("Обмер не открылся", isPresented: Binding(get: { scanProblem != nil }, set: { if !$0 { scanProblem = nil } })) {
                Button("Понятно", role: .cancel) {}
            } message: { Text(verbatim: scanProblem ?? "") }
            .sheet(item: $openedScan) { scan in
                NavigationStack {
                    HouseResultView(scan: scan)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { openedScan = nil } } }
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: ObjectLinks.Link, kind: ObjectLinks.Kind) -> some View {
        let label = AppTabRow(icon: kind.icon, title: item.title, subtitle: item.subtitle ?? item.addedAt.formatted(date: .abbreviated, time: .omitted))
        Group {
            switch kind {
            case .calculation:
                if let calc = store.calculations.first(where: { $0.id.uuidString == item.itemID }) {
                    NavigationLink { SavedCalculationView(item: calc) } label: { label }
                } else { label }
            case .houseScan:
                Button { Task { await openScan(item.itemID) } } label: { label.overlay(alignment: .trailing) { if loadingScan { ProgressView().padding(.trailing, 40) } } }
            case .docEstimate:
                NavigationLink { DocEstimateResultLoader(id: item.itemID) } label: { label }
            case .picture:
                if let image = ObjectPictures.load(item.itemID) {
                    NavigationLink { RenderResultView(image: image, title: item.title) } label: { label }
                } else { label }
            case .photoScan:
                if let scan = PhotoScanStore.item(item.itemID) {
                    NavigationLink { PhotoModelView(item: scan) } label: { label }
                } else { label }
            }
        }
        .buttonStyle(PremiumCardPressStyle())
        .contextMenu {
            Button(role: .destructive) { links.unlink(kind, id: item.itemID) } label: { Label("Убрать из объекта", systemImage: "folder.badge.minus") }
        }
    }

    private func openScan(_ id: String) async {
        guard !loadingScan else { return }
        loadingScan = true
        defer { loadingScan = false }
        guard let uploader = HouseScanUploader(), let list = try? await uploader.list() else {
            scanProblem = "Обмер хранится на сервере, а связи нет. Проверьте интернет и нажмите ещё раз.".tr
            return
        }
        guard let scan = list.first(where: { $0.id == id }) else {
            scanProblem = "Этого обмера на сервере больше нет. Убрать его из объекта — долгое нажатие.".tr
            return
        }
        guard scan.result != nil else {
            scanProblem = "Макет дома ещё не готов — откройте чуть позже.".tr
            return
        }
        openedScan = scan
    }
}

/// Картинки, сохранённые в объект (визуализации комнат и домов).
enum ObjectPictures {
    private static func url(_ id: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("ObjectPictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(id).jpg")
    }
    static func save(_ image: UIImage) -> String {
        let id = UUID().uuidString
        if let url = url(id), let data = image.jpegData(compressionQuality: 0.85) { try? data.write(to: url) }
        return id
    }
    static func load(_ id: String) -> UIImage? { url(id).flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init(data:)) }
}

/// «Сохранить картинку в объект»: копия в телефоне + ссылка в объекте.
struct SavePictureToObjectButton: View {
    @EnvironmentObject private var store: AppStore
    let image: UIImage
    let title: String
    @State private var picking = false
    @State private var savedTo: String?

    var body: some View {
        Button { picking = true } label: {
            SecondaryActionLabel(title: savedTo.map { String(format: "Сохранено в «%@»".tr, $0) } ?? "Сохранить картинку в объект", icon: savedTo == nil ? "folder.badge.plus" : "checkmark")
        }
        .buttonStyle(PremiumPressStyle())
        .sheet(isPresented: $picking) {
            NavigationStack {
                ObjectPickerSheet(title: "В какой объект") { object in
                    let id = ObjectPictures.save(image)
                    ObjectLinks.shared.link(.picture, id: id, to: object, title: title)
                    savedTo = store.objectName(object)
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

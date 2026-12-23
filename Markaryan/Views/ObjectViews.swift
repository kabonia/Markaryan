import SwiftUI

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

/// В объекте: всё, что к нему добавлено — обмеры дома, сметы, расчёты, картинки. Долгое нажатие — убрать из объекта.
struct ObjectLinkedItems: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared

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
                // Дом лежит на iPhone: открывается сразу и без связи, а нет его — страница сама скажет, что нажать.
                PlaceLink(place: .house(item.itemID)) { label }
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

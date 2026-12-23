import SwiftUI

// MARK: - Архив объектов

/// Архив объектов на этом iPhone: убранные объекты не мешают в списке, их можно вернуть или удалить насовсем.
@MainActor final class MaketObjectArchive: ObservableObject {
    static let shared = MaketObjectArchive()
    private static let key = "maket.archivedObjects"

    @Published private(set) var ids: Set<UUID>

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        ids = Set(raw.compactMap(UUID.init(uuidString:)))
    }

    func contains(_ id: UUID) -> Bool { ids.contains(id) }

    func archive(_ id: UUID) { ids.insert(id); save() }
    func restore(_ id: UUID) { ids.remove(id); save() }

    private func save() { UserDefaults.standard.set(ids.map(\.uuidString).sorted(), forKey: Self.key) }
}

/// Шаг «Моих объектов»: убранные объекты. «Вернуть» на виду, «Удалить» — в «Ещё».
struct MaketObjectArchiveView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var archive = MaketObjectArchive.shared
    @State private var deleting: ProjectWorkspace?

    private var archived: [ProjectWorkspace] { store.objects.filter { archive.contains($0.id) } }

    var body: some View {
        let archived = self.archived
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if archived.isEmpty {
                    MaketEmptyState(clip: "archive", title: "В архиве пусто",
                                    text: "Закончили ремонт — уберите объект сюда: он не мешает в списке, и ничего не удаляется.")
                } else {
                    MaketActionGroup {
                        ForEach(archived) { object in row(object, last: object.id == archived.last?.id) }
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Архив")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Архив")
        .deleteProjectSheet(item: $deleting)
        .onChange(of: store.objects.count) { _, _ in
            // Удалённый объект больше не числится в архиве.
            for id in archive.ids where !store.objects.contains(where: { $0.id == id }) { archive.restore(id) }
        }
    }

    private func row(_ object: ProjectWorkspace, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ObjectRowFace(object: object, full: false)
                Menu {
                    Button(role: .destructive) { deleting = object } label: { Label("Удалить", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 56).contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + object.displayName))
            }
            MaketButton(title: "Вернуть", icon: "arrow.uturn.backward", primary: false, fill: true) { restore(object) }
                .padding(.bottom, 14)
        }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    private func restore(_ object: ProjectWorkspace) {
        withAnimation(.snappy) { archive.restore(object.id) }
        UndoCenter.shared.saved(String(format: "«%@» снова в списке".tr, object.displayName))
    }
}

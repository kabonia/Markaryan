import SwiftUI
import UniformTypeIdentifiers

// MARK: - «Мои объекты»: окно из шапки любой вкладки
// Каждый объект — макет, площадь, этап и сколько дел ждёт; касание открывает его и закрывает окно. Остальное — в «Ещё» у
// каждого, и у открытого тоже. Шаги окна («Новый объект», «Открыть по коду», «Архив», «Без объекта») идут внутри него.

struct ObjectsSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var archive = MaketObjectArchive.shared
    @Environment(\.openPlace) private var open
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: ProjectWorkspace?
    @State private var newName = ""
    @State private var archiving: ProjectWorkspace?
    @State private var deleting: ProjectWorkspace?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Мои объекты")
                if !store.listedObjects.isEmpty { list }
                actions
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Мои объекты")
        // Этап «Закупка» и «ждут вас» знают о покупках только отсюда.
        .task { await PurchaseFacts.shared.refresh(store) }
        .deleteProjectSheet(item: $deleting)
        .alert("Переименовать", isPresented: shown($renaming)) {
            TextField("Название объекта", text: $newName)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Убрать объект в архив?", isPresented: shown($archiving), titleVisibility: .visible) {
            Button("В архив") { moveToArchive() }
            Button("Отмена", role: .cancel) { archiving = nil }
        } message: {
            Text("Объект пропадёт из списка, но ничего не удалится. Вернуть можно в «Архиве».")
        }
    }

    private func shown(_ item: Binding<ProjectWorkspace?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    // MARK: Объекты

    private var list: some View {
        let objects = store.listedObjects
        return MaketActionGroup {
            ForEach(objects) { object in row(object, last: object.id == objects.last?.id) }
        }
    }

    private func row(_ object: ProjectWorkspace, last: Bool) -> some View {
        let isOpen = object.id == store.activeProjectID
        return HStack(spacing: 2) {
            Button { choose(object.id) } label: { ObjectRowFace(object: object, isOpen: isOpen) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityAddTraits(isOpen ? .isSelected : [])
            Menu { menu(object) } label: {
                Image(systemName: "ellipsis").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 56).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + object.displayName))
        }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }

    @ViewBuilder private func menu(_ object: ProjectWorkspace) -> some View {
        Button { newName = object.displayName; renaming = object } label: { Label("Переименовать", systemImage: "pencil") }
        Button { open(.library(object.id)) } label: { Label("Сканы и планы", systemImage: "square.stack.3d.up") }
        Button { send(object.id) } label: { Label("Отправить", systemImage: "paperplane") }
        Menu {
            Button { copy(object.id, asTemplate: false) } label: { Label("Полная копия", systemImage: "doc.on.doc") }
            Button { copy(object.id, asTemplate: true) } label: { Label("Как шаблон (без факта и фото)", systemImage: "square.on.square.dashed") }
        } label: { Label("Сделать копию", systemImage: "plus.square.on.square") }
        Divider()
        Button { archiving = object } label: { Label("В архив", systemImage: "archivebox") }
        Button(role: .destructive) { deleting = object } label: { Label("Удалить", systemImage: "trash") }
    }

    // MARK: Ниже списка

    private var archivedCount: Int { store.objects.filter { archive.contains($0.id) && $0.id != store.activeProjectID }.count }

    private var actions: some View {
        let archived = archivedCount
        return MaketActionGroup {
            MaketActionRow(symbol: "plus", title: "Новый объект", detail: "квартира, дом или помещение", separator: true) { open(.newObject) }
            MaketActionRow(symbol: "key", title: "Открыть по коду", detail: "объект, которым поделились, или файл копии", separator: true) { open(.joinByCode) }
            MaketActionRow(symbol: "tray", title: "Без объекта", detail: looseLine, value: store.inObject ? nil : "Сейчас", valueKind: .accent,
                           separator: archived > 0) { workLoose() }
            if archived > 0 {
                MaketActionRow(symbol: "archivebox", title: "Архив", detail: String(format: "объектов: %lld".tr, archived)) { open(.archive) }
            }
        }
    }

    /// Пусто — зачем это; есть сделанное — что именно лежит без объекта.
    private var looseLine: String {
        let contents = store.looseContents()
        return contents.isEmpty ? "снять или посчитать, не заводя объект" : contents.parts.compactMap { contents.line($0) }.joined(separator: " · ")
    }

    // MARK: Действия

    /// Выбрали объект — окно закрывается, он открыт на всех вкладках.
    private func choose(_ id: UUID) {
        Haptics.selection()
        store.selectProject(id)
        dismiss()
    }

    /// Там уже что‑то лежит — показываем это (перенести в объект — там же); пусто — просто работаем без объекта.
    private func workLoose() {
        if store.looseContents().isEmpty { store.workWithoutObject(); dismiss() } else { open(.library(AppStore.looseWorkID)) }
    }

    private func send(_ id: UUID) {
        store.selectProject(id)
        open(.send)
    }

    private func copy(_ id: UUID, asTemplate: Bool) {
        withAnimation(.snappy) { _ = store.duplicateObject(id, asTemplate: asTemplate) }
        Haptics.success()
        UndoCenter.shared.saved("Копия — в списке объектов".tr)
    }

    private func rename() {
        guard let object = renaming else { return }
        renaming = nil
        store.renameObject(object.id, to: newName)
        Haptics.success()
    }

    private func moveToArchive() {
        guard let object = archiving else { return }
        archiving = nil
        Haptics.success()
        withAnimation(MaketMotion.appear) { store.archiveObject(object.id) }
    }
}

/// Строка объекта: макет 58, название, «72 м² · этап 3 из 6», «ждут вас: 2», метка «открыт».
struct ObjectRowFace: View {
    let object: ProjectWorkspace
    var isOpen = false
    /// «Ждут вас» и метка — только в «Моих объектах»; в списках выбора они ни к чему.
    var full = true
    @EnvironmentObject private var store: AppStore

    private var line: String {
        let path = MaketPath.of(object, store: store)
        var parts: [String] = []
        if path.area >= 0.5 { parts.append(Units.area(path.area, digits: 0)) }
        if object.isBlank, path.isEmpty { parts.append("пока пусто".tr) }
        else if let stage = path.current { parts.append(String(format: "этап %lld из %lld".tr, stage.number, MaketStage.allCases.count)) }
        else { parts.append("все этапы пройдены".tr) }
        return parts.joined(separator: " · ")
    }

    private var waiting: Int {
        guard full else { return 0 }
        return store.waiting(in: object, purchase: PurchaseFacts.shared.waiting(object.id)).filter(\.isPressing).count
    }

    var body: some View {
        let waiting = self.waiting
        HStack(spacing: 12) {
            ObjectThumb(object: object).frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(object.displayName).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: line).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                if waiting > 0 {
                    Text(verbatim: String(format: "ждут вас: %lld".tr, waiting)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.danger)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if full, isOpen { MaketTag("открыт", kind: .action) }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Макет объекта в маленькой плитке: свои комнаты, а пока их нет — готовая картинка по типу.
struct ObjectThumb: View {
    let object: ProjectWorkspace

    var body: some View {
        let layout = MaketLayout.cached(object.floorPlans)
        ZStack {
            // Свой макет — на графите, как на главной карточке «Дома»: белые стены на светлой плитке не видны.
            layout.isEmpty ? Theme.panelRaised : Theme.heroPanel
            if !layout.isEmpty {
                MaketModelView(layout: layout, threeD: true, selected: .constant(nil), showChips: false, interactive: false, showsSizes: false,
                               insets: EdgeInsets(top: 2, leading: 1, bottom: 2, trailing: 1))
            } else if object.kind == .house {
                MaketShelfClipFace(name: "house")
            } else {
                Image("SiteApartment").resizable().scaledToFill()
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

// MARK: - «Новый объект»

/// Шаг «Моих объектов»: название, тип и адрес. Пустой безымянный объект получает имя, второй не заводится; дальше — «Дом»,
/// «С чего начнём?».
struct NewObjectPage: View {
    @EnvironmentObject private var store: AppStore
    @State private var name = ""
    @State private var address = ""
    @State private var kind: ProjectKind?
    @State private var floor = 0
    @FocusState private var naming: Bool
    /// Последний выбранный тип — предвыбран в следующий раз.
    @AppStorage("newObject.kind") private var lastKind = ""

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hint: ProjectKind? { ProjectKindDetector.textHint(name + " " + address) }

    var body: some View {
        MaketForm {
            Section {
                TextField("Например: Квартира на Ленина", text: $name)
                    .font(.headline).focused($naming).submitLabel(.done).onSubmit { create() }
            } header: {
                MaketFormHeader("Название")
            }
            ObjectKindFormSection(kind: $kind, floor: $floor, hint: hint)
            Section {
                TextField("Адрес или район — по желанию", text: $address)
            } header: {
                MaketFormHeader("Адрес")
            }
        }
        .maketPinned {
            VStack(alignment: .leading, spacing: 8) {
                PrimaryButton(title: "Создать объект", icon: "plus") { create() }.disabled(clean.isEmpty)
                if clean.isEmpty { MaketDisabledReason("Сначала впишите название") }
            }
        }
        .navigationTitle("Новый объект").helperScreen("Новый объект")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if kind == nil, let saved = ProjectKind(rawValue: lastKind) { kind = saved }
            naming = true
        }
        // Название или адрес уже введены — ссылка или голос окно не закроют.
        .holdsScreen(!name.isEmpty || !address.isEmpty)
    }

    private func create() {
        guard !clean.isEmpty else { return }
        if let kind { lastKind = kind.rawValue }
        let storey = floor > 0 && kind?.hasExterior != true ? floor : nil
        let form = (name: clean, address: address, kind: kind)
        Haptics.success()
        // Форма больше не «занята»: навигатор сможет закрыть окно.
        name = ""; address = ""
        DispatchQueue.main.async {
            store.startObject(name: form.name, address: form.address, kind: form.kind, floor: storey)
            AppNavigator.shared.go(.tab(.home))
        }
    }
}

// MARK: - Файл копии

extension View {
    /// «Открыть файл копии»: выбор файла .smetapro и восстановление объекта; потом — «Дом».
    func opensBackupFile(_ shown: Binding<Bool>) -> some View { modifier(BackupFileOpener(shown: shown)) }
}

private struct BackupFileOpener: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var shown: Bool

    private static let type = UTType(filenameExtension: SmetaProBackup.fileExtension) ?? .data

    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $shown, allowedContentTypes: [Self.type, .data]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let open = url.startAccessingSecurityScopedResource()
                // Сначала закрыть окно: восстановленный объект открывается на «Доме».
                await AppNavigator.shared.go(.tab(.home)).value
                await store.restoreBackupFile(url)
                if open { url.stopAccessingSecurityScopedResource() }
            }
        }
    }
}

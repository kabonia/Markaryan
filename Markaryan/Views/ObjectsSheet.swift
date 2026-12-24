import SwiftUI
import UniformTypeIdentifiers

// MARK: - «Мои объекты»: окно из шапки любой вкладки
// Каждый объект — большая карточка: снимок, площадь, этап и сколько дел ждёт; касание открывает его и закрывает окно. Остальное —
// в «Ещё» у каждого, и у открытого тоже. Шаги окна («Новый объект», «Открыть по коду», «Архив», «Без объекта») идут внутри него.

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
        .maketPinned {
            MaketButtonRow {
                MaketButton(title: "Новый", icon: "plus", fill: true) { open(.newObject) }
                MaketButton(title: "По коду", icon: "qrcode", primary: false, fill: true) { open(.joinByCode) }
            }
        }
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
        VStack(spacing: 12) { ForEach(store.listedObjects) { card($0) } }
    }

    private func card(_ object: ProjectWorkspace) -> some View {
        let isOpen = object.id == store.activeProjectID
        return Button { choose(object.id) } label: { ObjectCard(object: object, isOpen: isOpen) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                Menu { menu(object) } label: { ObjectCardMore() }
                    .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + object.displayName))
            }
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
            MaketActionRow(symbol: "tray", title: "Без объекта", detail: looseLine, value: store.inObject ? nil : "Сейчас", valueKind: .accent,
                           separator: true) { workLoose() }
            if archived > 0 {
                MaketActionRow(symbol: "archivebox", title: "Архив", detail: String(format: "объектов: %lld".tr, archived), separator: true) { open(.archive) }
            }
            MaketActionRow(symbol: "eye", title: "Пример: Дом в соснах", detail: "посмотреть готовое", clip: "house") { open(.example) }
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

/// Что с объектом одной строкой: «72 м² · этап 3 из 6».
private struct ObjectLine {
    let text: String
    /// Сколько пройдено, 0…1.
    let share: Double

    @MainActor init(_ object: ProjectWorkspace, _ store: AppStore) {
        let path = MaketPath.of(object, store: store), all = MaketStage.allCases.count
        var parts: [String] = []
        if path.area >= 0.5 { parts.append(Units.area(path.area, digits: 0)) }
        if object.isBlank, path.isEmpty {
            parts.append("пока пусто".tr)
            share = 0
        } else if let stage = path.current {
            parts.append(String(format: "этап %lld из %lld".tr, stage.number, all))
            share = Double(stage.number - 1) / Double(all)
        } else {
            parts.append("все этапы пройдены".tr)
            share = 1
        }
        text = parts.joined(separator: " · ")
    }
}

/// Большая карточка объекта: снимок, имя, что с ним и полоса пройденного. Открытый — в жёлтой рамке.
struct ObjectCard: View {
    let object: ProjectWorkspace
    var isOpen = false
    /// «Ждут вас» — только в «Моих объектах»; в архиве они ни к чему.
    var full = true
    @EnvironmentObject private var store: AppStore

    private var waiting: Int {
        guard full else { return 0 }
        return store.waiting(in: object, purchase: PurchaseFacts.shared.waiting(object.id)).filter(\.isPressing).count
    }

    var body: some View {
        let line = ObjectLine(object, store), waiting = self.waiting
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        Color.clear.frame(height: 172)
            .overlay { ObjectCover(object: object) }
            .overlay {
                LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.3), .init(color: Color.black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: object.displayName).maketFont(24, .semibold, relativeTo: .title2).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.7)
                    Text(verbatim: line.text).font(.subheadline).opacity(0.85).lineLimit(1).minimumScaleFactor(0.8)
                    if full {
                        GeometryReader { box in
                            Capsule().fill(Theme.onScene.opacity(0.3))
                                .overlay(alignment: .leading) { Capsule().fill(Theme.sceneAccent).frame(width: box.size.width * line.share) }
                        }
                        .frame(height: 4).padding(.top, 7)
                    }
                }
                .foregroundStyle(Theme.onScene)
                .padding(18)
            }
            .overlay(alignment: .topLeading) {
                if waiting > 0 {
                    Text(verbatim: String(format: "ждут вас: %lld".tr, waiting)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(Theme.sceneAccent, in: Capsule()).padding(14)
                }
            }
            .clipShape(shape)
            .overlay { if isOpen { shape.strokeBorder(Theme.fill, lineWidth: 2.5) } }
            .contentShape(shape)
            .accessibilityElement(children: .combine)
    }
}

/// Круглая «…» на карточке объекта.
struct ObjectCardMore: View {
    var body: some View {
        Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.onScene)
            .frame(width: 44, height: 44).background(Theme.photoTag.opacity(0.7), in: Circle())
            .padding(12).contentShape(Rectangle())
    }
}

/// Чем показать объект: последний свой снимок, макет своих комнат, а пока ничего нет — дом или голые стены.
struct ObjectCover: View {
    let object: ProjectWorkspace
    @EnvironmentObject private var store: AppStore

    private var photo: URL? {
        object.projectPhotos.sorted { $0.date > $1.date }.lazy.compactMap { store.projectPhotoURL($0) }.first
    }

    var body: some View {
        let layout = MaketLayout.cached(object.floorPlans)
        Color.clear.overlay {
            if let photo {
                LocalThumbnail(url: photo, maxPixel: 1000)
            } else if object.kind == .house {
                Image("house-day").resizable().scaledToFill()
            } else if !layout.isEmpty {
                MaketModelView(layout: layout, threeD: true, selected: .constant(nil), showChips: false, interactive: false, showsSizes: false,
                               insets: EdgeInsets(top: 10, leading: 60, bottom: 34, trailing: 24))
                    .background(Theme.heroPanel).environment(\.colorScheme, .dark)
            } else {
                Image("room-before").resizable().scaledToFill()
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Строка объекта: макет 58, название, «72 м² · этап 3 из 6» — в списках выбора.
struct ObjectRowFace: View {
    let object: ProjectWorkspace
    @EnvironmentObject private var store: AppStore

    var body: some View {
        HStack(spacing: 12) {
            ObjectThumb(object: object).frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(object.displayName).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: ObjectLine(object, store).text).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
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

/// Шаг «Моих объектов»: что строим, название и адрес. Название уже подставлено — создать можно одним касанием. Пустой безымянный
/// объект получает имя, второй не заводится; дальше — «Дом», «С чего начнём?».
struct NewObjectPage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var name = ""
    @State private var address = ""
    @State private var kind = ProjectKind.apartment
    /// Тип выбрали пальцем: слова в названии его больше не меняют.
    @State private var chosen = false
    @State private var floor = 0
    @FocusState private var typing: Bool
    /// Последний выбранный тип — предвыбран в следующий раз.
    @AppStorage("newObject.kind") private var lastKind = ""

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Имя по умолчанию: «Моя квартира», второе — «Моя квартира 2».
    private var usual: String {
        let base = (kind == .house ? "Мой дом" : kind == .premises ? "Моё помещение" : "Моя квартира").tr
        let taken = Set(store.objects.map { $0.passport.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        return (2...99).lazy.map { base + " \($0)" }.first { !taken.contains($0.lowercased()) } ?? base
    }

    private var picture: String { kind == .house ? "house-lit" : kind == .premises ? "home-shop" : "home-living" }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                VStack(spacing: 10) {
                    PillSegmented(selection: Binding(get: { kind }, set: { kind = $0; chosen = true }),
                                  segments: ProjectKind.allCases.map { PillSegment($0.title, value: $0, icon: $0 == .house ? "house" : $0 == .premises ? "storefront" : "building.2") },
                                  style: .neutral, tall: true)
                    row("Название") {
                        TextField(usual, text: $name).focused($typing).submitLabel(.done)
                            .onChange(of: name) { _, _ in guess() }
                    }
                    if kind.inBuilding { storey }
                    row("Адрес") {
                        TextField("по желанию", text: $address).focused($typing).submitLabel(.done).textContentType(.fullStreetAddress)
                            .onChange(of: address) { _, _ in guess() }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
                .readableWidth()
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Создать", icon: "plus") { create() } }
        .overlay(alignment: .topTrailing) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .photo) { dismiss() }.padding(.trailing, 16).padding(.top, 14)
        }
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Новый объект")
        .onAppear { if let saved = ProjectKind(rawValue: lastKind), !chosen { kind = saved } }
        // Название или адрес уже введены — ссылка или голос окно не закроют.
        .holdsScreen(!name.isEmpty || !address.isEmpty)
    }

    /// Снимок того, что строим; слова — на нём.
    private var hero: some View {
        Color.clear.aspectRatio(390 / 356, contentMode: .fit)
            .overlay {
                Image(picture).resizable().scaledToFill().id(picture).transition(.opacity)
            }
            .clipped()
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .black.opacity(0), location: 0.3),
                                       .init(color: Theme.background.opacity(0), location: 0.45), .init(color: Theme.background, location: 0.98)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 5) {
                    Text("Что строим?").maketFont(31, .semibold, relativeTo: .largeTitle).tracking(-0.9).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: "От этого зависят советы, чертежи и прогулка".tr.held).font(.body).foregroundStyle(Theme.inkSecondary)
                }
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28).padding(.bottom, 18)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: picture)
            .accessibilityElement(children: .combine)
    }

    private func row<Field: View>(_ title: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(spacing: 14) {
            Text(title.tr).font(.body).foregroundStyle(Theme.muted).frame(width: 86, alignment: .leading)
            field().font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 20).frame(minHeight: 60)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var storey: some View {
        HStack(spacing: 14) {
            Text("Этаж").font(.body).foregroundStyle(Theme.muted)
            Spacer()
            step("minus", "Этаж ниже") { floor = max(0, floor - 1) }.disabled(floor == 0).opacity(floor == 0 ? 0.4 : 1)
            Text(verbatim: floor == 0 ? "—" : "\(floor)").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).frame(minWidth: 34)
            step("plus", "Этаж выше") { floor = min(99, floor + 1) }
        }
        .padding(.leading, 20).padding(.trailing, 8).frame(minHeight: 60)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func step(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 44, height: 44)
                .background(Theme.panelRaised, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(Text(label.tr))
    }

    /// «Дача в Хосте» — это дом: подскажут слова, пока тип не выбрали сами.
    private func guess() {
        guard !chosen, let hint = ProjectKindDetector.textHint(name + " " + address), hint != kind else { return }
        withAnimation(.snappy) { kind = hint }
    }

    private func create() {
        lastKind = kind.rawValue
        let storey = floor > 0 && kind.inBuilding ? floor : nil
        let form = (name: clean.isEmpty ? usual : clean, address: address, kind: kind)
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

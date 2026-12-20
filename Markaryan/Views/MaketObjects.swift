import SwiftUI
import UIKit

// MARK: - Вкладка «Объекты»
// Открытый объект крупно (3D‑макет, ход ремонта) и четыре действия: открыть, участники, поделиться, в архив;
// под ними всё про объект — «Сейчас на объекте», «Дальше», подсказка Ники и полки «Всё для объекта».
// Ниже — другие объекты, «Новый объект» (скан, по фото плана, нарисовать, с нуля), «Открыть по коду» и архив.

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

struct MaketObjectsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var archive = MaketObjectArchive.shared

    /// Что сделать после «Новый объект»: название спросили — дальше выбранный способ.
    private enum NewWay: String, Identifiable {
        case scan, planPhoto, draw, blank
        var id: String { rawValue }
    }

    @State private var newWay: NewWay?
    @State private var naming = false
    @State private var newName = ""
    @State private var showPlanFromImage = false
    @State private var showManualRoom = false
    @State private var showSketch = false
    @State private var showTeam = false
    @State private var showArchive = false
    @State private var showObject = false
    @State private var sharing = false
    @State private var joining = false
    @State private var cameraBlocked = false
    @State private var archiving: ProjectWorkspace?
    @State private var deleting: ProjectWorkspace?
    @State private var renaming: ProjectWorkspace?
    /// «Сканы и планы» объекта (или «Без объекта»).
    @State private var library: UUID?

    private var active: ProjectWorkspace? {
        guard store.inObject, let id = store.activeProjectID else { return nil }
        return store.objects.first { $0.id == id }
    }

    private var others: [ProjectWorkspace] {
        store.objects.filter { $0.id != store.activeProjectID && !archive.contains($0.id) }
    }

    private var archived: [ProjectWorkspace] {
        store.objects.filter { archive.contains($0.id) && $0.id != store.activeProjectID }
    }

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header.id("objectsTop").maketAppear(0)
                if let active {
                    // Всё про открытый объект: макет и ход ремонта, действия, «Сейчас на объекте», «Дальше», «Всё для объекта».
                    LiveHomeView(part: .object, belowHero: AnyView(actions(active)))
                    plansRow(active)
                }
                // «Без объекта»: сканы и планы, сделанные без выбранного объекта, — видно, можно открыть и перенести.
                if showsLoose {
                    MaketLooseWorkCard { library = AppStore.looseWorkID }.maketAppear(2)
                }
                if !others.isEmpty {
                    sectionTitle("Другие объекты").padding(.top, 10)
                    ForEach(Array(others.enumerated()), id: \.element.id) { index, workspace in
                        otherCard(workspace).maketAppear(3 + index)
                    }
                }
                newObjectPanel.padding(.top, 8).maketAppear(4)
                joinRow
                if !archived.isEmpty { archiveRow }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .onChange(of: store.activeProjectID) { _, _ in withAnimation(MaketMotion.tab) { scroll.scrollTo("objectsTop", anchor: .top) } }
        }
        .scrollIndicators(.hidden)
        .background { MaketGlassBackground() }
        .navigationTitle(Text("Объекты"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Объекты")
        .navigationDestination(isPresented: $showPlanFromImage) { PlanFromImageView() }
        .navigationDestination(isPresented: $showManualRoom) { MaketManualRoomView() }
        .navigationDestination(isPresented: $showSketch) { PlanSketchView() }
        .navigationDestination(isPresented: $showTeam) { MaketRouteScreen(route: .team) }
        .navigationDestination(isPresented: $showArchive) { MaketObjectArchiveView() }
        .navigationDestination(isPresented: $showObject) { ObjectScreenView() }
        .navigationDestination(item: $library) { MaketPlanLibraryView(workspaceID: $0) }
        .sheet(isPresented: $sharing) { ExportSendSheet(planID: nil) }
        .sheet(isPresented: $joining) { MaketJoinByCodeSheet() }
        .deleteProjectSheet(item: $deleting)
        .modifier(MaketScanGate(blocked: $cameraBlocked, manual: { showManualRoom = true }, scan: { store.showRoomScan = true }))
        .alert("Новый объект", isPresented: $naming) {
            TextField("Например, дача", text: $newName)
            Button("Создать") { create() }
            Button("Отмена", role: .cancel) { newName = ""; newWay = nil }
        } message: {
            Text("Всё, что вы сделаете дальше, сохранится в этот объект.")
        }
        .alert("Переименовать", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Название", text: $newName)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) { renaming = nil; newName = "" }
        }
        .confirmationDialog("Убрать объект в архив?", isPresented: Binding(get: { archiving != nil }, set: { if !$0 { archiving = nil } }),
                            titleVisibility: .visible) {
            Button("В архив") { if let archiving { moveToArchive(archiving) }; archiving = nil }
            Button("Отмена", role: .cancel) { archiving = nil }
        } message: {
            Text("Объект пропадёт из списка, но ничего не удалится. Вернуть можно в «Архиве».")
        }
    }

    // MARK: Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2").font(.footnote.weight(.bold)).foregroundStyle(Theme.warning)
                Text(String(format: "Ваши объекты · %lld".tr, store.objects.count - archived.count))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            Text("Объекты").font(.system(size: 28, weight: .heavy)).tracking(-0.7).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 8)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.tr.uppercased()).font(.system(size: 13, weight: .bold)).tracking(0.5).foregroundStyle(Theme.faint)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Открытый объект

    private func model(_ workspace: ProjectWorkspace, height: CGFloat) -> some View {
        let isActive = workspace.id == store.activeProjectID
        let plans = isActive ? store.floorPlans : workspace.floorPlans
        let tasks = isActive ? store.projectTasks : workspace.tasks
        let layout = MaketLayout(plans: plans)
        return ZStack {
            if layout.isEmpty {
                MaketEmptyPlot(size: height * 0.62)
            } else {
                MaketModelView(layout: layout, rooms: MaketRoomInfo.all(plans: plans, tasks: tasks), threeD: true,
                               selected: .constant(nil), showChips: false, interactive: false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
    }

    private func summary(_ path: MaketPath) -> String {
        var parts: [String] = [path.stepLine]
        if path.area >= 0.5 { parts.append(Units.area(path.area, digits: 0)) }
        if path.rooms > 0 { parts.append(String(format: "комнат: %lld".tr, path.rooms)) }
        return parts.joined(separator: " · ")
    }

    private func actions(_ workspace: ProjectWorkspace) -> some View {
        HStack(alignment: .top, spacing: 6) {
            action("house", "Открыть") { showObject = true }
            action("team", "Участники") { showTeam = true }
            action("send", "Поделиться") { sharing = true }
            action("archive", "В архив") { archiving = workspace }
        }
        .padding(.top, 2)
    }

    private func action(_ icon: String, _ title: String, run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            VStack(spacing: 7) {
                MaketShelfClipIcon(name: icon, size: 54, playing: true)
                Text(title.tr).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
    }

    // MARK: Другие объекты

    private func otherCard(_ workspace: ProjectWorkspace) -> some View {
        let path = MaketPath(workspace: workspace)
        return VStack(spacing: 0) {
            model(workspace, height: 150)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workspace.displayName).font(.system(size: 20, weight: .heavy)).tracking(-0.3)
                        .foregroundStyle(Theme.ink).lineLimit(1)
                    Text(summary(path)).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                // То, что раньше было только по долгому нажатию, — в подписанной кнопке «Ещё».
                Menu {
                    otherMenu(workspace)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "ellipsis").font(.footnote.weight(.bold))
                        Text("Ещё").font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .glassPanel(in: Capsule(), chip: true)
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                    .contentShape(Capsule())
                }
                .accessibilityLabel(Text("Ещё"))
                Button { open(workspace) } label: {
                    Text("Открыть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(Theme.accentGradient, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .maketGlass(radius: 30)
        .onTapGesture { open(workspace) }
        .contextMenu {
            Button { open(workspace) } label: { Label("Открыть", systemImage: "arrow.up.forward.app") }
            otherMenu(workspace)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Открыть объект"))
    }

    /// Действия с другим объектом: в кнопке «Ещё» и по долгому нажатию.
    @ViewBuilder private func otherMenu(_ workspace: ProjectWorkspace) -> some View {
        Button { library = workspace.id } label: { Label("Сканы и планы", systemImage: "square.stack.3d.up") }
        Button { newName = workspace.displayName; renaming = workspace } label: { Label("Переименовать", systemImage: "pencil") }
        Button { archiving = workspace } label: { Label("В архив", systemImage: "archivebox") }
        Button(role: .destructive) { deleting = workspace } label: { Label("Удалить", systemImage: "trash") }
    }

    private func open(_ workspace: ProjectWorkspace) {
        Haptics.tap()
        // Объект открывается здесь же, наверху вкладки «Объекты».
        withAnimation(MaketMotion.tab) { store.selectProject(workspace.id) }
    }

    // MARK: Новый объект

    private var newObjectPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 40, height: 40)
                    .background(Theme.accentGradient, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Новый объект").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.ink)
                    Text("Выберите, с чего начать: скан, рисунок и пустой — бесплатно, план по фото — ИИ за кредиты")
                        .font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 6)
            HStack(alignment: .top, spacing: 2) {
                newOption(.scan, icon: "scan", title: "Скан", note: "квартиры")
                newOption(.planPhoto, icon: "planfoto", title: "По фото", note: MaketPrice.label(MaketPrice.credits(.planPhoto)))
                newOption(.draw, icon: "draw", title: "Нарисовать", note: "план")
                newOption(.blank, icon: "blank", title: "С нуля", note: "пустой")
            }
        }
        .padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 12)
        .maketGlass(radius: 28, dashed: true)
    }

    private func newOption(_ way: NewWay, icon: String, title: String, note: String) -> some View {
        Button { Haptics.tap(); newWay = way; newName = ""; naming = true } label: {
            VStack(spacing: 0) {
                MaketShelfClipIcon(name: icon, size: 58, playing: true)
                Text(title.tr).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.75).padding(.top, 8)
                Text(note.tr).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
                    .lineLimit(1).padding(.top, 1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityElement(children: .combine)
    }

    /// Создать объект и сразу начать выбранным способом.
    private func create() {
        let way = newWay
        store.createProject(name: newName, address: "")
        newName = ""
        newWay = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            switch way {
            case .scan: if MaketCamera.gate { cameraBlocked = true } else { store.showRoomScan = true }
            case .planPhoto: showPlanFromImage = true
            case .draw: showSketch = true
            case .blank, nil: break  // пустой объект уже открыт наверху вкладки — «Дальше» подскажет, с чего начать
            }
        }
    }

    private func rename() {
        guard let workspace = renaming else { return }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        newName = ""
        guard !name.isEmpty else { return }
        let previous = store.activeProjectID
        store.selectProject(workspace.id)
        store.passport.name = name
        if let previous, previous != workspace.id { store.selectProject(previous) }
    }

    /// В архив: открытый объект — сначала переходим на другой (или работаем без объекта).
    private func moveToArchive(_ workspace: ProjectWorkspace) {
        Haptics.success()
        if workspace.id == store.activeProjectID {
            if let next = store.objects.first(where: { $0.id != workspace.id && !archive.contains($0.id) }) {
                store.selectProject(next.id)
            } else {
                store.workWithoutObject()
            }
        }
        withAnimation(MaketMotion.appear) { archive.archive(workspace.id) }
    }

    // MARK: Сканы и планы, «Без объекта»

    /// «Без объекта» видно, когда там что‑то лежит или когда сейчас работаем без объекта.
    private var showsLoose: Bool {
        store.activeProjectID == AppStore.looseWorkID || !store.plans(in: AppStore.looseWorkID).isEmpty
    }

    private func plansRow(_ workspace: ProjectWorkspace) -> some View {
        let plans = store.plans(in: workspace.id)
        let detail = plans.isEmpty ? "сканов и планов пока нет" : PlanCounts.summary(plans) + " · " + "объединить, перенести, удалить".tr
        return row(icon: "scan", title: "Сканы и планы", detail: detail) { library = workspace.id }
    }

    // MARK: По коду и архив

    private var joinRow: some View {
        row(icon: "team", title: "Открыть по коду", detail: "объект, которым поделились") { joining = true }
    }

    private var archiveRow: some View {
        row(icon: "archive", title: "Архив", detail: String(format: "объектов: %lld".tr, archived.count)) { showArchive = true }
    }

    private func row(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            // Название и подпись — друг под другом: в любом языке и на узком экране подпись не обрезается.
            HStack(spacing: 12) {
                MaketShelfClipIcon(name: icon, size: 40, playing: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(detail.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .maketGlass(radius: 22)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

/// Архив объектов: вернуть в список или удалить насовсем.
struct MaketObjectArchiveView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var archive = MaketObjectArchive.shared
    @State private var deleting: ProjectWorkspace?

    private var archived: [ProjectWorkspace] { store.objects.filter { archive.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if archived.isEmpty {
                    Text("В архиве пусто").font(.body).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.top, 60)
                }
                ForEach(archived) { workspace in
                    HStack(spacing: 12) {
                        MaketShelfClipIcon(name: "archive", size: 44, playing: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workspace.displayName).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(MaketPath(workspace: workspace).stepLine).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Menu {
                            Button { withAnimation { archive.restore(workspace.id) } } label: { Label("Вернуть из архива", systemImage: "arrow.uturn.backward") }
                            Button(role: .destructive) { deleting = workspace } label: { Label("Удалить", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis").font(.headline).foregroundStyle(Theme.ink)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(Text("Действия"))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .maketGlass(radius: 22)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .background { MaketGlassBackground() }
        .navigationTitle(Text("Архив"))
        .navigationBarTitleDisplayMode(.inline)
        .deleteProjectSheet(item: $deleting)
        .onChange(of: store.objects.count) { _, _ in
            // Удалённый объект больше не числится в архиве.
            for id in archive.ids where !store.objects.contains(where: { $0.id == id }) { archive.restore(id) }
        }
    }
}

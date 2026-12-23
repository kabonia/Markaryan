import SwiftUI

// MARK: - В какой объект: список выбора, «Куда сохранить?» и переезд сделанного без объекта
// Список один на все вопросы: объекты без архива с макетом и этапом и «Новый объект» последней строкой.

/// Куда положить: в готовый объект или в новый, который заведём под это имя.
enum ObjectTarget: Equatable {
    case known(UUID)
    case new(String, ProjectKind?)
}

/// Объекты строками и «Новый объект» с полем имени. Что делать с выбранным, решает экран.
struct ObjectChoiceList: View {
    var current: UUID? = nil
    /// Обмер дома снаружи — предложить объект «Дом».
    var suggestsHouse = false
    let onPick: (ObjectTarget) -> Void
    @EnvironmentObject private var store: AppStore
    /// Убрали в архив или вернули — список другой.
    @ObservedObject private var archive = MaketObjectArchive.shared
    @State private var newName = ""
    @FocusState private var naming: Bool

    private var clean: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let objects = store.listedObjects
        VStack(alignment: .leading, spacing: 14) {
            if !objects.isEmpty {
                MaketActionGroup {
                    ForEach(objects) { object in
                        Button { Haptics.tap(); onPick(.known(object.id)) } label: { row(object) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                            .accessibilityAddTraits(object.id == current ? .isSelected : [])
                            .overlay(alignment: .bottom) {
                                if object.id != objects.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) }
                            }
                    }
                }
            }
            if suggestsHouse, !objects.contains(where: { $0.kind == .house }) {
                MaketActionGroup {
                    MaketActionRow(symbol: "house", title: "Создать объект «Дом»", detail: "для этого макета", clip: "house") {
                        onPick(.new("Дом".tr, .house))
                    }
                }
            }
            newObject
        }
    }

    private func row(_ object: ProjectWorkspace) -> some View {
        HStack(spacing: 10) {
            ObjectRowFace(object: object, full: false)
            if object.id == current {
                MaketCheckMark(on: true)
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
        }
    }

    private var newObject: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Новый объект").font(.cardTitle).foregroundStyle(Theme.ink)
            HStack(spacing: 10) {
                TextField("Например, дача", text: $newName)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 16).frame(minHeight: 50)
                    .fieldSurface()
                    .focused($naming)
                    .submitLabel(.done)
                    .onSubmit(create)
                Button(action: create) {
                    Text("Создать").font(.headline.weight(.heavy)).padding(.horizontal, 18).frame(minHeight: 50).maketActionPlate(!clean.isEmpty)
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(clean.isEmpty)
            }
        }
        .padding(16)
        .softCard()
    }

    private func create() {
        guard !clean.isEmpty else { return }
        naming = false
        onPick(.new(clean, suggestsHouse ? .house : nil))
    }
}

extension AppStore {
    /// Номер объекта по ответу человека; новый заводим только теперь — передумал раньше, лишнего не осталось.
    func object(for target: ObjectTarget) -> UUID {
        switch target {
        case .known(let id): return id
        case .new(let name, let kind): return namedObject(name, kind: kind)
        }
    }
}

// MARK: - «В какой объект» и «Куда перенести»

/// Лист выбора объекта: «Сохранить в объект», «Перенести» — откуда угодно.
struct ObjectPickerSheet: View {
    let title: String
    var current: UUID? = nil
    /// Что сохраняем: обмер дома подсказывает объект «Дом».
    var linkKind: ObjectLinks.Kind? = nil
    let onPick: (UUID) -> Void
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            ObjectChoiceList(current: current, suggestsHouse: linkKind == .houseScan) { target in
                onPick(store.object(for: target))
                Haptics.success()
                dismiss()
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle(title.tr)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
    }
}

// MARK: - «Куда сохранить?» — скан или план сделан без объекта

struct PlanSaveWhereSheet: View {
    let ids: [UUID]
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var plans: [FloorPlan] { store.plans(in: AppStore.looseWorkID).filter { ids.contains($0.id) } }

    /// «Скан «Кухня» · 12 м²».
    private var what: String {
        let plans = self.plans
        let area = Units.area(plans.reduce(0) { $0 + $1.area }, digits: 0)
        if plans.count == 1, let plan = plans.first {
            return String(format: "%@ «%@» · %@".tr, PlanCounts.kind(plan), plan.name.tr, area)
        }
        return PlanCounts.rooms(plans.count) + " · " + area
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Куда сохранить?")
                Text(verbatim: what).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                ObjectChoiceList { save(to: store.object(for: $0)) }
                VStack(spacing: 6) {
                    MaketButton(title: "Оставить без объекта", icon: "tray", primary: false, fill: true) { dismiss() }
                    Text("Найдёте в «Мои объекты» → «Без объекта». Перенести можно в любой момент.")
                        .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// Перенести и сразу работать в этом объекте: открытая комната остаётся на экране, дальнейшее идёт туда же.
    private func save(to target: UUID) {
        store.movePlans(plans.map(\.id), from: AppStore.looseWorkID, to: target)
        store.selectProject(target)
        Haptics.success()
        dismiss()
    }
}

// MARK: - «Без объекта»: что там лежит и «Перенести в объект»

/// Шаг «Моих объектов»: сделанное, пока объект не был выбран, — по видам; каждую строку можно открыть. Жёлтая — перенести.
struct LooseWorkPage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var moving = false

    var body: some View {
        let contents = store.looseContents()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if contents.isEmpty {
                    MaketEmptyState(clip: "archive", title: "Здесь пока пусто", text: "Снимайте и считайте, не заводя объект: сделанное ляжет сюда.")
                } else {
                    Text("Сделано, пока объект не был выбран.").captionStyle()
                    list(contents)
                }
                MaketActionGroup {
                    MaketActionRow(symbol: "tray", title: "Работать без объекта", detail: "новое тоже будет сохраняться сюда",
                                   value: store.inObject ? nil : "Сейчас", valueKind: .accent) {
                        store.workWithoutObject()
                        AppNavigator.shared.go(.tab(.home))
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Без объекта")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Без объекта")
        .maketPinned {
            if !contents.isEmpty { PrimaryButton(title: "Перенести в объект", icon: "arrow.right") { moving = true } }
        }
        .navigationDestination(isPresented: $moving) { LooseMoveObjectStep(contents: contents) }
    }

    private func list(_ contents: LooseMove.Contents) -> some View {
        let parts = contents.parts
        return MaketActionGroup {
            ForEach(parts) { part in
                MaketActionRow(symbol: "folder", title: part.title, detail: contents.line(part), separator: part != parts.last, clip: part.clip) {
                    // Записи открываются на своих экранах, а они — про открытый объект.
                    store.workWithoutObject()
                    open(Self.place(part))
                }
            }
        }
    }

    private static func place(_ part: LooseMove.Part) -> AppPlace {
        switch part {
        case .rooms: return .allRooms
        case .photos, .files: return .files
        case .works: return .tasks
        case .money: return .spending
        case .estimates: return .myCalculations
        }
    }
}

/// Шаг 1: в какой объект.
private struct LooseMoveObjectStep: View {
    let contents: LooseMove.Contents
    @State private var target: ObjectTarget?
    @State private var next = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Шаг 1 из 2").captionStyle()
                ObjectChoiceList { target = $0; next = true }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("В какой объект")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $next) {
            if let target { LooseMovePartsStep(contents: contents, target: target) }
        }
    }
}

/// Шаг 2: что перенести. Отмечено всё; внизу — итог словами и «Перенести».
private struct LooseMovePartsStep: View {
    let contents: LooseMove.Contents
    let target: ObjectTarget
    @EnvironmentObject private var store: AppStore
    @State private var chosen: Set<LooseMove.Part>
    @State private var working = false
    @State private var failed = false
    @State private var object: UUID?

    init(contents: LooseMove.Contents, target: ObjectTarget) {
        self.contents = contents
        self.target = target
        _chosen = State(initialValue: Set(contents.parts))
    }

    private var name: String {
        switch target {
        case .known(let id): return store.objectName(id) ?? "Объект".tr
        case .new(let name, _): return name
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: "Шаг 2 из 2".tr + " · " + name).captionStyle()
                parts
                if hasParcel {
                    Text("Участок останется «Без объекта»: впишите его в паспорте объекта.").captionStyle()
                }
                if failed {
                    Text("Не получилось перенести. Всё осталось на месте.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Что перенести?")
        .navigationBarTitleDisplayMode(.inline)
        .maketPinned {
            VStack(alignment: .leading, spacing: 8) {
                if chosen.isEmpty {
                    MaketDisabledReason("Отметьте хотя бы одну строку")
                } else {
                    Text(verbatim: contents.summary(chosen)).font(.subheadline).foregroundStyle(Theme.muted)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                PrimaryButton(title: "Перенести", icon: "arrow.right") { move() }.disabled(chosen.isEmpty || working)
            }
        }
    }

    private var parts: some View {
        let all = contents.parts
        return MaketActionGroup {
            ForEach(all) { part in
                let on = chosen.contains(part)
                Button {
                    Haptics.selection()
                    if on { chosen.remove(part) } else { chosen.insert(part) }
                } label: {
                    HStack(spacing: 10) {
                        MaketActionRowLabel(symbol: "folder", title: part.title, detail: contents.line(part), chevron: false, clip: part.clip)
                        MaketCheckMark(on: on)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .accessibilityAddTraits(on ? .isSelected : [])
                .overlay(alignment: .bottom) { if part != all.last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
            }
        }
    }

    /// Участок сам не переедет: у объекта может быть свой.
    private var hasParcel: Bool { ParcelStore.load(AppStore.looseWorkID)?.isEmpty == false }

    private func move() {
        guard !working, !chosen.isEmpty else { return }
        working = true
        failed = false
        // Не вышло и нажали ещё раз — второй такой же объект не заводим.
        let home = object ?? store.object(for: target)
        object = home
        let moved = store.moveLoose(chosen, to: home)
        working = false
        guard let moved else { Haptics.warning(); failed = true; return }
        let name = self.name, store = self.store
        Task { @MainActor in
            await AppNavigator.shared.go(.tab(.home)).value
            UndoCenter.shared.offer(String(format: "Перенесли в «%@»".tr, name)) { store.undoLooseMove(moved) }
        }
    }
}

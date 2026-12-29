import SwiftUI

// MARK: - «Объект»: карточка объекта из «Моих объектов» и «Удалённое»
// Имя, копия, файл, архив, кто видит и паспорт — на одной странице вместо длинного меню. Удалённый объект месяц лежит в
// «Удалённом» (Core/ObjectTrash.swift): вернуть — одно касание.

struct ObjectPage: View {
    let id: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var archiving = false
    @State private var deleting: ProjectWorkspace?
    @State private var file: SmetaProBackup.Export?
    @State private var packing = false
    /// Сколько фото и сканов не поместилось в файл.
    @State private var left = 0
    @FocusState private var typing: Bool

    private var object: ProjectWorkspace? { store.projectWorkspaces.first { $0.id == id } }

    var body: some View {
        Group {
            if let object { page(object) } else { MaketEmptyState(symbol: "tray", title: "Этого объекта больше нет", text: "Он удалён или убран в архив.", page: true) }
        }
        .screenBackground()
        .pageTitle("Объект")
        .helperScreen("Объект")
        .onAppear { if name.isEmpty { name = object?.displayName ?? "" } }
        .onDisappear { rename() }
        .deleteProjectSheet(item: $deleting)
        .onChange(of: store.isRemoved(id)) { _, gone in if gone { dismiss() } }
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
        .confirmationDialog("Убрать объект в архив?", isPresented: $archiving, titleVisibility: .visible) {
            Button("В архив") {
                Haptics.success()
                withAnimation(MaketMotion.appear) { store.archiveObject(id) }
                dismiss()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Объект пропадёт из списка, но ничего не удалится. Вернуть можно в «Архиве».")
        }
    }

    private func page(_ object: ProjectWorkspace) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ObjectCard(object: object, full: false)
                HStack(spacing: 10) {
                    Image(systemName: "pencil").font(.headline).foregroundStyle(Theme.muted).accessibilityHidden(true)
                    TextField("Название объекта", text: $name).font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                        .focused($typing).submitLabel(.done).onSubmit { rename() }
                }
                .padding(.horizontal, 16).frame(minHeight: 54).fieldSurface()
                .contentShape(Rectangle()).onTapGesture { typing = true }
                tiles
                if left > 0 { Text(String(format: "Не поместилось файлов: %lld — они остались на этом iPhone.".tr, left)).captionStyle() }
                rows(object)
                Button { Haptics.tap(); deleting = object } label: {
                    Text("Удалить объект").font(.headline).foregroundStyle(Theme.danger)
                        .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .maketPinned { PrimaryButton(title: "Готово", icon: "checkmark") { rename(); dismiss() } }
    }

    private var tiles: some View {
        MaketIconTiles {
            Menu {
                Button { copy(asTemplate: false) } label: { Label("Полная копия", systemImage: "doc.on.doc") }
                Button { copy(asTemplate: true) } label: { Label("Как шаблон (без факта и фото)", systemImage: "square.on.square.dashed") }
            } label: { MaketIconTile(symbol: "plus.square.on.square", title: "Копия") }
            Button { Haptics.tap(); store.selectProject(id); open(.send) } label: { MaketIconTile(symbol: "paperplane", title: "Отправить") }
            Button { Task { await pack() } } label: {
                MaketIconTile(symbol: "folder", title: "В файл").opacity(packing ? 0.35 : 1).overlay { if packing { ProgressView() } }
            }
            .disabled(packing)
            Button { Haptics.tap(); archiving = true } label: { MaketIconTile(symbol: "archivebox", title: "В архив") }
        }
    }

    private func rows(_ object: ProjectWorkspace) -> some View {
        MaketActionGroup {
            MaketActionRow(symbol: "square.stack.3d.up", title: "Сканы и планы",
                           detail: object.floorPlans.isEmpty ? "пока нет комнат" : PlanCounts.rooms(object.floorPlans.count), separator: true) { open(.library(id)) }
            MaketActionRow(symbol: "eye", title: "Кто видит объект", detail: "люди и ссылки, закрыть доступ", separator: true) { go(.whoSees) }
            MaketActionRow(symbol: "doc.text", title: "Паспорт объекта", detail: "адрес, площадь, гарантии") { go(.passport) }
        }
    }

    /// Эти страницы — про открытый объект.
    private func go(_ place: AppPlace) {
        store.selectProject(id)
        open(place)
    }

    private func rename() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let object, clean != object.displayName else { return }
        store.renameObject(id, to: clean)
    }

    private func copy(asTemplate: Bool) {
        _ = store.duplicateObject(id, asTemplate: asTemplate)
        Haptics.success()
    }

    private func pack() async {
        guard !packing else { return }
        Haptics.tap()
        rename()
        packing = true
        defer { packing = false }
        do {
            file = try await store.exportBackup(id)
            left = file?.skipped ?? 0
        } catch {
            Haptics.warning()
            UndoCenter.shared.saved((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}

extension AppStore {
    /// Объекта нет в списке: удалён, лежит в «Удалённом».
    func isRemoved(_ id: UUID) -> Bool { MaketObjectArchive.shared.isTrashed(id) || !projectWorkspaces.contains { $0.id == id } }
}

// MARK: - «Удалённое»

/// Удалённые объекты: сколько дней ещё можно вернуть. «Удалить всё сейчас» — насовсем, с вопросом. Ниже — записи (замечание, чек,
/// задача), удалённые с тех пор, как открыли приложение: плашка «Отменить» ушла, а вернуть ещё можно.
struct ObjectTrashView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var archive = MaketObjectArchive.shared
    @ObservedObject private var undo = UndoCenter.shared
    @State private var erasing: [UUID] = []

    private var list: [(object: ProjectWorkspace, left: Int)] {
        store.objects.compactMap { object in archive.trashed[object.id].map { (object, ObjectTrash.left($0)) } }.sorted { $0.left > $1.left }
    }

    var body: some View {
        let list = self.list
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if list.isEmpty, undo.past.isEmpty {
                    MaketEmptyState(symbol: "trash", title: "Здесь пусто", text: "Удалённый объект лежит здесь 30 дней: его можно вернуть.")
                }
                if !undo.past.isEmpty { records }
                if !list.isEmpty {
                    if !undo.past.isEmpty { SectionHeader("Объекты").padding(.top, 4) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)], spacing: 18) {
                        ForEach(list, id: \.object.id) { item in card(item.object, left: item.left) }
                    }
                    Button { Haptics.tap(); erasing = list.map(\.object.id) } label: {
                        Text("Удалить всё сейчас").font(.headline).foregroundStyle(Theme.danger).frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                }
                MaketActionGroup {
                    MaketActionRow(symbol: "star", title: "На что ушли кредиты", detail: "оплаченное останется и после удаления") { open(.creditsHistory) }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Удалённое")
        .helperScreen("Удалённое")
        .confirmationDialog("Удалить насовсем?", isPresented: Binding(get: { !erasing.isEmpty }, set: { if !$0 { erasing = [] } }), titleVisibility: .visible) {
            Button("Удалить насовсем", role: .destructive) { erase() }
            Button("Отмена", role: .cancel) { erasing = [] }
        } message: {
            Text("Вернуть будет нельзя. Оплаченное останется в «Кредитах».")
        }
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Записи")
            MaketActionGroup {
                ForEach(undo.past) { entry in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: entry.text).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(verbatim: line(entry)).font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button { withAnimation(.snappy) { undo.bringBack(entry.id) } } label: {
                            Text("Вернуть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).fixedSize()
                                .padding(.horizontal, 16).frame(minHeight: 44).background(Theme.accentTint, in: Capsule()).contentShape(Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityLabel(Text(verbatim: "Вернуть".tr + ": " + entry.text))
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { if entry.id != undo.past.last?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                }
            }
            Text("Записи ждут здесь, пока приложение открыто.").font(.footnote).foregroundStyle(Theme.muted).padding(.horizontal, 4)
        }
    }

    /// «12:14 · Дом на Лесной».
    private func line(_ entry: PastDeletion<() -> Void>) -> String {
        let object = entry.object.flatMap { id in store.objects.first { $0.id == id }?.displayName }
        return ([entry.at.formatted(date: .omitted, time: .shortened), object].compactMap { $0 }).joined(separator: " · ")
    }

    private func card(_ object: ProjectWorkspace, left: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear.aspectRatio(1.16, contentMode: .fit)
                .overlay { ObjectCover(object: object).saturation(0.25).opacity(0.75) }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text(verbatim: String(format: AppLanguage.isRussian ? AmountWords.plural(left, "%lld день", "%lld дня", "%lld дней") : (left == 1 ? "%lld день" : "%lld дней").tr, left))
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .padding(.horizontal, 11).padding(.vertical, 5).background(Theme.photoTag, in: Capsule()).padding(9)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: object.displayName).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(verbatim: object.floorPlans.isEmpty ? "пока пусто".tr : PlanCounts.rooms(object.floorPlans.count)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Button { restore(object) } label: {
                Text("Вернуть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44).background(Theme.accentTint, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .accessibilityLabel(Text(verbatim: "Вернуть".tr + ": " + object.displayName))
        }
        .contextMenu { Button(role: .destructive) { erasing = [object.id] } label: { Label("Удалить насовсем", systemImage: "trash") } }
    }

    private func restore(_ object: ProjectWorkspace) {
        Haptics.success()
        withAnimation(.snappy) { archive.restore(object.id) }
        guard ObjectSync.takeClosed(object.id) else { return UndoCenter.shared.saved(String(format: "«%@» снова в списке".tr, object.displayName)) }
        UndoCenter.shared.saved("Объект снова у вас. Другим откройте его заново", button: "Пригласить") { [store] in
            store.selectProject(object.id)
            AppNavigator.shared.go(.whoSees)
        }
    }

    private func erase() {
        let ids = erasing
        erasing = []
        Haptics.warning()
        withAnimation(.snappy) { for id in ids { DataDeletionCenter.deleteProject(id, store: store) } }
    }
}

// MARK: - «Держите, чтобы удалить»

/// Опасное подтверждается удержанием: полоса заполняется, отпустили раньше — ничего не случилось. VoiceOver и «Управление
/// голосом» нажимают обычным касанием.
struct HoldButton: View {
    /// Русский ключ.
    let title: String
    var seconds = 1.1
    let action: () -> Void
    @State private var holding = false
    @State private var fill = 0.0
    @State private var done = false

    var body: some View {
        let shape = Capsule()
        Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            .multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background {
                GeometryReader { box in
                    ZStack(alignment: .leading) {
                        Theme.danger.opacity(0.2)
                        Theme.danger.opacity(0.6).frame(width: box.size.width * fill)
                    }
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .scaleEffect(holding ? 0.98 : 1)
            .onLongPressGesture(minimumDuration: seconds, maximumDistance: 60) { finish() } onPressingChanged: { press($0) }
            .accessibilityElement()
            .accessibilityLabel(Text(title.tr))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { finish() }
    }

    private func press(_ on: Bool) {
        guard !done else { return }
        if on { Haptics.tap() }
        withAnimation(.easeOut(duration: 0.15)) { holding = on }
        withAnimation(on ? .linear(duration: seconds) : .easeOut(duration: 0.25)) { fill = on ? 1 : 0 }
    }

    private func finish() {
        guard !done else { return }
        done = true
        Haptics.warning()
        action()
    }
}

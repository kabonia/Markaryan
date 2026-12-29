import SwiftUI
import UIKit

// MARK: - Удаление: лист подтверждения объекта, меню «Удалить» для карточек и «Удалено · Вернуть» для списков.
// Логика — Core/DataDeletion.swift и Core/DataDeletion+App.swift.

/// Лист «Удалить объект»: что в нём есть, почему лучше в архив и «Держите, чтобы удалить». Месяц объект лежит в «Удалённом».
struct DeleteProjectSheet: View {
    let summary: DeletionSummary
    /// Чей снимок показать; nil — в примере для снимка экрана.
    var object: ProjectWorkspace?
    /// Другие люди видят объект: доступ закроется сразу.
    var shared = false
    /// nil — объект уже в архиве.
    var onArchive: (() -> Void)?
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
                Text("Удалить объект").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    picture
                    if !numbers.isEmpty { MaketNumbers(items: numbers) }
                    rows
                    Text(footnote).font(.subheadline).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
                .readableWidth(720)
            }
            .scrollBounceBehavior(.basedOnSize)
            HoldButton(title: "Держите, чтобы удалить") { onDelete(); dismiss() }
                .padding(.horizontal, 20).padding(.vertical, 12).readableWidth(720)
        }
        .screenBackground()
        .presentationDetents([.large])
    }

    private var picture: some View {
        Color.clear.frame(height: 172)
            .overlay { if let object { ObjectCover(object: object) } else { Image("room-before").resizable().scaledToFill() } }
            .overlay { LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.75)], startPoint: UnitPoint(x: 0.5, y: typeSize.isBig ? 0.1 : 0.5), endPoint: UnitPoint(x: 0.5, y: typeSize.isBig ? 0.7 : 1)) }
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: summary.name).maketFont(24, .semibold, relativeTo: .title2).tracking(-0.7).foregroundStyle(Theme.onScene)
                    .lineLimit(2).minimumScaleFactor(0.7).padding(18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .combine)
    }

    /// Три самых заметных: чего в объекте больше всего.
    private var numbers: [(value: String, label: String)] {
        summary.rows.prefix(typeSize.isBig ? 2 : 3).map { ("\($0.count)", $0.group.short.tr) }
    }

    private var rows: some View {
        MaketActionGroup {
            if let onArchive {
                MaketActionRow(symbol: "archivebox", title: "Лучше в архив", detail: "не мешает, но цел", separator: true) { onArchive(); dismiss() }
            }
            if shared {
                MaketActionRowLabel(symbol: "eye.slash", title: "Другие его больше не увидят", detail: "доступ закроется сразу", chevron: false, separator: true)
                    .accessibilityElement(children: .combine)
            }
            MaketActionRowLabel(symbol: "star", title: "Оплаченное не пропадёт", detail: paidText, chevron: false)
                .accessibilityElement(children: .combine)
        }
    }

    private var paidText: String {
        summary.paid > 0 ? String(format: "оплаченного здесь: %lld, останется в «Кредитах»".tr, summary.paid) : "рендеры и файлы останутся в «Кредитах»"
    }

    private var footnote: LocalizedStringKey { "30 дней его можно вернуть: он будет в «Удалённом»." }
}

// MARK: Объект: `.deleteProjectSheet(item: $objectToDelete)`

private struct DeleteProjectSheetModifier: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var workspace: ProjectWorkspace?
    @State private var preview: ProjectDeletionPreview?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onChange(of: workspace?.id) { _, id in
                guard let id else { return }
                preview = DataDeletionCenter.preview(id, store: store)
                if preview == nil { workspace = nil }
            }
            .sheet(item: $preview, onDismiss: { workspace = nil }) { item in
                let object = store.projectWorkspaces.first { $0.id == item.id }
                DeleteProjectSheet(summary: item.summary, object: object, shared: ObjectSync.code(item.id) != nil || object?.works?.links.contains(where: \.isOpen) == true,
                                   onArchive: MaketObjectArchive.shared.contains(item.id) ? nil : { archive(item.id) }) { trash(item) }
            }
    }

    private func archive(_ id: UUID) {
        Haptics.success()
        withAnimation(reduceMotion ? nil : .snappy) { store.archiveObject(id) }
    }

    /// Из списка — сразу, насовсем — через месяц.
    private func trash(_ item: ProjectDeletionPreview) {
        let store = store
        withAnimation(reduceMotion ? nil : .snappy) { store.trashObject(item.id) }
        UndoCenter.shared.deleted("Объект удалён".tr, gone: { store.closeTrashed(item.id) }) { MaketObjectArchive.shared.restore(item.id) }
    }
}

extension View {
    /// Лист подтверждения удаления объекта (вместо confirmationDialog): что в нём есть и «Держите, чтобы удалить».
    func deleteProjectSheet(item: Binding<ProjectWorkspace?>) -> some View { modifier(DeleteProjectSheetModifier(workspace: item)) }

    /// Меню «Удалить» по долгому нажатию + подтверждение (карточки «Недавних», плитки). nil — без меню.
    func deleteMenu(_ item: DeletableItem?, title: String) -> some View { modifier(DeleteMenuModifier(item: item, title: title)) }
}

// MARK: Карточка: «Удалить» в меню

private struct DeleteMenuModifier: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let item: DeletableItem?
    let title: String
    @State private var asking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let item {
            content
                .contextMenu {
                    Button(role: .destructive) { asking = true } label: { Label("Удалить", systemImage: "trash") }
                }
                .confirmationDialog(String(format: "Удалить «%@»?".tr, title), isPresented: $asking, titleVisibility: .visible) {
                    Button("Удалить", role: .destructive) {
                        withAnimation(reduceMotion ? nil : .snappy) { UndoCenter.shared.delete(item, title: title, store: store) }
                        Haptics.success()
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    if DataDeletionCenter.isPaid(item) { Text(DataDeletion.paidStays.tr) }
                }
        } else {
            content
        }
    }
}

// MARK: Скриншот «delete-confirm»: лист с примером

struct DeleteConfirmDemoRoute: View {
    static let summary = DeletionSummary(name: "Квартира на Ленина", rows: [
        .init(group: .rooms, count: 4), .init(group: .renders, count: 9), .init(group: .walks, count: 2),
        .init(group: .panoramas, count: 3), .init(group: .estimates, count: 2), .init(group: .photos, count: 14),
        .init(group: .work, count: 11),
    ], paid: 7)

    var body: some View {
        Color.clear
            .screenBackground()
            .sheet(isPresented: .constant(true)) { DeleteProjectSheet(summary: Self.summary, shared: true, onArchive: {}) {} }
    }
}

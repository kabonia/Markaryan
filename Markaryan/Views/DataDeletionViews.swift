import SwiftUI
import UIKit

// MARK: - Удаление: лист подтверждения объекта, меню «Удалить» для карточек и «Удалено · Вернуть» для списков.
// Логика — Core/DataDeletion.swift и Core/DataDeletion+App.swift.

/// Лист «Удалить объект?»: что именно удалится (по группам) и что оплаченное останется в «Оплаченных».
struct DeleteProjectSheet: View {
    let summary: DeletionSummary
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if !summary.rows.isEmpty { contents }
                paidCard
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 16)
            .readableWidth()
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { MeshBackground() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            GradientIconTile("trash.fill", palette: .pink, size: 56)
            Text(String(format: "Удалить «%@»?".tr, summary.name))
                .font(.title2.weight(.heavy)).tracking(-0.5).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Объект пропадёт отовсюду: с главной, из «Недавних», списков и экрана блокировки. Вернуть его будет нельзя.")
                .font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Удалится").captionStyle()
            VStack(spacing: 0) {
                ForEach(Array(summary.rows.enumerated()), id: \.element.id) { index, row in
                    DeletionGroupRow(row: row, last: index == summary.rows.count - 1)
                }
            }
            .softCard()
        }
    }

    private var paidCard: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile("archivebox.fill", palette: .green, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text("Оплаченное не пропадёт").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Text(paidText).font(.footnote).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var paidText: String {
        summary.paid > 0
            ? String(format: "Оплаченные результаты (%lld) перейдут в «Профиль → История кредитов → Оплаченные». Открыть, сохранить или удалить навсегда — там.".tr, summary.paid)
            : "Всё оплаченное — рендеры, 360°, прогулки, сметы — после удаления хранится в «Профиль → История кредитов → Оплаченные».".tr
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button {
                Haptics.warning()
                onDelete()
                dismiss()
            } label: {
                Label("Удалить объект", systemImage: "trash")
                    .font(.headline).foregroundStyle(Theme.onStatus)
                    .frame(maxWidth: .infinity).frame(minHeight: 54)
                    .background(Theme.danger, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                    .shadow(color: Theme.danger.opacity(0.28), radius: 12, y: 6)
            }
            .buttonStyle(PremiumPressStyle())
            Button { Haptics.tap(); dismiss() } label: {
                Text("Отмена").font(.headline).foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity).frame(minHeight: 50)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }
}

/// Строка «что удалится»: плитка, название группы, сколько.
private struct DeletionGroupRow: View {
    let row: DeletionSummary.Row
    let last: Bool

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(row.group.symbol, palette: IconPalette(rawValue: row.group.palette) ?? .slate, size: 34)
            Text(row.group.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text("\(row.count)").font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 60) }
        }
        .accessibilityElement(children: .combine)
    }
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
                DeleteProjectSheet(summary: item.summary) {
                    withAnimation(reduceMotion ? nil : .snappy) { DataDeletionCenter.deleteProject(item.id, store: store) }
                    Haptics.success()
                }
            }
    }
}

extension View {
    /// Лист подтверждения удаления объекта (вместо confirmationDialog): что удалится и что оплаченное останется в архиве.
    func deleteProjectSheet(item: Binding<ProjectWorkspace?>) -> some View { modifier(DeleteProjectSheetModifier(workspace: item)) }

    /// Меню «Удалить» по долгому нажатию + подтверждение (карточки «Недавних», плитки). nil — без меню.
    func deleteMenu(_ item: DeletableItem?, title: String) -> some View { modifier(DeleteMenuModifier(item: item, title: title)) }

    /// Плашка теперь общая (`UndoCenter`): своей экран не рисует. Осталось для списков на `UndoDeleteQueue`.
    func undoDeleteToast(_ queue: UndoDeleteQueue) -> some View { self }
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
                        withAnimation(reduceMotion ? nil : .snappy) { DataDeletionCenter.delete(item, store: store) }
                        Haptics.success()
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    if DataDeletionCenter.isPaid(item) { Text("Оплаченное останется в «Оплаченных».") }
                }
        } else {
            content
        }
    }
}

// MARK: Списки с отложенным удалением

/// Отложенное удаление: элемент сразу пропадает из списка, а стирается, когда ушла общая плашка «Удалено · Отменить»
/// (10 секунд). Плашка живёт дольше экрана: ушли из списка — «Отменить» ещё работает.
/// Новым спискам — `UndoCenter.shared.delete(.myFile(url), title:, store:) { перечитать }`.
@MainActor final class UndoDeleteQueue: ObservableObject {
    /// Что не показывать в списке (удаляется или уже удалено).
    @Published private(set) var hidden: Set<String> = []
    /// «Уменьшение движения» — без анимации.
    private var motion: Animation? { UIAccessibility.isReduceMotionEnabled ? nil : .snappy }

    func delete(id: String, title: String, commit: @escaping () -> Void) {
        withAnimation(motion) { _ = hidden.insert(id) }
        UndoCenter.shared.deleted(String(format: "«%@» удалено".tr, title), gone: commit) { [self] in
            withAnimation(motion) { _ = hidden.remove(id) }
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
            .sheet(isPresented: .constant(true)) { DeleteProjectSheet(summary: Self.summary) {} }
    }
}

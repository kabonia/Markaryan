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
        .background(Theme.background.ignoresSafeArea())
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
                    .font(.headline).foregroundStyle(.white)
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

    /// Плашка «Удалено · Вернуть» снизу экрана.
    func undoDeleteToast(_ queue: UndoDeleteQueue) -> some View { modifier(UndoDeleteToastModifier(queue: queue)) }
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
                    if DataDeletionCenter.isPaid(item) { Text("Оплаченное останется в «Профиль → История кредитов → Оплаченные».") }
                }
        } else {
            content
        }
    }
}

// MARK: «Удалено · Вернуть»

/// Отложенное удаление: элемент сразу пропадает из списка, через 4 с удаляется по‑настоящему; «Вернуть» — отменить.
@MainActor final class UndoDeleteQueue: ObservableObject {
    struct Pending: Identifiable, Equatable {
        let id: String
        let title: String
    }

    @Published private(set) var pending: Pending?
    /// Что не показывать в списке (удаляется или уже удалено).
    @Published private(set) var hidden: Set<String> = []
    private var commit: (() -> Void)?
    private var timer: Task<Void, Never>?
    /// «Уменьшение движения» — без анимации.
    private var motion: Animation? { UIAccessibility.isReduceMotionEnabled ? nil : .snappy }

    func delete(id: String, title: String, commit: @escaping () -> Void) {
        flush()
        withAnimation(motion) {
            hidden.insert(id)
            pending = Pending(id: id, title: title)
        }
        self.commit = commit
        Haptics.success()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func undo() {
        timer?.cancel()
        commit = nil
        withAnimation(motion) {
            if let id = pending?.id { hidden.remove(id) }
            pending = nil
        }
        Haptics.tap()
    }

    /// Удалить сейчас (истекло время, новое удаление, ушли с экрана).
    func flush() {
        timer?.cancel()
        let run = commit
        commit = nil
        if pending != nil { withAnimation(motion) { pending = nil } }
        run?()
    }
}

private struct UndoDeleteToastModifier: ViewModifier {
    @ObservedObject var queue: UndoDeleteQueue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let pending = queue.pending {
                    UndoDeleteToast(title: pending.title) { queue.undo() }
                        .padding(.bottom, 12)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .id(pending.id)
                }
            }
            .onDisappear { queue.flush() }
    }
}

struct UndoDeleteToast: View {
    let title: String
    var onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.fill").font(.subheadline).foregroundStyle(Theme.muted)
            Text(String(format: "«%@» удалено".tr, title)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 4)
            Button(action: onUndo) {
                Text("Вернуть").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 14).padding(.vertical, 8).background(Theme.accentGradient, in: Capsule())
            }
            .buttonStyle(PremiumPressStyle())
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .glassCard(radius: 26)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Вернуть"), onUndo)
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

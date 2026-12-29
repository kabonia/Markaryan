import SwiftUI

// MARK: - «Чего нет в проекте» и «Что забыли вписать»: забытые работы сразу с ценой
// Цена — Core/ForgottenWorks.swift, по объёмам этой же сметы. Одна карточка на готовую смету и на смету мастера.

struct ForgottenWorksPanel: View {
    /// Русский ключ.
    let title: String
    /// Русский ключ: почему это важно сейчас.
    let note: String
    let items: [ForgottenWorks.Priced]
    /// Кнопка на всё сразу: русский ключ.
    let button: String
    let icon: String
    /// Касание строки: вписать цену или убрать. nil — строки не нажимаются.
    var open: ((ForgottenWorks.Priced) -> Void)? = nil
    /// «Не нужно» у строки.
    var skip: ((ForgottenWorks.Priced) -> Void)? = nil
    let all: () -> Void

    var body: some View {
        let total = ForgottenWorks.total(items)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text(note.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) { ForEach(items) { row($0, last: $0.id == items.last?.id) } }
            if total > 0 {
                HStack(alignment: .firstTextBaseline) {
                    Text("Вместе").font(.body).foregroundStyle(Theme.inkSecondary)
                    Spacer(minLength: 8)
                    Text(verbatim: "+ ≈ " + MoneyText.short(total)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.danger)
                }
            }
            // Цен нет, а строки не нажимаются — кнопка остаётся: внести или спросить можно и без суммы.
            if total > 0 || open == nil { MaketButton(title: button, icon: icon, primary: false, fill: true, action: all) }
            if total > 0 { Text("Цена примерная: обычная для города по объёмам этой сметы.").font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func row(_ item: ForgottenWorks.Priced, last: Bool) -> some View {
        HStack(spacing: 8) {
            Button { Haptics.tap(); open?(item) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: item.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Text(verbatim: item.sum.map { "≈ " + MoneyText.short($0) } ?? "цена?".tr).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(item.sum == nil ? Theme.muted : Theme.ink)
                }
                .padding(.vertical, 10).frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(open == nil)
            .accessibilityElement(children: .combine)
            if let skip {
                Button { Haptics.selection(); withAnimation(.snappy) { skip(item) } } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 40, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(format: "Не нужно: %@".tr, item.title.tr)))
            }
        }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
    }
}

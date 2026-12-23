import SwiftUI
import UIKit

// MARK: - «Документы» объекта: что уже есть и откуда сделать новое. Сами ничего не считают — ведут в настоящие места.

/// Документы объекта: готовые сразу (смета, чертежи, план DXF, 3D‑модель, акт скрытых работ), сметы по документам,
/// договор и платежи, приёмка — и «Экспорт и отправка».
struct MaketObjectDocsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var billing = BillingCenter.shared
    @State private var export: Set<ExportSendSheet.Format>?
    @State private var estimate: String?
    @State private var media = false
    @State private var launch: ShowcaseItem?
    @State private var watch: ShowcaseStart?

    private struct Ready: Identifiable {
        let format: ExportSendSheet.Format
        /// Русские ключи.
        let title: String
        let note: String
        let badge: String
        var id: String { format.rawValue }
    }

    private let ready: [Ready] = [
        Ready(format: .smeta, title: "Смета", note: "по комнатам, с ценами города", badge: "PDF"),
        Ready(format: .drawings, title: "Чертежи", note: "планы, развёртки, размеры", badge: "PDF"),
        Ready(format: .dxf, title: "План квартиры", note: "для AutoCAD и проектировщика", badge: "DXF"),
        Ready(format: .model, title: "3D‑модель", note: "квартира целиком", badge: "3D"),
        Ready(format: .act, title: "Акт скрытых работ", note: "с фото до закрытия стен", badge: "PDF"),
        Ready(format: .csv, title: "Таблица сметы", note: "для Excel и Numbers", badge: "CSV"),
    ]

    private var estimates: [ObjectLinks.Link] {
        guard let object = store.activeProjectID else { return [] }
        return links.items(in: object, kind: .docEstimate).sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MaketTopBar(title: "Документы".tr, subtitle: store.projectDisplayName, trailingCaption: "Ещё", back: { dismiss() }) {
                    Button { export = [.smeta, .act] } label: { Label("Экспорт и отправка", systemImage: "square.and.arrow.up") }
                    Button { media = true } label: { Label("Фото и файлы", systemImage: "photo.on.rectangle") }
                }
                section("Готовы сразу · бесплатно")
                VStack(spacing: 0) {
                    ForEach(Array(ready.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 62) }
                        docRow(badge: item.badge, title: item.title.tr, note: item.note.tr) { export = [item.format] }
                    }
                }
                .padding(.horizontal, 14)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

                section("Договор и приёмка")
                VStack(spacing: 0) {
                    docRow(symbol: "signature", title: "Договор с мастером".tr, note: "сроки, цена и платежи по этапам".tr) { open(.contracts) }
                    Divider().overlay(Theme.hairline).padding(.leading, 62)
                    docRow(symbol: "banknote", title: "Платежи по договору".tr, note: "этапы, суммы и сроки".tr) {
                        MoneyHubSection.payments.open(in: store)
                    }
                    Divider().overlay(Theme.hairline).padding(.leading, 62)
                    docRow(symbol: "checkmark.shield", title: "Акт приёмки".tr, note: "проверка по нормам и подпись".tr, price: price("acceptance")) {
                        launch = ShowcaseItem.all.first { $0.id == "acceptance" }
                    }
                    Divider().overlay(Theme.hairline).padding(.leading, 62)
                    docRow(symbol: "doc.text.magnifyingglass", title: "Проверка сметы бригады".tr, note: "по фото или PDF".tr, price: price("quoteCheck")) {
                        launch = ShowcaseItem.all.first { $0.id == "quoteCheck" }
                    }
                }
                .padding(.horizontal, 14)
                .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

                section("Сметы по документам")
                if estimates.isEmpty {
                    docRow(symbol: "doc.on.doc", title: "Смета по чертежам".tr, note: "загрузите чертежи или ТЗ — ИИ посчитает объёмы и цены".tr,
                           price: price("docs")) {
                        launch = ShowcaseItem.all.first { $0.id == "docs" }
                    }
                    .padding(.horizontal, 14)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(estimates.enumerated()), id: \.element.id) { index, link in
                            if index > 0 { Divider().overlay(Theme.hairline).padding(.leading, 62) }
                            docRow(badge: "PDF", title: link.title, note: link.subtitle ?? link.addedAt.formatted(date: .abbreviated, time: .omitted)) {
                                estimate = link.itemID
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Документы объекта")
        .navigationDestination(item: $estimate) { DocEstimateResultLoader(id: $0) }
        .navigationDestination(isPresented: $media) { FilesView() }
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        .sheet(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } })) {
            ExportSendSheet(planID: nil, formats: export ?? [.smeta, .act])
        }
    }

    private func section(_ title: String) -> some View {
        Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            .padding(.top, 4).padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    /// Цена функции витрины чипом — как в «Что умеет приложение» («4 кр.», «бесплатно»); nil — цены нет или она не пришла.
    private func price(_ id: String) -> CatalogPriceLabel? {
        FeatureCatalog.label(FeatureCatalog.price(of: id), billing: billing)
    }

    /// Строка документа: слева значок формата («PDF») или стеклянный значок, название, подпись, справа цена (у платного) и шеврон.
    private func docRow(badge: String? = nil, symbol: String? = nil, title: String, note: String, price: CatalogPriceLabel? = nil,
                        action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                if let badge {
                    Text(verbatim: badge).font(.footnote.weight(.heavy)).foregroundStyle(Theme.accentDeep)
                        .frame(width: 40, height: 46)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else if let symbol, let glass = GlassIcon.name(forSymbol: symbol, size: 44) {
                    GlassIconImage(name: glass, size: 44, radius: 13)
                } else if let symbol {
                    Image(systemName: symbol).font(.headline).foregroundStyle(Theme.accentDeep)
                        .frame(width: 44, height: 44)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(note).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                if let price { CatalogPriceChip(label: price) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Общие детали

/// Пустое состояние: стеклянный значок, заголовок и одна фраза.
struct MaketObjectEmptyCard: View {
    let icon: String
    /// Русские ключи.
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            MaketShelfClipIcon(name: icon, size: 72, playing: true)
            Text(title.tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

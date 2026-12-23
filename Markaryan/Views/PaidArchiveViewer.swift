import SwiftUI
import AVKit

// MARK: - «Удалённые»: просмотр оплаченного, которое убрали со своего места
// Картинки листаются, видео играет, смета открывается сметой, проверка сметы, счёт, размеры и цены — строками, дизайн —
// картинкой и списком отделки. Архив — Core/PaidArchive.swift, дизайн в нём — Core/DesignArchive.swift.

struct PaidArchiveViewer: View {
    let item: PaidArchiveItem
    /// Дизайн: вернуть комнату в объект (экран закрываем сами).
    var giveBack: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    private var urls: [URL] { PaidArchive.files(item) }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(item.title.tr)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(items: urls) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel(Text("Отправить"))
                    }
                }
        }
    }

    @ViewBuilder private var content: some View {
        let images = urls.filter { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }
        if DesignArchive.isDesign(item), let room = DesignArchive.room(item) {
            ArchivedDesign(room: room, images: images) {
                dismiss()
                giveBack?()
            }
        } else if let saved = SavedResult.archived(item) {
            ArchivedResult(result: saved, images: images)
        } else if let estimate = smeta {
            DocEstimateResultView(result: estimate)
        } else if let video = urls.first(where: { ["mp4", "mov"].contains($0.pathExtension.lowercased()) }) {
            VideoPlayer(player: player)
                .onAppear { player = AVPlayer(url: video); player?.play() }
                .onDisappear { player?.pause() }
                .modifier(VideoSound(url: video))
        } else if !images.isEmpty {
            TabView { ForEach(images, id: \.self) { ArchiveImage(url: $0) } }
                .tabViewStyle(.page)
                .background(Color.black)
        } else {
            MaketEmptyState(symbol: "doc", title: "Файл нельзя показать здесь", text: "Откройте его кнопкой «Отправить» вверху.", page: true)
        }
    }

    private var smeta: DocEstimateResult? {
        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "json" }), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DocEstimateResult.self, from: data)
    }
}

private struct ArchiveImage: View {
    let url: URL
    var body: some View {
        if let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.black
        }
    }
}

/// Оплаченный вариант дизайна: картинка, стиль и отделка; «Вернуть комнату» кладёт её обратно в объект.
private struct ArchivedDesign: View {
    let room: FloorPlan
    let images: [URL]
    let giveBack: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ArchivePictures(images: images)
                if let design = room.proposals.last {
                    Text(verbatim: design.style.isEmpty ? design.title : design.style).screenTitleStyle()
                    if !design.summary.isEmpty {
                        Text(verbatim: design.summary).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ArchiveLines(lines: finishes(design))
                }
            }
            .padding(16).readableWidth(720)
        }
        .screenBackground()
        .maketPinned { PrimaryButton(title: "Вернуть комнату", icon: "arrow.uturn.backward", action: giveBack) }
    }

    private func finishes(_ design: DesignProposal) -> [ArchiveLine] {
        var lines: [ArchiveLine] = []
        lines.append(ArchiveLine(name: "Пол".tr, value: design.floor.material))
        lines.append(ArchiveLine(name: "Стены".tr, value: design.walls.material))
        lines.append(ArchiveLine(name: "Потолок".tr, value: design.ceiling.material))
        return lines.filter { !$0.value.isEmpty }
    }
}

/// Проверка сметы, счёт по фото, размеры и цены — тем же, что было на их экране, но только посмотреть.
private struct ArchivedResult: View {
    let result: SavedResult
    let images: [URL]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let total { Text(verbatim: total).screenTitleStyle() }
                if let note { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted) }
                ArchiveLines(lines: lines)
                ArchivePictures(images: images)
            }
            .padding(16).readableWidth(720)
        }
        .screenBackground()
    }

    private var total: String? {
        switch result {
        case .quote(let record):
            let sum = record.lines.reduce(0) { $0 + $1.total }
            return sum > 0 ? MoneyText.full(sum) : nil
        case .count(let record): return String(format: "%lld шт.".tr, record.parts.reduce(0) { $0 + $1.count })
        case .sizes(let record):
            let sides = [record.length, record.width, record.height].filter { !$0.isEmpty }
            return sides.isEmpty ? nil : sides.joined(separator: " × ") + " " + "м".tr
        case .prices, .market: return nil
        }
    }

    private var note: String? {
        switch result {
        case .prices(let record): return record.prices.city
        case .market(let found): return found.city
        case .quote, .count, .sizes: return nil
        }
    }

    private var lines: [ArchiveLine] {
        switch result {
        case .quote(let record): return record.lines.map { ArchiveLine(name: $0.name, value: $0.price == 0 ? "" : MoneyText.full($0.total)) }
        case .prices(let record): return rows(record.prices.entries.values.map(\.row).sorted { $0.name < $1.name })
        case .market(let found): return rows(found.items)
        case .count, .sizes: return []
        }
    }

    private func rows(_ items: [MarketEstimateRow]) -> [ArchiveLine] {
        items.map { row in
            guard row.hasPrice, let price = row.typical else { return ArchiveLine(name: row.name, value: "цену не нашли".tr) }
            let unit = row.unit.map { " / " + $0 } ?? ""
            return ArchiveLine(name: row.name, value: MoneyText.full(price) + unit)
        }
    }
}

private struct ArchiveLine: Hashable {
    let name: String
    let value: String
}

private struct ArchiveLines: View {
    let lines: [ArchiveLine]

    var body: some View {
        if !lines.isEmpty {
            LazyVStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(verbatim: line.name).font(.body).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: line.value).font(.body.weight(.bold)).foregroundStyle(Theme.ink).multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 14)
            .softCard()
        }
    }
}

private struct ArchivePictures: View {
    let images: [URL]

    var body: some View {
        ForEach(images, id: \.self) { url in
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
        }
    }
}

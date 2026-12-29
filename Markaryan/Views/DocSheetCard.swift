import SwiftUI
import UIKit

// MARK: - Загруженный файл — крупно
// Человек видит, что открылось то самое, и говорит задание, глядя на него. Касание — все страницы во весь экран.

/// Начало первой страницы: `large` — во всю ширину, пока ждём слов человека; потом строкой, чтобы рядом был ответ.
struct DocSheetCard: View {
    let doc: DocAttachment
    var large = true
    let remove: () -> Void
    @State private var sheet: UIImage?
    @State private var looked = false
    @State private var open = false

    var body: some View {
        Group {
            if large {
                VStack(alignment: .leading, spacing: 0) {
                    Button { show() } label: { picture.frame(height: 210).overlay(alignment: .bottomLeading) { badge.padding(12) } }
                        .buttonStyle(PressScaleStyle(scale: 0.99))
                    line.padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
                }
            } else {
                HStack(spacing: 12) {
                    Button { show() } label: { picture.frame(width: 64, height: 72).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                    line
                }
                .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 10)
            }
        }
        .softCard()
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .task(id: doc.id) { sheet = await Self.front(doc); looked = true }
        .fullScreenCover(isPresented: $open) { DocPagesView(doc: doc) }
        .transition(.opacity)
    }

    private func show() { Haptics.tap(); open = true }

    /// Лист виден сверху: там шапка и первые строки.
    private var picture: some View {
        Color.white
            .overlay(alignment: large ? .top : .topLeading) {
                if let sheet {
                    // В маленькой плитке — угол листа покрупнее: целый лист там — просто белый квадрат.
                    if large { Image(uiImage: sheet).resizable().scaledToFill() } else { Image(uiImage: sheet).resizable().scaledToFill().frame(width: 150) }
                } else if looked {
                    Image(systemName: "doc.questionmark").font(.title).foregroundStyle(.gray).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { ProgressView().tint(.gray).frame(maxHeight: .infinity) }
            }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(Text(String(format: "Открыть: %@".tr, doc.name)))
            .accessibilityAddTraits(.isButton)
    }

    private var badge: some View {
        Label { Text(String(format: "%@ видит файл".tr, AssistantMemory.shared.name)) } icon: { Image(systemName: "eye") }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
            .padding(.horizontal, 12).frame(minHeight: 34).background(Theme.darkGlass, in: Capsule())
            .accessibilityHidden(true)
    }

    private var line: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(large ? 1 : 2)
                Text(verbatim: doc.kind.plain.tr + " · " + doc.summary.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                if let notice = doc.notice { Text(verbatim: notice).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: remove) { Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel(Text(String(format: "Убрать: %@".tr, doc.name)))
        }
    }

    /// Первая страница. Таблица и текст — узким листом: буквы видно, не открывая файл.
    private static func front(_ doc: DocAttachment) async -> UIImage? {
        let input = HouseBuildBox(value: doc)
        return await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<UIImage?> in
            let doc = input.value
            if let data = doc.pages.first?.image, let image = UIImage(data: data) {
                let side = min(1, 1100 / max(1, image.size.width))
                return HouseBuildBox(value: image.preparingThumbnail(of: CGSize(width: image.size.width * side, height: image.size.height * side)) ?? image)
            }
            let words = doc.words.isEmpty ? doc.text : doc.words
            return HouseBuildBox(value: SheetPages.render(String(words.prefix(6000)), limit: 1, width: 760).first ?? doc.preview)
        }.value.value
    }
}

/// Все страницы файла: листать пальцем, приближать щипком.
struct DocPagesView: View {
    let doc: DocAttachment
    @Environment(\.dismiss) private var dismiss
    /// nil — ещё готовим.
    @State private var pages: [PicturePager.Page]?
    @State private var shown = ""
    @State private var bare = false

    /// Столько листов таблицы рисуем для просмотра.
    private static let limit = 20

    var body: some View {
        ZStack {
            Theme.scene.ignoresSafeArea()
            if let pages {
                if pages.isEmpty { MaketEmptyState(symbol: "doc.questionmark", title: "Лист не открылся", plain: true) } else {
                    PicturePager(pages: pages, shown: $shown) { withAnimation(.easeInOut(duration: 0.2)) { bare.toggle() } }
                }
            } else { ProgressView().tint(Theme.onScene) }
            if !bare {
                HStack(spacing: 10) {
                    CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
                    Text(verbatim: doc.name).font(.headline).foregroundStyle(Theme.onScene).lineLimit(1).frame(maxWidth: .infinity)
                    if let pages, pages.count > 1 { ViewerCounter(index: pages.firstIndex { $0.id == shown } ?? 0, count: pages.count) } else { Color.clear.frame(width: 44, height: 44) }
                }
                .padding(.horizontal, 16).padding(.top, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(bare)
        .task {
            let input = HouseBuildBox(value: doc)
            let files = await Task.detached(priority: .userInitiated) { Self.files(input.value) }.value
            shown = files.first?.path ?? ""
            pages = files.enumerated().map { index, url in
                PicturePager.Page(id: url.path, url: url, label: doc.name + ", " + String(format: "%lld из %lld".tr, index + 1, files.count))
            }
        }
    }

    /// Листы — картинками во временной папке: просмотрщик читает их по одному.
    nonisolated private static func files(_ doc: DocAttachment) -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("doc-pages/" + doc.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let words = doc.words.isEmpty ? doc.text : doc.words
        let images = doc.pages.isEmpty ? SheetPages.render(words, title: doc.name, limit: limit).compactMap { $0.jpegData(compressionQuality: 0.85) } : doc.pages.map(\.image)
        return images.enumerated().compactMap { index, data in
            let url = folder.appendingPathComponent("\(index).jpg")
            return (try? data.write(to: url)) == nil ? nil : url
        }
    }
}

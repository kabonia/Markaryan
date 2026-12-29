import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - «Снять», «Из галереи», «Файл» — один выбор на всё приложение
// Кнопками: `SourcePicker(camera: "Снять смету", limit: 4, files: true) { picked in … }`; снимок уже есть — `more: "Добавить страницу"`.
// Своя кнопка или пункт меню: `@State var source: PhotoSource?` и `.photoSource($source) { picked in … }` на экране.

/// Откуда взять снимок.
enum PhotoSource: String, Identifiable {
    case camera, gallery, file
    var id: String { rawValue }
    /// Камеры нет (симулятор, iPad без неё) — жёлтой становится галерея.
    @MainActor static var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
}

/// Выбранный снимок. `takenAt` — когда снят: камерой — сейчас, из галереи и файла — что записано в самом снимке; nil — неизвестно.
struct PickedPhoto: Identifiable {
    var id = UUID()
    let image: UIImage
    var takenAt: Date?
    /// Текст всего файла Excel или Word; стоит у первой его страницы.
    var words: String?
    /// Сколько страниц этого файла не взяли; стоит у последней взятой.
    var left = 0
}

struct SourcePicker: View {
    /// Русские ключи: «Снять смету», «Из галереи».
    let camera: String
    var gallery = "Из галереи"
    /// Сколько снимков взять за раз.
    var limit = 1
    /// Ещё и файл: картинка или PDF — страницами.
    var files = false
    /// Ещё и таблица: Excel и Word становятся страницами, как на бумаге.
    var tables = false
    /// Сколько страниц взять из PDF; nil — столько же, сколько снимков.
    var pages: Int? = nil
    /// Снимок уже есть: вместо трёх кнопок — одна белая с меню («Добавить страницу»).
    var more: String? = nil
    let pick: ([PickedPhoto]) -> Void

    @State private var source: PhotoSource?

    var body: some View {
        Group { if let more { menu(more) } else { buttons } }
            .photoSource($source, limit: limit, pages: pages, tables: tables, pick: pick)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            if PhotoSource.hasCamera {
                PrimaryButton(title: camera, icon: "camera") { source = .camera }
                second(gallery, "photo", .gallery)
            } else {
                PrimaryButton(title: gallery, icon: "photo") { source = .gallery }
            }
            if files { second(tables ? "Файл: PDF, Excel, Word" : "Файл или PDF", "doc", .file) }
        }
    }

    private func second(_ title: String, _ icon: String, _ next: PhotoSource) -> some View {
        Button { Haptics.tap(); source = next } label: { SecondaryActionLabel(title: title, icon: icon) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func menu(_ title: String) -> some View {
        Menu {
            PhotoSourceItems(source: $source, files: files, tables: tables)
        } label: {
            SecondaryActionLabel(title: title, icon: "plus")
        }
    }
}

/// Те же три пункта — для своего меню.
struct PhotoSourceItems: View {
    @Binding var source: PhotoSource?
    var files = false
    var tables = false

    var body: some View {
        if PhotoSource.hasCamera { Button { source = .camera } label: { Label("Снять", systemImage: "camera") } }
        Button { source = .gallery } label: { Label("Из галереи", systemImage: "photo") }
        if files { Button { source = .file } label: { Label(tables ? "Файл: PDF, Excel, Word" : "Файл или PDF", systemImage: "doc") } }
    }
}

extension View {
    /// Камера, галерея и файлы для своих кнопок: поставили `source` — открылось; снимки придут в `pick`, уже уменьшенные до 2 560 px.
    func photoSource(_ source: Binding<PhotoSource?>, limit: Int = 1, pages: Int? = nil, tables: Bool = false, pick: @escaping ([PickedPhoto]) -> Void) -> some View {
        modifier(PhotoSourceModifier(source: source, limit: limit, pages: pages ?? limit, tables: tables, pick: pick))
    }
}

private struct PhotoSourceModifier: ViewModifier {
    @Binding var source: PhotoSource?
    let limit: Int
    let pages: Int
    let tables: Bool
    let pick: ([PickedPhoto]) -> Void

    @State private var camera = false
    @State private var gallery = false
    @State private var file = false
    @State private var shot: UIImage?
    @State private var chosen: [PhotosPickerItem] = []
    /// Снимки из iCloud скачиваются не мгновенно — видно, что идёт.
    @State private var reading = false

    func body(content: Content) -> some View {
        content
            .overlay { if reading { ProgressView().padding(18).background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)) } }
            .onChange(of: source, initial: true) { _, wanted in open(wanted) }
            .fullScreenCover(isPresented: $camera, onDismiss: taken) { CameraCaptureView(image: $shot).ignoresSafeArea() }
            .photosPicker(isPresented: $gallery, selection: $chosen, maxSelectionCount: max(1, limit), selectionBehavior: .ordered, matching: .images)
            .onChange(of: chosen) { _, items in if !items.isEmpty { load(items) } }
            // Таблицу из мессенджера «Файлы» знают не всегда и показывают серой: разрешаем любой файл, а что с ним — скажем словами.
            .fileImporter(isPresented: $file, allowedContentTypes: tables ? [.item] : [.pdf, .image]) { result in
                if case .success(let url) = result { read(url) }
            }
    }

    private func open(_ wanted: PhotoSource?) {
        guard let wanted else { return }
        source = nil
        switch wanted {
        case .camera where MaketCamera.blocked:
            HelperCenter.shared.tell(AppNotice(kind: .access, scope: "camera", title: "Камера выключена".tr,
                                               text: "Разрешите камеру в Настройках iPhone или возьмите снимок из галереи.".tr, buttons: [.settings], at: Date()))
        case .camera: camera = true
        case .gallery: gallery = true
        case .file: file = true
        }
    }

    /// Камера закрылась — и только теперь отдаём снимок: экран может сразу показать свой лист.
    private func taken() {
        guard let image = shot else { return }
        shot = nil
        let input = HouseBuildBox(value: image)
        Task {
            let small = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: CountSession.fitted(input.value, maxSide: 2560)) }.value
            pick([PickedPhoto(image: small.value, takenAt: Date())])
        }
    }

    private func load(_ items: [PhotosPickerItem]) {
        chosen = []
        reading = true
        Task {
            var found: [PickedPhoto] = []
            for item in items {
                guard let data = await item.seenByNika() else { continue }
                let made = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: PickedPhoto(data)) }.value
                if let photo = made.value { found.append(photo) }
            }
            reading = false
            done(found, title: "Фото не открылось".tr, text: "Выберите другое или снимите ещё раз.".tr)
        }
    }

    private func read(_ url: URL) {
        reading = true
        NikaEyes.shared.saw(url)
        let limit = pages
        Task {
            let pages = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: PickedPhoto.pages(url, limit: limit)) }.value
            reading = false
            done(pages.value, title: "Файл не открылся".tr,
                 text: (tables ? "Подойдут PDF без пароля, Excel (.xlsx), Word (.docx) или фото." : "Нужна картинка или PDF без пароля. Можно и сфотографировать бумагу.").tr)
        }
    }

    private func done(_ photos: [PickedPhoto], title: String, text: String) {
        if photos.isEmpty {
            HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "photo-source", title: title, text: text, buttons: [], at: Date()))
        } else {
            HelperCenter.shared.worked("photo-source")
            pick(photos)
        }
    }
}

extension PickedPhoto {
    /// Снимок из данных файла: дату читаем до того, как данные стали картинкой, полный размер в память не раскрываем.
    init?(_ data: Data) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2560
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        self.init(image: UIImage(cgImage: picture), takenAt: PhotoDate.of(data))
    }

    /// Картинка — одна, у PDF, Excel и Word — первые `limit` страниц; сколько осталось — у последней (`left`).
    static func pages(_ url: URL, limit: Int) -> [PickedPhoto] {
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return (try? Data(contentsOf: url)).flatMap { PickedPhoto($0) }.map { [$0] } ?? []
        }
        let ext = url.pathExtension.lowercased()
        if ext != "pdf" {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count < 25_000_000, let text = FileWords.words(data, ext: ext) else { return [] }
            var pages = first(SheetPages.pages(text, title: url.lastPathComponent, limit: limit))
            guard !pages.isEmpty else { return [] }
            pages[0].words = String(text.prefix(QuoteReading.maxWords))
            // Текст ушёл целиком — ни одна страница не потеряна.
            if text.count <= QuoteReading.maxWords { pages[pages.count - 1].left = 0 }
            return pages
        }
        return first(PageImages.pages(url, limit: limit))
    }

    private static func first(_ file: (images: [UIImage], total: Int)) -> [PickedPhoto] {
        var pages = file.images.map { PickedPhoto(image: $0) }
        if !pages.isEmpty { pages[pages.count - 1].left = max(0, file.total - pages.count) }
        return pages
    }
}

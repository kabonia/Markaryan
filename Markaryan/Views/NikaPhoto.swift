import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Снимок к вопросу Нике
// «Снять» и «Из галереи» — системные окна поверх приложения: пока они открыты, Ники нет, а чат возвращается с тем же черновиком и
// снимком (`NikaDraft`). Показывает их UIKit, а не сам чат: спрятался бы он — вместе с ним закрылась бы и камера.
// Цена — на кнопке до отправки. Снимок и ответ остаются в разговоре: папка на разговор, удаляется вместе с ним.

@MainActor final class NikaPhotoPicker: NSObject {
    static let shared = NikaPhotoPicker()
    static var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// Снять. Камера запрещена — «Камера закрыта» и «Разрешить», галерея остаётся.
    func camera() {
        guard Self.hasCamera else { gallery(); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            VoiceAssistantModel.shared.send(.message(.cameraDenied))
        default:
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = self
            show(picker)
        }
    }

    /// Из галереи: выбор iPhone, доступ ко всем фото не нужен.
    func gallery() {
        var wanted = PHPickerConfiguration()
        wanted.filter = .images
        wanted.selectionLimit = 1
        let picker = PHPickerViewController(configuration: wanted)
        picker.delegate = self
        show(picker)
    }

    private func show(_ picker: UIViewController) {
        AssistantOverlay.shared.endTyping()
        AssistantOverlay.shared.appTopController()?.present(picker, animated: true) { AssistantOverlay.shared.look() }
    }

    private func took(_ image: UIImage?) {
        guard let image else { return }
        let box = HouseBuildBox(value: image)
        Task { NikaDraft.shared.photo = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: NikaPhotos.fitted(box.value)) }.value.value }
    }
}

extension NikaPhotoPicker: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        took(info[.originalImage] as? UIImage)
        picker.dismiss(animated: true)
    }
}

extension NikaPhotoPicker: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            let image = object as? UIImage
            DispatchQueue.main.async { MainActor.assumeIsolated { NikaPhotoPicker.shared.took(image) } }
        }
    }
}

// MARK: - Файлы

/// Снимки из переписки: папка на разговор, в резервную копию не попадают — как и сами разговоры.
enum NikaPhotos {
    private static func folder(_ talk: UUID) -> URL { UserDataPaths.assistantPhotos.appendingPathComponent(talk.uuidString, isDirectory: true) }
    static func url(_ name: String, in talk: UUID) -> URL { folder(talk).appendingPathComponent(name) }

    static func save(_ image: UIImage, in talk: UUID) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        let name = UUID().uuidString + ".jpg", folder = folder(talk)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { return nil }
        var root = UserDataPaths.assistantPhotos, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        return name
    }

    static func image(_ name: String, in talk: UUID) -> UIImage? { UIImage(contentsOfFile: url(name, in: talk).path) }

    static func remove(_ talk: UUID) { try? FileManager.default.removeItem(at: folder(talk)) }

    /// Папки разговоров, которых больше нет: удалили и не вернули, вытеснил пятидесятый.
    static func sweep(keeping talks: [UUID]) {
        let kept = Set(talks.map(\.uuidString))
        DispatchQueue.global(qos: .utility).async {
            let files = FileManager.default
            for name in (try? files.contentsOfDirectory(atPath: UserDataPaths.assistantPhotos.path)) ?? [] where !kept.contains(name) {
                try? files.removeItem(at: UserDataPaths.assistantPhotos.appendingPathComponent(name))
            }
        }
    }

    /// Длинная сторона не больше 1600: нейросети хватает, а разговор не раздувает память.
    static func fitted(_ image: UIImage) -> UIImage {
        let long = max(image.size.width, image.size.height) * image.scale
        guard long > 1_600 else { return image }
        let share = 1_600 / long
        let size = CGSize(width: image.size.width * image.scale * share, height: image.size.height * image.scale * share)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

// MARK: - Вид

/// Снимок над полем: видно, что уйдёт с вопросом; крестик убирает.
struct NikaAttachedPhoto: View {
    let photo: UIImage
    let remove: () -> Void

    var body: some View {
        Image(uiImage: photo)
            .resizable()
            .scaledToFill()
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel(Text("Снимок к вопросу"))
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.onHero)
                        .frame(width: 28, height: 28)
                        .background(Theme.heroPanel, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 14, y: -14)
                .accessibilityLabel(Text("Убрать снимок"))
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Снимок в переписке — над вопросом человека.
struct NikaTalkPhoto: View {
    let name: String
    let talk: UUID?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.panelRaised
            }
        }
        .frame(width: 200, height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityLabel(Text("Снимок к вопросу"))
        .task(id: name) {
            guard let talk else { return }
            let url = NikaPhotos.url(name, in: talk)
            image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let full = UIImage(contentsOfFile: url.path), full.size.width > 0, full.size.height > 0 else { return nil }
                let share = min(1, max(600 / full.size.width, 450 / full.size.height))
                return full.preparingThumbnail(of: CGSize(width: full.size.width * share, height: full.size.height * share)) ?? full
            }.value
        }
    }
}

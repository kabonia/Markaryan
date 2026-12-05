import SwiftUI

// MARK: - Широкие экраны: iPad и разложенный iPhone Duo (внутренний экран 7,6″ — «широкий» класс размера).
// Раскладку выбираем по классу размера, а не по ширине в точках (так советует Apple).

/// Колонка для чтения по центру: на широком экране текст и карточки не растягиваются во всю ширину.
struct ReadableWidth: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    var maxWidth: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        if sizeClass == .regular {
            content.frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
        } else {
            content
        }
    }
}

extension View {
    func readableWidth(_ maxWidth: CGFloat = 820) -> some View { modifier(ReadableWidth(maxWidth: maxWidth)) }
}

enum AdaptiveGrid {
    /// Плитки разделов: на телефоне две колонки, на широком экране — сколько помещается.
    static let tiles = [GridItem(.adaptive(minimum: 158), spacing: 12)]
    /// Мелкие цифры и показатели: на телефоне три колонки, шире — больше.
    static let stats = [GridItem(.adaptive(minimum: 96), spacing: 10)]
    /// Маленькие плитки‑кнопки («Новый проект», быстрые действия с `IconTileButton`): на телефоне четыре в ряд.
    static let quad = [GridItem(.adaptive(minimum: 76, maximum: 132), spacing: 10)]
    /// Карточки каталога и стилей с картинкой: на телефоне две колонки, шире — больше.
    static let catalog = [GridItem(.adaptive(minimum: 150), spacing: 12)]
}

// MARK: - Камера при любом повороте: iPhone держат вертикально, iPad — и горизонтально.

enum CameraOrientation {
    /// Как сейчас повёрнут интерфейс активного окна.
    @MainActor static var interface: UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.interfaceOrientation ?? .portrait
    }

    /// Ориентация кадра задней камеры: матрица лежит «альбомом вправо», поэтому вертикальный телефон — это `.right`.
    static func image(_ orientation: UIInterfaceOrientation) -> UIImage.Orientation {
        switch orientation {
        case .landscapeRight: return .up
        case .landscapeLeft: return .down
        case .portraitUpsideDown: return .left
        default: return .right
        }
    }

    /// Угол поворота видео (AVCaptureConnection.videoRotationAngle) для задней камеры.
    static func videoAngle(_ orientation: UIInterfaceOrientation) -> CGFloat {
        switch orientation {
        case .landscapeRight: return 0
        case .landscapeLeft: return 180
        case .portraitUpsideDown: return 270
        default: return 90
        }
    }
}

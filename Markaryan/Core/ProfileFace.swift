import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Картинка профиля
// Готовая, буква имени или своё фото. Что выбрано — `ProfileFace.key` в настройках, само фото — файл `Profile/face.jpg`; и то и другое
// живёт только на этом iPhone и уходит со «Стереть всё». Экран и хранение — Views/ProfileFaceView.swift, проверка — Tests/FirstRun.

enum ProfileFace: Hashable, Sendable {
    /// Готовая картинка: `Faces/face-<имя>` в каталоге картинок.
    case ready(String)
    case letter, photo

    static let key = "profile.face"
    /// Готовые — в том же порядке, что на экране. Первая стоит у всех, пока человек не выбрал свою.
    static let ready = ["helmet", "house", "tape", "woman", "man", "designer", "foreman", "redhead", "builder", "lady", "beaver", "cat", "fox", "raccoon", "dog"]
    static let start = ProfileFace.ready(ready[0])

    /// Что записано в настройках; пусто или незнакомо — каска.
    init(_ stored: String?) {
        switch stored {
        case "letter": self = .letter
        case "photo": self = .photo
        case let name? where Self.ready.contains(name): self = .ready(name)
        default: self = Self.start
        }
    }

    var stored: String {
        switch self {
        case .ready(let name): return name
        case .letter: return "letter"
        case .photo: return "photo"
        }
    }

    /// Как картинку назовёт VoiceOver — русский ключ.
    var title: String {
        switch self {
        case .letter: return "Буква имени"
        case .photo: return "Ваше фото"
        case .ready(let name): return Self.names[name] ?? "Каска"
        }
    }

    private static let names = ["helmet": "Каска", "house": "Дом", "tape": "Рулетка", "woman": "Девушка в каске", "man": "Мужчина с бородой", "designer": "Дизайнер в очках",
                                "foreman": "Прораб с усами", "redhead": "Рыжая мастерица", "builder": "Молодой строитель", "lady": "Дама в очках", "beaver": "Бобёр в каске",
                                "cat": "Кот в каске", "fox": "Лиса в шарфе", "raccoon": "Енот в очках", "dog": "Пёс в каске"]
}

// MARK: - Кадр в круге

/// Как снимок лежит под круглым окном. Сторона окна — единица; снимок целиком накрывает окно: пустых краёв не бывает.
struct FaceCrop: Equatable, Sendable {
    /// Ширина и высота снимка в окнах при `zoom` 1: короткая сторона — ровно окно.
    let width: Double, height: Double
    private(set) var zoom = 1.0
    /// Куда сдвинута середина снимка от середины окна.
    private(set) var x = 0.0, y = 0.0
    static let closest = 5.0

    /// Размеры снимка в точках. Лица ещё не нашли — окно стоит чуть выше середины: там оно чаще всего.
    init(width: Double, height: Double) {
        let short = max(1, min(width, height))
        self.width = max(1, width / short)
        self.height = max(1, height / short)
        move(0, (self.height - 1) * 0.2)
    }

    /// Нашли лицо (доли снимка, начало — слева сверху): оно по середине, вокруг — волосы и плечи.
    init(width: Double, height: Double, face: CGRect) {
        self.init(width: width, height: height)
        let tall = max(Double(face.height) * self.height, Double(face.width) * self.width)
        guard tall > 0 else { return }
        zoom = min(Self.closest, max(1, 0.5 / tall))
        x = (0.5 - Double(face.midX)) * self.width * zoom
        // Рамка лица кончается у бровей и подбородка — волосы выше неё, поэтому середину берём чуть выше.
        y = (0.5 - Double(face.midY) + Double(face.height) * 0.08) * self.height * zoom
        settle()
    }

    /// Сдвинуть пальцем — в долях окна.
    mutating func move(_ dx: Double, _ dy: Double) { x += dx; y += dy; settle() }

    /// Приблизить: точка окна (`atX`, `atY`, от середины) остаётся под пальцами.
    mutating func zoom(to wanted: Double, atX: Double = 0, atY: Double = 0) {
        let next = min(Self.closest, max(1, wanted)), k = next / zoom
        x = atX - (atX - x) * k
        y = atY - (atY - y) * k
        zoom = next
        settle()
    }

    /// Где лежит снимок, если сторона окна `side`: начало — левый верхний угол окна.
    func frame(_ side: Double) -> CGRect {
        let w = width * zoom * side, h = height * zoom * side
        return CGRect(x: side / 2 + x * side - w / 2, y: side / 2 + y * side - h / 2, width: w, height: h)
    }

    private mutating func settle() {
        let wide = (width * zoom - 1) / 2, tall = (height * zoom - 1) / 2
        x = min(wide, max(-wide, x))
        y = min(tall, max(-tall, y))
    }
}

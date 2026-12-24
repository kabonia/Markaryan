import Foundation

// MARK: - «Что где»: экскурсия по приложению — шесть подсказок
// Сама не открывается: её включают из «Помощи», просьбой в чате или Нике. Те же фразы — в памятке «Дома» («Как работает»).
// Каркас переставили — правится только этот список (проверка — Tests/FirstRun).

enum AppTour {
    /// Что подсвечено. Рамку места сообщает сам экран (`View.tourSpot`), вкладкам её считает панель.
    enum Place: Hashable, Sendable {
        case tab(Int)
        /// Название объекта в шапке — «Мои объекты».
        case object
        /// Лупа внизу и шар Ники.
        case search
    }

    struct Step: Identifiable, Hashable, Sendable {
        let place: Place
        let icon: String
        /// Русские ключи (экран переводит `.tr`).
        let title: String
        let text: String

        var id: Place { place }
        /// Какую вкладку открыть под подсказкой; nil — остаёмся, где были.
        var tab: Int? { if case .tab(let number) = place { return number } else { return nil } }
        /// Одной строкой для памятки «Дома», уже переведено: «Дизайн — как будет: комната в новом стиле…».
        var line: String {
            let words = text.tr
            return title.tr + " — " + words.prefix(1).lowercased() + words.dropFirst()
        }
    }

    /// Порядок — путь глаз: вкладки слева направо, потом верх экрана и лупа.
    static let steps: [Step] = [
        Step(place: .tab(0), icon: "house.fill", title: "Дом",
             text: "Ваш объект и одно ближайшее дело. Нажмите на окно дома — откроется комната или новая возможность."),
        Step(place: .tab(2), icon: "paintpalette.fill", title: "Дизайн",
             text: "Как будет: комната в новом стиле, прогулка по ней, мебель, материалы и чертежи."),
        Step(place: .tab(1), icon: "banknote.fill", title: "Деньги",
             text: "Сколько и на что: смета, закупка, чеки и платежи. Здесь же проверяют смету мастера."),
        Step(place: .tab(3), icon: "hammer.fill", title: "Работы",
             text: "Кто и когда: график, приёмка, отчёты и команда. Здесь же незаконченное и готовое."),
        Step(place: .object, icon: "square.stack.3d.up.fill", title: "Мои объекты",
             text: "Коснитесь названия объекта вверху — откроется список. Там же «Новый объект» и «Открыть по коду»."),
        Step(place: .search, icon: "magnifyingglass", title: "Поиск и Ника",
             text: "Лупа найдёт любую функцию, комнату и файл. Шар рядом — Ника: коснитесь и скажите, что сделать."),
    ]
}

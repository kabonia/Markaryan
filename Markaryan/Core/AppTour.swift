import Foundation

// MARK: - «Что где»: экскурсия по приложению — пять подсказок
// Сама не открывается: её включают из «Помощи», просьбой в чате или Нике. Те же фразы — в памятке «Дома» («Как работает»).
// Каркас переставили — правится только этот список (проверка — Tests/FirstRun).

enum AppTour {
    /// Что подсвечено. Рамку места сообщает сам экран (`View.tourSpot`), вкладкам её считает панель.
    enum Place: Hashable, Sendable {
        case tab(Int)
        /// Шар Ники в панели вкладок.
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

    /// Порядок — путь глаз: вкладки слева направо, потом шар Ники.
    static let steps: [Step] = [
        Step(place: .tab(0), icon: "house.fill", title: "Главная",
             text: "Всегда одна и та же. За каждым окном дома — ролик и одна функция: нажмите и попробуйте."),
        Step(place: .tab(5), icon: "square.grid.2x2.fill", title: "Объекты",
             text: "Всё, что вы начали: квартиры, дома и комнаты. Сверху — где остановились и кнопка «Продолжить»."),
        Step(place: .tab(1), icon: "banknote.fill", title: "Деньги",
             text: "Сколько осталось и куда ушло. Смета, закупка, чеки и платежи — в «Ещё»."),
        Step(place: .tab(3), icon: "hammer.fill", title: "Мастера",
             text: "Кто сегодня работает и что ждёт вас. График, приёмка, отчёты и договор — здесь же."),
        Step(place: .search, icon: "sparkles", title: "Ника",
             text: "Шар внизу найдёт любую функцию, комнату и файл — напишите или скажите. Она же сделает по вашей просьбе."),
    ]
}

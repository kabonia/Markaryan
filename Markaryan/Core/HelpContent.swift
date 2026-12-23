import Foundation

// MARK: - «Помощь»: частые вопросы и срок ответа — одним списком
// Экран один: поиск, вопрос Нике, видеоуроки, инструкции, эти вопросы и «Написать оператору». Ответ читают на месте, вместо
// адресов вида «Профиль → …» — кнопка, которая сразу открывает нужное. Проверка — Tests/FirstRun.

enum HelpContent {
    /// Одна строка о сроке — везде, где зовут оператора; русский ключ.
    static let operatorHours = "ответим за 2 часа, 9:00–21:00 по Москве"

    /// Куда ведёт кнопка под ответом.
    enum Place: String, CaseIterable, Sendable {
        case scanHelp, history, credits, access, city, nika, data, notifications
    }

    struct Question: Identifiable, Equatable, Sendable {
        let id: String
        /// Русские ключи (экран переводит `.tr`).
        let title: String
        let answer: String
        var place: Place? = nil
        var button: String? = nil
    }

    /// Порядок — по частоте: сначала то, с чем пишут в поддержку.
    static let questions: [Question] = [
        Question(id: "scan", title: "Не работает скан комнаты",
                 answer: "Скан есть на любом iPhone: на Pro обойдите комнату с камерой, на обычном отметьте углы пола. Нужны свет и доступ к камере. Не выходит — «По размерам».",
                 place: .scanHelp, button: "Как снимать"),
        Question(id: "refund", title: "Списались кредиты, а результата нет",
                 answer: "ИИ не справился — кредиты возвращаются сами, обычно сразу. В списке видно, что вернулось. Не вернулись — напишите оператору.",
                 place: .history, button: "На что ушли кредиты"),
        Question(id: "price", title: "Что бесплатно, а что за кредиты?",
                 answer: "Скан, рулетка, калькуляторы, чертежи и сметы по ценам города — бесплатно. Кредиты — только за работу ИИ, цена видна до запуска.",
                 place: .credits, button: "Кредиты и цены"),
        Question(id: "access", title: "Как дать доступ мастеру или семье?",
                 answer: "Близкому — код: он видит и правит всё, деньги тоже. Мастеру и подрядчику — ссылка: без бюджета и трат. Кто видит объект — в «Команде».",
                 place: .access, button: "Пригласить"),
        Question(id: "city", title: "Как поменять город и цены?",
                 answer: "Цены работ и материалов — по вашему городу. Смените его — суммы по комнатам пересчитаются сами, а сохранённые сметы останутся прежними.",
                 place: .city, button: "Выбрать город"),
        Question(id: "voice", title: "Как выключить ответы голосом?",
                 answer: "Настройки, раздел «Голос Ники». Ответы останутся на экране, без звука.",
                 place: .nika, button: "Голос Ники"),
        Question(id: "notify", title: "Не приходят уведомления",
                 answer: "Проверьте, что они разрешены на iPhone и что нужный вид включён.",
                 place: .notifications, button: "Уведомления"),
        Question(id: "data", title: "Где хранятся мои объекты?",
                 answer: "На этом iPhone и в его копии iCloud. Открыли объект по коду — копия без фото лежит и на сервере, пока вы не закроете доступ.",
                 place: .data, button: "Данные и аккаунт"),
        Question(id: "kind", title: "Квартира или дом — на что влияет?",
                 answer: "У квартиры за окнами — вид с вашего этажа. У дома — участок, фасад, кровля и макет снаружи."),
    ]

    /// Поиск по вопросам и ответам: каждое слово запроса, на языке приложения и по‑русски.
    static func find(_ query: String) -> [Question] {
        let words = query.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        guard !words.isEmpty else { return questions }
        return questions.filter { question in
            let text = [question.title, question.answer, question.title.tr, question.answer.tr].joined(separator: " ").lowercased()
            return words.allSatisfy(text.contains)
        }
    }
}

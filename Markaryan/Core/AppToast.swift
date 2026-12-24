import Foundation

// MARK: - Плашка внизу экрана: «Замечание удалено · Отменить», «Сохранено · Отправить»
//
// Одна на всё приложение: значок, текст и одна кнопка; 10 секунд, пока приложение на экране. Удалили подряд несколько
// записей — одна плашка «Удалено: 3», «Отменить» возвращает все. Здесь — слова и правила без экрана (Tests/Notices);
// показывает UndoCenter (Core/UndoCenter.swift), файлы удалённого ждут в UndoTrash.

struct AppToast: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        /// Удалили запись: кнопка «Отменить».
        case deleted
        /// Сделали быстрое действие (отметили оплату, скопировали объект): кнопка «Отменить».
        case done
        /// Сохранили файл или картинку: кнопка «Отправить» или «Открыть».
        case saved

        var symbol: String {
            switch self {
            case .deleted: return "trash.fill"
            case .done: return "arrow.uturn.backward.circle.fill"
            case .saved: return "checkmark.circle.fill"
            }
        }
    }

    /// Сколько плашка на экране. Озвучивание экрана: пока договорит и дойдёт до кнопки — вдвое дольше.
    static func seconds(voiceOver: Bool) -> Double { voiceOver ? 20 : 10 }
    static let undoTitle = "Отменить"

    var id = UUID()
    var kind: Kind
    /// Тексты уже переведены; кнопка — русский ключ, nil — без кнопки.
    var text: String
    /// Вторая фраза: «Осталась в «Оплаченных»».
    var note: String?
    var button: String?
    /// Сколько записей вернёт «Отменить».
    var count = 1

    /// Одной строкой: для плашки в одну строку и для озвучивания.
    var message: String { Phrases.line([text, note]) }

    /// Новая плашка поверх прежней: удаления подряд складываются (`many` — «Удалено: 3»), всё остальное заменяет.
    static func next(after old: AppToast?, _ new: AppToast, many: (Int) -> String) -> (toast: AppToast, merged: Bool) {
        guard let old, old.kind == .deleted, new.kind == .deleted else { return (new, false) }
        var toast = new
        toast.count = old.count + new.count
        toast.text = many(toast.count)
        // «Осталась в «Оплаченных»» — про одну запись; у нескольких разных не пишем.
        toast.note = nil
        return (toast, true)
    }
}

/// Удалённая запись, у которой плашка «Отменить» уже ушла: пока приложение открыто, её ещё можно вернуть в «Удалённом».
struct PastDeletion<Undo>: Identifiable {
    var id = UUID()
    /// Уже переведено: «Замечание удалено».
    var text: String
    var at: Date
    /// В каком объекте удалили: стёрли его — возвращать некуда.
    var object: UUID?
    var undo: Undo

    /// Больше не держим: в памяти лежит сама запись.
    static var limit: Int { 30 }

    /// Свежие первыми; лишние старые уходят.
    static func adding(_ new: [PastDeletion], to old: [PastDeletion]) -> [PastDeletion] {
        Array((new.reversed() + old).prefix(limit))
    }
}

/// Записи, которые удаляются сразу, без долгих вопросов: что сказать после, а у двух — что спросить до.
enum DeletedRecord: String, CaseIterable, Sendable {
    case act, remark, report, work, check, estimate, model, receipt, houseWalk, delivery, conversation, chat, proposal, count, room

    /// Русский ключ плашки.
    var message: String {
        switch self {
        case .act: return "Акт удалён"
        case .remark: return "Замечание удалено"
        case .report: return "Отчёт удалён"
        case .work: return "Работа удалена из графика"
        case .check: return "Проверка удалена"
        case .estimate: return "Смета удалена"
        case .model: return "3D‑модель удалена"
        case .receipt: return "Чек убран"
        case .houseWalk: return "Обход дома удалён"
        case .delivery: return "Поставка удалена"
        case .conversation: return "Разговор удалён"
        case .chat: return "Переписка очищена"
        case .proposal: return "Предложение удалено"
        case .count: return "Фото со счётом удалено"
        case .room: return "Комната удалена"
        }
    }

    /// Оплаченное не пропадает: через 10 секунд уходит в «Оплаченные».
    static let keptPaid = "Осталась в «Оплаченных»"

    /// Вопрос до удаления: у остальных хватает «Отменить».
    struct Question: Equatable, Sendable {
        var title: String
        var text: String
        var confirm = "Удалить"
        var cancel = "Оставить"
    }

    /// `signed` — на акте есть подпись; `sent` — обход дома уже отправлен.
    func question(signed: Bool = false, sent: Bool = false) -> Question? {
        switch self {
        case .act where signed: return Question(title: "Удалить акт с подписями?", text: "Подписи пропадут вместе с актом.")
        case .houseWalk where !sent:
            return Question(title: "Удалить неотправленный обход дома?", text: "Кадры и размеры сотрутся с iPhone — снимать придётся заново.")
        default: return nil
        }
    }
}

extension Array where Element: Identifiable {
    /// Вернуть удалённое на своё место. Уже вернулось (синхронизация, повторное «Отменить») — второй раз не добавляем;
    /// список успел измениться — на ближайшее место.
    mutating func putBack(_ item: Element, at index: Int) {
        guard !contains(where: { $0.id == item.id }) else { return }
        insert(item, at: Swift.min(Swift.max(0, index), count))
    }
}

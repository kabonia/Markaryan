import Foundation

// MARK: - Начало объекта: пуст ли он и как его назвать
// Первый объект приложение заводит само. «Новый объект» раньше добавлял рядом второй, а пустой «Мой объект» оставался
// в списке навсегда. Чистый Foundation, проверяется тестами (Tests/HomePath).

extension ProjectWorkspace {
    /// Имени человек ещё не дал: «Мой объект» и «Новый объект» придумало приложение.
    var isUnnamed: Bool { ["", "Мой объект", "Новый объект"].contains(passport.name.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// В объекте пусто: ни комнат, ни денег, ни дел, ни фото. На «Доме» тогда «С чего начнём?», а не карточка объекта.
    var isBlank: Bool {
        guard floorPlans.isEmpty, tasks.isEmpty, diary.isEmpty, projectPhotos.isEmpty, checklistDone.isEmpty else { return false }
        guard !budgetItems.contains(where: { $0.planned > 0 || $0.actual > 0 }), (budgetLimit ?? 0) <= 0 else { return false }
        guard !milestones.contains(where: \.completed), (paymentStages ?? []).isEmpty, (team ?? []).isEmpty else { return false }
        return (works?.isEmpty ?? true) && (money?.isEmpty ?? true)
    }

    /// «Новый объект» продолжает в этом же: он пуст, в паспорт и в бюджет человек ничего не вписал, снаружи к нему ничего не
    /// привязано и с ним не работают другие люди.
    func canBecomeNew(outside: MaketPath.Outside, shared: Bool) -> Bool {
        let written = [passport.address, passport.area, passport.notes]
        // Статьи, которые завело приложение, — «budget-0», «budget-1»…; свою статью без суммы новый объект не заберёт.
        let ownLines = budgetItems.contains { !$0.id.hasPrefix("budget-") || Int($0.id.dropFirst("budget-".count)) == nil }
        return isBlank && isUnnamed && !shared && outside.isEmpty && !ownLines && passport.stage == ObjectPassport().stage
            && written.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

extension ProjectKind {
    /// Пустой макет: «Здесь будет ваша квартира» — у дома и офиса своими словами. Русские ключи.
    var futureTitle: String {
        switch self {
        case .apartment: "Здесь будет ваша квартира"
        case .house: "Здесь будет ваш дом"
        case .premises: "Здесь будет ваше помещение"
        }
    }

    /// Как назвать все комнаты вместе, пока человек не вписал своё название. Русские ключи.
    var ownTitle: String {
        switch self {
        case .apartment: "Моя квартира"
        case .house: "Мой дом"
        case .premises: "Моё помещение"
        }
    }

    /// Кнопка «комнаты прочитаны — сохранить». Русские ключи.
    var createTitle: String {
        switch self {
        case .apartment: "Создать квартиру"
        case .house: "Создать дом"
        case .premises: "Создать помещение"
        }
    }
}

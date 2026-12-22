import SwiftUI
import UIKit

// MARK: - «Отменить»: последнее удаление или быстрое действие можно вернуть
//
// Одна плашка на всё приложение. Слова и правила — Core/AppToast.swift, файлы удалённого ждут в Core/UndoTrash.swift, а как
// вернуть каждую запись — Core/RecordDeletion.swift. Экрану — одна строка: `store.deleteRemark(id)`.
//
// Плашка живёт 10 секунд, пока приложение на экране (позвонили — время стоит); с озвучиванием экрана — 20. Новое действие
// заменяет прежнее, а удаления подряд складываются: «Отменить» вернёт все.

@MainActor final class UndoCenter: ObservableObject {
    static let shared = UndoCenter()

    @Published private(set) var current: AppToast?
    /// Как вернуть (в порядке удаления; возвращаем с конца — номера мест снова верные).
    private var undos: [() -> Void] = []
    /// Файлы удалённого: вернутся с «Отменить» или уйдут насовсем вместе с плашкой.
    private var files: [UUID] = []
    /// Кнопка плашки «Сохранено».
    private var action: (() -> Void)?
    private var timer: Task<Void, Never>?

    // MARK: Показать

    /// Быстрое действие (отметка оплаты, копия объекта): `undo` выполнится, если нажмут «Отменить», пока плашка на экране.
    func offer(_ message: String, undo: @escaping () -> Void) {
        show(AppToast(kind: .done, text: message.tr, button: AppToast.undoTitle), undo: undo)
    }

    /// Запись удалена. `files` — её файлы в корзине: их возвращает сам центр, до `undo`. `note` — русский ключ.
    func deleted(_ record: DeletedRecord, note: String? = nil, files: [UndoTrash.Entry?] = [], undo: @escaping () -> Void) {
        deleted(record.message.tr, note: note?.tr, files: files, undo: undo)
    }

    /// То же своими словами (уже переведены): «Файл удалён».
    func deleted(_ text: String, note: String? = nil, files: [UndoTrash.Entry?] = [], undo: @escaping () -> Void) {
        Haptics.success()
        show(AppToast(kind: .deleted, text: text, note: note, button: AppToast.undoTitle), files: files.compactMap { $0?.id }, undo: undo)
    }

    /// Сохранили файл или картинку: `button` — русский ключ («Отправить», «Открыть»); без `action` — просто слова.
    func saved(_ text: String, button: String = "Отправить", action: (() -> Void)? = nil) {
        show(AppToast(kind: .saved, text: text.tr, button: action == nil ? nil : button))
        self.action = action
    }

    /// Запись из списка модели экрана (поставки сметы…): вернётся на своё место.
    func remove<Owner: AnyObject, Item: Identifiable>(_ id: Item.ID, from list: ReferenceWritableKeyPath<Owner, [Item]>, of owner: Owner,
                                                      _ record: DeletedRecord) {
        guard let index = owner[keyPath: list].firstIndex(where: { $0.id == id }) else { return }
        let item = owner[keyPath: list].remove(at: index)
        // Модель держим, пока видна плашка: экран успели закрыть, а вернуть всё ещё можно.
        deleted(record) { owner[keyPath: list].putBack(item, at: index) }
    }

    private func show(_ toast: AppToast, files entries: [UUID] = [], undo: (() -> Void)? = nil) {
        let next = AppToast.next(after: current, toast) { String(format: "Удалено: %lld".tr, $0) }
        // Другая плашка вместо прежней: прежнее удаление — насовсем.
        if !next.merged { settle() }
        if let undo { undos.append(undo) }
        files += entries
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { current = next.toast }
        let spoken = toast.kind == .saved ? toast.message : next.toast.message + ". " + "Можно отменить".tr
        UIAccessibility.post(notification: .announcement, argument: spoken)
        countdown(next.toast.id)
    }

    // MARK: Нажали или время вышло

    /// Кнопка плашки: «Отменить» — вернуть всё, что на ней; у «Сохранено» — её действие.
    func pressCurrent() {
        guard let toast = current else { return }
        guard toast.kind == .saved else { undoCurrent(); return }
        let run = action
        dismiss()
        Haptics.tap()
        run?()
    }

    /// «Отменить»: вернуть последнее действие (или все удаления подряд) и убрать плашку.
    func undoCurrent() {
        guard let toast = current, toast.kind != .saved else { return }
        timer?.cancel()
        let back = undos, entries = files
        undos = []
        files = []
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { current = nil }
        Haptics.tap()
        // Сначала файлы, потом записи: список, который перечитывает папку, уже найдёт их на месте.
        for id in entries.reversed() { UndoTrash.restore(id) }
        for undo in back.reversed() { undo() }
        if !entries.isEmpty { DataDeletionCenter.announce() }
    }

    /// Убрать плашку (время вышло или смахнули вниз); действие остаётся в силе.
    func dismiss(_ id: UUID? = nil) {
        guard let shown = current, id == nil || shown.id == id else { return }
        timer?.cancel()
        settle()
        withAnimation(.easeOut(duration: 0.25)) { current = nil }
    }

    /// Отменить уже нельзя: файлы удалённого — насовсем, оплаченное — в «Оплаченные». Сотни мегабайт — не на главном потоке;
    /// приложение закроют раньше — доделает `UndoTrash.sweep` при запуске.
    private func settle() {
        let entries = files
        undos = []
        files = []
        action = nil
        guard !entries.isEmpty else { return }
        Task.detached(priority: .utility) { entries.forEach(UndoTrash.finish) }
    }

    private func countdown(_ id: UUID) {
        timer?.cancel()
        timer = Task { [weak self] in
            var left = AppToast.seconds(voiceOver: UIAccessibility.isVoiceOverRunning)
            while left > 0 {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                // Позвонили, свернули, открыли шторку — человек плашку не видит, время стоит.
                if UIApplication.shared.applicationState == .active { left -= 0.25 }
            }
            self?.dismiss(id)
        }
    }
}

// MARK: - Короткий вопрос до удаления

/// «Да или нет» поверх любого экрана — только там, где «Отменить» мало: акт с подписями, неотправленный обход дома.
@MainActor enum AskFirst {
    static func ask(_ question: DeletedRecord.Question, _ run: @escaping () -> Void) {
        // Через такт: меню «Ещё», из которого спросили, успевает закрыться.
        DispatchQueue.main.async {
            guard let top = AssistantOverlay.shared.appTopController() else { return }
            let alert = UIAlertController(title: question.title.tr, message: question.text.tr, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: question.cancel.tr, style: .cancel))
            alert.addAction(UIAlertAction(title: question.confirm.tr, style: .destructive) { _ in run() })
            top.present(alert, animated: true)
        }
    }
}

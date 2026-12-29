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
    /// Удалённые записи, у которых плашка уже ушла. Живут до закрытия приложения; показывает «Удалённое» (ObjectTrashView).
    @Published private(set) var past: [PastDeletion<() -> Void>] = []
    /// Что из нынешней плашки перейдёт в `past`: только записи без файлов. Файлы ждать не могут — место на iPhone нужно сразу,
    /// а оплаченное должно лечь в «Оплаченные».
    private var later: [PastDeletion<() -> Void>] = []
    /// Как вернуть (в порядке удаления; возвращаем с конца — номера мест снова верные).
    private var undos: [() -> Void] = []
    /// Файлы удалённого: вернутся с «Отменить» или уйдут насовсем вместе с плашкой.
    private var files: [UUID] = []
    /// Что доделать, когда вернуть уже нельзя.
    private var gones: [() -> Void] = []
    private var telling: Task<Void, Never>?
    /// Кнопка плашки «Сохранено».
    private var action: (() -> Void)?
    private var timer: Task<Void, Never>?

    // MARK: Показать

    /// Быстрое действие (отметка оплаты, копия объекта): `undo` выполнится, если нажмут «Отменить», пока плашка на экране.
    func offer(_ message: String, undo: @escaping () -> Void) {
        show(AppToast(kind: .done, text: message.tr, button: AppToast.undoTitle), undo: undo)
    }

    /// Запись удалена. `files` — её файлы в корзине: их возвращает сам центр, до `undo`. `note` — русский ключ. `gone` — время
    /// вышло, вернуть уже нельзя: остановить то, что ещё делалось для удалённого.
    func deleted(_ record: DeletedRecord, note: String? = nil, files: [UndoTrash.Entry?] = [], gone: (() -> Void)? = nil,
                 undo: @escaping () -> Void) {
        deleted(record.message.tr, note: note?.tr, files: files, gone: gone, undo: undo)
    }

    /// То же своими словами (уже переведены): «Файл удалён».
    func deleted(_ text: String, note: String? = nil, files: [UndoTrash.Entry?] = [], gone: (() -> Void)? = nil, undo: @escaping () -> Void) {
        show(AppToast(kind: .deleted, text: text, note: note, button: AppToast.undoTitle), files: files.compactMap { $0?.id }, gone: gone, undo: undo)
    }

    /// Сохранили файл или картинку: `button` — русский ключ («Отправить», «Открыть»); без `action` — просто слова.
    func saved(_ text: String, button: String = "Отправить", action: (() -> Void)? = nil) {
        show(AppToast(kind: .saved, text: text.tr, button: action == nil ? nil : button))
        self.action = action
    }

    /// Готово само, пока человек занят другим: своей очереди ждёт — чужое «Отменить» эта плашка не вытеснит.
    func ready(_ text: String, button: String = "Открыть", action: @escaping () -> Void) {
        Task {
            while current != nil { try? await Task.sleep(for: .milliseconds(400)) }
            saved(text, button: button, action: action)
        }
    }

    /// Запись из списка модели экрана (поставки сметы…): вернётся на своё место.
    func remove<Owner: AnyObject, Item: Identifiable>(_ id: Item.ID, from list: ReferenceWritableKeyPath<Owner, [Item]>, of owner: Owner,
                                                      _ record: DeletedRecord) {
        guard let index = owner[keyPath: list].firstIndex(where: { $0.id == id }) else { return }
        let item = owner[keyPath: list].remove(at: index)
        // Модель держим, пока видна плашка: экран успели закрыть, а вернуть всё ещё можно.
        deleted(record) { owner[keyPath: list].putBack(item, at: index) }
    }

    private func show(_ toast: AppToast, files entries: [UUID] = [], gone: (() -> Void)? = nil, undo: (() -> Void)? = nil) {
        let next = AppToast.next(after: current, toast) { String(format: "Удалено: %lld".tr, $0) }
        // Другая плашка вместо прежней: прежнее удаление — насовсем.
        if !next.merged { settle() }
        let store = AppStore.main(), object = store.activeProjectID
        // Пока плашка на экране, могли открыть другой объект: запись возвращается в свой.
        if let undo { undos.append { store.inside(object, undo) } }
        if let undo, toast.kind == .deleted, entries.isEmpty, gone == nil, !ExampleHouse.shared.isOn {
            later.append(PastDeletion(text: toast.text, at: Date(), object: object, undo: undo))
        }
        if let gone { gones.append(gone) }
        files += entries
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { current = next.toast }
        tell(toast.kind == .saved ? toast.message : Phrases.line([next.toast.message, "Можно отменить".tr]), buzz: toast.kind == .deleted)
        countdown(next.toast.id)
    }

    /// Вслух и отдачей — один раз на касание: квартира удаляется по комнатам, а услышать надо «Удалено: 13».
    private func tell(_ words: String, buzz: Bool) {
        telling?.cancel()
        telling = Task {
            guard !Task.isCancelled else { return }
            if buzz { Haptics.success() }
            UIAccessibility.post(notification: .announcement, argument: words)
        }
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
        gones = []
        later = []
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

    /// «Вернуть» в «Удалённом»: запись снова на своём месте в своём объекте.
    func bringBack(_ id: UUID) {
        guard let index = past.firstIndex(where: { $0.id == id }) else { return }
        let entry = past.remove(at: index)
        guard AppStore.main().inside(entry.object, entry.undo) else { return }
        Haptics.success()
        saved("Запись снова на месте")
    }

    #if DEBUG
    /// Для снимков экрана «Удалённое».
    func fillPast(_ texts: [String]) {
        past = texts.enumerated().map { index, text in
            PastDeletion(text: text.tr, at: Date().addingTimeInterval(-Double(index) * 2_400), object: AppStore.main().activeProjectID, undo: {})
        }
    }
    #endif

    /// Объект стёрли насовсем — его записи возвращать некуда. nil — забыть всё.
    func forget(object: UUID?) {
        past.removeAll { object == nil || $0.object == object }
    }

    /// Отменить уже нельзя: файлы удалённого — насовсем, оплаченное — в «Оплаченные». Сотни мегабайт — не на главном потоке;
    /// приложение закроют раньше — доделает `UndoTrash.sweep` при запуске.
    private func settle() {
        let entries = files, after = gones
        if !later.isEmpty { past = PastDeletion.adding(later, to: past) }
        undos = []
        files = []
        gones = []
        later = []
        action = nil
        after.forEach { $0() }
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
        TopScreen.present {
            let alert = UIAlertController(title: question.title.tr, message: question.text.tr, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: question.cancel.tr, style: .cancel))
            alert.addAction(UIAlertAction(title: question.confirm.tr, style: .destructive) { _ in run() })
            return alert
        }
    }
}

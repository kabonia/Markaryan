import SwiftUI
import UIKit
import Contacts
import ContactsUI
import MessageUI

// MARK: - «Мои мастера и магазины»: книга, карточка, редактор, связь, итог разговора
//
// Ядро (специальности, номера, сообщение мастеру, проверки) — Core/Craftsmen.swift. Здесь — экраны и системные части:
// звонок, SMS (MFMessageComposeViewController), Telegram, WhatsApp (запасной канал), «Поделиться», выбор из Контактов
// iOS (без доступа ко всей книге), визитка .vcf, «Итог разговора» после звонка из приложения.
// Книга хранится только на этом iPhone (Application Support/Contacts/book.json) и никуда не отправляется.

/// Переводы, язык чисел и формат денег для текстов ядра. Вызывается экранами контактов перед первым текстом.
enum CraftUI {
    private static let prepared: Bool = {
        CraftText.localize = { $0.tr }
        CraftText.locale = AppLanguage.isRussian ? Locale(identifier: "ru_RU") : .current
        CraftText.money = { CalculationEngine.money($0) }
        return true
    }()

    static func prepare() { _ = prepared }

    /// Цвет плитки специальности или роли.
    static func palette(_ group: ContactGroup) -> IconPalette {
        switch group {
        case .masters: return .blue
        case .stores: return .orange
        case .pros: return .violet
        case .others: return .slate
        }
    }

    /// Значок карточки: специальность мастера или роль.
    static func icon(_ contact: CraftContact) -> String {
        if contact.role.isCraft, let trade = contact.mainTrade { return trade.icon }
        return contact.role.icon
    }
}

// MARK: - Книга

/// Книга контактов пользователя. Файл пишется целиком и атомарно; испорченный файл откладывается в копию.
@MainActor final class ContactsBook: ObservableObject {
    static let shared = ContactsBook()

    @Published private(set) var contacts: [CraftContact] = []
    private let fileURL: URL

    init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = directory ?? base.appendingPathComponent("Contacts", isDirectory: true)
        fileURL = folder.appendingPathComponent("book.json")
        contacts = Self.load(fileURL)
    }

    private static func load(_ url: URL) -> [CraftContact] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let list = CraftBookCodec.decode(data) { return list }
        // Файл не читается вовсе — откладываем копию, чтобы следующее сохранение его не затёрло.
        let backup = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: backup)
        return []
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try CraftBookCodec.encode(contacts).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Книга остаётся в памяти; следующее изменение попробует записать снова.
        }
    }

    func contact(_ id: UUID) -> CraftContact? { contacts.first { $0.id == id } }

    /// Контакт с этим номером (любой записи формата).
    func find(phone: String?) -> CraftContact? {
        guard let key = phone.flatMap(PhoneRU.normalize) else { return nil }
        return contacts.first { $0.phoneKey == key }
    }

    /// Добавить или обновить: тот же id — замена; тот же номер у новой записи — слияние с уже записанной.
    @discardableResult
    func upsert(_ contact: CraftContact) -> UUID {
        var list = contacts
        let id = CraftBook.upsert(contact, into: &list)
        contacts = list
        save()
        return id
    }

    /// Сохранить отдельной записью, даже если номер уже есть («Сохранить отдельно», отмена удаления).
    @discardableResult
    func insertSeparately(_ contact: CraftContact) -> UUID {
        var c = contact
        if let p = c.phone, let n = PhoneRU.normalize(p) { c.phone = n }
        c.updatedAt = Date()
        if let i = contacts.firstIndex(where: { $0.id == c.id }) { contacts[i] = c } else { contacts.append(c) }
        save()
        return c.id
    }

    /// Слить контакт в уже записанный (тот же номер) и убрать лишнюю запись.
    func merge(_ contact: CraftContact, into targetID: UUID) {
        guard let i = contacts.firstIndex(where: { $0.id == targetID }) else {
            upsert(contact)
            return
        }
        var merged = contacts[i].merged(with: contact)
        merged.updatedAt = Date()
        contacts[i] = merged
        if contact.id != targetID { contacts.removeAll { $0.id == contact.id } }
        save()
    }

    func remove(_ id: UUID) {
        contacts.removeAll { $0.id == id }
        save()
    }

    /// «Удалить все контакты»: книга и её файл.
    func removeAll() {
        contacts = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Последняя связь — для сортировки «недавние сверху».
    func touch(_ id: UUID) {
        guard let i = contacts.firstIndex(where: { $0.id == id }) else { return }
        contacts[i].lastContactAt = Date()
        save()
    }

    func addQuote(_ quote: CraftQuote, to id: UUID) {
        guard let i = contacts.firstIndex(where: { $0.id == id }) else { return }
        contacts[i].quotes = (contacts[i].quotes ?? []) + [quote]
        contacts[i].updatedAt = Date()
        save()
    }

    func appendNote(_ text: String, to id: UUID) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = contacts.firstIndex(where: { $0.id == id }) else { return }
        let old = contacts[i].note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        contacts[i].note = old.isEmpty ? clean : old + "\n" + clean
        contacts[i].updatedAt = Date()
        save()
    }

    /// Пункт «Что спросить у мастера» отмечен как оговорённый.
    func setChecked(_ item: String, _ on: Bool, for id: UUID) {
        guard let i = contacts.firstIndex(where: { $0.id == id }) else { return }
        var set = Set(contacts[i].checked ?? [])
        if on { set.insert(item) } else { set.remove(item) }
        contacts[i].checked = set.isEmpty ? nil : set.sorted()
        save()
    }

    func duplicate(of contact: CraftContact) -> CraftContact? { CraftBook.duplicate(of: contact, in: contacts) }

    func masters(for trade: Trade) -> [CraftContact] { CraftBook.masters(for: trade, in: contacts) }
}

// MARK: - Связь: звонок, SMS, Telegram, WhatsApp, копия, «Поделиться»

@MainActor enum ContactActions {
    /// Верхний показанный экран: поверх него открываются SMS, выбор контакта, «Поделиться» и итог разговора.
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let windows = (active.isEmpty ? scenes : active).flatMap(\.windows)
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    static func open(_ url: URL) { UIApplication.shared.open(url) }

    static func copy(_ text: String) {
        UIPasteboard.general.string = text
        Haptics.success()
    }

    /// Звонок через систему. Запоминаем, с кем говорили: после возвращения в приложение — «Итог разговора».
    static func call(name: String, phone: String, trade: Trade? = nil, contactID: UUID? = nil) {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        guard let url = PhoneRU.telURL(phone) ?? (digits.count >= 3 ? URL(string: "tel:" + digits) : nil) else { return }
        let book = ContactsBook.shared
        let id = contactID ?? book.find(phone: phone)?.id
        if let id { book.touch(id) }
        let store = HelperCenter.shared.store
        let object = (store?.inObject ?? false) ? store?.projectDisplayName : nil
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let call = PendingCall(contactID: id, name: cleanName.isEmpty ? PhoneRU.display(phone) : cleanName,
                               phone: PhoneRU.normalize(phone) ?? digits, trade: trade ?? id.flatMap { book.contact($0)?.mainTrade },
                               objectName: object)
        CallRecapCenter.shared.begin(call)
        open(url)
    }

    /// SMS: системное окно сообщения, где оно есть; иначе ссылка sms:, а без номера — «Поделиться».
    static func sms(phone: String?, body: String?) {
        let raw = phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let number = PhoneRU.normalize(raw) ?? (raw.isEmpty ? nil : raw)
        if MFMessageComposeViewController.canSendText(), let top = topController() {
            let composer = MFMessageComposeViewController()
            if let number { composer.recipients = [number] }
            if let body, !body.isEmpty { composer.body = body }
            MessageComposeCloser.shared.done = nil
            composer.messageComposeDelegate = MessageComposeCloser.shared
            top.present(composer, animated: true)
        } else if let number, let url = PhoneRU.smsURL(number, body: body) {
            open(url)
        } else if let body, !body.isEmpty {
            share([body])
        }
    }

    /// Ссылка на чат Telegram: имя пользователя, ссылка t.me или номер телефона.
    static func telegramURL(handle: String?, phone: String?) -> URL? {
        if let handle = handle?.trimmingCharacters(in: .whitespacesAndNewlines), !handle.isEmpty, let url = PhoneRU.telegramURL(handle) { return url }
        if let phone, let url = PhoneRU.telegramURL(phone) { return url }
        return nil
    }

    /// Telegram не принимает текст в ссылке на чат: текст копируется, человек вставляет его сам.
    static func telegram(_ url: URL, text: String?) {
        if let text, !text.isEmpty { copy(text) }
        open(url)
    }

    /// Отправить человеку слова и фото. Есть номер — окно SMS (если оно умеет вложения), иначе системное «Отправить».
    /// `done(true)` — на самом деле ушло, а не «окно открыли».
    static func send(text: String, photos: [URL] = [], to phone: String?, done: @escaping (Bool) -> Void = { _ in }) {
        guard canMessage(phone, photos: photos), let top = topController() else {
            share([text] + photos, done: done)
            return
        }
        let composer = MFMessageComposeViewController()
        composer.recipients = messageNumber(phone).map { [$0] }
        composer.body = text
        for url in photos { composer.addAttachmentURL(url, withAlternateFilename: nil) }
        MessageComposeCloser.shared.done = done
        composer.messageComposeDelegate = MessageComposeCloser.shared
        top.present(composer, animated: true)
    }

    /// Можно ли отправить прямо в SMS: есть номер, и окно сообщений берёт фото.
    static func canMessage(_ phone: String?, photos: [URL] = []) -> Bool {
        messageNumber(phone) != nil && MFMessageComposeViewController.canSendText()
            && (photos.isEmpty || MFMessageComposeViewController.canSendAttachments())
    }

    private static func messageNumber(_ phone: String?) -> String? {
        let raw = phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return PhoneRU.normalize(raw) ?? (raw.isEmpty ? nil : raw)
    }

    /// Системное «Отправить» (на iPad — по центру экрана). `done(true)` — человек выбрал приложение и отправил; «сохранить в
    /// Фото» или «скопировать» отправкой не считаем.
    static func share(_ items: [Any], done: ((Bool) -> Void)? = nil) {
        guard !items.isEmpty, let top = topController() else { done?(false); return }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let done {
            let kept: [UIActivity.ActivityType] = [.copyToPasteboard, .saveToCameraRoll, .print, .addToReadingList, .assignToContact]
            controller.completionWithItemsHandler = { activity, completed, _, _ in
                let sent = completed && !(activity.map { kept.contains($0) } ?? false)
                Task { @MainActor in done(sent) }
            }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }
}

/// Закрывает окно SMS после отправки или отмены и говорит, ушло ли сообщение.
final class MessageComposeCloser: NSObject, MFMessageComposeViewControllerDelegate {
    static let shared = MessageComposeCloser()
    /// Чьё сообщение сейчас открыто; у обычного «Написать» — nil.
    var done: ((Bool) -> Void)?

    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        let answer = done
        done = nil
        controller.dismiss(animated: true) { answer?(result == .sent) }
    }
}

/// Меню связи с человеком: Позвонить / SMS / Telegram / WhatsApp / Скопировать / Другое приложение.
/// Пунктов без данных нет; WhatsApp — запасной канал (в России может не открываться).
struct ContactActionsMenu: View {
    let name: String
    let phone: String?
    let telegram: String?
    let message: String?
    var trade: Trade? = nil
    var contactID: UUID? = nil
    @State private var notice: String?

    init(name: String, phone: String?, telegram: String?, message: String?, trade: Trade? = nil, contactID: UUID? = nil) {
        CraftUI.prepare()
        self.name = name
        self.phone = phone
        self.telegram = telegram
        self.message = message
        self.trade = trade
        self.contactID = contactID
    }

    private var cleanPhone: String? {
        let p = phone?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return p.isEmpty ? nil : p
    }

    private var cleanMessage: String? {
        let m = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return m.isEmpty ? nil : m
    }

    private var telegramLink: URL? { ContactActions.telegramURL(handle: telegram, phone: nil) ?? cleanPhone.flatMap { ContactActions.telegramURL(handle: nil, phone: $0) } }

    /// Кому — для VoiceOver: имя, иначе номер; без них — просто «Связаться».
    private var accessibilityName: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? (cleanPhone.map(PhoneRU.display) ?? "") : clean
    }

    var body: some View {
        Menu {
            if let phone = cleanPhone {
                Button { ContactActions.call(name: name, phone: phone, trade: trade, contactID: contactID) } label: {
                    Label("Позвонить", systemImage: "phone.fill")
                }
                Button { ContactActions.sms(phone: phone, body: cleanMessage) } label: {
                    Label("SMS", systemImage: "message.fill")
                }
            }
            if let link = telegramLink {
                Button {
                    ContactActions.telegram(link, text: cleanMessage)
                    if cleanMessage != nil { flash("Текст скопирован — вставьте в чат") }
                } label: {
                    Label("Telegram", systemImage: "paperplane.fill")
                }
            }
            if let phone = cleanPhone, let link = PhoneRU.whatsAppURL(phone, text: cleanMessage) {
                Button { ContactActions.open(link) } label: {
                    Label("WhatsApp (может не открыться)", systemImage: "bubble.left.fill")
                }
            }
            Divider()
            if let text = cleanMessage {
                Button {
                    ContactActions.copy(text)
                    flash("Текст скопирован")
                } label: {
                    Label("Скопировать текст", systemImage: "doc.on.doc")
                }
            }
            if let phone = cleanPhone {
                Button {
                    ContactActions.copy(PhoneRU.normalize(phone) ?? phone)
                    flash("Номер скопирован")
                } label: {
                    Label("Скопировать номер", systemImage: "number")
                }
            }
            if let text = cleanMessage {
                Button { ContactActions.share([text]) } label: {
                    Label("Другое приложение", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: notice == nil ? "phone.fill" : "checkmark")
                Text((notice ?? "Связаться").tr).lineLimit(1)
            }
            .font(.footnote.weight(.bold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(Theme.accentTint, in: MaketPlate())
            .contentShape(MaketPlate())
        }
        .disabled(cleanPhone == nil && telegramLink == nil && cleanMessage == nil)
        .accessibilityLabel(Text(accessibilityName.isEmpty ? "Связаться".tr : String(format: "Связаться: %@".tr, accessibilityName)))
    }

    private func flash(_ key: String) {
        notice = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if notice == key { notice = nil }
        }
    }
}

// MARK: - «Итог разговора»

/// Звонок из приложения: после возвращения — короткий лист «О чём договорились» → журнал объекта, задачи, цена.
/// iOS не даёт доступа к журналу звонков, поэтому помним только звонки, начатые здесь (до 60 минут).
@MainActor final class CallRecapCenter {
    static let shared = CallRecapCenter()

    private static let key = "pendingCall"
    private static let offKey = "callRecap.off"
    private(set) var pending: PendingCall?
    /// Приложение уходило с экрана после начала звонка (подтверждение звонка, сам разговор).
    private var leftApp = false
    private var presenting = false
    private var observers: [NSObjectProtocol] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let call = try? JSONDecoder().decode(PendingCall.self, from: data) {
            pending = call
            // Звонок пережил перезапуск — значит, из приложения точно уходили.
            leftApp = true
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in CallRecapCenter.shared.resigned() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in CallRecapCenter.shared.scheduleCheck() }
        })
    }

    func begin(_ call: PendingCall) {
        pending = call
        leftApp = false
        if let data = try? JSONEncoder().encode(call) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Экран с `callSummaryHost()` появился: звонок мог остаться с прошлого запуска.
    func hostAppeared() {
        guard pending != nil else { return }
        scheduleCheck()
    }

    func clear() {
        pending = nil
        leftApp = false
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func resigned() {
        if pending != nil { leftApp = true }
    }

    private func scheduleCheck() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            check()
        }
    }

    private func check() {
        guard let call = pending, !presenting else { return }
        guard call.isFresh() else { clear(); return }
        // Отменённое подтверждение звонка — не разговор: ждём хотя бы 10 секунд вне приложения.
        guard leftApp, Date().timeIntervalSince(call.startedAt) >= 10 else { return }
        guard !UserDefaults.standard.bool(forKey: Self.offKey) else { clear(); return }
        guard let top = ContactActions.topController() else { return }
        clear()
        presenting = true
        let box = WeakControllerBox()
        let host = UIHostingController(rootView: CallRecapSheet(call: call) {
            box.controller?.dismiss(animated: true)
            CallRecapCenter.shared.presenting = false
        })
        box.controller = host
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = Theme.Radius.sheet
        }
        host.presentationController?.delegate = RecapDismissWatcher.shared
        top.present(host, animated: true)
    }

    fileprivate func sheetGone() { presenting = false }
}

/// Слабая ссылка на показанный экран (замыкание закрытия создаётся раньше самого экрана).
final class WeakControllerBox {
    weak var controller: UIViewController?
}

/// Лист итога смахнули вниз — можно показывать следующий.
final class RecapDismissWatcher: NSObject, UIAdaptivePresentationControllerDelegate {
    static let shared = RecapDismissWatcher()

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        Task { @MainActor in CallRecapCenter.shared.sheetGone() }
    }
}

extension View {
    /// «Итог разговора» после звонка из приложения (ставится один раз у корня; повторная установка безвредна).
    func callSummaryHost() -> some View { modifier(CallSummaryHostModifier()) }
}

private struct CallSummaryHostModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.onAppear { CallRecapCenter.shared.hostAppeared() }
    }
}

/// Лист «Разговор с … — записать итог?».
struct CallRecapSheet: View {
    let call: PendingCall
    let close: () -> Void
    @State private var agreed = ""
    @State private var price = ""
    @State private var hasVisit = false
    @State private var visit = CallRecapSheet.tomorrow
    @State private var hasCallBack = false
    @State private var callBack = CallRecapSheet.tomorrow
    @AppStorage("callRecap.skips") private var skips = 0
    @AppStorage("callRecap.off") private var off = false

    init(call: PendingCall, close: @escaping () -> Void) {
        CraftUI.prepare()
        self.call = call
        self.close = close
    }

    private static var tomorrow: Date {
        let day = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: day) ?? day
    }

    private var hasObject: Bool { HelperCenter.shared.store?.inObject ?? false }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    HStack(spacing: 12) {
                        GradientIconTile(call.trade?.icon ?? "phone.fill", palette: .teal, size: 44)
                        Text(verbatim: CallRecap.title(call)).font(.headline).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }
                Section("О чём договорились") {
                    TextField("Например: начнёт после стяжки, нужен аванс на материалы", text: $agreed, axis: .vertical)
                        .lineLimit(2...5)
                    TextField("Цена, ₽", text: $price)
                        .keyboardType(.numbersAndPunctuation)
                }
                Section {
                    Toggle("Приедет или начнёт", isOn: $hasVisit.animation(.snappy))
                    if hasVisit { DatePicker("Когда", selection: $visit) }
                    Toggle("Перезвонить", isOn: $hasCallBack.animation(.snappy))
                    if hasCallBack { DatePicker("Когда перезвонить", selection: $callBack) }
                } footer: {
                    Text((hasObject ? "Запись появится в журнале объекта, даты — в задачах с напоминанием." : "Объект не выбран: итог сохранится в заметках контакта.").tr)
                }
            }
            .navigationTitle("Итог разговора")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Не нужно") { skip() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Записать в журнал") { save() }.fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
    }

    private func skip() {
        skips += 1
        // Три «Не нужно» подряд — больше не спрашиваем (включается снова в «Мои мастера и магазины»).
        if skips >= 3 { off = true; skips = 0 }
        close()
    }

    private func save() {
        let amount = CallRecap.parsePrice(price)
        let visitDate = hasVisit ? visit : nil
        let callBackDate = hasCallBack ? callBack : nil
        let text = CallRecap.diaryText(call, agreed: agreed, price: amount, visit: visitDate, callBack: callBackDate)
        let book = ContactsBook.shared
        let store = HelperCenter.shared.store
        // Карточка человека: из звонка или уже сохранённая с этим номером (например, после звонка).
        var contactID = call.contactID ?? book.find(phone: call.phone)?.id
        if let store, store.inObject {
            store.addDiary(text)
        } else if let id = contactID {
            book.appendNote(text, to: id)
        } else {
            // Объекта нет и человека нет в книге: итог не теряется в невидимом журнале — карточка с этой заметкой.
            var c = CraftContact()
            c.name = call.name
            c.phone = PhoneRU.normalize(call.phone) ?? call.phone
            if let trade = call.trade { c.trades = [trade] }
            c.role = call.trade == nil ? .other : .master
            c.note = text
            c.source = "manual"
            contactID = book.upsert(c)
        }
        if let store {
            let notes = agreed.trimmingCharacters(in: .whitespacesAndNewlines)
            if let visitDate {
                store.projectTasks.insert(ProjectTask(title: CallRecap.visitTask(call), assignee: call.name, dueDate: visitDate, notes: notes,
                                                      assigneePhone: call.phone), at: 0)
            }
            if let callBackDate {
                store.projectTasks.insert(ProjectTask(title: CallRecap.callBackTask(call), assignee: call.name, dueDate: callBackDate, notes: notes,
                                                      assigneePhone: call.phone), at: 0)
            }
        }
        if let amount, let id = contactID {
            book.addQuote(CraftQuote(amount: amount, trade: call.trade, scope: agreed.trimmingCharacters(in: .whitespacesAndNewlines), days: nil, date: Date()), to: id)
        }
        skips = 0
        Haptics.success()
        close()
    }
}

// MARK: - Книга: экран

/// Черновик для листа редактора.
struct ContactDraft: Identifiable {
    let id = UUID()
    var contact: CraftContact
    var isNew: Bool
}

/// «Мои мастера и магазины» для листа: свой стек навигации и «Закрыть».
struct ContactsBookSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContactsBookView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                }
        }
        .tint(Theme.accent)
    }
}

/// Кнопка «Мои мастера и магазины»: открывает книгу листом.
struct ContactsBookButton: View {
    var title = "Мои мастера и магазины"
    @State private var open = false

    var body: some View {
        Button { Haptics.tap(); open = true } label: {
            SecondaryActionLabel(title: title, icon: "person.2.fill")
        }
        .buttonStyle(PremiumPressStyle())
        .sheet(isPresented: $open) { ContactsBookSheet() }
    }
}

/// «Мои мастера и магазины»: поиск, разделы, звонок с каждой строки. Экран для перехода внутри NavigationStack
/// (для листа — `ContactsBookSheet`).
struct ContactsBookView: View {
    @ObservedObject private var book = ContactsBook.shared
    @State private var query = ""
    @State private var group: ContactGroup?
    @State private var trade: Trade?
    @State private var editing: ContactDraft?
    @State private var showStores = false
    @State private var confirmDeleteAll = false
    @AppStorage("callRecap.off") private var recapOff = false

    init() { CraftUI.prepare() }

    private var filtered: [CraftContact] { CraftBook.filter(book.contacts, text: query, trade: trade, group: group) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                addTiles
                if !book.contacts.isEmpty { filters }
                if book.contacts.isEmpty {
                    emptyState
                } else if filtered.isEmpty {
                    Text("Ничего не нашлось").font(.subheadline).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(20)
                } else {
                    sections
                }
                footer
            }
            .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 24)
            .readableWidth(720)
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground(mesh: false)
        .searchable(text: $query, prompt: "Имя, специальность или номер")
        .navigationTitle("Мои мастера и магазины").helperScreen("Мои мастера и магазины")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { addMenu }
        }
        .sheet(item: $editing) { draft in ContactEditorView(contact: draft.contact, isNew: draft.isNew) }
        .sheet(isPresented: $showStores) { NearbyStoresSheet(query: "строительный магазин") }
        .confirmationDialog("Удалить все контакты?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Удалить все контакты", role: .destructive) { deleteAll() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Книга мастеров и магазинов будет удалена с этого iPhone.")
        }
        .callSummaryHost()
    }

    /// «Удалить все контакты» — с «Отменить» на 5 секунд.
    private func deleteAll() {
        let saved = book.contacts
        book.removeAll()
        Haptics.warning()
        UndoCenter.shared.offer("Контакты удалены") {
            for contact in saved { _ = ContactsBook.shared.insertSeparately(contact) }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            GradientIconTile("person.2.fill", palette: .teal, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("Мастера, бригады, магазины и поставщики — звонок и сообщение в одно касание")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !book.contacts.isEmpty {
                    Text(String(format: "Контактов: %lld".tr, book.contacts.count)).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .softCard()
    }

    private var addTiles: some View {
        LazyVGrid(columns: AdaptiveGrid.stats, spacing: 10) {
            IconTileButton("Добавить вручную", symbol: "person.badge.plus", palette: .teal) {
                editing = ContactDraft(contact: CraftContact(), isNew: true)
            }
            IconTileButton("Добавить из Контактов", symbol: "person.crop.circle.badge.plus", palette: .blue) {
                ContactImporter.pick { picked in editing = ContactDraft(contact: picked, isNew: true) }
            }
            IconTileButton("Магазины рядом", symbol: "mappin.and.ellipse", palette: .orange) { showStores = true }
        }
    }

    private var addMenu: some View {
        Menu {
            Button { editing = ContactDraft(contact: CraftContact(), isNew: true) } label: { Label("Добавить вручную", systemImage: "square.and.pencil") }
            Button {
                ContactImporter.pick { picked in editing = ContactDraft(contact: picked, isNew: true) }
            } label: { Label("Добавить из Контактов", systemImage: "person.crop.circle.badge.plus") }
            Button { showStores = true } label: { Label("Магазины рядом", systemImage: "mappin.and.ellipse") }
        } label: {
            Image(systemName: "plus.circle.fill").font(.title3)
        }
        .accessibilityLabel(Text("Добавить контакт"))
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                GlassChip("Все", selected: group == nil && trade == nil) { group = nil; trade = nil }
                ForEach(ContactGroup.allCases) { g in
                    if book.contacts.contains(where: { $0.role.group == g }) {
                        GlassChip(g.title, selected: group == g) { group = group == g ? nil : g }
                    }
                }
                tradeMenu
            }
            .padding(.vertical, 2)
        }
    }

    private var tradeMenu: some View {
        let used = Trade.workOrder.filter { t in book.contacts.contains { $0.trades.contains(t) } }
        return Menu {
            Button("Любая специальность") { trade = nil }
            ForEach(used) { t in
                Button { trade = t } label: { Label(t.title.tr, systemImage: t.icon) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                Text(trade.map { $0.title.tr } ?? "Специальность".tr).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(trade == nil ? Theme.ink : Theme.onAccent)
            .padding(.horizontal, 13).frame(minHeight: 38)
            .background { trade == nil ? AnyView(Color.clear.glassSurface(in: MaketPlate())) : AnyView(MaketPlate().fill(Theme.accentGradient)) }
        }
        .disabled(used.isEmpty)
    }

    private var sections: some View {
        let list = filtered
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(ContactGroup.allCases) { g in
                let items = list.filter { $0.role.group == g }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(g.title)
                        VStack(spacing: 0) {
                            ForEach(items) { c in
                                ContactRow(contact: c)
                                if c.id != items.last?.id { Divider().padding(.leading, 66) }
                            }
                        }
                        .padding(.vertical, 4)
                        .softCard(radius: 20)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            GradientIconTile("person.crop.circle.badge.questionmark", palette: .slate, size: 56)
            Text("Мастеров пока нет").font(.headline).foregroundStyle(Theme.ink)
            Text("Добавьте своего плиточника, электрика или магазин — из Контактов iPhone, вручную или из Apple Карт. Сохранить можно и подрядчика из тендера.")
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .softCard()
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { !recapOff }, set: { recapOff = !$0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Итог разговора после звонка").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Вернулись после звонка из приложения — запишем, о чём договорились").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .tint(Theme.accent)
            .padding(14)
            .softCard(radius: 18)
            InfoNote(text: "Контакты хранятся только на этом iPhone и никуда не отправляются.")
            if !book.contacts.isEmpty {
                Button(role: .destructive) { confirmDeleteAll = true } label: {
                    Text("Удалить все контакты").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Строка книги: значок, имя, специальность, номер и кнопка звонка.
struct ContactRow: View {
    let contact: CraftContact
    @ObservedObject private var book = ContactsBook.shared

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink { ContactCardView(contactID: contact.id) } label: {
                HStack(spacing: 12) {
                    GradientIconTile(CraftUI.icon(contact), palette: CraftUI.palette(contact.role.group), size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: contact.name.isEmpty ? (contact.phone.map(PhoneRU.display) ?? "Без имени".tr) : contact.name)
                            .font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(verbatim: contact.subtitle).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                        if let rating = contact.rating {
                            Text(String(repeating: "★", count: rating)).font(.footnote).foregroundStyle(Theme.pick)
                                .accessibilityLabel(Text(String(format: "Моя оценка: %lld из 5".tr, rating)))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let phone = contact.phone, !phone.isEmpty {
                CircleGlassButton("phone.fill", label: "Позвонить", size: 40) {
                    ContactActions.call(name: contact.name, phone: phone, trade: contact.mainTrade, contactID: contact.id)
                }
            } else if let link = ContactActions.telegramURL(handle: contact.telegram, phone: nil) {
                CircleGlassButton("paperplane.fill", label: "Telegram", size: 40) { ContactActions.open(link) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .contextMenu {
            if let phone = contact.phone, !phone.isEmpty {
                Button { ContactActions.call(name: contact.name, phone: phone, trade: contact.mainTrade, contactID: contact.id) } label: {
                    Label("Позвонить", systemImage: "phone.fill")
                }
                Button { ContactActions.sms(phone: phone, body: nil) } label: { Label("SMS", systemImage: "message.fill") }
            }
            Button(role: .destructive) { ContactRow.delete(contact) } label: { Label("Удалить", systemImage: "trash") }
        }
    }

    /// Удаление с «Отменить» на 5 секунд.
    @MainActor static func delete(_ contact: CraftContact) {
        ContactsBook.shared.remove(contact.id)
        Haptics.warning()
        UndoCenter.shared.offer("Контакт удалён") { _ = ContactsBook.shared.insertSeparately(contact) }
    }
}

// MARK: - Карточка контакта

struct ContactCardView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var book = ContactsBook.shared
    @Environment(\.dismiss) private var dismiss
    let contactID: UUID
    @State private var editing: ContactDraft?
    @State private var callMaster = false
    @State private var confirmDelete = false
    @State private var addingQuote = false
    @State private var quoteAmount = ""
    @State private var quoteScope = ""
    @State private var notice: String?

    init(contactID: UUID) {
        CraftUI.prepare()
        self.contactID = contactID
    }

    var body: some View {
        Group {
            if let contact = book.contact(contactID) {
                content(contact)
            } else {
                Text("Контакт удалён").font(.subheadline).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .screenBackground(mesh: false)
        .navigationTitle(book.contact(contactID)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let contact = book.contact(contactID) {
                    Button("Изменить") { editing = ContactDraft(contact: contact, isNew: false) }
                }
            }
        }
        .sheet(item: $editing) { draft in ContactEditorView(contact: draft.contact, isNew: draft.isNew) }
        .sheet(isPresented: $callMaster) {
            if let contact = book.contact(contactID) {
                CallMasterSheet(scope: WorkScope(trade: contact.mainTrade, title: "", lines: []), recipient: contact)
            }
        }
        .confirmationDialog("Удалить контакт?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let contact = book.contact(contactID) {
                    dismiss()
                    ContactRow.delete(contact)
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Цена мастера", isPresented: $addingQuote) {
            TextField("Сумма, ₽", text: $quoteAmount).keyboardType(.numbersAndPunctuation)
            TextField("За что", text: $quoteScope)
            Button("Сохранить") { saveQuote() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Цена, которую назвал мастер, — для сравнения предложений")
        }
    }

    private func content(_ c: CraftContact) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard(c)
                actionsGrid(c)
                if let notice {
                    Label(notice.tr, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                }
                detailsCard(c)
                if c.role.isCraft || !c.trades.isEmpty {
                    CraftChecklistCard(contact: c)
                }
                CraftCheckLinks(inn: c.inn) { flash($0) }
                quotesCard(c)
                notesCard(c)
                bottomButtons(c)
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 24)
            .readableWidth(720)
        }
    }

    private func headerCard(_ c: CraftContact) -> some View {
        HStack(spacing: 14) {
            GradientIconTile(CraftUI.icon(c), palette: CraftUI.palette(c.role.group), size: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: c.name.isEmpty ? "Без имени".tr : c.name).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Text(verbatim: c.subtitle).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if let phone = c.phone, !phone.isEmpty {
                    Text(verbatim: PhoneRU.display(phone)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                        .textSelection(.enabled)
                }
                RatingStars(rating: c.rating) { value in
                    var edited = c
                    edited.rating = value
                    _ = book.upsert(edited)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .softCard()
    }

    private func actionsGrid(_ c: CraftContact) -> some View {
        LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
            if let phone = c.phone, !phone.isEmpty {
                IconTileButton("Позвонить", symbol: "phone.fill", palette: .green) {
                    ContactActions.call(name: c.name, phone: phone, trade: c.mainTrade, contactID: c.id)
                }
                IconTileButton("SMS", symbol: "message.fill", palette: .blue) { ContactActions.sms(phone: phone, body: nil) }
            }
            if let link = ContactActions.telegramURL(handle: c.telegram, phone: nil) {
                IconTileButton("Telegram", symbol: "paperplane.fill", palette: .teal) { ContactActions.open(link) }
            }
            if c.whatsapp == true, let phone = c.phone, let link = PhoneRU.whatsAppURL(phone, text: nil) {
                IconTileButton("WhatsApp", symbol: "bubble.left.fill", palette: .green) { ContactActions.open(link) }
            }
            if let profile = c.maxProfile?.trimmingCharacters(in: .whitespacesAndNewlines), !profile.isEmpty,
               let link = URL(string: profile.lowercased().hasPrefix("http") ? profile : "https://" + profile) {
                IconTileButton("MAX", symbol: "bubble.left.and.bubble.right.fill", palette: .violet) { ContactActions.open(link) }
            }
            if let email = c.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty,
               let link = URL(string: "mailto:" + (PhoneRU.encode(email)?.replacingOccurrences(of: "%40", with: "@") ?? email)) {
                IconTileButton("Почта", symbol: "envelope.fill", palette: .slate) { ContactActions.open(link) }
            }
            if let site = siteURL(c.site) {
                IconTileButton("Сайт", symbol: "safari.fill", palette: .slate) { ContactActions.open(site) }
            }
            if let route = routeURL(c) {
                IconTileButton("Маршрут", symbol: "car.fill", palette: .orange) { ContactActions.open(route) }
            }
        }
    }

    private func detailsCard(_ c: CraftContact) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let address = c.address, !address.isEmpty {
                Label { Text(verbatim: address).textSelection(.enabled) } icon: { Image(systemName: "mappin.and.ellipse") }
            }
            if let company = c.company, !company.isEmpty, company != c.name {
                Label { Text(verbatim: company) } icon: { Image(systemName: "building.2") }
            }
            if let price = c.priceNote, !price.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Цены и условия").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                    Text(verbatim: price).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(sourceText(c)).font(.footnote).foregroundStyle(Theme.faint)
        }
        .font(.subheadline).foregroundStyle(Theme.inkSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .softCard(radius: 20)
    }

    private func quotesCard(_ c: CraftContact) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Названные цены", actionTitle: "Добавить", inCard: true) {
                quoteAmount = ""
                quoteScope = ""
                addingQuote = true
            }
            let quotes = (c.quotes ?? []).sorted { $0.date > $1.date }
            if quotes.isEmpty {
                Text("Цены из разговоров и предложений появятся здесь").font(.footnote).foregroundStyle(Theme.muted)
            }
            ForEach(Array(quotes.enumerated()), id: \.offset) { _, q in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: q.scope.isEmpty ? (q.trade.map { $0.title.tr } ?? "Цена".tr) : q.scope)
                            .font(.subheadline).foregroundStyle(Theme.ink)
                        Text(q.date.formatted(date: .abbreviated, time: .omitted)).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(CalculationEngine.money(q.amount)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                }
            }
        }
        .padding(16)
        .softCard(radius: 20)
    }

    @ViewBuilder private func notesCard(_ c: CraftContact) -> some View {
        if let note = c.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Заметки — видите только вы").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .softCard(radius: 20)
        }
    }

    private func bottomButtons(_ c: CraftContact) -> some View {
        VStack(spacing: 10) {
            if c.role.isCraft || c.role == .foreman {
                Button { callMaster = true } label: { SecondaryActionLabel(title: "Отправить задание", icon: "paperplane.fill") }
                    .buttonStyle(PremiumPressStyle())
            }
            if store.inObject, !inTeam(c) {
                Button { addToTeam(c) } label: { SecondaryActionLabel(title: "В команду объекта", icon: "person.3.fill") }
                    .buttonStyle(PremiumPressStyle())
            }
            Button { ContactVCard.share(c) } label: { SecondaryActionLabel(title: "Поделиться контактом", icon: "square.and.arrow.up") }
                .buttonStyle(PremiumPressStyle())
            Button(role: .destructive) { confirmDelete = true } label: {
                Text("Удалить контакт").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity).frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private func inTeam(_ c: CraftContact) -> Bool {
        let key = c.phoneKey
        return store.projectTeam.contains { member in
            member.contactID == c.id || (key != nil && member.phone.flatMap(PhoneRU.normalize) == key)
        }
    }

    private func addToTeam(_ c: CraftContact) {
        store.projectTeam.append(ObjectTeamMember(name: c.name, role: c.role.rawValue, phone: c.phone, telegram: c.telegram,
                                                  note: nil, shared: false, contactID: c.id))
        Haptics.success()
        flash("Добавлен в команду объекта")
    }

    private func saveQuote() {
        guard let amount = CallRecap.parsePrice(quoteAmount), let contact = book.contact(contactID) else { return }
        book.addQuote(CraftQuote(amount: amount, trade: contact.mainTrade, scope: quoteScope.trimmingCharacters(in: .whitespacesAndNewlines), days: nil, date: Date()),
                      to: contact.id)
        Haptics.success()
    }

    private func flash(_ key: String) {
        notice = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if notice == key { notice = nil }
        }
    }

    private func siteURL(_ site: String?) -> URL? {
        guard let site = site?.trimmingCharacters(in: .whitespacesAndNewlines), !site.isEmpty else { return nil }
        return URL(string: site.lowercased().hasPrefix("http") ? site : "https://" + site)
    }

    private func routeURL(_ c: CraftContact) -> URL? {
        if let lat = c.latitude, let lon = c.longitude { return CraftSearchLinks.yandexRoute(latitude: lat, longitude: lon) }
        guard let address = c.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty else { return nil }
        return CraftSearchLinks.yandexMaps(query: address, latitude: nil, longitude: nil)
    }

    private func sourceText(_ c: CraftContact) -> String {
        let added = c.createdAt.formatted(date: .abbreviated, time: .omitted)
        switch c.source ?? "manual" {
        case "iosContacts": return String(format: "Из Контактов iPhone · %@".tr, added)
        case "tender": return String(format: "Из тендера · %@".tr, added)
        case "map": return String(format: "Из Apple Карт · %@".tr, added)
        case "partner": return String(format: "Партнёр приложения · %@".tr, added)
        default: return String(format: "Добавлен вручную · %@".tr, added)
        }
    }
}

/// Звёзды личной оценки 1–5; повторное касание той же звезды снимает оценку.
struct RatingStars: View {
    let rating: Int?
    let onChange: (Int?) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { value in
                Button {
                    Haptics.selection()
                    onChange(rating == value ? nil : value)
                } label: {
                    Image(systemName: (rating ?? 0) >= value ? "star.fill" : "star")
                        .font(.subheadline)
                        .foregroundStyle((rating ?? 0) >= value ? Theme.pick : Theme.faint)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(format: "Моя оценка: %lld из 5".tr, value)))
                .accessibilityAddTraits((rating ?? 0) == value ? .isSelected : [])
            }
        }
    }
}

// MARK: - «Что спросить у мастера» и «Проверить по ИНН»

/// Чек‑лист договорённостей с отметками, которые хранятся в контакте.
struct CraftChecklistCard: View {
    let contact: CraftContact
    @State private var expanded = false

    private var items: [String] { CraftChecklist.items(for: contact.mainTrade) }
    private var done: Set<String> { Set(contact.checked ?? []) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Что спросить у мастера").font(.headline).foregroundStyle(Theme.ink)
                        Text(String(format: "Договорились: %lld из %lld".tr, items.filter { done.contains($0) }.count, items.count))
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(items, id: \.self) { item in
                    let on = done.contains(item)
                    Button {
                        Haptics.selection()
                        ContactsBook.shared.setChecked(item, !on, for: contact.id)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Theme.success : Theme.faint)
                            Text(item.tr).font(.subheadline).foregroundStyle(Theme.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(16)
        .softCard(radius: 20)
    }
}

/// Официальные проверки мастера: самозанятый, ЕГРЮЛ/ЕГРИП, долги у приставов. ИНН копируется — формы не заполняются по ссылке.
struct CraftCheckLinks: View {
    let inn: String?
    var onNotice: ((String) -> Void)? = nil

    init(inn: String?, onNotice: ((String) -> Void)? = nil) {
        self.inn = inn
        self.onNotice = onNotice
    }

    private var cleanINN: String? {
        let value = inn?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Проверить по ИНН").font(.headline).foregroundStyle(Theme.ink)
            if let inn = cleanINN {
                HStack(spacing: 8) {
                    Text(verbatim: "ИНН".tr + " " + inn).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    if CraftChecks.isValidINN(inn) {
                        StatusTag("ИНН корректный", kind: .success, icon: "checkmark")
                    } else {
                        StatusTag("Проверьте цифры ИНН", kind: .warning, icon: "exclamationmark.triangle.fill")
                    }
                }
            } else {
                Text("Попросите ИНН — честный мастер даст его для договора").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(CraftChecks.services) { service in
                Button {
                    if let inn = cleanINN {
                        ContactActions.copy(inn)
                        onNotice?("ИНН скопирован — вставьте на сайте")
                    }
                    if let url = URL(string: service.url) { ContactActions.open(url) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.shield").foregroundStyle(Theme.accent)
                        Text(service.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .softCard(radius: 20)
    }
}

// MARK: - Редактор

struct ContactEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var contact: CraftContact
    let isNew: Bool
    var onSaved: ((UUID) -> Void)? = nil
    @State private var duplicate: CraftContact?
    @State private var askMerge = false

    init(contact: CraftContact, isNew: Bool, onSaved: ((UUID) -> Void)? = nil) {
        CraftUI.prepare()
        _contact = State(initialValue: contact)
        self.isNew = isNew
        self.onSaved = onSaved
    }

    private func text(_ key: WritableKeyPath<CraftContact, String?>) -> Binding<String> {
        Binding(get: { contact[keyPath: key] ?? "" }, set: { contact[keyPath: key] = $0 })
    }

    private var canSave: Bool {
        !contact.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(contact.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                whoSection
                tradeSection
                linkSection
                checkSection
                Section("Моя оценка") {
                    RatingStars(rating: contact.rating) { contact.rating = $0 }
                }
                Section("Цены и условия") {
                    TextField("Например: плитка 1 800 ₽/м², аванс 30 %", text: text(\.priceNote), axis: .vertical).lineLimit(2...5)
                }
                Section {
                    TextField("Заметки", text: text(\.note), axis: .vertical).lineLimit(3...8)
                } header: {
                    Text("Заметки — видите только вы")
                } footer: {
                    Text("Контакты хранятся только на этом iPhone и никуда не отправляются.")
                }
            }
            .navigationTitle((isNew ? "Новый контакт" : "Изменить контакт").tr)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }.fontWeight(.semibold).disabled(!canSave)
                }
            }
            .confirmationDialog("Такой номер уже есть — объединить?", isPresented: $askMerge, titleVisibility: .visible) {
                Button("Объединить") { finishMerge() }
                Button("Сохранить отдельно") { finishSeparately() }
                Button("Отмена", role: .cancel) {}
            } message: {
                if let duplicate { Text(verbatim: duplicate.name + " · " + duplicate.subtitle) }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(Theme.Radius.sheet)
        .tint(Theme.accent)
    }

    private var whoSection: some View {
        Section("Кто") {
            TextField("Имя или название", text: $contact.name)
                .textContentType(.name)
            TextField("Компания", text: text(\.company))
                .textContentType(.organizationName)
            Picker("Роль", selection: $contact.role) {
                ForEach(ContactRole.allCases) { role in Text(role.title.tr).tag(role) }
            }
            if isNew {
                Button {
                    ContactImporter.pick { picked in contact = contact.merged(with: picked).withName(picked.name) }
                } label: {
                    Label("Заполнить из Контактов", systemImage: "person.crop.circle.badge.plus")
                }
            }
        }
    }

    private var tradeSection: some View {
        Section("Специальность") {
            NavigationLink {
                TradePickerView(selection: $contact.trades)
            } label: {
                HStack {
                    Text("Специальность").foregroundStyle(Theme.ink)
                    Spacer()
                    Text(contact.trades.isEmpty ? "Не выбрана".tr : contact.trades.map { $0.title.tr }.joined(separator: ", "))
                        .foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            if contact.trades.isEmpty, let suggested = Trade.match([contact.name, contact.company ?? "", contact.note ?? ""].joined(separator: " ")) {
                Button {
                    contact.trades = [suggested]
                } label: {
                    Label(String(format: "Похоже, это %@".tr, suggested.title.tr), systemImage: "sparkles")
                }
            }
        }
    }

    private var linkSection: some View {
        Section("Связь") {
            TextField("Телефон", text: text(\.phone))
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
            Toggle("WhatsApp на этом номере", isOn: Binding(get: { contact.whatsapp ?? false }, set: { contact.whatsapp = $0 ? true : nil }))
                .tint(Theme.accent)
            TextField("Telegram: @имя или номер", text: text(\.telegram))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Ссылка на профиль MAX", text: text(\.maxProfile))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Почта", text: text(\.email))
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Сайт", text: text(\.site))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Адрес", text: text(\.address), axis: .vertical)
                .lineLimit(1...3)
        }
    }

    private var checkSection: some View {
        Section {
            TextField("ИНН (для проверки)", text: text(\.inn))
                .keyboardType(.numberPad)
        } footer: {
            let inn = (contact.inn ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !inn.isEmpty && !CraftChecks.isValidINN(inn) {
                Text("Проверьте цифры ИНН: 10 цифр у организации, 12 — у ИП и самозанятого")
            } else {
                Text("По ИНН можно проверить самозанятого, ИП или организацию и долги у приставов")
            }
        }
    }

    /// Чистка полей перед записью: пробелы, пустые строки → nil, номер — в «+7…».
    private func cleaned() -> CraftContact {
        var c = contact
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.phone = clean(c.phone).map { PhoneRU.normalize($0) ?? $0 }
        if c.name.isEmpty, let phone = c.phone { c.name = PhoneRU.display(phone) }
        c.company = clean(c.company)
        c.telegram = clean(c.telegram)
        c.maxProfile = clean(c.maxProfile)
        c.email = clean(c.email)
        c.site = clean(c.site)
        c.address = clean(c.address)
        c.inn = clean(c.inn)?.filter(\.isNumber)
        c.priceNote = clean(c.priceNote)
        c.note = clean(c.note)
        if c.source == nil { c.source = "manual" }
        return c
    }

    private func save() {
        let c = cleaned()
        if let dup = ContactsBook.shared.duplicate(of: c) {
            duplicate = dup
            askMerge = true
            return
        }
        let id = ContactsBook.shared.insertSeparately(c)
        finish(id)
    }

    private func finishMerge() {
        guard let target = duplicate else { return }
        ContactsBook.shared.merge(cleaned(), into: target.id)
        finish(target.id)
    }

    private func finishSeparately() {
        let id = ContactsBook.shared.insertSeparately(cleaned())
        finish(id)
    }

    private func finish(_ id: UUID) {
        Haptics.success()
        onSaved?(id)
        dismiss()
    }
}

private extension CraftContact {
    /// Имя из выбранного контакта, если своё ещё не набрано.
    func withName(_ name: String) -> CraftContact {
        var c = self
        if c.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { c.name = name }
        return c
    }
}

/// Выбор специальностей (несколько), в порядке работ на объекте.
struct TradePickerView: View {
    @Binding var selection: [Trade]

    var body: some View {
        MaketList {
            ForEach(Trade.workOrder) { trade in
                let on = selection.contains(trade)
                Button {
                    Haptics.selection()
                    if on { selection.removeAll { $0 == trade } } else { selection.append(trade) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: trade.icon).foregroundStyle(Theme.accent).frame(width: 26)
                        Text(trade.title.tr).foregroundStyle(Theme.ink)
                        Spacer()
                        if on { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .navigationTitle("Специальность")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Контакты iPhone и визитка

/// Выбор контакта из Контактов iPhone: доступ ко всей книге не нужен, приложение получает только выбранного человека.
@MainActor enum ContactImporter {
    private static var delegate: ContactPickDelegate?

    static func pick(_ onPick: @escaping (CraftContact) -> Void) {
        let pickDelegate = ContactPickDelegate { picked in onPick(ContactImporter.contact(from: picked)) }
        delegate = pickDelegate
        let picker = CNContactPickerViewController()
        picker.delegate = pickDelegate
        ContactActions.topController()?.present(picker, animated: true)
    }

    /// Имя, номера, почта, сайт, адрес и подсказка специальности («Сергей сантехник» → сантехник).
    static func contact(from cn: CNContact) -> CraftContact {
        CraftUI.prepare()
        var c = CraftContact()
        var parts: [String] = []
        if cn.isKeyAvailable(CNContactGivenNameKey) { parts.append(cn.givenName) }
        if cn.isKeyAvailable(CNContactFamilyNameKey) { parts.append(cn.familyName) }
        let person = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
        let org = cn.isKeyAvailable(CNContactOrganizationNameKey) ? cn.organizationName.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let job = cn.isKeyAvailable(CNContactJobTitleKey) ? cn.jobTitle : ""
        c.name = person.isEmpty ? org : person
        c.company = (person.isEmpty || org.isEmpty) ? nil : org
        var phones: [String] = []
        if cn.isKeyAvailable(CNContactPhoneNumbersKey) { phones = cn.phoneNumbers.map { $0.value.stringValue } }
        c.phone = phones.first.map { PhoneRU.normalize($0) ?? $0 }
        var notes: [String] = []
        if phones.count > 1 {
            notes.append(String(format: "Другие номера: %@".tr, phones.dropFirst().map { PhoneRU.display($0) }.joined(separator: ", ")))
        }
        if !job.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { notes.append(job) }
        c.note = notes.isEmpty ? nil : notes.joined(separator: "\n")
        if cn.isKeyAvailable(CNContactEmailAddressesKey), let email = cn.emailAddresses.first { c.email = email.value as String }
        if cn.isKeyAvailable(CNContactUrlAddressesKey), let url = cn.urlAddresses.first { c.site = url.value as String }
        if cn.isKeyAvailable(CNContactPostalAddressesKey), let postal = cn.postalAddresses.first {
            let text = CNPostalAddressFormatter.string(from: postal.value, style: .mailingAddress)
                .components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: ", ")
            c.address = text.isEmpty ? nil : text
        }
        if let trade = Trade.match([person, job, org].joined(separator: " ")) {
            c.trades = [trade]
            c.role = person.isEmpty ? .brigade : .master
        } else if person.isEmpty && !org.isEmpty {
            c.role = .store
        }
        c.source = "iosContacts"
        c.sourceRef = cn.identifier
        return c
    }
}

final class ContactPickDelegate: NSObject, CNContactPickerDelegate {
    private let onPick: (CNContact) -> Void

    init(onPick: @escaping (CNContact) -> Void) {
        self.onPick = onPick
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
        let onPick = self.onPick
        // Окно выбора закрывается само; новый лист (редактор контакта) открываем, когда оно уже ушло с экрана.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onPick(contact) }
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {}
}

/// Визитка .vcf для «Поделиться контактом» (без заметок и личной оценки).
@MainActor enum ContactVCard {
    static func share(_ c: CraftContact) {
        let card = CNMutableContact()
        if c.role.group == .stores || c.name == c.company {
            card.organizationName = c.name
        } else {
            card.givenName = c.name
            if let company = c.company { card.organizationName = company }
        }
        if !c.trades.isEmpty { card.jobTitle = c.trades.map { $0.title.tr }.joined(separator: ", ") }
        if let phone = c.phone, !phone.isEmpty {
            card.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: PhoneRU.normalize(phone) ?? phone))]
        }
        if let email = c.email, !email.isEmpty { card.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: email as NSString)] }
        if let site = c.site, !site.isEmpty { card.urlAddresses = [CNLabeledValue(label: CNLabelWork, value: site as NSString)] }
        let list: [CNContact] = [card]
        guard let data = try? CNContactVCardSerialization.data(with: list) else { return }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_ абвгдеёжзийклмнопрстуфхцчшщъыьэюяАБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ")
        let base = String(c.name.filter { allowed.contains($0) }.prefix(60)).trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((base.isEmpty ? "contact" : base) + ".vcf")
        do {
            try data.write(to: url, options: .atomic)
            ContactActions.share([url])
        } catch {
            ContactActions.share([[c.name, c.phone.map(PhoneRU.display) ?? ""].filter { !$0.isEmpty }.joined(separator: " ")])
        }
    }
}

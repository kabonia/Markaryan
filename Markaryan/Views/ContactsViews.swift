import SwiftUI
import UserNotifications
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

/// Лист «Разговор с … — записать итог?»: о чём договорились, цена, когда приедет и когда перезвонить.
struct CallRecapSheet: View {
    let call: PendingCall
    let close: () -> Void
    @State private var agreed = ""
    @State private var price = ""
    @State private var hasVisit = false
    @State private var visit = CallRecapSheet.tomorrow
    @State private var hasCallBack = false
    @State private var callBack = CallRecapSheet.tomorrow
    /// Уведомления запрещены в Настройках iPhone: «Напомним» было бы неправдой.
    @State private var silent = false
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
    private var amount: Double? { CallRecap.parsePrice(price) }
    /// Записывать нечего — кнопка серая: пустой «Разговор с Иваном» дневнику не нужен.
    private var isEmpty: Bool { agreed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && amount == nil && !hasVisit && !hasCallBack }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    TextField("Например: начнёт после стяжки, нужен аванс на материалы", text: $agreed, axis: .vertical).lineLimit(2...6)
                    TextField("Цена, ₽", text: $price).keyboardType(.numbersAndPunctuation)
                    if let amount { Text(verbatim: CalculationEngine.money(amount)).foregroundStyle(Theme.muted) }
                } header: { Text("О чём договорились") }
                dates
                Section {} footer: {
                    Text(hasObject ? "Запись появится в дневнике объекта, цена — в карточке мастера." : "Объект не выбран: итог сохранится в карточке мастера.")
                }
            }
            .maketPinned {
                PrimaryButton(title: "Записать", icon: "checkmark") { save() }.disabled(isEmpty)
                if isEmpty { MaketDisabledReason("Впишите, о чём договорились, или отметьте срок") }
            }
            .navigationTitle(Text(verbatim: call.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Не нужно") { skip() } } }
            .holdsScreen(!isEmpty)
            .interactiveDismissDisabled(!isEmpty)
            .task {
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                silent = settings.authorizationStatus == .denied
            }
        }
        .tint(Theme.accent)
    }

    @ViewBuilder private var dates: some View {
        Section {
            Toggle("Приедет или начнёт", isOn: $hasVisit.animation(.snappy))
            if hasVisit {
                DatePicker("Когда", selection: $visit, in: Date()...)
                Label("Напомним накануне и за час", systemImage: "bell").font(.footnote).foregroundStyle(Theme.muted)
            }
            Toggle("Перезвонить", isOn: $hasCallBack.animation(.snappy))
            if hasCallBack {
                DatePicker("Когда перезвонить", selection: $callBack, in: Date()...)
                Label("Напомним в это время, в уведомлении будет «Позвонить»", systemImage: "bell").font(.footnote).foregroundStyle(Theme.muted)
            }
            if silent, hasVisit || hasCallBack {
                Button { PhoneSettings.notifications() } label: { Label("Уведомления выключены — включить", systemImage: "bell.slash") }
            }
        }
    }

    private func skip() {
        skips += 1
        // Три «Не нужно» подряд — больше не спрашиваем (включается снова в «Мои мастера и магазины»).
        if skips >= 3 { off = true; skips = 0 }
        close()
    }

    private func save() {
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
            contactID = book.upsert(card(note: text))
        }
        store?.addCallTasks(call, agreed: agreed, visit: visitDate, callBack: callBackDate)
        if let amount {
            // Цену назвал человек, которого в книге ещё нет, — заводим карточку: иначе сравнить её будет не с чем.
            let id = contactID ?? book.upsert(card(note: nil))
            book.addQuote(CraftQuote(amount: amount, trade: call.trade, scope: agreed.trimmingCharacters(in: .whitespacesAndNewlines), days: nil, date: Date()), to: id)
        }
        skips = 0
        Haptics.success()
        close()
    }

    /// Человека нет в книге — карточка из звонка.
    private func card(note: String?) -> CraftContact {
        var card = CraftContact()
        card.name = call.name
        card.phone = PhoneRU.normalize(call.phone) ?? call.phone
        if let trade = call.trade { card.trades = [trade] }
        card.role = call.trade == nil ? .other : .master
        card.note = note
        card.source = "manual"
        return card
    }
}

// MARK: - Черновик карточки

/// Черновик для листа редактора.
struct ContactDraft: Identifiable {
    let id = UUID()
    var contact: CraftContact
    var isNew: Bool
}

// MARK: - Редактор

struct ContactEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var contact: CraftContact
    let isNew: Bool
    var onSaved: ((UUID) -> Void)? = nil
    private let start: CraftContact
    @State private var duplicate: CraftContact?
    @State private var askMerge = false

    init(contact: CraftContact, isNew: Bool, onSaved: ((UUID) -> Void)? = nil) {
        CraftUI.prepare()
        _contact = State(initialValue: contact)
        start = contact
        self.isNew = isNew
        self.onSaved = onSaved
    }

    private func text(_ key: WritableKeyPath<CraftContact, String?>) -> Binding<String> {
        Binding(get: { contact[keyPath: key] ?? "" }, set: { contact[keyPath: key] = $0 })
    }

    private var changed: Bool { contact != start }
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
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .maketPinned {
                PrimaryButton(title: "Сохранить", icon: "checkmark") { save() }.disabled(!canSave)
                if !canSave { MaketDisabledReason("Впишите имя или телефон") }
            }
            .holdsScreen(changed)
            .interactiveDismissDisabled(changed)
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

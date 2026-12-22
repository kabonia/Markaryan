import Foundation

// Первый запуск (кому, что спросить, что советовать на этом iPhone), заставка раз в день, код приглашения, экскурсия «Что где»,
// уведомления и тихие часы, архив «Выгрузить всё» — и переводы всех этих слов.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }
func same<T: Equatable>(_ a: T, _ b: T, _ m: String) { check(a == b, "\(m): «\(a)» вместо «\(b)»") }
var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

// MARK: Знакомство

check(FirstRun.shows(done: false, used: false), "новичку — показать")
check(!FirstRun.shows(done: true, used: false), "проходил прежнее знакомство — не показывать")
check(!FirstRun.shows(done: false, used: true), "данные из копии iCloud, отметки нет — не показывать")
let pro = FirstRun.Phone(scans: true, tracks: true), usual = FirstRun.Phone(scans: false, tracks: true), bare = FirstRun.Phone(scans: false, tracks: false)
same(FirstRun.ways(.apartment, phone: pro), [.scanRoom, .planPhoto, .roomBySize, .designPhoto], "квартира, iPhone Pro")
same(FirstRun.ways(.apartment, phone: usual), [.outlineFloor, .planPhoto, .roomBySize, .designPhoto], "квартира, обычный iPhone")
same(FirstRun.ways(.apartment, phone: bare), [.roomBySize, .planPhoto, .drawRoom, .designPhoto], "квартира, без камеры для обмера")
same(FirstRun.ways(.house, phone: pro), [.scanRoom, .houseOutside, .planPhoto, .facade], "дом, iPhone Pro")
same(FirstRun.ways(.house, phone: usual), [.outlineFloor, .planPhoto, .drawRoom, .facade], "дом, обычный iPhone")
for home in FirstRun.Home.allCases { for phone in [pro, usual, bare] {
    let ways = FirstRun.ways(home, phone: phone)
    check(ways.count == 4 && Set(ways).count == 4 && ways[0] == FirstRun.advised(phone), "четыре разных способа, первый советуем: \(home) \(phone)")
    check(phone.scans || !ways.contains(.scanRoom) && !ways.contains(.houseOutside), "без датчика скана не предлагаем")
    check(phone.tracks || !ways.contains(.outlineFloor), "пол не видит — обвести не предлагаем")
    check(ways[0].work == nil, "советуем бесплатное")
} }
same(FirstRun.Home.allCases.map(\.next), [.start, .start, .code, .example], "куда дальше")
same(FirstRun.Home.allCases.map(\.kind), ["apartment", "house", nil, nil], "тип первого объекта")
same(FirstRun.Home.allCases.map(\.goal), ["apartment", "house", nil, "browse"], "цель — прежними словами")

check(LaunchFilm.plays(last: nil, now: at("2026-12-22T10:00:00Z"), calendar: utc), "первый запуск — ролик")
check(!LaunchFilm.plays(last: "2026-12-22", now: at("2026-12-22T23:00:00Z"), calendar: utc), "в тот же день — без ролика")
check(LaunchFilm.plays(last: "2026-12-22", now: at("2026-12-23T00:10:00Z"), calendar: utc), "завтра — снова")

// MARK: Код приглашения

same(ObjectCode.typed("ab12-cd 34ff"), "AB2CD34F", "без лишних знаков и не длиннее кода")
same(ObjectCode.typed("авсе2345"), "ABCE2345", "русские буквы‑двойники")
same(ObjectCode.find(in: "AB2CD34F"), "AB2CD34F", "скопировали код")
same(ObjectCode.find(in: " ab2c d34f\n"), "AB2CD34F", "строчными и с пробелом")
same(ObjectCode.find(in: ObjectCode.invitation(object: "КВАРТИРА", code: "HJ7KLM9P", app: "СтройПлан 3D", link: URL(string: "https://apps.apple.com/app/id1234567890"))), "HJ7KLM9P", "из приглашения")
same(ObjectCode.find(in: "Открой наш объект «Дом» в приложении СтройПлан 3D: Объекты → «Открыть по коду» → QWERTYUA"), "QWERTYUA", "из прежнего приглашения, код без цифр")
same(ObjectCode.find(in: "BUILDING: код AB2CD34F"), "AB2CD34F", "слово с цифрой вернее")
check(ObjectCode.find(in: "Привет! Когда приедешь?") == nil && ObjectCode.find(in: "") == nil && ObjectCode.find(in: "building") == nil, "кода нет")
check(ObjectCode.isWhole("AB2CD34F") && !ObjectCode.isWhole("AB2CD34") && !ObjectCode.isWhole("AB1CD34F"), "полный код")
check(ObjectCode.invitation(object: "Дом", code: "AB2CD34F", app: "X", link: nil).contains("App Store"), "ссылки нет — где искать")

same(AppLink.url(id: "1234567890")?.absoluteString, "https://apps.apple.com/app/id1234567890", "ссылка на приложение")
check(AppLink.url(id: "") == nil && AppLink.url(id: nil) == nil && AppLink.url(id: "id123456789") == nil, "номера нет — ссылки нет")

// MARK: Экскурсия

same(AppTour.steps.map(\.tab), [0, 2, 1, 3, nil, nil], "вкладки слева направо, потом верх экрана и лупа")
check(Set(AppTour.steps.map(\.place)).count == AppTour.steps.count && AppTour.steps.allSatisfy { $0.text.count <= 120 }, "шесть мест, коротко")
same(AppTour.steps[3].line, "Работы — кто и когда: график, замечания, приёмка, отчёты и команда.", "строка памятки")

// MARK: Уведомления

let defaults = UserDefaults(suiteName: "first-run-tests")!
defaults.removePersistentDomain(forName: "first-run-tests")
defaults.set(false, forKey: "notify.payments"); defaults.set(false, forKey: "notify.crew")
check(!NotifyPrefs.isOn(.payments, defaults: defaults), "прежний переключатель читается")
check([.tasks, .deliveries, .ready].allSatisfy { NotifyPrefs.isOn($0, defaults: defaults) }, "новые виды включены")
NotifyPrefs.set(.ready, false, defaults: defaults)
check(!NotifyPrefs.isOn(.ready, defaults: defaults), "выключили")
let night = at("2026-12-22T23:30:00Z"), morning = at("2026-12-22T07:59:00Z"), day = at("2026-12-22T09:00:00Z")
for kind in [NotifyKind.payments, .tasks, .ready] {
    check(!NotifyPrefs.sounds(kind, at: night, quiet: true, calendar: utc) && !NotifyPrefs.sounds(kind, at: morning, quiet: true, calendar: utc), "ночью без звука: \(kind)")
    check(NotifyPrefs.sounds(kind, at: day, quiet: true, calendar: utc) && NotifyPrefs.sounds(kind, at: night, quiet: false, calendar: utc), "днём и без тихих часов — со звуком: \(kind)")
}
check(NotifyPrefs.sounds(.deliveries, at: night, quiet: true, calendar: utc), "час закупки человек выбрал сам")

// MARK: Имя

same(UserName.shown(own: " Ирина ", signer: "Петров П."), "Ирина", "своё имя главнее реквизитов")
same(UserName.shown(own: "", signer: "Петров П."), "Петров П.", "имени нет — подписант")
check(UserName.shown(own: " ", signer: "") == nil && UserName.letter(own: "", signer: "") == nil, "имени не знаем")
same(UserName.letter(own: "«ирина»", signer: ""), "И", "буква на плитке")
same(UserName.clean("  Анна \n Мария "), "Анна Мария", "без лишних пробелов")

// MARK: Помощь

check(HelpContent.questions.allSatisfy { ($0.place == nil) == ($0.button == nil) && !$0.answer.contains("→") && $0.answer.count <= 160 }, "у места есть кнопка, адресов вместо кнопок нет")
same(HelpContent.find("кредиты вернуть").map(\.id), [], "нет всех слов — не находим")
same(HelpContent.find("вернулись кредиты").map(\.id), ["refund"], "поиск по ответу")
same(HelpContent.find(" ").count, HelpContent.questions.count, "пустой запрос — все вопросы")

// MARK: Архив

let photo = URL(fileURLWithPath: "/tmp/project-1.JPG")
let items = [AccountArchive.Item(source: URL(fileURLWithPath: "/tmp/x.smetapro"), folder: .objects, title: "Квартира/на Лесной: 5"),
             AccountArchive.Item(source: photo, folder: .photos, object: "Дом", title: "Кухня", date: at("2026-12-01T12:00:00Z")),
             AccountArchive.Item(source: photo, folder: .photos, object: "Дом", title: "кухня", date: at("2026-12-01T13:00:00Z")),
             AccountArchive.Item(source: photo, folder: .photos, object: "Дом", title: "Кухня", date: at("2026-12-01T14:00:00Z")),
             AccountArchive.Item(source: URL(fileURLWithPath: "/tmp/v.mp4"), folder: .videos, title: " .\n ")]
same(AccountArchive.layout(items, calendar: utc).map(\.path), ["Объекты/Квартира на Лесной 5.smetapro", "Фото/Дом/2026-12-01 Кухня.jpg", "Фото/Дом/2026-12-01 кухня 2.jpg",
                                                               "Фото/Дом/2026-12-01 Кухня 3.jpg", "Видео/Без названия.mp4"], "имена в архиве")
check(AccountArchive.safe(String(repeating: "я", count: 200)).count == 60, "длинное имя")
check(AccountArchive.warning(objects: [], files: 0) == nil, "скопировалось всё")
same(AccountArchive.warning(objects: ["Дом"], files: 2), "Не скопировались объекты: Дом. Не скопировалось файлов: 2. Освободите место на iPhone и соберите архив ещё раз.", "чего в архиве нет")

// MARK: Переводы

for language in ["en", "es", "zh-Hans"] {
    AppLanguage.code = language
    for home in FirstRun.Home.allCases { _ = home.title.tr; _ = home.note.tr }
    for way in FirstRun.Way.allCases { _ = way.title.tr; _ = way.note.tr; _ = way.button.tr }
    for step in AppTour.steps { _ = step.line }
    for kind in NotifyKind.allCases { _ = kind.title.tr; _ = kind.detail.tr }
    for folder in AccountArchive.Folder.allCases { _ = folder.rawValue.tr }
    for question in HelpContent.questions { _ = question.title.tr; _ = question.answer.tr; _ = question.button?.tr }
    _ = HelpContent.operatorHours.tr
    _ = AccountArchive.safe(""); _ = AccountArchive.readme(app: "X", objects: 2); _ = AccountArchive.warning(objects: ["X"], files: 1)
    let letter = ObjectCode.invitation(object: "X", code: "AB2CD34F", app: "Y", link: nil)
    _ = ObjectCode.invitation(object: "X", code: "AB2CD34F", app: "Y", link: photo)
    same(ObjectCode.find(in: letter), "AB2CD34F", "код из приглашения, \(language)")
}
for line in badStrings.sorted() { check(false, line) }

print(failures == 0 ? "first run tests OK" : "FAILED \(failures)"); exit(failures == 0 ? 0 : 1)

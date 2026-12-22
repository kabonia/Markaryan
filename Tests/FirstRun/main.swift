import Foundation

// Первый запуск (кому, что спросить, с чего начать на этом iPhone), код приглашения, экскурсия «Что где»,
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
same(FirstRun.ways(.apartment, phone: pro), [.scanRoom, .planPhoto, .drawRoom, .designPhoto], "квартира, iPhone Pro")
same(FirstRun.ways(.apartment, phone: usual), [.scanRoom, .planPhoto, .drawRoom, .designPhoto], "квартира, обычный iPhone: скан обводит пол")
same(FirstRun.ways(.apartment, phone: bare), [.roomBySize, .planPhoto, .drawRoom, .designPhoto], "квартира, камера пола не видит")
same(FirstRun.ways(.house, phone: pro), [.scanRoom, .planPhoto, .houseOutside, .facade], "дом, iPhone Pro")
same(FirstRun.ways(.house, phone: usual), [.scanRoom, .planPhoto, .drawRoom, .facade], "дом, обычный iPhone")
for home in FirstRun.Home.allCases { for phone in [pro, usual, bare] {
    let ways = FirstRun.ways(home, phone: phone)
    check(ways.count == 4 && Set(ways).count == 4 && ways[0] == FirstRun.advised(phone), "четыре разных способа, первый советуем: \(home) \(phone)")
    check(phone.scans || !ways.contains(.houseOutside), "без датчика дом снаружи не снять")
    check(phone.tracks || !ways.contains(where: \.needsCamera), "камера пола не видит — съёмку не предлагаем")
    check(ways[0].work == nil, "советуем бесплатное")
} }
check(FirstRun.Way.scanRoom.note(pro) != FirstRun.Way.scanRoom.note(usual), "на обычном iPhone скан — другая работа руками")
check(FirstRun.showsMovedHint(done: true, used: false, seen: false) && FirstRun.showsMovedHint(done: false, used: true, seen: false), "пользовались прежней сборкой — подсказать, где объекты")
check(!FirstRun.showsMovedHint(done: true, used: true, seen: true) && !FirstRun.showsMovedHint(done: false, used: false, seen: false), "второй раз и новичку — не показывать")
same(FirstRun.Home.allCases.map(\.next), [.start, .start, .code, .example], "куда дальше")
same(FirstRun.Home.allCases.map(\.kind), ["apartment", "house", nil, nil], "тип первого объекта")
same(FirstRun.Home.allCases.map(\.goal), ["apartment", "house", nil, "browse"], "цель — прежними словами")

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
defaults.set(false, forKey: "notify.payments"); defaults.set(false, forKey: "notify.crew"); defaults.set(true, forKey: "notify.photoOfDay")
check(!NotifyPrefs.isOn(.payments, defaults: defaults) && !NotifyPrefs.isOn(.crew, defaults: defaults) && NotifyPrefs.isOn(.photoOfDay, defaults: defaults), "прежние переключатели читаются")
same(NotifyKind.allCases.filter { ![.payments, .crew, .photoOfDay].contains($0) && !NotifyPrefs.isOn($0, defaults: defaults) }, [.nika], "остальное включено, советы — только по желанию")
NotifyPrefs.set(.ready, false, defaults: defaults)
check(!NotifyPrefs.isOn(.ready, defaults: defaults), "выключили")
same(NotifyKind.allCases.map(\.title), ["Платежи", "Сроки задач", "Закупка", "Приёмка", "Фото дня", "Сообщения мастеров", "Готово у ИИ", "Советы Ники"], "имена и порядок списка")
same(NotifyKind.allCases.filter(NotifyKind.shown.contains), NotifyKind.shown, "показываем в том же порядке")
let night = at("2026-12-22T23:30:00Z"), morning = at("2026-12-22T07:59:00Z"), day = at("2026-12-22T09:00:00Z")
for kind in NotifyKind.allCases where kind != .deliveries {
    check(!NotifyPrefs.sounds(kind, at: night, quiet: true, calendar: utc) && !NotifyPrefs.sounds(kind, at: morning, quiet: true, calendar: utc), "ночью без звука: \(kind)")
    let loud = ![.photoOfDay, .nika].contains(kind)
    check(NotifyPrefs.sounds(kind, at: day, quiet: true, calendar: utc) == loud && NotifyPrefs.sounds(kind, at: night, quiet: false, calendar: utc) == loud, "днём и без тихих часов звучит всё, кроме сведений: \(kind)")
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

same(AccountArchive.warning(objects: [], files: 0, partial: ["Дом", "Дача"]), "В копию поместились не все фото и сканы: Дом, Дача. Остальные — в папках «Фото» и «Остальное».", "неполная копия — где остальное")
check(AccountArchive.warning(objects: ["Дом"], files: 0, partial: ["Дача"])?.contains("Освободите место") == true, "и то и другое")

// MARK: Переводы

for language in ["en", "es", "zh-Hans"] {
    AppLanguage.code = language
    for home in FirstRun.Home.allCases { _ = home.title.tr; _ = home.note.tr }
    for way in FirstRun.Way.allCases { _ = way.title.tr; _ = way.note(pro).tr; _ = way.note(usual).tr; _ = way.button.tr }
    _ = FirstRun.movedHint.tr
    for step in AppTour.steps { _ = step.line }
    for kind in NotifyKind.allCases { _ = kind.title.tr; _ = kind.detail.tr }
    for folder in AccountArchive.Folder.allCases { _ = folder.rawValue.tr }
    for question in HelpContent.questions { _ = question.title.tr; _ = question.answer.tr; _ = question.button?.tr }
    _ = HelpContent.operatorHours.tr
    _ = AccountArchive.safe(""); _ = AccountArchive.warning(objects: ["X"], files: 1, partial: ["X"])
    let readme = AccountArchive.readme(app: "X", objects: 2)
    for folder in AccountArchive.Folder.allCases where folder != .acts { check(readme.contains(folder.rawValue.tr), "«Прочтите» называет папку «\(folder.rawValue)» её именем, \(language)") }
    let letter = ObjectCode.invitation(object: "X", code: "AB2CD34F", app: "Y", link: nil)
    _ = ObjectCode.invitation(object: "X", code: "AB2CD34F", app: "Y", link: photo)
    same(ObjectCode.find(in: letter), "AB2CD34F", "код из приглашения, \(language)")
}
for line in badStrings.sorted() { check(false, line) }

print(failures == 0 ? "first run tests OK" : "FAILED \(failures)"); exit(failures == 0 ? 0 : 1)

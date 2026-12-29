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
same(FirstRun.ways(.premises, phone: pro), FirstRun.ways(.apartment, phone: pro), "помещение — как квартира")
same(FirstRun.ways(.house, .going, phone: pro), [.scanRoom, .scanReceipt, .schedule, .planPhoto], "ремонт идёт — чеки и сроки рядом с комнатой")
same(FirstRun.ways(.apartment, .finishing, phone: bare), [.acceptance, .newRemark, .scanReceipt, .roomBySize], "почти готово — сначала приёмка")
for home in FirstRun.Home.allCases { for stage in FirstRun.Stage.allCases { for phone in [pro, usual, bare] {
    let ways = FirstRun.ways(home, stage, phone: phone)
    check(ways.count == 4 && Set(ways).count == 4 && ways.contains(FirstRun.advised(phone)), "четыре разных способа, среди них — снять комнату: \(home) \(stage) \(phone)")
    check(stage == .finishing || ways[0] == FirstRun.advised(phone), "до приёмки первым советуем комнату: \(home) \(stage)")
    check(phone.scans || !ways.contains(.houseOutside), "без датчика дом снаружи не снять")
    check(phone.tracks || !ways.contains(where: \.needsCamera), "камера пола не видит — съёмку не предлагаем")
    check(ways[0].work == nil, "советуем бесплатное")
} } }
check(FirstRun.Way.scanRoom.note(pro) != FirstRun.Way.scanRoom.note(usual), "на обычном iPhone скан — другая работа руками")
for home in FirstRun.Home.allCases { if let goal = home.goal { check(OnboardingGoal(rawValue: goal) != nil, "ответ «\(home)» читает распознавание типа объекта") } }
check(OnboardingGoal(rawValue: "contractor") != nil && OnboardingGoal(rawValue: "designer") != nil, "ответы прежних сборок читаются")
same(FirstRun.Home.allCases.map(\.kind), ["apartment", "house", "premises"], "тип первого объекта")
same(FirstRun.Home.allCases.map(\.goal), ["apartment", "house", nil], "цель — прежними словами")
same(FirstRun.Page.allCases.map(\.progress), [nil, nil, 0.25, 0.5, 0.75, 1], "линейка вверху: четыре вопроса")
check(FirstRun.stops.count == 7 && FirstRun.stops.map(\.id) == Array(0..<7), "семь остановок ремонта")
check(FirstRun.reveal(0, 1, 2) == 0 && FirstRun.reveal(3, 1, 2) == 1 && abs(FirstRun.reveal(1.5, 1, 2) - 0.5) < 1e-9 && FirstRun.reveal(1, 1, 1) == 1, "слой комнаты открывается плавно")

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

same(AppTour.steps.map(\.tab), [0, 5, 1, 3, nil], "вкладки слева направо, потом шар Ники")
check(Set(AppTour.steps.map(\.place)).count == AppTour.steps.count && AppTour.steps.allSatisfy { $0.text.count <= 120 }, "пять мест, коротко")
same(AppTour.steps[3].line, "Мастера — кто сегодня работает и что ждёт вас. График, приёмка, отчёты и договор — здесь же.", "строка памятки")

// MARK: Уведомления

let defaults = UserDefaults(suiteName: "first-run-tests")!
defaults.removePersistentDomain(forName: "first-run-tests")
defaults.set(false, forKey: "notify.payments"); defaults.set(false, forKey: "notify.crew"); defaults.set(true, forKey: "notify.photoOfDay")
check(!NotifyPrefs.isOn(.payments, defaults: defaults) && !NotifyPrefs.isOn(.crew, defaults: defaults) && NotifyPrefs.isOn(.photoOfDay, defaults: defaults), "прежние переключатели читаются")
same(NotifyKind.allCases.filter { ![.payments, .crew, .photoOfDay].contains($0) && !NotifyPrefs.isOn($0, defaults: defaults) }, [.nika, .morning], "остальное включено, советы и утро — только по желанию")
NotifyPrefs.set(.ready, false, defaults: defaults)
check(!NotifyPrefs.isOn(.ready, defaults: defaults), "выключили")
same(NotifyKind.allCases.map(\.title), ["Платежи", "Сроки задач", "Закупка", "Приёмка", "Фото дня", "Отчёт за день", "Сообщения мастеров", "Цены материалов", "Готово у ИИ", "Советы Ники", "Утро за 30 секунд"], "имена и порядок списка")
same(NotifyKind.allCases.filter(NotifyKind.shown.contains), NotifyKind.shown, "показываем в том же порядке")
let night = at("2026-12-22T23:30:00Z"), morning = at("2026-12-22T07:59:00Z"), day = at("2026-12-22T09:00:00Z")
for kind in NotifyKind.allCases where kind != .deliveries {
    check(!NotifyPrefs.sounds(kind, at: night, quiet: true, calendar: utc) && !NotifyPrefs.sounds(kind, at: morning, quiet: true, calendar: utc), "ночью без звука: \(kind)")
    let loud = ![.photoOfDay, .dayReport, .nika, .prices].contains(kind)
    check(NotifyPrefs.sounds(kind, at: day, quiet: true, calendar: utc) == loud && NotifyPrefs.sounds(kind, at: night, quiet: false, calendar: utc) == loud, "днём и без тихих часов звучит всё, кроме сведений: \(kind)")
}
check(NotifyPrefs.sounds(.deliveries, at: night, quiet: true, calendar: utc), "час закупки человек выбрал сам")

// MARK: Имя

same(UserName.shown(own: " Ирина ", signer: "Петров П."), "Ирина", "своё имя главнее реквизитов")
same(UserName.shown(own: "", signer: "Петров П."), "Петров П.", "имени нет — подписант")
check(UserName.shown(own: " ", signer: "") == nil && UserName.letter(own: "", signer: "") == nil, "имени не знаем")
same(UserName.letter(own: "«ирина»", signer: ""), "И", "буква на плитке")
same(UserName.clean("  Анна \n Мария "), "Анна Мария", "без лишних пробелов")

// MARK: Картинка профиля

check(ProfileFace(nil) == .ready("helmet") && ProfileFace("чужое") == .start, "ничего не выбрали — каска")
for face in [ProfileFace.letter, .photo] + ProfileFace.ready.map({ .ready($0) }) { check(ProfileFace(face.stored) == face && !face.title.isEmpty, "выбор переживает запуск: \(face.stored)") }
same(Set(ProfileFace.ready.map { ProfileFace.ready($0).title }).count, ProfileFace.ready.count, "у каждой картинки своё имя для VoiceOver")
do {
    let near = { (a: Double, b: Double) in abs(a - b) < 1e-6 }
    /// Круг накрыт целиком: пустого края нет.
    let covers = { (crop: FaceCrop) -> Bool in
        let box = crop.frame(100)
        return box.minX <= 1e-6 && box.minY <= 1e-6 && box.maxX >= 100 - 1e-6 && box.maxY >= 100 - 1e-6
    }
    var tall = FaceCrop(width: 3000, height: 4000)
    check(covers(tall) && near(tall.frame(100).width, 100) && tall.frame(100).minY > -100.0 / 6 - 1e-6, "портрет: видна верхняя часть, короткая сторона — ровно круг")
    tall.move(5, -9)
    check(covers(tall) && near(tall.frame(100).maxY, 100), "за край снимка не уходим")
    // Приближаем под пальцем: точка снимка остаётся на месте.
    var wide = FaceCrop(width: 4000, height: 3000)
    let before = wide.frame(1), at = (x: 0.2, y: -0.1)
    let spot = ((0.5 + at.x - before.minX) / before.width, (0.5 + at.y - before.minY) / before.height)
    wide.zoom(to: 2.5, atX: at.x, atY: at.y)
    let after = wide.frame(1)
    check(near((0.5 + at.x - after.minX) / after.width, spot.0) && near((0.5 + at.y - after.minY) / after.height, spot.1), "приближаем там, где пальцы")
    wide.zoom(to: 99); check(wide.zoom == FaceCrop.closest && covers(wide), "ближе предела — нет")
    wide.zoom(to: 0.1); check(wide.zoom == 1 && covers(wide), "дальше целого снимка — нет")
    // Лицо маленькое и сбоку: встаёт на середину и занимает полкруга.
    let found = FaceCrop(width: 3000, height: 4000, face: CGRect(x: 0.6, y: 0.2, width: 0.12, height: 0.12)), box = found.frame(1)
    check(covers(found) && near(box.minX + 0.66 * box.width, 0.5) && abs(box.minY + 0.26 * box.height - 0.5) < 0.06 && near(0.12 * box.height, 0.5), "круг сам встал по лицу")
    let huge = FaceCrop(width: 1000, height: 1000, face: CGRect(x: 0, y: 0, width: 1, height: 1))
    check(huge.zoom == 1 && covers(huge), "лицо во весь кадр — снимок целиком")
    check(covers(FaceCrop(width: 3000, height: 4000, face: CGRect(x: 0, y: 0, width: 0.1, height: 0.1))), "лицо в углу — края всё равно нет")
}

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

let archiveNote = AccountArchive.readme(app: "СтройПлан 3D", objects: 2, prices: true)
for fate in AccountArchive.Fate.allCases { check(archiveNote.contains(fate.title) && !fate.lines(prices: false).isEmpty, "«Прочтите» говорит: \(fate.title)") }
check(archiveNote.contains("«Прайс работ»: ваши цены таблицей") && !AccountArchive.readme(app: "X", objects: 2).contains("Прайс работ"), "о прайсе — только если он в архиве")

// MARK: Данные: сроки — как в коде сервера

func server(_ file: String, _ pattern: String) -> Double? {
    guard let text = try? String(contentsOfFile: "server/src/" + file, encoding: .utf8), let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { return nil }
    return Double(text[range])
}
let terms: [String: Double?] = [
    "object": server("object-sync.js", #"const KEEP_DAYS = (\d+);"#), "share": server("shares.js", #"const DAYS = (\d+);"#),
    "crew": server("crew.js", #"const IDLE_DAYS = (\d+);"#), "model": server("model-shares.js", #"const DAYS = (\d+);"#), "walk": server("walk-shares.js", #"const DAYS = (\d+);"#),
    "proposal": server("proposals.js", #"const DAYS = (\d+);"#),
    "estimate": server("smeta.js", #"\nconst KEEP_DAYS = (\d+);"#), "house": server("house-scans.js", #"'ready' && age > (\d+) \* DAY"#),
    "programs": server("cad.js", #"CAD_KEEP_DAYS \|\| (\d+)"#), "render": server("index.js", #"RENDER_CACHE_MS = (\d+) \* 3_600_000"#).map { $0 / 24 },
]
let dated = DataFacts.all.filter { $0.days != nil }
same(Set(dated.map(\.id)), Set(terms.keys), "у каждого срока есть проверка")
for fact in dated {
    same(fact.days, terms[fact.id] ?? nil, "срок на сервере: \(fact.title)")
    let shown = fact.days! < 1 ? fact.days! * 24 : fact.days!
    check(fact.id == "object" || ((fact.kept ?? "") + " " + fact.note).contains("\(Int(shown.rounded())) "), "срок написан словами: \(fact.title)")
}
let photoDays = server("crew.js", #"const PHOTO_DAYS = (\d+);"#).map { Int($0) } ?? 0
check(photoDays > 0 && DataFacts.all.first { $0.id == "crew" }?.note.contains("ещё \(photoDays) ") == true, "фото мастера на сервере — сколько сказано")
check(Set(DataFacts.all.map(\.id)).count == DataFacts.all.count && DataFacts.Home.allCases.allSatisfy { !DataFacts.facts($0).isEmpty }, "строки разные, обе части не пусты")
check(DataFacts.facts(.server).allSatisfy { $0.kept != nil } && DataFacts.facts(.phone).allSatisfy { $0.kept == nil && $0.seen == .me }, "о сервере — всегда срок, на iPhone — видит только хозяин")
same(DataFacts.all.first { $0.id == "share" }?.line, "30 дней · видит каждый, у кого есть ссылка", "строка о сроке")

// MARK: Разрешения: нет пояснения в настройках проекта — iOS закрывает приложение в момент запроса

let sources = ["Markaryan", "LiveActivity"].flatMap { root in
    (FileManager.default.enumerator(atPath: root)?.compactMap { $0 as? String } ?? []).filter { $0.hasSuffix(".swift") }.compactMap { try? String(contentsOfFile: root + "/" + $0, encoding: .utf8) }
}.joined(separator: "\n")
let calls = ["AVCaptureDevice.requestAccess": "NSCameraUsageDescription", "requestAccess(for: .audio": "NSMicrophoneUsageDescription", "requestRecordPermission": "NSMicrophoneUsageDescription",
             "SFSpeechRecognizer.requestAuthorization": "NSSpeechRecognitionUsageDescription", "requestWhenInUseAuthorization": "NSLocationWhenInUseUsageDescription",
             "requestAlwaysAuthorization": "NSLocationAlwaysAndWhenInUseUsageDescription", "for: .addOnly": "NSPhotoLibraryAddUsageDescription",
             "UIImageWriteToSavedPhotosAlbum": "NSPhotoLibraryAddUsageDescription", "UISaveVideoAtPathToSavedPhotosAlbum": "NSPhotoLibraryAddUsageDescription",
             "for: .readWrite": "NSPhotoLibraryUsageDescription", "PHPhotoLibrary.requestAuthorization {": "NSPhotoLibraryUsageDescription", "PHAsset.fetch": "NSPhotoLibraryUsageDescription",
             "CNContactStore(": "NSContactsUsageDescription", "EKEventStore(": "NSCalendarsFullAccessUsageDescription", "LAContext(": "NSFaceIDUsageDescription",
             "CMMotionActivityManager(": "NSMotionUsageDescription", "CMPedometer(": "NSMotionUsageDescription", "CMAltimeter(": "NSMotionUsageDescription",
             "CBCentralManager(": "NSBluetoothAlwaysUsageDescription", "NISession(": "NSNearbyInteractionUsageDescription", "NWBrowser(": "NSLocalNetworkUsageDescription",
             "ATTrackingManager.": "NSUserTrackingUsageDescription", "MPMediaLibrary.": "NSAppleMusicUsageDescription", "HKHealthStore(": "NSHealthShareUsageDescription"]
let needed = Set(calls.filter { call, _ in sources.withCString { strstr($0, call) != nil } }.values)
let project = (try? String(contentsOfFile: "Markaryan.xcodeproj/project.pbxproj", encoding: .utf8)) ?? ""
let prompts = ((try? Data(contentsOf: URL(fileURLWithPath: "Markaryan/InfoPlist.xcstrings"))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["strings"] as? [String: Any] ?? [:]
check(sources.count > 1_000_000 && needed.contains("NSCameraUsageDescription"), "исходники прочитаны")
for key in needed {
    // Debug и Release — у каждой свои настройки.
    check(project.components(separatedBy: "INFOPLIST_KEY_" + key + " = ").count >= 3, "в настройках проекта нет пояснения \(key)")
    let languages = (prompts[key] as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
    check(Set(languages.keys).isSuperset(of: ["ru", "en", "es", "zh-Hans"]), "пояснение \(key) — на всех языках")
}
same(Set(PhoneAccess.allCases.compactMap(\.usageKey)), needed, "«Разрешения» показывают всё, что просим, и ничего лишнего")

// MARK: Переводы

for language in ["en", "es", "zh-Hans"] {
    AppLanguage.code = language
    for home in FirstRun.Home.allCases { _ = home.title.tr; _ = home.note.tr }
    for stage in FirstRun.Stage.allCases { _ = stage.title.tr; _ = stage.note.tr }
    for stop in FirstRun.stops { _ = stop.mark.tr; _ = stop.title.tr; _ = stop.note.tr }
    for way in FirstRun.Way.allCases { _ = way.title.tr; _ = way.note(pro).tr; _ = way.note(usual).tr; _ = way.button.tr }
    for step in AppTour.steps { _ = step.line }
    for kind in NotifyKind.allCases { _ = kind.title.tr; _ = kind.detail.tr }
    for folder in AccountArchive.Folder.allCases { _ = folder.rawValue.tr }
    for question in HelpContent.questions { _ = question.title.tr; _ = question.answer.tr; _ = question.button?.tr }
    _ = HelpContent.operatorHours.tr
    _ = AccountArchive.safe(""); _ = AccountArchive.warning(objects: ["X"], files: 1, partial: ["X"])
    for home in DataFacts.Home.allCases { _ = home.title.tr }
    for fact in DataFacts.all { _ = fact.title.tr; _ = fact.note.tr; _ = fact.line }
    for access in PhoneAccess.allCases { _ = access.title.tr; _ = access.note.tr }
    for line in PhoneAccess.never { _ = line.tr }
    let readme = AccountArchive.readme(app: "X", objects: 2, prices: true)
    for fate in AccountArchive.Fate.allCases { check(readme.contains(fate.title.tr), "«Прочтите» — три списка, \(language)") }
    for folder in AccountArchive.Folder.allCases { check(readme.contains(folder.rawValue.tr), "«Прочтите» называет папку «\(folder.rawValue)» её именем, \(language)") }
    let letter = ObjectCode.invitation(object: "X", code: "AB2CD34F", app: "Y", link: nil)
    _ = ObjectCode.invitation(object: "X", code: "AB2CD34F", app: "Y", link: photo)
    same(ObjectCode.find(in: letter), "AB2CD34F", "код из приглашения, \(language)")
}
same("Весь ремонт в вашем телефоне".held, "Весь ремонт в\u{00A0}вашем телефоне", "предлог не висит")
same("Камера снимает комнату, план готов за 2 минуты".held, "Камера снимает комнату, план готов за\u{00A0}2\u{00A0}минуты", "число с единицей")
same("Три дела на первый вечер, всего минут пять".held, "Три дела на\u{00A0}первый вечер, всего минут\u{00A0}пять", "последнее короткое слово не одно")
same("Комната — план и 3D".held, "Комната\u{00A0}— план и\u{00A0}3D", "тире не начинает строку")
same("Готово".held, "Готово", "одно слово")
same("До ближайшей границы 8,6 м — можно".held, "До\u{00A0}ближайшей границы 8,6\u{00A0}м\u{00A0}—\u{00A0}можно", "дробь держится с единицей")
for line in badStrings.sorted() { check(false, line) }

print(failures == 0 ? "first run tests OK" : "FAILED \(failures)"); exit(failures == 0 ? 0 : 1)

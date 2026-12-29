import Foundation

// Ссылки smetapro://… (Siri, виджеты, «Команды») и ответы Siri про траты и бюджет. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func link(_ s: String) -> DeepLink? { URL(string: s).flatMap(DeepLink.init(url:)) }
let nb = "\u{00A0}"

// 1. Разбор ссылок.
check(link("smetapro://voice") == .voice, "voice")
check(link("SMETAPRO://Voice") == .voice, "регистр")
check(link("smetapro:voice") == .voice, "без //")
check(link("smetapro:///voice") == .voice, "команда в пути")
check(link("smetapro://assistant") == .voice, "assistant")
check(link("smetapro://scan") == .scan(.room), "scan по умолчанию — комната")
check(link("smetapro://scan/house") == .scan(.house), "scan/house")
check(link("smetapro://scan?kind=ar") == .scan(.ar), "scan?kind=ar")
check(link("smetapro://scan/rocket") == nil, "неизвестный скан")
check(link("smetapro://estimate") == .estimate, "estimate")
check(link("smetapro://demo") == .demo, "demo")
check(link("smetapro://shopping") == .shopping, "shopping")
check(link("smetapro://home") == .home, "home")
check(link("smetapro://design") == .design, "design")
let id = UUID()
check(link("smetapro://project?id=\(id.uuidString)") == .project(id), "project?id")
check(link("smetapro://project/\(id.uuidString)") == .project(id), "project/id")
check(link("smetapro://project?id=broken") == .project(nil), "битый id → вкладка")
check(link("smetapro://project") == .project(nil), "project без id")
check(link("smetapro://spending?id=\(id.uuidString)") == .spending(id) && link("smetapro://spending") == .spending(nil), "бюджет на экране блокировки → «На что ушло»")
check(DeepLink.spending(id).url.absoluteString == "smetapro://spending?id=\(id.uuidString)" && DeepLink.spending(nil).name == "spending", "spending: ссылка и имя")
check(link("smetapro://feature/docs") == .feature("docs"), "feature")
check(link("smetapro://feature?id=photoRoom") == .feature("photoRoom"), "feature?id")
check(link("smetapro://feature/../../etc") == nil || link("smetapro://feature/../../etc") == .feature(".."), "feature: путь не уходит")
check(link("smetapro://feature/a%20b") == nil, "feature с пробелом")
check(link("smetapro://process/smeta") == nil, "process — не наше")
check(link("smetapro://result/estimate?id=7") == .result(ResultAddress(.estimate, id: "7")), "result — готовый результат")
check(link("smetapro://result/hologram?id=7") == nil && link("smetapro://result") == nil, "result: незнакомое место")
check(link("https://voice") == nil, "чужая схема")
check(link("smetapro://") == nil, "пусто")
check(link("smetapro://rocket") == nil, "неизвестная команда")
check(DeepLink.isFeatureID("docs") && !DeepLink.isFeatureID("") && !DeepLink.isFeatureID(String(repeating: "a", count: 41)), "isFeatureID")
check(!DeepLink.isFeatureID("плитка"), "isFeatureID: только латиница")

// 2. Каноническая ссылка разбирается обратно.
let all: [DeepLink] = [.voice, .scan(.room), .scan(.house), .scan(.ar), .estimate, .demo, .project(nil), .project(id), .spending(nil), .spending(id), .shopping,
                       .feature("purchase"), .home, .design, .result(ResultAddress(.payment, id: id.uuidString, object: id))]
for l in all { check(DeepLink(url: l.url) == l, "туда-обратно \(l.url.absoluteString)") }
check(DeepLink.voice.url.absoluteString == "smetapro://voice", "url voice")
check(DeepLink.scan(.house).url.absoluteString == "smetapro://scan/house", "url scan/house")
check(DeepLink.scan(.house).name == "scan_house" && DeepLink.feature("docs").name == "feature_docs", "name")

// 3. Суммы «как говорят».
check(SiriMoney.spoken(12_500) == "12\(nb)500", "12 500: \(SiriMoney.spoken(12_500))")
check(SiriMoney.spoken(12_500, symbol: "₽") == "12\(nb)500 ₽", "с символом")
check(SiriMoney.spoken(812_400) == "812 тыс.", "812 тыс.")
check(SiriMoney.spoken(1_212_500) == "1,2 млн", "1,2 млн: \(SiriMoney.spoken(1_212_500))")
check(SiriMoney.spoken(2_000_000) == "2 млн", "2 млн")
check(SiriMoney.spoken(999_700) == "1 млн", "999 700 → 1 млн")
check(SiriMoney.spoken(1_500_000_000) == "1,5 млрд", "млрд")
check(SiriMoney.spoken(1_200_000, language: .en) == "1.2 million", "en")
check(SiriMoney.spoken(1_000_000, language: .es) == "1 millón", "es единственное")
check(SiriMoney.spoken(2_500_000, language: .es) == "2,5 millones", "es")
check(SiriMoney.spoken(12_500, language: .es) == "12.500", "es тысячи")
check(SiriMoney.spoken(1_200_000, language: .zh) == "120万", "zh: \(SiriMoney.spoken(1_200_000, language: .zh))")
check(SiriMoney.spoken(12_500, language: .zh) == "1.25万", "zh мало")
check(SiriMoney.spoken(-150_000, symbol: "₽") == "−150 тыс. ₽", "минус")
check(SiriMoney.spoken(.nan) == "0" && SiriMoney.spoken(.infinity) == "0", "не число")
check(SiriLanguage(code: "zh-Hans") == .zh && SiriLanguage(code: "es-MX") == .es && SiriLanguage(code: "de") == .en
      && SiriLanguage(code: "ru_RU") == .ru, "язык")

// 4. Бюджет.
var b = SiriBudget(project: "Дача", spent: 1_212_500, planned: 1_850_000, limit: 2_000_000, lines: [
    .init(title: "Отделка", planned: 600_000, actual: 655_000),
    .init(title: "Кровля", planned: 420_000, actual: 310_000),
    .init(title: "Фундамент", planned: 380_000, actual: 247_500),
    .init(title: "Инженерия", planned: 450_000, actual: 0)
])
check(b.cap == 2_000_000 && b.capIsLimit, "свой бюджет важнее сметы")
check(b.remaining == 787_500 && !b.isOver, "остаток")
check(b.overspent.map(\.title) == ["Отделка"], "перерасход по статье")
check(b.top.map(\.title) == ["Отделка", "Кровля", "Фундамент"], "топ трат")
check(abs(b.share - 0.60625) < 1e-9, "доля")
var noLimit = b; noLimit.limit = 0
check(noLimit.cap == 1_850_000 && !noLimit.capIsLimit, "без бюджета — смета")
check(SiriBudget.Line(title: "x", planned: 100, actual: 105).isOver == false, "5 % — не перерасход")

// 5. Фразы Siri.
let e = SiriExpense(amount: 12_500, item: "плитка", article: "Отделка")
check(SiriReply.expenseSaved(e, budget: b) == "Записала 12\(nb)500 ₽ — плитка, статья «Отделка». Потрачено 1,2 млн из 2 млн ₽.",
      "трата: \(SiriReply.expenseSaved(e, budget: b))")
let same = SiriExpense(amount: 12_500, item: "отделка", article: "Отделка")
check(SiriReply.expenseSaved(same, budget: b) == "Записала 12\(nb)500 ₽ — отделка. Потрачено 1,2 млн из 2 млн ₽.", "трата = статья")
let bare = SiriExpense(amount: 5000, item: "", article: "Кровля")
check(SiriReply.expenseSaved(bare, budget: b).hasPrefix("Записала 5\(nb)000 ₽ в статью «Кровля»."), "трата без «на что»")
check(SiriReply.status(b) == "«Дача»: потрачено 1,2 млн из 2 млн ₽. Осталось 788 тыс. ₽. Больше плана: Отделка.",
      "статус: \(SiriReply.status(b))")
var over = b; over.spent = 2_150_000
check(SiriReply.status(over).contains("Перерасход 150 тыс. ₽."), "статус: перерасход")
check(SiriReply.totals(over).hasSuffix("Перерасход 150 тыс. ₽."), "итог: перерасход")
var empty = SiriBudget(project: "Квартира", spent: 0, planned: 0, limit: 0)
check(SiriReply.status(empty) == "«Квартира»: трат и бюджета пока нет.", "пусто")
empty.limit = 900_000
check(SiriReply.status(empty) == "«Квартира»: трат пока нет, бюджет — 900 тыс. ₽.", "только бюджет")
empty.limit = 0; empty.spent = 40_000
check(SiriReply.status(empty) == "«Квартира»: потрачено 40\(nb)000 ₽. Бюджет не указан.", "без бюджета")
check(SiriReply.totals(empty) == "Потрачено 40\(nb)000 ₽.", "итог без бюджета")
check(SiriReply.taskAdded(title: "Купить клей", project: "Дача", open: 5, due: "12 декабря")
      == "Добавила задачу «Купить клей» в «Дача». Срок — 12 декабря. Открытых задач: 5.", "задача")
check(SiriReply.taskAdded(title: "А", project: "Б", open: 1) == "Добавила задачу «А» в «Б».", "одна задача")
// Перевод шаблона подставляется.
let en = SiriReply.status(b, language: .en, symbol: "₽", tr: { $0 == "«%@»: потрачено %@ из %@." ? "%1$@: spent %2$@ of %3$@." : $0 })
check(en.hasPrefix("Дача: spent 1.2 million of 2 million ₽."), "перевод: \(en)")

// 6. fill: безопасная подстановка.
check(SiriReply.fill("%@ и %@", ["a"]) == "a и ", "не хватает аргументов")
check(SiriReply.fill("%2$@ %1$@", ["a", "b"]) == "b a", "по номеру")
check(SiriReply.fill("100%% %d %", []) == "100% %d %", "проценты")

// 7. Слова из речи.
check(SiriText.matches("Дача", query: "на даче"), "на даче → Дача")
check(SiriText.matches("Квартира на Ленина", query: "в квартире"), "в квартире")
check(!SiriText.matches("Дача", query: "офис"), "не совпало")
check(!SiriText.matches("Дача", query: "в"), "короткое слово")
check(SiriText.same("Плитка", "плитка") && SiriText.same("Ёлка", "елка") && !SiriText.same("", ""), "same")
check(SiriText.lowerFirst("Плитка") == "плитка" && SiriText.lowerFirst("ГКЛ") == "ГКЛ" && SiriText.lowerFirst(" iPhone ") == "iPhone", "lowerFirst")
check(SiriText.upperFirst("купить клей") == "Купить клей" && SiriText.upperFirst("") == "", "upperFirst")

// В какой объект писать из Siri: ясно — без вопроса, в архив — никогда.
let flat = SiriTarget.Choice(id: UUID(), name: "Квартира"), dacha = SiriTarget.Choice(id: UUID(), name: "Дача"), old = SiriTarget.Choice(id: UUID(), name: "Старая", archived: true)
check(SiriTarget.pick(nil, open: dacha.id, from: [flat, dacha, old]) == .object(dacha.id), "открытый объект — без вопроса")
check(SiriTarget.pick(flat.id, open: dacha.id, from: [flat, dacha]) == .object(flat.id), "названный важнее открытого")
check(SiriTarget.pick(old.id, open: dacha.id, from: [flat, dacha, old]) == .archived("Старая"), "названный — в архиве: говорим, а не пишем туда")
check(SiriTarget.pick(nil, open: nil, from: [flat, old]) == .object(flat.id), "живой один — он, архив не в счёт")
check(SiriTarget.pick(nil, open: nil, from: [flat, dacha]) == .ask, "живых два — спросить")
check(SiriTarget.pick(nil, open: nil, from: [old]) == .loose && SiriTarget.pick(nil, open: nil, from: []) == .loose, "живых нет — без объекта")
check(SiriTarget.pick(UUID(), open: dacha.id, from: [flat, dacha]) == .object(dacha.id), "объект из старой команды удалён — открытый")

// «Гуляем вместе»: номер — ровно как в ссылке, чужое не открывается.
check(DeepLink(url: URL(string: "smetapro://together/Ab3_-xYz0129")!) == .together("Ab3_-xYz0129"), "совместная прогулка")
check(DeepLink(url: DeepLink.together("Ab3_-xYz0129").url) == .together("Ab3_-xYz0129"), "туда и обратно")
check(DeepLink(url: URL(string: "smetapro://together/short")!) == nil && DeepLink(url: URL(string: "smetapro://together")!) == nil, "без номера — нет")

print("DeepLinks: \(passed) checks passed")

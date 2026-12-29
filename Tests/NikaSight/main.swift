import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("ОШИБКА: " + what) } }
typealias Sight = NikaSight

let table = (1...600).map { "Позиция \($0)\tм²\t\($0)" }.joined(separator: "\n")
let file = Sight.Item(name: "Смета.xlsx", isPhoto: false, note: "таблица Excel, строк 600", text: table)
let photo = Sight.Item(name: "Фото 1", isPhoto: true, text: "KNAUF Ротбанд")
let task = Sight.Task(title: "Смета по документам", price: "12 кредитов", wish: "только материалы", blocked: nil)

let all = Sight.report(items: [file, photo], task: task, screen: ["По документам", "Добавить ещё"])
check(all.count <= Sight.limit, "предел: \(all.count)")
check(all.hasPrefix("Функция на экране: «Смета по документам», ещё не запущена. Цена: 12 кредитов. Задание: «только материалы»."), "функция первой")
check(all.contains("1) Файл «Смета.xlsx», таблица Excel, строк 600. Начало содержимого:\nПозиция 1\tм²\t1"), "содержимое файла")
check(all.contains("2) Фото «Фото 1». Надписи на фото:\nKNAUF Ротбанд"), "второе загруженное не потерялось")
check(all.contains("На экране написано: По документам · Добавить ещё"), "надписи")
check(all.count > 6_000, "места хватает файлу: \(all.count)")
check(Sight.report(items: [], task: nil, screen: []).isEmpty, "нечего показать — пусто")
check(Sight.report(items: [], task: Sight.Task(title: "А", price: nil, blocked: "Выберите город"), screen: []) == "Функция на экране: «А», ещё не запущена. Задания пока нет. Начать пока нельзя: Выберите город.", "почему нельзя начать")
check(Sight.report(items: [Sight.Item(name: "а.txt", isPhoto: false, text: "Кухня 12 м²")], task: nil, screen: []).contains("Содержимое:\nКухня 12 м²"), "короткий файл целиком")
let many = (1...30).map { Sight.Item(name: "Файл \($0)", isPhoto: false, text: table) }
let crowd = Sight.report(items: many, task: task, screen: (1...400).map { "строка \($0)" })
check(crowd.count <= Sight.limit && crowd.contains("И ещё: ") && crowd.contains("На экране написано"), "много файлов: \(crowd.count)")

check(Sight.tidy(["9:41", "По документам", "по документам", "  Добавить   файлы ", "x", "5", "12:30"]) == ["По документам", "Добавить файлы", "5", "12:30"], "надписи: \(Sight.tidy(["9:41", "По документам", "по документам", "  Добавить   файлы ", "x", "5", "12:30"]))")

let people = [Sight.Person(name: "Артём Петров", role: "плиточник"), Sight.Person(name: "Ли", role: "мастер")]
check(Sight.covered(["Артём Петров, 20 000 ₽", "Позвонить: Артем", "Петров", "Аванс 40 000 ₽"], people: people) == ["плиточник 20 000 ₽", "Позвонить: плиточник", "Петров", "Аванс 40 000 ₽"], "вместо имени — роль: \(Sight.covered(["Артём Петров, 20 000 ₽", "Позвонить: Артем"], people: people))")
check(Sight.covered(["+7 900 123‑45‑67", "8 (900) 123-45-67", "anna@mail.ru", "Плитка 1 200 000 ₽", "29.12.2026 – 15.01.2027"], people: []) == ["Плитка 1 200 000 ₽", "29.12.2026 – 15.01.2027"], "телефон и почта не уходят")
check(Sight.covered(["Москва, ул. Ленина,", "д. 5, кв. 12", "Кухня 12 м²", "кв. 12"], people: [], address: "Москва, ул. Ленина, д. 5, кв. 12") == ["Кухня 12 м²"], "адрес не уходит и по частям")
check(Sight.covered(["Кухня"], people: [], address: "") == ["Кухня"], "адреса нет — строки целы")

for phrase in ["Ты видишь файл?", "посмотри, что тут", "Глянь смету", "что это за плитка — что это", "Do you see the photo?", "¿Ves la foto?", "看一下"] { check(Sight.asksToLook(phrase), "посмотреть: \(phrase)") }
for phrase in ["посчитай только материалы", "запиши трату две тысячи", "open the budget"] { check(!Sight.asksToLook(phrase), "не просят посмотреть: \(phrase)") }

check(Sight.adding("кухню не трогай", to: "Посчитай материалы") == "Посчитай материалы. Кухню не трогай", "дописать")
check(Sight.adding("Кухню не трогай", to: "Посчитай. Кухню не трогай.") == "Посчитай. Кухню не трогай.", "без повтора")
check(Sight.adding(" всё ", to: "") == "всё", "первое")
check(Sight.instruction("  ").isEmpty && Sight.instruction("дешевле").contains("«дешевле»"), "в просьбе к ИИ")

print(failed == 0 ? "NikaSight: всё сошлось" : "NikaSight: ошибок \(failed)")
exit(failed == 0 ? 0 : 1)

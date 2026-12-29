import Foundation

// Комплект объекта и ссылка: подрядчику — без бюджета, смет и итогов; исполнителю — только его задачи.
// Запуск: sh Tests/run.sh. Данные вымышленные.
var passed = 0
/// Перевод: в тесте слова по‑русски, а для проверки перевода — «[слово]».
var foreign = false
extension String { var tr: String { foreign ? "[" + self + "]" : self } }
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

var input = ContractorKit.Input(name: "Квартира на Лесной", address: "ул. Лесная, 1")
input.rooms = ["Кухня: пол 12 м², периметр 14 м, потолок 2,7 м"]
input.materials = ["Плитка: 14 м²"]
input.links = [ContractorKit.LinkGroup(title: "Сканы дома", lines: ["Скан 1"], ownerOnly: false),
               ContractorKit.LinkGroup(title: "Сметы по документам", lines: ["Смета кухни — 987 654 ₽"], ownerOnly: true)]
input.stages = [(title: "Демонтаж", done: true), (title: "Отделка", done: false)]
input.tasks = [ContractorKit.Job(title: "Положить плитку", assignee: "Иван", due: "20 дек.", status: "В работе"),
               ContractorKit.Job(title: "Развести электрику", assignee: "Пётр", due: nil, status: "К выполнению")]
input.works = [ContractorKit.Assigned(text: "Плитка — санузел, 17–20 дек.", assignee: "Иван"), ContractorKit.Assigned(text: "Электрика, 10–14 дек.", assignee: "Пётр"),
               ContractorKit.Assigned(text: "Покраска, 22–24 дек.", assignee: "")]
input.remarks = [ContractorKit.Assigned(text: "Замечание 1 · Санузел · нет затирки", assignee: "иван"), ContractorKit.Assigned(text: "Замечание 2 · Кухня · не горит лампа", assignee: "Пётр")]
input.payments = [ContractorKit.Payment(title: "Аванс", condition: "при подписании", amount: 30_000, paid: 30_000),
                  ContractorKit.Payment(title: "Финал", condition: "", amount: 70_000, paid: 0)]
input.budget = [ContractorKit.BudgetLine(title: "Отделка", planned: 1_234_567, actual: 456_789),
                ContractorKit.BudgetLine(title: "Инженерия", planned: 222_333, actual: 0)]
input.budgetTotal = 1_456_900
input.preparedBy = "Студия Пример"
let money = { (v: Double) in "\(Int(v.rounded())) ₽" }

// Владелец — как раньше: бюджет с планом, фактом и итогом.
let owner = ContractorKit.text(input, audience: .owner, money: money)
check(owner.contains("БЮДЖЕТ") && owner.contains("Отделка: план 1234567 ₽, факт 456789 ₽") && owner.contains("Итого план: 1456900 ₽"), "владельцу — бюджет")
check(owner.contains("Смета кухни — 987 654 ₽"), "владельцу — сметы")
check(!owner.contains("ПЛАТЕЖИ") && !owner.contains("ЗАДАЧИ") && !owner.contains("ГРАФИК") && !owner.contains("ЗАМЕЧАНИЯ"), "текст владельца не изменился")

// Подрядчик по договору: ни одной суммы бюджета, смет и итогов.
let contractor = ContractorKit.text(input, audience: .contractor, money: money)
for secret in ["БЮДЖЕТ", "Итого", "план", "факт", "1234567", "456789", "222333", "1456900", "987 654", "Сметы по документам"] {
    check(!contractor.contains(secret), "подрядчику без «\(secret)»")
}
check(contractor.contains("КОМНАТЫ") && contractor.contains("МАТЕРИАЛЫ") && contractor.contains("Скан 1"), "размеры, материалы, сканы — есть")
check(contractor.contains("✓ Демонтаж") && contractor.contains("• Отделка"), "этапы")
check(contractor.contains("Положить плитку — В работе, Иван, срок 20 дек.") && contractor.contains("Развести электрику"), "все задачи")
check(contractor.contains("• Аванс: 30000 ₽ — при подписании (оплачено)") && contractor.contains("• Финал: 70000 ₽"), "платежи по договору")

// Исполнитель: только свои задачи, без платежей по договору и бюджета.
let ivan = ContractorKit.text(input, audience: .assignee(" иван "), money: money)
check(ivan.contains("Положить плитку") && !ivan.contains("Развести электрику"), "только свои задачи")
check(contractor.contains("• Плитка — санузел, 17–20 дек., Иван") && contractor.contains("• Покраска, 22–24 дек.\n") && contractor.contains("Замечание 2"), "подрядчику — весь график и все замечания")
check(ivan.contains("• Плитка — санузел, 17–20 дек.") && !ivan.contains("Электрика") && !ivan.contains("Покраска"), "мастеру — его работы графика")
check(ivan.contains("ЗАМЕЧАНИЯ\n• Замечание 1") && !ivan.contains("Замечание 2"), "и только его замечания")
check(!ivan.contains("ПЛАТЕЖИ") && !ivan.contains("30000") && !ivan.contains("1234567") && !ivan.contains("БЮДЖЕТ"), "исполнителю без денег")

// Мастер из «Отправить»: всё для работы и ни одной суммы — ни бюджета, ни смет, ни платежей по договору.
let master = ContractorKit.text(input, audience: .master, money: money)
for secret in ["БЮДЖЕТ", "ПЛАТЕЖИ", "Итого", "план", "факт", "₽", "30000", "70000", "1234567", "987 654"] {
    check(!master.contains(secret), "мастеру без «\(secret)»")
}
check(master.contains("КОМНАТЫ") && master.contains("МАТЕРИАЛЫ") && master.contains("✓ Демонтаж") && master.contains("Развести электрику — К выполнению, Пётр"),
      "мастеру — размеры, материалы, этапы и задачи")

check(master.contains("ГРАФИК") && master.contains("• Плитка — санузел, 17–20 дек., Иван") && master.contains("Замечание 2"), "…и весь график с замечаниями")

// Дизайнер: комнаты, материалы, этапы и график; кто из мастеров что делает и что исправляет — не ему.
let designer = ContractorKit.text(input, audience: .designer, money: money)
for secret in ["Иван", "Пётр", "ЗАДАЧИ", "ЗАМЕЧАНИЯ", "затирки", "ПЛАТЕЖИ", "БЮДЖЕТ", "₽", "987 654"] {
    check(!designer.contains(secret), "дизайнеру без «\(secret)»")
}
check(designer.contains("Кухня: пол") && designer.contains("Плитка: 14 м²") && designer.contains("✓ Демонтаж") && designer.contains("• Плитка — санузел, 17–20 дек.\n"),
      "дизайнеру — комнаты, материалы, этапы и график")

// Заказчик: его платежи и ход работ; бюджета мастера, смет, задач, графика и замечаний с именами мастеров нет.
let client = ContractorKit.text(input, audience: .client, money: money)
for secret in ["БЮДЖЕТ", "Итого план", "факт", "1234567", "456789", "987 654", "ЗАДАЧИ", "ГРАФИК", "ЗАМЕЧАНИЯ", "затирки", "Иван", "Пётр"] {
    check(!client.contains(secret), "заказчику без «\(secret)»")
}
check(client.contains("КОМНАТЫ") && client.contains("✓ Демонтаж") && client.contains("• Финал: 70000 ₽"), "заказчику — размеры, этапы и его платежи")
check(KitAudience.client.cover == "КОМПЛЕКТ ОБЪЕКТА" && KitAudience.contractor.cover == "КОМПЛЕКТ ДЛЯ ПОДРЯДЧИКА", "обложка")
check(KitAudience.owner.filePrefix == "Объект" && KitAudience.master.filePrefix == "Объект без цен" && KitAudience.assignee("Иван").filePrefix == "Объект без цен" && KitAudience.contractor.filePrefix == "Подрядчику",
      "файл без цен не спутать со своим")

check(ContractorKit.recipients(["Иван", " иван", "", "Анна", "Пётр "]) == ["Анна", "Иван", "Пётр"], "исполнители без повторов")

// Обещание до создания кода или ссылки сходится с тем, что уходит.
check(ObjectAccess.allCases.filter(\.seesMoney) == [.family], "весь бюджет — только по коду объекта")
check(ObjectAccess.master.line.contains("Денег там нет") && ObjectAccess.family.line.contains("бюджет и траты"), "сказано до создания")
check([contractor, ivan].allSatisfy { $0.contains("ул. Лесная, 1") && $0.contains("ЭТАПЫ") } && [ObjectAccess.contractor, .master].allSatisfy { $0.sees[0].hasPrefix("Адрес") }, "адрес уходит — и это написано")
check(ObjectAccess.designer.hides.contains("Задачи и замечания") && !ObjectAccess.designer.sees.joined().contains("задачи"), "чего нет у дизайнера — тоже написано")
check(!ivan.contains("₽") && ObjectAccess.master.hides.contains { $0.contains("платежи") }, "мастеру — ни одной суммы")
check(contractor.contains("ПЛАТЕЖИ ПО ДОГОВОРУ") && ObjectAccess.contractor.sees.contains("Платежи по договору"), "подрядчик видит свои платежи — и это написано")
check(ObjectAccess.allCases.allSatisfy { !$0.title.isEmpty && $0.sees.count >= 3 && !$0.hides.isEmpty }, "у каждого способа — что увидит и чего нет")
// На другом языке слова переводятся, а разделы остаются ключами: страница по ссылке переведёт их сама, бумага — при рисовании.
foreign = true
let abroad = ContractorKit.text(input, audience: .owner, money: money) + "\n" + ContractorKit.text(input, audience: .contractor, money: money)
check(abroad.contains("[план 1234567 ₽]") && abroad.contains("[факт 456789 ₽]") && abroad.contains("[Итого план: 1456900 ₽]") && abroad.contains("[срок 20 дек.]"), "слова — на языке приложения")
check(abroad.contains("([оплачено])") && abroad.contains("[Подготовил: Студия Пример]"), "и оплата, и подпись")
check(abroad.contains("\nКОМНАТЫ\n") && abroad.contains("\nПЛАТЕЖИ ПО ДОГОВОРУ\n"), "разделы — ключи для страницы по ссылке")
check(ContractorKit.heading("ПЛАТЕЖИ ПО ДОГОВОРУ") == "[ПЛАТЕЖИ ПО ДОГОВОРУ]" && ContractorKit.heading("• Финал") == nil, "на бумаге раздел переведён")
foreign = false
print("ContractorKit tests passed: \(passed)")

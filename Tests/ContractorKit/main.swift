import Foundation

// Комплект объекта и ссылка: подрядчику — без бюджета, смет и итогов; исполнителю — только его задачи.
// Запуск: sh Tests/run.sh. Данные вымышленные.
var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

var input = ContractorKit.Input(name: "Квартира на Лесной", address: "ул. Лесная, 1")
input.rooms = ["Кухня: пол 12 м², периметр 14 м, потолок 2,7 м"]
input.materials = ["Плитка: 14 м²"]
input.links = [ContractorKit.LinkGroup(title: "Сканы дома", lines: ["Скан 1"], ownerOnly: false),
               ContractorKit.LinkGroup(title: "Сметы по документам", lines: ["Смета кухни — 987 654 ₽"], ownerOnly: true)]
input.stages = [(title: "Демонтаж", done: true), (title: "Отделка", done: false)]
input.tasks = [ContractorKit.Job(title: "Положить плитку", assignee: "Иван", due: "20 дек.", status: "В работе"),
               ContractorKit.Job(title: "Развести электрику", assignee: "Пётр", due: nil, status: "К выполнению")]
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
check(!owner.contains("ПЛАТЕЖИ") && !owner.contains("ЗАДАЧИ"), "текст владельца не изменился")

// Подрядчик по договору: ни одной суммы бюджета, смет и итогов.
let contractor = ContractorKit.text(input, audience: .contractor, money: money)
for secret in ["БЮДЖЕТ", "Итого", "план", "факт", "1234567", "456789", "222333", "1456900", "987 654", "Сметы по документам"] {
    check(!contractor.contains(secret), "подрядчику без «\(secret)»")
}
check(contractor.contains("КОМНАТЫ") && contractor.contains("МАТЕРИАЛЫ") && contractor.contains("Скан 1"), "размеры, материалы, сканы — есть")
check(contractor.contains("✓ Демонтаж") && contractor.contains("• Отделка"), "этапы")
check(contractor.contains("Положить плитку — В работе, Иван, до 20 дек.") && contractor.contains("Развести электрику"), "все задачи")
check(contractor.contains("• Аванс: 30000 ₽ — при подписании (оплачено)") && contractor.contains("• Финал: 70000 ₽"), "платежи по договору")

// Исполнитель: только свои задачи, без платежей по договору и бюджета.
let ivan = ContractorKit.text(input, audience: .assignee(" иван "), money: money)
check(ivan.contains("Положить плитку") && !ivan.contains("Развести электрику"), "только свои задачи")
check(!ivan.contains("ПЛАТЕЖИ") && !ivan.contains("30000") && !ivan.contains("1234567") && !ivan.contains("БЮДЖЕТ"), "исполнителю без денег")

// Мастер из «Отправить»: всё для работы и ни одной суммы — ни бюджета, ни смет, ни платежей по договору.
let master = ContractorKit.text(input, audience: .master, money: money)
for secret in ["БЮДЖЕТ", "ПЛАТЕЖИ", "Итого", "план", "факт", "₽", "30000", "70000", "1234567", "987 654"] {
    check(!master.contains(secret), "мастеру без «\(secret)»")
}
check(master.contains("КОМНАТЫ") && master.contains("МАТЕРИАЛЫ") && master.contains("✓ Демонтаж") && master.contains("Развести электрику — К выполнению, Пётр"),
      "мастеру — размеры, материалы, этапы и задачи")

// Заказчик: его платежи и ход работ; бюджета мастера, смет и внутренних задач нет.
let client = ContractorKit.text(input, audience: .client, money: money)
for secret in ["БЮДЖЕТ", "Итого план", "факт", "1234567", "456789", "987 654", "ЗАДАЧИ", "Пётр"] {
    check(!client.contains(secret), "заказчику без «\(secret)»")
}
check(client.contains("КОМНАТЫ") && client.contains("✓ Демонтаж") && client.contains("• Финал: 70000 ₽"), "заказчику — размеры, этапы и его платежи")
check(KitAudience.client.cover == "КОМПЛЕКТ ОБЪЕКТА" && KitAudience.contractor.cover == "КОМПЛЕКТ ДЛЯ ПОДРЯДЧИКА", "обложка")
check(KitAudience.owner.filePrefix == "Объект" && KitAudience.master.filePrefix == "Объект без цен" && KitAudience.assignee("Иван").filePrefix == "Объект без цен" && KitAudience.contractor.filePrefix == "Подрядчику",
      "файл без цен не спутать со своим")

check(ContractorKit.recipients(["Иван", " иван", "", "Анна", "Пётр "]) == ["Анна", "Иван", "Пётр"], "исполнители без повторов")
print("ContractorKit tests passed: \(passed)")

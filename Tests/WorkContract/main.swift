import Foundation

// «Договор с мастером»: старые и испорченные записи, заполнение из данных объекта, платежи, проверки, состояния, слияние
// двух телефонов, личное только на iPhone, текст документа на четырёх языках. Данные вымышленные. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
utc.locale = Locale(identifier: "ru_RU")
/// 22 декабря 2026 года, вторник, 12:00.
let now = Date(timeIntervalSince1970: 1_797_940_800)
let day: TimeInterval = 86_400
func on(_ year: Int, _ month: Int, _ d: Int) -> Date { utc.date(from: DateComponents(year: year, month: month, day: d))! }
func dm(_ date: Date?) -> String {
    guard let date else { return "—" }
    let c = utc.dateComponents([.day, .month], from: date)
    return "\(c.day!).\(c.month!)"
}
func weekend(_ date: Date) -> Bool { [1, 7].contains(utc.component(.weekday, from: date)) }
/// Новогодние праздники — тоже выходные.
func dayOff(_ date: Date) -> Bool { weekend(date) || utc.component(.month, from: date) == 1 && utc.component(.day, from: date) <= 8 }
func money(_ value: Double) -> String { "\(Int(value.rounded())) ₽" }

check(dm(now) == "22.12" && utc.component(.weekday, from: now) == 3, "сегодня — вторник, 22 декабря: \(dm(now))")

// MARK: 1. Суммы словами

func words(_ value: Double, _ language: String) -> String { AmountWords.text(value, language: language) ?? "nil" }
check(words(480_000, "ru") == "четыреста восемьдесят тысяч рублей 00 копеек", "480 000: \(words(480_000, "ru"))")
check(words(1_002_031.5, "ru") == "один миллион две тысячи тридцать один рубль 50 копеек", "миллион: \(words(1_002_031.5, "ru"))")
check(words(21_741, "ru") == "двадцать одна тысяча семьсот сорок один рубль 00 копеек", "двадцать одна тысяча")
check(words(112_012.01, "ru") == "сто двенадцать тысяч двенадцать рублей 01 копейка", "двенадцать — «рублей»")
check(words(2_000_000_000, "ru") == "два миллиарда рублей 00 копеек" && words(0, "ru") == "ноль рублей 00 копеек", "миллиарды и ноль")
check(words(0.999, "ru") == "один рубль 00 копеек", "копейки округляются в рубль")
check(words(480_000, "en") == "four hundred eighty thousand rubles" && words(1, "en") == "one ruble", "английский")
check(words(1_250_021.5, "en") == "one million two hundred fifty thousand twenty-one rubles and 50 kopecks", "английский с копейками: \(words(1_250_021.5, "en"))")
check(words(480_000, "es") == "cuatrocientos ochenta mil rublos" && words(1000, "es") == "mil rublos", "испанский")
check(words(1_000_000, "es") == "un millón de rublos" && words(2_500_000, "es") == "dos millones quinientos mil rublos", "«un millón de»: \(words(1_000_000, "es"))")
check(words(121_131, "es") == "ciento veintiún mil ciento treinta y un rublos" && words(100_100, "es") == "cien mil cien rublos", "испанские укороченные")
check(words(480_000, "zh-Hans") == "肆拾捌万卢布整" && words(1_200_000, "zh-Hans") == "壹佰贰拾万卢布整", "китайский: \(words(480_000, "zh-Hans"))")
check(words(100_050, "zh-Hans") == "壹拾万零伍拾卢布整" && words(10_305, "zh-Hans") == "壹万零叁佰零伍卢布整", "китайские нули: \(words(100_050, "zh-Hans")) \(words(10_305, "zh-Hans"))")
check(words(200_000_300.2, "zh-Hans") == "贰亿零叁佰卢布贰拾戈比", "китайские сотни миллионов: \(words(200_000_300.2, "zh-Hans"))")
check(AmountWords.text(.nan, language: "ru") == nil && AmountWords.text(-5, language: "ru") == nil && AmountWords.text(1e12, language: "en") == nil, "не сумма — словами не пишем")

// MARK: 2. Запись и чтение

let empty = try! JSONDecoder().decode(ObjectWorks.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/works-284.json")))
check(empty.contracts.isEmpty && empty.schedule.count == 2, "книга прошлой версии открывается, договоров в ней нет")
var full = WorkContract(number: 3, date: now)
full.id = id(1)
full.owner = .init(name: "Иванова Елена Сергеевна")
full.ownerPhone = "+7 999 000-00-01"
full.master = .init(kind: .entrepreneur, name: "Петров Олег", taxID: "770000000000")
full.masterID = id(201)
full.address = "Москва, Лесная, 5, кв. 12"
full.works = [.init(id: id(11), title: "Плитка на стены", place: "Санузел", quantity: 18.44, unit: "м²", stage: "Отделка", labor: 37_000, material: 30_000, source: "a"),
              .init(id: id(12), title: "Своя работа")]
full.payments = [.init(id: id(21), title: "Аванс", condition: "до начала работ", percent: 30, due: now), .init(id: id(22), title: "После приёмки", percent: 70)]
full.price = 100_000
full.posted = [id(21)]
full.signedCopy = .init(id: id(31), pages: 2, addedAt: now)
full.signedAt = now
full.step = nil
let back = try! JSONDecoder().decode(WorkContract.self, from: JSONEncoder().encode(full))
check(back == full, "запись и чтение без потерь")
var book = ObjectWorks()
check(book.isEmpty, "пустая книга")
book.keepContract(full)
check(!book.isEmpty && book.nextContractNumber == 4 && book.contract(id(1)) == full && book.contracts(with: id(201)).count == 1, "договор в книге объекта")
// Испорченная запись не роняет соседей, незнакомые значения — запасные.
let torn = Data(#"{"contracts":[7,null,{"id":"00000000-0000-4000-8000-000000000001","number":2,"state":"burned","step":"later","materials":"gold","works":[{"title":"Плитка","quantity":"много"},{"place":"нет названия"},5],"payments":[{"percent":30},{"title":"нет доли"}],"master":{"name":"Олег","kind":"robot"},"future":{"x":1}}]}"#.utf8)
let opened = try! JSONDecoder().decode(ObjectWorks.self, from: torn).contracts
check(opened.count == 1 && opened[0].state == .draft && opened[0].step == nil && opened[0].materials == .owner, "незнакомые значения — запасные")
check(opened[0].works.map(\.title) == ["Плитка"] && opened[0].works[0].quantity == nil && opened[0].payments.count == 1 && opened[0].master.name == "Олег" && opened[0].master.kind == .person, "испорченные строки — пропуск")
check(opened[0].warrantyMonths == 24 && opened[0].fixDays == 7 && opened[0].penaltyPercent == 0.5, "чего нет — как у нового договора")

// MARK: 3. Работы, которые можно взять в договор

let rows = [
    ContractOption(key: "1", title: "Укладка ламината", place: "Гостиная", quantity: 18, unit: "м²", stage: "Отделка", labor: 8_100, material: 20_000, trade: "flooring"),
    ContractOption(key: "2", title: "Плитка на стены", place: "Санузел", quantity: 20, unit: "м²", stage: "Отделка", labor: 40_000, material: 35_000, trade: "tiler"),
    ContractOption(key: "3", title: "Укладка ламината", place: "Спальня", quantity: 12, unit: "м²", stage: "Отделка", labor: 5_400, material: 13_000, trade: "flooring"),
    ContractOption(key: "4", title: "Электроточка под ключ", place: "Гостиная", quantity: 14, unit: "точка", stage: "Электрика", labor: 30_800, material: 9_000, counted: false, trade: "electrician"),
    ContractOption(key: "5", title: "Электроточка под ключ", place: "Спальня", quantity: 9, unit: "точка", stage: "Электрика", labor: 19_800, material: 6_000, counted: false, trade: "electrician"),
    ContractOption(key: "6", title: "Электроточка под ключ", place: "Санузел", quantity: 4, unit: "точка", stage: "Электрика", labor: 8_800, material: 3_000, counted: false, trade: "electrician"),
]
let options = ContractOption.merged(rows, rooms: 3)
check(options.map(\.title) == ["Укладка ламината", "Плитка на стены", "Электроточка под ключ"], "одна работа в разных комнатах — одной строкой")
check(options[0].quantity == 30 && options[0].place == "Гостиная, Спальня" && options[0].labor == 13_500, "объём, места и цена складываются")
check(options[2].place == "Все комнаты" && options[2].quantity == 27, "во всех комнатах — «Все комнаты»: \(options[2].place)")
check(ContractOption.merged([rows[0], ContractOption(key: "x", title: "Укладка ламината", unit: "м²", stage: "Отделка")], rooms: 3)[0].quantity == nil, "объём неизвестен хотя бы в одной — не врём")
check(ContractOption.suggested(options, member: nil, trades: []).map(\.title) == ["Укладка ламината", "Плитка на стены"], "без специальности — то, что в смете")
check(ContractOption.suggested(options, member: nil, trades: ["tiler"]).map(\.title) == ["Плитка на стены"], "плиточнику — плитка")
check(ContractOption.suggested(options, member: nil, trades: ["electrician"]).map(\.title) == ["Электроточка под ключ"], "электрику — электрика, даже если её нет в смете")
check(ContractOption.suggested(options, member: nil, trades: ["roofer"]).count == 2, "его работ нет — всё, что в смете")

let plan = [ContractOption(key: "s1", title: "Плитка", place: "Санузел", assigneeID: id(201), start: on(2027, 1, 12), end: on(2027, 1, 22)),
            ContractOption(key: "s2", title: "Отделка", place: "", start: on(2027, 1, 25), end: on(2027, 2, 5)),
            ContractOption(key: "s3", title: "Затирка", place: "Санузел", assigneeID: id(201), start: on(2027, 1, 23), end: on(2027, 1, 24))]
var sources = ContractSources(address: "Лесная, 5", city: "Москва", owner: .init(name: "Елена"), ownerPhone: "+79990000001")
sources.options = [.rooms: options, .schedule: plan]
check(sources.origins == [.rooms, .schedule], "источники — только там, где есть работы")
let oleg = ContractMaster(id: id(201), name: "Олег Петров", trades: ["tiler"])
let igor = ContractMaster(id: nil, name: "Игорь", trades: [])

// MARK: 4. Черновик уже заполнен

var draft = WorkContract.draft(number: 1, master: oleg, from: sources, now: now, calendar: utc, dayOff: dayOff)
check(draft.master.name == "Олег Петров" && draft.masterID == id(201) && draft.owner.name == "Елена" && draft.address == "Лесная, 5" && draft.step == .master, "стороны и адрес на месте")
check(draft.worksFrom == .schedule && draft.works.map(\.title) == ["Плитка", "Затирка"], "мастеру из графика — его работы: \(draft.works.map(\.title))")
check(dm(draft.start) == "12.1" && dm(draft.finish) == "24.1" && draft.datesFrom == .schedule, "и сроки — по его работам: \(dm(draft.start))–\(dm(draft.finish))")
check(draft.price == 0 && draft.problem(in: .money, money: money) == "Укажите сумму договора", "в графике цен нет — спросим сумму")
draft = WorkContract.draft(number: 1, master: igor, from: sources, now: now, calendar: utc, dayOff: dayOff)
check(draft.worksFrom == .rooms && draft.works.count == 2 && draft.priceFrom == .works, "нового мастера график не знает — работы из сметы")
check(draft.price == 53_500 && draft.estimate == 53_500, "цена — работа по смете, без материалов: \(draft.price)")
check(dm(draft.start) == "25.1" && dm(draft.finish) == "5.2", "сроки — этап «Отделка» графика: \(dm(draft.start))")
check(draft.plan == .thirds && draft.payments.map(\.percent) == [30, 40, 30] && draft.amounts == [16_050, 21_400, 16_050], "30 / 40 / 30")
check(draft.payments.map { dm($0.due) } == ["25.1", "31.1", "5.2"], "даты платежей — по срокам: \(draft.payments.map { dm($0.due) })")
check(draft.missing(money: money) == nil, "черновик готов к отправке сразу")
draft.materials = .included
draft.recount()
check(draft.price == 122_000 && draft.estimate == 121_500, "материалы в цене — сумма следом, круглая: \(draft.price)")
check(draft.amounts.reduce(0, +) == draft.price, "платежи — тоже")

// Без графика: начало — понедельник после праздников, срок — по стоимости работ.
var bare = sources
bare.options = [.rooms: options]
draft = WorkContract.draft(number: 1, master: igor, from: bare, now: now, calendar: utc, dayOff: dayOff)
check(dm(draft.start) == "28.12" && dm(draft.finish) == "11.1" && draft.datesFrom == .works, "53 500 ₽ двоим — пять рабочих дней через праздники: \(dm(draft.start))–\(dm(draft.finish))")
check(WorkContract.firstMonday(after: on(2026, 12, 30), calendar: utc, dayOff: dayOff) == on(2027, 1, 11), "понедельник 4 января — праздник, ждём 11‑го")
check(WorkContract.finish(from: on(2027, 1, 12), workdays: 1, calendar: utc, dayOff: dayOff) == on(2027, 1, 12), "работа на день — в тот же день")
check(WorkContract.finish(from: on(2027, 1, 12), workdays: 5, calendar: utc) { _ in true } > on(2028, 1, 1), "одни выходные — цикл не вечный")
check(WorkContract.workdays(0, crew: 2, dayRate: 5500) == 10 && WorkContract.workdays(1e9, crew: 0, dayRate: 5500) == 250, "срок без суммы и с огромной суммой")
check(draft.workdays(calendar: utc, dayOff: dayOff) == 5, "рабочих дней в сроке — пять: \(draft.workdays(calendar: utc, dayOff: dayOff))")

// Работа на день — без аванса.
var small = bare
small.options = [.documents: [ContractOption(key: "d1", title: "Повесить люстру", stage: "Электрика", labor: 1_800)]]
draft = WorkContract.draft(number: 1, master: igor, from: small, now: now, calendar: utc, dayOff: dayOff)
check(draft.plan == .after && draft.payments.count == 1 && draft.price == 1_800 && draft.amounts == [1_800], "маленькая работа — оплата после приёмки")

// Ничего не знаем.
draft = WorkContract.draft(number: 1, master: nil, from: ContractSources(), now: now, calendar: utc, dayOff: dayOff)
check(draft.works.isEmpty && draft.payments.isEmpty && draft.problem(in: .master, money: money) == "Выберите мастера или впишите его имя", "пустой объект")
draft.master.name = "Ян"
draft.fill(for: ContractMaster(name: "Ян"), from: ContractSources(), now: now, calendar: utc, dayOff: dayOff)
check(draft.problem(in: .master, money: money) == nil && draft.problem(in: .works, money: money) == "Отметьте хотя бы одну работу или впишите свою", "работ нет — просим вписать")
check(draft.start != nil && draft.finish != nil && draft.payments.count == 3, "сроки и платежи всё равно предложены")

// Предложение мастера: его работы, цены, срок и гарантия.
var offered = sources
offered.offer = ContractOffer(name: "Олег", phone: "+79990000000", total: 61_300, days: 12, warrantyMonths: 36)
offered.options[.offer] = [ContractOption(key: "o1", title: "Плитка", quantity: 20, unit: "м²", price: 44_000), ContractOption(key: "o2", title: "Затирка", quantity: 20, unit: "м²", price: 17_300)]
draft = WorkContract.draft(number: 1, master: ContractMaster(name: "Олег"), from: offered, now: now, calendar: utc, dayOff: dayOff)
check(draft.worksFrom == .offer && draft.price == 61_300 && draft.priceFrom == .offer && draft.warrantyMonths == 36, "цена и гарантия — из предложения")
check(dm(draft.start) == "28.12" && dm(draft.finish) == "8.1" && draft.datesFrom == .offer, "срок — его 12 дней: \(dm(draft.finish))")

// Раздел «Платежи» уже заполнен: сумма и этапы — оттуда, с теми же номерами.
var paying = sources
paying.payments = [.init(id: id(21), title: "Аванс", condition: "до начала работ", percent: 40, due: on(2027, 1, 12)), .init(id: id(22), title: "После приёмки", percent: 60)]
paying.paymentsTotal = 300_000
draft = WorkContract.draft(number: 2, master: igor, from: paying, now: now, calendar: utc, dayOff: dayOff)
check(draft.price == 300_000 && draft.priceFrom == .payments && draft.plan == .existing && draft.payments.map(\.id) == [id(21), id(22)], "платежи — как в «Платежах»")
draft.materials = .included
draft.recount()
check(draft.price == 300_000, "сумму из «Платежей» сами не меняем")
// Получателя в «Платежах» нет, а мастер делает часть работ: это деньги за весь ремонт, цена — по его работам.
var common = bare
common.payments = paying.payments
common.paymentsTotal = 1_000_000
draft = WorkContract.draft(number: 3, master: oleg, from: common, now: now, calendar: utc, dayOff: dayOff)
check(draft.works.count == 1 && draft.priceFrom == .works && draft.price == 40_000 && draft.plan == .thirds && !draft.payments.contains { $0.id == id(21) }, "плиточнику весь ремонт не платят: \(draft.price)")
draft.price = 1_000_000
draft.priceFrom = .payments
draft.apply(.existing, existing: common.payments)
draft.takeEstimate(from: common, calendar: utc)
check(draft.price == 40_000 && draft.plan == .thirds && !draft.payments.contains { $0.id == id(21) }, "вернули цену по смете — общие платежи остались ремонту")
common.paymentsAreHis = true
draft = WorkContract.draft(number: 3, master: oleg, from: common, now: now, calendar: utc, dayOff: dayOff)
check(draft.price == 1_000_000 && draft.plan == .existing, "назначены ему — берём как есть")
draft.takeEstimate(from: common, calendar: utc)
check(draft.price == 40_000 && draft.payments.map(\.id) == [id(21), id(22)], "его платежи — те же, сумма новая")

// Другой мастер: его работы — пока список не правили сами.
draft = WorkContract.draft(number: 1, master: oleg, from: bare, now: now, calendar: utc, dayOff: dayOff)
check(draft.works.map(\.title) == ["Плитка на стены"], "плиточнику из сметы — плитка")
draft.fill(for: ContractMaster(name: "Света", trades: ["electrician"]), from: bare, now: now, calendar: utc, dayOff: dayOff)
check(draft.works.map(\.title) == ["Электроточка под ключ"], "сменили мастера — работы его")
// Был выбран мастер с предложением, выбрали другого: чужая сумма, срок и работы не остаются, своё — остаётся.
var swapped = WorkContract.draft(number: 1, master: ContractMaster(name: "Олег"), from: offered, now: now, calendar: utc, dayOff: dayOff)
swapped.forgetMaster()
check(swapped.works.isEmpty && swapped.price == 0 && swapped.start == nil && swapped.payments.count == 3 && swapped.priceFrom == .works, "подставленное под прежнего — заново")
swapped.fill(for: igor, from: bare, now: now, calendar: utc, dayOff: dayOff)
check(swapped.works.count == 2 && swapped.price == 53_500 && swapped.datesFrom == .works && swapped.missing(money: money)?.step == nil, "и подобралось под нового: \(swapped.price)")
var stubborn = swapped
stubborn.price = 70_000
stubborn.priceFrom = .own
stubborn.worksTouched = true
stubborn.setDates(start: on(2027, 2, 1), finish: on(2027, 2, 20), calendar: utc)
stubborn.datesFrom = .own
let mineWorks = stubborn.works
stubborn.forgetMaster()
check(stubborn.price == 70_000 && stubborn.works == mineWorks && stubborn.start == on(2027, 2, 1), "поправленное руками остаётся")
var fromPayments = WorkContract.draft(number: 2, master: igor, from: paying, now: now, calendar: utc, dayOff: dayOff)
fromPayments.forgetMaster()
check(fromPayments.payments.isEmpty && fromPayments.plan == .thirds, "платежи прежнего мастера новому не достаются")
draft.works = [.init(title: "Щит")]
draft.worksTouched = true
draft.fill(for: igor, from: bare, now: now, calendar: utc, dayOff: dayOff)
check(draft.works.map(\.title) == ["Щит"], "свой список остаётся")

// MARK: 5. Платежи

var pay = WorkContract(number: 1, date: now)
pay.price = 485_300
pay.priceFrom = .own
pay.works = options.map(\.work)
pay.setDates(start: on(2027, 1, 12), finish: on(2027, 2, 12), calendar: utc)
pay.apply(.thirds)
check(pay.amounts == [145_590, 194_120, 145_590] && WorkContract.isComplete(pay.payments), "доли сходятся с ценой")
let first = pay.payments[0].id
pay.setAmount(100_000, of: first)
check(pay.plan == .own && pay.amounts[0] == 100_000 && pay.amounts.reduce(0, +) == 485_300 && pay.problem(in: .money, money: money) == nil, "поправили аванс — остаток у последнего: \(pay.amounts)")
pay.setAmount(400_000, of: first)
check(pay.problem(in: .money, money: money) == "Платежи больше суммы договора на 108820 ₽", "перебор виден суммой: \(pay.problem(in: .money, money: money) ?? "nil")")
pay.setAmount(100_000, of: first)
pay.addPayment(title: "Ещё платёж", condition: "")
check(pay.payments.count == 4 && pay.payments[2].title == "Ещё платёж" && abs(pay.amounts.reduce(0, +) - 485_300) < 0.01 && pay.amounts.allSatisfy { $0 > 0 }, "новый платёж — перед последним")
pay.removePayment(pay.payments[1].id)
check(pay.payments.count == 3 && WorkContract.isComplete(pay.payments) && pay.payments.last?.title == "После приёмки", "убрали — доля ушла последнему")
pay.setAmount(5, of: pay.payments.last!.id)
check(WorkContract.isComplete(pay.payments), "последний считается сам")
pay.setAmount(0, of: first)
check(pay.problem(in: .money, money: money) == "Укажите сумму платежа «Аванс»", "нулевой платёж")
let numbers = pay.payments.map(\.id)
pay.apply(.stages)
check(pay.payments.map(\.id).prefix(3) == numbers.prefix(3) && pay.payments.map(\.title) == ["Аванс", "Отделка", "Электрика", "После приёмки"], "по этапам: \(pay.payments.map(\.title))")
check(pay.payments.map(\.percent) == [20, 28, 32, 20], "доли этапов — по их стоимости: \(pay.payments.map(\.percent))")
check(pay.payments.map { dm($0.due) } == ["12.1", "22.1", "2.2", "12.2"], "и даты: \(pay.payments.map { dm($0.due) })")
pay.works.removeLast()
pay.worksChanged()
check(pay.payments.map(\.title) == ["Аванс", "Отделка", "После приёмки"] && pay.payments.map(\.percent) == [20, 60, 20], "работ стало меньше — этапы следом")
let eight = (1...8).map { WorkContract.Work(title: "Работа \($0)", labor: Double($0) * 1000) }
let many = WorkContract.planned(.stages, works: eight)
check(many.count == 5 && WorkContract.isComplete(many) && many.allSatisfy { $0.percent >= 5 }, "много работ — не больше трёх этапов: \(many.map { "\($0.title) \($0.percent)" })")
check(many[1].title == "Работа 1 и ещё 3", "мелкие этапы вместе: \(many[1].title)")
check(WorkContract.planned(.stages, works: []).map(\.title) == ["Аванс", "Работы сделаны", "После приёмки"], "работ ещё нет")
for weights in [[1.0], [1, 1, 1], [0, 0], [1, 1000, 1], [3, 5, 7]] {
    let shares = WorkContract.shares(of: 60, weights: weights)
    check(shares.reduce(0, +) == 60 && shares.allSatisfy { $0 >= 5 }, "доли этапов: \(weights) → \(shares)")
}
// Срок передвинули: концы едут, своя дата посередине — на месте.
pay.apply(.thirds)
pay.plan = .own
pay.payments[1].due = on(2027, 1, 20)
pay.setDates(start: on(2027, 1, 18), finish: on(2027, 3, 1), calendar: utc)
check(pay.payments.map { dm($0.due) } == ["18.1", "20.1", "1.3"], "даты платежей после переноса: \(pay.payments.map { dm($0.due) })")
pay.setDates(start: on(2027, 3, 2), finish: on(2027, 3, 1), calendar: utc)
check(pay.problem(in: .dates, money: money) == "Окончание раньше начала — проверьте даты", "окончание раньше начала")
pay.finish = nil
check(pay.problem(in: .dates, money: money) == "Укажите начало и окончание работ" && pay.problem(in: .terms, money: money) == nil, "даты не указаны")
check(pay.missing(money: money)?.step == .master, "первым просим мастера")
check(WorkContract.roundSum(412_380) == 412_000 && WorkContract.roundSum(18_640) == 18_500 && WorkContract.roundSum(4_320) == 4_300 && WorkContract.roundSum(20) == 100 && WorkContract.roundSum(-5) == 0, "круглая сумма")

// Цена каждой работы.
var priced = WorkContract(number: 1, date: now)
priced.works = options.prefix(2).map(\.work)
priced.price = 60_000
check(priced.workPrices == nil && priced.canShowPrices, "цены по работам — только если попросили")
priced.showsPrices = true
check(priced.workPrices == [15_140, 44_860], "сумма поделена как в смете: \(priced.workPrices ?? [])")
var dear = priced
dear.price = 480_000
check(dear.workPrices == [121_100, 358_900], "большая — ровными сотнями: \(dear.workPrices ?? [])")
priced.works.append(.init(title: "Своя"))
check(priced.workPrices == nil && !priced.canShowPrices, "у своей работы цены нет — делить не по чему")
priced.works = [.init(title: "Плитка", price: 44_000), .init(title: "Затирка", price: 17_300)]
priced.price = 61_300
check(priced.workPrices == [44_000, 17_300], "цены мастера — как есть")
priced.price = 60_000
check(priced.workPrices?.reduce(0, +) == 60_000, "сторговались — сумма сходится")
check(priced.penaltyPerDay == 300 && priced.penaltyLimit == 6_000, "неустойка в рублях")

// MARK: 6. Черновик → отправлен → подписан

var life = full
life.signedAt = nil
life.signedCopy = nil
life.stateAt = now
book = ObjectWorks()
book.keepContract(life)
life.markSent(at: now + day)
book.keepContract(life)
check(book.contracts[0].state == .sent && book.contracts[0].sentAt == now + day && !life.needsResending && life.step == nil, "отправлен")
life.freshenDate(now + 9 * day, calendar: utc)
check(life.date == now, "у отправленного день договора прежний")
var stale = full
stale.state = .draft
stale.freshenDate(now + 9 * day, calendar: utc)
check(stale.date == now + 9 * day, "черновик недельной давности — с сегодняшним днём")
life.posted = [id(21), id(22)]
life.works[0].labor = 1
book.keepContract(life, now: now + 2 * day)
check(book.contracts[0].state == .sent, "служебное не меняет договор")
life.works[0].title = "Плитка на стены и пол"
book.keepContract(life, now: now + 2 * day)
check(book.contracts[0].state == .draft && book.contracts[0].needsResending && book.contracts[0].sentAt == now + day, "поправили после отправки — снова черновик")
life = book.contracts[0]
life.markSigned(on: on(2026, 12, 24), copy: nil, now: now + 3 * day)
check(life.isSigned && life.signedAt == on(2026, 12, 24) && life.signedCopy == nil && life.step == nil, "подписан без копии")
life.markSigned(on: on(2026, 12, 24), copy: .init(id: id(31), pages: 2, addedAt: now), now: now + 3 * day)
life.markSent(at: now + 4 * day)
check(life.isSigned && life.signedCopy?.pages == 2 && life.sentAt == now + 4 * day, "подписанный отправили ещё раз — он подписан")
let copied = life.copy(number: 7, now: now + 5 * day)
check(copied.id != life.id && copied.number == 7 && copied.state == .draft && copied.sentAt == nil && copied.signedAt == nil && copied.signedCopy == nil && copied.posted.isEmpty, "у копии нет чужих отметок")
check(copied.works.map(\.title) == life.works.map(\.title) && copied.payments.map(\.percent) == life.payments.map(\.percent) && copied.payments[0].id != life.payments[0].id, "а условия те же, платежи — со своими номерами")
life.unmarkSigned(at: now + 6 * day)
check(life.state == .sent && life.signedAt == nil && life.signedCopy != nil, "отметку сняли — снова отправлен")
check(WorkContract.State.allCases.map(\.title) == ["Черновик", "Отправлен", "Подписан"], "слова состояний")
check(WorkContract.Step.master.next == .works && WorkContract.Step.terms.next == nil && WorkContract.Step.master.previous == nil && WorkContract.Step.terms.previous == .dates && WorkContract.Step.money.number == 3, "шаги по порядку")

// MARK: 7. Связь с «Платежами»

let foreign = ContractPayRow(id: id(90), title: "Окна", condition: "по факту", amount: 80_000, due: on(2027, 1, 15), isPaid: true)
var linked = full
linked.posted = []
linked.price = 200_000
check(ContractPayments.match(linked, current: []) == .none && ContractPayments.match(linked, current: [foreign]) == .none, "договора в «Платежах» ещё нет")
var board = ContractPayments.rows(current: [foreign], contract: linked)
check(board.map(\.id) == [id(90), id(21), id(22)] && board.map(\.amount) == [80_000, 60_000, 140_000], "встают следом за чужими")
let split = ContractPayments.percents(board)
check(split.total == 280_000 && abs(split.shares.reduce(0, +) - 100) < 1e-9, "доли — от общей суммы")
check(zip(split.shares, board).allSatisfy { ((split.total * $0).rounded() / 100) == $1.amount }, "и суммы этапов из долей те же, до копейки")
linked.posted = [id(21), id(22)]
check(ContractPayments.match(linked, current: board) == .same, "совпадают")
linked.payments[1].due = on(2027, 2, 1)
check(ContractPayments.match(linked, current: board) == .differs, "дату поменяли — отличаются")
// Аванс оплатили, а в договоре платежи поделили заново.
board[1].isPaid = true
linked.payments = [.init(id: id(23), title: "После приёмки", percent: 100)]
board = ContractPayments.rows(current: board, contract: linked)
check(board.map(\.id) == [id(90), id(21), id(23)] && board[1].isPaid, "оплаченное не пропадает: \(board.map(\.title))")
board = ContractPayments.rows(current: [board[1], foreign], contract: linked)
check(board.map(\.id) == [id(21), id(23), id(90)], "свои — на прежнем месте")
let taken = ContractPayments.taken(by: linked, from: [foreign, .init(id: id(23), title: "Расчёт", condition: "", amount: 150_000), .init(id: id(21), title: "Аванс", condition: "", amount: 50_000)])
check(taken?.price == 200_000 && taken?.payments.map(\.percent) == [75, 25], "поправили в «Платежах» — берём оттуда")
check(ContractPayments.taken(by: linked, from: [foreign]) == nil && ContractPayments.payments([]) == nil, "брать нечего")

// MARK: 8. Два телефона

func stamps(_ list: [(UUID, Double)], book: Double? = nil) -> [String: Date] {
    var out = Dictionary(uniqueKeysWithValues: list.map { (WorksKey.contract + $0.0.uuidString, now + $0.1) })
    if let book { out[WorksKey.book] = now + book }
    return out
}
var mine = ObjectWorks(), theirs = ObjectWorks()
var a = full, b = full
a.id = id(1); b.id = id(2)
a.signedAt = nil; a.signedCopy = nil; b.signedAt = nil; b.signedCopy = nil
mine.contracts = [a]
theirs.contracts = [b]
var merged = WorksMerge(localStamps: stamps([(a.id, 10)], book: 10), remoteStamps: stamps([(b.id, 20)], book: 20), deleted: [:]).merge(mine, theirs)
check(Set(merged.works?.contracts.map(\.id) ?? []) == [id(1), id(2)], "договоры обоих остались")
var a2 = a
a2.extra = "Тише после семи"
theirs.contracts = [a2, b]
merged = WorksMerge(localStamps: stamps([(a.id, 10)]), remoteStamps: stamps([(a.id, 30), (b.id, 20)]), deleted: [:]).merge(mine, theirs)
check(merged.works?.contract(id(1))?.extra == "Тише после семи", "побеждает более поздняя правка")
merged = WorksMerge(localStamps: stamps([(a.id, 10)]), remoteStamps: [:], deleted: [WorksKey.contract + id(1).uuidString: now + 40]).merge(mine, ObjectWorks())
check(merged.works == nil, "удалённый не возвращается")
merged = WorksMerge(localStamps: [:], remoteStamps: [:], deleted: [WorksKey.contract + id(1).uuidString: now + 40]).merge(nil, mine)
check(merged.works == nil, "и у того, у кого «Работ» ещё нет")
// Один отметил «подписан», второй в это время правил черновик.
var signed = a
signed.markSigned(on: now, copy: nil, now: now + 50)
var edited = a
edited.price = 1
mine.contracts = [signed]
theirs.contracts = [edited]
merged = WorksMerge(localStamps: stamps([(a.id, 50)]), remoteStamps: stamps([(a.id, 60)]), deleted: [:]).merge(mine, theirs)
check(merged.works?.contracts[0].isSigned == true && merged.works?.contracts[0].price == full.price, "подпись сильнее правки: под этим текстом и подписались")
var undone = signed
undone.unmarkSigned(at: now + 70)
merged = WorksMerge(localStamps: stamps([(a.id, 70)]), remoteStamps: stamps([(a.id, 50)]), deleted: [:]).merge({ var w = ObjectWorks(); w.contracts = [undone]; return w }(), mine)
check(merged.works?.contracts[0].state == .draft, "отметку сняли позже — верим последнему")
// Соавтор на прошлой версии договоров не знает: его книга без них — не удаление.
merged = WorksMerge(localStamps: stamps([(a.id, 10)], book: 10), remoteStamps: stamps([], book: 90), deleted: [:]).merge(mine, empty)
check(merged.works?.contracts.count == 1 && merged.works?.schedule.count == 2, "книга прошлой версии договор не стирает")
let clone = mine.remapped(room: { _ in nil }, photo: { _ in nil }, plan: { $0 })
check(clone.contracts.count == 1 && clone.contracts[0].id != signed.id && clone.contracts[0].isSigned, "у договоров копии объекта — свои номера")
check(mine.template.contracts.isEmpty, "в шаблон договоры не идут")

// MARK: 9. Личное — только на этом iPhone

ContractFiles.rootOverride = FileManager.default.temporaryDirectory.appendingPathComponent("contract-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
let papers = ContractPapers(masterPhone: "+7 999 000-00-00", owner: .init(number: "4500 000000", issued: "ОВД «Лесной», 01.02.2010", address: "Москва, Лесная, 5"))
let files = ContractFiles(object: id(500))
check(files.papers(id(1)).isEmpty, "личного ещё нет")
check(files.save(papers, for: id(1)) && files.papers(id(1)) == papers, "записали и прочитали")
let shared = String(decoding: try! JSONEncoder().encode(mine), as: UTF8.self)
check(!shared.contains("4500") && !shared.contains("000-00-00") && shared.contains("Петров"), "в записи объекта ни паспорта, ни телефона мастера")
let paper = WorkContract.SignedCopy(id: id(31), pages: 2, addedAt: now)
var withCopy = full
withCopy.signedCopy = paper
check(files.signedURL(withCopy) == nil, "копию приложили на другом телефоне")
check(files.keepSigned(Data("pdf".utf8), copy: paper, for: id(1)) && files.signedURL(withCopy) != nil, "копия на месте")
let newer = WorkContract.SignedCopy(id: id(32), pages: 1, addedAt: now)
_ = files.keepSigned(Data("new".utf8), copy: newer, for: id(1))
files.dropSigned(of: id(1), except: newer)
check(files.signedURL(withCopy) == nil && files.papers(id(1)) == papers, "прежняя копия ушла, паспорт остался")
withCopy.signedCopy = newer
var twin = withCopy
twin.id = id(3)
let other500 = ContractFiles(object: id(501))
files.carry([withCopy], to: other500, [twin])
check(other500.papers(id(3)) == papers && other500.signedURL(twin) != nil && files.signedURL(withCopy) != nil, "копия объекта: личное и бумага — к новому номеру")
files.save(papers, for: id(4))
files.sweep(keeping: [id(4)])
check(files.papers(id(1)).isEmpty && !files.papers(id(4)).isEmpty && !other500.papers(id(3)).isEmpty, "договор удалили на другом телефоне — его папки нет, соседние целы")
// «Без объекта» переехало в объект: папка договора — следом, а свою у объекта не затирает.
let house = ContractFiles(object: id(502))
files.hand(id(4), to: house)
check(files.papers(id(4)).isEmpty && house.papers(id(4)) == papers, "договор переехал — паспорта с ним")
let theirPapers = ContractPapers(masterPhone: "+7 999 111-11-11")
house.save(theirPapers, for: id(5))
files.save(papers, for: id(5))
files.hand(id(5), to: house)
check(house.papers(id(5)) == theirPapers && files.papers(id(5)) == papers, "там уже есть своё — остаётся своё")
files.hand(id(6), to: house)
check(house.papers(id(6)).isEmpty, "личного не было — и переносить нечего")
other500.save(ContractPapers(), for: id(3))
check(other500.papers(id(3)).isEmpty && other500.signedURL(twin) != nil, "паспорт стёрли — файла нет, бумага на месте")
other500.remove(id(3))
check(other500.signedURL(twin) == nil, "удалили договор — и всё его")
files.removeAll()
check(files.papers(id(4)).isEmpty, "удалили объект — и всё его")
check(try! JSONDecoder().decode(ContractPapers.self, from: Data(#"{"owner":{"number":7},"x":1}"#.utf8)).isEmpty, "испорченный файл личного — пусто, а не ошибка")
try? FileManager.default.removeItem(at: ContractFiles.root)

// MARK: 10. Документ на четырёх языках

/// Числа и даты — как их даёт приложение, только без зависимости от настроек машины.
func format(_ code: String, app: String) -> ContractFormat {
    AppLanguage.code = code
    func grouped(_ value: Double) -> String {
        var digits = String(Int(value.rounded())), out = ""
        while digits.count > 3 { out = "\u{00A0}" + digits.suffix(3) + out; digits.removeLast(3) }
        return digits + out
    }
    return ContractFormat(language: code, money: { grouped($0) + "\u{00A0}₽" },
                          number: { $0 == $0.rounded() ? "\(Int($0))" : String($0).replacingOccurrences(of: ".", with: code == "ru" ? "," : ".") },
                          day: { let c = utc.dateComponents([.day, .month, .year], from: $0); return code == "ru" ? "\(c.day!) января \(c.year!) года" : "\(c.year!)-\(c.month!)-\(c.day!)" },
                          short: { let c = utc.dateComponents([.day, .month, .year], from: $0); return String(format: "%02d.%02d.%d", c.day!, c.month!, c.year!) }, app: app)
}
/// Весь текст документа — построчно; неразрывные пробелы — обычными: их проверяем отдельно.
func lines(_ doc: ContractDocument) -> [String] { rawLines(doc).map { $0.replacingOccurrences(of: "\u{00A0}", with: " ") } }
func rawLines(_ doc: ContractDocument) -> [String] {
    [doc.title, doc.subtitle, doc.place, doc.date, doc.preamble, doc.signature, doc.signDate, doc.warning]
        + doc.sections.flatMap { section in
            [section.title] + section.blocks.flatMap { block -> [String] in
                switch block {
                case .clause(let number, let text): return [number + " " + text]
                case .table(let table): return table.columns.map(\.title) + table.rows.flatMap { $0 } + (table.total ?? [])
                }
            }
        }
        + doc.parties.flatMap { [$0.role, $0.name] + $0.lines }
}
func tables(_ doc: ContractDocument) -> [ContractDocument.Table] {
    doc.sections.flatMap(\.blocks).compactMap { if case .table(let table) = $0 { return table } else { return nil } }
}

var deal = WorkContract(number: 1, date: on(2027, 1, 11))
deal.owner = .init(name: "Иванова  Елена ")
deal.ownerPhone = "+7 999 000-00-01"
deal.master = .init(kind: .entrepreneur, name: "Петров Олег", taxID: "770000000000")
deal.address = "Лесная, 5"
deal.city = "Москва"
deal.works = options.prefix(2).map(\.work)
deal.price = 60_000
deal.priceFrom = .own
deal.setDates(start: on(2027, 1, 12), finish: on(2027, 1, 25), calendar: utc)
deal.apply(.thirds)
// Договор простыми словами: пять ответов, числа — те же, что в документе; незаполненное не выдумываем.
do {
    let plain = deal.plain(format("ru", app: "Приложение")).map { ($0.question, $0.answer.replacingOccurrences(of: "\u{00A0}", with: " ")) }
    check(plain.map(\.0) == ["Что делаем", "Сколько стоит", "Когда", "Как платим", "Если сломается"], "пять вопросов: \(plain.map(\.0))")
    check(plain[1].1.hasPrefix("60 000 ₽. "), "цена: \(plain[1].1)")
    check(plain[2].1.contains("12 января 2027") && plain[2].1.contains("300 ₽ за каждый день"), "срок и опоздание: \(plain[2].1)")
    check(plain[3].1.components(separatedBy: ";").count == deal.payments.count, "платежи: \(plain[3].1)")
    check(plain[4].1.contains("24 месяца") && plain[4].1.contains("7 дней"), "гарантия: \(plain[4].1)")
    check(WorkContract(number: 9).plain(format("ru", app: "П")).map(\.question) == ["Если сломается"], "пустой договор не обещает цену и сроки")
}
// Первый платёж после работ — не «вперёд»; вся сумма до начала — не «после приёмки».
do {
    func say(_ payments: [WorkContract.Payment]) -> String {
        var other = deal
        other.payments = payments
        return (ContractPlain.words(section: 2, clause: 3, other, format("ru", app: "П")) ?? "").replacingOccurrences(of: "\u{00A0}", with: " ")
    }
    let last = WorkContract.Payment(title: "После приёмки", condition: "после итогового акта", percent: 40)
    check(say(deal.payments) == "Вперёд отдаёте 18 000 ₽ (30 %), остальное — когда сделано.", "аванс: \(say(deal.payments))")
    check(say([.init(title: "Половина", condition: "когда половина работ принята по акту", percent: 60), last]) == "Первый платёж — 36 000 ₽ (60 %), когда половина работ принята по акту. Остальное — по мере работ.", "после половины: \(say([.init(title: "Половина", percent: 60), last]))")
    check(say([.init(title: "Первый", percent: 60), last]) == "Первый платёж — 36 000 ₽ (60 %), остальное — по мере работ.", "условие не вписали")
    check(say([.init(title: "Всё сразу", condition: "до начала работ", percent: 100)]) == "Всю сумму отдаёте вперёд." && say([last]) == "Платите после приёмки, а не вперёд.", "один платёж")
}
deal.extra = "Шумные работы — до 19 часов.\n\n  Ключи возвращает в последний день. "
let russian = format("ru", app: "СтройПлан 3D")
var doc = ContractDocument.make(deal, masterPhone: "+7 999 000-00-02", format: russian)
check(doc.title == "Договор подряда № 1" && doc.place == "г. Москва" && doc.date == "11 января 2027 года", "шапка: \(doc.title), \(doc.place)")
check(lines(doc)[4] == "Иванова Елена (далее — Заказчик) и ИП Петров Олег (далее — Подрядчик) договорились о следующем.", "стороны: \(doc.preamble)")
check(doc.sections.map(\.title) == ["Предмет договора", "Цена и оплата", "Сроки", "Материалы и порядок на объекте", "Приёмка работ", "Гарантия", "Ответственность", "Расторжение договора", "Прочие условия"], "разделы на месте")
check(doc.sections.map(\.number) == Array(1...9) && doc.sections.map(\.step) == [.works, .money, .dates, .terms, .terms, .terms, .terms, nil, .terms], "и где их править")
for section in doc.sections {
    let numbers = section.blocks.compactMap { block -> String? in if case .clause(let number, _) = block { return number } else { return nil } }
    check(numbers == (1...numbers.count).map { "\(section.number).\($0)" }, "пункты раздела \(section.number) по порядку: \(numbers)")
}
check(tables(doc).map(\.kind) == [.works, .payments] && tables(doc).allSatisfy { table in table.rows.allSatisfy { $0.count == table.columns.count } }, "таблицы работ и платежей ровные")
check(tables(doc)[0].columns.map(\.title) == ["№", "Наименование", "Где", "Сколько"] && tables(doc)[0].rows[0] == ["1", "Укладка ламината", "Гостиная, Спальня", "30\u{00A0}м²"], "строка работ: \(tables(doc)[0].rows[0])")
check(tables(doc)[0].total == nil && tables(doc)[1].rows[0] == ["1", "Аванс", "до начала работ, 12.01.2027", "30\u{00A0}%", "18\u{00A0}000\u{00A0}₽"], "строка платежа: \(tables(doc)[1].rows[0])")
let text = lines(doc).joined(separator: "\n")
check(text.contains("60 000 ₽ (шестьдесят тысяч рублей 00 копеек)"), "цена цифрами и словами")
check(text.contains("Начало работ — 12 января 2027 года. Окончание — 25 января 2027 года."), "сроки")
check(text.contains("0,5 % цены договора, то есть 300 ₽ в день, но не больше 10 % цены — 6 000 ₽"), "неустойка в процентах и рублях")
check(text.contains("Гарантия на работы — 24 месяца со дня") && text.contains("бесплатно в течение 7 дней") && text.contains("за 1 день, зовёт"), "формы дней и месяцев")
check(text.contains("9.1 Шумные работы — до 19 часов.") && text.contains("9.2 Ключи возвращает в последний день."), "свои условия — первыми пунктами")
check(text.contains("главой 37 Гражданского кодекса РФ") && text.contains("защите прав потребителей") && text.contains("СП 71.13330.2017"), "по‑русски — на нормы подряда")
check(rawLines(doc).contains { $0.contains("в\u{00A0}течение 7\u{00A0}дней") } && rawLines(doc).contains { $0.contains("СП\u{00A0}71.13330.2017") }, "число с единицей и предлог не рвутся между строками")
check(ContractFormat.typeset("ул. Лесная, д. 5, кв. 12, с лентой до 20 мм") == "ул.\u{00A0}Лесная, д.\u{00A0}5, кв.\u{00A0}12, с\u{00A0}лентой до 20\u{00A0}мм", "адрес не рвётся: \(ContractFormat.typeset("ул. Лесная, д. 5, кв. 12, с лентой до 20 мм"))")
check(russian.unit("точка", 47) == "точек" && russian.unit("точка", 21) == "точка" && russian.unit("рейс", 2) == "рейса" && russian.unit("точка", 4.5) == "точки" && russian.unit("м²", 2) == "м²", "единицы склоняются")
check(doc.warning == "Это образец. Перед подписанием покажите юристу.", "предупреждение в конце")
check(doc.parties.map(\.role) == ["Заказчик", "Подрядчик"] && doc.parties[1].lines == ["Телефон: +7 999 000-00-02", "ИНН: 770000000000"], "подписи сторон: \(doc.parties[1].lines)")
check(!text.contains("Паспорт"), "паспорт — только если вписали")
for bad in ["..", "  ", "%@", "%lld", " ,", " .", ",.", "nil"] { check(!text.contains(bad), "в тексте нет «\(bad)»") }
let withPassport = ContractDocument.make(deal, papers: ContractPapers(owner: .init(number: "4500 000000", issued: "ОВД «Лесной», 01.02.2010", address: "Москва, Лесная, 5")), masterPhone: "", format: russian)
check(withPassport.parties[0].lines == ["Телефон: +7 999 000-00-01", "Паспорт: 4500 000000, ОВД «Лесной», 01.02.2010", "Адрес регистрации: Москва, Лесная, 5"], "паспорт вписан: \(withPassport.parties[0].lines)")
check(withPassport.parties[1].lines[0] == "Телефон: " + ContractDocument.blank, "нет телефона — линейка")

// Условия меняют текст.
func clauses(_ contract: WorkContract) -> String { lines(ContractDocument.make(contract, format: russian)).joined(separator: "\n") }
var other = deal
other.materials = .included
other.waste = .owner
other.penaltyPercent = 0
other.extra = ""
other.showsPrices = true
var changed = clauses(other)
check(changed.contains("В цену входят работа и материалы.") && changed.contains("Материалы покупает Подрядчик. Он отвечает"), "материалы мастера")
check(changed.contains("Вывозит его Заказчик.") && !changed.contains("неустойку") && changed.contains("стороны отвечают по закону"), "мусор за хозяином, без неустойки")
check(changed.contains("9.1 Сообщения с телефонов"), "своих условий нет — раздел начинается с общих")
let pricedTable = tables(ContractDocument.make(other, format: russian))[0]
check(pricedTable.columns.last?.title == "Цена" && pricedTable.total?.last == "60\u{00A0}000\u{00A0}₽" && pricedTable.total?[1] == "Итого", "цена каждой работы и итог: \(pricedTable.total ?? [])")
other.materials = .receipts
check(clauses(other).contains("по списку, который согласовал с Заказчиком") && clauses(other).contains("оплачивает их в течение 3 дней"), "по чекам")
other.works = [.init(title: "Повесить люстру")]
check(tables(ContractDocument.make(other, format: russian))[0].columns.map(\.title) == ["№", "Наименование"], "пустых колонок нет")
// Пустой договор — образец с линейками, а не с дырами.
let hollow = lines(ContractDocument.make(WorkContract(number: 1, date: now), format: russian)).joined(separator: "\n")
check(hollow.contains("Адрес: " + ContractDocument.blank) && hollow.contains(ContractDocument.blank + " (далее — Заказчик)") && !hollow.contains("%@"), "пустые места — линейками")
check(russian.days(1) == "1 день" && russian.days(22) == "22 дня" && russian.days(11) == "11 дней" && russian.within(21) == "21 дня" && russian.within(2) == "2 дней" && russian.months(3) == "3 месяца", "русские формы")
check(WorkContract.Party(kind: .entrepreneur, name: "ИП Сидоров").legalName == "ИП Сидоров" && WorkContract.Party(kind: .selfEmployed, name: "Ян").legalName == "Ян, самозанятый" && WorkContract.Party(name: "  ").legalName == nil, "«ИП» дважды не пишем")
check(deal.brief == "Укладка ламината, Плитка на стены" && pay.title == "Договор № 1", "строка в списке договоров")
// «Документы», «Библиотека» и поиск.
check(deal.documentTitle == "Договор № 1 — Петров Олег, отделка", "название в «Документах»: \(deal.documentTitle)")
var row = deal
row.works = [deal.works[1]]
check(row.subject == "плитка на стены", "одна работа — её название: \(row.subject)")
row.works = [.init(title: "ГКЛ на стены"), .init(title: "Щит", stage: "Электрика"), .init(title: "Бойлер", stage: "Сантехника"), .init(title: "Ванна", stage: "Сантехника")]
check(row.subject == "ГКЛ на стены, электрика и ещё 1", "сокращения не портим, этапы не повторяем: \(row.subject)")
row.works = []
row.master.name = " "
check(row.documentTitle == "Договор № 1", "пустой черновик — просто номер")
func note(_ contract: WorkContract) -> String { contract.documentNote(money: money, day: { dm($0) }) }
row = deal
row.step = .works
check(note(row) == "черновик, шаг 2 из 5 · 60000 ₽", "черновик: \(note(row))")
row.step = nil
check(note(row) == "готов к отправке · 60000 ₽", "собран")
row.markSent(at: now)
check(note(row) == "ждёт подписи · 60000 ₽", "отправлен")
row.state = .draft
check(note(row) == "поправлен, отправьте заново · 60000 ₽", "поправили после отправки")
row.markSigned(on: on(2026, 12, 12), copy: nil, now: now)
row.price = 0
check(note(row) == "подписан 12.12", "подписан: \(note(row))")
check(ContractOffer(name: "Олег", company: "ИП Петров").party == .init(kind: .entrepreneur, name: "ИП Петров") && ContractOffer(name: "Олег", company: "Ремонт+").party.kind == .company
      && ContractOffer(name: "Олег").party == .init(name: "Олег"), "сторона — фирма, если она есть")
// Отметить и снять работу: порядок списка держится, свои — в конце, сумма и этапы — следом.
var ticks = WorkContract(number: 1, date: now)
ticks.works = [.init(title: "Своя", price: 5_000)]
let order = options.map(\.key)
ticks.setWork(options[2], on: true, order: order)
ticks.setWork(options[0], on: true, order: order)
check(ticks.works.map(\.title) == ["Укладка ламината", "Электроточка под ключ", "Своя"] && ticks.worksTouched, "порядок — как в списке: \(ticks.works.map(\.title))")
check(ticks.price == 78_000 && ticks.unpriced.isEmpty, "цена своей работы входит в сумму: \(ticks.price)")
ticks.setWorks(options, on: true, order: order)
check(ticks.works.count == 4 && ticks.works[1].title == "Плитка на стены", "отметить весь этап — без повторов")
ticks.setWorks(Array(options.prefix(2)), on: false, order: order)
check(ticks.works.map(\.title) == ["Электроточка под ключ", "Своя"], "снять — остальные на месте")
ticks.keepWork(.init(title: "Без цены"))
check(ticks.unpriced.map(\.title) == ["Без цены"] && !ticks.canShowPrices, "работа без цены видна")
var renamed = ticks.works[0]
renamed.title = "Электрика под ключ"
ticks.keepWork(renamed)
check(ticks.works[0].title == "Электрика под ключ" && ticks.works.count == 3, "поправленная работа — на своём месте")
ticks.removeWork(ticks.works[2].id)
check(ticks.works.count == 2, "убрали свою")
// Из предложения мастера убрали строку — сумма по его ценам.
var trimmed = WorkContract.draft(number: 1, master: ContractMaster(name: "Олег"), from: offered, now: now, calendar: utc, dayOff: dayOff)
trimmed.setWork(offered.options[.offer]![1], on: false, order: ["o1", "o2"])
check(trimmed.price == 44_000 && trimmed.priceFrom == .works, "без затирки — 44 000: \(trimmed.price)")
// Образец — полный договор на любом языке.
let sample = WorkContract.sample(now: now, calendar: utc, dayOff: dayOff)
check(sample.missing(money: money) == nil && sample.price == 379_000 && sample.payments.count == 5 && sample.workPrices?.reduce(0, +) == sample.price, "образец заполнен: \(sample.price), платежей \(sample.payments.count)")
// Платежи — без копеек, если цена целая.
var whole = WorkContract(number: 1, date: now)
whole.price = 100_001
whole.apply(.thirds)
check(whole.amounts == [30_000, 40_000, 30_001], "целая цена — целые платежи: \(whole.amounts)")
whole.price = 100.5
check(abs(whole.amounts.reduce(0, +) - 100.5) < 1e-9, "с копейками — сходится до копейки")

// Другие языки: простое соглашение без российских законов и без непереведённых слов.
var abroad = deal
abroad.owner = .init(name: "Elena Ivanova")
abroad.master = .init(kind: .selfEmployed, name: "Oleg Petrov", taxID: "770000000000")
// Точка в конце адреса не удваивается.
abroad.address = "5 Lesnaya St."
abroad.city = "Москва"
abroad.extra = ""
// Работы — из прайса приложения (их названия переведены), места человек уже видит на своём языке.
abroad.works = [.init(title: "Плитка на стены", place: "Bathroom", quantity: 20, unit: "м²", stage: "Отделка", labor: 40_000, material: 35_000),
                .init(title: "Электроточка под ключ", place: "Hall", quantity: 14, unit: "точка", stage: "Электрика", labor: 30_800, material: 9_000)]
let laws = ["71.13330", "РФ", "37", "Russia", "rusa", "俄罗斯"]
for code in ["en", "es", "zh-Hans"] {
    let local = format(code, app: "StroyPlan 3D")
    Catalog.missing = []
    for materials in WorkContract.Materials.allCases {
        for waste in WorkContract.Waste.allCases {
            for penalty in [0.5, 0] {
                for plan in [WorkContract.Plan.thirds, .stages, .after] {
                    var one = abroad
                    one.materials = materials
                    one.waste = waste
                    one.penaltyPercent = penalty
                    one.showsPrices = penalty == 0
                    one.apply(plan)
                    let made = ContractDocument.make(one, papers: ContractPapers(owner: .init(number: "1", issued: "2", address: "3")), masterPhone: "+7 999", format: local)
                    let whole = lines(made).joined(separator: "\n")
                    let cyrillic = lines(made).filter { $0.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil }
                    check(cyrillic.isEmpty, "\(code): всё переведено: \(cyrillic.prefix(3))")
                    check(!laws.contains { whole.contains($0) }, "\(code): без российских законов")
                    check(!["..", "  ", "%@", "%lld", "。。"].contains { whole.contains($0) }, "\(code): без опечаток вставки")
                }
            }
        }
    }
    let model = ContractDocument.make(.sample(now: now, calendar: utc, dayOff: dayOff), format: local)
    check(!lines(model).contains { $0.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil }, "\(code): образец переведён")
    for state in WorkContract.State.allCases { check(state.title.tr != state.title, "\(code): состояние переведено") }
    for kind in WorkContract.Party.Kind.allCases { check(kind.title.tr != kind.title, "\(code): вид стороны переведён") }
    var blankContract = WorkContract(number: 1, date: now)
    for step in WorkContract.Step.allCases { _ = blankContract.problem(in: step, money: money) }
    blankContract.master.name = "Oleg"
    blankContract.price = 100
    blankContract.apply(.thirds)
    blankContract.payments[2].percent = 10
    _ = blankContract.problem(in: .money, money: money)
    blankContract.payments[2].percent = 60
    _ = blankContract.problem(in: .money, money: money)
    blankContract.payments = [.init(title: "Аванс", percent: 0), .init(title: "После приёмки", percent: 100)]
    _ = blankContract.problem(in: .money, money: money)
    for step in [WorkContract.Step.works, nil] {
        blankContract.step = step
        _ = blankContract.documentNote(money: money) { dm($0) }
    }
    blankContract.markSent(at: now)
    _ = blankContract.stateNote { dm($0) }
    blankContract.state = .draft
    _ = blankContract.stateNote { dm($0) }
    blankContract.markSigned(on: now, copy: nil, now: now)
    _ = blankContract.stateNote { dm($0) }
    check(Catalog.missing.isEmpty, "\(code): в каталоге есть всё: \(Catalog.missing.sorted().prefix(5))")
}
AppLanguage.code = "ru"

// Из проверенной сметы: работы и цены мастера, забытое — отдельными строками и один раз.
do {
    var quote = ContractQuote(contractor: "Артём", lines: [.init(title: "Штукатурка", isWork: true, quantity: 58, unit: "м²", sum: 52_200), .init(title: "Стяжка", isWork: true, quantity: 18, unit: "м²", sum: 19_800)],
                              total: 72_000, forgotten: [("Вывоз мусора", 14_000), ("Уборка", nil)])
    var contract = WorkContract(number: 1)
    contract.take(quote)
    check(contract.master.name == "Артём" && contract.price == 72_000 && contract.materials == .owner && contract.worksTouched, "работы мастера: \(contract.price)")
    contract.add(quote.forgotten, grows: true)
    check(contract.works.map(\.title) == ["Штукатурка", "Стяжка", "Вывоз мусора", "Уборка"], "забытое — в конце")
    check(contract.price >= 85_000 && contract.price <= 87_000, "цена выросла на вывоз: \(contract.price)")
    let count = contract.works.count, price = contract.price
    contract.add(quote.forgotten)
    check(contract.works.count == count && contract.price == price, "второй раз не вносим")
    // Материалы и скидка по работам не раскладываются: цена — как в смете внизу, плюс забытое.
    quote.lines += [.init(title: "Плитка", isWork: false, quantity: 20, unit: "м²", sum: 30_000), .init(title: "Скидка", isWork: true, quantity: 1, unit: "", sum: -2_000)]
    quote.total = 100_000
    var whole = WorkContract(number: 2)
    whole.take(quote)
    whole.add(quote.forgotten, grows: true)
    check(whole.materials == .included && whole.price == 114_000 && whole.works.count == 4 && whole.works.allSatisfy { $0.price == nil }, "общая цена: \(whole.price)")
    // Договорились о своей сумме — дописанная работа её не меняет.
    whole.price = 90_000
    whole.add([("Плинтус", 9_000)])
    check(whole.price == 90_000 && whole.works.count == 5, "свою цену не трогаем")
    var book = ObjectWorks()
    book.keepContract(contract)
    var signed = WorkContract(number: 3)
    signed.master.name = "Самвел"
    signed.markSigned(on: signed.date, copy: nil)
    book.keepContract(signed)
    check(book.draft(for: " артём ")?.id == contract.id && book.draft(for: "Самвел") == nil && book.draft(for: "Игорь") == nil, "черновик этого мастера, подписанный не трогаем")
    book.keepContract(WorkContract(number: 4))
    check(book.draft(for: "Игорь")?.number == 4 && book.draft(for: "")?.number == 4, "пустой черновик подойдёт")
}

// MARK: Пункты обычными словами

do {
    var talk = WorkContract.sample(now: now, calendar: utc, dayOff: dayOff)
    talk.extra = "Ключи отдаёт соседка"
    let page = ContractDocument.make(talk, format: russian)
    for section in page.sections {
        let numbers = section.blocks.compactMap { block -> String? in if case .clause(let number, _) = block { return number }; return nil }
        let missing = numbers.filter { section.plain[$0] == nil }
        check(missing == (section.number == 9 ? ["9.1"] : []), "у каждого общего пункта есть простые слова: \(section.title) \(missing)")
    }
    check(page.sections[6].plain["7.1"]?.contains("Опоздал на день") == true && page.sections[8].plain["9.2"]?.replacingOccurrences(of: "\u{00A0}", with: " ") == "Договорились в переписке — это считается.", "слова стоят у своих пунктов")
}

// MARK: Срок по договору

do {
    var deal = WorkContract.sample(now: now, calendar: utc, dayOff: dayOff)
    deal.masterID = UUID(); deal.finish = now; deal.price = 100_000; deal.penaltyPercent = 1; deal.penaltyCap = 5
    var works = ObjectWorks()
    var tile = WorkItem(title: "Плитка", start: now - 9 * 86_400, end: now, status: .inProgress, progress: 0.6, assigneeID: deal.masterID)
    works.schedule = [tile]
    check(deal.watch(works, now: now, calendar: utc) == nil, "не подписан — не следим")
    deal.markSigned(on: now - 9 * 86_400, copy: nil, now: now)
    check(deal.watch(works, now: now, calendar: utc) == .init(left: 0, progress: 0.6, penalty: 0, capped: false), "срок сегодня")
    check(deal.watch(works, now: now + 3 * 86_400, calendar: utc)?.penalty == 3000, "три дня опоздания")
    check(deal.watch(works, now: now + 30 * 86_400, calendar: utc) == .init(left: -30, progress: 0.6, penalty: 5000, capped: true), "дальше предела неустойка не растёт")
    check(deal.watch(works, now: now - 10 * 86_400, calendar: utc) == nil, "до срока далеко")
    tile.status = .done; works.schedule = [tile]
    check(deal.watch(works, now: now + 3 * 86_400, calendar: utc) == nil, "всё сделано — вопросов нет")
    deal.held = 3000
    deal.extend(by: 3, now: now + 5 * 86_400, calendar: utc)
    check(deal.held == nil && deal.deadline == utc.startOfDay(for: now + 8 * 86_400) && deal.finish == now, "продлили — от сегодняшнего дня, сам документ прежний")
    let back = try! JSONDecoder().decode(WorkContract.self, from: JSONEncoder().encode(deal))
    check(back.deadline == deal.deadline && deal.copy(number: 9, now: now).extended == nil, "новый срок хранится, в копию не идёт")
}

// MARK: Чужой договор

do {
    let bad = ContractCheck("""
    ДОГОВОР ПОДРЯДА № 7
    Иванов И. И., далее Подрядчик, и Петров П. П., далее Заказчик, заключили договор о следующем.
    1.1. Подрядчик выполняет ремонт квартиры по списку работ.
    2.1. Стоимость работ ориентировочная и может быть увели-
    чена Подрядчиком в ходе ремонта.
    2.2. Заказчик вносит аванс в размере 70 (семьдесят) процентов до начала работ. Аванс не возвращается.
    3.1. Дополнительные работы, выполненные Подрядчиком, оплачиваются Заказчиком в полном объёме.
    4.1. Если Заказчик не подписал акт в течение 2 дней, работы считаются принятыми.
    5.1. За просрочку оплаты Заказчик уплачивает пени 1 % в день.
    6.1. Гарантия на работы составляет 3 месяца.
    """.components(separatedBy: "\n"))
    let risks = Set(bad.findings.map(\.risk))
    check(bad.isContract && risks == [.advance, .advanceLost, .priceMoves, .noDeadline, .shortWarranty, .extraPaid, .silentAccept, .ownerPenalty], "опасные места: \(risks)")
    check(bad.findings.first?.risk == .advance && bad.findings.first?.value == "70 %" && bad.findings.last?.risk == .shortWarranty, "самое дорогое — первым")
    check(bad.clauses.contains { $0.hasPrefix("2.1.") && $0.contains("увеличена") }, "перенос склеен")
    check(bad.risks(of: bad.findings[0].clause!).map(\.risk).contains(.advanceLost), "два места в одном пункте")
    check(bad.letter { $0 }.contains("8. "), "письмо — по пунктам")
    // Обычные пункты — не опасные: доля остатка, приёмка по акту, цена по соглашению, гарантия во втором пункте, «виновная сторона».
    func read(_ clauses: [String]) -> ContractCheck {
        ContractCheck(["ДОГОВОР ПОДРЯДА № 8", "Иванов И. И., далее Подрядчик, и Петров П. П., далее Заказчик, заключили договор на ремонт квартиры о следующем.",
                       "1.1. Подрядчик выполняет работы с 10.01.2027 по 20.03.2027, по этапам и по актам, из материалов Заказчика."] + clauses)
    }
    let fair = read(["2.1. Аванс 30 % до начала работ, оставшиеся 70 % — после подписания акта.", "2.2. Цена может быть изменена по соглашению сторон.",
                     "3.1. Работы считаются принятыми с момента подписания акта.", "4.1. Подрядчик гарантирует качество работ и материалов.",
                     "4.2. Гарантийный срок — 24 (двадцать четыре) месяца. В гарантийный период недостатки исправляют в течение 5 дней.",
                     "5.1. За просрочку виновная сторона уплачивает неустойку 0,1 % в день."])
    check(fair.isContract && fair.findings.isEmpty, "обычные пункты: \(fair.findings)")
    for (clause, share) in [("Предоплата — 50 % стоимости.", "50 %"), ("40 % до начала работ, 60 % по окончании.", "40 %"), ("Аванс 100 000 руб., что составляет 70 % цены.", "70 %"), ("Аванс 210 000 (двести десять тысяч) рублей, что составляет 70 % цены.", "70 %"), ("Аванс 100 000 руб. (70 %).", "70 %"), ("Аванс 20 %, затем 80 % по акту.", ""),
                            ("30 % до начала работ, 40 % после черновых, 30 % в конце.", ""), ("100 % оплата после подписания акта.", ""), ("Полная предоплата.", "100 %")] {
        let found = read(["2.1. " + clause]).findings.first { $0.risk == .advance }?.value ?? ""
        check(found == share, "\(clause) — \(found)")
    }
    for (clause, isBad) in [("Работы считаются принятыми после подписания акта.", false), ("Без подписанного акта работы не считаются принятыми.", false), ("Если акт не подписан, работы не считаются принятыми.", false),
                            ("При отсутствии мотивированного отказа в течение 5 дней работы считаются принятыми.", true), ("Работы считаются принятыми, если Заказчик в течение 3 дней не направил замечания.", true),
                            ("Если в течение 3 дней возражений не поступило, работы считаются принятыми.", true), ("По истечении 5 дней работы считаются принятыми.", true), ("В случае неподписания акта результат считается принятым.", true)] {
        check(read(["3.1. " + clause]).findings.contains { $0.risk == .silentAccept } == isBad, clause)
    }
    let brief = read(["4.1. Подрядчик гарантирует качество.", "4.2. Гарантийный срок 6 месяцев."])
    check(brief.findings.contains { $0.risk == .shortWarranty && $0.clause == brief.clauses.count - 1 }, "короткая гарантия — и во втором пункте: \(brief.findings)")
    check(read(["4.1. Гарантийный ремонт — в течение 5 дней."]).findings.allSatisfy { ![.shortWarranty, .noWarranty].contains($0.risk) }, "срок ремонта — не срок гарантии")
    let own = ContractDocument.make(.sample(now: now, calendar: utc, dayOff: dayOff), format: russian)
    let good = ContractCheck([own.title, own.preamble] + own.sections.flatMap { section in section.blocks.flatMap { block -> [String] in
        switch block { case .clause(let n, let t): return [n + ". " + t]; case .table(let t): return t.rows.map { $0.joined(separator: " ") } } } })
    check(good.isContract && good.findings.isEmpty, "наш собственный договор — без опасных мест: \(good.findings)")
    check(!ContractCheck(["Молоко 2 л", "Хлеб"]).isContract, "чек — не договор")
}

print("WorkContract tests passed: \(passed)")

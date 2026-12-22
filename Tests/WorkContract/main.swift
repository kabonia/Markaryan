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

// Другой мастер: его работы — пока список не правили сами.
draft = WorkContract.draft(number: 1, master: oleg, from: bare, now: now, calendar: utc, dayOff: dayOff)
check(draft.works.map(\.title) == ["Плитка на стены"], "плиточнику из сметы — плитка")
draft.fill(for: ContractMaster(name: "Света", trades: ["electrician"]), from: bare, now: now, calendar: utc, dayOff: dayOff)
check(draft.works.map(\.title) == ["Электроточка под ключ"], "сменили мастера — работы его")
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
check(book.contracts[0].state == .sent && book.contracts[0].sentAt == now + day && !life.needsResending, "отправлен")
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
check(WorkContract.State.allCases.map(\.title) == ["черновик", "отправлен", "подписан"], "слова состояний")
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
check(ContractFiles.papers(id(1)).isEmpty, "личного ещё нет")
check(ContractFiles.save(papers, for: id(1)) && ContractFiles.papers(id(1)) == papers, "записали и прочитали")
let shared = String(decoding: try! JSONEncoder().encode(mine), as: UTF8.self)
check(!shared.contains("4500") && !shared.contains("000-00-00") && shared.contains("Петров"), "в записи объекта ни паспорта, ни телефона мастера")
let paper = WorkContract.SignedCopy(id: id(31), pages: 2, addedAt: now)
var withCopy = full
withCopy.signedCopy = paper
check(ContractFiles.signedURL(withCopy) == nil, "копию приложили на другом телефоне")
check(ContractFiles.keepSigned(Data("pdf".utf8), copy: paper, for: id(1)) && ContractFiles.signedURL(withCopy) != nil, "копия на месте")
let newer = WorkContract.SignedCopy(id: id(32), pages: 1, addedAt: now)
_ = ContractFiles.keepSigned(Data("new".utf8), copy: newer, for: id(1))
ContractFiles.dropSigned(of: id(1), except: newer)
check(ContractFiles.signedURL(withCopy) == nil && ContractFiles.papers(id(1)) == papers, "прежняя копия ушла, паспорт остался")
withCopy.signedCopy = newer
var twin = withCopy
twin.id = id(3)
ContractFiles.carry(from: [withCopy], to: [twin])
check(ContractFiles.papers(id(3)) == papers && ContractFiles.signedURL(twin) != nil, "копия объекта: личное и бумага — к новому номеру")
ContractFiles.sweep(keeping: [id(3)])
check(ContractFiles.papers(id(1)).isEmpty && !ContractFiles.papers(id(3)).isEmpty, "папки удалённых договоров убраны")
ContractFiles.save(ContractPapers(), for: id(3))
check(ContractFiles.papers(id(3)).isEmpty && ContractFiles.signedURL(twin) != nil, "паспорт стёрли — файла нет, бумага на месте")
ContractFiles.remove(id(3))
check(ContractFiles.signedURL(twin) == nil, "удалили договор — и всё его")
check(try! JSONDecoder().decode(ContractPapers.self, from: Data(#"{"owner":{"number":7},"x":1}"#.utf8)).isEmpty, "испорченный файл личного — пусто, а не ошибка")
try? FileManager.default.removeItem(at: ContractFiles.root)

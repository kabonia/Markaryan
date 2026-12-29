import Foundation

// «Сравнить магазины»: магазин по адресу и имени, фасовки, чеки, один магазин и несколько, порог поездки, устаревшие и
// сомнительные цены, ответ сервера, «Купить здесь» с «Отменить», два телефона. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double?, _ b: Double, _ name: String, _ tolerance: Double = 0.01) { check(a.map { abs($0 - b) <= tolerance } ?? false, "\(name): \(String(describing: a)) ≠ \(b)") }

let now = Date(timeIntervalSince1970: 1_800_000_000)
func days(_ n: Double) -> Date { now.addingTimeInterval(-n * 86_400) }
let lemana = Shop(id: "lemanapro", title: "Лемана ПРО"), petrovich = Shop(id: "petrovich", title: "Петрович"), saturn = Shop(id: "saturn", title: "Сатурн")
let city = "Краснодар"

/// Список: у каждой позиции — количество, единица и упаковка.
func makeList(_ lines: [(String, Double, String, String?)], reserve: Double = 0) -> ShoppingList {
    var list = ShoppingList(projectKey: "p", title: "Квартира", reservePercent: reserve, now: now)
    list.merge(lines.map { ShoppingSourceLine(name: $0.0, quantity: $0.1, unit: $0.2, pack: $0.3) }, from: ShoppingImportSource(key: "s", title: "Ванная"), now: now)
    return list
}
extension ShoppingList {
    func named(_ prefix: String) -> ShoppingItem { items.first { $0.name.hasPrefix(prefix) }! }
    mutating func price(_ item: String, _ shop: Shop, _ price: Double, size: Double = 1, source: ShopPrice.Source = .search, seen: Date = now, in place: String? = city) {
        shops.put(ShopPrice(item: named(item).key, shop: shop, price: price, size: size, source: source, seen: seen, city: source == .search ? place : nil))
    }
    func table(money: ObjectMoney = ObjectMoney(), city place: String? = city) -> ShopTable { ShopTable.make(self, money: money, city: place, now: now) }
}
extension ShopTable {
    func row(_ prefix: String) -> Row { rows.first { $0.need.name.hasPrefix(prefix) }! }
}

// 1. Магазин по адресу и имени.
check(ShopNames.shop("", url: "https://krasnodar.lemanapro.ru/catalogue/gruntovki/") == lemana, "городской адрес сети")
check(ShopNames.shop("Леруа Мерлен (Краснодар)")?.id == "lemanapro", "прежнее имя сети")
check(ShopNames.shop("ООО «Леруа Мерлен Восток»")?.id == "lemanapro", "имя с чека")
check(ShopNames.shop("ОБИ")?.id == "domlenta" && ShopNames.shop("Оби‑текстиль")?.id != "domlenta", "короткое имя — только целиком")
check(ShopNames.shop("", url: "https://market.yandex.ru/product/1")?.id == "yandexmarket", "маркет — магазин")
check(ShopNames.shop("", url: "https://yandex.ru/search/?text=клей") == nil, "поисковик — не магазин")
check(ShopNames.shop("Строй-С", url: "https://www.ugstroys.ru/catalog/") == Shop(id: "ugstroys.ru", title: "Строй-С"), "местный магазин — по сайту")
check(ShopNames.shop("Тессер", url: "https://krd.tesser.ru/x")?.id == "tesser.ru", "город в начале адреса не делает магазин другим")
check(ShopNames.shop("А", url: "https://shop1.satom.ru/x")?.id != ShopNames.shop("Б", url: "https://shop2.satom.ru/x")?.id, "на площадке у продавцов свои адреса")
check(ShopNames.shop("строй с", known: [Shop(id: "ugstroys.ru", title: "Строй-С")])?.id == "ugstroys.ru", "вписанное имя находит известный магазин")
check(ShopNames.shop("  ") == nil, "пустое имя — не магазин")
check(ShopNames.site("https://user@www.Petrovich.ru:443/a?b") == "www.petrovich.ru" || ShopNames.site("https://www.Petrovich.ru:443/a?b") == "petrovich.ru", "адрес без лишнего")
check(ShopNames.siteToAsk(lemana) == "lemanapro.ru" && ShopNames.siteToAsk(Shop(id: "ugstroys.ru", title: "")) == "ugstroys.ru", "сайт для поиска")
check(ShopNames.siteToAsk(Shop(id: "рынок у дома", title: "Рынок у дома")) == nil, "у рынка сайта нет")

// 2. Книга цен.
do {
    var book = ShopPriceBook()
    let key = "клей|кг"
    book.put(ShopPrice(item: key, shop: lemana, price: 500, size: 25, source: .search, seen: days(3), city: city))
    book.put(ShopPrice(item: key, shop: lemana, price: 480, size: 25, source: .search, seen: days(1), city: city))
    book.put(ShopPrice(item: key, shop: lemana, price: 999, size: 25, source: .search, seen: days(9), city: city))
    check(book.prices.count == 1 && book.prices[0].price == 480, "новая цена заменяет, старая — нет")
    book.put(ShopPrice(item: key, shop: petrovich, price: .infinity, source: .own, seen: now))
    book.put(ShopPrice(item: key, shop: petrovich, price: 10, size: 0, source: .own, seen: now))
    check(book.prices.count == 1, "не деньги не записываем")
    let other = book
    let gone = book.remove(book.prices[0].id, now: now)
    check(book.prices.isEmpty && ShopPriceBook.merged(other, book, now: now).prices.isEmpty, "убранное не возвращается со второго телефона")
    var back = book
    back.restore(gone!, now: now)
    check(back.prices.count == 1 && ShopPriceBook.merged(book, back, now: now).prices.count == 1, "«Отменить» новее удаления")
    book.setDelivery(990, shop: "lemanapro", now: days(1))
    var later = book
    later.setDelivery(nil, shop: "lemanapro", now: now)
    check(book.deliveryPrice("lemanapro") == 990 && ShopPriceBook.merged(book, later, now: now).deliveryPrice("lemanapro") == nil, "доставку убрали позже — её нет")
    var a = back, b = other
    a.put(ShopPrice(item: "грунт|л", shop: saturn, price: 100, source: .own, seen: now))
    b.put(ShopPrice(item: "грунт|л", shop: petrovich, price: 90, source: .search, seen: days(2), city: city))
    b.mark(["грунт|л"], city: city, now: days(2))
    let one = ShopPriceBook.merged(a, b, now: now), two = ShopPriceBook.merged(b, a, now: now)
    check(one == two && one.prices.count == 3 && one.searched.count == 1, "два телефона сходятся на одном")
    let data = try! JSONEncoder().encode(one)
    check(try! JSONDecoder().decode(ShopPriceBook.self, from: data) == one, "сохранили и прочитали")
    var json = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    var list = json["prices"] as! [Any]
    list.insert(["item": "x"], at: 0)
    json["prices"] = list
    json["delivery"] = "?"
    let hurt = try! JSONDecoder().decode(ShopPriceBook.self, from: JSONSerialization.data(withJSONObject: json))
    check(hurt.prices.count == 3 && hurt.delivery.isEmpty, "одна испорченная цена не уносит остальные")
    var copy = one
    copy.renameItems { $0.replacingOccurrences(of: "грунт", with: "копия") }
    check(copy.prices.filter { $0.item == "копия|л" }.count == 2 && copy.searched["копия|л"] != nil, "копия объекта: ключи комнат новые")
    var old = one
    old.put(ShopPrice(item: "a|шт", shop: lemana, price: 1, source: .search, seen: days(200), city: city))
    old.tidy(now: now)
    check(old.prices.count == 3, "полугодовалое найденное уходит")
}

// 3. Сколько ещё нужно.
do {
    var list = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг"), ("Кабель ВВГнг 3×2,5", 45, "м", nil), ("Розетка", 6, "шт", nil)], reserve: 10)
    near(ShopNeed(list.named("Плиточный"), reserve: list.reserve)?.amount, 129.8, "клей с запасом, без округления до мешков")
    let glue = list.named("Плиточный").id
    var item = list.item(glue)!
    item.manualCount = 5
    item.boughtCount = 2
    list.update(item, now: now)
    near(ShopNeed(list.item(glue)!, reserve: list.reserve)?.amount, 75, "заданное руками минус купленное")
    list.setStatus(.bought, of: glue, now: now)
    check(ShopNeed(list.item(glue)!, reserve: 0) == nil, "купленное не сравниваем")
    check(list.table().rows.count == 2, "в таблице — только то, что ещё купить")
    var packs = ShoppingItem(key: "k", name: "Сетка", unit: "м²", quantity: 30, fixedPacks: 3, packLabel: "рулон", stage: .rough, section: .building)
    let need = ShopNeed(packs, reserve: 0)!
    check(need.unit == "уп" && need.amount == 3, "упаковка без размера — считаем упаковками")
    near(need.offer(ShopPrice(item: "k", shop: lemana, price: 500, size: 25, source: .own, seen: now), now: now).total, 1500, "размер к ней не относится")
    packs.boughtCount = 3
    check(ShopNeed(packs, reserve: 0) == nil, "хватает — покупать нечего")
}

// 4. Фасовки приводим к тому, что придётся купить.
do {
    let list = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг"), ("Кабель ВВГнг 3×2,5", 45, "м", nil), ("Розетка", 6, "шт", nil)])
    func offer(_ name: String, _ price: Double, _ size: Double) -> ShopOffer {
        ShopNeed(list.named(name), reserve: 0)!.offer(ShopPrice(item: "k", shop: lemana, price: price, size: size, source: .own, seen: now), now: now)
    }
    let small = offer("Плиточный", 489, 25), big = offer("Плиточный", 560, 30)
    check(small.count == 5 && small.total == 2445, "5 мешков по 25 кг")
    check(big.count == 4 && big.total == 2240 && big.package?.size == 30 && big.package?.kind == .bag, "4 мешка по 30 кг — и это дешевле")
    let loose = offer("Плиточный", 20, 1)
    check(loose.count == 5 && loose.each == 500 && loose.package?.size == 25, "цена за килограмм: продают всё равно мешком")
    let coil = offer("Кабель", 8_900, 100), metre = offer("Кабель", 98, 1)
    check(coil.count == 1 && coil.total == 8_900 && coil.package?.kind == .coil, "бухта 100 м — целиком")
    check(metre.package == nil && metre.total == 98 * 45, "кабель на отрез")
    check(offer("Розетка", 340, 1).total == 2040 && offer("Розетка", 1_500, 5).count == 2, "штуки и упаковка по 5")
    let past = ShopNeed(list.named("Розетка"), reserve: 0)!.offer(ShopPrice(item: "k", shop: lemana, price: 1, source: .own, seen: days(15)), now: now)
    check(!small.stale && past.stale, "15 дней — «проверьте»")
    check(ShopHistory.packSize(in: "Клей Ceresit CM 11, 25кг", unit: "кг") == 25, "фасовка из названия")
    check(ShopHistory.packSize(in: "Краска 2,5 л белая", unit: "л") == 2.5 && ShopHistory.packSize(in: "Профиль 3000 мм", unit: "м") == nil, "литры и не миллиметры")
    check(ShopHistory.packSize(in: "Плитка 1.44 м2", unit: "м²") == 1.44 && ShopHistory.packSize(in: "Кабель 100 м", unit: "м") == 100, "метры и квадратные метры")
}

// 5. Сомнительные цены и какая цена магазина в силе.
do {
    var list = makeList([("Кабель ВВГнг 3×2,5", 45, "м", nil)])
    list.price("Кабель", lemana, 98)
    list.price("Кабель", petrovich, 104)
    list.price("Кабель", saturn, 8_900)
    var row = list.table().row("Кабель")
    check(row.offers.last?.shop == saturn && row.offers.last?.odd == true && row.shops == 2, "цена бухты вместо метра в сравнение не идёт")
    check(row.offer(in: "saturn") == nil && row.best?.shop == lemana, "лучшая — из тех, кому верим")
    list = makeList([("Кабель ВВГнг 3×2,5", 45, "м", nil)])
    list.price("Кабель", lemana, 98)
    list.price("Кабель", saturn, 8_900)
    check(list.table().row("Кабель").best == nil, "две цены, одна ошибочна — не советуем ни одну")
    list.price("Кабель", petrovich, 100, source: .own)
    row = list.table().row("Кабель")
    check(row.shops == 2 && row.offer(in: "saturn") == nil, "своя цена помогла узнать ошибку")

    list = makeList([("Розетка", 6, "шт", nil)])
    list.price("Розетка", lemana, 300, seen: days(1))
    list.price("Розетка", lemana, 350, source: .own, seen: days(5))
    check(list.table().row("Розетка").best?.price.price == 350, "свежая своя важнее найденной")
    var stale = makeList([("Розетка", 6, "шт", nil)])
    stale.price("Розетка", lemana, 360, source: .own, seen: days(20))
    stale.price("Розетка", lemana, 300, seen: days(1))
    check(stale.table().row("Розетка").best?.price.price == 300, "своей три недели — берём свежую найденную")
    check(stale.table(city: "Омск").row("Розетка").best?.price.price == 360, "найденное в другом городе не считается, своё — остаётся")
    check(stale.table(city: nil).row("Розетка").best?.price.source == .own, "город не выбран — только свои цены")

    // Сканеру, «Вы рядом» и заменам — те же цены, что в таблице: не чужого города, не старые и не за килограмм вместо мешка.
    var glue = makeList([("Плиточный клей", 250, "кг", "мешок 25 кг")])
    glue.items[0].plannedPrice = 500
    glue.price("Плиточный клей", lemana, 480, size: 25)
    glue.price("Плиточный клей", saturn, 19, size: 25)
    glue.price("Плиточный клей", petrovich, 300, size: 25, in: "Омск")
    glue.price("Плиточный клей", Shop(id: "base", title: "База"), 350, size: 25, source: .own, seen: days(40))
    check(ShopTable.trusted(glue.items[0], in: glue, city: city, now: now).map(\.price) == [480], "верим одной: \(ShopTable.trusted(glue.items[0], in: glue, city: city, now: now))")
}

// 6. Цена, которая уже стоит у позиции.
do {
    var list = makeList([("Розетка", 6, "шт", nil)])
    var item = list.named("Розетка")
    item.plannedPrice = 340
    list.update(item, now: now)
    check(list.table().row("Розетка").offers.isEmpty && list.table().row("Розетка").need.listPrice == 340, "без магазина это ориентир, а не цена магазина")
    item.storeName = "Леруа Мерлен"
    item.needAt = now
    list.update(item, now: now)
    check(list.table().row("Розетка").best?.price.source == .list && list.table().row("Розетка").best?.shop == lemana, "с магазином — его цена")
    list.price("Розетка", lemana, 340, seen: days(2))
    check(list.table().row("Розетка").best?.price.source == .search, "та же цена: видно, откуда она взялась")
}

// 7. Чеки объекта.
do {
    var list = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг"), ("Кабель ВВГнг 3×2,5", 45, "м", nil), ("Кабель ВВГнг 3×1,5", 30, "м", nil), ("Розетка", 6, "шт", nil)])
    let glue = list.named("Плиточный").id, socket = list.named("Розетка").id
    let receipt = ReceiptRecord(photoID: nil, total: 2445, date: days(4), storeName: "ЛЕРУА МЕРЛЕН")
    let purchase = UUID()
    var money = ObjectMoney(receipts: [receipt], spends: [SpendRecord(id: purchase, itemID: "a", amount: 2445, receiptID: receipt.id, source: .receipt)])
    list.setStatus(.bought, of: glue, now: days(4))
    list.markSpendRecorded([glue], purchase: purchase, now: days(4))
    var item = list.item(glue)!
    item.manualCount = 7
    item.status = .needed
    list.update(item, now: now)
    let row = list.table(money: money).row("Плиточный")
    check(row.best?.shop == lemana && row.best?.price.source == .receipt, "магазин — с чека")
    near(row.best?.each, 489, "весь чек — за один товар: 2445 на 5 мешков")
    check(row.best?.count == 2, "докупить — только недостающее")

    // Чек на две позиции: сошёлся со списком — цены верны, нет — не знаем.
    list.setStatus(.bought, of: socket, now: days(4))
    var plug = list.item(socket)!
    plug.plannedPrice = 300
    list.update(plug, now: now)
    list.markSpendRecorded([socket], purchase: purchase, now: days(4))
    item.plannedPrice = 489
    list.update(item, now: now)
    money.receipts[0].total = 2445 + 1800
    check(ShopHistory.read(list, money).prices.count == 2, "сумма чека сошлась с ценами списка")
    money.receipts[0].total = 9000
    check(ShopHistory.read(list, money).prices.isEmpty, "не сошлась — почём брали, не знаем")

    // Строки чека: три покупки — две узнали, третья не похожа ни на что.
    let market = ReceiptRecord(photoID: nil, total: 7000, date: days(2), storeName: "Петрович")
    money = ObjectMoney(receipts: [market])
    var lines = [ShopReceiptLine(name: "Клей плит. Ceresit CM11 25кг", count: 3, unit: "шт", sum: 1500),
                 ShopReceiptLine(name: "Кабель ВВГнг(А) 3х2,5 100 м", count: 1, sum: 5000), ShopReceiptLine(name: "Пакет майка", count: 1, sum: 8)]
    func read(_ list: ShoppingList) -> ShopHistory.Known { ShopHistory.read(list, money, lines: { $0.id == market.id ? lines : [] }) }
    let found = read(list).prices.filter { !$0.product.isEmpty }
    check(found.count == 2 && found.allSatisfy { $0.shop == petrovich && $0.seen == days(2) }, "две покупки узнали, магазин и день — с чека")
    check(found.contains { $0.item == item.key && $0.price == 500 && $0.size == 25 }, "клей по 500 за мешок")
    check(found.contains { $0.item == list.items[1].key && $0.size == 100 }, "кабель 3×2,5, а не 3×1,5")
    check(read(list).questions.isEmpty, "пакет — ничей, и спрашивать о нём нечего")
    check(ShopHistory.read(list, money).prices.allSatisfy(\.product.isEmpty), "строк в чеке нет — работаем без них")
    lines = [ShopReceiptLine(name: "Кабель ВВГнг 3х2,5", count: 45, unit: "м", sum: 4500), ShopReceiptLine(name: "Клей плиточный", count: nil, sum: 500)]
    check(read(list).prices.first { !$0.product.isEmpty }.map { $0.size == 1 && $0.price == 100 } == true, "45 м на 4 500 — по 100 за метр")
    check(read(list).prices.filter { !$0.product.isEmpty }.count == 1, "без количества почём брали, не узнать")

    // Похоже, но не наверняка — спрашиваем; «да» — цена есть, «нет» — больше не спрашиваем.
    var asked = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг"), ("Керамогранит 600×600", 5, "м²", nil), ("Смесь для пола", 10, "кг", nil), ("Смесь для стен", 10, "кг", nil)])
    lines = [ShopReceiptLine(name: "Клей монтажный 25 кг", count: 2, unit: "шт", sum: 1000)]
    var known = read(asked)
    check(known.prices.isEmpty && known.questions.count == 1 && known.questions[0].item == asked.named("Плиточный").key, "другой клей — спросим, а не подставим")
    let table = ShopTable.make(asked, money: money, city: city, now: now, lines: { _ in lines })
    check(table.questions == known.questions && table.priced.isEmpty, "вопрос — в сравнении, цены до ответа нет")
    let question = known.questions[0]
    var no = asked
    no.shops.remove(question.id, now: now)
    check(read(no).questions.isEmpty && read(no).prices.isEmpty, "«нет» — не спрашиваем снова")
    asked.shops.put(question)
    check(read(asked).questions.isEmpty && ShopTable.make(asked, money: money, city: city, now: now, lines: { _ in lines }).row("Плиточный").best?.price == question, "«да» — цена из чека")
    lines = [ShopReceiptLine(name: "Смесь сухая 25 кг", count: 1, sum: 400)]
    known = read(asked)
    check(known.prices.isEmpty && known.questions.count == 1, "похожи две — спрашиваем об одной")
    asked.shops.remove(known.questions[0].id, now: now)
    check(read(asked).questions.count == 1 && read(asked).questions[0].item != known.questions[0].item, "не эта — может, вторая")
    lines = [ShopReceiptLine(name: "Клей плиточный", count: 1, sum: 90)]
    var small = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг")])
    small.items[0].plannedPrice = 520
    check(read(small).prices.isEmpty && read(small).questions.count == 1, "90 ₽ за «мешок» — похоже на маленькую пачку: спросим")
    lines[0].sum = 480
    check(read(small).prices.first?.size == 25, "480 ₽ при 520 в списке — тот же мешок")
    check(ShopHistory.match("Краска фасадная", in: small) == .none, "чужой товар не приписываем")
    check(ShopHistory.match("Плитка настенная белая", in: small) == .none, "плитка — не плиточный клей")

    // Чека нет, но человек вписал, почём взял.
    var paid = makeList([("Розетка", 6, "шт", nil)])
    paid.setStatus(.bought, of: paid.items[0].id, now: days(1))
    paid.items[0].actualPrice = 310
    paid.items[0].storeName = "Рынок у дома"
    check(ShopHistory.read(paid, ObjectMoney()).prices.first?.source == .paid, "вписанный факт: где и почём уже брали")
    let gone = ShopHistory.read(paid, ObjectMoney()).prices[0]
    paid.shops.remove(gone.id, now: now)
    check(ShopHistory.read(paid, ObjectMoney()).prices.isEmpty, "убрали из сравнения — не возвращается")
    var again = paid
    again.items[0].boughtAt = now.addingTimeInterval(60)
    check(ShopHistory.read(again, ObjectMoney()).prices.count == 1, "купили ещё раз — цена снова есть")
    paid.shops.restore(gone, now: now)
    check(paid.shops.prices == [gone].map { price in var back = price; back.saved = paid.shops.prices[0].saved; return back }, "«Отменить» вернула")
}

// 8. Совет: один магазин и несколько, один и тот же набор.
let names = ["Плитка", "Клей", "Затирка", "Краска", "Ламинат", "Плинтус", "Розетка", "Кабель", "Смеситель", "Сифон"]
func filled(_ prices: [(Shop, [Double?])]) -> ShoppingList {
    var list = makeList(names.map { ($0, 1, "шт", nil) })
    for (shop, row) in prices { for (index, price) in row.enumerated() { if let price { list.price(names[index], shop, price) } } }
    return list
}
do {
    let list = filled([
        (lemana, [1000, 1000, 1000, 1000, 1000, 1000, 1000, 1000, nil, nil]),
        (petrovich, [1100, 1100, 1100, 1100, 1100, 1100, 1100, 700, 4000, nil]),
        (saturn, [200, nil, nil, nil, nil, nil, nil, nil, 3000, nil]),
    ])
    let table = list.table(), advice = ShopAdvice.make(table)
    check(advice.gap == nil && advice.count == 10, "данных хватает")
    check(advice.one?.shop == lemana && advice.one?.plan.items == 8, "Лемана: на общих восьми дешевле, хотя у Петровича позиций больше")
    check(advice.one?.rivals == 1 && advice.one?.common == 8, "сравнили с одним, на восьми общих")
    check(advice.one?.plan.total == 8000 && table.plan(in: "petrovich").total == 12_400, "сумма магазина — только за то, что в нём есть")
    // Сатурн: плитка и смеситель дешевле на 1 800 — больше порога; кабель у Петровича дешевле на 300 — меньше порога.
    check(advice.trip == 500, "порог поездки: \(advice.trip)")
    check(advice.many?.parts.map(\.id) == ["lemanapro", "saturn"], "ради 300 ₽ третий магазин не добавляем")
    check(advice.many?.items == 9 && advice.many?.total == 200 + 7000 + 3000 && !advice.lowest, "девять позиций из десяти")
    check(advice.same == ShopAdvice.Same(items: 8, saving: 800), "разница — на одних и тех же восьми позициях")
    check(advice.scores.map(\.id) == ["lemanapro", "petrovich", "saturn"], "сначала сравниваемые, дешёвые первыми")
    check(advice.scores[0].common == 8000 && advice.scores[1].common == 8400 && advice.scores[2].common == nil, "сумма общего набора")

    // Доставка меняет ответ.
    var far = list
    far.shops.setDelivery(1500, shop: "lemanapro", now: now)
    let paid = ShopAdvice.make(far.table())
    check(paid.one?.shop == petrovich, "с доставкой Лемана дороже")
    far.shops.setDelivery(5000, shop: "saturn", now: now)
    check(ShopAdvice.make(far.table()).many?.parts.contains { $0.id == "saturn" } != true, "дорогая доставка — магазин не нужен")
}
do {
    // Всё в одном месте выгоднее: разъезжать ради 200 ₽ не советуем.
    let advice = ShopAdvice.make(filled([(lemana, Array(repeating: 1000, count: 10)), (petrovich, [900, 900] + Array(repeating: 1200, count: 8))]).table())
    check(advice.many == nil && advice.one?.shop == lemana && advice.same == nil, "один магазин — и ответ")
    // Самые низкие цены в двух магазинах.
    let split = ShopAdvice.make(filled([(lemana, Array(repeating: 1000, count: 5) + Array(repeating: 3000, count: 5)),
                                        (petrovich, Array(repeating: 3000, count: 5) + Array(repeating: 1000, count: 5))]).table())
    check(split.lowest && split.many?.total == 10_000 && split.many?.parts.count == 2, "оба нужны, и это самые низкие цены")
    check(split.same?.saving == 10_000, "сравнение с одним магазином на всём списке")
}
do {
    // Мало данных — не советуем.
    check(ShopAdvice.make(makeList([]).table()).gap == .nothingToBuy, "покупать нечего")
    check(ShopAdvice.make(filled([]).table()).gap == .noPrices, "цен нет")
    check(ShopAdvice.make(filled([(lemana, Array(repeating: 10, count: 10))]).table()).gap == .oneShop(lemana, items: 10), "один магазин сравнить не с чем")
    let few = ShopAdvice.make(filled([(lemana, [1, 2, 3, nil]), (petrovich, [2, 2, 2, 2])]).table())
    check(few.gap == .fewPrices(4) && few.scores.count == 2, "цены у четырёх из десяти: рано, но магазины видны")
    // Каждая позиция в своём магазине: один советовать нельзя, самые низкие цены — можно.
    let shops = (0..<10).map { Shop(id: "s\($0).ru", title: "Магазин \($0)") }
    let scattered = ShopAdvice.make(filled(shops.enumerated().map { index, shop in (shop, names.indices.map { $0 == index ? 2000 : nil }) }).table())
    check(scattered.gap == nil && scattered.one == nil && scattered.fullest == 1 && scattered.many?.parts.count == 10, "один магазин не советуем")
    // Полный магазин и магазины с двумя позициями: сравнивать полный не с кем.
    let alone = ShopAdvice.make(filled([(lemana, Array(repeating: 1000, count: 10)), (petrovich, [200, 200])]).table())
    check(alone.one?.shop == lemana && alone.one?.rivals == 0 && alone.many?.parts.count == 2, "почти весь список — только в одном")
}
do {
    // Одна позиция: сравнение на ней самой.
    var list = makeList([("Унитаз", 1, "шт", nil)])
    list.price("Унитаз", lemana, 12_000)
    list.price("Унитаз", petrovich, 11_000)
    let advice = ShopAdvice.make(list.table())
    check(advice.one?.shop == petrovich && advice.many == nil && advice.one?.common == 1, "одна позиция — самый дешёвый магазин")
}

// 9. Набор магазинов не хуже перебора.
do {
    var seed: UInt64 = 42
    func random(_ n: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int((seed >> 33) % UInt64(n)) }
    for round in 0..<300 {
        let shops = 2 + random(6), items = 1 + random(12)
        let costs = (0..<items).map { _ -> [Double] in
            var row = (0..<shops).map { _ in random(4) == 0 ? Double.infinity : Double(100 + random(3000)) }
            if row.allSatisfy(\.isInfinite) { row[random(shops)] = 500 }
            return row
        }
        let chooser = ShopChooser(costs: costs, fee: (0..<shops).map { _ in Double(100 + random(900)) })
        let least = (1..<(1 << shops)).map { mask in chooser.price(Set((0..<shops).filter { mask >> $0 & 1 == 1 })) }.min()!
        let found = chooser.price(chooser.solve())
        check(found <= least + 0.51, "набор \(round): \(found) против \(least)")
    }
}

// 10. «Купить здесь», «Разложить по магазинам» и «Отменить».
do {
    var list = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг"), ("Розетка", 6, "шт", nil), ("Затирка", 3, "шт", nil)])
    list.price("Плиточный", lemana, 560, size: 30)
    list.price("Плиточный", petrovich, 600, size: 25)
    list.price("Розетка", lemana, 300)
    list.price("Затирка", petrovich, 900)
    list.items[1].article = "123"
    list.items[1].storeName = "Петрович"
    list.items[0].manualCount = 5
    let before = list, table = list.table()
    let plan = table.plan(in: "lemanapro")
    check(!list.isChosen(plan), "ещё не разложено")
    let undo = list.choose(plan.picks, now: now)
    let glue = list.named("Плиточный"), socket = list.named("Розетка")
    check(undo.count == 2 && list.named("Затирка").storeName == nil, "чего в магазине нет, не трогаем")
    check(glue.storeName == "Лемана ПРО" && glue.plannedPrice == 560 && glue.package?.size == 30, "магазин, цена и его фасовка")
    near(glue.manualCount, 5, "5 мешков по 25 кг — это 125 кг: 5 мешков по 30")
    near(glue.plannedTotal(), plan.picks[glue.id]!.total, "сумма списка — та же, что в сравнении")
    check(socket.article == nil && socket.storeName == "Лемана ПРО", "артикул прежнего магазина не остаётся")
    check(list.isChosen(plan) && list.isChosen(list.table().plan(in: "lemanapro")), "разложено — и после пересчёта тоже")
    list.items[1].plannedPrice = 280
    list.undo(undo, now: now)
    check(list.items[0] == before.items[0], "«Отменить» вернула всё")
    check(list.items[1].storeName == "Петрович" && list.items[1].plannedPrice == 280, "поправленное после — осталось")

    // Часть уже куплена: «Потрачено» не меняется.
    var partly = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг")])
    partly.items[0].plannedPrice = 520
    partly.items[0].boughtCount = 2
    partly.price("Плиточный", lemana, 560, size: 30)
    let spent = partly.totals().spent
    partly.choose(partly.table().plan(in: "lemanapro").picks, now: now)
    near(partly.totals().spent, spent, "купленное раньше не подешевело")
    check(partly.items[0].package?.size == 25 && partly.items[0].actualPrice == 520, "фасовка купленного прежняя")
    near(partly.items[0].plannedPrice, 560.0 / 30 * 25, "новая цена — в пересчёте на неё")
    check(partly.isChosen(partly.table().plan(in: "lemanapro")), "выбор виден")
    let data = try! JSONEncoder().encode(partly)
    check(try! JSONDecoder().decode(ShoppingList.self, from: data) == partly, "и после записи в файл")

    // Начали в Петровиче, остальное берём в Лемане: 520 ₽ остаются ценой Петровича.
    var moved = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг")])
    moved.items[0].storeName = "Петрович"
    moved.items[0].actualPrice = 520
    moved.items[0].boughtCount = 2
    moved.items[0].boughtAt = days(2)
    moved.price("Плиточный", lemana, 560, size: 30)
    check(moved.table().row("Плиточный").offer(in: "petrovich")?.price.source == .paid, "где уже брали — видно")
    moved.choose(moved.table().plan(in: "lemanapro").picks, now: now)
    let offers = moved.table().row("Плиточный").offers
    check(offers.count == 2 && offers.first { $0.shop == petrovich }?.price.price == 520 && offers.first { $0.shop == lemana }?.price.price == 560, "прежняя цена — за прежним магазином")
    check(moved.isChosen(moved.table().plan(in: "lemanapro")), "и выбор виден")
}

// 11. Запрос и ответ сервера.
do {
    let list = makeList([("Керамогранит 600×600 — пол", 5.6, "м²", "коробка 1,44 м²"), ("Плиточный клей", 118, "кг", "мешок 25 кг"), ("Кабель (силовой)", 45, "м", nil)])
    let table = list.table(), asks = ShopAsk.all(table.toFind.map(\.need))
    check(Set(asks.map(\.name)) == ["Керамогранит 600×600", "Плиточный клей", "Кабель"], "название без поверхности и скобок")
    let glue = asks.first { $0.name == "Плиточный клей" }!, cable = asks.first { $0.name == "Кабель" }!
    check(glue.pack == "мешок 25 кг" && glue.unit == "кг" && glue.quantity == 118, "упаковка, единица, количество")
    check(asks.first { $0.name.hasPrefix("Керам") }!.pack == "коробка 1.44 м²", "число — с точкой")
    check(glue.body["keys"] == nil && glue.body["kind"] as? String == "material", "ключ позиции на сервер не уходит")
    // Одна плитка на полу и на стенах — один поиск, цена — обеим.
    let tiles = makeList([("Керамогранит 600×600 — пол", 5.6, "м²", "коробка 1,44 м²"), ("Керамогранит 600×600 — стены", 20, "м²", "коробка 1,44 м²")])
    let both = ShopAsk.all(tiles.table().toFind.map(\.need))
    check(both.count == 1 && both[0].keys.count == 2 && both[0].quantity == 25.6, "одинаковое ищем один раз")

    let fresh = """
    {"city":"Краснодар","items":[{"name":"Плиточный клей","unit":"кг","typical":24,"sources":[
      {"title":"Ceresit CM 11, 25 кг","shop":"Леруа Мерлен","url":"https://krasnodar.lemanapro.ru/p/1","price":19.56,"pagePrice":489,"size":25},
      {"title":"Старатели, 30 кг","shop":"Лемана ПРО","url":"https://lemanapro.ru/p/2","price":18.67,"pagePrice":560,"size":30,"analog":true},
      {"title":"Клей","shop":"Строй-С","url":"https://ugstroys.ru/k","price":0},
      {"title":"Клей","shop":"Строй-С","url":"https://ugstroys.ru/k","price":"??"},
      {"title":"Клей","url":"https://yandex.ru/search","price":15}]}]}
    """
    let answer = try! JSONDecoder().decode(ShopSearchAnswer.self, from: Data(fresh.utf8))
    let answered = answer.found(for: [glue], city: city, now: now), found = answered.prices
    check(answered.searched == glue.keys && answered.skipped == 0, "позицию проверили")
    check(found.count == 1 && found[0].price == 560 && found[0].size == 30 && found[0].analog && found[0].shop == lemana, "у магазина — одна цена, самая выгодная за килограмм")
    let old = """
    {"items":[{"name":"Кабель","sources":[{"title":"Кабель ВВГнг","url":"https://kabel23.ru/p","price":65.86}]},{"name":"Плиточный клей","missing":true}]}
    """
    let earlier = try! JSONDecoder().decode(ShopSearchAnswer.self, from: Data(old.utf8))
    let result = earlier.found(for: [cable, glue], city: city, now: now), right = result.prices
    check(right.count == 1 && right[0].shop.id == "kabel23.ru" && right[0].size == 1 && right[0].item == cable.keys[0], "прежний сервер: ссылка и цена за единицу")
    check(result.searched.count == 2 && result.skipped == 0 && right[0].seen == now, "не нашлось — тоже ответ")
    check(earlier.found(for: [glue, cable, cable], city: city, now: now).prices.allSatisfy { $0.item == cable.keys[0] }, "порядок сбился — ищем по названию")
    // Цена из памяти сервера — с её датой; до второй позиции поиск не дошёл — она остаётся «ещё не искали».
    let partly = """
    {"items":[{"name":"Кабель","at":"\(ISO8601DateFormatter().string(from: days(5)))","sources":[{"shop":"Сатурн","url":"https://saturn.net/k","price":98,"pagePrice":98,"size":1}]},
      {"name":"Плиточный клей","missing":true,"failed":true}]}
    """
    let some = try! JSONDecoder().decode(ShopSearchAnswer.self, from: Data(partly.utf8)).found(for: [cable, glue], city: city, now: now)
    check(some.prices.first?.seen == days(5) && some.prices.first?.saved == now, "когда нашли — видно")
    check(some.searched == cable.keys && some.skipped == 1, "до чего не дошли, поищем ещё раз")
}

// 12. Что ещё искать.
do {
    var list = makeList([("Розетка", 6, "шт", nil), ("Клей", 1, "шт", nil), ("Краска", 1, "шт", nil)])
    check(list.table().toFind.count == 3 && list.table().withoutPrice.count == 3, "не искали ни одной")
    list.price("Розетка", lemana, 300, source: .own)
    list.price("Клей", lemana, 300, source: .own)
    list.price("Клей", petrovich, 310, source: .own)
    check(list.table().toFind.count == 2 && list.table().withoutPrice.count == 1, "два магазина уже есть — искать не нужно")
    list.shops.mark([list.named("Краска").key, list.named("Розетка").key], city: city, now: days(3))
    check(list.table().toFind.isEmpty && list.table().withoutPrice.count == 1, "искали и не нашли — второй раз не предлагаем")
    check(list.table(city: "Омск").toFind.count == 2, "в другом городе ещё не искали")
    check(list.table().toRefresh(now: now).isEmpty, "три дня — свежо")
    let later = now.addingTimeInterval(15 * 86_400)
    check(ShopTable.make(list, city: city, now: later).toRefresh(now: later).count == 2, "через две недели можно обновить")
}

// 13. Цены живут в списке: файл, прежняя версия, соавтор, другой открытый экран.
do {
    var list = makeList([("Розетка", 6, "шт", nil)])
    list.price("Розетка", lemana, 300)
    let data = try! JSONEncoder().encode(list)
    check(try! JSONDecoder().decode(ShoppingList.self, from: data) == list, "список с ценами читается")
    var json = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    json["shops"] = nil
    let old = try! JSONDecoder().decode(ShoppingList.self, from: JSONSerialization.data(withJSONObject: json))
    check(old.shops.isEmpty && old.items.count == 1, "прежний файл открывается")
    check(ShoppingList.merged(local: list, remote: old, now: now)?.shops == list.shops, "соавтор на прежней версии цены не стирает")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shop-compare-\(UUID().uuidString)")
    let store = ShoppingListStore(directory: folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    try! store.save(old, now: now)
    try! store.save(list, now: now)
    var stale = old
    stale.setStatus(.inCart, of: stale.items[0].id, now: now)
    try! store.save(stale, now: now)
    check(store.load("p")?.shops.prices.count == 1 && store.load("p")?.items[0].status == .inCart, "экран со старым списком не стёр найденное")
    // Объект удалили — незаконченный поиск уходит вместе со списком, чужой остаётся.
    let mine = ShopPriceBook.ticketPrefix + "p", other = ShopPriceBook.ticketPrefix + "q", defaults = UserDefaults.standard
    for key in [mine, other] { defaults.set(Data([1]), forKey: key) }
    store.delete("p")
    check(store.load("p") == nil && defaults.data(forKey: mine) == nil && defaults.data(forKey: other) != nil, "поиск удалённого объекта не остаётся")
    defaults.removeObject(forKey: other)
}

// 14. Слова: сколько, почём, откуда; сообщение по магазинам; незаконченный поиск.
do {
    check(ShopWords.items(1) == "1 позиция" && ShopWords.items(14) == "14 позиций" && ShopWords.items(22) == "22 позиции", "позиции")
    check(ShopWords.items(14, of: 18) == "14 из 18 позиций" && ShopWords.items(1, of: 21) == "1 из 21 позиции", "из скольких")
    check(ShopWords.shops(1) == "1 магазин" && ShopWords.shops(4) == "4 магазина" && ShopWords.shops(11) == "11 магазинов", "магазины")
    var list = makeList([("Плиточный клей", 118, "кг", "мешок 25 кг"), ("Кабель ВВГнг 3×2,5", 45, "м", nil), ("Саморез", 40, "шт", nil), ("Сифон", 1, "шт", nil)])
    list.price("Плиточный", lemana, 489, size: 25)
    list.price("Кабель", petrovich, 98, source: .own)
    list.price("Саморез", petrovich, 1.2)
    list.shops.setDelivery(990, shop: "petrovich", now: now)
    let table = list.table(), glue = table.row("Плиточный"), screw = table.row("Саморез")
    // Знак ₽ не уезжает от числа на другую строку — ни у крупной суммы, ни у копеечной.
    check(ShopWords.each(glue.best!, glue.need) == "489\u{00A0}₽ за мешок 25 кг", ShopWords.each(glue.best!, glue.need))
    check(ShopWords.each(screw.best!, screw.need).replacingOccurrences(of: ".", with: ",") == "1,2\u{00A0}₽ за шт", ShopWords.each(screw.best!, screw.need))
    check(ShopWords.count(glue.best!, glue.need) == "5 мешков по 25 кг" && ShopWords.need(glue.need) == "нужно 118 кг", "сколько взять и сколько нужно")
    check(ShopWords.source(glue.best!.price).hasPrefix("с сайта, ") && ShopWords.source(table.row("Кабель").best!.price).hasPrefix("вписали вы, "), "откуда цена")
    let text = ShopWords.message(list, table, table.plan(across: ["lemanapro", "petrovich"]))
    let digits = text.filter { !$0.isWhitespace || $0 == "\n" }
    check(digits.contains("ЛеманаПРО—1позиция,2445₽") && digits.contains("Петрович—2позиции,5448₽") && digits.contains("•доставка—990₽"), text)
    check(text.contains("Без цены:\n• Сифон — нужно 1 шт") && digits.contains("Всего7893₽"), text)
    check(table.sitesToAsk == ["petrovich.ru", "lemanapro.ru"], "сначала — где позиций больше")

    var ticket = ShopTicket(city: city, asks: ShopAsk.all(table.rows.map(\.need)), at: now)
    check(ticket.key("a") == ticket.key("a") && ticket.key("a") != ticket.key("b") && ticket.key("a").count < 40, "ключ — по содержанию")
    let same = ticket.key("a")
    ticket.at = days(1)
    ticket.prefer = ["x.ru"]
    check(ticket.key("a") == same && !ticket.resumes(now: now), "завтра это уже новый поиск")
    ticket.at = now.addingTimeInterval(-600)
    check(ticket.resumes(now: now), "закрыли приложение на десять минут — продолжим")
    ticket.failed = true
    check(!ticket.resumes(now: now), "не вышло — только по кнопке")
    ticket.city = "Омск"
    check(ticket.key("a") != same, "другой город — другой поиск")
    check(try! JSONDecoder().decode(ShopTicket.self, from: JSONEncoder().encode(ticket)) == ticket, "билет переживает перезапуск")
}

// 15. Скорость: 60 позиций, 25 магазинов.
do {
    var list = makeList((0..<60).map { ("Товар\($0)", 1, "шт", nil) })
    for (index, item) in list.items.enumerated() {
        for shop in 0..<25 where (index * 7 + shop * 3) % 4 != 0 {
            list.shops.put(ShopPrice(item: item.key, shop: Shop(id: "m\(shop).ru", title: "М\(shop)"), price: Double(500 + (index * 37 + shop * 91) % 700), source: .search, seen: now, city: city))
        }
    }
    let start = Date()
    let advice = ShopAdvice.make(list.table())
    let spent = Date().timeIntervalSince(start)
    print("большой список: \(Int(spent * 1000)) мс")
    check(advice.one != nil && spent < 10, "большой список считается: \(spent)")
}

// MARK: Магазины рядом: круги вокруг объекта

do {
    let points = [(east: 0.0, north: 800.0), (2_100, 0), (0, -4_600), (-300, 0)]
    let radar = NearRadar(points: points)
    check(radar.rings == [1, 3, 6] && radar.dots.map(\.id) == [0, 1, 2, 3], "круги под самую дальнюю: \(radar.rings)")
    check(radar.dots[0].y < -0.2 && abs(radar.dots[0].x) < 0.01 && radar.dots[1].x > 0.4 && radar.dots[2].y > 0.8, "север вверху, восток справа: \(radar.dots)")
    check(abs(NearRadar.radius(1, [1, 3, 6]) - 1.0 / 3) < 0.001 && abs(NearRadar.radius(3, [1, 3, 6]) - 2.0 / 3) < 0.001 && NearRadar.radius(6, [1, 3, 6]) == 1, "круги через треть")
    let crowd = NearRadar(points: Array(repeating: (east: 900.0, north: 900.0), count: 8))
    let gaps = crowd.dots.flatMap { a in crowd.dots.filter { $0.id > a.id }.map { b in ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() } }
    check((gaps.min() ?? 0) >= 0.2 && Set(crowd.dots.map { ((($0.x * $0.x + $0.y * $0.y).squareRoot()) * 1_000).rounded() }).count == 1, "в одном торговом центре точки не слипаются, а расстояние то же: \(gaps.min() ?? 0)")
    check(NearRadar(points: []).dots.isEmpty && NearRadar(points: [(east: 90_000, north: 0)]).rings == [10, 20, 40] && NearRadar(points: [(east: 0, north: 0)]).dots[0].x > 0.1, "пусто, очень далеко и прямо у дома")
    let kazan = NearRadar.offset(from: (55.79, 49.12), to: (55.80, 49.12)), east = NearRadar.offset(from: (55.79, 49.12), to: (55.79, 49.13))
    check(abs(kazan.north - 1_113) < 2 && abs(kazan.east) < 0.1 && abs(east.east - 626) < 3, "метры на карте: \(kazan) \(east)")
}

// Дорога: круг через два магазина, цена километра, и второй магазин — только если он её окупает.
do {
    let home = ShopRoads.Point(latitude: 45.04, longitude: 38.97)
    func at(_ east: Double, _ north: Double) -> ShopRoads.Point { .init(latitude: home.latitude + north / 111.32, longitude: home.longitude + east / (111.32 * cos(home.latitude * .pi / 180))) }
    var roads = ShopRoads(home: home, shops: ["lemanapro": at(4, 0), "petrovich": at(4, 3)])
    near(roads.trip(["lemanapro"])?.km, 10.4, "туда и обратно", 0.05)
    near(roads.trip(["petrovich", "lemanapro"])?.km, 12 * 1.3, "кругом короче, чем два раза", 0.05)
    check(roads.trip(["нет такого"]) == nil && roads.trip([])?.km == 0, "филиала не нашли — не считаем")
    roads.none = ["vseinstrumenti"]
    check(roads.trip(["petrovich", "vseinstrumenti", "lemanapro"])?.order.count == 2 && roads.trip(["vseinstrumenti"])?.km == 0, "интернет‑магазин везёт сам — круг по остальным")
    var list = makeList([("Плиточный клей", 250, "кг", "мешок 25 кг"), ("Краска для стен", 30, "л", nil)])
    list.price("Плиточный клей", lemana, 500, size: 25); list.price("Плиточный клей", petrovich, 400, size: 25)
    list.price("Краска", lemana, 300); list.price("Краска", petrovich, 400)
    let free = ShopAdvice.make(list.table())
    check(free.many != nil, "без дороги выгодно ехать в оба: \(free)")
    let way = free.way(roads)!
    check(way.manyKm > way.oneKm && abs(way.net - ((free.same?.saving ?? 0) - (way.many - way.one))) < 0.01, "выгода за вычетом дороги: \(way)")
    roads.shops["lemanapro"] = at(400, 0)
    check(ShopAdvice.make(list.table(), roads: roads).many == nil, "второй магазин за 400 км дешевле не сделает")
    let lead = ShopAdvice.make(list.table(), roads: roads).lead
    check(lead.map { $0.from > 0 && $0.to >= $0.from } ?? true, "на сколько дешевле остальных")

    // «Вы рядом»: что решили купить здесь, а не решили — что нужно сейчас.
    let near = ShopNearby(id: "1", title: "Петрович на Уральской", latitude: 45, longitude: 39, shop: "petrovich")
    let words = near.words(list, week: nil, city: city, now: now, tr: { $0 })!
    check(words.title == "Вы рядом: Петрович на Уральской" && words.body.contains("Плиточный клей"), "\(words)")
    list.choose([list.named("Краска").id: list.table().row("Краска").offer(in: "petrovich")!])
    check(near.words(list, week: nil, city: city, now: now, tr: { $0 })!.body.hasPrefix("Краска для стен"), "закреплённое за магазином — первым")
    for item in list.items { list.setStatus(.bought, of: item.id) }
    check(near.words(list, week: nil, city: city, now: now, tr: { $0 }) == nil, "всё куплено — молчим")
}

print("ShopCompare: \(passed) проверок")

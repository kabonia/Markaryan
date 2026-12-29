import Foundation

// Кредиты: ответ сервера (нынешнего и прежнего), цены функций словами, наборы на «Кредитах», «перед запуском ИИ», подарок,
// итог покупки, согласие на платные вопросы Нике, запуск (цена, ключ, комната) и переводы всех этих слов.
var failures = 0
func check(_ c: Bool, _ m: String) { if !c { failures += 1; print("FAIL:", m) } }
func same<T: Equatable>(_ a: T, _ b: T, _ m: String) { check(a == b, "\(m): «\(a)» вместо «\(b)»") }
/// Каталог пишет неразрывные пробелы где как — сравниваем слова.
func plain(_ s: String?) -> String { (s ?? "nil").replacingOccurrences(of: "\u{A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ") }

func me(_ file: String, _ change: (inout [String: Any]) -> Void = { _ in }) -> BillingMe {
    var json = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/\(file).json"))) as! [String: Any]
    change(&json)
    return try! JSONDecoder().decode(BillingMe.self, from: JSONSerialization.data(withJSONObject: json))
}
let now = CreditHistoryDate.at("2026-12-22T10:00:00Z")
enum CreditHistoryDate { static func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! } }

let new = me("billing-me"), old = me("billing-me-284")

// MARK: «Сколько мне нужно»

var wish = CreditPlan { [.photoDesign: 7, .render: 4, .smeta: 12, .facade: 0][$0] }
same(wish.lines.map(\.work), [.photoDesign, .render, .smeta], "в списке только дела с ценой")
same(wish.total, 0, "пока ничего не отметили"); same(wish.share(0), 0, "и полоса пустая")
wish.add(3, to: .photoDesign); wish.add(1, to: .render); wish.add(1, to: .facade); wish.add(-1, to: .smeta)
same(wish.total, 25, "три дизайна и рендер")
same(wish.missing(120), 0, "хватает"); same(wish.missing(10), 15, "не хватает пятнадцати")
same(wish.share(100), 0.25, "четверть своих"); same(wish.share(10), 1, "больше своих — полоса полная")
wish.add(100, to: .smeta); same(wish.lines.last?.count, CreditPlan.limit, "не больше двадцати")

var prepaid = CreditPlan(me("billing-me") { $0["packs"] = ["imageEdit": 2, "smeta": 1] })
check(prepaid.isEmpty && prepaid.left(.photoDesign) == 2 && prepaid.left(.planPhoto) == 0, "купленные пакеты видны у дел, которые ими платят")
prepaid.add(1, to: .photoDesign); prepaid.add(2, to: .render)
same(prepaid.total, 4, "две картинки — из пакета, третья — кредитами")
check(!prepaid.least, "у картинок цена точная")
prepaid.add(1, to: .smeta)
check(prepaid.least && prepaid.total == 4, "смета — из пакета, а цена её всё равно «от»")

// MARK: Ответ сервера — нынешний, прежний и самый старый

same(new.question, NikaQuestions(free: 20, used: 0, left: 20, price: 1, voice: true, balance: 10), "вопросы нового сервера")
same(me("billing-me") { $0["credits"] = 3 }.questions?.balance, 3, "остаток в вопросе — нынешний, а не с прошлого ответа")
same(new.welcomeCredits, 10, "подарок")
check(old.question == nil && old.welcomeCredits == nil, "прежний сервер новых полей не присылает")
let oldUsed = me("billing-me-284") { $0["freeUsed"] = ["helper": 17] }
same(oldUsed.questions, NikaQuestions(free: 20, used: 17, left: 3, price: 1, voice: false, balance: 10), "вопросы прежнего сервера — по его полям")
let first = try! JSONDecoder().decode(BillingMe.self, from: Data(#"{"enabled":true,"code":"x","credits":3,"prices":{"json":7,"imageEdit":4,"helper":1},"products":[]}"#.utf8))
same(first.questions?.left, 20, "самый старый ответ: 20 вопросов")
same(first.price(.planPhoto), .credits(7), "самый старый ответ: цена из прайса")
same(first.price(.receipt), .free, "нет цены в прайсе — бесплатно")
let off = me("billing-me") { $0["enabled"] = false }
check(AIWork.allCases.allSatisfy { off.price($0) == .free } && off.questions == nil, "оплата выключена — всё бесплатно")
same(CreditBalance(me: nil, failed: true).text, "Баланс не загрузился", "баланс не загрузился")
same(CreditBalance(me: nil, failed: false).text, "Баланс загружается…", "баланс грузится")
same(CreditBalance(me: new, failed: true).text, "10 кредитов", "прежний баланс остаётся")

// MARK: Цены

same(new.price(.photoDesign).text, "4 кредита", "дизайн по фото")
same(new.price(.planPhoto).text, "7 кредитов", "план по фото")
if let one = new.price(.photoCount).credits {
    same(new.price(.photoCount, items: 1), .credits(one), "один снимок счёта — как без числа")
    same(new.price(.photoCount, items: 4), .credits(one * 4), "четыре снимка счёта — вчетверо")
}
same(new.price(.render), .credits(4), "рендер — один кадр, перерисовки за счёт сервера")
same(new.price(.photo360).text, "от 21 кредита", "360°: одно место — шесть картинок по точной цене")
same(new.price(.walkVideo), .atLaunch, "ролик: цена по длине")
same(new.price(.walkVideo, frames: 10), .credits(40, .upTo), "ролик: десять картинок")
same(new.price(.smeta).text, "от 9 кредитов", "смета")
same(new.price(.materialPrices).text, "до 7 кредитов", "цены на 25 позиций")
same(new.price(.materialPrices, items: 3), .credits(2, .upTo), "цены на 3 позиции")
same(new.price(.materialPrices, items: 90), .credits(11, .upTo), "больше 40 позиций за раз не ищем")
same(new.price(.quoteCheck).text, "от 5 кредитов", "проверка сметы: снимок и хотя бы одна цена")
same(new.price(.ownMaterial).text, "1 кредит", "свой материал")
same(new.price(.houseOutside).text, "7 кредитов", "дом снаружи")
same(new.price(.question), .free, "вопрос Нике, пока есть бесплатные")
let spent = me("billing-me") { $0["question"] = ["free": 20, "used": 20, "left": 0, "price": 1, "voice": true, "balance": 10] }
same(spent.price(.question).text, "1 кредит", "вопрос Нике после бесплатных")
same(old.price(.photoDesign), .credits(4), "прежний сервер — та же цена")
// Сервер до бесплатных перерисовок: запас на них — в цене рендера, но не в «Дизайне по фото».
let before = me("billing-me-284") { json in var p = json["pricing"] as! [String: Any]; p["redrawsFree"] = false; json["pricing"] = p }
same(before.price(.render).credits, 8, "рендер с запасом на перерисовку")
same(before.price(.photoDesign).credits, 4, "по фото запаса нет")
// Снимок читает своя модель: цена — инструмента, а не вида запроса.
let tools = me("billing-me") { json in
    var p = json["pricing"] as! [String: Any]
    p["photoTools"] = ["quote": [1, 1, 1, 2], "count_result": [1, 1, 1, 1], "floor_plan": [2, 2, 2, 3]]
    p["tools"] = ["yard_model": 2]
    json["pricing"] = p
}
same(tools.price(.photoCount, items: 4), .credits(4), "четыре снимка счёта — четыре запроса")
same(tools.price(.planPhoto), .credits(2), "план — один лист")
same(tools.price(.yardBuild), .credits(2), "постройка словами")
same(tools.price(.quoteCheck).credits, 2 + (tools.priceEstimateCredits(items: 1) ?? 0), "проверка сметы: до четырёх снимков и цена")
same(tools.price(.defects), new.price(.defects), "инструмента в списке нет — цена по виду")

// Пакет тратится раньше кредитов; чего не хватило — кредитами.
let packed = me("billing-me") { $0["packs"] = ["imageEdit": 3, "smeta": 1, "priceEstimateItem": 10, "json": 0] }
same(packed.price(.photoDesign), .pack(after: 2), "из пакета")
same(packed.price(.photoDesign).text, "из пакета", "из пакета — словами")
same(packed.price(.render), .pack(after: 2), "рендер из пакета")
same(packed.price(.photo360), .credits(11, .from), "три картинки из пакета, три — кредитами")
same(packed.price(.walkVideo, frames: 3), .pack(after: 0), "ролик из трёх кадров — весь из пакета")
check(packed.framesApprox(3) == nil && packed.framesApprox(9) == new.framesCredits(6)?.approx, "«≈ N» у прогулки — только за кадры сверх пакета")
same(packed.price(.smeta), .pack(after: 0), "смета из пакета")
same(packed.price(.materialPrices, items: 10), .pack(after: 0), "все цены из пакета")
same(packed.price(.materialPrices, items: 20), .credits(3, .upTo), "половина цен из пакета")
same(packed.price(.planPhoto), .credits(7), "пустой остаток — не пакет")
same(new.price(.photoDesign, items: 5), .credits(20), "пять стилей — пять картинок")
same(packed.price(.photoDesign, items: 5), .credits(8), "пять стилей, три из пакета")
same(packed.price(.photoDesign, each: 3), .pack(after: 0), "пакета хватает на все — потолок ноль кредитов")
same(packed.price(.photoDesign, each: 5), .credits(4), "не хватает — у каждой картинки свой потолок")
same(packed.price(.render, each: 4), .credits(4), "рендеры комнаты: четвёртый ракурс — кредитами")
same(off.price(.photoDesign, each: 5), .free, "оплата выключена — и по одной бесплатно")
same(PackUnit.list(packed.packs!).map(\.title), ["Смета по документам", "Цены материалов, позиций", "Рендер или дизайн по фото"], "остатки пакетов словами")
same(PackUnit.list(["нечто": 2]).map(\.left), [2], "незнакомый вид пакета не прячем")

// MARK: Перед запуском

let enough = AIGate(price: .credits(7), balance: 10)
same(enough.action, .run, "хватает")
same(enough.button(), "Сделать · 7 кредитов", "кнопка с ценой")
same(enough.note, "У вас 10 кредитов — останется 3", "сколько останется")
let short = AIGate(price: .credits(7), balance: 4)
same(short.action, .topUp(missing: 3), "не хватает")
same(short.button(), "Пополнить", "вместо главной кнопки — пополнить")
same(short.note, "У вас 4 кредита, не хватает 3", "чего не хватает")
same(AIGate(price: .credits(7), balance: 0).note, "Кредитов нет, нужно 7 кредитов", "пусто")
let offline = AIGate(price: .credits(7), balance: 10, online: false)
check(!offline.enabled && offline.note == "Нет интернета — запустите, когда связь вернётся", "нет сети — кнопка серая, причина под ней")
same(AIGate(price: .loading, balance: nil).action, .wait, "цена грузится")
same(AIGate(price: .loading, balance: nil).note, "Цена загружается…", "цена грузится — словами")
same(AIGate(price: .failed, balance: nil).button(), "Повторить", "цена не загрузилась")
same(AIGate(price: .free, balance: 10).button("Посчитать"), "Посчитать", "бесплатно — без цены на кнопке")
check(AIGate(price: .free, balance: 10).note == nil, "бесплатно — без пояснения")
same(AIGate(price: .pack(after: 0), balance: 0).button("Сделать ещё раз"), "Сделать ещё раз · из пакета", "из пакета без кредитов")
same(AIGate(price: .credits(9, .upTo), balance: 5).action, .run, "«до N»: меньшего остатка может хватить")
same(AIGate(price: .credits(9, .upTo), balance: 5).note, "У вас 5 кредитов — может не хватить", "«до N» — честно")
same(AIGate(price: .credits(9, .from), balance: 5).missing, 4, "«от N»: меньше точно не хватит")
same(AIGate(price: .credits(7), balance: nil).action, .run, "баланс не пришёл — решит сервер")

// Отказ сервера: нужно согласие на цену, не хватает кредитов, прежний текст.
let askPay = Data(#"{"error":"Бесплатные…","code":"ask_pay","price":1,"balance":50}"#.utf8), noMoney = Data(#"{"error":"x","code":"no_credits","price":7,"balance":4}"#.utf8)
same(AIPayNeeded(askPay, status: 402), AIPayNeeded(price: 1, balance: 50), "просит согласия")
check(AIPayNeeded(askPay, status: 500) == nil && AIPayNeeded(noMoney, status: 402) == nil, "другой отказ — не вопрос о согласии")
same(AIPaymentRefusal(noMoney)?.shortage, "Не хватает кредитов: нужно 7, на балансе 4.", "нехватка — числами")
check(AIPaymentRefusal(Data(#"{"error":"Недостаточно кредитов"}"#.utf8))?.shortage == nil, "прежний сервер — его текст")
check(AIPaymentRefusal(Data("<html>".utf8)) == nil, "не JSON")

// MARK: Что продаётся

let rub = Decimal.FormatStyle.Currency(code: "RUB").locale(Locale(identifier: "ru_RU")), usd = Decimal.FormatStyle.Currency(code: "USD").locale(Locale(identifier: "en_US"))
func product(_ id: String, _ price: Decimal, _ style: Decimal.FormatStyle.Currency = rub, name: String = "Товар", subscription: Bool = false) -> StorePrice {
    StorePrice(id: id, name: name, note: "описание", price: price, shown: price.formatted(style.precision(.fractionLength(0))), style: style, subscription: subscription)
}
// App Store отдаёт по возрастанию цены: пакет сметы дешевле набора — раньше он и был выбран заранее.
let store = [product("smetapro.v2.pack.smeta", 990, name: "Смета по проекту"), product("smetapro.v2.credits.500", 5490), product("smetapro.v2.credits.100", 1190)]
for (name, shelf) in [("сервер ответил", CreditShelf(items: new.products, store: store)), ("сервер молчит", CreditShelf(store: store))] {
    same(shelf.packs.map(\.credits), [100, 500], "\(name): в ряду только кредиты, от меньшего")
    same(shelf.estimate?.kind, .estimate(positions: 420, prices: 40), "\(name): пакет сметы — отдельно")
    same(shelf.suggested()?.credits, 100, "\(name): выбран малый набор")
    same(shelf.suggested(missing: 3)?.credits, 100, "\(name): не хватает трёх — малого хватит")
    same(shelf.suggested(missing: 150)?.credits, 500, "\(name): не хватает 150 — большой")
    same(shelf.suggested(missing: 9000)?.credits, 500, "\(name): больше набора нет")
    same(shelf.best?.credits, 500, "\(name): «Выгоднее» — просто метка")
    check(shelf.subscriptions.isEmpty && shelf.bundles.isEmpty, "\(name): остального нет")
}
let shelf = CreditShelf(items: new.products, store: store)
same(plain(shelf.packs[0].buy), "Купить 100 кредитов · 1 190 ₽", "кнопка набора")
same(plain(shelf.estimate?.buy), "Купить смету по проекту · 990 ₽", "кнопка пакета")
same(shelf.estimate?.detail, "1 смета по документам до 420 позиций и цены материалов на 40 позиций. Кредиты не нужны.", "состав пакета")
same(shelf.packs[0].terms, "Разовая покупка. Сама не продлевается.", "условия разовой покупки")
same(plain(shelf.packs[0].each), "11,90 ₽ за кредит", "цена кредита в наборе")
same(CreditBuys.line(100, me: new), "Хватит на 25 дизайнов по фото или 14 планов по фото", "на что хватит набора")
same(CreditBuys.line(4, me: new), "Хватит на 1 дизайн по фото", "на что хватит остатка")
check(CreditBuys.line(3, me: new) == nil && CreditBuys.line(100, me: nil) == nil && CreditBuys.line(100, me: off) == nil, "не хватит или прайса нет — без строки")
// Подписку вернули в продажу, появился другой пакет.
let more = CreditShelf(items: new.products + [try! JSONDecoder().decode(BillingMe.Item.self, from: Data(#"{"id":"pack_renovation","title":"Ремонт квартиры","credits":0,"rub":1790,"usd":22.99,"apple":"r","grants":{"json":6,"smeta":1}}"#.utf8))],
                       store: store + [product("r", 1790, name: "Ремонт квартиры"), product("smetapro.pro.monthly2", 990, name: "Про", subscription: true)])
same(more.bundles.map(\.buy).map(plain), ["Купить «Ремонт квартиры» · 1 790 ₽"], "другой пакет — своим именем")
same(more.subscriptions.first.map { plain($0.buy) }, "Оформить подписку · 990 ₽", "подписка")
check(more.subscriptions[0].terms.contains("продлевается автоматически"), "условия подписки")
same(more.suggested()?.credits, 100, "и тогда заранее — малый набор")
same(CreditShelf().suggested(), nil, "магазин молчит — выбирать нечего")
let onlySmeta = CreditShelf(items: new.products, store: [store[0]])
same(onlySmeta.suggested()?.id, "smetapro.v2.pack.smeta", "есть только пакет сметы — он и выбран")
same(onlySmeta.suggested(missing: 3), nil, "не хватает кредитов — пакет сметы нехватку не закроет")

// Деньги — по цене магазина этого человека; пока он молчит — по прайсу сервера и только там, где валюта та же.
same(plain(shelf.rate?.about(4)), "≈ 48 ₽", "кредиты в рублях")
let dollars = CreditShelf(items: new.products, store: [product("smetapro.v2.credits.100", Decimal(string: "14.99")!, usd)])
same(dollars.rate?.about(4), "≈ $0.60", "мелкие деньги — с сотыми")
same(plain(CreditRate.fallback(country: "RUS", items: new.products, locale: Locale(identifier: "ru_RU"))?.text(100)), "1 190 ₽", "магазин молчит, Россия")
check(CreditRate.fallback(country: "KAZ", items: new.products) == nil && CreditRate.fallback(country: nil, items: new.products) == nil, "Казахстан без магазина — без чужих рублей")
same(plain(new.price(.planPhoto).text(rate: shelf.rate)), "7 кредитов ≈ 83 ₽", "цена на главной кнопке")
same(new.price(.planPhoto).text(rate: nil), "7 кредитов", "денег не знаем — не пишем")

// MARK: Подарок и покупка

same(CreditGift.line(new), "В подарок 10 кредитов — хватит на 2 дизайна по фото", "подарок не тронут")
same(CreditGift.line(me("billing-me") { $0["credits"] = 6 }), nil, "подарок уже тратили")
same(CreditGift.line(me("billing-me") { $0["welcomeUsed"] = true }), nil, "купили сотню, осталось десять — это не подарок")
check(CreditGift.line(me("billing-me") { $0["welcomeUsed"] = false }) != nil, "подарок цел")
same(CreditGift.line(me("billing-me") { $0["credits"] = 0; $0["welcomePending"] = true }), "Подарок — 10 кредитов — придёт в ближайшие дни", "подарок ждёт")
same(CreditGift.line(old), "В подарок 10 кредитов — хватит на 2 дизайна по фото", "прежний сервер — обычный подарок")
same(CreditGift.line(off), nil, "оплата выключена")
same(plain(CreditGift.meaning(rate: shelf.rate)), "Кредит — не заём: это монета, которой платят только за работу ИИ. 1 кредит ≈ 12 ₽.", "что такое кредит")
same(PurchaseOutcome.credits(100).title, "+100 кредитов", "итог покупки")
check(PurchaseOutcome.onItsWay.paid && PurchaseOutcome.credits(1).paid && !PurchaseOutcome.failed.paid, "после оплаты второй раз купить не предлагаем")
same(PurchaseOutcome.failed.detail(russia: true), PaymentNote.russia, "отказ в России — почему")
check(PurchaseOutcome.failed.detail() != PaymentNote.russia, "отказ в другой стране — без слов о картах")
check(PurchaseOutcome.refused.paid && PurchaseOutcome.refused.needsOperator && !PurchaseOutcome.onItsWay.needsOperator, "сервер не принял оплату — к оператору, второй раз не платить")
check(PurchaseOutcome(.cancelled) == nil && PurchaseOutcome(.otherAccount)?.needsOperator == true && PurchaseOutcome(.refused) == .refused, "восстановление")
check(PurchaseOutcome.refused.stays && PurchaseOutcome.waiting.stays && !PurchaseOutcome.failed.stays && !PurchaseOutcome.credits(1).stays, "кредитов нет, а деньги ушли — итог не пропадает с экраном")
check(PurchaseOutcome.nothingToRestore.needsOperator && PurchaseOutcome.nothingToRestore.detail() != PurchaseOutcome.nothingToRestore.detail(signedIn: true), "восстанавливать нечего: гостю — войти на обоих телефонах")

// MARK: Согласие на платные вопросы

func q(_ left: Int, voice: Bool = true, balance: Int = 10) -> NikaQuestions { NikaQuestions(free: 20, used: 20 - left, left: left, price: 1, voice: voice, balance: balance) }
let today = NikaPayConsent(day: NikaPayRules.day(now), credits: 1), yesterday = now.addingTimeInterval(-86_400)
same(NikaPayRules.day(now), "2026-12-22", "день — UTC")
same(NikaPayRules.step(q(5), at: now, consent: nil, now: now), .send(maxCredits: 0), "есть бесплатные")
same(NikaPayRules.step(q(0), at: now, consent: nil, now: now), .ask(price: 1, balance: 10), "бесплатные кончились — спросить")
same(NikaPayRules.step(q(0), at: now, consent: today, now: now), .send(maxCredits: 1), "согласие на день")
same(NikaPayRules.step(q(0), at: now, consent: NikaPayConsent(day: "2026-12-21", credits: 1), now: now), .ask(price: 1, balance: 10), "вчерашнее согласие не действует")
same(NikaPayRules.step(q(0), at: yesterday, consent: nil, now: now), .send(maxCredits: 0), "вчерашний счёт: бесплатные вернулись")
same(NikaPayRules.step(q(0), at: now, packed: true, consent: nil, now: now), .send(maxCredits: 0), "вопросы из пакета")
same(NikaPayRules.step(q(0, balance: 0), at: now, consent: nil, now: now), .send(maxCredits: 0), "кредитов нет — сервер скажет «не хватает»")
same(NikaPayRules.step(nil, at: now, consent: nil, now: now), .send(maxCredits: 0), "баланс не пришёл: решит сервер, сам не спишет")
same(NikaPayRules.step(oldUsed.questions, at: now, consent: nil, now: now), .send(maxCredits: 0), "прежний сервер, бесплатные есть")
let oldOver = me("billing-me-284") { $0["freeUsed"] = ["helper": 24] }
same(NikaPayRules.step(oldOver.questions, at: now, consent: nil, now: now), .ask(price: 1, balance: 10), "прежний сервер списал бы молча — спрашиваем до отправки")
check(NikaPayRules.needsFreshCount(oldUsed.questions, at: now.addingTimeInterval(-60), now: now) && !NikaPayRules.needsFreshCount(q(1), at: yesterday, now: now), "под конец бесплатных переспрашиваем только прежний сервер")
check(!NikaPayRules.voiceIsFree(oldOver.questions, at: now, now: now) && NikaPayRules.voiceIsFree(oldUsed.questions, at: now, now: now), "прежний сервер берёт за фразу — без бесплатных отвечаем текстом")
check(NikaPayRules.voiceIsFree(q(0), at: now, now: now), "новый сервер: голос внутри вопроса")
same(try! JSONDecoder().decode(NikaQuestions.self, from: Data("{}".utf8)), NikaQuestions(free: 20, used: 0, left: 20), "пустой счёт — обычные значения")
same(NikaPayText.rule(new.questions), "20 вопросов в день бесплатно, дальше 1 кредит за ответ", "правило — одной строкой")
same(NikaPayText.footer(q(14)), "Бесплатно сегодня: 14 из 20", "подпись в чате")
same(NikaPayText.footer(q(0)), "Бесплатные на сегодня закончились · дальше 1 кредит", "подпись, когда кончились")

@MainActor func consentTests() async {
    let suite = "credits-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var clock = now
    var shown: [(NikaPayQuestion, Int)] = []
    let pay = NikaPay(defaults: defaults, now: { clock })
    let ask = NikaPayQuestion(price: 1, balance: 10)
    let nowhere = await pay.require(ask)
    check(!nowhere, "спросить негде — не тратим")
    pay.present = { shown.append(($0, $1)) }

    // Два запроса ждут одного вопроса.
    async let a = pay.require(ask)
    async let b = pay.require(ask)
    while shown.isEmpty { await Task.yield() }
    for _ in 0..<20 { await Task.yield() }
    pay.answer(false, prompt: shown[0].1)
    let refused = await [a, b]
    check(refused == [false, false] && shown.count == 1, "один вопрос на всех, «Не сейчас» — всем отказ")
    let quiet = await pay.require(ask)
    check(!quiet && shown.count == 1, "после «Не сейчас» не переспрашиваем")
    async let again = pay.require(ask, askAgain: true)
    while shown.count < 2 { await Task.yield() }
    pay.answer(true, prompt: 1)
    check(pay.asking != nil, "ответ старого окна новое не трогает")
    pay.answer(true, prompt: shown[1].1)
    let agreed = await again
    check(agreed && pay.agreedCredits == 1, "«Продолжить» — до конца дня")
    let silent = await pay.require(ask)
    check(silent && shown.count == 2, "второй раз за день не спрашиваем")
    same(NikaPay(defaults: defaults, now: { clock }).agreedCredits, 1, "согласие переживает перезапуск")

    // Вопрос с фото — отдельное согласие, на день не запоминается.
    let photo = NikaPayQuestion(price: 3, balance: 10, photo: true)
    async let picture = pay.require(photo)
    while shown.count < 3 { await Task.yield() }
    pay.answer(true)
    let sent = await picture
    check(sent && pay.agreedCredits == 1, "фото — только этот снимок")
    async let second = pay.require(photo)
    while shown.count < 4 { await Task.yield() }
    pay.answer(false)
    let kept = await second
    check(!kept && !pay.declinedRecently, "отказ от фото вопросам словами не мешает")

    // Два снимка сразу — два вопроса: «да» одному другого не касается.
    async let one = pay.require(photo)
    async let two = pay.require(photo)
    while shown.count < 5 { await Task.yield() }
    for _ in 0..<20 { await Task.yield() }
    same(shown.count, 5, "второй снимок ждёт своей очереди")
    pay.answer(true, prompt: shown[4].1)
    while shown.count < 6 { await Task.yield() }
    pay.answer(false, prompt: shown[5].1)
    let both = await [one, two]
    check(both.filter { $0 }.count == 1 && pay.asking == nil, "согласие — у каждого снимка своё")

    clock = now.addingTimeInterval(86_400)
    same(pay.agreedCredits, 0, "завтра спросим снова")
    pay.answer(true)
    pay.answer(false, prompt: shown[5].1)
    check(pay.agreedCredits == 0 && !pay.declinedRecently, "никто не спрашивает — ответ ничего не меняет")
    // Вопрос словами, пока на экране вопрос о снимке: ждёт и спрашивает своё.
    async let snapshot = pay.require(photo)
    while shown.count < 7 { await Task.yield() }
    async let words = pay.require(ask)
    for _ in 0..<20 { await Task.yield() }
    pay.answer(true, prompt: shown[6].1)
    while shown.count < 8 { await Task.yield() }
    check(shown[7].0 == ask && pay.agreedCredits == 0, "«да» снимку — не «да» на день")
    pay.answer(false, prompt: shown[7].1)
    let mixed = await [snapshot, words]
    check(mixed == [true, false], "каждому — свой ответ")
    pay.newConversation()
    pay.decline()
    check(pay.declinedRecently, "«нет» голосом")
    pay.newConversation()
    check(!pay.declinedRecently, "новый разговор — «нет» прошлого не действует")
    defaults.set(Data("мусор".utf8), forKey: NikaPay.storageKey)
    same(NikaPay(defaults: defaults, now: { clock }).agreedCredits, 0, "испорченная запись — согласия нет")
}

// MARK: Запуск: цена с кнопки, ключ, комната

func launchTests() async {
    same(AILaunch(.planPhoto, price: .credits(7)).maxCredits, 7, "потолок — цена с кнопки")
    same(AILaunch(.photoDesign, price: .pack(after: 1)).maxCredits, 0, "из пакета — кредитов не разрешали")
    check(AILaunch(.smeta, price: .credits(9, .from)).maxCredits == nil && AILaunch(.walkVideo, price: .atLaunch).maxCredits == nil, "«от N» — не потолок")
    let launch = AILaunch(.planPhoto, price: .credits(7), place: AIPlace(title: "Кухня", planID: UUID()))
    same(launch.requestKey(["a", "b"]), launch.requestKey(["a", "b"]), "повтор — тот же ключ")
    check(launch.requestKey(["a", "b"]) != launch.requestKey(["ab"]) && launch.requestKey(["a"]) != AILaunch(.planPhoto).requestKey(["a"]), "другое содержание или другой запуск — другой ключ")
    same(AILaunch.mark(["план"]), "13zd6vrmei8nr", "метка одинакова на всех запусках приложения")
    let suiteName = "signed-tests-\(UUID().uuidString)"
    let log = UserDefaults(suiteName: suiteName)!
    defer { log.removePersistentDomain(forName: suiteName) }
    let body: [String: Any] = ["city": "Казань", "items": [["name": "Плитка", "quantity": 12.5]]]
    let signed = launch.signed(body, log: log)
    check(signed["maxCredits"] as? Int == 7 && signed["city"] as? String == "Казань", "запрос несёт цену с кнопки")
    // Сервер ответил «дороже», человек согласился: тот же запуск с новой ценой — тот же ключ.
    let dearer = AILaunch(.planPhoto, price: .credits(9), key: launch.key).signed(body, log: log)
    check(signed["requestKey"] as? String == dearer["requestKey"] as? String && dearer["maxCredits"] as? Int == 9, "повтор — тем же ключом, хоть и по новой цене")
    let asked = launch.next(after: AIPayNeeded(price: 9, balance: 0)), cut = launch.next(after: URLError(.networkConnectionLost))
    check(asked.key == launch.key && asked.maxCredits == 9 && asked.place == launch.place, "спросили цену выше — тот же ключ, новая цена")
    same(cut, launch, "оборвалась связь — повтор тем же запуском, второй оплаты нет")
    let other = launch.next(after: CocoaError(.coderReadCorrupt))
    check(other.key != launch.key && other.maxCredits == 7 && other.place == launch.place, "ответ пришёл и не подошёл — новый запуск по той же цене")
    check(launch.signed(["city": "Омск"], log: log)["requestKey"] as? String != signed["requestKey"] as? String, "другой запрос — другой ключ")
    let own = launch.signed(["requestKey": "photodesign:1", "maxCredits": 0], log: log)
    check(own["requestKey"] as? String == "photodesign:1" && own["maxCredits"] as? Int == 0, "свой ключ и своё согласие не трогаем")
    same(AILaunchLog.entries(log).filter { $0.key == "photodesign:1" }.first?.place, launch.place, "комната — под ключом запроса")
    check(AILaunch(.walkVideo, price: .atLaunch).signed([:], log: log)["maxCredits"] == nil, "точной цены не показывали — потолка нет")
    // Кадры одной задачи идут сразу по несколько.
    log.removePersistentDomain(forName: suiteName)
    DispatchQueue.concurrentPerform(iterations: 200) { AILaunchLog.remember("c\($0)", launch, at: now, defaults: log) }
    same(AILaunchLog.entries(log).count, 200, "одновременные записи не затирают друг друга")
    check(AILaunch.current == nil, "вне запуска")
    let inside = await launch.run { () -> [AILaunch?] in
        let child = await Task { AILaunch.current }.value
        return [AILaunch.current, child]
    }
    check(inside == [launch, launch], "внутри — и в дочерних задачах")

    let suite = "launch-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    AILaunchLog.remember("k1", launch, at: now, defaults: defaults)
    AILaunchLog.remember("k1", launch, at: now, defaults: defaults)
    AILaunchLog.remember("render:room:9F", AILaunch(.render, place: AIPlace(title: "Спальня")), at: now, defaults: defaults)
    same(AILaunchLog.entries(defaults).map(\.key), ["k1", "render:room:9F"], "повтор — без второй записи")
    for i in 0..<(AILaunchLog.limit + 10) { AILaunchLog.remember("n\(i)", launch, at: now, defaults: defaults) }
    same(AILaunchLog.entries(defaults).count, AILaunchLog.limit, "помним последние")
    defaults.set(Data(#"[{"key":"z","work":"неведомое","at":0}]"#.utf8), forKey: AILaunchLog.storageKey)
    same(AILaunchLog.entries(defaults).map(\.work), ["неведомое"], "работа из будущей сборки список не ломает")
}

// MARK: Слова: названия и переводы

check(Set(AIWork.allCases.map(\.title)).count == AIWork.allCases.count, "у каждой работы своё слово")
check(AIWork.allCases.allSatisfy { !$0.title.contains("«") && $0.note.count <= 60 }, "подписи короткие")
check(Set(AIWork.priceList).isSubset(of: Set(AIWork.allCases)) && Set(AIWork.priceList).count == AIWork.priceList.count, "список цен без повторов")
same([1, 2, 5, 11, 21, 104].map { CreditsText.count($0) }, ["1 кредит", "2 кредита", "5 кредитов", "11 кредитов", "21 кредит", "104 кредита"], "склонения")
same([1, 21, 5].map { CreditsText.from($0) }, ["от 1 кредита", "от 21 кредита", "от 5 кредитов"], "«от N»")
same([1, 7].map { CreditsText.upTo($0) }, ["до 1 кредита", "до 7 кредитов"], "«до N»")
same([1, 3].map { CreditsText.missing($0) }, ["Не хватает 1 кредита", "Не хватает 3 кредитов"], "«Не хватает N»")

@MainActor func words() {
    for work in AIWork.allCases {
        _ = work.title.tr; _ = work.note.tr
        for m in [new, old, packed, spent] { _ = m.price(work).text }
    }
    let prices: [AIPrice] = [.loading, .failed, .free, .pack(after: 0), .pack(after: 3), .atLaunch, .credits(7), .credits(1), .credits(9, .from), .credits(1, .from), .credits(9, .upTo)]
    for price in prices {
        _ = price.text(rate: shelf.rate)
        for balance in [nil, 0, 5, 50] as [Int?] { for online in [true, false] {
            let gate = AIGate(price: price, balance: balance, online: online)
            for verb in ["Сделать", "Посчитать", "Сделать ещё раз"] { _ = gate.button(verb) }
            _ = gate.note
        } }
    }
    for offer in more.all { _ = offer.title; _ = offer.detail; _ = offer.buy; _ = offer.terms; _ = offer.each }
    for unit in PackUnit.list(Dictionary(uniqueKeysWithValues: ["smeta", "smetaPage", "priceEstimateItem", "json", "imageEdit", "vision", "houseScan", "material", "helper", "chat", "?"].map { ($0, 1) })) { _ = unit.title.tr }
    for n in [1, 3, 4, 8, 100] { _ = CreditBuys.line(n, me: new); _ = CreditBuys.count(.render, n) }
    for m in [new, me("billing-me") { $0["credits"] = 0; $0["welcomePending"] = true }] { _ = CreditGift.line(m) }
    _ = CreditGift.meaning(rate: shelf.rate)
    let outcomes: [PurchaseOutcome] = [.credits(100), .ready("x"), .onItsWay, .refused, .waiting, .testLimit, .otherAccount, .notVerified, .failed, .restored, .nothingToRestore, .storeUnavailable, .serverUnavailable]
    for outcome in outcomes { _ = outcome.title; _ = outcome.detail(); _ = outcome.detail(russia: true); _ = outcome.detail(signedIn: true); _ = outcome.letter }
    for balance in [CreditBalance.loading, .failed, .free, .ready(3)] { _ = balance.text }
    _ = AIPayNeeded(price: 7, balance: 1).errorDescription; _ = AIPaymentRefusal(noMoney)?.shortage
    for value in [q(5), q(0), NikaQuestions(free: 1, used: 0, left: 1), NikaQuestions(free: 20, used: 0, left: 0, price: 0)] { _ = NikaPayText.rule(value); _ = NikaPayText.footer(value) }
    for ask in [NikaPayQuestion(price: 1, balance: 10), NikaPayQuestion(price: 3, balance: 1, photo: true)] { _ = NikaPayText.askTitle(ask); _ = NikaPayText.askMessage(ask) }
    _ = [NikaPayText.voiceIncluded, NikaPayText.askYes, NikaPayText.askNo, NikaPayText.spoken(price: 1), NikaPayText.agreed, NikaPayText.declined, NikaPayText.photoDeclined]
    _ = CreditsText.estimate(approx: 30, max: 36); _ = CreditsText.word(1); _ = CreditsText.word(4); _ = CreditsText.missing(1); _ = CreditsText.missing(3)
}
AppLanguage.code = "ru"
same(CreditsText.estimate(approx: 30, max: 36), "≈ 30 кредитов, не больше 36", "ожидаемая и наибольшая")

// MARK: Рядом с самоцветом слово лишнее

/// На любом языке: что написали `count`, `from`, `upTo`, то и узнали.
func shortWords() {
    for n in [1, 2, 4, 5, 11, 18, 21, 100, 1500] {
        same(CreditsText.short(CreditsText.count(n)) ?? "", "\(n)", "\(AppLanguage.code): \(CreditsText.count(n))")
        for words in [CreditsText.from(n), CreditsText.upTo(n)] { check(CreditsText.short(words)?.contains("\(n)") == true && CreditsText.short(words)!.count < words.count, "\(AppLanguage.code): \(words)") }
        same(CreditsText.short("−" + CreditsText.count(n)) ?? "", "−\(n)", "списали")
        let button = CreditsText.priced("Сделать".tr + " · " + CreditsText.count(n))
        check(button?.title == "Сделать".tr && button?.price == "\(n)" && button?.words == CreditsText.count(n), "\(AppLanguage.code): цена на кнопке \(n)")
    }
}
shortWords()
same(CreditsText.short("от 18 кредитов") ?? "", "от 18", "от")
same(CreditsText.short("до 7 кредитов") ?? "", "до 7", "до")
for words in ["бесплатно", "из пакета", "7 кредитов ≈ 83 ₽", "≈ 30 кредитов, не больше 36", "5 кредит", "4 комнаты", "", "кредиты", "99999999999999999999 кредитов"] { check(CreditsText.short(words) == nil, "остаётся словами: \(words)") }
check(CreditsText.priced("Дом на Лесной · 4 комнаты") == nil && CreditsText.priced("Начать") == nil, "не цена — кнопка как была")
same(CreditsText.priced("Кухня · Сделать · от 18 кредитов")?.title ?? "", "Кухня · Сделать", "цена — только в конце")

await consentTests()
await launchTests()
check(!catalog.isEmpty, "каталог переводов прочитан")
for language in ["en", "es", "zh-Hans"] { AppLanguage.code = language; words(); shortWords() }
AppLanguage.code = "en"
same(plain(new.price(.planPhoto).text), "7 credits", "по‑английски")
// MARK: «Удалить с сервера»

AppLanguage.code = "ru"
func account(_ json: String) -> ServerAccount { try! JSONDecoder().decode(ServerAccount.self, from: Data(json.utf8)) }
let stored = account(#"{"items":[{"key":"objects","title":"x","count":2},{"key":"future","title":"Новый раздел"}],"kept":[{"key":"payments"}],"credits":5,"subscription":{"until":"2027-01-12"}}"#)
check(stored.stored.map(\.line) == ["Объекты, открытые по коду · 2", "Новый раздел"], "разделы — своими словами, незнакомый — словами сервера")
check(!stored.isEmpty, "есть что удалять")
check(stored.question.contains("5 кредитов") && stored.question.contains("App Store"), "в вопросе — сколько сгорит и что делать с подпиской")
check(account(#"{"items":[],"kept":[]}"#).isEmpty && account("{}").isEmpty, "пусто — удалять нечего")
check(!account(#"{"items":[],"credits":3}"#).isEmpty, "одни кредиты — тоже не пусто")
check(!account(#"{"items":[{"key":"links","count":1}]}"#).question.contains("App Store"), "подписки нет — о ней не говорим")
for language in ["en", "es", "zh-Hans"] {
    AppLanguage.code = language
    for key in ["objects", "links", "crew", "prices", "support", "estimates", "houses", "items", "videos", "drawings", "vacancies", "payments", "gift", "common"] {
        _ = account("{\"items\":[{\"key\":\"\(key)\",\"count\":1}],\"credits\":1,\"subscription\":{}}").question
    }
}
AppLanguage.code = "ru"

for line in badStrings.sorted() { check(false, line) }

print(failures == 0 ? "credits tests OK" : "FAILED \(failures)"); exit(failures == 0 ? 0 : 1)
